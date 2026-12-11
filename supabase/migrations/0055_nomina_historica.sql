-- 0055: Nóminas históricas (cargadas del Excel de RH): cuentan en costos y en el historial, pero sus abonos NO bajan los préstamos
-- (los préstamos se dan de alta con lo que se debe hoy). Se cargan con el archivo de historia que genera scripts/generar_nomina_historia.py.
alter table nominas add column if not exists historica boolean not null default false;

drop view if exists v_nominas;
create or replace view v_nominas with (security_invoker = true) as
select n.*, count(r.id) as empleados, coalesce(sum(r.percepciones), 0) as percepciones, coalesce(sum(r.deducciones), 0) as deducciones,
       coalesce(sum(r.neto), 0) as neto, coalesce(sum(r.tarjeta), 0) as tarjeta, coalesce(sum(r.efectivo), 0) as efectivo,
       coalesce(sum(r.abono_prestamo), 0) as abonos, coalesce(sum(r.prestamo_nuevo), 0) as prestamos_nuevos, coalesce(sum(r.costo), 0) as costo
from nominas n left join nomina_renglones r on r.nomina_id = n.id group by n.id;

drop view if exists v_empleados;
drop view if exists v_prestamos_nomina;
create or replace view v_prestamos_nomina with (security_invoker = true) as
with abonado as (
  select r.empleado_id, sum(r.abono_prestamo) as total from nomina_renglones r join nominas n on n.id = r.nomina_id
  where n.estado = 'aplicada' and not n.historica group by 1
), acum as (
  select p.*, sum(p.monto) over (partition by p.empleado_id order by p.fecha, p.id) as hasta
  from prestamos_nomina p where not p.cancelado
)
select a.id, a.empleado_id, e.numero, e.nombre, g.nombre as grupo, a.fecha, a.monto, a.abono_semanal, a.notas, a.semanas, a.inicio_descuento, a.nomina_id,
       least(a.monto, greatest(0, coalesce(ab.total, 0) - (a.hasta - a.monto))) as pagado,
       a.monto - least(a.monto, greatest(0, coalesce(ab.total, 0) - (a.hasta - a.monto))) as saldo
from acum a join empleados e on e.id = a.empleado_id join grupos_nomina g on g.id = e.grupo_id
left join abonado ab on ab.empleado_id = a.empleado_id;

create or replace view v_empleados with (security_invoker = true) as
select e.id, e.numero, e.nombre, e.puesto, e.grupo_id, g.nombre as grupo, g.orden as grupo_orden,
       e.destino, e.granja_id, ge.nombre as granja, e.area::text as area, e.etiqueta,
       coalesce(e.destino, g.destino) as destino_costo,
       case when e.destino is null then gg.nombre else ge.nombre end as granja_costo,
       coalesce(case when e.destino is not null then e.area end, g.area)::text as area_costo,
       coalesce(e.etiqueta, g.etiqueta) as etiqueta_costo,
       e.salario_semanal, round(e.salario_semanal / 7, 2) as salario_diario, e.fiscal_modo, e.fiscal_pct, e.fiscal_monto, e.infonavit_semanal,
       e.fecha_alta, e.fecha_baja, e.activo, e.notas, e.empresa_factura_id, e.dado_alta,
       coalesce(e.empresa_factura_id, g.empresa_factura_id) as empresa_costo, rs.nombre as razon_social,
       coalesce((select sum(p.saldo) from v_prestamos_nomina p where p.empleado_id = e.id), 0) as saldo_prestamos
from empleados e join grupos_nomina g on g.id = e.grupo_id
left join granjas ge on ge.id = e.granja_id left join granjas gg on gg.id = g.granja_id
left join empresas_factura rs on rs.id = coalesce(e.empresa_factura_id, g.empresa_factura_id);
