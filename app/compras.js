// Compras y pagos: compras, por pagar (con materia prima en bodega y contratos), pagos y egresos, contratos, cuentas,
// generales por prorratear, familia y la revisión del dueño.
import { api } from './api.js';
import { esc, fmt, hoy, aviso, cargando, errorEn } from './ui.js';
import { sesion } from './sesion.js';
import { formularioCompra } from './compras_formulario.js';
import { seccionPagos, seccionRevision, prepararPago } from './compras_pagos.js';
import { seccionCuentas } from './compras_cuentas.js';
import { seccionProductos } from './compras_productos.js';
import { seccionProveedores } from './compras_proveedores.js';
import { AREAS } from './almacen_comun.js';

export const n2 = new Intl.NumberFormat('es-MX', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
export const RUBROS = ['alimento', 'materia prima', 'medicamento', 'vacuna', 'material veterinario', 'detergentes y desinfectantes', 'mantenimiento',
  'útiles y herramientas', 'uniformes', 'papelería', 'empaque', 'luz', 'agua', 'gas', 'combustible', 'personal', 'fletes', 'laboratorio', 'renta',
  'pollita', 'animales', 'activo fijo', 'otros'];
export const DESTINOS = [['almacen', 'Almacén (entra a inventario)'], ['planta', 'Planta de alimentos'], ['granja', 'Directo a una granja'], ['general', 'General de la empresa']];
export const FORMAS = [['transferencia', 'Transferencia'], ['efectivo', 'Efectivo'], ['cheque', 'Cheque'], ['tarjeta', 'Tarjeta'], ['otro', 'Otro']];
export const dinero = (v, moneda = 'MXN') => `${fmt.dinero(v)}${moneda === 'USD' ? ' USD' : ''}`;
const nombreArea = (a) => AREAS.find(([v]) => v === (a || ''))?.[1] || a;
export const destinoTexto = (c) => ({ almacen: c.almacen || 'Almacén', planta: 'Planta', general: 'General de la empresa',
  granja: `${c.granja || 'Granja'} · ${nombreArea(c.area)}` }[c.destino] || c.destino);
// Días sin pagar: verde < 30, ámbar 30–59, rojo 60+
export const diasSinPagar = (d) => (d == null ? '' : `<span class="estado ${d >= 60 ? 'estado-pendiente' : d >= 30 ? 'estado-parcial' : 'estado-pagada'}">${d} días sin pagar</span>`);
const ENTREGA = { por_llegar: ['estado-pendiente', 'Por llegar'], parcial: ['estado-parcial', 'Llegó una parte'], llego: ['estado-pagada', 'Llegó'], no_aplica: ['', 'Servicio'] };
const PAGO = { pagada: ['estado-pagada', 'Pagada'], parcial: ['estado-parcial', 'Pago parcial'], pendiente: ['estado-pendiente', 'Sin pagar'] };
const etiqueta = ([c, t]) => `<span class="estado ${c}">${t}</span>`;

const SECCIONES = [
  ['compras', 'Compras'], ['porpagar', 'Por pagar'], ['pagos', 'Pagos y egresos'], ['contratos', 'Contratos'], ['cuentas', 'Cuentas'],
  ['productos', 'Productos'], ['proveedores', 'Proveedores'], ['generales', 'Generales por prorratear'], ['familia', 'Familia'], ['revision', 'Revisión de pagos'],
];

export async function contextoCompras() {
  const seguro = (p) => p.catch(() => []);
  const [proveedores, empresas, cuentas, almacenes, granjas, articulos, contratos, parvadas, categorias, familiares, productos, nombres] = await Promise.all([
    api.proveedoresCompras(), api.empresasFacturaRfc(), api.cuentasBancarias(), seguro(api.almacenes()), api.granjas(), seguro(api.articulos()),
    seguro(api.contratosProveedor()), seguro(api.parvadas()), api.categoriasEgreso(), api.familiares(), seguro(api.productosCompra()), seguro(api.nombresProductos())]);
  return { proveedores, empresas: empresas.filter((e) => e.activa !== false), cuentas: cuentas.filter((c) => c.activa !== false), almacenes,
    granjas, articulos: articulos.filter((a) => a.activo !== false), contratos, parvadas: parvadas.filter((p) => p.etapa !== 'cerrada'), categorias, familiares, productos, nombres,
    puede: sesion.puedeCapturar('compras') };
}

export function pantallaCompras(cont, seccion) {
  let vivo = true;
  cont.innerHTML = '<h1>Compras y pagos</h1><div id="zona-compras"></div>';
  const zona = cont.querySelector('#zona-compras');
  cargando(zona);
  (async () => {
    try {
      const revisor = await api.soyRevisorPagos().catch(() => false);
      const ve = sesion.puedeVer('compras');
      const permitidas = SECCIONES.filter(([c]) => (c === 'revision' ? revisor : ve));
      if (!permitidas.length) { zona.innerHTML = '<div class="caja caja-info">No tienes permiso para ver compras.</div>'; return; }
      const actual = permitidas.find(([c]) => c === seccion) || permitidas[0];
      zona.innerHTML = `<nav class="pestanas" aria-label="Secciones de compras">${permitidas.map(([c, n]) => `<a href="#/compras/${c}" class="${c === actual[0] ? 'activo' : ''}">${n}</a>`).join('')}</nav>
        <section id="seccion-compras"></section>`;
      const z = zona.querySelector('#seccion-compras');
      cargando(z);
      const ctx = actual[0] === 'revision' ? {} : await contextoCompras();
      if (!vivo) return;
      const sigue = () => vivo;
      ({ compras: seccionComprasLista, porpagar: seccionPorPagar, pagos: seccionPagos, contratos: seccionContratos, cuentas: seccionCuentas, productos: seccionProductos, proveedores: seccionProveedores,
        generales: seccionGenerales, familia: seccionFamilia, revision: seccionRevision })[actual[0]](z, ctx, sigue);
    } catch (e) { if (vivo) errorEn(zona, e); }
  })();
  return () => { vivo = false; };
}

// ---------- Compras ----------
function seccionComprasLista(zona, ctx, sigue) {
  zona.innerHTML = `${ctx.puede ? '<div id="zona-form-compra"></div>' : ''}
    <h2>Compras registradas</h2>
    <form class="filtros" id="filtros-compras">
      <label>Desde<input type="date" name="desde" value="${hoy(-60)}"></label><label>Hasta<input type="date" name="hasta" value="${hoy()}"></label>
      <label>Proveedor<select name="proveedor"><option value="">Todos</option>${ctx.proveedores.map((p) => `<option value="${p.id}">${esc(p.nombre)}</option>`).join('')}</select></label>
      <label>Pago<select name="estado"><option value="">Todos</option><option value="pendiente">Sin pagar</option><option value="parcial">Pago parcial</option><option value="pagada">Pagadas</option></select></label>
    </form><div id="lista-compras"></div>`;
  const zf = zona.querySelector('#zona-form-compra'), zl = zona.querySelector('#lista-compras'), f = zona.querySelector('#filtros-compras');
  const nueva = () => zf && formularioCompra(zf, ctx, { alGuardar: async () => { ctx.proveedores = await api.proveedoresCompras(); nueva(); cargar(); } });
  const cargar = async () => {
    cargando(zl);
    try {
      let filas = await api.compras({ desde: f.desde.value, hasta: f.hasta.value, proveedor: f.proveedor.value || null });
      if (f.estado.value) filas = filas.filter((c) => c.estado_pago === f.estado.value);
      if (!sigue()) return;
      const tot = (m) => filas.filter((c) => c.moneda === m).reduce((s, c) => s + Number(c.total), 0);
      zl.innerHTML = filas.length ? `<p class="nota">${filas.length} compras · ${fmt.dinero(tot('MXN'))}${tot('USD') ? ` · ${fmt.dinero(tot('USD'))} USD` : ''}</p>
        <div class="tabla-scroll"><table id="tabla-compras"><thead><tr><th>Fecha</th><th>Proveedor</th><th>Qué</th><th>A dónde</th><th class="num">Total</th><th>Pago</th><th>Llegada</th><th></th></tr></thead>
        <tbody>${filas.map((c) => `<tr><td>${fmt.fecha(c.fecha)}<small>#${c.id}</small></td><td>${esc(c.proveedor)}<small>${esc(c.razon_social || '')}</small></td>
          <td>${esc(c.conceptos || '')}${c.facturas ? `<small>Factura ${esc(c.facturas)}${c.n_xml ? ' · XML' : ''}</small>` : '<small class="dif-menos">Sin factura</small>'}</td>
          <td>${esc(destinoTexto(c))}${c.parvada ? `<small>Parvada ${esc(c.parvada)}</small>` : ''}${c.contrato ? `<small>Contrato: ${esc(c.contrato)}</small>` : ''}</td>
          <td class="num">${dinero(c.total, c.moneda)}${Number(c.ret_iva) + Number(c.ret_isr) > 0 ? `<small>con retenciones ${dinero(Number(c.ret_iva) + Number(c.ret_isr), c.moneda)}</small>` : ''}${Number(c.descuento) > 0 ? `<small>descuento ${Number(c.descuento_pct)} % (${dinero(c.descuento, c.moneda)})</small>` : ''}${Number(c.descuento_pago) > 0 ? `<small>descuento al pagar ${dinero(c.descuento_pago, c.moneda)}</small>` : ''}
            ${c.pagado > 0 && c.saldo > 0.005 ? `<small>pagado ${dinero(c.pagado, c.moneda)} en ${c.n_pagos} abono${c.n_pagos === 1 ? '' : 's'} · debe ${dinero(c.saldo, c.moneda)}</small>` : ''}</td>
          <td>${etiqueta(PAGO[c.estado_pago])} ${c.estado_pago !== 'pagada' ? diasSinPagar(c.dias_sin_pagar) : ''}</td>
          <td>${etiqueta(ENTREGA[c.entrega] || ['', c.entrega])}</td>
          <td class="acciones">${ctx.puede ? `<button type="button" class="boton boton-chico" data-editar="${c.id}">Editar</button>
            ${c.saldo > 0.005 ? `<button type="button" class="boton boton-chico boton-primario" data-pagar="${c.id}">${c.pagado > 0 ? 'Abonar' : 'Pagar o abonar'}</button>` : ''}
            <button type="button" class="boton boton-chico boton-peligro" data-eliminar="${c.id}">Eliminar</button>` : ''}</td></tr>`).join('')}</tbody></table></div>`
        : '<p class="vacio">Sin compras en estas fechas.</p>';
      zl.querySelectorAll('[data-editar]').forEach((b) => { b.onclick = async () => {
        const c = filas.find((x) => x.id === Number(b.dataset.editar));
        const detalle = await api.compraDetalle(c.id);
        formularioCompra(zf, ctx, { compra: c, detalle, alGuardar: () => { nueva(); cargar(); } });
        zf.scrollIntoView({ behavior: 'smooth' });
      }; });
      zl.querySelectorAll('[data-pagar]').forEach((b) => { b.onclick = () => {
        const c = filas.find((x) => x.id === Number(b.dataset.pagar));
        prepararPago({ proveedor_id: c.proveedor_id, proveedor: c.proveedor, moneda: c.moneda, aplicaciones: [{ compra_id: c.id, monto: Number(c.saldo) }] });
        location.hash = '#/compras/pagos';
      }; });
      zl.querySelectorAll('[data-eliminar]').forEach((b) => { b.onclick = async () => {
        if (b.dataset.seguro !== '1') { b.dataset.seguro = '1'; b.textContent = '¿Seguro?'; return; }
        try { await api.eliminarCompra(Number(b.dataset.eliminar)); aviso('Compra eliminada.'); cargar(); } catch (e) { aviso(e.message, 'error'); }
      }; });
    } catch (e) { if (sigue()) errorEn(zl, e); }
  };
  f.addEventListener('change', cargar);
  nueva(); cargar();
}

// ---------- Por pagar ----------
function seccionPorPagar(zona, ctx, sigue) {
  zona.innerHTML = '<div id="por-pagar"></div>';
  const z = zona.querySelector('#por-pagar');
  (async () => {
    cargando(z);
    try {
      const [compras, llegadas, contratos] = await Promise.all([api.comprasPorPagar(), api.llegadasPorPagar(), api.contratosProveedor()]);
      if (!sigue()) return;
      const sum = (l, k, m = 'MXN') => l.filter((x) => (x.moneda || 'MXN') === m).reduce((s, x) => s + Number(x[k] || 0), 0);
      const conSaldo = contratos.filter((k) => !k.cerrado && Number(k.monto) - Number(k.pagado) > 0.005);
      const porProv = new Map();
      compras.forEach((c) => { const k = `${c.proveedor}|${c.moneda}`; porProv.set(k, (porProv.get(k) || 0) + Number(c.saldo)); });
      llegadas.forEach((l) => { const k = `${l.proveedor || 'Sin proveedor'}|MXN`; porProv.set(k, (porProv.get(k) || 0) + Number(l.saldo)); });
      z.innerHTML = `<div class="kpis">
          <div class="kpi"><span>Compras por pagar</span><b>${fmt.dinero(sum(compras, 'saldo'))}</b><small>${compras.length} compras${sum(compras, 'saldo', 'USD') ? ` · ${fmt.dinero(sum(compras, 'saldo', 'USD'))} USD` : ''}</small></div>
          <div class="kpi"><span>Materia prima en bodega sin pagar</span><b>${fmt.dinero(sum(llegadas, 'saldo'))}</b><small>${llegadas.length} llegadas de planta</small></div>
          <div class="kpi"><span>Contratos por pagar</span><b>${fmt.dinero(conSaldo.reduce((s, k) => s + Number(k.monto) - Number(k.pagado), 0))}</b><small>${conSaldo.length} contratos</small></div>
        </div>
        <h2>Por proveedor</h2>
        <div class="tabla-scroll"><table><thead><tr><th>Proveedor</th><th class="num">Debe</th></tr></thead><tbody>
          ${[...porProv.entries()].sort((a, b) => b[1] - a[1]).map(([k, v]) => { const [p, m] = k.split('|'); return `<tr><td>${esc(p)}</td><td class="num">${dinero(v, m)}</td></tr>`; }).join('') || '<tr><td colspan="2">Nada por pagar.</td></tr>'}</tbody></table></div>
        <h2>Compras a crédito</h2>
        ${compras.length ? `<div class="tabla-scroll"><table id="tabla-por-pagar"><thead><tr><th>Fecha</th><th>Proveedor</th><th>Qué</th><th class="num">Total</th><th class="num">Debe</th><th>Días</th><th></th></tr></thead>
          <tbody>${[...compras].sort((a, b) => b.dias_sin_pagar - a.dias_sin_pagar).map((c) => `<tr><td>${fmt.fecha(c.fecha)}<small>#${c.id}</small></td><td>${esc(c.proveedor)}</td>
            <td>${esc(c.conceptos || '')}${c.facturas ? `<small>Factura ${esc(c.facturas)}</small>` : ''}</td><td class="num">${dinero(c.total, c.moneda)}</td>
            <td class="num"><b>${dinero(c.saldo, c.moneda)}</b></td><td>${diasSinPagar(c.dias_sin_pagar)}</td>
            <td>${ctx.puede ? `<button type="button" class="boton boton-chico boton-primario" data-pagar-compra="${c.id}">Pagar</button>` : ''}</td></tr>`).join('')}</tbody></table></div>`
          : '<p class="vacio">No hay compras pendientes de pago.</p>'}
        <h2>Materia prima en bodega sin pagar</h2>
        <p class="nota">Llegadas que planta ya registró (están en bodega) y que falta pagar.</p>
        ${llegadas.length ? `<div class="tabla-scroll"><table id="tabla-mp-sin-pagar"><thead><tr><th>Llegó</th><th>Proveedor</th><th>Materia prima</th><th class="num">Kg</th><th class="num">Total</th><th class="num">Debe</th><th>Días</th><th></th></tr></thead>
          <tbody>${llegadas.map((l) => `<tr><td>${fmt.fecha(l.fecha)}${l.factura ? `<small>Factura ${esc(l.factura)}</small>` : '<small class="dif-menos">Sin factura</small>'}</td>
            <td>${esc(l.proveedor || '—')}</td><td>${esc(l.materia_prima)}</td><td class="num">${n2.format(l.kg_neto)}</td><td class="num">${fmt.dinero(l.total)}</td>
            <td class="num"><b>${fmt.dinero(l.saldo)}</b></td><td>${diasSinPagar(l.dias)}</td>
            <td>${ctx.puede ? `<label class="casilla"><input type="checkbox" data-llegada="${l.llegada_id}"> Pagar</label>` : ''}</td></tr>`).join('')}</tbody></table></div>
          ${ctx.puede ? '<button type="button" class="boton boton-primario margen-arriba" id="pagar-mp">Pagar las seleccionadas</button>' : ''}`
          : '<p class="vacio">Toda la materia prima en bodega está pagada.</p>'}
        <h2>Contratos</h2>
        ${conSaldo.length ? `<div class="tabla-scroll"><table><thead><tr><th>Proveedor</th><th>Contrato</th><th class="num">Monto</th><th class="num">Facturado</th><th class="num">Pagado</th><th class="num">Falta pagar</th><th></th></tr></thead>
          <tbody>${conSaldo.map((k) => `<tr><td>${esc(k.proveedor)}</td><td>${esc(k.descripcion)}</td><td class="num">${dinero(k.monto, k.moneda)}</td>
            <td class="num">${dinero(k.facturado, k.moneda)}</td><td class="num">${dinero(k.pagado, k.moneda)}</td><td class="num"><b>${dinero(k.monto - k.pagado, k.moneda)}</b></td>
            <td>${ctx.puede ? `<button type="button" class="boton boton-chico" data-anticipo="${k.id}">Abonar</button>` : ''}</td></tr>`).join('')}</tbody></table></div>`
          : '<p class="vacio">Sin contratos con saldo.</p>'}`;
      z.querySelectorAll('[data-pagar-compra]').forEach((b) => { b.onclick = () => {
        const c = compras.find((x) => x.id === Number(b.dataset.pagarCompra));
        prepararPago({ proveedor_id: c.proveedor_id, proveedor: c.proveedor, moneda: c.moneda, aplicaciones: [{ compra_id: c.id, monto: Number(c.saldo) }] });
        location.hash = '#/compras/pagos';
      }; });
      z.querySelector('#pagar-mp')?.addEventListener('click', () => {
        const sel = [...z.querySelectorAll('[data-llegada]:checked')].map((i) => llegadas.find((l) => l.llegada_id === Number(i.dataset.llegada)));
        if (!sel.length) return aviso('Marca las llegadas que se pagan.');
        if (new Set(sel.map((l) => l.proveedor_id)).size > 1) return aviso('Marca llegadas de un solo proveedor.', 'error');
        prepararPago({ proveedor_id: sel[0].proveedor_id, proveedor: sel[0].proveedor, moneda: 'MXN', aplicaciones: sel.map((l) => ({ llegada_id: l.llegada_id, monto: Number(l.saldo) })) });
        location.hash = '#/compras/pagos';
      });
      z.querySelectorAll('[data-anticipo]').forEach((b) => { b.onclick = () => {
        const k = conSaldo.find((x) => x.id === Number(b.dataset.anticipo));
        prepararPago({ proveedor_id: k.proveedor_id, proveedor: k.proveedor, moneda: k.moneda, aplicaciones: [{ contrato_id: k.id, monto: 0 }] });
        location.hash = '#/compras/pagos';
      }; });
    } catch (e) { if (sigue()) errorEn(z, e); }
  })();
}

// ---------- Contratos ----------
function seccionContratos(zona, ctx, sigue) {
  zona.innerHTML = `${ctx.puede ? `<form class="formulario tarjeta" id="form-contrato"><h2>Nuevo contrato</h2>
      <p class="nota">Para trabajos que se pactan por un monto y se van facturando y pagando por partes (p. ej. 6 planchas de concreto).
        Las compras del contrato se ligan en la compra; los anticipos se pagan desde "Por pagar".</p>
      <div class="rejilla">
        <label>Fecha<input type="date" name="fecha" value="${hoy()}"></label>
        <label class="ancho2">Proveedor<input name="proveedor" list="dl-prov-contrato" required></label>
        <label class="ancho2">Descripción<input name="descripcion" required placeholder="Ej. 6 planchas de concreto"></label>
        <label>Monto total<input type="number" name="monto" step="0.01" min="0" required></label>
        <label>Moneda<select name="moneda"><option value="MXN">Pesos</option><option value="USD">Dólares</option></select></label>
        <label>Razón social<select name="empresa_factura_id"><option value="">—</option>${ctx.empresas.map((e) => `<option value="${e.id}">${esc(e.nombre)}</option>`).join('')}</select></label>
        <label>Granja<select name="granja_id"><option value="">General</option>${ctx.granjas.map((g) => `<option value="${g.id}">${esc(g.nombre)}</option>`).join('')}</select></label>
      </div><datalist id="dl-prov-contrato">${ctx.proveedores.map((p) => `<option value="${esc(p.nombre)}">`).join('')}</datalist>
      <button class="boton boton-primario" type="submit">Guardar contrato</button></form>` : ''}
    <h2>Contratos</h2><div id="lista-contratos"></div>`;
  const zl = zona.querySelector('#lista-contratos');
  const cargar = async () => {
    const lista = await api.contratosProveedor();
    if (!sigue()) return;
    zl.innerHTML = lista.length ? `<div class="tabla-scroll"><table><thead><tr><th>Fecha</th><th>Proveedor</th><th>Contrato</th><th class="num">Monto</th><th class="num">Facturado</th><th class="num">Pagado</th><th class="num">Falta</th><th></th></tr></thead>
      <tbody>${lista.map((k) => `<tr><td>${fmt.fecha(k.fecha)}</td><td>${esc(k.proveedor)}</td><td>${esc(k.descripcion)}${k.granja ? `<small>${esc(k.granja)}</small>` : ''}</td>
        <td class="num">${dinero(k.monto, k.moneda)}</td><td class="num">${dinero(k.facturado, k.moneda)}</td><td class="num">${dinero(k.pagado, k.moneda)}</td>
        <td class="num"><b>${dinero(k.monto - k.pagado, k.moneda)}</b></td><td>${k.cerrado ? '<span class="estado">Cerrado</span>' : ctx.puede ? `<button type="button" class="boton boton-chico" data-cerrar="${k.id}">Cerrar</button>` : ''}</td></tr>`).join('')}</tbody></table></div>`
      : '<p class="vacio">Sin contratos.</p>';
    zl.querySelectorAll('[data-cerrar]').forEach((b) => { b.onclick = async () => {
      const k = lista.find((x) => x.id === Number(b.dataset.cerrar));
      try { await api.guardarContratoProveedor({ ...k, proveedor_id: k.proveedor_id, cerrado: true }, k.id); aviso('Contrato cerrado.'); cargar(); } catch (e) { aviso(e.message, 'error'); }
    }; });
  };
  const f = zona.querySelector('#form-contrato');
  f?.addEventListener('submit', async (ev) => {
    ev.preventDefault();
    const prov = ctx.proveedores.find((p) => p.nombre === f.proveedor.value);
    try {
      await api.guardarContratoProveedor({ fecha: f.fecha.value, proveedor_id: prov?.id, proveedor_nombre: f.proveedor.value, descripcion: f.descripcion.value,
        monto: f.monto.value, moneda: f.moneda.value, empresa_factura_id: f.empresa_factura_id.value, granja_id: f.granja_id.value });
      aviso('Contrato guardado.'); f.reset(); ctx.contratos = await api.contratosProveedor(); cargar();
    } catch (e) { aviso(e.message, 'error'); }
  });
  cargar().catch((e) => errorEn(zl, e));
}

// ---------- Generales por prorratear ----------
function seccionGenerales(zona, ctx, sigue) {
  zona.innerHTML = `<p class="nota">Todo lo que no se cargó a un área: compras y pagos generales o de una granja sin área, gastos de granja sin área y salidas de
      almacén sin área. Aquí se juntan para tener criterios al repartirlos después.</p>
    <form class="filtros" id="filtros-generales"><label>Desde<input type="date" name="desde" value="${hoy().slice(0, 8)}01"></label>
      <label>Hasta<input type="date" name="hasta" value="${hoy()}"></label></form><div id="lista-generales"></div>`;
  const f = zona.querySelector('form'), z = zona.querySelector('#lista-generales');
  const cargar = async () => {
    cargando(z);
    try {
      const filas = await api.generalesPorProrratear(f.desde.value, f.hasta.value);
      if (!sigue()) return;
      const agrupa = (k) => { const m = new Map(); filas.forEach((x) => m.set(x[k] || 'Empresa (sin granja)', (m.get(x[k] || 'Empresa (sin granja)') || 0) + Number(x.importe))); return [...m.entries()].sort((a, b) => b[1] - a[1]); };
      const total = filas.reduce((s, x) => s + Number(x.importe), 0);
      z.innerHTML = filas.length ? `<div class="kpis"><div class="kpi"><span>Por prorratear</span><b>${fmt.dinero(total)}</b><small>${filas.length} registros</small></div></div>
        <div class="graficas margen-arriba"><div><h3>Por granja</h3><table><tbody>${agrupa('granja').map(([k, v]) => `<tr><td>${esc(k)}</td><td class="num">${fmt.dinero(v)}</td></tr>`).join('')}</tbody></table></div>
          <div><h3>Por rubro</h3><table><tbody>${agrupa('rubro').map(([k, v]) => `<tr><td>${esc(k)}</td><td class="num">${fmt.dinero(v)}</td></tr>`).join('')}</tbody></table></div></div>
        <h3>Detalle</h3><div class="tabla-scroll"><table id="tabla-generales"><thead><tr><th>Fecha</th><th>Origen</th><th>Granja</th><th>Concepto</th><th>Rubro</th><th class="num">Importe</th></tr></thead>
        <tbody>${filas.map((x) => `<tr><td>${fmt.fecha(x.fecha)}</td><td>${esc(x.origen)}</td><td>${esc(x.granja || 'Empresa')}</td><td>${esc(x.concepto)}<small>${esc(x.detalle || '')}</small></td>
          <td>${esc(x.rubro || '')}</td><td class="num">${fmt.dinero(x.importe)}</td></tr>`).join('')}</tbody></table></div>`
        : '<p class="vacio">Nada general en estas fechas.</p>';
    } catch (e) { if (sigue()) errorEn(z, e); }
  };
  f.addEventListener('change', cargar); cargar();
}

// ---------- Familia ----------
function seccionFamilia(zona, ctx, sigue) {
  const familia = ctx.categorias.find((c) => c.nombre === 'Familia');
  zona.innerHTML = `<p class="nota">Pagos de la categoría Familia. Lo que se paga a nombre de un hermano es suyo; lo que es de toda la familia se reparte igual entre los ${ctx.familiares.length}.</p>
    <form class="filtros" id="filtros-familia"><label>Desde<input type="date" name="desde" value="${hoy().slice(0, 4)}-01-01"></label><label>Hasta<input type="date" name="hasta" value="${hoy()}"></label></form>
    <div id="saldos-familia"></div>
    ${ctx.puede && familia ? '<button type="button" class="boton boton-primario margen-arriba" id="nuevo-familia">Registrar pago de la familia</button>' : ''}`;
  const f = zona.querySelector('form'), z = zona.querySelector('#saldos-familia');
  const cargar = async () => {
    cargando(z);
    try {
      const filas = await api.saldosFamilia(f.desde.value, f.hasta.value);
      if (!sigue()) return;
      z.innerHTML = `<div class="tabla-scroll"><table id="tabla-familia"><thead><tr><th>Hermano</th><th class="num">Pagos a su nombre</th><th class="num">Su parte de lo general</th><th class="num">Total</th></tr></thead>
        <tbody>${filas.map((x) => `<tr><td>${esc(x.familiar)}</td><td class="num">${fmt.dinero(x.directo)}<small>${x.movimientos} pagos</small></td><td class="num">${fmt.dinero(x.parte_general)}</td><td class="num"><b>${fmt.dinero(x.total)}</b></td></tr>`).join('')}
        <tr class="fila-grupo"><td>Total</td><td class="num">${fmt.dinero(filas.reduce((s, x) => s + Number(x.directo), 0))}</td><td class="num">${fmt.dinero(filas.reduce((s, x) => s + Number(x.parte_general), 0))}</td>
          <td class="num">${fmt.dinero(filas.reduce((s, x) => s + Number(x.total), 0))}</td></tr></tbody></table></div>`;
    } catch (e) { if (sigue()) errorEn(z, e); }
  };
  zona.querySelector('#nuevo-familia')?.addEventListener('click', () => { prepararPago({ categoria_egreso_id: familia.id, aplicaciones: [] }); location.hash = '#/compras/pagos'; });
  f.addEventListener('change', cargar); cargar();
}
