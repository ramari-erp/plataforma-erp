// Nómina (permiso 'nomina'): semana (cálculo, aplicar, Excel y sobres), empleados, préstamos, grupos y tarifas, historial.
import { api } from './api.js';
import { esc, fmt, hoy, aviso, cargando, errorEn } from './ui.js';
import { sesion } from './sesion.js';
import { AREAS } from './almacen_comun.js';
import { seccionSemana } from './nomina_semana.js';
import { textoFiscal, MODOS_FISCAL, DESTINOS } from './nomina_calculo.js';

const PESTANAS = [['semana', 'Nómina de la semana'], ['empleados', 'Empleados'], ['prestamos', 'Préstamos'], ['grupos', 'Grupos y tarifas'], ['historial', 'Historial']];
const ACTIVIDADES = AREAS.filter(([v]) => v);
const opciones = (lista, valor, vacio = '') => `${vacio ? `<option value="">${esc(vacio)}</option>` : ''}${lista.map(([v, n]) => `<option value="${esc(v)}" ${String(v) === String(valor ?? '') ? 'selected' : ''}>${esc(n)}</option>`).join('')}`;
const pesos = (v) => fmt.dinero(v).replace('.00', '');
const nombreArea = (a) => AREAS.find(([v]) => v === (a || ''))?.[1] || a || '';

// A dónde va el costo, en palabras.
export function textoDestino(destino, granja, area, etiqueta) {
  const t = destino === 'granja' ? `${granja || '¿granja?'} · ${area ? nombreArea(area) : 'general de la granja'}`
    : destino === 'actividad' ? `${nombreArea(area)} (todas sus granjas)` : destino === 'planta' ? 'Planta de alimentos' : 'General de la empresa';
  return etiqueta ? `${t} · ${etiqueta}` : t;
}

export function pantallaNomina(cont, seccion) {
  const [sec, query] = String(seccion || '').split('?');
  const actual = PESTANAS.some(([k]) => k === sec) ? sec : 'semana';
  const params = new URLSearchParams(query || '');
  cont.innerHTML = `<h1>Nómina</h1>
    <nav class="pestanas" aria-label="Secciones de nómina">${PESTANAS.map(([k, n]) => `<a href="#/nomina/${k}" class="${k === actual ? 'activo' : ''}">${n}</a>`).join('')}</nav>
    <div id="zona-nomina"></div>`;
  const z = cont.querySelector('#zona-nomina');
  let limpiar = null, vivo = true;
  cargando(z);
  (async () => {
    try {
      const [config, grupos, granjas, empresas] = await Promise.all([api.nominaConfig(), api.gruposNomina(), api.granjas(), api.empresasFactura()]);
      if (!vivo) return;
      const ctx = { config, grupos, empresas, granjas: granjas.filter((g) => g.activa !== false), puede: sesion.puedeCapturar('nomina'), admin: sesion.esAdmin() };
      if (actual === 'semana') limpiar = seccionSemana(z, ctx, params.get('inicio'));
      else if (actual === 'empleados') empleados(z, ctx);
      else if (actual === 'prestamos') prestamos(z, ctx);
      else if (actual === 'grupos') gruposYTarifas(z, ctx);
      else historial(z);
    } catch (e) { errorEn(z, e); }
  })();
  return () => { vivo = false; if (typeof limpiar === 'function') limpiar(); };
}

// Campos de "a dónde va el costo" (grupo o empleado).
const camposDestino = (x, ctx, conHeredar) => `
  <label>A dónde va el costo<select name="destino">${conHeredar ? '<option value="">Como su grupo</option>' : ''}${opciones(DESTINOS, x.destino ?? (conHeredar ? '' : 'granja'))}</select></label>
  <label class="d-dest d-granja">Granja<select name="granja_id">${opciones(ctx.granjas.map((g) => [g.id, g.nombre]), x.granja_id, 'Elige…')}</select></label>
  <label class="d-dest d-area">Área<select name="area">${opciones(AREAS, x.area || '')}</select></label>
  <label class="d-dest d-etiqueta">Distintivo <small>(opcional: mezcal, vacunadoras…)</small><input name="etiqueta" maxlength="40" value="${esc(x.etiqueta || '')}"></label>`;
