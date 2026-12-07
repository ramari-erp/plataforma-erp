#!/usr/bin/env python3
"""Genera supabase/datos/0004_aves_historia.sql desde los Excel de datos productivos (hoja Global).

Uso: python3 scripts/generar_aves_historia.py OCT_26_Datos_productivos_Ramari.xlsx NOV_26_Datos_productivos_Ramari.xlsx

· Un registro por granja y día (sin caseta, como en el Excel). Si dos archivos traen el mismo día, gana el último.
· Inventario: el primer día queda como 'inicial' (aves del Excel + mortalidad de ese día) y de ahí se calcula con la
  mortalidad. El inventario del Excel no siempre cuadra con "ayer − mortalidad"; la diferencia neta queda como un solo
  'ajuste' el último día, para que el inventario final sea el del Excel.
· Días con huevo total en 0 se omiten (se ven como día sin captura, no como postura 0).
· Parvadas actuales de cada granja con la línea genética y edad del archivo COSTOS_AVES (edad al 30 jun 2026).
"""
import datetime as dt
import sys
from pathlib import Path

import openpyxl

NOMBRES = {'paraiso': 'Paraíso', 'princesita': 'Princesita', 'durasno': 'Durazno', 'durazno': 'Durazno'}
CAMPOS = ['huevo_linea', 'huevo_sucio', 'huevo_semisucio', 'huevo_jumbo', 'huevo_roto', 'huevo_blando']
# Parvada actual por granja: (código, línea, semanas de edad al 30 jun 2026 según COSTOS_AVES ene-jun 2026)
PARVADAS = {'Paraíso': ('PARAÍSO BOVANS', 'Bovans', 30), 'Princesita': ('PRINCESITA HY-LINE', 'Hy-Line', 95),
            'Durazno': ('DURAZNO BOVANS', 'Bovans', 51)}


def leer(archivo):
    ws = openpyxl.load_workbook(archivo, data_only=True)['Global']
    fecha, datos = None, {}
    for fila in ws.iter_rows(values_only=True):
        a = fila[0]
        if isinstance(a, dt.datetime):
            fecha = a.date()
            continue
        if not fecha or not isinstance(a, str):
            continue
        granja = NOMBRES.get(a.strip().lower())
        if not granja or fila[1] is None:
            continue
        valores = [int(round(v or 0)) for v in fila[5:11]]
        datos[(fecha, granja)] = {
            'aves': int(fila[1]), 'mortalidad': int(fila[2] or 0),
            **dict(zip(CAMPOS, valores)), 'peso': round(float(fila[12]), 2) if fila[12] else None,
        }
    return datos


