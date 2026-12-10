// Aves → Registro diario: por caseta (o granja completa), mortalidad y huevo por calidad; tabla del mes como el Excel.
import { api } from './api.js';
import { esc, hoy, aviso, cargando, errorEn } from './ui.js';
import { n0, n1, n2, CALIDADES, PIEZAS_CAJA, empaque, partirPiezas, diaCorto, masDias, opcionesGranjas } from './aves.js';

const valor = (inp) => (inp.value === '' ? null : Number(inp.value));

export function pestanaRegistro(zona, ctx, sigue) {
  const params = new URLSearchParams(location.hash.split('?')[1] || '');
  const g0 = ctx.granjas.find((g) => String(g.id) === params.get('granja')) || ctx.granjas.find((g) => !g.crianza) || ctx.granjas[0];
  zona.innerHTML = `
    <form class="filtros" id="filtros-registro">
      <label>Granja<select name="granja">${opcionesGranjas(ctx.granjas, g0.id)}</select></label>
      <label>Día<input type="date" name="fecha" value="${params.get('fecha') || hoy()}" max="${hoy()}"></label>
    </form>
    <div id="captura-dia"></div>
    <h2>Registro del mes</h2>
    <div id="tabla-mes"></div>`;
  const f = zona.querySelector('form'), cap = zona.querySelector('#captura-dia'), mes = zona.querySelector('#tabla-mes');
  const granja = () => ctx.granjas.find((g) => String(g.id) === f.granja.value);
  let tolvas = null;   // catálogo de tolvas (se carga una vez)

  const cargarDia = async () => {
    cargando(cap);
    try {
      const g = granja(), fecha = f.fecha.value;
      const [inv, previos, bodega, lecturas, todas] = await Promise.all([api.avesInventario(), api.avesDiario({ granja: g.id, desde: masDias(fecha, -8), hasta: fecha }),
        g.crianza ? [] : api.conteosBodega(g.id, fecha), api.lecturasTolvas(g.id, fecha), tolvas || api.tolvas()]);
      tolvas = todas;
      if (!sigue()) return;
      const deLaGranja = g.casetas.flatMap((c) => tolvas.filter((t) => t.caseta_id === c.id && t.activa !== false).map((t) => ({ ...t, caseta: c.nombre })));
      pintarDia(cap, ctx, g, fecha, inv.filter((x) => x.granja_id === g.id), previos, () => { cargarDia(); cargarMes(); },
        { bodega, lecturas, tolvas: deLaGranja });
    } catch (e) { if (sigue()) errorEn(cap, e); }
  };
  const cargarMes = async () => {
    cargando(mes);
    try {
      const fecha = f.fecha.value, desde = `${fecha.slice(0, 7)}-01`;
      const hasta = masDias(`${fecha.slice(0, 7)}-28`, 4).slice(0, 7) + '-01';
      const filas = (await api.avesGranjaDia(desde, masDias(hasta, -1))).filter((x) => x.granja_id === granja().id);
      if (!sigue()) return;
      tablaMes(mes, granja(), filas, (d) => { f.fecha.value = d; cargarDia(); cap.scrollIntoView({ behavior: 'smooth' }); });
    } catch (e) { if (sigue()) errorEn(mes, e); }
  };
  f.addEventListener('change', () => {
    cargarDia(); cargarMes();
  });
  cargarDia(); cargarMes();
}

