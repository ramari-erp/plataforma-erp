-- 0048: Costos por granja dentro de cada actividad (como los formatos de costos: una columna por granja).
--  * costos_detalle(desde, hasta) → (actividad, granja_id, granja, tipo, rubro, importe). Mismos repartos que 0047, ahora hasta la granja:
--    directo y depreciación: de su granja; general de granja: entre las actividades de esa granja por sus ventas (o partes iguales);
--    planta: por kg de alimento de cada granja y área (como el "% kg alimento" del formato de huevo);
--    generales empresa: por ventas de cada granja y actividad.
--  * costos_actividades() queda como la suma de costos_detalle().
--  * produccion_granjas(desde, hasta): kg y piezas de huevo por granja.

create or replace function costos_detalle(p_desde date, p_hasta date)
returns table (actividad text, granja_id bigint, granja text, tipo text, rubro text, importe numeric)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
begin
  if not puede_ver('costos') then raise exception 'No tienes permiso para ver costos'; end if;
  return query
  with base as (
    select case when e.area is null then null else e.area::text end as actividad,
           case when e.area is null then 'general de granja'
                when e.area = 'aves' and exists (select 1 from parvadas p join lotes l on l.id = p.lote_id
                                                 where p.granja_crianza_id = g.id and l.fecha_inicio <= e.fecha
                                                   and coalesce(p.fecha_traslado - 1, current_date) >= e.fecha) then 'inversión en crianza'
                else 'directo' end as tipo,
           coalesce(e.rubro, 'otros') as rubro, e.importe, g.id as granja_id
    from granjas g, lateral entradas_granja(g.id, p_desde, p_hasta) e
    where g.activa and e.carga_costo and coalesce(e.importe, 0) <> 0
    union all
    select null, 'planta', coalesce(r.rubro, 'otros'), r.importe * (1 - c.descuento_pct / 100) * coalesce(c.tipo_cambio, 1), null
    from compras c join compra_renglones r on r.compra_id = c.id where c.destino = 'planta' and c.fecha between p_desde and p_hasta
    union all
    select null, 'generales empresa', coalesce(r.rubro, 'otros'), r.importe * (1 - c.descuento_pct / 100) * coalesce(c.tipo_cambio, 1), null
    from compras c join compra_renglones r on r.compra_id = c.id where c.destino = 'general' and c.fecha between p_desde and p_hasta
    union all
    select null, 'generales empresa', ce.rubro, x.monto - coalesce((select sum(a.monto) from egreso_aplicaciones a where a.egreso_id = x.id), 0), null
    from egresos x join categorias_egreso ce on ce.id = x.categoria_egreso_id
    where x.granja_id is null and ce.rubro is not null and x.fecha between p_desde and p_hasta
      and x.monto - coalesce((select sum(a.monto) from egreso_aplicaciones a where a.egreso_id = x.id), 0) > 0
    union all
    select 'aves', 'depreciación', x.r, x.imp, x.g
    from depreciacion_aves(p_desde, p_hasta) d,
         lateral (values ('depreciación de parvada', d.depreciacion, d.granja_id), ('pérdida por mortalidad', d.perdida_mortalidad, d.granja_id)) x(r, imp, g)
    where coalesce(x.imp, 0) <> 0
  ),
  vga as (select v.granja_id, v.actividad, sum(v.ingresos) as ing from ventas_actividades(p_desde, p_hasta) v where v.actividad <> 'otros' group by 1, 2),
  partes_granja as (select x.granja_id, x.actividad, x.ing / nullif(sum(x.ing) over (partition by x.granja_id), 0) as f from vga x where x.granja_id is not null),
  con_ventas as (select distinct z.granja_id from partes_granja z where z.f is not null),
  areas_granja as (select ga.granja_id, ga.area::text as actividad, 1.0 / count(*) over (partition by ga.granja_id) as f
                   from (select distinct granja_id, area from granja_areas) ga),
  partes_g as (select granja_id, actividad, f from partes_granja where f is not null
               union all select a.granja_id, a.actividad, a.f from areas_granja a where a.granja_id not in (select granja_id from con_ventas)),
  alimento as (select o.granja_id, o.area::text as actividad, sum(o.kg_producidos) as kg from v_ordenes o
               where o.fecha between p_desde and p_hasta and o.area is not null group by 1, 2),
  partes_planta as (select a.granja_id, a.actividad, a.kg / nullif(sum(a.kg) over (), 0) as f from alimento a),
  partes_empresa as (select v.granja_id, v.actividad, v.ing / nullif(sum(v.ing) over (), 0) as f from vga v),
  todo as (
    select b.actividad, b.granja_id, b.tipo, b.rubro, b.importe from base b where b.actividad is not null
    union all
    select coalesce(pg.actividad, 'sin repartir'), b.granja_id, 'general de granja', b.rubro, b.importe * coalesce(pg.f, 1)
    from base b left join partes_g pg on pg.granja_id = b.granja_id where b.tipo = 'general de granja'
    union all
    select coalesce(pp.actividad, 'sin repartir'), pp.granja_id, 'planta', b.rubro, b.importe * coalesce(pp.f, 1)
    from base b left join partes_planta pp on pp.f is not null where b.tipo = 'planta'
    union all
    select coalesce(pe.actividad, 'sin repartir'), pe.granja_id, 'generales empresa', b.rubro, b.importe * coalesce(pe.f, 1)
    from base b left join partes_empresa pe on pe.f is not null where b.tipo = 'generales empresa'
  )
  select t.actividad, t.granja_id, g.nombre, t.tipo, t.rubro, round(sum(t.importe), 2)
  from todo t left join granjas g on g.id = t.granja_id
  group by 1, 2, 3, 4, 5 having round(sum(t.importe), 2) <> 0;
end $$;

create or replace function costos_actividades(p_desde date, p_hasta date)
returns table (actividad text, tipo text, rubro text, importe numeric)
language sql stable security definer set search_path = public as $$
  select d.actividad, d.tipo, d.rubro, sum(d.importe) from costos_detalle(p_desde, p_hasta) d group by 1, 2, 3;
$$;

create or replace function produccion_granjas(p_desde date, p_hasta date)
returns table (actividad text, granja_id bigint, unidad text, cantidad numeric)
language sql stable security definer set search_path = public as $$
  select 'aves', d.granja_id, x.u, sum(x.c)
  from v_aves_granja_dia d, lateral (values ('kg de huevo', d.kg_huevo::numeric), ('piezas de huevo', d.huevos::numeric)) x(u, c)
  where d.fecha between p_desde and p_hasta and puede_ver('costos')
  group by 1, 2, 3;
$$;

do $$ begin
  revoke execute on function costos_detalle(date, date), produccion_granjas(date, date) from anon;
end $$;
