// Costos por actividad: aves, cerdos, ganado bovino, borregos, arándanos y agricultura. Todo sale de lo que ya se registra
// (alimento de planta, almacén, compras, pagos, gastos de granja, depreciación de parvadas). Los generales se reparten:
// los de cada granja por lo que vendió cada actividad de esa granja, los de planta por kg de alimento y los de la empresa
// por % de ventas. Lo de crianza es inversión en la pollita (se deprecia en la postura) y se muestra aparte.
import { api } from './api.js';
import { esc, fmt, cargando, errorEn, hoy } from './ui.js';
import { graficaBarras, colorSerie } from './graficas.js';

export const ACTIVIDADES = [['aves', 'Aves'], ['cerdos', 'Cerdos'], ['ganado', 'Ganado bovino'], ['borregos', 'Borregos'], ['berries', 'Arándanos'], ['agricultura', 'Agricultura']];
const TIPOS = [['directo', 'Directo'], ['general de granja', 'General de granja'], ['planta', 'Planta'], ['generales empresa', 'Generales empresa'], ['depreciación', 'Depreciación']];
const PENDIENTES = 'Nómina, talleres y vehículos se sumarán aquí cuando se capturen en la página.';
const nombreAct = (a) => ACTIVIDADES.find(([k]) => k === a)?.[1] || (a === 'sin repartir' ? 'Sin repartir' : a);

export function pantallaCostos(cont, seccion) {
  let vivo = true;
  const actual = ACTIVIDADES.some(([k]) => k === seccion) ? seccion : 'resumen';
  const mes = hoy().slice(0, 7);
  cont.innerHTML = `<h1>Costos</h1>
    <nav class="pestanas" aria-label="Secciones de costos">${[['resumen', 'Resumen'], ...ACTIVIDADES].map(([k, n]) => `<a href="#/costos/${k}" class="${k === actual ? 'activo' : ''}">${n}</a>`).join('')}</nav>
    <form class="filtros" id="filtros-costos">
      <label>Desde<input type="date" name="desde" value="${mes}-01" required></label>
      <label>Hasta<input type="date" name="hasta" value="${hoy()}" required></label>
    </form>
    <div id="zona-costos"></div>`;
  const f = cont.querySelector('#filtros-costos'), z = cont.querySelector('#zona-costos');
  const cargar = async () => {
    cargando(z);
    try {
      const [costos, ventas, prod] = await Promise.all([api.costosDetalle(f.desde.value, f.hasta.value), api.ventasActividades(f.desde.value, f.hasta.value),
        api.produccionGranjas(f.desde.value, f.hasta.value)]);
      if (!vivo) return;
      if (actual === 'resumen') resumen(z, costos, ventas); else actividad(z, actual, costos, ventas, prod, { desde: f.desde.value, hasta: f.hasta.value });
    } catch (e) { errorEn(z, e); }
  };
  f.addEventListener('change', cargar);
  cargar();
  return () => { vivo = false; };
}

const sumar = (l) => l.reduce((s, x) => s + Number(x.importe || 0), 0);
const ingresosDe = (ventas, a) => ventas.filter((v) => v.actividad === a).reduce((s, v) => s + Number(v.ingresos || 0), 0);

