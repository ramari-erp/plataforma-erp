// Almacén: pedidos de granja, entradas, salidas, existencias, corte semanal, cargos a granjas y catálogo de artículos.
import { api } from './api.js';
import { esc, fmt, hoy, aviso, cargando, errorEn } from './ui.js';
import { sesion } from './sesion.js';
import { normalizar } from './materias.js';
import { cargarContexto, CATEGORIAS, UNIDADES, nombreArea, cant, numero, opcionesAlmacen, opcionesGranja } from './almacen_comun.js';
import { seccionPedidos } from './almacen_pedidos.js';
import { seccionEntradas, seccionSalidas } from './almacen_movimientos.js';
import { seccionCorte } from './almacen_corte.js';

const SECCIONES = [
  { codigo: 'pedidos', nombre: 'Pedidos de granja', ver: () => sesion.puedeVer('almacen') || sesion.puedeVer('almacen_granja') },
  { codigo: 'porllegar', nombre: 'Por llegar', ver: () => sesion.puedeVer('almacen') || sesion.puedeVer('almacen_granja') },
  { codigo: 'entradas', nombre: 'Entradas', ver: () => sesion.puedeVer('almacen') || sesion.puedeVer('almacen_granja') },
  { codigo: 'salidas', nombre: 'Salidas', ver: () => sesion.puedeVer('almacen') || sesion.puedeVer('almacen_granja') },
  { codigo: 'existencias', nombre: 'Existencias', ver: () => sesion.puedeVer('almacen') || sesion.puedeVer('almacen_granja') },
  { codigo: 'corte', nombre: 'Corte semanal', ver: () => sesion.puedeVer('almacen') || sesion.puedeVer('almacen_granja') },
  { codigo: 'cargos', nombre: 'Cargos a granjas', ver: () => sesion.puedeVer('almacen') },
  { codigo: 'articulos', nombre: 'Artículos', ver: () => sesion.puedeVer('almacen') },
];

export function pantallaAlmacen(cont, seccion) {
  const permitidas = SECCIONES.filter((s) => s.ver());
  const actual = permitidas.find((s) => s.codigo === seccion) || permitidas[0];
  if (!actual) { cont.innerHTML = '<h1>Almacén</h1><div class="caja caja-info">No tienes permiso para ver el almacén.</div>'; return () => {}; }
  cont.innerHTML = `
    <h1>Almacén</h1>
    <nav class="pestanas" aria-label="Secciones de almacén">
      ${permitidas.map((s) => `<a href="#/almacen/${s.codigo}" class="${s === actual ? 'activo' : ''}">${esc(s.nombre)}</a>`).join('')}
    </nav>
    <section id="seccion-almacen"></section>`;
  const zona = cont.querySelector('#seccion-almacen');
  let soltar = () => {};
  let vivo = true;
  cargando(zona);
  cargarContexto().then((ctx) => {
    if (!vivo) return;
    const f = { pedidos: seccionPedidos, porllegar: porLlegar, entradas: seccionEntradas, salidas: seccionSalidas, existencias, corte: seccionCorte, cargos, articulos }[actual.codigo];
    soltar = f(zona, ctx) || (() => {});
  }).catch((e) => errorEn(zona, e));
  return () => { vivo = false; soltar(); };
}

