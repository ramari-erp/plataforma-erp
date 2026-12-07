// Aves → Parvadas y aves: inventario por caseta, parvadas (costo de la pollita en crianza, traslado a postura y su
// depreciación por kg de huevo), salidas de gallina ligadas a la venta y ajustes.
import { api } from './api.js';
import { esc, fmt, hoy, aviso, cargando, errorEn } from './ui.js';
import { n0, n2, diaCorto, masDias, opcionesGranjas } from './aves.js';
import { sesion } from './sesion.js';

// Datos que le faltan a una parvada para calcular su costo (crianza) o su depreciación (postura).
export function faltantes(p) {
  const f = [];
  if (!p.linea_genetica) f.push('línea genética');
  if (!p.fecha_nacimiento) f.push('fecha de nacimiento');
  if (p.etapa === 'crianza') { if (!p.aves_recibidas) f.push('pollitas recibidas'); if (p.costo_compra == null) f.push('costo de compra'); }
  if (p.etapa === 'postura' && p.costo_ave_inicio == null) f.push('valor por ave');
  return f;
}

const TIPOS = { inicial: 'Inventario inicial', compra: 'Llegada de pollita', traslado: 'Traslado', reparto: 'Reparto a casetas', venta: 'Venta de gallina', ajuste: 'Ajuste' };
const precio4 = (v) => `$${new Intl.NumberFormat('es-MX', { minimumFractionDigits: 2, maximumFractionDigits: 4 }).format(Number(v) || 0)}`;

export function pestanaParvadas(zona, ctx, sigue) {
  const mes = hoy().slice(0, 7);
  zona.innerHTML = `
    <div id="parvadas-lista"></div>
    <h2>Depreciación de la gallina y pérdida por mortalidad</h2>
    <p class="nota">El costo de la pollita (lo que costó criarla) se reparte entre los kg de huevo que se espera que ponga, hasta su valor de desecho.
      Lo que valía cada gallina que muere es pérdida por mortalidad. Ambos van al costo del kg de huevo.</p>
    <form class="filtros" id="filtros-dep"><label>Mes<input type="month" name="mes" value="${mes}" max="${mes}"></label></form>
    <div id="depreciacion-aves"></div>
    <h2>Inventario de aves</h2>
    <div id="inventario-aves"></div>
    <h2>Salidas y ajustes de aves</h2>
    <div id="movimientos-aves"></div>`;
  const zl = zona.querySelector('#parvadas-lista'), zd = zona.querySelector('#depreciacion-aves'),
    zi = zona.querySelector('#inventario-aves'), zm = zona.querySelector('#movimientos-aves'), fd = zona.querySelector('#filtros-dep');

  const cargar = async () => {
    cargando(zl); cargando(zi);
    try {
      const [parvadas, inv] = await Promise.all([api.parvadas(), api.avesInventario()]);
      if (!sigue()) return;
      const visibles = new Set(ctx.granjas.map((g) => g.id));
      listaParvadas(zl, ctx, parvadas.filter((p) => visibles.has(p.granja_id) || visibles.has(p.granja_crianza_id)), cargar);
      inventario(zi, ctx, inv.filter((x) => visibles.has(x.granja_id)), parvadas);
      movimientos(zm, ctx, sigue, cargar);
    } catch (e) { if (sigue()) { errorEn(zl, e); zi.innerHTML = ''; } }
  };
  const cargarDep = async () => {
    cargando(zd);
    try {
      const desde = `${fd.mes.value}-01`, fin = masDias(`${fd.mes.value}-28`, 4).slice(0, 7);
      const hasta = [masDias(`${fin}-01`, -1), hoy()].sort()[0];
      const filas = await api.depreciacionAves(desde, hasta);
      if (sigue()) depreciacion(zd, filas);
    } catch (e) { if (sigue()) errorEn(zd, e); }
  };
  fd.addEventListener('change', cargarDep);
  cargar(); cargarDep();
}

