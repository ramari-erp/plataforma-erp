-- 0047: Costos por actividad (aves, cerdos, ganado bovino, borregos, arándanos, agricultura). Se calcula desde lo que ya se registra:
--  * Directo: lo que cada granja carga a un área (alimento de planta, almacén, inventario inicial de sus almacenes, compras y pagos
--    con granja y área, gastos de granja) → entradas_granja().
--  * General de la granja (sin área): se reparte entre las actividades de esa granja según lo que vendió cada una en el periodo
--    (si no vendió, por partes iguales entre sus áreas).
--  * Planta (compras con destino planta): se reparte según los kg de alimento que se mandaron a cada actividad.
--  * Generales de la empresa (compras generales y pagos sin granja, con rubro): se reparten por % de ventas de cada actividad.
--  * Depreciación de la parvada y pérdida por mortalidad (aves en postura) → depreciacion_aves().
--  * Crianza: lo de las granjas de crianza (área aves) NO es costo del mes: es inversión en la pollita y se deprecia en la postura.
--    Se muestra aparte como "inversión en crianza".
-- Nómina, talleres y vehículos se agregan aquí cuando existan sus módulos. Permiso 'costos' (admin y director lo ven siempre).

alter type area_productiva add value if not exists 'agricultura';
insert into modulos (codigo, nombre, orden, grupo, activo) values ('costos', 'Costos', 60, 'Reportes', true) on conflict (codigo) do nothing;

-- Actividad de una venta (por su especie; en ventas generales, la gallina de desecho es de aves)
create or replace function actividad_venta(p_venta bigint) returns text
language sql stable security definer set search_path = public as $$
  select case v.especie when 'huevo' then 'aves' when 'cerdo' then 'cerdos' when 'ganado' then 'ganado' when 'borrego' then 'borregos'
                        when 'berries' then 'berries'
           else case when exists (select 1 from venta_renglones r join productos_venta p on p.id = r.producto_id where r.venta_id = v.id and p.es_ave)
                     then 'aves' else 'otros' end end
  from ventas v where v.id = p_venta;
$$;

-- Ventas del periodo por actividad (en pesos) y por granja y actividad (para repartir los generales de cada granja)
create or replace function ventas_actividades(p_desde date, p_hasta date)
returns table (actividad text, granja_id bigint, ingresos numeric, kg numeric, cantidad numeric)
language sql stable security definer set search_path = public as $$
  select actividad_venta(v.id), r.granja_id, sum(r.importe * coalesce(case when v.moneda = 'USD' then v.tipo_cambio end, 1)),
         sum(r.kg_netos), sum(r.cantidad)
  from ventas v join v_venta_renglones r on r.venta_id = v.id
  where v.fecha between p_desde and p_hasta and puede_ver('costos')
  group by 1, 2;
$$;

