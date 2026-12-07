#!/usr/bin/env python3
"""Lee el chat exportado de WhatsApp de la División Avícola (_chat.txt) y saca los reportes diarios:

  · Productividad de Durazno, Paraíso y Princesita: huevo por calidad (piezas), peso promedio (kg por caja de 360),
    mortalidad y total de aves.
  · Total en Bodega de producción de cada granja: cajas, conos (30 piezas) y resto por calidad.
  · Productividad Crianza La Red: semana de vida, peso del ave, alimento en tolvas (por casa), mortalidad, total de aves.

Uso como módulo (generar_aves_chat.py) o directo para revisar: python3 scripts/leer_chat_aves.py _chat.txt
La fecha de cada reporte es la que trae el texto; si el mes o el año vienen mal escritos se toma el más cercano antes del
mensaje (los reportes llegan 0–3 días después). Si hay dos reportes del mismo día y granja gana el último.
"""
import datetime as dt
import json
import re
import sys

MESES = {m: i + 1 for i, m in enumerate(['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto',
                                          'septiembre', 'octubre', 'noviembre', 'diciembre'])}
MESES.update({'setiembre': 9, 'sept': 9, 'sep': 9, 'ene': 1, 'feb': 2, 'mar': 3, 'abr': 4, 'may': 5, 'jun': 6, 'jul': 7,
               'ago': 8, 'oct': 10, 'nov': 11, 'dic': 12})
GRANJAS = {'durazno': 'Durazno', 'paraiso': 'Paraíso', 'paraíso': 'Paraíso', 'princesita': 'Princesita'}
CALIDADES = ['huevo_linea', 'huevo_semisucio', 'huevo_sucio', 'huevo_jumbo', 'huevo_roto', 'huevo_blando']
INICIO_MSJ = re.compile(r'^‎?\[(\d{2})/(\d{2})/(\d{2}), [^\]]+\] ([^:]+): (.*)$')


def limpiar(t):
    return t.replace('‎', '').replace(' ', ' ').replace('\xa0', ' ').replace('*', '')


def mensajes(ruta):
    actual = None
    with open(ruta, encoding='utf-8') as f:
        for linea in f:
            m = INICIO_MSJ.match(linea.rstrip('\n'))
            if m:
                if actual:
                    yield actual
                d, mes, a, quien, texto = m.groups()
                actual = {'fecha': dt.date(2000 + int(a), int(mes), int(d)), 'quien': quien.strip(), 'texto': texto}
            elif actual:
                actual['texto'] += '\n' + linea.rstrip('\n')
    if actual:
        yield actual


def fecha_reporte(texto, fecha_msj):
    """Día del reporte: el día escrito, con el mes/año que quede entre 0 y 6 días antes del mensaje."""
    t = texto.lower()
    m = re.search(r'(\d{1,2})\s*(?:de\s+)?(' + '|'.join(sorted(MESES, key=len, reverse=True)) + r')\b', t)
    if not m:
        return None
    dia, mes = int(m.group(1)), MESES[m.group(2)]
    candidatos = []
    for a in (fecha_msj.year, fecha_msj.year - 1):
        for mm in (mes, fecha_msj.month, (fecha_msj.month - 2) % 12 + 1):
            try:
                c = dt.date(a, mm, dia)
            except ValueError:
                continue
            if dt.timedelta(0) <= fecha_msj - c <= dt.timedelta(days=6):
                candidatos.append((0 if mm == mes else 1, fecha_msj - c, c))
    if not candidatos:
        return None
    f = min(candidatos)[2]
    # Si el día de la semana escrito no cuadra con la fecha (p. ej. "JUEVES 02" cuando el jueves fue 03), manda el día de la semana
    dias = ['lunes', 'martes', 'miercoles', 'jueves', 'viernes', 'sabado', 'domingo']
    sin_acento = t.replace('é', 'e').replace('á', 'a')
    escrito = next((i for i, d in enumerate(dias) if re.search(r'\b' + d + r'\b', sin_acento[:200])), None)
    if escrito is not None and f.weekday() != escrito:
        for k in (1, -1, 2, -2):
            c = f + dt.timedelta(days=k)
            if c.weekday() == escrito and dt.timedelta(0) <= fecha_msj - c <= dt.timedelta(days=6):
                return c
    return f


def numero(s):
    return int(round(float(s.replace(',', ''))))


def calidad_de(etiqueta):
    e = etiqueta.lower()
    if 'semi' in e:
        return 'huevo_semisucio'
    if re.search(r'l[ií]nea', e):
        return 'huevo_linea'
    if 'sucio' in e:
        return 'huevo_sucio'
    if 'jumbo' in e:
        return 'huevo_jumbo'
    if 'roto' in e:
        return 'huevo_roto'
    if 'blando' in e:
        return 'huevo_blando'
    return None


