-- =====================================================================
-- 0029_entradas_granja.sql — Qué entra a cada granja (Granjas → granja → "Lo que entró")
--
--   entradas_granja(granja, desde, hasta): una lista con todo lo que llegó a la granja y lo que se cargó a su costo:
--     · Alimento: órdenes de producción con esa granja de destino (kg y costo de materia prima).
--     · Almacén: pedidos surtidos y salidas del almacén central a la granja, y lo que la granja usó de su propio almacén.
--     · Compras directas a su almacén (como el empaque): se ven aquí, pero se cargan al costo hasta que se usan.
--   Rubro = el renglón del costo (como el formato de costos de huevo): alimento, medicamento, vacuna, material veterinario,
--   detergentes y desinfectantes, mantenimiento, útiles y herramientas, uniformes, papelería, empaque, otros.
--   La lee quien tenga permiso de Granjas (o de planta/almacén) y, si tiene granjas asignadas, solo las suyas.
-- =====================================================================

create or replace function rubro_costo(p_categoria text) returns text
language sql immutable as $$
  select case p_categoria
    when 'medicamento' then 'medicamento' when 'vacuna' then 'vacuna' when 'material veterinario' then 'material veterinario'
    when 'limpieza y desinfección' then 'detergentes y desinfectantes'
    when 'ferretería' then 'mantenimiento' when 'eléctrico' then 'mantenimiento' when 'refacción' then 'mantenimiento'
    when 'combustible y lubricante' then 'mantenimiento'
    when 'herramienta' then 'útiles y herramientas'
    when 'equipo de protección' then 'uniformes' when 'uniforme' then 'uniformes'
    when 'papelería' then 'papelería' when 'empaque' then 'empaque' else 'otros' end;
$$;

create or replace function entradas_granja(p_granja bigint, p_desde date, p_hasta date)
returns table (fecha date, area area_productiva, rubro text, concepto text, cantidad numeric, unidad text, importe numeric,
               sin_costo boolean, carga_costo boolean, origen text, origen_id bigint, detalle text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not (puede_ver('granjas') or puede_ver('planta') or puede_ver('almacen') or puede_ver('almacen_granja')) then
    raise exception 'No tienes permiso para ver las granjas';
  end if;
  if not granja_permitida(p_granja) then raise exception 'No tienes permiso para ver esta granja'; end if;
  return query
    -- Alimento producido para la granja
    select o.fecha, o.area, 'alimento'::text, o.formula, o.kg_producidos, 'kg'::text, o.costo_mp, false, true,
           'orden'::text, o.id, ('Orden de producción #' || o.id || case when o.pendiente_pesada then ' · sin pesada real' else '' end)
    from v_ordenes o where o.granja_id = p_granja and o.fecha between p_desde and p_hasta
    union all
    -- Todo lo que salió de un almacén cargado a la granja (pedidos surtidos, salidas directas, consumo de su almacén)
    select m.fecha, m.area, rubro_costo(a.categoria), a.nombre, -m.cantidad, a.unidad,
           round(-m.cantidad * coalesce(m.costo_unitario, 0), 2), m.costo_unitario is null, true, m.origen, m.origen_id,
           case m.origen when 'pedido' then 'Pedido #' || m.origen_id || ' · ' || al.nombre
                         else case when al.granja_id = p_granja then 'Usado de ' || al.nombre else 'Salida #' || m.origen_id || ' · ' || al.nombre end end
    from movimientos_alm m join articulos a on a.id = m.articulo_id join almacenes al on al.id = m.almacen_id
    where m.tipo = 'salida' and m.granja_id = p_granja and m.fecha between p_desde and p_hasta
    union all
    -- Compras que llegaron directo al almacén de la granja (se cargan al costo cuando se usan)
    select e.fecha, al.area, rubro_costo(a.categoria), a.nombre, r.cantidad, a.unidad, round(r.cantidad * r.costo_unitario, 2),
           false, false, 'entrada'::text, e.id,
           'Llegó a ' || al.nombre || coalesce(' · ' || pv.nombre, '') || coalesce(' · factura ' || e.factura, '')
    from entradas_alm e join almacenes al on al.id = e.almacen_id join entrada_alm_renglones r on r.entrada_id = e.id
    join articulos a on a.id = r.articulo_id left join proveedores pv on pv.id = e.proveedor_id
    where al.granja_id = p_granja and e.fecha between p_desde and p_hasta
    order by 1 desc, 3;
end $$;
revoke execute on function entradas_granja(bigint, date, date) from anon;
