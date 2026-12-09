// Lee el XML de una factura del SAT (CFDI 3.3 o 4.0) en el navegador y devuelve lo que se necesita para la compra.
const num = (v) => (v == null || v === '' ? null : Number(v));

export function leerCfdi(texto) {
  const doc = new DOMParser().parseFromString(texto, 'application/xml');
  if (doc.getElementsByTagName('parsererror').length) throw new Error('El archivo no es un XML válido.');
  const uno = (nombre) => doc.getElementsByTagNameNS('*', nombre)[0] || null;
  const comp = uno('Comprobante');
  if (!comp) throw new Error('El XML no es una factura del SAT (no trae Comprobante).');
  const a = (el, n) => el?.getAttribute(n) ?? null;
  const emisor = uno('Emisor'), receptor = uno('Receptor'), timbre = uno('TimbreFiscalDigital');
  const conceptos = [...doc.getElementsByTagNameNS('*', 'Concepto')].map((c) => {
    const traslados = [...c.getElementsByTagNameNS('*', 'Traslado')];
    const iva = traslados.find((t) => a(t, 'Impuesto') === '002');
    const importe = num(a(c, 'Importe')) || 0, descuento = num(a(c, 'Descuento')) || 0, cantidad = num(a(c, 'Cantidad')) || 1;
    return {
      descripcion: (a(c, 'Descripcion') || '').trim(), cantidad,
      unidad: a(c, 'Unidad') || a(c, 'ClaveUnidad') || '',
      // precio sin IVA ya con su descuento
      precio: Math.round(((importe - descuento) / cantidad) * 10000) / 10000,
      lleva_iva: !!iva && Number(a(iva, 'TasaOCuota') || 0) > 0,
      base: importe - descuento,
    };
  });
  const ivaTotal = [...doc.getElementsByTagNameNS('*', 'Traslado')]
    .filter((t) => a(t, 'Impuesto') === '002' && t.parentNode?.parentNode?.localName === 'Impuestos' && t.parentNode.parentNode.parentNode === comp)
    .reduce((s, t) => s + (num(a(t, 'Importe')) || 0), 0);
  // Retenciones del comprobante (IVA 002, ISR 001) → porcentaje sobre su base
  const retenido = (imp) => [...doc.getElementsByTagNameNS('*', 'Retencion')]
    .filter((t) => a(t, 'Impuesto') === imp && t.parentNode?.parentNode?.localName === 'Impuestos' && t.parentNode.parentNode.parentNode === comp)
    .reduce((s, t) => s + (num(a(t, 'Importe')) || 0), 0);
  const baseIva = conceptos.filter((k) => k.lleva_iva).reduce((s, k) => s + k.base, 0);
  const baseTotal = conceptos.reduce((s, k) => s + k.base, 0);
  const pct = (monto, base) => (monto && base ? Math.round((monto / base) * 100 * 1e6) / 1e6 : 0);
  const retIva = retenido('002'), retIsr = retenido('001');
  return {
    ret_iva: retIva, ret_isr: retIsr, ret_iva_pct: pct(retIva, baseIva), ret_isr_pct: pct(retIsr, baseTotal),
    version: a(comp, 'Version'), serie: a(comp, 'Serie'), folio: a(comp, 'Folio'), uuid: a(timbre, 'UUID')?.toUpperCase() || null,
    fecha: (a(comp, 'Fecha') || '').slice(0, 10), moneda: a(comp, 'Moneda') === 'USD' ? 'USD' : 'MXN', tipo_cambio: num(a(comp, 'TipoCambio')),
    subtotal: num(a(comp, 'SubTotal')), descuento: num(a(comp, 'Descuento')) || 0, iva: Math.round(ivaTotal * 100) / 100, total: num(a(comp, 'Total')),
    tipo: a(comp, 'TipoDeComprobante'),
    emisor: { rfc: a(emisor, 'Rfc'), nombre: a(emisor, 'Nombre') },
    receptor: { rfc: a(receptor, 'Rfc'), nombre: a(receptor, 'Nombre') },
    conceptos,
  };
}
