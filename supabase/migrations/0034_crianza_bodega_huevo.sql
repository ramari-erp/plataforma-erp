-- =====================================================================
-- 0034_crianza_bodega_huevo.sql — Crianza (peso del ave y alimento en tolvas) y bodega de huevo.
--
--   · aves_diario.peso_ave_g: peso promedio del ave (crianza y postura), contra el peso corporal de la curva de su línea
--     (curvas_estandar_aves gana peso_ave_min/max/g y las semanas 1–17 de crianza; datos en datos/0007).
--   · lecturas_tolvas: kg de alimento en tolvas por día (por caseta o la granja completa). Consumo estimado =
--     lo de ayer + lo que llegó de planta − lo de hoy (tolvas_aves()).
--   · Bodega de huevo: conteo físico diario por granja y calidad (bodega_huevo_conteos, en piezas; caja = 360, cono = 30).
--     bodega_huevo(granja, desde, hasta) junta por día y calidad lo producido, lo vendido (ventas de huevo con esa granja,
--     cajas × 360) y lo contado; la pantalla calcula lo que debería quedar y la diferencia contra el conteo.
--     calidades_venta.calidad_bodega dice a qué calidad de producción corresponde cada calidad de venta.
-- =====================================================================

-- ---------- Peso del ave ----------
alter table aves_diario add column if not exists peso_ave_g numeric(7,1) check (peso_ave_g > 0 and peso_ave_g < 4000);

create or replace view v_aves_diario with (security_invoker = true) as
select a.id, a.fecha, a.granja_id, g.nombre as granja, a.caseta_id, c.nombre as caseta, a.lote_id, l.codigo as parvada,
       a.mortalidad, a.huevo_linea, a.huevo_sucio, a.huevo_semisucio, a.huevo_jumbo, a.huevo_roto, a.huevo_blando,
       a.huevos, round(a.huevos / 360.0, 1) as cajas, a.peso_huevo_g, a.kg_huevo,
       s.aves, case when s.aves > 0 then round(100.0 * a.huevos / s.aves, 2) end as postura_pct,
       case when s.aves + a.mortalidad > 0 then round(100.0 * a.mortalidad / (s.aves + a.mortalidad), 3) end as mortalidad_pct,
       a.notas, pf.nombre as capturado_por, a.capturado_en,
       a.peso_ave_g
from aves_diario a
join granjas g on g.id = a.granja_id
left join casetas c on c.id = a.caseta_id
left join lotes l on l.id = a.lote_id
left join perfiles pf on pf.id = a.capturado_por
left join v_aves_saldos s on s.granja_id = a.granja_id and s.caseta_id is not distinct from a.caseta_id and s.fecha = a.fecha;

create or replace view v_aves_granja_dia with (security_invoker = true) as
with ev as (
  select granja_id, fecha, sum(cantidad) as d from aves_movimientos group by 1, 2
  union all
  select granja_id, fecha, -sum(mortalidad) from aves_diario group by 1, 2
), saldo as (
  select granja_id, fecha, sum(sum(d)) over (partition by granja_id order by fecha)::int as aves from ev group by 1, 2
), dia as (
  select fecha, granja_id, count(*) as renglones, count(caseta_id) as casetas, sum(mortalidad) as mortalidad,
         sum(huevo_linea) as huevo_linea, sum(huevo_sucio) as huevo_sucio, sum(huevo_semisucio) as huevo_semisucio,
         sum(huevo_jumbo) as huevo_jumbo, sum(huevo_roto) as huevo_roto, sum(huevo_blando) as huevo_blando,
         sum(huevos) as huevos, sum(kg_huevo) as kg_huevo, sum(huevos) filter (where peso_huevo_g is not null) as huevos_pesados,
         round(avg(peso_ave_g), 1) as peso_ave_g
  from aves_diario group by fecha, granja_id
)
select d.fecha, d.granja_id, g.nombre as granja, d.renglones, d.casetas, s.aves, d.mortalidad,
       d.huevo_linea, d.huevo_sucio, d.huevo_semisucio, d.huevo_jumbo, d.huevo_roto, d.huevo_blando, d.huevos,
       round(d.huevos / 360.0, 1) as cajas, d.kg_huevo,
       case when d.huevos_pesados > 0 then round(1000 * d.kg_huevo / d.huevos_pesados, 2) end as peso_huevo_g,
       case when s.aves > 0 then round(100.0 * d.huevos / s.aves, 2) end as postura_pct,
       case when s.aves + d.mortalidad > 0 then round(100.0 * d.mortalidad / (s.aves + d.mortalidad), 3) end as mortalidad_pct,
       d.peso_ave_g
