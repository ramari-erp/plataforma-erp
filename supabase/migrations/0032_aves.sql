-- =====================================================================
-- 0032_aves.sql — Aves: registro diario por caseta, inventario de aves, parvadas (costo de la pollita y su
--                 depreciación por kg de huevo), consumos y gastos de la granja.
--
--   · aves_diario: un renglón por día y caseta (o por granja completa, como la historia del Excel):
--     mortalidad y huevo por calidad en PIEZAS (1 caja = 360 piezas) y peso promedio del huevo.
--   · aves_movimientos: lo que cambia el inventario además de la mortalidad: inicial, compra de pollitas,
--     traslado crianza → postura, reparto a casetas, venta de gallina (ligada a la venta) y ajuste.
--     Las aves vivas NO se capturan: = movimientos − mortalidad (por caseta, granja o parvada).
--   · parvadas (extienden `lotes` tipo 'parvada'): línea genética, nacimiento, etapa. En crianza se suma todo lo
--     que cuesta la pollita (compra, alimento, almacén, gastos, con la mortalidad absorbida); al trasladar a
--     postura queda el costo por ave, que se deprecia por kg de huevo producido hasta el valor de desecho.
--     Lo que vale una gallina que muere es "pérdida por mortalidad". Ambos son costo del huevo.
--   · Consumos: lo que la granja usa de su almacén (baja inventario y carga costo a aves) y gastos directos
--     (luz, gas, reparaciones, compras en efectivo…) en gastos_granja.
--   Permiso 'aves' (ver / capturar) y granjas asignadas (perfil_granjas).
-- =====================================================================

update modulos set activo = true, grupo = 'Aves', orden = 30, nombre = 'Aves (producción, consumos y parvadas)' where codigo = 'aves';

-- ---------- Parvadas ----------
create table parvadas (
  lote_id            bigint primary key references lotes (id) on delete cascade,
  linea_genetica     text,                                  -- Bovans, Hy-Line…
  fecha_nacimiento   date,
  etapa              text not null default 'postura' check (etapa in ('crianza', 'postura', 'cerrada')),
  granja_crianza_id  bigint references granjas (id),
  aves_recibidas     int check (aves_recibidas > 0),       -- pollitas que llegaron
  costo_compra       numeric(14,2) check (costo_compra >= 0),   -- total de la compra (hasta que exista Compras)
  fecha_traslado     date,                                  -- inicio de postura
  costo_ave_inicio   numeric(12,4) check (costo_ave_inicio >= 0),  -- valor por ave al iniciar postura (o al arrancar el sistema)
  fecha_valor        date,                                  -- fecha de ese valor; la depreciación corre desde aquí
  valor_desecho_ave  numeric(10,2) not null default 5.10 check (valor_desecho_ave >= 0),
  kg_huevo_ave       numeric(8,2) not null default 25 check (kg_huevo_ave > 0),  -- kg de huevo por ave en toda la postura
  notas              text
);

-- Parvada que estaba en una caseta (o, sin caseta, la única parvada de la granja) en una fecha.
create or replace function lote_aves(p_granja bigint, p_caseta bigint, p_fecha date) returns bigint
language sql stable as $$
  select coalesce(
    case when p_caseta is not null then lote_en_caseta(p_caseta, p_fecha) end,
    (select max(l.id) from lotes l join parvadas p on p.lote_id = l.id
      where l.granja_id = p_granja and l.area = 'aves' and coalesce(l.fecha_inicio, p_fecha) <= p_fecha
        and (l.fecha_cierre is null or l.fecha_cierre >= p_fecha)
      having count(*) = 1));
$$;

-- ---------- Registro diario ----------
create table aves_diario (
  id               bigint generated always as identity primary key,
  fecha            date not null,
  granja_id        bigint not null references granjas (id),
  caseta_id        bigint references casetas (id),          -- null = granja completa (historia del Excel)
  lote_id          bigint references lotes (id),
  mortalidad       int not null default 0 check (mortalidad >= 0),
  huevo_linea      int not null default 0 check (huevo_linea >= 0),
  huevo_sucio      int not null default 0 check (huevo_sucio >= 0),
  huevo_semisucio  int not null default 0 check (huevo_semisucio >= 0),
  huevo_jumbo      int not null default 0 check (huevo_jumbo >= 0),
  huevo_roto       int not null default 0 check (huevo_roto >= 0),
  huevo_blando     int not null default 0 check (huevo_blando >= 0),
  huevos           int generated always as (huevo_linea + huevo_sucio + huevo_semisucio + huevo_jumbo + huevo_roto + huevo_blando) stored,
  peso_huevo_g     numeric(6,2) check (peso_huevo_g > 0 and peso_huevo_g < 120),
  kg_huevo         numeric(14,3) generated always as (round((huevo_linea + huevo_sucio + huevo_semisucio + huevo_jumbo + huevo_roto + huevo_blando) * peso_huevo_g / 1000, 3)) stored,
  notas            text,
  capturado_por    uuid references auth.users (id),
  capturado_en     timestamptz,
  modificado_en    timestamptz
);
create unique index aves_diario_unico on aves_diario (fecha, granja_id, coalesce(caseta_id, 0));
create index on aves_diario (lote_id, fecha);
create trigger captura before insert or update on aves_diario for each row execute function marcar_captura();

-- ---------- Movimientos de aves ----------
create table aves_movimientos (
  id             bigint generated always as identity primary key,
  fecha          date not null,
  granja_id      bigint not null references granjas (id),
  caseta_id      bigint references casetas (id),
  lote_id        bigint references lotes (id),
  tipo           text not null check (tipo in ('inicial', 'compra', 'traslado', 'reparto', 'venta', 'ajuste')),
  cantidad       int not null check (cantidad <> 0),           -- + entran, − salen
  venta_id       bigint references ventas (id) on delete set null,
  notas          text,
  capturado_por  uuid references auth.users (id),
  capturado_en   timestamptz,
  modificado_en  timestamptz
);
create index on aves_movimientos (granja_id, fecha);
create index on aves_movimientos (lote_id, fecha);
create trigger captura before insert or update on aves_movimientos for each row execute function marcar_captura();

