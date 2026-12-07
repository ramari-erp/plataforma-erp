-- =====================================================================
-- 0033_curvas_estandar_aves.sql — Curvas estándar de las líneas (Bovans White, Hy-Line W-80) y comparación real vs estándar.
--
--   · curvas_estandar_aves: por línea y semana de edad (18–100): % postura, peso del huevo, consumo, mortalidad acumulada
--     (datos en supabase/datos/0005_curvas_estandar_aves.sql, sacados de las guías en docs/aves/).
--   · v_aves_semana_parvada: postura y peso reales de cada parvada por semana de edad contra su curva (% del estándar).
--   · kg_esperados_curva(): kg de huevo que le quedan a cada ave desde una fecha hasta la semana de desecho, según la curva
--     multiplicada por el desempeño real de la granja (su curva siempre está por debajo del estándar). Es el divisor de la
--     depreciación: (valor por ave − desecho) ÷ kg que le quedan. Después de la semana 100 se usa la semana 100.
--   · parvadas.semana_desecho (100 por omisión). guardar_parvada y trasladar_parvada calculan kg_huevo_ave con la curva
--     cuando no se escribe a mano.
-- =====================================================================

create table curvas_estandar_aves (
  linea                text not null,
  semana               int not null check (semana between 1 and 130),
  postura_min          numeric(5,2),
  postura_max          numeric(5,2),
  postura_pct          numeric(5,2) not null,       -- ave-día; Hy-Line: punto medio del rango
  peso_huevo_g         numeric(5,2),
  consumo_g            numeric(6,1),
  mortalidad_acum_pct  numeric(5,2),
  primary key (linea, semana)
);
alter table curvas_estandar_aves enable row level security;
create policy leer on curvas_estandar_aves for select to authenticated using (puede_ver('aves'));
create policy borrar on curvas_estandar_aves for delete to authenticated using (es_admin());

-- Curva que corresponde a la línea escrita en la parvada.
create or replace function curva_linea(p_linea text) returns text
language sql immutable as $$
  select case when p_linea ilike '%bovans%' then 'Bovans White'
              when p_linea ilike '%hy%line%' or p_linea ilike '%w%80%' then 'Hy-Line W-80' end;
$$;

alter table parvadas add column if not exists semana_desecho int not null default 100 check (semana_desecho between 30 and 130);

-- Real contra estándar por parvada y semana de edad.
create or replace view v_aves_semana_parvada with (security_invoker = true) as
with dia as (
  select d.lote_id, d.fecha, sum(d.huevos) as huevos, sum(d.aves) as aves, sum(d.mortalidad) as mortalidad,
         sum(d.kg_huevo) as kg_huevo, sum(d.huevos) filter (where d.peso_huevo_g is not null) as huevos_pesados
  from v_aves_diario d where d.lote_id is not null group by d.lote_id, d.fecha
), sem as (
  select x.lote_id, floor((x.fecha - p.fecha_nacimiento) / 7.0)::int as semana, min(x.fecha) as desde, max(x.fecha) as hasta,
         -- días con postura menor a 20 % se toman como captura incompleta y no entran a la comparación
         count(*) filter (where x.huevos > 0.2 * x.aves) as dias, sum(x.huevos) filter (where x.huevos > 0.2 * x.aves) as huevos,
         sum(x.aves) filter (where x.huevos > 0.2 * x.aves) as ave_dias, sum(x.mortalidad) as mortalidad, sum(x.kg_huevo) as kg_huevo,
         sum(x.huevos_pesados) as huevos_pesados
  from dia x join parvadas p on p.lote_id = x.lote_id
  where p.fecha_nacimiento is not null
  group by x.lote_id, 2
)
select s.lote_id, l.codigo as parvada, l.granja_id, g.nombre as granja, curva_linea(p.linea_genetica) as curva, s.semana, s.desde, s.hasta,
       s.dias, s.huevos, s.mortalidad, s.kg_huevo,
       case when s.ave_dias > 0 then round(100.0 * s.huevos / s.ave_dias, 2) end as postura_real,
       c.postura_pct as postura_estandar, c.postura_min, c.postura_max,
       case when s.huevos_pesados > 0 then round(1000 * s.kg_huevo / s.huevos_pesados, 2) end as peso_real,
       c.peso_huevo_g as peso_estandar,
       case when s.ave_dias > 0 and c.postura_pct > 0 then round(100.0 * (100.0 * s.huevos / s.ave_dias) / c.postura_pct, 1) end as pct_estandar
from sem s join lotes l on l.id = s.lote_id join parvadas p on p.lote_id = s.lote_id
left join granjas g on g.id = l.granja_id
left join curvas_estandar_aves c on c.linea = curva_linea(p.linea_genetica) and c.semana = least(s.semana, 100);

-- Desempeño real (% del estándar en postura) de las últimas 8 semanas con datos de una parvada; sin datos, el de todas.
create or replace function desempeno_parvada(p_lote bigint) returns numeric
language sql stable security definer set search_path = public as $$
  with ult as (
    select pct_estandar, dias from v_aves_semana_parvada where lote_id = p_lote and pct_estandar is not null and dias >= 3
    order by semana desc limit 8
  ), todas as (
    select pct_estandar, dias from v_aves_semana_parvada w where pct_estandar is not null and dias >= 3
      and semana >= (select max(semana) - 7 from v_aves_semana_parvada x where x.lote_id = w.lote_id)
  )
  select round(coalesce((select sum(pct_estandar * dias) / nullif(sum(dias), 0) from ult),
                        (select sum(pct_estandar * dias) / nullif(sum(dias), 0) from todas)), 1);
$$;