def granja_de(encabezado):
    e = encabezado.lower()
    for k, v in GRANJAS.items():
        if k in e:
            return v
    return None


def leer(ruta, desde=dt.date(2026, 1, 1)):
    postura, bodega, crianza, dudosos = {}, {}, {}, []
    for msj in mensajes(ruta):
        if msj['fecha'] < desde:
            continue
        t = limpiar(msj['texto'])
        primera = t.strip().split('\n')[0].lower()
        if primera.startswith('productividad') and 'crianza' in primera:
            f = fecha_reporte(t, msj['fecha'])
            if not f:
                dudosos.append(('crianza', msj['fecha'].isoformat(), t[:60])); continue
            r = {'fecha': f.isoformat()}
            if (m := re.search(r'semanas de vida\s*(\d+)', t, re.I)): r['semana'] = int(m.group(1))
            if (m := re.search(r'peso promedio del ave\s*:?\s*(\d+)', t, re.I)): r['peso_ave_g'] = int(m.group(1))
            if (m := re.search(r'([\d,]+)\s*aves\s+de\s+mortalidad', t, re.I)): r['mortalidad'] = numero(m.group(1))
            if (m := re.search(r'total de aves\s*:?\s*([\d,]+)', t, re.I)): r['aves'] = numero(m.group(1))
            if (m := re.search(r'sacrificad\w*\s*:?\s*([\d,]+)', t, re.I)): r['sacrificados'] = numero(m.group(1))
            tolvas = {}
            for m in re.finditer(r'casa\s*(\d)\s*([\d,]+)\s*kg\s*=\s*(\d+)\s*%', t, re.I):
                tolvas[int(m.group(1))] = (numero(m.group(2)), int(m.group(3)))
            if not tolvas and (m := re.search(r'tolvas\s*([\d,]+)\s*kg\s*=\s*(\d+)\s*%', t, re.I)):
                tolvas[0] = (numero(m.group(1)), int(m.group(2)))
            r['tolvas'] = tolvas
            crianza[f.isoformat()] = r
        elif primera.startswith('productividad'):
            g = granja_de(primera) or granja_de(t[:120])
            f = fecha_reporte(t, msj['fecha'])
            if not g or not f:
                dudosos.append(('postura', msj['fecha'].isoformat(), t[:60])); continue
            r = {'granja': g, 'fecha': f.isoformat()}
            for m in re.finditer(r'([^=]*?)=\s*([\d][\d,]*)(?!\s*%)', t):
                c = calidad_de(m.group(1).split('\n')[-1] + ' ' + m.group(1)[-60:])
                if c and c not in r:
                    r[c] = numero(m.group(2))
            if (m := re.search(r'peso promedio\s*:?\s*([\d.]+)', t, re.I)): r['kg_caja'] = float(m.group(1))
            if (m := re.search(r'([\d,]+)\s*aves\s+de\s+mortalidad', t, re.I)): r['mortalidad'] = numero(m.group(1))
            if (m := re.search(r'total (?:de )?aves\s*:?\s*([\d,]+)', t, re.I)): r['aves'] = numero(m.group(1))
            if all(c in r for c in CALIDADES):
                postura[(g, f.isoformat())] = r
            else:
                dudosos.append(('postura incompleta', f.isoformat(), g, [c for c in CALIDADES if c not in r]))
        elif primera.startswith('total en bodega'):
            g = granja_de(primera) or granja_de(t[:120])
            f = fecha_reporte(t, msj['fecha'])
            if not g or not f:
                dudosos.append(('bodega', msj['fecha'].isoformat(), t[:60])); continue
            r = {}
            for linea in t.split('\n')[1:]:
                c = calidad_de(linea)
                nums = [int(x) for x in re.findall(r'\d+', linea)]
                if c and len(nums) >= 2 and re.search(r'caj', linea, re.I):
                    r[c] = nums[0] * 360 + nums[1] * 30 + (nums[2] if len(nums) > 2 else 0)
            if len(r) == 6:
                bodega[(g, f.isoformat())] = r
            else:
                dudosos.append(('bodega incompleta', f.isoformat(), g, sorted(r)))
    return postura, bodega, crianza, dudosos


if __name__ == '__main__':
    p, b, c, d = leer(sys.argv[1])
    print(len(p), 'reportes de postura,', len(b), 'de bodega,', len(c), 'de crianza,', len(d), 'dudosos')
    for x in d[-15:]:
        print('  dudoso:', x)
    for k in sorted(p)[-3:]:
        print(k, json.dumps(p[k], ensure_ascii=False))
    for k in sorted(b)[-3:]:
        print('bodega', k, b[k])
    for k in sorted(c)[-2:]:
        print('crianza', c[k])