function resumen(z, costos, ventas) {
  const cuenta = costos.filter((c) => c.tipo !== 'inversión en crianza');
  const filas = ACTIVIDADES.map(([k, n]) => {
    const c = cuenta.filter((x) => x.actividad === k), ing = ingresosDe(ventas, k), total = sumar(c);
    return { k, n, ing, total, por: Object.fromEntries(TIPOS.map(([t]) => [t, sumar(c.filter((x) => x.tipo === t))])) };
  });
  const sinRepartir = sumar(cuenta.filter((x) => x.actividad === 'sin repartir'));
  const crianza = sumar(costos.filter((c) => c.tipo === 'inversión en crianza'));
  const otros = ingresosDe(ventas, 'otros');
  const T = (campo) => filas.reduce((s, r) => s + (campo(r) || 0), 0);
  z.innerHTML = `
    <div class="kpis">
      <div class="kpi"><span>Ventas</span><b>${fmt.dinero(T((r) => r.ing) + otros)}</b>${otros ? `<small>${fmt.dinero(otros)} sin actividad</small>` : ''}</div>
      <div class="kpi"><span>Costos</span><b>${fmt.dinero(T((r) => r.total) + sinRepartir)}</b></div>
      <div class="kpi ${T((r) => r.ing - r.total) < 0 ? 'kpi-alerta' : ''}"><span>Resultado</span><b>${fmt.dinero(T((r) => r.ing) + otros - T((r) => r.total) - sinRepartir)}</b></div>
      <div class="kpi"><span>Inversión en crianza</span><b>${fmt.dinero(crianza)}</b><small>se deprecia en la postura</small></div>
    </div>
    <div class="tarjeta margen-arriba"><h3>Ventas contra costos por actividad</h3><div id="g-actividades"></div></div>
    <div class="tabla-scroll margen-arriba"><table id="tabla-costos"><thead><tr><th>Actividad</th><th class="num">Ventas</th>
      ${TIPOS.map(([, n]) => `<th class="num">${n}</th>`).join('')}<th class="num">Costo total</th><th class="num">Resultado</th></tr></thead>
      <tbody>${filas.map((r) => `<tr><td><a href="#/costos/${r.k}">${esc(r.n)}</a></td><td class="num">${fmt.dinero(r.ing)}</td>
        ${TIPOS.map(([t]) => `<td class="num">${r.por[t] ? fmt.dinero(r.por[t]) : '—'}</td>`).join('')}
        <td class="num"><b>${fmt.dinero(r.total)}</b></td><td class="num ${r.ing - r.total < 0 ? 'dif-menos' : ''}">${fmt.dinero(r.ing - r.total)}</td></tr>`).join('')}
        ${sinRepartir ? `<tr><td>Sin repartir <small>no hay ventas ni alimento en el periodo para repartirlo</small></td><td></td>${TIPOS.map(() => '<td></td>').join('')}<td class="num">${fmt.dinero(sinRepartir)}</td><td></td></tr>` : ''}
      </tbody></table></div>
    <p class="nota">Los generales de cada granja se reparten según lo que vendió cada actividad de esa granja; los de planta según los kg de alimento
      de cada actividad; los de la empresa según el % de ventas. ${PENDIENTES}</p>`;
  graficaBarras(z.querySelector('#g-actividades'), { etiquetas: filas.map((r) => r.n), titulo: 'Ventas y costos por actividad', formato: fmt.dinero,
    formatoEje: (v) => (Math.abs(v) >= 1e6 ? `${(v / 1e6).toLocaleString('es-MX', { maximumFractionDigits: 1 })} M` : `${Math.round(v / 1000)} mil`),
    series: [{ nombre: 'Ventas', color: colorSerie(0), valores: filas.map((r) => r.ing) }, { nombre: 'Costos', color: colorSerie(1), valores: filas.map((r) => r.total) }] });
}

// ---------- Una actividad: estado de costos con una columna por granja (como los formatos de costos) ----------
const ORDEN_RUBROS = ['personal', 'nómina', 'alimento', 'medicamento', 'vacuna', 'material veterinario', 'útiles y herramientas', 'mantenimiento', 'luz', 'agua', 'gas',
  'uniformes', 'laboratorio', 'detergentes y desinfectantes', 'empaque', 'papelería', 'renta', 'fletes', 'combustible', 'depreciación de parvada', 'pérdida por mortalidad'];
const NOMBRE_RUBRO = { 'depreciación de parvada': 'Agotamiento (depreciación de parvada)', 'pérdida por mortalidad': 'Mortalidad (valor de aves muertas)', personal: 'Nómina / personal' };
const rubroTxt = (r) => NOMBRE_RUBRO[r] || (r ? r.charAt(0).toUpperCase() + r.slice(1) : 'Otros');
const ordenRubro = (a, b) => { const i = ORDEN_RUBROS.indexOf(a), j = ORDEN_RUBROS.indexOf(b); return (i < 0 ? 99 : i) - (j < 0 ? 99 : j) || a.localeCompare(b); };
const SECCIONES = [
  ['Costos directos', ['directo', 'general de granja', 'depreciación'], 'Total costos directos'],
  ['Costos indirectos', ['planta'], 'Total costos indirectos'],
  ['Gastos de operación', ['generales empresa'], 'Total gastos de operación'],
];

