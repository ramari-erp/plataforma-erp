-- =====================================================================
-- 0036_lectura_por_tolva.sql — Lectura del alimento en cada tolva, en % de su capacidad.
--
--   lecturas_tolvas.tolva_id: el registro diario captura el % de cada tolva; los kg salen de su capacidad (tolvas.capacidad_kg).
--   Una lectura por tolva y día. Al capturar por tolva se quitan las lecturas de ese día de la caseta completa o de la granja
--   completa (como las del chat), para no sumar dos veces. tolvas_aves() sigue sumando los kg del día.
-- =====================================================================

alter table lecturas_tolvas add column if not exists tolva_id bigint references tolvas (id);
drop index if exists lecturas_tolvas_unico;
create unique index lecturas_tolvas_unico on lecturas_tolvas (fecha, granja_id, coalesce(caseta_id, 0), coalesce(tolva_id, 0));

-- p_lecturas [{tolva_id, pct}] (o {caseta_id, kg, pct} como antes, sin tolva). Una lectura vacía borra la del día.
create or replace function guardar_lecturas_tolvas(p_granja bigint, p_fecha date, p_lecturas jsonb) returns int
language plpgsql security definer set search_path = public as $$
declare x jsonb; n int := 0; v_tolva tolvas; v_caseta bigint; v_kg numeric; v_pct numeric;
begin
  if not aves_capturar(p_granja) then raise exception 'No tienes permiso para capturar aves en esta granja'; end if;
  if p_fecha is null or p_fecha > current_date then raise exception 'La fecha no puede ser futura'; end if;
  for x in select * from jsonb_array_elements(coalesce(p_lecturas, '[]')) loop
    v_tolva := null;
    if nullif(x->>'tolva_id', '') is not null then
      select t.* into v_tolva from tolvas t join casetas c on c.id = t.caseta_id where t.id = (x->>'tolva_id')::bigint and c.granja_id = p_granja;
      if v_tolva.id is null then raise exception 'La tolva no es de esta granja'; end if;
      v_caseta := v_tolva.caseta_id;
    else
      v_caseta := nullif(x->>'caseta_id', '')::bigint;
      if v_caseta is not null and not exists (select 1 from casetas where id = v_caseta and granja_id = p_granja) then
        raise exception 'La caseta no es de esta granja';
      end if;
    end if;
    v_pct := nullif(x->>'pct', '')::numeric;
    v_kg := nullif(x->>'kg', '')::numeric;
    if v_tolva.id is not null and v_kg is null and v_pct is not null then v_kg := round(v_pct / 100 * v_tolva.capacidad_kg, 1); end if;
    if v_tolva.id is not null and v_pct is null and v_kg is not null then v_pct := round(100 * v_kg / v_tolva.capacidad_kg, 1); end if;
    if v_pct is not null and (v_pct < 0 or v_pct > 110) then raise exception 'El porcentaje de la tolva debe estar entre 0 y 100'; end if;
    if v_kg is null then   -- vacío: se quita la lectura de ese día
      delete from lecturas_tolvas where fecha = p_fecha and granja_id = p_granja and caseta_id is not distinct from v_caseta
        and tolva_id is not distinct from v_tolva.id;
      continue;
    end if;
    if v_tolva.id is not null then   -- ya no cuentan las lecturas del día sin tolva de esa caseta ni de la granja completa
      delete from lecturas_tolvas where fecha = p_fecha and granja_id = p_granja and tolva_id is null
        and (caseta_id = v_caseta or caseta_id is null);
    end if;
    insert into lecturas_tolvas (fecha, granja_id, caseta_id, tolva_id, kg, pct)
    values (p_fecha, p_granja, v_caseta, v_tolva.id, v_kg, v_pct)
    on conflict (fecha, granja_id, coalesce(caseta_id, 0), coalesce(tolva_id, 0)) do update set kg = excluded.kg, pct = excluded.pct;
    n := n + 1;
  end loop;
  return n;
end $$;
revoke execute on function guardar_lecturas_tolvas(bigint, date, jsonb) from anon;
