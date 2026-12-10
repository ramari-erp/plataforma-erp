// Almacén → Entradas (compras y llegadas directas, con factura) y Salidas (directas o consumo del almacén de granja).
import { api } from './api.js';
import { campoSitio, enlazarSitio, mostrarSitio } from './sitios.js';
import { esc, fmt, hoy, aviso, cargando, errorEn } from './ui.js';
import { sesion } from './sesion.js';
import { listaArticulos, altaArticulo, nombreArea, cant, numero, opcionesAlmacen, opcionesGranja, opcionesArea } from './almacen_comun.js';

// Tabla de renglones reutilizable. conCosto: entradas (costo unitario e importe); si no, muestra la existencia.
function renglones(cont, arts, { conCosto, existencia = () => null, alCambiar = () => {} }) {
  const fila = (r = {}) => `<tr>
    <td><input name="articulo" list="${arts.id}" value="${esc(r.etiqueta || '')}" placeholder="Busca por nombre o código" aria-label="Artículo"></td>
    <td class="num"><input type="number" class="celda-num" name="cantidad" min="0" step="any" inputmode="decimal" value="${r.cantidad ?? ''}" aria-label="Cantidad"></td>
    ${conCosto ? `<td class="num"><input type="number" class="celda-num" name="costo" min="0" step="0.0001" inputmode="decimal" value="${r.costo ?? ''}" aria-label="Costo unitario"></td><td class="num importe">—</td>`
      : '<td class="num hay">—</td>'}
    <td><button type="button" class="boton boton-chico" data-quitar>Quitar</button></td></tr>`;
  cont.innerHTML = `<div class="tabla-scroll"><table class="tabla-captura"><thead><tr><th>Artículo</th><th class="num">Cantidad</th>
      ${conCosto ? '<th class="num">Costo unitario $</th><th class="num">Importe</th>' : '<th class="num">Hay</th>'}<th></th></tr></thead><tbody></tbody></table></div>
    <button type="button" class="boton boton-chico" data-mas>+ Otro artículo</button>
    <button type="button" class="boton boton-chico" data-no-esta>No está en la lista</button><div data-alta></div>`;
  const cuerpo = cont.querySelector('tbody');
  const actualizar = () => {
    let total = 0;
    for (const tr of cuerpo.querySelectorAll('tr')) {
      const a = arts.buscar(tr.querySelector('[name=articulo]').value);
      const c = numero(tr.querySelector('[name=cantidad]').value) || 0;
      if (conCosto) {
        const imp = c * (numero(tr.querySelector('[name=costo]').value) || 0);
        tr.querySelector('.importe').textContent = imp ? fmt.dinero(imp) : '—'; total += imp;
      } else {
        const hay = a ? existencia(a.id) : null;
        tr.querySelector('.hay').innerHTML = a ? `<span class="${hay != null && c > hay ? 'dif-menos' : ''}">${cant(hay || 0, a.unidad)}</span>` : '—';
      }
    }
    alCambiar(total);
  };
  cuerpo.addEventListener('input', actualizar);
  cont.addEventListener('click', async (ev) => {
    if (ev.target.closest('[data-quitar]')) { ev.target.closest('tr').remove(); if (!cuerpo.children.length) cuerpo.innerHTML = fila(); actualizar(); }
    if (ev.target.closest('[data-mas]')) cuerpo.insertAdjacentHTML('beforeend', fila());
    if (ev.target.closest('[data-no-esta]')) {
      const a = await altaArticulo(cont.querySelector('[data-alta]'), arts.ctx);
      if (!a) return;
      document.getElementById(arts.id).outerHTML = arts.html();
      let vacia = [...cuerpo.querySelectorAll('[name=articulo]')].find((i) => !i.value);
      if (!vacia) { cuerpo.insertAdjacentHTML('beforeend', fila()); vacia = cuerpo.lastElementChild.querySelector('[name=articulo]'); }
      vacia.value = arts.etiqueta(a); actualizar();
    }
  });
  return {
    fijar(lista) { cuerpo.innerHTML = (lista.length ? lista : [{}, {}, {}]).map(fila).join(''); actualizar(); },
    leer() {
      const out = [];
      for (const tr of cuerpo.querySelectorAll('tr')) {
        const texto = tr.querySelector('[name=articulo]').value.trim();
        const c = numero(tr.querySelector('[name=cantidad]').value);
        if (!texto && !c) continue;
        const a = arts.buscar(texto);
        if (!a) throw new Error(`"${texto}" no está en el catálogo. Elige de la lista o usa "No está en la lista".`);
        if (!c || c <= 0) throw new Error(`Escribe la cantidad de ${a.nombre}.`);
        const r = { articulo_id: a.id, cantidad: c };
        if (conCosto) {
          const costo = numero(tr.querySelector('[name=costo]').value);
          if (costo == null) throw new Error(`Escribe el costo unitario de ${a.nombre}.`);
          r.costo_unitario = costo;
        }
        out.push(r);
      }
      if (!out.length) throw new Error('Agrega al menos un artículo.');
      return out;
    },
    actualizar,
  };
}

