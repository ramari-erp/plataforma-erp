-- Prueba 0019: berries, ventas generales y cobranza (correr sobre una base recién cargada)
\set ON_ERROR_STOP 1
insert into auth.users values ('00000000-0000-0000-0000-000000000005', 'ventas@ramarierp.com');
insert into perfiles values ('00000000-0000-0000-0000-000000000005', 'Capturista ventas', 'capturista', true);
insert into perfil_modulos (perfil_id, modulo) select '00000000-0000-0000-0000-000000000005', m from unnest(array['ventas_huevo', 'ventas_cerdo', 'ventas_ganado', 'ventas_borrego', 'ventas_berries', 'ventas_general', 'cobranza']) m;
grant usage on schema public to authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
set role authenticated; set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000005';
insert into clientes (nombre) values ('SUREXPORT'), ('BERRY LOVERS'), ('RASTRO SAN JUAN');

-- Berries por kg en dólares: 120 cajas 12×18 oz Jumbo, 734.4 kg, merma 4.4 kg, 7 USD/kg → 730 × 7 = 5,110
select guardar_venta('{"especie": "berries", "fecha": "2026-11-02", "cliente_id": 1, "tipo_pago": "factura", "empresa_factura_id": 1,
  "forma_pago": "credito", "moneda": "USD", "tipo_cambio": 18.5, "folio": "B-101", "folio_externo": "SX-88"}',
  '[{"presentacion": "12 x 18 oz", "calidad": "Jumbo", "cantidad": 120, "kg": 734.4, "merma_kg": 4.4, "precio_kg": 7}]') as b1;
-- Berries por caja: 200 cajas 6 oz a 26.52 USD = 5,304
select guardar_venta('{"especie": "berries", "fecha": "2026-11-09", "cliente_id": 2, "tipo_pago": "factura", "empresa_factura_id": 1,
  "forma_pago": "credito", "moneda": "USD", "folio": "B-102"}',
  '[{"presentacion": "6 oz", "calidad": "Código 1", "cantidad": 200, "kg": 408, "precio_kg": 26.52, "precio_por": "unidad"}]') as b2;
-- Segunda venta a Surexport: 3,000 USD
select guardar_venta('{"especie": "berries", "fecha": "2026-11-16", "cliente_id": 1, "tipo_pago": "factura", "empresa_factura_id": 1,
  "forma_pago": "credito", "moneda": "USD", "folio": "B-103"}',
  '[{"presentacion": "Granel", "calidad": "Proceso", "cantidad": 0, "kg": 1000, "precio_kg": 3}]') as b3;
-- General: gallina a rastro por pieza, sin kg (1,500 × $35 = 52,500), a crédito en pesos
select guardar_venta(jsonb_build_object('especie', 'general', 'fecha', '2026-11-10', 'cliente_id', 3, 'tipo_pago', 'efectivo', 'forma_pago', 'credito'),
  jsonb_build_array(jsonb_build_object('producto_id', (select id from productos_venta where nombre like 'GALLINA%'),
    'granja_id', (select id from granjas where nombre = 'Durazno'), 'cantidad', 1500, 'precio_kg', 35, 'precio_por', 'unidad'))) as g1;
-- Producto nuevo creado por capturista de ventas
insert into productos_venta (nombre, unidad, area) values ('COSTALES VACÍOS', 'pieza', 'planta');

select especie, folio, cliente, moneda, kg_netos, subtotal, total, saldo, presentaciones, productos from v_ventas order by id;
select presentacion, producto, precio_por, cantidad, kg_netos, importe from v_venta_renglones order by id;

-- Pago de Surexport 6,000 USD: 5,110 a B-101 y 890 a B-103 (FIFO); queda todo aplicado
select registrar_pago('{"cliente_id": 1, "fecha": "2026-11-20", "monto": 6000, "moneda": "USD", "banco": "BBVA", "referencia": "TRF 5521"}',
  '[{"venta_id": 1, "monto": 5110}, {"venta_id": 3, "monto": 890}]') as p1;
