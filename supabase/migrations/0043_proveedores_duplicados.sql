-- 0043: Proveedores sin duplicados.
--  * clave_proveedor(nombre): nombre sin acentos, signos, apodos entre comillas, "(DOLARES)" ni terminación de sociedad
--    (SA DE CV, S DE RL DE CV, SPR DE RL, SAPI…). "LABORATORIOS ECOZOO" y "LABORATORIOS ECOZOO SA DE CV" tienen la misma clave.
--  * No se puede dar de alta (ni renombrar) un proveedor con la clave de otro: avisa cuál ya existe. proveedor_de() lo encuentra.
--  * fusionar_proveedores(conservar, quitar[]): pasa compras, pagos, facturas, llegadas, contratos y entradas del almacén al
--    que se conserva y borra los demás (solo administrador). fusionar_proveedores_iguales() junta todos los de clave igual.
--  * proveedores_parecidos(): parejas que parecen el mismo (letra cambiada "MILTIMERCADO", uno contenido en otro) para que el
--    administrador decida en Compras y pagos → Proveedores; "no son el mismo" se recuerda en proveedores_distintos.

create or replace function clave_proveedor(p text) returns text
language plpgsql immutable as $$
declare s text := upper(coalesce(p, '')); v text;
begin
  s := translate(s, 'ÁÉÍÓÚÜÑÀÈÌÒÙÂÊÎÔÛÄËÏÖ', 'AEIOUUNAEIOUAEIOUAEIO');
  s := regexp_replace(s, '"[^"]*"?', ' ', 'g');
  s := regexp_replace(s, '\((DOLARES|PESOS|USD|MXN)\)', ' ', 'g');
  s := btrim(regexp_replace(regexp_replace(s, '[^A-Z0-9 ]', ' ', 'g'), '\s+', ' ', 'g'));
  for i in 1..3 loop
    v := btrim(regexp_replace(s, '\s+(S\s?A\s?P\s?I|S\s?P\s?R|S\s?A|S\s?C|A\s?C|S|DE)(\s+DE)?(\s+(R\s?L|R\s?I|C\s?V|C))*(\s+DE\s+(C\s?V|C))?$', ''));
    exit when v = s;
    s := v;
  end loop;
  return replace(s, ' ', '');
end $$;

-- Distancia de edición (letras cambiadas, de más o de menos), sin extensiones.
create or replace function distancia_texto(a text, b text) returns integer
language plpgsql immutable as $$
declare prev int[]; cur int[]; i int; j int; la int := length(a); lb int := length(b);
begin
  if la = 0 then return lb; end if;
  if lb = 0 then return la; end if;
  prev := array(select generate_series(0, lb));
  for i in 1..la loop
    cur := array[i];
    for j in 1..lb loop
      cur := cur || least(prev[j + 1] + 1, cur[j] + 1, prev[j] + case when substr(a, i, 1) = substr(b, j, 1) then 0 else 1 end);
    end loop;
    prev := cur;
  end loop;
  return prev[lb + 1];
end $$;

create table if not exists proveedores_distintos (
  proveedor_a bigint not null references proveedores (id) on delete cascade,
  proveedor_b bigint not null references proveedores (id) on delete cascade,
  primary key (proveedor_a, proveedor_b)
);
alter table proveedores_distintos enable row level security;
drop policy if exists leer on proveedores_distintos;
create policy leer on proveedores_distintos for select to authenticated using (true);

-- Usos de cada proveedor (para decidir cuál conservar)
create or replace function usos_proveedor(p_id bigint) returns integer
language sql stable security definer set search_path = public as $$
  select ((select count(*) from compras where proveedor_id = p_id) + (select count(*) from egresos where proveedor_id = p_id)
        + (select count(*) from llegadas_mp where proveedor_id = p_id) + (select count(*) from entradas_alm where proveedor_id = p_id)
        + (select count(*) from contratos_mp where proveedor_id = p_id) + (select count(*) from contratos_proveedor where proveedor_id = p_id)
        + (select count(*) from notas_entrada where proveedor_id = p_id) + (select count(*) from facturas_proveedor where proveedor_id = p_id))::int;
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
    update proveedores c set rfc = coalesce(c.rfc, x.rfc), telefono = coalesce(c.telefono, x.telefono), giro = coalesce(c.giro, x.giro),
           activo = c.activo or x.activo
      from proveedores x where c.id = p_conservar and x.id = q;
    delete from proveedores where id = q;
    n := n + 1;
  end loop;
  return n;
end $$;

-- Junta todos los proveedores con la misma clave. Se conserva el que tiene RFC, luego el de nombre más completo (con SA DE CV), luego el más usado.
create or replace function fusionar_proveedores_iguales() returns integer
language plpgsql security definer set search_path = public as $$
declare g record; n int := 0;
begin
  if auth.uid() is not null and not es_admin() then raise exception 'Solo el administrador junta proveedores'; end if;
  for g in
    select array_agg(id order by (rfc is not null) desc, length(nombre) desc, usos_proveedor(id) desc, id) as ids
    from proveedores group by clave_proveedor(nombre) having count(*) > 1
  loop
    n := n + fusionar_proveedores(g.ids[1], g.ids[2:]);
  end loop;
  return n;
end $$;