function pintarDia(cap, ctx, g, fecha, inv, previos, recargar, { bodega = [], lecturas = [], tolvas = [] } = {}) {
  const delDia = previos.filter((x) => x.fecha === fecha);
  const general = inv.find((x) => !x.caseta_id);
  const conCaseta = inv.filter((x) => x.caseta_id && x.aves > 0);
  const porCaseta = delDia.some((x) => x.caseta_id) || (conCaseta.length > 0 && !delDia.some((x) => !x.caseta_id));
  const unidades = porCaseta
    ? g.casetas.filter((c) => conCaseta.some((x) => x.caseta_id === c.id) || delDia.some((x) => x.caseta_id === c.id))
        .map((c, i) => ({ i, caseta_id: c.id, nombre: c.nombre, aves: inv.find((x) => x.caseta_id === c.id)?.aves ?? 0 }))
    : [{ i: 0, caseta_id: null, nombre: 'Granja completa', aves: general?.aves ?? 0 }];
  const huevo = !g.crianza;
  const prom7 = (u) => {
    const l = previos.filter((x) => x.fecha < fecha && (x.caseta_id ?? null) === u.caseta_id && x.huevos > 0).map((x) => Number(x.postura_pct));
    return l.length ? l.reduce((s, x) => s + x, 0) / l.length : null;
  };
  const yaHay = delDia.length > 0;

  cap.innerHTML = `
    ${!porCaseta && g.casetas.length > 1 && ctx.puedeCapturar ? `<div class="caja caja-info"><p>${esc(g.nombre)} se está capturando como granja completa (así venía el Excel).
      Para capturar cada caseta y ver cuál baja su producción, reparte primero sus aves en las casetas.</p>
      <button type="button" class="boton boton-chico" id="btn-repartir">Repartir aves en casetas</button><div id="zona-reparto"></div></div>` : ''}
    <form id="form-dia" class="formulario">
      <p class="nota">${yaHay ? `Ya hay registro del ${diaCorto(fecha)}: al guardar se corrige.` : `Registro del ${diaCorto(fecha)}.`}
        ${huevo ? 'Huevo de cada calidad como lo anotan en papel: cajas, conos y el resto en huevos sueltos (caja de 360 y cono de 30; jumbo: caja de 240 y cono de 20).' : 'Granja de crianza: mortalidad y peso del ave.'}</p>
      <div class="unidades-dia">${unidades.map((u, i) => {
        const r = delDia.find((x) => (x.caseta_id ?? null) === u.caseta_id) || {};
        const p7 = prom7(u);
        return `<fieldset class="tarjeta unidad-dia" data-i="${i}">
          <legend><b>${esc(u.nombre)}</b> <small>${n0.format(u.aves)} aves${p7 != null ? ` · postura 7 días ${n1.format(p7)} %` : ''}</small></legend>
          <div class="campos-dia">
            <label>Mortalidad<input type="number" name="mortalidad" min="0" step="1" inputmode="numeric" value="${r.mortalidad ?? ''}"></label>
            ${huevo ? `${CALIDADES.map(([k, n]) => { const pt = r[k] == null ? null : partirPiezas(k, r[k]), e = empaque(k);
              return `<label>${n} <small>caja ${e.caja} · cono ${e.cono}</small><span class="cajas-conos tres">
              <input type="number" data-huevo="${k}" data-parte="cajas" min="0" step="1" inputmode="numeric" placeholder="cajas" aria-label="${n}: cajas" value="${pt ? pt.cajas : ''}">
              <input type="number" data-huevo="${k}" data-parte="conos" min="0" step="1" inputmode="numeric" placeholder="conos" aria-label="${n}: conos" value="${pt ? pt.conos : ''}">
              <input type="number" data-huevo="${k}" data-parte="resto" min="0" step="1" inputmode="numeric" placeholder="resto" aria-label="${n}: resto (huevos)" value="${pt ? pt.resto : ''}"></span></label>`; }).join('')}
            <label>Peso huevo (g)<input type="number" name="peso_huevo_g" min="30" max="90" step="0.01" inputmode="decimal" value="${r.peso_huevo_g ?? ''}"></label>`
              : `<label>Peso del ave (g)<input type="number" name="peso_ave_g" min="1" max="4000" step="1" inputmode="numeric" value="${r.peso_ave_g ?? ''}"></label>`}
            <label class="campo-notas">Notas<input name="notas" value="${esc(r.notas || '')}" placeholder="Opcional"></label>
          </div>
          ${huevo ? '<p class="resumen-unidad nota"></p>' : ''}
        </fieldset>`;
      }).join('')}</div>
      ${huevo ? `<fieldset class="tarjeta" id="bodega-dia"><legend><b>Bodega al cierre</b> <small>conteo físico (cajas, conos y resto; jumbo: caja 240 y cono 20)</small></legend>
        <div class="campos-bodega">${CALIDADES.map(([k, n]) => { const pz = bodega.find((x) => x.calidad === k)?.piezas;
          const pt = pz == null ? null : partirPiezas(k, pz);
          return `<label>${n}<span class="cajas-conos tres"><input type="number" min="0" step="1" inputmode="numeric" data-bodega="${k}" data-parte="cajas" placeholder="cajas" aria-label="${n}: cajas" value="${pt ? pt.cajas : ''}">
            <input type="number" min="0" step="1" inputmode="numeric" data-bodega="${k}" data-parte="conos" placeholder="conos" aria-label="${n}: conos" value="${pt ? pt.conos : ''}">
            <input type="number" min="0" step="1" inputmode="numeric" data-bodega="${k}" data-parte="resto" placeholder="resto" aria-label="${n}: resto" value="${pt ? pt.resto : ''}"></span></label>`; }).join('')}</div>
        <p class="nota">Opcional. Con esto se compara lo que hay en bodega contra lo producido y vendido (pestaña Bodega de huevo).</p></fieldset>` : ''}
      ${tolvas.length ? `<fieldset class="tarjeta" id="tolvas-dia"><legend><b>Tolvas</b> <small>% de capacidad de cada tolva al revisar</small></legend>
        <div class="campos-bodega">${tolvas.map((t) => { const l = lecturas.find((x) => x.tolva_id === t.id);
          const pct = l?.pct ?? (l?.kg != null ? Math.round((100 * l.kg) / t.capacidad_kg) : '');
          return `<label>${esc(t.caseta)}${tolvas.filter((x) => x.caseta_id === t.caseta_id).length > 1 ? ` · ${esc(t.nombre)}` : ''}
            <span class="cajas-conos"><input type="number" min="0" max="100" step="1" inputmode="numeric" data-tolva="${t.id}" data-capacidad="${t.capacidad_kg}" placeholder="%" aria-label="${esc(t.caseta)} ${esc(t.nombre)}: %" value="${pct}">
            <small class="kg-tolva" data-kg="${t.id}"></small></span></label>`; }).join('')}</div>
        ${lecturas.some((x) => !x.tolva_id) ? `<p class="nota">Ese día hay ${n0.format(lecturas.filter((x) => !x.tolva_id).reduce((s, x) => s + Number(x.kg), 0))} kg registrados sin tolva (del chat); al capturar por tolva se reemplazan.</p>` : ''}
        <p class="nota">Con lo que llega de planta, el sistema estima el consumo diario.</p></fieldset>` : ''}
      <div id="confirmar-dia"></div>
      ${ctx.puedeCapturar ? `<button class="boton boton-primario" type="submit">${yaHay ? 'Guardar corrección' : 'Guardar día'}</button>` : '<p class="nota">Tienes permiso solo para ver.</p>'}
    </form>`;

  const form = cap.querySelector('#form-dia');
  const leer = () => [...form.querySelectorAll('.unidad-dia')].map((fs) => {
    const u = unidades[Number(fs.dataset.i)], r = { caseta_id: u.caseta_id };
    fs.querySelectorAll('input[name]').forEach((i) => { r[i.name] = i.name === 'notas' ? i.value.trim() : valor(i); });
    CALIDADES.forEach(([k]) => {   // cajas × caja + conos × cono + resto
      const v = (p) => Number(fs.querySelector(`[data-huevo="${k}"][data-parte="${p}"]`)?.value || 0), e = empaque(k);
      if (huevo) r[k] = v('cajas') * e.caja + v('conos') * e.cono + v('resto');
    });
    r.mortalidad = r.mortalidad || 0;
    r.huevos = CALIDADES.reduce((s, [k]) => s + (r[k] || 0), 0);
    const avesFin = u.aves - (yaHay ? 0 : r.mortalidad);
    r.postura = avesFin > 0 && huevo ? (100 * r.huevos) / avesFin : null;
    r.u = u; r.p7 = prom7(u);
    return r;
  });
  const resumir = () => {
    form.querySelectorAll('.unidad-dia').forEach((fs, i) => {
      const r = leer()[i], p = fs.querySelector('.resumen-unidad');
      if (!p) return;
      p.innerHTML = r.huevos ? `${n0.format(r.huevos)} piezas · ${n1.format(r.huevos / PIEZAS_CAJA)} cajas${r.peso_huevo_g ? ` · ${n0.format((r.huevos * r.peso_huevo_g) / 1000)} kg` : ''}
        ${r.postura != null ? ` · <b class="${r.p7 != null && r.postura <= r.p7 - 5 ? 'dif-menos' : ''}">postura ${n1.format(r.postura)} %</b>` : ''}` : '';
    });
  };
  const kgTolvas = () => form.querySelectorAll('[data-tolva]').forEach((i) => {
    form.querySelector(`[data-kg="${i.dataset.tolva}"]`).textContent = i.value === '' ? '' : `${n0.format((Number(i.value) / 100) * Number(i.dataset.capacidad))} kg`;
  });
  cap.addEventListener('input', () => { resumir(); kgTolvas(); });
  resumir(); kgTolvas();

  const avisos = (renglones) => {
    const out = [];
    renglones.forEach((r) => {
      const n = r.u.nombre;
      if (huevo && r.u.aves > 0 && r.huevos === 0) out.push(`${n}: no tiene huevo. ¿Es correcto?`);
      if (r.postura != null && r.postura > 100) out.push(`${n}: postura de ${n1.format(r.postura)} %, más huevos que aves.`);
      if (r.postura != null && r.p7 != null && r.huevos > 0 && r.postura <= r.p7 - 10) out.push(`${n}: postura ${n1.format(r.postura)} %, ${n1.format(r.p7 - r.postura)} puntos abajo de su promedio de 7 días.`);
      if (r.u.aves > 0 && r.mortalidad > r.u.aves * 0.005) out.push(`${n}: mortalidad de ${n0.format(r.mortalidad)} aves (${n2.format((100 * r.mortalidad) / r.u.aves)} %).`);
      if (r.mortalidad > r.u.aves) out.push(`${n}: la mortalidad es mayor que las aves que hay.`);
      if (huevo) CALIDADES.forEach(([k, c]) => { const e = empaque(k), q = (p) => Number(form.querySelector(`.unidad-dia[data-i="${r.u.i}"] [data-huevo="${k}"][data-parte="${p}"]`)?.value || 0);
        if (q('resto') >= e.cono) out.push(`${n}: el resto de ${c} es de ${n0.format(q('resto'))} huevos (más de un cono de ${e.cono}).`);
        if (q('conos') >= e.caja / e.cono) out.push(`${n}: ${n0.format(q('conos'))} conos de ${c} (una caja trae ${e.caja / e.cono}).`); });
    });
    return out;
  };
  let confirmado = false;
  form.addEventListener('submit', async (ev) => {
    ev.preventDefault();
    const renglones = leer();
    const lista = avisos(renglones);
    const conf = form.querySelector('#confirmar-dia');
    if (lista.length && !confirmado) {
      conf.innerHTML = `<div class="caja caja-alerta"><p><b>Revisa antes de guardar:</b></p>${lista.map((t) => `<p>• ${esc(t)}</p>`).join('')}
        <button type="button" class="boton boton-chico" id="btn-confirmar-dia">Los datos están bien, guardar</button></div>`;
      conf.querySelector('#btn-confirmar-dia').onclick = () => { confirmado = true; form.requestSubmit(); };
      return;
    }
    const boton = form.querySelector('button[type=submit]');
    boton.disabled = true;
    try {
      await api.guardarAvesDia(g.id, fecha, renglones.map(({ u, p7, postura, huevos, ...r }) => r));
      const bod = CALIDADES.map(([k]) => {
        const v = (p) => form.querySelector(`[data-bodega="${k}"][data-parte="${p}"]`)?.value ?? '';
        const e = empaque(k);
        return v('cajas') === '' && v('conos') === '' && v('resto') === '' ? null
          : { calidad: k, piezas: Number(v('cajas') || 0) * e.caja + Number(v('conos') || 0) * e.cono + Number(v('resto') || 0) };
      }).filter(Boolean);
      if (bod.length) await api.guardarBodegaHuevo(g.id, fecha, bod);
      const tol = [...form.querySelectorAll('[data-tolva]')]
        .filter((i) => i.value !== '' || lecturas.some((x) => x.tolva_id === Number(i.dataset.tolva)))   // vacío = quitar la del día
        .map((i) => ({ tolva_id: Number(i.dataset.tolva), pct: i.value === '' ? null : Number(i.value) }));
      if (tol.length) await api.guardarLecturasTolvas(g.id, fecha, tol);
      aviso(`Registro del ${diaCorto(fecha)} guardado.`);
      recargar();
    } catch (e) { aviso(e.message, 'error'); boton.disabled = false; confirmado = false; }
  });

  const btnRep = cap.querySelector('#btn-repartir');
  if (btnRep) btnRep.onclick = () => formularioReparto(cap.querySelector('#zona-reparto'), g, general?.aves ?? 0, fecha, recargar);
}