function listaParvadas(zona, ctx, parvadas, recargar) {
  const tarjeta = (p) => `<article class="tarjeta parvada" data-lote="${p.lote_id}">
    <header><h3>${esc(p.codigo)}</h3><span class="etiqueta ${p.etapa === 'crianza' ? 'etiqueta-extra' : p.etapa === 'cerrada' ? 'etiqueta-gris' : 'etiqueta-ok'}">${p.etapa === 'crianza' ? 'Crianza' : p.etapa === 'cerrada' ? 'Cerrada' : 'Postura'}</span></header>
    <dl class="datos-granja">
      <div><dt>Granja</dt><dd>${esc(p.granja || '—')}${p.casetas ? `<small>${esc(p.casetas)}</small>` : ''}</dd></div>
      <div><dt>Aves vivas</dt><dd>${n0.format(p.aves || 0)}</dd></div>
      <div><dt>Línea · edad</dt><dd>${esc(p.linea_genetica || '—')}${p.edad_semanas != null ? ` · ${p.edad_semanas} semanas` : ''}</dd></div>
      ${p.etapa === 'crianza' ? `<div><dt>Pollitas recibidas</dt><dd>${n0.format(p.aves_recibidas || 0)}${p.costo_compra ? ` · ${fmt.dinero(p.costo_compra)}` : ''}</dd></div>`
        : `<div><dt>Valor por ave al iniciar</dt><dd>${p.costo_ave_inicio == null ? '<span class="estado estado-pendiente">Falta capturar</span>' : `${precio4(p.costo_ave_inicio)} <small>desde ${diaCorto(p.fecha_valor)}</small>`}</dd></div>
          <div><dt>Depreciación por kg de huevo</dt><dd>${p.depreciacion_kg == null ? '—' : precio4(p.depreciacion_kg)}<small>desecho ${fmt.dinero(p.valor_desecho_ave)} · le quedan ${n2.format(p.kg_huevo_ave)} kg de huevo por ave · desecho a la semana ${p.semana_desecho}</small></dd></div>`}
      ${p.curva ? `<div><dt>Contra el estándar</dt><dd>${p.desempeno_pct == null ? '—' : `${n2.format(p.desempeno_pct)} %`}<small>${esc(p.curva)} · últimas 8 semanas</small></dd></div>` : ''}
    </dl>
    ${p.etapa === 'crianza' ? '<p class="nota">En crianza no hay postura: el alimento, las vacunas y los gastos se acumulan en el costo de la pollita y se deprecian cuando pase a postura (semana 16–18).</p>' : ''}
    ${faltantes(p).length ? `<p class="faltan"><span class="estado estado-pendiente">Faltan datos</span> ${esc(faltantes(p).join(', '))}</p>` : ''}
    ${p.notas ? `<p class="nota">${esc(p.notas)}</p>` : ''}
    <div class="acciones">
      ${p.etapa === 'crianza' ? '<button type="button" class="boton boton-chico" data-costo>Costo de la pollita</button>' : ''}
      ${sesion.esAdmin() ? '<button type="button" class="boton boton-chico" data-editar>Editar datos</button>' : ''}
      ${ctx.puedeCapturar && p.etapa === 'crianza' ? '<button type="button" class="boton boton-chico boton-primario" data-trasladar>Trasladar a postura</button>' : ''}
    </div><div class="zona-parvada"></div></article>`;
  zona.innerHTML = `<div class="encabezado-seccion"><h2>Parvadas</h2>
      ${ctx.puedeCapturar ? '<button type="button" class="boton boton-chico" id="btn-nueva-parvada">+ Nueva parvada</button>' : ''}</div>
    <div id="zona-nueva-parvada"></div>
    ${parvadas.length ? `<div class="tarjetas-granja">${parvadas.map(tarjeta).join('')}</div>` : '<p class="vacio">Sin parvadas registradas.</p>'}
    ${parvadas.some((p) => p.etapa !== 'crianza' && p.costo_ave_inicio == null) ? `<div class="caja caja-alerta"><p>Para calcular la depreciación falta el <b>valor por ave</b> de las parvadas que ya estaban en postura
      (el que llevas en tu archivo de costos, a la fecha en que empieza el registro). ${sesion.esAdmin() ? 'Captúralo en "Editar datos".' : 'Pídeselo al administrador.'}</p></div>` : ''}`;
  zona.querySelector('#btn-nueva-parvada')?.addEventListener('click', () => nuevaParvada(zona.querySelector('#zona-nueva-parvada'), ctx, recargar));
  zona.querySelectorAll('.parvada').forEach((art) => {
    const p = parvadas.find((x) => String(x.lote_id) === art.dataset.lote), z = art.querySelector('.zona-parvada');
    art.querySelector('[data-costo]')?.addEventListener('click', () => costoPollita(z, p));
    art.querySelector('[data-editar]')?.addEventListener('click', () => editarParvada(z, ctx, p, recargar));
    art.querySelector('[data-trasladar]')?.addEventListener('click', () => trasladar(z, ctx, p, recargar));
  });
}

