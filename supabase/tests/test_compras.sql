-- Prueba 0037–0038: compras y pagos, almacén por llegar, materia prima sin pagar, contratos, familia, cuentas, revisión del dueño,
-- y una factura para varias ventas de berries.
\set ON_ERROR_STOP 1
insert into auth.users values ('00000000-0000-0000-0000-000000000051', 'compras@x'), ('00000000-0000-0000-0000-000000000052', 'almacen@x'),
  ('00000000-0000-0000-0000-000000000053', 'dueno@x'), ('00000000-0000-0000-0000-000000000054', 'admin@x'), ('00000000-0000-0000-0000-000000000055', 'ventas@x');
insert into perfiles values ('00000000-0000-0000-0000-000000000051', 'Compras', 'capturista', true), ('00000000-0000-0000-0000-000000000052', 'Alejandro', 'capturista', true),
  ('00000000-0000-0000-0000-000000000053', 'Dueño', 'consulta', true), ('00000000-0000-0000-0000-000000000054', 'Admin', 'administrador', true),
  ('00000000-0000-0000-0000-000000000055', 'Ventas', 'capturista', true);
insert into perfil_modulos (perfil_id, modulo, nivel) values ('00000000-0000-0000-0000-000000000051', 'compras', 'capturar'),
  ('00000000-0000-0000-0000-000000000052', 'almacen', 'capturar'), ('00000000-0000-0000-0000-000000000053', 'revision_pagos', 'ver'),
  ('00000000-0000-0000-0000-000000000055', 'ventas_berries', 'capturar'), ('00000000-0000-0000-0000-000000000055', 'cobranza', 'capturar');
grant usage on schema public to authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
insert into cuentas_bancarias (nombre, banco, empresa_factura_id, moneda) values ('BBVA PRV 1234', 'BBVA', 1, 'MXN'), ('BANORTE USD', 'Banorte', 1, 'USD');
insert into llegadas_mp (fecha, proveedor_id, materia_prima_id, kg_neto, precio_kg, factura)
values ('2026-12-02', (select min(id) from proveedores), (select min(id) from materias_primas), 30000, 5.80, 'A-555');
select id as central from almacenes where granja_id is null limit 1 \gset
select min(id) as vacuna from articulos where categoria = 'vacuna' \gset
select id as cuenta from cuentas_bancarias where nombre = 'BBVA PRV 1234' \gset
select id as cuenta_usd from cuentas_bancarias where nombre = 'BANORTE USD' \gset
select id as caja from cuentas_bancarias where tipo = 'caja' limit 1 \gset
select id as paraiso from granjas where nombre = 'Paraíso' \gset
select id as llegada from llegadas_mp order by id desc limit 1 \gset
select id as luz from categorias_egreso where nombre = 'Luz' \gset
select id as familia from categorias_egreso where nombre = 'Familia' \gset
select id as humberto from familiares where nombre = 'HUMBERTO' \gset

-- El administrador pone el saldo inicial de la cuenta
set role authenticated; set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000054';
select configurar_cuenta(:cuenta, 500000, '2026-12-01', 1);

-- 1) Compra a crédito para el almacén central (con el proveedor del XML: se da de alta), vacuna con IVA y artículo nuevo sin IVA
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000051';
select guardar_compra(jsonb_build_object('fecha', '2026-12-03', 'proveedor_nombre', 'Veterinaria del Norte', 'proveedor_rfc', 'VNO010101AAA',
  'empresa_factura_id', 1, 'destino', 'almacen', 'almacen_id', :central, 'forma_pago', 'credito'),
  jsonb_build_array(jsonb_build_object('articulo_id', :vacuna, 'cantidad', 10, 'precio', 400, 'lleva_iva', true),
                    jsonb_build_object('articulo_nuevo', 'Guantes de nitrilo caja', 'cantidad', 20, 'precio', 150, 'lleva_iva', false, 'unidad', 'caja')),
  jsonb_build_array(jsonb_build_object('serie', 'A', 'folio', '1001', 'uuid', 'aaaa-1111', 'total', 7640, 'xml_ruta', 'compras/1.xml'))) as compra_almacen;
