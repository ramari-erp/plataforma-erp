#!/usr/bin/env python3
"""Genera supabase/datos/0008_precios_y_proveedores.sql desde docs/compras/Reporte_de_Compras_2026.xlsx.

El reporte es el "Reporte de Compras por Proveedor" de CONTPAQi (ene–dic 2026, pesos): por proveedor, cada producto con
cantidad e importes del año. De ahí salen:
  1. El catálogo de proveedores (datos/0011; uno por clave_proveedor(), giro = lo que más se le compra).
  2. Precio de los artículos del almacén cuyo costo inicial era desconocido: precio promedio SIN IVA
     (Σ neto − descuento ÷ Σ cantidad) del producto equivalente del reporte. Solo los equivalentes claros (ver PRECIOS);
     los genéricos (balero, chumacera, arrancador, candado…) o con unidades dudosas quedan fuera hasta confirmarlos.
Repetible: proveedores por nombre normalizado; los precios solo llenan costos que siguen vacíos (null).
Va DESPUÉS de la migración 0039 (usa articulos.piezas_por_paquete).
"""
import re, collections, unicodedata
from pathlib import Path
import openpyxl

RAIZ = Path(__file__).resolve().parent.parent
ORIGEN = RAIZ / 'docs/compras/Reporte_de_Compras_2026.xlsx'
DESTINO = RAIZ / 'supabase/datos/0008_precios_y_proveedores.sql'
DESTINO_PROV = RAIZ / 'supabase/datos/0011_proveedores.sql'
# errores de dedo en el reporte: nombre malo -> nombre bueno
ALIAS_PROVEEDORES = {'PROTEINA LACTEAS PROLAC': 'PROTEINA LACTEA PROLAC SA DE CV'}
SUFIJO = re.compile(r'\s+(S\s?A\s?P\s?I|S\s?P\s?R|S\s?A|S\s?C|A\s?C|S|DE)(\s+DE)?(\s+(R\s?L|R\s?I|C\s?V|C))*(\s+DE\s+(C\s?V|C))?$')


def clave_proveedor(n):
    """Igual que clave_proveedor() de la migración 0043."""
    s = unicodedata.normalize('NFD', str(n).upper())
    s = ''.join(c for c in s if unicodedata.category(c) != 'Mn')
    s = re.sub(r'"[^"]*"?', ' ', s)
    s = re.sub(r'\((DOLARES|PESOS|USD|MXN)\)', ' ', s)
    s = re.sub(r'\s+', ' ', re.sub(r'[^A-Z0-9 ]', ' ', s)).strip()
    for _ in range(3):
        s2 = SUFIJO.sub('', s).strip()
        if s2 == s:
            break
        s = s2
    return s.replace(' ', '')