// ---------- Existencias ----------
function existencias(zona, ctx) {
  zona.innerHTML = `
    <form class="filtros" id="filtros-exis">
      <label>Almacén<select name="almacen">${opcionesAlmacen(ctx.almacenesVer, ctx.almacenesCaptura.find((a) => !a.granja_id)?.id ?? ctx.almacenesCaptura[0]?.id ?? ctx.central?.id)}</select></label>
      <label>Buscar<input name="buscar" placeholder="Nombre o código"></label>
      <label>Categoría<select name="categoria"><option value="">Todas</option>${CATEGORIAS.map((c) => `<option>${c}</option>`).join('')}</select></label>
      <label class="casilla"><input type="checkbox" name="alertas"> Solo bajo mínimo o sin costo</label>
    </form>
    <p><button type="button" class="boton" id="btn-actualizar-inv">Actualizar inventario (conteo completo)</button></p>
    <div id="actualizar-inv"></div>
    <div id="lista-exis"></div>`;
  const f = zona.querySelector('#filtros-exis');
  const lista = zona.querySelector('#lista-exis');
  let filas = [];
  const pintar = () => {
    const t = normalizar(f.buscar.value);
    const vis = filas.filter((x) => (!t || normalizar(`${x.codigo || ''} ${x.articulo}`).includes(t)) && (!f.categoria.value || x.categoria === f.categoria.value)
      && (!f.alertas.checked || x.bajo_minimo || x.sin_costo) && (Number(x.existencia) !== 0 || t));
    const valor = filas.reduce((s, x) => s + Number(x.valor || 0), 0);
    const sinCosto = filas.filter((x) => x.sin_costo && Number(x.existencia) > 0).length;
    const bajo = filas.filter((x) => x.bajo_minimo).length;
    lista.innerHTML = `<div class="kpis">
        <div class="kpi"><span>Valor del inventario</span><b>${fmt.dinero(valor)}</b><small>${filas.filter((x) => Number(x.existencia) > 0).length} artículos con existencia</small></div>
        <div class="kpi ${bajo ? 'kpi-alerta' : ''}"><span>Bajo el mínimo</span><b>${bajo}</b></div>
        <div class="kpi ${sinCosto ? 'kpi-alerta' : ''}"><span>Sin costo</span><b>${sinCosto}</b><small>toman el precio de su próxima entrada</small></div></div>
      ${vis.length ? `<div class="tabla-scroll margen-arriba"><table><thead><tr><th>Artículo</th><th>Categoría</th><th class="num">Existencia</th><th class="num">Costo promedio</th><th class="num">Valor</th><th></th></tr></thead>
      <tbody>${vis.map((x) => `<tr class="${x.bajo_minimo || Number(x.existencia) < 0 ? 'fila-alerta' : ''}">
        <td>${esc(x.articulo)}<small>${esc(x.codigo || '')}${x.ultimo_conteo ? ` · contado ${fmt.fecha(x.ultimo_conteo)}` : ''}</small></td><td>${esc(x.categoria)}</td>
        <td class="num">${cant(x.existencia, x.unidad)}${x.minimo != null ? `<small>mínimo ${cant(x.minimo)}</small>` : ''}</td>
        <td class="num">${x.costo_promedio != null ? fmt.dinero(x.costo_promedio) : '<span class="estado estado-parcial">Sin costo</span>'}</td>
        <td class="num">${fmt.dinero(x.valor)}</td>
        <td class="acciones"><button type="button" class="boton boton-chico" data-kardex="${x.articulo_id}">Movimientos</button></td></tr>`).join('')}</tbody></table></div>`
        : '<p class="vacio">Nada con ese filtro.</p>'}`;
  };
  const cargar = async () => {
    cargando(lista);
    zona.querySelector('#btn-actualizar-inv').classList.toggle('oculto', !ctx.almacenesCaptura.some((a) => String(a.id) === f.almacen.value));
    try { filas = await api.existenciasAlm({ almacen: Number(f.almacen.value) }); pintar(); } catch (e) { errorEn(lista, e); }
  };
  f.almacen.addEventListener('change', () => { zona.querySelector('#actualizar-inv').innerHTML = ''; cargar(); });
  zona.querySelector('#btn-actualizar-inv').onclick = () => actualizarInventario(zona.querySelector('#actualizar-inv'), ctx, Number(f.almacen.value), filas, cargar);
  f.buscar.addEventListener('input', pintar);
  f.categoria.addEventListener('change', pintar);
  f.alertas.addEventListener('change', pintar);
  lista.addEventListener('click', async (ev) => {
    const b = ev.target.closest('[data-kardex]');
    if (!b) return;
    const tr = b.closest('tr');
    if (tr.nextElementSibling?.classList.contains('detalle')) { tr.nextElementSibling.remove(); return; }
    try {
      const movs = await api.kardexAlm(Number(f.almacen.value), Number(b.dataset.kardex));
      const tipos = { inicial: 'Inventario inicial', entrada: 'Entrada', ajuste: 'Ajuste por conteo', salida: 'Salida' };
      tr.insertAdjacentHTML('afterend', `<tr class="detalle"><td colspan="6"><table class="tabla-detalle"><thead><tr><th>Fecha</th><th>Movimiento</th><th class="num">Cantidad</th><th class="num">Costo</th><th class="num">Queda</th></tr></thead>
        <tbody>${movs.map((m) => `<tr><td>${fmt.fecha(m.fecha)}</td><td>${tipos[m.tipo]} ${m.origen === 'pedido' ? `· pedido #${m.origen_id}` : `#${m.origen_id}`}${m.granja ? `<small>${esc(m.granja)} · ${esc(nombreArea(m.area))}</small>` : ''}</td>
          <td class="num ${Number(m.cantidad) < 0 ? 'dif-menos' : ''}">${Number(m.cantidad) > 0 ? '+' : ''}${cant(m.cantidad)}</td><td class="num">${m.costo_unitario != null ? fmt.dinero(m.costo_unitario) : '—'}</td>
          <td class="num">${cant(m.existencia_despues)}</td></tr>`).join('') || '<tr><td colspan="5">Sin movimientos.</td></tr>'}</tbody></table></td></tr>`);
    } catch (e) { aviso(e.message, 'error'); }
  });
  cargar();
}

