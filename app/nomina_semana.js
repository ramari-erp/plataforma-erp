// Nómina → Semana: captura de faltas, extras, préstamos y descuentos; % fiscal global; aplicar, Excel y sobres para imprimir.
import { api } from './api.js';
import { esc, fmt, hoy, aviso, cargando, errorEn } from './ui.js';
import { libroXlsx } from './xlsx.js';
import { calcular, billetes, textoFiscal, lunesDe, masDias, semanaIso } from './nomina_calculo.js';

// Campos que se capturan en la semana: [campo, encabezado, paso, ancho].
const CAPTURA = [['faltas', 'Faltas (días)', '0.5'], ['dias_extra', 'Días extra', '0.5'], ['domingos', 'Dom.', '1'], ['cargadas', 'Carg.', '1'],
  ['encerradas', 'Ence.', '1'], ['otros_extras', 'Otros extras $', '1'], ['concepto', 'Concepto', null],
  ['abono_prestamo', 'Abono préstamo', '1'], ['gracia', 'Sin abono (gracia)', 'check'], ['infonavit', 'Infonavit', '1'], ['otros_descuentos', 'Otros desc. $', '1'],
  ['motivo_descuento', 'Motivo', null], ['prestamo_nuevo', 'Préstamo nuevo $', '1'], ['prestamo_semanas', 'Pagar en (semanas)', '1'], ['prestamo_gracia', 'Gracia (semanas)', '1']];
const DINERO = new Set(['otros_extras', 'abono_prestamo', 'infonavit', 'otros_descuentos', 'prestamo_nuevo']);
const num = (v) => Number(v) || 0;
const pesos = (v) => fmt.dinero(v).replace('.00', '');
const fechaCorta = (iso) => fmt.fecha(iso).replace(/ \d{4}$/, '');

