// Aves: resumen con gráficas, registro diario por caseta, consumos y gastos de la granja, parvadas y aves.
import { api } from './api.js';
import { esc, fmt, hoy, cargando, errorEn } from './ui.js';
import { sesion } from './sesion.js';
import { graficaLineas, graficaBarras, graficaPastel, colorSerie } from './graficas.js';
import { pestanaRegistro } from './aves_registro.js';
import { pestanaConsumos } from './aves_consumos.js';
import { pestanaParvadas } from './aves_parvadas.js';
import { pestanaBodega } from './aves_bodega.js';

export const n0 = new Intl.NumberFormat('es-MX', { maximumFractionDigits: 0 });
export const n1 = new Intl.NumberFormat('es-MX', { minimumFractionDigits: 1, maximumFractionDigits: 1 });
export const n2 = new Intl.NumberFormat('es-MX', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
export const PIEZAS_CAJA = 360;
// Cómo se empaca cada calidad (como lo anotan los caseteros): caja y cono. Jumbo: cono de 20 y caja de 240 (12 conos).
export const empaque = (k) => (k === 'huevo_jumbo' ? { caja: 240, cono: 20 } : { caja: 360, cono: 30 });
export const partirPiezas = (k, pz) => { const e = empaque(k); return { cajas: Math.floor(pz / e.caja), conos: Math.floor((pz % e.caja) / e.cono), resto: (pz % e.caja) % e.cono }; };
export const CALIDADES = [['huevo_linea', 'Línea'], ['huevo_sucio', 'Sucio'], ['huevo_semisucio', 'Semisucio'], ['huevo_jumbo', 'Jumbo'],
  ['huevo_roto', 'Roto'], ['huevo_blando', 'Blando']];
const MESES = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];
export const diaCorto = (iso) => `${Number(iso.slice(8, 10))} ${MESES[Number(iso.slice(5, 7)) - 1]}`;
export const masDias = (iso, n) => { const d = new Date(`${iso}T12:00:00`); d.setDate(d.getDate() + n); return d.toISOString().slice(0, 10); };
export const lunes = (iso) => { const d = new Date(`${iso}T12:00:00`); d.setDate(d.getDate() - ((d.getDay() + 6) % 7)); return d.toISOString().slice(0, 10); };
export const dias = (desde, hasta) => { const out = []; for (let d = desde; d <= hasta; d = masDias(d, 1)) out.push(d); return out; };

// Granjas con casetas de aves (las asignadas al usuario, si tiene), con sus casetas. El color de cada granja es fijo.
export async function contextoAves() {
  const [casetas, mias] = await Promise.all([api.casetas(), api.misGranjas().catch(() => [])]);
  const asignadas = new Set(mias.map((m) => m.granja_id));
  const todas = ['administrador', 'director'].includes(sesion.perfil?.rol) || !asignadas.size;
  const mapa = new Map();
  casetas.filter((c) => c.area === 'aves' && c.granja_activa !== false).forEach((c) => {
    if (!mapa.has(c.granja_id)) mapa.set(c.granja_id, { id: c.granja_id, nombre: c.granja, casetas: [] });
    mapa.get(c.granja_id).casetas.push(c);
  });
  const granjas = [...mapa.values()].sort((a, b) => a.nombre.localeCompare(b.nombre, 'es'));
  // Color fijo por granja de postura (en orden alfabético); la crianza va en gris porque no entra a las gráficas de huevo.
  granjas.forEach((g) => { g.crianza = g.casetas.every((c) => c.uso === 'crianza'); });
  granjas.filter((g) => !g.crianza).forEach((g, i) => { g.color = colorSerie(i); });
  granjas.filter((g) => g.crianza).forEach((g) => { g.color = 'var(--texto-suave)'; });
  return { granjas: granjas.filter((g) => todas || asignadas.has(g.id)), todas: granjas, puedeCapturar: sesion.puedeCapturar('aves') };
}

export const opcionesGranjas = (granjas, elegida) => granjas.map((g) => `<option value="${g.id}" ${String(g.id) === String(elegida) ? 'selected' : ''}>${esc(g.nombre)}${g.crianza ? ' (crianza)' : ''}</option>`).join('');

