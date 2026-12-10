-- Prueba 0043: proveedores sin duplicados.
\set ON_ERROR_STOP 1
insert into auth.users values ('00000000-0000-0000-0000-000000000091', 'planta@x'), ('00000000-0000-0000-0000-000000000094', 'admin@x');
insert into perfiles values ('00000000-0000-0000-0000-000000000091', 'Planta', 'capturista', true), ('00000000-0000-0000-0000-000000000094', 'Admin', 'administrador', true);
insert into perfil_modulos (perfil_id, modulo, nivel) values ('00000000-0000-0000-0000-000000000091', 'planta', 'capturar');
grant usage on schema public to authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
select clave_proveedor('Laboratorios Ecozoo, S.A. de C.V.') = clave_proveedor('LABORATORIOS ECOZOO') as ecozoo,
       clave_proveedor('DALTON AUTOMOTRIZ S DE RL DE C'), clave_proveedor('PREMEZCLAS Y VITAMINAS TEPA SA DE CV "PREVITEP"'),
       clave_proveedor('PROAN ALIMENTOS DE RL DE CV'), clave_proveedor('Agrícola SPR de RL'), distancia_texto('MILTIMERCADO', 'MULTIMERCADO');
-- el reporte ya no trae repetidos
select count(*) as proveedores, count(distinct clave_proveedor(nombre)) as claves from proveedores;
select nombre from proveedores where nombre like 'PROTEINA LACTEA%' or nombre like 'LABORATORIO AVIMEX%';
-- simular lo que ya estaba en la base: repetidos capturados antes de 0043 (sin el candado)
alter table proveedores disable trigger proveedor_repetido;
insert into proveedores (nombre) values ('LABORATORIOS ECOZOO'), ('MILTIMERCADO FORRAJERO'), ('ECOZOO');
alter table proveedores enable trigger proveedor_repetido;
select id as eco from proveedores where nombre = 'LABORATORIOS ECOZOO SA DE CV' \gset
select id as eco2 from proveedores where nombre = 'LABORATORIOS ECOZOO' \gset
select id as multi from proveedores where nombre = 'MULTIMERCADO FORRAJERO SA DE CV' \gset
select id as milti from proveedores where nombre = 'MILTIMERCADO FORRAJERO' \gset
insert into llegadas_mp (fecha, materia_prima_id, proveedor_id, kg_neto, precio_kg)
select '2026-12-01', id, :milti, 1000, 5 from materias_primas where nombre = 'PASTA DE SOYA';
insert into compras (fecha, proveedor_id, destino, total) values ('2026-12-01', :eco2, 'general', 100);

set role authenticated; set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000091';
\set ON_ERROR_STOP 0
-- ERROR esperado 1: alta de un repetido (con "SA DE CV" y acentos distintos)
insert into proveedores (nombre) values ('Multimercado Forrajero, S.A. de C.V.');
-- ERROR esperado 2: juntar solo el administrador
select fusionar_proveedores(:multi, array[:milti]::bigint[]);
\set ON_ERROR_STOP 1
-- proveedor_de encuentra el existente aunque cambie la terminación
select proveedor_de('{"proveedor_nombre": "Landus Agrícola S.A. de C.V."}') = (select id from proveedores where nombre = 'LANDUS AGRICOLA') as landus_existente;

set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000094';
select a_nombre, b_nombre, motivo from proveedores_parecidos() where a_nombre ~ 'ECOZOO|MERCADO|INAMOSA|AVIMEX' or b_nombre ~ 'ECOZOO|MERCADO|INAMOSA';
select fusionar_proveedores_iguales() as juntados;
select fusionar_proveedores(:multi, array[:milti]::bigint[]) as juntados_a_mano;
select (select count(*) from llegadas_mp where proveedor_id = :multi) as llegadas_al_bueno, (select count(*) from compras where proveedor_id = :eco) as compras_al_bueno,
       (select count(*) from proveedores where nombre in ('MILTIMERCADO FORRAJERO', 'LABORATORIOS ECOZOO')) as quedan_repetidos;
select marcar_proveedores_distintos((select id from proveedores where nombre = 'INAMOSA'), (select id from proveedores where nombre = 'INOMOSA'));
select count(*) as inamosa_sugerido from proveedores_parecidos() where a_nombre in ('INAMOSA', 'INOMOSA');
-- renombrar al de otro: no
\set ON_ERROR_STOP 0
-- ERROR esperado 3
select guardar_proveedor((select id from proveedores where nombre = 'ECOZOO'), '{"nombre": "Laboratorios Ecozoo"}');
\set ON_ERROR_STOP 1
