-- =====================================================================
-- 0031_actualizar_inventario_alm.sql — Actualizar (corregir) el inventario de un almacén con un conteo completo
--
--   Mientras se arranca, los datos de la lista no son reales: se cuenta físicamente y se captura lo que hay (y, si se
--   sabe, su costo). Esto corrige el INVENTARIO INICIAL, no cuenta como faltante ni dispara alertas de robo (eso queda
--   para el corte semanal, una vez arrancado).
--   actualizar_inventario_alm(almacén, fecha, [{articulo_id, cantidad, costo_unitario}]): deja la existencia a esa fecha
--   igual a lo contado: inicial = contado − movimientos registrados hasta esa fecha, colocado al principio del kárdex del
--   artículo para que el costo promedio aplique desde el inicio. Queda la bitácora en arranques_alm.
-- =====================================================================

alter table inventario_inicial_alm drop constraint if exists inventario_inicial_alm_cantidad_check;
alter table inventario_inicial_alm add column if not exists actualizado_por uuid references auth.users (id);
alter table inventario_inicial_alm add column if not exists actualizado_en timestamptz;

create table if not exists arranques_alm (
  id              bigint generated always as identity primary key,
  fecha           date not null,
  almacen_id      bigint not null references almacenes (id),
  articulo_id     bigint not null references articulos (id),
  existencia_antes numeric(14,3),
  contado         numeric(14,3) not null,
  costo_unitario  numeric(14,4),
  capturado_por   uuid references auth.users (id) default auth.uid(),
  capturado_en    timestamptz default now()
);
alter table arranques_alm enable row level security;
drop policy if exists leer on arranques_alm;
create policy leer on arranques_alm for select to authenticated using (almacen_ver(almacen_id));

create or replace function actualizar_inventario_alm(p_almacen bigint, p_fecha date, p_renglones jsonb) returns integer
language plpgsql security definer set search_path = public as $$
declare
  x jsonb; v_art bigint; v_cant numeric; v_costo numeric; v_mov numeric; v_antes numeric; v_primera date; n integer := 0;
begin
  if not almacen_capturar(p_almacen) then raise exception 'No tienes permiso para actualizar el inventario de este almacén'; end if;
  if p_fecha > current_date then raise exception 'La fecha del conteo no puede ser futura'; end if;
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
revoke execute on function actualizar_inventario_alm(bigint, date, jsonb) from anon;

create or replace view v_arranques_alm with (security_invoker = true) as
select r.id, r.fecha, r.almacen_id, al.nombre as almacen, r.articulo_id, a.nombre as articulo, a.unidad,
       r.existencia_antes, r.contado, r.contado - r.existencia_antes as cambio, r.costo_unitario,
       pf.nombre as capturado_por, r.capturado_en
from arranques_alm r join almacenes al on al.id = r.almacen_id join articulos a on a.id = r.articulo_id
left join perfiles pf on pf.id = r.capturado_por;
