-- Prueba 0045: descuentos en compras (en la factura y al pagar).
\set ON_ERROR_STOP 1
insert into auth.users values ('00000000-0000-0000-0000-0000000000b1', 'compras@x');
insert into perfiles values ('00000000-0000-0000-0000-0000000000b1', 'Compras', 'capturista', true);
insert into perfil_modulos (perfil_id, modulo, nivel) values ('00000000-0000-0000-0000-0000000000b1', 'compras', 'capturar'), ('00000000-0000-0000-0000-0000000000b1', 'almacen', 'capturar');
grant usage on schema public to authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
select id as central from almacenes where granja_id is null \gset
select id as aguja from articulos where codigo = 'AL0121' \gset
select id as flete from productos_compra where nombre = 'SERVICIO DE FLETE' \gset
select id as cuenta from cuentas_bancarias where clabe = '072396005973763933' \gset
set role authenticated; set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000b1';

-- 1) Descuento en la factura: 10 cajas de 100 agujas a $70, 5 % de descuento → subtotal 700, descuento 35, IVA 106.40, total 771.40
select guardar_compra(jsonb_build_object('fecha', '2026-12-09', 'proveedor_nombre', 'DISTRIBUIDORA PAVET', 'empresa_factura_id', 1,
  'destino', 'almacen', 'almacen_id', :central, 'descuento_pct', 5),
  jsonb_build_array(jsonb_build_object('articulo_id', :aguja, 'cantidad', 10, 'precio', 70, 'piezas_por_unidad', 100, 'lleva_iva', true))) as c1 \gset
select subtotal, descuento, iva, total, saldo from v_compras where id = :c1;
-- al recibir, el costo por pieza ya trae el descuento: 70 × 0.95 / 100 = 0.665
select recibir_compra(:c1, '2026-12-10', (select jsonb_agg(jsonb_build_object('renglon_id', renglon_id, 'cantidad', 10)) from compras_por_llegar() where compra_id = :c1)) as entrada \gset
select cantidad, costo_unitario from entrada_alm_renglones where entrada_id = :entrada;

-- 2) Descuento al pagar: flete de 10,000 + IVA (11,600); se paga anticipado con 3 %: 11,252 de dinero + 348 de descuento
select guardar_compra(jsonb_build_object('fecha', '2026-12-09', 'proveedor_nombre', 'TRANSPORTES DEL BAJIO', 'empresa_factura_id', 1, 'destino', 'general'),
  jsonb_build_array(jsonb_build_object('producto_id', :flete, 'cantidad', 1, 'precio', 10000, 'lleva_iva', true))) as c2 \gset
select guardar_egreso(jsonb_build_object('fecha', '2026-12-09', 'cuenta_id', :cuenta, 'monto', 11252, 'forma', 'transferencia'),
  jsonb_build_array(jsonb_build_object('compra_id', :c2, 'monto', 11252, 'descuento', 348)));
select total, pagado, descuento_pago, saldo, estado_pago from v_compras where id = :c2;
\set ON_ERROR_STOP 0
-- ERROR esperado 1: lo aplicado + descuento es más de lo que se debe
select guardar_egreso(jsonb_build_object('fecha', '2026-12-09', 'cuenta_id', :cuenta, 'monto', 700, 'forma', 'transferencia'),
  jsonb_build_array(jsonb_build_object('compra_id', :c1, 'monto', 700, 'descuento', 100)));
-- ERROR esperado 2: descuento de 100 %
select guardar_compra(jsonb_build_object('proveedor_nombre', 'X', 'empresa_factura_id', 1, 'destino', 'general', 'descuento_pct', 100),
  jsonb_build_array(jsonb_build_object('producto_id', :flete, 'cantidad', 1, 'precio', 10)));
\set ON_ERROR_STOP 1
