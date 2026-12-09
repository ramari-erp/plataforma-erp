// Api falsa para Aves: extiende la de granjas con registro diario, inventario, parvadas, consumos y gastos.
import { api as base } from './api_falsa_granjas.js';

const p2 = (x) => String(x).padStart(2, '0');
const iso = (d) => `${d.getFullYear()}-${p2(d.getMonth() + 1)}-${p2(d.getDate())}`;
const dia = (n) => { const d = new Date(); d.setDate(d.getDate() + n); return iso(d); };
const GRANJAS = [{ id: 2, nombre: 'Durazno', aves: 164000, post: 0.72 }, { id: 7, nombre: 'Paraíso', aves: 39200, post: 0.74 }, { id: 8, nombre: 'Princesita', aves: 64700, post: 0.69 }];
const CASETAS_PARAISO = [{ id: 84, nombre: 'Caseta 1', aves: 13000 }, { id: 85, nombre: 'Caseta 2', aves: 13100 }, { id: 86, nombre: 'Caseta 3', aves: 13100 }];

// 40 días de historia por granja (Paraíso por caseta los últimos 10 días; la caseta 3 baja su postura ayer)
const granjaDia = [], diario = [];
for (const g of GRANJAS) {
  for (let i = -40; i <= -1; i++) {
    const f = dia(i), ola = Math.sin(i / 5) * 0.02, aves = g.aves - (i + 40) * 15;
    const huevos = Math.round(aves * (g.post + ola)), mort = 10 + ((i * 7) % 13 + 13) % 13;
    const fila = { fecha: f, granja_id: g.id, granja: g.nombre, renglones: 1, casetas: g.id === 7 && i >= -10 ? 3 : 0, aves, mortalidad: mort,
      huevo_linea: Math.round(huevos * 0.9), huevo_sucio: Math.round(huevos * 0.03), huevo_semisucio: Math.round(huevos * 0.03), huevo_jumbo: Math.round(huevos * 0.01),
      huevo_roto: Math.round(huevos * 0.025), huevo_blando: huevos - Math.round(huevos * 0.9) - 3 * Math.round(huevos * 0.03) - Math.round(huevos * 0.025) + Math.round(huevos * 0.03) * 0,
      huevos, cajas: +(huevos / 360).toFixed(1), kg_huevo: +(huevos * 0.0625).toFixed(3), peso_huevo_g: 62.5, postura_pct: +((100 * huevos) / aves).toFixed(2), mortalidad_pct: 0.01 };
    granjaDia.push(fila);
    if (g.id === 7 && i >= -10) {
      CASETAS_PARAISO.forEach((c, k) => {
        const p = k === 2 && i === -1 ? 0.6 : g.post + ola;
        const h = Math.round(c.aves * p);
        diario.push({ id: diario.length + 1, fecha: f, granja_id: 7, granja: 'Paraíso', caseta_id: c.id, caseta: c.nombre, lote_id: 2, parvada: 'PARAÍSO BOVANS',
          mortalidad: 4, huevo_linea: h, huevo_sucio: 0, huevo_semisucio: 0, huevo_jumbo: 0, huevo_roto: 0, huevo_blando: 0, huevos: h, cajas: +(h / 360).toFixed(1),
          peso_huevo_g: 62, kg_huevo: +(h * 0.062).toFixed(3), aves: c.aves, postura_pct: +((100 * h) / c.aves).toFixed(2) });
      });
    }
  }
}
// Crianza La Red: 50 días con peso del ave y tolvas
for (let i = -40; i <= -1; i++) {
  granjaDia.push({ fecha: dia(i), granja_id: 1, granja: 'La Red', renglones: 1, casetas: 0, aves: 122500 - (i + 40) * 12, mortalidad: 12, huevo_linea: 0, huevo_sucio: 0,
    huevo_semisucio: 0, huevo_jumbo: 0, huevo_roto: 0, huevo_blando: 0, huevos: 0, cajas: 0, kg_huevo: 0, postura_pct: 0, peso_ave_g: i % 7 === 0 || i === -1 ? 600 + i * 11 : null });
}
const inventario = [
  { granja_id: 2, granja: 'Durazno', caseta_id: null, caseta: null, al_dia: dia(-1), aves: 163400, lote_id: 1 },
  { granja_id: 7, granja: 'Paraíso', caseta_id: null, caseta: null, al_dia: dia(-11), aves: 0, lote_id: 2 },
  ...CASETAS_PARAISO.map((c) => ({ granja_id: 7, granja: 'Paraíso', caseta_id: c.id, caseta: c.nombre, al_dia: dia(-1), aves: c.aves, lote_id: 2 })),
  { granja_id: 8, granja: 'Princesita', caseta_id: null, caseta: null, al_dia: dia(-1), aves: 64100, lote_id: 3 },
  { granja_id: 1, granja: 'La Red', caseta_id: 45, caseta: 'Caseta 1', al_dia: dia(-1), aves: 19600, lote_id: 4 },
];
const parvadas = [
  { lote_id: 1, codigo: 'DURAZNO BOVANS', granja_id: 2, granja: 'Durazno', etapa: 'postura', linea_genetica: 'Bovans', edad_semanas: 74, aves: 163400, costo_ave_inicio: 62.26, fecha_valor: dia(-40), valor_desecho_ave: 5.1, kg_huevo_ave: 10.97, depreciacion_kg: 5.2105, casetas: null, curva: 'Bovans White', desempeno_pct: 84.2, semana_desecho: 100 },
  { lote_id: 2, codigo: 'PARAÍSO BOVANS', granja_id: 7, granja: 'Paraíso', etapa: 'postura', linea_genetica: 'Bovans', edad_semanas: 53, aves: 39200, costo_ave_inicio: null, fecha_valor: null, valor_desecho_ave: 5.1, kg_huevo_ave: 25, depreciacion_kg: null, casetas: 'Caseta 1, Caseta 2, Caseta 3', curva: 'Bovans White', desempeno_pct: 78.5, semana_desecho: 100, fecha_inicio: dia(-68) },
  { lote_id: 3, codigo: 'PRINCESITA HY-LINE', granja_id: 8, granja: 'Princesita', etapa: 'postura', linea_genetica: 'Hy-Line', edad_semanas: 118, aves: 64100, costo_ave_inicio: 15.83, fecha_valor: dia(-40), valor_desecho_ave: 5.1, kg_huevo_ave: 25, depreciacion_kg: 0.4292, casetas: null },
  { lote_id: 4, codigo: 'RMR 2027-1', granja_id: 1, granja: 'La Red', granja_crianza_id: 1, etapa: 'crianza', linea_genetica: 'Bovans White', edad_semanas: 9, fecha_nacimiento: dia(-63), curva: 'Bovans White', aves: 19600, aves_recibidas: 20000, costo_compra: 350000, valor_desecho_ave: 5.1, kg_huevo_ave: 25, casetas: 'Caseta 1' },
];
let consumos = [
  { fecha: dia(-2), tipo: 'almacen', id: 5, rubro: 'vacuna', concepto: 'SUIGEN PCV 100ML', cantidad: 4, unidad: 'frasco', importe: 1520, sin_costo: false, detalle: 'De Paraíso · Aves', capturado_por: 'Médico veterinario', se_puede_quitar: true },
  { fecha: dia(-3), tipo: 'gasto', id: 1, rubro: 'gas', concepto: 'Gas de calentadores', cantidad: 300, unidad: 'litro', importe: 3600, sin_costo: false, detalle: 'Gasto directo', capturado_por: 'Encargado', se_puede_quitar: true },
];
const movs = [{ id: 11, fecha: dia(-5), granja_id: 7, granja: 'Paraíso', caseta_id: 84, caseta: 'Caseta 1', parvada: 'PARAÍSO BOVANS', tipo: 'venta', cantidad: -300, venta_id: 40, notas: null }];