const PESTANAS = [['resumen', 'Resumen'], ['registro', 'Registro diario'], ['bodega', 'Bodega de huevo'], ['consumos', 'Consumos y gastos'], ['parvadas', 'Parvadas y aves']];

export function pantallaAves(cont, seccion) {
  let vivo = true;
  const actual = PESTANAS.some(([p]) => p === seccion) ? seccion : 'resumen';
  cont.innerHTML = `<h1>Aves</h1>
    <nav class="pestanas" aria-label="Secciones de aves">${PESTANAS.map(([p, n]) => `<a href="#/aves/${p}" class="${p === actual ? 'activo' : ''}">${n}</a>`).join('')}</nav>
    <div id="contenido-aves"></div>`;
  const zona = cont.querySelector('#contenido-aves');
  cargando(zona);
  (async () => {
    try {
      const ctx = await contextoAves();
      if (!vivo) return;
      if (!ctx.granjas.length) { zona.innerHTML = '<p class="vacio">No tienes granjas de aves asignadas.</p>'; return; }
      const sigue = () => vivo;
      if (actual === 'registro') pestanaRegistro(zona, ctx, sigue);
      else if (actual === 'consumos') pestanaConsumos(zona, ctx, sigue);
      else if (actual === 'parvadas') pestanaParvadas(zona, ctx, sigue);
      else if (actual === 'bodega') pestanaBodega(zona, ctx, sigue);
      else resumen(zona, ctx, sigue);
    } catch (e) { if (vivo) errorEn(zona, e); }
  })();
  return () => { vivo = false; };
}

// ---------- Resumen ----------
function resumen(zona, ctx, sigue) {
  zona.innerHTML = `<form class="filtros" id="filtros-aves"><label>Periodo<select name="dias">
      <option value="30" selected>Último mes</option><option value="60">Últimos 2 meses</option><option value="90">Últimos 3 meses</option></select></label></form>
    <div id="resumen-aves"></div>`;
  const f = zona.querySelector('form'), res = zona.querySelector('#resumen-aves');
  const cargar = async () => {
    cargando(res);
    try {
      const hasta = hoy(), desde = hoy(-Number(f.dias.value) + 1);
      const [dia, casetasDia, alimento, inventario, semanas] = await Promise.all([
        api.avesGranjaDia(masDias(desde, -7), hasta), api.avesDiario({ desde: hoy(-15), hasta }),
        api.alimentoAves(lunes(desde), hasta), api.avesInventario(), api.semanasParvadas(hoy(-7 * 12)).catch(() => [])]);
      if (!sigue()) return;
      pintarResumen(res, ctx, { desde, hasta, dia, casetasDia, alimento, inventario });
      pastelesCalidad(res.querySelector('#pasteles-calidad'), ctx, dia.reduce((m, x) => (x.huevos > 0 && x.fecha > m ? x.fecha : m), ''), sigue);
      crianza(res, ctx, { desde, hasta, dia, inventario }, sigue);
      curvasParvadas(res, ctx, semanas);
    } catch (e) { if (sigue()) errorEn(res, e); }
  };
  f.addEventListener('change', cargar);
  cargar();
}

const prom = (l) => (l.length ? l.reduce((s, x) => s + x, 0) / l.length : null);
const suma = (l, k) => l.reduce((s, x) => s + Number(x[k] || 0), 0);

// Casetas (o granjas) cuya postura del último día bajó 5 puntos o más contra su promedio de los 7 días anteriores.
export function bajasDePostura(filas, clave) {
  const grupos = new Map();
  filas.filter((x) => x.postura_pct != null && x.huevos > 0).forEach((x) => {
    const k = clave(x); if (!grupos.has(k)) grupos.set(k, []); grupos.get(k).push(x);
  });
  const out = [];
  for (const l of grupos.values()) {
    l.sort((a, b) => a.fecha.localeCompare(b.fecha));
    const ult = l.at(-1), antes = l.slice(0, -1).filter((x) => x.fecha >= masDias(ult.fecha, -7)).map((x) => Number(x.postura_pct));
    const p = prom(antes);
    if (p != null && antes.length >= 3 && Number(ult.postura_pct) <= p - 5) out.push({ ...ult, promedio: p, baja: p - Number(ult.postura_pct) });
  }
  return out.sort((a, b) => b.baja - a.baja);
}