create or replace function poner_lote_aves() returns trigger
language plpgsql as $$
begin
  if new.lote_id is null then new.lote_id := lote_aves(new.granja_id, new.caseta_id, new.fecha); end if;
  return new;
end $$;
create trigger lote before insert or update on aves_diario for each row execute function poner_lote_aves();
create trigger lote before insert or update on aves_movimientos for each row execute function poner_lote_aves();

-- ---------- Gastos directos de la granja ----------
create table gastos_granja (
  id             bigint generated always as identity primary key,
  fecha          date not null,
  granja_id      bigint not null references granjas (id),
  area           area_productiva,                      -- null = general de la granja
  caseta_id      bigint references casetas (id),
  rubro          text not null check (rubro in ('luz', 'agua', 'gas', 'combustible', 'personal', 'mantenimiento',
                   'útiles y herramientas', 'medicamento', 'vacuna', 'material veterinario', 'detergentes y desinfectantes',
                   'uniformes', 'papelería', 'empaque', 'fletes', 'laboratorio', 'renta', 'otros')),
  concepto       text not null check (length(trim(concepto)) > 0),
  cantidad       numeric(14,3),
  unidad         text,
  monto          numeric(14,2) not null check (monto > 0),
  notas          text,
  capturado_por  uuid references auth.users (id),
  capturado_en   timestamptz,
  modificado_en  timestamptz
);
create index on gastos_granja (granja_id, fecha);
create trigger captura before insert or update on gastos_granja for each row execute function marcar_captura();

-- Venta de gallina (rastro): los renglones de estos productos se ligan a una salida de aves.
alter table productos_venta add column if not exists es_ave boolean not null default false;
update productos_venta set es_ave = true where nombre ilike 'GALLINA%';

-- ---------- Seguridad: leer con permiso de aves (y granja asignada); escribir solo con las funciones ----------
create or replace function aves_ver(p_granja bigint) returns boolean
language sql stable security definer set search_path = public as $$
  select puede_ver('aves') and granja_permitida(p_granja);
$$;
create or replace function aves_capturar(p_granja bigint) returns boolean
language sql stable security definer set search_path = public as $$
  select puede_capturar('aves') and granja_permitida(p_granja);
$$;
revoke execute on function aves_ver(bigint), aves_capturar(bigint) from anon;

do $$
declare t text;
begin
  foreach t in array array['aves_diario', 'aves_movimientos', 'gastos_granja'] loop
    execute format('alter table %I enable row level security', t);
    execute format('create policy leer on %I for select to authenticated using (aves_ver(granja_id))', t);
    execute format('create policy borrar on %I for delete to authenticated using (es_admin())', t);
  end loop;
end $$;
alter table parvadas enable row level security;
create policy leer on parvadas for select to authenticated using (puede_ver('aves'));
create policy borrar on parvadas for delete to authenticated using (es_admin());

-- ---------- Vistas ----------
-- Aves vivas al cierre de cada día con movimiento, por granja y caseta (0 = granja completa).
create or replace view v_aves_saldos with (security_invoker = true) as
with ev as (
  select granja_id, coalesce(caseta_id, 0) as caseta, fecha, sum(cantidad) as d from aves_movimientos group by 1, 2, 3
  union all
  select granja_id, coalesce(caseta_id, 0), fecha, -sum(mortalidad) from aves_diario group by 1, 2, 3
)
select granja_id, nullif(caseta, 0) as caseta_id, fecha,
       sum(sum(d)) over (partition by granja_id, caseta order by fecha)::int as aves
from ev group by granja_id, caseta, fecha;

create or replace view v_aves_diario with (security_invoker = true) as
select a.id, a.fecha, a.granja_id, g.nombre as granja, a.caseta_id, c.nombre as caseta, a.lote_id, l.codigo as parvada,
       a.mortalidad, a.huevo_linea, a.huevo_sucio, a.huevo_semisucio, a.huevo_jumbo, a.huevo_roto, a.huevo_blando,
       a.huevos, round(a.huevos / 360.0, 1) as cajas, a.peso_huevo_g, a.kg_huevo,
       s.aves, case when s.aves > 0 then round(100.0 * a.huevos / s.aves, 2) end as postura_pct,
       case when s.aves + a.mortalidad > 0 then round(100.0 * a.mortalidad / (s.aves + a.mortalidad), 3) end as mortalidad_pct,
       a.notas, pf.nombre as capturado_por, a.capturado_en
from aves_diario a
join granjas g on g.id = a.granja_id
left join casetas c on c.id = a.caseta_id
left join lotes l on l.id = a.lote_id
left join perfiles pf on pf.id = a.capturado_por
left join v_aves_saldos s on s.granja_id = a.granja_id and s.caseta_id is not distinct from a.caseta_id and s.fecha = a.fecha;

-- Un renglón por granja y día: aves de toda la granja, huevo, kg, postura y peso promedio.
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
         sum(huevos) as huevos, sum(kg_huevo) as kg_huevo, sum(huevos) filter (where peso_huevo_g is not null) as huevos_pesados
  from aves_diario group by fecha, granja_id
)
select d.fecha, d.granja_id, g.nombre as granja, d.renglones, d.casetas, s.aves, d.mortalidad,
       d.huevo_linea, d.huevo_sucio, d.huevo_semisucio, d.huevo_jumbo, d.huevo_roto, d.huevo_blando, d.huevos,
       round(d.huevos / 360.0, 1) as cajas, d.kg_huevo,
       case when d.huevos_pesados > 0 then round(1000 * d.kg_huevo / d.huevos_pesados, 2) end as peso_huevo_g,
       case when s.aves > 0 then round(100.0 * d.huevos / s.aves, 2) end as postura_pct,
       case when s.aves + d.mortalidad > 0 then round(100.0 * d.mortalidad / (s.aves + d.mortalidad), 3) end as mortalidad_pct