from dia d join granjas g on g.id = d.granja_id
left join saldo s on s.granja_id = d.granja_id and s.fecha = d.fecha;

alter table curvas_estandar_aves add column if not exists peso_ave_min numeric(6,1);
alter table curvas_estandar_aves add column if not exists peso_ave_max numeric(6,1);
alter table curvas_estandar_aves add column if not exists peso_ave_g numeric(6,1);

-- Registro del día (igual que 0032, más el peso del ave).
create or replace function guardar_aves_dia(p_granja bigint, p_fecha date, p_renglones jsonb) returns int
language plpgsql security definer set search_path = public as $$
declare x jsonb; v_caseta bigint; n int := 0;
begin
  if not aves_capturar(p_granja) then raise exception 'No tienes permiso para capturar aves en esta granja'; end if;
  if p_fecha is null or p_fecha > current_date then raise exception 'La fecha no puede ser futura'; end if;
  if jsonb_array_length(coalesce(p_renglones, '[]')) = 0 then raise exception 'No hay nada que guardar'; end if;
  for x in select * from jsonb_array_elements(p_renglones) loop
    v_caseta := nullif(x->>'caseta_id', '')::bigint;
    if v_caseta is not null and not exists (select 1 from casetas where id = v_caseta and granja_id = p_granja and area = 'aves') then
      raise exception 'La caseta no es de aves de esta granja';
    end if;
    if v_caseta is null and exists (select 1 from aves_diario where granja_id = p_granja and fecha = p_fecha and caseta_id is not null) then
      raise exception 'Ese día ya se capturó por caseta; corrige cada caseta';
    end if;
    if v_caseta is not null and exists (select 1 from aves_diario where granja_id = p_granja and fecha = p_fecha and caseta_id is null) then
      raise exception 'Ese día ya se capturó por granja completa; corrige ese registro';
    end if;
    insert into aves_diario (fecha, granja_id, caseta_id, mortalidad, huevo_linea, huevo_sucio, huevo_semisucio, huevo_jumbo,
                             huevo_roto, huevo_blando, peso_huevo_g, peso_ave_g, notas)
    values (p_fecha, p_granja, v_caseta, coalesce((x->>'mortalidad')::int, 0), coalesce((x->>'huevo_linea')::int, 0),
            coalesce((x->>'huevo_sucio')::int, 0), coalesce((x->>'huevo_semisucio')::int, 0), coalesce((x->>'huevo_jumbo')::int, 0),
            coalesce((x->>'huevo_roto')::int, 0), coalesce((x->>'huevo_blando')::int, 0), nullif(x->>'peso_huevo_g', '')::numeric,
            nullif(x->>'peso_ave_g', '')::numeric, nullif(trim(x->>'notas'), ''))
    on conflict (fecha, granja_id, coalesce(caseta_id, 0)) do update set
      mortalidad = excluded.mortalidad, huevo_linea = excluded.huevo_linea, huevo_sucio = excluded.huevo_sucio,
      huevo_semisucio = excluded.huevo_semisucio, huevo_jumbo = excluded.huevo_jumbo, huevo_roto = excluded.huevo_roto,
      huevo_blando = excluded.huevo_blando, peso_huevo_g = excluded.peso_huevo_g, peso_ave_g = excluded.peso_ave_g, notas = excluded.notas;
    n := n + 1;
  end loop;
  return n;
end $$;

-- ---------- Alimento en tolvas ----------
create table lecturas_tolvas (
  id             bigint generated always as identity primary key,
  fecha          date not null,
  granja_id      bigint not null references granjas (id),
  caseta_id      bigint references casetas (id),        -- null = todas las tolvas de la granja (área aves)
  kg             numeric(12,1) not null check (kg >= 0),
  pct            numeric(5,1) check (pct >= 0 and pct <= 110),
  notas          text,
  capturado_por  uuid references auth.users (id),
  capturado_en   timestamptz,
  modificado_en  timestamptz
);
create unique index lecturas_tolvas_unico on lecturas_tolvas (fecha, granja_id, coalesce(caseta_id, 0));
create trigger captura before insert or update on lecturas_tolvas for each row execute function marcar_captura();
alter table lecturas_tolvas enable row level security;
create policy leer on lecturas_tolvas for select to authenticated using (aves_ver(granja_id));
create policy borrar on lecturas_tolvas for delete to authenticated using (es_admin());

