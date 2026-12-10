// Compras → pagos y egresos (lo que sale de cada cuenta) y la revisión del dueño (galería de comprobantes).
import { api } from './api.js';
import { campoSitio, enlazarSitio } from './sitios.js';
import { esc, fmt, hoy, aviso, cargando, errorEn } from './ui.js';
import { normalizar } from './materias.js';
import { AREAS } from './almacen_comun.js';
import { FORMAS, dinero, diasSinPagar } from './compras.js';

let pendiente = null;   // pago preparado desde Compras / Por pagar / Familia
export function prepararPago(p) { pendiente = p; }

const opciones = (lista, valor, vacio = '') => `${vacio ? `<option value="">${esc(vacio)}</option>` : ''}${lista.map(([v, n]) => `<option value="${esc(v)}" ${String(v) === String(valor ?? '') ? 'selected' : ''}>${esc(n)}</option>`).join('')}`;

export function seccionPagos(zona, ctx, sigue) {
  zona.innerHTML = `${ctx.puede ? '<div id="zona-form-pago"></div>' : ''}
    <h2>Pagos y egresos</h2>
    <form class="filtros" id="filtros-pagos"><label>Desde<input type="date" name="desde" value="${hoy(-30)}"></label><label>Hasta<input type="date" name="hasta" value="${hoy()}"></label>
      <label>Cuenta<select name="cuenta">${opciones(ctx.cuentas.map((c) => [c.id, c.nombre]), '', 'Todas')}</select></label></form>
    <div id="lista-pagos"></div>`;
  const zf = zona.querySelector('#zona-form-pago'), zl = zona.querySelector('#lista-pagos'), f = zona.querySelector('#filtros-pagos');
  const nuevo = (previo = null) => zf && formularioPago(zf, ctx, previo, () => { nuevo(); cargar(); });
  const cargar = async () => {
    cargando(zl);
    try {
      const filas = await api.egresos({ desde: f.desde.value, hasta: f.hasta.value, cuenta: f.cuenta.value || null });
      if (!sigue()) return;
      zl.innerHTML = filas.length ? `<p class="nota">${filas.length} pagos · ${fmt.dinero(filas.filter((x) => x.moneda === 'MXN').reduce((s, x) => s + Number(x.monto), 0))}</p>
        <div class="tabla-scroll"><table id="tabla-pagos"><thead><tr><th>Fecha</th><th>Cuenta</th><th>A quién / qué</th><th class="num">Monto</th><th>Nota</th><th>Revisión</th><th></th></tr></thead>
        <tbody>${filas.map((x) => `<tr><td>${fmt.fecha(x.fecha)}<small>${esc(x.forma)}${x.referencia ? ` · ${esc(x.referencia)}` : ''}</small></td>
          <td>${esc(x.cuenta)}<small>${esc(x.razon_social || '')}</small></td>
          <td>${esc(x.proveedor || x.beneficiario || x.categoria || '—')}<small>${esc([x.aplicado_a, x.monto - x.aplicado > 0.005 ? x.categoria : '', x.familiar, x.granja].filter(Boolean).join(' · '))}</small></td>
          <td class="num">${dinero(x.monto, x.moneda)}</td><td>${x.comprobantes?.length ? `<span class="estado estado-pagada">${x.comprobantes.length} foto${x.comprobantes.length > 1 ? 's' : ''}</span>` : '<span class="estado estado-pendiente">Sin foto</span>'}</td>
          <td>${x.revisado ? '<span class="estado estado-pagada">Revisado</span>' : x.duda ? `<span class="estado estado-pendiente">Con duda</span><small>${esc(x.comentario_revision || '')}</small>` : '<span class="estado">Sin revisar</span>'}</td>
          <td class="acciones">${ctx.puede ? `<button type="button" class="boton boton-chico" data-editar="${x.id}">Editar</button>
            <button type="button" class="boton boton-chico boton-peligro" data-eliminar="${x.id}">Eliminar</button>` : ''}</td></tr>`).join('')}</tbody></table></div>`
        : '<p class="vacio">Sin pagos en estas fechas.</p>';
      zl.querySelectorAll('[data-editar]').forEach((b) => { b.onclick = async () => {
        const x = filas.find((y) => y.id === Number(b.dataset.editar));
        const apl = await api.aplicacionesEgreso(x.id);
        nuevo({ egreso: x, aplicaciones: apl.map((a) => ({ ...a, monto: Number(a.monto) })) });
        zf.scrollIntoView({ behavior: 'smooth' });
      }; });
      zl.querySelectorAll('[data-eliminar]').forEach((b) => { b.onclick = async () => {
        if (b.dataset.seguro !== '1') { b.dataset.seguro = '1'; b.textContent = '¿Seguro?'; return; }
        try { await api.eliminarEgreso(Number(b.dataset.eliminar)); aviso('Pago eliminado.'); cargar(); } catch (e) { aviso(e.message, 'error'); }
      }; });
    } catch (e) { if (sigue()) errorEn(zl, e); }
  };
  f.addEventListener('change', cargar);
  const p = pendiente; pendiente = null;
  nuevo(p ? { preparado: p } : null); cargar();
}

