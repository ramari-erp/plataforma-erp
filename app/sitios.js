// Sitio de cerdos en los destinos (0050): sitio 1, sitio 2, sitio 3 o general cerdo (se reparte por kg de alimento).
import { esc } from './ui.js';

export const SITIOS = [['', 'General cerdo'], ['sitio 1', 'Sitio 1 (maternidad, gestación, reemplazos)'], ['sitio 2', 'Sitio 2 (destete)'], ['sitio 3', 'Sitio 3 (engorda)']];
export const SITIOS_CORTOS = [['', 'General'], ['sitio 1', 'Sitio 1'], ['sitio 2', 'Sitio 2'], ['sitio 3', 'Sitio 3']];

export const opcionesSitio = (valor = '', cortos = false) => (cortos ? SITIOS_CORTOS : SITIOS)
  .map(([v, t]) => `<option value="${v}" ${v === (valor || '') ? 'selected' : ''}>${esc(t)}</option>`).join('');

// Campo de sitio que solo se ve cuando el área elegida es cerdos.
export const campoSitio = (valor = '', clase = '') => `<label class="campo-sitio oculto ${clase}">Sitio de cerdos<select name="sitio">${opcionesSitio(valor)}</select></label>`;

export function mostrarSitio(form) {
  const cerdos = form.area?.value === 'cerdos';
  form.querySelectorAll('.campo-sitio').forEach((e) => e.classList.toggle('oculto', !cerdos));
  if (!cerdos && form.sitio) form.sitio.value = '';
}

export function enlazarSitio(form) {
  form.area?.addEventListener('change', () => mostrarSitio(form));
  mostrarSitio(form);
}