function pintarResumen(res, ctx, { desde, hasta, dia, casetasDia, alimento, inventario }) {
  const granjas = ctx.granjas;
  const enPeriodo = dia.filter((x) => x.fecha >= desde);
  const ultimaFecha = enPeriodo.reduce((m, x) => (x.fecha > m ? x.fecha : m), '');
  if (!ultimaFecha) { res.innerHTML = '<p class="vacio">Sin registros en este periodo.</p>'; return; }
  const fechas = dias(desde, ultimaFecha);
  const de = (g) => dia.filter((x) => x.granja_id === g.id);
  const avesHoy = (g) => inventario.filter((x) => x.granja_id === g.id).reduce((s, x) => s + Number(x.aves || 0), 0);
  const postura = granjas.filter((g) => !g.crianza && de(g).some((x) => x.huevos > 0));

  // Tarjetas por granja
  const tarjeta = (g) => {
    const filas = de(g).filter((x) => x.huevos > 0).sort((a, b) => a.fecha.localeCompare(b.fecha));
    const ult = filas.at(-1);
    const semana = de(g).filter((x) => x.fecha > masDias(ultimaFecha, -7));
    const mort7 = suma(semana, 'mortalidad');
    const aves = avesHoy(g);
    if (!ult) return `<div class="tarjeta tarjeta-granja" style="--color:${g.color}"><h3>${esc(g.nombre)}</h3>
      <p class="cifra">${n0.format(aves)} <small>aves</small></p><p class="nota">${g.crianza ? 'Crianza: aún no pone huevo. Su alimento, vacunas y gastos se acumulan para depreciarse en la postura' : 'Sin huevo registrado'} · mortalidad 7 días: ${n0.format(mort7)}</p></div>`;
    const p7 = prom(filas.filter((x) => x.fecha < ult.fecha && x.fecha >= masDias(ult.fecha, -7)).map((x) => Number(x.postura_pct)));
    const dif = p7 == null ? null : Number(ult.postura_pct) - p7;
    return `<div class="tarjeta tarjeta-granja" style="--color:${g.color}">
      <h3>${esc(g.nombre)}</h3>
      <p class="cifra">${n1.format(ult.postura_pct)} % <small>postura · ${diaCorto(ult.fecha)}</small></p>
      ${dif == null ? '' : `<p class="${dif <= -2 ? 'dif-menos' : dif >= 2 ? 'dif-mas' : 'nota'}">${dif < 0 ? '▼' : '▲'} ${n1.format(Math.abs(dif))} puntos contra su promedio de 7 días (${n1.format(p7)} %)</p>`}
      <dl class="datos-granja">
        <div><dt>Aves vivas</dt><dd>${n0.format(aves)}</dd></div>
        <div><dt>Huevo del día</dt><dd>${n0.format(ult.huevos)} pz · ${n0.format(ult.cajas)} cajas · ${n0.format(ult.kg_huevo || 0)} kg</dd></div>
        <div><dt>Mortalidad 7 días</dt><dd>${n0.format(mort7)} (${n2.format(aves ? (100 * mort7) / (aves + mort7) : 0)} %)</dd></div>
        <div><dt>Peso del huevo</dt><dd>${ult.peso_huevo_g ? `${n1.format(ult.peso_huevo_g)} g` : '—'}</dd></div>
      </dl></div>`;
  };

  // Alertas: casetas (o granjas) que bajaron postura y datos que no parecen bien
  const bajas = [...bajasDePostura(casetasDia.filter((x) => x.caseta_id), (x) => x.caseta_id),
    ...bajasDePostura(dia.filter((x) => x.casetas === 0), (x) => x.granja_id)];
  const raros = enPeriodo.filter((x) => x.huevos > 0 && (x.postura_pct < 30 || x.postura_pct > 100));

  // Totales del periodo
  const per = enPeriodo.filter((x) => postura.some((g) => g.id === x.granja_id));
  const kgHuevo = suma(per, 'kg_huevo'), huevos = suma(per, 'huevos');
  const aliPer = alimento.filter((x) => x.fecha >= desde && x.fecha <= hasta);
  const kgAli = suma(aliPer, 'kg');
  const avesDia = suma(per, 'aves');

  // Semanas (lunes) para las barras
  const semanas = [...new Set(fechas.map(lunes))];
  const etiquetaSem = (l) => `sem ${diaCorto(l)}`;
  const porSemana = (filas, g, k) => semanas.map((l) => filas.filter((x) => x.granja_id === g.id && lunes(x.fecha) === l).reduce((s, x) => s + Number(x[k] || 0), 0));
  const conAlimento = granjas.filter((g) => alimento.some((x) => x.granja_id === g.id));

  res.innerHTML = `
    ${bajas.length || raros.length ? `<div class="caja caja-alerta" id="alertas-aves">
      ${bajas.map((b) => `<p>▼ <b>${esc(b.granja)}${b.caseta ? ` · ${esc(b.caseta)}` : ''}</b>: postura ${n1.format(b.postura_pct)} % el ${diaCorto(b.fecha)}, ${n1.format(b.baja)} puntos abajo de su promedio de 7 días (${n1.format(b.promedio)} %).</p>`).join('')}
      ${raros.map((x) => `<p>Revisa <b>${esc(x.granja)}</b> del ${diaCorto(x.fecha)}: postura ${n1.format(x.postura_pct)} % (${n0.format(x.huevos)} huevos). Puede ser un error de captura.</p>`).join('')}
    </div>` : ''}
    <div class="kpis">
      <div class="kpi"><span>Aves vivas</span><b>${n0.format(granjas.reduce((s, g) => s + avesHoy(g), 0))}</b><small>${granjas.length} granjas</small></div>
      <div class="kpi"><span>Huevo del periodo</span><b>${n0.format(kgHuevo)} kg</b><small>${n0.format(huevos / 360)} cajas · ${n0.format(huevos)} piezas</small></div>
      <div class="kpi"><span>Postura promedio</span><b>${avesDia ? n1.format((100 * huevos) / avesDia) : '—'} %</b><small>huevos ÷ aves de cada día</small></div>
      <div class="kpi"><span>Alimento de planta</span><b>${fmt.t(kgAli)}</b><small>${kgAli && avesDia ? `${n0.format((1000 * kgAli) / avesDia)} g por ave al día` : 'sin viajes registrados'}${kgAli && kgHuevo ? ` · ${n2.format(kgAli / kgHuevo)} kg por kg de huevo` : ''}</small></div>
    </div>
    <div class="tarjetas-granja">${granjas.map(tarjeta).join('')}</div>
    <div class="graficas">
      <section class="tarjeta"><h3>% de postura por día</h3><div id="g-postura"></div></section>
      <section class="tarjeta"><h3>Mortalidad por día (aves)</h3><div id="g-mortalidad"></div></section>
      <section class="tarjeta"><h3>Alimento recibido de planta por semana</h3><div id="g-alimento"></div>
        <p class="nota">Viajes de planta con destino a la granja (área aves). Cuando se midan las tolvas se verá el consumo diario.</p></section>
      <section class="tarjeta"><h3>Huevo producido por semana (kg)</h3><div id="g-huevo"></div></section>
    </div>
    <section class="tarjeta margen-arriba" id="pasteles-calidad"></section>
    ${conAlimento.length ? `<section class="tarjeta margen-arriba"><h3>Alimento contra producción</h3>
      <div class="tabla-scroll"><table><thead><tr><th>Granja</th><th class="num">Alimento</th><th class="num">g por ave al día</th><th class="num">Huevo</th><th class="num">kg alimento por kg huevo</th></tr></thead>
      <tbody>${conAlimento.map((g) => { const a = suma(aliPer.filter((x) => x.granja_id === g.id), 'kg'); const l = per.filter((x) => x.granja_id === g.id); const ad = suma(l, 'aves'), kh = suma(l, 'kg_huevo');
        return `<tr><td>${esc(g.nombre)}</td><td class="num">${fmt.t(a)}</td><td class="num">${ad ? n0.format((1000 * a) / ad) : '—'}</td><td class="num">${n0.format(kh)} kg</td><td class="num">${kh ? n2.format(a / kh) : '—'}</td></tr>`; }).join('')}</tbody></table></div></section>` : ''}`;

  const serieDia = (k) => postura.map((g) => ({ nombre: g.nombre, color: g.color,
    valores: fechas.map((f) => { const x = dia.find((y) => y.granja_id === g.id && y.fecha === f); return x && (k !== 'postura_pct' || x.huevos > 0) ? Number(x[k]) : null; }) }));
  const etiquetas = fechas.map(diaCorto);
  graficaLineas(res.querySelector('#g-postura'), { etiquetas, series: serieDia('postura_pct'), min0: false, formato: (v) => `${n1.format(v)} %`, formatoEje: (v) => `${v} %`, titulo: 'Postura por día' });
  graficaLineas(res.querySelector('#g-mortalidad'), { etiquetas, series: granjas.map((g) => ({ nombre: g.nombre, color: g.color,
    valores: fechas.map((f) => { const x = dia.find((y) => y.granja_id === g.id && y.fecha === f); return x ? Number(x.mortalidad) : null; }) })).filter((s) => s.valores.some((v) => v != null)),
    formato: (v) => n0.format(v), titulo: 'Mortalidad por día' });
  graficaBarras(res.querySelector('#g-alimento'), { etiquetas: semanas.map(etiquetaSem), series: conAlimento.map((g) => ({ nombre: g.nombre, color: g.color, valores: porSemana(alimento, g, 'kg') })),
    formato: (v) => `${n0.format(v)} kg`, formatoEje: (v) => `${n0.format(v / 1000)} t`, titulo: 'Alimento por semana' });
  graficaBarras(res.querySelector('#g-huevo'), { etiquetas: semanas.map(etiquetaSem), series: postura.map((g) => ({ nombre: g.nombre, color: g.color, valores: porSemana(per, g, 'kg_huevo') })),
    formato: (v) => `${n0.format(v)} kg`, formatoEje: (v) => `${n0.format(v / 1000)} t`, titulo: 'Huevo por semana' });
}