async function costoPollita(z, p) {
  cargando(z);
  try {
    const filas = await api.costoCrianza(p.lote_id);
    const total = filas.reduce((s, x) => s + Number(x.importe), 0);
    z.innerHTML = `<div class="tabla-scroll margen-arriba"><table><thead><tr><th>Rubro</th><th class="num">Importe</th><th class="num">Por pollita viva</th></tr></thead>
      <tbody>${filas.map((x) => `<tr><td>${esc(x.rubro[0].toUpperCase() + x.rubro.slice(1))}</td><td class="num">${fmt.dinero(x.importe)}</td>
        <td class="num">${p.aves ? precio4(x.importe / p.aves) : '—'}</td></tr>`).join('')}
      <tr class="fila-grupo"><td>Total</td><td class="num">${fmt.dinero(total)}</td><td class="num">${p.aves ? precio4(total / p.aves) : '—'}</td></tr></tbody></table></div>
      <p class="nota">Incluye compra de la pollita, alimento enviado de planta a la granja (área aves), lo usado del almacén y los gastos directos de aves de la granja
        desde que llegó. La mortalidad ya está dentro: se divide entre las que siguen vivas (${n0.format(p.aves || 0)}).
        Nómina, luz o agua que no se registren aquí todavía no entran.</p>`;
  } catch (e) { errorEn(z, e); }
}