-- Pago parcial del rastro 20,000 MXN, aplicado 15,000; 5,000 queda a favor
select registrar_pago('{"cliente_id": 3, "fecha": "2026-11-21", "monto": 20000, "forma": "efectivo"}', '[{"venta_id": 4, "monto": 15000}]') as p2;
select folio, cliente, total, pagado, saldo from v_ventas order by id;
select cliente, monto, moneda, aplicado, sin_aplicar, ventas from v_pagos order by id;
select cliente, moneda, vendido, pagado, ventas_con_saldo, saldo_ventas, a_favor, saldo from v_saldos_clientes order by cliente;
-- Corregir el pago del rastro: aplicar los 20,000
select registrar_pago('{"cliente_id": 3, "fecha": "2026-11-21", "monto": 20000, "forma": "efectivo"}', '[{"venta_id": 4, "monto": 20000}]', 2);
select cliente, saldo_ventas, a_favor, saldo from v_saldos_clientes where cliente like 'RASTRO%';

\set ON_ERROR_STOP 0
select registrar_pago('{"cliente_id": 1, "fecha": "2026-11-22", "monto": 100}', '[{"venta_id": 3, "monto": 100}]');           -- moneda distinta
select registrar_pago('{"cliente_id": 1, "fecha": "2026-11-22", "monto": 5000, "moneda": "USD"}', '[{"venta_id": 3, "monto": 5000}]'); -- más que el saldo
select registrar_pago('{"cliente_id": 1, "fecha": "2026-11-22", "monto": 100, "moneda": "USD"}', '[{"venta_id": 2, "monto": 100}]'); -- otro cliente
select registrar_pago('{"cliente_id": 1, "fecha": "2026-11-22", "monto": 100, "moneda": "USD"}', '[{"venta_id": 3, "monto": 200}]'); -- aplica más que el pago
select guardar_venta('{"especie": "berries", "fecha": "2026-11-22", "cliente_id": 1, "tipo_pago": "efectivo"}', '[{"cantidad": 5, "precio_kg": 7}]'); -- por kg sin kg
reset role;

-- 0022: huevo con destino desglosado y aumento al destino (solo dato): 2,050 netos × $28 = 57,400; total y saldo no cambian
\set ON_ERROR_STOP 1
set role authenticated; set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000005';
select guardar_venta('{"especie": "huevo", "fecha": "2026-11-24", "cliente_id": 3, "destino": "Centro, Guadalajara, Jalisco", "destino_colonia": "Centro",
  "destino_ciudad": "Guadalajara", "destino_estado": "Jalisco", "aumento_centavos_kg": 45, "tipo_pago": "efectivo", "forma_pago": "credito", "merma_kg_caja": 2}',
  '[{"calidad": "Línea", "cantidad": 100, "kg": 2250, "precio_kg": 28}]') as huevo;
select destino, destino_colonia, destino_ciudad, destino_estado, aumento_centavos_kg, flete_total, total, neto, saldo, precio_promedio_kg from v_ventas where especie = 'huevo';
reset role;

-- 0024: huevo con una sola pesada (10,050 kg para 400 cajas de 2 granjas) y dos facturas
\set ON_ERROR_STOP 1
set role authenticated; set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000005';
select guardar_venta(jsonb_build_object('especie', 'huevo', 'fecha', '2026-11-26', 'cliente_id', 3, 'tipo_pago', 'factura', 'empresa_factura_id', 1,
  'forma_pago', 'credito', 'merma_kg_caja', 2, 'kg_bascula', 10050,
  'facturas', jsonb_build_array(jsonb_build_object('numero', 'A-101', 'monto', 150000), jsonb_build_object('numero', 'B-55', 'empresa_factura_id', 2, 'monto', 126400))),
  jsonb_build_array(
    jsonb_build_object('granja_id', (select id from granjas where nombre = 'Paraíso'), 'calidad', 'Línea', 'cantidad', 300, 'precio_kg', 29),
    jsonb_build_object('granja_id', (select id from granjas where nombre = 'Princesita'), 'calidad', 'Línea', 'cantidad', 70, 'precio_kg', 29),
    jsonb_build_object('granja_id', (select id from granjas where nombre = 'Princesita'), 'calidad', 'Sucio', 'cantidad', 30, 'precio_kg', 22))) as v;
select granja, calidad, cantidad, kg_brutos, merma_kg, kg_netos, importe from v_venta_renglones where venta_id = (select max(id) from ventas);
select kg_bascula, kg_brutos, merma_kg, kg_netos, total, factura, num_facturas, facturas, facturado from v_ventas where id = (select max(id) from ventas);
reset role;