# artículo del almacén (código, o nombre si no tiene) -> (producto del reporte, factor, nota)
# precio = promedio del producto × factor
PRECIOS = {
    'AL0382': ('BALSAMO BLANCO 240 GRS', 1, ''),
    'AL0105': ('BALSAMO BLANCO 240 GRS', 1, ''),
    'AL0379': ('SUIGEN DONOBAN-10', 1, ''),
    'DIAMAL': ('DIAMAL. ROD CEREAL COSTAL 25KG', 1, 'precio por costal'),
    'AL0052': ('ECO-THERM POLVO', 1, ''),
    'AL0053': ('LINCO K 40% POLVO', 1, ''),
    'AL0157': ('LUTALYSE', 1, ''),
    'AL0156': ('DRAXXIN', 1, ''),
    'AL0152': ('GRIPORK', 1, ''),
    'AL0147': ('PORCILIS COLICLOS 25 DS', 1, ''),
    'AL0146': ('SUISCOX', 1, ''),
    'AL0145': ('PORCILIS PCV', 1, ''),
    'AL0144': ('CIRCUMVENT PCVM', 1, 'Circumvent = vacuna de circovirus de MSD'),
    'AL0143': ('ENTERISOL', 1, ''),
    'AL0141': ('CIRCOVAC 50ML', 1, ''),
    'AL0139': ('VACUNA CONTRA LA DIARREA EPIDEMICA PORCINA', 1, ''),
    'AL0140': ('COLLIPEN L.A', 1, ''),
    'AL0138': ('PORCILIS AR-T', 1, ''),
    'AL0137': ('PORCILIS ERY-PARVO+LEPTO', 1, ''),
    'AL0134': ('GENTATIL', 1, ''),
    'AL0132': ('DIBACGEN 250 ML', 1, ''),
    'AL0131': ('POTENCIL 250 ML', 1, ''),
    'AL0130': ('LINCOFLOR', 1, ''),
    'AL0084': ('LINCOESPECTINO 15%', 1, ''),
    'AL0129': ('CRAYON RAIDEX', 1, ''),
    'AL0128': ('CRAYON RAIDEX', 1, ''),
    'AL0127': ('CRAYON RAIDEX', 1, ''),
    'AL0057': ('AEROSOL RAIDEX', 1, ''),
    'AL0058': ('AEROSOL RAIDEX', 1, ''),
    'AL0056': ('AEROSOL RAIDEX', 1, ''),
    'AL0117': ('POLVO OPTICO C/ SULFX', 1, ''),
    'AL0113': ('HISTAFIN 100ML', 1, ''),
    'AL0112': ('SEBACICLINA 50 SOL. INY 500ML', 1, ''),
    'AL0111': ('FORTIUS L.A. 250 ML', 1, ''),
    'AL0099': ('BAMITOL UNGUENTO 200 GRS', 1, ''),
    'AL0097': ('TYLOSIN-200 INY 250 ML', 1, ''),
    'AL0098': ('AMOXIGEN 15% INY', 1, ''),
    'AL0096': ('ECO-FLOR PLUS INY', 1, ''),
    'AL0095': ('MEGLU-ZOO INY 250 ML', 1, ''),
    'AL0094': ('GENTA-ZOO 10%', 1, ''),
    'AL0093': ('AMOXIGEN 15% POLVO', 1, ''),
    'AL0092': ('ENROBROX 10% INY 250 ML', 1, ''),
    'AL0091': ('DIPIRIN-500 INY 250 ML', 1, ''),
    'AL0090': ('ECO-ENFLOX 10 INY 250ML', 1, ''),
    'AL0078': ('ECOX 5%', 1, ''),
    'AL0088': ('IVER-ZOO 1% INY 250 ML', 1, ''),
    'AL0087': ('OXITO-ZOO 20 UI/ML INY 100 ML', 1, ''),
    'AL0086': ('DEXA-ZOO 0.2% INY 100 ML', 1, ''),
    'AL0085': ('CEFTIO-ZOO PLUS INY 100 ML', 1, ''),
    'AL0080': ('ASUNTOL LIQ 1LT', 1, ''),
    'AL0081': ('TIAMULINA 20%', 1, ''),
    'AL0076': ('VETAZUL', 1, ''),
    'AL0061': ('HEMOTRAT 100 ML', 1, ''),
    'AL0071': ('HEPATONIC 100 ML', 1, ''),
    'AL0067': ('INSECRIN', 1, ''),
    'AL0068': ('TOPAZONE NF AEROSOL 400 ML', 1, ''),
    'AL0066': ('ECO-FLOR 30% INY 100ML', 1, ''),
    'AL0054': ('KARIMULINA 12.5% SOL', 1, ''),
    'AL0051': ('ELECTRO- ZOO', 1, ''),
    'AL0049': ('AMIDAN VITAMINADO 500ML', 1, ''),
    'AL0047': ('TILMICODES LQ', 1, ''),
    'AL0044': ('CLEAN DES', 1, ''),
    'AL0042': ('GLUTALAB REFORT 20 L', 1, ''),
    'AL0040': ('HIGACUR', 1, ''),
    'AL0038': ('SELKO ALPHA', 25, 'se compra por kg: 25 × precio por kg'),
    'AL0036': ('QUAT DES 20 LTS', 1, ''),
    'AL0034': ('EXPECTRIM CONCENTRADO', 1, ''),
    'AL0032': ('ECO-FLOR 10% ORAL DE 20 LTS', 1, ''),
    'AL0031': ('NORFLORDES 200 LQ', 1, 'garrafa de 20 L'),
    'AL0161': ('DERMOCLEEN DESINFECTANTE', 1, ''),
    'AL0043': ('GERMI-ZOO PLUS', 1, 'confirmado: misma presentación'),
    # agujas: caja de 100, en almacén salen por pieza
    'AL0104': ('AGUJA DESECHABLE C/100', 0.01, 'caja de 100 → precio por aguja'),
    'AL0118': ('AGUJA DESECHABLE C/100', 0.01, 'caja de 100 → precio por aguja'),
    'AL0119': ('AGUJA DESECHABLE C/100', 0.01, 'caja de 100 → precio por aguja'),
    'AL0121': ('AGUJA DESECHABLE C/100', 0.01, 'caja de 100 → precio por aguja'),
    # botas semiindustriales: son las "extra fuertes"
    **{f'AL0{n}': ('BOTAS EXTRAS FUERTES', 1, '') for n in range(162, 169)},
    'AL0372': ('ROMA DET 10K', 1, 'bolsa de 10 kg'),
    'AL0159': ('GEL LUBRICANTE', 1, ''),
    # ferretería: solo donde el producto es el mismo
    'AL0200': ('CINTA DE TEFLON', 1, ''),
    'AL0183': ('TRIANGULO P/AFILAR', 1, ''),
    'AL0178': ('RODILLERAS', 1, ''),
    'AL0179': ('ESTOPA', 1, ''),
    'AL0171': ('TRAPEADOR', 1, ''),
    'AL0169': ('ESCOBAS', 1, ''),
    'AL0170': ('ESCOBAS', 1, ''),
    'AL0195': ('SEGUETAS', 1, ''),
    'AL0218': ('PISTOLA METALICA', 1, ''),
    'AL0220': ('PALA', 1, ''),
    'AL0223': ('RODILLOS DE PINTAR', 1, ''),
    'AL0214': ('VALVULA DE FLOTADOR', 1, ''),
    'AL0023': ('ESLABON FUSIBLE DE ALTA TENSION', 1, ''),
    'AL0009': ('SOQUET DE HULE', 1, ''),
}