// Edición completa (solo administrador): todos los datos de la parvada en un solo formulario.
function editarParvada(z, ctx, p, recargar) {
  const v = (x) => esc(x ?? '');
  const crianza = (et) => et === 'crianza';
  z.innerHTML = `<form class="formulario margen-arriba editar-parvada" id="form-parvada-${p.lote_id}">
    <p class="nota">Solo el administrador ve esta edición. No cambia el inventario de aves (para eso están los movimientos y ajustes).</p>
    <div class="rejilla">
      <label>Nombre<input name="codigo" value="${v(p.codigo)}" required></label>
      <label>Granja<select name="granja_id">${opcionesGranjas(ctx.todas, p.granja_id)}</select></label>
      <label>Etapa<select name="etapa">${[['crianza', 'Crianza'], ['postura', 'Postura'], ['cerrada', 'Cerrada (ya salió)']].map(([k, n]) => `<option value="${k}" ${p.etapa === k ? 'selected' : ''}>${n}</option>`).join('')}</select></label>
      <label>Línea genética<input name="linea_genetica" value="${v(p.linea_genetica)}" list="lineas-aves"></label>
      <label>Fecha de nacimiento<input type="date" name="fecha_nacimiento" value="${v(p.fecha_nacimiento)}"></label>
      <label>Llegó a la granja<input type="date" name="fecha_inicio" value="${v(p.fecha_inicio)}"></label>
      <label>Salió / se cerró<input type="date" name="fecha_cierre" value="${v(p.fecha_cierre)}"></label>
      <label>Pasó a postura<input type="date" name="fecha_traslado" value="${v(p.fecha_traslado)}"></label>
      <h4 class="ancho-total">Crianza</h4>
      <label>Pollitas recibidas<input type="number" name="aves_recibidas" min="1" step="1" value="${v(p.aves_recibidas)}"></label>
      <label>Costo total de la compra $<input type="number" name="costo_compra" min="0" step="0.01" value="${v(p.costo_compra)}"></label>
      <p class="ancho2 nota" data-por-pollita></p>
      <h4 class="ancho-total">Postura y depreciación</h4>
      <label>Valor por ave $<input type="number" name="costo_ave_inicio" min="0" step="0.0001" value="${v(p.costo_ave_inicio)}"></label>
      <label>A la fecha<input type="date" name="fecha_valor" value="${v(p.fecha_valor || p.fecha_traslado || p.fecha_inicio)}"></label>
      <label>Valor de desecho por ave $<input type="number" name="valor_desecho_ave" min="0" step="0.01" value="${v(p.valor_desecho_ave)}"></label>
      <label>Semana de desecho<input type="number" name="semana_desecho" min="30" max="130" step="1" value="${p.semana_desecho ?? 100}"></label>
      <label class="ancho2">Kg de huevo que le quedan por ave <small>(desde la fecha del valor; vacío = con la curva)</small>
        <input type="number" name="kg_huevo_ave" min="0.1" step="0.01" value="${v(p.kg_huevo_ave)}"></label>
      <p class="ancho2 nota" data-sugerencia></p>
      <label class="ancho-total">Notas<input name="notas" value="${v(p.notas)}"></label></div>
    <datalist id="lineas-aves"><option value="Bovans White"><option value="Hy-Line W-80"><option value="Lohmann"><option value="Isa Brown"></datalist>
    <button class="boton boton-primario" type="submit">Guardar</button> <button class="boton" type="button" data-cancelar>Cancelar</button></form>`;
  const f = z.querySelector('form');
  f.querySelector('[data-cancelar]').onclick = () => { z.innerHTML = ''; };
  const porPollita = () => {
    const n = Number(f.aves_recibidas.value), c = Number(f.costo_compra.value);
    f.querySelector('[data-por-pollita]').textContent = n && c ? `Compra: $${n2.format(c / n)} por pollita.` : (crianza(f.etapa.value) ? 'Con pollitas y costo sale el costo de compra por pollita.' : '');
  };
  // Sugerencia con la curva de la línea × lo que realmente rinde la parvada
  const sugerir = async () => {
    const zs = f.querySelector('[data-sugerencia]'), desde = f.fecha_valor.value;
    zs.innerHTML = '';
    if (!p.curva || !desde || crianza(f.etapa.value)) return;
    try {
      const kg = await api.kgEsperadosCurva(p.lote_id, desde, Number(f.semana_desecho.value) || null);
      zs.innerHTML = kg == null ? 'Con esa edad ya pasó la semana de desecho: súbela o escribe los kg a mano.'
        : `Con la curva ${esc(p.curva)} al ${p.desempeno_pct == null ? 85 : n2.format(p.desempeno_pct)} % del estándar, desde el ${diaCorto(desde)} hasta la semana ${f.semana_desecho.value}: <b>${n2.format(kg)} kg por ave</b>
          <button type="button" class="boton boton-chico" data-usar="${kg}">Usar</button>`;
      zs.querySelector('[data-usar]')?.addEventListener('click', (ev) => { f.kg_huevo_ave.value = ev.target.dataset.usar; });
    } catch (e) { zs.textContent = ''; }
  };
  f.addEventListener('input', porPollita);
  ['fecha_valor', 'semana_desecho', 'etapa'].forEach((n) => f[n].addEventListener('change', sugerir));
  porPollita(); sugerir();
  f.addEventListener('submit', async (ev) => {
    ev.preventDefault();
    const datos = Object.fromEntries(new FormData(f).entries());
    try { await api.editarParvada(p.lote_id, datos); aviso('Parvada guardada.'); recargar(); } catch (e) { aviso(e.message, 'error'); }
  });
}

