#!/usr/bin/env python3
"""Genera supabase/datos/0005_curvas_estandar_aves.sql con las curvas de producción de las guías de las líneas.

Uso: python3 scripts/generar_curvas_aves.py docs/aves/Bovans_White_guia_jaulas.pdf docs/aves/HyLine_W80_guia.pdf
(necesita pdftotext). Por semana de edad 18–100: % postura ave-día, peso del huevo, consumo g/ave/día, mortalidad acumulada.
· Bovans White (jaulas): un solo valor por semana (tablas de producción 1 y 2; viabilidad → mortalidad = 100 − viabilidad).
· Hy-Line W-80: la guía da rango bajo–alto; se guardan los dos (postura) y el punto medio. El peso medio sale de la tabla
  de distribución del tamaño (cada 2 semanas); las semanas impares toman el promedio de las vecinas.
"""
import re
import subprocess
import sys
from pathlib import Path


def texto(pdf, pags):
    return subprocess.run(['pdftotext', '-layout', '-f', str(pags[0]), '-l', str(pags[1]), pdf, '-'],
                          capture_output=True, text=True, check=True).stdout


def filas(t):
    for linea in t.splitlines():
        p = linea.split()
        if p and re.fullmatch(r'\d{2,3}', p[0]) and 18 <= int(p[0]) <= 100 and all(re.fullmatch(r'[\d.,]+', x) for x in p[1:]) and len(p) >= 5:
            yield [float(x.replace(',', '')) for x in p]


def bovans(pdf):
    prod, acum = {}, {}
    for pags in [(8, 8), (10, 10)]:
        for f in filas(texto(pdf, pags)):
            if len(f) == 6:
                prod[int(f[0])] = f
    for pags in [(9, 9), (11, 11)]:
        for f in filas(texto(pdf, pags)):
            if len(f) == 7:
                acum[int(f[0])] = f
    out = []
    for s in range(18, 101):
        _, post, peso, _, cons, _ = prod[s]
        out.append((s, post, post, post, peso, cons, round(100 - acum[s][5], 2)))
    return out


def w80(pdf):
    prod = {}
    for f in filas(texto(pdf, (5, 6))):
        if len(f) >= 17:
            prod[int(f[0])] = f
    pesos = {}
    # La página trae dos tablas lado a lado: se toman los últimos 6 números (edad, peso promedio, % por tamaño)
    for linea in texto(pdf, (8, 8)).splitlines():
        p = linea.split()
        if len(p) >= 6 and all(re.fullmatch(r'[\d.]+', x) for x in p[-6:]):
            edad, peso = int(float(p[-6])), float(p[-5])
            if 18 <= edad <= 100 and 40 < peso < 70:
                pesos[edad] = peso
    out = []
    for s in range(18, 101):
        f = prod[s]
        peso = pesos.get(s) or round((pesos[s - 1] + pesos[s + 1]) / 2, 2)
        out.append((s, f[1], f[2], round((f[1] + f[2]) / 2, 2), peso, round((f[10] + f[11]) / 2, 1), f[7]))
    return out


def pesos_bovans(pdf):
    """Peso corporal: crianza semanas 1–18 (mín–máx, tabla de cría) y postura 19–100 (tablas por ave alojada)."""
    out = {}
    for linea in texto(pdf, (6, 6)).splitlines():
        p = linea.split()
        if len(p) == 8 and re.fullmatch(r'\d{1,2}', p[0]) and re.fullmatch(r'\d+-\d+', p[1]):
            n = [float(x.replace(',', '')) for x in p[2:]]
            out[int(p[0])] = (n[4], n[5], (n[4] + n[5]) / 2, (n[0] + n[1]) / 2)    # peso mín, máx, medio, consumo medio
    for pags in [(9, 9), (11, 11)]:
        for f in filas(texto(pdf, pags)):
            if len(f) == 7 and int(f[0]) > 18:
                out[int(f[0])] = (None, None, f[6], None)
    return out


