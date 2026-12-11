-- Prueba 0050–0052: cerdos quitados, áreas oficina/taller y nómina semanal.
\set ON_ERROR_STOP 1
select count(*) as tablas_cerdos from information_schema.tables where table_name = 'cerdos_semana';
select count(*) as funciones_cerdos from pg_proc where proname in ('costo_sitio1', 'guardar_cerdos_semana');
insert into auth.users values ('00000000-0000-0000-0000-0000000000a1', 'rh@x'), ('00000000-0000-0000-0000-0000000000a2', 'otro@x'), ('00000000-0000-0000-0000-0000000000a4', 'admin@x');
insert into perfiles values ('00000000-0000-0000-0000-0000000000a1', 'RH', 'capturista', true), ('00000000-0000-0000-0000-0000000000a2', 'Otro', 'capturista', true),
  ('00000000-0000-0000-0000-0000000000a4', 'Admin', 'administrador', true);
insert into perfil_modulos (perfil_id, modulo, nivel) values ('00000000-0000-0000-0000-0000000000a1', 'nomina', 'capturar');
grant usage on schema public to authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
select id as palenque from granjas where nombre = 'Palenque' \gset
select id as ramari from granjas where nombre = 'Ramari' \gset
set role authenticated; set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000a1';
select guardar_config_nomina('{"fiscal_pct_global": 80, "tarifa_domingo": 90}');
select guardar_grupo_nomina(jsonb_build_object('nombre', 'Palenque', 'destino', 'granja', 'granja_id', :palenque, 'area', 'cerdos')) as g_pal \gset
select guardar_grupo_nomina(jsonb_build_object('nombre', 'Oficina', 'destino', 'granja', 'granja_id', :ramari, 'area', 'oficina')) as g_ofi \gset
select guardar_grupo_nomina('{"nombre": "Vacunadoras", "destino": "actividad", "area": "aves"}') as g_vac \gset
select guardar_grupo_nomina('{"nombre": "Mezcal", "destino": "actividad", "area": "agricultura", "etiqueta": "Mezcal"}') as g_mez \gset
select guardar_empleado(jsonb_build_object('numero', 26, 'nombre', 'juan luis franco', 'puesto', 'enc. gestación', 'grupo_id', :g_pal, 'salario_semanal', 3300, 'fecha_alta', '2026-01-01',
  'fiscal_modo', 'monto', 'fiscal_monto', 2871, 'infonavit_semanal', 0)) as e_a \gset
select guardar_empleado(jsonb_build_object('numero', 28, 'nombre', 'Miguel García', 'grupo_id', :g_pal, 'salario_semanal', 4100, 'fecha_alta', '2026-01-01')) as e_b \gset
select guardar_empleado(jsonb_build_object('numero', 16, 'nombre', 'Cecilia García', 'grupo_id', :g_ofi, 'salario_semanal', 4100, 'fecha_alta', '2026-01-01', 'fiscal_modo', 'pct', 'fiscal_pct', 50, 'infonavit_semanal', 230)) as e_c \gset
select guardar_empleado(jsonb_build_object('numero', 624, 'nombre', 'Brisa Hernández', 'grupo_id', :g_vac, 'salario_semanal', 3000, 'fiscal_modo', 'nada', 'fecha_alta', '2026-01-01')) as e_d \gset
select guardar_empleado(jsonb_build_object('nombre', 'Eduardo Orozco', 'grupo_id', :g_mez, 'salario_semanal', 3000, 'fiscal_modo', 'nada', 'fecha_alta', '2026-11-01')) as e_e \gset
select numero, nombre, puesto, grupo, destino_costo, granja_costo, area_costo, etiqueta_costo, salario_diario from v_empleados order by numero;
select guardar_prestamo_nomina(jsonb_build_object('empleado_id', :e_a, 'fecha', '2026-11-20', 'monto', 1000, 'abono_semanal', 400)) > 0 as prestamo;
select crear_nomina('2026-11-30') as nom \gset
select semana, anio, fecha_fin, estado, fiscal_pct_global, empleados from v_nominas;
select numero, abono_prestamo, infonavit, percepciones, tarjeta, efectivo from nomina_renglones order by numero;
-- semana: Juan falta 1 día y trabajó 1 domingo; Miguel 2 días extra y 3 cargadas
select guardar_nomina(:nom, 80, jsonb_build_array(
  jsonb_build_object('empleado_id', :e_a, 'faltas', 1, 'domingos', 1, 'abono_prestamo', 400),
  jsonb_build_object('empleado_id', :e_b, 'dias_extra', 2, 'cargadas', 3, 'concepto', '2 días extra y 3 cargadas'))) as guardados;