function actividad(z, k, costos, ventas, prod, periodo) {
  const c = costos.filter((x) => x.actividad === k && x.tipo !== 'inversión en crianza');
  const crianza = costos.filter((x) => x.actividad === k && x.tipo === 'inversión en crianza');
  const prodK = prod.filter((p) => p.actividad === k);
  const ventasK = ventas.filter((v) => v.actividad === k);
  const ids = [...new Set([...c.map((x) => x.granja_id), ...ventasK.map((v) => v.granja_id), ...prodK.map((p) => p.granja_id)])];
  const nombre = (id) => (id == null ? 'Sin granja' : costos.find((x) => x.granja_id === id)?.granja || `Granja ${id}`);
  const costoDe = (id) => sumar(c.filter((x) => x.granja_id === id));
  const granjas = ids.sort((a, b) => (a == null) - (b == null) || costoDe(b) - costoDe(a));
  const ventaDe = (id) => ventasK.filter((v) => v.granja_id === id).reduce((s, v) => s + Number(v.ingresos || 0), 0);
  const prodDe = (id, u) => Number(prodK.find((p) => p.granja_id === id && p.unidad === u)?.cantidad || 0);
  const kgTot = prodK.filter((p) => p.unidad === 'kg de huevo').reduce((s, p) => s + Number(p.cantidad), 0);
  const pzTot = prodK.filter((p) => p.unidad === 'piezas de huevo').reduce((s, p) => s + Number(p.cantidad), 0);
  const total = sumar(c), ing = ingresosDe(ventas, k);
  const celda = (v, b = false) => `<td class="num">${v ? (b ? `<b>${fmt.dinero(v)}</b>` : fmt.dinero(v)) : '—'}</td>`;
  const fila = (txt, fx, clase = '') => `<tr class="${clase}"><td>${txt}</td>${celda(fx(null, true), true)}${granjas.map((g) => celda(fx(g))).join('')}</tr>`;
  const de = (tipos, rubro) => (g, todos) => sumar(c.filter((x) => tipos.includes(x.tipo) && (rubro == null || x.rubro === rubro) && (todos || x.granja_id === g)));
  const secciones = SECCIONES.map(([titulo, tipos, pie]) => {
    const rubros = [...new Set(c.filter((x) => tipos.includes(x.tipo)).map((x) => x.rubro))].sort(ordenRubro);
    if (!rubros.length) return '';
    return `<tr class="fila-grupo"><td colspan="${granjas.length + 2}">${titulo}</td></tr>
      ${rubros.map((r) => fila(esc(rubroTxt(r)), de(tipos, r))).join('')}${fila(pie, de(tipos, null), 'fila-subtotal')}`;
  }).join('');
  const porKg = (g, todos) => { const kg = todos ? kgTot : prodDe(g, 'kg de huevo'); const t = todos ? total : costoDe(g); return kg ? t / kg : 0; };
  z.innerHTML = `
    <div class="kpis">
      <div class="kpi"><span>Ventas</span><b>${fmt.dinero(ing)}</b></div>
      <div class="kpi"><span>Costo total</span><b>${fmt.dinero(total)}</b></div>
      <div class="kpi ${ing - total < 0 ? 'kpi-alerta' : ''}"><span>Resultado</span><b>${fmt.dinero(ing - total)}</b></div>
      ${kgTot ? `<div class="kpi"><span>Costo por kg de huevo</span><b>${fmt.dinero(total / kgTot)}</b><small>${Math.round(kgTot).toLocaleString('es-MX')} kg producidos</small></div>
        <div class="kpi"><span>Costo por caja (360)</span><b>${fmt.dinero((total / pzTot) * 360)}</b><small>${(pzTot / 360).toLocaleString('es-MX', { maximumFractionDigits: 0 })} cajas</small></div>` : ''}
    </div>
    ${c.length ? `<h3 class="margen-arriba">Estado de costos por granja</h3>
    <p class="nota">Toca el nombre de una granja para ver su detalle y de dónde sale cada costo.</p>
    <div class="tabla-scroll"><table id="tabla-estado" class="tabla-estado"><thead><tr><th>Concepto</th><th class="num">Total</th>
      ${granjas.map((g) => `<th class="num">${g == null ? 'Sin granja' : `<button type="button" class="enlace" data-granja="${g}">${esc(nombre(g))}</button>`}</th>`).join('')}</tr></thead>
      <tbody>${secciones}
        ${fila('<b>TOTAL COSTO</b>', (g, t) => (t ? total : costoDe(g)), 'fila-total')}
        ${kgTot ? `<tr><td>Kg de huevo producidos</td><td class="num">${Math.round(kgTot).toLocaleString('es-MX')}</td>${granjas.map((g) => `<td class="num">${prodDe(g, 'kg de huevo') ? Math.round(prodDe(g, 'kg de huevo')).toLocaleString('es-MX') : '—'}</td>`).join('')}</tr>`
          + fila('<b>Costo por kg</b>', porKg, 'fila-subtotal') : ''}
        ${fila('Ventas', (g, t) => (t ? ing : ventaDe(g)))}
        ${fila('Resultado', (g, t) => (t ? ing - total : ventaDe(g) - costoDe(g)), 'fila-subtotal')}
      </tbody></table></div>`
      : `<p class="vacio margen-arriba">Todavía no hay costos de ${esc(nombreAct(k).toLowerCase())} en este periodo.</p>`}
    ${crianza.length ? `<div class="caja caja-info margen-arriba"><p><b>Inversión en crianza: ${fmt.dinero(sumar(crianza))}</b> en el periodo (${[...new Set(crianza.map((x) => x.rubro))].map((r) => `${esc(rubroTxt(r))} ${fmt.dinero(sumar(crianza.filter((x) => x.rubro === r)))}`).join(', ')}).
      No es costo del mes: se acumula en el costo de la pollita y se deprecia por kg de huevo cuando la parvada pasa a postura.</p></div>` : ''}
    ${k === 'cerdos' ? '<section id="zona-sitio1" class="margen-arriba"></section>' : ''}
    <p class="nota">${PENDIENTES}</p>
    <aside class="panel-lateral oculto" id="panel-granja" aria-label="Detalle de la granja"></aside>`;
  if (k === 'cerdos') sitio1(z.querySelector('#zona-sitio1'), periodo);
  const panel = z.querySelector('#panel-granja');
  z.querySelector('#tabla-estado')?.addEventListener('click', (ev) => {
    const b = ev.target.closest('[data-granja]'); if (!b) return;
    abrirGranja(panel, k, Number(b.dataset.granja), nombre(Number(b.dataset.granja)), c.filter((x) => x.granja_id === Number(b.dataset.granja)),
      { ventas: ventaDe(Number(b.dataset.granja)), kg: prodDe(Number(b.dataset.granja), 'kg de huevo') }, periodo);
  });
}