function enlazarDestino(f) {
  const ver = () => {
    const d = f.destino.value;
    f.querySelectorAll('.d-granja').forEach((e) => e.classList.toggle('oculto', d !== 'granja'));
    f.querySelectorAll('.d-area').forEach((e) => e.classList.toggle('oculto', !['granja', 'actividad'].includes(d)));
    f.querySelectorAll('.d-etiqueta').forEach((e) => e.classList.toggle('oculto', !d));
    const vacio = f.area.querySelector('option[value=""]');
    if (vacio) vacio.disabled = d === 'actividad';
  };
  f.destino.addEventListener('change', ver); ver();
}

// ---------- Empleados ----------
function empleados(z, ctx) {
  let lista = [], editando = null;
  z.innerHTML = `
    ${ctx.puede ? `<details class="tarjeta" id="caja-empleado"><summary><b id="titulo-empleado">Agregar empleado</b></summary>
      <form class="formulario" id="form-empleado" autocomplete="off">
        <div class="rejilla">
          <label>Número<input type="number" name="numero" min="1" step="1" placeholder="Siguiente"></label>
          <label class="ancho2">Nombre<input name="nombre" required maxlength="120"></label>
          <label>Puesto<input name="puesto" maxlength="60" placeholder="Gestación, velador…"></label>
          <label>Grupo de nómina<select name="grupo_id" required>${opciones(ctx.grupos.filter((g) => g.activo).map((g) => [g.id, g.nombre]), '', 'Elige…')}</select></label>
          <label>Sueldo semanal<input type="number" name="salario_semanal" min="0" step="0.01" required><small id="diario-emp"></small></label>
          <label>Fecha de alta<input type="date" name="fecha_alta" value="${hoy()}"></label>
          <label>Infonavit semanal<input type="number" name="infonavit_semanal" min="0" step="0.01" value="0"></label>
          <label>Razón social<select name="empresa_factura_id">${opciones(ctx.empresas.map((x) => [x.id, x.nombre]), '', 'La de su grupo')}</select></label>
          <label class="permiso"><input type="checkbox" name="dado_alta"> Dado de alta (IMSS) en esa razón social</label>
          <label>Parte fiscal (tarjeta)<select name="fiscal_modo">${opciones(MODOS_FISCAL, 'global')}</select></label>
          <label class="f-pct">% a tarjeta<input type="number" name="fiscal_pct" min="0" max="100" step="0.5"></label>
          <label class="f-monto">Monto fijo a tarjeta<input type="number" name="fiscal_monto" min="0" step="1"></label>
          ${camposDestino({}, ctx, true)}
          <label class="ancho2">Notas<input name="notas" maxlength="300"></label>
          <label class="permiso e-activo oculto"><input type="checkbox" name="activo" checked> Activo (quitar la marca = dar de baja)</label>
        </div>
        <button class="boton boton-primario" type="submit">Guardar empleado</button>
        <button class="boton oculto" type="button" id="btn-cancelar-emp">Cancelar edición</button>
      </form></details>` : ''}
    <div class="filtros margen-arriba">
      <label>Grupo<select id="f-grupo"><option value="">Todos</option>${ctx.grupos.map((g) => `<option value="${g.id}">${esc(g.nombre)}</option>`).join('')}</select></label>
      <label>Razón social<select id="f-razon"><option value="">Todas</option>${ctx.empresas.map((x) => `<option>${esc(x.nombre)}</option>`).join('')}<option>Sin razón social</option></select></label>
      <label>Buscar<input id="f-buscar" placeholder="Nombre, número o puesto"></label>
      <label class="permiso"><input type="checkbox" id="f-bajas"> Ver bajas</label>
    </div>
    <div id="lista-empleados"></div>`;
  const zl = z.querySelector('#lista-empleados');
  const f = z.querySelector('#form-empleado');
  const pintar = () => {
    const g = z.querySelector('#f-grupo').value, b = z.querySelector('#f-buscar').value.trim().toLowerCase(), bajas = z.querySelector('#f-bajas').checked, rz = z.querySelector('#f-razon').value;
    const ver = lista.filter((e) => (bajas || e.activo) && (!g || String(e.grupo_id) === g) && (!rz || (e.razon_social || 'Sin razón social') === rz)
      && (!b || e.nombre.toLowerCase().includes(b) || String(e.numero) === b || (e.puesto || '').toLowerCase().includes(b)));
    const total = ver.filter((e) => e.activo).reduce((s, e) => s + Number(e.salario_semanal), 0);
    zl.innerHTML = `<p class="nota">${ver.length} empleado(s) · sueldos semanales de los activos ${pesos(total)}</p>
      <div class="tabla-scroll"><table id="tabla-empleados"><thead><tr><th>No.</th><th>Nombre</th><th>Grupo</th><th>Razón social</th><th class="num">Sueldo</th><th>Tarjeta</th>
        <th class="num">Infonavit</th><th class="num">Debe</th><th>Costo a</th>${ctx.puede ? '<th></th>' : ''}</tr></thead>
      <tbody>${ver.map((e) => `<tr class="${e.activo ? '' : 'fila-baja'}"><td>${e.numero ?? ''}</td><td>${esc(e.nombre)}<small>${esc(e.puesto || '')}${e.activo ? '' : ` · baja ${fmt.fecha(e.fecha_baja)}`}</small></td>
        <td>${esc(e.grupo)}</td><td>${esc(e.razon_social || '—')}<small>${e.dado_alta ? 'Dado de alta' : 'Sin alta'}</small></td><td class="num">${pesos(e.salario_semanal)}</td><td>${esc(textoFiscal(e, ctx.config?.fiscal_pct_global))}</td>
        <td class="num">${Number(e.infonavit_semanal) ? pesos(e.infonavit_semanal) : ''}</td><td class="num">${Number(e.saldo_prestamos) ? pesos(e.saldo_prestamos) : ''}</td>
        <td>${esc(textoDestino(e.destino_costo, e.granja_costo, e.area_costo, e.etiqueta_costo))}${e.destino ? ' <small>(propio)</small>' : ''}</td>
        ${ctx.puede ? `<td><button type="button" class="boton boton-chico" data-editar="${e.id}">Editar</button></td>` : ''}</tr>`).join('')}</tbody></table></div>`;
  };
  const cargar = async () => {
    cargando(zl);
    try { lista = await api.empleados(); pintar(); } catch (e) { errorEn(zl, e); }
  };
  ['#f-grupo', '#f-bajas', '#f-razon'].forEach((s) => z.querySelector(s).addEventListener('change', pintar));
  z.querySelector('#f-buscar').addEventListener('input', pintar);
  if (f) {
    const verFiscal = () => {
      f.querySelector('.f-pct').classList.toggle('oculto', f.fiscal_modo.value !== 'pct');
      f.querySelector('.f-monto').classList.toggle('oculto', f.fiscal_modo.value !== 'monto');
      const s = Number(f.salario_semanal.value);
      f.querySelector('#diario-emp').textContent = s ? `Diario ${fmt.dinero(s / 7)}` : '';
    };
    f.fiscal_modo.addEventListener('change', verFiscal); f.salario_semanal.addEventListener('input', verFiscal);
    enlazarDestino(f); verFiscal();
    const limpiarForm = () => {
      editando = null; f.reset(); f.fecha_alta.value = hoy(); f.destino.dispatchEvent(new Event('change')); verFiscal();
      z.querySelector('#titulo-empleado').textContent = 'Agregar empleado';
      f.querySelector('.e-activo').classList.add('oculto'); z.querySelector('#btn-cancelar-emp').classList.add('oculto');
    };
    z.querySelector('#btn-cancelar-emp').onclick = limpiarForm;
    zl.addEventListener('click', (ev) => {
      const b = ev.target.closest('[data-editar]'); if (!b) return;
      const e = lista.find((x) => String(x.id) === b.dataset.editar); editando = e;
      ['numero', 'nombre', 'puesto', 'grupo_id', 'salario_semanal', 'fecha_alta', 'infonavit_semanal', 'fiscal_modo', 'fiscal_pct', 'fiscal_monto', 'notas', 'etiqueta']
        .forEach((k) => { f[k].value = e[k] ?? ''; });
      f.empresa_factura_id.value = e.empresa_factura_id || ''; f.dado_alta.checked = !!e.dado_alta;
      f.destino.value = e.destino || ''; f.granja_id.value = e.granja_id || ''; f.area.value = e.area || '';
      f.activo.checked = e.activo; f.querySelector('.e-activo').classList.remove('oculto');
      f.destino.dispatchEvent(new Event('change')); verFiscal();
      z.querySelector('#titulo-empleado').textContent = `Editar ${e.nombre}`;
      z.querySelector('#btn-cancelar-emp').classList.remove('oculto');
      const caja = z.querySelector('#caja-empleado'); caja.open = true; caja.scrollIntoView({ behavior: 'smooth' });
    });
    f.addEventListener('submit', async (ev) => {
      ev.preventDefault();
      const b = f.querySelector('button[type=submit]'); b.disabled = true;
      const p = Object.fromEntries(['numero', 'nombre', 'puesto', 'grupo_id', 'salario_semanal', 'fecha_alta', 'infonavit_semanal', 'fiscal_modo', 'fiscal_pct',
        'fiscal_monto', 'destino', 'granja_id', 'area', 'etiqueta', 'notas', 'empresa_factura_id'].map((k) => [k, f[k].value]));
      p.dado_alta = f.dado_alta.checked;
      if (editando) p.activo = f.activo.checked;
      try { await api.guardarEmpleado(p, editando?.id); aviso(editando ? 'Empleado actualizado.' : 'Empleado agregado. Entra a la nómina de su semana de alta.'); limpiarForm(); cargar(); }
      catch (e) { aviso(e.message, 'error'); } finally { b.disabled = false; }
    });
  }
  cargar();
}