from dia d join granjas g on g.id = d.granja_id
left join saldo s on s.granja_id = d.granja_id and s.fecha = d.fecha;

-- Aves vivas hoy por granja y caseta (último saldo).
create or replace view v_aves_inventario with (security_invoker = true) as
select distinct on (s.granja_id, s.caseta_id) s.granja_id, g.nombre as granja, s.caseta_id, c.nombre as caseta,
       s.fecha as al_dia, s.aves, lote_aves(s.granja_id, s.caseta_id, current_date) as lote_id
from v_aves_saldos s join granjas g on g.id = s.granja_id left join casetas c on c.id = s.caseta_id
order by s.granja_id, s.caseta_id, s.fecha desc;

create or replace view v_aves_movimientos with (security_invoker = true) as
select m.id, m.fecha, m.granja_id, g.nombre as granja, m.caseta_id, c.nombre as caseta, m.lote_id, l.codigo as parvada,
       m.tipo, m.cantidad, m.venta_id, m.notas, pf.nombre as capturado_por, m.capturado_en
from aves_movimientos m join granjas g on g.id = m.granja_id
left join casetas c on c.id = m.caseta_id left join lotes l on l.id = m.lote_id left join perfiles pf on pf.id = m.capturado_por;

create or replace view v_gastos_granja with (security_invoker = true) as
select x.id, x.fecha, x.granja_id, g.nombre as granja, x.area, x.caseta_id, c.nombre as caseta, x.rubro, x.concepto,
       x.cantidad, x.unidad, x.monto, x.notas, pf.nombre as capturado_por, x.capturado_en
from gastos_granja x join granjas g on g.id = x.granja_id
left join casetas c on c.id = x.caseta_id left join perfiles pf on pf.id = x.capturado_por;

-- Aves vivas de una parvada al cierre de un día.
create or replace function aves_lote(p_lote bigint, p_fecha date) returns int
language sql stable security definer set search_path = public as $$
  select (coalesce((select sum(cantidad) from aves_movimientos where lote_id = p_lote and fecha <= p_fecha), 0)
        - coalesce((select sum(mortalidad) from aves_diario where lote_id = p_lote and fecha <= p_fecha), 0))::int;
$$;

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
       p.notas
from lotes l join parvadas p on p.lote_id = l.id
left join granjas g on g.id = l.granja_id left join granjas gc on gc.id = p.granja_crianza_id
where l.area = 'aves';

-- ---------- Funciones de captura ----------
-- Registro de un día de una granja: p_renglones [{caseta_id (null = granja completa), mortalidad, huevo_linea, huevo_sucio,
-- huevo_semisucio, huevo_jumbo, huevo_roto, huevo_blando, peso_huevo_g, notas}]. Corrige si ya existía.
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
                             huevo_roto, huevo_blando, peso_huevo_g, notas)
    values (p_fecha, p_granja, v_caseta, coalesce((x->>'mortalidad')::int, 0), coalesce((x->>'huevo_linea')::int, 0),
            coalesce((x->>'huevo_sucio')::int, 0), coalesce((x->>'huevo_semisucio')::int, 0), coalesce((x->>'huevo_jumbo')::int, 0),
            coalesce((x->>'huevo_roto')::int, 0), coalesce((x->>'huevo_blando')::int, 0), nullif(x->>'peso_huevo_g', '')::numeric,
            nullif(trim(x->>'notas'), ''))
    on conflict (fecha, granja_id, coalesce(caseta_id, 0)) do update set
      mortalidad = excluded.mortalidad, huevo_linea = excluded.huevo_linea, huevo_sucio = excluded.huevo_sucio,
      huevo_semisucio = excluded.huevo_semisucio, huevo_jumbo = excluded.huevo_jumbo, huevo_roto = excluded.huevo_roto,
      huevo_blando = excluded.huevo_blando, peso_huevo_g = excluded.peso_huevo_g, notas = excluded.notas;
    n := n + 1;
  end loop;
  return n;
end $$;