export function seccionSemana(z, ctx, inicioPedido) {
  let inicio = lunesDe(inicioPedido || hoy());
  let vivo = true;
  z.innerHTML = `<div class="filtros nomina-semana-elige">
      <button type="button" class="boton boton-chico" id="sem-ant" aria-label="Semana anterior">◀</button>
      <label>Semana que empieza (lunes)<input type="date" id="sem-inicio" value="${inicio}"></label>
      <button type="button" class="boton boton-chico" id="sem-sig" aria-label="Semana siguiente">▶</button>
    </div><div id="zona-semana"></div>`;
  const zs = z.querySelector('#zona-semana'), campo = z.querySelector('#sem-inicio');
  const ir = (k) => { inicio = lunesDe(masDias(inicio, 7 * k)); campo.value = inicio; cargar(); };
  z.querySelector('#sem-ant').onclick = () => ir(-1);
  z.querySelector('#sem-sig').onclick = () => ir(1);
  campo.addEventListener('change', () => { if (campo.value) { inicio = lunesDe(campo.value); campo.value = inicio; cargar(); } });

  async function cargar() {
    cargando(zs);
    try {
      const nom = await api.nominaDeSemana(inicio);
      if (!vivo) return;
      if (!nom) return pintarVacia();
      const [renglones, prestamos] = await Promise.all([api.renglonesNomina(nom.id), api.prestamosNomina()]);
      if (vivo) pintar(nom, renglones, prestamos);
    } catch (e) { errorEn(zs, e); }
  }

  function pintarVacia() {
    zs.innerHTML = `<div class="tarjeta"><h2>Semana ${semanaIso(inicio)} · ${fechaCorta(inicio)} al ${fmt.fecha(masDias(inicio, 6))}</h2>
      <p>Todavía no hay nómina de esta semana.</p>
      ${ctx.puede ? `<p class="nota">Al crearla entran todos los empleados activos con su sueldo, su infonavit y el abono sugerido de sus préstamos.</p>
        <button type="button" class="boton boton-primario" id="btn-crear-nomina">Crear nómina de la semana ${semanaIso(inicio)}</button>` : ''}</div>`;
    zs.querySelector('#btn-crear-nomina')?.addEventListener('click', async (ev) => {
      ev.target.disabled = true;
      try { await api.crearNomina(inicio); aviso('Nómina creada.'); cargar(); } catch (e) { aviso(e.message, 'error'); ev.target.disabled = false; }
    });
  }

  function pintar(nom, renglones, prestamos) {
    const editable = ctx.puede && nom.estado === 'borrador';
    let global = num(nom.fiscal_pct_global);
    const saldoDe = (id) => prestamos.filter((p) => p.empleado_id === id).reduce((s, p) => s + num(p.saldo), 0);
    const grupos = [...new Set(renglones.map((r) => r.grupo))];
    zs.innerHTML = `
      <div class="tarjeta">
        <div class="nomina-cabeza">
          <h2>Semana ${nom.semana} · ${fechaCorta(nom.fecha_inicio)} al ${fmt.fecha(nom.fecha_fin)}
            <span class="estado ${nom.estado === 'aplicada' ? 'estado-pagada' : 'estado-pendiente'}">${nom.estado === 'aplicada' ? 'Aplicada' : 'Borrador'}</span></h2>
          <label class="nomina-global">% fiscal global (tarjeta)<input type="number" id="nom-global" min="0" max="100" step="0.5" value="${global}" ${editable ? '' : 'disabled'}>
            <small>Para quien tiene "% global"; cada empleado puede tener su % o un monto fijo.</small></label>
        </div>
        <div class="kpis kpis-chicos" id="nom-kpis"></div>
        <div class="filtros margen-arriba">
          <label>Grupo<select id="nom-grupo"><option value="">Todos</option>${grupos.map((g) => `<option>${esc(g)}</option>`).join('')}</select></label>
          <label>Razón social<select id="nom-razon"><option value="">Todas</option>${[...new Set(renglones.map((r) => r.razon_social || 'Sin razón social'))].map((g) => `<option>${esc(g)}</option>`).join('')}</select></label>
          <label>Buscar<input id="nom-buscar" placeholder="Nombre o número"></label>
        </div>
        <div class="acciones-nomina">
          ${editable ? `<button type="button" class="boton" id="btn-guardar-nom">Guardar borrador</button>
            <button type="button" class="boton boton-primario" id="btn-aplicar-nom">Aplicar nómina</button>
            <button type="button" class="boton boton-chico" id="btn-faltantes">Agregar empleados nuevos</button>` : ''}
          <button type="button" class="boton" id="btn-excel-nom">Descargar Excel</button>
          <button type="button" class="boton" id="btn-formato-rh">Excel formato RH</button>
          <button type="button" class="boton" id="btn-sobres">Etiqueta de fuera (7.5 × 5 cm)</button>
          <button type="button" class="boton" id="btn-dentro">Etiqueta de dentro (5 × 7.5 cm)</button>
          <button type="button" class="boton" id="btn-firmas">Imprimir lista de firmas</button>
          ${nom.estado === 'aplicada' && ctx.admin ? '<button type="button" class="boton boton-chico" id="btn-reabrir">Reabrir (administrador)</button>' : ''}
        </div>
        ${nom.estado === 'aplicada' ? '<p class="nota">Aplicada: ya cuenta en costos y en los saldos de préstamos. Para corregirla, el administrador la reabre.</p>' : ''}
      </div>
      <div class="nomina-desplazar margen-arriba" aria-label="Mover la tabla">
        <button type="button" class="boton boton-chico" data-mover="-1" aria-label="Columnas a la izquierda">◀ Izquierda</button>
        <button type="button" class="boton boton-chico" data-ir="inicio">Captura</button>
        <button type="button" class="boton boton-chico" data-ir="prestamo">Préstamos</button>
        <button type="button" class="boton boton-chico" data-ir="fin">Totales</button>
        <button type="button" class="boton boton-chico" data-mover="1" aria-label="Columnas a la derecha">Derecha ▶</button>
        <small>También con Shift + rueda del mouse.</small></div>
      <div class="tabla-nomina-caja" id="caja-nomina"><table class="tabla-nomina" id="tabla-nomina">
        <thead><tr><th>No.</th><th>Nombre</th><th class="num">Sueldo</th>${CAPTURA.map(([k, t, paso]) => `<th class="${paso && paso !== 'check' ? 'num' : ''} ${k.startsWith('prestamo_') ? 'col-prestamo' : ''}">${t}</th>`).join('')}
          <th class="num">Percepciones</th><th class="num">Deducciones</th><th class="num">Neto</th><th class="num">Tarjeta</th><th class="num">Efectivo</th>${editable ? '<th></th>' : ''}</tr></thead>
        <tbody>${grupos.map((g) => `<tr class="fila-grupo" data-grupo-fila="${esc(g)}"><td></td><td>${esc(g)}</td><td colspan="${CAPTURA.length + 6 + (editable ? 1 : 0)}"></td></tr>
          ${renglones.filter((r) => r.grupo === g).map((r) => fila(r, editable, saldoDe(r.empleado_id))).join('')}
          <tr class="fila-subtotal" data-subtotal="${esc(g)}"><td></td><td>Total ${esc(g)}</td><td colspan="${CAPTURA.length + 1}"></td><td class="num" data-t="percepciones"></td>
            <td class="num" data-t="deducciones"></td><td class="num" data-t="neto"></td><td class="num" data-t="tarjeta"></td><td class="num" data-t="efectivo"></td>${editable ? '<td></td>' : ''}</tr>`).join('')}
        </tbody></table></div>`;
    const tabla = zs.querySelector('#tabla-nomina'), caja = zs.querySelector('#caja-nomina');
    zs.querySelector('.nomina-desplazar').addEventListener('click', (ev) => {
      const m = ev.target.closest('[data-mover]'), ir = ev.target.closest('[data-ir]');
      if (m) caja.scrollBy({ left: Number(m.dataset.mover) * caja.clientWidth * 0.6, behavior: 'smooth' });
      if (ir) {
        const fijo = tabla.querySelector('th:nth-child(2)').offsetWidth + tabla.querySelector('th:nth-child(1)').offsetWidth;
        const destino = ir.dataset.ir === 'inicio' ? 0 : ir.dataset.ir === 'fin' ? caja.scrollWidth
          : tabla.querySelector('th.col-prestamo').offsetLeft - fijo;
        caja.scrollTo({ left: destino, behavior: 'smooth' });
      }
    });
    const leer = (r) => {
      const tr = tabla.querySelector(`tr[data-emp="${r.empleado_id}"]`);
      if (!tr || !editable) return r;
      const x = { ...r };
      CAPTURA.forEach(([k, , paso]) => { const i = tr.querySelector(`[name=${k}]`); x[k] = paso === 'check' ? i.checked : i.value; });
      x.tarjeta_manual = tr.querySelector('[name=tarjeta_manual]').value;
      return x;
    };
    const recalcular = () => {
      const tot = { percepciones: 0, deducciones: 0, neto: 0, tarjeta: 0, efectivo: 0, abonos: 0, prestamos: 0 }, porGrupo = {}, porRazon = {};
      renglones.forEach((r) => {
        const x = leer(r), c = calcular(x, global), tr = tabla.querySelector(`tr[data-emp="${r.empleado_id}"]`);
        ['percepciones', 'deducciones', 'neto', 'efectivo'].forEach((k) => { tr.querySelector(`[data-c=${k}]`).textContent = pesos(c[k]); });
        const tj = tr.querySelector('[data-c=tarjeta]');
        if (tj.tagName === 'INPUT') tj.placeholder = pesos(c.tarjeta); else tj.textContent = c.tarjeta ? pesos(c.tarjeta) : '—';
        tr.classList.toggle('fila-error', c.efectivo < 0);
        const abono = tr.querySelector('[name=abono_prestamo]');
        if (abono) { abono.classList.toggle('campo-error', !x.gracia && num(abono.value) > saldoDe(r.empleado_id) + 0.001); abono.disabled = x.gracia === true; }
        const sem = tr.querySelector('[name=prestamo_semanas]');
        if (sem) sem.classList.toggle('campo-error', num(x.prestamo_nuevo) > 0 && !num(sem.value));
        const g = (porGrupo[r.grupo] ||= { percepciones: 0, deducciones: 0, neto: 0, tarjeta: 0, efectivo: 0 });
        ['percepciones', 'deducciones', 'neto', 'tarjeta', 'efectivo'].forEach((k) => { g[k] += c[k]; tot[k] += c[k]; });
        tot.abonos += c.abono; tot.prestamos += num(x.prestamo_nuevo);
        if (c.tarjeta) porRazon[r.razon_social || 'Sin razón social'] = (porRazon[r.razon_social || 'Sin razón social'] || 0) + c.tarjeta;
      });
      Object.entries(porGrupo).forEach(([g, t]) => {
        const tr = [...tabla.querySelectorAll('[data-subtotal]')].find((e) => e.dataset.subtotal === g);
        Object.entries(t).forEach(([k, v]) => { tr.querySelector(`[data-t=${k}]`).textContent = pesos(v); });
      });
      const negativos = renglones.filter((r) => tabla.querySelector(`tr[data-emp="${r.empleado_id}"]`).classList.contains('fila-error')).length;
      zs.querySelector('#nom-kpis').innerHTML = `
        <div class="kpi"><span>Empleados</span><b>${renglones.length}</b></div>
        <div class="kpi"><span>Percepciones</span><b>${pesos(tot.percepciones)}</b></div>
        <div class="kpi"><span>Tarjeta (fiscal)</span><b>${pesos(tot.tarjeta)}</b></div>
        <div class="kpi"><span>Efectivo en sobres</span><b>${pesos(tot.efectivo)}</b></div>
        <div class="kpi"><span>Abonos a préstamos</span><b>${pesos(tot.abonos)}</b>${tot.prestamos ? `<small>préstamos nuevos ${pesos(tot.prestamos)}</small>` : ''}</div>
        <div class="kpi kpi-ancho"><span>Tarjeta por razón social</span><small>${Object.entries(porRazon).map(([k, v]) => `${esc(k)}: <b>${pesos(v)}</b>`).join('<br>') || '—'}</small></div>
        ${negativos ? `<div class="kpi kpi-alerta"><span>Efectivo negativo</span><b>${negativos}</b><small>la tarjeta es mayor que el neto</small></div>` : ''}`;
      return { tot, negativos };
    };
    const filtrar = () => {
      const g = zs.querySelector('#nom-grupo').value, b = zs.querySelector('#nom-buscar').value.trim().toLowerCase(), rz = zs.querySelector('#nom-razon').value;
      renglones.forEach((r) => {
        const ver = (!g || r.grupo === g) && (!rz || (r.razon_social || 'Sin razón social') === rz) && (!b || r.nombre.toLowerCase().includes(b) || String(r.numero) === b);
        tabla.querySelector(`tr[data-emp="${r.empleado_id}"]`).classList.toggle('oculto', !ver);
      });
      tabla.querySelectorAll('[data-grupo-fila], [data-subtotal]').forEach((e) => {
        const nombre = e.dataset.grupoFila ?? e.dataset.subtotal;
        e.classList.toggle('oculto', !renglones.some((r) => r.grupo === nombre && !tabla.querySelector(`tr[data-emp="${r.empleado_id}"]`).classList.contains('oculto')));
      });
    };
    zs.querySelector('#nom-grupo').addEventListener('change', filtrar);
    zs.querySelector('#nom-razon').addEventListener('change', filtrar);
    zs.querySelector('#nom-buscar').addEventListener('input', filtrar);
    tabla.addEventListener('input', recalcular);
    zs.querySelector('#nom-global').addEventListener('input', (ev) => { global = num(ev.target.value); recalcular(); });
    recalcular();

    const datos = () => renglones.map((r) => { const x = leer(r); return { ...x, ...calcular(x, global) }; });
    const guardar = async () => {
      const lista = renglones.map((r) => { const x = leer(r); return Object.fromEntries(['empleado_id', 'tarjeta_manual', ...CAPTURA.map(([k]) => k)].map((k) => [k, x[k] ?? ''])); });
      await api.guardarNomina(nom.id, global, lista);
    };
    zs.querySelector('#btn-guardar-nom')?.addEventListener('click', async (ev) => {
      ev.target.disabled = true;
      try { await guardar(); aviso('Borrador guardado.'); cargar(); } catch (e) { aviso(e.message, 'error'); ev.target.disabled = false; }
    });
    zs.querySelector('#btn-aplicar-nom')?.addEventListener('click', async (ev) => {
      const { tot, negativos } = recalcular();
      if (negativos) return aviso('Hay empleados con efectivo negativo: baja su tarjeta o revisa sus descuentos.', 'error');
      if (!confirm(`¿Aplicar la nómina de la semana ${nom.semana}? Efectivo ${pesos(tot.efectivo)} y tarjeta ${pesos(tot.tarjeta)}. Ya no se podrá cambiar.`)) return;
      ev.target.disabled = true;
      try { await guardar(); await api.aplicarNomina(nom.id); aviso('Nómina aplicada. Ya puedes descargar el Excel e imprimir los sobres.'); cargar(); }
      catch (e) { aviso(e.message, 'error'); ev.target.disabled = false; }
    });
    zs.querySelector('#btn-faltantes')?.addEventListener('click', async () => {
      try { await guardar(); await api.crearNomina(nom.fecha_inicio); aviso('Se agregaron los empleados activos que faltaban.'); cargar(); } catch (e) { aviso(e.message, 'error'); }
    });
    zs.querySelector('#btn-reabrir')?.addEventListener('click', async () => {
      if (!confirm('¿Reabrir la nómina? Saldrá de costos y de los abonos a préstamos hasta que se vuelva a aplicar.')) return;
      try { await api.reabrirNomina(nom.id); aviso('Nómina reabierta.'); cargar(); } catch (e) { aviso(e.message, 'error'); }
    });
    tabla.addEventListener('click', async (ev) => {
      const b = ev.target.closest('[data-quitar]'); if (!b) return;
      const r = renglones.find((x) => String(x.empleado_id) === b.dataset.quitar);
      if (!confirm(`¿Quitar a ${r.nombre} de esta semana? (Sigue activo; para darlo de baja usa Empleados.)`)) return;
      try { await guardar(); await api.quitarDeNomina(nom.id, r.empleado_id); cargar(); } catch (e) { aviso(e.message, 'error'); }
    });
    zs.querySelector('#btn-excel-nom').addEventListener('click', () => descargarExcel(nom, datos(), prestamos, ctx.config));
    zs.querySelector('#btn-sobres').addEventListener('click', () => imprimir(etiquetas(datos()), '@page { size: 7.5cm 5cm; margin: 0; }'));
    zs.querySelector('#btn-dentro').addEventListener('click', () => imprimir(etiquetasDentro(datos()), '@page { size: 5cm 7.5cm; margin: 0; }'));
    zs.querySelector('#btn-formato-rh').addEventListener('click', () => descargarFormatoRh(nom, datos(), prestamos));
    zs.querySelector('#btn-firmas').addEventListener('click', () => imprimir(firmas(nom, datos())));
  }

  function fila(r, editable, saldo) {
    const celda = ([k, , paso]) => {
      const v = r[k] ?? '';
      if (!editable) return paso === 'check' ? `<td class="centro">${v ? 'Sí' : ''}</td>` : `<td class="${paso ? 'num' : ''}">${paso ? (num(v) ? (DINERO.has(k) ? pesos(v) : num(v)) : '') : esc(v)}</td>`;
      if (paso === 'check') return `<td class="centro"><input type="checkbox" name="${k}" ${v ? 'checked' : ''} aria-label="Sin abono esta semana"></td>`;
      return paso ? `<td><input type="number" class="celda-num" name="${k}" min="0" step="${paso}" value="${num(v) || ''}" aria-label="${k}"></td>`
        : `<td><input name="${k}" class="celda-texto" maxlength="120" value="${esc(v)}" aria-label="${k}"></td>`;
    };
    return `<tr data-emp="${r.empleado_id}"><td>${r.numero ?? ''}</td>
      <td class="nomina-nombre">${esc(r.nombre)}<small>${esc(r.puesto || '')}${r.puesto ? ' · ' : ''}${esc(textoFiscal(r, null))}${saldo ? ` · debe ${pesos(saldo)}` : ''}<br>${esc(r.razon_social || 'Sin razón social')}${r.dado_alta ? ' · alta' : ''}</small></td>
      <td class="num">${pesos(r.salario_semanal)}</td>${CAPTURA.map(celda).join('')}
      <td class="num" data-c="percepciones"></td><td class="num" data-c="deducciones"></td><td class="num" data-c="neto"></td>
      <td class="num">${editable ? `<input type="number" class="celda-num" name="tarjeta_manual" data-c="tarjeta" min="0" step="1" value="${r.tarjeta_manual ?? ''}" aria-label="Tarjeta">` : '<span data-c="tarjeta"></span>'}</td>
      <td class="num" data-c="efectivo"></td>
      ${editable ? `<td><button type="button" class="boton boton-chico" data-quitar="${r.empleado_id}" aria-label="Quitar de la semana">Quitar</button></td>` : ''}</tr>`;
  }

  cargar();
  return () => { vivo = false; };
}

