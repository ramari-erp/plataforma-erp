-- Prueba 0032: aves (registro por caseta, inventario, crianza → postura, costo de la pollita, depreciación, consumos, gastos)
\set ON_ERROR_STOP 1
insert into auth.users values ('00000000-0000-0000-0000-000000000041', 'vet@x'), ('00000000-0000-0000-0000-000000000042', 'paraiso@x'),
  ('00000000-0000-0000-0000-000000000043', 'admin@x');
insert into perfiles values ('00000000-0000-0000-0000-000000000041', 'Médico veterinario', 'capturista', true),
  ('00000000-0000-0000-0000-000000000042', 'Encargado Paraíso', 'encargado_granja', true),
  ('00000000-0000-0000-0000-000000000043', 'Admin', 'administrador', true);
insert into perfil_modulos (perfil_id, modulo, nivel) values ('00000000-0000-0000-0000-000000000041', 'aves', 'capturar'),
  ('00000000-0000-0000-0000-000000000042', 'aves', 'capturar'), ('00000000-0000-0000-0000-000000000043', 'almacen', 'capturar');
insert into perfil_granjas select '00000000-0000-0000-0000-000000000042', id from granjas where nombre = 'Paraíso';
grant usage on schema public to authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
create function gr(p text) returns bigint language sql as $$ select id from granjas where nombre = p $$;
create function cs(g text, c text) returns bigint language sql as $$ select c2.id from casetas c2 join granjas g2 on g2.id = c2.granja_id where g2.nombre = g and c2.nombre = c and c2.area = 'aves' $$;
create function art(p text) returns bigint language sql as $$ select id from articulos where nombre = p $$;
grant execute on function gr(text), cs(text, text), art(text) to authenticated;

-- Venta de gallina de desecho de Paraíso: 500 aves (se captura en Ventas generales)
insert into clientes (nombre) values ('RASTRO TEST');
insert into ventas (especie, fecha, cliente_id, tipo_pago) values ('general', '2026-12-07', (select id from clientes where nombre = 'RASTRO TEST'), 'efectivo');
insert into venta_renglones (venta_id, granja_id, cantidad, kg, precio_kg, producto_id, precio_por)
values ((select max(id) from ventas), gr('Paraíso'), 500, 900, 10, (select id from productos_venta where nombre ilike 'GALLINA%' limit 1), 'kg');

select max(id) as venta from ventas \gset
select id as alm_lared from almacenes where nombre = 'La Red · Aves' \gset
select min(id) as vacuna from articulos where categoria = 'vacuna' \gset

-- El veterinario reparte Paraíso a sus 3 casetas (la historia estaba por granja completa)
set role authenticated; set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000041';
select repartir_aves_casetas(gr('Paraíso'), '2026-12-07', jsonb_build_array(
  jsonb_build_object('caseta_id', cs('Paraíso', 'Caseta 1'), 'aves', 13000),
  jsonb_build_object('caseta_id', cs('Paraíso', 'Caseta 2'), 'aves', 13100),
  jsonb_build_object('caseta_id', cs('Paraíso', 'Caseta 3'), 'aves', 13135))) as aves_repartidas;
select caseta, aves, (select codigo from lotes where id = lote_id) as parvada from v_aves_inventario where granja = 'Paraíso' order by caseta nulls first;

-- Registro del día por caseta: la caseta 3 baja su postura
select guardar_aves_dia(gr('Paraíso'), '2026-12-07', jsonb_build_array(
  jsonb_build_object('caseta_id', cs('Paraíso', 'Caseta 1'), 'mortalidad', 5, 'huevo_linea', 9000, 'huevo_sucio', 300, 'huevo_roto', 100, 'peso_huevo_g', 61.5),
  jsonb_build_object('caseta_id', cs('Paraíso', 'Caseta 2'), 'mortalidad', 7, 'huevo_linea', 9100, 'huevo_sucio', 250, 'huevo_roto', 90, 'peso_huevo_g', 62),
  jsonb_build_object('caseta_id', cs('Paraíso', 'Caseta 3'), 'mortalidad', 9, 'huevo_linea', 7000, 'huevo_sucio', 200, 'huevo_roto', 80, 'peso_huevo_g', 61))) as renglones;
