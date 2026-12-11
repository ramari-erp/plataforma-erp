// Compras → Productos: el catálogo de lo que se compra fuera del almacén (servicios, refacciones, materiales…).
// Buscar, corregir nombre, unidad y rubro, desactivar, y aceptar los nuevos (administrador). Lo del almacén se corrige en Almacén.
// Repetidos (administrador): posibles repetidos sugeridos, "Es repetido de…" en cada producto y juntar varios marcados. El que se quita
// queda como otro nombre del que se conserva y sus compras se pasan a ese.
import { api } from './api.js';
import { esc, aviso } from './ui.js';
import { sesion } from './sesion.js';
import { buscarEn, autocompletar } from './buscador.js';
import { RUBROS } from './compras.js';

export function seccionProductos(zona, ctx, sigue = () => true) {
  const admin = sesion.esAdmin();
  zona.innerHTML = `${admin ? '<div class="tarjeta" id="caja-parecidos"><h3>Posibles repetidos</h3><p class="nota">Buscando…</p></div>' : ''}
    <p class="nota">Catálogo de productos y servicios que se compran (${ctx.productos.length.toLocaleString('es-MX')}). Al registrar una compra se eligen de aquí;
      lo que se agrega nuevo queda <b>por revisar</b>. Si es una <b>materia prima de la planta</b> (p. ej. "VIMIFOS 21%" = ORTOFOSFATO), relaciónalo con ella:
      su costo entra por la llegada de planta y la factura se paga aplicando el pago a esa llegada. Si un nuevo es algo que ya existe con otro nombre (el de la factura), usa <b>"Es el mismo que…"</b>:
      queda como otro nombre del que ya existía y sus compras se pasan ahí. También puedes agregar otros nombres a mano; el buscador y el XML los reconocen.
      Los artículos del almacén se corrigen en Almacén → Artículos y precios.</p>
    <form class="filtros" id="filtros-productos"><label>Buscar<input name="buscar" placeholder="Nombre o código"></label>
      <label>Rubro<select name="rubro"><option value="">Todos</option><option value="-">Sin rubro</option>${RUBROS.map((r) => `<option>${r}</option>`).join('')}</select></label>
      <label class="casilla"><input type="checkbox" name="revisar"> Solo por revisar</label></form>
    ${admin ? `<div class="relacionar oculto" id="juntar-marcados"><b id="cuantos-marcados"></b><input name="destino_marcados" placeholder="Juntar los marcados en… (busca el que se queda)" aria-label="Juntar los marcados en">
      <button type="button" class="boton boton-chico boton-primario" data-juntar-marcados>Juntar</button></div>` : ''}
    <div id="lista-productos"></div>`;
  const marcados = new Set();
  const verMarcados = () => {
    const caja = zona.querySelector('#juntar-marcados'); if (!caja) return;
    caja.classList.toggle('oculto', !marcados.size);
    caja.querySelector('#cuantos-marcados').textContent = `${marcados.size} marcado${marcados.size === 1 ? '' : 's'}:`;
  };
  // Juntar: a un producto se usa fusionar (hereda rubro, unidad y código); a un artículo del almacén, relacionar
  const juntar = async (quitar, clave) => {
    const [tipo, id] = clave.split(':');
    if (tipo === 'prod') await api.fusionarProductosCompra(Number(id), quitar);
    else for (const q of quitar) await api.relacionarProductoCompra(q, clave);
    quitar.forEach((q) => { const p = ctx.productos.find((x) => x.id === q); if (p) Object.assign(p, tipo === 'mp' ? { materia_prima_id: Number(id), revisado: true } : { activo: false, revisado: true }); });
    await recargarNombres();
  };
  const pintarParecidos = async () => {
    const caja = zona.querySelector('#caja-parecidos'); if (!caja) return;
    let pares = [];
    try { pares = await api.productosParecidos(); } catch (e) { caja.innerHTML = `<p class="error-form">${esc(e.message)}</p>`; return; }
    if (!sigue()) return;
    const ficha = (n, usos) => `<b>${esc(n)}</b><small>${usos} compra${usos === 1 ? '' : 's'}</small>`;
    caja.innerHTML = `<h3>Posibles repetidos <small>(${pares.length})</small></h3>${pares.length ? `<p class="nota">Si son el mismo, elige cuál se queda: el otro queda como otro nombre suyo y sus compras se pasan a ese.</p>
      <div class="tabla-scroll"><table id="tabla-prod-parecidos"><thead><tr><th>Producto</th><th>Producto</th><th>Por qué</th><th></th></tr></thead>
      <tbody>${pares.map((p) => `<tr data-a="${p.a_id}" data-b="${p.b_id}"><td>${ficha(p.a_nombre, p.a_usos)}</td><td>${ficha(p.b_nombre, p.b_usos)}</td><td>${esc(p.motivo)}</td>
        <td class="acciones"><button type="button" class="boton boton-chico" data-quedar="a">Queda el 1.º</button><button type="button" class="boton boton-chico" data-quedar="b">Queda el 2.º</button>
        <button type="button" class="boton boton-chico boton-secundario" data-distintos>Son distintos</button></td></tr>`).join('')}</tbody></table></div>`
      : '<p class="vacio">No se encontraron productos que parezcan repetidos. Si ves alguno, usa "Es repetido de…" o márcalos y júntalos.</p>'}`;
  };
  zona.querySelector('#caja-parecidos')?.addEventListener('click', async (ev) => {
    const b = ev.target.closest('button'); if (!b) return;
    const tr = b.closest('tr'), a = Number(tr.dataset.a), c = Number(tr.dataset.b);
    b.disabled = true;
    try {
      if (b.hasAttribute('data-distintos')) await api.marcarProductosDistintos(a, c);
      else { const [queda, quita] = b.dataset.quedar === 'a' ? [a, c] : [c, a]; await juntar([quita], `prod:${queda}`); aviso(`Quedó "${ctx.productos.find((x) => x.id === queda)?.nombre}".`); pintar(); }
      pintarParecidos();
    } catch (e) { aviso(e.message, 'error'); b.disabled = false; }
  });
  const f = zona.querySelector('#filtros-productos'), z = zona.querySelector('#lista-productos');
  const nombresDe = (clave) => (ctx.nombres || []).filter((n) => n.clave === clave);
  // Catálogo para "Es el mismo que…": artículos del almacén + productos activos (menos el propio)
  let materias = [];
  if (admin) api.materias().then((m) => { materias = m; }).catch(() => {});
  const nombreMp = (id) => materias.find((m) => m.id === id)?.nombre || (ctx.nombres || []).find((n) => n.clave === `mp:${id}`)?.nombre_catalogo || 'materia prima';
  const catalogo = () => [...materias.map((m) => ({ clave: `mp:${m.id}`, nombre: m.nombre, detalle: 'materia prima de planta', otros: nombresDe(`mp:${m.id}`).map((n) => n.nombre) })),
    ...ctx.articulos.map((a) => ({ clave: `art:${a.id}`, nombre: a.nombre, codigo: a.codigo, detalle: 'almacén', otros: nombresDe(`art:${a.id}`).map((n) => n.nombre) })),
    ...ctx.productos.filter((x) => x.activo !== false).map((x) => ({ clave: `prod:${x.id}`, nombre: x.nombre, codigo: x.codigo, detalle: x.rubro || '', otros: nombresDe(`prod:${x.id}`).map((n) => n.nombre) }))];
  const recargarNombres = async () => { ctx.nombres = await api.nombresProductos(); };
  const pintar = () => {
    let lista = ctx.productos.filter((p) => (!f.revisar.checked || !p.revisado)
      && (!f.rubro.value || (f.rubro.value === '-' ? !p.rubro : p.rubro === f.rubro.value)));
    lista.forEach((p) => { p.otros = nombresDe(`prod:${p.id}`).map((n) => n.nombre); delete p._norm; });
    lista = f.buscar.value.trim() ? buscarEn(lista, f.buscar.value).slice(0, 100)
      : lista.sort((a, b) => Number(a.revisado) - Number(b.revisado) || a.nombre.localeCompare(b.nombre)).slice(0, 100);
    z.innerHTML = lista.length ? `<div class="tabla-scroll"><table class="tabla-captura" id="tabla-productos"><thead><tr>${admin ? '<th><span class="oculto-visual">Marcar</span></th>' : ''}<th>Producto</th><th>Unidad</th><th>Rubro</th><th>Activo</th><th></th></tr></thead>
      <tbody>${lista.map((p) => `<tr data-id="${p.id}" class="${p.activo === false ? 'fila-inactiva' : ''}">
        ${admin ? `<td>${p.activo === false ? '' : `<input type="checkbox" data-marcar ${marcados.has(p.id) ? 'checked' : ''} aria-label="Marcar ${esc(p.nombre)}">`}</td>` : ''}
        <td><input name="nombre" value="${esc(p.nombre)}" ${ctx.puede ? '' : 'disabled'} aria-label="Nombre"><small>${esc(p.codigo || '')} ${p.revisado ? '' : '<span class="estado estado-parcial">Por revisar</span>'}</small>
          ${p.materia_prima_id ? `<small class="otros-nombres"><span class="estado estado-pagada">Materia prima de planta: ${esc(nombreMp(p.materia_prima_id))}</span>
            ${admin ? `<button type="button" class="boton-x" data-quitar-mp aria-label="Quitar la relación con la materia prima">×</button>` : ''}</small>` : ''}
          ${nombresDe(`prod:${p.id}`).length ? `<small class="otros-nombres">También se llama: ${nombresDe(`prod:${p.id}`).map((n) => `<span class="etiqueta-nombre">${esc(n.nombre)}${ctx.puede ? ` <button type="button" class="boton-x" data-quitar-nombre="${n.id}" aria-label="Quitar ${esc(n.nombre)}">×</button>` : ''}</span>`).join(' ')}</small>` : ''}
          ${admin && p.activo !== false ? `<div class="relacionar ${p.revisado ? 'oculto' : ''}" data-caja-mismo><input name="mismo" placeholder="${p.revisado ? 'Es repetido de… (busca el que se queda)' : 'Es el mismo que… (busca el producto o artículo)'}" aria-label="Es el mismo que"><button type="button" class="boton boton-chico" data-relacionar>${p.revisado ? 'Juntar' : 'Relacionar'}</button></div>` : ''}
          ${ctx.puede && p.revisado ? '<div class="relacionar oculto" data-caja-nombre><input name="otro_nombre" placeholder="Otro nombre (como viene en la factura)" aria-label="Otro nombre"><button type="button" class="boton boton-chico" data-agregar-nombre>Agregar</button></div>' : ''}</td>
        <td><input name="unidad" class="celda-corta" value="${esc(p.unidad || '')}" ${ctx.puede ? '' : 'disabled'} aria-label="Unidad"></td>
        <td><select name="rubro" ${ctx.puede ? '' : 'disabled'} aria-label="Rubro"><option value="">—</option>${RUBROS.map((r) => `<option ${r === p.rubro ? 'selected' : ''}>${r}</option>`).join('')}</select></td>
        <td><label class="casilla"><input type="checkbox" name="activo" ${p.activo === false ? '' : 'checked'} ${ctx.puede ? '' : 'disabled'}> Sí</label></td>
        <td class="acciones">${ctx.puede ? '<button type="button" class="boton boton-chico" data-guardar>Guardar</button>' : ''}
          ${ctx.puede && p.revisado ? '<button type="button" class="boton boton-chico" data-otro-nombre>+ Otro nombre</button>' : ''}
          ${admin && p.revisado && p.activo !== false ? '<button type="button" class="boton boton-chico boton-secundario" data-repetido>Es repetido de…</button>' : ''}
          ${admin && !p.revisado ? '<button type="button" class="boton boton-chico boton-primario" data-aceptar>Aceptar</button>' : ''}</td></tr>`).join('')}</tbody></table></div>
      ${lista.length === 100 ? '<p class="nota">Se muestran 100; usa el buscador.</p>' : ''}` : '<p class="vacio">Nada con ese filtro.</p>';
  };
  autocompletar(z, { selector: '[name=mismo]', fuente: (input) => catalogo().filter((it) => it.clave !== `prod:${input.closest('tr').dataset.id}`),
    alElegir: (input, it) => { input.value = it.nombre; input.dataset.clave = it.clave; } });
  z.addEventListener('click', async (ev) => {
    const tr0 = ev.target.closest('tr');
    if (ev.target.closest('[data-quitar-mp]')) {
      const p = ctx.productos.find((x) => x.id === Number(tr0.dataset.id));
      try { await api.quitarMateriaPrimaProducto(p.id); p.materia_prima_id = null; await recargarNombres(); aviso('Ya no está ligado a la materia prima.'); pintar(); } catch (e) { aviso(e.message, 'error'); }
      return;
    }
    if (ev.target.closest('[data-repetido]')) { tr0.querySelector('[data-caja-mismo]').classList.remove('oculto'); tr0.querySelector('[name=mismo]').focus(); return; }
    if (ev.target.closest('[data-juntar-marcados]')) return;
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
        if (p.revisado || i.dataset.clave.startsWith('mp:')) await juntar([p.id], i.dataset.clave);
        else { await api.relacionarProductoCompra(p.id, i.dataset.clave); Object.assign(p, { activo: false, revisado: true }); await recargarNombres(); }
        marcados.delete(p.id); verMarcados();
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
  z.addEventListener('change', (ev) => {
    const c = ev.target.closest('[data-marcar]'); if (!c) return;
    const id = Number(c.closest('tr').dataset.id);
    if (c.checked) marcados.add(id); else marcados.delete(id);
    verMarcados();
  });
  const cajaM = zona.querySelector('#juntar-marcados');
  if (cajaM) {
    autocompletar(cajaM, { selector: '[name=destino_marcados]', fuente: () => catalogo().filter((it) => !(it.clave.startsWith('prod:') && marcados.has(Number(it.clave.split(':')[1])))),
      alElegir: (input, it) => { input.value = it.nombre; input.dataset.clave = it.clave; } });
    cajaM.querySelector('[data-juntar-marcados]').addEventListener('click', async () => {
      const i = cajaM.querySelector('[name=destino_marcados]');
      if (!i.dataset.clave) return aviso('Elige de la lista cuál se queda.', 'error');
      const quitar = [...marcados].filter((q) => `prod:${q}` !== i.dataset.clave);
      if (!quitar.length) return;
      if (!confirm(`¿Juntar ${quitar.length} producto(s) en "${i.value}"? Quedarán como otros nombres suyos y sus compras se pasan ahí.`)) return;
      try { await juntar(quitar, i.dataset.clave); aviso(`Se juntaron ${quitar.length} en "${i.value}".`); marcados.clear(); i.value = ''; delete i.dataset.clave; verMarcados(); pintar(); pintarParecidos(); }
      catch (e) { aviso(e.message, 'error'); }
    });
  }
  f.buscar.addEventListener('input', pintar);
  f.rubro.addEventListener('change', pintar);
  f.revisar.addEventListener('change', pintar);
  pintar(); pintarParecidos();
}
