#!/usr/bin/env python3
"""Genera el SQL de arranque de nómina (grupos y empleados) desde el Excel de nómina semanal de RH.

Uso: python3 -I scripts/generar_nomina_inicial.py NOMINA.xlsx salida.sql
Toma la PRIMERA hoja (una semana): cada bloque "NOMINA …" trae el nombre del grupo en el renglón siguiente.
Empleado = renglón con número en la columna A y nombre en la B. Sueldo semanal = IMPORTE (si falta, SALARIO × 7);
INFONAVIT y TARJETA de esa semana: tarjeta → fiscal_modo 'monto' con ese importe, sin tarjeta → 'nada'.
El SQL es repetible: no cambia grupos ni empleados que ya existan (por nombre de grupo y número de empleado).
El archivo trae sueldos: no se sube al repositorio, se corre una vez en el SQL Editor.
"""
import sys, openpyxl

# Grupo → (destino, granja, área, etiqueta). Lo que no esté aquí queda como gasto general de la empresa.
DESTINOS = {
    'RAMARI': ('granja', 'Ramari', None, None),
    'TALLER RAMARI': ('granja', 'Ramari', 'taller', None),
    'OFICINA': ('granja', 'Ramari', 'oficina', None),
    'PALENQUE': ('granja', 'Palenque', 'cerdos', None),
    'RODADERO SECCION 1': ('granja', 'Rodadero', None, None),
    'SAN PABLO GANADO': ('granja', 'San Pablo', 'ganado', None),
    'JOSEFINO': ('granja', 'Josefino', 'aves', None),
    'CHOFERES Y MAQUINARIA': ('granja', 'Ramari', 'taller', 'choferes'),
    'LIMPIEZA ENGORDAS': ('granja', 'Ramari', None, None),
    'TALLER DE SOLDADURA': ('granja', 'Ramari', 'taller', 'soldadura'),
    'PLANTA DE ALIMENTO MEZQUITE': ('planta', None, None, None),
    'MEZCAL': ('actividad', None, 'agricultura', 'mezcal'),
    'BELLA VISTA': ('granja', 'Bellavista', 'berries', None),
    'DURAZNO AVES': ('granja', 'Durazno', 'aves', None),
    'PRINCESITA': ('granja', 'Princesita', 'aves', None),
    'VACUNADORAS': ('actividad', None, 'aves', 'vacunadoras'),
    'LA RED MATERNIDADES': ('granja', 'La Red', 'cerdos', None),
    'LA RED ENGORDAS': ('granja', 'La Red', 'cerdos', None),
    'LA RED CASETAS VACUNADORAS': ('granja', 'La Red', 'aves', 'vacunadoras'),
    'VARIOS': ('granja', 'La Red', None, None),
    'SAN PABLO CERDOS': ('granja', 'San Pablo', 'cerdos', None),
    'CHOFERES PLANTA DE ALIMENTO MEZQUITE': ('planta', None, None, 'choferes'),
    'DURAZNO CERDOS': ('granja', 'Durazno', 'cerdos', None),
    'PARAISO AVES': ('granja', 'Paraíso', 'aves', None),
    'LA RED GESTACION': ('granja', 'La Red', 'cerdos', None),
    # MANTENIMIENTO Y LIMPIEZA: sin granja conocida → general de la empresa (se cambia en Nómina → Grupos)
}

def q(v):
    return 'null' if v is None or v == '' else "'" + str(v).replace("'", "''") + "'"

def num(v):
    return v if isinstance(v, (int, float)) else None