const filasCasetas = (g, nombre = 'aves') => g.casetas.map((c) => `<tr><td>${esc(c.nombre)}</td><td class="num">${n0.format(c.capacidad || 0)}</td>
  <td class="num"><input type="number" class="celda-num" min="0" step="1" data-caseta="${c.id}" aria-label="${nombre} de ${esc(c.nombre)}"></td></tr>`).join('');
const leerCasetas = (f) => [...f.querySelectorAll('[data-caseta]')].map((i) => ({ caseta_id: Number(i.dataset.caseta), aves: Number(i.value || 0) })).filter((x) => x.aves > 0);

function trasladar(z, ctx, p, recargar) {
  const destinos = ctx.todas.filter((g) => !g.crianza);
  z.innerHTML = `<form class="formulario margen-arriba" id="form-traslado"><div class="rejilla">
      <label>Día del traslado<input type="date" name="fecha" value="${hoy()}" max="${hoy()}" required></label>
      <label>Granja de postura<select name="destino">${opcionesGranjas(destinos, destinos[0]?.id)}</select></label>
      <label class="ancho2">Costo por ave $ <small>(vacío = lo calcula de la crianza)</small><input type="number" name="costo" min="0" step="0.0001"></label></div>
    <div class="casetas-destino"></div>
    <p class="nota">La crianza queda vacía. Las aves que no lleguen se pierden en el traslado; el costo se divide entre las que llegan.</p>
    <button class="boton boton-primario" type="submit">Trasladar</button> <button class="boton" type="button" data-cancelar>Cancelar</button></form>`;
  const f = z.querySelector('form'), zc = f.querySelector('.casetas-destino');
  const pintar = () => {
    const g = destinos.find((x) => String(x.id) === f.destino.value);
    zc.innerHTML = `<div class="tabla-scroll"><table class="tabla-captura"><thead><tr><th>Caseta</th><th class="num">Capacidad</th><th class="num">Aves que entran</th></tr></thead>
      <tbody>${filasCasetas(g)}<tr class="fila-grupo"><td>Total (vivas en crianza: ${n0.format(p.aves || 0)})</td><td></td><td class="num total">0</td></tr></tbody></table></div>`;
  };
  pintar();
  f.destino.addEventListener('change', pintar);
  f.addEventListener('input', () => { f.querySelector('.total').textContent = n0.format(leerCasetas(f).reduce((s, x) => s + x.aves, 0)); });
  f.querySelector('[data-cancelar]').onclick = () => { z.innerHTML = ''; };
  f.addEventListener('submit', async (ev) => {
    ev.preventDefault();
    try {
      const costo = await api.trasladarParvada(p.lote_id, f.fecha.value, Number(f.destino.value), leerCasetas(f), f.costo.value === '' ? null : Number(f.costo.value));
      aviso(`Parvada trasladada. Costo por ave: ${precio4(costo)}.`); recargar();
    } catch (e) { aviso(e.message, 'error'); }
  });
}

