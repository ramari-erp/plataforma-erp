-- Prueba 0028: almacén central, pedidos de granja, salidas, conteos y permisos (base recién cargada)
\set ON_ERROR_STOP 1
insert into auth.users values ('00000000-0000-0000-0000-000000000031', 'alejandro@x'), ('00000000-0000-0000-0000-000000000032', 'durazno@x'),
  ('00000000-0000-0000-0000-000000000033', 'paraiso@x');
insert into perfiles values ('00000000-0000-0000-0000-000000000031', 'Alejandro', 'capturista', true),
  ('00000000-0000-0000-0000-000000000032', 'Granja Durazno', 'encargado_granja', true),
  ('00000000-0000-0000-0000-000000000033', 'Granja Paraíso', 'encargado_granja', true);
insert into perfil_modulos (perfil_id, modulo) values ('00000000-0000-0000-0000-000000000031', 'almacen'),
  ('00000000-0000-0000-0000-000000000032', 'almacen_granja'), ('00000000-0000-0000-0000-000000000033', 'almacen_granja');
insert into perfil_granjas select '00000000-0000-0000-0000-000000000032', id from granjas where nombre = 'Durazno';
insert into perfil_granjas select '00000000-0000-0000-0000-000000000033', id from granjas where nombre = 'Paraíso';
grant usage on schema public to authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
create function art(p text) returns bigint language sql as $$ select id from articulos where nombre = p $$;
create function alm(p text) returns bigint language sql as $$ select id from almacenes where nombre = p $$;
create function gr(p text) returns bigint language sql as $$ select id from granjas where nombre = p $$;
grant execute on function art(text), alm(text), gr(text) to authenticated;

-- Alejandro: entrada con factura. ZYTRA 1000 @ 295 + 100 @ 300 → promedio 295.45; BAYTRIL sin costo + 10 @ 500 → 500
set role authenticated; set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000031';
select guardar_entrada_alm(jsonb_build_object('fecha', current_date, 'almacen_id', alm('ALMACÉN CENTRAL'), 'factura', 'FV-77'),
  jsonb_build_array(jsonb_build_object('articulo_id', art('ZYTRA 1LT'), 'cantidad', 100, 'costo_unitario', 300),
                    jsonb_build_object('articulo_id', art('BAYTRIL'), 'cantidad', 10, 'costo_unitario', 500))) as entrada;
select articulo, existencia, costo_promedio, valor from v_existencias_alm where articulo in ('ZYTRA 1LT', 'BAYTRIL', 'CLAVOS') and almacen_id = alm('ALMACÉN CENTRAL') order by 1;

-- Durazno pide ZYTRA 20, BAYTRIL 5 y CLAVOS 10 para cerdos
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000032';
select guardar_pedido_alm(jsonb_build_object('granja_id', gr('Durazno'), 'area', 'cerdos', 'notas', 'para la semana'),
  jsonb_build_array(jsonb_build_object('articulo_id', art('ZYTRA 1LT'), 'cantidad', 20), jsonb_build_object('articulo_id', art('BAYTRIL'), 'cantidad', 5),
                    jsonb_build_object('articulo_id', art('CLAVOS'), 'cantidad', 10))) as pedido;

-- Paraíso no ve el pedido de Durazno
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000033';
select count(*) as pedidos_que_ve_paraiso from pedidos_alm;

-- Alejandro surte: ZYTRA completo, BAYTRIL 3 (no hay más), en lugar de CLAVOS entrega GRAPAS (sustituto)
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000031';
select articulo, cantidad_solicitada, existencia from v_pedido_alm_renglones order by id;
select surtir_pedido_alm((select max(id) from pedidos_alm), (select jsonb_agg(jsonb_build_object('renglon_id', r.id,
    'articulo_surtido_id', case when a.nombre = 'CLAVOS' then art('GRAPAS 14MM 1000 PIEZAS') else r.articulo_id end,
    'cantidad_surtida', case a.nombre when 'BAYTRIL' then 3 when 'CLAVOS' then 1 else r.cantidad_solicitada end,
    'nota', case when a.nombre = 'CLAVOS' then 'no hay clavos; van grapas' end))
  from pedido_alm_renglones r join articulos a on a.id = r.articulo_id where r.pedido_id = (select max(id) from pedidos_alm)), 'listo en mostrador');
select estado, con_cambios, importe from v_pedidos_alm;
select granja, area, articulo, cantidad, costo_unitario, importe from v_cargos_alm order by articulo;
select articulo, existencia from v_existencias_alm where articulo in ('ZYTRA 1LT', 'BAYTRIL', 'GRAPAS 14MM 1000 PIEZAS') and almacen_id = alm('ALMACÉN CENTRAL') order by 1;