def main(entrada, salida):
    ws = openpyxl.load_workbook(entrada, data_only=True).worksheets[0]
    filas = list(ws.iter_rows(values_only=True))
    grupos, empleados, grupo = [], [], None
    mayor = max((int(r[0]) for r in filas if isinstance(r[0], (int, float)) and len(r) > 1 and isinstance(r[1], str)), default=0)
    usados = set()
    for i, r in enumerate(filas):
        a, b = r[0], r[1] if len(r) > 1 else None
        if isinstance(a, str) and a.strip().upper().startswith('NOMINA') and i + 1 < len(filas):
            g = filas[i + 1]
            grupo = str(g[0] or g[1] or '').strip().upper()
            if grupo and grupo not in grupos: grupos.append(grupo)
            continue
        if isinstance(a, str) and len(r) > 19 and str(r[19] or '').strip().upper() == 'SEMANA':   # sub-bloque (VARIOS)
            grupo = a.strip().upper()
            if grupo not in grupos: grupos.append(grupo)
            continue
        if isinstance(a, (int, float)) and isinstance(b, str) and grupo:
            sueldo = num(r[5]) if num(r[5]) else round((num(r[4]) or 0) * 7, 2)
            tarjeta = num(r[18]) if len(r) > 18 else None
            numero, nota = int(a), None
            if numero in usados:            # el Excel repite números: el segundo recibe uno nuevo (después del más alto)
                mayor += 1; nota = f'Número repetido en el Excel ({numero}); se le dio el {mayor}'; numero = mayor
            usados.add(numero)
            empleados.append(dict(numero=numero, nombre=' '.join(b.split()).upper(), puesto=(str(r[2]).strip().upper() if isinstance(r[2], str) else None),
                                  grupo=grupo, sueldo=sueldo or 0, infonavit=num(r[17]) or 0, tarjeta=tarjeta, nota=nota,
                                  por_dia=num(r[3]) is None))
    out = ['-- Arranque de nómina: grupos y empleados desde ' + entrada.split('/')[-1] + ' (hoja "' + ws.title + '").',
           '-- Repetible: no cambia lo que ya exista. NO subir al repositorio (trae sueldos).', '']
    for n, g in enumerate(grupos, 1):
        d, granja, area, etiqueta = DESTINOS.get(g, ('general', None, None, None))
        out.append(f"insert into grupos_nomina (nombre, destino, granja_id, area, etiqueta, orden) "
                   f"select {q(g)}, {q(d)}, {f'(select id from granjas where nombre = {q(granja)})' if granja else 'null'}, "
                   f"{q(area) + '::area_productiva' if area else 'null'}, {q(etiqueta)}, {n} "
                   f"where not exists (select 1 from grupos_nomina where nombre = {q(g)});")
    out.append('')
    vistos = set()
    for e in empleados:
        if e['numero'] in vistos: continue
        vistos.add(e['numero'])
        modo, monto = ('monto', e['tarjeta']) if e['tarjeta'] else ('nada', None)
        nota = e['nota'] or ('Sin sueldo fijo (por hora, destajo o cargadas): todo va en extras' if e['por_dia'] else None)
        out.append(f"insert into empleados (numero, nombre, puesto, grupo_id, salario_semanal, fiscal_modo, fiscal_monto, infonavit_semanal, fecha_alta, notas) "
                   f"select {e['numero']}, {q(e['nombre'])}, {q(e['puesto'])}, (select id from grupos_nomina where nombre = {q(e['grupo'])}), "
                   f"{e['sueldo']}, '{modo}', {monto if monto is not None else 'null'}, {e['infonavit']}, '2026-01-01', {q(nota)} "
                   f"where not exists (select 1 from empleados where numero = {e['numero']});")
    out.append(f"\n-- {len(grupos)} grupos, {len(vistos)} empleados.")
    open(salida, 'w', encoding='utf-8').write('\n'.join(out) + '\n')
    print(f'{len(grupos)} grupos, {len(vistos)} empleados → {salida}')
    for e in empleados:
        if e['nota']: print('  ', e['nombre'], '·', e['nota'])
    sin = [g for g in grupos if g not in DESTINOS]
    if sin: print('Grupos sin destino (quedan como generales):', ', '.join(sin))

if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2])
