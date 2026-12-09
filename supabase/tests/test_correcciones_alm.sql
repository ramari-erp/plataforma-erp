-- Prueba 0039: compras por paquete (entran piezas) y Almacén → Artículos y precios (correcciones con bitácora).
\set ON_ERROR_STOP 1
insert into auth.users values ('00000000-0000-0000-0000-000000000061', 'compras@x'), ('00000000-0000-0000-0000-000000000062', 'almacen@x'),
  ('00000000-0000-0000-0000-000000000064', 'admin@x');
insert into perfiles values ('00000000-0000-0000-0000-000000000061', 'Compras', 'capturista', true), ('00000000-0000-0000-0000-000000000062', 'Alejandro', 'capturista', true),
  ('00000000-0000-0000-0000-000000000064', 'Admin', 'administrador', true);
insert into perfil_modulos (perfil_id, modulo, nivel) values ('00000000-0000-0000-0000-000000000061', 'compras', 'capturar'),
  ('00000000-0000-0000-0000-000000000062', 'almacen', 'capturar');
grant usage on schema public to authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
select id as central from almacenes where granja_id is null limit 1 \gset
select id as aguja from articulos where codigo = 'AL0121' \gset
select id as baytril from articulos where codigo = 'AL0380' \gset
select id as zytra from articulos where codigo = 'AL0376' \gset
select piezas_por_paquete as pzas_datos, (select costo_unitario from inventario_inicial_alm where articulo_id = :aguja and almacen_id = :central) as costo_aguja
from articulos where id = :aguja;
-- un artículo sin inventario inicial
insert into articulos (nombre, unidad, categoria) values ('PRUEBA SIN INICIAL', 'pieza', 'otro');
select id as sin_inicial from articulos where nombre = 'PRUEBA SIN INICIAL' \gset

-- 1) Compra de 3 cajas de agujas de 100 a $70 la caja: al recibir 2 cajas entran 200 piezas a $0.70
set role authenticated; set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000061';
select guardar_compra(jsonb_build_object('fecha', '2026-12-08', 'proveedor_nombre', 'DISTRIBUIDORA PAVET SA DE CV', 'empresa_factura_id', 1,
  'destino', 'almacen', 'almacen_id', :central),
  jsonb_build_array(jsonb_build_object('articulo_id', :aguja, 'cantidad', 3, 'unidad', 'caja', 'precio', 70, 'piezas_por_unidad', 100, 'lleva_iva', true))) as compra \gset
select articulo, cantidad, piezas_por_unidad, pendiente from compras_por_llegar() where compra_id = :compra;
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000062';
select recibir_compra(:compra, '2026-12-09', (select jsonb_agg(jsonb_build_object('renglon_id', renglon_id, 'cantidad', 2)) from compras_por_llegar() where compra_id = :compra)) as entrada \gset
select r.cantidad as piezas_entraron, r.costo_unitario as costo_pieza from entrada_alm_renglones r where r.entrada_id = :entrada;
select existencia, costo_promedio from saldos_alm where almacen_id = :central and articulo_id = :aguja;

-- 2) Corregir artículo: nombre, código y piezas por paquete (con motivo) → bitácora
select corregir_articulo_alm(:baytril, '{"nombre": "baytril 10%  25 ml", "piezas_por_paquete": 1, "minimo": "20"}', 'nombre incompleto');
select nombre, piezas_por_paquete, minimo from articulos where id = :baytril;
\set ON_ERROR_STOP 0
-- ERROR esperado 1: nombre de otro artículo
select corregir_articulo_alm(:baytril, '{"nombre": "ZYTRA 1LT"}');
-- ERROR esperado 2: aceptar artículos solo el administrador
select corregir_articulo_alm(:baytril, '{"revisado": true}');
\set ON_ERROR_STOP 1

-- 3) Corregir costo inicial: recalcula el kárdex; vaciar = sin costo
select corregir_costo_alm(:baytril, 480, null, 'factura de 2026') as almacenes_corregidos;
select costo_promedio from saldos_alm where almacen_id = :central and articulo_id = :baytril;
select corregir_costo_alm(:baytril, 480) as sin_cambio;
select corregir_costo_alm(:zytra, null, :central, 'esperar factura') as vaciado;
select costo_unitario from inventario_inicial_alm where almacen_id = :central and articulo_id = :zytra;
\set ON_ERROR_STOP 0
-- ERROR esperado 3: artículo sin inventario inicial
select corregir_costo_alm(:sin_inicial, 10);
\set ON_ERROR_STOP 1
select campo, antes, despues, motivo, usuario from v_correcciones_alm order by id;

\set ON_ERROR_STOP 0
-- ERROR esperado 4: quien solo captura compras no corrige artículos
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000061';
select corregir_articulo_alm(:baytril, '{"unidad": "caja"}');
\set ON_ERROR_STOP 1
-- el administrador acepta
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000064';
select corregir_articulo_alm(:sin_inicial, '{"revisado": true}');
select count(*) as correcciones from correcciones_alm;