// previo: {egreso, aplicaciones} para editar, o {preparado} desde Por pagar.
function formularioPago(zona, ctx, previo, alGuardar) {
  const e = previo?.egreso || {}, prep = previo?.preparado || {};
  const aplicPrevias = previo?.aplicaciones || prep.aplicaciones || [];
  const provInicial = e.proveedor || prep.proveedor || '';
  zona.innerHTML = `<form class="formulario tarjeta" id="form-pago"><h2>${e.id ? `Pago #${e.id}` : 'Registrar pago o egreso'}</h2>
    <div class="rejilla">
      <label>Fecha<input type="date" name="fecha" value="${e.fecha || hoy()}" max="${hoy()}" required></label>
      <label class="ancho2">De qué cuenta salió<select name="cuenta_id" required>${opciones(ctx.cuentas.map((c) => [c.id, `${c.nombre}${c.moneda === 'USD' ? ' (USD)' : ''}${ctx.empresas.find((x) => x.id === c.empresa_factura_id) ? ` · ${ctx.empresas.find((x) => x.id === c.empresa_factura_id).nombre}` : ''}`]),
        e.cuenta_id || ctx.cuentas.find((c) => c.moneda === (prep.moneda || 'MXN') && c.tipo === 'banco')?.id, 'Elige…')}</select>
        <small class="ayuda">¿No está? <a href="#/compras/cuentas">Agrégala en Cuentas</a></small></label>
      <label>Monto<input type="number" name="monto" step="0.01" min="0.01" value="${e.monto ?? ''}" required></label>
      <label>Forma<select name="forma">${opciones(FORMAS, e.forma || 'transferencia')}</select></label>
      <label>Referencia<input name="referencia" value="${esc(e.referencia || '')}" placeholder="Folio, cheque…"></label>
      <label class="ancho2">Proveedor <small>(si es a un proveedor)</small><input name="proveedor" list="dl-prov-pago" value="${esc(provInicial)}"></label>
    </div><datalist id="dl-prov-pago">${ctx.proveedores.map((p) => `<option value="${esc(p.nombre)}">`).join('')}</datalist>
    <div id="aplicar-a"></div>
    <fieldset class="margen-arriba" id="gasto-suelto"><legend>Lo que no es de compras <small>(nómina, luz, impuestos, familia…)</small></legend>
      <div class="rejilla">
        <label>Categoría<select name="categoria_egreso_id">${opciones(ctx.categorias.map((c) => [c.id, c.nombre]), e.categoria_egreso_id || prep.categoria_egreso_id, 'Elige…')}</select></label>
        <label>Granja<select name="granja_id">${opciones(ctx.granjas.map((g) => [g.id, g.nombre]), e.granja_id, 'General (se prorratea)')}</select></label>
        <label>Área<select name="area">${opciones(AREAS, e.area || '')}</select></label>
        ${campoSitio(e.sitio || '')}
        <label class="d-familia">Hermano<select name="familiar_id">${opciones(ctx.familiares.map((x) => [x.id, x.nombre]), e.familiar_id, 'Toda la familia (se reparte)')}</select></label>
        <label class="ancho2">A quién se pagó<input name="beneficiario" value="${esc(e.beneficiario || '')}" placeholder="Ej. CFE, SAT, nómina semana 49"></label>
      </div></fieldset>
    <label class="ancho-total margen-arriba">Foto de la nota o comprobante <small>(la ve el dueño en su revisión)</small><input type="file" name="comprobantes" accept="image/*,application/pdf" multiple></label>
    ${e.comprobantes?.length ? `<p class="nota">Ya tiene ${e.comprobantes.length} comprobante(s); los nuevos se agregan.</p>` : ''}
    <label class="ancho-total">Notas<input name="notas" value="${esc(e.notas || '')}"></label>
    <p class="nota" id="resumen-pago"></p>
    <button class="boton boton-primario" type="submit">${e.id ? 'Guardar cambios' : 'Registrar pago'}</button>
    ${e.id || prep.aplicaciones ? '<button class="boton" type="button" data-cancelar>Cancelar</button>' : ''}</form>`;
  const f = zona.querySelector('form'), za = f.querySelector('#aplicar-a');
  enlazarSitio(f);
  if (e.id && e.area === 'cerdos' && e.sitio === undefined) api.sitioDe('egresos', e.id).then((s) => { f.sitio.value = s; }).catch(() => {});
  let pendientes = [];
  const familia = ctx.categorias.find((c) => c.nombre === 'Familia');
  const leerAplic = () => [...za.querySelectorAll('[data-aplicar]')].map((i) => {
    const d = i.closest('tr').querySelector('[name=descuento]');
    return { ...JSON.parse(i.dataset.aplicar), monto: Number(i.value || 0), ...(d ? { descuento: Number(d.value || 0) } : {}) };
  }).filter((a) => a.monto > 0);
  const resumen = () => {
    const apl = leerAplic().reduce((s, a) => s + a.monto, 0), monto = Number(f.monto.value || 0);
    const desc = leerAplic().reduce((s, a) => s + (a.descuento || 0), 0);
    f.querySelector('#resumen-pago').innerHTML = monto ? `Aplicado a compras: ${fmt.dinero(apl)}${desc ? ` · descuento por pronto pago ${fmt.dinero(desc)}` : ''}${monto - apl > 0.005 ? ` · <b>${fmt.dinero(monto - apl)} como gasto</b> (necesita categoría)` : ''}${apl > monto + 0.005 ? ' · <span class="dif-menos">lo aplicado es más que el pago</span>' : ''}` : '';
    f.querySelector('#gasto-suelto').classList.toggle('apagado', monto > 0 && monto - apl <= 0.005);
    f.querySelectorAll('.d-familia').forEach((x) => x.classList.toggle('oculto', String(f.categoria_egreso_id.value) !== String(familia?.id)));
  };
  // Lo que se le debe al proveedor: compras, materia prima en bodega y contratos
  const cargarPendientes = async () => {
    const prov = ctx.proveedores.find((p) => normalizar(p.nombre) === normalizar(f.proveedor.value));
    if (!prov) { za.innerHTML = f.proveedor.value ? '<p class="nota">Proveedor nuevo: se da de alta al guardar.</p>' : ''; resumen(); return; }
    const [compras, llegadas] = await Promise.all([api.comprasPorPagar(), api.llegadasPorPagar()]);
    // Al editar, lo que este mismo pago ya tenía aplicado vuelve a estar disponible
    const yaAplicado = previo?.aplicaciones || [];
    const previa = (k, id) => { const a = yaAplicado.find((x) => Number(x[k]) === id); return a ? Number(a.monto || 0) + Number(a.descuento || 0) : 0; };
    pendientes = [
      ...compras.filter((c) => c.proveedor_id === prov.id).map((c) => ({ k: 'compra_id', id: c.id, texto: `Compra #${c.id} · ${fmt.fecha(c.fecha)} · ${c.conceptos || ''}${c.facturas ? ` · Factura ${c.facturas}` : ''}`,
        saldo: Number(c.saldo) + previa('compra_id', c.id), moneda: c.moneda, dias: c.dias_sin_pagar })),
      ...llegadas.filter((l) => l.proveedor_id === prov.id).map((l) => ({ k: 'llegada_id', id: l.llegada_id, texto: `Materia prima · ${l.materia_prima} · llegó ${fmt.fecha(l.fecha)}${l.factura ? ` · Factura ${l.factura}` : ''}`,
        saldo: Number(l.saldo) + previa('llegada_id', l.llegada_id), moneda: 'MXN', dias: l.dias })),
      ...ctx.contratos.filter((k) => k.proveedor_id === prov.id && !k.cerrado).map((k) => ({ k: 'contrato_id', id: k.id, texto: `Contrato · ${k.descripcion} (anticipo o abono)`,
        saldo: Number(k.monto) - Number(k.pagado) + previa('contrato_id', k.id), moneda: k.moneda })),
    ];
    // Lo ya aplicado (al editar) que ya no aparece por estar saldado
    yaAplicado.forEach((a) => {
      const k = a.compra_id ? 'compra_id' : a.llegada_id ? 'llegada_id' : 'contrato_id';
      if (!pendientes.some((p) => p.k === k && p.id === Number(a[k]))) pendientes.push({ k, id: Number(a[k]), texto: `${k === 'compra_id' ? 'Compra' : k === 'llegada_id' ? 'Materia prima' : 'Contrato'} #${a[k]}`, saldo: Number(a.monto), moneda: '' });
    });
    za.innerHTML = pendientes.length ? `<h3>Se aplica a</h3><p class="nota">Se puede pagar en parcialidades: escribe solo lo que se abona ahora; el resto queda como saldo y se abona después.</p>
      <div class="rejilla"><label>Descuento por pronto pago %<input type="number" name="desc_pago_pct" min="0" max="99" step="any" placeholder="0"></label>
        <p class="nota ancho2">Si la factura viene completa y te descuentan por pagar antes, escribe el %: en "Pagar todo" cada compra se liquida pagando menos y el resto queda como descuento.</p></div>
      <div class="tabla-scroll"><table class="tabla-captura" id="tabla-aplicar"><thead><tr><th>Qué se le debe</th><th class="num">Debe</th><th>Días</th><th class="num">Aplicar</th><th class="num">Descuento</th></tr></thead>
      <tbody>${pendientes.map((p) => { const v = aplicPrevias.find((a) => Number(a[p.k]) === p.id)?.monto;
        return `<tr><td>${esc(p.texto)}</td><td class="num">${dinero(p.saldo, p.moneda)}</td><td>${diasSinPagar(p.dias)}</td>
        <td class="num"><input type="number" class="celda-num" step="0.01" min="0" max="${p.saldo}" data-aplicar='${JSON.stringify({ [p.k]: p.id, saldo: p.saldo })}' value="${v || ''}" aria-label="Aplicar a ${esc(p.texto)}"></td>
        <td class="num">${p.k === 'compra_id' ? `<input type="number" class="celda-num" step="0.01" min="0" name="descuento" value="${Number(aplicPrevias.find((a) => Number(a[p.k]) === p.id)?.descuento) || ''}" aria-label="Descuento a ${esc(p.texto)}">` : ''}</td></tr>`; }).join('')}</tbody></table></div>
      <button type="button" class="boton boton-chico" data-todo>Pagar todo lo marcado / repartir el monto</button>`
      : '<p class="nota">Este proveedor no tiene nada pendiente: el pago va como gasto con categoría.</p>';
    if (!f.monto.value && aplicPrevias.length) f.monto.value = aplicPrevias.reduce((s, a) => s + Number(a.monto || 0), 0).toFixed(2) || '';
    resumen();
  };
  f.addEventListener('input', resumen);
  f.addEventListener('change', (ev) => { if (ev.target.name === 'proveedor') cargarPendientes(); resumen(); });
  f.addEventListener('click', (ev) => {
    if (ev.target.closest('[data-cancelar]')) alGuardar();
    if (ev.target.closest('[data-todo]')) {   // reparte el monto en orden (lo más viejo primero) o paga todo si no hay monto
      let resto = Number(f.monto.value || 0);
      const inputs = [...za.querySelectorAll('[data-aplicar]')];
      const pct = Number(f.desc_pago_pct?.value || 0) / 100;
      if (!resto) {
        inputs.forEach((i) => {
          const d = JSON.parse(i.dataset.aplicar), ds = i.closest('tr').querySelector('[name=descuento]');
          if (d.contrato_id) { i.value = ''; return; }   /* los anticipos a contrato se escriben a mano */
          const desc = ds && pct ? Math.round(d.saldo * pct * 100) / 100 : 0;
          i.value = (d.saldo - desc).toFixed(2); if (ds) ds.value = desc ? desc.toFixed(2) : '';
        });
        f.monto.value = inputs.reduce((s, i) => s + Number(i.value), 0).toFixed(2);
      }
      else inputs.forEach((i) => { const s = JSON.parse(i.dataset.aplicar).saldo; const v = Math.min(s, resto); i.value = v > 0 ? v.toFixed(2) : ''; resto -= v; });
      resumen();
    }
  });
  f.addEventListener('submit', async (ev) => {
    ev.preventDefault();
    const boton = f.querySelector('button[type=submit]');
    try {
      const aplicaciones = leerAplic().map(({ saldo, ...a }) => a);
      const prov = ctx.proveedores.find((p) => normalizar(p.nombre) === normalizar(f.proveedor.value));
      boton.disabled = true;
      const id = await api.guardarEgreso({ fecha: f.fecha.value, cuenta_id: f.cuenta_id.value, monto: f.monto.value, forma: f.forma.value, referencia: f.referencia.value,
        proveedor_id: prov?.id ?? null, proveedor_nombre: f.proveedor.value, categoria_egreso_id: f.categoria_egreso_id.value, granja_id: f.granja_id.value,
        area: f.area.value, sitio: f.sitio.value, familiar_id: f.familiar_id.value, beneficiario: f.beneficiario.value, notas: f.notas.value }, aplicaciones, e.id);
      const archivos = [...(f.comprobantes.files || [])];
      if (archivos.length) {
        const rutas = [...(e.comprobantes || [])];
        for (const a of archivos) rutas.push(await api.subirArchivo('comprobantes', 'pagos', a));
        await api.fijarComprobantes(id, rutas);
      }
      if (!prov && f.proveedor.value) ctx.proveedores = await api.proveedoresCompras();
      aviso(e.id ? 'Pago guardado.' : 'Pago registrado.');
      alGuardar();
    } catch (err) { aviso(err.message, 'error'); boton.disabled = false; }
  });
  if (provInicial) cargarPendientes(); else resumen();
}