-- p_lecturas [{caseta_id (o null), kg, pct}]
create or replace function guardar_lecturas_tolvas(p_granja bigint, p_fecha date, p_lecturas jsonb) returns int
language plpgsql security definer set search_path = public as $$
declare x jsonb; n int := 0;
begin
  if not aves_capturar(p_granja) then raise exception 'No tienes permiso para capturar aves en esta granja'; end if;
  for x in select * from jsonb_array_elements(coalesce(p_lecturas, '[]')) loop
    if nullif(x->>'kg', '') is null then continue; end if;
    if nullif(x->>'caseta_id', '') is not null and not exists (select 1 from casetas where id = (x->>'caseta_id')::bigint and granja_id = p_granja) then
      raise exception 'La caseta no es de esta granja';
    end if;
    insert into lecturas_tolvas (fecha, granja_id, caseta_id, kg, pct)
    values (p_fecha, p_granja, nullif(x->>'caseta_id', '')::bigint, (x->>'kg')::numeric, nullif(x->>'pct', '')::numeric)
    on conflict (fecha, granja_id, coalesce(caseta_id, 0)) do update set kg = excluded.kg, pct = excluded.pct;
    n := n + 1;
  end loop;
  return n;
end $$;

-- Por día: alimento en tolvas de la granja, lo que llegó de planta (órdenes área aves) y el consumo estimado
-- (lo de la lectura anterior + lo que llegó − lo de hoy). Security definer: las órdenes son de planta.
create or replace function tolvas_aves(p_granja bigint, p_desde date, p_hasta date)
returns table (fecha date, kg numeric, pct numeric, lecturas bigint, kg_antes numeric, kg_llego numeric, consumo_kg numeric, dias int)
language sql stable security definer set search_path = public as $$
  with lect as (
    select l.fecha, sum(l.kg) as kg, count(*) as lecturas, round(avg(l.pct), 1) as pct
    from lecturas_tolvas l where l.granja_id = p_granja and l.fecha between p_desde - 7 and p_hasta group by l.fecha
  ), serie as (
    select x.*, lag(x.kg) over (order by x.fecha) as kg_antes, lag(x.fecha) over (order by x.fecha) as fecha_antes from lect x
  ), llego as (
    select s.fecha, coalesce((select sum(o.kg_producidos) from ordenes_produccion o where o.granja_id = p_granja and o.area = 'aves'
                                and o.fecha > s.fecha_antes and o.fecha <= s.fecha), 0) as kg
    from serie s
  )
  select s.fecha, s.kg, s.pct, s.lecturas, s.kg_antes, ll.kg, case when s.kg_antes is not null then s.kg_antes + ll.kg - s.kg end,
         (s.fecha - s.fecha_antes)::int
  from serie s join llego ll on ll.fecha = s.fecha
  where s.fecha >= p_desde and aves_ver(p_granja) order by s.fecha;
$$;

-- ---------- Bodega de huevo ----------
alter table calidades_venta add column if not exists calidad_bodega text
  check (calidad_bodega in ('huevo_linea', 'huevo_sucio', 'huevo_semisucio', 'huevo_jumbo', 'huevo_roto', 'huevo_blando'));
insert into calidades_venta (especie, nombre, orden) values ('huevo', 'Jumbo', 7), ('huevo', 'Blando', 8) on conflict do nothing;
update calidades_venta set calidad_bodega = case nombre
    when 'Línea' then 'huevo_linea' when 'Canica/Chico' then 'huevo_linea' when 'Sucio' then 'huevo_sucio'
    when 'Semisucio' then 'huevo_semisucio' when 'Jumbo' then 'huevo_jumbo' when 'Roto' then 'huevo_roto'
    when 'Líquido' then 'huevo_blando' when 'Blando' then 'huevo_blando' end
 where especie = 'huevo' and calidad_bodega is null;

