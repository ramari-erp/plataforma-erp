// Granjas: por granja, lo que le entró (alimento, medicamentos, vacunas, insumos) y sus casetas y tolvas.
import { api } from './api.js';
import { esc, fmt, hoy, cargando, errorEn } from './ui.js';
import { sesion } from './sesion.js';

const AREAS = { cerdos: 'Cerdos', aves: 'Aves', ganado: 'Ganado', borregos: 'Borregos', berries: 'Berries', agricultura: 'Agricultura' };
const n0 = new Intl.NumberFormat('es-MX', { maximumFractionDigits: 0 });

export function pantallaGranjas(cont, granjaElegida) {
  let vivo = true;
  cont.innerHTML = `
    <h1>Granjas</h1>
    <p class="nota">Elige una granja para ver lo que le entró (alimento, medicamentos, vacunas e insumos) y sus casetas.</p>
    <div id="resumen-granjas"></div>
    <div id="detalle-granja"></div>`;
  const zona = cont.querySelector('#resumen-granjas');
  cargando(zona);
  (async () => {
    try {
      const [todas, casetas, mias] = await Promise.all([api.granjas(), api.casetas(), api.misGranjas().catch(() => [])]);
      if (!vivo) return;
      // Quien tiene granjas asignadas solo ve las suyas.
      const asignadas = new Set(mias.map((m) => m.granja_id));
      const granjas = ['administrador', 'director'].includes(sesion.perfil?.rol) || !asignadas.size ? todas : todas.filter((g) => asignadas.has(g.id));
      const porGranja = new Map(granjas.map((g) => [g.nombre, []]));
      casetas.forEach((c) => porGranja.get(c.granja)?.push(c));
      zona.innerHTML = `<div class="accesos">${granjas.map((g) => {
        const cs = porGranja.get(g.nombre) || [];
        const areas = [...new Set(cs.map((c) => AREAS[c.area] || c.area))];
        const tolvas = cs.reduce((s, c) => s + Number(c.tolvas), 0);
        const ton = cs.reduce((s, c) => s + Number(c.capacidad_tolvas_kg), 0);
        return `<a class="tarjeta acceso ${granjaElegida === String(g.id) ? 'activo' : ''}" href="#/granjas/${g.id}">
          <b>${esc(g.nombre)}${g.activa ? '' : ' <span class="etiqueta etiqueta-gris">En construcción</span>'}</b>
          <span>${cs.length ? `${areas.join(' · ')} · ${cs.length} casetas · ${tolvas} tolvas (${fmt.t(ton)})`
            : g.superficie_ha ? `${esc(g.notas || 'Berries')} · ${n0.format(g.superficie_ha)} hectáreas` : 'Sin casetas capturadas'}</span></a>`;
      }).join('')}</div>`;
      const g = granjas.find((x) => String(x.id) === granjaElegida);
      if (g) detalleGranja(cont.querySelector('#detalle-granja'), g, porGranja.get(g.nombre) || [], () => vivo);
    } catch (e) { if (vivo) errorEn(zona, e); }
  })();
  return () => { vivo = false; };
}

// ---------- Detalle de una granja: pestañas ----------
function detalleGranja(zona, granja, casetas, sigueVivo) {
  zona.innerHTML = `<h2>${esc(granja.nombre)}</h2>
    <nav class="pestanas" aria-label="Secciones de la granja">
      <a href="#" data-pestana="entradas" class="activo">Lo que entró</a><a href="#" data-pestana="casetas">Casetas y tolvas</a>
    </nav><div id="contenido-granja"></div>`;
  const cont = zona.querySelector('#contenido-granja');
  const abrir = (p) => {
    zona.querySelectorAll('[data-pestana]').forEach((a) => a.classList.toggle('activo', a.dataset.pestana === p));
    if (p === 'casetas') detalle(cont, granja, casetas); else entradas(cont, granja, sigueVivo);
  };
  zona.querySelector('nav').addEventListener('click', (ev) => { const a = ev.target.closest('[data-pestana]'); if (a) { ev.preventDefault(); abrir(a.dataset.pestana); } });
  abrir('entradas');
  zona.scrollIntoView({ behavior: 'smooth', block: 'start' });
}

// Rubros del costo, agrupados como en el formato de costos de huevo.
const GRUPOS = [
  ['todo', 'Todo'], ['alimento', 'Alimento'], ['medicamento', 'Medicamentos'], ['vacuna', 'Vacunas'], ['insumos', 'Insumos'], ['almacen', 'Llegó a su almacén'],
];
const grupoDe = (x) => (!x.carga_costo ? 'almacen' : ['alimento', 'medicamento', 'vacuna'].includes(x.rubro) ? x.rubro : 'insumos');
const RUBROS = ['alimento', 'medicamento', 'vacuna', 'material veterinario', 'detergentes y desinfectantes', 'mantenimiento',
  'útiles y herramientas', 'uniformes', 'papelería', 'empaque', 'luz', 'agua', 'gas', 'combustible', 'personal', 'fletes', 'laboratorio', 'renta', 'otros'];
