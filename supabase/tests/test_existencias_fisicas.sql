-- Prueba 0044: existencias físicas (inventario inicial por almacén), bloqueo y cargo a la granja.
\set ON_ERROR_STOP 1
insert into auth.users values ('00000000-0000-0000-0000-0000000000a1', 'almacen@x'), ('00000000-0000-0000-0000-0000000000a4', 'admin@x');
insert into perfiles values ('00000000-0000-0000-0000-0000000000a1', 'Alejandro', 'capturista', true), ('00000000-0000-0000-0000-0000000000a4', 'Admin', 'administrador', true);
insert into perfil_modulos (perfil_id, modulo, nivel) values ('00000000-0000-0000-0000-0000000000a1', 'almacen', 'capturar');
grant usage on schema public to authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
select a.id as alm, a.granja_id as granja from almacenes a join granjas g on g.id = a.granja_id where g.nombre = 'Durazno' and a.area = 'aves' \gset
select id as central from almacenes where granja_id is null \gset
select id as aguja from articulos where codigo = 'AL0121' \gset
set role authenticated; set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000a1';

-- 1) Conteo en el almacén de aves de Durazno: 500 agujas a $0.68 y un producto nuevo (caja de 12 a $240 → $20 c/u)
select guardar_existencias_fisicas(:alm, '2026-12-01', jsonb_build_array(
  jsonb_build_object('articulo_id', :aguja, 'cantidad', 500, 'costo_unitario', 0.68),
  jsonb_build_object('cantidad', 30, 'nuevo', jsonb_build_object('nombre', 'Vitamina AD3E 500 ml', 'categoria', 'medicamento',
    'presentacion', 'caja', 'piezas', 12, 'precio', 240, 'proveedor_nombre', 'Laboratorios Ecozoo SA de CV')))) as renglones;
select nombre, unidad, presentacion, piezas_por_paquete, revisado, (select nombre from proveedores p where p.id = proveedor_id) as proveedor
from articulos where nombre = 'VITAMINA AD3E 500 ML';
select a.nombre, s.existencia, s.costo_promedio from saldos_alm s join articulos a on a.id = s.articulo_id where s.almacen_id = :alm and s.existencia > 0 order by 1;
select inicial_fecha, inicial_bloqueado, articulos_contados, valor from v_almacenes_inicial where id = :alm;

-- 2) Corregir antes de bloquear (otra cantidad); una salida de consumo de 300 y luego 300: las primeras 400 ya estaban cargadas
select guardar_existencias_fisicas(:alm, '2026-12-01', jsonb_build_array(jsonb_build_object('articulo_id', :aguja, 'cantidad', 400, 'costo_unitario', 0.68)));
select guardar_salida_alm(jsonb_build_object('fecha', '2026-12-05', 'almacen_id', :alm, 'area', 'aves', 'recibe', 'Consumo de granja'),
  jsonb_build_array(jsonb_build_object('articulo_id', :aguja, 'cantidad', 300)));
select guardar_salida_alm(jsonb_build_object('fecha', '2026-12-06', 'almacen_id', :alm, 'area', 'aves', 'recibe', 'Consumo de granja'),
  jsonb_build_array(jsonb_build_object('articulo_id', :aguja, 'cantidad', 300)));
select origen, cantidad, importe from v_cargos_alm where almacen_id = :alm and articulo_id = :aguja order by fecha;
select origen, cantidad, importe, carga_costo from entradas_granja(:granja, '2026-12-01', '2026-12-31')
where concepto like 'AGUJA%' or concepto like 'VITAMINA AD3E%' order by fecha, origen;

\set ON_ERROR_STOP 0
-- ERROR esperado 1: producto nuevo sin proveedor
select guardar_existencias_fisicas(:central, '2026-12-01', '[{"cantidad": 5, "nuevo": {"nombre": "Pinzas", "presentacion": "pieza", "piezas": 1, "precio": 90}}]');
-- ERROR esperado 2: bloquear solo el administrador
select bloquear_inventario_alm(:alm, true);
\set ON_ERROR_STOP 1
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000a4';
select bloquear_inventario_alm(:alm, true);
select inicial_bloqueado, bloqueado_por from v_almacenes_inicial where id = :alm;
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000a1';
\set ON_ERROR_STOP 0
-- ERROR esperado 3: bloqueado ya no se cambia
select guardar_existencias_fisicas(:alm, '2026-12-01', jsonb_build_array(jsonb_build_object('articulo_id', :aguja, 'cantidad', 1)));
-- ERROR esperado 4: tampoco con "Actualizar inventario"
select actualizar_inventario_alm(:alm, '2026-12-08', jsonb_build_array(jsonb_build_object('articulo_id', :aguja, 'cantidad', 1)));
\set ON_ERROR_STOP 1
-- el administrador lo desbloquea si hubo un error grande
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000a4';
select bloquear_inventario_alm(:alm, false);
select inicial_bloqueado from v_almacenes_inicial where id = :alm;