// Panel lateral: el estado de costos de una granja y los movimientos que lo forman.
async function abrirGranja(panel, k, id, nombre, c, extra, periodo) {
  const total = sumar(c);
  const secciones = SECCIONES.map(([titulo, tipos, pie]) => {
    const rubros = [...new Set(c.filter((x) => tipos.includes(x.tipo)).map((x) => x.rubro))].sort(ordenRubro);
    if (!rubros.length) return '';
    const sub = sumar(c.filter((x) => tipos.includes(x.tipo)));
    return `<tr class="fila-grupo"><td colspan="3">${titulo}</td></tr>${rubros.map((r) => { const v = sumar(c.filter((x) => tipos.includes(x.tipo) && x.rubro === r));
      return `<tr><td>${esc(rubroTxt(r))}</td><td class="num">${fmt.dinero(v)}</td><td class="num">${total ? ((100 * v) / total).toFixed(1) : 0} %</td></tr>`; }).join('')}
      <tr class="fila-subtotal"><td>${pie}</td><td class="num">${fmt.dinero(sub)}</td><td class="num">${total ? ((100 * sub) / total).toFixed(1) : 0} %</td></tr>`;
  }).join('');
  panel.innerHTML = `<div class="panel-cabeza"><h2>${esc(nombre)} · ${esc(nombreAct(k))}</h2><button type="button" class="boton boton-chico" data-cerrar aria-label="Cerrar">Cerrar</button></div>
    <div class="kpis kpis-chicos"><div class="kpi"><span>Costo</span><b>${fmt.dinero(total)}</b></div><div class="kpi"><span>Ventas</span><b>${fmt.dinero(extra.ventas)}</b></div>
      ${extra.kg ? `<div class="kpi"><span>Costo por kg</span><b>${fmt.dinero(total / extra.kg)}</b></div>` : ''}</div>
    <table class="tabla-estado"><tbody>${secciones}<tr class="fila-total"><td>TOTAL COSTO</td><td class="num">${fmt.dinero(total)}</td><td></td></tr></tbody></table>
    <h3 class="margen-arriba">Movimientos de la granja</h3><p class="nota">Lo cargado directo a ${esc(nombreAct(k).toLowerCase())} y lo general de la granja (antes de repartir). Los indirectos y gastos de operación se reparten y no tienen movimiento propio aquí.</p>
    <div id="movs-granja"><p class="nota">Cargando…</p></div>`;
  panel.classList.remove('oculto');
  document.body.classList.add('con-panel');
  panel.querySelector('[data-cerrar]').onclick = () => { panel.classList.add('oculto'); document.body.classList.remove('con-panel'); };
  try {
    const movs = (await api.entradasGranja(id, periodo.desde, periodo.hasta)).filter((m) => m.carga_costo && (m.area === k || m.area == null) && Number(m.importe));
    panel.querySelector('#movs-granja').innerHTML = movs.length ? `<table class="tabla-movs"><tbody>${movs.map((m) => `<tr><td>${fmt.fecha(m.fecha)}<small>${esc(rubroTxt(m.rubro))}${m.area ? '' : ' · general'}</small></td>
      <td>${esc(m.concepto || '')}<small>${esc(m.detalle || '')}</small></td><td class="num">${fmt.dinero(m.importe)}</td></tr>`).join('')}</tbody></table>`
      : '<p class="vacio">Sin movimientos directos en el periodo.</p>';
  } catch (e) { panel.querySelector('#movs-granja').textContent = e.message; }
}

