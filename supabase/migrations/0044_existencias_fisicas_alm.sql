-- 0044: Almacén → Existencias físicas: inventario inicial por almacén, capturado como en planta, que el administrador bloquea.
--  * existencias_fisicas_alm = lo contado (piezas y costo por pieza) a la fecha del conteo de cada almacén. Se guarda con
--    guardar_existencias_fisicas(): deja el inventario inicial igual a lo contado (actualizar_inventario_alm) y puede dar de alta
--    artículos nuevos (proveedor, presentación, piezas por presentación y precio de la presentación; quedan por revisar).
--  * almacenes.inicial_bloqueado: bloquear_inventario_alm() (administrador). Bloqueado, el inicial ya no se cambia (tampoco con
--    "Actualizar inventario"): las diferencias van al corte semanal. El administrador puede desbloquear.
--  * Almacén de GRANJA: lo contado se carga al costo de la granja y su área el día del conteo. Lo que después sale de ese almacén
--    (consumos) primero gasta esas piezas ya cargadas, que no se vuelven a cargar (v_salidas_cubiertas_alm).
--  * articulos.presentacion y articulos.proveedor_id (proveedor habitual).

alter table articulos add column if not exists presentacion text;
alter table articulos add column if not exists proveedor_id bigint references proveedores (id);
alter table almacenes add column if not exists inicial_fecha date;
alter table almacenes add column if not exists inicial_bloqueado boolean not null default false;
alter table almacenes add column if not exists inicial_bloqueado_por uuid references auth.users (id);
alter table almacenes add column if not exists inicial_bloqueado_en timestamptz;

create table if not exists existencias_fisicas_alm (
  almacen_id      bigint not null references almacenes (id),
  articulo_id     bigint not null references articulos (id),
  fecha           date not null,
  cantidad        numeric(14,3) not null check (cantidad >= 0),
  costo_unitario  numeric(14,4) check (costo_unitario >= 0),
  capturado_por   uuid references auth.users (id) default auth.uid(),
  capturado_en    timestamptz default now(),
  primary key (almacen_id, articulo_id)
);
alter table existencias_fisicas_alm enable row level security;
drop policy if exists leer on existencias_fisicas_alm;
create policy leer on existencias_fisicas_alm for select to authenticated using (almacen_ver(almacen_id));

-- Lo que sale de un almacén de granja después del conteo se cubre primero con las piezas contadas (ya cargadas a la granja).
create or replace view v_salidas_cubiertas_alm with (security_invoker = true) as
select x.id, least(x.sale, greatest(0, x.contado - x.antes)) as cubierto
from (
  select m.id, -m.cantidad as sale, ef.cantidad as contado,
         coalesce(sum(-m.cantidad) over (partition by m.almacen_id, m.articulo_id order by m.fecha, m.id
                                         rows between unbounded preceding and 1 preceding), 0) as antes
  from movimientos_alm m join almacenes al on al.id = m.almacen_id and al.granja_id is not null
  join existencias_fisicas_alm ef on ef.almacen_id = m.almacen_id and ef.articulo_id = m.articulo_id and m.fecha >= ef.fecha
  where m.tipo = 'salida'
) x;

create or replace function actualizar_inventario_alm(p_almacen bigint, p_fecha date, p_renglones jsonb) returns integer
language plpgsql security definer set search_path = public as $$
declare
  x jsonb; v_art bigint; v_cant numeric; v_costo numeric; v_mov numeric; v_antes numeric; v_primera date; n integer := 0;
