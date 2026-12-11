-- 0053: Nómina, correcciones antes de la primera semana completa.
--  * Razón social por empleado (la del grupo si no tiene propia) y si está dado de alta: la tarjeta sale de las cuentas de cada razón social.
--  * Préstamo nuevo dentro de la semana: monto, en cuántas semanas se paga y semanas de gracia antes del primer abono. El monto se paga
--    con la nómina (suma al neto y al efectivo, NO al costo); al aplicar se crea el préstamo. Reabrir lo quita si aún no tiene abonos.
--  * Gracia en la semana: un empleado con préstamo puede no abonar esa semana (abono = 0).
--  * Préstamos: semanas e inicio de descuento; el abono se sugiere solo desde ese inicio.

alter table grupos_nomina add column if not exists empresa_factura_id bigint references empresas_factura(id);
alter table empleados add column if not exists empresa_factura_id bigint references empresas_factura(id);
alter table empleados add column if not exists dado_alta boolean not null default false;
alter table prestamos_nomina add column if not exists semanas int check (semanas > 0);
alter table prestamos_nomina add column if not exists inicio_descuento date;
alter table prestamos_nomina add column if not exists nomina_id bigint references nominas(id) on delete cascade;
alter table nomina_renglones add column if not exists empresa_factura_id bigint references empresas_factura(id);
alter table nomina_renglones add column if not exists razon_social text;
alter table nomina_renglones add column if not exists dado_alta boolean not null default false;
alter table nomina_renglones add column if not exists gracia boolean not null default false;
alter table nomina_renglones add column if not exists prestamo_nuevo numeric(12,2) not null default 0 check (prestamo_nuevo >= 0);
alter table nomina_renglones add column if not exists prestamo_semanas int check (prestamo_semanas > 0);
alter table nomina_renglones add column if not exists prestamo_gracia int not null default 0 check (prestamo_gracia >= 0);


create or replace function nomina_calcular(r nomina_renglones, p_global numeric) returns nomina_renglones
language plpgsql immutable as $$
declare d numeric := r.salario_semanal / 7; faltas numeric;
begin
  if r.gracia then r.abono_prestamo := 0; end if;
  r.percepciones := round(r.salario_semanal + round(r.dias_extra * d) + r.domingos * r.tarifa_domingo + r.cargadas * r.tarifa_cargada
                          + r.encerradas * r.tarifa_encerrada + r.otros_extras, 2);
  faltas := round(r.faltas * d);
  r.deducciones := round(faltas + r.abono_prestamo + r.infonavit + r.otros_descuentos, 2);
  r.neto := r.percepciones - r.deducciones + coalesce(r.prestamo_nuevo, 0);   -- el préstamo nuevo se entrega con la nómina
  r.tarjeta := coalesce(r.tarjeta_manual, case r.fiscal_modo
                 when 'monto' then coalesce(r.fiscal_monto, 0)
                 when 'pct' then round(r.percepciones * coalesce(r.fiscal_pct, 0) / 100)
                 when 'global' then round(r.percepciones * coalesce(p_global, 0) / 100)
                 else 0 end);
  r.efectivo := round(r.neto - r.tarjeta);
  r.costo := r.percepciones - faltas;
  return r;
end $$;

