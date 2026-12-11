-- Prueba 0054: compra en dólares pagada en pesos al tipo de cambio real; materia prima de contrato en dólares.
\set ON_ERROR_STOP 1
insert into auth.users values ('00000000-0000-0000-0000-0000000000b1', 'compras@x');
insert into perfiles values ('00000000-0000-0000-0000-0000000000b1', 'Compras', 'capturista', true);
insert into perfil_modulos (perfil_id, modulo, nivel) values ('00000000-0000-0000-0000-0000000000b1', 'compras', 'capturar'), ('00000000-0000-0000-0000-0000000000b1', 'almacen', 'capturar');
grant usage on schema public to authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
select id as central from almacenes where granja_id is null \gset
select id as aguja from articulos where codigo = 'AL0121' \gset
select id as cuenta from cuentas_bancarias where clabe = '072396005973763933' \gset
select id as sorgo from materias_primas where nombre ilike 'sorgo%' order by id limit 1 \gset
insert into proveedores (nombre) values ('GRANOS DEL NORTE USD');
-- llegada de sorgo de contrato en dólares: 10,000 kg a 0.20 USD (2,000 USD) con TC 20 → 4.00 $/kg, total 40,000
insert into llegadas_mp (fecha, proveedor_id, materia_prima_id, kg_neto, precio_kg, tipo_cambio, factura)
values ('2026-12-01', (select id from proveedores where nombre = 'GRANOS DEL NORTE USD'), :sorgo, 10000, 4.00, 20, 'GN-77');
select id as llegada from llegadas_mp where factura = 'GN-77' \gset
set role authenticated; set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000b1';

-- 1) Compra de 100 USD (10 cajas de 100 agujas a 10 USD) con TC de factura 20; se recibe a 2.00 $/pieza
select guardar_compra(jsonb_build_object('fecha', '2026-12-01', 'proveedor_nombre', 'DISTRIBUIDORA PAVET', 'empresa_factura_id', 1,
  'destino', 'almacen', 'almacen_id', :central, 'moneda', 'USD', 'tipo_cambio', 20),
  jsonb_build_array(jsonb_build_object('articulo_id', :aguja, 'cantidad', 10, 'precio', 10, 'piezas_por_unidad', 100, 'lleva_iva', false))) as c1 \gset
select recibir_compra(:c1, '2026-12-02', (select jsonb_agg(jsonb_build_object('renglon_id', renglon_id, 'cantidad', 10)) from compras_por_llegar() where compra_id = :c1)) as entrada \gset
select costo_unitario from entrada_alm_renglones where entrada_id = :entrada;
\set ON_ERROR_STOP 0
-- ERROR esperado 1: compra en USD desde cuenta en pesos sin decir cuánto se pagó en pesos
select guardar_egreso(jsonb_build_object('fecha', '2026-12-09', 'cuenta_id', :cuenta, 'monto', 1850), jsonb_build_array(jsonb_build_object('compra_id', :c1, 'monto', 100)));
\set ON_ERROR_STOP 1
-- se paga: 100 USD con 1,850 pesos → TC real 18.50; el costo por pieza baja a 1.85
select guardar_egreso(jsonb_build_object('fecha', '2026-12-09', 'cuenta_id', :cuenta, 'monto', 1850),
  jsonb_build_array(jsonb_build_object('compra_id', :c1, 'monto', 100, 'tipo_cambio', 18.5))) as e1 \gset
select tipo_cambio, tipo_cambio_factura from compras where id = :c1;
select saldo from v_compras where id = :c1;
select costo_unitario from entrada_alm_renglones where entrada_id = :entrada;
select costo_unitario as costo_kardex from movimientos_alm where origen = 'entrada' and origen_id = :entrada limit 1;

-- 2) Materia prima: la mitad (1,000 USD) a 18.50 = 18,500 pesos
\set ON_ERROR_STOP 0
-- ERROR esperado 2: se quieren liquidar más dólares de los que se deben (2,100 USD × 19 = 39,900 pesos)
select guardar_egreso(jsonb_build_object('fecha', '2026-12-09', 'cuenta_id', :cuenta, 'monto', 39900),
  jsonb_build_array(jsonb_build_object('llegada_id', :llegada, 'monto', 39900, 'tipo_cambio', 19)));
\set ON_ERROR_STOP 1
select guardar_egreso(jsonb_build_object('fecha', '2026-12-09', 'cuenta_id', :cuenta, 'monto', 18500),
  jsonb_build_array(jsonb_build_object('llegada_id', :llegada, 'monto', 18500, 'tipo_cambio', 18.5))) as e2 \gset
reset role;
select precio_kg, total, tipo_cambio, tipo_cambio_factura from llegadas_mp where id = :llegada;
set role authenticated;
select pagado, saldo, saldo_usd from llegadas_por_pagar(true) where llegada_id = :llegada;
-- la otra mitad a 19.00 → TC promedio 18.75, total 37,500
select guardar_egreso(jsonb_build_object('fecha', '2026-12-10', 'cuenta_id', :cuenta, 'monto', 19000),
  jsonb_build_array(jsonb_build_object('llegada_id', :llegada, 'monto', 19000, 'tipo_cambio', 19))) as e3 \gset
reset role;
select precio_kg, total, tipo_cambio from llegadas_mp where id = :llegada;
set role authenticated;
select pagado, saldo, saldo_usd from llegadas_por_pagar(true) where llegada_id = :llegada;
reset role;
select precio_kg as precio_kardex_mp from movimientos_mp where origen = 'llegada' and origen_id = :llegada;
-- 3) Se borra el pago de la compra: regresa el TC de la factura y el costo
delete from egresos where id = :e1;
select tipo_cambio, tipo_cambio_factura from compras where id = :c1;
select costo_unitario from entrada_alm_renglones where entrada_id = :entrada;
