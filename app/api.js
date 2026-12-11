// Única puerta a la base de datos. Las pantallas solo usan `api`.
import { createClient } from 'https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.110.1/+esm';
import { SUPABASE_URL, SUPABASE_KEY } from './config.js';

const sb = createClient(SUPABASE_URL, SUPABASE_KEY);

function traducir(error) {
  const m = `${error.message || ''} ${error.code || ''}`;
  if (/Invalid login credentials/i.test(m)) return 'Correo o contraseña incorrectos.';
  if (/Email not confirmed/i.test(m)) return 'El correo no está confirmado. Pide al administrador que lo confirme en Supabase.';
  if (/row-level security|42501/i.test(m)) return 'No tienes permiso para capturar en este módulo.';
  if (/duplicate key|23505/i.test(m)) return 'Ese registro ya existe.';
  if (/check constraint|23514/i.test(m)) return 'Hay un dato fuera de rango (revisa kilos y precio).';
  if (/Failed to fetch|NetworkError/i.test(m)) return 'Sin conexión a internet. Intenta de nuevo.';
  return error.message || 'Ocurrió un error.';
}

function ok({ data, error }) {
  if (error) throw new Error(traducir(error));
  return data;
}

export const api = {
  // Sesión
  async sesion() { return (await sb.auth.getSession()).data.session; },
  async entrar(email, password) { return ok(await sb.auth.signInWithPassword({ email, password })); },
  async salir() { await sb.auth.signOut(); },
  alCambiarSesion(cb) { sb.auth.onAuthStateChange((_evento, sesion) => cb(sesion)); },
  async miPerfil() { return (ok(await sb.rpc('mi_perfil')) || [])[0] || null; },

  // Catálogos
  async modulos() { return ok(await sb.from('modulos').select('codigo,nombre,orden,grupo,activo').eq('activo', true).order('orden')); },
  async granjas() {
    return ok(await sb.from('granjas').select('id,nombre,activa,superficie_ha,notas').order('nombre'));
  },
  async casetas() {
    return ok(await sb.from('v_casetas').select('*').order('granja').order('area').order('orden'));
  },
  async tolvas() {
    return ok(await sb.from('tolvas').select('id,caseta_id,nombre,capacidad_kg,activa').order('nombre'));
  },
  async granjaAreas() {
    return ok(await sb.from('v_granja_areas').select('granja_id,granja,activa,area').order('granja'));
  },
  async materias() {
    return ok(await sb.from('materias_primas').select('id,nombre,categoria').eq('activa', true).order('nombre'));
  },
  async gruposAlmacen() {
    return ok(await sb.from('grupos_almacen').select('id,nombre').order('orden'));
  },
  // Cualquier capturista de planta; queda por revisar hasta que el administrador la revisa.
  async crearMateriaPrima({ nombre, categoria, presentacion, grupoId }) {
    const filas = ok(await sb.rpc('crear_materia_prima', {
      p_nombre: nombre, p_categoria: categoria, p_presentacion: presentacion || null, p_grupo_almacen_id: grupoId || null,
    }));
    return filas[0];
  },
  async materiasCatalogo() {
    return ok(await sb.from('v_materias_primas').select('*').order('revisada').order('nombre'));
  },
  async actualizarMateria(id, campos) {
    return ok(await sb.from('materias_primas').update(campos).eq('id', id));
  },
  // ---- Ventas ----
  async clientes() {
    return ok(await sb.from('clientes').select('id,nombre,rfc,razon_social').eq('activo', true).order('nombre'));
  },
  async crearCliente({ nombre, rfc }) {
    return ok(await sb.from('clientes').insert({ nombre, rfc: rfc || null }).select('id,nombre,rfc,razon_social').single());
  },
  async actualizarCliente(id, campos) {
    return ok(await sb.from('clientes').update(campos).eq('id', id));
  },
  async empresasFacturaRfc() { return ok(await sb.from('empresas_factura').select('id,nombre,rfc,activa').order('id')); },
  async empresasFactura() {
    return ok(await sb.from('empresas_factura').select('id,nombre').eq('activa', true).order('id'));
  },
  async calidadesVenta(especie) {
    return ok(await sb.from('calidades_venta').select('nombre').eq('especie', especie).eq('activa', true).order('orden'));
  },
  async presentacionesVenta(especie) {
    return ok(await sb.from('presentaciones_venta').select('nombre,kg_por_caja').eq('especie', especie).order('orden'));
  },
  async productosVenta() {
    return ok(await sb.from('productos_venta').select('id,nombre,unidad,area,precio_sugerido').eq('activo', true).order('nombre'));
  },
  async crearProductoVenta({ nombre, unidad, area }) {
    return ok(await sb.from('productos_venta').insert({ nombre, unidad, area: area || null }).select('id,nombre,unidad,area,precio_sugerido').single());
  },
  async ventas({ especie, desde, hasta, cliente, conSaldo, moneda } = {}) {
    let q = sb.from('v_ventas').select('*').order('fecha', { ascending: false }).order('id', { ascending: false }).limit(500);
    if (especie) q = q.eq('especie', especie);
    if (moneda) q = q.eq('moneda', moneda);
    if (desde) q = q.gte('fecha', desde);
    if (hasta) q = q.lte('fecha', hasta);
    if (cliente) q = q.eq('cliente_id', cliente);
    if (conSaldo) q = q.gt('saldo', 0);
    return ok(await q);
  },
  async renglonesVenta(ventaId) {
    return ok(await sb.from('v_venta_renglones').select('*').eq('venta_id', ventaId).order('id'));
  },
  async guardarVenta(venta, renglones, id = null) {
    return ok(await sb.rpc('guardar_venta', { p_venta: venta, p_renglones: renglones, p_id: id }));
  },
  async cuentasBancarias() {
    return ok(await sb.from('cuentas_bancarias').select('id,nombre,tipo,banco,numero,clabe,empresa_factura_id,moneda,activa').order('nombre'));
  },
  async crearCuentaBancaria(d) {
    const id = ok(await sb.rpc('guardar_cuenta_bancaria', { p: d, p_id: null }));
    return ok(await sb.from('cuentas_bancarias').select('id,nombre,tipo,banco,numero,empresa_factura_id,moneda,activa').eq('id', id).single());
  },
  async guardarCuentaBancaria(d, id) { return ok(await sb.rpc('guardar_cuenta_bancaria', { p: d, p_id: id ?? null })); },
  async depositos({ desde, hasta, cuenta } = {}) {
    let q = sb.from('v_depositos').select('*').order('fecha', { ascending: false }).limit(1000);
    if (desde) q = q.gte('fecha', desde);
    if (hasta) q = q.lte('fecha', hasta);
    if (cuenta === 'sin') q = q.is('cuenta_id', null); else if (cuenta) q = q.eq('cuenta_id', cuenta);
    return ok(await q);
  },
  async facturasVenta(ventaId) {
    return ok(await sb.from('venta_facturas').select('numero,empresa_factura_id,monto,fecha').eq('venta_id', ventaId).order('id'));
  },
  // Fotos de la pesada (bucket privado 'pesadas').
  async subirFotoPesada(archivo) {
    const limpio = archivo.name.normalize('NFD').replace(/[^\w.-]+/g, '_');
    const ruta = `ventas/${new Date().toISOString().slice(0, 10)}/${Date.now()}_${Math.random().toString(36).slice(2, 7)}_${limpio}`;
    const { error } = await sb.storage.from('pesadas').upload(ruta, archivo, { upsert: false, contentType: archivo.type || undefined });
    if (error) throw new Error(`No se pudo subir la foto: ${error.message}`);
    return ruta;
  },
  async ligasFotosPesada(rutas) {
    if (!rutas?.length) return [];
    const { data, error } = await sb.storage.from('pesadas').createSignedUrls(rutas, 1800);
    if (error) throw new Error(error.message);
    return data.map((d) => d.signedUrl);
  },
  async fotosPesadaDe(ids) {
    return ok(await sb.from('ventas').select('id,fotos_pesada').in('id', ids));
  },
  async fijarFotosPesada(ventaId, rutas) {
    return ok(await sb.from('ventas').update({ fotos_pesada: rutas }).eq('id', ventaId));
  },
  async eliminarVenta(id) {
    return ok(await sb.from('ventas').delete().eq('id', id));
  },
  // ---- Cobranza ----
  async pagos({ cliente, desde, hasta } = {}) {
    let q = sb.from('v_pagos').select('*').order('fecha', { ascending: false }).order('id', { ascending: false }).limit(500);
    if (cliente) q = q.eq('cliente_id', cliente);
    if (desde) q = q.gte('fecha', desde);
    if (hasta) q = q.lte('fecha', hasta);
    return ok(await q);
  },
  async facturasVentas({ ventas, cliente, moneda } = {}) {
    let q = sb.from('v_facturas_venta').select('*').order('fecha_venta').order('id');
    if (ventas) q = q.in('venta_id', ventas);
    if (cliente) q = q.eq('cliente_id', cliente);
    if (moneda) q = q.eq('moneda', moneda);
    return ok(await q);
  },
  async aplicacionesPago(pagoId) {
    return ok(await sb.from('pago_aplicaciones').select('venta_id,factura_id,monto').eq('pago_id', pagoId));
  },
  async aplicacionesVenta(ventaId) {
    return ok(await sb.from('pago_aplicaciones').select('pago_id,monto').eq('venta_id', ventaId));
  },
  async registrarPago(pago, aplicaciones, id = null) {
    return ok(await sb.rpc('registrar_pago', { p_pago: pago, p_aplicaciones: aplicaciones, p_id: id }));
  },
  async eliminarPago(id) {
    return ok(await sb.from('pagos_cliente').delete().eq('id', id));
  },
  async saldosClientes() {
    return ok(await sb.from('v_saldos_clientes').select('*').order('cliente'));
  },
  async proveedores() {
    return ok(await sb.from('proveedores').select('id,nombre').eq('activo', true).order('nombre'));
  },
  async crearProveedor(nombre) {
    return ok(await sb.from('proveedores').insert({ nombre }).select('id,nombre').single());
  },

  // Planta
  async capacidad() { return ok(await sb.from('v_capacidad_planta').select('*').order('orden')); },
  async existencias() { return ok(await sb.from('v_existencias_mp').select('*').order('nombre')); },
  async llegadas({ desde, hasta, materia, contrato, pendientes } = {}) {
    let q = sb.from('v_llegadas').select('*')
      .order('fecha', { ascending: false }).order('id', { ascending: false }).limit(500);
    if (desde) q = q.gte('fecha', desde);
    if (hasta) q = q.lte('fecha', hasta);
    if (materia) q = q.eq('materia_prima_id', materia);
    if (contrato) q = q.eq('contrato_id', contrato);
    if (pendientes) q = q.neq('pendientes', '{}');
    return ok(await q);
  },

  // Contratos
  async contratos({ soloVigentes = false, materia } = {}) {
    let q = sb.from('v_contratos').select('*').order('fecha_fin', { ascending: true, nullsFirst: false }).order('id').limit(500);
    if (soloVigentes) q = q.eq('estado', 'abierto');
    if (materia) q = q.eq('materia_prima_id', materia);
    return ok(await q);
  },
  // Para avisar de folios repetidos antes de guardar (la base de datos también lo impide).
  async buscarFolioContrato(folio) {
    return ok(await sb.from('v_contratos').select('id,folio,proveedor,materia_prima').ilike('folio', folio.trim()).limit(1));
  },
  async buscarLlegadaPor(campo, valor) {   // campo: 'boleta' | 'factura'
    return ok(await sb.from('v_llegadas').select('id,fecha,materia_prima,boleta,factura').ilike(campo, valor.trim()).limit(5));
  },
  async crearContrato(datos) {
    return ok(await sb.from('contratos_mp').insert(datos).select('id').single());
  },
  async cambiarEstadoContrato(id, estado) {
    return ok(await sb.from('contratos_mp').update({ estado }).eq('id', id));
  },
  async cobertura() { return ok(await sb.from('v_cobertura_mp').select('*').order('nombre')); },
  async actualizarLlegada(id, datos) {
    return ok(await sb.from('llegadas_mp').update(datos).eq('id', id));
  },
  async eliminarLlegada(id) {
    return ok(await sb.from('llegadas_mp').delete().eq('id', id));
  },
  async crearNotaEntrada(n) {
    return ok(await sb.rpc('crear_nota_entrada', {
      p_fecha: n.fecha, p_proveedor_id: n.proveedorId, p_folio: n.folio, p_factura: n.factura, p_lineas: n.lineas,
      p_kg_bascula: n.kgBascula, p_ajustar: n.ajustar, p_precio_provisional: n.precioProvisional, p_notas: n.notas,
    }));
  },
  async facturaNota(notaId, factura) {
    return ok(await sb.rpc('factura_nota', { p_nota_id: notaId, p_factura: factura }));
  },
  async crearLlegada(datos) {
    return ok(await sb.from('llegadas_mp').insert(datos).select('id').single());
  },
  async formulas() {
    return ok(await sb.from('formulas').select('id,nombre,especie').eq('activa', true).order('nombre'));
  },
  // Cualquier capturista de planta; queda por revisar. copiarDe = id de la fórmula de la que copia ingredientes.
  async crearFormula({ nombre, especie, etapa, copiarDe }) {
    const filas = ok(await sb.rpc('crear_formula', { p_nombre: nombre, p_especie: especie, p_etapa: etapa || null, p_copiar_de: copiarDe || null }));
    return filas[0];
  },
  async formulasCatalogo() {
    return ok(await sb.from('v_formulas').select('*').order('revisada').order('nombre'));
  },
  async ingredientesFormula(formulaId) {
    return ok(await sb.from('v_formula_ingredientes').select('*').eq('formula_id', formulaId).order('kg_por_tonelada', { ascending: false }));
  },
  async actualizarFormula(id, campos) {
    return ok(await sb.from('formulas').update(campos).eq('id', id));
  },
  async formulaIngredientes(formulaId) {
    return ok(await sb.from('formula_ingredientes')
      .select('materia_prima_id,kg_por_tonelada').eq('formula_id', formulaId));
  },
  // { fecha, formulaId, kg, ingredientes: [{materia_prima_id, kg_por_tonelada}], extras: [{materia_prima_id, cantidad, unidad, nota}], notas, actualizarFormula }
  async guardarOrden(o) {
    return ok(await sb.rpc('guardar_orden', {
      p_fecha: o.fecha, p_formula_id: o.formulaId, p_kg: o.kg,
      p_ingredientes: o.ingredientes, p_extras: o.extras, p_notas: o.notas,
      p_actualizar_formula: !!o.actualizarFormula, p_orden_id: o.ordenId ?? null,
      p_granja_id: o.granjaId ?? null, p_area: o.area || null, p_kg_reales: o.kgReales ?? null,
    }));
  },
  async ordenes({ desde, hasta, granja, area, pendientesPesada, pesadaConjunta } = {}) {
    let q = sb.from('v_ordenes').select('*').order('fecha', { ascending: false }).order('id', { ascending: false }).limit(500);
    if (desde) q = q.gte('fecha', desde);
    if (hasta) q = q.lte('fecha', hasta);
    if (area) q = q.eq('area', area);
    if (pendientesPesada) q = q.eq('pendiente_pesada', true);
    if (pesadaConjunta) q = q.eq('pesada_conjunta_id', pesadaConjunta);
    if (granja === 'ninguna') q = q.is('granja_id', null);
    else if (granja) q = q.eq('granja_id', granja);
    return ok(await q);
  },
  async consumosOrden(ordenId) {
    return ok(await sb.from('v_orden_consumos').select('*').eq('orden_id', ordenId).order('es_extra').order('materia_prima'));
  },
  async extrasOrden(ordenId) {
    return ok(await sb.from('orden_extras').select('materia_prima_id,cantidad,unidad,nota').eq('orden_id', ordenId));
  },
  async ingredientesOrden(ordenId) {
    return ok(await sb.from('v_orden_ingredientes').select('materia_prima_id,kg_por_tonelada').eq('orden_id', ordenId));
  },
  // Varias órdenes cargadas y pesadas juntas: el total se reparte en proporción a lo ordenado.
  async registrarPesadaConjunta(ordenIds, kgTotal, pesadaId = null) {
    return ok(await sb.rpc('registrar_pesada_conjunta', { p_orden_ids: ordenIds, p_kg_total: kgTotal, p_pesada_id: pesadaId }));
  },
  async registrarPesada(ordenId, kgReales) {
    return ok(await sb.rpc('registrar_pesada', { p_orden_id: ordenId, p_kg_reales: kgReales }));
  },
  async eliminarOrden(ordenId) {
    return ok(await sb.from('ordenes_produccion').delete().eq('id', ordenId));
  },
  async inventarioInicial() {
    return ok(await sb.from('inventario_inicial').select('materia_prima_id,fecha,kg,costo_kg'));
  },
  // items: [{ materia_prima_id, kg, costo_kg }]
  async guardarInventarioInicial(fecha, items) {
    return ok(await sb.rpc('guardar_inventario_inicial', { p_fecha: fecha, p_items: items }));
  },
  // items: [{ materia_prima_id, kg_fisicos }] → devuelve [{ materia, kg_sistema, kg_fisicos, diferencia }]
  async registrarConteo(fecha, items) {
    return ok(await sb.rpc('registrar_conteo', { p_fecha: fecha, p_items: items }));
  },
  async conteos({ desde } = {}) {
    let q = sb.from('v_conteos').select('*').order('fecha', { ascending: false }).order('materia_prima').limit(500);
    if (desde) q = q.gte('fecha', desde);
    return ok(await q);
  },

  // Usuarios (solo administrador)
  async usuarios() { return ok(await sb.rpc('listar_usuarios')); },
  async guardarUsuario({ email, nombre, rol, ver, capturar, activo }) {
    return ok(await sb.rpc('guardar_perfil', {
      p_email: email, p_nombre: nombre, p_rol: rol, p_ver: ver, p_capturar: capturar, p_activo: activo,
    }));
  },

  async entradasGranja(granja, desde, hasta) { return ok(await sb.rpc('entradas_granja', { p_granja: granja, p_desde: desde, p_hasta: hasta })); },
  // ---- Almacén ----
  async almacenes() { return ok(await sb.from('almacenes').select('id,nombre,granja_id,area,activo').eq('activo', true).order('id')); },
  async misGranjas() { return ok(await sb.from('perfil_granjas').select('granja_id')); },
  async granjasUsuario(perfil) { return ok(await sb.from('perfil_granjas').select('granja_id').eq('perfil_id', perfil)); },
  async guardarGranjasUsuario(perfil, granjas) { return ok(await sb.rpc('guardar_granjas_usuario', { p_perfil: perfil, p_granjas: granjas })); },
  async articulos() {   // de 1,000 en 1,000 (Supabase entrega máximo 1,000 por consulta)
    const todos = [];
    for (let desde = 0; ; desde += 1000) {
      const parte = ok(await sb.from('articulos').select('id,codigo,nombre,unidad,categoria,minimo,revisado,activo,piezas_por_paquete,presentacion').order('nombre').order('id').range(desde, desde + 999));
      todos.push(...parte);
      if (parte.length < 1000) return todos;
    }
  },
  async crearArticulo({ nombre, unidad, categoria, codigo, minimo }) {
    return ok(await sb.rpc('crear_articulo', { p_nombre: nombre, p_unidad: unidad, p_categoria: categoria, p_codigo: codigo || null, p_minimo: minimo ?? null }));
  },
  async actualizarArticulo(id, cambios) { return ok(await sb.from('articulos').update(cambios).eq('id', id)); },
  async corregirArticulo(id, cambios, motivo) { return ok(await sb.rpc('corregir_articulo_alm', { p_articulo: id, p: cambios, p_motivo: motivo || null })); },
  async corregirCostoAlm(articulo, costo, almacen, motivo) {
    return ok(await sb.rpc('corregir_costo_alm', { p_articulo: articulo, p_costo: costo, p_almacen: almacen ?? null, p_motivo: motivo || null }));
  },
  async almacenInicial(almacen) { return ok(await sb.from('v_almacenes_inicial').select('*').eq('id', almacen).maybeSingle()); },
  async existenciasFisicas(almacen) { return ok(await sb.from('existencias_fisicas_alm').select('articulo_id,fecha,cantidad,costo_unitario').eq('almacen_id', almacen).range(0, 4999)); },
  async guardarExistenciasFisicas(almacen, fecha, items) { return ok(await sb.rpc('guardar_existencias_fisicas', { p_almacen: almacen, p_fecha: fecha, p_items: items })); },
  async bloquearInventarioAlm(almacen, bloquear) { return ok(await sb.rpc('bloquear_inventario_alm', { p_almacen: almacen, p_bloquear: bloquear })); },
  async costosInicialesAlm(almacen) { return ok(await sb.rpc('costos_iniciales_alm', { p_almacen: almacen })); },
  async correccionesAlm() { return ok(await sb.from('v_correcciones_alm').select('*').order('creado_en', { ascending: false }).limit(300)); },
  async existenciasAlm({ almacen } = {}) {
    let q = sb.from('v_existencias_alm').select('*').order('articulo');
    if (almacen) q = q.eq('almacen_id', almacen);
    return ok(await q);
  },
  async kardexAlm(almacen, articulo) {
    return ok(await sb.from('v_kardex_alm').select('*').eq('almacen_id', almacen).eq('articulo_id', articulo).order('fecha', { ascending: false }).order('id', { ascending: false }).limit(200));
  },
  async cargosAlm({ desde, hasta, granja } = {}) {
    let q = sb.from('v_cargos_alm').select('*').order('fecha', { ascending: false }).limit(5000);
    if (desde) q = q.gte('fecha', desde);
    if (hasta) q = q.lte('fecha', hasta);
    if (granja) q = q.eq('granja_id', granja);
    return ok(await q);
  },
  async pedidosAlm({ estado, granja, desde } = {}) {
    let q = sb.from('v_pedidos_alm').select('*').order('fecha', { ascending: false }).order('id', { ascending: false }).limit(300);
    if (estado === 'abiertos') q = q.in('estado', ['solicitado', 'listo']); else if (estado) q = q.eq('estado', estado);
    if (granja) q = q.eq('granja_id', granja);
    if (desde) q = q.gte('fecha', desde);
    return ok(await q);
  },
  async renglonesPedidoAlm(id) { return ok(await sb.from('v_pedido_alm_renglones').select('*').eq('pedido_id', id).order('id')); },
  async guardarPedidoAlm(pedido, renglones, id = null) { return ok(await sb.rpc('guardar_pedido_alm', { p_pedido: pedido, p_renglones: renglones, p_id: id })); },
  async surtirPedidoAlm(id, renglones, nota) { return ok(await sb.rpc('surtir_pedido_alm', { p_id: id, p_renglones: renglones, p_nota: nota || null })); },
  async recibirPedidoAlm(id, completo, nota) { return ok(await sb.rpc('recibir_pedido_alm', { p_id: id, p_completo: completo, p_nota: nota || null })); },
  async cancelarPedidoAlm(id, motivo) { return ok(await sb.rpc('cancelar_pedido_alm', { p_id: id, p_motivo: motivo })); },
  async entradasAlm({ almacen, desde, hasta } = {}) {
    let q = sb.from('v_entradas_alm').select('*').order('fecha', { ascending: false }).order('id', { ascending: false }).limit(300);
    if (almacen) q = q.eq('almacen_id', almacen);
    if (desde) q = q.gte('fecha', desde);
    if (hasta) q = q.lte('fecha', hasta);
    return ok(await q);
  },
  async renglonesEntradaAlm(id) { return ok(await sb.from('entrada_alm_renglones').select('id,articulo_id,cantidad,costo_unitario,articulos(nombre,unidad)').eq('entrada_id', id).order('id')); },
  async guardarEntradaAlm(entrada, renglones, id = null) { return ok(await sb.rpc('guardar_entrada_alm', { p_entrada: entrada, p_renglones: renglones, p_id: id })); },
  async salidasAlm({ almacen, desde, hasta } = {}) {
    let q = sb.from('v_salidas_alm').select('*').order('fecha', { ascending: false }).order('id', { ascending: false }).limit(300);
    if (almacen) q = q.eq('almacen_id', almacen);
    if (desde) q = q.gte('fecha', desde);
    if (hasta) q = q.lte('fecha', hasta);
    return ok(await q);
  },
  async renglonesSalidaAlm(id) { return ok(await sb.from('salida_alm_renglones').select('id,articulo_id,cantidad,articulos(nombre,unidad)').eq('salida_id', id).order('id')); },
  async guardarSalidaAlm(salida, renglones, id = null) { return ok(await sb.rpc('guardar_salida_alm', { p_salida: salida, p_renglones: renglones, p_id: id })); },
  async eliminarDocumentoAlm(tabla, id) { return ok(await sb.from(tabla).delete().eq('id', id)); },
  async corteSugeridoAlm(almacen) { return ok(await sb.from('v_corte_sugerido_alm').select('*').eq('almacen_id', almacen).order('prioridad')); },
  async conteosAlm({ almacen, desde } = {}) {
    let q = sb.from('v_conteos_alm').select('*').order('fecha', { ascending: false }).order('id', { ascending: false }).limit(300);
    if (almacen) q = q.eq('almacen_id', almacen);
    if (desde) q = q.gte('fecha', desde);
    return ok(await q);
  },
  async registrarConteoAlm(almacen, fecha, conteos, ajustar = true) {
    return ok(await sb.rpc('registrar_conteo_alm', { p_almacen: almacen, p_fecha: fecha, p_conteos: conteos, p_ajustar: ajustar }));
  },
  async actualizarInventarioAlm(almacen, fecha, renglones) {
    return ok(await sb.rpc('actualizar_inventario_alm', { p_almacen: almacen, p_fecha: fecha, p_renglones: renglones }));
  },
  async guardarInventarioInicialAlm(almacen, fecha, renglones) {
    return ok(await sb.rpc('guardar_inventario_inicial_alm', { p_almacen: almacen, p_fecha: fecha, p_renglones: renglones }));
  },
  // Factura (PDF o foto) al bucket privado 'facturas'; devuelve la ruta guardada.
  async subirFactura(archivo) {
    const limpio = archivo.name.normalize('NFD').replace(/[^\w.-]+/g, '_');
    const ruta = `almacen/${new Date().toISOString().slice(0, 10)}/${Date.now()}_${limpio}`;
    const { error } = await sb.storage.from('facturas').upload(ruta, archivo, { upsert: false });
    if (error) throw new Error(`No se pudo subir la factura: ${error.message}`);
    return ruta;
  },
  async ligaFactura(ruta) {
    const { data, error } = await sb.storage.from('facturas').createSignedUrl(ruta, 600);
    if (error) throw new Error(error.message);
    return data.signedUrl;
  },

  // Aves
  async avesGranjaDia(desde, hasta) {
    return ok(await sb.from('v_aves_granja_dia').select('*').gte('fecha', desde).lte('fecha', hasta).order('fecha'));
  },
  async avesDiario({ granja, desde, hasta }) {
    let q = sb.from('v_aves_diario').select('*').gte('fecha', desde).lte('fecha', hasta);
    if (granja) q = q.eq('granja_id', granja);
    return ok(await q.order('fecha').order('caseta'));
  },
  async avesInventario() { return ok(await sb.from('v_aves_inventario').select('*').order('granja').order('caseta')); },
  async alimentoAves(desde, hasta) { return ok(await sb.rpc('alimento_aves', { p_desde: desde, p_hasta: hasta })); },
  async guardarAvesDia(granja, fecha, renglones) {
    return ok(await sb.rpc('guardar_aves_dia', { p_granja: granja, p_fecha: fecha, p_renglones: renglones }));
  },
  async avesMovimientos({ granja, desde }) {
    let q = sb.from('v_aves_movimientos').select('*').gte('fecha', desde);
    if (granja) q = q.eq('granja_id', granja);
    return ok(await q.order('fecha', { ascending: false }).order('id', { ascending: false }));
  },
  async registrarMovimientoAves(m) { return ok(await sb.rpc('registrar_movimiento_aves', { p: m })); },
  async eliminarMovimientoAves(id) { return ok(await sb.rpc('eliminar_movimiento_aves', { p_id: id })); },
  async ventasAves(desde) { return ok(await sb.rpc('ventas_aves', { p_desde: desde })); },
  async repartirAvesCasetas(granja, fecha, casetas) {
    return ok(await sb.rpc('repartir_aves_casetas', { p_granja: granja, p_fecha: fecha, p_casetas: casetas }));
  },
  async parvadas() { return ok(await sb.from('v_parvadas').select('*').order('etapa').order('codigo')); },
  async crearParvada(p) { return ok(await sb.rpc('crear_parvada', { p })); },
  async editarParvada(lote, p) { return ok(await sb.rpc('editar_parvada', { p_lote: lote, p })); },
  async guardarParvada(lote, p) { return ok(await sb.rpc('guardar_parvada', { p_lote: lote, p })); },
  async costoCrianza(lote) { return ok(await sb.rpc('costo_crianza', { p_lote: lote })); },
  async trasladarParvada(lote, fecha, destino, casetas, costoAve) {
    return ok(await sb.rpc('trasladar_parvada', { p_lote: lote, p_fecha: fecha, p_destino: destino, p_casetas: casetas, p_costo_ave: costoAve ?? null }));
  },
  async semanasParvadas(desde) { return ok(await sb.from('v_aves_semana_parvada').select('*').gte('hasta', desde).order('semana')); },
  async kgEsperadosCurva(lote, desde, semanaDesecho) {
    return ok(await sb.rpc('kg_esperados_curva', { p_lote: lote, p_desde: desde, p_semana_desecho: semanaDesecho ?? null, p_desempeno: null }));
  },
  async tolvasAves(granja, desde, hasta) { return ok(await sb.rpc('tolvas_aves', { p_granja: granja, p_desde: desde, p_hasta: hasta })); },
  async lecturasTolvas(granja, fecha) { return ok(await sb.from('lecturas_tolvas').select('caseta_id,tolva_id,kg,pct').eq('granja_id', granja).eq('fecha', fecha)); },
  async guardarLecturasTolvas(granja, fecha, lecturas) {
    return ok(await sb.rpc('guardar_lecturas_tolvas', { p_granja: granja, p_fecha: fecha, p_lecturas: lecturas }));
  },
  async curvaEstandar(linea) { return ok(await sb.from('curvas_estandar_aves').select('*').eq('linea', linea).order('semana')); },
  async bodegaHuevo(granja, desde, hasta) { return ok(await sb.rpc('bodega_huevo', { p_granja: granja, p_desde: desde, p_hasta: hasta })); },
  async conteosBodega(granja, fecha) { return ok(await sb.from('bodega_huevo_conteos').select('calidad,piezas').eq('granja_id', granja).eq('fecha', fecha)); },
  async guardarBodegaHuevo(granja, fecha, conteos) {
    return ok(await sb.rpc('guardar_bodega_huevo', { p_granja: granja, p_fecha: fecha, p_conteos: conteos }));
  },
  async depreciacionAves(desde, hasta) { return ok(await sb.rpc('depreciacion_aves', { p_desde: desde, p_hasta: hasta })); },
  async existenciasAves(granja) { return ok(await sb.rpc('existencias_aves', { p_granja: granja })); },
  async consumosAves(granja, desde, hasta) { return ok(await sb.rpc('consumos_aves', { p_granja: granja, p_desde: desde, p_hasta: hasta })); },
  async registrarConsumoAves(granja, almacen, fecha, renglones, notas) {
    return ok(await sb.rpc('registrar_consumo_aves', { p_granja: granja, p_almacen: almacen, p_fecha: fecha, p_renglones: renglones, p_notas: notas || null }));
  },
  async eliminarConsumoAves(id) { return ok(await sb.rpc('eliminar_consumo_aves', { p_salida: id })); },
  async guardarGastoGranja(g, id) { return ok(await sb.rpc('guardar_gasto_granja', { p: g, p_id: id ?? null })); },
  async eliminarGastoGranja(id) { return ok(await sb.rpc('eliminar_gasto_granja', { p_id: id })); },

  // Compras y pagos
  async compras({ desde, hasta, proveedor } = {}) {
    let q = sb.from('v_compras').select('*').order('fecha', { ascending: false }).order('id', { ascending: false }).limit(500);
    if (desde) q = q.gte('fecha', desde);
    if (hasta) q = q.lte('fecha', hasta);
    if (proveedor) q = q.eq('proveedor_id', proveedor);
    return ok(await q);
  },
  async comprasPorPagar() { return ok(await sb.from('v_compras').select('*').gt('saldo', 0.005).order('fecha')); },
  async compraDetalle(id) {
    const [renglones, facturas] = await Promise.all([
      sb.from('compra_renglones').select('*').eq('compra_id', id).order('id'), sb.from('v_facturas_proveedor').select('*').eq('compra_id', id).order('id')]);
    return { renglones: ok(renglones), facturas: ok(facturas) };
  },
  // Catálogo de productos de compra (más de 1,000: Supabase entrega de 1,000 en 1,000)
  async productosCompra() {
    const todos = [];
    for (let desde = 0; ; desde += 1000) {
      const parte = ok(await sb.from('productos_compra').select('id,codigo,nombre,unidad,rubro,articulo_id,materia_prima_id,revisado,activo').order('nombre').range(desde, desde + 999));
      todos.push(...parte);
      if (parte.length < 1000) return todos;
    }
  },
  async corregirProductoCompra(id, cambios) { return ok(await sb.rpc('corregir_producto_compra', { p_id: id, p: cambios })); },
  async costosActividades(desde, hasta) { return ok(await sb.rpc('costos_actividades', { p_desde: desde, p_hasta: hasta })); },
  async ventasActividades(desde, hasta) { return ok(await sb.rpc('ventas_actividades', { p_desde: desde, p_hasta: hasta })); },
  async costosDetalle(desde, hasta) { return ok(await sb.rpc('costos_detalle', { p_desde: desde, p_hasta: hasta })); },
  async produccionGranjas(desde, hasta) { return ok(await sb.rpc('produccion_granjas', { p_desde: desde, p_hasta: hasta })); },
  // Nómina
  async nominaConfig() { return ok(await sb.from('nomina_config').select('*').eq('id', 1).maybeSingle()); },
  async guardarConfigNomina(p) { return ok(await sb.rpc('guardar_config_nomina', { p })); },
  async gruposNomina() { return ok(await sb.from('grupos_nomina').select('*').order('orden').order('nombre')); },
  async guardarGrupoNomina(p, id) { return ok(await sb.rpc('guardar_grupo_nomina', { p, p_id: id ?? null })); },
  async empleados() { return ok(await sb.from('v_empleados').select('*').order('grupo_orden').order('numero')); },
  async guardarEmpleado(p, id) { return ok(await sb.rpc('guardar_empleado', { p, p_id: id ?? null })); },
  async prestamosNomina() { return ok(await sb.from('v_prestamos_nomina').select('*').order('fecha', { ascending: false }).order('id', { ascending: false })); },
  async guardarPrestamoNomina(p, id) { return ok(await sb.rpc('guardar_prestamo_nomina', { p, p_id: id ?? null })); },
  async nominas() { return ok(await sb.from('v_nominas').select('*').order('fecha_inicio', { ascending: false }).limit(104)); },
  async nominaDeSemana(inicio) { return ok(await sb.from('v_nominas').select('*').eq('fecha_inicio', inicio).maybeSingle()); },
  async renglonesNomina(id) { return ok(await sb.from('nomina_renglones').select('*').eq('nomina_id', id).order('grupo_orden').order('numero')); },
  async crearNomina(inicio) { return ok(await sb.rpc('crear_nomina', { p_inicio: inicio })); },
  async guardarNomina(id, global, renglones, notas) { return ok(await sb.rpc('guardar_nomina', { p_id: id, p_global: global, p_renglones: renglones, p_notas: notas ?? null })); },
  async quitarDeNomina(id, empleado) { return ok(await sb.rpc('quitar_de_nomina', { p_id: id, p_empleado: empleado })); },
  async aplicarNomina(id) { return ok(await sb.rpc('aplicar_nomina', { p_id: id })); },
  async reabrirNomina(id) { return ok(await sb.rpc('reabrir_nomina', { p_id: id })); },
  async produccionActividades(desde, hasta) { return ok(await sb.rpc('produccion_actividades', { p_desde: desde, p_hasta: hasta })); },
  async respaldoMes(desde, hasta) { return ok(await sb.rpc('respaldo_mes', { p_desde: desde, p_hasta: hasta })); },
  async registrarRespaldo(mes) { return ok(await sb.rpc('registrar_respaldo', { p_mes: mes })); },
  async respaldoPendiente() { return ok(await sb.rpc('respaldo_pendiente')); },
  async respaldosDescargados() {
    const h = ok(await sb.from('respaldos_descargados').select('mes,descargado_en,descargado_por').order('descargado_en', { ascending: false }).limit(60));
    const ids = [...new Set(h.map((x) => x.descargado_por).filter(Boolean))];
    const pf = ids.length ? ok(await sb.from('perfiles').select('id,nombre').in('id', ids)) : [];
    return h.map((x) => ({ ...x, usuario: pf.find((p) => p.id === x.descargado_por)?.nombre }));
  },
  async proveedoresTodos() { return ok(await sb.from('proveedores').select('id,nombre,rfc,giro,activo').order('nombre').range(0, 4999)); },
  async proveedoresParecidos() { return ok(await sb.rpc('proveedores_parecidos')); },
  async fusionarProveedores(conservar, quitar) { return ok(await sb.rpc('fusionar_proveedores', { p_conservar: conservar, p_quitar: quitar })); },
  async marcarProveedoresDistintos(a, b) { return ok(await sb.rpc('marcar_proveedores_distintos', { p_a: a, p_b: b })); },
  async guardarProveedor(id, cambios) { return ok(await sb.rpc('guardar_proveedor', { p_id: id, p: cambios })); },
  async facturasPorUuid(uuids) { return uuids.length ? ok(await sb.from('facturas_proveedor').select('id,uuid,compra_id,contrato_id,total,moneda,proveedor_id').in('uuid', uuids)) : []; },
  async nombresProductos() { return ok(await sb.from('v_nombres_productos').select('*').order('nombre')); },
  async agregarNombreProducto(destino, nombre) { return ok(await sb.rpc('agregar_nombre_producto', { p_destino: destino, p_nombre: nombre })); },
  async quitarNombreProducto(id) { return ok(await sb.rpc('quitar_nombre_producto', { p_id: id })); },
  async productosParecidos() { return ok(await sb.rpc('productos_parecidos')); },
  async fusionarProductosCompra(conservar, quitar) { return ok(await sb.rpc('fusionar_productos_compra', { p_conservar: conservar, p_quitar: quitar })); },
  async marcarProductosDistintos(a, b) { return ok(await sb.rpc('marcar_productos_distintos', { p_a: a, p_b: b })); },
  async quitarMateriaPrimaProducto(id) { return ok(await sb.rpc('quitar_materia_prima_producto', { p_producto: id })); },
  async relacionarProductoCompra(nuevo, destino) { return ok(await sb.rpc('relacionar_producto_compra', { p_nuevo: nuevo, p_destino: destino })); },
  async proveedoresCompras() { return ok(await sb.from('proveedores').select('id,nombre,rfc').eq('activo', true).order('nombre')); },
  async guardarCompra(compra, renglones, facturas, id) {
    return ok(await sb.rpc('guardar_compra', { p_compra: compra, p_renglones: renglones, p_facturas: facturas ?? null, p_id: id ?? null }));
  },
  async eliminarCompra(id) { return ok(await sb.rpc('eliminar_compra', { p_id: id })); },
  async comprasPorLlegar() { return ok(await sb.rpc('compras_por_llegar')); },
  async recibirCompra(compra, fecha, renglones, notas) {
    return ok(await sb.rpc('recibir_compra', { p_compra: compra, p_fecha: fecha, p_renglones: renglones, p_notas: notas || null }));
  },
  async llegadasPorPagar() { return ok(await sb.rpc('llegadas_por_pagar', { p_todas: false })); },
  async egresos({ desde, hasta, cuenta } = {}) {
    let q = sb.from('v_egresos').select('*').order('fecha', { ascending: false }).order('id', { ascending: false }).limit(500);
    if (desde) q = q.gte('fecha', desde);
    if (hasta) q = q.lte('fecha', hasta);
    if (cuenta) q = q.eq('cuenta_id', cuenta);
    return ok(await q);
  },
  async aplicacionesEgreso(id) { return ok(await sb.from('egreso_aplicaciones').select('*').eq('egreso_id', id)); },
  async guardarEgreso(egreso, aplicaciones, id) { return ok(await sb.rpc('guardar_egreso', { p: egreso, p_aplicaciones: aplicaciones || [], p_id: id ?? null })); },
  async eliminarEgreso(id) { return ok(await sb.rpc('eliminar_egreso', { p_id: id })); },
  async fijarComprobantes(id, rutas) { return ok(await sb.rpc('fijar_comprobantes', { p_egreso: id, p_rutas: rutas })); },
  async subirArchivo(bucket, carpeta, archivo) {
    const limpio = archivo.name.normalize('NFD').replace(/[^\w.-]+/g, '_');
    const ruta = `${carpeta}/${new Date().toISOString().slice(0, 10)}/${Date.now()}_${Math.random().toString(36).slice(2, 7)}_${limpio}`;
    const { error } = await sb.storage.from(bucket).upload(ruta, archivo, { upsert: false, contentType: archivo.type || undefined });
    if (error) throw new Error(`No se pudo subir ${archivo.name}: ${error.message}`);
    return ruta;
  },
  async ligasArchivos(bucket, rutas) {
    if (!rutas?.length) return [];
    const { data, error } = await sb.storage.from(bucket).createSignedUrls(rutas, 1800);
    if (error) throw new Error(error.message);
    return data.map((d) => d.signedUrl);
  },
  async categoriasEgreso() { return ok(await sb.from('categorias_egreso').select('*').eq('activa', true).order('orden')); },
  async familiares() { return ok(await sb.from('familiares').select('*').eq('activo', true).order('id')); },
  async contratosProveedor() { return ok(await sb.from('v_contratos_proveedor').select('*').order('fecha', { ascending: false })); },
  async guardarContratoProveedor(c, id) { return ok(await sb.rpc('guardar_contrato_proveedor', { p: c, p_id: id ?? null })); },
  async saldosCuentas() { return ok(await sb.rpc('saldos_cuentas')); },
  async movimientosCuenta(cuenta, desde, hasta) { return ok(await sb.rpc('movimientos_cuenta', { p_cuenta: cuenta, p_desde: desde || null, p_hasta: hasta || null })); },
  async guardarTraspaso(t, id) { return ok(await sb.rpc('guardar_traspaso', { p: t, p_id: id ?? null })); },
  async configurarCuenta(cuenta, saldo, fecha, empresa) {
    return ok(await sb.rpc('configurar_cuenta', { p_cuenta: cuenta, p_saldo: saldo, p_fecha: fecha || null, p_empresa: empresa || null }));
  },
  async guardarRfcEmpresa(empresa, rfc) { return ok(await sb.rpc('guardar_rfc_empresa', { p_empresa: empresa, p_rfc: rfc })); },
  async saldosFamilia(desde, hasta) { return ok(await sb.rpc('saldos_familia', { p_desde: desde || null, p_hasta: hasta || null })); },
  async generalesPorProrratear(desde, hasta) { return ok(await sb.rpc('generales_por_prorratear', { p_desde: desde, p_hasta: hasta })); },
  async soyRevisorPagos() { return ok(await sb.rpc('soy_revisor_pagos')); },
  async egresosRevision(desde, hasta) { return ok(await sb.rpc('egresos_revision', { p_desde: desde, p_hasta: hasta })); },
  async revisarEgreso(id, revisado, duda, comentario) {
    return ok(await sb.rpc('revisar_egreso', { p_id: id, p_revisado: revisado, p_duda: duda, p_comentario: comentario || null }));
  },
  async facturarVentas(numero, empresa, fecha, ventas) {
    return ok(await sb.rpc('facturar_ventas', { p_numero: numero, p_empresa: empresa || null, p_fecha: fecha || null, p_ventas: ventas }));
  },

  // Actualización en vivo: llama a `cb` cuando cambia la tabla. Devuelve la función para dejar de escuchar.
  enVivo(tabla, cb) {
    const canal = sb.channel(`vivo-${tabla}-${Date.now()}-${Math.random().toString(36).slice(2)}`)
      .on('postgres_changes', { event: '*', schema: 'public', table: tabla }, cb)
      .subscribe();
    return () => sb.removeChannel(canal);
  },
};
