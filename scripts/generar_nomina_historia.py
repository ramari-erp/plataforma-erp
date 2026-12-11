#!/usr/bin/env python3
"""Genera el SQL para cargar una semana de nómina del Excel de RH como nómina HISTÓRICA aplicada (0055).

Uso: python3 -I scripts/generar_nomina_historia.py NOMINA.xlsx salida.sql
Lee la PRIMERA hoja (una semana): título "NOMINA … DEL 2026" + número de semana (columna U del renglón del grupo).
Columnas: A No · B Nombre · C Área · D Días · E Salario · F Importe · G DIA (día extra $) · H EXT O CARGADAS · I PRESTAMO ·
J CONCEPTO · O TOTAL · P ABONO · Q DIA (falta $) · R INFONAVIT · S TARJETA · T NETO.
- Día extra y falta en pesos se pasan a días si dan medios días exactos; si no, van a "otros extras" / "otros descuentos".
- La tarjeta se toma tal cual (tarjeta escrita a mano). Si el efectivo calculado no da el NETO del Excel, la diferencia se anota como
  ajuste ("para cuadrar con lo pagado en el Excel"), así lo que queda registrado es lo que se pagó.
- Los abonos de una nómina histórica NO bajan préstamos (los préstamos se dan de alta con lo que se debe hoy).
Trae sueldos: el SQL no se sube al repositorio. Repetible: no duplica la semana ni los renglones.
"""
import sys, re, datetime, openpyxl
from decimal import Decimal, ROUND_HALF_UP

def rnd(x, n=0):
    return float(Decimal(str(x)).quantize(Decimal(1).scaleb(-n), rounding=ROUND_HALF_UP))

def num(v):
    return float(v) if isinstance(v, (int, float)) else 0.0

def q(v):
    return 'null' if v is None or v == '' else "'" + str(v).replace("'", "''") + "'"

MESES = {'ENERO': 1, 'FEBRERO': 2, 'MARZO': 3, 'ABRIL': 4, 'MAYO': 5, 'JUNIO': 6, 'JULIO': 7, 'AGOSTO': 8, 'SEPTIEMBRE': 9, 'OCTUBRE': 10, 'NOVIEMBRE': 11, 'DICIEMBRE': 12}

def medio_dia(pesos, diario):
    """Días (en medios días) si el importe es exacto; si no, None."""
    if not pesos or not diario: return 0.0
    d = pesos / diario
    m = round(d * 2) / 2
    return m if m > 0 and abs(m * diario - pesos) <= 1.01 else None