select id, proveedor, proveedor_rfc, destino, entrega, subtotal, iva, total, saldo, estado_pago, facturas, n_xml from v_compras;

-- El almacén la ve en "Por llegar" y recibe la mitad de las vacunas y todos los guantes
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000052';
select proveedor, articulo, cantidad, recibida, pendiente from compras_por_llegar();
select recibir_compra(1, '2026-12-04', (select jsonb_agg(jsonb_build_object('renglon_id', renglon_id, 'cantidad', case when articulo_id = :vacuna then 5 else 20 end))
  from compras_por_llegar() where compra_id = 1)) as entrada;
reset role; select a.nombre, s.existencia, s.costo_promedio from saldos_alm s join articulos a on a.id = s.articulo_id
 where s.almacen_id = :central and a.id in (:vacuna, (select id from articulos where nombre = 'GUANTES DE NITRILO CAJA')) order by 1;
select entrega from compras where id = 1;
set role authenticated;

-- 2) Compra de contado para Paraíso · aves sin IVA, y su pago
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000051';
select guardar_compra(jsonb_build_object('fecha', '2026-12-05', 'proveedor_nombre', 'Cartones del Bajío', 'destino', 'granja', 'granja_id', :paraiso,
  'area', 'aves', 'forma_pago', 'contado', 'entrega', 'llego'),
  '[{"producto_nuevo": "Cono de cartón 30 piezas", "rubro": "empaque", "cantidad": 5000, "precio": 2.5, "lleva_iva": false}]') as compra_granja;
select guardar_egreso(jsonb_build_object('fecha', '2026-12-05', 'cuenta_id', :cuenta, 'monto', 12500, 'forma', 'transferencia', 'proveedor_nombre', 'Cartones del Bajío'),
  '[{"compra_id": 2, "monto": 12500}]') as pago_carton;
select rubro, concepto, importe, origen from entradas_granja(:paraiso, '2026-12-01', '2026-12-31') where origen = 'compra';

-- 3) Luz general (sin granja) y la materia prima que ya está en bodega
select guardar_egreso(jsonb_build_object('fecha', '2026-12-06', 'cuenta_id', :cuenta, 'monto', 35000, 'categoria_egreso_id', :luz, 'beneficiario', 'CFE'), '[]') as luz;
select proveedor, materia_prima, total, saldo from llegadas_por_pagar();
select guardar_egreso(jsonb_build_object('fecha', '2026-12-07', 'cuenta_id', :cuenta, 'monto', 100000, 'proveedor_id', (select min(id) from proveedores)),
  jsonb_build_array(jsonb_build_object('llegada_id', :llegada, 'monto', 100000))) as abono_mp;
select materia_prima, total, pagado, saldo from llegadas_por_pagar();

-- 4) Contrato de 6 planchas de concreto: anticipo y una factura (compra) del contrato
select guardar_contrato_proveedor(jsonb_build_object('fecha', '2026-12-01', 'proveedor_nombre', 'Concretos RV', 'descripcion', '6 planchas de concreto',
  'monto', 600000, 'granja_id', :paraiso)) as contrato;
select guardar_egreso(jsonb_build_object('fecha', '2026-12-02', 'cuenta_id', :cuenta, 'monto', 100000, 'proveedor_nombre', 'Concretos RV'),
  '[{"contrato_id": 1, "monto": 100000}]') as anticipo;
select guardar_compra(jsonb_build_object('fecha', '2026-12-08', 'proveedor_nombre', 'Concretos RV', 'destino', 'granja', 'granja_id', :paraiso, 'contrato_id', 1),
  '[{"producto_nuevo": "Plancha 1 y 2", "rubro": "activo fijo", "cantidad": 2, "precio": 100000, "lleva_iva": true}]',
  '[{"folio": "C-77", "total": 232000}]') as compra_contrato;
select descripcion, monto, facturado, pagado from v_contratos_proveedor;