select numero, percepciones, deducciones, neto, tarjeta, efectivo, costo from nomina_renglones order by numero;
\set ON_ERROR_STOP 0
-- ERROR esperado 1: la tarjeta de Juan (2,871) es mayor que su neto
select aplicar_nomina(:nom);
-- ERROR esperado 2: abono mayor que la deuda
select guardar_nomina(:nom, null, jsonb_build_array(jsonb_build_object('empleado_id', :e_a, 'faltas', 1, 'domingos', 1, 'abono_prestamo', 1500)));
\set ON_ERROR_STOP 1
select guardar_nomina(:nom, null, jsonb_build_array(jsonb_build_object('empleado_id', :e_a, 'faltas', 1, 'domingos', 1, 'abono_prestamo', 400, 'tarjeta_manual', 2000)));
select aplicar_nomina(:nom);
select estado, empleados, percepciones, tarjeta, efectivo, abonos, costo from v_nominas;
select nombre, monto, pagado, saldo from v_prestamos_nomina;
\set ON_ERROR_STOP 0
-- ERROR esperado 3: ya aplicada
select guardar_nomina(:nom, 50, '[]');
-- ERROR esperado 4: solo el administrador reabre
select reabrir_nomina(:nom);
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000a2';
-- ERROR esperado 5: sin permiso de nómina
select crear_nomina('2026-12-07');
\set ON_ERROR_STOP 1
select count(*) as ve_empleados from empleados;
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000a4';
select actividad, granja, tipo, rubro, importe from costos_detalle('2026-11-30', '2026-12-31') where rubro like 'nómina%' order by 1, 2, 3, 4;
select count(*) as hoja_nomina from json_array_elements(respaldo_mes('2026-12-01', '2026-12-31')->'Nómina');
select reabrir_nomina(:nom);
select estado from nominas;
-- 0053: razón social, préstamo nuevo en la semana y gracia
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000a1';
select guardar_grupo_nomina(jsonb_build_object('nombre', 'Palenque', 'destino', 'granja', 'granja_id', :palenque, 'area', 'cerdos', 'empresa_factura_id', 1), :g_pal);
select guardar_empleado(jsonb_build_object('numero', 28, 'nombre', 'Miguel García', 'grupo_id', :g_pal, 'salario_semanal', 4100, 'dado_alta', true), :e_b);
select numero, razon_social, dado_alta from v_empleados where numero in (26, 28) order by numero;
select crear_nomina('2026-12-07') as nom2 \gset
select numero, razon_social, dado_alta, abono_prestamo from nomina_renglones where nomina_id = :nom2 and numero in (26, 28) order by numero;
\set ON_ERROR_STOP 0
-- ERROR esperado 6: préstamo nuevo sin semanas
select guardar_nomina(:nom2, null, jsonb_build_array(jsonb_build_object('empleado_id', :e_b, 'prestamo_nuevo', 1000)));
\set ON_ERROR_STOP 1
-- Miguel pide 1,000 a pagar en 4 semanas con 1 de gracia; Juan no abona esta semana (gracia)
select guardar_nomina(:nom2, null, jsonb_build_array(
  jsonb_build_object('empleado_id', :e_b, 'prestamo_nuevo', 1000, 'prestamo_semanas', 4, 'prestamo_gracia', 1),
  jsonb_build_object('empleado_id', :e_a, 'abono_prestamo', 400, 'gracia', true, 'tarjeta_manual', 2000)));
select numero, abono_prestamo, prestamo_nuevo, neto, efectivo, costo from nomina_renglones where nomina_id = :nom2 and numero in (26, 28) order by numero;
select aplicar_nomina(:nom2);
select nombre, monto, abono_semanal, semanas, inicio_descuento, saldo from v_prestamos_nomina where nomina_id = :nom2;
select crear_nomina('2026-12-14') as nom3 \gset
select numero, abono_prestamo from nomina_renglones where nomina_id = :nom3 and numero in (26, 28) order by numero;
select crear_nomina('2026-12-21') as nom4 \gset
select numero, abono_prestamo from nomina_renglones where nomina_id = :nom4 and numero in (26, 28) order by numero;
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000a4';
select reabrir_nomina(:nom2);
select count(*) as prestamos_de_la_semana from prestamos_nomina where nomina_id = :nom2;
-- 0055: una nómina histórica (del Excel) cuenta en costos pero sus abonos no bajan préstamos
reset role;
select saldo as saldo_antes from v_prestamos_nomina where nombre = 'JUAN LUIS FRANCO' \gset
insert into nominas (fecha_inicio, fecha_fin, semana, anio, estado, historica) values ('2026-11-23', '2026-11-29', 48, 2026, 'aplicada', true);
insert into nomina_renglones (nomina_id, empleado_id, nombre, destino, granja_id, area, salario_semanal, fiscal_modo, tarifa_domingo, tarifa_cargada, tarifa_encerrada, abono_prestamo, costo)
values ((select id from nominas where semana = 48), :e_a, 'JUAN LUIS FRANCO', 'granja', :palenque, 'cerdos', 3300, 'nada', 0, 0, 0, 400, 3300);
select :saldo_antes = (select saldo from v_prestamos_nomina where nombre = 'JUAN LUIS FRANCO') as saldo_igual, historica from v_nominas where semana = 48;
