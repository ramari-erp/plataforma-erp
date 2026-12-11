-- 0058: Relacionar un producto de compras con una MATERIA PRIMA de la planta (p. ej. "VIMIFOS 21%" = ORTOFOSFATO).
--  * nombres_productos.materia_prima_id y productos_compra.materia_prima_id: el nombre de la factura queda como otro nombre de la materia prima.
--  * relacionar_producto_compra(nuevo, 'mp:ID'): el producto queda ligado a la materia prima (sigue en compras con su nombre de factura).
--  * La materia prima entra al inventario y al costo por la LLEGADA de planta; por eso una compra con destino planta de un producto ligado a
--    materia prima ya no suma al costo indirecto de planta (si no, se contaría dos veces). Su factura se paga en Pagos aplicándola a la llegada.

alter table nombres_productos add column if not exists materia_prima_id bigint references materias_primas (id) on delete cascade;
alter table nombres_productos drop constraint if exists nombres_productos_check;
alter table nombres_productos add constraint nombres_productos_check check (num_nonnulls(producto_id, articulo_id, materia_prima_id) = 1);
alter table productos_compra add column if not exists materia_prima_id bigint references materias_primas (id);
drop policy if exists leer on nombres_productos;
create policy leer on nombres_productos for select to authenticated using (puede_ver('compras') or puede_ver('almacen') or puede_ver('planta'));

create or replace function relacionar_producto_compra(p_nuevo bigint, p_destino text) returns void
language plpgsql security definer set search_path = public as $$
declare n productos_compra; v_tipo text := split_part(p_destino, ':', 1); v_id bigint := nullif(split_part(p_destino, ':', 2), '')::bigint;
begin
  if not es_admin() then raise exception 'Solo el administrador relaciona productos al revisarlos'; end if;
  select * into n from productos_compra where id = p_nuevo;
  if n.id is null then raise exception 'No existe el producto'; end if;
  if v_tipo not in ('prod', 'art', 'mp') or v_id is null or (v_tipo = 'prod' and v_id = p_nuevo) then raise exception 'Elige con qué producto es el mismo'; end if;
  if v_tipo = 'mp' then
    -- materia prima de la planta: el producto de compras queda ligado y su nombre de factura pasa a la materia prima
    if not exists (select 1 from materias_primas where id = v_id) then raise exception 'No existe esa materia prima'; end if;
    update nombres_productos set producto_id = null, articulo_id = null, materia_prima_id = v_id where producto_id = p_nuevo;
    insert into nombres_productos (nombre, materia_prima_id)
    select n.nombre, v_id where not exists (select 1 from nombres_productos where nombre_normalizado(nombre) = nombre_normalizado(n.nombre));
    update productos_compra set materia_prima_id = v_id, revisado = true where id = p_nuevo;
    return;
  end if;
  if v_tipo = 'prod' and not exists (select 1 from productos_compra where id = v_id and activo) then raise exception 'No existe ese producto'; end if;
  if v_tipo = 'art' and not exists (select 1 from articulos where id = v_id) then raise exception 'No existe ese artículo'; end if;
  -- el nombre del nuevo (y los otros nombres que tuviera) pasan al existente
  update nombres_productos set producto_id = case when v_tipo = 'prod' then v_id end, articulo_id = case when v_tipo = 'art' then v_id end
   where producto_id = p_nuevo;
  insert into nombres_productos (nombre, producto_id, articulo_id)
  select n.nombre, case when v_tipo = 'prod' then v_id end, case when v_tipo = 'art' then v_id end
  where not exists (select 1 from nombres_productos where nombre_normalizado(nombre) = nombre_normalizado(n.nombre));
  -- sus compras se van al existente
  if v_tipo = 'prod' then
    update compra_renglones set producto_id = v_id where producto_id = p_nuevo;
  else
    update compra_renglones set articulo_id = v_id, producto_id = null where producto_id = p_nuevo;
  end if;
  update productos_compra set activo = false, revisado = true, articulo_id = case when v_tipo = 'art' then v_id else articulo_id end
   where id = p_nuevo;
end $$;

create or replace function quitar_materia_prima_producto(p_producto bigint) returns void
language plpgsql security definer set search_path = public as $$
declare p productos_compra;
begin
  if not es_admin() then raise exception 'Solo el administrador cambia esta relación'; end if;
  select * into p from productos_compra where id = p_producto;
  if p.materia_prima_id is null then return; end if;
  delete from nombres_productos where materia_prima_id = p.materia_prima_id and nombre_normalizado(nombre) = nombre_normalizado(p.nombre);
  update productos_compra set materia_prima_id = null where id = p_producto;
end $$;

drop view if exists v_nombres_productos;
create view v_nombres_productos with (security_invoker = true) as
select np.id, np.nombre, np.producto_id, np.articulo_id, np.materia_prima_id,
       case when np.producto_id is not null then 'prod:' || np.producto_id when np.articulo_id is not null then 'art:' || np.articulo_id
            else 'mp:' || np.materia_prima_id end as clave,
       coalesce(p.nombre, a.nombre, m.nombre) as nombre_catalogo, np.creado_en
