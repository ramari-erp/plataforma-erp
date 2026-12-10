// Almacén → Pedidos: la granja pide, almacén surte (listo para recoger) y la granja confirma que lo recibió.
import { api } from './api.js';
import { campoSitio, enlazarSitio } from './sitios.js';
import { esc, fmt, hoy, aviso, cargando, errorEn } from './ui.js';
import { sesion } from './sesion.js';
import { listaArticulos, altaArticulo, ESTADOS_PEDIDO, nombreArea, cant, numero, opcionesGranja, opcionesArea } from './almacen_comun.js';

export function seccionPedidos(zona, ctx) {
  let vivo = true;
  const surte = sesion.puedeCapturar('almacen');
  const pide = surte || sesion.puedeCapturar('almacen_granja');
  const arts = listaArticulos(ctx);
  zona.innerHTML = `
    ${arts.html()}
    ${pide ? `<details class="tarjeta" id="caja-pedido" ${surte ? '' : 'open'}><summary><b>Nuevo pedido al almacén</b></summary>
      <form class="formulario" id="form-pedido" autocomplete="off">
        <div class="rejilla">
          <label>Granja<select name="granja" required><option value="">Elige…</option>${opcionesGranja(ctx.granjasPedido, ctx.granjasPedido.length === 1 ? ctx.granjasPedido[0].id : '')}</select></label>
          <label>Para<select name="area">${opcionesArea('')}</select><small class="ayuda">General = se reparte entre las áreas de la granja</small></label>
          ${campoSitio()}
          <label class="ancho2">Notas<input name="notas" maxlength="300" placeholder="Opcional"></label>
        </div>
        <div class="tabla-scroll"><table class="tabla-captura">
          <thead><tr><th>Artículo</th><th class="num">Cantidad</th><th class="num">Hay en almacén</th><th></th></tr></thead>
          <tbody id="renglones-pedido"></tbody></table></div>
        <button type="button" class="boton boton-chico" id="btn-renglon-pedido">+ Otro artículo</button>
        <button type="button" class="boton boton-chico" id="btn-no-esta">No está en la lista</button>
        <div id="alta-articulo-pedido"></div>
        <p><button class="boton boton-primario" type="submit">Enviar pedido</button></p>
      </form></details>` : ''}
    <h2>Pedidos</h2>
    <form class="filtros" id="filtros-pedidos">
      <label>Ver<select name="estado"><option value="abiertos">Pendientes (por surtir o por recibir)</option><option value="solicitado">Por surtir</option>
        <option value="listo">Listos para recoger</option><option value="recibido">Recibidos</option><option value="cancelado">Cancelados</option><option value="">Todos</option></select></label>
      <label>Granja<select name="granja"><option value="">Todas</option>${opcionesGranja(ctx.granjasPedido)}</select></label>
    </form>
    <div id="lista-pedidos"></div>`;
  const lista = zona.querySelector('#lista-pedidos');
  const filtros = zona.querySelector('#filtros-pedidos');
  let existenciasCentral = new Map();

  // ---- Nuevo pedido ----
  if (pide) {
    const form = zona.querySelector('#form-pedido');
    enlazarSitio(form);
    const cuerpo = form.querySelector('#renglones-pedido');
    const fila = () => `<tr><td><input name="articulo" list="${arts.id}" placeholder="Busca por nombre o código" aria-label="Artículo"></td>
      <td class="num"><input type="number" class="celda-num" name="cantidad" min="0" step="any" inputmode="decimal" aria-label="Cantidad"></td>
      <td class="num hay">—</td><td><button type="button" class="boton boton-chico" data-quitar>Quitar</button></td></tr>`;
    cuerpo.innerHTML = fila() + fila() + fila();
    const pintarHay = (tr) => {
      const a = arts.buscar(tr.querySelector('[name=articulo]').value);
      tr.querySelector('.hay').textContent = a ? cant(existenciasCentral.get(a.id) || 0, a.unidad) : '—';
    };
    cuerpo.addEventListener('input', (ev) => { if (ev.target.name === 'articulo') pintarHay(ev.target.closest('tr')); });
    cuerpo.addEventListener('click', (ev) => { if (ev.target.closest('[data-quitar]')) { if (cuerpo.children.length > 1) ev.target.closest('tr').remove(); else cuerpo.innerHTML = fila(); } });
    form.querySelector('#btn-renglon-pedido').onclick = () => cuerpo.insertAdjacentHTML('beforeend', fila());
    form.querySelector('#btn-no-esta').onclick = async () => {
      const a = await altaArticulo(form.querySelector('#alta-articulo-pedido'), ctx);
      if (!a) return;
      zona.querySelector(`#${arts.id}`).outerHTML = arts.html();
      const vacia = [...cuerpo.querySelectorAll('[name=articulo]')].find((i) => !i.value) || (cuerpo.insertAdjacentHTML('beforeend', fila()), cuerpo.lastElementChild.querySelector('[name=articulo]'));
      vacia.value = arts.etiqueta(a); pintarHay(vacia.closest('tr'));
    };
    form.addEventListener('submit', async (ev) => {
      ev.preventDefault();
      const renglones = [];
      for (const tr of cuerpo.querySelectorAll('tr')) {
        const texto = tr.querySelector('[name=articulo]').value.trim();
        const c = numero(tr.querySelector('[name=cantidad]').value);
        if (!texto && !c) continue;
        const a = arts.buscar(texto);
        if (!a) return aviso(`"${texto}" no está en el catálogo. Elige de la lista o usa "No está en la lista".`, 'error');
        if (!c || c <= 0) return aviso(`Escribe la cantidad de ${a.nombre}.`, 'error');
        renglones.push({ articulo_id: a.id, cantidad: c });
      }
      if (!form.granja.value) return aviso('Elige la granja.', 'error');
      if (!renglones.length) return aviso('Agrega al menos un artículo.', 'error');
      const boton = form.querySelector('button[type=submit]'); boton.disabled = true;
      try {
        const id = await api.guardarPedidoAlm({ granja_id: Number(form.granja.value), area: form.area.value, sitio: form.sitio.value, notas: form.notas.value.trim(), fecha: hoy() }, renglones);
        aviso(`Pedido #${id} enviado al almacén.`);
        cuerpo.innerHTML = fila() + fila() + fila(); form.notas.value = '';
        pintar();
      } catch (e) { aviso(e.message, 'error'); } finally { boton.disabled = false; }
    });
  }

  // ---- Lista ----
  async function pintar() {
    try {
      const [pedidos, exis] = await Promise.all([api.pedidosAlm({ estado: filtros.estado.value, granja: filtros.granja.value || null }),
        ctx.central ? api.existenciasAlm({ almacen: ctx.central.id }).catch(() => []) : []]);
      if (!vivo) return;
      existenciasCentral = new Map(exis.map((e) => [e.articulo_id, Number(e.existencia)]));
      if (!pedidos.length) { lista.innerHTML = '<p class="vacio">No hay pedidos con ese filtro.</p>'; return; }
      lista.innerHTML = `<div class="tabla-scroll"><table>
        <thead><tr><th>Pedido</th><th>Granja</th><th>Estado</th><th class="num">Artículos</th><th class="num">Importe</th><th></th></tr></thead>
        <tbody>${pedidos.map((p) => `<tr data-fila="${p.id}">
          <td><b>#${p.id}</b> · ${fmt.fecha(p.fecha)}<small>Pidió ${esc(p.pedido_por || '—')}</small>${p.notas ? `<small>${esc(p.notas)}</small>` : ''}</td>
          <td>${esc(p.granja)}<small>${esc(nombreArea(p.area))}</small></td>
          <td>${ESTADOS_PEDIDO[p.estado] || esc(p.estado)}
            ${p.estado === 'listo' ? `<small>Surtió ${esc(p.surtido_por || '')} ${esc(fmt.hora(p.surtido_en))}</small>` : ''}
            ${p.estado === 'recibido' ? `<small>${p.recibido_completo ? 'Completo' : `<span class="dif-menos">Con diferencias: ${esc(p.nota_recepcion || '')}</span>`} · ${esc(p.recibido_por || '')}</small>` : ''}
            ${p.estado === 'cancelado' ? `<small>${esc(p.motivo_cancelacion || '')}</small>` : ''}
            ${Number(p.con_cambios) ? `<small>${p.con_cambios} artículo${p.con_cambios > 1 ? 's' : ''} surtido${p.con_cambios > 1 ? 's' : ''} diferente</small>` : ''}</td>
          <td class="num">${p.renglones}</td>
          <td class="num">${p.importe != null ? fmt.dinero(p.importe) : '—'}</td>
          <td class="acciones">
            <button type="button" class="boton boton-chico" data-ver="${p.id}">Ver</button>
            ${surte && ['solicitado', 'listo'].includes(p.estado) ? `<button type="button" class="boton boton-chico boton-primario" data-surtir="${p.id}">${p.estado === 'listo' ? 'Corregir surtido' : 'Surtir'}</button>` : ''}
            ${p.estado === 'listo' && sesion.puedeCapturar('almacen_granja') ? `<button type="button" class="boton boton-chico boton-primario" data-recibir="${p.id}">Recibí</button>` : ''}
            ${(p.estado === 'solicitado' && pide) || (p.estado === 'listo' && surte) ? `<button type="button" class="boton boton-chico" data-cancelar="${p.id}">Cancelar</button>` : ''}
          </td></tr>`).join('')}</tbody></table></div>`;
    } catch (e) { if (vivo) errorEn(lista, e); }
  }

  const panel = (tr, html) => {
    const sig = tr.nextElementSibling;
    if (sig?.classList.contains('detalle')) sig.remove();
    tr.insertAdjacentHTML('afterend', `<tr class="detalle"><td colspan="6">${html}</td></tr>`);
    return tr.nextElementSibling.firstElementChild;
  };

  lista.addEventListener('click', async (ev) => {
    const b = ev.target.closest('button');
    if (!b) return;
    const tr = b.closest('tr[data-fila]') || b.closest('tr.detalle')?.previousElementSibling;
    try {
      if (b.dataset.ver) {
        if (tr.nextElementSibling?.classList.contains('detalle')) { tr.nextElementSibling.remove(); return; }
        const rs = await api.renglonesPedidoAlm(Number(b.dataset.ver));
        panel(tr, `<table class="tabla-detalle"><thead><tr><th>Pidió</th><th class="num">Cantidad</th><th>Se entregó</th><th class="num">Cantidad</th><th>Nota</th></tr></thead>
          <tbody>${rs.map((r) => `<tr><td>${esc(r.articulo)}</td><td class="num">${cant(r.cantidad_solicitada, r.unidad)}</td>
            <td>${r.articulo_surtido && r.articulo_surtido_id !== r.articulo_id ? `<b>${esc(r.articulo_surtido)}</b> <small>sustituto</small>` : r.cantidad_surtida != null ? esc(r.articulo) : '—'}</td>
            <td class="num ${r.cantidad_surtida != null && Number(r.cantidad_surtida) < Number(r.cantidad_solicitada) ? 'dif-menos' : ''}">${r.cantidad_surtida != null ? cant(r.cantidad_surtida) : '—'}</td>
            <td>${esc(r.nota || '')}</td></tr>`).join('')}</tbody></table>`);
      } else if (b.dataset.surtir) {
        const id = Number(b.dataset.surtir);
        const rs = await api.renglonesPedidoAlm(id);
        const celda = panel(tr, `<form class="formulario" data-form-surtir="${id}">
          <p class="nota">Si no hay completo, pon lo que sí entregas; si entregas otro artículo parecido, cámbialo en "Entregas".</p>
          <div class="tabla-scroll"><table class="tabla-captura"><thead><tr><th>Pidió</th><th class="num">Hay</th><th>Entregas</th><th class="num">Cantidad</th><th>Nota</th></tr></thead>
          <tbody>${rs.map((r) => {
            const hay = existenciasCentral.get(r.articulo_id) || 0;
            const entrega = r.cantidad_surtida != null ? r.cantidad_surtida : Math.max(0, Math.min(Number(r.cantidad_solicitada), hay));
            return `<tr data-renglon="${r.id}"><td>${esc(r.articulo)}<small>${cant(r.cantidad_solicitada, r.unidad)}</small></td>
              <td class="num">${cant(hay)}</td>
              <td><input name="surtido" list="${arts.id}" value="${esc(arts.etiqueta(ctx.articulos.find((a) => a.id === (r.articulo_surtido_id || r.articulo_id)) || { nombre: r.articulo }))}" aria-label="Artículo que entregas"></td>
              <td class="num"><input type="number" class="celda-num" name="cantidad" min="0" step="any" value="${entrega}" aria-label="Cantidad que entregas"></td>
              <td><input name="nota" maxlength="120" value="${esc(r.nota || '')}" placeholder="Opcional" aria-label="Nota"></td></tr>`;
          }).join('')}</tbody></table></div>
          <div class="rejilla"><label class="ancho2">Nota para la granja<input name="nota_general" maxlength="200" placeholder="Opcional"></label></div>
          <button type="submit" class="boton boton-primario">Marcar listo para recoger</button></form>`);
        celda.querySelector('form').addEventListener('submit', async (e2) => {
          e2.preventDefault();
          const renglones = [];
          for (const r of celda.querySelectorAll('tr[data-renglon]')) {
            const a = arts.buscar(r.querySelector('[name=surtido]').value);
            if (!a) return aviso('Elige de la lista el artículo que entregas.', 'error');
            renglones.push({ renglon_id: Number(r.dataset.renglon), articulo_surtido_id: a.id, cantidad_surtida: numero(r.querySelector('[name=cantidad]').value) || 0, nota: r.querySelector('[name=nota]').value });
          }
          try { await api.surtirPedidoAlm(id, renglones, celda.querySelector('[name=nota_general]').value); aviso(`Pedido #${id} listo para recoger.`); pintar(); }
          catch (e) { aviso(e.message, 'error'); }
        });
      } else if (b.dataset.recibir) {
        const id = Number(b.dataset.recibir);
        const celda = panel(tr, `<div class="formulario"><p>¿Llegó todo lo que dice el pedido #${id}? Revisa con "Ver".</p>
          <div class="rejilla"><label class="ancho2">Si algo faltó o llegó distinto, escribe qué<input name="nota_rec" maxlength="300"></label></div>
          <button type="button" class="boton boton-primario" data-rec="si">Llegó completo</button>
          <button type="button" class="boton" data-rec="no">Llegó con diferencias</button></div>`);
        celda.addEventListener('click', async (e2) => {
          const r = e2.target.closest('[data-rec]');
          if (!r) return;
          try { await api.recibirPedidoAlm(id, r.dataset.rec === 'si', celda.querySelector('[name=nota_rec]').value.trim()); aviso(`Pedido #${id} recibido.`); pintar(); }
          catch (e) { aviso(e.message, 'error'); }
        });
      } else if (b.dataset.cancelar) {
        const id = Number(b.dataset.cancelar);
        const celda = panel(tr, `<div class="formulario"><div class="rejilla"><label class="ancho2">Motivo de la cancelación<input name="motivo" maxlength="200"></label></div>
          <button type="button" class="boton boton-peligro" data-confirmar-cancelar>Cancelar pedido #${id}</button></div>`);
        celda.querySelector('[data-confirmar-cancelar]').onclick = async () => {
          try { await api.cancelarPedidoAlm(id, celda.querySelector('[name=motivo]').value.trim()); aviso(`Pedido #${id} cancelado.`); pintar(); }
          catch (e) { aviso(e.message, 'error'); }
        };
      }
    } catch (e) { aviso(e.message, 'error'); }
  });

  filtros.addEventListener('change', pintar);
  cargando(lista);
  pintar();
  const soltar = api.enVivo('pedidos_alm', pintar);
  return () => { vivo = false; soltar(); };
}
