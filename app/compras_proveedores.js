// Compras → Proveedores: catálogo sin repetidos. Arriba los que parecen el mismo (letra cambiada, uno dentro de otro, mismo RFC)
// para que el administrador los junte o diga que son distintos; abajo buscar y corregir nombre, RFC y giro, y juntar a mano.
// Juntar pasa compras, pagos, facturas, llegadas de planta, contratos y entradas de almacén al que se conserva.
import { api } from './api.js';
import { esc, aviso, cargando, errorEn } from './ui.js';
import { sesion } from './sesion.js';
import { buscarEn, autocompletar } from './buscador.js';

export async function seccionProveedores(zona, ctx, sigue) {
  const admin = sesion.esAdmin();
  cargando(zona);
  let todos, parecidos;
  try { [todos, parecidos] = await Promise.all([api.proveedoresTodos(), admin ? api.proveedoresParecidos() : []]); } catch (e) { errorEn(zona, e); return; }
  if (!sigue()) return;
  const otra = () => seccionProveedores(zona, ctx, sigue);
  const ficha = (n, rfc, usos) => `<b>${esc(n)}</b><small>${rfc ? `RFC ${esc(rfc)} · ` : ''}${usos} movimiento${usos === 1 ? '' : 's'}</small>`;
  zona.innerHTML = `
    ${admin ? `<div class="tarjeta"><h3>Posibles repetidos <small>(${parecidos.length})</small></h3>
      ${parecidos.length ? `<p class="nota">Si son el mismo, elige cuál se queda ("Queda el 1.º" o "Queda el 2.º"): todo lo del otro (compras, pagos, facturas, llegadas de planta, contratos) pasa a ese.</p>
      <div class="tabla-scroll"><table id="tabla-parecidos"><thead><tr><th>Proveedor</th><th>Proveedor</th><th>Por qué</th><th></th></tr></thead>
      <tbody>${parecidos.map((p) => `<tr data-a="${p.a_id}" data-b="${p.b_id}"><td>${ficha(p.a_nombre, p.a_rfc, p.a_usos)}</td><td>${ficha(p.b_nombre, p.b_rfc, p.b_usos)}</td>
        <td>${esc(p.motivo)}</td><td class="acciones"><button type="button" class="boton boton-chico" data-quedar="a">Queda el 1.º</button>
        <button type="button" class="boton boton-chico" data-quedar="b">Queda el 2.º</button>
        <button type="button" class="boton boton-chico boton-secundario" data-distintos>Son distintos</button></td></tr>`).join('')}</tbody></table></div>`
      : '<p class="vacio">No hay proveedores que parezcan repetidos.</p>'}</div>` : ''}
    <h3 class="margen-arriba">Catálogo <small>(${todos.length.toLocaleString('es-MX')})</small></h3>
    <p class="nota">Ya no se puede dar de alta un proveedor que solo cambie en "SA DE CV", acentos o signos: el sistema avisa cuál ya existe.</p>
    <form class="filtros" id="filtros-proveedores"><label>Buscar<input name="buscar" placeholder="Nombre o RFC"></label></form>
    <div id="lista-proveedores"></div>`;

  zona.querySelector('#tabla-parecidos')?.addEventListener('click', async (ev) => {
    const b = ev.target.closest('button'); if (!b) return;
    const tr = b.closest('tr'), a = Number(tr.dataset.a), c = Number(tr.dataset.b);
    b.disabled = true;
    try {
      if (b.hasAttribute('data-distintos')) await api.marcarProveedoresDistintos(a, c);
      else {
        const [queda, quita] = b.dataset.quedar === 'a' ? [a, c] : [c, a];
        await api.fusionarProveedores(queda, [quita]);
        aviso(`Quedó "${todos.find((x) => x.id === queda)?.nombre}".`);
      }
      otra();
    } catch (e) { aviso(e.message, 'error'); b.disabled = false; }
  });

  const f = zona.querySelector('#filtros-proveedores'), z = zona.querySelector('#lista-proveedores');
  const pintar = () => {
    const t = f.buscar.value.trim();
    const lista = (t ? buscarEn(todos.map((p) => ({ ...p, codigo: p.rfc })), t) : todos.slice(0, 60));
    const dis = ctx.puede || admin ? '' : 'disabled';
    z.innerHTML = lista.length ? `<div class="tabla-scroll"><table class="tabla-captura" id="tabla-proveedores"><thead><tr><th>Nombre</th><th>RFC</th><th>Giro</th>${admin ? '<th>Activo</th>' : ''}<th></th></tr></thead>
      <tbody>${lista.map((p) => `<tr data-id="${p.id}" class="${p.activo === false ? 'fila-inactiva' : ''}">
        <td class="celda-concepto"><input name="nombre" value="${esc(p.nombre)}" ${dis} aria-label="Nombre"></td>
        <td><input name="rfc" class="celda-rfc" value="${esc(p.rfc || '')}" maxlength="13" ${dis} aria-label="RFC de ${esc(p.nombre)}"></td>
        <td><input name="giro" class="celda-corta" value="${esc(p.giro || '')}" ${dis} aria-label="Giro de ${esc(p.nombre)}"></td>
        ${admin ? `<td><label class="casilla"><input type="checkbox" name="activo" ${p.activo === false ? '' : 'checked'}> Sí</label></td>` : ''}
        <td class="acciones">${dis ? '' : '<button type="button" class="boton boton-chico" data-guardar>Guardar</button>'}
          ${admin ? '<button type="button" class="boton boton-chico boton-secundario" data-juntar>Es repetido de…</button>' : ''}</td></tr>
        <tr class="oculto fila-juntar" data-de="${p.id}"><td colspan="${admin ? 5 : 4}"><label>Juntar "${esc(p.nombre)}" con:
          <input name="destino" data-buscar autocomplete="off" placeholder="Escribe el proveedor que se queda"></label></td></tr>`).join('')}</tbody></table></div>
      ${!t && todos.length > 60 ? '<p class="nota">Se muestran 60; usa el buscador.</p>' : ''}` : '<p class="vacio">Nada con esa búsqueda.</p>';
  };
  z.addEventListener('click', async (ev) => {
    const b = ev.target.closest('[data-guardar],[data-juntar]'); if (!b) return;
    const tr = b.closest('tr'), p = todos.find((x) => x.id === Number(tr.dataset.id)), v = (n) => tr.querySelector(`[name=${n}]`);
    if (b.hasAttribute('data-juntar')) { const fila = z.querySelector(`tr[data-de="${p.id}"]`); fila.classList.toggle('oculto'); fila.querySelector('input').focus(); return; }
    const cambios = { nombre: v('nombre').value, rfc: v('rfc').value, giro: v('giro').value };
    if (admin) cambios.activo = v('activo').checked;
    try { await api.guardarProveedor(p.id, cambios); Object.assign(p, cambios, { nombre: cambios.nombre.trim().toUpperCase().replace(/\s+/g, ' ') }); aviso('Proveedor guardado.'); }
    catch (e) { aviso(e.message, 'error'); }
  });
  if (admin) autocompletar(z, {
    selector: '[name=destino]',
    fuente: (input) => todos.filter((x) => x.id !== Number(input.closest('tr').dataset.de)).map((x) => ({ ...x, clave: x.id, codigo: x.rfc })),
    alElegir: async (input, it) => {
      const de = todos.find((x) => x.id === Number(input.closest('tr').dataset.de));
      if (!confirm(`¿Juntar "${de.nombre}" con "${it.nombre}"? Todo lo de "${de.nombre}" pasará a "${it.nombre}".`)) return;
      try { await api.fusionarProveedores(it.id, [de.id]); aviso(`Quedó "${it.nombre}".`); otra(); } catch (e) { aviso(e.message, 'error'); }
    },
  });
  f.buscar.addEventListener('input', pintar);
  f.addEventListener('submit', (ev) => ev.preventDefault());
  pintar();
}
