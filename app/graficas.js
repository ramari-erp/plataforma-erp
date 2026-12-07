// Gráficas sencillas en SVG (sin librerías): líneas por día y barras agrupadas por semana, con leyenda y cuadro al pasar
// el dedo o el mouse. Los colores siguen a la entidad (granja), nunca a su posición.
import { esc } from './ui.js';

// Paleta categórica validada (claro / oscuro en estilos.css: --serie-1…--serie-4).
export const colorSerie = (i) => `var(--serie-${(i % 4) + 1})`;

// El dibujo usa el ancho real del contenedor para que los textos queden a su tamaño (12 px) en celular y escritorio.
const anchoDe = (cont) => Math.max(280, Math.round(cont.clientWidth || 640));
const ALTO = 220, M = { arriba: 12, derecha: 12, abajo: 26, izquierda: 48 };

function escala(valores, { min0 = true } = {}) {
  const v = valores.filter((x) => x != null && Number.isFinite(x));
  let lo = min0 ? Math.min(0, ...v) : Math.min(...v), hi = Math.max(...v, min0 ? 1 : -Infinity);
  if (!v.length) { lo = 0; hi = 1; }
  if (hi === lo) { hi = lo + 1; }
  const paso0 = (hi - lo) / 4, mag = 10 ** Math.floor(Math.log10(paso0));
  const paso = [1, 2, 2.5, 5, 10].map((k) => k * mag).find((p) => p >= paso0);
  lo = Math.floor(lo / paso) * paso; hi = Math.ceil(hi / paso) * paso;
  const marcas = []; for (let x = lo; x <= hi + paso / 2; x += paso) marcas.push(+x.toFixed(6));
  return { lo, hi, marcas };
}

function leyenda(series) {
  if (series.length < 2) return '';
  return `<div class="grafica-leyenda">${series.map((s) => `<span><i class="${s.punteada ? 'punteada' : ''}" style="${s.punteada ? `border-color:${s.color}` : `background:${s.color}`}"></i>${esc(s.nombre)}</span>`).join('')}</div>`;
}

// Cuadro con los valores de una posición x.
function conCuadro(cont, n, x0, ancho, contenido) {
  const svg = cont.querySelector('svg'), cuadro = cont.querySelector('.grafica-cuadro'), guia = cont.querySelector('.guia');
  const mover = (ev) => {
    const r = svg.getBoundingClientRect();
    const px = ((ev.touches?.[0]?.clientX ?? ev.clientX) - r.left) * (svg.viewBox.baseVal.width / r.width);
    const i = Math.max(0, Math.min(n - 1, Math.round((px - x0) / ancho - (guia ? 0 : 0.5))));
    cuadro.innerHTML = contenido(i);
    cuadro.hidden = false;
    const xPx = ((x0 + (guia ? i : i + 0.5) * ancho) / svg.viewBox.baseVal.width) * r.width;
    cuadro.style.left = `${Math.min(Math.max(xPx - cuadro.offsetWidth / 2, 0), r.width - cuadro.offsetWidth)}px`;
    if (guia) { guia.setAttribute('x1', x0 + i * ancho); guia.setAttribute('x2', x0 + i * ancho); guia.style.display = ''; }
  };
  const salir = () => { cuadro.hidden = true; if (guia) guia.style.display = 'none'; };
  svg.addEventListener('pointermove', mover); svg.addEventListener('pointerdown', mover); svg.addEventListener('pointerleave', salir);
}

const ejeY = (W, y, marcas, formato) => marcas.map((m) => `<line class="rejilla-graf" x1="${M.izquierda}" x2="${W - M.derecha}" y1="${y(m)}" y2="${y(m)}"/>
  <text class="eje" x="${M.izquierda - 6}" y="${y(m) + 4}" text-anchor="end">${esc(formato(m))}</text>`).join('');

// Líneas: etiquetas = días; series [{nombre, color, valores: [n|null]}]; formato del eje y del cuadro.
export function graficaLineas(cont, { etiquetas, series, formato = String, formatoEje = formato, min0 = true, titulo = '' }) {
  const W = anchoDe(cont), n = etiquetas.length;
  if (!n || !series.some((s) => s.valores.some((v) => v != null))) { cont.innerHTML = '<p class="vacio">Sin datos en este periodo.</p>'; return; }
  const { lo, hi, marcas } = escala(series.flatMap((s) => s.valores), { min0 });
  const ancho = (W - M.izquierda - M.derecha) / Math.max(n - 1, 1);
  const x = (i) => M.izquierda + i * ancho, y = (v) => M.arriba + (ALTO - M.arriba - M.abajo) * (1 - (v - lo) / (hi - lo));
  const cadaCuanto = Math.ceil(n / Math.max(2, Math.floor(W / 90)));
  const trazo = (s) => {
    let d = '', abierto = false;
    s.valores.forEach((v, i) => { if (v == null) { abierto = false; return; } d += `${abierto ? 'L' : 'M'}${x(i).toFixed(1)},${y(v).toFixed(1)}`; abierto = true; });
    return d;
  };
  cont.innerHTML = `${leyenda(series)}<div class="grafica-zona">
    <svg viewBox="0 0 ${W} ${ALTO}" role="img" aria-label="${esc(titulo)}">
      ${ejeY(W, y, marcas, formatoEje)}
      ${etiquetas.map((e, i) => (i % cadaCuanto === 0 || i === n - 1 ? `<text class="eje" x="${x(i)}" y="${ALTO - 8}" text-anchor="${i === n - 1 && n > 1 ? 'end' : i === 0 ? 'start' : 'middle'}">${esc(e)}</text>` : '')).join('')}
      <line class="guia" y1="${M.arriba}" y2="${ALTO - M.abajo}" style="display:none"/>
      ${series.map((s) => `<path d="${trazo(s)}" fill="none" stroke="${s.color}" stroke-width="2" stroke-linejoin="round" stroke-linecap="round"${s.punteada ? ' stroke-dasharray="5 4"' : ''}/>
        ${s.punteada ? '' : s.valores.map((v, i) => (v != null && (i === n - 1 || s.valores[i - 1] == null) ? `<circle cx="${x(i)}" cy="${y(v)}" r="3.5" fill="${s.color}" class="punto"/>` : '')).join('')}`).join('')}
    </svg><div class="grafica-cuadro" hidden></div></div>`;
  conCuadro(cont, n, M.izquierda, ancho, (i) => `<b>${esc(etiquetas[i])}</b>${series.map((s) => `<span><i style="background:${s.color}"></i>${esc(s.nombre)}: ${s.valores[i] == null ? '—' : esc(formato(s.valores[i]))}</span>`).join('')}`);
}