# artículos que se compran en paquete: código -> piezas por paquete
PAQUETES = {'AL0104': 100, 'AL0118': 100, 'AL0119': 100, 'AL0121': 100}

# precios que se quitan (vuelven a "sin costo") si quedaron con este valor de una versión anterior de este archivo
QUITAR = [('AL0041', 6200)]   # Fosfo Des 20 L: espera la siguiente factura

# prefijo del código CONTPAQi -> giro del proveedor
GIROS = {
    'MP': 'materia prima', 'MED': 'medicamento', 'VAC': 'medicamento', 'FAR': 'medicamento', 'JER': 'medicamento',
    'FER': 'ferretería', 'TUB': 'ferretería', 'CEM': 'ferretería', 'PIN': 'ferretería', 'ELEC': 'eléctrico', 'ELE': 'eléctrico',
    'TALL': 'taller y refacciones', 'REF': 'taller y refacciones', 'TA': 'taller y refacciones', 'ACE': 'taller y refacciones',
    'LLAN': 'taller y refacciones', 'PAPE': 'papelería', 'OFICINA': 'papelería', 'SER': 'servicios', 'MAN': 'servicios',
    'COM': 'combustible y fletes', 'GAS': 'combustible y fletes', 'AGR': 'agrícola', 'BERR': 'agrícola', 'GA': 'empaque',
    'AVES': 'equipo de aves', 'CERD': 'cerdos', 'GANADO': 'ganado', 'ABA': 'abarrotes y limpieza', 'MS': 'abarrotes y limpieza',
}


def leer():
    ws = openpyxl.load_workbook(ORIGEN, data_only=True).active
    filas, prov = [], None
    for r in ws.iter_rows(min_row=6, values_only=True):
        if r[0] == 'Proveedor:':
            continue
        if r[0] == 'Nombre:':
            prov = limpiar_proveedor(r[1])
            continue
        if r[0] and r[1] and isinstance(r[2], (int, float)):
            filas.append(dict(prov=prov, cod=str(r[0]).strip(), nom=str(r[1]).strip(), cant=r[2], nd=r[6] or 0))
    return filas


def limpiar_proveedor(n):
    n = re.sub(r'\s*\(?(DOLARES|PESOS)\)?\s*$', '', str(n).strip())
    return re.sub(r'\s+', ' ', n).strip()


def q(v):
    return 'null' if v is None else "'" + str(v).replace("'", "''") + "'"


