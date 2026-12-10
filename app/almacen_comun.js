// Almacén: datos compartidos por las pestañas (almacenes, artículos, granjas y permisos) y el buscador de artículos.
import { api } from './api.js';
import { esc, aviso } from './ui.js';
import { sesion } from './sesion.js';
import { normalizar } from './materias.js';

export const AREAS = [['', 'General de la granja'], ['aves', 'Aves'], ['cerdos', 'Cerdos'], ['ganado', 'Ganado'], ['borregos', 'Borregos'], ['berries', 'Berries'], ['agricultura', 'Agricultura'], ['oficina', 'Oficina'], ['taller', 'Taller']];
export const nombreArea = (a) => (AREAS.find(([v]) => v === (a || ''))?.[1] || a);
export const CATEGORIAS = ['medicamento', 'vacuna', 'material veterinario', 'limpieza y desinfección', 'ferretería', 'eléctrico', 'refacción',
  'herramienta', 'equipo de protección', 'uniforme', 'papelería', 'empaque', 'combustible y lubricante', 'otro'];
export const UNIDADES = ['pieza', 'frasco', 'caja', 'bolsa', 'bulto', 'garrafa', 'litro', 'kg', 'metro', 'rollo', 'par', 'juego', 'paquete'];
const n3 = new Intl.NumberFormat('es-MX', { maximumFractionDigits: 3 });
export const cant = (v, u) => `${n3.format(Number(v) || 0)}${u ? ` ${u}` : ''}`;
export const numero = (v) => (v === '' || v == null ? null : Number(v));

export const ESTADOS_PEDIDO = {
  solicitado: '<span class="estado estado-pendiente">Solicitado</span>',
  listo: '<span class="estado estado-parcial">Listo para recoger</span>',
  recibido: '<span class="estado estado-pagada">Recibido</span>',
  cancelado: '<span class="estado">Cancelado</span>',
};

// Carga una vez lo que usan todas las pestañas.
export async function cargarContexto() {
  const [almacenes, articulos, granjas, mias] = await Promise.all([api.almacenes(), api.articulos(), api.granjas(), api.misGranjas().catch(() => [])]);
  const central = sesion.puedeVer('almacen');
  const permitidas = central || !mias.length ? null : new Set(mias.map((m) => m.granja_id));
  const granjaOk = (id) => !permitidas || permitidas.has(id);
  return {
    almacenes, articulos, granjas: granjas.filter((g) => g.activa),
    granjasPedido: granjas.filter((g) => g.activa && granjaOk(g.id)),
    // Almacenes donde puede capturar entradas, salidas y conteos.
    almacenesCaptura: almacenes.filter((a) => sesion.puedeCapturar('almacen') || (sesion.puedeCapturar('almacen_granja') && a.granja_id && granjaOk(a.granja_id))),
    almacenesVer: almacenes.filter((a) => central || !a.granja_id || granjaOk(a.granja_id)),
    central: almacenes.find((a) => !a.granja_id),
  };
}

// Buscador de artículos: un <datalist> compartido y la forma de leer el artículo elegido.
export function listaArticulos(ctx, id = 'dl-articulos') {
  const etiqueta = (a) => `${a.codigo ? `${a.codigo} · ` : ''}${a.nombre}`;
  const html = () => `<datalist id="${id}">${ctx.articulos.filter((a) => a.activo !== false).map((a) => `<option value="${esc(etiqueta(a))}">${esc(a.unidad)} · ${esc(a.categoria)}</option>`).join('')}</datalist>`;
  const buscar = (texto) => {
    const t = normalizar(texto || '');
    if (!t) return null;
    return ctx.articulos.find((a) => normalizar(etiqueta(a)) === t) || ctx.articulos.find((a) => normalizar(a.nombre) === t)
      || ctx.articulos.find((a) => a.codigo && normalizar(a.codigo) === t) || null;
  };
  return { html, buscar, etiqueta, id };
}