// ---------- Excel ----------
function descargarExcel(nom, filas, prestamos, config) {
  const den = config?.denominaciones?.length ? config.denominaciones : [200, 100, 50, 20, 10, 5, 1];
  const orden = [...filas].sort((a, b) => (a.grupo_orden ?? 0) - (b.grupo_orden ?? 0) || (a.numero ?? 0) - (b.numero ?? 0));
  const detalle = orden.map((r) => ({
    Grupo: r.grupo, 'No.': r.numero, Nombre: r.nombre, Puesto: r.puesto || '', 'Razón social': r.razon_social || '', 'Dado de alta': r.dado_alta ? 'Sí' : 'No', Sueldo: num(r.salario_semanal), Diario: Math.round(num(r.salario_semanal) / 7 * 100) / 100,
    'Faltas (días)': num(r.faltas), 'Desc. faltas': r.faltasImporte, 'Días extra': num(r.dias_extra), Domingos: num(r.domingos), Cargadas: num(r.cargadas),
    Encerradas: num(r.encerradas), 'Otros extras': num(r.otros_extras), Concepto: r.concepto || '', Percepciones: r.percepciones,
    'Abono préstamo': r.abono, 'Sin abono (gracia)': r.gracia ? 'Sí' : '', 'Préstamo nuevo': num(r.prestamo_nuevo), Infonavit: num(r.infonavit), 'Otros descuentos': num(r.otros_descuentos), Motivo: r.motivo_descuento || '',
    Deducciones: r.deducciones, Neto: r.neto, Tarjeta: r.tarjeta, Efectivo: r.efectivo, Firma: '',
  }));
  const grupos = [...new Set(orden.map((r) => r.grupo))];
  const suma = (l, k) => l.reduce((s, r) => s + num(r[k]), 0);
  const resumen = grupos.map((g) => { const l = orden.filter((r) => r.grupo === g);
    return { Grupo: g, Empleados: l.length, Percepciones: suma(l, 'percepciones'), Deducciones: suma(l, 'deducciones'), Neto: suma(l, 'neto'), Tarjeta: suma(l, 'tarjeta'), Efectivo: suma(l, 'efectivo') }; });
  resumen.push({ Grupo: 'TOTAL', Empleados: orden.length, Percepciones: suma(orden, 'percepciones'), Deducciones: suma(orden, 'deducciones'), Neto: suma(orden, 'neto'), Tarjeta: suma(orden, 'tarjeta'), Efectivo: suma(orden, 'efectivo') });
  const totBilletes = Object.fromEntries(den.map((d) => [d, 0]));
  const sobresFilas = orden.filter((r) => r.efectivo > 0).map((r) => {
    const b = billetes(r.efectivo, den); b.forEach(([d, c]) => { totBilletes[d] += c; });
    return { Grupo: r.grupo, 'No.': r.numero, Nombre: r.nombre, Efectivo: r.efectivo, ...Object.fromEntries(b.map(([d, c]) => [`$${d}`, c || ''])), Recibí: '' };
  });
  sobresFilas.push({ Grupo: 'TOTAL', Efectivo: suma(orden.filter((r) => r.efectivo > 0), 'efectivo'), ...Object.fromEntries(den.map((d) => [`$${d}`, totBilletes[d]])) });
  const razones = [...new Set(orden.filter((r) => r.tarjeta > 0).map((r) => r.razon_social || 'Sin razón social'))];
  const tarjeta = razones.flatMap((rz) => { const l = orden.filter((r) => r.tarjeta > 0 && (r.razon_social || 'Sin razón social') === rz);
    return [...l.map((r) => ({ 'Razón social': rz, 'No.': r.numero, Nombre: r.nombre, Grupo: r.grupo, 'Dado de alta': r.dado_alta ? 'Sí' : 'No', Tarjeta: r.tarjeta })),
      { 'Razón social': `TOTAL ${rz}`, Tarjeta: suma(l, 'tarjeta') }]; });
  const prest = prestamos.filter((p) => num(p.saldo) > 0 || orden.some((r) => r.empleado_id === p.empleado_id && num(r.abono_prestamo)))
    .map((p) => ({ 'No.': p.numero, Nombre: p.nombre, Grupo: p.grupo, Fecha: p.fecha, Monto: num(p.monto), 'Abono semanal': num(p.abono_semanal), Pagado: num(p.pagado), Saldo: num(p.saldo) }));
  const libro = libroXlsx([{ nombre: 'Nómina', filas: detalle }, { nombre: 'Resumen por grupo', filas: resumen },
    { nombre: 'Sobres efectivo', filas: sobresFilas }, { nombre: 'Tarjeta', filas: tarjeta }, { nombre: 'Préstamos', filas: prest }]);
  const a = document.createElement('a');
  a.href = URL.createObjectURL(libro);
  a.download = `Nomina_semana_${nom.semana}_${nom.anio}${nom.estado === 'aplicada' ? '' : '_BORRADOR'}.xlsx`;
  document.body.appendChild(a); a.click(); a.remove();
  setTimeout(() => URL.revokeObjectURL(a.href), 5000);
}

