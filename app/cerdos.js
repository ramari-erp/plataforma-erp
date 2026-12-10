// Cerdos — sitio 1 (Palenque, Durazno, La Red): resumen semanal de productividad que alimenta el costo por lechón destetado
// (Costos → Cerdos). Pestaña de fórmulas por sitio y calidades de desecho (solo administrador).
import { api } from './api.js';
import { esc, fmt, cargando, errorEn, hoy, aviso } from './ui.js';
import { sesion } from './sesion.js';

const CAMPOS = [
  ['hembras', 'Hembras en inventario', 'al cierre de la semana'], ['servicios', 'Servicios (montas)', ''], ['partos', 'Partos', ''],
  ['nacidos_vivos', 'Nacidos vivos', ''], ['nacidos_muertos', 'Nacidos muertos', ''], ['momias', 'Momias', ''],
  ['muertes_lactancia', 'Muertes en lactancia', 'lechones muertos en maternidad'], ['destetados', 'Lechones destetados', ''],
  ['kg_destetados', 'Kg destetados', 'peso total de lo destetado'], ['edad_destete', 'Edad al destete (días)', 'promedio'],
  ['hembras_desecho', 'Hembras de desecho', 'que salieron a venta o rastro'],
];
const n0 = (v) => (v == null || v === '' ? '—' : Number(v).toLocaleString('es-MX', { maximumFractionDigits: 1 }));
// Domingo más reciente (cierre de semana).
const domingo = () => { const d = new Date(`${hoy()}T12:00:00`); d.setDate(d.getDate() - d.getDay()); return d.toISOString().slice(0, 10); };

export function pantallaCerdos(cont, seccion) {
  let vivo = true;
  const admin = sesion.esAdmin();
  const actual = seccion === 'sitios' && admin ? 'sitios' : 'semana';
  cont.innerHTML = `<h1>Cerdos</h1>
    <nav class="pestanas" aria-label="Secciones de cerdos"><a href="#/cerdos/semana" class="${actual === 'semana' ? 'activo' : ''}">Sitio 1 semanal</a>
      ${admin ? `<a href="#/cerdos/sitios" class="${actual === 'sitios' ? 'activo' : ''}">Fórmulas y desecho</a>` : ''}</nav>
    <div id="zona-cerdos"></div>`;
  const z = cont.querySelector('#zona-cerdos');
  if (actual === 'sitios') sitios(z, () => vivo); else semana(z, () => vivo);
  return () => { vivo = false; };
}