// ---------- Préstamos ----------
function prestamos(z, ctx) {
  let emps = [];
  z.innerHTML = `
    ${ctx.puede ? `<form class="tarjeta formulario" id="form-prestamo" autocomplete="off"><h2>Nuevo préstamo</h2>
      <div class="rejilla">
        <label class="ancho2">Empleado<input name="empleado" list="dl-empleados" required placeholder="Número o nombre"></label>
        <label>Fecha<input type="date" name="fecha" value="${hoy()}" required></label>
        <label>Monto<input type="number" name="monto" min="1" step="1" required></label>
        <label>En cuántas semanas<input type="number" name="semanas" min="1" step="1"><small>Calcula el abono.</small></label>
        <label>Abono semanal<input type="number" name="abono_semanal" min="1" step="1" required><small>Se sugiere cada semana; en la nómina se puede cambiar.</small></label>
        <label>Empieza a descontar<input type="date" name="inicio_descuento"><small>Vacío = desde la próxima nómina. Sirve para dar semanas de gracia.</small></label>
        <label class="ancho2">Notas<input name="notas" maxlength="200"></label>
      </div><datalist id="dl-empleados"></datalist>
      <button class="boton boton-primario" type="submit">Guardar préstamo</button></form>` : ''}
    <div class="filtros margen-arriba"><label class="permiso"><input type="checkbox" id="f-pagados"> Ver pagados</label></div>
    <div id="lista-prestamos"></div>`;
  const zl = z.querySelector('#lista-prestamos'), f = z.querySelector('#form-prestamo');
  let lista = [];
  const pintar = () => {
    const todos = z.querySelector('#f-pagados').checked, ver = lista.filter((p) => todos || Number(p.saldo) > 0);
    zl.innerHTML = ver.length ? `<p class="nota">Por cobrar: ${pesos(ver.reduce((s, p) => s + Number(p.saldo), 0))}</p>
      <div class="tabla-scroll"><table id="tabla-prestamos"><thead><tr><th>Empleado</th><th>Fecha</th><th class="num">Monto</th><th class="num">Abono semanal</th>
        <th class="num">Pagado</th><th class="num">Saldo</th><th>Notas</th>${ctx.puede ? '<th></th>' : ''}</tr></thead>
      <tbody>${ver.map((p) => `<tr><td>${p.numero ?? ''} · ${esc(p.nombre)}<small>${esc(p.grupo)}</small></td><td>${fmt.fecha(p.fecha)}</td><td class="num">${pesos(p.monto)}</td>
        <td class="num">${pesos(p.abono_semanal)}<small>${p.semanas ? `${p.semanas} semanas` : ''}${p.inicio_descuento ? ` · desde ${fmt.fecha(p.inicio_descuento)}` : ''}</small></td><td class="num">${pesos(p.pagado)}</td><td class="num"><b>${pesos(p.saldo)}</b></td><td>${esc(p.notas || '')}</td>
        ${ctx.puede ? `<td>${Number(p.pagado) ? '' : `<button type="button" class="boton boton-chico" data-cancelar="${p.id}">Cancelar</button>`}</td>` : ''}</tr>`).join('')}</tbody></table></div>`
      : '<p class="vacio">Sin préstamos por cobrar.</p>';
  };
  const cargar = async () => {
    cargando(zl);
    try {
      [lista, emps] = await Promise.all([api.prestamosNomina(), api.empleados()]);
      if (f) z.querySelector('#dl-empleados').innerHTML = emps.filter((e) => e.activo).map((e) => `<option value="${e.numero} · ${esc(e.nombre)}">`).join('');
      pintar();
    } catch (e) { errorEn(zl, e); }
  };
  z.querySelector('#f-pagados').addEventListener('change', pintar);
  zl.addEventListener('click', async (ev) => {
    const b = ev.target.closest('[data-cancelar]'); if (!b) return;
    const p = lista.find((x) => String(x.id) === b.dataset.cancelar);
    if (!confirm(`¿Cancelar el préstamo de ${p.nombre} por ${pesos(p.monto)}?`)) return;
    try { await api.guardarPrestamoNomina({ ...p, cancelado: true }, p.id); aviso('Préstamo cancelado.'); cargar(); } catch (e) { aviso(e.message, 'error'); }
  });
  f?.addEventListener('input', (ev) => {
    if (['monto', 'semanas'].includes(ev.target.name) && Number(f.semanas.value) > 0 && Number(f.monto.value) > 0) f.abono_semanal.value = Math.ceil(Number(f.monto.value) / Number(f.semanas.value));
  });
  f?.addEventListener('submit', async (ev) => {
    ev.preventDefault();
    const texto = f.empleado.value.trim(), numero = Number(texto.split('·')[0]);
    const e = emps.find((x) => x.numero === numero) || emps.find((x) => x.nombre === texto.toUpperCase());
    if (!e) return aviso('Elige el empleado de la lista.', 'error');
    const b = f.querySelector('button[type=submit]'); b.disabled = true;
    try {
      await api.guardarPrestamoNomina({ empleado_id: e.id, fecha: f.fecha.value, monto: f.monto.value, abono_semanal: f.abono_semanal.value, notas: f.notas.value,
        semanas: f.semanas.value, inicio_descuento: f.inicio_descuento.value });
      aviso(`Préstamo a ${e.nombre} guardado.`); f.reset(); f.fecha.value = hoy(); cargar();
    } catch (er) { aviso(er.message, 'error'); } finally { b.disabled = false; }
  });
  cargar();
}