// ---------- Impresión ----------
function imprimir(html, pagina = '') {
  let caja = document.getElementById('zona-impresion');
  if (!caja) { caja = document.createElement('div'); caja.id = 'zona-impresion'; document.body.appendChild(caja); }
  caja.innerHTML = html;
  const estilo = document.createElement('style'); estilo.id = 'estilo-pagina'; estilo.textContent = pagina;
  document.getElementById('estilo-pagina')?.remove(); if (pagina) document.head.appendChild(estilo);
  document.body.classList.add('imprimiendo');
  const fin = () => { document.body.classList.remove('imprimiendo'); caja.innerHTML = ''; estilo.remove(); window.removeEventListener('afterprint', fin); };
  window.addEventListener('afterprint', fin);
  window.print();
  setTimeout(fin, 1000);
}

// Etiqueta de sobre (impresora de pegatinas, 3 × 2 pulgadas, una por hoja): número grande, puesto (o grupo) y nombre — como Etiq.docx.
function etiquetas(filas) {
  const orden = [...filas].filter((r) => r.efectivo > 0).sort((a, b) => (a.grupo_orden ?? 0) - (b.grupo_orden ?? 0) || (a.numero ?? 0) - (b.numero ?? 0));
  return `<div class="etiquetas">${orden.map((r) => `<div class="etiqueta"><p class="etq-numero">${r.numero ?? ''}</p>
    <p class="etq-puesto">${esc(r.puesto || r.grupo || '')}</p><p class="etq-nombre">${esc(r.nombre)}</p></div>`).join('')}</div>`;
}

