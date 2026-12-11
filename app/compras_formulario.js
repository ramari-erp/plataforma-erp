// Compras → formulario de compra: XML del SAT, proveedor, razón social, destino, renglones con IVA, facturas y pago.
import { api } from './api.js';
import { esc, fmt, hoy, aviso } from './ui.js';
import { normalizar } from './materias.js';
import { leerCfdi } from './cfdi.js';
import { autocompletar, exacto } from './buscador.js';
import { AREAS } from './almacen_comun.js';
import { RUBROS, DESTINOS, FORMAS } from './compras.js';

const radios = (nombre, lista, valor) => lista.map(([v, n]) => `<label><input type="radio" name="${nombre}" value="${v}" ${v === valor ? 'checked' : ''}> ${esc(n)}</label>`).join('');
const opciones = (lista, valor, vacio = '') => `${vacio ? `<option value="">${esc(vacio)}</option>` : ''}${lista.map(([v, n]) => `<option value="${esc(v)}" ${String(v) === String(valor ?? '') ? 'selected' : ''}>${esc(n)}</option>`).join('')}`;

// ctx: catálogos (proveedores, empresas, cuentas, almacenes, granjas, articulos, contratos, parvadas). compra: para editar.
export function formularioCompra(zona, ctx, { compra = null, detalle = null, alGuardar = () => {} } = {}) {
  const recibida = (detalle?.renglones || []).some((r) => Number(r.cantidad_recibida) > 0);
  let facturas = (detalle?.facturas || []).map((f) => ({ ...f }));
  const c = compra || { fecha: hoy(), moneda: 'MXN', destino: 'almacen', forma_pago: 'credito', entrega: 'llego',
    almacen_id: ctx.almacenes.find((a) => !a.granja_id)?.id };
  zona.innerHTML = `<form class="formulario tarjeta" id="form-compra">
    <div class="encabezado-seccion"><h2>${compra ? `Compra #${compra.id}` : 'Nueva compra'}</h2>
      <label class="boton boton-chico">Leer XML de la factura<input type="file" accept=".xml,text/xml,application/xml" data-xml hidden></label></div>
    <p class="nota">Con el XML del SAT se llenan solos el proveedor, la razón social, los conceptos, el IVA y el total. Pídeselo siempre al proveedor.</p>
    <div class="rejilla">
      <label>Fecha<input type="date" name="fecha" value="${c.fecha}" max="${hoy()}" required></label>
      <label class="ancho2">Proveedor<input name="proveedor" list="dl-proveedores" value="${esc(c.proveedor || '')}" required placeholder="Escribe o elige; si es nuevo se da de alta"></label>
      <label>RFC del proveedor<input name="proveedor_rfc" value="${esc(c.proveedor_rfc || '')}" maxlength="13"></label>
      <label>Razón social que compra<select name="empresa_factura_id">${opciones(ctx.empresas.map((e) => [e.id, e.nombre]), c.empresa_factura_id, 'Elige…')}</select></label>
      <label>Moneda<select name="moneda">${opciones([['MXN', 'Pesos'], ['USD', 'Dólares']], c.moneda)}</select></label>
      <label class="solo-usd">Tipo de cambio<input type="number" name="tipo_cambio" step="0.0001" min="0" value="${c.tipo_cambio ?? ''}"></label>
    </div>
    <datalist id="dl-proveedores">${ctx.proveedores.map((p) => `<option value="${esc(p.nombre)}">`).join('')}</datalist>
    <fieldset class="margen-arriba"><legend>¿A dónde va?</legend>
      <div class="selector-modo">${DESTINOS.map(([v, n]) => `<label><input type="radio" name="destino" value="${v}" ${c.destino === v ? 'checked' : ''} ${recibida ? 'disabled' : ''}> ${n}</label>`).join('')}</div>
      <div class="rejilla">
        <label class="d-almacen">Almacén<select name="almacen_id">${opciones(ctx.almacenes.map((a) => [a.id, a.nombre]), c.almacen_id, ctx.almacenes.length ? undefined : 'No hay almacenes que puedas ver')}</select></label>
        <label class="d-granja">Granja<select name="granja_id">${opciones(ctx.granjas.map((g) => [g.id, g.nombre]), c.granja_id, 'Elige…')}</select></label>
        <label class="d-granja">Área<select name="area">${opciones(AREAS, c.area || '')}</select></label>
        <label class="d-granja d-pollita">Pollita para la parvada<select name="lote_id">${opciones(ctx.parvadas.map((p) => [p.lote_id, `${p.codigo} (${p.granja || ''})`]), c.lote_id, 'No es pollita')}</select></label>
        <label class="ancho2">Contrato<select name="contrato_id">${opciones(ctx.contratos.filter((k) => !k.cerrado || k.id === c.contrato_id).map((k) => [k.id, `${k.proveedor} · ${k.descripcion}`]), c.contrato_id, 'Sin contrato')}</select></label>
      </div>
      <p class="nota d-almacen">El almacén la verá en "Por llegar" y la confirma al recibirla; ahí entra al inventario con su costo sin IVA.</p>
      <div class="selector-modo d-llega"><span>¿Ya llegó?</span>
        ${radios('entrega', [['llego', 'Sí, ya llegó'], ['por_llegar', 'Todavía no'], ['no_aplica', 'Es un servicio']], c.entrega === 'parcial' ? 'llego' : c.entrega)}</div>
    </fieldset>
    <h3>Qué se compró <small>precio sin IVA</small></h3>
    ${recibida ? '<p class="caja caja-info">El almacén ya recibió parte de esta compra: sus artículos ya no se cambian aquí.</p>' : ''}
    <p class="nota">Escribe parte del nombre o el código y elige de la lista. Si de verdad no existe, usa "+ Agregar como nuevo" al final de la lista.</p>
    <div class="tabla-scroll"><table class="tabla-captura" id="renglones-compra"><thead><tr><th>Concepto o artículo</th><th class="no-almacen">Rubro</th>
      <th class="num">Cantidad</th><th>Unidad</th><th class="num solo-almacen">Piezas por paquete</th><th class="num">Precio</th><th>IVA 16 %</th><th class="num">Importe</th><th></th></tr></thead><tbody></tbody>
      <tfoot><tr><td colspan="9" class="num" id="totales-compra"></td></tr></tfoot></table></div>
    <p class="nota d-almacen">En almacén todo sale por pieza: si se compra en paquete (caja de 100 agujas), escribe los paquetes, el precio del paquete y cuántas piezas trae. Al recibir entran las piezas a su costo por pieza.</p>
    ${recibida ? '' : '<button type="button" class="boton boton-chico" data-mas>+ Otro renglón</button>'}
    <fieldset class="margen-arriba"><legend>Descuento y retenciones <small>(si la factura los trae)</small></legend>
      <div class="rejilla">
        <label>Descuento en la factura %<input type="number" name="descuento_pct" min="0" max="99" step="any" value="${Number(c.descuento_pct) || ''}" placeholder="0"></label>
        <label>IVA retenido %<input type="number" name="ret_iva_pct" min="0" max="16" step="any" list="dl-ret-iva" value="${Number(c.ret_iva_pct) || ''}" placeholder="0"></label>
        <label>ISR retenido %<input type="number" name="ret_isr_pct" min="0" max="35" step="any" list="dl-ret-isr" value="${Number(c.ret_isr_pct) || ''}" placeholder="0"></label>
      </div>
      <datalist id="dl-ret-iva"><option value="4">Fletes 4 %</option><option value="6">Subcontratación 6 %</option><option value="10.666667">Honorarios y rentas (2/3 del IVA)</option></datalist>
      <datalist id="dl-ret-isr"><option value="1.25">RESICO 1.25 %</option><option value="10">Honorarios y rentas 10 %</option></datalist>
      <p class="nota">El descuento en la factura (p. ej. por pagar anticipado) baja el subtotal antes del IVA y el costo de lo comprado. Lo retenido se le descuenta al proveedor.
        Total a pagar = subtotal − descuento + IVA − retenciones. Si el descuento se da hasta pagar (la factura viene completa), ponlo al registrar el pago.</p></fieldset>
    <h3>Facturas</h3>
    <div id="facturas-compra"></div>
    <div class="en-linea"><button type="button" class="boton boton-chico" data-mas-factura>+ Factura sin XML</button>
      <label class="boton boton-chico">PDF de la factura<input type="file" accept="application/pdf,image/*" data-pdf hidden></label></div>
    ${compra ? '' : `<fieldset class="margen-arriba"><legend>¿Ya se pagó?</legend>
      <div class="selector-modo">${radios('pago', [['credito', 'A crédito (se paga después)'], ['contado', 'Ya se pagó completa'], ['parcial', 'Se pagó una parte']], 'credito')}</div>
      <div class="rejilla d-pago">
        <label>De qué cuenta salió<select name="cuenta_id">${opciones(ctx.cuentas.map((k) => [k.id, `${k.nombre}${k.moneda === 'USD' ? ' (USD)' : ''}`]), '', 'Elige…')}</select><small class="ayuda">¿No está? <a href="#/compras/cuentas">Agrégala en Cuentas</a></small></label>
        <label>Forma<select name="forma">${opciones(FORMAS, 'transferencia')}</select></label>
        <label>Monto pagado<input type="number" name="monto_pago" step="0.01" min="0"></label>
        <label>Referencia<input name="referencia" placeholder="Folio de transferencia, cheque…"></label>
        <label class="ancho2">Foto de la nota o comprobante<input type="file" name="comprobantes" accept="image/*,application/pdf" multiple></label>
      </div></fieldset>`}
    <label class="ancho-total margen-arriba">Notas<input name="notas" value="${esc(c.notas || '')}"></label>
    <div class="margen-arriba"><button class="boton boton-primario" type="submit">${compra ? 'Guardar cambios' : 'Registrar compra'}</button>
      ${compra ? '<button class="boton" type="button" data-cancelar>Cancelar</button>' : ''}</div>
  </form>`;
  const f = zona.querySelector('form'), cuerpo = f.querySelector('#renglones-compra tbody');
  const destino = () => f.querySelector('[name=destino]:checked')?.value;
  const fila = (r = {}) => `<tr>
    <td class="celda-concepto"><input name="concepto" data-buscar autocomplete="off" data-clave="${esc(r.clave || '')}" class="${r.concepto && !r.clave ? 'sin-elegir' : ''}" value="${esc(r.concepto || '')}" aria-label="Concepto" ${recibida ? 'disabled' : ''}>
      ${r.clave === 'nuevo' ? '<span class="estado estado-parcial">Nuevo</span>' : ''}${r.desc_factura ? `<small>En la factura: ${esc(r.desc_factura)}</small>` : ''}</td>
    <td class="no-almacen"><select name="rubro" aria-label="Rubro" ${recibida ? 'disabled' : ''}>${opciones(RUBROS.map((x) => [x, x[0].toUpperCase() + x.slice(1)]), r.rubro, 'Rubro…')}</select></td>
    <td class="num"><input type="number" class="celda-num" name="cantidad" min="0" step="any" value="${r.cantidad ?? ''}" aria-label="Cantidad" ${recibida ? 'disabled' : ''}></td>
    <td><input name="unidad" class="celda-corta" value="${esc(r.unidad || '')}" aria-label="Unidad" ${recibida ? 'disabled' : ''}></td>
    <td class="num solo-almacen"><input type="number" class="celda-num" name="piezas" min="1" step="any" value="${Number(r.piezas_por_unidad) > 1 ? Number(r.piezas_por_unidad) : ''}" placeholder="1" aria-label="Piezas por paquete" ${recibida ? 'disabled' : ''}></td>
    <td class="num"><input type="number" class="celda-num" name="precio" min="0" step="any" value="${r.precio ?? ''}" aria-label="Precio sin IVA" ${recibida ? 'disabled' : ''}></td>
    <td><label class="casilla"><input type="checkbox" name="lleva_iva" ${r.lleva_iva === false ? '' : 'checked'} ${recibida ? 'disabled' : ''}> IVA</label></td>
    <td class="num importe">—</td>
    <td>${recibida ? '' : '<button type="button" class="boton boton-chico" data-quitar>Quitar</button>'}</td></tr>`;
  const llenar = (rs) => { cuerpo.innerHTML = (rs.length ? rs : [{}, {}]).map(fila).join(''); };
  llenar(detalle?.renglones?.map((r) => ({ ...r, clave: r.articulo_id ? `art:${r.articulo_id}` : r.producto_id ? `prod:${r.producto_id}` : '' })) || []);

  // Catálogo: artículos del almacén + productos de compra (los que se llaman igual que un artículo se muestran una vez)
  const otros = (clave) => (ctx.nombres || []).filter((n) => n.clave === clave).map((n) => n.nombre);   // nombres de factura relacionados
  const tambien = (clave) => (otros(clave).length ? `también: ${otros(clave).join(', ')}` : '');
  const catArt = ctx.articulos.map((a) => ({ clave: `art:${a.id}`, nombre: a.nombre, codigo: a.codigo, otros: otros(`art:${a.id}`),
    detalle: [`almacén · ${a.unidad}`, tambien(`art:${a.id}`)].filter(Boolean).join(' · '), unidad: a.unidad, piezas: a.piezas_por_paquete }));
  const nombresArt = new Set(catArt.map((x) => normalizar(x.nombre)));
  const catTodo = [...catArt, ...(ctx.productos || []).filter((x) => x.activo !== false && !nombresArt.has(normalizar(x.nombre))).map((x) => ({
    clave: `prod:${x.id}`, nombre: x.nombre, codigo: x.codigo, otros: otros(`prod:${x.id}`), mp: x.materia_prima_id ? (ctx.nombres || []).find((n) => n.clave === `mp:${x.materia_prima_id}`)?.nombre_catalogo || 'materia prima' : null,
    detalle: [x.rubro, x.unidad, x.revisado === false ? 'por revisar' : '', tambien(`prod:${x.id}`)].filter(Boolean).join(' · '),
    unidad: x.unidad, rubro: x.rubro }))];
  const fuente = () => (destino() === 'almacen' ? catArt : catTodo);
  const avisoMp = (n, mp) => `${n} es materia prima de planta (${mp}): entra al inventario y al costo con la llegada de planta y su factura se paga aplicando el pago a esa llegada. Si la registras aquí, no suma al costo de planta.`;
  const marcaNuevo = (input, nuevo) => {
    const td = input.closest('td');
    td.querySelector('.estado')?.remove();
    if (nuevo) input.insertAdjacentHTML('afterend', ' <span class="estado estado-parcial">Nuevo</span>');
  };
  if (!recibida) autocompletar(cuerpo, {
    selector: '[name=concepto]', fuente,
    alElegir: (input, it) => {
      const tr = input.closest('tr'), v = (n) => tr.querySelector(`[name=${n}]`);
      input.value = it.nombre; input.dataset.clave = it.clave; marcaNuevo(input, false);
      if (it.mp) aviso(avisoMp(it.nombre, it.mp));
      if (!v('unidad').value && it.unidad) v('unidad').value = it.unidad;
      if (!v('rubro').value && it.rubro) v('rubro').value = it.rubro;
      if (it.piezas > 1 && !v('piezas').value) v('piezas').value = Number(it.piezas);
      totales();
    },
    alNuevo: (input, texto) => { input.value = texto.toUpperCase().replace(/\s+/g, ' '); input.dataset.clave = 'nuevo'; marcaNuevo(input, true); },
  });

  const leerRenglones = () => [...cuerpo.querySelectorAll('tr')].map((tr) => {
    const v = (n) => tr.querySelector(`[name=${n}]`);
    return { concepto: v('concepto').value.trim(), clave: v('concepto').dataset.clave || '', rubro: v('rubro').value, cantidad: Number(v('cantidad').value || 0), unidad: v('unidad').value.trim(),
      precio: Number(v('precio').value || 0), lleva_iva: v('lleva_iva').checked, piezas_por_unidad: Number(v('piezas').value || 1) };
  }).filter((r) => r.concepto || r.cantidad);
  const totales = () => {
    let sub = 0, iva = 0, baseIva = 0;
    cuerpo.querySelectorAll('tr').forEach((tr) => {
      const imp = Number(tr.querySelector('[name=cantidad]').value || 0) * Number(tr.querySelector('[name=precio]').value || 0);
      if (tr.querySelector('[name=lleva_iva]').checked) baseIva += imp;
      const pz = destino() === 'almacen' ? Number(tr.querySelector('[name=piezas]').value || 1) : 1;
      const cantidad = Number(tr.querySelector('[name=cantidad]').value || 0);
      tr.querySelector('.importe').innerHTML = imp ? `${fmt.dinero(imp)}${pz > 1 && cantidad ? `<small>${cantidad * pz} piezas a ${fmt.dinero(imp / (cantidad * pz))}</small>` : ''}` : '—';
      sub += imp; if (tr.querySelector('[name=lleva_iva]').checked) iva += imp * 0.16;
    });
    const dp = Number(f.descuento_pct.value || 0) / 100, desc = Math.round(sub * dp * 100) / 100, ivaN = Math.round(iva * (1 - dp) * 100) / 100;
    const retIva = Math.round(baseIva * (1 - dp) * Number(f.ret_iva_pct.value || 0)) / 100, retIsr = Math.round(sub * (1 - dp) * Number(f.ret_isr_pct.value || 0)) / 100;
    const total = sub - desc + ivaN - retIva - retIsr;
    f.querySelector('#totales-compra').innerHTML = `Subtotal ${fmt.dinero(sub)}${desc ? ` · Descuento −${fmt.dinero(desc)}` : ''} · IVA ${fmt.dinero(ivaN)}${retIva ? ` · IVA retenido −${fmt.dinero(retIva)}` : ''}${retIsr ? ` · ISR retenido −${fmt.dinero(retIsr)}` : ''} · <b>Total ${fmt.dinero(total)} ${f.moneda.value}</b>`;
    const xmlTotal = facturas.reduce((s, x) => s + Number(x.total || 0), 0);
    const aviso2 = facturas.length && xmlTotal && Math.abs(xmlTotal - total) > 1 ? ` <span class="dif-menos">· las facturas suman ${fmt.dinero(xmlTotal)}</span>` : '';
    f.querySelector('#totales-compra').innerHTML += aviso2;
    return { sub, iva, total };
  };
  const pintarFacturas = () => {
    f.querySelector('#facturas-compra').innerHTML = facturas.length ? `<div class="tabla-scroll"><table class="tabla-captura"><thead><tr><th>Serie</th><th>Folio</th><th>UUID</th><th class="num">Total</th><th>Archivos</th><th></th></tr></thead>
      <tbody>${facturas.map((x, i) => `<tr data-i="${i}"><td><input name="f_serie" class="celda-corta" value="${esc(x.serie || '')}" aria-label="Serie"></td>
        <td><input name="f_folio" class="celda-corta" value="${esc(x.folio || '')}" aria-label="Folio"></td><td><small>${esc(x.uuid || '—')}</small></td>
        <td class="num"><input type="number" class="celda-num" name="f_total" step="0.01" value="${x.total ?? ''}" aria-label="Total de la factura"></td>
        <td>${x.xml_ruta || x._xml ? '<span class="estado estado-pagada">XML</span>' : ''} ${x.pdf_ruta || x._pdf ? '<span class="estado estado-pagada">PDF</span>' : ''}</td>
        <td><button type="button" class="boton boton-chico" data-quitar-factura="${i}">Quitar</button></td></tr>`).join('')}</tbody></table></div>`
      : '<p class="nota">Sin factura todavía (se puede agregar después).</p>';
  };
  const visibles = () => {
    const d = destino();
    f.querySelectorAll('.d-almacen').forEach((e) => e.classList.toggle('oculto', d !== 'almacen'));
    f.querySelectorAll('.d-granja').forEach((e) => e.classList.toggle('oculto', d !== 'granja'));
    f.querySelectorAll('.d-pollita').forEach((e) => e.classList.toggle('oculto', d !== 'granja' || f.area.value !== 'aves' || !ctx.parvadas.length));
    f.querySelectorAll('.d-llega').forEach((e) => e.classList.toggle('oculto', d === 'almacen'));
    f.querySelectorAll('.no-almacen').forEach((e) => e.classList.toggle('oculto', d === 'almacen'));
    f.querySelectorAll('.solo-almacen').forEach((e) => e.classList.toggle('oculto', d !== 'almacen'));
    f.querySelectorAll('.solo-usd').forEach((e) => e.classList.toggle('oculto', f.moneda.value !== 'USD'));
    const pago = f.querySelector('[name=pago]:checked')?.value;
    f.querySelectorAll('.d-pago').forEach((e) => e.classList.toggle('oculto', !pago || pago === 'credito'));
  };
  pintarFacturas(); visibles(); totales();
  f.addEventListener('input', (ev) => {
    if (ev.target.name === 'concepto' && destino() === 'almacen') {   // sugiere las piezas por paquete con que se compró antes
      const art = ctx.articulos.find((a) => normalizar(a.nombre) === normalizar(ev.target.value));
      const pz = ev.target.closest('tr').querySelector('[name=piezas]');
      if (art?.piezas_por_paquete > 1 && !pz.value) pz.value = Number(art.piezas_por_paquete);
    }
    totales();
  });
  f.addEventListener('change', (ev) => { visibles(); totales(); if (ev.target.name === 'pago' && ev.target.value === 'contado') f.monto_pago.value = totales().total.toFixed(2); });
  f.addEventListener('click', (ev) => {
    if (ev.target.closest('[data-mas]')) cuerpo.insertAdjacentHTML('beforeend', fila());
    if (ev.target.closest('[data-quitar]')) { ev.target.closest('tr').remove(); if (!cuerpo.children.length) llenar([]); totales(); }
    if (ev.target.closest('[data-mas-factura]')) { guardarCamposFacturas(); facturas.push({}); pintarFacturas(); }
    const q = ev.target.closest('[data-quitar-factura]');
    if (q) { guardarCamposFacturas(); facturas.splice(Number(q.dataset.quitarFactura), 1); pintarFacturas(); totales(); }
    if (ev.target.closest('[data-cancelar]')) alGuardar(null);
  });
  const guardarCamposFacturas = () => f.querySelectorAll('#facturas-compra tr[data-i]').forEach((tr) => {
    const x = facturas[Number(tr.dataset.i)];
    x.serie = tr.querySelector('[name=f_serie]').value.trim(); x.folio = tr.querySelector('[name=f_folio]').value.trim();
    x.total = tr.querySelector('[name=f_total]').value === '' ? null : Number(tr.querySelector('[name=f_total]').value);
  });

  // XML: llena todo
  f.querySelector('[data-xml]').addEventListener('change', async (ev) => {
    const archivo = ev.target.files[0]; if (!archivo) return;
    try {
      const x = leerCfdi(await archivo.text());
      if (x.tipo && x.tipo !== 'I') aviso(`Ojo: el XML es tipo ${x.tipo} (no es factura de ingreso).`);
      guardarCamposFacturas();
      if (x.uuid && facturas.some((y) => y.uuid === x.uuid)) return aviso('Esa factura ya está en la compra.');
      facturas.push({ serie: x.serie, folio: x.folio, uuid: x.uuid, fecha: x.fecha, subtotal: x.subtotal, iva: x.iva, total: x.total, _xml: archivo });
      const prov = ctx.proveedores.find((p) => p.rfc && p.rfc.toUpperCase() === (x.emisor.rfc || '').toUpperCase())
        || ctx.proveedores.find((p) => normalizar(p.nombre) === normalizar(x.emisor.nombre || ''));
      f.proveedor.value = prov ? prov.nombre : (x.emisor.nombre || '');
      f.proveedor_rfc.value = x.emisor.rfc || '';
      const emp = ctx.empresas.find((e) => e.rfc && e.rfc.toUpperCase() === (x.receptor.rfc || '').toUpperCase())
        || ctx.empresas.find((e) => normalizar(e.nombre) === normalizar(x.receptor.nombre || ''));
      if (emp) f.empresa_factura_id.value = emp.id;
      else aviso(`La factura viene a nombre de ${x.receptor.nombre || x.receptor.rfc}: elige la razón social (y agrega su RFC en Cuentas).`);
      f.moneda.value = x.moneda; if (x.tipo_cambio) f.tipo_cambio.value = x.tipo_cambio;
      if (x.ret_iva_pct) f.ret_iva_pct.value = x.ret_iva_pct;
      if (x.ret_isr_pct) f.ret_isr_pct.value = x.ret_isr_pct;
      if (x.fecha) f.fecha.value = x.fecha;
      if (!recibida && leerRenglones().length === 0) {
        llenar(x.conceptos.map((k) => {
          const it = exacto(fuente(), k.descripcion);
          return { concepto: it ? it.nombre : k.descripcion, clave: it?.clave || '', desc_factura: it ? '' : k.descripcion,
            cantidad: k.cantidad, unidad: k.unidad || it?.unidad, rubro: it?.rubro, precio: k.precio, lleva_iva: k.lleva_iva };
        }));
        const mps = x.conceptos.map((k) => exacto(fuente(), k.descripcion) || (ctx.nombres || []).find((n) => n.clave.startsWith('mp:') && normalizar(n.nombre) === normalizar(k.descripcion))).filter((it) => it && (it.mp || it.clave?.startsWith('mp:')));
        if (mps.length) aviso(avisoMp(mps.map((it) => it.nombre).join(', '), mps.map((it) => it.mp || it.nombre_catalogo).join(', ')));
        const faltan = x.conceptos.filter((k) => !exacto(fuente(), k.descripcion)).length;
        if (faltan) aviso(`${faltan} concepto(s) de la factura no están en el catálogo: búscalos con otro nombre o agrégalos como nuevos.`);
      }
      pintarFacturas(); visibles(); totales();
      aviso(`XML leído: ${x.emisor.nombre} · ${fmt.dinero(x.total)} ${x.moneda}.`);
    } catch (e) { aviso(e.message, 'error'); }
    ev.target.value = '';
  });
  f.querySelector('[data-pdf]').addEventListener('change', (ev) => {
    const archivo = ev.target.files[0]; if (!archivo) return;
    guardarCamposFacturas();
    const sinPdf = facturas.find((x) => !x.pdf_ruta && !x._pdf);
    if (sinPdf) sinPdf._pdf = archivo; else facturas.push({ _pdf: archivo });
    pintarFacturas(); ev.target.value = '';
  });

  f.addEventListener('submit', async (ev) => {
    ev.preventDefault();
    guardarCamposFacturas();
    const boton = f.querySelector('button[type=submit]');
    try {
      const d = destino();
      const renglones = recibida ? null : leerRenglones().map((r) => {
        if (!r.concepto) throw new Error('A un renglón le falta el concepto.');
        if (!r.cantidad || r.cantidad <= 0) throw new Error(`Escribe la cantidad de "${r.concepto}".`);
        const [tipo, id] = r.clave.split(':');
        if (!tipo) throw new Error(`"${r.concepto}" no está elegido del catálogo: búscalo en la lista o agrégalo como nuevo.`);
        if (d === 'almacen' && tipo === 'prod') throw new Error(`"${r.concepto}" no es artículo del almacén: elige uno del almacén o agrégalo como nuevo.`);
        if (d !== 'almacen' && !r.rubro) throw new Error(`Elige el rubro de "${r.concepto}".`);
        const { clave, ...resto } = r;
        return { ...resto, articulo_id: tipo === 'art' ? Number(id) : null, producto_id: tipo === 'prod' ? Number(id) : null,
          articulo_nuevo: tipo === 'nuevo' && d === 'almacen' ? r.concepto : null, producto_nuevo: tipo === 'nuevo' && d !== 'almacen' ? r.concepto : null };
      });
      if (renglones && !renglones.length) throw new Error('Agrega lo que se compró.');
      if (!f.empresa_factura_id.value) throw new Error('Elige la razón social que compra.');
      const pago = f.querySelector('[name=pago]:checked')?.value || 'credito';
      if (!compra && pago !== 'credito') {
        if (!f.cuenta_id.value) throw new Error('Elige la cuenta de la que salió el pago.');
        if (!(Number(f.monto_pago.value) > 0)) throw new Error('Escribe cuánto se pagó.');
      }
      boton.disabled = true;
      for (const x of facturas) {
        if (x._xml) { x.xml_ruta = await api.subirArchivo('facturas', 'compras', x._xml); delete x._xml; }
        if (x._pdf) { x.pdf_ruta = await api.subirArchivo('facturas', 'compras', x._pdf); delete x._pdf; }
      }
      const prov = ctx.proveedores.find((p) => normalizar(p.nombre) === normalizar(f.proveedor.value));
      const datos = { fecha: f.fecha.value, proveedor_id: prov?.id ?? null, proveedor_nombre: f.proveedor.value, proveedor_rfc: f.proveedor_rfc.value,
        empresa_factura_id: f.empresa_factura_id.value, moneda: f.moneda.value, tipo_cambio: f.tipo_cambio.value, destino: d,
        almacen_id: f.almacen_id.value, granja_id: f.granja_id.value, area: f.area.value, lote_id: d === 'granja' && f.area.value === 'aves' ? f.lote_id.value : '',
        contrato_id: f.contrato_id.value, forma_pago: !compra && pago === 'contado' ? 'contado' : compra?.forma_pago || 'credito',
        entrega: f.querySelector('[name=entrega]:checked')?.value || 'llego', notas: f.notas.value,
        ret_iva_pct: f.ret_iva_pct.value || 0, ret_isr_pct: f.ret_isr_pct.value || 0, descuento_pct: f.descuento_pct.value || 0 };
      const facs = facturas.filter((x) => x.folio || x.uuid).map(({ id, serie, folio, uuid, fecha, subtotal, iva, total, xml_ruta, pdf_ruta }) =>
        ({ id, serie, folio, uuid, fecha, subtotal, iva, total, xml_ruta, pdf_ruta }));
      if (facturas.some((x) => !x.folio && !x.uuid && (x.xml_ruta || x.pdf_ruta))) throw new Error('A una factura le falta el folio.');
      const id = await api.guardarCompra(datos, renglones, facs, compra?.id);
      if (!compra && pago !== 'credito') {
        const egreso = await api.guardarEgreso({ fecha: f.fecha.value, cuenta_id: f.cuenta_id.value, monto: f.monto_pago.value, forma: f.forma.value,
          referencia: f.referencia.value, proveedor_nombre: f.proveedor.value }, [{ compra_id: id, monto: Number(f.monto_pago.value) }]);
        const archivos = [...(f.comprobantes.files || [])];
        if (archivos.length) {
          const rutas = [];
          for (const a of archivos) rutas.push(await api.subirArchivo('comprobantes', 'pagos', a));
          await api.fijarComprobantes(egreso, rutas);
        }
      }
      aviso(compra ? 'Compra guardada.' : `Compra #${id} registrada.`);
      alGuardar(id);
    } catch (e) { aviso(e.message, 'error'); boton.disabled = false; }
  });
}