// ---------- Grupos y tarifas ----------
function gruposYTarifas(z, ctx) {
  const c = ctx.config || {};
  let editando = null;
  z.innerHTML = `
    <form class="tarjeta formulario" id="form-config"><h2>Configuración</h2>
      <div class="rejilla">
        <label>% fiscal global<input type="number" name="fiscal_pct_global" min="0" max="100" step="0.5" value="${c.fiscal_pct_global ?? 0}"><small>Lo que va a tarjeta para quien tiene "% global".</small></label>
        <label>Domingo<input type="number" name="tarifa_domingo" min="0" step="1" value="${c.tarifa_domingo ?? 90}"></label>
        <label>Cargada<input type="number" name="tarifa_cargada" min="0" step="1" value="${c.tarifa_cargada ?? 50}"></label>
        <label>Encerrada<input type="number" name="tarifa_encerrada" min="0" step="1" value="${c.tarifa_encerrada ?? 25}"></label>
        <label class="ancho2">Billetes y monedas para los sobres<input name="denominaciones" value="${(c.denominaciones || [200, 100, 50, 20, 10, 5, 1]).join(', ')}"></label>
      </div>${ctx.puede ? '<button class="boton boton-primario" type="submit">Guardar configuración</button>' : ''}</form>
    ${ctx.puede ? `<details class="tarjeta margen-arriba" id="caja-grupo"><summary><b id="titulo-grupo">Agregar grupo</b></summary>
      <form class="formulario" id="form-grupo" autocomplete="off"><div class="rejilla">
        <label class="ancho2">Nombre<input name="nombre" required maxlength="60"></label>
        <label>Orden en la nómina<input type="number" name="orden" min="0" step="1"></label>
        <label>Razón social de sus empleados<select name="empresa_factura_id">${opciones(ctx.empresas.map((x) => [x.id, x.nombre]), '', 'Sin definir')}</select></label>
        ${camposDestino({}, ctx, false)}
        <label>Domingo propio<input type="number" name="tarifa_domingo" min="0" step="1" placeholder="El general"></label>
        <label>Cargada propia<input type="number" name="tarifa_cargada" min="0" step="1" placeholder="La general"></label>
        <label>Encerrada propia<input type="number" name="tarifa_encerrada" min="0" step="1" placeholder="La general"></label>
        <label class="permiso g-activo oculto"><input type="checkbox" name="activo" checked> Activo</label>
      </div><button class="boton boton-primario" type="submit">Guardar grupo</button>
      <button class="boton oculto" type="button" id="btn-cancelar-grupo">Cancelar edición</button></form></details>` : ''}
    <div class="tabla-scroll margen-arriba"><table id="tabla-grupos"><thead><tr><th>Grupo</th><th>Razón social</th><th>Costo a</th><th class="num">Domingo</th><th class="num">Cargada</th><th class="num">Encerrada</th>${ctx.puede ? '<th></th>' : ''}</tr></thead>
      <tbody>${ctx.grupos.map((g) => `<tr class="${g.activo ? '' : 'fila-baja'}"><td>${esc(g.nombre)}</td><td>${esc(ctx.empresas.find((x) => x.id === g.empresa_factura_id)?.nombre || '—')}</td>
        <td>${esc(textoDestino(g.destino, ctx.granjas.find((x) => x.id === g.granja_id)?.nombre, g.area, g.etiqueta))}</td>
        <td class="num">${pesos(g.tarifa_domingo ?? c.tarifa_domingo)}</td><td class="num">${pesos(g.tarifa_cargada ?? c.tarifa_cargada)}</td><td class="num">${pesos(g.tarifa_encerrada ?? c.tarifa_encerrada)}</td>
        ${ctx.puede ? `<td><button type="button" class="boton boton-chico" data-editar-grupo="${g.id}">Editar</button></td>` : ''}</tr>`).join('')}</tbody></table></div>
    <p class="nota">Vacunadoras de aves sin granja se reparten entre las granjas de postura por kg de huevo; las de la granja de crianza (La Red) suman al valor de la pollita de la parvada.
      Oficina y taller son gastos generales: se reparten por % de ventas.</p>`;
  const fc = z.querySelector('#form-config');
  fc.querySelectorAll('input').forEach((i) => { i.disabled = !ctx.puede; });
  fc.addEventListener('submit', async (ev) => {
    ev.preventDefault();
    const den = fc.denominaciones.value.split(/[,\s]+/).map(Number).filter((x) => x > 0);
    try {
      await api.guardarConfigNomina({ fiscal_pct_global: fc.fiscal_pct_global.value, tarifa_domingo: fc.tarifa_domingo.value, tarifa_cargada: fc.tarifa_cargada.value,
        tarifa_encerrada: fc.tarifa_encerrada.value, denominaciones: den });
      aviso('Configuración guardada. El % global aplica a las nóminas que se creen desde hoy.');
    } catch (e) { aviso(e.message, 'error'); }
  });
  const f = z.querySelector('#form-grupo');
  if (!f) return;
  enlazarDestino(f);
  z.querySelector('#tabla-grupos').addEventListener('click', (ev) => {
    const b = ev.target.closest('[data-editar-grupo]'); if (!b) return;
    const g = ctx.grupos.find((x) => String(x.id) === b.dataset.editarGrupo); editando = g;
    ['nombre', 'orden', 'destino', 'etiqueta', 'tarifa_domingo', 'tarifa_cargada', 'tarifa_encerrada', 'empresa_factura_id'].forEach((k) => { f[k].value = g[k] ?? ''; });
    f.granja_id.value = g.granja_id || ''; f.area.value = g.area || ''; f.activo.checked = g.activo;
    f.querySelector('.g-activo').classList.remove('oculto'); f.destino.dispatchEvent(new Event('change'));
    z.querySelector('#titulo-grupo').textContent = `Editar ${g.nombre}`; z.querySelector('#btn-cancelar-grupo').classList.remove('oculto');
    const caja = z.querySelector('#caja-grupo'); caja.open = true; caja.scrollIntoView({ behavior: 'smooth' });
  });
  z.querySelector('#btn-cancelar-grupo').onclick = () => gruposYTarifas(z, ctx);
  f.addEventListener('submit', async (ev) => {
    ev.preventDefault();
    const p = Object.fromEntries(['nombre', 'orden', 'destino', 'granja_id', 'area', 'etiqueta', 'tarifa_domingo', 'tarifa_cargada', 'tarifa_encerrada', 'empresa_factura_id'].map((k) => [k, f[k].value]));
    if (editando) p.activo = f.activo.checked;
    try {
      await api.guardarGrupoNomina(p, editando?.id);
      aviso('Grupo guardado. Los cambios aplican a las nóminas que se creen desde hoy.');
      ctx.grupos = await api.gruposNomina(); gruposYTarifas(z, ctx);
    } catch (e) { aviso(e.message, 'error'); }
  });
}

