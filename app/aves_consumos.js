// Aves → Consumos y gastos: lo que la granja usó de su almacén (baja inventario y carga el costo a aves) y gastos directos
// (luz, gas, reparaciones, compras en efectivo…). Todo se suma al costo de la granja.
import { api } from './api.js';
import { esc, fmt, hoy, aviso, cargando, errorEn } from './ui.js';
import { n0, n2, diaCorto, opcionesGranjas } from './aves.js';

export const RUBROS_GASTO = ['luz', 'agua', 'gas', 'combustible', 'personal', 'mantenimiento', 'útiles y herramientas', 'medicamento', 'vacuna',
  'material veterinario', 'detergentes y desinfectantes', 'uniformes', 'papelería', 'empaque', 'fletes', 'laboratorio', 'renta', 'otros'];
const mayus = (t) => t[0].toUpperCase() + t.slice(1);

export function pestanaConsumos(zona, ctx, sigue) {
  zona.innerHTML = `
    <form class="filtros" id="filtros-consumos">
      <label>Granja<select name="granja">${opcionesGranjas(ctx.granjas, ctx.granjas[0].id)}</select></label>
      <label>Desde<input type="date" name="desde" value="${hoy(-30)}"></label>
      <label>Hasta<input type="date" name="hasta" value="${hoy()}"></label>
    </form>
    ${ctx.puedeCapturar ? `<div class="selector-modo" role="tablist">
      <label><input type="radio" name="que" value="almacen" checked> Usó del almacén de la granja</label>
      <label><input type="radio" name="que" value="gasto"> Gasto directo (luz, gas, reparación, compra en efectivo…)</label></div>
    <div id="captura-consumo"></div>` : ''}
    <div id="lista-consumos"></div>`;
  const f = zona.querySelector('#filtros-consumos'), cap = zona.querySelector('#captura-consumo'), lista = zona.querySelector('#lista-consumos');
  const granja = () => ctx.granjas.find((g) => String(g.id) === f.granja.value);
  const que = () => zona.querySelector('[name=que]:checked')?.value;

  const cargarLista = async () => {
    cargando(lista);
    try {
      const filas = await api.consumosAves(granja().id, f.desde.value, f.hasta.value);
      if (sigue()) pintarLista(lista, filas, ctx.puedeCapturar, cargarLista, (x) => {
        zona.querySelector('[name=que][value=gasto]').checked = true;
        const notas = (x.detalle || '').split(' · ').slice(1).join(' · ');
        formularioGasto(cap, granja(), cargarLista, { ...x, notas });
        cap.scrollIntoView({ behavior: 'smooth' });
      });
    } catch (e) { if (sigue()) errorEn(lista, e); }
  };
  const cargarCaptura = async () => {
    if (!cap) return;
    if (que() === 'gasto') { formularioGasto(cap, granja(), cargarLista); return; }
    cargando(cap);
    try {
      const exist = await api.existenciasAves(granja().id);
      if (sigue()) formularioConsumo(cap, granja(), exist, () => { cargarLista(); cargarCaptura(); });
    } catch (e) { if (sigue()) errorEn(cap, e); }
  };
  f.addEventListener('change', (ev) => { if (ev.target.name === 'granja') cargarCaptura(); cargarLista(); });
  zona.querySelectorAll('[name=que]').forEach((r) => r.addEventListener('change', cargarCaptura));
  cargarCaptura(); cargarLista();
}

