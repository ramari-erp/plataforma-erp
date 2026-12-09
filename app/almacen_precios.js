// Almacén → Artículos y precios: corregir nombre, código, unidad, categoría, mínimo, piezas por paquete y costo de cada artículo.
// Cada cambio queda en la bitácora (quién, cuándo, antes → después). El costo que se corrige es el del inventario inicial:
// el kárdex se recalcula y las salidas pasadas quedan con el costo bueno.
import { api } from './api.js';
import { esc, fmt, aviso, cargando, errorEn } from './ui.js';
import { sesion } from './sesion.js';
import { normalizar } from './materias.js';
import { CATEGORIAS, UNIDADES, cant, numero, opcionesAlmacen } from './almacen_comun.js';

const CAMPOS = { nombre: 'Nombre', codigo: 'Código', unidad: 'Unidad', categoria: 'Categoría', minimo: 'Mínimo', piezas_por_paquete: 'Piezas por paquete',
  activo: 'Activo', costo: 'Costo' };

export function seccionArticulosPrecios(zona, ctx) {
  const puede = sesion.puedeCapturar('almacen');
  const almInicial = ctx.central?.id ?? ctx.almacenesVer[0]?.id;
  zona.innerHTML = `
    <p class="nota">Aquí se corrigen los artículos y sus precios. En almacén todo se cuenta <b>por pieza</b>: si algo se compra en paquete
      (caja de 100 agujas), anota cuántas piezas trae y el costo por pieza. El costo que se corrige es el del inventario inicial; lo que ya
      salió se recalcula con el costo nuevo. Cada cambio queda en la bitácora de abajo.</p>
    <form class="filtros" id="filtros-precios">
      <label>Almacén<select name="almacen">${opcionesAlmacen(ctx.almacenesVer, almInicial)}</select></label>
      <label>Buscar<input name="buscar" placeholder="Nombre o código"></label>
      <label>Categoría<select name="categoria"><option value="">Todas</option>${CATEGORIAS.map((c) => `<option>${c}</option>`).join('')}</select></label>
      <label class="casilla"><input type="checkbox" name="sin_costo"> Solo sin costo</label>
      <label class="casilla"><input type="checkbox" name="revisar"> Solo por revisar</label>
    </form>
    ${puede ? `<div class="rejilla margen-arriba">
      <label class="ancho2">Motivo de la corrección <input name="motivo" placeholder="Ej. factura FV-120, caja de 100, nombre mal escrito"></label>
      <label class="casilla"><input type="checkbox" name="todos" checked> El costo aplica en todos los almacenes</label></div>` : ''}
    <div id="lista-precios"></div>
    <h2 class="margen-arriba">Bitácora de correcciones</h2>
    <div id="bitacora-precios"></div>`;
  const f = zona.querySelector('#filtros-precios');
  const lista = zona.querySelector('#lista-precios');
  const bitacora = zona.querySelector('#bitacora-precios');
  let exis = new Map(), iniciales = new Map(), correcciones = [];

  const pintar = () => {
    const t = normalizar(f.buscar.value);
    const vis = ctx.articulos.filter((a) => (!t || normalizar(`${a.codigo || ''} ${a.nombre}`).includes(t))
      && (!f.categoria.value || a.categoria === f.categoria.value) && (!f.revisar.checked || !a.revisado)
      && (!f.sin_costo.checked || exis.get(a.id)?.costo_promedio == null))
      .sort((a, b) => Number(a.revisado) - Number(b.revisado) || a.nombre.localeCompare(b.nombre)).slice(0, 200);
    const dis = puede ? '' : 'disabled';
    lista.innerHTML = vis.length ? `<div class="tabla-scroll"><table class="tabla-captura tabla-precios"><thead><tr><th>Artículo · código · unidad · categoría</th>
      <th class="num">Mínimo</th><th class="num">Piezas por paquete</th><th class="num">Existencia</th><th class="num">Costo inicial $</th><th class="num">Costo promedio</th><th></th></tr></thead>
      <tbody>${vis.map((a) => { const e = exis.get(a.id); const i = iniciales.get(a.id); return `<tr data-id="${a.id}">
        <td class="celda-articulo"><input name="nombre" value="${esc(a.nombre)}" ${dis} aria-label="Nombre">
          <div class="datos-articulo"><input name="codigo" value="${esc(a.codigo || '')}" placeholder="Código" ${dis} aria-label="Código">
          <select name="unidad" ${dis} aria-label="Unidad">${[...new Set([a.unidad, ...UNIDADES])].map((u) => `<option ${u === a.unidad ? 'selected' : ''}>${esc(u)}</option>`).join('')}</select>
          <select name="categoria" ${dis} aria-label="Categoría">${CATEGORIAS.map((c) => `<option ${c === a.categoria ? 'selected' : ''}>${c}</option>`).join('')}</select>
          ${a.revisado ? '' : '<span class="estado estado-parcial">Por revisar</span>'}</div></td>
        <td class="num"><input type="number" class="celda-num celda-chica" name="minimo" min="0" step="any" value="${a.minimo ?? ''}" ${dis} aria-label="Mínimo"></td>
        <td class="num"><input type="number" class="celda-num celda-chica" name="piezas_por_paquete" min="1" step="any" value="${a.piezas_por_paquete ?? ''}" placeholder="—" ${dis} aria-label="Piezas por paquete"></td>
        <td class="num">${cant(e?.existencia || 0, a.unidad)}</td>
        <td class="num">${i ? `<input type="number" class="celda-num celda-chica" name="costo" min="0" step="0.0001" value="${i.costo_unitario ?? ''}" placeholder="sin costo" ${dis} aria-label="Costo inicial de ${esc(a.nombre)}">`
          : '<small title="Sin inventario inicial en este almacén: su costo viene de sus entradas">De sus entradas</small>'}</td>
        <td class="num">${e?.costo_promedio != null ? fmt.dinero(e.costo_promedio) : '<span class="estado estado-parcial">Sin costo</span>'}</td>
        <td class="acciones">${puede ? '<button type="button" class="boton boton-chico" data-guardar>Guardar</button>' : ''}
          ${sesion.esAdmin() && !a.revisado ? '<button type="button" class="boton boton-chico boton-primario" data-aceptar>Aceptar</button>' : ''}</td></tr>`; }).join('')}</tbody></table></div>
      ${vis.length === 200 ? '<p class="nota">Se muestran 200; usa el buscador o la categoría.</p>' : ''}`
      : '<p class="vacio">Nada con ese filtro.</p>';
    pintarBitacora();
  };

  const pintarBitacora = () => {
    const t = normalizar(f.buscar.value);
    const vis = correcciones.filter((c) => !t || normalizar(`${c.codigo || ''} ${c.articulo}`).includes(t)).slice(0, 100);
    const valor = (c, v) => (v == null || v === '' ? '—' : c.campo === 'costo' ? fmt.dinero(v) : esc(v));
    bitacora.innerHTML = vis.length ? `<div class="tabla-scroll"><table><thead><tr><th>Fecha</th><th>Artículo</th><th>Cambio</th><th>Motivo</th><th>Quién</th></tr></thead>
      <tbody>${vis.map((c) => `<tr><td>${fmt.fecha(c.creado_en.slice(0, 10))}</td><td>${esc(c.articulo)}${c.almacen ? `<small>${esc(c.almacen)}</small>` : ''}</td>
        <td>${esc(CAMPOS[c.campo] || c.campo)}: ${valor(c, c.antes)} → <b>${valor(c, c.despues)}</b></td><td>${esc(c.motivo || '')}</td><td>${esc(c.usuario || '')}</td></tr>`).join('')}</tbody></table></div>`
      : '<p class="vacio">Sin correcciones todavía.</p>';
  };

  const cargar = async () => {
    cargando(lista);
    try {
      const alm = Number(f.almacen.value);
      const [ex, ini, cor] = await Promise.all([api.existenciasAlm({ almacen: alm }), api.costosInicialesAlm(alm), api.correccionesAlm()]);
      exis = new Map(ex.map((x) => [x.articulo_id, x]));
      iniciales = new Map(ini.map((x) => [x.articulo_id, x]));
      correcciones = cor;
      pintar();
    } catch (e) { errorEn(lista, e); }
  };

  lista.addEventListener('click', async (ev) => {
    const tr = ev.target.closest('tr[data-id]');
    const b = ev.target.closest('[data-guardar],[data-aceptar]');
    if (!tr || !b) return;
    const a = ctx.articulos.find((x) => String(x.id) === tr.dataset.id);
    const motivo = zona.querySelector('[name=motivo]')?.value.trim() || null;
    b.disabled = true;
    try {
      if (b.matches('[data-aceptar]')) {
        await api.corregirArticulo(a.id, { revisado: true }, motivo);
        a.revisado = true;
        aviso(`${a.nombre}: aceptado.`);
        pintar(); return;
      }
      const v = (n) => tr.querySelector(`[name=${n}]`);
      const nuevo = { nombre: v('nombre').value.trim().replace(/\s+/g, ' ').toUpperCase(), codigo: v('codigo').value.trim().toUpperCase() || null,
        unidad: v('unidad').value, categoria: v('categoria').value, minimo: numero(v('minimo').value), piezas_por_paquete: numero(v('piezas_por_paquete').value) };
      if (!nuevo.nombre) throw new Error('El nombre no puede quedar vacío.');
      if (nuevo.piezas_por_paquete != null && !(nuevo.piezas_por_paquete > 0)) throw new Error('Las piezas por paquete deben ser mayores a cero.');
      const cambios = Object.fromEntries(Object.entries(nuevo).filter(([k, x]) => (x ?? null) !== (k === 'minimo' || k === 'piezas_por_paquete'
        ? (a[k] == null ? null : Number(a[k])) : (a[k] ?? null))));
      const ini = iniciales.get(a.id);
      const costo = v('costo') ? numero(v('costo').value) : undefined;
      const cambiaCosto = costo !== undefined && costo !== (ini?.costo_unitario == null ? null : Number(ini.costo_unitario));
      if (costo != null && costo < 0) throw new Error('El costo no puede ser negativo.');
      if (!Object.keys(cambios).length && !cambiaCosto) { aviso('No hay cambios.'); return; }
      if (Object.keys(cambios).length) { await api.corregirArticulo(a.id, cambios, motivo); Object.assign(a, cambios); }
      if (cambiaCosto) {
        const todos = zona.querySelector('[name=todos]')?.checked;
        await api.corregirCostoAlm(a.id, costo, todos ? null : Number(f.almacen.value), motivo);
      }
      aviso(`${a.nombre}: corregido.`);
      await cargar();
    } catch (e) { aviso(e.message, 'error'); } finally { b.disabled = false; }
  });
  f.almacen.addEventListener('change', cargar);
  f.buscar.addEventListener('input', pintar);
  ['categoria', 'sin_costo', 'revisar'].forEach((n) => f[n].addEventListener('change', pintar));
  cargar();
}
