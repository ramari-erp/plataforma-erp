#!/usr/bin/env python3
"""Genera supabase/datos/0006_aves_chat.sql desde el chat de WhatsApp de la División Avícola (_chat.txt exportado).

Uso: python3 scripts/generar_aves_chat.py ruta/_chat.txt
(El chat no se guarda en el repositorio; solo lo que se saca de él.)

· Crianza La Red (desde el 9 oct 2026): parvada LA RED OCT 2026, llegada de pollita, mortalidad y peso del ave por día,
  alimento en tolvas (por casa = caseta, o de toda la granja cuando el reporte da un solo número).
· Postura (Durazno, Paraíso, Princesita): días desde el 26 nov que no están (o vienen casi vacíos) en la historia del Excel.
· Bodega de huevo: conteo diario por calidad desde el 30 sep.
· Inventario de aves: al último reporte de cada granja, ajuste para que cuadre con el "Total de aves" del chat.
Repetible: no pisa lo que ya se capturó en la plataforma (renglones con capturado_por).
"""
import datetime as dt
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import leer_chat_aves as L  # noqa: E402

LLEGADA = dt.date(2026, 10, 9)          # "el día viernes que fue cuando recibimos las primeras aves" (MVZ, 15 oct)
LOTE = 'LA RED OCT 2026'
DESDE_POSTURA = '2026-11-26'
DESDE_BODEGA = '2026-09-30'


def q(v):
    return 'null' if v is None else "'" + str(v).replace("'", "''") + "'"