// Postura real de cada parvada por semana de edad contra la curva estándar de su línea.
function curvasParvadas(res, ctx, semanas) {
  // Solo parvadas en postura: la crianza (antes de la semana 16–18) no pone huevo
  const lotes = [...new Map(semanas.filter((x) => x.curva && x.postura_real != null && x.semana >= 16 && ctx.granjas.some((g) => g.id === x.granja_id)).map((x) => [x.lote_id, x])).values()];
  if (!lotes.length) return;
  const sec = document.createElement('section');
  sec.className = 'tarjeta margen-arriba';
  sec.id = 'curvas-aves';
  sec.innerHTML = `<h3>Postura contra la curva estándar de su línea</h3>
    <p class="nota">Por semana de edad de la parvada. La línea punteada es la guía de la línea genética (lo ideal); el porcentaje dice qué tanto de lo ideal se logra.</p>
    <div class="curvas-parvadas">${lotes.map((l) => `<div data-lote="${l.lote_id}"><h4></h4><p class="nota"></p><div class="grafica"></div></div>`).join('')}</div>`;
  res.append(sec);
  lotes.forEach((l) => {
    const filas = semanas.filter((x) => x.lote_id === l.lote_id && x.postura_real != null).sort((a, b) => a.semana - b.semana);
    const z = sec.querySelector(`[data-lote="${l.lote_id}"]`), g = ctx.granjas.find((x) => x.id === l.granja_id);
    const ult = filas.slice(-8), dias = ult.reduce((s, x) => s + x.dias, 0);
    const pct = dias ? ult.reduce((s, x) => s + Number(x.pct_estandar) * x.dias, 0) / dias : null;
    const pr = ult.filter((x) => x.peso_real), peso = pr.length ? pr.reduce((s, x) => s + Number(x.peso_real), 0) / pr.length : null;
    z.querySelector('h4').textContent = `${l.granja} · ${l.parvada}`;
    z.querySelector('.nota').innerHTML = `${esc(l.curva)} · semana ${filas.at(-1)?.semana ?? '—'} de edad${pct != null ? ` · <b>${n1.format(pct)} % del estándar</b> (últimas ${ult.length} semanas)` : ''}
      ${peso ? ` · peso ${n1.format(peso)} g contra ${n1.format(ult.at(-1).peso_estandar)} g` : ''}${filas.at(-1)?.semana > 100 ? ' · después de la semana 100 se compara con la 100' : ''}`;
    graficaLineas(z.querySelector('.grafica'), { etiquetas: filas.map((x) => `sem ${x.semana}`), min0: false,
      series: [{ nombre: 'Real', color: g?.color || colorSerie(0), valores: filas.map((x) => Number(x.postura_real)) },
        { nombre: `Estándar ${l.curva}`, color: 'var(--texto-suave)', punteada: true, valores: filas.map((x) => Number(x.postura_estandar)) }],
      formato: (v) => `${n1.format(v)} %`, formatoEje: (v) => `${v} %`, titulo: `Postura de ${l.parvada} contra el estándar` });
  });
}

