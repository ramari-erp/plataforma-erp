#!/usr/bin/env python3
"""Genera supabase/datos/0003_articulos_almacen.sql desde docs/almacen/Listado_de_Articulos_almacen.xlsx.

Carga el catálogo de artículos (código, nombre, categoría deducida por palabras clave, unidad) y el inventario de
arranque del ALMACÉN CENTRAL (existencias y precio; precio 0 = costo desconocido, lo fija la primera entrada).
Existencias negativas o el renglón 'VARIOS' no entran al arranque. Repetible: actualiza por código o nombre.
"""
import re, sys, unicodedata
from pathlib import Path
import openpyxl

RAIZ = Path(__file__).resolve().parent.parent
ORIGEN = RAIZ / 'docs/almacen/Listado_de_Articulos_almacen.xlsx'
DESTINO = RAIZ / 'supabase/datos/0003_articulos_almacen.sql'

REGLAS = [  # (categoría, palabras) — la primera que coincide gana
    ('vacuna', ['VACUNA', 'PORCILIS', 'SUISENG', 'GRIPORK', 'BACTERINA', 'BOVIMUNE', 'INNOVAC', 'BRUCELOSIS', 'SUISCOX', 'ENTERISOL',
                'CIRCOVAC', 'SUIGEN', 'COLLIPEN', 'CIRCUVIRUS']),
    ('material veterinario', ['JERINGA', 'AGUJA', 'GUANTE OBST', 'GUANTES DE LATEX', 'GUANTE NITRILO', 'BISTURI', 'SUTURA', 'TUBOS DE RECOLEC',
                              'PIPETA', 'MARCADOR ANIMALES', 'RAIDEX', 'GEL LUBRICANTE', 'LIMPIADORES CHEQUEO', 'CORDÓN', 'CORDON',
                              'LEIKOPLAST', 'GREINER', 'DERMASTEEL', 'TOALLAS MOCAMBO']),
    ('limpieza y desinfección', ['DESINFECT', 'GERMI', 'CLEAN DES', 'GLUTALAB', 'FOSFO DES', 'QUAT DES', 'CORPODES', 'ACTIYODO', 'JABON',
                                 'DERMO CLEEN', 'TRAPEADOR', 'ESCOBA', 'CEPILLO', 'PRESTO', 'POLVO SECANTE', 'ESTOPA', 'TOALLAS', 'HIGACUR', 'SELKO']),
    ('equipo de protección', ['BOTA', 'OREJERA', 'RODILLERA', 'GUANTE']),
    ('eléctrico', ['ENCHUFE', 'INTERRUPTOR', 'SWITCH', 'FUSIBLE', 'PORTALAMPARA', 'ARRANCADOR', 'CONECTOR DE PARED', 'PLACA', 'PINZAS PEQUEÑAS DE CORRIENTE',
                   'CANOA']),
    ('refacción', ['RODAMIENTO', 'CHUMASERA', 'VALVULA', 'BOQUILLA', 'INYECTOR DE GRASA']),
    ('combustible y lubricante', ['ACEITE', 'GRASA']),
    ('herramienta', ['PALA', 'DISCO', 'SEGUETA', 'PISTOLA', 'RODILLO', 'BARILLA', 'TRIANGULO']),
    ('ferretería', ['CLAVO', 'GRAPA', 'TUBO', 'CINTA', 'TEFLON', 'CHAPA', 'CANDADO', 'CONEXIÓN', 'CONEXION', 'COPLE', 'T DE', 'CEMENTO',
                    'LLAVE', 'CONECTOR DE MANGERA', 'TINTURA', 'GANCHO']),
]
UNIDADES = [(r'\b(\d+(\.\d+)?)\s*(L|LT|LTS)\b', 'garrafa'), (r'\b(\d+)\s*KG\b', 'bulto'), (r'\bML\b|\d+ML\b|\d+\s*ml\b', 'frasco')]