export const api = {
  ...base,
  async avesGranjaDia(desde, hasta) { return granjaDia.filter((x) => x.fecha >= desde && x.fecha <= hasta); },
  async avesDiario({ granja, desde, hasta }) { return diario.filter((x) => (!granja || x.granja_id === granja) && x.fecha >= desde && x.fecha <= hasta); },
  async avesInventario() { return inventario; },
  async alimentoAves(desde, hasta) {
    const out = [];
    for (let i = -40; i <= -1; i += 2) for (const g of GRANJAS) { const f = dia(i); if (f >= desde && f <= hasta) out.push({ fecha: f, granja_id: g.id, granja: g.nombre, kg: Math.round(g.aves * 0.11 * 2), costo: g.aves * 0.11 * 2 * 6.2 }); }
    return out;
  },
  async guardarAvesDia(granja, fecha, renglones) { window.__dia = { granja, fecha, renglones }; return renglones.length; },
  async repartirAvesCasetas(granja, fecha, casetas) { window.__reparto = { granja, fecha, casetas }; return 1; },
  async avesMovimientos() { return movs; },
  async ventasAves() { return [{ venta_id: 40, fecha: dia(-5), cliente: 'RASTRO LA PAZ', granja_id: 7, granja: 'Paraíso', aves_vendidas: 500, aves_ligadas: 300 }]; },
  async registrarMovimientoAves(m) { window.__mov = m; return 12; },
  async eliminarMovimientoAves(id) { window.__movQuitado = id; },
  async parvadas() { return parvadas; },
  async crearParvada(p) { window.__parvada = p; return 9; },
  async guardarParvada(l, p) { window.__parvadaEditada = { l, p }; },
  async editarParvada(l, p) { window.__parvadaEditada = { l, p }; },
  async costoCrianza() { return [{ rubro: 'compra de pollita', importe: 350000, movimientos: 1 }, { rubro: 'alimento', importe: 410000, movimientos: 30 }, { rubro: 'luz', importe: 60000, movimientos: 2 }, { rubro: 'vacuna', importe: 19000, movimientos: 3 }]; },
  async trasladarParvada(lote, fecha, destino, casetas, costo) { window.__traslado = { lote, fecha, destino, casetas, costo }; return 42.0513; },
  async semanasParvadas() {
    const out = [];
    for (const [lote, parvada, gid, granja, curva, s0, est0, real0] of [[1, 'DURAZNO BOVANS', 2, 'Durazno', 'Bovans White', 64, 90, 78], [2, 'PARAÍSO BOVANS', 7, 'Paraíso', 'Bovans White', 43, 95.4, 77]]) {
      for (let k = 0; k < 9; k++) out.push({ lote_id: lote, parvada, granja_id: gid, granja, curva, semana: s0 + k, dias: 7, postura_real: real0 - k * 0.6, postura_estandar: est0 - k * 0.35,
        pct_estandar: (100 * (real0 - k * 0.6)) / (est0 - k * 0.35), peso_real: 62.4, peso_estandar: 63.1 });
    }
    out.push({ lote_id: 4, parvada: 'RMR 2027-1', granja_id: 1, granja: 'La Red', curva: 'Bovans White', semana: 8, dias: 7, postura_real: null, postura_estandar: 0, pct_estandar: null });
    return out;
  },
  async kgEsperadosCurva(lote, desde, semana) { window.__curva = { lote, desde, semana }; return 17.11; },
  async tolvasAves(granja, desde, hasta) {
    const out = []; let kg = 30000;
    for (let i = -30; i <= -1; i++) { const llego = i % 3 === 0 ? 18000 : 0; const antes = kg; kg = kg - 6500 + llego; const f = dia(i);
      if (f >= desde && f <= hasta) out.push({ fecha: f, kg, pct: Math.round(kg / 730), lecturas: 2, kg_antes: antes, kg_llego: llego, consumo_kg: antes + llego - kg, dias: 1 }); }
    return out;
  },
  async tolvas() {
    return [[45, 2, 18220], [46, 2, 18220], [84, 1, 12000], [85, 1, 12000], [86, 1, 12000]].flatMap(([c, n, cap], k) =>
      Array.from({ length: n }, (_, j) => ({ id: 500 + k * 10 + j, caseta_id: c, nombre: `Tolva ${j + 1}`, capacidad_kg: cap, activa: true })));
  },
  async lecturasTolvas(granja) { return granja === 1 ? [{ caseta_id: null, tolva_id: null, kg: 17100, pct: 46 }] : [{ caseta_id: 84, tolva_id: 520, kg: 6000, pct: 50 }]; },
  async guardarLecturasTolvas(granja, fecha, lecturas) { window.__tolvas = { granja, fecha, lecturas }; return lecturas.length; },
  async curvaEstandar() { return Array.from({ length: 17 }, (_, k) => ({ semana: k + 1, peso_ave_min: 60 + k * 70, peso_ave_max: 64 + k * 74, peso_ave_g: 62 + k * 72, consumo_g: 9 + k * 4, mortalidad_acum_pct: 1 + k * 0.1 })); },
  async bodegaHuevo(granja, desde, hasta) {
    const cal = ['huevo_linea', 'huevo_sucio', 'huevo_semisucio', 'huevo_jumbo', 'huevo_roto', 'huevo_blando'];
    const out = [];
    for (let i = -15; i <= -1; i++) { const f = dia(i); if (f > hasta) continue;
      cal.forEach((c, k) => out.push({ fecha: f, calidad: c, producido: k === 0 ? 27000 : 800, vendido: k === 0 && i % 2 === 0 ? 50400 : 0, conteo: k === 0 ? 3600 * ((i + 15) % 4) + (i === -3 ? -720 : 0) : 300 * ((i + 15) % 3) })); }
    out.push({ fecha: dia(-2), calidad: null, producido: 0, vendido: 3600, conteo: null });
    return out;
  },
  async conteosBodega() { return [{ calidad: 'huevo_linea', piezas: 5430 }]; },
  async guardarBodegaHuevo(granja, fecha, conteos) { window.__bodega = { granja, fecha, conteos }; return conteos.length; },
  async depreciacionAves() { return [
    { granja_id: 2, granja: 'Durazno', lote_id: 1, parvada: 'DURAZNO BOVANS', kg_huevo: 220000, depreciacion: 503000, perdida_mortalidad: 170000, valor_ave: 59.1, aves: 163400 },
    { granja_id: 8, granja: 'Princesita', lote_id: 3, parvada: 'PRINCESITA HY-LINE', kg_huevo: 87000, depreciacion: 37300, perdida_mortalidad: 25000, valor_ave: 15.2, aves: 64100 }]; },
  async existenciasAves() { return [
    { almacen_id: 12, almacen: 'Paraíso · Aves', articulo_id: 5, articulo: 'SUIGEN PCV 100ML', unidad: 'frasco', categoria: 'vacuna', existencia: 20, costo_promedio: 380 },
    { almacen_id: 3, almacen: 'Paraíso · General', articulo_id: 8, articulo: 'ESCOBA', unidad: 'pieza', categoria: 'limpieza y desinfección', existencia: 12, costo_promedio: 45 }]; },
  async consumosAves() { return consumos; },
  async registrarConsumoAves(granja, almacen, fecha, renglones, notas) { (window.__consumos ||= []).push({ granja, almacen, fecha, renglones, notas }); return 6; },
  async eliminarConsumoAves(id) { window.__consumoQuitado = id; consumos = consumos.filter((x) => !(x.tipo === 'almacen' && x.id === id)); },
  async guardarGastoGranja(g, id) { window.__gasto = { g, id }; return 2; },
  async eliminarGastoGranja(id) { window.__gastoQuitado = id; },
};