-- Parejas que parecen el mismo proveedor (para revisar). motivo: 'mismo RFC' | 'letra cambiada' | 'uno dentro de otro'.
create or replace function proveedores_parecidos()
returns table (a_id bigint, a_nombre text, a_rfc text, a_usos int, b_id bigint, b_nombre text, b_rfc text, b_usos int, motivo text)
language sql stable security definer set search_path = public as $$
  with p as (select id, nombre, rfc, clave_proveedor(nombre) as k from proveedores where activo),
  pares as (
    select a.id as a, b.id as b,
           case when a.rfc is not null and upper(a.rfc) = upper(b.rfc) then 'mismo RFC'
                when length(a.k) >= 6 and length(b.k) >= 6 and abs(length(a.k) - length(b.k)) <= 2
                     and left(a.k, 1) = left(b.k, 1) and distancia_texto(a.k, b.k) <= case when least(length(a.k), length(b.k)) < 10 then 1 else 2 end
                  then 'letra cambiada'
                when least(length(a.k), length(b.k)) >= 6 and left(a.k, 1) = left(b.k, 1)
                     and distancia_texto(case when length(a.k) < length(b.k) then a.k else b.k end,
                                         left(case when length(a.k) < length(b.k) then b.k else a.k end, least(length(a.k), length(b.k))))
                         <= case when least(length(a.k), length(b.k)) >= 10 then 1 else 0 end
                  then 'uno dentro de otro'
                when least(length(a.k), length(b.k)) >= 6
                     and (strpos(a.k, b.k) > 0 or strpos(b.k, a.k) > 0) then 'uno dentro de otro'
           end as motivo
    from p a join p b on a.id < b.id
  )
  select a.id, a.nombre, a.rfc, usos_proveedor(a.id), b.id, b.nombre, b.rfc, usos_proveedor(b.id), x.motivo
  from pares x join proveedores a on a.id = x.a join proveedores b on b.id = x.b
  where x.motivo is not null and (puede_ver('compras') or puede_ver('planta'))
    and not exists (select 1 from proveedores_distintos d where d.proveedor_a = x.a and d.proveedor_b = x.b)
  order by 9, 2;
$$;

create or replace function marcar_proveedores_distintos(p_a bigint, p_b bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not es_admin() then raise exception 'Solo el administrador revisa proveedores repetidos'; end if;
  insert into proveedores_distintos values (least(p_a, p_b), greatest(p_a, p_b)) on conflict do nothing;
end $$;

-- Corregir nombre, RFC, giro y activo (compras o planta capturan; la clave no puede chocar con otro).
create or replace function guardar_proveedor(p_id bigint, p jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not (es_admin() or puede_capturar('compras') or puede_capturar('planta')) then raise exception 'No tienes permiso'; end if;
  if p ? 'activo' and not es_admin() then raise exception 'Solo el administrador desactiva proveedores'; end if;
  update proveedores set
    nombre = case when p ? 'nombre' then regexp_replace(upper(btrim(p->>'nombre')), '\s+', ' ', 'g') else nombre end,
    rfc = case when p ? 'rfc' then upper(nullif(btrim(p->>'rfc'), '')) else rfc end,
    giro = case when p ? 'giro' then nullif(btrim(p->>'giro'), '') else giro end,
    activo = case when p ? 'activo' then (p->>'activo')::boolean else activo end
  where id = p_id;
end $$;

-- Antes de dar de alta o renombrar: que no exista otro con la misma clave.
create or replace function revisar_proveedor_repetido() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_otro text;
begin
  new.nombre := regexp_replace(upper(btrim(new.nombre)), '\s+', ' ', 'g');
  select nombre into v_otro from proveedores where id is distinct from new.id and clave_proveedor(nombre) = clave_proveedor(new.nombre) limit 1;
  if v_otro is not null then raise exception 'Ya existe el proveedor "%": elígelo de la lista', v_otro; end if;
  return new;
end $$;
drop trigger if exists proveedor_repetido on proveedores;
create trigger proveedor_repetido before insert or update of nombre on proveedores
  for each row execute function revisar_proveedor_repetido();

-- proveedor_de: igual que 0037, pero encuentra el proveedor por clave (sin SA DE CV, acentos ni signos).
create or replace function proveedor_de(p jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint := nullif(p->>'proveedor_id', '')::bigint; v_nombre text := nullif(trim(p->>'proveedor_nombre'), '');
        v_rfc text := upper(nullif(trim(p->>'proveedor_rfc'), ''));
begin
  if v_id is not null then return v_id; end if;
  if v_rfc is not null then select id into v_id from proveedores where upper(rfc) = v_rfc limit 1; end if;
  if v_id is null and v_nombre is not null then select id into v_id from proveedores where clave_proveedor(nombre) = clave_proveedor(v_nombre) limit 1; end if;
  if v_id is null then
    if v_nombre is null then raise exception 'Elige o escribe el proveedor'; end if;
    insert into proveedores (nombre, rfc) values (regexp_replace(upper(v_nombre), '\s+', ' ', 'g'), v_rfc) returning id into v_id;
  elsif v_rfc is not null then
    update proveedores set rfc = v_rfc where id = v_id and rfc is null;
  end if;
  return v_id;
end $$;

do $$ begin
  revoke execute on function fusionar_proveedores(bigint, bigint[]), fusionar_proveedores_iguales(), proveedores_parecidos(),
    marcar_proveedores_distintos(bigint, bigint), guardar_proveedor(bigint, jsonb), usos_proveedor(bigint), proveedor_de(jsonb) from anon;
end $$;

-- Junta de una vez los que ya están repetidos con la misma clave.
select fusionar_proveedores_iguales();