const nombreArea = (a) => (a ? AREAS[a] || a : 'General');
const n2 = new Intl.NumberFormat('es-MX', { maximumFractionDigits: 2 });

function entradas(zona, granja, sigueVivo) {
  zona.innerHTML = `
    <form class="filtros" id="filtros-entradas-granja">
      <label>Periodo<select name="periodo"><option value="7">Últimos 7 días</option><option value="30" selected>Últimos 30 días</option>
        <option value="mes">Este mes</option><option value="mes-1">Mes pasado</option><option value="otro">Otras fechas</option></select></label>
      <label class="fechas-otro oculto">Desde<input type="date" name="desde" value="${hoy(-30)}"></label>
      <label class="fechas-otro oculto">Hasta<input type="date" name="hasta" value="${hoy()}"></label>
      <label>Área<select name="area"><option value="*">Todas</option></select></label>
    </form>
    <div id="resultado-entradas-granja"></div>`;
  const f = zona.querySelector('form');
  const res = zona.querySelector('#resultado-entradas-granja');
  let filas = [];
  let grupo = 'todo';
  const rango = () => {
    const v = f.periodo.value;
    const d = new Date(`${hoy()}T12:00:00`);
    const iso = (x) => `${x.getFullYear()}-${String(x.getMonth() + 1).padStart(2, '0')}-${String(x.getDate()).padStart(2, '0')}`;
    if (v === 'mes') return [iso(new Date(d.getFullYear(), d.getMonth(), 1)), hoy()];
    if (v === 'mes-1') return [iso(new Date(d.getFullYear(), d.getMonth() - 1, 1)), iso(new Date(d.getFullYear(), d.getMonth(), 0))];
    if (v === 'otro') return [f.desde.value, f.hasta.value];
    return [hoy(-Number(v)), hoy()];
  };
  const pintar = () => {
    const area = f.area.value;
    const vis = filas.filter((x) => area === '*' || (x.area || '') === area);
    const costo = vis.filter((x) => x.carga_costo);
    const suma = (l) => l.reduce((s, x) => s + Number(x.importe || 0), 0);
    const ali = costo.filter((x) => x.rubro === 'alimento');
    const kgAli = ali.reduce((s, x) => s + Number(x.cantidad || 0), 0);
    const porGrupo = (g) => costo.filter((x) => grupoDe(x) === g);
    const sinCosto = costo.filter((x) => x.sin_costo).length;
    const areas = [...new Set(costo.map((x) => x.area || ''))].sort();
    const lista = grupo === 'todo' ? vis : vis.filter((x) => grupoDe(x) === grupo);
    res.innerHTML = `
      <div class="kpis">
        <div class="kpi"><span>Cargado al costo</span><b>${fmt.dinero(suma(costo))}</b><small>${costo.length} movimientos</small></div>
        <div class="kpi"><span>Alimento</span><b>${fmt.t(kgAli)}</b><small>${fmt.dinero(suma(ali))}${kgAli ? ` · ${fmt.precio(suma(ali) / kgAli)}` : ''}</small></div>
        <div class="kpi"><span>Medicamentos</span><b>${fmt.dinero(suma(porGrupo('medicamento')))}</b></div>
        <div class="kpi"><span>Vacunas</span><b>${fmt.dinero(suma(porGrupo('vacuna')))}</b></div>
        <div class="kpi"><span>Insumos</span><b>${fmt.dinero(suma(porGrupo('insumos')))}</b><small>limpieza, mantenimiento, empaque…</small></div>
      </div>
      ${sinCosto ? `<div class="caja caja-alerta margen-arriba"><p>${sinCosto} movimiento${sinCosto > 1 ? 's' : ''} de almacén sin costo todavía (artículos sin precio): toman el precio de su próxima entrada.</p></div>` : ''}
      ${costo.length ? `<h3>Costo por rubro y área</h3>
      <div class="tabla-scroll"><table><thead><tr><th>Rubro</th>${areas.map((a) => `<th class="num">${esc(nombreArea(a))}</th>`).join('')}<th class="num">Total</th></tr></thead>
        <tbody>${RUBROS.filter((r) => costo.some((x) => x.rubro === r)).map((r) => `<tr><td>${esc(r[0].toUpperCase() + r.slice(1))}</td>
          ${areas.map((a) => { const v = suma(costo.filter((x) => x.rubro === r && (x.area || '') === a)); return `<td class="num">${v ? fmt.dinero(v) : '—'}</td>`; }).join('')}
          <td class="num"><b>${fmt.dinero(suma(costo.filter((x) => x.rubro === r)))}</b></td></tr>`).join('')}
        <tr class="fila-grupo"><td>Total</td>${areas.map((a) => `<td class="num">${fmt.dinero(suma(costo.filter((x) => (x.area || '') === a)))}</td>`).join('')}<td class="num">${fmt.dinero(suma(costo))}</td></tr></tbody></table></div>
      ${areas.includes('') && areas.length > 1 ? '<p class="nota">"General" es lo que se pidió para toda la granja; al calcular costos se reparte entre sus áreas.</p>' : ''}` : ''}
      <h3>Detalle</h3>
      <div class="chips-filtro">${GRUPOS.map(([g, n]) => `<button type="button" class="chip ${g === grupo ? 'chip-activo' : ''}" data-grupo="${g}">${n}</button>`).join('')}</div>
      ${lista.length ? `<div class="tabla-scroll"><table><thead><tr><th>Fecha</th><th>Qué entró</th><th class="num">Cantidad</th><th class="num">Importe</th><th>De dónde</th></tr></thead>
        <tbody>${lista.map((x) => `<tr class="${x.carga_costo ? '' : 'fila-tenue'}"><td>${fmt.fecha(x.fecha)}</td>
          <td>${esc(x.concepto)}<small>${esc(x.rubro)} · ${esc(nombreArea(x.area))}</small></td>
          <td class="num">${n2.format(Number(x.cantidad) || 0)} ${esc(x.unidad || '')}</td>
          <td class="num">${x.sin_costo ? '<span class="estado estado-parcial">Sin costo</span>' : fmt.dinero(x.importe)}</td>
          <td>${esc(x.detalle || '')}${x.carga_costo ? '' : '<small>Se carga al costo cuando se usa</small>'}</td></tr>`).join('')}</tbody></table></div>`
        : '<p class="vacio">Nada en este periodo.</p>'}`;
  };
  const cargar = async () => {
    const [desde, hasta] = rango();
    cargando(res);
    try {
      filas = await api.entradasGranja(granja.id, desde, hasta);
      if (!sigueVivo()) return;
      const areas = [...new Set(filas.map((x) => x.area || ''))];
      const actual = f.area.value;
      f.area.innerHTML = `<option value="*">Todas</option>${areas.sort().map((a) => `<option value="${a}">${esc(nombreArea(a))}</option>`).join('')}`;
      f.area.value = areas.includes(actual) ? actual : '*';
      pintar();
    } catch (e) { if (sigueVivo()) errorEn(res, e); }
  };
  f.addEventListener('change', (ev) => {
    if (ev.target.name === 'periodo') f.querySelectorAll('.fechas-otro').forEach((x) => x.classList.toggle('oculto', f.periodo.value !== 'otro'));
    if (ev.target.name === 'area') pintar(); else cargar();
  });
  res.addEventListener('click', (ev) => { const b = ev.target.closest('[data-grupo]'); if (b) { grupo = b.dataset.grupo; pintar(); } });
  cargar();
}

