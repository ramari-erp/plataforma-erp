// Compras → Cuentas: saldo de cada cuenta (saldo inicial + ventas de contado, anticipos y cobros − pagos ± traspasos),
// sus movimientos, traspasos entre cuentas y, para el administrador, saldo inicial, razón social y RFC de cada razón social.
import { api } from './api.js';
import { esc, fmt, hoy, aviso, cargando, errorEn } from './ui.js';
import { sesion } from './sesion.js';
import { dinero } from './compras.js';

export function seccionCuentas(zona, ctx, sigue) {
  const admin = sesion.esAdmin();
  zona.innerHTML = `<div id="saldos-cuentas"></div><div id="movs-cuenta"></div>
    ${ctx.puede ? `<form class="formulario tarjeta margen-arriba" id="form-traspaso"><h3>Traspaso entre cuentas</h3><div class="rejilla">
      <label>Fecha<input type="date" name="fecha" value="${hoy()}" max="${hoy()}"></label>
      <label>De<select name="cuenta_origen_id">${ctx.cuentas.map((c) => `<option value="${c.id}">${esc(c.nombre)}</option>`).join('')}</select></label>
      <label>A<select name="cuenta_destino_id">${ctx.cuentas.map((c) => `<option value="${c.id}">${esc(c.nombre)}</option>`).join('')}</select></label>
      <label>Monto<input type="number" name="monto" step="0.01" min="0.01" required></label>
      <label>Monto que llega <small>(si cambia de moneda)</small><input type="number" name="monto_destino" step="0.01" min="0"></label>
      <label class="ancho2">Notas<input name="notas"></label></div><button class="boton boton-primario" type="submit">Registrar traspaso</button></form>` : ''}
    ${admin ? `<details class="tarjeta margen-arriba"><summary><b>Configurar cuentas y razones sociales</b> (administrador)</summary>
      <p class="nota">El saldo inicial es lo que había en la cuenta en esa fecha; desde ahí se suman y restan los movimientos.</p>
      <div class="tabla-scroll"><table class="tabla-captura" id="tabla-config-cuentas"><thead><tr><th>Cuenta</th><th>Razón social</th><th class="num">Saldo inicial</th><th>A la fecha</th><th></th></tr></thead>
      <tbody>${ctx.cuentas.map((c) => `<tr data-cuenta="${c.id}"><td>${esc(c.nombre)}${c.moneda === 'USD' ? ' (USD)' : ''}</td>
        <td><select name="empresa">${['<option value="">—</option>', ...ctx.empresas.map((e) => `<option value="${e.id}" ${e.id === c.empresa_factura_id ? 'selected' : ''}>${esc(e.nombre)}</option>`)].join('')}</select></td>
        <td class="num"><input type="number" class="celda-num" name="saldo" step="0.01" aria-label="Saldo inicial de ${esc(c.nombre)}"></td>
        <td><input type="date" name="fecha" aria-label="Fecha del saldo de ${esc(c.nombre)}"></td>
        <td><button type="button" class="boton boton-chico" data-guardar-cuenta>Guardar</button></td></tr>`).join('')}</tbody></table></div>
      <h4>RFC de las razones sociales <small>(para reconocerlas en el XML de las facturas)</small></h4>
      <div class="rejilla">${ctx.empresas.map((e) => `<label>${esc(e.nombre)}<span class="cajas-conos"><input name="rfc" data-empresa="${e.id}" value="${esc(e.rfc || '')}" maxlength="13">
        <button type="button" class="boton boton-chico" data-guardar-rfc="${e.id}">Guardar</button></span></label>`).join('')}</div></details>` : ''}`;
  const zs = zona.querySelector('#saldos-cuentas'), zm = zona.querySelector('#movs-cuenta');
  let saldos = [];
  const movimientos = async (cuenta) => {
    const c = saldos.find((x) => x.cuenta_id === cuenta);
    zm.innerHTML = `<h3 class="margen-arriba">Movimientos de ${esc(c.cuenta)}</h3><div id="lista-movs"></div>`;
    const z = zm.querySelector('#lista-movs');
    cargando(z);
    try {
      const filas = await api.movimientosCuenta(cuenta, hoy(-60), null);
      let saldo = Number(c.saldo) - filas.reduce((s, m) => s + Number(m.entrada) - Number(m.salida), 0);
      z.innerHTML = filas.length ? `<div class="tabla-scroll"><table id="tabla-movs"><thead><tr><th>Fecha</th><th>Concepto</th><th class="num">Entra</th><th class="num">Sale</th><th class="num">Saldo</th></tr></thead>
        <tbody>${filas.map((m) => { saldo += Number(m.entrada) - Number(m.salida); return `<tr><td>${fmt.fecha(m.fecha)}</td><td>${esc(m.concepto)}<small>${esc(m.tipo)} #${m.origen_id}</small></td>
          <td class="num">${Number(m.entrada) ? fmt.dinero(m.entrada) : ''}</td><td class="num">${Number(m.salida) ? fmt.dinero(m.salida) : ''}</td><td class="num">${fmt.dinero(saldo)}</td></tr>`; }).join('')}</tbody></table></div>`
        : '<p class="vacio">Sin movimientos en los últimos 60 días.</p>';
    } catch (e) { errorEn(z, e); }
  };
  const cargar = async () => {
    cargando(zs);
    try {
      saldos = await api.saldosCuentas();
      if (!sigue()) return;
      const porEmpresa = new Map();
      saldos.forEach((s) => { const k = `${s.razon_social || 'Sin razón social'}|${s.moneda}`; porEmpresa.set(k, (porEmpresa.get(k) || 0) + Number(s.saldo)); });
      zs.innerHTML = `<div class="kpis">${[...porEmpresa.entries()].map(([k, v]) => { const [e, m] = k.split('|'); return `<div class="kpi"><span>${esc(e)}</span><b>${dinero(v, m)}</b></div>`; }).join('')}</div>
        <div class="tabla-scroll margen-arriba"><table id="tabla-saldos"><thead><tr><th>Cuenta</th><th>Razón social</th><th class="num">Saldo inicial</th><th class="num">Entró</th><th class="num">Salió</th><th class="num">Saldo</th><th></th></tr></thead>
        <tbody>${saldos.map((s) => `<tr><td>${esc(s.cuenta)}<small>${esc(s.banco || s.tipo)}${s.ultimo_movimiento ? ` · último ${fmt.fecha(s.ultimo_movimiento)}` : ''}</small></td><td>${esc(s.razon_social || '—')}</td>
          <td class="num">${dinero(s.saldo_inicial, s.moneda)}${s.fecha_saldo ? `<small>al ${fmt.fecha(s.fecha_saldo)}</small>` : '<small class="dif-menos">sin saldo inicial</small>'}</td>
          <td class="num">${dinero(s.entradas, s.moneda)}</td><td class="num">${dinero(s.salidas, s.moneda)}</td><td class="num"><b class="${s.saldo < 0 ? 'dif-menos' : ''}">${dinero(s.saldo, s.moneda)}</b></td>
          <td><button type="button" class="boton boton-chico" data-movs="${s.cuenta_id}">Movimientos</button></td></tr>`).join('')}</tbody></table></div>
        <p class="nota">Entra: ventas de contado, anticipos y cobros a clientes depositados en la cuenta, y traspasos. Sale: pagos y egresos, y traspasos.</p>`;
      zs.querySelectorAll('[data-movs]').forEach((b) => { b.onclick = () => movimientos(Number(b.dataset.movs)); });
      zona.querySelectorAll('#tabla-config-cuentas tr[data-cuenta]').forEach((tr) => {
        const s = saldos.find((x) => x.cuenta_id === Number(tr.dataset.cuenta));
        if (s) { tr.querySelector('[name=saldo]').value = s.saldo_inicial ?? ''; tr.querySelector('[name=fecha]').value = s.fecha_saldo || ''; }
      });
    } catch (e) { if (sigue()) errorEn(zs, e); }
  };
  zona.querySelector('#form-traspaso')?.addEventListener('submit', async (ev) => {
    ev.preventDefault();
    const f = ev.target;
    try {
      await api.guardarTraspaso({ fecha: f.fecha.value, cuenta_origen_id: f.cuenta_origen_id.value, cuenta_destino_id: f.cuenta_destino_id.value,
        monto: f.monto.value, monto_destino: f.monto_destino.value, notas: f.notas.value });
      aviso('Traspaso registrado.'); f.reset(); cargar();
    } catch (e) { aviso(e.message, 'error'); }
  });
  zona.querySelectorAll('[data-guardar-cuenta]').forEach((b) => { b.onclick = async () => {
    const tr = b.closest('tr');
    try {
      await api.configurarCuenta(Number(tr.dataset.cuenta), Number(tr.querySelector('[name=saldo]').value || 0), tr.querySelector('[name=fecha]').value, tr.querySelector('[name=empresa]').value);
      aviso('Cuenta guardada.'); cargar();
    } catch (e) { aviso(e.message, 'error'); }
  }; });
  zona.querySelectorAll('[data-guardar-rfc]').forEach((b) => { b.onclick = async () => {
    try { await api.guardarRfcEmpresa(Number(b.dataset.guardarRfc), zona.querySelector(`[data-empresa="${b.dataset.guardarRfc}"]`).value); aviso('RFC guardado.'); }
    catch (e) { aviso(e.message, 'error'); }
  }; });
  cargar();
}