// Historial con filtros, ver detalle, editar y (administrador) eliminar.
function historial(zona, ctx, { tipo, cargar, renglonesDe, columnas, alEditar }) {
  zona.innerHTML = `<form class="filtros">
      <label>Almacén<select name="almacen"><option value="">Todos</option>${opcionesAlmacen(ctx.almacenesVer)}</select></label>
      <label>Desde<input type="date" name="desde" value="${hoy(-30)}"></label><label>Hasta<input type="date" name="hasta" value="${hoy()}"></label>
    </form><div data-lista></div>`;
  const f = zona.querySelector('form');
  const lista = zona.querySelector('[data-lista]');
  let filas = [];
  const pintar = async () => {
    cargando(lista);
    try {
      filas = await cargar({ almacen: f.almacen.value || null, desde: f.desde.value, hasta: f.hasta.value });
      if (!filas.length) { lista.innerHTML = '<p class="vacio">No hay registros con ese filtro.</p>'; return; }
      const total = filas.reduce((s, x) => s + Number(x.importe || 0), 0);
      lista.innerHTML = `<p class="nota">${filas.length} registro${filas.length === 1 ? '' : 's'} · <b>${fmt.dinero(total)}</b></p>
        <div class="tabla-scroll"><table><thead><tr><th>Fecha</th>${columnas.map(([t]) => `<th>${t}</th>`).join('')}<th class="num">Importe</th><th>Capturó</th><th></th></tr></thead>
        <tbody>${filas.map((x) => `<tr data-fila="${x.id}"><td>${fmt.fecha(x.fecha)}<small>#${x.id}</small></td>${columnas.map(([, celda]) => `<td>${celda(x)}</td>`).join('')}
          <td class="num">${x.importe != null ? fmt.dinero(x.importe) : '—'}</td><td>${esc(x.capturado_por || '—')}<small>${esc(fmt.hora(x.capturado_en))}</small></td>
          <td class="acciones"><button type="button" class="boton boton-chico" data-ver="${x.id}">Ver</button>
            ${x.archivo ? `<button type="button" class="boton boton-chico" data-archivo="${esc(x.archivo)}">Factura</button>` : ''}
            ${ctx.almacenesCaptura.some((a) => a.id === x.almacen_id) ? `<button type="button" class="boton boton-chico" data-editar="${x.id}">Editar</button>` : ''}
            ${sesion.esAdmin() ? `<button type="button" class="boton boton-chico boton-peligro" data-eliminar="${x.id}">Eliminar</button>` : ''}</td></tr>`).join('')}</tbody></table></div>`;
    } catch (e) { errorEn(lista, e); }
  };
  lista.addEventListener('click', async (ev) => {
    const b = ev.target.closest('button');
    if (!b) return;
    const tr = b.closest('tr');
    try {
      if (b.dataset.ver) {
        if (tr.nextElementSibling?.classList.contains('detalle')) { tr.nextElementSibling.remove(); return; }
        const rs = await renglonesDe(Number(b.dataset.ver));
        tr.insertAdjacentHTML('afterend', `<tr class="detalle"><td colspan="${columnas.length + 4}"><table class="tabla-detalle"><thead><tr><th>Artículo</th><th class="num">Cantidad</th>${tipo === 'entrada' ? '<th class="num">Costo unitario</th><th class="num">Importe</th>' : ''}</tr></thead>
          <tbody>${rs.map((r) => `<tr><td>${esc(r.articulos?.nombre || '')}</td><td class="num">${cant(r.cantidad, r.articulos?.unidad)}</td>${tipo === 'entrada' ? `<td class="num">${fmt.dinero(r.costo_unitario)}</td><td class="num">${fmt.dinero(r.cantidad * r.costo_unitario)}</td>` : ''}</tr>`).join('')}</tbody></table></td></tr>`);
      } else if (b.dataset.archivo) {
        window.open(await api.ligaFactura(b.dataset.archivo), '_blank', 'noopener');
      } else if (b.dataset.editar) {
        const x = filas.find((y) => String(y.id) === b.dataset.editar);
        alEditar(x, await renglonesDe(x.id));
      } else if (b.dataset.eliminar) {
        if (b.dataset.confirmar !== 'si') { b.dataset.confirmar = 'si'; b.textContent = 'Confirmar'; return; }
        await api.eliminarDocumentoAlm(tipo === 'entrada' ? 'entradas_alm' : 'salidas_alm', Number(b.dataset.eliminar));
        aviso('Eliminado; el inventario se recalculó.'); pintar();
      }
    } catch (e) { aviso(e.message, 'error'); }
  });
  f.addEventListener('change', pintar);
  pintar();
  return pintar;
}

