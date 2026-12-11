// Buscador con lista desplegable para catálogos grandes (productos, artículos): filtra mientras se escribe, por todas las
// palabras y por código, y obliga a elegir de la lista o a agregar algo nuevo a propósito (así no se crean duplicados).
//   autocompletar(contenedor, { selector, fuente, alElegir, alNuevo })
//   fuente(input) → [{ clave, nombre, codigo, detalle }]   alElegir(input, item)   alNuevo(input, texto) (opcional)
import { esc } from './ui.js';
import { normalizar } from './materias.js';

const MAX = 15;

export function buscarEn(lista, texto) {
  const palabras = normalizar(texto || '').split(/\s+/).filter(Boolean);
  if (!palabras.length) return lista.slice(0, MAX);
  const puntos = [];
  for (const it of lista) {
    const h = it._norm || (it._norm = normalizar(`${it.codigo || ''} ${it.nombre} ${(it.otros || []).join(' ')}`));   // también sus otros nombres
    const n = palabras.filter((p) => h.includes(p)).length;
    if (n < palabras.length && !palabras.some((p) => p.length >= 3 && h.includes(p))) continue;   // "DE", "A"… solos no cuentan
    if (!n) continue;
    const nom = normalizar(it.nombre);
    puntos.push([n * 10 + (nom.startsWith(palabras[0]) ? 5 : 0) + (nom === palabras.join(' ') ? 20 : 0) - nom.length / 100, it, n]);
  }
  puntos.sort((a, b) => b[0] - a[0]);
  const todas = puntos.filter((p) => p[2] === palabras.length);
  return (todas.length ? todas : puntos).slice(0, MAX).map((p) => p[1]);   // si ninguno trae todas las palabras, los más parecidos
}

export function exacto(lista, texto) {
  const t = normalizar(texto || '');
  return t ? lista.find((it) => normalizar(it.nombre) === t || (it.codigo && normalizar(it.codigo) === t)
    || (it.otros || []).some((o) => normalizar(o) === t)) || null : null;
}

export function autocompletar(contenedor, { selector, fuente, alElegir, alNuevo = null }) {
  const caja = document.createElement('ul');
  caja.className = 'sugerencias oculto';
  caja.setAttribute('role', 'listbox');
  document.body.appendChild(caja);
  let activo = null, items = [], marcado = -1;

  const cerrar = () => { caja.classList.add('oculto'); activo = null; marcado = -1; };
  const colocar = () => {
    if (!activo) return;
    const r = activo.getBoundingClientRect();
    const ancho = Math.min(Math.max(r.width, 300), window.innerWidth - 16);
    caja.style.width = `${ancho}px`;
    caja.style.left = `${Math.max(8, Math.min(r.left, window.innerWidth - ancho - 8)) + window.scrollX}px`;
    caja.style.top = `${r.bottom + window.scrollY + 2}px`;
  };
  const pintar = () => {
    const texto = activo.value.trim();
    items = buscarEn(fuente(activo), texto);
    const hayExacto = exacto(items, texto);
    const nuevo = alNuevo && texto && !hayExacto;
    caja.innerHTML = items.map((it, i) => `<li role="option" data-i="${i}" class="${i === marcado ? 'marcado' : ''}">${esc(it.nombre)}
        <small>${esc([it.codigo, it.detalle].filter(Boolean).join(' · '))}</small></li>`).join('')
      + (!items.length ? `<li class="sin-resultados">No hay nada parecido en el catálogo</li>` : '')
      + (nuevo ? `<li data-nuevo class="${marcado === items.length ? 'marcado' : ''}">+ Agregar «${esc(texto)}» como nuevo</li>` : '');
    caja.classList.remove('oculto');
    colocar();
  };
  const elegir = (i) => {
    const input = activo;
    if (i < items.length) { alElegir(input, items[i]); input.classList.remove('sin-elegir'); }
    else if (alNuevo) { alNuevo(input, input.value.trim()); input.classList.remove('sin-elegir'); }
    cerrar();
  };

  contenedor.addEventListener('focusin', (ev) => { if (ev.target.matches(selector)) { activo = ev.target; marcado = -1; pintar(); } });
  contenedor.addEventListener('input', (ev) => {
    if (!ev.target.matches(selector)) return;
    activo = ev.target; marcado = -1;
    delete activo.dataset.clave; activo.classList.toggle('sin-elegir', !!activo.value.trim());
    pintar();
  });
  contenedor.addEventListener('keydown', (ev) => {
    if (!ev.target.matches(selector) || caja.classList.contains('oculto')) return;
    const total = caja.querySelectorAll('li[data-i],li[data-nuevo]').length;
    if (ev.key === 'ArrowDown') { marcado = Math.min(total - 1, marcado + 1); pintar(); ev.preventDefault(); }
    else if (ev.key === 'ArrowUp') { marcado = Math.max(0, marcado - 1); pintar(); ev.preventDefault(); }
    else if (ev.key === 'Enter' && marcado >= 0) { elegir(marcado); ev.preventDefault(); }
    else if (ev.key === 'Escape') cerrar();
  });
  contenedor.addEventListener('focusout', (ev) => { if (ev.target.matches(selector)) setTimeout(() => { if (document.activeElement !== activo) cerrar(); }, 150); });
  caja.addEventListener('mousedown', (ev) => {
    const li = ev.target.closest('li[data-i],li[data-nuevo]');
    if (!li) return;
    ev.preventDefault();
    elegir(li.hasAttribute('data-nuevo') ? items.length : Number(li.dataset.i));
  });
  window.addEventListener('scroll', colocar, { passive: true });
  window.addEventListener('resize', colocar);
  // Se quita solo cuando el formulario deja de existir.
  const vigia = new MutationObserver(() => { if (!document.body.contains(contenedor)) { caja.remove(); vigia.disconnect(); } });
  vigia.observe(document.body, { childList: true, subtree: true });
  return { cerrar };
}
