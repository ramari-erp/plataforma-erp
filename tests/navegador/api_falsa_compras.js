// Api falsa para Compras y pagos: extiende la general (almacén, ventas, cobranza) con compras, pagos, cuentas y revisión.
import { api as base } from './api_falsa.js';

const p2 = (x) => String(x).padStart(2, '0');
const dia = (n) => { const d = new Date(); d.setDate(d.getDate() + n); return `${d.getFullYear()}-${p2(d.getMonth() + 1)}-${p2(d.getDate())}`; };
const w = () => window;
let proveedores = [{ id: 1, nombre: 'LANDUS', rfc: 'LAN010101AA1' }, { id: 2, nombre: 'VETERINARIA DEL NORTE', rfc: 'VNO010101AAA' }, { id: 3, nombre: 'CONCRETOS RV', rfc: null }];
const compras = [
  { id: 7, fecha: dia(-45), proveedor_id: 2, proveedor: 'VETERINARIA DEL NORTE', razon_social: 'Pecuaria Real Victoria', moneda: 'MXN', destino: 'almacen', almacen: 'ALMACÉN CENTRAL',
    forma_pago: 'credito', entrega: 'parcial', subtotal: 7000, iva: 640, total: 7640, pagado: 2000, saldo: 5640, estado_pago: 'parcial', dias_sin_pagar: 45, facturas: 'A-1001', n_facturas: 1, n_xml: 1, conceptos: 'SUIGEN PCV 100ML, GUANTES' },
  { id: 8, fecha: dia(-3), proveedor_id: 3, proveedor: 'CONCRETOS RV', razon_social: 'Pecuaria Real Victoria', moneda: 'MXN', destino: 'granja', granja: 'Paraíso', area: null, contrato_id: 1, contrato: '6 planchas de concreto',
    forma_pago: 'credito', entrega: 'llego', subtotal: 200000, iva: 32000, total: 232000, pagado: 0, saldo: 232000, estado_pago: 'pendiente', dias_sin_pagar: 3, facturas: 'C-77', n_facturas: 1, n_xml: 0, conceptos: 'Plancha 1 y 2' },
  { id: 10, fecha: dia(-20), proveedor_id: 2, proveedor: 'VETERINARIA DEL NORTE', razon_social: 'Pecuaria Real Victoria', moneda: 'USD', tipo_cambio: 20, destino: 'almacen', almacen: 'ALMACÉN CENTRAL',
    forma_pago: 'credito', entrega: 'llego', subtotal: 500, iva: 0, total: 500, pagado: 0, saldo: 500, estado_pago: 'pendiente', dias_sin_pagar: 20, facturas: 'USA-9', n_facturas: 1, n_xml: 1, conceptos: 'VACUNA IMPORTADA' },
  { id: 9, fecha: dia(-1), proveedor_id: 1, proveedor: 'LANDUS', razon_social: 'Agropecuaria Maront', moneda: 'MXN', destino: 'planta', forma_pago: 'contado', entrega: 'llego',
    subtotal: 1000, iva: 0, total: 1000, pagado: 1000, saldo: 0, estado_pago: 'pagada', dias_sin_pagar: null, facturas: null, n_facturas: 0, n_xml: 0, conceptos: 'Flete' },
];
const egresos = [
  { id: 1, fecha: dia(-2), cuenta_id: 2, cuenta: 'BBVA PECUARIA 1234', moneda: 'MXN', razon_social: 'Pecuaria Real Victoria', monto: 2000, forma: 'transferencia', referencia: 'TRF 1', proveedor: 'VETERINARIA DEL NORTE',
    aplicado: 2000, aplicado_a: 'Compra #7', comprobantes: ['pagos/1.jpg'], revisado: true, duda: false, capturado_por: 'Compras' },
  { id: 2, fecha: dia(-1), cuenta_id: 1, cuenta: 'CAJA (EFECTIVO)', moneda: 'MXN', monto: 35000, forma: 'efectivo', categoria: 'Luz', beneficiario: 'CFE', aplicado: 0, comprobantes: [], revisado: false, duda: false, capturado_por: 'Compras' },
  { id: 3, fecha: dia(-1), cuenta_id: 1, cuenta: 'CAJA (EFECTIVO)', moneda: 'MXN', monto: 5000, forma: 'efectivo', categoria: 'Familia', familiar: 'HUMBERTO', aplicado: 0, comprobantes: ['pagos/2.pdf'], revisado: false, duda: true, comentario_revision: '¿Para qué fue?', capturado_por: 'Compras' },
];