// ---------- Calidad del huevo de la semana (pastel por granja) ----------
export const COLOR_CALIDAD = (i) => `var(--cal-${i + 1})`;
function pastelesCalidad(sec, ctx, ultima, sigue) {
  if (!sec || !ultima) { if (sec) sec.remove(); return; }
  sec.innerHTML = `<div class="encabezado-seccion"><h3>Calidad del huevo de la semana</h3>
      <label>Semana que termina el<input type="date" name="dia" value="${ultima}" max="${hoy()}"></label></div>
    <p class="nota" data-rango></p><div class="pasteles"></div>`;
  const inp = sec.querySelector('input'), zona = sec.querySelector('.pasteles');
  const pintar = async () => {
    const hasta = inp.value, desde = masDias(hasta, -6);
    sec.querySelector('[data-rango]').textContent = `Del ${diaCorto(desde)} al ${diaCorto(hasta)} (7 días). Cambia el día para ver otra semana.`;
    cargando(zona);
    try {
      const filas = await api.avesGranjaDia(desde, hasta);
      if (!sigue()) return;
      const granjas = ctx.granjas.filter((g) => !g.crianza && filas.some((x) => x.granja_id === g.id && x.huevos > 0));
      if (!granjas.length) { zona.innerHTML = '<p class="vacio">Sin huevo registrado esa semana.</p>'; return; }
      zona.innerHTML = granjas.map((g) => `<div data-granja="${g.id}"><h4>${esc(g.nombre)}</h4><div></div></div>`).join('');
      granjas.forEach((g) => {
        const l = filas.filter((x) => x.granja_id === g.id);
        const t = suma(l, 'huevos');
        graficaPastel(zona.querySelector(`[data-granja="${g.id}"] > div`), {
          segmentos: CALIDADES.map(([k, n], i) => ({ nombre: n, valor: suma(l, k), color: COLOR_CALIDAD(i) })),
          formato: (v) => `${n0.format(v)} pz · ${n1.format(v / PIEZAS_CAJA)} cajas`, centro: `${n0.format(t / PIEZAS_CAJA)} cajas`,
          titulo: `Calidad del huevo de ${g.nombre}` });
      });
    } catch (e) { if (sigue()) errorEn(zona, e); }
  };
  inp.addEventListener('change', pintar);
  pintar();
}