begin
  if not almacen_capturar(p_almacen) then raise exception 'No tienes permiso para actualizar el inventario de este almacén'; end if;
  if p_fecha > current_date then raise exception 'La fecha del conteo no puede ser futura'; end if;
  if (select inicial_bloqueado from almacenes where id = p_almacen) then
    raise exception 'El inventario inicial de este almacén ya está bloqueado: las diferencias se ajustan con el corte semanal';
  end if;
  for x in select * from jsonb_array_elements(coalesce(p_renglones, '[]')) loop
    v_art := (x->>'articulo_id')::bigint;
    v_cant := (x->>'cantidad')::numeric;
    if v_cant is null or v_cant < 0 then raise exception 'La cantidad contada no puede ser negativa'; end if;
    v_costo := nullif(x->>'costo_unitario', '')::numeric;
    select coalesce(sum(cantidad), 0) into v_mov from movimientos_alm
     where almacen_id = p_almacen and articulo_id = v_art and origen <> 'inicial' and fecha <= p_fecha;
    select coalesce(sum(cantidad), 0) into v_antes from movimientos_alm
     where almacen_id = p_almacen and articulo_id = v_art and fecha <= p_fecha;
    select min(fecha) into v_primera from movimientos_alm where almacen_id = p_almacen and articulo_id = v_art and origen <> 'inicial';
    insert into inventario_inicial_alm (almacen_id, articulo_id, fecha, cantidad, costo_unitario, actualizado_por, actualizado_en)
    values (p_almacen, v_art, least(p_fecha, coalesce(v_primera, p_fecha)), v_cant - v_mov, v_costo, auth.uid(), now())
    on conflict (almacen_id, articulo_id) do update
      set fecha = excluded.fecha, cantidad = excluded.cantidad,
          costo_unitario = coalesce(excluded.costo_unitario, inventario_inicial_alm.costo_unitario),
          actualizado_por = excluded.actualizado_por, actualizado_en = excluded.actualizado_en;
    insert into arranques_alm (fecha, almacen_id, articulo_id, existencia_antes, contado, costo_unitario)
    values (p_fecha, p_almacen, v_art, v_antes, v_cant, v_costo);
    n := n + 1;
  end loop;
  perform sincronizar_alm('inicial', p_almacen);
  return n;
end $$;

-- Guarda lo contado de un almacén. p_items [{articulo_id, cantidad, costo_unitario} |
--   {nuevo: {nombre, categoria, presentacion, piezas, precio, proveedor_id | proveedor_nombre}, cantidad}]
create or replace function guardar_existencias_fisicas(p_almacen bigint, p_fecha date, p_items jsonb) returns integer
language plpgsql security definer set search_path = public as $$
declare x jsonb; n jsonb; v_art bigint; v_prov bigint; v_costo numeric; v_rengl jsonb := '[]'; v_fecha date;
begin
  if not almacen_capturar(p_almacen) then raise exception 'No tienes permiso para capturar en este almacén'; end if;
  if (select inicial_bloqueado from almacenes where id = p_almacen) then
    raise exception 'El inventario inicial de este almacén ya está bloqueado: las diferencias se ajustan con el corte semanal';
  end if;
  select inicial_fecha into v_fecha from almacenes where id = p_almacen;
  if v_fecha is not null and p_fecha <> v_fecha and exists (select 1 from existencias_fisicas_alm where almacen_id = p_almacen) then
    -- cambiar la fecha mueve todo lo contado a la nueva fecha
    update existencias_fisicas_alm set fecha = p_fecha where almacen_id = p_almacen;
  end if;
  for x in select * from jsonb_array_elements(coalesce(p_items, '[]')) loop
    if nullif(x->>'cantidad', '') is null or (x->>'cantidad')::numeric < 0 then raise exception 'Escribe cuántas piezas hay (0 o más)'; end if;
    v_art := nullif(x->>'articulo_id', '')::bigint;
    v_costo := nullif(x->>'costo_unitario', '')::numeric;
    if v_art is null then
      n := x->'nuevo';
      if n is null or nullif(btrim(n->>'nombre'), '') is null then raise exception 'Al producto nuevo le falta el nombre'; end if;
      if nullif(btrim(n->>'presentacion'), '') is null then raise exception 'A "%" le falta la presentación', n->>'nombre'; end if;
      if coalesce(nullif(n->>'piezas', '')::numeric, 0) <= 0 then raise exception 'A "%" le faltan las piezas por presentación', n->>'nombre'; end if;
      if coalesce(nullif(n->>'precio', '')::numeric, 0) <= 0 then raise exception 'A "%" le falta el precio', n->>'nombre'; end if;
      if nullif(n->>'proveedor_id', '') is null and nullif(btrim(n->>'proveedor_nombre'), '') is null then
        raise exception 'A "%" le falta el proveedor', n->>'nombre';
      end if;
      v_prov := proveedor_de(jsonb_build_object('proveedor_id', n->>'proveedor_id', 'proveedor_nombre', n->>'proveedor_nombre'));
      v_costo := round((n->>'precio')::numeric / (n->>'piezas')::numeric, 4);
      select id into v_art from articulos where nombre_normalizado(nombre) = nombre_normalizado(n->>'nombre');
      if v_art is null then
        insert into articulos (nombre, unidad, categoria, revisado, creado_por, presentacion, piezas_por_paquete, proveedor_id)
        values (regexp_replace(upper(btrim(n->>'nombre')), '\s+', ' ', 'g'), 'pieza', coalesce(nullif(n->>'categoria', ''), 'otro'), false, auth.uid(),
                btrim(n->>'presentacion'), (n->>'piezas')::numeric, v_prov)
        returning id into v_art;
      else
        update articulos set presentacion = coalesce(presentacion, btrim(n->>'presentacion')),
               piezas_por_paquete = coalesce(piezas_por_paquete, (n->>'piezas')::numeric), proveedor_id = coalesce(proveedor_id, v_prov)
         where id = v_art;
      end if;
    end if;
    insert into existencias_fisicas_alm (almacen_id, articulo_id, fecha, cantidad, costo_unitario)
    values (p_almacen, v_art, p_fecha, (x->>'cantidad')::numeric, v_costo)
    on conflict (almacen_id, articulo_id) do update set fecha = excluded.fecha, cantidad = excluded.cantidad,
      costo_unitario = coalesce(excluded.costo_unitario, existencias_fisicas_alm.costo_unitario), capturado_por = auth.uid(), capturado_en = now();
    v_rengl := v_rengl || jsonb_build_object('articulo_id', v_art, 'cantidad', (x->>'cantidad')::numeric, 'costo_unitario', v_costo);
  end loop;
  update almacenes set inicial_fecha = p_fecha where id = p_almacen;
  return actualizar_inventario_alm(p_almacen, p_fecha, v_rengl);