// ---------- Entradas ----------
export function seccionEntradas(zona, ctx) {
  const puede = ctx.almacenesCaptura.length > 0;
  const arts = { ...listaArticulos(ctx, 'dl-art-entradas'), ctx };
  zona.innerHTML = `${arts.html()}
    ${puede ? `<form class="tarjeta formulario" id="form-entrada" autocomplete="off">
      <h2 id="titulo-entrada">Registrar entrada</h2>
      <p class="nota">Compras que llegan al almacén central, o insumos que llegan directo al almacén de una granja (como el empaque).</p>
      <div class="rejilla">
        <label>Fecha<input type="date" name="fecha" value="${hoy()}" required></label>
        <label class="ancho2">Almacén<select name="almacen" required>${opcionesAlmacen(ctx.almacenesCaptura, ctx.almacenesCaptura.find((a) => !a.granja_id)?.id)}</select></label>
        <label>Proveedor<select name="proveedor"><option value="">—</option></select></label>
        <label>Factura<input name="factura" maxlength="60" placeholder="Número"></label>
        <label class="ancho2">PDF o foto de la factura<input type="file" name="archivo" accept="application/pdf,image/*" capture="environment"><small class="ayuda" id="archivo-actual"></small></label>
        <label class="ancho2">Notas<input name="notas" maxlength="300"></label>
      </div>
      <div id="nuevo-proveedor" class="oculto"><div class="rejilla"><label class="ancho2">Proveedor nuevo<input name="np_nombre" maxlength="120"></label>
        <div class="en-linea"><button type="button" class="boton boton-chico boton-primario" id="btn-np">Agregar</button><button type="button" class="boton boton-chico" id="btn-np-no">Cancelar</button></div></div></div>
      <h3>Artículos</h3><div id="renglones-entrada"></div>
      <div class="kpis"><div class="kpi"><span>Total de la entrada</span><b id="total-entrada">$0.00</b></div></div>
      <button class="boton boton-primario" type="submit">Guardar entrada</button>
      <button class="boton oculto" type="button" id="btn-cancelar-entrada">Cancelar edición</button>
    </form>` : ''}
    <h2>Entradas registradas</h2><div id="historial-entradas"></div>`;
  let recargar = () => {};
  let alEditar = null;
  if (puede) {
    const form = zona.querySelector('#form-entrada');
    const tabla = renglones(form.querySelector('#renglones-entrada'), arts, { conCosto: true, alCambiar: (t) => { form.querySelector('#total-entrada').textContent = fmt.dinero(t); } });
    tabla.fijar([]);
    let proveedores = [];
    const pintarProv = (sel = '') => { form.proveedor.innerHTML = `<option value="">—</option>${proveedores.map((p) => `<option value="${p.id}">${esc(p.nombre)}</option>`).join('')}<option value="__nuevo__">+ Proveedor nuevo…</option>`; form.proveedor.value = String(sel); };
    api.proveedores().then((p) => { proveedores = p; pintarProv(); }).catch(() => pintarProv());
    form.proveedor.addEventListener('change', () => form.querySelector('#nuevo-proveedor').classList.toggle('oculto', form.proveedor.value !== '__nuevo__'));
    form.querySelector('#btn-np-no').onclick = () => { form.querySelector('#nuevo-proveedor').classList.add('oculto'); pintarProv(); };
    form.querySelector('#btn-np').onclick = async () => {
      const nombre = form.np_nombre.value.trim().toUpperCase();
      if (!nombre) return;
      try { const p = await api.crearProveedor(nombre); proveedores.push(p); pintarProv(p.id); form.querySelector('#nuevo-proveedor').classList.add('oculto'); form.np_nombre.value = ''; }
      catch (e) { aviso(e.message, 'error'); }
    };
    let editando = null;
    const limpiar = () => {
      editando = null; form.reset(); form.fecha.value = hoy(); tabla.fijar([]); pintarProv();
      form.querySelector('#titulo-entrada').textContent = 'Registrar entrada'; form.querySelector('#archivo-actual').textContent = '';
      form.querySelector('#btn-cancelar-entrada').classList.add('oculto'); form.classList.remove('editando');
    };
    form.querySelector('#btn-cancelar-entrada').onclick = limpiar;
    form.addEventListener('submit', async (ev) => {
      ev.preventDefault();
      const boton = form.querySelector('button[type=submit]'); boton.disabled = true;
      try {
        const rs = tabla.leer();
        if (form.proveedor.value === '__nuevo__') throw new Error('Agrega el proveedor nuevo o elige uno de la lista.');
        const archivo = form.archivo.files[0] ? await api.subirFactura(form.archivo.files[0]) : '';
        const id = await api.guardarEntradaAlm({ fecha: form.fecha.value, almacen_id: Number(form.almacen.value), proveedor_id: form.proveedor.value,
          factura: form.factura.value.trim(), archivo, notas: form.notas.value.trim() }, rs, editando?.id ?? null);
        aviso(editando ? `Entrada #${id} corregida.` : `Entrada #${id} guardada; el inventario ya se actualizó.`);
        limpiar(); recargar();
      } catch (e) { aviso(e.message, 'error'); } finally { boton.disabled = false; }
    });
    alEditar = (x, rs) => {
      editando = x;
      form.fecha.value = x.fecha; form.almacen.value = String(x.almacen_id); pintarProv(x.proveedor_id ?? '');
      form.factura.value = x.factura || ''; form.notas.value = x.notas || '';
      form.querySelector('#archivo-actual').textContent = x.archivo ? 'Ya tiene factura; sube otra solo si quieres reemplazarla.' : '';
      tabla.fijar(rs.map((r) => ({ etiqueta: arts.etiqueta(ctx.articulos.find((a) => a.id === r.articulo_id) || r.articulos), cantidad: r.cantidad, costo: r.costo_unitario })));
      form.querySelector('#titulo-entrada').textContent = `Editar entrada #${x.id}`;
      form.querySelector('#btn-cancelar-entrada').classList.remove('oculto'); form.classList.add('editando');
      form.scrollIntoView({ behavior: 'smooth', block: 'start' });
    };
  }
  recargar = historial(zona.querySelector('#historial-entradas'), ctx, {
    tipo: 'entrada', cargar: api.entradasAlm, renglonesDe: api.renglonesEntradaAlm, alEditar: (x, rs) => alEditar?.(x, rs),
    columnas: [['Almacén', (x) => esc(x.almacen)], ['Proveedor / factura', (x) => `${esc(x.proveedor || '—')}<small>${x.factura ? `Factura ${esc(x.factura)}` : 'Sin factura'}</small>`],
      ['Artículos', (x) => `${x.renglones}${x.notas ? `<small>${esc(x.notas)}</small>` : ''}`]],
  });
  return () => {};
}