-- 5) Familia: Humberto 5,000 y la familia 7,000 (se reparte entre los 7)
select guardar_egreso(jsonb_build_object('fecha', '2026-12-08', 'cuenta_id', :caja, 'monto', 5000, 'forma', 'efectivo', 'categoria_egreso_id', :familia, 'familiar_id', :humberto), '[]');
select guardar_egreso(jsonb_build_object('fecha', '2026-12-08', 'cuenta_id', :caja, 'monto', 7000, 'forma', 'efectivo', 'categoria_egreso_id', :familia), '[]');
select familiar, directo, parte_general, total from saldos_familia() where familiar in ('HUMBERTO', 'LUPITA');

-- 6) Traspaso a caja y saldo de las cuentas
select guardar_traspaso(jsonb_build_object('fecha', '2026-12-08', 'cuenta_origen_id', :cuenta, 'cuenta_destino_id', :caja, 'monto', 50000));
select cuenta, moneda, saldo_inicial, entradas, salidas, saldo from saldos_cuentas() where cuenta_id in (:cuenta, :caja) order by 1;
select origen, concepto, rubro, importe from generales_por_prorratear('2026-12-01', '2026-12-31') order by origen;

\set ON_ERROR_STOP 0
-- 1) Pagar más de lo que se debe de una compra
select guardar_egreso(jsonb_build_object('cuenta_id', :cuenta, 'monto', 10000), '[{"compra_id": 1, "monto": 10000}]');
-- 2) Pagar una compra en pesos desde la cuenta en dólares
select guardar_egreso(jsonb_build_object('cuenta_id', :cuenta_usd, 'monto', 100), '[{"compra_id": 1, "monto": 100}]');
-- 3) Un pago sin aplicar y sin categoría
select guardar_egreso(jsonb_build_object('cuenta_id', :cuenta, 'monto', 100), '[]');
-- 4) Recibir más de lo que se compró
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000052';
select recibir_compra(1, '2026-12-05', (select jsonb_agg(jsonb_build_object('renglon_id', renglon_id, 'cantidad', 10)) from compras_por_llegar() where compra_id = 1 and articulo_id = :vacuna));
-- 5) Quien captura compras no revisa; 6) el administrador tampoco si no tiene el permiso de revisión
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000051';
select revisar_egreso(1, true, false);
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000054';
select revisar_egreso(1, true, false);
\set ON_ERROR_STOP 1

-- Revisión del dueño: ve la galería, marca uno revisado y otro con duda
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000053';
select count(*) as pagos_a_revisar from egresos_revision('2026-12-01', '2026-12-31');
select revisar_egreso((select min(id) from egresos), true, false);
select revisar_egreso((select max(id) from egresos), false, true, '¿De qué es este gasto?');
select id, revisado, duda, comentario_revision from egresos order by id;
\set ON_ERROR_STOP 0
-- 7) Ya revisado: quien captura compras no lo puede cambiar
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000051';
select eliminar_egreso((select min(id) from egresos));
\set ON_ERROR_STOP 1

-- Berries: dos ventas a Surexport con una sola factura
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000055';
insert into clientes (nombre) values ('SUREXPORT') on conflict do nothing;
select guardar_venta(jsonb_build_object('especie', 'berries', 'fecha', '2026-12-01', 'cliente_id', (select id from clientes where nombre = 'SUREXPORT'),
  'tipo_pago', 'factura', 'empresa_factura_id', 1, 'forma_pago', 'credito', 'moneda', 'USD', 'tipo_cambio', 18), '[{"presentacion": "6 oz", "cantidad": 100, "kg": 204, "precio_kg": 30, "precio_por": "unidad"}]') as v1;
select guardar_venta(jsonb_build_object('especie', 'berries', 'fecha', '2026-12-03', 'cliente_id', (select id from clientes where nombre = 'SUREXPORT'),
  'tipo_pago', 'factura', 'empresa_factura_id', 1, 'forma_pago', 'credito', 'moneda', 'USD', 'tipo_cambio', 18), '[{"presentacion": "6 oz", "cantidad": 50, "kg": 102, "precio_kg": 30, "precio_por": "unidad"}]') as v2;
select facturar_ventas('SX-900', 1, '2026-12-05', array(select id from ventas where especie = 'berries' order by id)) as facturadas;
select venta_id, numero, monto, saldo, estado from v_facturas_venta where numero = 'SX-900' order by venta_id;
