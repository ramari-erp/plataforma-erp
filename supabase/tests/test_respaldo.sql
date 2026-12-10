-- Prueba 0046: respaldo mensual (solo administrador o director) y aviso de respaldo pendiente.
\set ON_ERROR_STOP 1
insert into auth.users values ('00000000-0000-0000-0000-0000000000d1', 'compras@x'), ('00000000-0000-0000-0000-0000000000d4', 'admin@x');
insert into perfiles values ('00000000-0000-0000-0000-0000000000d1', 'Compras', 'capturista', true), ('00000000-0000-0000-0000-0000000000d4', 'Admin', 'administrador', true);
insert into perfil_modulos (perfil_id, modulo, nivel) values ('00000000-0000-0000-0000-0000000000d1', 'compras', 'capturar');
grant usage on schema public to authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
set role authenticated; set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000d4';
select count(*) as hojas, sum(json_array_length(v)) > 0 as con_datos from json_each(respaldo_mes('2026-11-01', '2026-11-30')) j(k, v);
select k, json_array_length(v) from json_each(respaldo_mes('2026-11-01', '2026-11-30')) j(k, v) where k in ('Aves diario', 'Proveedores', 'Cuentas');
select respaldo_pendiente() is not null as falta_mes_pasado;
select registrar_respaldo((date_trunc('month', current_date) - interval '1 month')::date);
select respaldo_pendiente() is null as ya_no_falta;
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000d1';
select respaldo_pendiente() is null as capturista_sin_aviso;
\set ON_ERROR_STOP 0
-- ERROR esperado 1: un capturista no descarga respaldos
select respaldo_mes('2026-11-01', '2026-11-30');
\set ON_ERROR_STOP 1
