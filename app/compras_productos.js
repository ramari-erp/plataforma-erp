// Compras → Productos: el catálogo de lo que se compra fuera del almacén (servicios, refacciones, materiales…).
// Buscar, corregir nombre, unidad y rubro, desactivar, y aceptar los nuevos (administrador). Lo del almacén se corrige en Almacén.
import { api } from './api.js';
import { esc, aviso } from './ui.js';
import { sesion } from './sesion.js';
import { buscarEn, autocompletar } from './buscador.js';
import { RUBROS } from './compras.js';

export function seccionProductos(zona, ctx) {
  const admin = sesion.esAdmin();
  zona.innerHTML = `<p class="nota">Catálogo de productos y servicios que se compran (${ctx.productos.length.toLocaleString('es-MX')}). Al registrar una compra se eligen de aquí;
      lo que se agrega nuevo queda <b>por revisar</b>. Si un nuevo es algo que ya existe con otro nombre (el de la factura), usa <b>"Es el mismo que…"</b>:
      queda como otro nombre del que ya existía y sus compras se pasan ahí. También puedes agregar otros nombres a mano; el buscador y el XML los reconocen.
      Los artículos del almacén se corrigen en Almacén → Artículos y precios.</p>
    <form class="filtros" id="filtros-productos"><label>Buscar<input name="buscar" placeholder="Nombre o código"></label>
      <label>Rubro<select name="rubro"><option value="">Todos</option><option value="-">Sin rubro</option>${RUBROS.map((r) => `<option>${r}</option>`).join('')}</select></label>
      <label class="casilla"><input type="checkbox" name="revisar"> Solo por revisar</label></form>
    <div id="lista-productos"></div>`;
  const f = zona.querySelector('#filtros-productos'), z = zona.querySelector('#lista-productos');
  const nombresDe = (clave) => (ctx.nombres || []).filter((n) => n.clave === clave);
  // Catálogo para "Es el mismo que…": artículos del almacén + productos activos (menos el propio)
  const catalogo = () => [...ctx.articulos.map((a) => ({ clave: `art:${a.id}`, nombre: a.nombre, codigo: a.codigo, detalle: 'almacén', otros: nombresDe(`art:${a.id}`).map((n) => n.nombre) })),
    ...ctx.productos.filter((x) => x.activo !== false).map((x) => ({ clave: `prod:${x.id}`, nombre: x.nombre, codigo: x.codigo, detalle: x.rubro || '', otros: nombresDe(`prod:${x.id}`).map((n) => n.nombre) }))];
  const recargarNombres = async () => { ctx.nombres = await api.nombresProductos(); };
  const pintar = () => {
    let lista = ctx.productos.filter((p) => (!f.revisar.checked || !p.revisado)
      && (!f.rubro.value || (f.rubro.value === '-' ? !p.rubro : p.rubro === f.rubro.value)));
    lista.forEach((p) => { p.otros = nombresDe(`prod:${p.id}`).map((n) => n.nombre); delete p._norm; });
    lista = f.buscar.value.trim() ? buscarEn(lista, f.buscar.value).slice(0, 100)
      : lista.sort((a, b) => Number(a.revisado) - Number(b.revisado) || a.nombre.localeCompare(b.nombre)).slice(0, 100);
    z.innerHTML = lista.length ? `<div class="tabla-scroll"><table class="tabla-captura" id="tabla-productos"><thead><tr><th>Producto</th><th>Unidad</th><th>Rubro</th><th>Activo</th><th></th></tr></thead>
      <tbody>${lista.map((p) => `<tr data-id="${p.id}" class="${p.activo === false ? 'fila-inactiva' : ''}">
        <td><input name="nombre" value="${esc(p.nombre)}" ${ctx.puede ? '' : 'disabled'} aria-label="Nombre"><small>${esc(p.codigo || '')} ${p.revisado ? '' : '<span class="estado estado-parcial">Por revisar</span>'}</small>
          ${nombresDe(`prod:${p.id}`).length ? `<small class="otros-nombres">También se llama: ${nombresDe(`prod:${p.id}`).map((n) => `<span class="etiqueta-nombre">${esc(n.nombre)}${ctx.puede ? ` <button type="button" class="boton-x" data-quitar-nombre="${n.id}" aria-label="Quitar ${esc(n.nombre)}">×</button>` : ''}</span>`).join(' ')}</small>` : ''}
          ${admin && !p.revisado ? '<div class="relacionar"><input name="mismo" placeholder="Es el mismo que… (busca el producto o artículo)" aria-label="Es el mismo que"><button type="button" class="boton boton-chico" data-relacionar>Relacionar</button></div>' : ''}
          ${ctx.puede && p.revisado ? '<div class="relacionar oculto" data-caja-nombre><input name="otro_nombre" placeholder="Otro nombre (como viene en la factura)" aria-label="Otro nombre"><button type="button" class="boton boton-chico" data-agregar-nombre>Agregar</button></div>' : ''}</td>
        <td><input name="unidad" class="celda-corta" value="${esc(p.unidad || '')}" ${ctx.puede ? '' : 'disabled'} aria-label="Unidad"></td>
        <td><select name="rubro" ${ctx.puede ? '' : 'disabled'} aria-label="Rubro"><option value="">—</option>${RUBROS.map((r) => `<option ${r === p.rubro ? 'selected' : ''}>${r}</option>`).join('')}</select></td>
        <td><label class="casilla"><input type="checkbox" name="activo" ${p.activo === false ? '' : 'checked'} ${ctx.puede ? '' : 'disabled'}> Sí</label></td>
        <td class="acciones">${ctx.puede ? '<button type="button" class="boton boton-chico" data-guardar>Guardar</button>' : ''}
          ${ctx.puede && p.revisado ? '<button type="button" class="boton boton-chico" data-otro-nombre>+ Otro nombre</button>' : ''}
          ${admin && !p.revisado ? '<button type="button" class="boton boton-chico boton-primario" data-aceptar>Aceptar</button>' : ''}</td></tr>`).join('')}</tbody></table></div>
      ${lista.length === 100 ? '<p class="nota">Se muestran 100; usa el buscador.</p>' : ''}` : '<p class="vacio">Nada con ese filtro.</p>';
  };
  autocompletar(z, { selector: '[name=mismo]', fuente: (input) => catalogo().filter((it) => it.clave !== `prod:${input.closest('tr').dataset.id}`),
    alElegir: (input, it) => { input.value = it.nombre; input.dataset.clave = it.clave; } });
  z.addEventListener('click', async (ev) => {
    const tr0 = ev.target.closest('tr');
    if (ev.target.closest('[data-otro-nombre]')) { tr0.querySelector('[data-caja-nombre]').classList.remove('oculto'); tr0.querySelector('[name=otro_nombre]').focus(); return; }
    const qn = ev.target.closest('[data-quitar-nombre]');
    if (qn) {
      try { await api.quitarNombreProducto(Number(qn.dataset.quitarNombre)); await recargarNombres(); aviso('Nombre quitado.'); pintar(); } catch (e) { aviso(e.message, 'error'); }
      return;
    }
    if (ev.target.closest('[data-agregar-nombre]')) {
      const i = tr0.querySelector('[name=otro_nombre]');
      try { await api.agregarNombreProducto(`prod:${tr0.dataset.id}`, i.value); await recargarNombres(); aviso('Nombre agregado.'); pintar(); } catch (e) { aviso(e.message, 'error'); }
      return;
    }
    if (ev.target.closest('[data-relacionar]')) {
      const i = tr0.querySelector('[name=mismo]'), p = ctx.productos.find((x) => x.id === Number(tr0.dataset.id));
      if (!i.dataset.clave) return aviso('Elige de la lista con qué producto es el mismo.', 'error');
      if (!confirm(`¿"${p.nombre}" es lo mismo que "${i.value}"? Quedará como otro nombre de ese producto y sus compras se pasan ahí.`)) return;
      try {
        await api.relacionarProductoCompra(p.id, i.dataset.clave);
        Object.assign(p, { activo: false, revisado: true }); await recargarNombres();
        aviso(`"${p.nombre}" ahora es otro nombre de "${i.value}".`); pintar();
      } catch (e) { aviso(e.message, 'error'); }
      return;
    }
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