function formularioReparto(zona, g, total, fecha, recargar) {
  zona.innerHTML = `<form class="margen-arriba" id="form-reparto">
    <p>Aves en la granja: <b>${n0.format(total)}</b>. Escribe cuántas hay en cada caseta (del conteo o del registro de la granja).</p>
    <label>A partir del día<input type="date" name="fecha" value="${fecha}" max="${hoy()}"></label>
    <div class="tabla-scroll"><table class="tabla-captura"><thead><tr><th>Caseta</th><th class="num">Capacidad</th><th class="num">Aves</th></tr></thead>
    <tbody>${g.casetas.map((c) => `<tr><td>${esc(c.nombre)}</td><td class="num">${n0.format(c.capacidad || 0)}</td>
      <td class="num"><input type="number" class="celda-num" min="0" step="1" data-caseta="${c.id}" aria-label="Aves de ${esc(c.nombre)}"></td></tr>`).join('')}
    <tr class="fila-grupo"><td>Total</td><td></td><td class="num" id="total-reparto">0</td></tr></tbody></table></div>
    <button class="boton boton-primario" type="submit">Repartir</button></form>`;
  const f = zona.querySelector('form');
  const leer = () => [...f.querySelectorAll('[data-caseta]')].map((i) => ({ caseta_id: Number(i.dataset.caseta), aves: Number(i.value || 0) })).filter((x) => x.aves > 0);
  f.addEventListener('input', () => {
    const t = leer().reduce((s, x) => s + x.aves, 0);
    f.querySelector('#total-reparto').innerHTML = `${n0.format(t)}${t !== total ? ` <small class="dif-menos">diferencia ${n0.format(t - total)}</small>` : ''}`;
  });
  f.addEventListener('submit', async (ev) => {
    ev.preventDefault();
    try {
      await api.repartirAvesCasetas(g.id, f.fecha.value, leer());
      aviso('Aves repartidas en casetas. Desde ese día se captura por caseta.');
      recargar();
    } catch (e) { aviso(e.message, 'error'); }
  });
}

