-- 0057: Juntar productos de compra repetidos del catálogo (el administrador, en Compras → Productos).
--  * productos_parecidos(): pares que parecen el mismo: igual sin espacios ni signos, mismas palabras en otro orden, o una letra cambiada
--    (con los MISMOS números, para no juntar "TUBO 2 PVC" con "TUBO 3 PVC"; LTS/LT, KGS/KG, PZAS/PZA cuentan igual; si solo cambia una letra
--    suelta, como "MIX PROTECTIVE C" / "G", son variantes y no se sugieren).
--  * fusionar_productos_compra(conservar, quitar[]): cada uno que se quita queda como otro nombre del que se conserva (relacionar_producto_compra:
--    sus compras se pasan y se apaga); si al que se queda le falta rubro o unidad, toma el del otro.
--  * marcar_productos_distintos(a, b): "son distintos" ya no se vuelve a sugerir.

create table if not exists productos_distintos (
  producto_a bigint not null references productos_compra (id) on delete cascade,
  producto_b bigint not null references productos_compra (id) on delete cascade,
  primary key (producto_a, producto_b),
  check (producto_a < producto_b)
);
alter table productos_distintos enable row level security;
drop policy if exists leer on productos_distintos;
create policy leer on productos_distintos for select to authenticated using (puede_ver('compras'));

create or replace function clave_producto(p text) returns text language sql immutable as $$
  select regexp_replace(regexp_replace(regexp_replace(regexp_replace(
           ' ' || regexp_replace(regexp_replace(regexp_replace(nombre_normalizado(coalesce(p, '')), '[^A-Z0-9 ]', ' ', 'g'),
                                                 '([0-9])([A-Z])', '\1 \2', 'g'), '([A-Z])([0-9])', '\1 \2', 'g') || ' ',
           ' (LTS|LITROS|LITRO|LT\.) ', ' LT ', 'g'), ' (KGS|KILOS|KILO) ', ' KG ', 'g'), ' (PZAS|PIEZAS|PIEZA|PZ) ', ' PZA ', 'g'), '\s+', ' ', 'g');
$$;

create or replace function productos_parecidos()
returns table (a_id bigint, a_nombre text, a_usos int, b_id bigint, b_nombre text, b_usos int, motivo text)
language sql stable security definer set search_path = public as $$
  with p as (
    select id, nombre, trim(clave_producto(nombre)) as k from productos_compra where activo
  ), q as (
    select id, nombre, k, replace(k, ' ', '') as ks, regexp_replace(k, '[^0-9]', '', 'g') as dig,
           (select string_agg(w, ' ' order by w) from unnest(string_to_array(k, ' ')) w) as ord
    from p where k <> ''
  ), pares as (
    select a.id as a, b.id as b,
           case when a.ks = b.ks then 'igual sin espacios ni signos'
                when a.ord = b.ord then 'mismas palabras en otro orden'
                when a.dig = b.dig and least(length(a.ks), length(b.ks)) >= 6 and abs(length(a.ks) - length(b.ks)) <= 2
                     and distancia_texto(a.ks, b.ks) <= case when least(length(a.ks), length(b.ks)) < 14 then 1 else 2 end
                     -- "MIX PROTECTIVE C" / "MIX PROTECTIVE G": solo cambia una letra o sigla suelta → son variantes, no repetidos
                     and not (coalesce((select bool_and(length(w) <= 2) from unnest(string_to_array(a.k, ' ')) w where w <> all (string_to_array(b.k, ' '))), false)
                          and coalesce((select bool_and(length(w) <= 2) from unnest(string_to_array(b.k, ' ')) w where w <> all (string_to_array(a.k, ' '))), false))
                  then 'letra cambiada'
           end as motivo
    from q a join q b on a.id < b.id and (left(a.ks, 3) = left(b.ks, 3) or a.ord = b.ord)
  )
  select a.id, a.nombre, (select count(*)::int from compra_renglones r where r.producto_id = a.id),
         b.id, b.nombre, (select count(*)::int from compra_renglones r where r.producto_id = b.id), x.motivo
  from pares x join productos_compra a on a.id = x.a join productos_compra b on b.id = x.b
  where x.motivo is not null and puede_ver('compras')
    and not exists (select 1 from productos_distintos d where d.producto_a = x.a and d.producto_b = x.b)
  order by 7, 2;
$$;

create or replace function marcar_productos_distintos(p_a bigint, p_b bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not es_admin() then raise exception 'Solo el administrador revisa productos repetidos'; end if;
  insert into productos_distintos values (least(p_a, p_b), greatest(p_a, p_b)) on conflict do nothing;
end $$;

create or replace function fusionar_productos_compra(p_conservar bigint, p_quitar bigint[]) returns int
language plpgsql security definer set search_path = public as $$
declare q bigint; n int := 0; c productos_compra; x productos_compra;
begin
  if not es_admin() then raise exception 'Solo el administrador junta productos'; end if;
  select * into c from productos_compra where id = p_conservar;
  if c.id is null or not c.activo then raise exception 'El producto que se queda no existe o está apagado'; end if;
  foreach q in array coalesce(p_quitar, '{}') loop
    if q = p_conservar then continue; end if;
    select * into x from productos_compra where id = q;
    if x.id is null then continue; end if;
    update productos_compra set rubro = coalesce(rubro, x.rubro), unidad = coalesce(unidad, x.unidad), codigo = coalesce(codigo, x.codigo)
     where id = p_conservar and (rubro is null or unidad is null or codigo is null);
    if x.codigo is not null and exists (select 1 from productos_compra where id = p_conservar and codigo = x.codigo) then
      update productos_compra set codigo = null where id = q;   -- el código pasa al que se queda
    end if;
    perform relacionar_producto_compra(q, 'prod:' || p_conservar);
    n := n + 1;
  end loop;
  return n;
end $$;

do $$ begin
  revoke execute on function productos_parecidos(), marcar_productos_distintos(bigint, bigint), fusionar_productos_compra(bigint, bigint[]) from anon;
end $$;