def main():
    datos = {}
    for archivo in sys.argv[1:]:
        datos.update(leer(archivo))
    granjas = sorted({g for _, g in datos})
    filas_dia, movs, omitidos, descuadres = [], [], [], {}
    inicio = min(f for f, _ in datos)
    for g in granjas:
        dias = sorted((f, d) for (f, gg), d in datos.items() if gg == g)
        calculado, previo = None, None
        for f, d in dias:
            if calculado is None:
                movs.append((f, g, 'inicial', d['aves'] + d['mortalidad'], 'Inventario al iniciar el registro (Excel)'))
                calculado = d['aves'] + d['mortalidad']
            elif d['aves'] != previo - d['mortalidad']:
                descuadres[g] = descuadres.get(g, 0) + 1
            calculado -= d['mortalidad']
            previo = d['aves']
            if sum(d[c] for c in CAMPOS) == 0:
                omitidos.append(f'{g} {f}')
                if d['mortalidad']:
                    filas_dia.append((f, g, d['mortalidad'], [0] * 6, None, 'Sin huevo capturado en el Excel'))
                continue
            filas_dia.append((f, g, d['mortalidad'], [d[c] for c in CAMPOS], d['peso'], None))
        ultimo_f, ultimo = dias[-1]
        if ultimo['aves'] != calculado:
            movs.append((ultimo_f, g, 'ajuste', ultimo['aves'] - calculado,
                         f'Diferencia entre el inventario del Excel y su mortalidad ({ultimo_f:%d/%m/%Y})'))

    q = lambda s: 'null' if s is None else "'" + str(s).replace("'", "''") + "'"
    out = ['-- Generado por scripts/generar_aves_historia.py desde los Excel de datos productivos. Repetible.',
           f'-- Días omitidos por venir en 0: {", ".join(omitidos) or "ninguno"}', '']
    # Parvadas actuales (una por granja)
    vals = []
    for g in granjas:
        cod, linea, sem = PARVADAS[g]
        nac = dt.date(2026, 6, 30) - dt.timedelta(weeks=sem)
        vals.append(f"({q(cod)}, {q(g)}, {q(linea)}, date '{nac}', date '{inicio}')")
    out.append('with datos (codigo, granja, linea, nacimiento, inicio) as (values\n  ' + ',\n  '.join(vals) + '\n),')
    out.append("nuevos as (\n  insert into lotes (area, tipo, codigo, granja_id, fecha_inicio, notas)\n"
               "  select 'aves', 'parvada', d.codigo, g.id, d.inicio, 'Parvada en postura al iniciar el registro'\n"
               "  from datos d join granjas g on g.nombre = d.granja\n"
               "  on conflict (area, codigo) do update set granja_id = excluded.granja_id\n  returning id, codigo\n)")
    out.append("insert into parvadas (lote_id, linea_genetica, fecha_nacimiento, etapa, notas)\n"
               "select n.id, d.linea, d.nacimiento, 'postura', 'Nacimiento aproximado: edad en semanas al 30 jun 2026 (archivo de costos de aves)'\n"
               "from nuevos n join datos d on d.codigo = n.codigo\non conflict (lote_id) do nothing;\n")
    # Movimientos de inventario (se rehacen los de la historia)
    out.append("delete from aves_movimientos where caseta_id is null and (notas = 'Inventario al iniciar el registro (Excel)' or notas like 'Diferencia entre el inventario del Excel%');")
    vals = [f"(date '{f}', {q(g)}, {q(t)}, {c}, {q(n)})" for f, g, t, c, n in movs]
    out.append('with datos (fecha, granja, tipo, cantidad, notas) as (values\n  ' + ',\n  '.join(vals) + '\n)\n'
               'insert into aves_movimientos (fecha, granja_id, tipo, cantidad, notas)\n'
               'select d.fecha, g.id, d.tipo, d.cantidad, d.notas from datos d join granjas g on g.nombre = d.granja;\n')
    # Registro diario por granja
    vals = [f"(date '{f}', {q(g)}, {m}, {', '.join(map(str, h))}, {'null' if p is None else p}, {q(n)})"
            for f, g, m, h, p, n in filas_dia]
    out.append('with datos (fecha, granja, mortalidad, ' + ', '.join(CAMPOS) + ', peso, notas) as (values\n  '
               + ',\n  '.join(vals) + '\n)\n'
               'insert into aves_diario (fecha, granja_id, mortalidad, ' + ', '.join(CAMPOS) + ', peso_huevo_g, notas)\n'
               'select d.fecha, g.id, d.mortalidad, ' + ', '.join('d.' + c for c in CAMPOS) + ', d.peso, d.notas\n'
               'from datos d join granjas g on g.nombre = d.granja\n'
               'on conflict (fecha, granja_id, coalesce(caseta_id, 0)) do update set mortalidad = excluded.mortalidad, '
               + ', '.join(f'{c} = excluded.{c}' for c in CAMPOS) + ', peso_huevo_g = excluded.peso_huevo_g, notas = excluded.notas;\n')
    destino = Path(__file__).resolve().parent.parent / 'supabase/datos/0004_aves_historia.sql'
    destino.write_text('\n'.join(out), encoding='utf-8')
    print(f'{len(filas_dia)} días-granja, {len(movs)} movimientos ({sum(1 for m in movs if m[2] == "ajuste")} ajustes), '
          f'omitidos: {omitidos}, desde {inicio} hasta {max(f for f, _ in datos)}')
    for f, g, t, c, n in movs:
        if t == 'ajuste':
            print('  ajuste final', f, g, c)
    print('  días en que el inventario del Excel no cuadra con la mortalidad:', descuadres)


if __name__ == '__main__':
    main()