// ---------- Cerdos sitio 1: costo por lechón destetado por granja (formato "Costo de Producción") ----------
async function sitio1(z, periodo) {
  z.innerHTML = '<p class="nota">Cargando sitio 1…</p>';
  let datos;
  try { datos = await api.costoSitio1(periodo.desde, periodo.hasta); } catch (e) { z.innerHTML = `<p class="error-form">${esc(e.message)}</p>`; return; }
  if (!datos.length) { z.innerHTML = ''; return; }
  const N = (v) => Number(v || 0);
  const g = datos.map((d) => {
    const p = d.produccion || {}, c = d.costos || [];
    const costo = sumar(c), desecho = N(d.desecho?.importe), neto = costo - desecho;
    const nac = N(p.nacidos_vivos) + N(p.nacidos_muertos) + N(p.momias);
    return { ...d, p, c, costo, desecho, neto, nac, dest: N(p.destetados), kgDest: N(p.kg_destetados) };
  });
  const num = (v, dec = 0) => (v == null || !isFinite(v) || v === 0 ? '—' : Number(v).toLocaleString('es-MX', { minimumFractionDigits: dec, maximumFractionDigits: dec }));
  const pct = (a, b) => (b ? `${((100 * a) / b).toFixed(1)} %` : '—');
  const $ = (v) => (v ? fmt.dinero(v) : '—');
  const fila = (txt, fx, clase = '') => `<tr class="${clase}"><td>${txt}</td>${g.map((x) => `<td class="num">${fx(x)}</td>`).join('')}</tr>`;
  const grupo = (t) => `<tr class="fila-grupo"><td colspan="${g.length + 1}">${t}</td></tr>`;
  const etapas = [...new Set(g.flatMap((x) => (x.alimento || []).map((a) => a.etapa)))].sort();
  const alim = (x, e, campo) => (x.alimento || []).filter((a) => e == null || a.etapa === e).reduce((s, a) => s + N(a[campo]), 0);
  const rubrosDir = [...new Set(g.flatMap((x) => x.c.filter((r) => ['directo', 'general de granja'].includes(r.tipo)).map((r) => r.rubro)))].sort(ordenRubro);
  const de = (x, tipos, rubro) => sumar(x.c.filter((r) => tipos.includes(r.tipo) && (rubro == null || r.rubro === rubro)));
  const sinDatos = g.filter((x) => !x.p.semanas).map((x) => x.granja);
  z.innerHTML = `<h3>Sitio 1: costo por lechón destetado</h3>
    <p class="nota">Costo de maternidad, gestación y reemplazos de cada granja ÷ lechones destetados de los resúmenes semanales (Cerdos → Sitio 1 semanal).
      Lo que se registró con sitio (órdenes, compras, salidas y pedidos de almacén, pagos) va completo a su sitio; lo de "general cerdo" se reparte
      en proporción a los kg de alimento de sitio 1. Una orden sin sitio toma el de su fórmula.</p>
    ${g.some((x) => N(x.desecho?.sin_sitio)) ? `<div class="caja caja-alerta"><p>Hay ventas de desecho sin sitio que no se restaron: ${g.filter((x) => N(x.desecho?.sin_sitio)).map((x) => `<b>${esc(x.granja)}</b> ${fmt.dinero(x.desecho.sin_sitio)}`).join(', ')}.
      Márcales el sitio en la venta (Ventas → Cerdo) para que cuenten.</p></div>` : ''}
    ${sinDatos.length ? `<div class="caja caja-alerta"><p>Sin semanas capturadas en el periodo: <b>${sinDatos.map(esc).join(', ')}</b>. Sin lechones destetados no se puede sacar el costo por lechón.</p></div>` : ''}
    <div class="tabla-scroll margen-arriba"><table class="tabla-estado" id="tabla-sitio1"><thead><tr><th>Concepto</th>${g.map((x) => `<th class="num">${esc(x.granja)}</th>`).join('')}</tr></thead><tbody>
      ${grupo('Productividad')}
      ${fila('Semanas capturadas', (x) => num(x.p.semanas))}
      ${fila('Inventario de hembras (promedio)', (x) => num(x.p.hembras))}
      ${fila('Partos', (x) => num(x.p.partos))}
      ${fila('Total nacidos', (x) => num(x.nac))}
      ${fila('Nacidos vivos', (x) => num(x.p.nacidos_vivos))}
      ${fila('Nacidos vivos por parto', (x) => num(N(x.p.partos) && N(x.p.nacidos_vivos) / N(x.p.partos), 1))}
      ${fila('% nacidos muertos', (x) => pct(N(x.p.nacidos_muertos), x.nac))}
      ${fila('% momias', (x) => pct(N(x.p.momias), x.nac))}
      ${fila('Mortalidad predestete', (x) => pct(N(x.p.muertes_lactancia), N(x.p.nacidos_vivos)))}
      ${fila('<b>Lechones destetados</b>', (x) => `<b>${num(x.dest)}</b>`)}
      ${fila('Peso promedio al destete', (x) => (x.dest && x.kgDest ? `${(x.kgDest / x.dest).toFixed(2)} kg` : '—'))}
      ${fila('Edad al destete', (x) => (x.p.edad_destete ? `${x.p.edad_destete} días` : '—'))}
      ${fila('Lechones destetados por hembra (periodo)', (x) => num(N(x.p.hembras) && x.dest / N(x.p.hembras), 2))}
      ${grupo('Alimento de sitio 1')}
      ${etapas.map((e) => fila(`${esc(e)} (kg)`, (x) => num(alim(x, e, 'kg')))).join('')}
      ${fila('Total kg de alimento', (x) => num(N(x.kg_alimento_s1)), 'fila-subtotal')}
      ${fila('Kg de alimento por lechón destetado', (x) => num(x.dest && N(x.kg_alimento_s1) / x.dest, 1))}
      ${fila('Costos "general cerdo" (antes de repartir)', (x) => $(N(x.general_cerdo)))}
      ${fila('Parte de lo general que va a sitio 1', (x) => (x.fraccion == null ? 'sin alimento' : `${(100 * x.fraccion).toFixed(0)} %`))}
      ${grupo('Costos')}
      ${rubrosDir.map((r) => fila(esc(rubroTxt(r)), (x) => $(de(x, ['directo', 'general de granja'], r)))).join('')}
      ${fila('Costos indirectos (planta)', (x) => $(de(x, ['planta'])))}
      ${fila('Gastos de operación', (x) => $(de(x, ['generales empresa'])))}
      ${fila('<b>Costo total sitio 1</b>', (x) => `<b>${$(x.costo)}</b>`, 'fila-subtotal')}
      ${fila('Menos ventas de desecho', (x) => (x.desecho ? `−${fmt.dinero(x.desecho)}` : '—'))}
      ${fila('<b>Costo neto</b>', (x) => `<b>${$(x.neto)}</b>`, 'fila-total')}
      ${fila('<b>$ por lechón destetado</b>', (x) => `<b>${x.dest ? fmt.dinero(x.neto / x.dest) : '—'}</b>`, 'fila-subtotal')}
      ${fila('$ por kg destetado', (x) => (x.kgDest ? fmt.dinero(x.neto / x.kgDest) : '—'))}
      ${fila('Alimento por lechón destetado', (x) => (x.dest ? fmt.dinero(de(x, ['directo'], 'alimento') / x.dest) : '—'))}
    </tbody></table></div>`;
}