def main():
    postura, bodega, crianza, _ = L.leer(sys.argv[1], desde=dt.date(2026, 9, 1))
    cri = [crianza[k] for k in sorted(crianza) if k >= LLEGADA.isoformat()]
    recibidas = cri[0]['aves'] + cri[0]['mortalidad']
    out = ['-- Generado por scripts/generar_aves_chat.py desde el chat de la División Avícola. Repetible.', '']

    # ---- Crianza La Red ----
    out.append(f"""with g as (select id from granjas where nombre = 'La Red'),
nuevo as (
  insert into lotes (area, tipo, codigo, granja_id, fecha_inicio, notas)
  select 'aves', 'parvada', {q(LOTE)}, g.id, date '{LLEGADA}', 'Crianza La Red: pollita recibida el viernes 9 oct 2026 (reportes del chat)' from g
  on conflict (area, codigo) do update set fecha_inicio = excluded.fecha_inicio
  returning id
)
insert into parvadas (lote_id, linea_genetica, fecha_nacimiento, etapa, granja_crianza_id, aves_recibidas, notas)
select nuevo.id, 'Bovans White', date '{LLEGADA}', 'crianza', (select id from g), {recibidas},
       'Línea por confirmar. Aves recibidas = total + mortalidad del primer reporte (15 oct). Falta el costo de compra.'
from nuevo on conflict (lote_id) do nothing;
""")
    out.append("delete from aves_movimientos where notas in ('Llegada de pollita (reporte del chat)', 'Diferencia entre el reporte del chat y su mortalidad');")
    out.append(f"""insert into aves_movimientos (fecha, granja_id, lote_id, tipo, cantidad, notas)
select date '{LLEGADA}', g.id, l.id, 'compra', {recibidas}, 'Llegada de pollita (reporte del chat)'
from granjas g join lotes l on l.codigo = {q(LOTE)} and l.area = 'aves' where g.nombre = 'La Red';
""")
    vals = []
    for r in cri:
        notas = f"Semana {r.get('semana')}" + (f"; sacrificados {r['sacrificados']}" if r.get('sacrificados') else '')
        vals.append(f"(date '{r['fecha']}', {r.get('mortalidad', 0)}, {r.get('peso_ave_g') or 'null'}, {q(notas)})")
    out.append('with datos (fecha, mortalidad, peso_ave_g, notas) as (values\n  ' + ',\n  '.join(vals) + '\n)\n'
               'insert into aves_diario (fecha, granja_id, mortalidad, peso_ave_g, notas)\n'
               "select d.fecha, g.id, d.mortalidad, d.peso_ave_g, d.notas from datos d cross join granjas g where g.nombre = 'La Red'\n"
               '  and not exists (select 1 from aves_diario x where x.granja_id = g.id and x.fecha = d.fecha and x.caseta_id is not null)\n'
               'on conflict (fecha, granja_id, coalesce(caseta_id, 0)) do update set mortalidad = excluded.mortalidad,\n'
               '  peso_ave_g = excluded.peso_ave_g, notas = excluded.notas where aves_diario.capturado_por is null;\n')
    vals = []
    for r in cri:
        for casa, (kg, pct) in r['tolvas'].items():
            vals.append(f"(date '{r['fecha']}', {q(f'Caseta {casa}') if casa else 'null'}, {kg}, {pct})")
    out.append('with datos (fecha, caseta, kg, pct) as (values\n  ' + ',\n  '.join(vals) + '\n)\n'
               'insert into lecturas_tolvas (fecha, granja_id, caseta_id, kg, pct)\n'
               'select d.fecha, g.id, c.id, d.kg, d.pct from datos d cross join granjas g\n'
               "left join casetas c on c.granja_id = g.id and c.area = 'aves' and c.nombre = d.caseta where g.nombre = 'La Red'\n"
               # sin "on conflict": así sirve antes y después de 0036 (que agrega la lectura por tolva)
               '  and not exists (select 1 from lecturas_tolvas x where x.fecha = d.fecha and x.granja_id = g.id\n'
               '                    and x.caseta_id is not distinct from c.id);\n')

    # ---- Postura: días que faltan o vienen casi vacíos en el Excel ----
    campos = L.CALIDADES
    vals = []
    for (g, f), r in sorted(postura.items()):
        if f < DESDE_POSTURA:
            continue
        peso = round(r['kg_caja'] / 360 * 1000, 2) if r.get('kg_caja') else None
        vals.append(f"(date '{f}', {q(g)}, {r.get('mortalidad', 0)}, {', '.join(str(r[c]) for c in campos)}, {peso or 'null'})")
    out.append('with datos (fecha, granja, mortalidad, ' + ', '.join(campos) + ', peso) as (values\n  ' + ',\n  '.join(vals) + '\n)\n'
               'insert into aves_diario (fecha, granja_id, mortalidad, ' + ', '.join(campos) + ', peso_huevo_g, notas)\n'
               "select d.fecha, g.id, d.mortalidad, " + ', '.join('d.' + c for c in campos) + ", d.peso, 'Reporte del chat'\n"
               'from datos d join granjas g on g.nombre = d.granja\n'
               'where not exists (select 1 from aves_diario x where x.granja_id = g.id and x.fecha = d.fecha and x.caseta_id is not null)\n'
               'on conflict (fecha, granja_id, coalesce(caseta_id, 0)) do update set mortalidad = excluded.mortalidad, '
               + ', '.join(f'{c} = excluded.{c}' for c in campos) + ', peso_huevo_g = excluded.peso_huevo_g, notas = excluded.notas\n'
               "  where aves_diario.capturado_por is null and (aves_diario.fecha > date '2026-11-30' or aves_diario.huevos < excluded.huevos * 0.5);\n")

    # ---- Inventario: cuadrar con el último "Total de aves" de cada granja ----
    ultimos = {}
    for (g, f), r in postura.items():
        if r.get('aves') and (g not in ultimos or f > ultimos[g][0]):
            ultimos[g] = (f, r['aves'])
    if cri:
        ultimos['La Red'] = (cri[-1]['fecha'], cri[-1]['aves'])
    vals = [f"({q(g)}, date '{f}', {a})" for g, (f, a) in sorted(ultimos.items())]
    out.append('with obj (granja, fecha, aves) as (values\n  ' + ',\n  '.join(vals) + '\n), calc as (\n'
               '  select o.fecha, g.id as granja_id, o.aves,\n'
               '         coalesce((select sum(m.cantidad) from aves_movimientos m where m.granja_id = g.id and m.fecha <= o.fecha), 0)\n'
               '       - coalesce((select sum(a.mortalidad) from aves_diario a where a.granja_id = g.id and a.fecha <= o.fecha), 0) as calculado\n'
               '  from obj o join granjas g on g.nombre = o.granja\n)\n'
               'insert into aves_movimientos (fecha, granja_id, tipo, cantidad, notas)\n'
               "select fecha, granja_id, 'ajuste', aves - calculado, 'Diferencia entre el reporte del chat y su mortalidad' from calc\n"
               'where aves <> calculado and not exists (select 1 from aves_movimientos m where m.granja_id = calc.granja_id and m.fecha > calc.fecha);\n')

    # ---- Bodega de huevo ----
    vals = []
    for (g, f), r in sorted(bodega.items()):
        if f >= DESDE_BODEGA:
            vals += [f"(date '{f}', {q(g)}, {q(c)}, {r[c]})" for c in campos]
    out.append('with datos (fecha, granja, calidad, piezas) as (values\n  ' + ',\n  '.join(vals) + '\n)\n'
               'insert into bodega_huevo_conteos (fecha, granja_id, calidad, piezas, notas)\n'
               "select d.fecha, g.id, d.calidad, d.piezas, 'Reporte del chat' from datos d join granjas g on g.nombre = d.granja\n"
               'on conflict (fecha, granja_id, calidad) do update set piezas = excluded.piezas where bodega_huevo_conteos.capturado_por is null;\n')

    destino = Path(__file__).resolve().parent.parent / 'supabase/datos/0006_aves_chat.sql'
    destino.write_text('\n'.join(out), encoding='utf-8')
    print(f'crianza: {len(cri)} días desde {cri[0]["fecha"]}, recibidas {recibidas}, hoy {cri[-1]["aves"]} aves ({cri[-1]["fecha"]})')
    print('postura desde', DESDE_POSTURA, ':', sum(1 for k in postura if k[1] >= DESDE_POSTURA), 'días-granja')
    print('bodega:', sum(1 for k in bodega if k[1] >= DESDE_BODEGA), 'conteos; inventario final:', ultimos)


if __name__ == '__main__':
    main()
