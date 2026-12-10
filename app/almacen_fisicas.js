// Almacén → Existencias físicas: inventario inicial de cada almacén, capturado como en planta (una tabla por categoría con
// piezas contadas y costo por pieza). Lo que no está en la lista se agrega con proveedor, presentación, piezas y precio (queda
// por revisar). El administrador bloquea el inventario cuando queda listo; después las diferencias van al corte semanal.
// En los almacenes de granja lo contado se carga al costo de la granja y su área el día del conteo.
import { api } from './api.js';
import { esc, fmt, aviso, cargando, errorEn, hoy } from './ui.js';
import { sesion } from './sesion.js';
import { normalizar } from './materias.js';
import { CATEGORIAS, numero, cant } from './almacen_comun.js';
import { autocompletar, exacto } from './buscador.js';

export function seccionFisicas(zona, ctx) {
  const admin = sesion.esAdmin();
  const almacenes = ctx.almacenesCaptura.length ? ctx.almacenesCaptura : ctx.almacenesVer;
  zona.innerHTML = `<form class="filtros" id="elige-fisicas"><label>Almacén<select name="almacen">${almacenes.map((a) =>
      `<option value="${a.id}">${esc(a.nombre)}</option>`).join('')}</select></label></form><div id="zona-fisicas"></div>`;
  const sel = zona.querySelector('[name=almacen]'), z = zona.querySelector('#zona-fisicas');
  const abrir = async () => {
    cargando(z);
    try {
      const alm = Number(sel.value);
      const [estado, contado, proveedores, iniciales] = await Promise.all([api.almacenInicial(alm), api.existenciasFisicas(alm), api.proveedores().catch(() => []),
        api.costosInicialesAlm(alm).catch(() => [])]);
      const costos = new Map(iniciales.map((x) => [x.articulo_id, x.costo_unitario]));
      pintar(z, ctx, almacenes.find((a) => a.id === alm), estado, contado, proveedores, abrir, admin, costos);
    } catch (e) { errorEn(z, e); }
  };
  sel.addEventListener('change', abrir);
  abrir();
}