// ---------- Cargos a granjas (lo que alimenta el costo por kg) ----------
function cargos(zona, ctx) {
  zona.innerHTML = `
    <p class="nota">Todo lo que salió de los almacenes, cargado a cada granja y área a costo promedio. Lo cargado a "General" se repartirá entre las áreas de la granja al calcular costos.</p>
    <form class="filtros" id="filtros-cargos">
      <label>Desde<input type="date" name="desde" value="${hoy(-30)}"></label><label>Hasta<input type="date" name="hasta" value="${hoy()}"></label>
      <label>Granja<select name="granja"><option value="">Todas</option>${opcionesGranja(ctx.granjas)}</select></label>
    </form><div id="lista-cargos"></div>`;
  const f = zona.querySelector('#filtros-cargos');
  const lista = zona.querySelector('#lista-cargos');
  const pintar = async () => {
    cargando(lista);
    try {
      const filas = await api.cargosAlm({ desde: f.desde.value, hasta: f.hasta.value, granja: f.granja.value || null });
      if (!filas.length) { lista.innerHTML = '<p class="vacio">Sin salidas en ese periodo.</p>'; return; }
      const grupos = new Map();
      for (const x of filas) {
        const k = `${x.granja}|${x.area || ''}`;
        const g = grupos.get(k) || { granja: x.granja, area: x.area, total: 0, cats: new Map(), sinCosto: 0 };
        g.total += Number(x.importe); g.cats.set(x.categoria, (g.cats.get(x.categoria) || 0) + Number(x.importe));
        if (x.sin_costo) g.sinCosto += 1;
        grupos.set(k, g);
      }
      const total = filas.reduce((s, x) => s + Number(x.importe), 0);
      lista.innerHTML = `<div class="kpis"><div class="kpi"><span>Total cargado</span><b>${fmt.dinero(total)}</b><small>${filas.length} renglones</small></div></div>
        <div class="tabla-scroll margen-arriba"><table><thead><tr><th>Granja</th><th>Área</th><th>Por categoría</th><th class="num">Total</th></tr></thead>
        <tbody>${[...grupos.values()].sort((a, b) => a.granja.localeCompare(b.granja)).map((g) => `<tr>
          <td>${esc(g.granja)}</td><td>${esc(nombreArea(g.area))}</td>
          <td>${[...g.cats].sort((a, b) => b[1] - a[1]).map(([c, v]) => `${esc(c)}: ${fmt.dinero(v)}`).join('<br>')}${g.sinCosto ? `<small class="dif-menos">${g.sinCosto} renglón(es) sin costo todavía</small>` : ''}</td>
          <td class="num"><b>${fmt.dinero(g.total)}</b></td></tr>`).join('')}</tbody></table></div>`;
    } catch (e) { errorEn(lista, e); }
  };
  f.addEventListener('change', pintar);
  pintar();
}

