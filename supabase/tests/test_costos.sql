-- Prueba 0047: costos por actividad (directos, generales de granja por ventas, generales de empresa por % de ventas, crianza aparte).
\set ON_ERROR_STOP 1
insert into auth.users values ('00000000-0000-0000-0000-0000000000e1', 'compras@x'), ('00000000-0000-0000-0000-0000000000e4', 'admin@x');
insert into perfiles values ('00000000-0000-0000-0000-0000000000e1', 'Compras', 'capturista', true), ('00000000-0000-0000-0000-0000000000e4', 'Admin', 'administrador', true);
insert into perfil_modulos (perfil_id, modulo, nivel) values ('00000000-0000-0000-0000-0000000000e1', 'compras', 'capturar');
grant usage on schema public to authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
select id as durazno from granjas where nombre = 'Durazno' \gset
select id as lared from granjas where nombre = 'La Red' \gset
select id as flete from productos_compra where nombre = 'SERVICIO DE FLETE' \gset
-- ventas de diciembre: huevo de Durazno $3,000 y cerdo de Durazno $1,000 (75 % / 25 %)
insert into clientes (nombre) values ('CLIENTE COSTOS');
insert into ventas (especie, fecha, cliente_id, tipo_pago) values ('huevo', '2026-12-08', (select id from clientes where nombre = 'CLIENTE COSTOS'), 'efectivo');
insert into venta_renglones (venta_id, granja_id, cantidad, kg, precio_kg) values ((select max(id) from ventas), :durazno, 100, 1000, 3);
insert into ventas (especie, fecha, cliente_id, tipo_pago) values ('cerdo', '2026-12-08', (select id from clientes where nombre = 'CLIENTE COSTOS'), 'efectivo');
insert into venta_renglones (venta_id, granja_id, cantidad, kg, precio_kg) values ((select max(id) from ventas), :durazno, 10, 1000, 1);
set role authenticated; set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000e1';
-- directo aves 1,000; general de Durazno 600; general de la empresa 1,000; crianza La Red 500
select guardar_compra(jsonb_build_object('fecha', '2026-12-08', 'proveedor_nombre', 'P1', 'empresa_factura_id', 1, 'destino', 'granja', 'granja_id', :durazno, 'area', 'aves'),
  jsonb_build_array(jsonb_build_object('producto_id', :flete, 'cantidad', 1, 'precio', 1000, 'rubro', 'fletes')));
select guardar_compra(jsonb_build_object('fecha', '2026-12-08', 'proveedor_nombre', 'P1', 'empresa_factura_id', 1, 'destino', 'granja', 'granja_id', :durazno),
  jsonb_build_array(jsonb_build_object('producto_id', :flete, 'cantidad', 1, 'precio', 600, 'rubro', 'fletes')));
select guardar_compra(jsonb_build_object('fecha', '2026-12-08', 'proveedor_nombre', 'P1', 'empresa_factura_id', 1, 'destino', 'general'),
  jsonb_build_array(jsonb_build_object('producto_id', :flete, 'cantidad', 1, 'precio', 1000, 'rubro', 'otros')));
select guardar_compra(jsonb_build_object('fecha', '2026-12-08', 'proveedor_nombre', 'P1', 'empresa_factura_id', 1, 'destino', 'granja', 'granja_id', :lared, 'area', 'aves'),
  jsonb_build_array(jsonb_build_object('producto_id', :flete, 'cantidad', 1, 'precio', 500, 'rubro', 'fletes')));
\set ON_ERROR_STOP 0
-- ERROR esperado 1: costos solo con permiso
select * from costos_actividades('2026-12-01', '2026-12-31');
\set ON_ERROR_STOP 1
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000e4';
select actividad, tipo, rubro, importe from costos_actividades('2026-12-01', '2026-12-31') where rubro in ('fletes', 'otros') order by 1, 2, 3;
select actividad, round(sum(ingresos), 2) as ingresos from ventas_actividades('2026-12-01', '2026-12-31') where granja_id = :durazno group by 1 order by 1;
-- 0048: por granja
select actividad, granja, tipo, rubro, importe from costos_detalle('2026-12-01', '2026-12-31') where rubro in ('fletes', 'otros') order by 1, 2, 3;
select actividad, count(distinct granja_id) as granjas, sum(cantidad) > 0 as con_huevo from produccion_granjas('2026-11-01', '2026-11-30') group by 1;
