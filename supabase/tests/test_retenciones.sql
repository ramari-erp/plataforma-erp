-- Prueba 0042: retenciones en compras y catálogo de productos de compra.
\set ON_ERROR_STOP 1
insert into auth.users values ('00000000-0000-0000-0000-000000000081', 'compras@x'), ('00000000-0000-0000-0000-000000000084', 'admin@x');
insert into perfiles values ('00000000-0000-0000-0000-000000000081', 'Compras', 'capturista', true), ('00000000-0000-0000-0000-000000000084', 'Admin', 'administrador', true);
insert into perfil_modulos (perfil_id, modulo, nivel) values ('00000000-0000-0000-0000-000000000081', 'compras', 'capturar');
grant usage on schema public to authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
select id as flete from productos_compra where nombre = 'SERVICIO DE FLETE' \gset
select id as paraiso from granjas where nombre = 'Paraíso' \gset
select id as cuenta from cuentas_bancarias where clabe = '072396005973763933' \gset
set role authenticated; set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000081';

-- 1) Flete con retención de IVA 4 %: 10,000 + 1,600 − 400 = 11,200
select guardar_compra(jsonb_build_object('fecha', '2026-12-09', 'proveedor_nombre', 'TRANSPORTES DEL BAJIO', 'empresa_factura_id', 1,
  'destino', 'granja', 'granja_id', :paraiso, 'area', 'aves', 'ret_iva_pct', 4),
  jsonb_build_array(jsonb_build_object('producto_id', :flete, 'cantidad', 1, 'precio', 10000, 'lleva_iva', true))) as c1 \gset
-- 2) Honorarios: IVA retenido 2/3 (10.6667 %) e ISR 10 %; un renglón nuevo agregado a propósito
select guardar_compra(jsonb_build_object('fecha', '2026-12-09', 'proveedor_nombre', 'LIC. JUAN PEREZ', 'empresa_factura_id', 1,
  'destino', 'general', 'ret_iva_pct', 10.666667, 'ret_isr_pct', 10),
  jsonb_build_array(jsonb_build_object('producto_nuevo', 'Honorarios contables', 'rubro', 'otros', 'cantidad', 1, 'precio', 5000, 'lleva_iva', true))) as c2 \gset
select id, subtotal, iva, ret_iva, ret_isr, total, saldo, rubros.rubro
from v_compras, lateral (select string_agg(rubro, ',') as rubro from compra_renglones r where r.compra_id = v_compras.id) rubros where id in (:c1, :c2) order by id;
select nombre, rubro, revisado from productos_compra where nombre = 'HONORARIOS CONTABLES';
-- 3) Pagos en parcialidades: dos abonos al flete
select guardar_egreso(jsonb_build_object('fecha', '2026-12-09', 'cuenta_id', :cuenta, 'monto', 5000, 'forma', 'transferencia'),
  jsonb_build_array(jsonb_build_object('compra_id', :c1, 'monto', 5000)));
select estado_pago, pagado, saldo, n_pagos from v_compras where id = :c1;
select guardar_egreso(jsonb_build_object('fecha', '2026-12-10', 'cuenta_id', :cuenta, 'monto', 6200, 'forma', 'transferencia'),
  jsonb_build_array(jsonb_build_object('compra_id', :c1, 'monto', 6200)));
select estado_pago, pagado, saldo, n_pagos from v_compras where id = :c1;

\set ON_ERROR_STOP 0
-- ERROR esperado 1: renglón escrito sin elegir del catálogo
select guardar_compra(jsonb_build_object('proveedor_nombre', 'X', 'empresa_factura_id', 1, 'destino', 'general'),
  jsonb_build_array(jsonb_build_object('concepto', 'servisio de flete', 'cantidad', 1, 'precio', 10, 'rubro', 'fletes')));
-- ERROR esperado 2: retención fuera de rango
select guardar_compra(jsonb_build_object('proveedor_nombre', 'X', 'empresa_factura_id', 1, 'destino', 'general', 'ret_iva_pct', 20),
  jsonb_build_array(jsonb_build_object('producto_id', :flete, 'cantidad', 1, 'precio', 10)));
-- ERROR esperado 3: renombrar un producto con el nombre de otro
select corregir_producto_compra((select id from productos_compra where nombre = 'HONORARIOS CONTABLES'), '{"nombre": "servicio de flete"}');
\set ON_ERROR_STOP 1
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000084';
select corregir_producto_compra((select id from productos_compra where nombre = 'HONORARIOS CONTABLES'), '{"revisado": true, "rubro": "otros"}');
select count(*) filter (where not revisado) as por_revisar from productos_compra;