function tablaMes(zona, g, filas, abrir) {
  if (!filas.length) { zona.innerHTML = '<p class="vacio">Sin registros este mes.</p>'; return; }
  const s = (k) => filas.reduce((t, x) => t + Number(x[k] || 0), 0);
  const huevo = !g.crianza;
  zona.innerHTML = `<div class="tabla-scroll"><table class="tabla-mes-aves"><thead><tr><th>Día</th><th class="num">Aves</th><th class="num">Mortalidad</th>
    ${huevo ? `${CALIDADES.map(([, n]) => `<th class="num">${n}</th>`).join('')}<th class="num">Total</th><th class="num">Cajas</th><th class="num">Kg</th><th class="num">Postura</th><th class="num">Peso g</th>` : '<th class="num">Peso del ave g</th>'}</tr></thead>
    <tbody>${filas.map((x) => `<tr><td><a href="#" data-dia="${x.fecha}">${diaCorto(x.fecha)}</a>${x.casetas ? ` <small>${x.casetas} casetas</small>` : ''}</td>
      <td class="num">${n0.format(x.aves || 0)}</td><td class="num">${n0.format(x.mortalidad)}</td>
      ${huevo ? `${CALIDADES.map(([k]) => `<td class="num">${n0.format(x[k])}</td>`).join('')}<td class="num"><b>${n0.format(x.huevos)}</b></td>
      <td class="num">${n0.format(x.cajas)}</td><td class="num">${n0.format(x.kg_huevo || 0)}</td>
      <td class="num ${x.postura_pct != null && (x.postura_pct < 30 || x.postura_pct > 100) ? 'dif-menos' : ''}">${x.postura_pct == null ? '—' : `${n1.format(x.postura_pct)} %`}</td>
      <td class="num">${x.peso_huevo_g ? n1.format(x.peso_huevo_g) : '—'}</td>` : `<td class="num">${x.peso_ave_g ? n0.format(x.peso_ave_g) : '—'}</td>`}</tr>`).join('')}
    <tr class="fila-grupo"><td>Mes</td><td></td><td class="num">${n0.format(s('mortalidad'))}</td>
      ${huevo ? `${CALIDADES.map(([k]) => `<td class="num">${n0.format(s(k))}</td>`).join('')}<td class="num">${n0.format(s('huevos'))}</td>
      <td class="num">${n0.format(s('huevos') / PIEZAS_CAJA)}</td><td class="num">${n0.format(s('kg_huevo'))}</td>
      <td class="num">${s('aves') ? `${n1.format((100 * s('huevos')) / s('aves'))} %` : '—'}</td><td></td>` : '<td></td>'}</tr></tbody></table></div>`;
  zona.querySelectorAll('[data-dia]').forEach((a) => { a.onclick = (ev) => { ev.preventDefault(); abrir(a.dataset.dia); }; });
}
