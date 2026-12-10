// Respaldos: descarga en Excel de todo lo capturado en un mes (una hoja por tema). Para tenerlo guardado fuera de la página.
import { api } from './api.js';
import { esc, fmt, aviso, hoy } from './ui.js';
import { libroXlsx } from './xlsx.js';

const MESES = ['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre'];
const finDeMes = (ym) => { const [a, m] = ym.split('-').map(Number); const d = new Date(a, m, 0).getDate(); return `${ym}-${String(d).padStart(2, '0')}`; };
const mesAnterior = () => { const [a, m] = hoy().split('-').map(Number); return m === 1 ? `${a - 1}-12` : `${a}-${String(m - 1).padStart(2, '0')}`; };
export const nombreMes = (ym) => { const [a, m] = ym.split('-').map(Number); return `${MESES[m - 1]} ${a}`; };

export function pantallaRespaldos(cont) {
  let vivo = true;
  cont.innerHTML = `<h1>Respaldos</h1>
    <div class="caja caja-info"><p>Cada mes descarga el respaldo y guárdalo fuera de la página (tu computadora, una memoria USB o Drive).
      Trae todo lo capturado en el mes, una hoja por tema: ventas, cobranza, compras, pagos, bancos, aves, almacén, planta y los catálogos.
      Si algo le pasara a la página, con estos archivos se puede reconstruir la información.</p></div>
    <form class="formulario" id="form-respaldo"><div class="rejilla">
      <label>Mes<input type="month" name="mes" value="${mesAnterior()}" max="${hoy().slice(0, 7)}" required></label>
      <label class="casilla"><input type="checkbox" name="todo"> Desde el inicio (respaldo completo)</label>
    </div><button class="boton boton-primario" type="submit">Descargar respaldo en Excel</button></form>
    <div id="resumen-respaldo" class="margen-arriba"></div>
    <h2 class="margen-arriba">Descargados</h2><div id="historial-respaldos"></div>`;
  const f = cont.querySelector('#form-respaldo'), zr = cont.querySelector('#resumen-respaldo'), zh = cont.querySelector('#historial-respaldos');
  const historial = async () => {
    try {
      const h = await api.respaldosDescargados();
      if (!vivo) return;
      zh.innerHTML = h.length ? `<div class="tabla-scroll"><table><thead><tr><th>Mes</th><th>Quién</th><th>Cuándo</th></tr></thead>
        <tbody>${h.map((x) => `<tr><td>${esc(nombreMes(x.mes.slice(0, 7)))}</td><td>${esc(x.usuario || '')}</td><td>${fmt.hora(x.descargado_en)}</td></tr>`).join('')}</tbody></table></div>`
        : '<p class="vacio">Todavía no se ha descargado ningún respaldo.</p>';
    } catch (e) { zh.textContent = e.message; }
  };
  f.addEventListener('submit', async (ev) => {
    ev.preventDefault();
    const b = f.querySelector('button[type=submit]'), ym = f.mes.value, todo = f.todo.checked;
    const desde = todo ? '2000-01-01' : `${ym}-01`, hasta = todo ? hoy() : finDeMes(ym);
    b.disabled = true; b.textContent = 'Preparando…';
    try {
      const datos = await api.respaldoMes(desde, hasta);
      const hojas = Object.entries(datos).map(([nombre, filas]) => ({ nombre, filas: filas || [] }));
      const libro = libroXlsx([{ nombre: 'Índice', filas: [
        { dato: 'Empresa', valor: 'Pecuaria Real Victoria' }, { dato: 'Periodo', valor: todo ? `del inicio al ${hasta}` : `${desde} al ${hasta}` },
        { dato: 'Generado', valor: new Date().toLocaleString('es-MX') },
        ...hojas.map((h) => ({ dato: h.nombre, valor: `${h.filas.length} registros` }))] }, ...hojas]);
      const a = document.createElement('a');
      a.href = URL.createObjectURL(libro);
      a.download = `Respaldo_PRV_${todo ? `completo_${hoy()}` : ym}.xlsx`;
      document.body.appendChild(a); a.click(); a.remove();
      setTimeout(() => URL.revokeObjectURL(a.href), 5000);
      if (!todo) await api.registrarRespaldo(desde);
      zr.innerHTML = `<p class="nota">Respaldo listo: ${hojas.length} hojas, ${hojas.reduce((s, h) => s + h.filas.length, 0).toLocaleString('es-MX')} registros.
        ${hojas.filter((h) => h.filas.length).slice(0, 12).map((h) => `${esc(h.nombre)} ${h.filas.length}`).join(' · ')}</p>`;
      aviso('Respaldo descargado.');
      historial();
    } catch (e) { aviso(e.message, 'error'); } finally { b.disabled = false; b.textContent = 'Descargar respaldo en Excel'; }
  });
  historial();
  return () => { vivo = false; };
}
