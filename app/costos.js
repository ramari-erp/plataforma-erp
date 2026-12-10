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
      const [costos, ventas, prod] = await Promise.all([api.costosActividades(f.desde.value, f.hasta.value), api.ventasActividades(f.desde.value, f.hasta.value),
        api.produccionActividades(f.desde.value, f.hasta.value)]);
      if (!vivo) return;
      if (actual === 'resumen') resumen(z, costos, ventas); else actividad(z, actual, costos, ventas, prod);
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

function actividad(z, k, costos, ventas, prod) {
  const c = costos.filter((x) => x.actividad === k && x.tipo !== 'inversión en crianza');
  const crianza = costos.filter((x) => x.actividad === k && x.tipo === 'inversión en crianza');
  const total = sumar(c), ing = ingresosDe(ventas, k);
  const rubros = [...new Set(c.map((x) => x.rubro))].map((r) => ({ r, por: Object.fromEntries(TIPOS.map(([t]) => [t, sumar(c.filter((x) => x.rubro === r && x.tipo === t))])), total: sumar(c.filter((x) => x.rubro === r)) }))
    .sort((a, b) => b.total - a.total);
  const kgHuevo = Number(prod.find((p) => p.actividad === k && p.unidad === 'kg de huevo')?.cantidad || 0);
  const piezas = Number(prod.find((p) => p.actividad === k && p.unidad === 'piezas de huevo')?.cantidad || 0);
  const max = Math.max(...rubros.map((r) => r.total), 1);
  z.innerHTML = `
    <div class="kpis">
      <div class="kpi"><span>Ventas</span><b>${fmt.dinero(ing)}</b></div>
      <div class="kpi"><span>Costo total</span><b>${fmt.dinero(total)}</b></div>
      <div class="kpi ${ing - total < 0 ? 'kpi-alerta' : ''}"><span>Resultado</span><b>${fmt.dinero(ing - total)}</b></div>
      ${kgHuevo ? `<div class="kpi"><span>Costo por kg de huevo</span><b>${fmt.dinero(total / kgHuevo)}</b><small>${Math.round(kgHuevo).toLocaleString('es-MX')} kg producidos</small></div>
        <div class="kpi"><span>Costo por caja (360)</span><b>${fmt.dinero((total / piezas) * 360)}</b><small>${(piezas / 360).toLocaleString('es-MX', { maximumFractionDigits: 0 })} cajas</small></div>` : ''}
    </div>
    ${rubros.length ? `<div class="tabla-scroll margen-arriba"><table id="tabla-rubros"><thead><tr><th>Rubro</th>${TIPOS.map(([, n]) => `<th class="num">${n}</th>`).join('')}<th class="num">Total</th><th class="num">%</th><th class="col-barra"></th></tr></thead>
      <tbody>${rubros.map((r) => `<tr><td>${esc(r.r)}</td>${TIPOS.map(([t]) => `<td class="num">${r.por[t] ? fmt.dinero(r.por[t]) : '—'}</td>`).join('')}
        <td class="num"><b>${fmt.dinero(r.total)}</b></td><td class="num">${total ? ((100 * r.total) / total).toLocaleString('es-MX', { maximumFractionDigits: 1 }) : 0} %</td>
        <td class="col-barra"><span class="barra-rubro" style="width:${Math.max(2, (100 * r.total) / max)}%"></span></td></tr>`).join('')}</tbody>
      <tfoot><tr><td>Total</td>${TIPOS.map(([t]) => `<td class="num">${fmt.dinero(sumar(c.filter((x) => x.tipo === t)))}</td>`).join('')}<td class="num"><b>${fmt.dinero(total)}</b></td><td></td><td></td></tr></tfoot></table></div>`
      : `<p class="vacio margen-arriba">Todavía no hay costos de ${esc(nombreAct(k).toLowerCase())} en este periodo.</p>`}
    ${crianza.length ? `<div class="caja caja-info margen-arriba"><p><b>Inversión en crianza: ${fmt.dinero(sumar(crianza))}</b> en el periodo (${crianza.map((x) => `${esc(x.rubro)} ${fmt.dinero(x.importe)}`).join(', ')}).
      No es costo del mes: se acumula en el costo de la pollita y se deprecia por kg de huevo cuando la parvada pasa a postura.</p></div>` : ''}
    <p class="nota">${PENDIENTES}</p>`;
}