create or replace function guardar_grupo_nomina(p jsonb, p_id bigint default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint; v_destino text := coalesce(nullif(p->>'destino', ''), 'granja');
begin
  if not nomina_capturar() then raise exception 'No tienes permiso para la nómina'; end if;
  if nullif(trim(p->>'nombre'), '') is null then raise exception 'Falta el nombre del grupo'; end if;
  if v_destino = 'granja' and nullif(p->>'granja_id', '') is null then raise exception 'Elige la granja del grupo'; end if;
  if v_destino = 'actividad' and nullif(p->>'area', '') is null then raise exception 'Elige la actividad del grupo'; end if;
  if p_id is null then
    insert into grupos_nomina (nombre, destino, granja_id, area, etiqueta, tarifa_domingo, tarifa_cargada, tarifa_encerrada, orden, empresa_factura_id)
    values (upper(trim(p->>'nombre')), v_destino, case when v_destino = 'granja' then nullif(p->>'granja_id', '')::bigint end,
            case when v_destino in ('granja', 'actividad') then nullif(p->>'area', '')::area_productiva end, nullif(lower(trim(p->>'etiqueta')), ''),
            nullif(p->>'tarifa_domingo', '')::numeric, nullif(p->>'tarifa_cargada', '')::numeric, nullif(p->>'tarifa_encerrada', '')::numeric,
            coalesce(nullif(p->>'orden', '')::int, (select coalesce(max(orden), 0) + 1 from grupos_nomina)), nullif(p->>'empresa_factura_id', '')::bigint)
    returning id into v_id;
  else
    update grupos_nomina set nombre = upper(trim(p->>'nombre')), destino = v_destino,
           granja_id = case when v_destino = 'granja' then nullif(p->>'granja_id', '')::bigint end,
           area = case when v_destino in ('granja', 'actividad') then nullif(p->>'area', '')::area_productiva end,
           etiqueta = nullif(lower(trim(p->>'etiqueta')), ''),
           tarifa_domingo = nullif(p->>'tarifa_domingo', '')::numeric, tarifa_cargada = nullif(p->>'tarifa_cargada', '')::numeric,
           tarifa_encerrada = nullif(p->>'tarifa_encerrada', '')::numeric, orden = coalesce(nullif(p->>'orden', '')::int, orden),
           activo = coalesce((p->>'activo')::boolean, activo), empresa_factura_id = nullif(p->>'empresa_factura_id', '')::bigint
     where id = p_id returning id into v_id;
  end if;
  return v_id;
end $$;

create or replace function guardar_empleado(p jsonb, p_id bigint default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint; v_modo text := coalesce(nullif(p->>'fiscal_modo', ''), 'global'); v_destino text := nullif(p->>'destino', '');
begin
  if not nomina_capturar() then raise exception 'No tienes permiso para la nómina'; end if;
  if nullif(trim(p->>'nombre'), '') is null then raise exception 'Falta el nombre'; end if;
  if nullif(p->>'grupo_id', '') is null then raise exception 'Elige el grupo de nómina'; end if;
  if nullif(p->>'salario_semanal', '') is null then raise exception 'Falta el sueldo semanal'; end if;
  if v_modo = 'pct' and nullif(p->>'fiscal_pct', '') is null then raise exception 'Escribe el %% fiscal del empleado'; end if;
  if v_modo = 'monto' and nullif(p->>'fiscal_monto', '') is null then raise exception 'Escribe cuánto va a tarjeta'; end if;
  if v_destino = 'granja' and nullif(p->>'granja_id', '') is null then raise exception 'Elige la granja a la que se carga'; end if;
  if v_destino = 'actividad' and nullif(p->>'area', '') is null then raise exception 'Elige la actividad a la que se carga'; end if;
  if exists (select 1 from empleados where numero = nullif(p->>'numero', '')::int and id is distinct from p_id) then
    raise exception 'Ya hay un empleado con el número %', p->>'numero';
  end if;
  if p_id is null then
    insert into empleados (numero, nombre, puesto, grupo_id, destino, granja_id, area, etiqueta, salario_semanal, fiscal_modo, fiscal_pct, fiscal_monto,
                           infonavit_semanal, fecha_alta, notas, empresa_factura_id, dado_alta)
    values (coalesce(nullif(p->>'numero', '')::int, (select coalesce(max(numero), 0) + 1 from empleados)), upper(trim(p->>'nombre')),
            nullif(upper(trim(p->>'puesto')), ''), (p->>'grupo_id')::bigint, v_destino,
            case when v_destino = 'granja' then nullif(p->>'granja_id', '')::bigint end,
            case when v_destino in ('granja', 'actividad') then nullif(p->>'area', '')::area_productiva end, nullif(lower(trim(p->>'etiqueta')), ''),
            (p->>'salario_semanal')::numeric, v_modo, nullif(p->>'fiscal_pct', '')::numeric, nullif(p->>'fiscal_monto', '')::numeric,
            coalesce(nullif(p->>'infonavit_semanal', '')::numeric, 0), coalesce(nullif(p->>'fecha_alta', '')::date, current_date), nullif(trim(p->>'notas'), ''),
            nullif(p->>'empresa_factura_id', '')::bigint, coalesce((p->>'dado_alta')::boolean, false))
    returning id into v_id;
  else
    update empleados set numero = coalesce(nullif(p->>'numero', '')::int, numero), nombre = upper(trim(p->>'nombre')),
           puesto = nullif(upper(trim(p->>'puesto')), ''), grupo_id = (p->>'grupo_id')::bigint, destino = v_destino,
           granja_id = case when v_destino = 'granja' then nullif(p->>'granja_id', '')::bigint end,
           area = case when v_destino in ('granja', 'actividad') then nullif(p->>'area', '')::area_productiva end,
           etiqueta = nullif(lower(trim(p->>'etiqueta')), ''), salario_semanal = (p->>'salario_semanal')::numeric, fiscal_modo = v_modo,
           fiscal_pct = nullif(p->>'fiscal_pct', '')::numeric, fiscal_monto = nullif(p->>'fiscal_monto', '')::numeric,
           infonavit_semanal = coalesce(nullif(p->>'infonavit_semanal', '')::numeric, 0),
           fecha_alta = coalesce(nullif(p->>'fecha_alta', '')::date, fecha_alta), notas = nullif(trim(p->>'notas'), ''),
           activo = coalesce((p->>'activo')::boolean, activo), empresa_factura_id = nullif(p->>'empresa_factura_id', '')::bigint,
           dado_alta = coalesce((p->>'dado_alta')::boolean, dado_alta),
           fecha_baja = case when coalesce((p->>'activo')::boolean, activo) then null else coalesce(fecha_baja, nullif(p->>'fecha_baja', '')::date, current_date) end,
           modificado_en = now()
     where id = p_id returning id into v_id;
    if v_id is null then raise exception 'No existe ese empleado'; end if;
  end if;
  return v_id;
end $$;

-- Vistas con los datos nuevos (se recrean: cambian sus columnas).
drop view if exists v_empleados;
drop view if exists v_prestamos_nomina;
drop view if exists v_nomina_renglones;


create or replace view v_prestamos_nomina with (security_invoker = true) as
with abonado as (
  select r.empleado_id, sum(r.abono_prestamo) as total from nomina_renglones r join nominas n on n.id = r.nomina_id
  where n.estado = 'aplicada' group by 1
), acum as (
  select p.*, sum(p.monto) over (partition by p.empleado_id order by p.fecha, p.id) as hasta
  from prestamos_nomina p where not p.cancelado
)
select a.id, a.empleado_id, e.numero, e.nombre, g.nombre as grupo, a.fecha, a.monto, a.abono_semanal, a.notas, a.semanas, a.inicio_descuento, a.nomina_id,
       least(a.monto, greatest(0, coalesce(ab.total, 0) - (a.hasta - a.monto))) as pagado,
       a.monto - least(a.monto, greatest(0, coalesce(ab.total, 0) - (a.hasta - a.monto))) as saldo
from acum a join empleados e on e.id = a.empleado_id join grupos_nomina g on g.id = e.grupo_id
left join abonado ab on ab.empleado_id = a.empleado_id;

create or replace function guardar_prestamo_nomina(p jsonb, p_id bigint default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint;
begin
  if not nomina_capturar() then raise exception 'No tienes permiso para la nómina'; end if;
  if nullif(p->>'empleado_id', '') is null then raise exception 'Elige el empleado'; end if;
  if coalesce(nullif(p->>'monto', '')::numeric, 0) <= 0 then raise exception 'Escribe el monto del préstamo'; end if;
  if coalesce(nullif(p->>'abono_semanal', '')::numeric, 0) <= 0 then raise exception 'Escribe el abono semanal'; end if;
  if p_id is null then
    insert into prestamos_nomina (empleado_id, fecha, monto, abono_semanal, notas, semanas, inicio_descuento)
    values ((p->>'empleado_id')::bigint, coalesce(nullif(p->>'fecha', '')::date, current_date), (p->>'monto')::numeric,
            (p->>'abono_semanal')::numeric, nullif(trim(p->>'notas'), ''), nullif(p->>'semanas', '')::int, nullif(p->>'inicio_descuento', '')::date)
    returning id into v_id;
  else
    update prestamos_nomina set fecha = coalesce(nullif(p->>'fecha', '')::date, fecha), monto = (p->>'monto')::numeric,
           abono_semanal = (p->>'abono_semanal')::numeric, notas = nullif(trim(p->>'notas'), ''),
           cancelado = coalesce((p->>'cancelado')::boolean, cancelado),
           semanas = nullif(p->>'semanas', '')::int, inicio_descuento = nullif(p->>'inicio_descuento', '')::date
     where id = p_id returning id into v_id;
  end if;
  return v_id;
end $$;

create or replace function crear_nomina(p_inicio date) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint; v_fin date := p_inicio + 6; c nomina_config; v_estado text;
begin
  if not nomina_capturar() then raise exception 'No tienes permiso para la nómina'; end if;
  if p_inicio is null then raise exception 'Elige la semana'; end if;
  select * into c from nomina_config where id = 1;
  select id, estado into v_id, v_estado from nominas where fecha_inicio = p_inicio;
  if v_id is null then
    if exists (select 1 from nominas where fecha_inicio between p_inicio - 6 and v_fin) then
      raise exception 'Ya hay una nómina que se cruza con esa semana';
    end if;
    insert into nominas (fecha_inicio, fecha_fin, semana, anio, fiscal_pct_global)
    values (p_inicio, v_fin, extract(week from p_inicio)::int, extract(isoyear from p_inicio)::int, c.fiscal_pct_global)
    returning id into v_id;
  elsif v_estado = 'aplicada' then
    return v_id;
  end if;
  insert into nomina_renglones (nomina_id, empleado_id, numero, nombre, puesto, grupo, grupo_orden, destino, granja_id, area, etiqueta,
                                salario_semanal, fiscal_modo, fiscal_pct, fiscal_monto, tarifa_domingo, tarifa_cargada, tarifa_encerrada,
                                infonavit, abono_prestamo, empresa_factura_id, razon_social, dado_alta)
  select v_id, e.id, e.numero, e.nombre, e.puesto, g.nombre, g.orden,
         coalesce(e.destino, g.destino),
         case when coalesce(e.destino, g.destino) = 'granja' then coalesce(case when e.destino is not null then e.granja_id end, g.granja_id) end,
         case when coalesce(e.destino, g.destino) in ('granja', 'actividad') then coalesce(case when e.destino is not null then e.area end, g.area)::text end,
         coalesce(e.etiqueta, g.etiqueta),
         e.salario_semanal, e.fiscal_modo, e.fiscal_pct, e.fiscal_monto,
         coalesce(g.tarifa_domingo, c.tarifa_domingo), coalesce(g.tarifa_cargada, c.tarifa_cargada), coalesce(g.tarifa_encerrada, c.tarifa_encerrada),
         e.infonavit_semanal,
         coalesce((select least(sum(p.abono_semanal), sum(p.saldo)) from v_prestamos_nomina p
                   where p.empleado_id = e.id and p.saldo > 0 and coalesce(p.inicio_descuento, p.fecha) <= v_fin), 0),
         coalesce(e.empresa_factura_id, g.empresa_factura_id), (select nombre from empresas_factura where id = coalesce(e.empresa_factura_id, g.empresa_factura_id)),
         e.dado_alta
  from empleados e join grupos_nomina g on g.id = e.grupo_id
  where e.activo and e.fecha_alta <= v_fin
    and not exists (select 1 from nomina_renglones r where r.nomina_id = v_id and r.empleado_id = e.id);
  update nomina_renglones r set (percepciones, deducciones, neto, tarjeta, efectivo, costo) =
    (select x.percepciones, x.deducciones, x.neto, x.tarjeta, x.efectivo, x.costo from nomina_calcular(r, (select fiscal_pct_global from nominas where id = v_id)) x)
  where r.nomina_id = v_id;
  return v_id;
end $$;

create or replace function guardar_nomina(p_id bigint, p_global numeric, p_renglones jsonb, p_notas text default null) returns int
language plpgsql security definer set search_path = public as $$
declare n int := 0; x jsonb; v_estado text;
begin
  if not nomina_capturar() then raise exception 'No tienes permiso para la nómina'; end if;
  select estado into v_estado from nominas where id = p_id;
  if v_estado is null then raise exception 'No existe esa nómina'; end if;
  if v_estado = 'aplicada' then raise exception 'La nómina ya está aplicada; pide al administrador que la reabra para corregirla'; end if;
  if p_global is not null and (p_global < 0 or p_global > 100) then raise exception 'El %% fiscal debe estar entre 0 y 100'; end if;
  update nominas set fiscal_pct_global = coalesce(p_global, fiscal_pct_global), notas = coalesce(p_notas, notas) where id = p_id;
  for x in select * from jsonb_array_elements(coalesce(p_renglones, '[]')) loop
    update nomina_renglones set
      faltas = coalesce(nullif(x->>'faltas', '')::numeric, 0), dias_extra = coalesce(nullif(x->>'dias_extra', '')::numeric, 0),
      domingos = coalesce(nullif(x->>'domingos', '')::int, 0), cargadas = coalesce(nullif(x->>'cargadas', '')::int, 0),
      encerradas = coalesce(nullif(x->>'encerradas', '')::int, 0), otros_extras = coalesce(nullif(x->>'otros_extras', '')::numeric, 0),
      concepto = nullif(trim(x->>'concepto'), ''),
      abono_prestamo = case when coalesce((x->>'gracia')::boolean, false) then 0 else coalesce(nullif(x->>'abono_prestamo', '')::numeric, 0) end,
      infonavit = coalesce(nullif(x->>'infonavit', '')::numeric, 0), otros_descuentos = coalesce(nullif(x->>'otros_descuentos', '')::numeric, 0),
      motivo_descuento = nullif(trim(x->>'motivo_descuento'), ''), tarjeta_manual = nullif(x->>'tarjeta_manual', '')::numeric,
      gracia = coalesce((x->>'gracia')::boolean, false), prestamo_nuevo = coalesce(nullif(x->>'prestamo_nuevo', '')::numeric, 0),
      prestamo_semanas = nullif(x->>'prestamo_semanas', '')::int, prestamo_gracia = coalesce(nullif(x->>'prestamo_gracia', '')::int, 0)
    where nomina_id = p_id and empleado_id = (x->>'empleado_id')::bigint;
    if found then n := n + 1; end if;
  end loop;
  if exists (select 1 from nomina_renglones where nomina_id = p_id and prestamo_nuevo > 0 and prestamo_semanas is null) then
    raise exception 'Escribe en cuántas semanas se paga el préstamo nuevo de %',
      (select string_agg(nombre, ', ') from nomina_renglones where nomina_id = p_id and prestamo_nuevo > 0 and prestamo_semanas is null);
  end if;
  if exists (select 1 from nomina_renglones r where r.nomina_id = p_id and not r.gracia and r.abono_prestamo >
             coalesce((select sum(p.saldo) from v_prestamos_nomina p where p.empleado_id = r.empleado_id), 0)) then
    raise exception 'Un abono es mayor que lo que el empleado debe: %',
      (select string_agg(nombre, ', ') from nomina_renglones r where r.nomina_id = p_id and r.abono_prestamo >
        coalesce((select sum(p.saldo) from v_prestamos_nomina p where p.empleado_id = r.empleado_id), 0));
  end if;
  update nomina_renglones r set (percepciones, deducciones, neto, tarjeta, efectivo, costo) =
    (select x.percepciones, x.deducciones, x.neto, x.tarjeta, x.efectivo, x.costo from nomina_calcular(r, (select fiscal_pct_global from nominas where id = p_id)) x)
  where r.nomina_id = p_id;
  return n;
end $$;

create or replace function aplicar_nomina(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare v_neg text;
begin
  if not nomina_capturar() then raise exception 'No tienes permiso para la nómina'; end if;
  if (select estado from nominas where id = p_id) is distinct from 'borrador' then raise exception 'La nómina no está en borrador'; end if;
  select string_agg(nombre, ', ') into v_neg from nomina_renglones where nomina_id = p_id and efectivo < 0;
  if v_neg is not null then raise exception 'Efectivo negativo (la tarjeta es mayor que el neto): %', v_neg; end if;
  update nominas set estado = 'aplicada', aplicada_por = auth.uid(), aplicada_en = now() where id = p_id;
  -- préstamos nuevos de la semana: se entregan con esta nómina y se empiezan a descontar después de la gracia
  insert into prestamos_nomina (empleado_id, fecha, monto, abono_semanal, semanas, inicio_descuento, notas, nomina_id)
  select r.empleado_id, n.fecha_fin, r.prestamo_nuevo, ceil(r.prestamo_nuevo / r.prestamo_semanas), r.prestamo_semanas,
         n.fecha_fin + 1 + 7 * r.prestamo_gracia, 'Préstamo en la nómina de la semana ' || n.semana, p_id
  from nomina_renglones r join nominas n on n.id = r.nomina_id
  where r.nomina_id = p_id and r.prestamo_nuevo > 0;
end $$;

create or replace function reabrir_nomina(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not es_admin() then raise exception 'Solo el administrador reabre una nómina aplicada'; end if;
  if exists (select 1 from v_prestamos_nomina where nomina_id = p_id and pagado > 0) then
    raise exception 'Un préstamo dado en esta nómina ya tiene abonos de otras semanas; reabre primero esas semanas';
  end if;
  delete from prestamos_nomina where nomina_id = p_id;
  update nominas set estado = 'borrador', aplicada_por = null, aplicada_en = null where id = p_id;
end $$;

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

create or replace view v_nomina_renglones with (security_invoker = true) as
select n.semana, n.anio, n.fecha_inicio, n.fecha_fin, n.estado, r.*, g.nombre as granja
from nomina_renglones r join nominas n on n.id = r.nomina_id left join granjas g on g.id = r.granja_id;

drop view if exists v_nominas;
create or replace view v_nominas with (security_invoker = true) as
select n.*, count(r.id) as empleados, coalesce(sum(r.percepciones), 0) as percepciones, coalesce(sum(r.deducciones), 0) as deducciones,
       coalesce(sum(r.neto), 0) as neto, coalesce(sum(r.tarjeta), 0) as tarjeta, coalesce(sum(r.efectivo), 0) as efectivo,
       coalesce(sum(r.abono_prestamo), 0) as abonos, coalesce(sum(r.prestamo_nuevo), 0) as prestamos_nuevos, coalesce(sum(r.costo), 0) as costo
from nominas n left join nomina_renglones r on r.nomina_id = n.id group by n.id;

-- Las semanas que ya estaban en borrador se recalculan con la fórmula nueva.
update nomina_renglones r set (percepciones, deducciones, neto, tarjeta, efectivo, costo) =
  (select x.percepciones, x.deducciones, x.neto, x.tarjeta, x.efectivo, x.costo from nomina_calcular(r, n.fiscal_pct_global) x)
from nominas n where n.id = r.nomina_id and n.estado = 'borrador';