def main(entrada, salida):
    ws = openpyxl.load_workbook(entrada, data_only=True).worksheets[0]
    filas = list(ws.iter_rows(values_only=True))
    titulo = next(str(r[0]) for r in filas if isinstance(r[0], str) and r[0].strip().upper().startswith('NOMINA'))
    semana = next(int(r[20]) for i, r in enumerate(filas) if len(r) > 20 and isinstance(r[20], (int, float)) and i < 10)
    anio = int(re.search(r'(20\d\d)', titulo).group(1))
    lunes = datetime.date.fromisocalendar(anio, semana, 1)
    out, ajustes, renglones, vistos = [], 0, [], set()
    # mismos números que el arranque (generar_nomina_inicial.py): un número repetido recibe uno nuevo después del más alto
    mayor = max((int(r[0]) for r in filas if isinstance(r[0], (int, float)) and len(r) > 1 and isinstance(r[1], str)), default=0)
    for r in filas:
        a, b = r[0], r[1] if len(r) > 1 else None
        if not (isinstance(a, (int, float)) and isinstance(b, str)): continue
        n = int(a)
        if n in vistos: mayor += 1; n = mayor
        vistos.add(n)
        sueldo = num(r[5]) or rnd(num(r[4]) * 7, 2)
        diario = sueldo / 7
        dia_extra, ext, prest, abono, falta, infon, tarjeta, neto = (num(r[k]) for k in (6, 7, 8, 15, 16, 17, 18, 19))
        concepto = ' '.join(str(r[9]).split()) if r[9] else ''
        dias_extra = medio_dia(dia_extra, diario); otros_ext = 0.0
        if dias_extra is None: dias_extra, otros_ext = 0.0, dia_extra
        faltas = medio_dia(falta, diario); otros_desc = 0.0; motivo = ''
        if faltas is None: faltas, otros_desc, motivo = 0.0, falta, 'menos día (importe del Excel)'
        otros_ext += ext
        # misma fórmula que nomina_calcular()
        percep = rnd(sueldo + rnd(dias_extra * diario) + otros_ext, 2)
        ded = rnd(faltas * diario) + abono + infon + otros_desc
        efectivo = rnd(percep - ded + prest - tarjeta)
        dif = rnd(neto - efectivo, 2)
        if abs(dif) >= 0.5:
            ajustes += 1
            if dif > 0: otros_ext += dif; concepto = (concepto + ' · ' if concepto else '') + f'ajuste +{dif:g} para cuadrar con lo pagado en el Excel'
            else: otros_desc += -dif; motivo = (motivo + ' · ' if motivo else '') + f'ajuste {dif:g} para cuadrar con lo pagado en el Excel'
        renglones.append(f"({n}, {sueldo}, {faltas}, {dias_extra}, {rnd(otros_ext, 2)}, {q(concepto)}, {prest}, {abono}, {infon}, {rnd(otros_desc, 2)}, {q(motivo)}, {tarjeta})")
    out.append(f"-- Nómina histórica: {titulo.strip()} (semana {semana}, {lunes} a {lunes + datetime.timedelta(days=6)}).")
    out.append('-- Necesita 0055 y el arranque de empleados. NO subir al repositorio (trae sueldos). Repetible.')
    out.append(f"""insert into nominas (fecha_inicio, fecha_fin, semana, anio, estado, fiscal_pct_global, historica, notas, aplicada_en)
select '{lunes}', '{lunes + datetime.timedelta(days=6)}', {semana}, {anio}, 'aplicada', 0, true, 'Cargada del Excel de RH ({entrada.split('/')[-1]})', now()
where not exists (select 1 from nominas where fecha_inicio = '{lunes}');
""")
    out.append(f"""with datos (numero, sueldo, faltas, dias_extra, otros_extras, concepto, prestamo_nuevo, abono, infonavit, otros_descuentos, motivo, tarjeta) as (values
  {(','+chr(10)+'  ').join(renglones)}
), n as (select id from nominas where fecha_inicio = '{lunes}')
insert into nomina_renglones (nomina_id, empleado_id, numero, nombre, puesto, grupo, grupo_orden, destino, granja_id, area, etiqueta, salario_semanal,
  fiscal_modo, fiscal_pct, fiscal_monto, tarifa_domingo, tarifa_cargada, tarifa_encerrada, faltas, dias_extra, otros_extras, concepto, prestamo_nuevo,
  abono_prestamo, infonavit, otros_descuentos, motivo_descuento, tarjeta_manual, empresa_factura_id, razon_social, dado_alta)
select n.id, e.id, e.numero, e.nombre, e.puesto, g.nombre, g.orden, coalesce(e.destino, g.destino),
       case when coalesce(e.destino, g.destino) = 'granja' then coalesce(case when e.destino is not null then e.granja_id end, g.granja_id) end,
       case when coalesce(e.destino, g.destino) in ('granja', 'actividad') then coalesce(case when e.destino is not null then e.area end, g.area)::text end,
       coalesce(e.etiqueta, g.etiqueta), d.sueldo, e.fiscal_modo, e.fiscal_pct, e.fiscal_monto, 0, 0, 0,
       d.faltas, d.dias_extra, d.otros_extras, nullif(d.concepto, ''), d.prestamo_nuevo, d.abono, d.infonavit, d.otros_descuentos, nullif(d.motivo, ''), d.tarjeta,
       coalesce(e.empresa_factura_id, g.empresa_factura_id), (select nombre from empresas_factura where id = coalesce(e.empresa_factura_id, g.empresa_factura_id)), e.dado_alta
from datos d cross join n join empleados e on e.numero = d.numero join grupos_nomina g on g.id = e.grupo_id
where not exists (select 1 from nomina_renglones r where r.nomina_id = n.id and r.empleado_id = e.id);
""")
    out.append(f"""update nomina_renglones r set (percepciones, deducciones, neto, tarjeta, efectivo, costo) =
  (select x.percepciones, x.deducciones, x.neto, x.tarjeta, x.efectivo, x.costo from nomina_calcular(r, 0) x)
where r.nomina_id = (select id from nominas where fecha_inicio = '{lunes}');
""")
    out.append(f"-- {len(renglones)} empleados; {ajustes} con ajuste para cuadrar con el NETO del Excel.")
    open(salida, 'w', encoding='utf-8').write('\n'.join(out) + '\n')
    print(f'Semana {semana} ({lunes}): {len(renglones)} empleados, {ajustes} con ajuste → {salida}')

if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2])
