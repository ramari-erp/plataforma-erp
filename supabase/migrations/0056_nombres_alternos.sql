-- 0056: Un producto con dos (o más) nombres: el del catálogo y el que trae la factura del proveedor.
--  * nombres_productos: otro nombre de un producto de compra o de un artículo del almacén. El buscador de compras y la lectura del XML
--    los encuentran por cualquiera de sus nombres.
--  * relacionar_producto_compra(nuevo, 'prod:ID' | 'art:ID') (administrador, al revisar los nuevos): el producto nuevo pasa a ser otro
--    nombre del que ya existía; sus renglones de compra se mueven al existente y el nuevo queda inactivo.
--  * agregar_nombre_producto('prod:ID' | 'art:ID', nombre) (quien captura compras): agrega otro nombre a mano.

create table if not exists nombres_productos (
  id          bigint generated always as identity primary key,
  nombre      text not null,
  producto_id bigint references productos_compra (id) on delete cascade,
  articulo_id bigint references articulos (id) on delete cascade,
  creado_por  uuid references auth.users (id) default auth.uid(),
  creado_en   timestamptz not null default now(),
  check (num_nonnulls(producto_id, articulo_id) = 1)
);
create unique index if not exists nombres_productos_nombre on nombres_productos (nombre_normalizado(nombre));
alter table nombres_productos enable row level security;
drop policy if exists leer on nombres_productos;
create policy leer on nombres_productos for select to authenticated using (puede_ver('compras') or puede_ver('almacen'));

-- Que un nombre no choque con otro producto, artículo u otro nombre.
create or replace function nombre_producto_libre(p_nombre text, p_prod bigint, p_art bigint) returns void
language plpgsql stable security definer set search_path = public as $$
declare v text := nombre_normalizado(p_nombre);
begin
  if v is null or v = '' then raise exception 'Falta el nombre'; end if;
  if exists (select 1 from productos_compra where nombre_normalizado(nombre) = v and id is distinct from p_prod and activo) then
    raise exception 'Ya hay un producto que se llama así: relaciónalo en vez de agregar el nombre';
  end if;
  if exists (select 1 from articulos where nombre_normalizado(nombre) = v and id is distinct from p_art) then
    raise exception 'Ya hay un artículo del almacén que se llama así';
  end if;
  if exists (select 1 from nombres_productos where nombre_normalizado(nombre) = v) then raise exception 'Ese nombre ya es de otro producto'; end if;
end $$;

create or replace function agregar_nombre_producto(p_destino text, p_nombre text) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_tipo text := split_part(p_destino, ':', 1); v_id bigint := nullif(split_part(p_destino, ':', 2), '')::bigint; v_nuevo bigint;
        v_nombre text := regexp_replace(upper(trim(coalesce(p_nombre, ''))), '\s+', ' ', 'g');
begin
  if not puede_capturar('compras') then raise exception 'No tienes permiso'; end if;
  if v_tipo not in ('prod', 'art') or v_id is null then raise exception 'Elige el producto'; end if;
  if v_tipo = 'prod' and not exists (select 1 from productos_compra where id = v_id) then raise exception 'No existe ese producto'; end if;
  if v_tipo = 'art' and not exists (select 1 from articulos where id = v_id) then raise exception 'No existe ese artículo'; end if;
  perform nombre_producto_libre(v_nombre, case when v_tipo = 'prod' then v_id end, case when v_tipo = 'art' then v_id end);
  insert into nombres_productos (nombre, producto_id, articulo_id)
  values (v_nombre, case when v_tipo = 'prod' then v_id end, case when v_tipo = 'art' then v_id end) returning id into v_nuevo;
  return v_nuevo;
end $$;

create or replace function quitar_nombre_producto(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not puede_capturar('compras') then raise exception 'No tienes permiso'; end if;
  delete from nombres_productos where id = p_id;
end $$;

create or replace function relacionar_producto_compra(p_nuevo bigint, p_destino text) returns void
language plpgsql security definer set search_path = public as $$
declare n productos_compra; v_tipo text := split_part(p_destino, ':', 1); v_id bigint := nullif(split_part(p_destino, ':', 2), '')::bigint;
begin
  if not es_admin() then raise exception 'Solo el administrador relaciona productos al revisarlos'; end if;
  select * into n from productos_compra where id = p_nuevo;
  if n.id is null then raise exception 'No existe el producto'; end if;
  if v_tipo not in ('prod', 'art') or v_id is null or (v_tipo = 'prod' and v_id = p_nuevo) then raise exception 'Elige con qué producto es el mismo'; end if;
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

-- Si una compra nueva trae otra vez el nombre de la factura (producto ya relacionado e inactivo), el renglón se va al producto del catálogo.
create or replace function trg_redirigir_producto() returns trigger
language plpgsql security definer set search_path = public as $$
declare a nombres_productos;
begin
  if new.producto_id is not null and exists (select 1 from productos_compra where id = new.producto_id and not activo) then
    select np.* into a from nombres_productos np join productos_compra p on nombre_normalizado(np.nombre) = nombre_normalizado(p.nombre)
     where p.id = new.producto_id limit 1;
    if a.producto_id is not null then new.producto_id := a.producto_id;
    elsif a.articulo_id is not null then new.articulo_id := a.articulo_id; new.producto_id := null;
    end if;
  end if;
  return new;
end $$;
drop trigger if exists redirigir_producto on compra_renglones;
create trigger redirigir_producto before insert or update of producto_id on compra_renglones for each row execute function trg_redirigir_producto();

create or replace view v_nombres_productos with (security_invoker = true) as
select np.id, np.nombre, np.producto_id, np.articulo_id,
       case when np.producto_id is not null then 'prod:' || np.producto_id else 'art:' || np.articulo_id end as clave,
       coalesce(p.nombre, a.nombre) as nombre_catalogo, np.creado_en
from nombres_productos np left join productos_compra p on p.id = np.producto_id left join articulos a on a.id = np.articulo_id;

do $$ begin
  revoke execute on function agregar_nombre_producto(text, text), quitar_nombre_producto(bigint), relacionar_producto_compra(bigint, text),
    nombre_producto_libre(text, bigint, bigint) from anon;
end $$;
