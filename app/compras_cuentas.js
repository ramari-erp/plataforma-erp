// Compras → Cuentas: saldo de cada cuenta (saldo inicial + ventas de contado, anticipos y cobros − pagos ± traspasos),
// sus movimientos, traspasos entre cuentas, alta y edición de cuentas (banco, número, razón social, moneda) y, para el
// administrador, saldo inicial, activar/desactivar y RFC de cada razón social.
import { api } from './api.js';
import { esc, fmt, hoy, aviso, cargando, errorEn } from './ui.js';
import { sesion } from './sesion.js';
import { dinero } from './compras.js';

const BANCOS = ['BBVA', 'BANORTE', 'SANTANDER', 'BANAMEX', 'HSBC', 'SCOTIABANK', 'BANBAJÍO', 'INBURSA', 'BANREGIO', 'AFIRME', 'MONEX', 'BANCO AZTECA', 'BANCOPPEL'];

export async function seccionCuentas(zona, ctx, sigue) {
  const admin = sesion.esAdmin();
  let todas = ctx.cuentas;
  if (ctx.puede || admin) {
    cargando(zona);
    try { todas = await api.cuentasBancarias(); } catch (e) { errorEn(zona, e); return; }
    if (!sigue()) return;
  }
  const recargar = async (abrir = true) => {   // vuelve a pintar todo con las cuentas al día
    const cuentas = await api.cuentasBancarias();
    ctx.cuentas = cuentas.filter((c) => c.activa !== false);
    if (sigue()) seccionCuentas(zona, { ...ctx, abrirCuentas: abrir }, sigue);
  };
  zona.innerHTML = `<div id="saldos-cuentas"></div><div id="movs-cuenta"></div>
    ${ctx.puede ? `<form class="formulario tarjeta margen-arriba" id="form-traspaso"><h3>Traspaso entre cuentas</h3><div class="rejilla">
      <label>Fecha<input type="date" name="fecha" value="${hoy()}" max="${hoy()}"></label>
      <label>De<select name="cuenta_origen_id">${ctx.cuentas.map((c) => `<option value="${c.id}">${esc(c.nombre)}</option>`).join('')}</select></label>
      <label>A<select name="cuenta_destino_id">${ctx.cuentas.map((c) => `<option value="${c.id}">${esc(c.nombre)}</option>`).join('')}</select></label>
      <label>Monto<input type="number" name="monto" step="0.01" min="0.01" required></label>
      <label>Monto que llega <small>(si cambia de moneda)</small><input type="number" name="monto_destino" step="0.01" min="0"></label>
      <label class="ancho2">Notas<input name="notas"></label></div><button class="boton boton-primario" type="submit">Registrar traspaso</button></form>` : ''}
    ${ctx.puede || admin ? `<details class="tarjeta margen-arriba" id="admin-cuentas" ${ctx.abrirCuentas ? 'open' : ''}><summary><b>Cuentas de banco</b> · agregar o corregir</summary>
      <p class="nota">Cada cuenta es de una razón social y de una moneda. ${admin ? 'El saldo inicial es lo que había en la cuenta en esa fecha; desde ahí se suman y restan los movimientos.' : 'El saldo inicial lo pone el administrador.'}</p>
      <form class="formulario" id="form-cuenta-nueva"><h3>Agregar cuenta</h3><div class="rejilla">
        <label>Tipo<select name="tipo"><option value="banco">Cuenta de banco</option><option value="caja">Caja (efectivo)</option></select></label>
        <label>Banco<input name="banco" list="dl-bancos" maxlength="40" placeholder="BBVA, Banorte, Santander…"></label>
        <label>Número de cuenta<input name="numero" maxlength="20" inputmode="numeric"></label>
        <label>CLABE <small>(18 dígitos)</small><input name="clabe" maxlength="22" inputmode="numeric"></label>
        <label>Razón social<select name="empresa_factura_id"><option value="">Elige…</option>${ctx.empresas.map((e) => `<option value="${e.id}">${esc(e.nombre)}</option>`).join('')}</select></label>
        <label>Moneda<select name="moneda"><option value="MXN">Pesos (MXN)</option><option value="USD">Dólares (USD)</option></select></label>
        <label>Nombre corto <small>(opcional)</small><input name="nombre" maxlength="60" placeholder="Se arma solo"></label>
        ${admin ? `<label>Saldo inicial<input type="number" name="saldo" step="0.01"></label><label>A la fecha<input type="date" name="fecha_saldo" max="${hoy()}"></label>` : ''}
      </div><button class="boton boton-primario" type="submit">Agregar cuenta</button></form>
      <datalist id="dl-bancos">${BANCOS.map((b) => `<option value="${b}">`).join('')}</datalist>
      <h3 class="margen-arriba">Cuentas registradas</h3>
      <div class="tabla-scroll"><table class="tabla-captura" id="tabla-config-cuentas"><thead><tr><th>Cuenta</th><th>Banco</th><th>Número de cuenta</th><th>CLABE</th><th>Razón social</th><th>Moneda</th>
        ${admin ? '<th class="num">Saldo inicial</th><th>A la fecha</th><th>Activa</th>' : ''}<th></th></tr></thead>
      <tbody>${todas.map((c) => `<tr data-cuenta="${c.id}" class="${c.activa === false ? 'fila-inactiva' : ''}">
        <td><input name="nombre" value="${esc(c.nombre)}" aria-label="Nombre de la cuenta"><small>${c.tipo === 'caja' ? 'Caja' : 'Banco'}</small></td>
        <td><input name="banco" class="celda-corta" list="dl-bancos" value="${esc(c.banco || '')}" aria-label="Banco de ${esc(c.nombre)}"></td>
        <td><input name="numero" class="celda-corta" value="${esc(c.numero || '')}" aria-label="Número de ${esc(c.nombre)}"></td>
        <td><input name="clabe" class="celda-clabe" value="${esc(c.clabe || '')}" inputmode="numeric" aria-label="CLABE de ${esc(c.nombre)}"></td>
        <td><select name="empresa" aria-label="Razón social de ${esc(c.nombre)}">${['<option value="">—</option>', ...ctx.empresas.map((e) => `<option value="${e.id}" ${e.id === c.empresa_factura_id ? 'selected' : ''}>${esc(e.nombre)}</option>`)].join('')}</select></td>
        <td><select name="moneda" aria-label="Moneda de ${esc(c.nombre)}"><option value="MXN" ${c.moneda === 'MXN' ? 'selected' : ''}>Pesos</option><option value="USD" ${c.moneda === 'USD' ? 'selected' : ''}>Dólares</option></select></td>
        ${admin ? `<td class="num"><input type="number" class="celda-num" name="saldo" step="0.01" aria-label="Saldo inicial de ${esc(c.nombre)}"></td>
          <td><input type="date" name="fecha" aria-label="Fecha del saldo de ${esc(c.nombre)}"></td>
          <td><label class="casilla"><input type="checkbox" name="activa" ${c.activa === false ? '' : 'checked'}> Sí</label></td>` : ''}
        <td><button type="button" class="boton boton-chico" data-guardar-cuenta>Guardar</button></td></tr>`).join('')}</tbody></table></div>
      ${admin ? `<h4>RFC de las razones sociales <small>(para reconocerlas en el XML de las facturas)</small></h4>
      <div class="rejilla">${ctx.empresas.map((e) => `<label>${esc(e.nombre)}<span class="cajas-conos"><input name="rfc" data-empresa="${e.id}" value="${esc(e.rfc || '')}" maxlength="13">
        <button type="button" class="boton boton-chico" data-guardar-rfc="${e.id}">Guardar</button></span></label>`).join('')}</div>` : ''}</details>` : ''}`;
  const numCuenta = (id) => { const n = todas.find((c) => c.id === id)?.numero; return n ? ` · cta. ${esc(n)}` : ''; };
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
        <tbody>${saldos.map((s) => `<tr><td>${esc(s.cuenta)}<small>${esc(s.banco || s.tipo)}${numCuenta(s.cuenta_id)}${s.ultimo_movimiento ? ` · último ${fmt.fecha(s.ultimo_movimiento)}` : ''}</small></td><td>${esc(s.razon_social || '—')}</td>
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
    const tr = b.closest('tr'), v = (n) => tr.querySelector(`[name=${n}]`);
    const c = todas.find((x) => x.id === Number(tr.dataset.cuenta));
    b.disabled = true;
    try {
      const datos = { nombre: v('nombre').value, tipo: c.tipo, banco: v('banco').value, numero: v('numero').value, clabe: v('clabe').value, empresa_factura_id: v('empresa').value, moneda: v('moneda').value };
      if (admin) datos.activa = v('activa').checked;
      await api.guardarCuentaBancaria(datos, c.id);
      if (admin && (v('saldo').value !== '' || v('fecha').value)) await api.configurarCuenta(c.id, Number(v('saldo').value || 0), v('fecha').value, v('empresa').value);
      aviso('Cuenta guardada.'); await recargar();
    } catch (e) { aviso(e.message, 'error'); b.disabled = false; }
  }; });
  zona.querySelector('#form-cuenta-nueva')?.addEventListener('submit', async (ev) => {
    ev.preventDefault();
    const f = ev.target, boton = f.querySelector('button[type=submit]');
    if (f.tipo.value === 'banco' && !f.banco.value.trim()) return aviso('Escribe el banco.', 'error');
    if (f.tipo.value === 'banco' && !f.empresa_factura_id.value) return aviso('Elige la razón social de la cuenta.', 'error');
    boton.disabled = true;
    try {
      const id = await api.guardarCuentaBancaria({ tipo: f.tipo.value, banco: f.banco.value, numero: f.numero.value, clabe: f.clabe.value, empresa_factura_id: f.empresa_factura_id.value,
        moneda: f.moneda.value, nombre: f.nombre.value });
      if (admin && f.saldo.value !== '') await api.configurarCuenta(id, Number(f.saldo.value), f.fecha_saldo.value || hoy(), f.empresa_factura_id.value);
      aviso('Cuenta agregada.'); await recargar();
    } catch (e) { aviso(e.message, 'error'); boton.disabled = false; }
  });
  zona.querySelectorAll('[data-guardar-rfc]').forEach((b) => { b.onclick = async () => {
    try { await api.guardarRfcEmpresa(Number(b.dataset.guardarRfc), zona.querySelector(`[data-empresa="${b.dataset.guardarRfc}"]`).value); aviso('RFC guardado.'); }
    catch (e) { aviso(e.message, 'error'); }
  }; });
  cargar();
}