// ---------- Catálogo de artículos ----------
function articulos(zona, ctx) {
  const puede = sesion.puedeCapturar('almacen');
  zona.innerHTML = `
    <p class="nota">Unidad, categoría y mínimo de cada artículo. Los que dan de alta los capturistas quedan <b>por revisar</b> hasta que el administrador los acepta.</p>
    <form class="filtros"><label>Buscar<input name="buscar" placeholder="Nombre o código"></label>
      <label class="casilla"><input type="checkbox" name="revisar"> Solo por revisar</label></form>
    <div id="lista-articulos"></div>`;
  const f = zona.querySelector('form');
  const lista = zona.querySelector('#lista-articulos');
  const pintar = () => {
    const t = normalizar(f.buscar.value);
    const vis = ctx.articulos.filter((a) => (!t || normalizar(`${a.codigo || ''} ${a.nombre}`).includes(t)) && (!f.revisar.checked || !a.revisado))
      .sort((a, b) => Number(a.revisado) - Number(b.revisado) || a.nombre.localeCompare(b.nombre)).slice(0, 300);
    lista.innerHTML = `<div class="tabla-scroll"><table class="tabla-captura"><thead><tr><th>Artículo</th><th>Unidad</th><th>Categoría</th><th class="num">Mínimo</th><th></th></tr></thead>
      <tbody>${vis.map((a) => `<tr data-id="${a.id}"><td>${esc(a.nombre)}<small>${esc(a.codigo || '')} ${a.revisado ? '' : '<span class="estado estado-parcial">Por revisar</span>'}</small></td>
        <td><select name="unidad" ${puede ? '' : 'disabled'}>${[...new Set([a.unidad, ...UNIDADES])].map((u) => `<option ${u === a.unidad ? 'selected' : ''}>${esc(u)}</option>`).join('')}</select></td>
        <td><select name="categoria" ${puede ? '' : 'disabled'}>${CATEGORIAS.map((c) => `<option ${c === a.categoria ? 'selected' : ''}>${c}</option>`).join('')}</select></td>
        <td class="num"><input type="number" class="celda-num" name="minimo" min="0" step="any" value="${a.minimo ?? ''}" ${puede ? '' : 'disabled'} aria-label="Mínimo"></td>
        <td class="acciones">${puede ? `<button type="button" class="boton boton-chico" data-guardar>Guardar</button>` : ''}${sesion.esAdmin() && !a.revisado ? '<button type="button" class="boton boton-chico boton-primario" data-aceptar>Aceptar</button>' : ''}</td></tr>`).join('')}</tbody></table></div>
      ${vis.length === 300 ? '<p class="nota">Se muestran los primeros 300; usa el buscador.</p>' : ''}`;
  };
  lista.addEventListener('click', async (ev) => {
    const tr = ev.target.closest('tr[data-id]');
    if (!tr) return;
    const a = ctx.articulos.find((x) => String(x.id) === tr.dataset.id);
    const cambios = ev.target.closest('[data-aceptar]') ? { revisado: true }
      : ev.target.closest('[data-guardar]') ? { unidad: tr.querySelector('[name=unidad]').value, categoria: tr.querySelector('[name=categoria]').value, minimo: numero(tr.querySelector('[name=minimo]').value) } : null;
    if (!cambios) return;
    try { await api.actualizarArticulo(a.id, cambios); Object.assign(a, cambios); aviso(`${a.nombre}: guardado.`); pintar(); } catch (e) { aviso(e.message, 'error'); }
  });
  f.addEventListener('input', pintar);
  pintar();
}