function formularioConsumo(cap, g, exist, listo) {
  const almacenes = [...new Map(exist.map((x) => [x.almacen_id, x.almacen])).entries()];
  if (!exist.length) {
    cap.innerHTML = `<div class="caja caja-info"><p>El almacén de ${esc(g.nombre)} no tiene artículos con existencia. Lo que llega del almacén central
      (pedidos surtidos) ya se carga solo a la granja; aquí se registra lo que se usa de lo que la granja tiene guardado.</p></div>`;
    return;
  }
  const etiqueta = (x) => `${x.articulo} · ${x.almacen.split(' · ').at(-1)}`;
  cap.innerHTML = `<form class="formulario tarjeta" id="form-consumo">
    <div class="rejilla">
      <label>Día<input type="date" name="fecha" value="${hoy()}" max="${hoy()}" required></label>
      <label class="ancho2">Para qué / dónde<input name="notas" placeholder="Ej. vacuna Newcastle caseta 3, limpieza de bodegas"></label>
    </div>
    <datalist id="arts-aves">${exist.map((x) => `<option value="${esc(etiqueta(x))}">`).join('')}</datalist>
    <div class="tabla-scroll"><table class="tabla-captura"><thead><tr><th>Artículo</th><th class="num">Cantidad</th><th class="num">Hay</th><th class="num">Costo</th><th></th></tr></thead><tbody></tbody></table></div>
    <button type="button" class="boton boton-chico" data-mas>+ Otro artículo</button>
    <p class="nota">${almacenes.length > 1 ? `Se toma de ${almacenes.map(([, n]) => esc(n)).join(' o ')}.` : `Se toma de ${esc(almacenes[0][1])}.`}
      Baja el inventario de la granja y el costo se carga a aves.</p>
    <button class="boton boton-primario" type="submit">Registrar consumo</button></form>`;
  const f = cap.querySelector('form'), cuerpo = f.querySelector('tbody');
  const fila = () => `<tr><td><input name="articulo" list="arts-aves" placeholder="Busca el artículo" aria-label="Artículo"></td>
    <td class="num"><input type="number" class="celda-num" name="cantidad" min="0" step="any" inputmode="decimal" aria-label="Cantidad"></td>
    <td class="num hay">—</td><td class="num costo">—</td><td><button type="button" class="boton boton-chico" data-quitar>Quitar</button></td></tr>`;
  cuerpo.innerHTML = fila() + fila();
  const buscar = (t) => exist.find((x) => etiqueta(x) === t.trim()) || exist.find((x) => x.articulo.toLowerCase() === t.trim().toLowerCase());
  f.addEventListener('input', () => cuerpo.querySelectorAll('tr').forEach((tr) => {
    const a = buscar(tr.querySelector('[name=articulo]').value), c = Number(tr.querySelector('[name=cantidad]').value || 0);
    tr.querySelector('.hay').innerHTML = a ? `<span class="${c > Number(a.existencia) ? 'dif-menos' : ''}">${n2.format(a.existencia)} ${esc(a.unidad || '')}</span>` : '—';
    tr.querySelector('.costo').textContent = a && c ? (a.costo_promedio == null ? 'sin costo' : fmt.dinero(c * a.costo_promedio)) : '—';
  }));
  f.addEventListener('click', (ev) => {
    if (ev.target.closest('[data-mas]')) cuerpo.insertAdjacentHTML('beforeend', fila());
    if (ev.target.closest('[data-quitar]')) { ev.target.closest('tr').remove(); if (!cuerpo.children.length) cuerpo.innerHTML = fila(); }
  });
  f.addEventListener('submit', async (ev) => {
    ev.preventDefault();
    try {
      const renglones = [];
      for (const tr of cuerpo.querySelectorAll('tr')) {
        const t = tr.querySelector('[name=articulo]').value, c = Number(tr.querySelector('[name=cantidad]').value || 0);
        if (!t.trim() && !c) continue;
        const a = buscar(t);
        if (!a) throw new Error(`"${t}" no está en el almacén de la granja. Elige de la lista.`);
        if (c <= 0) throw new Error(`Escribe la cantidad de ${a.articulo}.`);
        if (c > Number(a.existencia)) throw new Error(`De ${a.articulo} solo hay ${n2.format(a.existencia)} ${a.unidad || ''}.`);
        renglones.push({ ...a, cantidad: c });
      }
      if (!renglones.length) throw new Error('Elige al menos un artículo.');
      // Un registro por almacén (general o de aves)
      for (const [alm] of almacenes) {
        const r = renglones.filter((x) => x.almacen_id === alm);
        if (r.length) await api.registrarConsumoAves(g.id, alm, f.fecha.value, r.map((x) => ({ articulo_id: x.articulo_id, cantidad: x.cantidad })), f.notas.value);
      }
      aviso('Consumo registrado.');
      listo();
    } catch (e) { aviso(e.message, 'error'); }
  });
}