-- Kg de huevo que le quedan a cada ave desde p_desde hasta la semana de desecho (curva × desempeño %).
create or replace function kg_esperados_curva(p_lote bigint, p_desde date, p_semana_desecho int default null, p_desempeno numeric default null)
returns numeric
language plpgsql stable security definer set search_path = public as $$
declare v_p parvadas; v_curva text; v_edad numeric; v_fin int; v_kg numeric := 0; v_des numeric; w int; v_c curvas_estandar_aves;
begin
  select * into v_p from parvadas where lote_id = p_lote;
  v_curva := curva_linea(v_p.linea_genetica);
  if v_curva is null or v_p.fecha_nacimiento is null or p_desde is null then return null; end if;
  v_fin := coalesce(p_semana_desecho, v_p.semana_desecho, 100);
  v_edad := (p_desde - v_p.fecha_nacimiento) / 7.0;           -- semanas con fracción
  v_des := coalesce(p_desempeno, desempeno_parvada(p_lote), 85) / 100.0;
  for w in floor(v_edad)::int .. v_fin - 1 loop
    select * into v_c from curvas_estandar_aves where linea = v_curva and semana = greatest(18, least(w, 100));
    if w < 18 then continue; end if;
    v_kg := v_kg + v_c.postura_pct / 100.0 * v_c.peso_huevo_g * 7 / 1000.0
                 * case when w = floor(v_edad) then 1 - (v_edad - floor(v_edad)) else 1 end;
  end loop;
  return case when v_kg > 0.05 then round(v_kg * v_des, 2) end;
end $$;

create or replace view v_parvadas with (security_invoker = true) as
select l.id as lote_id, l.codigo, l.granja_id, g.nombre as granja, l.fecha_inicio, l.fecha_cierre,
       p.linea_genetica, p.fecha_nacimiento,
       case when p.fecha_nacimiento is not null then floor((current_date - p.fecha_nacimiento) / 7.0)::int end as edad_semanas,
       p.etapa, p.granja_crianza_id, gc.nombre as granja_crianza, p.aves_recibidas, p.costo_compra, p.fecha_traslado,
       p.costo_ave_inicio, p.fecha_valor, p.valor_desecho_ave, p.kg_huevo_ave,
       case when p.costo_ave_inicio is not null then round((p.costo_ave_inicio - p.valor_desecho_ave) / p.kg_huevo_ave, 4) end as depreciacion_kg,
       aves_lote(l.id, current_date) as aves,
       (select string_agg(c.nombre, ', ' order by c.orden) from caseta_lotes cl join casetas c on c.id = cl.caseta_id
         where cl.lote_id = l.id and cl.desde <= current_date and (cl.hasta is null or cl.hasta >= current_date)) as casetas,
       p.notas,
       p.semana_desecho, curva_linea(p.linea_genetica) as curva, desempeno_parvada(l.id) as desempeno_pct
from lotes l join parvadas p on p.lote_id = l.id
left join granjas g on g.id = l.granja_id left join granjas gc on gc.id = p.granja_crianza_id
where l.area = 'aves';

-- Datos de la parvada. kg_huevo_ave vacío = se calcula con la curva desde la fecha del valor.
create or replace function guardar_parvada(p_lote bigint, p jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare v_valor date;
begin
  if not aves_capturar((select granja_id from lotes where id = p_lote)) then raise exception 'No tienes permiso'; end if;
  update lotes set codigo = coalesce(upper(nullif(trim(p->>'codigo'), '')), codigo) where id = p_lote;
  update parvadas set linea_genetica = nullif(trim(p->>'linea_genetica'), ''), fecha_nacimiento = nullif(p->>'fecha_nacimiento', '')::date,
         costo_ave_inicio = nullif(p->>'costo_ave_inicio', '')::numeric,
         fecha_valor = case when nullif(p->>'costo_ave_inicio', '') is null then null
                            else coalesce(nullif(p->>'fecha_valor', '')::date, fecha_valor, fecha_traslado, current_date) end,
         valor_desecho_ave = coalesce(nullif(p->>'valor_desecho_ave', '')::numeric, valor_desecho_ave),
         semana_desecho = coalesce(nullif(p->>'semana_desecho', '')::int, semana_desecho),
         costo_compra = case when p ? 'costo_compra' then nullif(p->>'costo_compra', '')::numeric else costo_compra end,
         notas = nullif(trim(p->>'notas'), '')
   where lote_id = p_lote
   returning fecha_valor into v_valor;
  update parvadas set kg_huevo_ave = coalesce(nullif(p->>'kg_huevo_ave', '')::numeric,
                                              kg_esperados_curva(p_lote, coalesce(v_valor, fecha_traslado, current_date)), kg_huevo_ave)
   where lote_id = p_lote;
end $$;

-- Al trasladar a postura también se calcula con la curva cuántos kg de huevo pondrá cada ave hasta su desecho.
create or replace function fijar_kg_curva_traslado() returns trigger
language plpgsql security definer set search_path = public as $$
declare v numeric;
begin
  if new.etapa = 'postura' and old.etapa = 'crianza' then
    v := kg_esperados_curva(new.lote_id, coalesce(new.fecha_valor, new.fecha_traslado, current_date), new.semana_desecho);
    if v is not null then new.kg_huevo_ave := v; end if;
  end if;
  return new;
end $$;
drop trigger if exists kg_curva_traslado on parvadas;
create trigger kg_curva_traslado before update on parvadas for each row execute function fijar_kg_curva_traslado();

revoke execute on function desempeno_parvada(bigint), kg_esperados_curva(bigint, date, int, numeric), guardar_parvada(bigint, jsonb) from anon;