// ---------- Actualizar inventario: conteo completo que corrige el inventario de arranque ----------
function actualizarInventario(zona, ctx, almacenId, existencias, alTerminar) {
  const almacen = ctx.almacenes.find((a) => a.id === almacenId);
  const exis = new Map(existencias.map((e) => [e.articulo_id, e]));
  const valores = new Map();   // articulo_id → { cantidad, costo }
  zona.innerHTML = `
    <div class="tarjeta formulario">
      <h2>Actualizar inventario: ${esc(almacen?.nombre || '')}</h2>
      <p class="nota">Cuenten físicamente y escriban lo que hay. Esto <b>corrige</b> el inventario (no cuenta como faltante ni dispara alertas):
        a la fecha del conteo la existencia queda igual a lo contado, y lo que entre o salga después se suma o resta normalmente.
        Si saben el costo, escríbanlo; si no, el artículo toma el precio de su próxima entrada. Pueden hacerlo por partes (por categoría o anaquel).</p>
      <div class="rejilla">
        <label>Fecha del conteo<input type="date" name="fecha_inv" value="${hoy()}" max="${hoy()}"></label>
        <label>Buscar<input name="buscar_inv" placeholder="Nombre o código"></label>
        <label>Categoría<select name="categoria_inv"><option value="">Todas</option>${CATEGORIAS.map((c) => `<option>${c}</option>`).join('')}</select></label>
        <label class="casilla"><input type="checkbox" name="pendientes_inv"> Solo los que no he capturado</label>
      </div>
      <div id="tabla-inv"></div>
      <p class="nota" id="resumen-inv"></p>
      <button type="button" class="boton boton-primario" id="btn-guardar-inv">Guardar conteo</button>
      <button type="button" class="boton" id="btn-cerrar-inv">Cerrar</button>
    </div>`;
  const q = (n) => zona.querySelector(`[name=${n}]`);
  const tabla = zona.querySelector('#tabla-inv');
  const resumen = () => {
    const n = [...valores.values()].filter((v) => v.cantidad != null).length;
    zona.querySelector('#resumen-inv').textContent = n ? `${n} artículo${n === 1 ? '' : 's'} capturado${n === 1 ? '' : 's'} sin guardar.` : '';
  };
  const pintar = () => {
    const t = normalizar(q('buscar_inv').value);
    const vis = ctx.articulos.filter((a) => a.activo !== false && (!t || normalizar(`${a.codigo || ''} ${a.nombre}`).includes(t))
      && (!q('categoria_inv').value || a.categoria === q('categoria_inv').value) && (!q('pendientes_inv').checked || valores.get(a.id)?.cantidad == null));
    tabla.innerHTML = `<div class="tabla-scroll"><table class="tabla-captura"><thead><tr><th>Artículo</th><th class="num">Dice el sistema</th><th class="num">Contados</th><th class="num">Costo unitario $</th></tr></thead>
      <tbody>${vis.slice(0, 400).map((a) => { const e = exis.get(a.id); const v = valores.get(a.id) || {}; return `<tr data-art="${a.id}">
        <td>${esc(a.nombre)}<small>${esc(a.codigo || '')} · ${esc(a.categoria)}</small></td>
        <td class="num">${cant(e?.existencia || 0, a.unidad)}</td>
        <td class="num"><input type="number" class="celda-num" name="contado" min="0" step="any" inputmode="decimal" value="${v.cantidad ?? ''}" aria-label="Contados de ${esc(a.nombre)}"></td>
        <td class="num"><input type="number" class="celda-num" name="costo" min="0" step="0.01" inputmode="decimal" value="${v.costo ?? ''}" placeholder="${e?.costo_promedio != null ? Number(e.costo_promedio).toFixed(2) : 'sin costo'}" aria-label="Costo de ${esc(a.nombre)}"></td></tr>`; }).join('')}</tbody></table></div>
      ${vis.length > 400 ? '<p class="nota">Se muestran 400; usa el buscador o la categoría.</p>' : ''}`;
  };
  tabla.addEventListener('input', (ev) => {
    const tr = ev.target.closest('tr[data-art]');
    if (!tr) return;
    valores.set(Number(tr.dataset.art), { cantidad: numero(tr.querySelector('[name=contado]').value), costo: numero(tr.querySelector('[name=costo]').value) });
    resumen();
  });
  ['buscar_inv', 'categoria_inv', 'pendientes_inv'].forEach((n) => q(n).addEventListener(n === 'buscar_inv' ? 'input' : 'change', pintar));
  zona.querySelector('#btn-cerrar-inv').onclick = () => { zona.innerHTML = ''; };
  zona.querySelector('#btn-guardar-inv').onclick = async (ev) => {
    const renglones = [...valores].filter(([, v]) => v.cantidad != null).map(([id, v]) => ({ articulo_id: id, cantidad: v.cantidad, costo_unitario: v.costo ?? '' }));
    if (!renglones.length) return aviso('Escribe lo contado de al menos un artículo.', 'error');
    ev.target.disabled = true;
    try {
      const n = await api.actualizarInventarioAlm(almacenId, q('fecha_inv').value, renglones);
      aviso(`Inventario actualizado: ${n} artículo${n === 1 ? '' : 's'}.`);
      valores.clear(); resumen();
      await alTerminar();
      zona.innerHTML = '';
    } catch (e) { aviso(e.message, 'error'); } finally { ev.target.disabled = false; }
  };
  pintar();
  zona.scrollIntoView({ behavior: 'smooth', block: 'start' });
}

