#!/usr/bin/env python3
"""Genera supabase/datos/0010_productos_compra.sql: catálogo de productos de compra desde el reporte de CONTPAQi
(docs/compras/Reporte_de_Compras_2026.xlsx). Un producto por nombre (sin acentos ni signos repetidos); código de CONTPAQi;
unidad más usada; rubro del formato de costos deducido por el prefijo del código (y palabras clave); null = se elige al comprar.
Repetible: no duplica por código ni por nombre. Va después de la migración 0042.
"""
import re, unicodedata, collections
from pathlib import Path
import openpyxl

RAIZ = Path(__file__).resolve().parent.parent
ORIGEN = RAIZ / 'docs/compras/Reporte_de_Compras_2026.xlsx'
DESTINO = RAIZ / 'supabase/datos/0010_productos_compra.sql'
UNIDADES = {'PZA': 'pieza', 'KGM': 'kg', 'LTR': 'litro', 'SER': 'servicio'}
PREFIJOS = {'MP': 'materia prima', 'MED': 'medicamento', 'FAR': 'medicamento', 'JER': 'material veterinario', 'VAC': 'vacuna',
            'FER': 'mantenimiento', 'TUB': 'mantenimiento', 'CEM': 'mantenimiento', 'PIN': 'mantenimiento', 'ELEC': 'mantenimiento',
            'ELE': 'mantenimiento', 'REF': 'mantenimiento', 'TALL': 'mantenimiento', 'TA': 'mantenimiento', 'LLAN': 'mantenimiento',
            'ACE': 'mantenimiento', 'MAN': 'mantenimiento', 'PAPE': 'papelería', 'OFICINA': 'papelería', 'GAS': 'gas', 'GANADO': 'animales'}
PALABRAS = [('FLETE', 'fletes'), ('COMBUSTIBLE', 'combustible'), ('DIESEL', 'combustible'), ('GASOLINA', 'combustible'),
            ('CAJAS 360', 'empaque'), ('SEPARADOR', 'empaque'), ('CONO', 'empaque'), ('ANALISIS', 'laboratorio'), ('ELISA', 'laboratorio'),
            ('UNIFORME', 'uniformes'), ('BOTA', 'uniformes'), ('DESINFECT', 'detergentes y desinfectantes'), ('JABON', 'detergentes y desinfectantes')]


def clave(s):
    s = unicodedata.normalize('NFD', str(s).upper())
    s = ''.join(c for c in s if unicodedata.category(c) != 'Mn')
    return re.sub(r'[^A-Z0-9]', '', s)


def q(v):
    return 'null' if v is None else "'" + str(v).replace("'", "''") + "'"


def main():
    ws = openpyxl.load_workbook(ORIGEN, data_only=True).active
    prods = collections.OrderedDict()
    for r in ws.iter_rows(min_row=6, values_only=True):
        if not (r[0] and r[1] and isinstance(r[2], (int, float))) or r[0] in ('Proveedor:', 'Nombre:'):
            continue
        cod, nom = str(r[0]).strip(), re.sub(r'\s+', ' ', str(r[1]).strip().upper())
        if not clave(nom) or nom in ('GASTO X',):
            continue
        p = prods.setdefault(clave(nom), {'codigo': cod, 'nombre': nom, 'unidades': collections.Counter()})
        if r[3]:
            p['unidades'][UNIDADES.get(r[3], r[3].lower())] += 1
    codigos = set()
    filas = []
    for p in prods.values():
        if p['codigo'] in codigos:
            p['codigo'] = None
        codigos.add(p['codigo'])
        pref = re.match(r'[A-Z]+', p['codigo'] or '')
        rubro = next((r for w, r in PALABRAS if w in p['nombre']), None) or PREFIJOS.get(pref.group(0) if pref else '')
        unidad = p['unidades'].most_common(1)[0][0] if p['unidades'] else None
        filas.append((p['codigo'], p['nombre'], unidad, rubro))
    out = ['-- Generado por scripts/generar_productos_compra.py desde el reporte de compras de CONTPAQi. Repetible.',
           'with datos (codigo, nombre, unidad, rubro) as (values',
           ',\n'.join(f'  ({q(c)}, {q(n)}, {q(u)}, {q(r)})' for c, n, u, r in filas),
           ')',
           'insert into productos_compra (codigo, nombre, unidad, rubro)',
           'select d.codigo, d.nombre, d.unidad, d.rubro from datos d',
           'where not exists (select 1 from productos_compra p where (d.codigo is not null and p.codigo = d.codigo)',
           '                  or nombre_normalizado(p.nombre) = nombre_normalizado(d.nombre));', '']
    DESTINO.write_text('\n'.join(out), encoding='utf-8')
    con = sum(1 for f in filas if f[3])
    print(f'{len(filas)} productos ({con} con rubro) -> {DESTINO.relative_to(RAIZ)}')


if __name__ == '__main__':
    main()
