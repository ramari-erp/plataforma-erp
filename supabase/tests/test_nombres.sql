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
-- 0057: productos repetidos
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000b4';
select a_nombre, b_nombre, motivo from productos_parecidos() where a_nombre like 'ARANDELA%' or a_nombre like 'MIX PROTECTIVE%' or a_nombre like 'TUBO%';
select id as arandela from productos_compra where nombre = 'ARANDELA' \gset
select id as arandelas from productos_compra where nombre = 'ARANDELAS' \gset
select fusionar_productos_compra(:arandela, array[:arandelas]) as juntados;
select activo from productos_compra where id = :arandelas;
select nombre_catalogo from v_nombres_productos where nombre = 'ARANDELAS';
select count(*) as ya_no_sugiere from productos_parecidos() where a_nombre like 'ARANDELA%';
select id as solda from productos_compra where nombre = 'SOLDADURA' \gset
select id as soldadora from productos_compra where nombre = 'SOLDADORA' \gset
select marcar_productos_distintos(:solda, :soldadora);
select count(*) as distintos_no_salen from productos_parecidos() where a_nombre = 'SOLDADURA';
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000b1';
\set ON_ERROR_STOP 0
-- ERROR esperado 4: solo el administrador junta productos
select fusionar_productos_compra(:solda, array[:soldadora]);
\set ON_ERROR_STOP 1
-- 0058: producto de compras = materia prima de planta (VIMIFOS 21% = ORTOFOSFATO)
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000b1';
select guardar_compra(jsonb_build_object('fecha', '2026-12-10', 'proveedor_nombre', 'NUTRIENTES DEL BAJIO', 'empresa_factura_id', 1, 'destino', 'planta'),
  jsonb_build_array(jsonb_build_object('producto_nuevo', 'VIMIFOS 21%', 'cantidad', 1000, 'precio', 18, 'rubro', 'alimento'))) as c3 \gset
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000b4';
select round(sum(importe)) as planta_antes from costos_detalle('2026-12-10', '2026-12-10') where tipo = 'planta' and rubro = 'alimento';
select relacionar_producto_compra((select id from productos_compra where nombre = 'VIMIFOS 21%'), 'mp:' || (select id from materias_primas where nombre = 'ORTOFOSFATO'));
select p.activo, m.nombre as materia_prima from productos_compra p join materias_primas m on m.id = p.materia_prima_id where p.nombre = 'VIMIFOS 21%';
select nombre, nombre_catalogo, clave like 'mp:%' as es_mp from v_nombres_productos where nombre = 'VIMIFOS 21%';
select count(*) as planta_despues from costos_detalle('2026-12-10', '2026-12-10') where tipo = 'planta' and rubro = 'alimento';
-- 0059: el usuario de compras (sin permiso de almacén) ve los almacenes y artículos para comprar con destino almacén
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000b1';
select count(*) > 0 as ve_almacenes from almacenes;
select count(*) > 0 as ve_articulos from articulos;
reset role;
