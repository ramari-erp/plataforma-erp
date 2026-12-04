// Almacén → Corte semanal: contar algunos artículos, comparar con el sistema, ajustar y vigilar faltantes repetidos.
import { api } from './api.js';
import { esc, fmt, hoy, aviso, cargando, errorEn } from './ui.js';
import { listaArticulos, cant, numero, opcionesAlmacen } from './almacen_comun.js';

export function seccionCorte(zona, ctx) {
  let vivo = true;
  const arts = listaArticulos(ctx, 'dl-art-corte');
  const almacenes = ctx.almacenesCaptura.length ? ctx.almacenesCaptura : ctx.almacenesVer;
  const puede = ctx.almacenesCaptura.length > 0;
  zona.innerHTML = `${arts.html()}
    <div class="tarjeta formulario">
      <h2>Corte semanal</h2>
      <p class="nota">Cada semana cuenta los artículos sugeridos (los de más valor y movimiento que no se han contado en 4 semanas) y los que quieras agregar.
        La diferencia contra el sistema se ajusta con su motivo. Al principio sirve para dejar el inventario correcto; después, los faltantes que se repiten salen marcados.</p>
      <div class="rejilla">
        <label class="ancho2">Almacén<select name="almacen">${opcionesAlmacen(almacenes, ctx.central?.id)}</select></label>
        <label>Fecha del conteo<input type="date" name="fecha" value="${hoy()}"></label>
      </div>
      <div id="tabla-corte"></div>
      ${puede ? `<div class="en-linea margen-arriba"><input name="agregar" list="${arts.id}" placeholder="Agregar otro artículo al conteo" aria-label="Agregar artículo al conteo">
        <button type="button" class="boton boton-chico" id="btn-agregar-corte">Agregar</button></div>
        <p><button type="button" class="boton boton-primario" id="btn-guardar-corte">Guardar conteo y ajustar</button></p>` : ''}
      <div id="resultado-corte"></div>
    </div>
    <h2>Diferencias encontradas</h2>
    <div id="diferencias"></div>`;
  const selAlm = zona.querySelector('[name=almacen]');
  const tabla = zona.querySelector('#tabla-corte');
  let exis = new Map();
  let filas = [];

  const pintarTabla = () => {
    if (!filas.length) { tabla.innerHTML = '<p class="vacio">No hay artículos sugeridos para contar esta semana. Agrega los que quieras revisar.</p>'; return; }
    tabla.innerHTML = `<div class="tabla-scroll"><table class="tabla-captura"><thead><tr><th>Artículo</th><th class="num">Dice el sistema</th><th class="num">Contados</th><th class="num">Diferencia</th><th>Motivo</th><th></th></tr></thead>
      <tbody>${filas.map((f, i) => `<tr data-i="${i}"><td>${esc(f.nombre)}<small>${esc(f.motivoSugerido || '')}</small></td>
        <td class="num">${cant(f.sistema, f.unidad)}</td>
        <td class="num">${puede ? `<input type="number" class="celda-num" name="fisico" min="0" step="any" inputmode="decimal" value="${f.fisico ?? ''}" aria-label="Contados de ${esc(f.nombre)}">` : '—'}</td>
        <td class="num dif">—</td>
        <td>${puede ? `<input name="motivo" maxlength="120" value="${esc(f.motivo || '')}" placeholder="Si hay diferencia" aria-label="Motivo">` : ''}</td>
        <td>${puede ? '<button type="button" class="boton boton-chico" data-quitar>Quitar</button>' : ''}</td></tr>`).join('')}</tbody></table></div>`;
    actualizar();
  };
  const actualizar = () => tabla.querySelectorAll('tr[data-i]').forEach((tr) => {
    const f = filas[Number(tr.dataset.i)];
    f.fisico = numero(tr.querySelector('[name=fisico]')?.value);
    f.motivo = tr.querySelector('[name=motivo]')?.value || '';
    const d = f.fisico == null ? null : f.fisico - f.sistema;
    tr.querySelector('.dif').innerHTML = d == null ? '—' : `<span class="${d < 0 ? 'dif-menos' : d > 0 ? 'dif-mas' : ''}">${d > 0 ? '+' : ''}${cant(d)}${d && f.costo ? `<small>${fmt.dinero(d * f.costo)}</small>` : ''}</span>`;
  });
  tabla.addEventListener('input', actualizar);
  tabla.addEventListener('click', (ev) => { const b = ev.target.closest('[data-quitar]'); if (b) { filas.splice(Number(b.closest('tr').dataset.i), 1); pintarTabla(); } });

  async function cargar() {
    cargando(tabla);
    try {
      const almacen = Number(selAlm.value);
      const [sug, existencias] = await Promise.all([api.corteSugeridoAlm(almacen), api.existenciasAlm({ almacen })]);
      if (!vivo) return;
      exis = new Map(existencias.map((e) => [e.articulo_id, e]));
      filas = sug.map((s) => ({ articulo_id: s.articulo_id, nombre: s.articulo, unidad: s.unidad, sistema: Number(s.existencia), costo: Number(s.costo_promedio) || 0,
        motivoSugerido: s.ultimo_conteo ? `último conteo ${fmt.fecha(s.ultimo_conteo)}` : 'nunca contado' }));
      pintarTabla();
      pintarDiferencias();
    } catch (e) { if (vivo) errorEn(tabla, e); }
  }
  selAlm.addEventListener('change', cargar);

  if (puede) {
    zona.querySelector('#btn-agregar-corte').onclick = () => {
      const inp = zona.querySelector('[name=agregar]');
      const a = arts.buscar(inp.value);
      if (!a) return aviso('Elige un artículo de la lista.', 'error');
      if (filas.some((f) => f.articulo_id === a.id)) return aviso('Ese artículo ya está en el conteo.');
      const e = exis.get(a.id);
      filas.push({ articulo_id: a.id, nombre: a.nombre, unidad: a.unidad, sistema: Number(e?.existencia || 0), costo: Number(e?.costo_promedio) || 0, motivoSugerido: 'agregado' });
      inp.value = ''; pintarTabla();
    };
    zona.querySelector('#btn-guardar-corte').onclick = async (ev) => {
      actualizar();
      const contados = filas.filter((f) => f.fisico != null);
      if (!contados.length) return aviso('Escribe lo contado de al menos un artículo.', 'error');
      const sinMotivo = contados.find((f) => f.fisico !== f.sistema && !f.motivo.trim());
      if (sinMotivo) return aviso(`Escribe el motivo de la diferencia en ${sinMotivo.nombre}.`, 'error');
      ev.target.disabled = true;
      try {
        const res = await api.registrarConteoAlm(Number(selAlm.value), zona.querySelector('[name=fecha]').value,
          contados.map((f) => ({ articulo_id: f.articulo_id, cantidad: f.fisico, motivo: f.motivo })));
        const valor = res.reduce((s, r) => s + Number(r.valor || 0), 0);
        const conDif = res.filter((r) => Number(r.diferencia) !== 0);
        zona.querySelector('#resultado-corte').innerHTML = `<div class="caja ${conDif.length ? 'caja-alerta' : 'caja-info'}">
          <p><b>Conteo guardado:</b> ${res.length} artículo${res.length === 1 ? '' : 's'}, ${conDif.length} con diferencia${conDif.length ? ` por ${fmt.dinero(valor)}` : ''}. El inventario ya quedó ajustado.</p></div>`;
        aviso('Conteo guardado.');
        cargar();
      } catch (e) { aviso(e.message, 'error'); } finally { ev.target.disabled = false; }
    };
  }

  async function pintarDiferencias() {
    const zonaDif = zona.querySelector('#diferencias');
    try {
      const conteos = (await api.conteosAlm({ almacen: Number(selAlm.value), desde: hoy(-120) })).filter((c) => Number(c.diferencia) !== 0);
      if (!vivo) return;
      if (!conteos.length) { zonaDif.innerHTML = '<p class="vacio">Sin diferencias en los últimos 4 meses.</p>'; return; }
      const faltante = conteos.filter((c) => Number(c.valor_diferencia) < 0).reduce((s, c) => s + Number(c.valor_diferencia), 0);
      const repetidos = [...new Set(conteos.filter((c) => Number(c.faltantes_90_dias) >= 2).map((c) => c.articulo))];
      zonaDif.innerHTML = `${repetidos.length ? `<div class="caja caja-alerta"><p><b>Faltantes que se repiten (2 o más en 90 días):</b> ${repetidos.map(esc).join(', ')}. Revisa quién tiene acceso y cómo se entregan.</p></div>` : ''}
        <p class="nota">Faltantes de los últimos 4 meses: <b>${fmt.dinero(Math.abs(faltante))}</b></p>
        <div class="tabla-scroll"><table><thead><tr><th>Fecha</th><th>Artículo</th><th class="num">Sistema</th><th class="num">Contados</th><th class="num">Diferencia</th><th class="num">Valor</th><th>Motivo</th></tr></thead>
        <tbody>${conteos.map((c) => `<tr class="${Number(c.faltantes_90_dias) >= 2 ? 'fila-alerta' : ''}"><td>${fmt.fecha(c.fecha)}<small>${esc(c.capturado_por || '')}</small></td><td>${esc(c.articulo)}</td>
          <td class="num">${cant(c.cantidad_sistema)}</td><td class="num">${cant(c.cantidad_fisica)}</td>
          <td class="num ${Number(c.diferencia) < 0 ? 'dif-menos' : 'dif-mas'}">${Number(c.diferencia) > 0 ? '+' : ''}${cant(c.diferencia, c.unidad)}</td>
          <td class="num">${fmt.dinero(c.valor_diferencia)}</td><td>${esc(c.motivo || '')}</td></tr>`).join('')}</tbody></table></div>`;
    } catch (e) { if (vivo) errorEn(zonaDif, e); }
  }

  cargar();
  return () => { vivo = false; };
}