end $$;

-- Bloquear (o desbloquear) el inventario inicial de un almacén. Solo el administrador.
create or replace function bloquear_inventario_alm(p_almacen bigint, p_bloquear boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not es_admin() then raise exception 'Solo el administrador bloquea el inventario inicial'; end if;
  if p_bloquear and not exists (select 1 from existencias_fisicas_alm where almacen_id = p_almacen) then
    raise exception 'Este almacén todavía no tiene existencias físicas capturadas';
  end if;
  update almacenes set inicial_bloqueado = p_bloquear,
         inicial_bloqueado_por = case when p_bloquear then auth.uid() end, inicial_bloqueado_en = case when p_bloquear then now() end
   where id = p_almacen;
end $$;

create or replace view v_almacenes_inicial with (security_invoker = true) as
select al.id, al.nombre, al.granja_id, al.area, al.inicial_fecha, al.inicial_bloqueado, al.inicial_bloqueado_en, pf.nombre as bloqueado_por,
       (select count(*) from existencias_fisicas_alm ef where ef.almacen_id = al.id) as articulos_contados,
       (select round(sum(ef.cantidad * coalesce(ef.costo_unitario, 0)), 2) from existencias_fisicas_alm ef where ef.almacen_id = al.id) as valor
from almacenes al left join perfiles pf on pf.id = al.inicial_bloqueado_por where al.activo;

-- Cargos del almacén a las granjas: lo cubierto por el inventario inicial de la granja ya se cargó el día del conteo.
create or replace view v_cargos_alm with (security_invoker = true) as
select m.fecha, m.granja_id, g.nombre as granja, m.area, m.almacen_id, al.nombre as almacen, a.categoria, m.articulo_id,
       a.nombre as articulo, a.unidad, -m.cantidad - coalesce(cu.cubierto, 0) as cantidad, m.costo_unitario,
       round((-m.cantidad - coalesce(cu.cubierto, 0)) * coalesce(m.costo_unitario, 0), 2) as importe, m.costo_unitario is null as sin_costo, m.origen, m.origen_id
from movimientos_alm m join granjas g on g.id = m.granja_id join almacenes al on al.id = m.almacen_id
join articulos a on a.id = m.articulo_id left join v_salidas_cubiertas_alm cu on cu.id = m.id
where m.tipo = 'salida' and -m.cantidad - coalesce(cu.cubierto, 0) > 0
union all
select ef.fecha, al.granja_id, g.nombre, al.area, al.id, al.nombre, a.categoria, ef.articulo_id, a.nombre, a.unidad, ef.cantidad, ef.costo_unitario,
       round(ef.cantidad * coalesce(ef.costo_unitario, 0), 2), ef.costo_unitario is null, 'inicial'::text, al.id
from existencias_fisicas_alm ef join almacenes al on al.id = ef.almacen_id join granjas g on g.id = al.granja_id
join articulos a on a.id = ef.articulo_id where ef.cantidad > 0;

-- entradas_granja y costo_crianza: igual que 0037, con el inventario inicial de los almacenes de la granja.
create or replace function entradas_granja(p_granja bigint, p_desde date, p_hasta date)
returns table (fecha date, area area_productiva, rubro text, concepto text, cantidad numeric, unidad text, importe numeric,
               sin_costo boolean, carga_costo boolean, origen text, origen_id bigint, detalle text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not (puede_ver('granjas') or puede_ver('planta') or puede_ver('almacen') or puede_ver('almacen_granja') or puede_ver('aves') or puede_ver('compras')) then
    raise exception 'No tienes permiso para ver las granjas';
  end if;
  if not granja_permitida(p_granja) then raise exception 'No tienes permiso para ver esta granja'; end if;
  return query
    select o.fecha, o.area, 'alimento'::text, o.formula, o.kg_producidos, 'kg'::text, o.costo_mp, false, true,
           'orden'::text, o.id, ('Orden de producción #' || o.id || case when o.pendiente_pesada then ' · sin pesada real' else '' end)
    from v_ordenes o where o.granja_id = p_granja and o.fecha between p_desde and p_hasta
    union all
    select m.fecha, m.area, rubro_costo(a.categoria), a.nombre, -m.cantidad - coalesce(cu.cubierto, 0), a.unidad,
           round((-m.cantidad - coalesce(cu.cubierto, 0)) * coalesce(m.costo_unitario, 0), 2), m.costo_unitario is null, true, m.origen, m.origen_id,
           case m.origen when 'pedido' then 'Pedido #' || m.origen_id || ' · ' || al.nombre
                         else case when al.granja_id = p_granja then 'Usado de ' || al.nombre else 'Salida #' || m.origen_id || ' · ' || al.nombre end end
    from movimientos_alm m join articulos a on a.id = m.articulo_id join almacenes al on al.id = m.almacen_id
    left join v_salidas_cubiertas_alm cu on cu.id = m.id
    where m.tipo = 'salida' and m.granja_id = p_granja and m.fecha between p_desde and p_hasta and -m.cantidad - coalesce(cu.cubierto, 0) > 0
    union all
    -- inventario inicial (existencias físicas) de los almacenes de la granja: se carga a la granja y área el día del conteo
    select ef.fecha, al.area, rubro_costo(a.categoria), a.nombre, ef.cantidad, a.unidad, round(ef.cantidad * coalesce(ef.costo_unitario, 0), 2),
           ef.costo_unitario is null, true, 'inicial'::text, al.id, 'Inventario inicial en ' || al.nombre
    from existencias_fisicas_alm ef join almacenes al on al.id = ef.almacen_id join articulos a on a.id = ef.articulo_id
    where al.granja_id = p_granja and ef.cantidad > 0 and ef.fecha between p_desde and p_hasta
    union all
    select e.fecha, al.area, rubro_costo(a.categoria), a.nombre, r.cantidad, a.unidad, round(r.cantidad * r.costo_unitario, 2),
           false, false, 'entrada'::text, e.id,
           'Llegó a ' || al.nombre || coalesce(' · ' || pv.nombre, '') || coalesce(' · factura ' || e.factura, '')
    from entradas_alm e join almacenes al on al.id = e.almacen_id join entrada_alm_renglones r on r.entrada_id = e.id
    join articulos a on a.id = r.articulo_id left join proveedores pv on pv.id = e.proveedor_id
    where al.granja_id = p_granja and e.fecha between p_desde and p_hasta
    union all
    select x.fecha, x.area, x.rubro, x.concepto, x.cantidad, x.unidad, x.monto, false, true, 'gasto'::text, x.id,
           'Gasto directo' || coalesce(' · ' || x.notas, '')
    from gastos_granja x where x.granja_id = p_granja and x.fecha between p_desde and p_hasta
    union all
    select c.fecha, c.area, coalesce(r.rubro, 'otros'), r.concepto, r.cantidad, r.unidad, round(r.importe * coalesce(c.tipo_cambio, 1), 2), false, true,
           'compra'::text, c.id, 'Compra #' || c.id || ' · ' || p.nombre
    from compras c join compra_renglones r on r.compra_id = c.id join proveedores p on p.id = c.proveedor_id
    where c.destino = 'granja' and c.granja_id = p_granja and c.fecha between p_desde and p_hasta
    union all
    select x.fecha, x.area, coalesce(ce.rubro, 'otros'), ce.nombre || coalesce(' · ' || x.beneficiario, ''), null::numeric, null::text,
           x.monto - coalesce((select sum(a.monto) from egreso_aplicaciones a where a.egreso_id = x.id), 0), false, true, 'egreso'::text, x.id,
           'Pago #' || x.id || coalesce(' · ' || x.notas, '')
    from egresos x join categorias_egreso ce on ce.id = x.categoria_egreso_id
    where x.granja_id = p_granja and ce.rubro is not null and x.fecha between p_desde and p_hasta
      and x.monto - coalesce((select sum(a.monto) from egreso_aplicaciones a where a.egreso_id = x.id), 0) > 0
    order by 1 desc, 3;
end $$;

create or replace function costo_crianza(p_lote bigint)
returns table (rubro text, importe numeric, movimientos bigint)
language plpgsql stable security definer set search_path = public as $$
declare v_g bigint; v_desde date; v_hasta date; v_pollita numeric;
begin
  if not puede_ver('aves') then raise exception 'No tienes permiso para ver aves'; end if;
  select p.granja_crianza_id, l.fecha_inicio, coalesce(p.fecha_traslado - 1, current_date) into v_g, v_desde, v_hasta
  from parvadas p join lotes l on l.id = p.lote_id where p.lote_id = p_lote;
  if v_g is null then return; end if;
  select sum(round(r.importe * coalesce(c.tipo_cambio, 1), 2)) into v_pollita
  from compras c join compra_renglones r on r.compra_id = c.id where c.lote_id = p_lote;
  return query
  with parte as (
    select d::date as fecha,
           (select pr.aves_recibidas from parvadas pr where pr.lote_id = p_lote)::numeric
           / nullif((select sum(pr.aves_recibidas) from parvadas pr join lotes l on l.id = pr.lote_id
                      where pr.granja_crianza_id = v_g and l.fecha_inicio <= d::date and coalesce(pr.fecha_traslado - 1, current_date) >= d::date), 0) as f
    from generate_series(v_desde, v_hasta, interval '1 day') d
  ), cargos as (
    select 'compra de pollita'::text as r, coalesce(v_pollita, (select costo_compra from parvadas where lote_id = p_lote), 0) as imp
    union all
    select 'alimento', o.costo_mp * pt.f from v_ordenes o join parte pt on pt.fecha = o.fecha where o.granja_id = v_g and o.area = 'aves'
    union all
    select rubro_costo(a.categoria), (-m.cantidad - coalesce(cu.cubierto, 0)) * coalesce(m.costo_unitario, 0) * pt.f
      from movimientos_alm m join articulos a on a.id = m.articulo_id join parte pt on pt.fecha = m.fecha
      left join v_salidas_cubiertas_alm cu on cu.id = m.id
     where m.tipo = 'salida' and m.granja_id = v_g and m.area = 'aves'
    union all
    select rubro_costo(a.categoria), ef.cantidad * coalesce(ef.costo_unitario, 0) * pt.f
      from existencias_fisicas_alm ef join almacenes al on al.id = ef.almacen_id join articulos a on a.id = ef.articulo_id
      join parte pt on pt.fecha = ef.fecha
     where al.granja_id = v_g and al.area = 'aves'
    union all
    select x.rubro, x.monto * pt.f from gastos_granja x join parte pt on pt.fecha = x.fecha where x.granja_id = v_g and x.area = 'aves'
    union all
    select coalesce(r.rubro, 'otros'), r.importe * coalesce(c.tipo_cambio, 1) * pt.f
      from compras c join compra_renglones r on r.compra_id = c.id join parte pt on pt.fecha = c.fecha
     where c.destino = 'granja' and c.granja_id = v_g and c.area = 'aves' and c.lote_id is null
    union all
    select coalesce(ce.rubro, 'otros'), (x.monto - coalesce((select sum(a.monto) from egreso_aplicaciones a where a.egreso_id = x.id), 0)) * pt.f
      from egresos x join categorias_egreso ce on ce.id = x.categoria_egreso_id join parte pt on pt.fecha = x.fecha
     where x.granja_id = v_g and x.area = 'aves' and ce.rubro is not null
  )
  select c.r, round(sum(c.imp), 2), count(*) from cargos c where c.imp <> 0 group by c.r order by 2 desc;
end $$;


-- usos y juntar proveedores: también el proveedor habitual de los artículos.
create or replace function usos_proveedor(p_id bigint) returns integer
language sql stable security definer set search_path = public as $$
  select ((select count(*) from compras where proveedor_id = p_id) + (select count(*) from egresos where proveedor_id = p_id)
        + (select count(*) from llegadas_mp where proveedor_id = p_id) + (select count(*) from entradas_alm where proveedor_id = p_id)
        + (select count(*) from contratos_mp where proveedor_id = p_id) + (select count(*) from contratos_proveedor where proveedor_id = p_id)
        + (select count(*) from notas_entrada where proveedor_id = p_id) + (select count(*) from facturas_proveedor where proveedor_id = p_id) + (select count(*) from articulos where proveedor_id = p_id))::int;
$$;

create or replace function fusionar_proveedores(p_conservar bigint, p_quitar bigint[]) returns integer
language plpgsql security definer set search_path = public as $$
declare v_c proveedores; q bigint; n int := 0;
begin
  if auth.uid() is not null and not es_admin() then raise exception 'Solo el administrador junta proveedores'; end if;
  select * into v_c from proveedores where id = p_conservar;
  if v_c.id is null then raise exception 'El proveedor que se conserva no existe'; end if;
  foreach q in array coalesce(p_quitar, '{}') loop
    continue when q = p_conservar or not exists (select 1 from proveedores where id = q);
    update llegadas_mp set proveedor_id = p_conservar where proveedor_id = q;
    update contratos_mp set proveedor_id = p_conservar where proveedor_id = q;
    update notas_entrada set proveedor_id = p_conservar where proveedor_id = q;
    update entradas_alm set proveedor_id = p_conservar where proveedor_id = q;
    update contratos_proveedor set proveedor_id = p_conservar where proveedor_id = q;
    update compras set proveedor_id = p_conservar where proveedor_id = q;
    update facturas_proveedor set proveedor_id = p_conservar where proveedor_id = q;
    update egresos set proveedor_id = p_conservar where proveedor_id = q;
    update articulos set proveedor_id = p_conservar where proveedor_id = q;
    update proveedores c set rfc = coalesce(c.rfc, x.rfc), telefono = coalesce(c.telefono, x.telefono), giro = coalesce(c.giro, x.giro),
           activo = c.activo or x.activo
      from proveedores x where c.id = p_conservar and x.id = q;
    delete from proveedores where id = q;
    n := n + 1;
  end loop;
  return n;
end $$;


do $$ begin
  revoke execute on function guardar_existencias_fisicas(bigint, date, jsonb), bloquear_inventario_alm(bigint, boolean),
    actualizar_inventario_alm(bigint, date, jsonb) from anon;
end $$;