function semana(z, vivo) {
  cargando(z);
  (async () => {
    try {
      const [areas, mias, s1] = await Promise.all([api.granjaAreas(), api.misGranjas().catch(() => []), api.granjasSitio1()]);
      if (!vivo()) return;
      const asignadas = new Set(mias.map((m) => m.granja_id));
      const todas = ['administrador', 'director'].includes(sesion.perfil?.rol) || !asignadas.size;
      const ids1 = new Set(s1.map((g) => g.granja_id));
      const granjas = [...new Map(areas.filter((a) => a.area === 'cerdos' && a.activa !== false && (todas || asignadas.has(a.granja_id)))
        .map((a) => [a.granja_id, { id: a.granja_id, nombre: a.granja, s1: ids1.has(a.granja_id) }])).values()]
        .sort((a, b) => b.s1 - a.s1 || a.nombre.localeCompare(b.nombre, 'es'));
      if (!granjas.length) { z.innerHTML = '<p class="vacio">No tienes granjas de cerdos asignadas.</p>'; return; }
      const puede = sesion.puedeCapturar('cerdos');
      z.innerHTML = `
        <form class="formulario tarjeta" id="form-semana">
          <h2>Resumen de la semana</h2>
          <p class="nota">Una captura por granja cada semana, con los números de las libretas de maternidad y gestación. Si la semana ya existe se corrige.</p>
          <div class="rejilla">
            <label>Granja<select name="granja_id">${granjas.map((g) => `<option value="${g.id}">${esc(g.nombre)}${g.s1 ? '' : ' (sin maternidad registrada)'}</option>`).join('')}</select></label>
            <label>Semana que cierra<input type="date" name="fecha" value="${domingo()}" max="${hoy()}" required></label>
          </div>
          <div class="rejilla rejilla-numeros">${CAMPOS.map(([k, n, ayuda]) => `<label>${n}<input type="number" name="${k}" min="0" step="${k === 'kg_destetados' || k === 'edad_destete' ? '0.1' : '1'}" inputmode="decimal">${ayuda ? `<small>${ayuda}</small>` : ''}</label>`).join('')}
            <label class="ancho2">Notas<input name="notas" maxlength="300"></label></div>
          <p class="nota" id="calc-semana"></p>
          ${puede ? '<button class="boton boton-primario" type="submit">Guardar semana</button>' : '<p class="nota">Solo consulta: no tienes permiso para capturar cerdos.</p>'}
        </form>
        <h3 class="margen-arriba">Últimas semanas</h3><div id="hist-semana"></div>`;
      const f = z.querySelector('#form-semana'), hist = z.querySelector('#hist-semana');
      let filas = [];
      const calc = () => {
        const v = (k) => Number(f[k].value || 0);
        const tot = v('nacidos_vivos') + v('nacidos_muertos') + v('momias'), partes = [];
        if (v('partos')) partes.push(`${(tot / v('partos')).toFixed(1)} nacidos totales y ${(v('nacidos_vivos') / v('partos')).toFixed(1)} vivos por parto`);
        if (tot) partes.push(`${((100 * v('nacidos_muertos')) / tot).toFixed(1)} % muertos, ${((100 * v('momias')) / tot).toFixed(1)} % momias`);
        if (v('destetados') && v('kg_destetados')) partes.push(`peso promedio al destete ${(v('kg_destetados') / v('destetados')).toFixed(2)} kg`);
        f.querySelector('#calc-semana').textContent = partes.join(' · ');
      };
      const llenar = () => {
        const r = filas.find((x) => String(x.granja_id) === f.granja_id.value && x.fecha === f.fecha.value);
        CAMPOS.forEach(([k]) => { f[k].value = r?.[k] ?? ''; });
        f.notas.value = r?.notas || '';
        calc();
      };
      const pintar = async () => {
        cargando(hist);
        try {
          filas = await api.cerdosSemana(f.granja_id.value);
          if (!vivo()) return;
          llenar();
          hist.innerHTML = filas.length ? `<div class="tabla-scroll"><table id="tabla-semanas"><thead><tr><th>Semana</th><th class="num">Hembras</th><th class="num">Partos</th>
            <th class="num">Vivos</th><th class="num">Vivos/parto</th><th class="num">Destetados</th><th class="num">Peso destete</th><th class="num">Muertes lact.</th><th></th></tr></thead>
            <tbody>${filas.map((r) => `<tr><td>${fmt.fecha(r.fecha)}</td><td class="num">${n0(r.hembras)}</td><td class="num">${n0(r.partos)}</td><td class="num">${n0(r.nacidos_vivos)}</td>
              <td class="num">${r.partos ? (r.nacidos_vivos / r.partos).toFixed(1) : '—'}</td><td class="num">${n0(r.destetados)}</td>
              <td class="num">${r.destetados && r.kg_destetados ? `${(r.kg_destetados / r.destetados).toFixed(2)} kg` : '—'}</td><td class="num">${n0(r.muertes_lactancia)}</td>
              <td class="acciones">${puede ? `<button type="button" class="boton boton-chico" data-editar="${r.fecha}">Editar</button> <button type="button" class="boton boton-chico" data-borrar="${r.id}">Eliminar</button>` : ''}</td></tr>`).join('')}</tbody></table></div>`
            : '<p class="vacio">Esta granja todavía no tiene semanas capturadas.</p>';
        } catch (e) { errorEn(hist, e); }
      };
      f.granja_id.addEventListener('change', pintar);
      f.fecha.addEventListener('change', llenar);
      f.addEventListener('input', calc);
      hist.addEventListener('click', async (ev) => {
        const ed = ev.target.closest('[data-editar]'), bo = ev.target.closest('[data-borrar]');
        if (ed) { f.fecha.value = ed.dataset.editar; llenar(); f.scrollIntoView({ behavior: 'smooth' }); }
        if (bo) {
          bo.disabled = true;
          try { await api.eliminarCerdosSemana(Number(bo.dataset.borrar)); aviso('Semana eliminada.'); pintar(); } catch (e) { aviso(e.message, 'error'); bo.disabled = false; }
        }
      });
      f.addEventListener('submit', async (ev) => {
        ev.preventDefault();
        const b = f.querySelector('button[type=submit]'); b.disabled = true;
        const p = Object.fromEntries(['granja_id', 'fecha', 'notas', ...CAMPOS.map(([k]) => k)].map((k) => [k, f[k].value]));
        try { await api.guardarCerdosSemana(p); aviso('Semana guardada.'); await pintar(); } catch (e) { aviso(e.message, 'error'); }
        b.disabled = false;
      });
      pintar();
    } catch (e) { errorEn(z, e); }
  })();
}