function nuevaParvada(z, ctx, recargar) {
  const capturables = ctx.granjas;
  const crianza = capturables.find((g) => g.crianza) || capturables[0];
  z.innerHTML = `<form class="formulario tarjeta" id="form-nueva-parvada"><div class="rejilla">
      <label>¿Qué es?<select name="etapa"><option value="crianza">Llegan pollitas a crianza (compra)</option><option value="postura">Parvada en postura que ya existe</option></select></label>
      <label>Nombre<input name="codigo" required placeholder="Ej. RMR 2027-1"></label>
      <label>Granja<select name="granja_id">${opcionesGranjas(capturables, crianza.id)}</select></label>
      <label>Día<input type="date" name="fecha" value="${hoy()}" max="${hoy()}" required></label>
      <label>Línea genética<input name="linea_genetica" list="lineas-nueva"></label>
      <label>Fecha de nacimiento<input type="date" name="fecha_nacimiento"></label>
      <label class="solo-crianza">Costo total de la compra $<input type="number" name="costo_compra" min="0" step="0.01"></label>
      <label class="solo-postura oculto">Valor por ave $<input type="number" name="costo_ave_inicio" min="0" step="0.0001"></label>
      <label class="ancho-total">Notas<input name="notas"></label></div>
    <datalist id="lineas-nueva"><option value="Bovans White"><option value="Hy-Line W-80"><option value="Lohmann"></datalist>
    <div class="casetas-nueva"></div>
    <p class="nota solo-crianza">Mientras no exista el módulo de Compras, el costo de la pollita se captura aquí; después se ligará a la compra.</p>
    <button class="boton boton-primario" type="submit">Registrar parvada</button> <button class="boton" type="button" data-cancelar>Cancelar</button></form>`;
  const f = z.querySelector('form'), zc = f.querySelector('.casetas-nueva');
  const pintar = () => {
    const g = capturables.find((x) => String(x.id) === f.granja_id.value);
    zc.innerHTML = `<div class="tabla-scroll"><table class="tabla-captura"><thead><tr><th>Caseta</th><th class="num">Capacidad</th><th class="num">Aves</th></tr></thead>
      <tbody>${filasCasetas(g)}</tbody></table></div>`;
    const post = f.etapa.value === 'postura';
    f.querySelectorAll('.solo-crianza').forEach((e) => e.classList.toggle('oculto', post));
    f.querySelectorAll('.solo-postura').forEach((e) => e.classList.toggle('oculto', !post));
  };
  pintar();
  f.addEventListener('change', (ev) => { if (['granja_id', 'etapa'].includes(ev.target.name)) pintar(); });
  f.querySelector('[data-cancelar]').onclick = () => { z.innerHTML = ''; };
  f.addEventListener('submit', async (ev) => {
    ev.preventDefault();
    const datos = Object.fromEntries(new FormData(f).entries());
    datos.casetas = leerCasetas(f);
    try {
      if (!datos.casetas.length) throw new Error('Escribe cuántas aves hay en cada caseta.');
      await api.crearParvada(datos); aviso('Parvada registrada.'); z.innerHTML = ''; recargar();
    } catch (e) { aviso(e.message, 'error'); }
  });
}

function inventario(zona, ctx, inv, parvadas) {
  const conAves = inv.filter((x) => x.aves !== 0);
  if (!conAves.length) { zona.innerHTML = '<p class="vacio">Sin aves registradas.</p>'; return; }
  const parv = (id) => parvadas.find((p) => p.lote_id === id);
  zona.innerHTML = `<div class="tabla-scroll"><table><thead><tr><th>Granja</th><th>Caseta</th><th>Parvada</th><th class="num">Aves</th><th class="num">Al día</th></tr></thead>
    <tbody>${conAves.map((x) => `<tr><td>${esc(x.granja)}</td><td>${esc(x.caseta || 'Granja completa')}</td>
      <td>${esc(parv(x.lote_id)?.codigo || '—')}${parv(x.lote_id)?.edad_semanas != null ? `<small>${parv(x.lote_id).edad_semanas} semanas</small>` : ''}</td>
      <td class="num">${n0.format(x.aves)}</td><td class="num">${diaCorto(x.al_dia)}</td></tr>`).join('')}
    <tr class="fila-grupo"><td>Total</td><td></td><td></td><td class="num">${n0.format(conAves.reduce((s, x) => s + x.aves, 0))}</td><td></td></tr></tbody></table></div>
    <p class="nota">Las aves no se capturan: salen de los movimientos (inventario inicial, llegadas, traslados, ventas, ajustes) menos la mortalidad diaria.</p>`;
}