export const api = {
  ...base,
  async miPerfil() { return w().__perfilPrueba || { id: 'a', nombre: 'Rafael', rol: 'administrador', activo: true, modulos: ['compras'], captura: ['compras'] }; },
  async proveedoresCompras() { return proveedores.slice(); },
  async empresasFacturaRfc() { return [{ id: 1, nombre: 'Pecuaria Real Victoria', rfc: 'PRV990101AB1', activa: true }, { id: 2, nombre: 'Agropecuaria Maront', rfc: null, activa: true }]; },
  async granjas() { return [{ id: 3, nombre: 'Durazno', activa: true }, { id: 7, nombre: 'Paraíso', activa: true }, { id: 1, nombre: 'La Red', activa: true }]; },
  async contratosProveedor() { return [{ id: 1, fecha: dia(-10), proveedor_id: 3, proveedor: 'CONCRETOS RV', descripcion: '6 planchas de concreto', monto: 600000, moneda: 'MXN', granja: 'Paraíso', cerrado: false, facturado: 232000, pagado: 100000 }]; },
  async parvadas() { return [{ lote_id: 4, codigo: 'LA RED OCT 2026', granja: 'La Red', etapa: 'crianza' }]; },
  async categoriasEgreso() { return [{ id: 1, nombre: 'Nómina', rubro: 'personal' }, { id: 2, nombre: 'Luz', rubro: 'luz' }, { id: 16, nombre: 'Familia', rubro: null }, { id: 17, nombre: 'Otros', rubro: 'otros' }]; },
  async familiares() { return ['LUPITA', 'HUMBERTO', 'ALEJANDRO', 'RAMON', 'JOSEFINA', 'PAULINA', 'ENRIQUE'].map((nombre, i) => ({ id: i + 1, nombre })); },
  async productosCompra() { return [{ id: 1, codigo: 'SER00012', nombre: 'SERVICIO DE FLETE', unidad: 'servicio', rubro: 'fletes', revisado: true, activo: true },
    { id: 2, codigo: 'SER00013', nombre: 'SERVICIO FLETE POR CAJA', unidad: 'servicio', rubro: 'fletes', revisado: true, activo: true },
    { id: 3, codigo: 'FER00450', nombre: 'CINTA DE TEFLON', unidad: 'pieza', rubro: 'mantenimiento', revisado: true, activo: true },
    { id: 4, codigo: null, nombre: 'HONORARIOS CONTABLES', unidad: 'servicio', rubro: 'otros', revisado: false, activo: true },
    { id: 5, codigo: 'MP00021', nombre: 'VIMIFOS 21%', unidad: 'kg', rubro: 'alimento', revisado: false, activo: true }]; },
  async nombresProductos() { return [{ id: 1, nombre: 'FLETE TORTON GDL-TEPA', producto_id: 1, articulo_id: null, clave: 'prod:1', nombre_catalogo: 'SERVICIO DE FLETE' }]; },
  async agregarNombreProducto(destino, nombre) { w().__otroNombre = { destino, nombre }; return 5; },
  async quitarMateriaPrimaProducto(id) { w().__mpQuitada = id; },
  async quitarNombreProducto(id) { w().__nombreQuitado = id; },
  async productosParecidos() { return [{ a_id: 2, a_nombre: 'SERVICIO FLETE POR CAJA', a_usos: 3, b_id: 1, b_nombre: 'SERVICIO DE FLETE', b_usos: 8, motivo: 'letra cambiada' }]; },
  async fusionarProductosCompra(conservar, quitar) { (w().__fusionProd ||= []).push({ conservar, quitar }); return quitar.length; },
  async marcarProductosDistintos(a, b) { (w().__prodDistintos ||= []).push([a, b]); },
  async relacionarProductoCompra(nuevo, destino) { w().__relacion = { nuevo, destino }; },
  async corregirProductoCompra(id, c) { (w().__productos ||= []).push({ id, c }); },
  async proveedoresTodos() { return [{ id: 1, nombre: 'LANDUS AGRICOLA', rfc: 'LAN010101AA1', giro: 'materia prima', activo: true },
    { id: 4, nombre: 'LABORATORIOS ECOZOO SA DE CV', rfc: null, giro: 'medicamento', activo: true }, { id: 5, nombre: 'MULTIMERCADO FORRAJERO SA DE CV', rfc: null, giro: 'materia prima', activo: true },
    { id: 6, nombre: 'MILTIMERCADO', rfc: null, giro: null, activo: true }, { id: 7, nombre: 'INAMOSA', rfc: null, giro: null, activo: true }, { id: 8, nombre: 'INOMOSA', rfc: null, giro: null, activo: true }]; },
  async proveedoresParecidos() { return [{ a_id: 7, a_nombre: 'INAMOSA', a_rfc: null, a_usos: 3, b_id: 8, b_nombre: 'INOMOSA', b_rfc: null, b_usos: 1, motivo: 'letra cambiada' },
    { a_id: 5, a_nombre: 'MULTIMERCADO FORRAJERO SA DE CV', a_rfc: null, a_usos: 12, b_id: 6, b_nombre: 'MILTIMERCADO', b_rfc: null, b_usos: 2, motivo: 'uno dentro de otro' }]; },
  async fusionarProveedores(conservar, quitar) { (w().__fusiones ||= []).push({ conservar, quitar }); return quitar.length; },
  async marcarProveedoresDistintos(a, b) { (w().__distintos ||= []).push([a, b]); },
  async guardarProveedor(id, c) { w().__proveedorGuardado = { id, c }; },
  async compras() { return compras.slice(); },
  async comprasPorPagar() { return compras.filter((c) => c.saldo > 0); },
  async compraDetalle(id) {
    return { renglones: [{ id: 1, compra_id: id, articulo_id: 2, concepto: 'BAYTRIL', cantidad: 10, precio: 400, lleva_iva: true, cantidad_recibida: id === 7 ? 5 : 0 }],
      facturas: [{ id: 1, serie: 'A', folio: '1001', uuid: 'AAAA-1111', total: 7640, xml_ruta: 'compras/1.xml' }] };
  },
  async guardarCompra(compra, renglones, facturas, id) { w().__compra = { compra, renglones, facturas, id }; return id || 20; },
  async eliminarCompra(id) { w().__compraEliminada = id; },
  async subirArchivo(bucket, carpeta, archivo) { (w().__subidos ||= []).push([bucket, archivo.name]); return `${carpeta}/${archivo.name}`; },
  async ligasArchivos(bucket, rutas) { return rutas.map(() => 'data:image/gif;base64,R0lGODlhAQABAAAAACw='); },
  async llegadasPorPagar() { return [{ llegada_id: 2, fecha: dia(-6), proveedor_id: 1, proveedor: 'LANDUS', materia_prima: 'SORGO', kg_neto: 30210, precio_kg: 5.12, total: 154675.2, pagado: 50000, saldo: 104675.2, factura: 'A-123', dias: 6 }]; },
  async egresos() { return egresos.slice(); },
  async facturasPorUuid(u) { w().__uuids = u; return [{ id: 1, uuid: 'AAAA-1111', compra_id: 7, total: 3000, moneda: 'MXN' }, { id: 2, uuid: 'BBBB-2222', compra_id: 10, total: 500, moneda: 'USD' }].filter((x) => u.includes(x.uuid)); },
  async aplicacionesEgreso(id) { return id === 1 ? [{ egreso_id: 1, compra_id: 7, monto: 2000 }] : []; },
  async guardarEgreso(e, aplicaciones, id) { w().__egreso = { e, aplicaciones, id }; return id || 30; },
  async eliminarEgreso(id) { w().__egresoEliminado = id; },
  async fijarComprobantes(id, rutas) { w().__comprobantes = { id, rutas }; },
  async guardarContratoProveedor(c, id) { w().__contrato = { c, id }; return 2; },
  async saldosCuentas() {
    return [{ cuenta_id: 2, cuenta: 'BBVA PECUARIA 1234', tipo: 'banco', banco: 'BBVA', moneda: 'MXN', razon_social: 'Pecuaria Real Victoria', saldo_inicial: 500000, fecha_saldo: dia(-30), entradas: 204495, salidas: 137500, saldo: 566995, ultimo_movimiento: dia(-1) },
      { cuenta_id: 1, cuenta: 'CAJA (EFECTIVO)', tipo: 'caja', moneda: 'MXN', razon_social: null, saldo_inicial: 0, fecha_saldo: null, entradas: 50000, salidas: 40000, saldo: 10000, ultimo_movimiento: dia(-1) }];
  },
  async movimientosCuenta() { return [{ fecha: dia(-2), tipo: 'egreso', origen_id: 1, concepto: 'VETERINARIA DEL NORTE · Compra #7', entrada: 0, salida: 2000 }, { fecha: dia(-1), tipo: 'cobro', origen_id: 4, concepto: 'Pago de cliente · SUREXPORT', entrada: 9000, salida: 0 }]; },
  async guardarTraspaso(t) { w().__traspaso = t; return 1; },
  async configurarCuenta(cuenta, saldo, fecha, empresa) { w().__cuenta = { cuenta, saldo, fecha, empresa }; },
  async guardarCuentaBancaria(d, id) { (w().__cuentasGuardadas ||= []).push({ d, id: id ?? null }); return id || 10; },
  async guardarRfcEmpresa(e, rfc) { w().__rfc = { e, rfc }; },
  async saldosFamilia() { return ['LUPITA', 'HUMBERTO'].map((n, i) => ({ familiar_id: i + 1, familiar: n, directo: i ? 5000 : 0, parte_general: 1000, total: i ? 6000 : 1000, movimientos: i })); },
  async generalesPorProrratear() { return [{ fecha: dia(-1), origen: 'egreso', origen_id: 2, granja: null, concepto: 'Luz · CFE', rubro: 'luz', importe: 35000, detalle: '' },
    { fecha: dia(-3), origen: 'compra', origen_id: 8, granja: 'Paraíso', concepto: 'Plancha 1 y 2', rubro: 'activo fijo', importe: 200000, detalle: 'CONCRETOS RV · granja sin área' }]; },
  async soyRevisorPagos() { return w().__revisor ?? true; },
  async egresosRevision() { return egresos.map((x) => ({ ...x })); },
  async revisarEgreso(id, revisado, duda, comentario) { (w().__revision ||= []).push({ id, revisado, duda, comentario }); },
  async comprasPorLlegar() {
    return [{ compra_id: 7, fecha: dia(-4), proveedor: 'VETERINARIA DEL NORTE', almacen_id: 1, almacen: 'ALMACÉN CENTRAL', facturas: '1001', renglon_id: 1, articulo_id: 2, articulo: 'BAYTRIL', unidad: 'frasco', cantidad: 10, recibida: 5, pendiente: 5, dias: 4 },
      { compra_id: 7, fecha: dia(-4), proveedor: 'VETERINARIA DEL NORTE', almacen_id: 1, almacen: 'ALMACÉN CENTRAL', facturas: '1001', renglon_id: 2, articulo_id: 3, articulo: 'CLAVOS', unidad: 'pieza', cantidad: 2, recibida: 0, pendiente: 2, dias: 4, piezas_por_unidad: 100 }];
  },
  async recibirCompra(compra, fecha, renglones, notas) { w().__recibir = { compra, fecha, renglones, notas }; return 5; },
  async facturarVentas(numero, empresa, fecha, ventas) { w().__facturar = { numero, empresa, fecha, ventas }; return ventas.length; },
};