create or replace function costos_actividades(p_desde date, p_hasta date)
returns table (actividad text, tipo text, rubro text, importe numeric)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
begin
  if not puede_ver('costos') then raise exception 'No tienes permiso para ver costos'; end if;
  return query
  with base as (
    -- 1) Lo de cada granja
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
    -- 2) Planta (compras con destino planta)
    select null, 'planta', coalesce(r.rubro, 'otros'), r.importe * (1 - c.descuento_pct / 100) * coalesce(c.tipo_cambio, 1), null
    from compras c join compra_renglones r on r.compra_id = c.id where c.destino = 'planta' and c.fecha between p_desde and p_hasta
    union all
    -- 3) Generales de la empresa: compras generales y pagos sin granja con rubro (lo no aplicado a compras)
    select null, 'generales empresa', coalesce(r.rubro, 'otros'), r.importe * (1 - c.descuento_pct / 100) * coalesce(c.tipo_cambio, 1), null
    from compras c join compra_renglones r on r.compra_id = c.id where c.destino = 'general' and c.fecha between p_desde and p_hasta
    union all
    select null, 'generales empresa', ce.rubro, x.monto - coalesce((select sum(a.monto) from egreso_aplicaciones a where a.egreso_id = x.id), 0), null
    from egresos x join categorias_egreso ce on ce.id = x.categoria_egreso_id
    where x.granja_id is null and ce.rubro is not null and x.fecha between p_desde and p_hasta
      and x.monto - coalesce((select sum(a.monto) from egreso_aplicaciones a where a.egreso_id = x.id), 0) > 0
    union all
    -- 4) Depreciación de parvadas en postura y pérdida por mortalidad
    select 'aves', 'depreciación', x.r, x.imp, x.granja_id
    from depreciacion_aves(p_desde, p_hasta) d,
         lateral (values ('depreciación de parvada', d.depreciacion, d.granja_id), ('pérdida por mortalidad', d.perdida_mortalidad, d.granja_id)) x(r, imp, granja_id)
    where coalesce(x.imp, 0) <> 0
  ),
  vg as (select v.granja_id, v.actividad, sum(v.ingresos) as ing from ventas_actividades(p_desde, p_hasta) v
         where v.actividad <> 'otros' group by 1, 2),
  partes_granja as (select x.granja_id, x.actividad, x.ing / nullif(sum(x.ing) over (partition by x.granja_id), 0) as f from vg x),
  con_ventas as (select distinct z.granja_id from partes_granja z where z.f is not null),
  areas_granja as (select ga.granja_id, ga.area::text as actividad, 1.0 / count(*) over (partition by ga.granja_id) as f
                   from (select distinct granja_id, area from granja_areas) ga),
  partes_g as (select granja_id, actividad, f from partes_granja where f is not null
               union all select a.granja_id, a.actividad, a.f from areas_granja a where a.granja_id not in (select granja_id from con_ventas)),
  alimento as (select o.area::text as actividad, sum(o.kg_producidos) as kg from v_ordenes o
               where o.fecha between p_desde and p_hasta and o.area is not null group by 1),
  partes_planta as (select a.actividad, a.kg / nullif(sum(a.kg) over (), 0) as f from alimento a),
  ventas_tot as (select v.actividad, sum(v.ingresos) as ing from ventas_actividades(p_desde, p_hasta) v where v.actividad <> 'otros' group by 1),
  partes_empresa as (select v.actividad, v.ing / nullif(sum(v.ing) over (), 0) as f from ventas_tot v)
  select b.actividad, b.tipo, b.rubro, round(sum(b.importe), 2) from base b where b.actividad is not null group by 1, 2, 3
  union all
  select coalesce(pg.actividad, 'sin repartir'), 'general de granja', b.rubro, round(sum(b.importe * coalesce(pg.f, 1)), 2)
  from base b left join partes_g pg on pg.granja_id = b.granja_id where b.tipo = 'general de granja' group by 1, 2, 3
  union all
  select coalesce(pp.actividad, 'sin repartir'), 'planta', b.rubro, round(sum(b.importe * coalesce(pp.f, 1)), 2)
  from base b left join partes_planta pp on pp.f is not null where b.tipo = 'planta' group by 1, 2, 3
  union all
  select coalesce(pe.actividad, 'sin repartir'), 'generales empresa', b.rubro, round(sum(b.importe * coalesce(pe.f, 1)), 2)
  from base b left join partes_empresa pe on pe.f is not null where b.tipo = 'generales empresa' group by 1, 2, 3;
end $$;

-- Producción del periodo por actividad (por ahora aves: kg de huevo y piezas)
create or replace function produccion_actividades(p_desde date, p_hasta date)
returns table (actividad text, unidad text, cantidad numeric)
language sql stable security definer set search_path = public as $$
  select 'aves', 'kg de huevo', coalesce(sum(d.kg_huevo), 0) from v_aves_granja_dia d where d.fecha between p_desde and p_hasta and puede_ver('costos')
  union all
  select 'aves', 'piezas de huevo', coalesce(sum(d.huevos), 0) from v_aves_granja_dia d where d.fecha between p_desde and p_hasta and puede_ver('costos');
$$;

do $$ begin
  revoke execute on function costos_actividades(date, date), ventas_actividades(date, date), produccion_actividades(date, date), actividad_venta(bigint) from anon;
end $$;