-- 0025: cuentas de depósito
\set ON_ERROR_STOP 1
set role authenticated; set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000005';
insert into cuentas_bancarias (nombre, banco, numero, empresa_factura_id) values ('BBVA PECUARIA 1234', 'BBVA', '1234', 1);
select guardar_venta('{"especie": "huevo", "fecha": "2026-11-26", "cliente_id": 2, "tipo_pago": "efectivo", "forma_pago": "contado", "merma_kg_caja": 2, "kg_bascula": 1100, "cuenta_id": 1}',
  '[{"calidad": "Línea", "cantidad": 50, "precio_kg": 28}]') as contado;
select registrar_pago('{"cliente_id": 3, "fecha": "2026-11-26", "monto": 1000, "cuenta_id": 2}', '[]') as pago;
select origen, fecha, cliente, monto, moneda, cuenta, concepto from v_depositos order by fecha, origen;
reset role;

-- 0027: pagos por factura. Venta a crédito de 30,000 con 2 facturas (F-1 por 20,000 y F-2 por 10,000) y anticipo de 5,000
\set ON_ERROR_STOP 1
set role authenticated; set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000005';
select guardar_venta(jsonb_build_object('especie', 'cerdo', 'fecha', '2026-12-01', 'cliente_id', 2, 'tipo_pago', 'factura', 'empresa_factura_id', 1,
  'forma_pago', 'credito', 'anticipo', 5000,
  'facturas', jsonb_build_array(jsonb_build_object('numero', 'F-1', 'monto', 20000), jsonb_build_object('numero', 'F-2', 'monto', 10000))),
  '[{"calidad": "C1", "cantidad": 10, "kg": 1000, "precio_kg": 30}]') as venta_cerdo;
select numero, monto, pagado, saldo, estado from v_facturas_venta where venta_id = (select max(id) from ventas) order by id;   -- F-1 parcial 5,000
-- Pago de 12,000: 10,000 a F-2 (la liquida) y 2,000 a F-1
select registrar_pago(jsonb_build_object('cliente_id', 2, 'fecha', '2026-12-03', 'monto', 12000),
  jsonb_build_array(jsonb_build_object('factura_id', (select id from venta_facturas where numero = 'F-2'), 'monto', 10000),
                    jsonb_build_object('factura_id', (select id from venta_facturas where numero = 'F-1'), 'monto', 2000))) as pago_facturas;
select numero, monto, pagado, saldo, estado from v_facturas_venta where venta_id = (select max(id) from ventas) order by id;   -- F-1 parcial 7,000; F-2 pagada
select total, anticipo, pagado, saldo from v_ventas where id = (select max(id) from ventas);                                    -- saldo 13,000
select ventas from v_pagos where id = (select max(id) from pagos_cliente);
-- Editar la venta conservando facturas: los pagos siguen
select guardar_venta(jsonb_build_object('especie', 'cerdo', 'fecha', '2026-12-01', 'cliente_id', 2, 'tipo_pago', 'factura', 'empresa_factura_id', 1,
  'forma_pago', 'credito', 'anticipo', 5000, 'notas', 'editada',
  'facturas', jsonb_build_array(jsonb_build_object('numero', 'F-1', 'monto', 20000), jsonb_build_object('numero', 'F-2', 'monto', 10000))),
  '[{"calidad": "C1", "cantidad": 10, "kg": 1000, "precio_kg": 30}]', (select max(id) from ventas)) as editada;
select numero, pagado, estado from v_facturas_venta where venta_id = (select max(id) from ventas) order by id;
\set ON_ERROR_STOP 0
select registrar_pago(jsonb_build_object('cliente_id', 2, 'fecha', '2026-12-03', 'monto', 14000),
  jsonb_build_array(jsonb_build_object('factura_id', (select id from venta_facturas where numero = 'F-1'), 'monto', 14000)));  -- más que su saldo (13,000)
select guardar_venta(jsonb_build_object('especie', 'cerdo', 'fecha', '2026-12-01', 'cliente_id', 2, 'tipo_pago', 'factura', 'empresa_factura_id', 1,
  'forma_pago', 'credito', 'facturas', jsonb_build_array(jsonb_build_object('numero', 'F-1', 'monto', 30000))),
  '[{"calidad": "C1", "cantidad": 10, "kg": 1000, "precio_kg": 30}]', (select max(id) from ventas));                              -- quita F-2 que tiene pagos
reset role;
