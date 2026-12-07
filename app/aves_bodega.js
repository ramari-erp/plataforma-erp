// Aves → Bodega de huevo: lo que debería quedar cada día (conteo anterior + producido − vendido) contra lo que se contó.
import { api } from './api.js';
import { hoy, cargando, errorEn } from './ui.js';
import { graficaLineas, colorSerie } from './graficas.js';
import { n0, n1, CALIDADES, PIEZAS_CAJA, diaCorto, opcionesGranjas } from './aves.js';

const cajas = (pz) => (pz == null ? '—' : n1.format(pz / PIEZAS_CAJA));

// Por calidad: recorre los días; el conteo de un día es la base del siguiente; sin conteo, sigue con lo calculado.
export function calcularBodega(filas, calidad) {
  const fechas = [...new Set(filas.map((x) => x.fecha))].sort();
  let base = null;
  return fechas.map((f) => {
    const l = filas.filter((x) => x.fecha === f && x.calidad === calidad);
    const prod = l.reduce((s, x) => s + Number(x.producido), 0), vend = l.reduce((s, x) => s + Number(x.vendido), 0);
    const conteo = l.find((x) => x.conteo != null)?.conteo;
    const esperado = base == null ? null : base + prod - vend;
    const fila = { fecha: f, producido: prod, vendido: vend, esperado, conteo: conteo == null ? null : Number(conteo) };
    fila.diferencia = fila.conteo != null && esperado != null ? fila.conteo - esperado : null;
    base = fila.conteo != null ? fila.conteo : esperado;
    return fila;
  });
}