// ---------- Por llegar: compras para el almacén que todavía no llegan (o llegó una parte) ----------
function porLlegar(zona, ctx) {
  let vivo = true;
  zona.innerHTML = `<p class="nota">Lo que se compró para el almacén. Cuando llegue, escribe cuánto llegó y confirma: entra al inventario con su costo sin IVA.</p>
    <div id="lista-por-llegar"></div>`;
  const z = zona.querySelector('#lista-por-llegar');
  const cargar = async () => {
    cargando(z);
    try {
      const filas = await api.comprasPorLlegar();
      if (!vivo) return;
      const compras = [...new Map(filas.map((r) => [r.compra_id, r])).values()];
      const puede = (alm) => ctx.almacenesCaptura.some((a) => a.id === alm);
      z.innerHTML = compras.length ? compras.map((c) => {
        const rs = filas.filter((r) => r.compra_id === c.compra_id);
        return `<article class="tarjeta margen-arriba compra-por-llegar" data-compra="${c.compra_id}">
          <h3>${esc(c.proveedor)} <small>Compra #${c.compra_id} · ${fmt.fecha(c.fecha)} · ${esc(c.almacen)}${c.facturas ? ` · Factura ${esc(c.facturas)}` : ''}</small></h3>
          <p><span class="estado ${c.dias >= 7 ? 'estado-pendiente' : 'estado-parcial'}">${c.dias} días esperando</span></p>
          <div class="tabla-scroll"><table class="tabla-captura"><thead><tr><th>Artículo</th><th class="num">Se compró</th><th class="num">Ya llegó</th><th class="num">Falta</th><th class="num">Llegó ahora</th></tr></thead>
          <tbody>${rs.map((r) => `<tr><td>${esc(r.articulo)}</td><td class="num">${cant(r.cantidad, r.unidad)}</td><td class="num">${cant(r.recibida, r.unidad)}</td>
            <td class="num">${cant(r.pendiente, r.unidad)}</td><td class="num">${puede(c.almacen_id) ? `<input type="number" class="celda-num" min="0" max="${r.pendiente}" step="any" data-renglon="${r.renglon_id}" value="${Number(r.pendiente)}" aria-label="Llegó de ${esc(r.articulo)}">` : '—'}</td></tr>`).join('')}</tbody></table></div>
          ${puede(c.almacen_id) ? `<div class="en-linea margen-arriba"><label>Fecha<input type="date" name="fecha" value="${hoy()}" max="${hoy()}"></label>
            <label>Notas<input name="notas" placeholder="Opcional"></label><button type="button" class="boton boton-primario" data-recibir>Confirmar lo que llegó</button></div>` : ''}</article>`;
      }).join('') : '<p class="vacio">No hay compras pendientes de llegar.</p>';
      z.querySelectorAll('[data-recibir]').forEach((b) => { b.onclick = async () => {
        const art = b.closest('[data-compra]');
        const renglones = [...art.querySelectorAll('[data-renglon]')].map((i) => ({ renglon_id: Number(i.dataset.renglon), cantidad: Number(i.value || 0) })).filter((r) => r.cantidad > 0);
        if (!renglones.length) return aviso('Escribe cuánto llegó.');
        b.disabled = true;
        try {
          await api.recibirCompra(Number(art.dataset.compra), art.querySelector('[name=fecha]').value, renglones, art.querySelector('[name=notas]').value);
          aviso('Recibido: ya está en el inventario.'); cargar();
        } catch (e) { aviso(e.message, 'error'); b.disabled = false; }
      }; });
    } catch (e) { if (vivo) errorEn(z, e); }
  };
  cargar();
  return () => { vivo = false; };
}
