// Compras → Productos: el catálogo de lo que se compra fuera del almacén (servicios, refacciones, materiales…).
// Buscar, corregir nombre, unidad y rubro, desactivar, y aceptar los nuevos (administrador). Lo del almacén se corrige en Almacén.
import { api } from './api.js';
import { esc, aviso } from './ui.js';
import { sesion } from './sesion.js';
import { buscarEn } from './buscador.js';
import { RUBROS } from './compras.js';

export function seccionProductos(zona, ctx) {
  const admin = sesion.esAdmin();
  zona.innerHTML = `<p class="nota">Catálogo de productos y servicios que se compran (${ctx.productos.length.toLocaleString('es-MX')}). Al registrar una compra se eligen de aquí;
      lo que se agrega nuevo queda <b>por revisar</b>. Si ves dos que son lo mismo, desactiva uno. Los artículos del almacén se corrigen en Almacén → Artículos y precios.</p>
    <form class="filtros" id="filtros-productos"><label>Buscar<input name="buscar" placeholder="Nombre o código"></label>
      <label>Rubro<select name="rubro"><option value="">Todos</option><option value="-">Sin rubro</option>${RUBROS.map((r) => `<option>${r}</option>`).join('')}</select></label>
      <label class="casilla"><input type="checkbox" name="revisar"> Solo por revisar</label></form>
    <div id="lista-productos"></div>`;
  const f = zona.querySelector('#filtros-productos'), z = zona.querySelector('#lista-productos');
  const pintar = () => {
    let lista = ctx.productos.filter((p) => (!f.revisar.checked || !p.revisado)
      && (!f.rubro.value || (f.rubro.value === '-' ? !p.rubro : p.rubro === f.rubro.value)));
    lista = f.buscar.value.trim() ? buscarEn(lista, f.buscar.value).slice(0, 100)
      : lista.sort((a, b) => Number(a.revisado) - Number(b.revisado) || a.nombre.localeCompare(b.nombre)).slice(0, 100);
    z.innerHTML = lista.length ? `<div class="tabla-scroll"><table class="tabla-captura" id="tabla-productos"><thead><tr><th>Producto</th><th>Unidad</th><th>Rubro</th><th>Activo</th><th></th></tr></thead>
      <tbody>${lista.map((p) => `<tr data-id="${p.id}" class="${p.activo === false ? 'fila-inactiva' : ''}">
        <td><input name="nombre" value="${esc(p.nombre)}" ${ctx.puede ? '' : 'disabled'} aria-label="Nombre"><small>${esc(p.codigo || '')} ${p.revisado ? '' : '<span class="estado estado-parcial">Por revisar</span>'}</small></td>
        <td><input name="unidad" class="celda-corta" value="${esc(p.unidad || '')}" ${ctx.puede ? '' : 'disabled'} aria-label="Unidad"></td>
        <td><select name="rubro" ${ctx.puede ? '' : 'disabled'} aria-label="Rubro"><option value="">—</option>${RUBROS.map((r) => `<option ${r === p.rubro ? 'selected' : ''}>${r}</option>`).join('')}</select></td>
        <td><label class="casilla"><input type="checkbox" name="activo" ${p.activo === false ? '' : 'checked'} ${ctx.puede ? '' : 'disabled'}> Sí</label></td>
        <td class="acciones">${ctx.puede ? '<button type="button" class="boton boton-chico" data-guardar>Guardar</button>' : ''}
          ${admin && !p.revisado ? '<button type="button" class="boton boton-chico boton-primario" data-aceptar>Aceptar</button>' : ''}</td></tr>`).join('')}</tbody></table></div>
      ${lista.length === 100 ? '<p class="nota">Se muestran 100; usa el buscador.</p>' : ''}` : '<p class="vacio">Nada con ese filtro.</p>';
  };
  z.addEventListener('click', async (ev) => {
    const b = ev.target.closest('[data-guardar],[data-aceptar]');
    if (!b) return;
    const tr = b.closest('tr'), p = ctx.productos.find((x) => x.id === Number(tr.dataset.id)), v = (n) => tr.querySelector(`[name=${n}]`);
    const cambios = b.matches('[data-aceptar]') ? { revisado: true }
      : { nombre: v('nombre').value.trim().toUpperCase().replace(/\s+/g, ' '), unidad: v('unidad').value.trim() || null, rubro: v('rubro').value || null, activo: v('activo').checked };
    try {
      await api.corregirProductoCompra(p.id, cambios);
      Object.assign(p, cambios); delete p._norm;
      aviso(`${p.nombre}: guardado.`); pintar();
    } catch (e) { aviso(e.message, 'error'); }
  });
  f.buscar.addEventListener('input', pintar);
  f.rubro.addEventListener('change', pintar);
  f.revisar.addEventListener('change', pintar);
  pintar();
}