function detalle(zona, granja, casetas) {
  if (!casetas.length) { zona.innerHTML = '<p class="vacio">Sin casetas capturadas todavía.</p>'; return; }
  const grupos = [];
  for (const c of casetas) {
    const clave = `${c.area}|${c.seccion || ''}`;
    let gr = grupos.find((x) => x.clave === clave);
    if (!gr) grupos.push(gr = { clave, area: c.area, seccion: c.seccion, filas: [] });
    gr.filas.push(c);
  }
  zona.innerHTML = `<p class="nota">Capacidad de cada caseta y sus tolvas, del archivo de capacidades; para corregirlos, avisa al administrador.</p>
    <div class="tabla-scroll"><table>
      <thead><tr><th>Caseta</th><th>Uso</th><th class="num">Capacidad</th><th class="num">Tolvas</th><th class="num">Capacidad tolvas</th><th>Notas</th></tr></thead>
      <tbody>${grupos.map((gr) => `
        <tr class="fila-grupo"><td colspan="6">${esc(AREAS[gr.area] || gr.area)}${gr.seccion ? ` · ${esc(gr.seccion)}` : ''}</td></tr>
        ${gr.filas.map((c) => `<tr>
          <td>${esc(c.nombre)}</td><td>${esc(c.uso || '—')}</td>
          <td class="num">${c.capacidad == null ? '—' : `${n0.format(c.capacidad)} ${esc(c.unidad_capacidad)}`}</td>
          <td class="num">${c.tolvas || '—'}</td>
          <td class="num">${Number(c.capacidad_tolvas_kg) ? fmt.t(c.capacidad_tolvas_kg) : '—'}</td>
          <td class="notas-celda">${esc(c.notas || '')}</td></tr>`).join('')}`).join('')}
      </tbody>
    </table></div>`;
}