function formularioGasto(cap, g, listo, gasto = null) {
  cap.innerHTML = `<form class="formulario tarjeta" id="form-gasto">
    ${gasto ? `<p><b>Corrigiendo gasto del ${diaCorto(gasto.fecha)}</b></p>` : ''}
    <div class="rejilla">
      <label>Día<input type="date" name="fecha" value="${gasto?.fecha || hoy()}" max="${hoy()}" required></label>
      <label>Rubro<select name="rubro" required><option value="">Elige…</option>${RUBROS_GASTO.map((r) => `<option value="${r}" ${gasto?.rubro === r ? 'selected' : ''}>${mayus(r)}</option>`).join('')}</select></label>
      <label class="ancho2">Concepto<input name="concepto" required value="${esc(gasto?.concepto || '')}" placeholder="Ej. recibo CFE, 10 escobas, reparación de bomba"></label>
      <label>Cantidad<input type="number" name="cantidad" min="0" step="any" inputmode="decimal" value="${gasto?.cantidad ?? ''}" placeholder="Opcional"></label>
      <label>Unidad<input name="unidad" value="${esc(gasto?.unidad || '')}" placeholder="pieza, litro, kWh…"></label>
      <label>Monto $<input type="number" name="monto" min="0.01" step="0.01" inputmode="decimal" required value="${gasto?.importe ?? ''}"></label>
      <label>Notas<input name="notas" value="${esc(gasto?.notas || '')}" placeholder="Opcional"></label>
    </div>
    <button class="boton boton-primario" type="submit">${gasto ? 'Guardar corrección' : 'Registrar gasto'}</button>
    ${gasto ? '<button class="boton" type="button" data-cancelar>Cancelar</button>' : ''}</form>`;
  const f = cap.querySelector('form');
  f.querySelector('[data-cancelar]')?.addEventListener('click', () => formularioGasto(cap, g, listo));
  f.addEventListener('submit', async (ev) => {
    ev.preventDefault();
    try {
      await api.guardarGastoGranja({ fecha: f.fecha.value, granja_id: g.id, area: 'aves', rubro: f.rubro.value, concepto: f.concepto.value,
        cantidad: f.cantidad.value, unidad: f.unidad.value, monto: f.monto.value, notas: f.notas.value }, gasto?.id);
      aviso(gasto ? 'Gasto corregido.' : 'Gasto registrado.');
      formularioGasto(cap, g, listo);
      listo();
    } catch (e) { aviso(e.message, 'error'); }
  });
}

function pintarLista(zona, filas, puede, recargar, editar) {
  const total = filas.reduce((s, x) => s + Number(x.importe || 0), 0);
  const porRubro = new Map();
  filas.forEach((x) => porRubro.set(x.rubro, (porRubro.get(x.rubro) || 0) + Number(x.importe || 0)));
  const rubros = [...porRubro.entries()].sort((a, b) => b[1] - a[1]);
  zona.innerHTML = `<h2>Consumos y gastos del periodo</h2>
    <div class="kpis"><div class="kpi"><span>Total cargado a aves</span><b>${fmt.dinero(total)}</b><small>${filas.length} registros · sin alimento</small></div>
      ${rubros.slice(0, 3).map(([r, v]) => `<div class="kpi"><span>${esc(mayus(r))}</span><b>${fmt.dinero(v)}</b></div>`).join('')}</div>
    ${filas.length ? `<div class="tabla-scroll margen-arriba"><table><thead><tr><th>Día</th><th>Qué</th><th class="num">Cantidad</th><th class="num">Importe</th><th>Detalle</th><th></th></tr></thead>
      <tbody>${filas.map((x, i) => `<tr><td>${diaCorto(x.fecha)}</td><td>${esc(x.concepto)}<small>${esc(mayus(x.rubro))} · ${x.tipo === 'gasto' ? 'gasto directo' : 'del almacén'}</small></td>
        <td class="num">${x.cantidad == null ? '—' : `${n2.format(x.cantidad)} ${esc(x.unidad || '')}`}</td>
        <td class="num">${x.sin_costo ? '<span class="estado estado-parcial">Sin costo</span>' : fmt.dinero(x.importe)}</td>
        <td>${esc(x.detalle || '')}${x.capturado_por ? `<small>${esc(x.capturado_por)}</small>` : ''}</td>
        <td>${puede && x.se_puede_quitar ? `${x.tipo === 'gasto' ? `<button type="button" class="boton boton-chico" data-editar="${i}">Corregir</button>` : ''}
          <button type="button" class="boton boton-chico boton-peligro" data-quitar="${i}">Quitar</button>` : ''}</td></tr>`).join('')}</tbody></table></div>`
      : '<p class="vacio">Nada registrado en este periodo.</p>'}`;
  zona.querySelectorAll('[data-quitar]').forEach((b) => {
    b.onclick = async () => {
      const x = filas[Number(b.dataset.quitar)];
      if (b.dataset.seguro !== '1') { b.dataset.seguro = '1'; b.textContent = '¿Seguro? Quitar'; return; }
      try {
        if (x.tipo === 'gasto') await api.eliminarGastoGranja(x.id); else await api.eliminarConsumoAves(x.id);
        aviso('Quitado.'); recargar();
      } catch (e) { aviso(e.message, 'error'); }
    };
  });
  zona.querySelectorAll('[data-editar]').forEach((b) => { b.onclick = () => editar(filas[Number(b.dataset.editar)]); });
}
