// Escritor mínimo de Excel (.xlsx) sin librerías: un libro con varias hojas, encabezado en negritas, fila fija y filtros.
//   libroXlsx([{ nombre, filas: [{col: valor}] }]) → Blob
// Números quedan como números; fechas y textos como texto; listas se juntan con ", ". El .xlsx es un ZIP (sin comprimir).

const enc = new TextEncoder();
const xml = (s) => String(s).replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F]/g, '')
  .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
const col = (i) => { let s = ''; i += 1; while (i) { const m = (i - 1) % 26; s = String.fromCharCode(65 + m) + s; i = Math.floor((i - 1) / 26); } return s; };

function hoja(filas) {
  const cols = [];
  for (const f of filas) for (const k of Object.keys(f)) if (!cols.includes(k)) cols.push(k);
  const anchos = cols.map((c) => Math.min(60, Math.max(8, c.length + 2)));
  const celda = (v, ref, ci, enc0) => {
    if (v == null || v === '') return '';
    if (typeof v === 'number' && Number.isFinite(v)) { anchos[ci] = Math.max(anchos[ci], Math.min(20, String(v).length + 2)); return `<c r="${ref}"><v>${v}</v></c>`; }
    if (typeof v === 'boolean') return `<c r="${ref}" t="inlineStr"><is><t>${v ? 'sí' : 'no'}</t></is></c>`;
    const t = Array.isArray(v) ? v.join(', ') : typeof v === 'object' ? JSON.stringify(v) : String(v);
    anchos[ci] = Math.min(60, Math.max(anchos[ci], t.length + 2));
    return `<c r="${ref}"${enc0 ? ' s="1"' : ''} t="inlineStr"><is><t xml:space="preserve">${xml(t.slice(0, 32000))}</t></is></c>`;
  };
  const filasXml = [`<row r="1">${cols.map((c, i) => celda(c, `${col(i)}1`, i, true)).join('')}</row>`];
  filas.forEach((f, n) => filasXml.push(`<row r="${n + 2}">${cols.map((c, i) => celda(f[c], `${col(i)}${n + 2}`, i, false)).join('')}</row>`));
  const ultima = cols.length ? `${col(cols.length - 1)}${filas.length + 1}` : 'A1';
  return `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
<sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>
${cols.length ? `<cols>${anchos.map((w, i) => `<col min="${i + 1}" max="${i + 1}" width="${w}" customWidth="1"/>`).join('')}</cols>` : ''}
<sheetData>${cols.length ? filasXml.join('') : '<row r="1"><c r="A1" t="inlineStr"><is><t>Sin registros en el periodo</t></is></c></row>'}</sheetData>
${cols.length && filas.length ? `<autoFilter ref="A1:${ultima}"/>` : ''}
</worksheet>`;
}

// ---------- ZIP (método "store") ----------
const TABLA = (() => { const t = new Uint32Array(256); for (let n = 0; n < 256; n++) { let c = n; for (let k = 0; k < 8; k++) c = c & 1 ? 0xEDB88320 ^ (c >>> 1) : c >>> 1; t[n] = c >>> 0; } return t; })();
const crc32 = (b) => { let c = 0xFFFFFFFF; for (let i = 0; i < b.length; i++) c = TABLA[(c ^ b[i]) & 0xFF] ^ (c >>> 8); return (c ^ 0xFFFFFFFF) >>> 0; };
function zip(archivos) {
  const partes = [], central = []; let off = 0;
  for (const { nombre, datos } of archivos) {
    const n = enc.encode(nombre), crc = crc32(datos);
    const h = new DataView(new ArrayBuffer(30));
    h.setUint32(0, 0x04034b50, true); h.setUint16(4, 20, true); h.setUint16(6, 0x0800, true); h.setUint16(8, 0, true);
    h.setUint32(14, crc, true); h.setUint32(18, datos.length, true); h.setUint32(22, datos.length, true); h.setUint16(26, n.length, true);
    partes.push(new Uint8Array(h.buffer), n, datos);
    const c = new DataView(new ArrayBuffer(46));
    c.setUint32(0, 0x02014b50, true); c.setUint16(4, 20, true); c.setUint16(6, 20, true); c.setUint16(8, 0x0800, true);
    c.setUint32(16, crc, true); c.setUint32(20, datos.length, true); c.setUint32(24, datos.length, true); c.setUint16(28, n.length, true);
    c.setUint32(42, off, true);
    central.push(new Uint8Array(c.buffer), n);
    off += 30 + n.length + datos.length;
  }
  const tam = central.reduce((s, x) => s + x.length, 0);
  const fin = new DataView(new ArrayBuffer(22));
  fin.setUint32(0, 0x06054b50, true); fin.setUint16(8, archivos.length, true); fin.setUint16(10, archivos.length, true);
  fin.setUint32(12, tam, true); fin.setUint32(16, off, true);
  return new Blob([...partes, ...central, new Uint8Array(fin.buffer)], { type: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' });
}

export function nombreHoja(n, usados) {
  let s = String(n).replace(/[[\]:*?/\\]/g, ' ').replace(/\s+/g, ' ').slice(0, 31).trim() || 'Hoja';
  let k = 2; const base = s;
  while (usados.has(s.toLowerCase())) s = `${base.slice(0, 28)} ${k++}`;
  usados.add(s.toLowerCase());
  return s;
}

export function libroXlsx(hojas) {
  const usados = new Set();
  const hs = hojas.map((h) => ({ nombre: nombreHoja(h.nombre, usados), xml: hoja(h.filas || []) }));
  const a = (nombre, texto) => ({ nombre, datos: enc.encode(texto) });
  return zip([
    a('[Content_Types].xml', `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/>
<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>
${hs.map((_, i) => `<Override PartName="/xl/worksheets/sheet${i + 1}.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>`).join('')}</Types>`),
    a('_rels/.rels', `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>`),
    a('xl/workbook.xml', `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>
${hs.map((h, i) => `<sheet name="${xml(h.nombre)}" sheetId="${i + 1}" r:id="rId${i + 1}"/>`).join('')}</sheets></workbook>`),
    a('xl/_rels/workbook.xml.rels', `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">${hs.map((_, i) => `<Relationship Id="rId${i + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet${i + 1}.xml"/>`).join('')}
<Relationship Id="rId${hs.length + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>`),
    a('xl/styles.xml', `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><fonts count="2"><font><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="11"/><name val="Calibri"/></font></fonts>
<fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills><borders count="1"><border/></borders>
<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
<cellXfs count="2"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/></cellXfs><cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>`),
    ...hs.map((h, i) => a(`xl/worksheets/sheet${i + 1}.xml`, h.xml)),
  ]);
}