select caseta, aves, huevos, cajas, kg_huevo, postura_pct, parvada from v_aves_diario where granja = 'Paraíso' and fecha = '2026-12-07' order by caseta;
select granja, aves, mortalidad, huevos, kg_huevo, postura_pct, peso_huevo_g, casetas from v_aves_granja_dia where granja = 'Paraíso' and fecha = '2026-12-07';

-- Salida de 300 gallinas ligadas a la venta
select registrar_movimiento_aves(jsonb_build_object('fecha', '2026-12-07', 'granja_id', gr('Paraíso'), 'caseta_id', cs('Paraíso', 'Caseta 1'),
  'tipo', 'venta', 'cantidad', 300, 'venta_id', :venta)) as venta_ligada;
select cliente, granja, aves_vendidas, aves_ligadas from ventas_aves('2026-11-01');

\set ON_ERROR_STOP 0
-- 1) Ligar 300 más a una venta de 500: no
select registrar_movimiento_aves(jsonb_build_object('fecha', '2026-12-07', 'granja_id', gr('Paraíso'), 'tipo', 'venta', 'cantidad', 300, 'venta_id', :venta));
-- 2) Mezclar granja completa con casetas el mismo día: no
select guardar_aves_dia(gr('Paraíso'), '2026-12-07', '[{"mortalidad": 3}]');
-- 3) Ajuste sin motivo: no
select registrar_movimiento_aves(jsonb_build_object('fecha', '2026-12-07', 'granja_id', gr('Paraíso'), 'tipo', 'ajuste', 'cantidad', -4));
-- 4) El encargado de Paraíso no captura Durazno
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000042';
select guardar_aves_dia(gr('Durazno'), '2026-12-07', '[{"mortalidad": 3}]');
\set ON_ERROR_STOP 1
select count(*) as dias_durazno_que_ve_paraiso from aves_diario where granja_id = gr('Durazno');

-- Crianza en La Red: llegan 20,000 pollitas a $17.50
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000041';
select crear_parvada(jsonb_build_object('codigo', 'RMR 2027-1', 'granja_id', gr('La Red'), 'etapa', 'crianza', 'fecha', '2026-06-01',
  'linea_genetica', 'Bovans', 'fecha_nacimiento', '2026-06-01', 'costo_compra', 350000,
  'casetas', jsonb_build_array(jsonb_build_object('caseta_id', cs('La Red', 'Caseta 1'), 'aves', 20000)))) as parvada;
select guardar_aves_dia(gr('La Red'), '2026-07-01', jsonb_build_array(jsonb_build_object('caseta_id', cs('La Red', 'Caseta 1'), 'mortalidad', 400)));
select guardar_gasto_granja(jsonb_build_object('fecha', '2026-07-15', 'granja_id', gr('La Red'), 'rubro', 'luz', 'concepto', 'Recibo CFE', 'monto', 60000));
select guardar_gasto_granja(jsonb_build_object('fecha', '2026-08-15', 'granja_id', gr('La Red'), 'rubro', 'gas', 'concepto', 'Gas de calentadores', 'monto', 40000));

-- Almacén de La Red · Aves con vacuna; el veterinario registra que la usó (baja inventario y carga costo)
reset role; set role authenticated; set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000043';
select guardar_inventario_inicial_alm(:alm_lared, '2026-06-01',
  jsonb_build_array(jsonb_build_object('articulo_id', :vacuna, 'cantidad', 100, 'costo_unitario', 380)));
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000041';
select articulo, existencia, costo_promedio from existencias_aves(gr('La Red'));
select registrar_consumo_aves(gr('La Red'), :alm_lared, '2026-07-20',
  jsonb_build_array(jsonb_build_object('articulo_id', :vacuna, 'cantidad', 50)), 'Vacuna Newcastle') as consumo;