function depreciacion(zona, filas) {
  if (!filas.length) { zona.innerHTML = '<p class="vacio">Sin depreciación: falta el valor por ave de las parvadas en postura.</p>'; return; }
  const s = (k) => filas.reduce((t, x) => t + Number(x[k] || 0), 0);
  zona.innerHTML = `<div class="tabla-scroll"><table><thead><tr><th>Granja · parvada</th><th class="num">Kg de huevo</th><th class="num">Depreciación</th><th class="num">Por kg</th>
      <th class="num">Pérdida por mortalidad</th><th class="num">Por kg</th><th class="num">Valor por ave</th><th class="num">Valor de la parvada</th></tr></thead>
    <tbody>${filas.map((x) => `<tr><td>${esc(x.granja)}<small>${esc(x.parvada)}</small></td><td class="num">${n0.format(x.kg_huevo)}</td>
      <td class="num">${fmt.dinero(x.depreciacion)}</td><td class="num">${x.kg_huevo > 0 ? precio4(x.depreciacion / x.kg_huevo) : '—'}</td>
      <td class="num">${fmt.dinero(x.perdida_mortalidad)}</td><td class="num">${x.kg_huevo > 0 ? precio4(x.perdida_mortalidad / x.kg_huevo) : '—'}</td>
      <td class="num">${precio4(x.valor_ave)}</td><td class="num">${fmt.dinero(x.valor_ave * x.aves)}</td></tr>`).join('')}
    <tr class="fila-grupo"><td>Total</td><td class="num">${n0.format(s('kg_huevo'))}</td><td class="num">${fmt.dinero(s('depreciacion'))}</td>
      <td class="num">${s('kg_huevo') ? precio4(s('depreciacion') / s('kg_huevo')) : '—'}</td><td class="num">${fmt.dinero(s('perdida_mortalidad'))}</td>
      <td class="num">${s('kg_huevo') ? precio4(s('perdida_mortalidad') / s('kg_huevo')) : '—'}</td><td></td>
      <td class="num">${fmt.dinero(filas.reduce((t, x) => t + x.valor_ave * x.aves, 0))}</td></tr></tbody></table></div>`;
}