def categoria(nombre):
    n = nombre.upper()
    for cat, palabras in REGLAS:
        if any(p in n for p in palabras):
            return cat
    return 'medicamento'   # el resto de la lista son medicamentos y vitaminas

def unidad(nombre, cat):
    if cat in ('medicamento', 'vacuna'):
        n = nombre.upper()
        if re.search(r'\d+\s*(L|LT|LTS)\b', n): return 'garrafa'
        if re.search(r'\d+\s*KG\b', n): return 'bulto'
        if re.search(r'\d+\s*(ML|G|GR|GM)\b', n, re.I): return 'frasco'
        return 'frasco'
    if cat == 'limpieza y desinfección' and re.search(r'\d+\s*(L|LT|LTS|KG)\b', nombre.upper()): return 'garrafa'
    return 'pieza'

def q(v):
    return 'null' if v is None else "'" + str(v).replace("'", "''") + "'"

def main():
    ws = openpyxl.load_workbook(ORIGEN, data_only=True).active
    filas, vistos = [], set()
    for idd, codigo, desc, exist, precio in ws.iter_rows(min_row=2, values_only=True):
        if not desc or str(codigo) == '000000':
            continue
        nombre = re.sub(r'\s+', ' ', str(desc).strip().upper())
        clave = unicodedata.normalize('NFKD', nombre).encode('ascii', 'ignore').decode()
        if clave in vistos:
            print('repetido, se omite:', nombre, file=sys.stderr); continue
        vistos.add(clave)
        cat = categoria(nombre)
        filas.append((codigo, nombre, cat, unidad(nombre, cat), exist or 0, precio or 0))
    valores = ',\n  '.join(f"({q(c)}, {q(n)}, {q(cat)}, {q(u)}, {float(e)}, {float(p) if p else 'null'})" for c, n, cat, u, e, p in filas)
    sql = f"""-- GENERADO por scripts/generar_articulos.py desde docs/almacen/Listado_de_Articulos_almacen.xlsx — no editar a mano.
-- Catálogo de artículos de almacén ({len(filas)}) e inventario de arranque del ALMACÉN CENTRAL. Repetible.
-- Precio vacío = costo desconocido: el promedio toma el precio de la primera entrada. Existencias negativas no entran.

with datos (codigo, nombre, categoria, unidad, existencia, precio) as (values
  {valores}
), nuevos as (
  insert into articulos (codigo, nombre, categoria, unidad, revisado)
  select d.codigo, d.nombre, d.categoria, d.unidad, true from datos d
  where not exists (select 1 from articulos a where (d.codigo is not null and a.codigo = d.codigo)
                                                  or nombre_normalizado(a.nombre) = nombre_normalizado(d.nombre))
  returning id
)
select count(*) as articulos_nuevos from nuevos;

with datos (codigo, nombre, existencia, precio) as (values
  {',\n  '.join(f"({q(c)}, {q(n)}, {float(e)}, {float(p) if p else 'null'})" for c, n, cat, u, e, p in filas)}
)
insert into inventario_inicial_alm (almacen_id, articulo_id, fecha, cantidad, costo_unitario)
select (select id from almacenes where nombre = 'ALMACÉN CENTRAL'), a.id, current_date, d.existencia, d.precio
from datos d join articulos a on (d.codigo is not null and a.codigo = d.codigo) or (d.codigo is null and nombre_normalizado(a.nombre) = nombre_normalizado(d.nombre))
where d.existencia > 0
on conflict (almacen_id, articulo_id) do update set cantidad = excluded.cantidad, costo_unitario = excluded.costo_unitario;

select sincronizar_alm('inicial', (select id from almacenes where nombre = 'ALMACÉN CENTRAL'));
"""
    DESTINO.write_text(sql)
    from collections import Counter
    print(f'{DESTINO.relative_to(RAIZ)}: {len(filas)} artículos', Counter(f[2] for f in filas))

main()