from nombres_productos np left join productos_compra p on p.id = np.producto_id left join articulos a on a.id = np.articulo_id
left join materias_primas m on m.id = np.materia_prima_id;

-- Costos: la compra de materia prima ya no suma a la planta (va por la llegada).
create or replace function costos_detalle(p_desde date, p_hasta date)
returns table (actividad text, granja_id bigint, granja text, tipo text, rubro text, importe numeric)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
begin
  if not puede_ver('costos') then raise exception 'No tienes permiso para ver costos'; end if;
  return query
  with src as (
    select e.fecha, e.area::text as area, coalesce(e.rubro, 'otros') as rubro, e.importe, g.id as granja_id
    from granjas g, lateral entradas_granja(g.id, p_desde, p_hasta) e
    where g.activa and e.carga_costo and coalesce(e.importe, 0) <> 0
    union all
    select n.fecha, n.area, n.rubro, n.importe, n.granja_id from v_nomina_costos n
    where n.destino = 'granja' and n.fecha between p_desde and p_hasta
  ),
  base as (
    select case when s.area is null or s.area in ('oficina', 'taller') then null else s.area end as actividad,
           case when s.area in ('oficina', 'taller') then 'generales empresa'
                when s.area is null then 'general de granja'
                when s.area = 'aves' and exists (select 1 from parvadas p join lotes l on l.id = p.lote_id
                                                 where p.granja_crianza_id = s.granja_id and l.fecha_inicio <= s.fecha
                                                   and coalesce(p.fecha_traslado - 1, current_date) >= s.fecha) then 'inversión en crianza'
                else 'directo' end as tipo,
           case when s.area in ('oficina', 'taller') then s.rubro || ' · ' || s.area else s.rubro end as rubro, s.importe,
           case when s.area in ('oficina', 'taller') then null else s.granja_id end as granja_id
    from src s
    union all
    -- nómina de planta, de la empresa y de una actividad completa (p. ej. vacunadoras de aves, mezcal en agricultura)
    select n.area, case n.destino when 'planta' then 'planta' when 'general' then 'generales empresa'
                               when 'actividad' then case when n.area = 'aves' then 'general de actividad' else 'directo' end end,
           n.rubro, n.importe, null
    from v_nomina_costos n where n.destino <> 'granja' and n.fecha between p_desde and p_hasta
    union all
    select null, 'planta', coalesce(r.rubro, 'otros'), r.importe * (1 - c.descuento_pct / 100) * coalesce(c.tipo_cambio, 1), null
    from compras c join compra_renglones r on r.compra_id = c.id where c.destino = 'planta' and c.fecha between p_desde and p_hasta
      and not exists (select 1 from productos_compra pc where pc.id = r.producto_id and pc.materia_prima_id is not null)   -- materia prima: su costo va por la llegada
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
  huevo as (select p.granja_id, p.cantidad / nullif(sum(p.cantidad) over (), 0) as f from produccion_granjas(p_desde, p_hasta) p where p.unidad = 'kg de huevo'),
  partes_empresa as (select v.granja_id, v.actividad, v.ing / nullif(sum(v.ing) over (), 0) as f from vga v),
  todo as (
    select b.actividad, b.granja_id, b.tipo, b.rubro, b.importe from base b where b.actividad is not null and b.tipo <> 'general de actividad'
    union all
    select b.actividad, h.granja_id, 'general de actividad', b.rubro, b.importe * coalesce(h.f, 1)
    from base b left join huevo h on h.f is not null where b.tipo = 'general de actividad'
    union all
    select coalesce(pg.actividad, 'sin repartir'), b.granja_id, 'general de granja', b.rubro, b.importe * coalesce(pg.f, 1)
    from base b left join partes_g pg on pg.granja_id = b.granja_id where b.tipo = 'general de granja'
    union all
    select coalesce(pp.actividad, 'sin repartir'), pp.granja_id, 'planta', b.rubro, b.importe * coalesce(pp.f, 1)
    from base b left join partes_planta pp on pp.f is not null where b.tipo = 'planta' and b.actividad is null
    union all
    select coalesce(pe.actividad, 'sin repartir'), pe.granja_id, 'generales empresa', b.rubro, b.importe * coalesce(pe.f, 1)
    from base b left join partes_empresa pe on pe.f is not null where b.tipo = 'generales empresa' and b.actividad is null
  )
  select t.actividad, t.granja_id, g.nombre, t.tipo, t.rubro, round(sum(t.importe), 2)
  from todo t left join granjas g on g.id = t.granja_id
  group by 1, 2, 3, 4, 5 having round(sum(t.importe), 2) <> 0;
end $$;

do $$ begin
  revoke execute on function quitar_materia_prima_producto(bigint) from anon;
end $$;