def pesos_w80(pdf):
    out = {}
    for linea in texto(pdf, (4, 4)).splitlines():     # edad, mort, peso bajo, alto, consumo bajo, alto, agua…, uniformidad
        p = [x for x in linea.split() if re.fullmatch(r'[\d.,]+', x)]
        if len(p) >= 10 and re.fullmatch(r'\d{1,2}', p[0]) and 1 <= int(p[0]) <= 17:
            f = [float(x.replace(',', '')) for x in p]
            out[int(f[0])] = (f[2], f[3], (f[2] + f[3]) / 2, (f[4] + f[5]) / 2, f[1])
    for f in filas(texto(pdf, (5, 6))):
        if len(f) >= 17:
            out[int(f[0])] = (f[8], f[9], (f[8] + f[9]) / 2, None, None)
    return out


def main():
    curvas = {'Bovans White': bovans(sys.argv[1]), 'Hy-Line W-80': w80(sys.argv[2])}
    vals = [f"('{l}', {s}, {a}, {b}, {m}, {p}, {c}, {mo})" for l, d in curvas.items() for s, a, b, m, p, c, mo in d]
    sql = ('-- Generado por scripts/generar_curvas_aves.py desde las guías de las líneas (docs/aves/). Repetible.\n'
           'with datos (linea, semana, postura_min, postura_max, postura_pct, peso_huevo_g, consumo_g, mortalidad_acum_pct) as (values\n  '
           + ',\n  '.join(vals) + '\n)\n'
           'insert into curvas_estandar_aves (linea, semana, postura_min, postura_max, postura_pct, peso_huevo_g, consumo_g, mortalidad_acum_pct)\n'
           'select * from datos\non conflict (linea, semana) do update set postura_min = excluded.postura_min, postura_max = excluded.postura_max,\n'
           '  postura_pct = excluded.postura_pct, peso_huevo_g = excluded.peso_huevo_g, consumo_g = excluded.consumo_g,\n'
           '  mortalidad_acum_pct = excluded.mortalidad_acum_pct;\n')
    destino = Path(__file__).resolve().parent.parent / 'supabase/datos/0005_curvas_estandar_aves.sql'
    destino.write_text(sql, encoding='utf-8')
    # Peso corporal (y las semanas 1–17 de crianza): en datos/0007, que corre después de la migración 0034
    vals = []
    for s_, (mn, mx, md, cons) in sorted(pesos_bovans(sys.argv[1]).items()):
        vals.append(f"('Bovans White', {s_}, {mn or 'null'}, {mx or 'null'}, {round(md, 1)}, {cons if cons else 'null'}, null)")
    for s_, (mn, mx, md, cons, mort) in sorted(pesos_w80(sys.argv[2]).items()):
        vals.append(f"('Hy-Line W-80', {s_}, {mn}, {mx}, {round(md, 1)}, {cons if cons else 'null'}, {mort if mort is not None else 'null'})")
    sql = ('-- Generado por scripts/generar_curvas_aves.py: peso corporal de las curvas y semanas de crianza. Repetible.\n'
           'with datos (linea, semana, peso_ave_min, peso_ave_max, peso_ave_g, consumo_g, mortalidad_acum_pct) as (values\n  '
           + ',\n  '.join(vals) + '\n)\n'
           'insert into curvas_estandar_aves (linea, semana, postura_pct, peso_ave_min, peso_ave_max, peso_ave_g, consumo_g, mortalidad_acum_pct)\n'
           'select d.linea, d.semana, 0, d.peso_ave_min, d.peso_ave_max, d.peso_ave_g, d.consumo_g, d.mortalidad_acum_pct from datos d\n'
           'on conflict (linea, semana) do update set peso_ave_min = excluded.peso_ave_min, peso_ave_max = excluded.peso_ave_max,\n'
           '  peso_ave_g = excluded.peso_ave_g, consumo_g = coalesce(excluded.consumo_g, curvas_estandar_aves.consumo_g),\n'
           '  mortalidad_acum_pct = coalesce(excluded.mortalidad_acum_pct, curvas_estandar_aves.mortalidad_acum_pct);\n')
    (destino.parent / '0007_pesos_estandar_aves.sql').write_text(sql, encoding='utf-8')
    print('pesos:', len(vals), 'renglones')
    for l, d in curvas.items():
        kg = sum(p / 100 * g * 7 / 1000 for _, _, _, p, g, _, _ in d)
        print(l, len(d), 'semanas; sem 52:', [x for x in d if x[0] == 52][0], f'; kg huevo ave-día 18–100: {kg:.1f}')


if __name__ == '__main__':
    main()