export function pestanaBodega(zona, ctx, sigue) {
  const granjas = ctx.granjas.filter((g) => !g.crianza);
  if (!granjas.length) { zona.innerHTML = '<p class="vacio">Sin granjas de postura.</p>'; return; }
  zona.innerHTML = `
    <form class="filtros" id="filtros-bodega">
      <label>Granja<select name="granja">${opcionesGranjas(granjas, granjas[0].id)}</select></label>
      <label>Desde<input type="date" name="desde" value="${hoy(-14)}" max="${hoy()}"></label>
      <label>Hasta<input type="date" name="hasta" value="${hoy()}" max="${hoy()}"></label>
    </form>
    <p class="nota">Lo que debería quedar = lo que se contó el día anterior + lo que se produjo − lo que se vendió (ventas de huevo con esa granja).
      La diferencia es lo contado menos lo que debería quedar: si falta huevo sale en rojo.</p>
    <div id="resultado-bodega"></div>`;
  const f = zona.querySelector('form'), res = zona.querySelector('#resultado-bodega');
  let filas = [], calidad = 'todas';
  const pintar = () => {
    const series = Object.fromEntries(CALIDADES.map(([k]) => [k, calcularBodega(filas, k).filter((x) => x.fecha >= f.desde.value)]));
    const fechas = series.huevo_linea.map((x) => x.fecha);
    const todas = fechas.map((d, i) => {
      const xs = CALIDADES.map(([k]) => series[k][i]);
      const s = (k) => xs.reduce((t, x) => t + (x[k] ?? 0), 0);
      const completo = (k) => xs.every((x) => x[k] != null);
      return { fecha: d, producido: s('producido'), vendido: s('vendido'), esperado: completo('esperado') ? s('esperado') : null,
        conteo: completo('conteo') ? s('conteo') : null, diferencia: completo('diferencia') ? s('diferencia') : null };
    });
    const sel = calidad === 'todas' ? todas : series[calidad];
    const sinCalidad = filas.filter((x) => x.calidad == null).reduce((t, x) => t + Number(x.vendido), 0);
    const ultimo = (k) => [...series[k]].reverse().find((x) => x.conteo != null || x.esperado != null);
    const tot = (l, k) => l.reduce((t, x) => t + (x[k] ?? 0), 0);
    res.innerHTML = `
      ${sinCalidad ? `<div class="caja caja-alerta"><p>${cajas(sinCalidad)} cajas vendidas de esta granja tienen una calidad que no se relaciona con la bodega.</p></div>` : ''}
      <div class="kpis">
        <div class="kpi"><span>Producido</span><b>${cajas(tot(sel, 'producido'))} cajas</b><small>del ${diaCorto(f.desde.value)} al ${diaCorto(f.hasta.value)}</small></div>
        <div class="kpi"><span>Vendido</span><b>${cajas(tot(sel, 'vendido'))} cajas</b><small>ventas de huevo de esta granja</small></div>
        <div class="kpi ${tot(sel, 'diferencia') < -PIEZAS_CAJA ? 'kpi-alerta' : ''}"><span>Diferencias contra el conteo</span><b>${tot(sel, 'diferencia') > 0 ? '+' : ''}${cajas(tot(sel, 'diferencia'))} cajas</b><small>suma de los días con conteo</small></div>
      </div>
      <h3>En bodega</h3>
      <div class="tabla-scroll"><table><thead><tr><th>Calidad</th><th class="num">Cajas</th><th>Según</th></tr></thead><tbody>
        ${CALIDADES.map(([k, n]) => { const u = ultimo(k); return `<tr><td>${n}</td><td class="num">${u ? cajas(u.conteo ?? u.esperado) : '—'}</td>
          <td>${u ? `${u.conteo != null ? 'conteo' : 'cálculo'} del ${diaCorto(u.fecha)}` : 'sin conteo todavía'}</td></tr>`; }).join('')}</tbody></table></div>
      <div class="chips-filtro margen-arriba">${[['todas', 'Todas'], ...CALIDADES].map(([k, n]) => `<button type="button" class="chip ${k === calidad ? 'chip-activo' : ''}" data-calidad="${k}">${n}</button>`).join('')}</div>
      <div id="g-bodega"></div>
      <div class="tabla-scroll margen-arriba"><table id="tabla-bodega"><thead><tr><th>Día</th><th class="num">Produjo</th><th class="num">Vendió</th>
        <th class="num">Debería quedar</th><th class="num">Contaron</th><th class="num">Diferencia</th></tr></thead>
        <tbody>${sel.map((x) => `<tr><td>${diaCorto(x.fecha)}</td><td class="num">${cajas(x.producido)}</td><td class="num">${cajas(x.vendido)}</td>
          <td class="num">${cajas(x.esperado)}</td><td class="num">${cajas(x.conteo)}</td>
          <td class="num ${x.diferencia < 0 ? 'dif-menos' : x.diferencia > 0 ? 'dif-mas' : ''}">${x.diferencia == null ? '—' : `${x.diferencia > 0 ? '+' : ''}${cajas(x.diferencia)}`}</td></tr>`).join('')}</tbody></table></div>
      <p class="nota">Cifras en cajas de 360 piezas. Para que cuadre, cada venta de huevo debe llevar su granja y su calidad.</p>`;
    graficaLineas(res.querySelector('#g-bodega'), { etiquetas: sel.map((x) => diaCorto(x.fecha)),
      series: [{ nombre: 'Contaron', color: colorSerie(0), valores: sel.map((x) => (x.conteo == null ? null : x.conteo / PIEZAS_CAJA)) },
        { nombre: 'Debería quedar', color: 'var(--texto-suave)', punteada: true, valores: sel.map((x) => (x.esperado == null ? null : x.esperado / PIEZAS_CAJA)) }],
      formato: (v) => `${n1.format(v)} cajas`, formatoEje: (v) => n0.format(v), titulo: 'Huevo en bodega' });
    res.querySelectorAll('[data-calidad]').forEach((b) => { b.onclick = () => { calidad = b.dataset.calidad; pintar(); }; });
  };
  const cargar = async () => {
    cargando(res);
    try {
      filas = await api.bodegaHuevo(Number(f.granja.value), f.desde.value, f.hasta.value);
      if (!sigue()) return;
      if (!filas.length) { res.innerHTML = '<p class="vacio">Sin producción ni conteos en estas fechas.</p>'; return; }
      pintar();
    } catch (e) { if (sigue()) errorEn(res, e); }
  };
  f.addEventListener('change', cargar);
  cargar();
}