async function movimientos(zona, ctx, sigue, recargar) {
  cargando(zona);
  try {
    const desde = hoy(-90);
    const [movs, ventas] = await Promise.all([api.avesMovimientos({ desde }), api.ventasAves(desde)]);
    if (!sigue()) return;
    const visibles = new Set(ctx.granjas.map((g) => g.id));
    const lista = movs.filter((m) => visibles.has(m.granja_id));
    const pendientes = ventas.filter((v) => Number(v.aves_ligadas) < Number(v.aves_vendidas));
    const g0 = ctx.granjas.find((g) => !g.crianza) || ctx.granjas[0];
    zona.innerHTML = `
      ${pendientes.length ? `<div class="caja caja-alerta">${pendientes.map((v) => `<p>Venta del ${diaCorto(v.fecha)} a ${esc(v.cliente || '—')}${v.granja ? ` (${esc(v.granja)})` : ''}:
        ${n0.format(v.aves_vendidas)} gallinas vendidas, ${n0.format(v.aves_ligadas)} dadas de salida.</p>`).join('')}</div>` : ''}
      ${ctx.puedeCapturar ? `<form class="formulario tarjeta" id="form-mov-aves"><div class="rejilla">
        <label>Qué pasó<select name="tipo"><option value="venta">Salen gallinas vendidas</option><option value="ajuste">Ajuste (conteo, error)</option></select></label>
        <label>Granja<select name="granja_id">${opcionesGranjas(ctx.granjas, g0.id)}</select></label>
        <label>Caseta<select name="caseta_id"></select></label>
        <label>Día<input type="date" name="fecha" value="${hoy()}" max="${hoy()}" required></label>
        <label class="solo-venta ancho2">Venta<select name="venta_id"><option value="">Sin ligar (aún no se captura la venta)</option>
          ${pendientes.map((v) => `<option value="${v.venta_id}" data-granja="${v.granja_id ?? ''}">${diaCorto(v.fecha)} · ${esc(v.cliente || '')} · faltan ${n0.format(v.aves_vendidas - v.aves_ligadas)}</option>`).join('')}</select></label>
        <label>Aves<input type="number" name="cantidad" step="1" required placeholder="Ajuste: − si faltan"></label>
        <label class="ancho2">Motivo / notas<input name="notas"></label></div>
        <button class="boton boton-primario" type="submit">Registrar</button></form>` : ''}
      ${lista.length ? `<div class="tabla-scroll margen-arriba"><table><thead><tr><th>Día</th><th>Granja · caseta</th><th>Movimiento</th><th class="num">Aves</th><th>Notas</th><th></th></tr></thead>
        <tbody>${lista.map((m) => `<tr><td>${diaCorto(m.fecha)}</td><td>${esc(m.granja)}<small>${esc(m.caseta || 'Granja completa')}${m.parvada ? ` · ${esc(m.parvada)}` : ''}</small></td>
          <td>${TIPOS[m.tipo] || m.tipo}${m.venta_id ? `<small>venta #${m.venta_id}</small>` : ''}</td>
          <td class="num ${m.cantidad < 0 ? 'dif-menos' : ''}">${m.cantidad > 0 ? '+' : ''}${n0.format(m.cantidad)}</td><td>${esc(m.notas || '')}</td>
          <td>${ctx.puedeCapturar && ['venta', 'ajuste'].includes(m.tipo) ? `<button type="button" class="boton boton-chico boton-peligro" data-quitar="${m.id}">Quitar</button>` : ''}</td></tr>`).join('')}</tbody></table></div>`
        : '<p class="vacio">Sin movimientos en los últimos 90 días.</p>'}`;
    const f = zona.querySelector('#form-mov-aves');
    if (f) {
      const casetas = () => {
        const g = ctx.granjas.find((x) => String(x.id) === f.granja_id.value);
        f.caseta_id.innerHTML = `<option value="">Granja completa</option>${g.casetas.map((c) => `<option value="${c.id}">${esc(c.nombre)}</option>`).join('')}`;
      };
      const tipo = () => f.querySelectorAll('.solo-venta').forEach((e) => e.classList.toggle('oculto', f.tipo.value !== 'venta'));
      casetas(); tipo();
      f.addEventListener('change', (ev) => { if (ev.target.name === 'granja_id') casetas(); if (ev.target.name === 'tipo') tipo(); });
      f.addEventListener('submit', async (ev) => {
        ev.preventDefault();
        const d = Object.fromEntries(new FormData(f).entries());
        if (d.tipo !== 'venta') delete d.venta_id;
        try { await api.registrarMovimientoAves(d); aviso('Movimiento registrado.'); recargar(); } catch (e) { aviso(e.message, 'error'); }
      });
    }
    zona.querySelectorAll('[data-quitar]').forEach((b) => {
      b.onclick = async () => {
        if (b.dataset.seguro !== '1') { b.dataset.seguro = '1'; b.textContent = '¿Seguro? Quitar'; return; }
        try { await api.eliminarMovimientoAves(Number(b.dataset.quitar)); aviso('Quitado.'); recargar(); } catch (e) { aviso(e.message, 'error'); }
      };
    });
  } catch (e) { if (sigue()) errorEn(zona, e); }
}