// Etiqueta de dentro del sobre (5 × 7.5 cm, vertical): número y el desglose como Etiq - copia.docx de RH.
function etiquetasDentro(filas) {
  const orden = [...filas].filter((r) => r.efectivo > 0).sort((a, b) => (a.grupo_orden ?? 0) - (b.grupo_orden ?? 0) || (a.numero ?? 0) - (b.numero ?? 0));
  const v = (x) => (num(x) ? `$${Math.round(num(x)).toLocaleString('es-MX')}` : '$');
  return `<div class="etiquetas">${orden.map((r) => {
    const dia = Math.round(num(r.dias_extra) * num(r.salario_semanal) / 7);
    const ext = r.percepciones - num(r.salario_semanal) - dia;
    const lin = [['SUELDO', r.salario_semanal], ['DIA', dia], ['EXT O CARG', ext], ['PRESTAMO', r.prestamo_nuevo], ['ABONO', r.abono], ['INFONAVIT', r.infonavit],
      ['MENOS DIA', r.faltasImporte], ...(num(r.otros_descuentos) ? [['OTROS DESC.', r.otros_descuentos]] : []), ['TARJETA', r.tarjeta]];
    return `<div class="etiqueta-dentro"><p class="etd-numero">${r.numero ?? ''}</p>
      ${lin.map(([t, x]) => `<p class="etd-linea"><span>${t}</span><span>${v(x)}</span></p>`).join('')}
      <p class="etd-linea etd-total"><span>TOTAL</span><span>${v(r.efectivo)}</span></p></div>`;
  }).join('')}</div>`;
}