create table bodega_huevo_conteos (
  id             bigint generated always as identity primary key,
  fecha          date not null,
  granja_id      bigint not null references granjas (id),
  calidad        text not null check (calidad in ('huevo_linea', 'huevo_sucio', 'huevo_semisucio', 'huevo_jumbo', 'huevo_roto', 'huevo_blando')),
  piezas         int not null check (piezas >= 0),
  notas          text,
  capturado_por  uuid references auth.users (id),
  capturado_en   timestamptz,
  modificado_en  timestamptz,
  unique (fecha, granja_id, calidad)
);
create trigger captura before insert or update on bodega_huevo_conteos for each row execute function marcar_captura();
alter table bodega_huevo_conteos enable row level security;
create policy leer on bodega_huevo_conteos for select to authenticated using (aves_ver(granja_id));
create policy borrar on bodega_huevo_conteos for delete to authenticated using (es_admin());

-- Conteo de bodega al cierre del día: p_conteos [{calidad, piezas}]
create or replace function guardar_bodega_huevo(p_granja bigint, p_fecha date, p_conteos jsonb) returns int
language plpgsql security definer set search_path = public as $$
declare x jsonb; n int := 0;
begin
  if not aves_capturar(p_granja) then raise exception 'No tienes permiso para capturar aves en esta granja'; end if;
  if p_fecha is null or p_fecha > current_date then raise exception 'La fecha no puede ser futura'; end if;
  for x in select * from jsonb_array_elements(coalesce(p_conteos, '[]')) loop
    if nullif(x->>'piezas', '') is null then continue; end if;
    insert into bodega_huevo_conteos (fecha, granja_id, calidad, piezas) values (p_fecha, p_granja, x->>'calidad', (x->>'piezas')::int)
    on conflict (fecha, granja_id, calidad) do update set piezas = excluded.piezas;
    n := n + 1;
  end loop;
  return n;
end $$;

-- Por día y calidad: producido, vendido (ventas de huevo de esa granja) y contado. Empieza en el último conteo anterior a
-- p_desde para que la pantalla pueda arrancar el cálculo. Las ventas sin calidad reconocida salen como calidad null.
create or replace function bodega_huevo(p_granja bigint, p_desde date, p_hasta date)
returns table (fecha date, calidad text, producido numeric, vendido numeric, conteo numeric)
language plpgsql stable security definer set search_path = public as $$
declare v_desde date;
begin
  if not aves_ver(p_granja) then raise exception 'No tienes permiso para ver esta granja'; end if;
  v_desde := coalesce((select max(c.fecha) from bodega_huevo_conteos c where c.granja_id = p_granja and c.fecha < p_desde), p_desde);
  return query
  with prod as (
    select a.fecha, k.calidad, sum(k.piezas)::numeric as piezas
    from aves_diario a cross join lateral (values ('huevo_linea', a.huevo_linea), ('huevo_sucio', a.huevo_sucio),
      ('huevo_semisucio', a.huevo_semisucio), ('huevo_jumbo', a.huevo_jumbo), ('huevo_roto', a.huevo_roto), ('huevo_blando', a.huevo_blando)) k(calidad, piezas)
    where a.granja_id = p_granja and a.fecha between v_desde and p_hasta group by 1, 2
  ), vend as (
    select v.fecha, cv.calidad_bodega as calidad, sum(r.cantidad * 360)::numeric as piezas
    from ventas v join venta_renglones r on r.venta_id = v.id
    left join calidades_venta cv on cv.especie = 'huevo' and cv.nombre = r.calidad
    where v.especie = 'huevo' and r.granja_id = p_granja and v.fecha between v_desde and p_hasta group by 1, 2
  ), cont as (
    select c.fecha, c.calidad, sum(c.piezas)::numeric as piezas from bodega_huevo_conteos c
    where c.granja_id = p_granja and c.fecha between v_desde and p_hasta group by 1, 2
  ), llaves as (select p.fecha, p.calidad from prod p union select v.fecha, v.calidad from vend v union select c.fecha, c.calidad from cont c)
  select l.fecha, l.calidad, coalesce(p.piezas, 0), coalesce(v.piezas, 0), c.piezas
  from llaves l left join prod p on p.fecha = l.fecha and p.calidad = l.calidad
  left join vend v on v.fecha = l.fecha and v.calidad is not distinct from l.calidad
  left join cont c on c.fecha = l.fecha and c.calidad = l.calidad
  order by 1, 2;
end $$;

revoke execute on function guardar_lecturas_tolvas(bigint, date, jsonb), tolvas_aves(bigint, date, date), guardar_bodega_huevo(bigint, date, jsonb),
  bodega_huevo(bigint, date, date) from anon;
