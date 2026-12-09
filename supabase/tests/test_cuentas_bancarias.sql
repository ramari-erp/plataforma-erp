-- Prueba 0040: alta y edición de cuentas de banco (banco, número, razón social, moneda).
\set ON_ERROR_STOP 1
insert into auth.users values ('00000000-0000-0000-0000-000000000071', 'compras@x'), ('00000000-0000-0000-0000-000000000072', 'planta@x'),
  ('00000000-0000-0000-0000-000000000074', 'admin@x');
insert into perfiles values ('00000000-0000-0000-0000-000000000071', 'Compras', 'capturista', true), ('00000000-0000-0000-0000-000000000072', 'Planta', 'capturista', true),
  ('00000000-0000-0000-0000-000000000074', 'Admin', 'administrador', true);
insert into perfil_modulos (perfil_id, modulo, nivel) values ('00000000-0000-0000-0000-000000000071', 'compras', 'capturar'),
  ('00000000-0000-0000-0000-000000000072', 'planta', 'capturar');
grant usage on schema public to authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
select id as prv from empresas_factura where nombre = 'Pecuaria Real Victoria' \gset
select id as maront from empresas_factura where nombre = 'Agropecuaria Maront' \gset

set role authenticated; set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000071';
-- 1) Alta: el nombre se arma solo
select guardar_cuenta_bancaria(jsonb_build_object('banco', 'bbva', 'numero', '0123 4567 8901', 'empresa_factura_id', :prv, 'moneda', 'MXN')) as bbva \gset
select guardar_cuenta_bancaria(jsonb_build_object('banco', 'Banorte', 'numero', '987654', 'empresa_factura_id', :maront, 'moneda', 'USD', 'nombre', 'banorte dólares')) as banorte \gset
select nombre, tipo, banco, numero, moneda from cuentas_bancarias where id in (:bbva, :banorte) order by id;
\set ON_ERROR_STOP 0
-- ERROR esperado 1: cuenta de banco sin razón social
select guardar_cuenta_bancaria('{"banco": "Santander", "moneda": "MXN"}');
-- ERROR esperado 2: nombre repetido
select guardar_cuenta_bancaria(jsonb_build_object('banco', 'bbva', 'numero', '0123 4567 8901', 'empresa_factura_id', :prv));
\set ON_ERROR_STOP 1
-- 2) Corregir número y razón social; sin movimientos sí cambia la moneda
select guardar_cuenta_bancaria(jsonb_build_object('nombre', 'BBVA PRV 8901', 'banco', 'BBVA', 'numero', '012345678901234567', 'empresa_factura_id', :maront, 'moneda', 'USD'), :bbva);
select nombre, numero, empresa_factura_id = :maront as maront, moneda from cuentas_bancarias where id = :bbva;
-- con un pago ya no
select guardar_egreso(jsonb_build_object('fecha', '2026-12-09', 'cuenta_id', :bbva, 'monto', 100, 'forma', 'transferencia',
  'categoria_egreso_id', (select id from categorias_egreso where nombre = 'Luz'), 'beneficiario', 'CFE'), '[]'::jsonb);
\set ON_ERROR_STOP 0
-- ERROR esperado 3: cambiar moneda con movimientos
select guardar_cuenta_bancaria(jsonb_build_object('nombre', 'BBVA PRV 8901', 'banco', 'BBVA', 'empresa_factura_id', :maront, 'moneda', 'MXN'), :bbva);
-- ERROR esperado 4: desactivar solo el administrador
select guardar_cuenta_bancaria(jsonb_build_object('nombre', 'BANORTE DÓLARES', 'banco', 'Banorte', 'empresa_factura_id', :maront, 'moneda', 'USD', 'activa', false), :banorte);
-- ERROR esperado 5: sin permiso de compras ni ventas
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000072';
select guardar_cuenta_bancaria(jsonb_build_object('banco', 'HSBC', 'empresa_factura_id', :prv));
\set ON_ERROR_STOP 1
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000074';
select guardar_cuenta_bancaria(jsonb_build_object('nombre', 'BANORTE DÓLARES', 'banco', 'Banorte', 'empresa_factura_id', :maront, 'moneda', 'USD', 'activa', false), :banorte);
select nombre, activa from cuentas_bancarias where id = :banorte;
-- la caja no necesita banco ni razón social
select guardar_cuenta_bancaria('{"tipo": "caja", "nombre": "Caja chica planta"}') is not null as caja_ok;
-- 0041: CLABE (ERROR esperado 6: no tiene 18 dígitos)
\set ON_ERROR_STOP 0
select guardar_cuenta_bancaria(jsonb_build_object('banco', 'HSBC', 'empresa_factura_id', :prv, 'clabe', '12345'));
\set ON_ERROR_STOP 1
select guardar_cuenta_bancaria(jsonb_build_object('banco', 'HSBC', 'empresa_factura_id', :prv, 'clabe', '021 180 0123 4567 8901')) is not null as hsbc_ok;
select count(*) as cuentas_de_datos, count(*) filter (where moneda = 'USD') as usd, count(distinct empresa_factura_id) as razones
from cuentas_bancarias where clabe like '072%' or clabe like '012%';