// ---------- Salidas ----------
export function seccionSalidas(zona, ctx) {
  const puede = ctx.almacenesCaptura.length > 0;
  const arts = { ...listaArticulos(ctx, 'dl-art-salidas'), ctx };
  zona.innerHTML = `${arts.html()}
    ${puede ? `<form class="tarjeta formulario" id="form-salida" autocomplete="off">
      <h2 id="titulo-salida">Registrar salida</h2>
      <p class="nota">Salida sin pedido (urgencias) o lo que se usa del almacén de una granja. Se carga al costo de la granja y el área.</p>
      <div class="rejilla">
        <label>Fecha<input type="date" name="fecha" value="${hoy()}" required></label>
        <label class="ancho2">Sale de<select name="almacen" required>${opcionesAlmacen(ctx.almacenesCaptura)}</select></label>
        <label>Se carga a la granja<select name="granja" required>${opcionesGranja(ctx.granjas)}</select></label>
        <label>Área<select name="area">${opcionesArea('')}</select></label>
        ${campoSitio()}
        <label>Recibe<input name="recibe" maxlength="80" placeholder="Quién se lo llevó"></label>
        <label class="ancho2">Notas<input name="notas" maxlength="300"></label>
      </div>
      <h3>Artículos</h3><div id="renglones-salida"></div>
      <button class="boton boton-primario" type="submit">Guardar salida</button>
      <button class="boton oculto" type="button" id="btn-cancelar-salida">Cancelar edición</button>
    </form>` : ''}
    <h2>Salidas registradas</h2><div id="historial-salidas"></div>`;
  let recargar = () => {};
  let alEditar = null;
  if (puede) {
    const form = zona.querySelector('#form-salida');
    let exis = new Map();
    const tabla = renglones(form.querySelector('#renglones-salida'), arts, { conCosto: false, existencia: (id) => exis.get(id) ?? 0 });
    const alCambiarAlmacen = async () => {
      const a = ctx.almacenes.find((x) => String(x.id) === form.almacen.value);
      if (a?.granja_id) { form.granja.value = String(a.granja_id); form.granja.disabled = true; form.area.value = a.area || ''; }
      else form.granja.disabled = false;
      mostrarSitio(form);
      try { exis = new Map((await api.existenciasAlm({ almacen: Number(form.almacen.value) })).map((e) => [e.articulo_id, Number(e.existencia)])); } catch { exis = new Map(); }
      tabla.actualizar();
    };
    form.almacen.addEventListener('change', alCambiarAlmacen);
    enlazarSitio(form);
    tabla.fijar([]); alCambiarAlmacen();
    let editando = null;
    const limpiar = () => {
      editando = null; form.reset(); form.fecha.value = hoy(); tabla.fijar([]); alCambiarAlmacen();
      form.querySelector('#titulo-salida').textContent = 'Registrar salida';
      form.querySelector('#btn-cancelar-salida').classList.add('oculto'); form.classList.remove('editando');
    };
    form.querySelector('#btn-cancelar-salida').onclick = limpiar;
    form.addEventListener('submit', async (ev) => {
      ev.preventDefault();
      const boton = form.querySelector('button[type=submit]'); boton.disabled = true;
      try {
        const rs = tabla.leer();
        const id = await api.guardarSalidaAlm({ fecha: form.fecha.value, almacen_id: Number(form.almacen.value), granja_id: Number(form.granja.value),
          area: form.area.value, sitio: form.sitio.value, recibe: form.recibe.value.trim(), notas: form.notas.value.trim() }, rs, editando?.id ?? null);
        aviso(editando ? `Salida #${id} corregida.` : `Salida #${id} guardada.`);
        limpiar(); recargar();
      } catch (e) { aviso(e.message, 'error'); } finally { boton.disabled = false; }
    });
    alEditar = async (x, rs) => {
      editando = x;
      form.fecha.value = x.fecha; form.almacen.value = String(x.almacen_id); await alCambiarAlmacen();
      form.granja.value = String(x.granja_id); form.area.value = x.area || ''; form.recibe.value = x.recibe || ''; form.notas.value = x.notas || '';
      mostrarSitio(form); form.sitio.value = x.area === 'cerdos' ? (x.sitio ?? await api.sitioDe('salidas_alm', x.id).catch(() => '')) : '';
      tabla.fijar(rs.map((r) => ({ etiqueta: arts.etiqueta(ctx.articulos.find((a) => a.id === r.articulo_id) || r.articulos), cantidad: r.cantidad })));
      form.querySelector('#titulo-salida').textContent = `Editar salida #${x.id}`;
      form.querySelector('#btn-cancelar-salida').classList.remove('oculto'); form.classList.add('editando');
      form.scrollIntoView({ behavior: 'smooth', block: 'start' });
    };
  }
  recargar = historial(zona.querySelector('#historial-salidas'), ctx, {
    tipo: 'salida', cargar: api.salidasAlm, renglonesDe: api.renglonesSalidaAlm, alEditar: (x, rs) => alEditar?.(x, rs),
    columnas: [['Almacén', (x) => esc(x.almacen)], ['Se cargó a', (x) => `${esc(x.granja)}<small>${esc(nombreArea(x.area))}</small>`],
      ['Recibe', (x) => `${esc(x.recibe || '—')}${x.notas ? `<small>${esc(x.notas)}</small>` : ''}`]],
  });
  return () => {};
}