select tipo, rubro, cantidad, importe, se_puede_quitar from consumos_aves(gr('La Red'), '2026-06-01', '2026-12-31') order by fecha;

-- Costo de crianza: compra 350,000 + luz 60,000 + gas 40,000 + vacuna 19,000 = 469,000; 19,600 vivas
select * from costo_crianza((select lote_id from v_parvadas where codigo = 'RMR 2027-1'));
select aves_lote((select lote_id from v_parvadas where codigo = 'RMR 2027-1'), '2026-09-30') as vivas_al_trasladar;

-- Traslado a Princesita casetas 5 y 6 (llegan 19,500: 100 menos en el camino)
select trasladar_parvada((select lote_id from v_parvadas where codigo = 'RMR 2027-1'), '2026-10-01', gr('Princesita'), jsonb_build_array(
  jsonb_build_object('caseta_id', cs('Princesita', 'Caseta 5'), 'aves', 9800), jsonb_build_object('caseta_id', cs('Princesita', 'Caseta 6'), 'aves', 9700))) as costo_por_ave;
select codigo, granja, etapa, aves, costo_ave_inicio, depreciacion_kg, casetas from v_parvadas where codigo = 'RMR 2027-1';
select granja, caseta, aves from v_aves_inventario where granja in ('La Red', 'Princesita') order by 1, 2 nulls first;

-- Dos días de postura en Princesita caseta 5 (la caseta ya es de la parvada nueva) → depreciación por kg
select guardar_aves_dia(gr('Princesita'), '2026-12-07', jsonb_build_array(jsonb_build_object('caseta_id', cs('Princesita', 'Caseta 5'),
  'mortalidad', 10, 'huevo_linea', 7000, 'peso_huevo_g', 55)));
select fecha, aves, kg_huevo, valor_ave, depreciacion, perdida_mortalidad from depreciacion_parvada((select lote_id from v_parvadas where codigo = 'RMR 2027-1'), '2026-12-07') where fecha >= '2026-12-06';
select parvada, kg_huevo, depreciacion, perdida_mortalidad, valor_ave, aves from depreciacion_aves('2026-12-07', '2026-12-31') where parvada = 'RMR 2027-1';

-- Lo que entró a La Red muestra los gastos directos
select rubro, concepto, importe, origen from entradas_granja(gr('La Red'), '2026-06-01', '2026-12-31') where origen = 'gasto' order by fecha;

-- Curvas estándar (0033): la parvada trasladada toma de la curva Bovans los kg de huevo que pondrá hasta la semana 100
select codigo, curva, kg_huevo_ave, depreciacion_kg, semana_desecho from v_parvadas where codigo = 'RMR 2027-1';
select kg_esperados_curva((select lote_id from v_parvadas where codigo = 'RMR 2027-1'), '2026-10-01', 100, 100) as kg_estandar_100,
       kg_esperados_curva((select lote_id from v_parvadas where codigo = 'RMR 2027-1'), '2026-10-01', 80, 100) as kg_estandar_80;
-- Durazno (historia): real contra estándar por semana y desempeño
select parvada, semana, postura_real, postura_estandar, pct_estandar from v_aves_semana_parvada where parvada = 'DURAZNO BOVANS' order by semana desc limit 3;
select codigo, desempeno_pct from v_parvadas where codigo in ('DURAZNO BOVANS', 'PARAÍSO BOVANS', 'PRINCESITA HY-LINE') order by 1;
-- Valor por ave al 30 sep: kg vacío = se calcula con la curva × desempeño
select guardar_parvada((select lote_id from v_parvadas where codigo = 'PARAÍSO BOVANS'),
  jsonb_build_object('codigo', 'PARAÍSO BOVANS', 'linea_genetica', 'Bovans', 'fecha_nacimiento', '2025-12-02', 'costo_ave_inicio', 84.42, 'fecha_valor', '2026-09-30', 'kg_huevo_ave', ''));