// Mini formulario para dar de alta un artículo desde una captura. Devuelve una promesa con el artículo creado o null.
export function altaArticulo(contenedor, ctx, nombreInicial = '') {
  return new Promise((resolver) => {
    contenedor.innerHTML = `
      <div class="caja caja-info margen-arriba">
        <b>Artículo nuevo</b> <small class="ayuda">Queda por revisar por el administrador.</small>
        <div class="rejilla">
          <label class="ancho2">Nombre<input name="na_nombre" maxlength="120" value="${esc(nombreInicial)}"></label>
          <label>Unidad<select name="na_unidad">${UNIDADES.map((u) => `<option>${u}</option>`).join('')}</select></label>
          <label>Categoría<select name="na_categoria">${CATEGORIAS.map((c) => `<option>${c}</option>`).join('')}</select></label>
          <label>Código<input name="na_codigo" maxlength="20" placeholder="Opcional"></label>
          <div class="en-linea"><button type="button" class="boton boton-chico boton-primario" data-na-guardar>Agregar artículo</button>
            <button type="button" class="boton boton-chico" data-na-cancelar>Cancelar</button></div>
        </div>
        <div class="parecidas" data-na-parecidos></div>
      </div>`;
    const q = (n) => contenedor.querySelector(`[name=${n}]`);
    const cerrar = (a) => { contenedor.innerHTML = ''; resolver(a); };
    const sugerir = () => {
      const t = normalizar(q('na_nombre').value);
      const hall = t.length < 3 ? [] : ctx.articulos.filter((a) => normalizar(a.nombre).includes(t)).slice(0, 6);
      contenedor.querySelector('[data-na-parecidos]').innerHTML = hall.length ? `<span>¿Es alguno de estos? </span>${hall.map((a) => `<button type="button" class="chip" data-na-usar="${a.id}">${esc(a.nombre)}</button>`).join('')}` : '';
    };
    q('na_nombre').addEventListener('input', sugerir); sugerir();
    contenedor.addEventListener('click', async (ev) => {
      const usar = ev.target.closest('[data-na-usar]');
      if (usar) return cerrar(ctx.articulos.find((a) => String(a.id) === usar.dataset.naUsar));
      if (ev.target.closest('[data-na-cancelar]')) return cerrar(null);
      if (!ev.target.closest('[data-na-guardar]')) return;
      const nombre = q('na_nombre').value.trim();
      if (!nombre) return q('na_nombre').focus();
      try {
        const id = await api.crearArticulo({ nombre, unidad: q('na_unidad').value, categoria: q('na_categoria').value, codigo: q('na_codigo').value.trim() });
        const art = { id, codigo: q('na_codigo').value.trim() || null, nombre: nombre.toUpperCase().replace(/\s+/g, ' '), unidad: q('na_unidad').value, categoria: q('na_categoria').value, revisado: sesion.esAdmin(), activo: true };
        ctx.articulos.push(art); ctx.articulos.sort((a, b) => a.nombre.localeCompare(b.nombre));
        aviso(`Artículo ${art.nombre} agregado.`);
        cerrar(art);
      } catch (e) { aviso(e.message, 'error'); }
    });
    q('na_nombre').focus();
  });
}

export const opcionesAlmacen = (lista, sel) => lista.map((a) => `<option value="${a.id}" ${String(a.id) === String(sel ?? '') ? 'selected' : ''}>${esc(a.nombre)}</option>`).join('');
export const opcionesGranja = (lista, sel) => lista.map((g) => `<option value="${g.id}" ${String(g.id) === String(sel ?? '') ? 'selected' : ''}>${esc(g.nombre)}</option>`).join('');
export const opcionesArea = (sel) => AREAS.map(([v, n]) => `<option value="${v}" ${v === (sel || '') ? 'selected' : ''}>${n}</option>`).join('');