// ---------- Historial ----------
function historial(z) {
  cargando(z);
  (async () => {
    try {
      const lista = await api.nominas();
      z.innerHTML = lista.length ? `<div class="tabla-scroll"><table id="tabla-historial"><thead><tr><th>Semana</th><th>Fechas</th><th>Estado</th><th class="num">Empleados</th>
          <th class="num">Percepciones</th><th class="num">Tarjeta</th><th class="num">Efectivo</th><th class="num">Abonos</th><th class="num">Costo</th></tr></thead>
        <tbody>${lista.map((n) => `<tr><td><a href="#/nomina/semana?inicio=${n.fecha_inicio}">Semana ${n.semana} · ${n.anio}</a></td>
          <td>${fmt.fecha(n.fecha_inicio)} – ${fmt.fecha(n.fecha_fin)}</td>
          <td><span class="estado ${n.estado === 'aplicada' ? 'estado-pagada' : 'estado-pendiente'}">${n.estado === 'aplicada' ? 'Aplicada' : 'Borrador'}</span></td>
          <td class="num">${n.empleados}</td><td class="num">${pesos(n.percepciones)}</td><td class="num">${pesos(n.tarjeta)}</td><td class="num">${pesos(n.efectivo)}</td>
          <td class="num">${pesos(n.abonos)}</td><td class="num">${pesos(n.costo)}</td></tr>`).join('')}</tbody></table></div>`
        : '<p class="vacio">Todavía no hay nóminas.</p>';
    } catch (e) { errorEn(z, e); }
  })();
}