-- Movimiento suelto: venta de gallina (ligada a la venta), ajuste o aves que llegan.
-- p {fecha, granja_id, caseta_id, tipo ('venta'|'ajuste'|'compra'|'inicial'), cantidad (positiva; venta resta), venta_id, lote_id, notas}
create or replace function registrar_movimiento_aves(p jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint; v_granja bigint := (p->>'granja_id')::bigint; v_tipo text := p->>'tipo'; v_cant int := (p->>'cantidad')::int;
        v_venta bigint := nullif(p->>'venta_id', '')::bigint; v_vendidas numeric; v_ligadas numeric;
begin
  if not aves_capturar(v_granja) then raise exception 'No tienes permiso para capturar aves en esta granja'; end if;
  if v_tipo not in ('venta', 'ajuste', 'compra', 'inicial') then raise exception 'Tipo de movimiento no válido'; end if;
  if coalesce(v_cant, 0) = 0 then raise exception 'Escribe cuántas aves'; end if;
  if v_tipo = 'venta' then
    v_cant := -abs(v_cant);
    if v_venta is not null then
      select coalesce(sum(r.cantidad), 0) into v_vendidas from venta_renglones r join productos_venta pv on pv.id = r.producto_id
       where r.venta_id = v_venta and pv.es_ave;
      select coalesce(-sum(cantidad), 0) into v_ligadas from aves_movimientos where venta_id = v_venta;
      if v_ligadas + abs(v_cant) > v_vendidas then
        raise exception 'La venta es de % aves y ya hay % ligadas', v_vendidas::int, v_ligadas::int;
      end if;
    end if;
  elsif v_tipo in ('compra', 'inicial') then v_cant := abs(v_cant);
  end if;
  if (p->>'tipo') = 'ajuste' and nullif(trim(p->>'notas'), '') is null then raise exception 'Escribe el motivo del ajuste'; end if;
  insert into aves_movimientos (fecha, granja_id, caseta_id, lote_id, tipo, cantidad, venta_id, notas)
  values ((p->>'fecha')::date, v_granja, nullif(p->>'caseta_id', '')::bigint, nullif(p->>'lote_id', '')::bigint, v_tipo, v_cant,
          case when v_tipo = 'venta' then v_venta end, nullif(trim(p->>'notas'), ''))
  returning id into v_id;
  return v_id;
end $$;

create or replace function eliminar_movimiento_aves(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not aves_capturar((select granja_id from aves_movimientos where id = p_id)) then raise exception 'No tienes permiso'; end if;
  if (select tipo from aves_movimientos where id = p_id) in ('traslado', 'reparto') then
    raise exception 'Los traslados y repartos solo los corrige el administrador';
  end if;
  delete from aves_movimientos where id = p_id;
end $$;

-- Ventas de gallina (productos es_ave) y cuántas aves ya se ligaron a una salida.
create or replace function ventas_aves(p_desde date default current_date - 60)
returns table (venta_id bigint, fecha date, cliente text, granja_id bigint, granja text, aves_vendidas numeric, aves_ligadas numeric)
language sql stable security definer set search_path = public as $$
  select v.id, v.fecha, c.nombre, r.granja_id, g.nombre, sum(r.cantidad),
         coalesce((select -sum(m.cantidad) from aves_movimientos m where m.venta_id = v.id), 0)
  from ventas v join venta_renglones r on r.venta_id = v.id join productos_venta pv on pv.id = r.producto_id and pv.es_ave
  left join clientes c on c.id = v.cliente_id left join granjas g on g.id = r.granja_id
  where v.fecha >= p_desde and puede_ver('aves') and (r.granja_id is null or granja_permitida(r.granja_id))
  group by v.id, v.fecha, c.nombre, r.granja_id, g.nombre
  order by v.fecha desc;
$$;

-- Reparto: la granja pasa de capturarse completa a capturarse por caseta. p_casetas [{caseta_id, aves, lote_id}].
-- Lo que había "sin caseta" sale y entra a cada caseta lo contado; la diferencia queda a la vista.
create or replace function repartir_aves_casetas(p_granja bigint, p_fecha date, p_casetas jsonb) returns int
language plpgsql security definer set search_path = public as $$
declare v_general int; v_total int; x jsonb; v_lote bigint;
begin
  if not aves_capturar(p_granja) then raise exception 'No tienes permiso para capturar aves en esta granja'; end if;
  select coalesce(sum(cantidad), 0) - coalesce((select sum(mortalidad) from aves_diario where granja_id = p_granja and caseta_id is null and fecha < p_fecha), 0)
    into v_general from aves_movimientos where granja_id = p_granja and caseta_id is null and fecha < p_fecha;
  select coalesce(sum((y->>'aves')::int), 0) into v_total from jsonb_array_elements(p_casetas) y;
  if v_total <= 0 then raise exception 'Escribe las aves de cada caseta'; end if;
  if v_general <> 0 then
    insert into aves_movimientos (fecha, granja_id, tipo, cantidad, notas)
    values (p_fecha, p_granja, 'reparto', -v_general, 'Se reparte a casetas (' || v_total || ' contadas, diferencia ' || (v_total - v_general) || ')');
  end if;
  for x in select * from jsonb_array_elements(p_casetas) loop
    if not exists (select 1 from casetas where id = (x->>'caseta_id')::bigint and granja_id = p_granja and area = 'aves') then
      raise exception 'La caseta no es de aves de esta granja';
    end if;
    v_lote := coalesce(nullif(x->>'lote_id', '')::bigint, lote_aves(p_granja, null, p_fecha));
    if v_lote is not null and lote_en_caseta((x->>'caseta_id')::bigint, p_fecha) is distinct from v_lote then
      update caseta_lotes set hasta = p_fecha - 1 where caseta_id = (x->>'caseta_id')::bigint and hasta is null and desde < p_fecha;
      insert into caseta_lotes (caseta_id, lote_id, desde) values ((x->>'caseta_id')::bigint, v_lote, p_fecha);
    end if;
    if coalesce((x->>'aves')::int, 0) > 0 then
      insert into aves_movimientos (fecha, granja_id, caseta_id, lote_id, tipo, cantidad, notas)
      values (p_fecha, p_granja, (x->>'caseta_id')::bigint, v_lote, 'reparto', (x->>'aves')::int, 'Arranque por caseta');
    end if;
  end loop;
  return v_total;
end $$;

-- Parvada nueva: pollitas que llegan a crianza (compra) o una parvada de postura que ya existe (arranque).
-- p {codigo, granja_id, etapa, fecha, linea_genetica, fecha_nacimiento, costo_compra, costo_ave_inicio, valor_desecho_ave,
--    kg_huevo_ave, notas, casetas: [{caseta_id, aves}]}  (casetas vacías o caseta null = granja completa)
create or replace function crear_parvada(p jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_lote bigint; v_granja bigint := (p->>'granja_id')::bigint; v_fecha date := coalesce((p->>'fecha')::date, current_date);
        v_etapa text := coalesce(p->>'etapa', 'crianza'); v_total int; x jsonb; v_caseta bigint;
begin
  if not aves_capturar(v_granja) then raise exception 'No tienes permiso para capturar aves en esta granja'; end if;
  if nullif(trim(p->>'codigo'), '') is null then raise exception 'Escribe el nombre de la parvada'; end if;
  if v_etapa not in ('crianza', 'postura') then raise exception 'Etapa no válida'; end if;
  select coalesce(sum((y->>'aves')::int), 0) into v_total from jsonb_array_elements(coalesce(p->'casetas', '[]')) y;
  insert into lotes (area, tipo, codigo, granja_id, fecha_inicio, notas)
  values ('aves', 'parvada', upper(trim(p->>'codigo')), v_granja, v_fecha, nullif(trim(p->>'notas'), ''))
  returning id into v_lote;
  insert into parvadas (lote_id, linea_genetica, fecha_nacimiento, etapa, granja_crianza_id, aves_recibidas, costo_compra,
                        costo_ave_inicio, fecha_valor, valor_desecho_ave, kg_huevo_ave, notas)
  values (v_lote, nullif(trim(p->>'linea_genetica'), ''), nullif(p->>'fecha_nacimiento', '')::date, v_etapa,
          case when v_etapa = 'crianza' then v_granja end, nullif(v_total, 0), nullif(p->>'costo_compra', '')::numeric,
          nullif(p->>'costo_ave_inicio', '')::numeric, case when nullif(p->>'costo_ave_inicio', '') is not null then v_fecha end,
          coalesce(nullif(p->>'valor_desecho_ave', '')::numeric, 5.10), coalesce(nullif(p->>'kg_huevo_ave', '')::numeric, 25),
          nullif(trim(p->>'notas'), ''));
  for x in select * from jsonb_array_elements(coalesce(p->'casetas', '[]')) loop
    v_caseta := nullif(x->>'caseta_id', '')::bigint;
    if v_caseta is not null then
      if not exists (select 1 from casetas where id = v_caseta and granja_id = v_granja and area = 'aves') then
        raise exception 'La caseta no es de aves de esta granja';
      end if;
      update caseta_lotes set hasta = v_fecha - 1 where caseta_id = v_caseta and hasta is null and desde < v_fecha;
      insert into caseta_lotes (caseta_id, lote_id, desde) values (v_caseta, v_lote, v_fecha);
    end if;
    if coalesce((x->>'aves')::int, 0) > 0 then
      insert into aves_movimientos (fecha, granja_id, caseta_id, lote_id, tipo, cantidad, notas)
      values (v_fecha, v_granja, v_caseta, v_lote, case when v_etapa = 'crianza' then 'compra' else 'inicial' end, (x->>'aves')::int,
              case when v_etapa = 'crianza' then 'Llegada de pollita' else 'Arranque de parvada' end);
    end if;
  end loop;
  return v_lote;
end $$;

-- Datos de la parvada (línea, nacimiento, valor por ave, desecho, kg esperados, notas).
create or replace function guardar_parvada(p_lote bigint, p jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not aves_capturar((select granja_id from lotes where id = p_lote)) then raise exception 'No tienes permiso'; end if;
  update lotes set codigo = coalesce(upper(nullif(trim(p->>'codigo'), '')), codigo) where id = p_lote;
  update parvadas set linea_genetica = nullif(trim(p->>'linea_genetica'), ''), fecha_nacimiento = nullif(p->>'fecha_nacimiento', '')::date,
         costo_ave_inicio = nullif(p->>'costo_ave_inicio', '')::numeric,
         fecha_valor = case when nullif(p->>'costo_ave_inicio', '') is null then null
                            else coalesce(nullif(p->>'fecha_valor', '')::date, fecha_valor, fecha_traslado, current_date) end,
         valor_desecho_ave = coalesce(nullif(p->>'valor_desecho_ave', '')::numeric, valor_desecho_ave),
         kg_huevo_ave = coalesce(nullif(p->>'kg_huevo_ave', '')::numeric, kg_huevo_ave),
         costo_compra = case when p ? 'costo_compra' then nullif(p->>'costo_compra', '')::numeric else costo_compra end,
         notas = nullif(trim(p->>'notas'), '')
   where lote_id = p_lote;
end $$;

-- Costo de la crianza de una parvada por rubro: compra de pollita, alimento (órdenes a la granja de crianza, área aves),
-- almacén (lo cargado a aves de esa granja) y gastos directos. Si hay varias parvadas en crianza en la granja a la vez,
-- lo de cada día se reparte en proporción a las pollitas recibidas.
create or replace function costo_crianza(p_lote bigint)
returns table (rubro text, importe numeric, movimientos bigint)
language plpgsql stable security definer set search_path = public as $$
declare v_g bigint; v_desde date; v_hasta date;
begin
  if not puede_ver('aves') then raise exception 'No tienes permiso para ver aves'; end if;
  select p.granja_crianza_id, l.fecha_inicio, coalesce(p.fecha_traslado - 1, current_date) into v_g, v_desde, v_hasta
  from parvadas p join lotes l on l.id = p.lote_id where p.lote_id = p_lote;
  if v_g is null then return; end if;
  return query
  with parte as (   -- fracción del costo de cada día que toca a esta parvada
    select d::date as fecha,
           (select pr.aves_recibidas from parvadas pr where pr.lote_id = p_lote)::numeric
           / nullif((select sum(pr.aves_recibidas) from parvadas pr join lotes l on l.id = pr.lote_id
                      where pr.granja_crianza_id = v_g and l.fecha_inicio <= d::date and coalesce(pr.fecha_traslado - 1, current_date) >= d::date), 0) as f
    from generate_series(v_desde, v_hasta, interval '1 day') d
  ), cargos as (
    select 'compra de pollita'::text as r, coalesce((select costo_compra from parvadas where lote_id = p_lote), 0) as imp, 1::bigint as n
    union all
    select 'alimento', o.costo_mp * pt.f, 1 from v_ordenes o join parte pt on pt.fecha = o.fecha
     where o.granja_id = v_g and o.area = 'aves'
    union all
    select rubro_costo(a.categoria), -m.cantidad * coalesce(m.costo_unitario, 0) * pt.f, 1
      from movimientos_alm m join articulos a on a.id = m.articulo_id join parte pt on pt.fecha = m.fecha
     where m.tipo = 'salida' and m.granja_id = v_g and m.area = 'aves'
    union all
    select x.rubro, x.monto * pt.f, 1 from gastos_granja x join parte pt on pt.fecha = x.fecha
     where x.granja_id = v_g and x.area = 'aves'
  )
  select c.r, round(sum(c.imp), 2), count(*) from cargos c where c.imp <> 0 group by c.r order by 2 desc;
end $$;

-- Traslado de crianza a postura: vacía la crianza, entra a las casetas de postura, fija el costo por ave
-- (costo de crianza ÷ aves que llegan, o el que se indique) y desde ahí se deprecia por kg de huevo.
-- p_casetas [{caseta_id, aves}] de la granja destino.
create or replace function trasladar_parvada(p_lote bigint, p_fecha date, p_destino bigint, p_casetas jsonb, p_costo_ave numeric default null)
returns numeric
language plpgsql security definer set search_path = public as $$
declare v_origen bigint; v_llegan int; v_costo numeric; x jsonb; r record;
begin
  select l.granja_id into v_origen from lotes l join parvadas p on p.lote_id = l.id where l.id = p_lote and p.etapa = 'crianza';
  if v_origen is null then raise exception 'La parvada no está en crianza'; end if;
  if not (aves_capturar(v_origen) and aves_capturar(p_destino)) then raise exception 'No tienes permiso para trasladar entre estas granjas'; end if;
  select coalesce(sum((y->>'aves')::int), 0) into v_llegan from jsonb_array_elements(p_casetas) y;
  if v_llegan <= 0 then raise exception 'Escribe cuántas aves entran a cada caseta'; end if;
  -- Se vacía la crianza (cada caseta o la granja completa con lo que tenga de esta parvada)
  for r in select caseta_id, sum(n)::int as vivas from (
      select caseta_id, cantidad as n from aves_movimientos where lote_id = p_lote and fecha < p_fecha
      union all select caseta_id, -mortalidad from aves_diario where lote_id = p_lote and fecha < p_fecha) t
    group by caseta_id having sum(n) <> 0 loop
    insert into aves_movimientos (fecha, granja_id, caseta_id, lote_id, tipo, cantidad, notas)
    values (p_fecha, v_origen, r.caseta_id, p_lote, 'traslado', -r.vivas, 'Traslado a postura');
  end loop;
  update caseta_lotes set hasta = p_fecha - 1 where lote_id = p_lote and hasta is null;
  for x in select * from jsonb_array_elements(p_casetas) loop
    if not exists (select 1 from casetas where id = (x->>'caseta_id')::bigint and granja_id = p_destino and area = 'aves') then
      raise exception 'La caseta no es de aves de la granja destino';
    end if;
    update caseta_lotes set hasta = p_fecha - 1 where caseta_id = (x->>'caseta_id')::bigint and hasta is null and desde < p_fecha;
    insert into caseta_lotes (caseta_id, lote_id, desde) values ((x->>'caseta_id')::bigint, p_lote, p_fecha);
    if coalesce((x->>'aves')::int, 0) > 0 then
      insert into aves_movimientos (fecha, granja_id, caseta_id, lote_id, tipo, cantidad, notas)
      values (p_fecha, p_destino, (x->>'caseta_id')::bigint, p_lote, 'traslado', (x->>'aves')::int, 'Llega de crianza');
    end if;
  end loop;
  update parvadas set fecha_traslado = p_fecha where lote_id = p_lote;   -- cierra el periodo de crianza para el costo
  v_costo := coalesce(p_costo_ave, round((select sum(importe) from costo_crianza(p_lote)) / v_llegan, 4));
  update parvadas set etapa = 'postura', costo_ave_inicio = v_costo, fecha_valor = p_fecha where lote_id = p_lote;
  update lotes set granja_id = p_destino where id = p_lote;
  return v_costo;
end $$;

-- Depreciación de una parvada en postura, día por día: el valor por ave baja (costo − desecho) ÷ kg esperados por cada
-- kg de huevo que pone cada ave, sin bajar del desecho. Depreciación del día = aves × lo que bajó; pérdida por
-- mortalidad = aves muertas × su valor.
create or replace function depreciacion_parvada(p_lote bigint, p_hasta date default current_date)
returns table (fecha date, aves int, kg_huevo numeric, valor_ave numeric, depreciacion numeric, perdida_mortalidad numeric)
language plpgsql stable security definer set search_path = public as $$
declare v_p parvadas;
begin
  if not puede_ver('aves') then raise exception 'No tienes permiso para ver aves'; end if;
  select * into v_p from parvadas where lote_id = p_lote;
  if v_p.costo_ave_inicio is null or v_p.fecha_valor is null then return; end if;
  return query
  with dias as (select d::date as f from generate_series(v_p.fecha_valor, p_hasta, interval '1 day') d),
  ev as (
    select m.fecha as f, sum(m.cantidad) as d, 0::bigint as muertas, 0::numeric as kg from aves_movimientos m where m.lote_id = p_lote group by m.fecha
    union all
    select a.fecha, -sum(a.mortalidad), sum(a.mortalidad), coalesce(sum(a.kg_huevo), 0) from aves_diario a where a.lote_id = p_lote group by a.fecha
  ),
  base as (
    select dd.f, (select coalesce(sum(e.d), 0) from ev e where e.f <= dd.f)::int as av,
           coalesce((select sum(e.kg) from ev e where e.f = dd.f), 0) as kg, coalesce((select sum(e.muertas) from ev e where e.f = dd.f), 0) as muertas
    from dias dd
  ),
  acum as (select b.*, sum(case when b.av > 0 then b.kg / b.av else 0 end) over (order by b.f) as kg_ave from base b),
  val as (select a.*, greatest(v_p.valor_desecho_ave,
                   v_p.costo_ave_inicio - (v_p.costo_ave_inicio - v_p.valor_desecho_ave) / v_p.kg_huevo_ave * a.kg_ave) as v from acum a)
  select x.f, x.av, round(x.kg, 2), round(x.v, 4),
         round(x.av * (lag(x.v, 1, v_p.costo_ave_inicio) over (order by x.f) - x.v), 2),
         round(x.muertas * lag(x.v, 1, v_p.costo_ave_inicio) over (order by x.f), 2)
  from val x order by x.f;
end $$;

-- Depreciación y pérdida por mortalidad por granja en un periodo (para la tabla de costos del huevo).
create or replace function depreciacion_aves(p_desde date, p_hasta date)
returns table (granja_id bigint, granja text, lote_id bigint, parvada text, kg_huevo numeric, depreciacion numeric,
               perdida_mortalidad numeric, valor_ave numeric, aves int)
language sql stable security definer set search_path = public as $$
  select l.granja_id, g.nombre, l.id, l.codigo, sum(d.kg_huevo), sum(d.depreciacion), sum(d.perdida_mortalidad),
         (array_agg(d.valor_ave order by d.fecha desc))[1], (array_agg(d.aves order by d.fecha desc))[1]
  from lotes l join parvadas p on p.lote_id = l.id join granjas g on g.id = l.granja_id
  cross join lateral depreciacion_parvada(l.id, p_hasta) d
  where p.etapa <> 'crianza' and d.fecha between p_desde and p_hasta and aves_ver(l.granja_id)
  group by l.granja_id, g.nombre, l.id, l.codigo order by g.nombre, l.codigo;
$$;

-- ---------- Consumos de la granja (de su almacén) y gastos ----------
-- Lo que hay en los almacenes de la granja (general y de aves) para elegir qué se usó.
create or replace function existencias_aves(p_granja bigint)
returns table (almacen_id bigint, almacen text, articulo_id bigint, articulo text, unidad text, categoria text,
               existencia numeric, costo_promedio numeric)
language sql stable security definer set search_path = public as $$
  select al.id, al.nombre, a.id, a.nombre, a.unidad, a.categoria, s.existencia, s.costo_promedio
  from almacenes al join saldos_alm s on s.almacen_id = al.id join articulos a on a.id = s.articulo_id
  where al.granja_id = p_granja and (al.area is null or al.area = 'aves') and al.activo and aves_ver(p_granja)
    and s.existencia > 0
  order by a.nombre, al.area nulls last;
$$;

-- Consumo del día: sale del almacén de la granja y se carga a aves. p_renglones [{articulo_id, cantidad}].
create or replace function registrar_consumo_aves(p_granja bigint, p_almacen bigint, p_fecha date, p_renglones jsonb, p_notas text default null)
returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint;
begin
  if not aves_capturar(p_granja) then raise exception 'No tienes permiso para capturar aves en esta granja'; end if;
  if not exists (select 1 from almacenes where id = p_almacen and granja_id = p_granja and (area is null or area = 'aves')) then
    raise exception 'Ese almacén no es de esta granja';
  end if;
  if jsonb_array_length(coalesce(p_renglones, '[]')) = 0 then raise exception 'Elige al menos un artículo'; end if;
  insert into salidas_alm (fecha, almacen_id, granja_id, area, recibe, notas)
  values (coalesce(p_fecha, current_date), p_almacen, p_granja, 'aves', 'Consumo de granja', nullif(trim(p_notas), ''))
  returning id into v_id;
  insert into salida_alm_renglones (salida_id, articulo_id, cantidad)
  select v_id, (x->>'articulo_id')::bigint, (x->>'cantidad')::numeric from jsonb_array_elements(p_renglones) x;
  perform sincronizar_alm('salida', v_id);
  return v_id;
end $$;

create or replace function eliminar_consumo_aves(p_salida bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from salidas_alm where id = p_salida and recibe = 'Consumo de granja' and area = 'aves' and aves_capturar(granja_id)) then
    raise exception 'No tienes permiso para quitar este consumo';
  end if;
  delete from salida_alm_renglones where salida_id = p_salida;
  delete from salidas_alm where id = p_salida;   -- el trigger quita sus movimientos y recalcula
end $$;

-- p {fecha, granja_id, area, caseta_id, rubro, concepto, cantidad, unidad, monto, notas}
create or replace function guardar_gasto_granja(p jsonb, p_id bigint default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint; v_granja bigint := (p->>'granja_id')::bigint;
begin
  if not aves_capturar(v_granja) then raise exception 'No tienes permiso para capturar gastos en esta granja'; end if;
  if p_id is not null and not aves_capturar((select granja_id from gastos_granja where id = p_id)) then raise exception 'No tienes permiso'; end if;
  if p_id is null then
    insert into gastos_granja (fecha, granja_id, area, caseta_id, rubro, concepto, cantidad, unidad, monto, notas)
    values ((p->>'fecha')::date, v_granja, coalesce(nullif(p->>'area', '')::area_productiva, 'aves'), nullif(p->>'caseta_id', '')::bigint,
            p->>'rubro', trim(p->>'concepto'), nullif(p->>'cantidad', '')::numeric, nullif(trim(p->>'unidad'), ''),
            (p->>'monto')::numeric, nullif(trim(p->>'notas'), ''))
    returning id into v_id;
  else
    update gastos_granja set fecha = (p->>'fecha')::date, granja_id = v_granja,
           area = coalesce(nullif(p->>'area', '')::area_productiva, 'aves'), caseta_id = nullif(p->>'caseta_id', '')::bigint,
           rubro = p->>'rubro', concepto = trim(p->>'concepto'), cantidad = nullif(p->>'cantidad', '')::numeric,
           unidad = nullif(trim(p->>'unidad'), ''), monto = (p->>'monto')::numeric, notas = nullif(trim(p->>'notas'), '')
     where id = p_id returning id into v_id;
  end if;
  return v_id;
end $$;

create or replace function eliminar_gasto_granja(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not aves_capturar((select granja_id from gastos_granja where id = p_id)) then raise exception 'No tienes permiso'; end if;
  delete from gastos_granja where id = p_id;
end $$;

-- Consumos y gastos de aves de una granja en un periodo (lo que se usó del almacén + gastos directos).
create or replace function consumos_aves(p_granja bigint, p_desde date, p_hasta date)
returns table (fecha date, tipo text, id bigint, rubro text, concepto text, cantidad numeric, unidad text, importe numeric,
               sin_costo boolean, detalle text, capturado_por text, se_puede_quitar boolean)
language sql stable security definer set search_path = public as $$
  select m.fecha, 'almacen'::text, m.origen_id, rubro_costo(a.categoria), a.nombre, -m.cantidad, a.unidad,
         round(-m.cantidad * coalesce(m.costo_unitario, 0), 2), m.costo_unitario is null,
         case m.origen when 'pedido' then 'Pedido #' || m.origen_id || ' · ' || al.nombre else 'De ' || al.nombre end,
         pf.nombre, (m.origen = 'salida' and s.recibe = 'Consumo de granja')
  from movimientos_alm m join articulos a on a.id = m.articulo_id join almacenes al on al.id = m.almacen_id
  left join salidas_alm s on m.origen = 'salida' and s.id = m.origen_id left join perfiles pf on pf.id = s.capturado_por
  where m.tipo = 'salida' and m.granja_id = p_granja and m.area = 'aves' and m.fecha between p_desde and p_hasta
    and al.granja_id = p_granja and aves_ver(p_granja)
  union all
  select x.fecha, 'gasto', x.id, x.rubro, x.concepto, x.cantidad, x.unidad, x.monto, false,
         coalesce(c.nombre, 'Gasto directo') || coalesce(' · ' || x.notas, ''), pf.nombre, true
  from gastos_granja x left join casetas c on c.id = x.caseta_id left join perfiles pf on pf.id = x.capturado_por
  where x.granja_id = p_granja and x.area = 'aves' and x.fecha between p_desde and p_hasta and aves_ver(p_granja)
  order by 1 desc, 2, 5;
$$;

-- Alimento que salió de planta a las granjas de aves, por día (órdenes con granja destino y área aves).
create or replace function alimento_aves(p_desde date, p_hasta date)
returns table (fecha date, granja_id bigint, granja text, kg numeric, costo numeric)
language sql stable security definer set search_path = public as $$
  select o.fecha, o.granja_id, g.nombre, sum(o.kg_producidos), sum(o.costo_mp)
  from v_ordenes o join granjas g on g.id = o.granja_id
  where o.area = 'aves' and o.fecha between p_desde and p_hasta and aves_ver(o.granja_id)
  group by o.fecha, o.granja_id, g.nombre order by 1;
$$;

-- "Lo que entró" de cada granja también muestra los gastos directos; lo ve también quien tiene permiso de aves.
create or replace function entradas_granja(p_granja bigint, p_desde date, p_hasta date)
returns table (fecha date, area area_productiva, rubro text, concepto text, cantidad numeric, unidad text, importe numeric,
               sin_costo boolean, carga_costo boolean, origen text, origen_id bigint, detalle text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not (puede_ver('granjas') or puede_ver('planta') or puede_ver('almacen') or puede_ver('almacen_granja') or puede_ver('aves')) then
    raise exception 'No tienes permiso para ver las granjas';
  end if;
  if not granja_permitida(p_granja) then raise exception 'No tienes permiso para ver esta granja'; end if;
  return query
    select o.fecha, o.area, 'alimento'::text, o.formula, o.kg_producidos, 'kg'::text, o.costo_mp, false, true,
           'orden'::text, o.id, ('Orden de producción #' || o.id || case when o.pendiente_pesada then ' · sin pesada real' else '' end)
    from v_ordenes o where o.granja_id = p_granja and o.fecha between p_desde and p_hasta
    union all
    select m.fecha, m.area, rubro_costo(a.categoria), a.nombre, -m.cantidad, a.unidad,
           round(-m.cantidad * coalesce(m.costo_unitario, 0), 2), m.costo_unitario is null, true, m.origen, m.origen_id,
           case m.origen when 'pedido' then 'Pedido #' || m.origen_id || ' · ' || al.nombre
                         else case when al.granja_id = p_granja then 'Usado de ' || al.nombre else 'Salida #' || m.origen_id || ' · ' || al.nombre end end
    from movimientos_alm m join articulos a on a.id = m.articulo_id join almacenes al on al.id = m.almacen_id
    where m.tipo = 'salida' and m.granja_id = p_granja and m.fecha between p_desde and p_hasta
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
    order by 1 desc, 3;
end $$;

revoke execute on function guardar_aves_dia(bigint, date, jsonb), registrar_movimiento_aves(jsonb), eliminar_movimiento_aves(bigint),
  ventas_aves(date), repartir_aves_casetas(bigint, date, jsonb), crear_parvada(jsonb), guardar_parvada(bigint, jsonb),
  costo_crianza(bigint), trasladar_parvada(bigint, date, bigint, jsonb, numeric), depreciacion_parvada(bigint, date),
  depreciacion_aves(date, date), existencias_aves(bigint), registrar_consumo_aves(bigint, bigint, date, jsonb, text),
  eliminar_consumo_aves(bigint), guardar_gasto_granja(jsonb, bigint), eliminar_gasto_granja(bigint),
  consumos_aves(bigint, date, date), alimento_aves(date, date), aves_lote(bigint, date), entradas_granja(bigint, date, date) from anon;