function pintar(z, ctx, almacen, estado, contado, proveedores, recargar, admin, costos) {
  const puede = ctx.almacenesCaptura.some((a) => a.id === almacen.id);
  const bloqueado = !!estado?.inicial_bloqueado;
  const previo = new Map(contado.map((c) => [c.articulo_id, c]));
  const granja = almacen.granja_id ? ctx.granjas.find((g) => g.id === almacen.granja_id) : null;
  const aviso1 = granja ? `<p class="nota">Es almacén de <b>${esc(granja.nombre)}</b>: lo contado se carga al costo de la granja${almacen.area ? ` (área ${esc(almacen.area)})` : ''} el día del conteo; lo que después se use de aquí ya no se vuelve a cargar.</p>` : '';
  const estadoHtml = bloqueado
    ? `<div class="caja caja-info"><p><b>Inventario inicial bloqueado</b> el ${fmt.fecha(String(estado.inicial_bloqueado_en).slice(0, 10))}${estado.bloqueado_por ? ` por ${esc(estado.bloqueado_por)}` : ''}.
        Las diferencias se ajustan con el corte semanal.</p>${admin ? '<button type="button" class="boton boton-chico" data-desbloquear>Desbloquear</button>' : ''}</div>`
    : contado.length ? `<div class="caja caja-alerta"><p>Inventario inicial capturado el ${fmt.fecha(estado.inicial_fecha)}: ${contado.length} artículos, ${fmt.dinero(estado.valor || 0)}.
        Todavía se puede corregir.${admin ? ' Cuando esté bien, bloquéalo para que ya no se modifique.' : ' Cuando esté bien, el administrador lo bloquea.'}</p>
        ${admin ? '<button type="button" class="boton boton-chico boton-primario" data-bloquear>Bloquear inventario inicial</button>' : ''}</div>`
    : `<div class="caja caja-info"><p>Capturen lo que hay físicamente en <b>${esc(almacen.nombre)}</b> el día que empiezan: piezas contadas y costo por pieza.
        Es el punto de partida; desde ahí se suman entradas y se restan salidas. Dejen en blanco lo que no haya.</p></div>`;

  if (bloqueado || !puede) {
    const filas = contado.map((c) => { const a = ctx.articulos.find((x) => x.id === c.articulo_id);
      return `<tr><td>${esc(a?.nombre || c.articulo_id)}</td><td class="num">${cant(c.cantidad, 'pieza')}</td><td class="num">${c.costo_unitario == null ? '—' : fmt.dinero(c.costo_unitario)}</td>
        <td class="num">${fmt.dinero(c.cantidad * (c.costo_unitario || 0))}</td></tr>`; }).join('');
    z.innerHTML = `${estadoHtml}${aviso1}${contado.length ? `<div class="tabla-scroll"><table><thead><tr><th>Artículo</th><th class="num">Piezas</th><th class="num">Costo por pieza</th><th class="num">Valor</th></tr></thead>
      <tbody>${filas}</tbody></table></div>` : '<p class="vacio">Sin existencias físicas capturadas.</p>'}`;
    z.querySelector('[data-desbloquear]')?.addEventListener('click', async () => {
      try { await api.bloquearInventarioAlm(almacen.id, false); aviso('Inventario inicial desbloqueado.'); recargar(); } catch (e) { aviso(e.message, 'error'); }
    });
    return;
  }

  const activos = ctx.articulos.filter((a) => a.activo !== false);
  const porCat = CATEGORIAS.map((c) => [c, activos.filter((a) => a.categoria === c).sort((a, b) => a.nombre.localeCompare(b.nombre))]).filter(([, l]) => l.length);
  const fila = (a) => { const p = previo.get(a.id);
    return `<tr data-id="${a.id}" data-nombre="${esc(normalizar(`${a.codigo || ''} ${a.nombre}`))}">
      <td>${esc(a.nombre)}<small>${esc([a.codigo, a.presentacion && a.piezas_por_paquete > 1 ? `${a.presentacion} de ${Number(a.piezas_por_paquete)}` : a.presentacion].filter(Boolean).join(' · '))}${a.revisado === false ? ' · <span class="estado estado-parcial">Por revisar</span>' : ''}</small></td>
      <td class="num"><input type="number" class="celda-num" name="cantidad" min="0" step="any" inputmode="decimal" value="${p ? Number(p.cantidad) : ''}" aria-label="Piezas de ${esc(a.nombre)}"></td>
      <td class="num"><input type="number" class="celda-num" name="costo" min="0" step="0.0001" inputmode="decimal" value="${p?.costo_unitario ?? costos.get(a.id) ?? ''}" aria-label="Costo por pieza de ${esc(a.nombre)}"></td>
      <td class="num valor">—</td></tr>`; };
  z.innerHTML = `${estadoHtml}${aviso1}
    <form class="formulario" id="form-fisicas">
      <div class="filtros">
        <label>Fecha del conteo<input type="date" name="fecha" value="${estado?.inicial_fecha || hoy()}" max="${hoy()}" required></label>
        <label>Buscar<input type="search" name="buscar" placeholder="Nombre o código"></label>
        <label class="casilla"><input type="checkbox" name="solo_contados"> Solo lo capturado</label>
      </div>
      <div class="tabla-scroll"><table class="tabla-captura" id="tabla-fisicas">
        <thead><tr><th>Artículo</th><th class="num">Piezas contadas</th><th class="num">Costo por pieza</th><th class="num">Valor</th></tr></thead>
        <tbody>${porCat.map(([c, l]) => `<tr class="fila-grupo"><td colspan="4">${esc(c)}</td></tr>${l.map(fila).join('')}`).join('')}</tbody>
        <tbody id="nuevos-fisicas"></tbody>
      </table></div>
      <details class="tarjeta margen-arriba" id="agregar-fisicas"><summary><b>+ Agregar un producto que no está en la lista</b></summary>
        <p class="nota">Escribe el nombre: si ya existe, se agrega su renglón. Si es nuevo necesita proveedor (aunque sea nuevo), presentación, cuántas piezas trae y su precio;
          queda <b>por revisar</b>.</p>
        <div class="rejilla">
          <label class="ancho2">Producto<input name="n_nombre" data-buscar-art autocomplete="off" placeholder="Nombre del producto"></label>
          <label>Categoría<select name="n_categoria">${CATEGORIAS.map((c) => `<option>${c}</option>`).join('')}</select></label>
          <label class="ancho2">Proveedor<input name="n_proveedor" data-buscar-prov autocomplete="off" placeholder="Nombre del proveedor"></label>
          <label>Presentación<input name="n_presentacion" list="dl-presentaciones" placeholder="caja, frasco, bolsa…"></label>
          <label>Piezas por presentación<input type="number" name="n_piezas" min="1" step="any" value="1"></label>
          <label>Precio de la presentación $<input type="number" name="n_precio" min="0" step="0.01"></label>
          <label>Piezas contadas<input type="number" name="n_cantidad" min="0" step="any"></label>
        </div>
        <datalist id="dl-presentaciones">${['pieza', 'caja', 'frasco', 'bolsa', 'paquete', 'galón', 'garrafa', 'cubeta', 'rollo', 'par', 'bulto'].map((p) => `<option value="${p}">`).join('')}</datalist>
        <p class="nota" id="costo-nuevo"></p>
        <button type="button" class="boton boton-chico" data-agregar>Agregar a la lista</button>
      </details>
      <p class="resumen-captura" id="resumen-fisicas"></p>
      <div class="caja caja-alerta oculto" id="confirmar-fisicas"></div>
      <button class="boton boton-primario" type="submit">Revisar y guardar</button>
    </form>`;

  z.querySelector('[data-bloquear]')?.addEventListener('click', async () => {
    if (!confirm(`¿Bloquear el inventario inicial de ${almacen.nombre}? Ya no se podrá modificar; las diferencias irán al corte semanal.`)) return;
    try { await api.bloquearInventarioAlm(almacen.id, true); aviso('Inventario inicial bloqueado.'); recargar(); } catch (e) { aviso(e.message, 'error'); }
  });

  const form = z.querySelector('#form-fisicas'), nuevos = [];
  const leer = () => [...form.querySelectorAll('#tabla-fisicas tbody tr[data-id], #nuevos-fisicas tr')].map((tr) => ({
    tr, articulo_id: tr.dataset.id ? Number(tr.dataset.id) : null, nuevo: tr.dataset.nuevo ? nuevos[Number(tr.dataset.nuevo)] : null,
    nombre: tr.cells[0].firstChild.textContent, cantidad: numero(tr.querySelector('[name=cantidad]').value),
    costo: tr.dataset.nuevo ? nuevos[Number(tr.dataset.nuevo)].precio / nuevos[Number(tr.dataset.nuevo)].piezas : numero(tr.querySelector('[name=costo]')?.value),
  }));
  let confirmado = false;
  const actualizar = () => {
    let n = 0, valor = 0;
    for (const f of leer()) {
      const v = (f.cantidad ?? 0) * (f.costo ?? 0);
      f.tr.querySelector('.valor').textContent = f.cantidad == null ? '—' : fmt.dinero(v);
      if (f.cantidad != null) { n += 1; valor += v; }
    }
    form.querySelector('#resumen-fisicas').textContent = `${n} artículos capturados · ${fmt.dinero(valor)}`;
    form.querySelector('#confirmar-fisicas').classList.add('oculto');
    form.querySelector('button[type=submit]').textContent = 'Revisar y guardar';
    confirmado = false;
  };
  const filtrar = () => {
    const t = normalizar(form.buscar.value.trim()), solo = form.solo_contados.checked;
    form.querySelectorAll('#tabla-fisicas tbody:first-of-type tr').forEach((tr) => {
      if (tr.classList.contains('fila-grupo')) return;
      const vacio = tr.querySelector('[name=cantidad]').value === '';
      tr.classList.toggle('oculto', (!!t && !tr.dataset.nombre.includes(t)) || (solo && vacio));
    });
    form.querySelectorAll('#tabla-fisicas .fila-grupo').forEach((g) => {
      let s = g.nextElementSibling, alguno = false;
      while (s && !s.classList.contains('fila-grupo')) { if (!s.classList.contains('oculto')) alguno = true; s = s.nextElementSibling; }
      g.classList.toggle('oculto', !alguno);
    });
  };
  form.addEventListener('input', (ev) => {
    if (ev.target.name === 'buscar') return filtrar();
    if (ev.target.name?.startsWith('n_')) return costoNuevo();
    actualizar();
  });
  form.solo_contados.addEventListener('change', filtrar);

  // Agregar producto: buscador de artículos y de proveedores
  const ag = form.querySelector('#agregar-fisicas'), v = (n) => ag.querySelector(`[name=${n}]`);
  const costoNuevo = () => {
    const pz = Number(v('n_piezas').value || 0), pr = Number(v('n_precio').value || 0);
    form.querySelector('#costo-nuevo').textContent = pz > 0 && pr > 0 ? `Costo por pieza: ${fmt.dinero(pr / pz)}` : '';
  };
  let artElegido = null, provElegido = null;
  const catArt = ctx.articulos.map((a) => ({ ...a, clave: a.id, detalle: [a.categoria, a.presentacion].filter(Boolean).join(' · ') }));
  autocompletar(ag, { selector: '[data-buscar-art]', fuente: () => catArt,
    alElegir: (input, it) => { input.value = it.nombre; artElegido = it; },
    alNuevo: (input, texto) => { input.value = texto.toUpperCase(); artElegido = null; } });
  autocompletar(ag, { selector: '[data-buscar-prov]', fuente: () => proveedores.map((p) => ({ ...p, clave: p.id })),
    alElegir: (input, it) => { input.value = it.nombre; provElegido = it; },
    alNuevo: (input, texto) => { input.value = texto.toUpperCase(); provElegido = null; } });
  v('n_nombre').addEventListener('input', () => { artElegido = null; });
  v('n_proveedor').addEventListener('input', () => { provElegido = null; });
  ag.querySelector('[data-agregar]').addEventListener('click', () => {
    const nombre = v('n_nombre').value.trim();
    const existente = artElegido || exacto(catArt, nombre);
    if (!nombre) return aviso('Escribe el nombre del producto.', 'error');
    if (existente) {   // ya existe: se muestra su renglón
      const tr = form.querySelector(`#tabla-fisicas tr[data-id="${existente.id}"]`);
      if (tr) { form.buscar.value = ''; form.solo_contados.checked = false; filtrar(); tr.classList.remove('oculto');
        if (v('n_cantidad').value) tr.querySelector('[name=cantidad]').value = v('n_cantidad').value; tr.querySelector('[name=cantidad]').focus(); actualizar();
        aviso(`"${existente.nombre}" ya está en la lista.`); }
      return;
    }
    const prov = v('n_proveedor').value.trim(), pres = v('n_presentacion').value.trim();
    const piezas = Number(v('n_piezas').value || 0), precio = Number(v('n_precio').value || 0), cantidad = numero(v('n_cantidad').value);
    const falta = [!prov && 'proveedor', !pres && 'presentación', !(piezas > 0) && 'piezas por presentación', !(precio > 0) && 'precio', cantidad == null && 'piezas contadas'].filter(Boolean);
    if (falta.length) return aviso(`Al producto nuevo le falta: ${falta.join(', ')}.`, 'error');
    nuevos.push({ nombre: nombre.toUpperCase(), categoria: v('n_categoria').value, presentacion: pres, piezas, precio,
      proveedor_id: provElegido?.id ?? exacto(proveedores, prov)?.id ?? null, proveedor_nombre: prov });
    const i = nuevos.length - 1, costo = Math.round((precio / piezas) * 10000) / 10000;
    form.querySelector('#nuevos-fisicas').insertAdjacentHTML('beforeend', `<tr data-nuevo="${i}"><td>${esc(nombre.toUpperCase())}<small>Nuevo · ${esc(pres)} de ${piezas} · ${esc(prov.toUpperCase())}</small></td>
      <td class="num"><input type="number" class="celda-num" name="cantidad" min="0" step="any" value="${cantidad}" aria-label="Piezas de ${esc(nombre)}"></td>
      <td class="num">${fmt.dinero(costo)}</td><td class="num valor">—</td></tr>`);
    ['n_nombre', 'n_proveedor', 'n_presentacion', 'n_precio', 'n_cantidad'].forEach((n) => { v(n).value = ''; });
    v('n_piezas').value = 1; artElegido = null; provElegido = null; costoNuevo(); actualizar();
    aviso('Producto agregado a la lista; se guarda con lo demás.');
  });

  form.addEventListener('submit', async (ev) => {
    ev.preventDefault();
    const items = leer().filter((f) => f.cantidad != null);
    if (!items.length) return aviso('Captura al menos un artículo.', 'error');
    const caja = form.querySelector('#confirmar-fisicas');
    if (!confirmado) {
      const valor = items.reduce((s, f) => s + f.cantidad * (f.costo ?? 0), 0);
      const sinCosto = items.filter((f) => !f.nuevo && f.cantidad > 0 && !f.costo);
      caja.innerHTML = `<p><b>Revisa antes de guardar:</b> ${items.length} artículos, valor ${fmt.dinero(valor)}, al ${fmt.fecha(form.fecha.value)}${items.some((f) => f.nuevo) ? `, ${items.filter((f) => f.nuevo).length} producto(s) nuevo(s) por revisar` : ''}.</p>
        ${sinCosto.length ? `<p>Sin costo: ${sinCosto.slice(0, 15).map((f) => esc(f.nombre)).join(', ')}${sinCosto.length > 15 ? '…' : ''}. Tomarán el precio de su próxima entrada.</p>` : ''}
        ${almacen.granja_id ? '<p>Se cargará al costo de la granja con esta fecha.</p>' : ''}<p>Si todo está bien, presiona <b>Confirmar y guardar</b>.</p>`;
      caja.classList.remove('oculto');
      form.querySelector('button[type=submit]').textContent = 'Confirmar y guardar';
      confirmado = true;
      return;
    }
    const boton = form.querySelector('button[type=submit]');
    boton.disabled = true; boton.textContent = 'Guardando…';
    try {
      const n = await api.guardarExistenciasFisicas(almacen.id, form.fecha.value, items.map((f) => (f.nuevo
        ? { cantidad: f.cantidad, nuevo: f.nuevo } : { articulo_id: f.articulo_id, cantidad: f.cantidad, costo_unitario: f.costo })));
      aviso(`Existencias físicas guardadas: ${n} artículos.`);
      if (items.some((f) => f.nuevo)) ctx.articulos = await api.articulos();
      recargar();
    } catch (e) { aviso(e.message, 'error'); boton.disabled = false; boton.textContent = 'Confirmar y guardar'; }
  });
  actualizar();
}
