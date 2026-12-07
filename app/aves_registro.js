// Aves → Registro diario: por caseta (o granja completa), mortalidad y huevo por calidad; tabla del mes como el Excel.
import { api } from './api.js';
import { esc, hoy, aviso, cargando, errorEn } from './ui.js';
import { n0, n1, n2, CALIDADES, PIEZAS_CAJA, diaCorto, masDias, opcionesGranjas } from './aves.js';

const valor = (inp) => (inp.value === '' ? null : Number(inp.value));

export function pestanaRegistro(zona, ctx, sigue) {
  const params = new URLSearchParams(location.hash.split('?')[1] || '');
  const g0 = ctx.granjas.find((g) => String(g.id) === params.get('granja')) || ctx.granjas.find((g) => !g.crianza) || ctx.granjas[0];
  zona.innerHTML = `
    <form class="filtros" id="filtros-registro">
      <label>Granja<select name="granja">${opcionesGranjas(ctx.granjas, g0.id)}</select></label>
      <label>Día<input type="date" name="fecha" value="${params.get('fecha') || hoy()}" max="${hoy()}"></label>
      <label>Huevo en<select name="modo"><option value="piezas">Piezas</option><option value="cajas">Cajas (360 piezas)</option></select></label>
    </form>
    <div id="captura-dia"></div>
    <h2>Registro del mes</h2>
    <div id="tabla-mes"></div>`;
  const f = zona.querySelector('form'), cap = zona.querySelector('#captura-dia'), mes = zona.querySelector('#tabla-mes');
  const granja = () => ctx.granjas.find((g) => String(g.id) === f.granja.value);
  let modo = 'piezas';

  const cargarDia = async () => {
    cargando(cap);
    try {
      const g = granja(), fecha = f.fecha.value;
      const [inv, previos, extra] = await Promise.all([api.avesInventario(), api.avesDiario({ granja: g.id, desde: masDias(fecha, -8), hasta: fecha }),
        g.crianza ? api.lecturasTolvas(g.id, fecha) : api.conteosBodega(g.id, fecha)]);
      if (!sigue()) return;
      pintarDia(cap, ctx, g, fecha, inv.filter((x) => x.granja_id === g.id), previos, () => modo, () => { cargarDia(); cargarMes(); }, extra);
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
  f.addEventListener('change', (ev) => {
    if (ev.target.name === 'modo') {
      const nuevo = f.modo.value;
      cap.querySelectorAll('input[data-huevo]').forEach((i) => {
        i.step = nuevo === 'cajas' ? 'any' : '1';
        const v = valor(i); if (v == null || nuevo === modo) return;
        // Se guardan las piezas exactas para que ir y volver de cajas no redondee
        const piezas = i.dataset.piezas ? Number(i.dataset.piezas) : modo === 'cajas' ? Math.round(v * PIEZAS_CAJA) : v;
        i.dataset.piezas = piezas;
        i.value = nuevo === 'cajas' ? +(piezas / PIEZAS_CAJA).toFixed(2) : piezas;
      });
      modo = nuevo; cap.dispatchEvent(new Event('input'));
      return;
    }
    cargarDia(); cargarMes();
  });
  cargarDia(); cargarMes();
}

function pintarDia(cap, ctx, g, fecha, inv, previos, modo, recargar, extra = []) {
  const delDia = previos.filter((x) => x.fecha === fecha);
  const general = inv.find((x) => !x.caseta_id);
  const conCaseta = inv.filter((x) => x.caseta_id && x.aves > 0);
  const porCaseta = delDia.some((x) => x.caseta_id) || (conCaseta.length > 0 && !delDia.some((x) => !x.caseta_id));
  const unidades = porCaseta
    ? g.casetas.filter((c) => conCaseta.some((x) => x.caseta_id === c.id) || delDia.some((x) => x.caseta_id === c.id))
        .map((c) => ({ caseta_id: c.id, nombre: c.nombre, aves: inv.find((x) => x.caseta_id === c.id)?.aves ?? 0 }))
    : [{ caseta_id: null, nombre: 'Granja completa', aves: general?.aves ?? 0 }];
  const huevo = !g.crianza;
  const factor = () => (modo() === 'cajas' ? PIEZAS_CAJA : 1);
  const mostrar = (piezas) => (piezas == null ? '' : modo() === 'cajas' ? +(piezas / PIEZAS_CAJA).toFixed(2) : piezas);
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
        ${huevo ? `Huevo en ${modo() === 'cajas' ? 'cajas de 360 piezas' : 'piezas'}.` : 'Granja de crianza: solo mortalidad.'}</p>
      <div class="unidades-dia">${unidades.map((u, i) => {
        const r = delDia.find((x) => (x.caseta_id ?? null) === u.caseta_id) || {};
        const p7 = prom7(u);
        return `<fieldset class="tarjeta unidad-dia" data-i="${i}">
          <legend><b>${esc(u.nombre)}</b> <small>${n0.format(u.aves)} aves${p7 != null ? ` · postura 7 días ${n1.format(p7)} %` : ''}</small></legend>
          <div class="campos-dia">
            <label>Mortalidad<input type="number" name="mortalidad" min="0" step="1" inputmode="numeric" value="${r.mortalidad ?? ''}"></label>
            ${huevo ? `${CALIDADES.map(([k, n]) => `<label>${n}<input type="number" name="${k}" data-huevo min="0" step="${modo() === 'cajas' ? 'any' : '1'}" inputmode="decimal" value="${mostrar(r[k])}"></label>`).join('')}
            <label>Peso huevo (g)<input type="number" name="peso_huevo_g" min="30" max="90" step="0.01" inputmode="decimal" value="${r.peso_huevo_g ?? ''}"></label>`
              : `<label>Peso del ave (g)<input type="number" name="peso_ave_g" min="1" max="4000" step="1" inputmode="numeric" value="${r.peso_ave_g ?? ''}"></label>`}
            <label class="campo-notas">Notas<input name="notas" value="${esc(r.notas || '')}" placeholder="Opcional"></label>
          </div>
          ${huevo ? '<p class="resumen-unidad nota"></p>' : ''}
        </fieldset>`;
      }).join('')}</div>
      ${huevo ? `<fieldset class="tarjeta" id="bodega-dia"><legend><b>Bodega al cierre</b> <small>conteo físico (cajas y conos de 30)</small></legend>
        <div class="campos-bodega">${CALIDADES.map(([k, n]) => { const pz = extra.find((x) => x.calidad === k)?.piezas;
          return `<label>${n}<span class="cajas-conos"><input type="number" min="0" step="1" inputmode="numeric" data-bodega="${k}" data-parte="cajas" placeholder="cajas" aria-label="${n}: cajas" value="${pz == null ? '' : Math.floor(pz / PIEZAS_CAJA)}">
            <input type="number" min="0" step="1" inputmode="numeric" data-bodega="${k}" data-parte="conos" placeholder="conos" aria-label="${n}: conos" value="${pz == null ? '' : Math.round((pz % PIEZAS_CAJA) / 30)}"></span></label>`; }).join('')}</div>
        <p class="nota">Opcional. Con esto se compara lo que hay en bodega contra lo producido y vendido (pestaña Bodega de huevo).</p></fieldset>`
      : `<fieldset class="tarjeta" id="tolvas-dia"><legend><b>Alimento en tolvas</b> <small>kg al revisar</small></legend>
        <div class="campos-bodega">${g.casetas.map((c) => { const l = extra.find((x) => x.caseta_id === c.id);
          return `<label>${esc(c.nombre)}<span class="cajas-conos"><input type="number" min="0" step="1" inputmode="numeric" data-tolva="${c.id}" data-parte="kg" placeholder="kg" aria-label="${esc(c.nombre)}: kg" value="${l?.kg ?? ''}">
            <input type="number" min="0" max="110" step="1" inputmode="numeric" data-tolva="${c.id}" data-parte="pct" placeholder="%" aria-label="${esc(c.nombre)}: %" value="${l?.pct ?? ''}"></span></label>`; }).join('')}</div>
        <p class="nota">Con lo que llega de planta, el sistema estima el consumo diario.</p></fieldset>`}
      <div id="confirmar-dia"></div>
      ${ctx.puedeCapturar ? `<button class="boton boton-primario" type="submit">${yaHay ? 'Guardar corrección' : 'Guardar día'}</button>` : '<p class="nota">Tienes permiso solo para ver.</p>'}
    </form>`;

  const form = cap.querySelector('#form-dia');
  const leer = () => [...form.querySelectorAll('.unidad-dia')].map((fs) => {
    const u = unidades[Number(fs.dataset.i)], r = { caseta_id: u.caseta_id };
    fs.querySelectorAll('input').forEach((i) => {
      if (i.name === 'notas') r.notas = i.value.trim();
      else if (i.dataset.huevo !== undefined) r[i.name] = valor(i) == null ? 0 : i.dataset.piezas ? Number(i.dataset.piezas) : Math.round(valor(i) * factor());
      else r[i.name] = valor(i);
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
  cap.addEventListener('input', (ev) => { if (ev.target.dataset?.huevo !== undefined) delete ev.target.dataset.piezas; resumir(); });
  resumir();

  const avisos = (renglones) => {
    const out = [];
    renglones.forEach((r) => {
      const n = r.u.nombre;
      if (huevo && r.u.aves > 0 && r.huevos === 0) out.push(`${n}: no tiene huevo. ¿Es correcto?`);
      if (r.postura != null && r.postura > 100) out.push(`${n}: postura de ${n1.format(r.postura)} %, más huevos que aves.`);
      if (r.postura != null && r.p7 != null && r.huevos > 0 && r.postura <= r.p7 - 10) out.push(`${n}: postura ${n1.format(r.postura)} %, ${n1.format(r.p7 - r.postura)} puntos abajo de su promedio de 7 días.`);
      if (r.u.aves > 0 && r.mortalidad > r.u.aves * 0.005) out.push(`${n}: mortalidad de ${n0.format(r.mortalidad)} aves (${n2.format((100 * r.mortalidad) / r.u.aves)} %).`);
      if (r.mortalidad > r.u.aves) out.push(`${n}: la mortalidad es mayor que las aves que hay.`);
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
        return v('cajas') === '' && v('conos') === '' ? null : { calidad: k, piezas: Number(v('cajas') || 0) * PIEZAS_CAJA + Number(v('conos') || 0) * 30 };
      }).filter(Boolean);
      if (bod.length) await api.guardarBodegaHuevo(g.id, fecha, bod);
      const tol = [...form.querySelectorAll('[data-tolva][data-parte="kg"]')].filter((i) => i.value !== '')
        .map((i) => ({ caseta_id: Number(i.dataset.tolva), kg: Number(i.value), pct: form.querySelector(`[data-tolva="${i.dataset.tolva}"][data-parte="pct"]`).value || null }));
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