// Administrador: a qué sitio va cada fórmula de cerdos y qué calidades de venta son desecho de sitio 1.
function sitios(z, vivo) {
  cargando(z);
  (async () => {
    try {
      const [formulas, calidades] = await Promise.all([api.formulasCerdos(), api.calidadesCerdo()]);
      if (!vivo()) return;
      z.innerHTML = `
        <div class="tarjeta"><h2>Fórmulas por sitio</h2>
          <p class="nota">El alimento de sitio 1 (gestación, lactancia, reemplazos y preiniciadores) va al costo por lechón destetado; el de sitio 2-3 (iniciador en adelante) no.
            En granjas con los dos sitios, lo demás de cerdos (medicamento, almacén, generales) se reparte en proporción a los kg de alimento de cada sitio.</p>
          <div class="tabla-scroll"><table id="tabla-sitios"><thead><tr><th>Fórmula</th><th>Etapa</th><th>Sitio</th></tr></thead>
          <tbody>${formulas.map((fo) => `<tr><td>${esc(fo.nombre)}</td><td>${esc(fo.etapa || '')}</td><td><select data-formula="${fo.id}" aria-label="Sitio de ${esc(fo.nombre)}">
            ${['sitio 1', 'sitio 2-3'].map((s) => `<option ${fo.sitio_cerdos === s ? 'selected' : ''}>${s}</option>`).join('')}</select></td></tr>`).join('')}</tbody></table></div></div>
        <div class="tarjeta margen-arriba"><h2>Ventas de desecho de sitio 1</h2>
          <p class="nota">Las ventas de cerdo de estas calidades (hembras de desecho, lechonas de 2ª) se restan al costo de sitio 1, como "Ventas de hembras" en el formato de costos.</p>
          <div class="casillas" id="casillas-desecho">${calidades.map((c) => `<label class="permiso"><input type="checkbox" data-calidad="${esc(c.nombre)}" ${c.desecho_sitio1 ? 'checked' : ''}> ${esc(c.nombre)}</label>`).join('')}</div></div>`;
      z.querySelector('#tabla-sitios').addEventListener('change', async (ev) => {
        const s = ev.target.closest('[data-formula]'); if (!s) return;
        try { await api.fijarSitioFormula(Number(s.dataset.formula), s.value); aviso('Sitio actualizado.'); } catch (e) { aviso(e.message, 'error'); }
      });
      z.querySelector('#casillas-desecho').addEventListener('change', async (ev) => {
        const c = ev.target.closest('[data-calidad]'); if (!c) return;
        try { await api.fijarDesechoSitio1('cerdo', c.dataset.calidad, c.checked); aviso('Guardado.'); } catch (e) { aviso(e.message, 'error'); c.checked = !c.checked; }
      });
    } catch (e) { errorEn(z, e); }
  })();
}