// Barras agrupadas: etiquetas = grupos (semanas); series [{nombre, color, valores}].
export function graficaBarras(cont, { etiquetas, series, formato = String, formatoEje = formato, titulo = '' }) {
  const W = anchoDe(cont), n = etiquetas.length;
  if (!n || !series.some((s) => s.valores.some((v) => v))) { cont.innerHTML = '<p class="vacio">Sin datos en este periodo.</p>'; return; }
  const { lo, hi, marcas } = escala(series.flatMap((s) => s.valores));
  const ancho = (W - M.izquierda - M.derecha) / n, k = series.length;
  const anchoBarra = Math.min(28, (ancho * 0.7 - (k - 1) * 2) / k);
  const y = (v) => M.arriba + (ALTO - M.arriba - M.abajo) * (1 - (v - lo) / (hi - lo));
  const barra = (x0, v, color) => {
    if (!v) return '';
    const top = y(v), base = y(0), r = Math.min(4, (base - top) / 2, anchoBarra / 2);
    return `<path fill="${color}" d="M${x0},${base}V${top + r}Q${x0},${top} ${x0 + r},${top}H${x0 + anchoBarra - r}Q${x0 + anchoBarra},${top} ${x0 + anchoBarra},${top + r}V${base}Z"/>`;
  };
  cont.innerHTML = `${leyenda(series)}<div class="grafica-zona">
    <svg viewBox="0 0 ${W} ${ALTO}" role="img" aria-label="${esc(titulo)}">
      ${ejeY(W, y, marcas, formatoEje)}
      ${etiquetas.map((e, i) => {
        const x0 = M.izquierda + i * ancho + (ancho - (k * anchoBarra + (k - 1) * 2)) / 2;
        return `${series.map((s, j) => barra(x0 + j * (anchoBarra + 2), s.valores[i], s.color)).join('')}
          <text class="eje" x="${M.izquierda + (i + 0.5) * ancho}" y="${ALTO - 8}" text-anchor="middle">${esc(ancho < 70 ? e.replace(/^sem /, '') : e)}</text>`;
      }).join('')}
    </svg><div class="grafica-cuadro" hidden></div></div>`;
  conCuadro(cont, n, M.izquierda, ancho, (i) => `<b>${esc(etiquetas[i])}</b>${series.map((s) => `<span><i style="background:${s.color}"></i>${esc(s.nombre)}: ${esc(formato(s.valores[i] || 0))}</span>`).join('')}`);
}

// Pastel (dona): segmentos [{nombre, valor, color}]; la leyenda lleva el % y el valor de cada parte.
export function graficaPastel(cont, { segmentos, formato = String, centro = '', titulo = '' }) {
  const total = segmentos.reduce((s, x) => s + (Number(x.valor) || 0), 0);
  if (!total) { cont.innerHTML = '<p class="vacio">Sin datos.</p>'; return; }
  const R = 80, r = 50, C = 90;
  let ang = -Math.PI / 2;
  const punto = (a, rad) => `${(C + rad * Math.cos(a)).toFixed(2)},${(C + rad * Math.sin(a)).toFixed(2)}`;
  const arcos = segmentos.filter((x) => x.valor > 0).map((x) => {
    const frac = x.valor / total, a0 = ang, a1 = ang + frac * 2 * Math.PI; ang = a1;
    if (frac >= 0.9999) return `<circle cx="${C}" cy="${C}" r="${(R + r) / 2}" fill="none" stroke="${x.color}" stroke-width="${R - r}"><title>${esc(x.nombre)}</title></circle>`;
    const grande = a1 - a0 > Math.PI ? 1 : 0;
    return `<path d="M${punto(a0, R)}A${R},${R} 0 ${grande} 1 ${punto(a1, R)}L${punto(a1, r)}A${r},${r} 0 ${grande} 0 ${punto(a0, r)}Z" fill="${x.color}" class="rebanada"><title>${esc(x.nombre)}: ${(100 * frac).toFixed(1)} %</title></path>`;
  }).join('');
  cont.innerHTML = `<div class="pastel"><svg viewBox="0 0 180 180" role="img" aria-label="${esc(titulo)}">${arcos}
      <text x="${C}" y="${C + 5}" text-anchor="middle" class="pastel-centro">${esc(centro)}</text></svg>
    <ul class="pastel-leyenda">${segmentos.map((x) => `<li><i style="background:${x.color}"></i><span>${esc(x.nombre)}</span>
      <b>${(100 * (Number(x.valor) || 0) / total).toFixed(1)} %</b><small>${esc(formato(Number(x.valor) || 0))}</small></li>`).join('')}</ul></div>`;
}