// Excel con las columnas del formato de RH (Etiq.xlsx): A grupo … U total.
function descargarFormatoRh(nom, filas, prestamos) {
  const orden = [...filas].sort((a, b) => (a.grupo_orden ?? 0) - (b.grupo_orden ?? 0) || (a.numero ?? 0) - (b.numero ?? 0));
  const debe = (id) => prestamos.some((p) => p.empleado_id === id && num(p.saldo) > 0);
  const filasRh = orden.map((r) => {
    const diario = Math.round(num(r.salario_semanal) / 7 * 100) / 100;
    const extraDias = Math.round(num(r.dias_extra) * num(r.salario_semanal) / 7);
    const ext = r.percepciones - num(r.salario_semanal) - extraDias;
    return { '': r.grupo, 'No.': r.numero, Nombre: r.nombre, Puesto: r.puesto || '', Días: 7, Diario: diario, SUELDO: num(r.salario_semanal),
      DIA: extraDias || '', 'EXT O CARG': ext || '', PRESTAMO: num(r.prestamo_nuevo) || '', Concepto: [r.concepto, r.motivo_descuento, r.gracia ? 'SIN ABONO (GRACIA)' : ''].filter(Boolean).join(' · '),
      ' ': '', '  ': '', Infonavit: num(r.infonavit) ? `INF ${num(r.infonavit)}` : '', Préstamo: debe(r.empleado_id) || num(r.prestamo_nuevo) ? 'PRESTAMO' : '',
      Percepciones: r.percepciones + num(r.prestamo_nuevo), ABONO: r.abono || '', 'DIA ': r.faltasImporte || '', INFONAVIT: num(r.infonavit) || '',
      TARJETA: r.tarjeta || '', TOTAL: r.efectivo };
  });
  const libro = libroXlsx([{ nombre: `Semana ${nom.semana}`, filas: filasRh }]);
  const a = document.createElement('a');
  a.href = URL.createObjectURL(libro);
  a.download = `Nomina_formato_RH_semana_${nom.semana}_${nom.anio}.xlsx`;
  document.body.appendChild(a); a.click(); a.remove();
  setTimeout(() => URL.revokeObjectURL(a.href), 5000);
}