-- Salida directa a Paraíso (aves) de 10 ZYTRA; conteo: físico 1065 contra sistema 1070 (1100 − 20 − 10) → ajuste −5
select guardar_salida_alm(jsonb_build_object('fecha', current_date, 'almacen_id', alm('ALMACÉN CENTRAL'), 'granja_id', gr('Paraíso'), 'area', 'aves', 'recibe', 'Juan'),
  jsonb_build_array(jsonb_build_object('articulo_id', art('ZYTRA 1LT'), 'cantidad', 10))) as salida;
select * from registrar_conteo_alm(alm('ALMACÉN CENTRAL'), current_date, jsonb_build_array(jsonb_build_object('articulo_id', art('ZYTRA 1LT'), 'cantidad', 1065, 'motivo', 'caja rota')));
select articulo, existencia from v_existencias_alm where articulo = 'ZYTRA 1LT' and almacen_id = alm('ALMACÉN CENTRAL');
select articulo, diferencia, valor_diferencia, faltantes_90_dias from v_conteos_alm;
select count(*) > 0 as hay_sugerencias_de_corte from v_corte_sugerido_alm;

-- Durazno recibe (faltó BAYTRIL); su almacén general registra una entrada directa de empaque y una salida a aves
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000032';
select recibir_pedido_alm((select max(id) from pedidos_alm), false, 'Baytril llegaron 3 de 5 (ya avisado)');
select estado, recibido_completo, nota_recepcion from pedidos_alm;
select crear_articulo('Cono de huevo 30 piezas', 'pieza', 'empaque') as articulo_nuevo;
select nombre, revisado from articulos where nombre like 'CONO%';
select guardar_entrada_alm(jsonb_build_object('fecha', current_date, 'almacen_id', alm('Durazno · Aves'), 'factura', 'EMP-1'),
  jsonb_build_array(jsonb_build_object('articulo_id', art('CONO DE HUEVO 30 PIEZAS'), 'cantidad', 1000, 'costo_unitario', 2.5))) as entrada_granja;
select guardar_salida_alm(jsonb_build_object('fecha', current_date, 'almacen_id', alm('Durazno · Aves'), 'area', 'aves'),
  jsonb_build_array(jsonb_build_object('articulo_id', art('CONO DE HUEVO 30 PIEZAS'), 'cantidad', 400))) as consumo_granja;
select granja, area, articulo, cantidad, importe from v_cargos_alm where articulo like 'CONO%';

\set ON_ERROR_STOP 0
select surtir_pedido_alm((select max(id) from pedidos_alm), '[]');                                    -- granja no surte
select guardar_entrada_alm(jsonb_build_object('fecha', current_date, 'almacen_id', alm('ALMACÉN CENTRAL')),
  jsonb_build_array(jsonb_build_object('articulo_id', art('ZYTRA 1LT'), 'cantidad', 1, 'costo_unitario', 1)));   -- granja no captura en central
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000033';
select recibir_pedido_alm(1, true);                                                                -- Paraíso no recibe lo de Durazno
select guardar_pedido_alm(jsonb_build_object('granja_id', gr('Durazno')), '[{"articulo_id": 1, "cantidad": 1}]');   -- ni pide por Durazno
reset role;

-- 0029: lo que entró a Durazno (pedido surtido a cerdos + empaque comprado a su almacén y lo que usó)
\set ON_ERROR_STOP 1
set role authenticated; set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000032';
select rubro, concepto, cantidad, importe, carga_costo, detalle from entradas_granja(gr('Durazno'), current_date - 7, current_date) order by rubro, concepto;
\set ON_ERROR_STOP 0
select count(*) from entradas_granja(gr('Paraíso'), current_date - 7, current_date);   -- Durazno no ve Paraíso
reset role;

-- 0031: actualizar inventario. ZYTRA hoy 1065 (después del conteo y movimientos); se cuenta 900 a costo 280.
-- BAYTRIL: se cuenta 40 ayer (antes del pedido de hoy) → hoy 40 + 10 entrada − 3 pedido = 47
\set ON_ERROR_STOP 1
set role authenticated; set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000031';
select actualizar_inventario_alm(alm('ALMACÉN CENTRAL'), current_date, jsonb_build_array(jsonb_build_object('articulo_id', art('ZYTRA 1LT'), 'cantidad', 900, 'costo_unitario', 280)));
select actualizar_inventario_alm(alm('ALMACÉN CENTRAL'), current_date - 1, jsonb_build_array(jsonb_build_object('articulo_id', art('BAYTRIL'), 'cantidad', 40)));
select articulo, existencia, costo_promedio from v_existencias_alm where articulo in ('ZYTRA 1LT', 'BAYTRIL') and almacen_id = alm('ALMACÉN CENTRAL') order by 1;
select articulo, existencia_antes, contado, cambio from v_arranques_alm order by id;
select count(*) as conteos_con_diferencia from v_conteos_alm where diferencia <> 0;   -- no agrega faltantes
reset role;