def main():
    filas = leer()
    por_prod = collections.defaultdict(list)
    for f in filas:
        por_prod[f['nom']].append(f)

    precios = []
    for clave, (prod, factor, nota) in PRECIOS.items():
        ls = [f for f in por_prod[prod] if f['cant'] > 0 and f['nd'] > 0]
        if not ls:
            raise SystemExit(f'sin compras para {prod}')
        precio = round(sum(f['nd'] for f in ls) / sum(f['cant'] for f in ls) * factor, 4 if factor < 1 else 2)
        precios.append((clave, prod, precio))

    giros = collections.defaultdict(collections.Counter)
    for f in filas:
        m = re.match(r'[A-Z]+', f['cod'])
        g = GIROS.get(m.group(0) if m else '', 'otro')
        giros[f['prov']][g] += f['nd']
    # Proveedores: uno por clave (sin SA DE CV, acentos ni signos) + alias de errores de dedo; nombre más completo
    grupos = collections.defaultdict(list)
    for prov in giros:
        grupos[clave_proveedor(ALIAS_PROVEEDORES.get(prov, prov))].append(prov)
    provs = []
    for k, nombres in grupos.items():
        nombre = max(nombres, key=lambda n: (n not in ALIAS_PROVEEDORES, len(n)))
        giro = sum((giros[n] for n in nombres), collections.Counter()).most_common(1)[0][0]
        provs.append((nombre, giro))
    provs.sort()
    sql_prov = ['-- Generado por scripts/generar_precios_almacen.py desde docs/compras/Reporte_de_Compras_2026.xlsx. Repetible.',
                '-- Proveedores del reporte de compras de CONTPAQi: uno por clave_proveedor() (sin SA DE CV, acentos ni signos).',
                '-- Va después de la migración 0043. Al final junta los repetidos que ya hubiera.',
                'with datos (nombre, giro) as (values',
                ',\n'.join(f'  ({q(n)}, {q(g)})' for n, g in provs),
                ')',
                'insert into proveedores (nombre, giro)',
                'select d.nombre, d.giro from datos d',
                'where not exists (select 1 from proveedores p where clave_proveedor(p.nombre) = clave_proveedor(d.nombre));', '',
                '-- Errores de dedo del reporte: se juntan con el bueno']
    for malo, bueno in ALIAS_PROVEEDORES.items():
        sql_prov += [f"select fusionar_proveedores(b.id, array_agg(m.id)) from proveedores b, proveedores m",
                     f"where clave_proveedor(b.nombre) = clave_proveedor({q(bueno)}) and clave_proveedor(m.nombre) = clave_proveedor({q(malo)}) group by b.id;"]
    sql_prov += ['', 'select fusionar_proveedores_iguales();', '']
    DESTINO_PROV.write_text('\n'.join(sql_prov), encoding='utf-8')

    out = ['-- Generado por scripts/generar_precios_almacen.py desde docs/compras/Reporte_de_Compras_2026.xlsx. Repetible.',
           '-- (Los proveedores del reporte pasaron a datos/0011_proveedores.sql.)',
            '-- 2) Costo de los artículos del almacén que no tenían precio: promedio de compra 2026 sin IVA.',
            '--    Solo llena costos vacíos del inventario inicial; luego recalcula el kárdex de cada almacén tocado.',
            'with datos (clave, producto_compras, precio) as (values']
    out.append(',\n'.join(f'  ({q(c)}, {q(p)}, {v})' for c, p, v in precios))
    out += ['), arts as (',
            '  select a.id, d.precio from datos d',
            '  join articulos a on a.codigo = d.clave or (a.codigo is null and nombre_normalizado(a.nombre) = nombre_normalizado(d.clave))',
            ')',
            'update inventario_inicial_alm i set costo_unitario = arts.precio',
            'from arts where i.articulo_id = arts.id and i.costo_unitario is null;', '',
            '-- 3) Precios que se quitan (se ponen cuando llegue la siguiente factura).']
    for c, v in QUITAR:
        out += [f'update inventario_inicial_alm i set costo_unitario = null from articulos a',
                f'where a.id = i.articulo_id and a.codigo = {q(c)} and i.costo_unitario = {v};']
    out += ['', '-- 4) Piezas por paquete de lo que se compra en caja (en almacén salen por pieza).']
    for c, n in PAQUETES.items():
        out.append(f'update articulos set piezas_por_paquete = {n} where codigo = {q(c)} and piezas_por_paquete is null;')
    out += ['',
            "select sincronizar_alm('inicial', a.id) from almacenes a",
            'where exists (select 1 from inventario_inicial_alm i where i.almacen_id = a.id);', '']
    DESTINO.write_text('\n'.join(out), encoding='utf-8')
    print(f'{len(provs)} proveedores -> {DESTINO_PROV.relative_to(RAIZ)}; {len(precios)} precios -> {DESTINO.relative_to(RAIZ)}')
    for c, p, v in precios:
        print(f'  {c:8} {v:>10,.2f}  {p}')


if __name__ == '__main__':
    main()