// ---------- Revisión del dueño ----------
export function seccionRevision(zona, ctx, sigue) {
  zona.innerHTML = `<p class="nota">Solo tú ves esta sección. Los pagos no necesitan autorización: aquí los revisas, marcas los que ya viste y señalas los que te generan duda.</p>
    <form class="filtros" id="filtros-revision"><label>Desde<input type="date" name="desde" value="${hoy(-30)}"></label><label>Hasta<input type="date" name="hasta" value="${hoy()}"></label>
      <label>Ver<select name="ver"><option value="pendientes">Faltan de revisar</option><option value="duda">Con duda</option><option value="todos">Todos</option></select></label></form>
    <div id="contador-revision"></div><div id="galeria-revision" class="galeria-pagos"></div>`;
  const f = zona.querySelector('form'), zc = zona.querySelector('#contador-revision'), zg = zona.querySelector('#galeria-revision');
  let filas = [];
  const contar = () => {
    const rev = filas.filter((x) => x.revisado).length, duda = filas.filter((x) => x.duda).length;
    zc.innerHTML = `<div class="kpis"><div class="kpi"><span>Revisados</span><b>${rev} de ${filas.length}</b><small>faltan ${filas.length - rev}</small></div>
      <div class="kpi ${duda ? 'kpi-alerta' : ''}"><span>Con duda</span><b>${duda}</b></div>
      <div class="kpi"><span>Sin foto de la nota</span><b>${filas.filter((x) => !x.comprobantes?.length).length}</b></div></div>`;
  };
  const pintar = async () => {
    const lista = filas.filter((x) => (f.ver.value === 'pendientes' ? !x.revisado : f.ver.value === 'duda' ? x.duda : true));
    contar();
    if (!lista.length) { zg.innerHTML = '<p class="vacio">Nada que mostrar.</p>'; return; }
    const rutas = lista.flatMap((x) => (x.comprobantes || []));
    const ligas = new Map();
    try { (await api.ligasArchivos('comprobantes', rutas)).forEach((u, i) => ligas.set(rutas[i], u)); } catch (e) { /* sin fotos */ }
    if (!sigue()) return;
    zg.innerHTML = lista.map((x) => `<article class="tarjeta pago-revision ${x.revisado ? 'revisado' : ''} ${x.duda ? 'con-duda' : ''}" data-id="${x.id}">
      <div class="fotos-pago">${x.comprobantes?.length ? x.comprobantes.map((r) => (/\.pdf$/i.test(r) ? `<a href="${ligas.get(r) || '#'}" target="_blank" rel="noopener" class="pdf">PDF</a>`
        : `<a href="${ligas.get(r) || '#'}" target="_blank" rel="noopener"><img src="${ligas.get(r) || ''}" alt="Nota del pago ${x.id}" loading="lazy"></a>`)).join('') : '<div class="sin-foto">Sin foto de la nota</div>'}</div>
      <p class="cifra">${dinero(x.monto, x.moneda)}</p>
      <p>${esc(x.proveedor || x.beneficiario || x.categoria || '—')}<small>${fmt.fecha(x.fecha)} · ${esc(x.cuenta)}${x.razon_social ? ` · ${esc(x.razon_social)}` : ''}</small>
        <small>${esc([x.aplicado_a, x.categoria, x.familiar, x.granja, x.notas].filter(Boolean).join(' · '))}</small><small>Capturó: ${esc(x.capturado_por || '—')}</small></p>
      <label class="casilla"><input type="checkbox" data-revisado ${x.revisado ? 'checked' : ''}> Revisado</label>
      <label class="casilla"><input type="checkbox" data-duda ${x.duda ? 'checked' : ''}> Tengo duda</label>
      <textarea data-comentario rows="2" placeholder="¿Qué duda tienes?" class="${x.duda ? '' : 'oculto'}">${esc(x.comentario_revision || '')}</textarea>
      <button type="button" class="boton boton-chico ${x.duda ? '' : 'oculto'}" data-guardar-duda>Guardar comentario</button></article>`).join('');
    zg.querySelectorAll('.pago-revision').forEach((art) => {
      const x = filas.find((y) => y.id === Number(art.dataset.id));
      const guardar = async () => {
        const rev = art.querySelector('[data-revisado]').checked, duda = art.querySelector('[data-duda]').checked, com = art.querySelector('[data-comentario]').value;
        try { await api.revisarEgreso(x.id, rev, duda, com); Object.assign(x, { revisado: rev, duda, comentario_revision: com }); art.classList.toggle('revisado', rev); art.classList.toggle('con-duda', duda); contar(); }
        catch (e) { aviso(e.message, 'error'); }
      };
      art.querySelector('[data-revisado]').addEventListener('change', guardar);
      art.querySelector('[data-duda]').addEventListener('change', (ev) => {
        art.querySelector('[data-comentario]').classList.toggle('oculto', !ev.target.checked);
        art.querySelector('[data-guardar-duda]').classList.toggle('oculto', !ev.target.checked);
        guardar();
      });
      art.querySelector('[data-guardar-duda]').addEventListener('click', async () => { await guardar(); aviso('Comentario guardado.'); });
    });
  };
  const cargar = async () => {
    cargando(zg);
    try { filas = await api.egresosRevision(f.desde.value, f.hasta.value); if (sigue()) pintar(); } catch (e) { if (sigue()) errorEn(zg, e); }
  };
  f.addEventListener('change', (ev) => (ev.target.name === 'ver' ? pintar() : cargar()));
  cargar();
}
