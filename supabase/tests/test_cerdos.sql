-- Prueba 0049: cerdos sitio 1 (resumen semanal, sitio de fórmulas, costo por lechón y desecho).
\set ON_ERROR_STOP 1
insert into auth.users values ('00000000-0000-0000-0000-0000000000c1', 'cerdos@x'), ('00000000-0000-0000-0000-0000000000c4', 'admin@x');
insert into perfiles values ('00000000-0000-0000-0000-0000000000c1', 'Cerdos', 'capturista', true), ('00000000-0000-0000-0000-0000000000c4', 'Admin', 'administrador', true);
insert into perfil_modulos (perfil_id, modulo, nivel) values ('00000000-0000-0000-0000-0000000000c1', 'cerdos', 'capturar');
grant usage on schema public to authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
select id as palenque from granjas where nombre = 'Palenque' \gset
select nombre, sitio_cerdos from formulas where nombre in ('NX GESTACIÓN', 'NX LACTANCIA', 'SMC PREINICIADOR 2-3', 'NX CRECIMIENTO', 'NX FINALIZADOR', 'NX REEMPLAZOS 1') order by nombre;
select granja, solo_sitio1 from granjas_sitio1();
insert into clientes (nombre) values ('CLIENTE CERDOS');
insert into ventas (especie, fecha, cliente_id, tipo_pago) values ('cerdo', '2026-12-08', (select id from clientes where nombre = 'CLIENTE CERDOS'), 'efectivo');
insert into venta_renglones (venta_id, granja_id, calidad, cantidad, kg, precio_kg) values ((select max(id) from ventas), :palenque, 'Línea', 2, 400, 5);
set role authenticated; set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000c1';
select guardar_cerdos_semana(jsonb_build_object('granja_id', :palenque, 'fecha', '2026-12-06', 'hembras', 600, 'partos', 30, 'nacidos_vivos', 400,
  'nacidos_muertos', 20, 'momias', 5, 'muertes_lactancia', 30, 'destetados', 360, 'kg_destetados', 2160, 'edad_destete', 21)) > 0 as guardo;
select guardar_cerdos_semana(jsonb_build_object('granja_id', :palenque, 'fecha', '2026-12-06', 'hembras', 610, 'destetados', 380, 'kg_destetados', 2280, 'edad_destete', 22)) > 0 as corrigio;
\set ON_ERROR_STOP 0
-- ERROR esperado 1: negativos
select guardar_cerdos_semana(jsonb_build_object('granja_id', :palenque, 'fecha', '2026-12-07', 'destetados', -5));
-- ERROR esperado 2: peso al destete ilógico (60 kg por lechón)
select guardar_cerdos_semana(jsonb_build_object('granja_id', :palenque, 'fecha', '2026-12-07', 'destetados', 10, 'kg_destetados', 600));
-- ERROR esperado 3: el capturista de cerdos no cambia el sitio de una fórmula
select fijar_sitio_formula((select id from formulas where nombre = 'NX CRECIMIENTO'), 'sitio 1');
\set ON_ERROR_STOP 1
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000c4';
-- alimento: 3 t de gestación (sitio 1) y 1 t de crecimiento (sitio 2-3) a Palenque; medicamento 1,000 a cerdos de Palenque → 75 % a sitio 1
select guardar_orden(p_fecha => '2026-12-05', p_formula_id => (select id from formulas where nombre = 'NX GESTACIÓN'), p_kg => 3000, p_granja_id => :palenque, p_area => 'cerdos') > 0 as orden1;
select guardar_orden(p_fecha => '2026-12-05', p_formula_id => (select id from formulas where nombre = 'NX CRECIMIENTO'), p_kg => 1000, p_granja_id => :palenque, p_area => 'cerdos') > 0 as orden2;
select guardar_compra(jsonb_build_object('fecha', '2026-12-08', 'proveedor_nombre', 'P1', 'empresa_factura_id', 1, 'destino', 'granja', 'granja_id', :palenque, 'area', 'cerdos'),
  jsonb_build_array(jsonb_build_object('producto_nuevo', 'VACUNA PRUEBA', 'cantidad', 1, 'precio', 1000, 'rubro', 'medicamento'))) > 0 as compra;
select g->>'granja' as granja, g->>'fraccion' as fraccion, g->>'kg_alimento_s1' as kg_s1, g->'produccion'->>'destetados' as destetados,
       g->'produccion'->>'kg_destetados' as kg, g->'desecho'->>'importe' as desecho,
       (select sum((c->>'importe')::numeric) from json_array_elements(g->'costos') c where c->>'rubro' = 'medicamento') as medicamento_s1
from json_array_elements(costo_sitio1('2026-12-01', '2026-12-31')) g where g->>'granja' = 'Palenque';
select count(*) as hoja_cerdos from json_array_elements(respaldo_mes('2026-12-01', '2026-12-31')->'Cerdos semanal');
-- 0050: sitio en los destinos. Medicamento de 600 marcado sitio 2 (no entra) y orden de preiniciador marcada sitio 2.
select guardar_compra(jsonb_build_object('fecha', '2026-12-09', 'proveedor_nombre', 'P1', 'empresa_factura_id', 1, 'destino', 'granja', 'granja_id', :palenque, 'area', 'cerdos'),
  jsonb_build_array(jsonb_build_object('producto_nuevo', 'VACUNA ENGORDA', 'cantidad', 1, 'precio', 600, 'rubro', 'medicamento'))) as compra2 \gset
select fijar_sitio_cerdos('compras', :compra2, 'sitio 2');
select guardar_orden(p_fecha => '2026-12-06', p_formula_id => (select id from formulas where nombre = 'SMC PREINICIADOR 2-3'), p_kg => 1000, p_granja_id => :palenque, p_area => 'cerdos') as orden3 \gset
select fijar_sitio_cerdos('ordenes_produccion', :orden3, 'sitio 2');
-- venta: C2 de sitio 1 (desecho) y C2 sin sitio (aviso)
insert into ventas (especie, fecha, cliente_id, tipo_pago) values ('cerdo', '2026-12-09', (select id from clientes where nombre = 'CLIENTE CERDOS'), 'efectivo');
insert into venta_renglones (venta_id, granja_id, calidad, cantidad, kg, precio_kg) values ((select max(id) from ventas), :palenque, 'C2', 1, 100, 10), ((select max(id) from ventas), :palenque, 'C2', 1, 100, 7);
select fijar_sitio_venta((select max(id) from ventas), '["sitio 1", ""]');
\set ON_ERROR_STOP 0
-- ERROR esperado 4: sitio solo en cerdos
select fijar_sitio_cerdos('ordenes_produccion', (select max(id) from ordenes_produccion where area = 'cerdos'), 'sitio 9');
\set ON_ERROR_STOP 1
select g->>'fraccion' as fraccion, g->>'kg_alimento_s1' as kg_s1, g->>'kg_alimento_cerdos' as kg_tot, g->'desecho'->>'importe' as desecho, g->'desecho'->>'sin_sitio' as sin_sitio,
       (select sum((c->>'importe')::numeric) from json_array_elements(g->'costos') c where c->>'rubro' = 'medicamento') as medicamento_s1
from json_array_elements(costo_sitio1('2026-12-01', '2026-12-31')) g where g->>'granja' = 'Palenque';