select codigo, costo_ave_inicio, kg_huevo_ave, depreciacion_kg from v_parvadas where codigo = 'PARAÍSO BOVANS';

-- 0034: crianza de La Red (del chat), tolvas, peso del ave y bodega de huevo
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000041';
select codigo, etapa, aves, aves_recibidas from v_parvadas where codigo = 'LA RED OCT 2026';
select fecha, kg, kg_antes, kg_llego, consumo_kg from tolvas_aves(gr('La Red'), '2026-12-03', '2026-12-06');
select semana, peso_ave_min, peso_ave_g, peso_ave_max from curvas_estandar_aves where linea = 'Bovans White' and semana in (7, 8);
select fecha, peso_ave_g from v_aves_granja_dia where granja = 'La Red' and fecha >= '2026-12-04' order by fecha;
-- Conteo de bodega capturado en la plataforma y lo que se produjo/vendió
select guardar_bodega_huevo(gr('Paraíso'), '2026-12-07', '[{"calidad": "huevo_linea", "piezas": 3600}, {"calidad": "huevo_roto", "piezas": 300}]');
select guardar_lecturas_tolvas(gr('La Red'), '2026-12-07', jsonb_build_array(jsonb_build_object('caseta_id', cs('La Red', 'Caseta 1'), 'kg', 30000, 'pct', 82)));
select fecha, calidad, producido, vendido, conteo from bodega_huevo(gr('Paraíso'), '2026-12-05', '2026-12-07') where calidad in ('huevo_linea', 'huevo_roto') order by 1, 2;

-- 0035: edición completa de la parvada, solo administrador
\set ON_ERROR_STOP 0
select editar_parvada((select lote_id from v_parvadas where codigo = 'LA RED OCT 2026'), '{"codigo": "LA RED OCT 2026", "costo_compra": "2100000"}');
\set ON_ERROR_STOP 1
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000043';
select editar_parvada((select lote_id from v_parvadas where codigo = 'LA RED OCT 2026'), jsonb_build_object('codigo', 'LA RED OCT 2026',
  'etapa', 'crianza', 'linea_genetica', 'Bovans White', 'fecha_nacimiento', '2026-10-09', 'fecha_inicio', '2026-10-09',
  'aves_recibidas', 124746, 'costo_compra', 2183055, 'notas', 'Costo capturado por el administrador'));
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000041';
select codigo, etapa, aves_recibidas, costo_compra, round(costo_compra / aves_recibidas, 2) as por_pollita, notas from v_parvadas where codigo = 'LA RED OCT 2026';
select rubro, importe from costo_crianza((select lote_id from v_parvadas where codigo = 'LA RED OCT 2026'));

-- 0036: lectura por tolva en % (kg con la capacidad); reemplaza la del chat (sin tolva) de ese día
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000041';
select fecha, kg from tolvas_aves(gr('La Red'), '2026-12-06', '2026-12-06');
select guardar_lecturas_tolvas(gr('La Red'), '2026-12-06', (select jsonb_agg(jsonb_build_object('tolva_id', t.id, 'pct', 50)) from tolvas t
  join casetas c on c.id = t.caseta_id where c.granja_id = gr('La Red') and c.area = 'aves'));
select c.nombre as caseta, t.nombre as tolva, l.pct, l.kg from lecturas_tolvas l left join tolvas t on t.id = l.tolva_id left join casetas c on c.id = l.caseta_id
 where l.granja_id = gr('La Red') and l.fecha = '2026-12-06' order by 1, 2;
select fecha, kg from tolvas_aves(gr('La Red'), '2026-12-06', '2026-12-06');