// ---------- Crianza: peso del ave contra la curva y alimento en tolvas ----------
async function crianza(res, ctx, { desde, hasta, dia, inventario }, sigue) {
  const granjas = ctx.granjas.filter((g) => g.crianza);
  if (!granjas.length) return;
  try {
    const parvadas = (await api.parvadas()).filter((p) => p.etapa === 'crianza' && granjas.some((g) => g.id === p.granja_id));
    if (!parvadas.length || !sigue()) return;
    for (const p of parvadas) {
      const g = granjas.find((x) => x.id === p.granja_id);
      const [curva, tolvas] = await Promise.all([p.curva ? api.curvaEstandar(p.curva) : [], api.tolvasAves(g.id, desde, hasta)]);
      if (!sigue()) return;
      const semanaDe = (f) => Math.floor((new Date(`${f}T12:00:00`) - new Date(`${p.fecha_nacimiento}T12:00:00`)) / (7 * 864e5));
      const est = (f) => curva.find((c) => c.semana === Math.max(1, semanaDe(f)));
      const filas = dia.filter((x) => x.granja_id === g.id && x.fecha >= desde).sort((a, b) => a.fecha.localeCompare(b.fecha));
      const conPeso = filas.filter((x) => x.peso_ave_g);
      const ult = conPeso.at(-1), e = ult && est(ult.fecha);
      const vivas = inventario.filter((x) => x.granja_id === g.id).reduce((s, x) => s + Number(x.aves || 0), 0);
      const mortAcum = p.aves_recibidas ? (100 * (p.aves_recibidas - vivas)) / p.aves_recibidas : null;
      const consumos = tolvas.filter((t) => t.consumo_kg > 0 && t.dias === 1).slice(-7);
      const gAve = consumos.length && vivas ? (1000 * consumos.reduce((s, t) => s + Number(t.consumo_kg), 0)) / consumos.length / vivas : null;
      const ultT = tolvas.at(-1);
      const sec = document.createElement('section');
      sec.className = 'tarjeta margen-arriba';
      sec.id = `crianza-${g.id}`;
      sec.innerHTML = `<h3>Crianza ${esc(g.nombre)} · ${esc(p.codigo)}</h3>
        <p class="nota">${esc(p.linea_genetica || 'Línea sin capturar')} · semana ${p.edad_semanas ?? '—'} de vida · llegaron ${n0.format(p.aves_recibidas || 0)} pollitas</p>
        <div class="kpis">
          <div class="kpi"><span>Aves vivas</span><b>${n0.format(vivas)}</b><small>mortalidad acumulada ${mortAcum == null ? '—' : `${n2.format(mortAcum)} %`}${e?.mortalidad_acum_pct != null ? ` (estándar ${n2.format(e.mortalidad_acum_pct)} %)` : ''}</small></div>
          <div class="kpi ${e?.peso_ave_min && ult.peso_ave_g < e.peso_ave_min ? 'kpi-alerta' : ''}"><span>Peso del ave</span><b>${ult ? `${n0.format(ult.peso_ave_g)} g` : '—'}</b>
            <small>${e?.peso_ave_g ? `estándar ${e.peso_ave_min ? `${n0.format(e.peso_ave_min)}–${n0.format(e.peso_ave_max)}` : n0.format(e.peso_ave_g)} g (semana ${semanaDe(ult.fecha)})` : ''}</small></div>
          <div class="kpi"><span>Alimento en tolvas</span><b>${ultT ? fmt.t(ultT.kg) : '—'}</b><small>${ultT ? `${ultT.pct != null ? `${n0.format(ultT.pct)} % · ` : ''}${diaCorto(ultT.fecha)}` : 'sin lecturas'}</small></div>
          <div class="kpi"><span>Consumo estimado</span><b>${gAve ? `${n0.format(gAve)} g` : '—'}</b><small>${gAve ? `por ave al día (${consumos.length} días)${e?.consumo_g ? ` · estándar ${n0.format(e.consumo_g)} g` : ''}` : 'con tolvas y viajes de planta'}</small></div>
        </div>
        <div class="graficas margen-arriba"><div><h4>Peso del ave contra el estándar</h4><div data-g="peso"></div></div>
          <div><h4>Alimento en tolvas (kg)</h4><div data-g="tolvas"></div></div></div>`;
      const ref = res.querySelector('#curvas-aves') || null;
      res.insertBefore(sec, ref);
      graficaLineas(sec.querySelector('[data-g="peso"]'), { etiquetas: conPeso.map((x) => diaCorto(x.fecha)), min0: false,
        series: [{ nombre: 'Real', color: colorSerie(0), valores: conPeso.map((x) => Number(x.peso_ave_g)) },
          { nombre: 'Estándar mínimo', color: 'var(--texto-suave)', punteada: true, valores: conPeso.map((x) => (est(x.fecha)?.peso_ave_min ?? est(x.fecha)?.peso_ave_g) ?? null) },
          { nombre: 'Estándar máximo', color: 'var(--texto-suave)', punteada: true, valores: conPeso.map((x) => (est(x.fecha)?.peso_ave_max ?? null)) }].filter((s) => s.valores.some((v) => v != null)),
        formato: (v) => `${n0.format(v)} g`, titulo: 'Peso del ave' });
      graficaLineas(sec.querySelector('[data-g="tolvas"]'), { etiquetas: tolvas.map((t) => diaCorto(t.fecha)),
        series: [{ nombre: 'Kg en tolvas', color: colorSerie(0), valores: tolvas.map((t) => Number(t.kg)) }],
        formato: (v) => `${n0.format(v)} kg`, formatoEje: (v) => `${n0.format(v / 1000)} t`, titulo: 'Alimento en tolvas' });
    }
  } catch (e) { /* la crianza es complementaria: si falla no tapa el resumen */ console.warn(e); }
}