function firmas(nom, filas) {
  const grupos = [...new Set(filas.map((r) => r.grupo))];
  return `<div class="firmas">${grupos.map((g) => { const l = filas.filter((r) => r.grupo === g);
    return `<section class="firmas-grupo"><h2>Nómina semana ${nom.semana} · ${fechaCorta(nom.fecha_inicio)} al ${fmt.fecha(nom.fecha_fin)} · ${esc(g)}</h2>
      <table><thead><tr><th>No.</th><th>Nombre</th><th class="num">Percepciones</th><th class="num">Deducciones</th><th class="num">Tarjeta</th><th class="num">Efectivo</th><th>Firma</th></tr></thead>
      <tbody>${l.map((r) => `<tr><td>${r.numero ?? ''}</td><td>${esc(r.nombre)}</td><td class="num">${pesos(r.percepciones)}</td><td class="num">${pesos(r.deducciones)}</td>
        <td class="num">${r.tarjeta ? pesos(r.tarjeta) : ''}</td><td class="num">${pesos(r.efectivo)}</td><td class="firma-linea"></td></tr>`).join('')}
        <tr class="fila-total"><td></td><td>Total</td><td class="num">${pesos(l.reduce((s, r) => s + r.percepciones, 0))}</td><td class="num">${pesos(l.reduce((s, r) => s + r.deducciones, 0))}</td>
        <td class="num">${pesos(l.reduce((s, r) => s + r.tarjeta, 0))}</td><td class="num">${pesos(l.reduce((s, r) => s + r.efectivo, 0))}</td><td></td></tr></tbody></table></section>`; }).join('')}</div>`;
}
