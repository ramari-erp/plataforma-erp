-- Prueba 0056: un producto con el nombre del catálogo y el de la factura.
\set ON_ERROR_STOP 1
insert into auth.users values ('00000000-0000-0000-0000-0000000000b1', 'compras@x'), ('00000000-0000-0000-0000-0000000000b4', 'admin@x');
insert into perfiles values ('00000000-0000-0000-0000-0000000000b1', 'Compras', 'capturista', true), ('00000000-0000-0000-0000-0000000000b4', 'Admin', 'administrador', true);
insert into perfil_modulos (perfil_id, modulo, nivel) values ('00000000-0000-0000-0000-0000000000b1', 'compras', 'capturar');
grant usage on schema public to authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
select id as flete from productos_compra where nombre = 'SERVICIO DE FLETE' \gset
select id as aguja from articulos where codigo = 'AL0121' \gset
set role authenticated; set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000b1';
-- La factura dice "FLETE TORTON GDL-TEPA": se agregó como producto nuevo al registrar la compra
select guardar_compra(jsonb_build_object('fecha', '2026-12-09', 'proveedor_nombre', 'TRANSPORTES DEL BAJIO', 'empresa_factura_id', 1, 'destino', 'planta'),
  jsonb_build_array(jsonb_build_object('producto_nuevo', 'flete torton gdl-tepa', 'cantidad', 1, 'precio', 5000, 'rubro', 'fletes'))) as c1 \gset
select id as nuevo from productos_compra where nombre = 'FLETE TORTON GDL-TEPA' \gset
\set ON_ERROR_STOP 0
-- ERROR esperado 1: solo el administrador relaciona al revisar
select relacionar_producto_compra(:nuevo, 'prod:' || :flete);
-- ERROR esperado 2: un nombre que ya es de otro producto
select agregar_nombre_producto('art:' || :aguja, 'servicio de flete');
\set ON_ERROR_STOP 1
select agregar_nombre_producto('art:' || :aguja, 'aguja hipodermica 18x1 1/2 (caja c/100)') > 0 as nombre_aguja;
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000b4';
select relacionar_producto_compra(:nuevo, 'prod:' || :flete);
select r.producto_id = :flete as renglon_movido from compra_renglones r where r.compra_id = :c1;
select activo, revisado from productos_compra where id = :nuevo;
select nombre, nombre_catalogo, clave like 'prod:%' as es_producto from v_nombres_productos order by nombre;
\set ON_ERROR_STOP 0
-- ERROR esperado 3: el nombre de la factura ya quedó como otro nombre
select agregar_nombre_producto('prod:' || :flete, 'Flete Torton GDL-Tepa');
\set ON_ERROR_STOP 1
-- Una compra nueva con el nombre de la factura otra vez cae en el producto del catálogo
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000b1';
select guardar_compra(jsonb_build_object('fecha', '2026-12-10', 'proveedor_nombre', 'TRANSPORTES DEL BAJIO', 'empresa_factura_id', 1, 'destino', 'planta'),
  jsonb_build_array(jsonb_build_object('producto_nuevo', 'FLETE TORTON GDL-TEPA', 'cantidad', 1, 'precio', 5200, 'rubro', 'fletes'))) as c2 \gset
select r.producto_id = :flete as va_al_catalogo from compra_renglones r where r.compra_id = :c2;
