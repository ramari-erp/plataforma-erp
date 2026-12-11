#!/usr/bin/env python3
"""Razón social de cada empleado desde la hoja "HOJASPARAFIRMARNOMINA" del Excel de nómina de RH.

Uso: python3 -I scripts/generar_nomina_razones.py NOMINA.xlsx salida.sql
Columna D = clave de la razón social y su número ("HTO 30", "HBTO", "MRNT 5", "MARONT", "REAL 42"):
  HTO / HBTO → Carlos Humberto Martínez Ontiveros · MRNT / MARONT → Agropecuaria Maront · REAL → Pecuaria Real Victoria.
Con clave = dado de alta en esa razón social; la clave completa se guarda en las notas del empleado.
El empleado se busca por nombre (igual, o el nombre de la hoja contenido en el de la nómina si solo hay uno así).
Los números de empleado salen igual que en el arranque (generar_nomina_inicial.py). Trae datos personales: no se sube al repositorio.
"""
import sys, re, unicodedata, openpyxl

RAZON = {'HTO': 'carlos humberto', 'HBTO': 'carlos humberto', 'MRNT': 'maront', 'MARONT': 'maront', 'REAL': 'pecuaria real victoria'}

def norm(s):
    s = unicodedata.normalize('NFKD', str(s)).encode('ascii', 'ignore').decode().upper()
    return ' '.join(re.sub(r'[^A-Z ]', ' ', s).split())

def q(v):
    return 'null' if v is None or v == '' else "'" + str(v).replace("'", "''") + "'"

def main(entrada, salida):
    wb = openpyxl.load_workbook(entrada, data_only=True)
    filas = list(wb.worksheets[0].iter_rows(values_only=True))
    mayor = max((int(r[0]) for r in filas if isinstance(r[0], (int, float)) and len(r) > 1 and isinstance(r[1], str)), default=0)
    empleados, vistos = [], set()
    for r in filas:
        if isinstance(r[0], (int, float)) and len(r) > 1 and isinstance(r[1], str):
            n = int(r[0])
            if n in vistos: mayor += 1; n = mayor
            vistos.add(n)
            empleados.append((n, norm(r[1])))
    hoja = wb['HOJASPARAFIRMARNOMINA']
    out, sin, hechos = [], [], set()
    for r in hoja.iter_rows(max_col=6, values_only=True):
        if not (isinstance(r[0], (int, float)) and isinstance(r[1], str)) or r[1].strip().upper().startswith(('SALIDA', 'RECIBE', 'NOMBRE')): continue
        clave = ' '.join(str(r[3]).split()).upper() if r[3] else ''
        cod = re.split(r'[\s\d]', clave)[0] if clave else ''
        nombre = norm(r[1])
        iguales = [e for e in empleados if e[1] == nombre]
        if not iguales:
            t = set(nombre.split())
            iguales = [e for e in empleados if t <= set(e[1].split())]
        if len(iguales) != 1:
            sin.append(f'{r[1].strip()} ({clave or "sin clave"}){" — varios parecidos" if iguales else ""}'); continue
        n = iguales[0][0]
        if n in hechos: continue
        hechos.add(n)
        if cod in RAZON:
            out.append(f"update empleados set empresa_factura_id = (select id from empresas_factura where lower(nombre) like '%{RAZON[cod]}%' order by id limit 1), "
                       f"dado_alta = true, notas = trim(both ' ·' from coalesce(notas, '') || ' · Clave en la razón social: {clave}') "
                       f"where numero = {n} and (notas is null or notas not like '%Clave en la razón social%');")
    out.insert(0, f'-- Razón social de {len(out)} empleados (hoja HOJASPARAFIRMARNOMINA). Los demás quedan sin razón social (no dados de alta). Repetible.')
    if sin: out.append('-- No se encontraron en la nómina: ' + '; '.join(sin))
    open(salida, 'w', encoding='utf-8').write('\n'.join(out) + '\n')
    print(f'{len(out) - 1 - (1 if sin else 0)} con razón social; {len(hechos)} encontrados; no encontrados: {len(sin)}')
    for s in sin: print('  ', s)

if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2])
