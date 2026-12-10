// Nómina → Semana: captura de faltas, extras, préstamos y descuentos; % fiscal global; aplicar, Excel y sobres para imprimir.
import { api } from './api.js';
import { esc, fmt, hoy, aviso, cargando, errorEn } from './ui.js';
import { libroXlsx } from './xlsx.js';
import { calcular, billetes, textoFiscal, lunesDe, masDias, semanaIso } from './nomina_calculo.js';

// Campos que se capturan en la semana: [campo, encabezado, paso, ancho].
const CAPTURA = [['faltas', 'Faltas (días)', '0.5'], ['dias_extra', 'Días extra', '0.5'], ['domingos', 'Dom.', '1'], ['cargadas', 'Carg.', '1'],
  ['encerradas', 'Ence.', '1'], ['otros_extras', 'Otros extras $', '1'], ['concepto', 'Concepto', null],
  ['abono_prestamo', 'Abono préstamo', '1'], ['infonavit', 'Infonavit', '1'], ['otros_descuentos', 'Otros desc. $', '1'], ['motivo_descuento', 'Motivo', null]];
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
          <label>Buscar<input id="nom-buscar" placeholder="Nombre o número"></label>
        </div>
        <div class="acciones-nomina">
          ${editable ? `<button type="button" class="boton" id="btn-guardar-nom">Guardar borrador</button>
            <button type="button" class="boton boton-primario" id="btn-aplicar-nom">Aplicar nómina</button>
            <button type="button" class="boton boton-chico" id="btn-faltantes">Agregar empleados nuevos</button>` : ''}
          <button type="button" class="boton" id="btn-excel-nom">Descargar Excel</button>
          <button type="button" class="boton" id="btn-sobres">Imprimir sobres</button>
          <button type="button" class="boton" id="btn-firmas">Imprimir lista de firmas</button>
          ${nom.estado === 'aplicada' && ctx.admin ? '<button type="button" class="boton boton-chico" id="btn-reabrir">Reabrir (administrador)</button>' : ''}
        </div>
        ${nom.estado === 'aplicada' ? '<p class="nota">Aplicada: ya cuenta en costos y en los saldos de préstamos. Para corregirla, el administrador la reabre.</p>' : ''}
      </div>
      <div class="tabla-scroll margen-arriba"><table class="tabla-nomina" id="tabla-nomina">
        <thead><tr><th>No.</th><th>Nombre</th><th class="num">Sueldo</th>${CAPTURA.map(([, t]) => `<th class="${t.endsWith('$') || t.startsWith('Abono') || t === 'Infonavit' ? 'num' : ''}">${t}</th>`).join('')}
          <th class="num">Percepciones</th><th class="num">Deducciones</th><th class="num">Neto</th><th class="num">Tarjeta</th><th class="num">Efectivo</th>${editable ? '<th></th>' : ''}</tr></thead>
        <tbody>${grupos.map((g) => `<tr class="fila-grupo" data-grupo-fila="${esc(g)}"><td></td><td>${esc(g)}</td><td colspan="${CAPTURA.length + 6 + (editable ? 1 : 0)}"></td></tr>
          ${renglones.filter((r) => r.grupo === g).map((r) => fila(r, editable, saldoDe(r.empleado_id))).join('')}
          <tr class="fila-subtotal" data-subtotal="${esc(g)}"><td></td><td>Total ${esc(g)}</td><td colspan="${CAPTURA.length + 1}"></td><td class="num" data-t="percepciones"></td>
            <td class="num" data-t="deducciones"></td><td class="num" data-t="neto"></td><td class="num" data-t="tarjeta"></td><td class="num" data-t="efectivo"></td>${editable ? '<td></td>' : ''}</tr>`).join('')}
        </tbody></table></div>`;
    const tabla = zs.querySelector('#tabla-nomina');
    const leer = (r) => {
      const tr = tabla.querySelector(`tr[data-emp="${r.empleado_id}"]`);
      if (!tr || !editable) return r;
      const x = { ...r };
      CAPTURA.forEach(([k]) => { x[k] = tr.querySelector(`[name=${k}]`).value; });
      x.tarjeta_manual = tr.querySelector('[name=tarjeta_manual]').value;
      return x;
    };
    const recalcular = () => {
      const tot = { percepciones: 0, deducciones: 0, neto: 0, tarjeta: 0, efectivo: 0, abonos: 0 }, porGrupo = {};
      renglones.forEach((r) => {
        const x = leer(r), c = calcular(x, global), tr = tabla.querySelector(`tr[data-emp="${r.empleado_id}"]`);
        ['percepciones', 'deducciones', 'neto', 'efectivo'].forEach((k) => { tr.querySelector(`[data-c=${k}]`).textContent = pesos(c[k]); });
        const tj = tr.querySelector('[data-c=tarjeta]');
        if (tj.tagName === 'INPUT') tj.placeholder = pesos(c.tarjeta); else tj.textContent = c.tarjeta ? pesos(c.tarjeta) : '—';
        tr.classList.toggle('fila-error', c.efectivo < 0);
        const abono = tr.querySelector('[name=abono_prestamo]');
        if (abono) abono.classList.toggle('campo-error', num(abono.value) > saldoDe(r.empleado_id) + 0.001);
        const g = (porGrupo[r.grupo] ||= { percepciones: 0, deducciones: 0, neto: 0, tarjeta: 0, efectivo: 0 });
        ['percepciones', 'deducciones', 'neto', 'tarjeta', 'efectivo'].forEach((k) => { g[k] += c[k]; tot[k] += c[k]; });
        tot.abonos += num(x.abono_prestamo);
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
        <div class="kpi"><span>Abonos a préstamos</span><b>${pesos(tot.abonos)}</b></div>
        ${negativos ? `<div class="kpi kpi-alerta"><span>Efectivo negativo</span><b>${negativos}</b><small>la tarjeta es mayor que el neto</small></div>` : ''}`;
      return { tot, negativos };
    };
    const filtrar = () => {
      const g = zs.querySelector('#nom-grupo').value, b = zs.querySelector('#nom-buscar').value.trim().toLowerCase();
      renglones.forEach((r) => {
        const ver = (!g || r.grupo === g) && (!b || r.nombre.toLowerCase().includes(b) || String(r.numero) === b);
        tabla.querySelector(`tr[data-emp="${r.empleado_id}"]`).classList.toggle('oculto', !ver);
      });
      tabla.querySelectorAll('[data-grupo-fila], [data-subtotal]').forEach((e) => {
        const nombre = e.dataset.grupoFila ?? e.dataset.subtotal;
        e.classList.toggle('oculto', !renglones.some((r) => r.grupo === nombre && !tabla.querySelector(`tr[data-emp="${r.empleado_id}"]`).classList.contains('oculto')));
      });
    };
    zs.querySelector('#nom-grupo').addEventListener('change', filtrar);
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
    zs.querySelector('#btn-sobres').addEventListener('click', () => imprimir(sobres(nom, datos(), prestamos, ctx.config)));
    zs.querySelector('#btn-firmas').addEventListener('click', () => imprimir(firmas(nom, datos())));
  }

  function fila(r, editable, saldo) {
    const celda = ([k, , paso]) => {
      const v = r[k] ?? '';
      if (!editable) return `<td class="${paso ? 'num' : ''}">${paso ? (num(v) ? (k.endsWith('extras') || k.startsWith('abono') || k === 'infonavit' || k === 'otros_descuentos' ? pesos(v) : num(v)) : '') : esc(v)}</td>`;
      return paso ? `<td><input type="number" class="celda-num" name="${k}" min="0" step="${paso}" value="${num(v) || ''}" aria-label="${k}"></td>`
        : `<td><input name="${k}" class="celda-texto" maxlength="120" value="${esc(v)}" aria-label="${k}"></td>`;
    };
    return `<tr data-emp="${r.empleado_id}"><td>${r.numero ?? ''}</td>
      <td class="nomina-nombre">${esc(r.nombre)}<small>${esc(r.puesto || '')}${r.puesto ? ' · ' : ''}${esc(textoFiscal(r, null))}${saldo ? ` · debe ${pesos(saldo)}` : ''}</small></td>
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
    Grupo: r.grupo, 'No.': r.numero, Nombre: r.nombre, Puesto: r.puesto || '', Sueldo: num(r.salario_semanal), Diario: Math.round(num(r.salario_semanal) / 7 * 100) / 100,
    'Faltas (días)': num(r.faltas), 'Desc. faltas': r.faltasImporte, 'Días extra': num(r.dias_extra), Domingos: num(r.domingos), Cargadas: num(r.cargadas),
    Encerradas: num(r.encerradas), 'Otros extras': num(r.otros_extras), Concepto: r.concepto || '', Percepciones: r.percepciones,
    'Abono préstamo': num(r.abono_prestamo), Infonavit: num(r.infonavit), 'Otros descuentos': num(r.otros_descuentos), Motivo: r.motivo_descuento || '',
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
  const tarjeta = orden.filter((r) => r.tarjeta > 0).map((r) => ({ 'No.': r.numero, Nombre: r.nombre, Grupo: r.grupo, Tarjeta: r.tarjeta }));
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
function imprimir(html) {
  let caja = document.getElementById('zona-impresion');
  if (!caja) { caja = document.createElement('div'); caja.id = 'zona-impresion'; document.body.appendChild(caja); }
  caja.innerHTML = html;
  document.body.classList.add('imprimiendo');
  const fin = () => { document.body.classList.remove('imprimiendo'); caja.innerHTML = ''; window.removeEventListener('afterprint', fin); };
  window.addEventListener('afterprint', fin);
  window.print();
  setTimeout(fin, 1000);
}

function sobres(nom, filas, prestamos, config) {
  const den = config?.denominaciones?.length ? config.denominaciones : [200, 100, 50, 20, 10, 5, 1];
  const titulo = `Semana ${nom.semana} · ${fechaCorta(nom.fecha_inicio)} al ${fmt.fecha(nom.fecha_fin)}`;
  const saldo = (id) => prestamos.filter((p) => p.empleado_id === id).reduce((s, p) => s + num(p.saldo), 0);
  const lin = (t, v, menos = false) => (num(v) ? `<tr><td>${t}</td><td class="num">${menos ? '−' : ''}${pesos(v)}</td></tr>` : '');
  const orden = [...filas].sort((a, b) => (a.grupo_orden ?? 0) - (b.grupo_orden ?? 0) || (a.numero ?? 0) - (b.numero ?? 0));
  return `<div class="sobres">${orden.map((r) => `<div class="sobre">
    <p class="sobre-titulo">Pecuaria Real Victoria · Nómina ${esc(titulo)}${nom.estado === 'aplicada' ? '' : ' · BORRADOR'}</p>
    <p class="sobre-nombre">${r.numero ?? ''} · ${esc(r.nombre)}</p><p class="sobre-grupo">${esc(r.grupo)}${r.puesto ? ` · ${esc(r.puesto)}` : ''}</p>
    <table><tbody>
      ${lin('Sueldo', r.salario_semanal)}${lin(`Extras${r.concepto ? ` (${esc(r.concepto)})` : ''}`, r.extras)}
      ${lin(`Faltas (${num(r.faltas)} día${num(r.faltas) === 1 ? '' : 's'})`, r.faltasImporte, true)}
      ${lin(`Abono préstamo${saldo(r.empleado_id) ? ` (resta ${pesos(Math.max(0, saldo(r.empleado_id) - (nom.estado === 'aplicada' ? 0 : num(r.abono_prestamo))))})` : ''}`, r.abono_prestamo, true)}
      ${lin('Infonavit', r.infonavit, true)}${lin(`Otros descuentos${r.motivo_descuento ? ` (${esc(r.motivo_descuento)})` : ''}`, r.otros_descuentos, true)}
      <tr class="sobre-neto"><td>Neto</td><td class="num">${pesos(r.neto)}</td></tr>
      ${lin('Depositado en tarjeta', r.tarjeta, true)}
      <tr class="sobre-efectivo"><td>EFECTIVO EN SOBRE</td><td class="num">${pesos(r.efectivo)}</td></tr>
    </tbody></table>
    <p class="sobre-billetes">${billetes(r.efectivo, den).filter(([, c]) => c).map(([d, c]) => `${c} × $${d}`).join(' · ') || '—'}</p>
    <p class="sobre-firma">Recibí: ______________________________</p></div>`).join('')}</div>`;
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
