-- =====================================================================
-- base_completa.sql — GENERADO por scripts/juntar_base.sh; no editar a mano.
-- Instala la base completa en un proyecto de Supabase NUEVO (vacío), en un solo paso.
-- En la base que ya está en uso NO se corre: ahí se siguen corriendo solo las migraciones nuevas.
-- Contiene, en orden: 69 archivos.
-- =====================================================================

-- >>>>>>>>>> migrations/0001_base.sql
-- =====================================================================
-- 0001_base.sql — Fase 0: usuarios, roles, permisos y catálogos generales
-- Plataforma ERP Pecuaria Real Victoria (Ramari)
-- Se ejecuta en Supabase: SQL Editor → pegar → Run.
-- =====================================================================

-- ---------- Usuarios y permisos ----------

create type rol_usuario as enum ('administrador', 'director', 'capturista', 'encargado_granja', 'consulta');

-- Un perfil por cada usuario de Supabase Auth.
create table perfiles (
  id          uuid primary key references auth.users (id) on delete cascade,
  nombre      text not null,
  rol         rol_usuario not null default 'consulta',
  activo      boolean not null default true,
  creado_en   timestamptz not null default now()
);

-- Módulos de la plataforma. 'catalogos' = granjas, casetas, tolvas, proveedores, etc.
create table modulos (
  codigo  text primary key,
  nombre  text not null,
  orden   int  not null
);

insert into modulos (codigo, nombre, orden) values
  ('catalogos', 'Catálogos',            0),
  ('planta',    'Planta de alimentos',  1),
  ('finanzas',  'Finanzas',             2),
  ('cerdos',    'Cerdos',               3),
  ('aves',      'Aves',                 4),
  ('almacen',   'Almacén',              5),
  ('ganado',    'Ganado',               6),
  ('borregos',  'Borregos',             7),
  ('berries',   'Berries',              8),
  ('gastos',    'Gastos',               9),
  ('nomina',    'Nómina y empleados',  10),
  ('reportes',  'Reportes',            11);

-- Qué módulos puede capturar cada usuario (consultar: todos los usuarios activos).
create table perfil_modulos (
  perfil_id  uuid references perfiles (id) on delete cascade,
  modulo     text references modulos (codigo),
  primary key (perfil_id, modulo)
);

create or replace function es_usuario_activo() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from perfiles where id = auth.uid() and activo);
$$;

create or replace function es_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from perfiles where id = auth.uid() and activo and rol = 'administrador');
$$;

create or replace function puede_capturar(p_modulo text) returns boolean
language sql stable security definer set search_path = public as $$
  select es_admin() or exists (
    select 1 from perfil_modulos pm join perfiles p on p.id = pm.perfil_id
    where pm.perfil_id = auth.uid() and p.activo and pm.modulo = p_modulo
  );
$$;

-- Aplica las reglas de seguridad estándar a una tabla:
-- leer = cualquier usuario activo; capturar/editar = permiso del módulo; borrar = administrador.
create or replace function aplicar_seguridad(p_tabla text, p_modulo text) returns void
language plpgsql as $$
begin
  execute format('alter table %I enable row level security', p_tabla);
  execute format('create policy leer on %I for select to authenticated using (es_usuario_activo())', p_tabla);
  execute format('create policy capturar on %I for insert to authenticated with check (puede_capturar(%L))', p_tabla, p_modulo);
  execute format('create policy editar on %I for update to authenticated using (puede_capturar(%L)) with check (puede_capturar(%L))', p_tabla, p_modulo, p_modulo);
  execute format('create policy borrar on %I for delete to authenticated using (es_admin())', p_tabla);
end $$;

-- Quién capturó y cuándo, en todas las tablas de movimientos.
create or replace function marcar_captura() returns trigger
language plpgsql as $$
begin
  if tg_op = 'INSERT' then
    new.capturado_por := coalesce(new.capturado_por, auth.uid());
    new.capturado_en  := now();
  end if;
  new.modificado_en := now();
  return new;
end $$;

-- ---------- Granjas, casetas, tolvas ----------

create type area_productiva as enum ('cerdos', 'aves', 'ganado', 'borregos', 'berries');

create table granjas (
  id         bigint generated always as identity primary key,
  nombre     text not null unique,
  ubicacion  text,
  activa     boolean not null default true
);

-- Una granja puede tener varias áreas (La Red: cerdos S1 y S2, aves crianza, ganado, borregos).
-- subarea: cerdos → sitio1 | sitio2 | sitio3 | reemplazos | gestacion
--          aves   → postura | crianza
--          ganado → registro | comercial
create table granja_areas (
  id         bigint generated always as identity primary key,
  granja_id  bigint not null references granjas (id),
  area       area_productiva not null,
  subarea    text,
  unique (granja_id, area, subarea)
);

create table casetas (
  id                  bigint generated always as identity primary key,
  granja_id           bigint not null references granjas (id),
  area                area_productiva not null,
  nombre              text not null,          -- nombre como lo conocen en granja (aunque sea viejo, p. ej. "Engorda 2")
  uso                 text,                   -- uso real: gestación, maternidad, destete, engorda, postura, crianza…
  capacidad_animales  int,
  activa              boolean not null default true,
  unique (granja_id, nombre)
);

create table tolvas (
  id            bigint generated always as identity primary key,
  caseta_id     bigint not null references casetas (id),
  nombre        text not null,
  capacidad_kg  numeric(12,2) not null check (capacidad_kg > 0),
  activa        boolean not null default true,
  unique (caseta_id, nombre)
);

-- Lote, banda o parvada: el grupo de animales al que se le carga el alimento.
create table lotes (
  id            bigint generated always as identity primary key,
  area          area_productiva not null,
  tipo          text not null default 'lote' check (tipo in ('lote', 'banda', 'parvada', 'grupo')),
  codigo        text not null,
  granja_id     bigint references granjas (id),
  fecha_inicio  date,
  fecha_cierre  date,
  notas         text,
  unique (area, codigo)
);

-- Qué lote/banda está en cada caseta y desde cuándo (historial).
create table caseta_lotes (
  id         bigint generated always as identity primary key,
  caseta_id  bigint not null references casetas (id),
  lote_id    bigint not null references lotes (id),
  desde      date not null,
  hasta      date,
  check (hasta is null or hasta >= desde)
);

-- Lote que estaba en una caseta en una fecha (el más reciente si hay varios).
create or replace function lote_en_caseta(p_caseta bigint, p_fecha date) returns bigint
language sql stable as $$
  select lote_id from caseta_lotes
  where caseta_id = p_caseta and desde <= p_fecha and (hasta is null or hasta >= p_fecha)
  order by desde desc, id desc limit 1;
$$;

-- ---------- Personas y terceros ----------

create table empleados (
  id         bigint generated always as identity primary key,
  nombre     text not null,
  puesto     text,
  granja_id  bigint references granjas (id),
  area       text,              -- 'planta', 'cerdos', 'aves', … o administrativa
  activo     boolean not null default true,
  alta       date,
  baja       date
);

create table proveedores (
  id        bigint generated always as identity primary key,
  nombre    text not null unique,
  rfc       text,
  telefono  text,
  giro      text,               -- materia prima, medicamento, ferretería, servicios…
  activo    boolean not null default true
);

create table clientes (
  id        bigint generated always as identity primary key,
  nombre    text not null unique,
  rfc       text,
  telefono  text,
  areas     area_productiva[] not null default '{}',
  activo    boolean not null default true
);

-- ---------- Seguridad ----------

alter table perfiles enable row level security;
create policy leer on perfiles for select to authenticated using (id = auth.uid() or es_usuario_activo());
create policy administrar on perfiles for all to authenticated using (es_admin()) with check (es_admin());

alter table perfil_modulos enable row level security;
create policy leer on perfil_modulos for select to authenticated using (perfil_id = auth.uid() or es_admin());
create policy administrar on perfil_modulos for all to authenticated using (es_admin()) with check (es_admin());

alter table modulos enable row level security;
create policy leer on modulos for select to authenticated using (true);

select aplicar_seguridad(t, 'catalogos') from unnest(array[
  'granjas', 'granja_areas', 'casetas', 'tolvas', 'empleados', 'proveedores', 'clientes'
]) as t;

-- Lotes y su ubicación los mueven los capturistas de cada área.
select aplicar_seguridad('lotes', 'cerdos');
select aplicar_seguridad('caseta_lotes', 'cerdos');
-- (aves y otras áreas también podrán moverlos)
drop policy capturar on lotes;
drop policy editar on lotes;
create policy capturar on lotes for insert to authenticated
  with check (puede_capturar(area::text));
create policy editar on lotes for update to authenticated
  using (puede_capturar(area::text)) with check (puede_capturar(area::text));
drop policy capturar on caseta_lotes;
drop policy editar on caseta_lotes;
create policy capturar on caseta_lotes for insert to authenticated
  with check (puede_capturar((select area::text from casetas c where c.id = caseta_id)));
create policy editar on caseta_lotes for update to authenticated
  using (puede_capturar((select area::text from casetas c where c.id = caseta_id)))
  with check (puede_capturar((select area::text from casetas c where c.id = caseta_id)));

-- ---------- Granjas conocidas (las casetas y tolvas se capturan después) ----------

insert into granjas (nombre) values
  ('La Red'), ('Durazno'), ('Palenque'), ('San Pablo'), ('Rodadero'), ('Ramari'),
  ('Paraíso'), ('Princesita'), ('Josefino'), ('La Mesa');

insert into granja_areas (granja_id, area, subarea)
select g.id, x.area::area_productiva, x.subarea
from (values
  ('La Red', 'cerdos', 'sitio1'), ('La Red', 'cerdos', 'sitio2'),
  ('Durazno', 'cerdos', 'sitio1'), ('Palenque', 'cerdos', 'sitio1'),
  ('San Pablo', 'cerdos', 'sitio3'), ('Rodadero', 'cerdos', 'sitio3'), ('Ramari', 'cerdos', 'sitio3'),
  ('La Red', 'aves', 'crianza'),
  ('Durazno', 'aves', 'postura'), ('Paraíso', 'aves', 'postura'), ('Princesita', 'aves', 'postura'),
  ('Josefino', 'aves', 'postura'), ('La Mesa', 'aves', 'postura'),
  ('La Red', 'ganado', null), ('Rodadero', 'ganado', null), ('San Pablo', 'ganado', null),
  ('La Red', 'borregos', null), ('Ramari', 'borregos', null)
) as x (granja, area, subarea)
join granjas g on g.nombre = x.granja;

update granjas set activa = false where nombre in ('Josefino', 'La Mesa');  -- en construcción

-- >>>>>>>>>> migrations/0002_planta.sql
-- =====================================================================
-- 0002_planta.sql — Fase 1: Planta de alimentos
--
-- Regla: las existencias no se capturan, se calculan.
--   Llegada de materia prima  → entra al inventario (y recalcula el costo promedio ponderado)
--   Orden de producción       → descuenta materia prima según la fórmula + medicación agregada
--   Ajuste por conteo físico  → corrige diferencias
--   Salida a granja           → descuenta producto terminado; el alimento queda cargado
--                               a la granja, caseta y lote/banda.
-- Todo movimiento de materia prima queda en el kárdex `movimientos_mp`.
-- =====================================================================

-- ---------- Catálogos de planta ----------

create table bodegas (
  id            bigint generated always as identity primary key,
  nombre        text not null unique,
  tipo          text not null default 'bodega' check (tipo in ('silo', 'bodega', 'tanque', 'otro')),
  capacidad_kg  numeric(14,2) check (capacidad_kg > 0),
  activa        boolean not null default true
);

create table materias_primas (
  id                  bigint generated always as identity primary key,
  nombre              text not null unique,
  categoria           text not null default 'ingrediente'
                      check (categoria in ('grano', 'pasta', 'ingrediente', 'nucleo', 'aminoacido', 'mineral', 'medicamento', 'alimento_comprado', 'otro')),
  presentacion        text,                     -- granel, saco 25 kg, cubeta…
  kg_por_presentacion numeric(10,3),
  bodega_id           bigint references bodegas (id),   -- bodega donde normalmente se guarda
  stock_minimo_kg     numeric(14,2),
  activa              boolean not null default true
);

create table formulas (
  id              bigint generated always as identity primary key,
  nombre          text not null unique,
  especie         text not null check (especie in ('cerdos', 'aves', 'ganado', 'borregos', 'otro')),
  etapa           text,
  activa          boolean not null default true,
  vigente_desde   date,
  notas           text
);

-- kg de cada materia prima por tonelada (1,000 kg) de alimento terminado.
create table formula_ingredientes (
  formula_id        bigint references formulas (id) on delete cascade,
  materia_prima_id  bigint references materias_primas (id),
  kg_por_tonelada   numeric(10,3) not null check (kg_por_tonelada > 0),
  primary key (formula_id, materia_prima_id)
);

-- Nombres con que aparece cada fórmula en notas y pedidos ("Churro Fase 1 (H1)", "Fase 4 SMC"…).
create table formula_alias (
  alias       text primary key,
  formula_id  bigint not null references formulas (id) on delete cascade
);

create table camiones (
  id      bigint generated always as identity primary key,
  nombre  text not null unique,
  placas  text,
  capacidad_kg numeric(12,2),
  activo  boolean not null default true
);

-- ---------- Movimientos ----------

create table llegadas_mp (
  id                bigint generated always as identity primary key,
  fecha             date not null default current_date,
  proveedor_id      bigint references proveedores (id),
  materia_prima_id  bigint not null references materias_primas (id),
  bodega_id         bigint references bodegas (id),
  kg_bruto          numeric(14,2),
  kg_tara           numeric(14,2),
  kg_neto           numeric(14,2) not null check (kg_neto > 0),
  humedad_pct       numeric(5,2),
  precio_kg         numeric(12,4) not null check (precio_kg >= 0),  -- MXN/kg sin IVA, flete incluido
  total             numeric(16,2) generated always as (round(kg_neto * precio_kg, 2)) stored,
  factura           text,
  boleta            text,
  foto_url          text,
  notas             text,
  capturado_por     uuid references auth.users (id),
  capturado_en      timestamptz,
  modificado_en     timestamptz
);

create table pedidos_alimento (
  id               bigint generated always as identity primary key,
  fecha            date not null default current_date,
  granja_id        bigint not null references granjas (id),
  fecha_requerida  date,
  estado           text not null default 'pendiente' check (estado in ('pendiente', 'en_produccion', 'surtido', 'cancelado')),
  notas            text,
  capturado_por    uuid references auth.users (id),
  capturado_en     timestamptz,
  modificado_en    timestamptz
);

create table pedido_detalle (
  id          bigint generated always as identity primary key,
  pedido_id   bigint not null references pedidos_alimento (id) on delete cascade,
  caseta_id   bigint references casetas (id),
  formula_id  bigint not null references formulas (id),
  kg          numeric(12,2) not null check (kg > 0)
);

create table ordenes_produccion (
  id              bigint generated always as identity primary key,
  fecha           date not null default current_date,
  formula_id      bigint not null references formulas (id),
  kg_producidos   numeric(14,2) not null check (kg_producidos > 0),
  pedido_id       bigint references pedidos_alimento (id),
  notas           text,
  capturado_por   uuid references auth.users (id),
  capturado_en    timestamptz,
  modificado_en   timestamptz
);

-- Medicación o aditivos agregados a una orden (kg por tonelada de alimento).
create table orden_medicacion (
  orden_id          bigint references ordenes_produccion (id) on delete cascade,
  materia_prima_id  bigint references materias_primas (id),
  kg_por_tonelada   numeric(10,4) not null check (kg_por_tonelada > 0),
  primary key (orden_id, materia_prima_id)
);

create table salidas_alimento (
  id               bigint generated always as identity primary key,
  folio            text unique,
  fecha            date not null default current_date,
  granja_id        bigint not null references granjas (id),
  camion_id        bigint references camiones (id),
  chofer           text,
  kg_neto_bascula  numeric(14,2),
  foto_url         text,
  notas            text,
  capturado_por    uuid references auth.users (id),
  capturado_en     timestamptz,
  modificado_en    timestamptz
);

-- Un renglón por fórmula y caseta dentro del viaje. El lote/banda se llena solo.
create table salida_detalle (
  id          bigint generated always as identity primary key,
  salida_id   bigint not null references salidas_alimento (id) on delete cascade,
  caseta_id   bigint references casetas (id),
  lote_id     bigint references lotes (id),
  formula_id  bigint not null references formulas (id),
  kg          numeric(12,2) not null check (kg > 0)
);

-- Diferencias del inventario físico semanal (kg positivos = sobrante, negativos = faltante).
create table ajustes_mp (
  id                bigint generated always as identity primary key,
  fecha             date not null default current_date,
  materia_prima_id  bigint not null references materias_primas (id),
  bodega_id         bigint references bodegas (id),
  kg                numeric(14,2) not null check (kg <> 0),
  motivo            text not null,
  capturado_por     uuid references auth.users (id),
  capturado_en      timestamptz,
  modificado_en     timestamptz
);

-- Conteo físico semanal tal como se reporta (para comparar contra el sistema).
create table conteos_mp (
  id                bigint generated always as identity primary key,
  fecha             date not null default current_date,
  materia_prima_id  bigint not null references materias_primas (id),
  bodega_id         bigint references bodegas (id),
  kg_fisicos        numeric(14,2) not null check (kg_fisicos >= 0),
  kg_sistema        numeric(14,2),     -- se llena solo al guardar
  capturado_por     uuid references auth.users (id),
  capturado_en      timestamptz,
  modificado_en     timestamptz
);

-- ---------- Kárdex de materia prima ----------

create table movimientos_mp (
  id                  bigint generated always as identity primary key,
  fecha               date not null,
  materia_prima_id    bigint not null references materias_primas (id),
  bodega_id           bigint references bodegas (id),
  tipo                text not null check (tipo in ('llegada', 'consumo', 'ajuste')),
  kg                  numeric(16,4) not null,      -- + entra, − sale
  precio_kg           numeric(12,4),               -- solo llegadas
  costo_kg            numeric(12,4),               -- costo promedio aplicado (se calcula)
  existencia_despues  numeric(16,4),
  origen              text not null,               -- 'llegada' | 'orden' | 'ajuste'
  origen_id           bigint not null
);
create index on movimientos_mp (materia_prima_id, fecha, id);
create index on movimientos_mp (origen, origen_id);

-- Existencia y costo promedio ponderado vigentes.
create table saldos_mp (
  materia_prima_id  bigint primary key references materias_primas (id),
  existencia_kg     numeric(16,4) not null default 0,
  costo_promedio    numeric(12,4) not null default 0,
  actualizado_en    timestamptz not null default now()
);

-- Recalcula en orden cronológico la existencia y el costo promedio ponderado de una materia prima.
-- Llegada: costo = (existencia × costo + kg × precio) ÷ (existencia + kg).
-- Consumo/ajuste: se valúa al costo promedio del momento.
-- Al recorrer todo en orden, una captura con fecha atrasada queda bien calculada.
create or replace function recalcular_mp(p_mp bigint) returns void
language plpgsql security definer set search_path = public as $$
declare
  r      record;
  v_ex   numeric := 0;
  v_cost numeric := 0;
begin
  for r in
    select * from movimientos_mp where materia_prima_id = p_mp
    order by fecha, case tipo when 'llegada' then 0 when 'ajuste' then 1 else 2 end, id
  loop
    if r.tipo = 'llegada' then
      if v_ex > 0 then
        v_cost := (v_ex * v_cost + r.kg * r.precio_kg) / (v_ex + r.kg);
      else
        v_cost := r.precio_kg;
      end if;
    end if;
    v_ex := v_ex + r.kg;
    update movimientos_mp
      set costo_kg = round(v_cost, 4), existencia_despues = round(v_ex, 4)
      where id = r.id;
  end loop;

  insert into saldos_mp (materia_prima_id, existencia_kg, costo_promedio, actualizado_en)
  values (p_mp, round(v_ex, 4), round(v_cost, 4), now())
  on conflict (materia_prima_id) do update
    set existencia_kg = excluded.existencia_kg,
        costo_promedio = excluded.costo_promedio,
        actualizado_en = now();
end $$;

-- Rehace los movimientos de un documento (llegada, orden o ajuste) y recalcula lo afectado.
create or replace function sincronizar_movimientos(p_origen text, p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare
  afectadas bigint[];
  m bigint;
begin
  select coalesce(array_agg(distinct materia_prima_id), '{}') into afectadas
  from movimientos_mp where origen = p_origen and origen_id = p_id;

  delete from movimientos_mp where origen = p_origen and origen_id = p_id;

  if p_origen = 'llegada' then
    insert into movimientos_mp (fecha, materia_prima_id, bodega_id, tipo, kg, precio_kg, origen, origen_id)
    select l.fecha, l.materia_prima_id, coalesce(l.bodega_id, mp.bodega_id), 'llegada', l.kg_neto, l.precio_kg, 'llegada', l.id
    from llegadas_mp l join materias_primas mp on mp.id = l.materia_prima_id
    where l.id = p_id;

  elsif p_origen = 'orden' then
    insert into movimientos_mp (fecha, materia_prima_id, bodega_id, tipo, kg, origen, origen_id)
    select o.fecha, fi.materia_prima_id, mp.bodega_id, 'consumo',
           -(fi.kg_por_tonelada * o.kg_producidos / 1000), 'orden', o.id
    from ordenes_produccion o
    join formula_ingredientes fi on fi.formula_id = o.formula_id
    join materias_primas mp on mp.id = fi.materia_prima_id
    where o.id = p_id
    union all
    select o.fecha, om.materia_prima_id, mp.bodega_id, 'consumo',
           -(om.kg_por_tonelada * o.kg_producidos / 1000), 'orden', o.id
    from ordenes_produccion o
    join orden_medicacion om on om.orden_id = o.id
    join materias_primas mp on mp.id = om.materia_prima_id
    where o.id = p_id;

  elsif p_origen = 'ajuste' then
    insert into movimientos_mp (fecha, materia_prima_id, bodega_id, tipo, kg, origen, origen_id)
    select a.fecha, a.materia_prima_id, coalesce(a.bodega_id, mp.bodega_id), 'ajuste', a.kg, 'ajuste', a.id
    from ajustes_mp a join materias_primas mp on mp.id = a.materia_prima_id
    where a.id = p_id;
  end if;

  select coalesce(array_agg(distinct x), '{}') into afectadas
  from unnest(afectadas || array(
    select materia_prima_id from movimientos_mp where origen = p_origen and origen_id = p_id
  )) as x;

  foreach m in array afectadas loop
    perform recalcular_mp(m);
  end loop;
end $$;

create or replace function trg_sync_llegada() returns trigger language plpgsql as $$
begin
  perform sincronizar_movimientos('llegada', coalesce(new.id, old.id));
  return null;
end $$;

create or replace function trg_sync_orden() returns trigger language plpgsql as $$
begin
  perform sincronizar_movimientos('orden', coalesce(new.id, old.id));
  return null;
end $$;

create or replace function trg_sync_orden_medicacion() returns trigger language plpgsql as $$
begin
  perform sincronizar_movimientos('orden', coalesce(new.orden_id, old.orden_id));
  return null;
end $$;

create or replace function trg_sync_ajuste() returns trigger language plpgsql as $$
begin
  perform sincronizar_movimientos('ajuste', coalesce(new.id, old.id));
  return null;
end $$;

create trigger sync_mov after insert or update or delete on llegadas_mp
  for each row execute function trg_sync_llegada();
create trigger sync_mov after insert or update or delete on ordenes_produccion
  for each row execute function trg_sync_orden();
create trigger sync_mov after insert or update or delete on orden_medicacion
  for each row execute function trg_sync_orden_medicacion();
create trigger sync_mov after insert or update or delete on ajustes_mp
  for each row execute function trg_sync_ajuste();

-- Si cambia una fórmula, las órdenes ya registradas NO cambian: se recalculan solo si
-- el administrador lo pide con  select sincronizar_movimientos('orden', <id>);

-- Lote/banda automático en cada renglón de salida.
create or replace function trg_lote_salida() returns trigger language plpgsql as $$
begin
  if new.lote_id is null and new.caseta_id is not null then
    new.lote_id := lote_en_caseta(new.caseta_id, (select fecha from salidas_alimento where id = new.salida_id));
  end if;
  return new;
end $$;
create trigger lote_auto before insert or update on salida_detalle
  for each row execute function trg_lote_salida();

-- Existencia del sistema al momento del conteo físico.
create or replace function trg_conteo_sistema() returns trigger language plpgsql as $$
begin
  new.kg_sistema := coalesce((
    select sum(kg) from movimientos_mp
    where materia_prima_id = new.materia_prima_id and fecha <= new.fecha
  ), 0);
  return new;
end $$;
create trigger kg_sistema before insert or update on conteos_mp
  for each row execute function trg_conteo_sistema();

-- Quién capturó.
create trigger captura before insert or update on llegadas_mp        for each row execute function marcar_captura();
create trigger captura before insert or update on pedidos_alimento   for each row execute function marcar_captura();
create trigger captura before insert or update on ordenes_produccion for each row execute function marcar_captura();
create trigger captura before insert or update on salidas_alimento   for each row execute function marcar_captura();
create trigger captura before insert or update on ajustes_mp         for each row execute function marcar_captura();
create trigger captura before insert or update on conteos_mp         for each row execute function marcar_captura();

-- ---------- Vistas para el tablero ----------

-- Existencia por materia prima, contra mínimo.
create or replace view v_existencias_mp with (security_invoker = true) as
select mp.id, mp.nombre, mp.categoria, b.nombre as bodega,
       coalesce(s.existencia_kg, 0) as existencia_kg,
       coalesce(s.costo_promedio, 0) as costo_promedio,
       round(coalesce(s.existencia_kg, 0) * coalesce(s.costo_promedio, 0), 2) as valor_inventario,
       mp.stock_minimo_kg,
       (mp.stock_minimo_kg is not null and coalesce(s.existencia_kg, 0) < mp.stock_minimo_kg) as bajo_minimo
from materias_primas mp
left join saldos_mp s on s.materia_prima_id = mp.id
left join bodegas b on b.id = mp.bodega_id
where mp.activa;

-- Ocupación de cada bodega contra su capacidad.
create or replace view v_bodegas with (security_invoker = true) as
select b.id, b.nombre, b.tipo, b.capacidad_kg,
       coalesce(sum(m.kg), 0) as existencia_kg,
       case when b.capacidad_kg > 0 then round(100 * coalesce(sum(m.kg), 0) / b.capacidad_kg, 1) end as ocupacion_pct
from bodegas b
left join movimientos_mp m on m.bodega_id = b.id
where b.activa
group by b.id;

-- Costo de materia prima (incl. medicación) por kg de cada orden producida.
create or replace view v_costo_ordenes with (security_invoker = true) as
select o.id, o.fecha, f.nombre as formula, o.kg_producidos,
       round(sum(-m.kg * m.costo_kg), 2) as costo_mp,
       round(sum(-m.kg * m.costo_kg) / o.kg_producidos, 4) as costo_kg
from ordenes_produccion o
join formulas f on f.id = o.formula_id
left join movimientos_mp m on m.origen = 'orden' and m.origen_id = o.id
group by o.id, f.nombre;

-- Costo teórico por kg de cada fórmula con los costos promedio de hoy.
create or replace view v_costo_formulas with (security_invoker = true) as
select f.id, f.nombre, f.especie,
       sum(fi.kg_por_tonelada) as kg_por_tonelada,
       round(sum(fi.kg_por_tonelada * coalesce(s.costo_promedio, 0)) / 1000, 4) as costo_kg_hoy
from formulas f
join formula_ingredientes fi on fi.formula_id = f.id
left join saldos_mp s on s.materia_prima_id = fi.materia_prima_id
where f.activa
group by f.id;

-- Producto terminado en planta: producido − despachado, por fórmula.
create or replace view v_producto_terminado with (security_invoker = true) as
select f.id, f.nombre,
       coalesce(p.kg, 0) as kg_producidos,
       coalesce(d.kg, 0) as kg_despachados,
       coalesce(p.kg, 0) - coalesce(d.kg, 0) as kg_en_planta
from formulas f
left join (select formula_id, sum(kg_producidos) kg from ordenes_produccion group by 1) p on p.formula_id = f.id
left join (select formula_id, sum(kg) kg from salida_detalle group by 1) d on d.formula_id = f.id
where p.kg is not null or d.kg is not null;

-- Alimento enviado: un renglón por viaje, fórmula y caseta, con granja y lote.
create or replace view v_salidas with (security_invoker = true) as
select s.id as salida_id, s.folio, s.fecha, g.nombre as granja, c.nombre as caseta, c.area,
       l.codigo as lote, f.nombre as formula, d.kg, s.kg_neto_bascula, cam.nombre as camion, s.chofer
from salidas_alimento s
join granjas g on g.id = s.granja_id
join salida_detalle d on d.salida_id = s.id
join formulas f on f.id = d.formula_id
left join casetas c on c.id = d.caseta_id
left join lotes l on l.id = d.lote_id
left join camiones cam on cam.id = s.camion_id;

-- Viajes y kg enviados por día.
create or replace view v_viajes_dia with (security_invoker = true) as
select s.fecha, count(distinct s.id) as viajes, sum(d.kg) as kg
from salidas_alimento s join salida_detalle d on d.salida_id = s.id
group by s.fecha;

-- ---------- Seguridad ----------

select aplicar_seguridad(t, 'catalogos') from unnest(array[
  'bodegas', 'materias_primas', 'formulas', 'formula_ingredientes', 'formula_alias', 'camiones'
]) as t;

select aplicar_seguridad(t, 'planta') from unnest(array[
  'llegadas_mp', 'pedidos_alimento', 'pedido_detalle', 'ordenes_produccion', 'orden_medicacion',
  'salidas_alimento', 'salida_detalle', 'ajustes_mp', 'conteos_mp'
]) as t;

-- El kárdex y los saldos solo los escribe el sistema (funciones security definer).
alter table movimientos_mp enable row level security;
create policy leer on movimientos_mp for select to authenticated using (es_usuario_activo());
alter table saldos_mp enable row level security;
create policy leer on saldos_mp for select to authenticated using (es_usuario_activo());

-- >>>>>>>>>> seed/0001_catalogo_planta.sql
-- Generado desde Costo_Alimento_por_Granja_Jul-Sep_2026.xlsx (hojas Precios_MP, Precios_Med, Formulas).
-- Catálogo inicial: revisar y completar. No carga inventario (eso es el conteo de arranque).

insert into materias_primas (nombre, categoria) values
  ('SORGO', 'grano'),
  ('MAIZ', 'grano'),
  ('PASTA DE SOYA', 'pasta'),
  ('SALVADO', 'ingrediente'),
  ('LIPOFEED', 'ingrediente'),
  ('SAL', 'mineral'),
  ('CALCIO MOLIDO', 'mineral'),
  ('CALCIO QUEBRADO / GRANULADO', 'mineral'),
  ('ORTOFOSFATO', 'mineral'),
  ('CARBONATO', 'mineral'),
  ('NÚCLEO AMARILLO (VITAMINA PV)', 'nucleo'),
  ('METIONINA', 'aminoacido'),
  ('LISINA', 'aminoacido'),
  ('TREONINA', 'aminoacido'),
  ('VALINA', 'aminoacido'),
  ('ISOLEUCINA', 'aminoacido'),
  ('TRIPTÓFANO', 'aminoacido'),
  ('BIOCOLINA', 'ingrediente'),
  ('LIQUITRACE', 'ingrediente'),
  ('NÚCLEO CRECIMIENTO NX', 'nucleo'),
  ('NÚCLEO DESARROLLO NX', 'nucleo'),
  ('NÚCLEO FINALIZADOR NX', 'nucleo'),
  ('NÚCLEO GESTACIÓN NX', 'nucleo'),
  ('NÚCLEO INICIADOR REFORZADO NX', 'nucleo'),
  ('NÚCLEO LACTANCIA NX', 'nucleo'),
  ('NÚCLEO REEMPLAZOS 1 NX', 'nucleo'),
  ('NÚCLEO REEMPLAZOS 2 NX', 'nucleo'),
  ('NÚCLEO REEMPLAZOS 3 NX', 'nucleo'),
  ('NÚCLEO CRECIMIENTO SMC', 'nucleo'),
  ('NÚCLEO DESARROLLO SMC', 'nucleo'),
  ('NÚCLEO FINALIZADOR SMC', 'nucleo'),
  ('NÚCLEO INICIADOR SMC', 'nucleo'),
  ('NÚCLEO PREINICIADOR 2-3', 'nucleo'),
  ('NÚCLEO SMC GESTACIÓN', 'nucleo'),
  ('NÚCLEO SMC LACTANCIA', 'nucleo'),
  ('NÚCLEO INICIADOR MNA', 'nucleo'),
  ('NÚCLEO MNA DESARROLLO GANADO', 'nucleo'),
  ('NÚCLEO MNA FINALIZADOR GANADO', 'nucleo'),
  ('NÚCLEO MNA BORREGOS ENGORDA', 'nucleo'),
  ('POWER FEED UNO- CHURRO FASE 1', 'alimento_comprado'),
  ('POWER FEED DOS- CHURRO FASE 2', 'alimento_comprado'),
  ('POWER FEED TRES- CHURRO FASE 3', 'alimento_comprado'),
  ('Linco-Zoo 11%', 'medicamento'),
  ('Eco-Mutin CTC', 'medicamento'),
  ('Myco-Ad ZT', 'medicamento'),
  ('Bz Farm', 'medicamento'),
  ('Fosfomicina', 'medicamento'),
  ('Dysguard-S', 'medicamento'),
  ('Tylosin 22%', 'medicamento'),
  ('Zytra PM', 'medicamento'),
  ('AM80', 'medicamento'),
  ('TM40', 'medicamento'),
  ('Eco-Flor 4%', 'medicamento'),
  ('Eco-Flor Plus / premix', 'medicamento'),
  ('Flor FC', 'medicamento'),
  ('Colistina', 'medicamento'),
  ('Neumoenter', 'medicamento'),
  ('Elan C-12', 'medicamento'),
  ('Certyl', 'medicamento'),
  ('Suramox', 'medicamento'),
  ('Liquitrace', 'medicamento'),
  ('Saborizante', 'medicamento'),
  ('Ivermix / desparasitante', 'medicamento'),
  ('Aflorax Maxx', 'medicamento'),
  ('Toxad Plus', 'medicamento'),
  ('Oxitetraciclina', 'medicamento'),
  ('Terradina', 'medicamento')
on conflict (nombre) do nothing;

insert into formulas (nombre, especie) values
  ('MNA INICIADOR', 'ganado'),
  ('MOLIDO SORGO', 'ganado'),
  ('NX CRECIMIENTO', 'cerdos'),
  ('NX DESARROLLO', 'cerdos'),
  ('NX FINALIZADOR', 'cerdos'),
  ('NX GESTACIÓN', 'cerdos'),
  ('NX INICIADOR REFORZADO', 'cerdos'),
  ('NX LACTANCIA', 'cerdos'),
  ('NX REEMPLAZOS 1', 'cerdos'),
  ('NX REEMPLAZOS 2', 'cerdos'),
  ('NX REEMPLAZOS 3', 'cerdos'),
  ('SMC CRECIMIENTO', 'cerdos'),
  ('SMC DESARROLLO', 'cerdos'),
  ('SMC FINALIZADOR', 'cerdos'),
  ('SMC INICIADOR (FASE 4 SMC)', 'cerdos'),
  ('SMC PREINICIADOR 2-3', 'cerdos'),
  ('SMC GESTACIÓN', 'cerdos'),
  ('SMC LACTANCIA', 'cerdos'),
  ('MNA DESARROLLO GANADO', 'ganado'),
  ('MNA FINALIZADOR GANADO', 'ganado'),
  ('MNA BORREGOS ENGORDA', 'borregos'),
  ('BOOSTER', 'aves'),
  ('CHURRO FASE 2 (POWER FEED DOS)', 'cerdos'),
  ('CHURRO FASE 1 (POWER FEED UNO)', 'cerdos'),
  ('CHURRO FASE 3 (POWER FEED TRES)', 'cerdos'),
  ('FASE 1', 'aves'),
  ('FASE 2', 'aves'),
  ('PELECHA 3', 'aves'),
  ('PELECHA 4', 'aves')
on conflict (nombre) do nothing;

insert into formula_ingredientes (formula_id, materia_prima_id, kg_por_tonelada)
select f.id, m.id, x.kg from (values
  ('MNA INICIADOR', 'SORGO', 458),
  ('MOLIDO SORGO', 'SORGO', 1000),
  ('NX CRECIMIENTO', 'SORGO', 742),
  ('NX DESARROLLO', 'SORGO', 783),
  ('NX FINALIZADOR', 'SORGO', 745),
  ('NX GESTACIÓN', 'SORGO', 644),
  ('NX INICIADOR REFORZADO', 'SORGO', 684),
  ('NX LACTANCIA', 'SORGO', 706),
  ('NX REEMPLAZOS 1', 'SORGO', 744),
  ('NX REEMPLAZOS 2', 'SORGO', 817),
  ('NX REEMPLAZOS 3', 'SORGO', 807),
  ('SMC CRECIMIENTO', 'SORGO', 758),
  ('SMC DESARROLLO', 'SORGO', 784),
  ('SMC FINALIZADOR', 'SORGO', 738),
  ('SMC INICIADOR (FASE 4 SMC)', 'SORGO', 697),
  ('SMC PREINICIADOR 2-3', 'SORGO', 561),
  ('SMC GESTACIÓN', 'SORGO', 669),
  ('SMC LACTANCIA', 'SORGO', 636),
  ('MNA DESARROLLO GANADO', 'SORGO', 698),
  ('MNA FINALIZADOR GANADO', 'SORGO', 870),
  ('MNA BORREGOS ENGORDA', 'SORGO', 767),
  ('MNA INICIADOR', 'PASTA DE SOYA', 290),
  ('NX CRECIMIENTO', 'PASTA DE SOYA', 225),
  ('NX DESARROLLO', 'PASTA DE SOYA', 185),
  ('NX FINALIZADOR', 'PASTA DE SOYA', 225),
  ('NX GESTACIÓN', 'PASTA DE SOYA', 130),
  ('NX INICIADOR REFORZADO', 'PASTA DE SOYA', 275),
  ('NX LACTANCIA', 'PASTA DE SOYA', 250),
  ('NX REEMPLAZOS 1', 'PASTA DE SOYA', 225),
  ('NX REEMPLAZOS 2', 'PASTA DE SOYA', 155),
  ('NX REEMPLAZOS 3', 'PASTA DE SOYA', 115),
  ('SMC CRECIMIENTO', 'PASTA DE SOYA', 215),
  ('SMC DESARROLLO', 'PASTA DE SOYA', 190),
  ('SMC FINALIZADOR', 'PASTA DE SOYA', 235),
  ('SMC INICIADOR (FASE 4 SMC)', 'PASTA DE SOYA', 260),
  ('SMC PREINICIADOR 2-3', 'PASTA DE SOYA', 260),
  ('SMC GESTACIÓN', 'PASTA DE SOYA', 105),
  ('SMC LACTANCIA', 'PASTA DE SOYA', 240),
  ('MNA DESARROLLO GANADO', 'PASTA DE SOYA', 198),
  ('MNA FINALIZADOR GANADO', 'PASTA DE SOYA', 109),
  ('BOOSTER', 'PASTA DE SOYA', 185),
  ('MNA BORREGOS ENGORDA', 'PASTA DE SOYA', 105),
  ('MNA INICIADOR', 'SALVADO', 200),
  ('NX GESTACIÓN', 'SALVADO', 200),
  ('NX REEMPLAZOS 3', 'SALVADO', 50),
  ('SMC GESTACIÓN', 'SALVADO', 190),
  ('SMC LACTANCIA', 'SALVADO', 80),
  ('MNA DESARROLLO GANADO', 'SALVADO', 79),
  ('MNA BORREGOS ENGORDA', 'SALVADO', 100),
  ('MNA INICIADOR', 'LIPOFEED', 2),
  ('NX CRECIMIENTO', 'LIPOFEED', 2),
  ('NX DESARROLLO', 'LIPOFEED', 2),
  ('NX FINALIZADOR', 'LIPOFEED', 2),
  ('NX INICIADOR REFORZADO', 'LIPOFEED', 4),
  ('NX LACTANCIA', 'LIPOFEED', 4),
  ('NX REEMPLAZOS 1', 'LIPOFEED', 2),
  ('SMC CRECIMIENTO', 'LIPOFEED', 2),
  ('SMC DESARROLLO', 'LIPOFEED', 1),
  ('SMC FINALIZADOR', 'LIPOFEED', 2),
  ('SMC INICIADOR (FASE 4 SMC)', 'LIPOFEED', 3),
  ('SMC PREINICIADOR 2-3', 'LIPOFEED', 4),
  ('SMC GESTACIÓN', 'LIPOFEED', 1),
  ('SMC LACTANCIA', 'LIPOFEED', 4),
  ('MNA DESARROLLO GANADO', 'LIPOFEED', 1),
  ('MNA FINALIZADOR GANADO', 'LIPOFEED', 2),
  ('BOOSTER', 'LIPOFEED', 2),
  ('MNA BORREGOS ENGORDA', 'LIPOFEED', 3),
  ('MNA INICIADOR', 'SAL', 25),
  ('BOOSTER', 'SAL', 2.6),
  ('NX CRECIMIENTO', 'CALCIO QUEBRADO / GRANULADO', 9),
  ('NX DESARROLLO', 'CALCIO QUEBRADO / GRANULADO', 9),
  ('NX FINALIZADOR', 'CALCIO QUEBRADO / GRANULADO', 8),
  ('NX GESTACIÓN', 'CALCIO QUEBRADO / GRANULADO', 10),
  ('NX INICIADOR REFORZADO', 'CALCIO QUEBRADO / GRANULADO', 8),
  ('NX LACTANCIA', 'CALCIO QUEBRADO / GRANULADO', 10),
  ('NX REEMPLAZOS 1', 'CALCIO QUEBRADO / GRANULADO', 9),
  ('NX REEMPLAZOS 2', 'CALCIO QUEBRADO / GRANULADO', 10),
  ('NX REEMPLAZOS 3', 'CALCIO QUEBRADO / GRANULADO', 10),
  ('BOOSTER', 'CALCIO QUEBRADO / GRANULADO', 40),
  ('NX CRECIMIENTO', 'ORTOFOSFATO', 4),
  ('NX DESARROLLO', 'ORTOFOSFATO', 2),
  ('NX FINALIZADOR', 'ORTOFOSFATO', 1),
  ('NX GESTACIÓN', 'ORTOFOSFATO', 6),
  ('NX INICIADOR REFORZADO', 'ORTOFOSFATO', 5),
  ('NX LACTANCIA', 'ORTOFOSFATO', 8),
  ('NX REEMPLAZOS 1', 'ORTOFOSFATO', 5),
  ('NX REEMPLAZOS 2', 'ORTOFOSFATO', 3),
  ('NX REEMPLAZOS 3', 'ORTOFOSFATO', 3),
  ('BOOSTER', 'ORTOFOSFATO', 11),
  ('NX CRECIMIENTO', 'NÚCLEO CRECIMIENTO NX', 18),
  ('SMC CRECIMIENTO', 'NÚCLEO CRECIMIENTO SMC', 25),
  ('NX DESARROLLO', 'NÚCLEO DESARROLLO NX', 19),
  ('SMC DESARROLLO', 'NÚCLEO DESARROLLO SMC', 25),
  ('NX FINALIZADOR', 'NÚCLEO FINALIZADOR NX', 19),
  ('SMC FINALIZADOR', 'NÚCLEO FINALIZADOR SMC', 25),
  ('NX GESTACIÓN', 'NÚCLEO GESTACIÓN NX', 10),
  ('NX INICIADOR REFORZADO', 'NÚCLEO INICIADOR REFORZADO NX', 24),
  ('SMC INICIADOR (FASE 4 SMC)', 'NÚCLEO INICIADOR SMC', 40),
  ('NX LACTANCIA', 'NÚCLEO LACTANCIA NX', 22),
  ('MNA INICIADOR', 'NÚCLEO INICIADOR MNA', 25),
  ('NX REEMPLAZOS 1', 'NÚCLEO REEMPLAZOS 1 NX', 15),
  ('NX REEMPLAZOS 2', 'NÚCLEO REEMPLAZOS 2 NX', 15),
  ('NX REEMPLAZOS 3', 'NÚCLEO REEMPLAZOS 3 NX', 15),
  ('SMC GESTACIÓN', 'NÚCLEO SMC GESTACIÓN', 35),
  ('SMC LACTANCIA', 'NÚCLEO SMC LACTANCIA', 40),
  ('SMC PREINICIADOR 2-3', 'NÚCLEO PREINICIADOR 2-3', 175),
  ('MNA DESARROLLO GANADO', 'NÚCLEO MNA DESARROLLO GANADO', 24),
  ('MNA FINALIZADOR GANADO', 'NÚCLEO MNA FINALIZADOR GANADO', 19),
  ('BOOSTER', 'MAIZ', 690.17),
  ('BOOSTER', 'CALCIO MOLIDO', 60),
  ('MNA BORREGOS ENGORDA', 'NÚCLEO MNA BORREGOS ENGORDA', 25),
  ('CHURRO FASE 2 (POWER FEED DOS)', 'POWER FEED DOS- CHURRO FASE 2', 1000),
  ('CHURRO FASE 1 (POWER FEED UNO)', 'POWER FEED UNO- CHURRO FASE 1', 1000),
  ('CHURRO FASE 3 (POWER FEED TRES)', 'POWER FEED TRES- CHURRO FASE 3', 1000),
  ('BOOSTER', 'NÚCLEO AMARILLO (VITAMINA PV)', 3),
  ('BOOSTER', 'METIONINA', 2.43),
  ('BOOSTER', 'LISINA', 2.25),
  ('BOOSTER', 'TREONINA', 0.7),
  ('BOOSTER', 'VALINA', 0.75),
  ('BOOSTER', 'TRIPTÓFANO', 0.1),
  ('FASE 1', 'MAIZ', 671.3),
  ('FASE 1', 'PASTA DE SOYA', 205),
  ('FASE 1', 'CALCIO MOLIDO', 42),
  ('FASE 1', 'CALCIO QUEBRADO / GRANULADO', 63),
  ('FASE 1', 'LIPOFEED', 2.5),
  ('FASE 1', 'ORTOFOSFATO', 8),
  ('FASE 1', 'NÚCLEO AMARILLO (VITAMINA PV)', 3),
  ('FASE 1', 'SAL', 2.6),
  ('FASE 1', 'METIONINA', 1.16),
  ('FASE 1', 'LISINA', 1.1),
  ('FASE 1', 'BIOCOLINA', 0.19),
  ('FASE 1', 'ISOLEUCINA', 0.15),
  ('FASE 2', 'MAIZ', 683),
  ('FASE 2', 'PASTA DE SOYA', 191),
  ('FASE 2', 'CALCIO MOLIDO', 44),
  ('FASE 2', 'CALCIO QUEBRADO / GRANULADO', 66),
  ('FASE 2', 'LIPOFEED', 2),
  ('FASE 2', 'ORTOFOSFATO', 6),
  ('FASE 2', 'NÚCLEO AMARILLO (VITAMINA PV)', 3),
  ('FASE 2', 'SAL', 2.6),
  ('FASE 2', 'METIONINA', 1.06),
  ('FASE 2', 'ISOLEUCINA', 0.15),
  ('FASE 2', 'LISINA', 1.2),
  ('FASE 2', 'BIOCOLINA', 0.19),
  ('PELECHA 3', 'MAIZ', 728.2),
  ('PELECHA 3', 'PASTA DE SOYA', 145),
  ('PELECHA 3', 'CALCIO MOLIDO', 44),
  ('PELECHA 3', 'CALCIO QUEBRADO / GRANULADO', 66),
  ('PELECHA 3', 'ORTOFOSFATO', 9),
  ('PELECHA 3', 'NÚCLEO AMARILLO (VITAMINA PV)', 3),
  ('PELECHA 3', 'SAL', 2.8),
  ('PELECHA 3', 'METIONINA', 0.64),
  ('PELECHA 3', 'LISINA', 1.2),
  ('PELECHA 3', 'BIOCOLINA', 0.19),
  ('PELECHA 4', 'MAIZ', 734.3),
  ('PELECHA 4', 'PASTA DE SOYA', 138),
  ('PELECHA 4', 'CALCIO MOLIDO', 45),
  ('PELECHA 4', 'CALCIO QUEBRADO / GRANULADO', 67),
  ('PELECHA 4', 'ORTOFOSFATO', 8),
  ('PELECHA 4', 'NÚCLEO AMARILLO (VITAMINA PV)', 3),
  ('PELECHA 4', 'SAL', 2.8),
  ('PELECHA 4', 'METIONINA', 0.54),
  ('PELECHA 4', 'LISINA', 1.2),
  ('PELECHA 4', 'BIOCOLINA', 0.19)
) as x (formula, ingrediente, kg)
join formulas f on f.nombre = x.formula
join materias_primas m on m.nombre = x.ingrediente
on conflict do nothing;

-- >>>>>>>>>> migrations/0003_capacidades_planta.sql
-- =====================================================================
-- 0003_capacidades_planta.sql — Capacidad de almacenamiento de la planta
--
-- En la planta los espacios se comparten (la zona roja del croquis es "sorgo y/o maíz"),
-- así que la capacidad se controla por GRUPO de materias primas, no por bodega:
--   existencia del grupo = suma de las existencias de sus materias primas
--   capacidad del grupo  = capacidad en piso/bodega + capacidad en tolvas de la planta
-- Fuente: tabla de capacidades y croquis de planta (17-nov-2026).
-- =====================================================================

create table grupos_almacen (
  id                    bigint generated always as identity primary key,
  nombre                text not null unique,
  capacidad_planta_kg   numeric(14,2) not null default 0 check (capacidad_planta_kg >= 0),
  capacidad_tolvas_kg   numeric(14,2) not null default 0 check (capacidad_tolvas_kg >= 0),
  orden                 int not null default 0,
  notas                 text
);

-- Cada materia prima pertenece a lo más a un grupo.
alter table materias_primas add column grupo_almacen_id bigint references grupos_almacen (id);

select aplicar_seguridad('grupos_almacen', 'catalogos');

-- Ocupación por grupo, para el resumen de la planta.
create or replace view v_capacidad_planta with (security_invoker = true) as
select g.id, g.nombre, g.orden,
       g.capacidad_planta_kg, g.capacidad_tolvas_kg,
       g.capacidad_planta_kg + g.capacidad_tolvas_kg as capacidad_total_kg,
       coalesce(sum(s.existencia_kg), 0) as existencia_kg,
       case when g.capacidad_planta_kg + g.capacidad_tolvas_kg > 0
            then round(100 * coalesce(sum(s.existencia_kg), 0) / (g.capacidad_planta_kg + g.capacidad_tolvas_kg), 1)
       end as ocupacion_pct,
       g.capacidad_planta_kg + g.capacidad_tolvas_kg - coalesce(sum(s.existencia_kg), 0) as espacio_libre_kg,
       string_agg(mp.nombre, ', ' order by mp.nombre) as materias,
       g.notas
from grupos_almacen g
left join materias_primas mp on mp.grupo_almacen_id = g.id and mp.activa
left join saldos_mp s on s.materia_prima_id = mp.id
group by g.id;

-- ---------- Datos de la tabla de capacidades ----------

insert into materias_primas (nombre, categoria) values ('CÁSCARA DE SOYA', 'ingrediente')
on conflict (nombre) do nothing;

insert into grupos_almacen (nombre, capacidad_planta_kg, capacidad_tolvas_kg, orden, notas) values
  ('Sorgo y maíz',       6150000, 20000, 1, 'Zona roja 4,800 t (sorgo o maíz) + zona amarilla 1,350 t (solo maíz). El sorgo solo cabe en la zona roja.'),
  ('Soya',               1000000, 60000, 2, null),
  ('Calcio molido',        20000, 25000, 3, null),
  ('Calcio entero',        20000, 25000, 4, 'Calcio quebrado / granulado.'),
  ('Salvado o cáscara',    35000, 28000, 5, 'Salvado y/o cáscara de soya.'),
  ('Ortofosfato',          40000,     0, 6, null);

update materias_primas mp set grupo_almacen_id = g.id
from (values
  ('SORGO', 'Sorgo y maíz'), ('MAIZ', 'Sorgo y maíz'),
  ('PASTA DE SOYA', 'Soya'),
  ('CALCIO MOLIDO', 'Calcio molido'),
  ('CALCIO QUEBRADO / GRANULADO', 'Calcio entero'),
  ('SALVADO', 'Salvado o cáscara'), ('CÁSCARA DE SOYA', 'Salvado o cáscara'),
  ('ORTOFOSFATO', 'Ortofosfato')
) as x (materia, grupo)
join grupos_almacen g on g.nombre = x.grupo
where mp.nombre = x.materia;

-- >>>>>>>>>> migrations/0004_pantallas_planta.sql
-- =====================================================================
-- 0004_pantallas_planta.sql — Lo que necesitan las primeras pantallas
--   * Historial de llegadas con nombres (materia, proveedor, quién capturó)
--   * Capturistas de planta y finanzas pueden dar de alta proveedores
--   * Administración de usuarios desde la plataforma
--   * Actualización en vivo del historial de llegadas
-- =====================================================================

-- Proveedores: los dan de alta también planta y finanzas (al capturar una llegada o una compra).
create policy capturar_operacion on proveedores for insert to authenticated
  with check (puede_capturar('planta') or puede_capturar('finanzas'));

-- Historial de llegadas con nombres.
create or replace view v_llegadas with (security_invoker = true) as
select l.id, l.fecha, l.kg_bruto, l.kg_tara, l.kg_neto, l.humedad_pct, l.precio_kg, l.total,
       l.factura, l.boleta, l.notas, l.capturado_en,
       l.materia_prima_id, mp.nombre as materia_prima,
       l.proveedor_id, pr.nombre as proveedor,
       l.bodega_id, b.nombre as bodega,
       pf.nombre as capturado_por
from llegadas_mp l
join materias_primas mp on mp.id = l.materia_prima_id
left join proveedores pr on pr.id = l.proveedor_id
left join bodegas b on b.id = l.bodega_id
left join perfiles pf on pf.id = l.capturado_por;

-- ---------- Administración de usuarios ----------
-- El usuario se crea primero en Supabase → Authentication → Users (correo y contraseña);
-- después el administrador le asigna nombre, rol y módulos desde la plataforma.

create or replace function guardar_perfil(p_email text, p_nombre text, p_rol rol_usuario, p_modulos text[], p_activo boolean default true)
returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if not es_admin() then
    raise exception 'Solo el administrador puede dar de alta usuarios';
  end if;
  select id into v_id from auth.users where lower(email) = lower(trim(p_email));
  if v_id is null then
    raise exception 'No existe el correo %. Primero créalo en Supabase → Authentication → Users', p_email;
  end if;
  if v_id = auth.uid() and (p_rol <> 'administrador' or not p_activo) then
    raise exception 'No puedes quitarte a ti mismo el rol de administrador';
  end if;
  insert into perfiles (id, nombre, rol, activo) values (v_id, trim(p_nombre), p_rol, p_activo)
  on conflict (id) do update set nombre = excluded.nombre, rol = excluded.rol, activo = excluded.activo;
  delete from perfil_modulos where perfil_id = v_id;
  insert into perfil_modulos (perfil_id, modulo)
  select v_id, m from unnest(coalesce(p_modulos, '{}')) as m
  where m in (select codigo from modulos);
  return v_id;
end $$;

create or replace function listar_usuarios()
returns table (id uuid, email text, nombre text, rol rol_usuario, activo boolean, modulos text[])
language plpgsql stable security definer set search_path = public as $$
begin
  if not es_admin() then
    raise exception 'Solo el administrador puede ver los usuarios';
  end if;
  return query
    select p.id, u.email::text, p.nombre, p.rol, p.activo,
           coalesce(array_agg(pm.modulo order by pm.modulo) filter (where pm.modulo is not null), '{}')
    from perfiles p
    join auth.users u on u.id = p.id
    left join perfil_modulos pm on pm.perfil_id = p.id
    group by p.id, u.email
    order by p.nombre;
end $$;

-- Mis datos y permisos (para armar el menú).
create or replace function mi_perfil()
returns table (id uuid, nombre text, rol rol_usuario, activo boolean, modulos text[])
language sql stable security definer set search_path = public as $$
  select p.id, p.nombre, p.rol, p.activo,
         case when p.rol = 'administrador' then array(select codigo from modulos order by orden)
              else coalesce(array_agg(pm.modulo) filter (where pm.modulo is not null), '{}') end
  from perfiles p
  left join perfil_modulos pm on pm.perfil_id = p.id
  where p.id = auth.uid()
  group by p.id;
$$;

revoke execute on function guardar_perfil(text, text, rol_usuario, text[], boolean) from anon;
revoke execute on function listar_usuarios() from anon;
revoke execute on function mi_perfil() from anon;

-- ---------- En vivo ----------
-- Cuando alguien captura una llegada, las pantallas abiertas se actualizan solas.
alter publication supabase_realtime add table llegadas_mp;

-- >>>>>>>>>> migrations/0005_inventario_fisico.sql
-- =====================================================================
-- 0005_inventario_fisico.sql — Inventario de arranque y conteo físico semanal
--
--   Inventario de arranque: kg y costo de cada materia prima el día que empieza la plataforma.
--     Entra al kárdex como movimiento 'inicial' (cuenta para el costo promedio, igual que una llegada).
--   Conteo físico: se compara contra el sistema y la diferencia se registra como ajuste.
-- =====================================================================

-- Precio de referencia (septiembre 2026, archivo de costo de alimento) para sugerir el costo del arranque.
alter table materias_primas add column precio_referencia numeric(12,4);

update materias_primas mp set precio_referencia = x.precio
from (values
  ('SORGO', 5.1),
  ('MAIZ', 5.04),
  ('PASTA DE SOYA', 6.34),
  ('SALVADO', 3.7),
  ('LIPOFEED', 2.3),
  ('SAL', 0.44),
  ('CALCIO MOLIDO', 0.7),
  ('CALCIO QUEBRADO / GRANULADO', 0.7),
  ('ORTOFOSFATO', 25.16),
  ('CARBONATO', 0.37),
  ('NÚCLEO AMARILLO (VITAMINA PV)', 78.57),
  ('METIONINA', 36.21),
  ('LISINA', 33.11),
  ('TREONINA', 29.35),
  ('VALINA', 57.9),
  ('ISOLEUCINA', 80.43),
  ('TRIPTÓFANO', 118.43),
  ('BIOCOLINA', 146),
  ('LIQUITRACE', 134),
  ('NÚCLEO CRECIMIENTO NX', 49.98),
  ('NÚCLEO DESARROLLO NX', 57.23),
  ('NÚCLEO FINALIZADOR NX', 52.89),
  ('NÚCLEO GESTACIÓN NX', 55.82),
  ('NÚCLEO INICIADOR REFORZADO NX', 62.03),
  ('NÚCLEO LACTANCIA NX', 65.49),
  ('NÚCLEO REEMPLAZOS 1 NX', 49.84),
  ('NÚCLEO REEMPLAZOS 2 NX', 49.84),
  ('NÚCLEO REEMPLAZOS 3 NX', 54.51),
  ('NÚCLEO CRECIMIENTO SMC', 36.5),
  ('NÚCLEO DESARROLLO SMC', 33),
  ('NÚCLEO FINALIZADOR SMC', 44),
  ('NÚCLEO INICIADOR SMC', 40),
  ('NÚCLEO PREINICIADOR 2-3', 35),
  ('NÚCLEO SMC GESTACIÓN', 22),
  ('NÚCLEO SMC LACTANCIA', 36.5),
  ('NÚCLEO INICIADOR MNA', 6.6),
  ('NÚCLEO MNA DESARROLLO GANADO', 17.19),
  ('NÚCLEO MNA FINALIZADOR GANADO', 16.15),
  ('NÚCLEO MNA BORREGOS ENGORDA', 15.24),
  ('POWER FEED UNO- CHURRO FASE 1', 21),
  ('POWER FEED DOS- CHURRO FASE 2', 16),
  ('POWER FEED TRES- CHURRO FASE 3', 13.75),
  ('Linco-Zoo 11%', 149.08),
  ('Eco-Mutin CTC', 99.08),
  ('Myco-Ad ZT', 210.47),
  ('Bz Farm', 100),
  ('Fosfomicina', 510),
  ('Dysguard-S', 180),
  ('Tylosin 22%', 220.04),
  ('Zytra PM', 96.95),
  ('AM80', 1190),
  ('TM40', 1108.4),
  ('Eco-Flor 4%', 39.48),
  ('Eco-Flor Plus / premix', 144.12),
  ('Flor FC', 144.12),
  ('Colistina', 100),
  ('Neumoenter', 176.31),
  ('Elan C-12', 137.53),
  ('Certyl', 695),
  ('Suramox', 6.72),
  ('Liquitrace', 134),
  ('Saborizante', 33.38),
  ('Ivermix / desparasitante', 92),
  ('Aflorax Maxx', 26),
  ('Toxad Plus', 20),
  ('Oxitetraciclina', 35),
  ('Terradina', 26)
) as x (nombre, precio)
where mp.nombre = x.nombre;

create table inventario_inicial (
  materia_prima_id  bigint primary key references materias_primas (id),
  fecha             date not null,
  kg                numeric(14,2) not null check (kg >= 0),
  costo_kg          numeric(12,4) not null check (costo_kg >= 0),
  capturado_por     uuid references auth.users (id),
  capturado_en      timestamptz,
  modificado_en     timestamptz
);
create trigger captura before insert or update on inventario_inicial for each row execute function marcar_captura();
select aplicar_seguridad('inventario_inicial', 'planta');

-- El kárdex acepta el tipo 'inicial'.
alter table movimientos_mp drop constraint movimientos_mp_tipo_check;
alter table movimientos_mp add constraint movimientos_mp_tipo_check
  check (tipo in ('inicial', 'llegada', 'consumo', 'ajuste'));

-- Mismo cálculo que en 0002, ahora con el inventario inicial como primera entrada.
create or replace function recalcular_mp(p_mp bigint) returns void
language plpgsql security definer set search_path = public as $$
declare
  r      record;
  v_ex   numeric := 0;
  v_cost numeric := 0;
begin
  for r in
    select * from movimientos_mp where materia_prima_id = p_mp
    order by fecha, case tipo when 'inicial' then 0 when 'llegada' then 1 when 'ajuste' then 2 else 3 end, id
  loop
    if r.tipo in ('inicial', 'llegada') then
      if v_ex > 0 and v_ex + r.kg > 0 then
        v_cost := (v_ex * v_cost + r.kg * r.precio_kg) / (v_ex + r.kg);
      else
        v_cost := r.precio_kg;
      end if;
    end if;
    v_ex := v_ex + r.kg;
    update movimientos_mp
      set costo_kg = round(v_cost, 4), existencia_despues = round(v_ex, 4)
      where id = r.id;
  end loop;

  insert into saldos_mp (materia_prima_id, existencia_kg, costo_promedio, actualizado_en)
  values (p_mp, round(v_ex, 4), round(v_cost, 4), now())
  on conflict (materia_prima_id) do update
    set existencia_kg = excluded.existencia_kg,
        costo_promedio = excluded.costo_promedio,
        actualizado_en = now();
end $$;

create or replace function sincronizar_movimientos(p_origen text, p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare
  afectadas bigint[];
  m bigint;
begin
  select coalesce(array_agg(distinct materia_prima_id), '{}') into afectadas
  from movimientos_mp where origen = p_origen and origen_id = p_id;

  delete from movimientos_mp where origen = p_origen and origen_id = p_id;

  if p_origen = 'inicial' then
    insert into movimientos_mp (fecha, materia_prima_id, bodega_id, tipo, kg, precio_kg, origen, origen_id)
    select i.fecha, i.materia_prima_id, mp.bodega_id, 'inicial', i.kg, i.costo_kg, 'inicial', i.materia_prima_id
    from inventario_inicial i join materias_primas mp on mp.id = i.materia_prima_id
    where i.materia_prima_id = p_id and i.kg > 0;

  elsif p_origen = 'llegada' then
    insert into movimientos_mp (fecha, materia_prima_id, bodega_id, tipo, kg, precio_kg, origen, origen_id)
    select l.fecha, l.materia_prima_id, coalesce(l.bodega_id, mp.bodega_id), 'llegada', l.kg_neto, l.precio_kg, 'llegada', l.id
    from llegadas_mp l join materias_primas mp on mp.id = l.materia_prima_id
    where l.id = p_id;

  elsif p_origen = 'orden' then
    insert into movimientos_mp (fecha, materia_prima_id, bodega_id, tipo, kg, origen, origen_id)
    select o.fecha, fi.materia_prima_id, mp.bodega_id, 'consumo',
           -(fi.kg_por_tonelada * o.kg_producidos / 1000), 'orden', o.id
    from ordenes_produccion o
    join formula_ingredientes fi on fi.formula_id = o.formula_id
    join materias_primas mp on mp.id = fi.materia_prima_id
    where o.id = p_id
    union all
    select o.fecha, om.materia_prima_id, mp.bodega_id, 'consumo',
           -(om.kg_por_tonelada * o.kg_producidos / 1000), 'orden', o.id
    from ordenes_produccion o
    join orden_medicacion om on om.orden_id = o.id
    join materias_primas mp on mp.id = om.materia_prima_id
    where o.id = p_id;

  elsif p_origen = 'ajuste' then
    insert into movimientos_mp (fecha, materia_prima_id, bodega_id, tipo, kg, origen, origen_id)
    select a.fecha, a.materia_prima_id, coalesce(a.bodega_id, mp.bodega_id), 'ajuste', a.kg, 'ajuste', a.id
    from ajustes_mp a join materias_primas mp on mp.id = a.materia_prima_id
    where a.id = p_id;
  end if;

  select coalesce(array_agg(distinct x), '{}') into afectadas
  from unnest(afectadas || array(
    select materia_prima_id from movimientos_mp where origen = p_origen and origen_id = p_id
  )) as x;

  foreach m in array afectadas loop
    perform recalcular_mp(m);
  end loop;
end $$;

create or replace function trg_sync_inicial() returns trigger language plpgsql as $$
begin
  perform sincronizar_movimientos('inicial', coalesce(new.materia_prima_id, old.materia_prima_id));
  return null;
end $$;
create trigger sync_mov after insert or update or delete on inventario_inicial
  for each row execute function trg_sync_inicial();

-- ---------- Guardado en un solo paso (todo o nada) ----------
-- p_items = [{"materia_prima_id": 1, "kg": 1000, "costo_kg": 5.1}, …]
-- Corre con los permisos de quien llama: necesita permiso de Planta.
create or replace function guardar_inventario_inicial(p_fecha date, p_items jsonb) returns int
language plpgsql as $$
declare n int;
begin
  insert into inventario_inicial (materia_prima_id, fecha, kg, costo_kg)
  select (x->>'materia_prima_id')::bigint, p_fecha, (x->>'kg')::numeric, coalesce((x->>'costo_kg')::numeric, 0)
  from jsonb_array_elements(p_items) as x
  on conflict (materia_prima_id) do update
    set fecha = excluded.fecha, kg = excluded.kg, costo_kg = excluded.costo_kg;
  get diagnostics n = row_count;
  return n;
end $$;

-- p_items = [{"materia_prima_id": 1, "kg_fisicos": 980}, …]
-- Guarda el conteo y, si no coincide con el sistema, registra el ajuste por la diferencia.
create or replace function registrar_conteo(p_fecha date, p_items jsonb) returns table (materia text, kg_sistema numeric, kg_fisicos numeric, diferencia numeric)
language plpgsql as $$
declare
  x jsonb;
  c conteos_mp;
begin
  for x in select * from jsonb_array_elements(p_items) loop
    insert into conteos_mp (fecha, materia_prima_id, kg_fisicos)
    values (p_fecha, (x->>'materia_prima_id')::bigint, (x->>'kg_fisicos')::numeric)
    returning * into c;
    if round(c.kg_fisicos - c.kg_sistema, 2) <> 0 then
      insert into ajustes_mp (fecha, materia_prima_id, kg, motivo)
      values (p_fecha, c.materia_prima_id, round(c.kg_fisicos - c.kg_sistema, 2), 'Conteo físico del ' || to_char(p_fecha, 'DD/MM/YYYY'));
    end if;
    materia := (select nombre from materias_primas where id = c.materia_prima_id);
    kg_sistema := c.kg_sistema; kg_fisicos := c.kg_fisicos; diferencia := round(c.kg_fisicos - c.kg_sistema, 2);
    return next;
  end loop;
end $$;

revoke execute on function guardar_inventario_inicial(date, jsonb) from anon;
revoke execute on function registrar_conteo(date, jsonb) from anon;

-- Historial de conteos.
create or replace view v_conteos with (security_invoker = true) as
select c.id, c.fecha, mp.nombre as materia_prima, c.kg_sistema, c.kg_fisicos,
       round(c.kg_fisicos - c.kg_sistema, 2) as diferencia, pf.nombre as capturado_por, c.capturado_en
from conteos_mp c
join materias_primas mp on mp.id = c.materia_prima_id
left join perfiles pf on pf.id = c.capturado_por;

-- Existencias con el id (para capturar el conteo) y precio de referencia.
create or replace view v_existencias_mp with (security_invoker = true) as
select mp.id, mp.nombre, mp.categoria, b.nombre as bodega,
       coalesce(s.existencia_kg, 0) as existencia_kg,
       coalesce(s.costo_promedio, 0) as costo_promedio,
       round(coalesce(s.existencia_kg, 0) * coalesce(s.costo_promedio, 0), 2) as valor_inventario,
       mp.stock_minimo_kg,
       (mp.stock_minimo_kg is not null and coalesce(s.existencia_kg, 0) < mp.stock_minimo_kg) as bajo_minimo,
       mp.precio_referencia,
       ga.nombre as grupo_almacen
from materias_primas mp
left join saldos_mp s on s.materia_prima_id = mp.id
left join bodegas b on b.id = mp.bodega_id
left join grupos_almacen ga on ga.id = mp.grupo_almacen_id
where mp.activa;

-- >>>>>>>>>> migrations/0006_ordenes_produccion.sql
-- =====================================================================
-- 0006_ordenes_produccion.sql — Órdenes de producción con fórmula ajustable y extras
--
--   * Cada orden guarda los ingredientes que REALMENTE se usaron (kg por tonelada), copiados de la
--     fórmula y modificables. Si después cambia la fórmula base, las órdenes anteriores no cambian.
--   * Extras: medicamentos o ingredientes agregados aparte, en kg por tonelada o en kg totales.
--   * Opcional (permiso de Catálogos): guardar los cambios como la nueva fórmula base.
-- Las órdenes se guardan con guardar_orden() para que todo quede en un solo paso.
-- =====================================================================

create table orden_ingredientes (
  orden_id          bigint not null references ordenes_produccion (id) on delete cascade,
  materia_prima_id  bigint not null references materias_primas (id),
  kg_por_tonelada   numeric(10,4) not null check (kg_por_tonelada > 0),
  primary key (orden_id, materia_prima_id)
);

create table orden_extras (
  id                bigint generated always as identity primary key,
  orden_id          bigint not null references ordenes_produccion (id) on delete cascade,
  materia_prima_id  bigint not null references materias_primas (id),
  cantidad          numeric(12,4) not null check (cantidad > 0),
  unidad            text not null default 'kg_por_tonelada' check (unidad in ('kg_por_tonelada', 'kg_total')),
  nota              text
);

alter table ordenes_produccion add column formula_modificada boolean not null default false;

select aplicar_seguridad('orden_ingredientes', 'planta');
select aplicar_seguridad('orden_extras', 'planta');

create or replace function sincronizar_movimientos(p_origen text, p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare
  afectadas bigint[];
  m bigint;
begin
  select coalesce(array_agg(distinct materia_prima_id), '{}') into afectadas
  from movimientos_mp where origen = p_origen and origen_id = p_id;

  delete from movimientos_mp where origen = p_origen and origen_id = p_id;

  if p_origen = 'inicial' then
    insert into movimientos_mp (fecha, materia_prima_id, bodega_id, tipo, kg, precio_kg, origen, origen_id)
    select i.fecha, i.materia_prima_id, mp.bodega_id, 'inicial', i.kg, i.costo_kg, 'inicial', i.materia_prima_id
    from inventario_inicial i join materias_primas mp on mp.id = i.materia_prima_id
    where i.materia_prima_id = p_id and i.kg > 0;

  elsif p_origen = 'llegada' then
    insert into movimientos_mp (fecha, materia_prima_id, bodega_id, tipo, kg, precio_kg, origen, origen_id)
    select l.fecha, l.materia_prima_id, coalesce(l.bodega_id, mp.bodega_id), 'llegada', l.kg_neto, l.precio_kg, 'llegada', l.id
    from llegadas_mp l join materias_primas mp on mp.id = l.materia_prima_id
    where l.id = p_id;

  elsif p_origen = 'orden' then
    -- Ingredientes que realmente se usaron en la orden; si la orden no los tiene, los de la fórmula.
    insert into movimientos_mp (fecha, materia_prima_id, bodega_id, tipo, kg, origen, origen_id)
    select o.fecha, i.materia_prima_id, mp.bodega_id, 'consumo',
           -(i.kg_por_tonelada * o.kg_producidos / 1000), 'orden', o.id
    from ordenes_produccion o
    join lateral (
      select oi.materia_prima_id, oi.kg_por_tonelada from orden_ingredientes oi where oi.orden_id = o.id
      union all
      select fi.materia_prima_id, fi.kg_por_tonelada from formula_ingredientes fi
      where fi.formula_id = o.formula_id
        and not exists (select 1 from orden_ingredientes oi2 where oi2.orden_id = o.id)
    ) i on true
    join materias_primas mp on mp.id = i.materia_prima_id
    where o.id = p_id
    union all
    -- Medicación por tonelada (tabla de la versión 0002)
    select o.fecha, om.materia_prima_id, mp.bodega_id, 'consumo',
           -(om.kg_por_tonelada * o.kg_producidos / 1000), 'orden', o.id
    from ordenes_produccion o
    join orden_medicacion om on om.orden_id = o.id
    join materias_primas mp on mp.id = om.materia_prima_id
    where o.id = p_id
    union all
    -- Extras: medicamentos o ingredientes agregados aparte
    select o.fecha, e.materia_prima_id, mp.bodega_id, 'consumo',
           -(case e.unidad when 'kg_total' then e.cantidad else e.cantidad * o.kg_producidos / 1000 end), 'orden', o.id
    from ordenes_produccion o
    join orden_extras e on e.orden_id = o.id
    join materias_primas mp on mp.id = e.materia_prima_id
    where o.id = p_id;

  elsif p_origen = 'ajuste' then
    insert into movimientos_mp (fecha, materia_prima_id, bodega_id, tipo, kg, origen, origen_id)
    select a.fecha, a.materia_prima_id, coalesce(a.bodega_id, mp.bodega_id), 'ajuste', a.kg, 'ajuste', a.id
    from ajustes_mp a join materias_primas mp on mp.id = a.materia_prima_id
    where a.id = p_id;
  end if;

  select coalesce(array_agg(distinct x), '{}') into afectadas
  from unnest(afectadas || array(
    select materia_prima_id from movimientos_mp where origen = p_origen and origen_id = p_id
  )) as x;

  foreach m in array afectadas loop
    perform recalcular_mp(m);
  end loop;
end $$;

-- p_ingredientes = [{"materia_prima_id": 1, "kg_por_tonelada": 745}, …]   (vacío = usar la fórmula tal cual)
-- p_extras       = [{"materia_prima_id": 60, "cantidad": 1, "unidad": "kg_por_tonelada", "nota": "…"}, …]
-- p_orden_id     = null para una orden nueva; el id para corregir una existente.
create or replace function guardar_orden(
  p_fecha date, p_formula_id bigint, p_kg numeric,
  p_ingredientes jsonb default '[]', p_extras jsonb default '[]',
  p_notas text default null, p_actualizar_formula boolean default false, p_orden_id bigint default null
) returns bigint
language plpgsql as $$
declare
  v_id bigint;
  v_mod boolean;
begin
  if coalesce(p_kg, 0) <= 0 then raise exception 'Las toneladas producidas deben ser mayores a cero'; end if;

  -- ¿Lo usado es distinto de la fórmula base?
  select exists (
      select materia_prima_id, kg_por_tonelada::numeric(10,4) from formula_ingredientes where formula_id = p_formula_id
      except
      select (x->>'materia_prima_id')::bigint, (x->>'kg_por_tonelada')::numeric(10,4) from jsonb_array_elements(p_ingredientes) x
    ) or exists (
      select (x->>'materia_prima_id')::bigint, (x->>'kg_por_tonelada')::numeric(10,4) from jsonb_array_elements(p_ingredientes) x
      except
      select materia_prima_id, kg_por_tonelada::numeric(10,4) from formula_ingredientes where formula_id = p_formula_id
    )
  into v_mod;
  v_mod := v_mod and jsonb_array_length(p_ingredientes) > 0;

  if p_orden_id is null then
    insert into ordenes_produccion (fecha, formula_id, kg_producidos, notas, formula_modificada)
    values (p_fecha, p_formula_id, p_kg, nullif(trim(p_notas), ''), v_mod and not p_actualizar_formula)
    returning id into v_id;
  else
    update ordenes_produccion
      set fecha = p_fecha, formula_id = p_formula_id, kg_producidos = p_kg,
          notas = nullif(trim(p_notas), ''), formula_modificada = v_mod and not p_actualizar_formula
      where id = p_orden_id
      returning id into v_id;
    if v_id is null then raise exception 'No se encontró la orden % o no tienes permiso para cambiarla', p_orden_id; end if;
  end if;

  -- La orden siempre guarda su propia copia de ingredientes (si no mandan lista, la de la fórmula de hoy).
  delete from orden_ingredientes where orden_id = v_id;
  if jsonb_array_length(p_ingredientes) > 0 then
    insert into orden_ingredientes (orden_id, materia_prima_id, kg_por_tonelada)
    select v_id, (x->>'materia_prima_id')::bigint, (x->>'kg_por_tonelada')::numeric
    from jsonb_array_elements(p_ingredientes) x;
  else
    insert into orden_ingredientes (orden_id, materia_prima_id, kg_por_tonelada)
    select v_id, materia_prima_id, kg_por_tonelada from formula_ingredientes where formula_id = p_formula_id;
  end if;

  delete from orden_extras where orden_id = v_id;
  insert into orden_extras (orden_id, materia_prima_id, cantidad, unidad, nota)
  select v_id, (x->>'materia_prima_id')::bigint, (x->>'cantidad')::numeric,
         coalesce(x->>'unidad', 'kg_por_tonelada'), nullif(trim(x->>'nota'), '')
  from jsonb_array_elements(p_extras) x;

  if p_actualizar_formula and jsonb_array_length(p_ingredientes) > 0 then
    if not puede_capturar('catalogos') then
      raise exception 'Solo quien tiene permiso de Catálogos puede cambiar la fórmula base';
    end if;
    delete from formula_ingredientes where formula_id = p_formula_id;
    insert into formula_ingredientes (formula_id, materia_prima_id, kg_por_tonelada)
    select p_formula_id, (x->>'materia_prima_id')::bigint, (x->>'kg_por_tonelada')::numeric
    from jsonb_array_elements(p_ingredientes) x;
  end if;

  perform sincronizar_movimientos('orden', v_id);
  return v_id;
end $$;

revoke execute on function guardar_orden(date, bigint, numeric, jsonb, jsonb, text, boolean, bigint) from anon;

-- Órdenes con su costo.
create or replace view v_ordenes with (security_invoker = true) as
select o.id, o.fecha, o.formula_id, f.nombre as formula, f.especie, o.kg_producidos, o.notas,
       o.formula_modificada,
       (select count(*) from orden_extras e where e.orden_id = o.id) as extras,
       coalesce(c.costo_mp, 0) as costo_mp,
       case when o.kg_producidos > 0 then round(coalesce(c.costo_mp, 0) / o.kg_producidos, 4) end as costo_kg,
       pf.nombre as capturado_por, o.capturado_en
from ordenes_produccion o
join formulas f on f.id = o.formula_id
left join perfiles pf on pf.id = o.capturado_por
left join lateral (
  select round(sum(-m.kg * m.costo_kg), 2) as costo_mp
  from movimientos_mp m where m.origen = 'orden' and m.origen_id = o.id
) c on true;

-- Lo que consumió cada orden.
create or replace view v_orden_consumos with (security_invoker = true) as
select m.origen_id as orden_id, mp.id as materia_prima_id, mp.nombre as materia_prima, mp.categoria,
       round(sum(-m.kg), 2) as kg, max(m.costo_kg) as costo_kg, round(sum(-m.kg * m.costo_kg), 2) as importe,
       exists (select 1 from orden_extras e where e.orden_id = m.origen_id and e.materia_prima_id = mp.id) as es_extra
from movimientos_mp m
join materias_primas mp on mp.id = m.materia_prima_id
where m.origen = 'orden'
group by m.origen_id, mp.id;


-- >>>>>>>>>> migrations/0007_contratos_granos.sql
-- =====================================================================
-- 0007_contratos_granos.sql — Contratos de materia prima y su corte con las llegadas
--
--   * Contrato: proveedor, materia prima, kg contratados, precio (MXN o USD), vigencia.
--   * Cada llegada puede ligarse a un contrato; lo surtido = suma de sus llegadas.
--   * Materias que requieren contrato (sorgo, maíz, pasta de soya): alerta si no hay contrato abierto
--     y cobertura en días según el consumo de los últimos 30 días.
-- =====================================================================

create table contratos_mp (
  id                bigint generated always as identity primary key,
  folio             text,
  proveedor_id      bigint not null references proveedores (id),
  materia_prima_id  bigint not null references materias_primas (id),
  fecha             date not null default current_date,           -- fecha en que se cerró el contrato
  kg_contratados    numeric(14,2) not null check (kg_contratados > 0),
  moneda            text not null default 'MXN' check (moneda in ('MXN', 'USD')),
  precio            numeric(12,4) not null check (precio >= 0),    -- por kg, en la moneda del contrato, con flete si aplica
  fecha_inicio      date,                                          -- desde cuándo se puede surtir
  fecha_fin         date,                                          -- fecha límite de entrega
  estado            text not null default 'abierto' check (estado in ('abierto', 'cerrado', 'cancelado')),
  notas             text,
  capturado_por     uuid references auth.users (id),
  capturado_en      timestamptz,
  modificado_en     timestamptz,
  check (fecha_fin is null or fecha_inicio is null or fecha_fin >= fecha_inicio)
);
create trigger captura before insert or update on contratos_mp for each row execute function marcar_captura();
select aplicar_seguridad('contratos_mp', 'planta');
-- Finanzas también puede capturar y editar contratos.
create policy capturar_finanzas on contratos_mp for insert to authenticated with check (puede_capturar('finanzas'));
create policy editar_finanzas on contratos_mp for update to authenticated
  using (puede_capturar('finanzas')) with check (puede_capturar('finanzas'));

alter table llegadas_mp add column contrato_id bigint references contratos_mp (id);
alter table llegadas_mp add column tipo_cambio numeric(10,4) check (tipo_cambio > 0);   -- si el contrato es en USD
create index on llegadas_mp (contrato_id);

-- La llegada debe ser de la misma materia prima que su contrato, y el contrato no puede estar cancelado.
create or replace function trg_validar_contrato_llegada() returns trigger language plpgsql as $$
declare c record;
begin
  if new.contrato_id is null then return new; end if;
  select materia_prima_id, estado into c from contratos_mp where id = new.contrato_id;
  if c.materia_prima_id is distinct from new.materia_prima_id then
    raise exception 'El contrato es de otra materia prima';
  end if;
  if c.estado = 'cancelado' then
    raise exception 'El contrato está cancelado';
  end if;
  return new;
end $$;
create trigger validar_contrato before insert or update on llegadas_mp
  for each row execute function trg_validar_contrato_llegada();

-- Materias primas que deben tener contrato vigente.
alter table materias_primas add column requiere_contrato boolean not null default false;
update materias_primas set requiere_contrato = true where nombre in ('SORGO', 'MAIZ', 'PASTA DE SOYA');

-- ---------- Corte de contratos ----------
create or replace view v_contratos with (security_invoker = true) as
select c.id, c.folio, c.fecha, c.proveedor_id, pr.nombre as proveedor, c.materia_prima_id, mp.nombre as materia_prima,
       c.kg_contratados, c.moneda, c.precio, c.fecha_inicio, c.fecha_fin, c.estado, c.notas,
       coalesce(s.kg, 0) as kg_surtidos,
       greatest(c.kg_contratados - coalesce(s.kg, 0), 0) as kg_pendientes,
       round(100 * coalesce(s.kg, 0) / c.kg_contratados, 1) as pct_surtido,
       coalesce(s.n, 0) as llegadas, s.ultima as ultima_llegada,
       case when c.estado <> 'abierto' then c.estado
            when coalesce(s.kg, 0) >= c.kg_contratados then 'surtido'
            when c.fecha_fin < current_date then 'vencido'
            else 'abierto' end as estado_actual,
       c.fecha_fin - current_date as dias_para_vencer,
       pf.nombre as capturado_por
from contratos_mp c
join proveedores pr on pr.id = c.proveedor_id
join materias_primas mp on mp.id = c.materia_prima_id
left join perfiles pf on pf.id = c.capturado_por
left join lateral (
  select sum(l.kg_neto) as kg, count(*) as n, max(l.fecha) as ultima
  from llegadas_mp l where l.contrato_id = c.id
) s on true;

-- ---------- Cobertura de las materias que requieren contrato ----------
create or replace view v_cobertura_mp with (security_invoker = true) as
with consumo as (
  select materia_prima_id, sum(-kg) / 30.0 as kg_dia
  from movimientos_mp
  where tipo = 'consumo' and fecha > current_date - 30
  group by materia_prima_id
), pendiente as (
  select materia_prima_id, sum(kg_pendientes) as kg, count(*) as contratos
  from v_contratos where estado_actual = 'abierto'
  group by materia_prima_id
)
select mp.id, mp.nombre,
       coalesce(s.existencia_kg, 0) as existencia_kg,
       coalesce(p.kg, 0) as kg_contratados_pendientes,
       coalesce(p.contratos, 0) as contratos_abiertos,
       round(coalesce(c.kg_dia, 0), 2) as consumo_kg_dia,
       case when c.kg_dia > 0 then greatest(0, floor(coalesce(s.existencia_kg, 0) / c.kg_dia)) end as dias_existencia,
       case when c.kg_dia > 0 then greatest(0, floor((greatest(coalesce(s.existencia_kg, 0), 0) + coalesce(p.kg, 0)) / c.kg_dia)) end as dias_cobertura
from materias_primas mp
left join saldos_mp s on s.materia_prima_id = mp.id
left join consumo c on c.materia_prima_id = mp.id
left join pendiente p on p.materia_prima_id = mp.id
where mp.requiere_contrato and mp.activa;

-- Historial de llegadas con su contrato (columnas nuevas al final).
create or replace view v_llegadas with (security_invoker = true) as
select l.id, l.fecha, l.kg_bruto, l.kg_tara, l.kg_neto, l.humedad_pct, l.precio_kg, l.total,
       l.factura, l.boleta, l.notas, l.capturado_en,
       l.materia_prima_id, mp.nombre as materia_prima,
       l.proveedor_id, pr.nombre as proveedor,
       l.bodega_id, b.nombre as bodega,
       pf.nombre as capturado_por,
       l.contrato_id, coalesce(c.folio, '#' || c.id) as contrato, l.tipo_cambio
from llegadas_mp l
join materias_primas mp on mp.id = l.materia_prima_id
left join proveedores pr on pr.id = l.proveedor_id
left join bodegas b on b.id = l.bodega_id
left join perfiles pf on pf.id = l.capturado_por
left join contratos_mp c on c.id = l.contrato_id;

alter publication supabase_realtime add table contratos_mp;

-- >>>>>>>>>> migrations/0008_orden_granja_destino.sql
-- =====================================================================
-- 0008_orden_granja_destino.sql — Granja a la que va cada orden de producción
--   Mientras no estén las salidas a granja por caseta, la orden indica la granja destino.
--   Opcional: una orden puede quedar sin granja (por ejemplo, producción para inventario).
-- =====================================================================

alter table ordenes_produccion add column granja_id bigint references granjas (id);
create index on ordenes_produccion (granja_id);

-- Se reemplaza guardar_orden() con el parámetro nuevo p_granja_id (al final, opcional).
drop function guardar_orden(date, bigint, numeric, jsonb, jsonb, text, boolean, bigint);

create or replace function guardar_orden(
  p_fecha date, p_formula_id bigint, p_kg numeric,
  p_ingredientes jsonb default '[]', p_extras jsonb default '[]',
  p_notas text default null, p_actualizar_formula boolean default false, p_orden_id bigint default null,
  p_granja_id bigint default null
) returns bigint
language plpgsql as $$
declare
  v_id bigint;
  v_mod boolean;
begin
  if coalesce(p_kg, 0) <= 0 then raise exception 'Las toneladas producidas deben ser mayores a cero'; end if;

  -- ¿Lo usado es distinto de la fórmula base?
  select exists (
      select materia_prima_id, kg_por_tonelada::numeric(10,4) from formula_ingredientes where formula_id = p_formula_id
      except
      select (x->>'materia_prima_id')::bigint, (x->>'kg_por_tonelada')::numeric(10,4) from jsonb_array_elements(p_ingredientes) x
    ) or exists (
      select (x->>'materia_prima_id')::bigint, (x->>'kg_por_tonelada')::numeric(10,4) from jsonb_array_elements(p_ingredientes) x
      except
      select materia_prima_id, kg_por_tonelada::numeric(10,4) from formula_ingredientes where formula_id = p_formula_id
    )
  into v_mod;
  v_mod := v_mod and jsonb_array_length(p_ingredientes) > 0;

  if p_orden_id is null then
    insert into ordenes_produccion (fecha, formula_id, kg_producidos, notas, formula_modificada, granja_id)
    values (p_fecha, p_formula_id, p_kg, nullif(trim(p_notas), ''), v_mod and not p_actualizar_formula, p_granja_id)
    returning id into v_id;
  else
    update ordenes_produccion
      set fecha = p_fecha, formula_id = p_formula_id, kg_producidos = p_kg,
          notas = nullif(trim(p_notas), ''), formula_modificada = v_mod and not p_actualizar_formula,
          granja_id = p_granja_id
      where id = p_orden_id
      returning id into v_id;
    if v_id is null then raise exception 'No se encontró la orden % o no tienes permiso para cambiarla', p_orden_id; end if;
  end if;

  -- La orden siempre guarda su propia copia de ingredientes (si no mandan lista, la de la fórmula de hoy).
  delete from orden_ingredientes where orden_id = v_id;
  if jsonb_array_length(p_ingredientes) > 0 then
    insert into orden_ingredientes (orden_id, materia_prima_id, kg_por_tonelada)
    select v_id, (x->>'materia_prima_id')::bigint, (x->>'kg_por_tonelada')::numeric
    from jsonb_array_elements(p_ingredientes) x;
  else
    insert into orden_ingredientes (orden_id, materia_prima_id, kg_por_tonelada)
    select v_id, materia_prima_id, kg_por_tonelada from formula_ingredientes where formula_id = p_formula_id;
  end if;

  delete from orden_extras where orden_id = v_id;
  insert into orden_extras (orden_id, materia_prima_id, cantidad, unidad, nota)
  select v_id, (x->>'materia_prima_id')::bigint, (x->>'cantidad')::numeric,
         coalesce(x->>'unidad', 'kg_por_tonelada'), nullif(trim(x->>'nota'), '')
  from jsonb_array_elements(p_extras) x;

  if p_actualizar_formula and jsonb_array_length(p_ingredientes) > 0 then
    if not puede_capturar('catalogos') then
      raise exception 'Solo quien tiene permiso de Catálogos puede cambiar la fórmula base';
    end if;
    delete from formula_ingredientes where formula_id = p_formula_id;
    insert into formula_ingredientes (formula_id, materia_prima_id, kg_por_tonelada)
    select p_formula_id, (x->>'materia_prima_id')::bigint, (x->>'kg_por_tonelada')::numeric
    from jsonb_array_elements(p_ingredientes) x;
  end if;

  perform sincronizar_movimientos('orden', v_id);
  return v_id;
end $$;

revoke execute on function guardar_orden(date, bigint, numeric, jsonb, jsonb, text, boolean, bigint, bigint) from anon;

-- Órdenes con su granja destino (columnas nuevas al final).
create or replace view v_ordenes with (security_invoker = true) as
select o.id, o.fecha, o.formula_id, f.nombre as formula, f.especie, o.kg_producidos, o.notas,
       o.formula_modificada,
       (select count(*) from orden_extras e where e.orden_id = o.id) as extras,
       coalesce(c.costo_mp, 0) as costo_mp,
       case when o.kg_producidos > 0 then round(coalesce(c.costo_mp, 0) / o.kg_producidos, 4) end as costo_kg,
       pf.nombre as capturado_por, o.capturado_en,
       o.granja_id, g.nombre as granja
from ordenes_produccion o
join formulas f on f.id = o.formula_id
left join granjas g on g.id = o.granja_id
left join perfiles pf on pf.id = o.capturado_por
left join lateral (
  select round(sum(-m.kg * m.costo_kg), 2) as costo_mp
  from movimientos_mp m where m.origen = 'orden' and m.origen_id = o.id
) c on true;

-- Producción por granja destino y fórmula, por día.
create or replace view v_produccion_granja with (security_invoker = true) as
select o.fecha, coalesce(g.nombre, 'Sin granja') as granja, f.nombre as formula, f.especie,
       count(*) as ordenes, sum(o.kg_producidos) as kg
from ordenes_produccion o
join formulas f on f.id = o.formula_id
left join granjas g on g.id = o.granja_id
group by o.fecha, g.nombre, f.nombre, f.especie;

-- >>>>>>>>>> migrations/0009_orden_area.sql
-- =====================================================================
-- 0009_orden_area.sql — Área a la que va cada orden (cerdos, aves, ganado, borregos)
--   Por omisión, la de la fórmula; se puede cambiar en la orden.
-- =====================================================================

alter table ordenes_produccion add column area area_productiva;
update ordenes_produccion o set area = f.especie::area_productiva
from formulas f where f.id = o.formula_id and f.especie in ('cerdos', 'aves', 'ganado', 'borregos');
create index on ordenes_produccion (area, fecha);

drop function guardar_orden(date, bigint, numeric, jsonb, jsonb, text, boolean, bigint, bigint);

create or replace function guardar_orden(
  p_fecha date, p_formula_id bigint, p_kg numeric,
  p_ingredientes jsonb default '[]', p_extras jsonb default '[]',
  p_notas text default null, p_actualizar_formula boolean default false, p_orden_id bigint default null,
  p_granja_id bigint default null, p_area text default null
) returns bigint
language plpgsql as $$
declare
  v_id bigint;
  v_mod boolean;
  v_area area_productiva;
begin
  -- Área: la que mandan; si no, la de la fórmula.
  v_area := coalesce(nullif(p_area, '')::area_productiva,
    (select case when especie in ('cerdos', 'aves', 'ganado', 'borregos') then especie::area_productiva end from formulas where id = p_formula_id));
  if coalesce(p_kg, 0) <= 0 then raise exception 'Las toneladas producidas deben ser mayores a cero'; end if;

  -- ¿Lo usado es distinto de la fórmula base?
  select exists (
      select materia_prima_id, kg_por_tonelada::numeric(10,4) from formula_ingredientes where formula_id = p_formula_id
      except
      select (x->>'materia_prima_id')::bigint, (x->>'kg_por_tonelada')::numeric(10,4) from jsonb_array_elements(p_ingredientes) x
    ) or exists (
      select (x->>'materia_prima_id')::bigint, (x->>'kg_por_tonelada')::numeric(10,4) from jsonb_array_elements(p_ingredientes) x
      except
      select materia_prima_id, kg_por_tonelada::numeric(10,4) from formula_ingredientes where formula_id = p_formula_id
    )
  into v_mod;
  v_mod := v_mod and jsonb_array_length(p_ingredientes) > 0;

  if p_orden_id is null then
    insert into ordenes_produccion (fecha, formula_id, kg_producidos, notas, formula_modificada, granja_id, area)
    values (p_fecha, p_formula_id, p_kg, nullif(trim(p_notas), ''), v_mod and not p_actualizar_formula, p_granja_id, v_area)
    returning id into v_id;
  else
    update ordenes_produccion
      set fecha = p_fecha, formula_id = p_formula_id, kg_producidos = p_kg,
          notas = nullif(trim(p_notas), ''), formula_modificada = v_mod and not p_actualizar_formula,
          granja_id = p_granja_id, area = v_area
      where id = p_orden_id
      returning id into v_id;
    if v_id is null then raise exception 'No se encontró la orden % o no tienes permiso para cambiarla', p_orden_id; end if;
  end if;

  -- La orden siempre guarda su propia copia de ingredientes (si no mandan lista, la de la fórmula de hoy).
  delete from orden_ingredientes where orden_id = v_id;
  if jsonb_array_length(p_ingredientes) > 0 then
    insert into orden_ingredientes (orden_id, materia_prima_id, kg_por_tonelada)
    select v_id, (x->>'materia_prima_id')::bigint, (x->>'kg_por_tonelada')::numeric
    from jsonb_array_elements(p_ingredientes) x;
  else
    insert into orden_ingredientes (orden_id, materia_prima_id, kg_por_tonelada)
    select v_id, materia_prima_id, kg_por_tonelada from formula_ingredientes where formula_id = p_formula_id;
  end if;

  delete from orden_extras where orden_id = v_id;
  insert into orden_extras (orden_id, materia_prima_id, cantidad, unidad, nota)
  select v_id, (x->>'materia_prima_id')::bigint, (x->>'cantidad')::numeric,
         coalesce(x->>'unidad', 'kg_por_tonelada'), nullif(trim(x->>'nota'), '')
  from jsonb_array_elements(p_extras) x;

  if p_actualizar_formula and jsonb_array_length(p_ingredientes) > 0 then
    if not puede_capturar('catalogos') then
      raise exception 'Solo quien tiene permiso de Catálogos puede cambiar la fórmula base';
    end if;
    delete from formula_ingredientes where formula_id = p_formula_id;
    insert into formula_ingredientes (formula_id, materia_prima_id, kg_por_tonelada)
    select p_formula_id, (x->>'materia_prima_id')::bigint, (x->>'kg_por_tonelada')::numeric
    from jsonb_array_elements(p_ingredientes) x;
  end if;

  perform sincronizar_movimientos('orden', v_id);
  return v_id;
end $$;

revoke execute on function guardar_orden(date, bigint, numeric, jsonb, jsonb, text, boolean, bigint, bigint, text) from anon;

create or replace view v_ordenes with (security_invoker = true) as
select o.id, o.fecha, o.formula_id, f.nombre as formula, f.especie, o.kg_producidos, o.notas,
       o.formula_modificada,
       (select count(*) from orden_extras e where e.orden_id = o.id) as extras,
       coalesce(c.costo_mp, 0) as costo_mp,
       case when o.kg_producidos > 0 then round(coalesce(c.costo_mp, 0) / o.kg_producidos, 4) end as costo_kg,
       pf.nombre as capturado_por, o.capturado_en,
       o.granja_id, g.nombre as granja, o.area
from ordenes_produccion o
join formulas f on f.id = o.formula_id
left join granjas g on g.id = o.granja_id
left join perfiles pf on pf.id = o.capturado_por
left join lateral (
  select round(sum(-m.kg * m.costo_kg), 2) as costo_mp
  from movimientos_mp m where m.origen = 'orden' and m.origen_id = o.id
) c on true;

drop view v_produccion_granja;
create view v_produccion_granja with (security_invoker = true) as
select o.fecha, o.area, coalesce(g.nombre, 'Sin granja') as granja, f.nombre as formula,
       count(*) as ordenes, sum(o.kg_producidos) as kg
from ordenes_produccion o
join formulas f on f.id = o.formula_id
left join granjas g on g.id = o.granja_id
group by o.fecha, o.area, g.nombre, f.nombre;

-- Qué áreas tiene cada granja (para filtrar la lista de granjas en la pantalla).
create or replace view v_granja_areas with (security_invoker = true) as
select distinct g.id as granja_id, g.nombre as granja, g.activa, ga.area
from granjas g join granja_areas ga on ga.granja_id = g.id;

-- >>>>>>>>>> migrations/0010_pesada_real.sql
-- =====================================================================
-- 0010_pesada_real.sql — Kg solicitados y kg reales de la pesada en cada orden
--
--   kg_solicitados : lo que se pidió producir.
--   kg_reales      : el total del lote en la báscula (se puede capturar después).
--   kg_producidos  : lo que cuenta para el inventario = kg_reales si ya hay pesada; si no, kg_solicitados.
--                    Al capturar o corregir la pesada, la materia prima se recalcula sola
--                    (los ingredientes se descuentan en proporción al total).
--   Cualquier capturista de planta puede modificar la orden; queda quién y cuándo.
-- =====================================================================

alter table ordenes_produccion add column kg_solicitados numeric(14,2) check (kg_solicitados > 0);
alter table ordenes_produccion add column kg_reales numeric(14,2) check (kg_reales > 0);
alter table ordenes_produccion add column modificado_por uuid references auth.users (id);

-- Las órdenes que ya existían: lo producido se toma como solicitado y como pesada real.
update ordenes_produccion set kg_solicitados = kg_producidos, kg_reales = kg_producidos;
alter table ordenes_produccion alter column kg_solicitados set not null;

-- kg_producidos siempre se calcula; y se registra quién modificó.
create or replace function trg_kg_orden() returns trigger language plpgsql as $$
begin
  new.kg_producidos := coalesce(new.kg_reales, new.kg_solicitados, new.kg_producidos);
  if new.kg_solicitados is null then new.kg_solicitados := new.kg_producidos; end if;
  if tg_op = 'UPDATE' then new.modificado_por := auth.uid(); end if;
  return new;
end $$;
create trigger kg_orden before insert or update on ordenes_produccion
  for each row execute function trg_kg_orden();

-- Al editar una orden se reemplazan sus ingredientes y extras: planta debe poder borrarlos.
create policy borrar_planta on orden_ingredientes for delete to authenticated using (puede_capturar('planta'));
create policy borrar_planta on orden_extras for delete to authenticated using (puede_capturar('planta'));

-- Registrar o corregir solo la pesada real (sin tocar ingredientes).
create or replace function registrar_pesada(p_orden_id bigint, p_kg_reales numeric) returns void
language plpgsql as $$
begin
  if p_kg_reales is not null and p_kg_reales <= 0 then raise exception 'Los kg reales deben ser mayores a cero'; end if;
  update ordenes_produccion set kg_reales = p_kg_reales where id = p_orden_id;
  if not found then raise exception 'No se encontró la orden % o no tienes permiso para cambiarla', p_orden_id; end if;
end $$;
revoke execute on function registrar_pesada(bigint, numeric) from anon;

drop function guardar_orden(date, bigint, numeric, jsonb, jsonb, text, boolean, bigint, bigint, text);

create or replace function guardar_orden(
  p_fecha date, p_formula_id bigint, p_kg numeric,
  p_ingredientes jsonb default '[]', p_extras jsonb default '[]',
  p_notas text default null, p_actualizar_formula boolean default false, p_orden_id bigint default null,
  p_granja_id bigint default null, p_area text default null, p_kg_reales numeric default null
) returns bigint
language plpgsql as $$
declare
  v_id bigint;
  v_mod boolean;
  v_area area_productiva;
begin
  -- Área: la que mandan; si no, la de la fórmula.
  v_area := coalesce(nullif(p_area, '')::area_productiva,
    (select case when especie in ('cerdos', 'aves', 'ganado', 'borregos') then especie::area_productiva end from formulas where id = p_formula_id));
  if coalesce(p_kg, 0) <= 0 then raise exception 'Los kg solicitados deben ser mayores a cero'; end if;
  if p_kg_reales is not null and p_kg_reales <= 0 then raise exception 'Los kg reales deben ser mayores a cero'; end if;

  -- ¿Lo usado es distinto de la fórmula base?
  select exists (
      select materia_prima_id, kg_por_tonelada::numeric(10,4) from formula_ingredientes where formula_id = p_formula_id
      except
      select (x->>'materia_prima_id')::bigint, (x->>'kg_por_tonelada')::numeric(10,4) from jsonb_array_elements(p_ingredientes) x
    ) or exists (
      select (x->>'materia_prima_id')::bigint, (x->>'kg_por_tonelada')::numeric(10,4) from jsonb_array_elements(p_ingredientes) x
      except
      select materia_prima_id, kg_por_tonelada::numeric(10,4) from formula_ingredientes where formula_id = p_formula_id
    )
  into v_mod;
  v_mod := v_mod and jsonb_array_length(p_ingredientes) > 0;

  if p_orden_id is null then
    insert into ordenes_produccion (fecha, formula_id, kg_solicitados, kg_reales, kg_producidos, notas, formula_modificada, granja_id, area)
    values (p_fecha, p_formula_id, p_kg, p_kg_reales, coalesce(p_kg_reales, p_kg), nullif(trim(p_notas), ''), v_mod and not p_actualizar_formula, p_granja_id, v_area)
    returning id into v_id;
  else
    update ordenes_produccion
      set fecha = p_fecha, formula_id = p_formula_id, kg_solicitados = p_kg, kg_reales = p_kg_reales,
          kg_producidos = coalesce(p_kg_reales, p_kg),
          notas = nullif(trim(p_notas), ''), formula_modificada = v_mod and not p_actualizar_formula,
          granja_id = p_granja_id, area = v_area
      where id = p_orden_id
      returning id into v_id;
    if v_id is null then raise exception 'No se encontró la orden % o no tienes permiso para cambiarla', p_orden_id; end if;
  end if;

  -- La orden siempre guarda su propia copia de ingredientes (si no mandan lista, la de la fórmula de hoy).
  delete from orden_ingredientes where orden_id = v_id;
  if jsonb_array_length(p_ingredientes) > 0 then
    insert into orden_ingredientes (orden_id, materia_prima_id, kg_por_tonelada)
    select v_id, (x->>'materia_prima_id')::bigint, (x->>'kg_por_tonelada')::numeric
    from jsonb_array_elements(p_ingredientes) x;
  else
    insert into orden_ingredientes (orden_id, materia_prima_id, kg_por_tonelada)
    select v_id, materia_prima_id, kg_por_tonelada from formula_ingredientes where formula_id = p_formula_id;
  end if;

  delete from orden_extras where orden_id = v_id;
  insert into orden_extras (orden_id, materia_prima_id, cantidad, unidad, nota)
  select v_id, (x->>'materia_prima_id')::bigint, (x->>'cantidad')::numeric,
         coalesce(x->>'unidad', 'kg_por_tonelada'), nullif(trim(x->>'nota'), '')
  from jsonb_array_elements(p_extras) x;

  if p_actualizar_formula and jsonb_array_length(p_ingredientes) > 0 then
    if not puede_capturar('catalogos') then
      raise exception 'Solo quien tiene permiso de Catálogos puede cambiar la fórmula base';
    end if;
    delete from formula_ingredientes where formula_id = p_formula_id;
    insert into formula_ingredientes (formula_id, materia_prima_id, kg_por_tonelada)
    select p_formula_id, (x->>'materia_prima_id')::bigint, (x->>'kg_por_tonelada')::numeric
    from jsonb_array_elements(p_ingredientes) x;
  end if;

  perform sincronizar_movimientos('orden', v_id);
  return v_id;
end $$;

revoke execute on function guardar_orden(date, bigint, numeric, jsonb, jsonb, text, boolean, bigint, bigint, text, numeric) from anon;

-- Órdenes con solicitado, real y diferencia (columnas nuevas al final).
create or replace view v_ordenes with (security_invoker = true) as
select o.id, o.fecha, o.formula_id, f.nombre as formula, f.especie, o.kg_producidos, o.notas,
       o.formula_modificada,
       (select count(*) from orden_extras e where e.orden_id = o.id) as extras,
       coalesce(c.costo_mp, 0) as costo_mp,
       case when o.kg_producidos > 0 then round(coalesce(c.costo_mp, 0) / o.kg_producidos, 4) end as costo_kg,
       pf.nombre as capturado_por, o.capturado_en,
       o.granja_id, g.nombre as granja, o.area,
       o.kg_solicitados, o.kg_reales,
       o.kg_reales - o.kg_solicitados as kg_diferencia,
       case when o.kg_reales is not null and o.kg_solicitados > 0
            then round(100 * (o.kg_reales - o.kg_solicitados) / o.kg_solicitados, 2) end as pct_diferencia,
       (o.kg_reales is null) as pendiente_pesada,
       pm.nombre as modificado_por, o.modificado_en
from ordenes_produccion o
join formulas f on f.id = o.formula_id
left join granjas g on g.id = o.granja_id
left join perfiles pf on pf.id = o.capturado_por
left join perfiles pm on pm.id = o.modificado_por
left join lateral (
  select round(sum(-m.kg * m.costo_kg), 2) as costo_mp
  from movimientos_mp m where m.origen = 'orden' and m.origen_id = o.id
) c on true;


-- Ingredientes guardados en cada orden (para editarla).
create or replace view v_orden_ingredientes with (security_invoker = true) as
select oi.orden_id, oi.materia_prima_id, mp.nombre as materia_prima, oi.kg_por_tonelada
from orden_ingredientes oi join materias_primas mp on mp.id = oi.materia_prima_id;

-- >>>>>>>>>> migrations/0011_casetas_secciones.sql
-- =====================================================================
-- 0011_casetas_secciones.sql — Casetas con sección, unidad de capacidad y notas
--   Rodadero y San Pablo repiten "Caseta 1" en varias secciones: la caseta se identifica por
--   granja + área + sección + nombre. La capacidad puede ser en cerdos, camas, corrales, salas,
--   cacheteras, gallinas, borregos, vientres…
-- =====================================================================

alter table casetas add column seccion text;
alter table casetas add column unidad_capacidad text not null default 'animales';
alter table casetas add column notas text;
alter table casetas add column orden int not null default 0;

alter table casetas drop constraint casetas_granja_id_nombre_key;
create unique index casetas_unica on casetas (granja_id, area, coalesce(seccion, ''), nombre);

-- Casetas con sus tolvas, para las pantallas.
create or replace view v_casetas with (security_invoker = true) as
select c.id, c.granja_id, g.nombre as granja, g.activa as granja_activa, c.area, c.seccion, c.nombre, c.uso,
       c.capacidad_animales as capacidad, c.unidad_capacidad, c.notas, c.activa, c.orden,
       count(t.id) filter (where t.activa) as tolvas,
       coalesce(sum(t.capacidad_kg) filter (where t.activa), 0) as capacidad_tolvas_kg
from casetas c
join granjas g on g.id = c.granja_id
left join tolvas t on t.caseta_id = c.id
group by c.id, g.nombre, g.activa;

-- >>>>>>>>>> migrations/0012_superficie_granjas.sql
-- =====================================================================
-- 0012_superficie_granjas.sql — Superficie y notas por granja (berries se mide en hectáreas)
-- =====================================================================
alter table granjas add column superficie_ha numeric(10,2) check (superficie_ha > 0);
alter table granjas add column notas text;

-- >>>>>>>>>> datos/0001_casetas_tolvas.sql
-- CARGA DE CASETAS Y TOLVAS v3 (19-nov-2026) — generado por scripts/generar_casetas.py desde CAPACIDADES.xlsx.
-- Se puede volver a correr: actualiza casetas y tolvas sin duplicar. No usa tablas auxiliares.

-- 1) Bellavista: arándanos, 10 hectáreas.
insert into granjas (nombre, superficie_ha, notas) values ('Bellavista', 10, 'Arándanos')
on conflict (nombre) do update set superficie_ha = excluded.superficie_ha, notas = excluded.notas;

-- 2) Áreas que faltaban.
insert into granja_areas (granja_id, area, subarea)
select g.id, x.area::area_productiva, x.subarea from (values
  ('Rodadero', 'borregos', null), ('Palenque', 'cerdos', 'sitio2'), ('Palenque', 'cerdos', 'sitio3'),
  ('Bellavista', 'berries', 'arándano')
) as x (granja, area, subarea) join granjas g on g.nombre = x.granja
on conflict do nothing;

-- 3) Casetas y sus tolvas, en una sola instrucción. La capacidad de tolva es la de CADA tolva.
with datos (granja, area, seccion, nombre, uso, capacidad, unidad, tolvas, ton_tolvas, notas, orden) as (values
    ('Ramari', 'cerdos', null, 'Caseta 1', 'engorda', 900, 'cerdos', 1, 10, null, 0),
    ('Ramari', 'cerdos', null, 'Caseta 2', 'engorda', 850, 'cerdos', 1, 10, null, 1),
    ('Ramari', 'cerdos', null, 'Caseta 4', 'engorda', 500, 'cerdos', 1, 7, null, 2),
    ('Ramari', 'cerdos', null, 'Caseta 5', 'engorda', 500, 'cerdos', 1, 7, null, 3),
    ('Ramari', 'cerdos', null, 'Caseta 6', 'engorda', 950, 'cerdos', 1, 10, null, 4),
    ('Ramari', 'cerdos', null, 'Caseta 7', 'engorda', 1100, 'cerdos', 1, 15, null, 5),
    ('Ramari', 'borregos', null, 'Caseta 3', 'engorda', 200, 'borregos', 0, 0, 'A granel, se manda de planta', 6),
    ('Ramari', 'borregos', null, 'Caseta adicional', 'engorda', 150, 'borregos', 0, 0, 'Solo se usa cuando se llena la caseta 3', 7),
    ('Ramari', 'borregos', null, 'Pie de cría', 'pie de cría', 108, 'borregos', 0, 0, '100 vientres y 8 sementales', 8),
    ('Rodadero', 'cerdos', 'Sección 1', 'Caseta 1', 'engorda', 1100, 'cerdos', 1, 15, null, 9),
    ('Rodadero', 'cerdos', 'Sección 1', 'Caseta 2', 'engorda', 1100, 'cerdos', 1, 15, null, 10),
    ('Rodadero', 'cerdos', 'Sección 1', 'Caseta 3', 'engorda', 1100, 'cerdos', 1, 15, null, 11),
    ('Rodadero', 'cerdos', 'Sección 1', 'Caseta 4', 'engorda', 1100, 'cerdos', 1, 15, null, 12),
    ('Rodadero', 'cerdos', 'Sección 1', 'Caseta 5', 'engorda', 1100, 'cerdos', 1, 15, null, 13),
    ('Rodadero', 'cerdos', 'Sección 1', 'Caseta 6', 'engorda', 1100, 'cerdos', 1, 15, null, 14),
    ('Rodadero', 'cerdos', 'Sección 2', 'Caseta 1', 'engorda', 1100, 'cerdos', 1, 15, null, 15),
    ('Rodadero', 'cerdos', 'Sección 2', 'Caseta 2', 'engorda', 1100, 'cerdos', 1, 15, null, 16),
    ('Rodadero', 'cerdos', 'Sección 2', 'Caseta 3', 'engorda', 1100, 'cerdos', 1, 15, null, 17),
    ('Rodadero', 'cerdos', 'Sección 2', 'Caseta 4', 'engorda', 1100, 'cerdos', 1, 15, null, 18),
    ('Rodadero', 'cerdos', 'Sección 2', 'Caseta 5', 'engorda', 1100, 'cerdos', 1, 15, null, 19),
    ('Rodadero', 'cerdos', 'Sección 2', 'Caseta 6', 'engorda', 1100, 'cerdos', 1, 15, null, 20),
    ('Rodadero', 'borregos', null, 'Pie de cría', 'pie de cría', 110, 'borregos', 0, 0, '100 vientres y 10 sementales. Se envía en costales, usualmente viajes de 3 t', 21),
    ('La Red', 'cerdos', null, 'Gestación 1', 'gestación', 620, 'camas', 0, 0, null, 22),
    ('La Red', 'cerdos', null, 'Gestación 2', 'gestación', 612, 'camas', 0, 0, null, 23),
    ('La Red', 'cerdos', null, 'Gestación 3', 'gestación', 616, 'camas', 0, 0, null, 24),
    ('La Red', 'cerdos', null, 'Gestación 4', 'gestación', 744, 'camas', 0, 0, null, 25),
    ('La Red', 'cerdos', null, 'Gestación 5', 'gestación', 744, 'camas', 0, 0, null, 26),
    ('La Red', 'cerdos', null, 'Gestación Mesita 6', 'gestación', 744, 'camas', 0, 0, null, 27),
    ('La Red', 'cerdos', null, 'Reemplazos Chequeo Salas', 'reemplazos', 37, 'corrales', 0, 0, null, 28),
    ('La Red', 'cerdos', null, 'Reemplazos Destete', 'reemplazos', 10, 'salas', 0, 0, null, 29),
    ('La Red', 'cerdos', null, 'Reemplazos Cuarentena', 'reemplazos', 160, 'cacheteras', 0, 0, null, 30),
    ('La Red', 'cerdos', null, 'Destetes 3', 'destete', 1000, 'cerdos', 1, 10, null, 31),
    ('La Red', 'cerdos', null, 'Destetes 4', 'destete', 1000, 'cerdos', 1, 10, null, 32),
    ('La Red', 'cerdos', null, 'Destetes 5', 'destete', 1000, 'cerdos', 1, 10, null, 33),
    ('La Red', 'cerdos', 'Maternidad', 'Sección 2', 'maternidad', 110, 'camas', 0, 0, null, 34),
    ('La Red', 'cerdos', 'Maternidad', 'Sección 3', 'maternidad', 110, 'camas', 0, 0, null, 35),
    ('La Red', 'cerdos', 'Maternidad', 'Sección 4', 'maternidad', 280, 'camas', 0, 0, null, 36),
    ('La Red', 'cerdos', 'Casetas satélite', 'Engorda 1', 'maternidad', 159, 'camas', 0, 0, null, 37),
    ('La Red', 'cerdos', 'Casetas satélite', 'Engorda 2', 'maternidad', 114, 'camas', 0, 0, null, 38),
    ('La Red', 'cerdos', 'Casetas satélite', 'Engorda 6', 'maternidad', 159, 'camas', 0, 0, null, 39),
    ('La Red', 'cerdos', 'Casetas satélite', 'Caseta 7', 'maternidad', 79, 'camas', 0, 0, null, 40),
    ('La Red', 'cerdos', 'Casetas satélite', 'Caseta 8', 'maternidad', 79, 'camas', 0, 0, null, 41),
    ('La Red', 'cerdos', 'Casetas satélite', 'Caseta 9', 'maternidad', 87, 'camas', 0, 0, null, 42),
    ('La Red', 'cerdos', 'Casetas satélite', 'Sección 5 Capilla', 'maternidad', 160, 'camas', 0, 0, null, 43),
    ('La Red', 'aves', null, 'Caseta 1', 'crianza', 100000, 'aves', 2, 18.22, null, 44),
    ('La Red', 'aves', null, 'Caseta 2', 'crianza', 100000, 'aves', 2, 18.22, null, 45),
    ('La Red', 'borregos', null, 'Pie de cría', 'pie de cría', 370, 'borregos', 0, 0, '350 vientres y 20 sementales', 46),
    ('La Red', 'borregos', null, 'Pariciones', 'parición', 10, 'corrales', 0, 0, 'Los corrales se utilizan conforme se presentan los partos; no tiene una capacidad exacta', 47),
    ('La Red', 'borregos', null, 'Engorda', 'engorda', 246, 'borregos', 1, 5, null, 48),
    ('San Pablo', 'cerdos', 'Sección 1', 'Caseta 1', 'engorda', 1100, 'cerdos', 1, 15, null, 49),
    ('San Pablo', 'cerdos', 'Sección 1', 'Caseta 2', 'engorda', 1100, 'cerdos', 1, 15, null, 50),
    ('San Pablo', 'cerdos', 'Sección 1', 'Caseta 3', 'engorda', 1100, 'cerdos', 1, 15, null, 51),
    ('San Pablo', 'cerdos', 'Sección 1', 'Caseta 4', 'engorda', 1100, 'cerdos', 1, 15, null, 52),
    ('San Pablo', 'cerdos', 'Sección 1', 'Caseta 5', 'engorda', 1100, 'cerdos', 1, 15, null, 53),
    ('San Pablo', 'cerdos', 'Sección 1', 'Caseta 6', 'engorda', 1100, 'cerdos', 1, 15, null, 54),
    ('San Pablo', 'cerdos', 'Sección 2', 'Caseta Doble 1', 'engorda', 2200, 'cerdos', 2, 15, null, 55),
    ('San Pablo', 'cerdos', 'Sección 2', 'Caseta Doble 2', 'engorda', 2200, 'cerdos', 2, 15, null, 56),
    ('San Pablo', 'cerdos', 'Sección 2', 'Caseta Doble 3', 'engorda', 2200, 'cerdos', 2, 15, null, 57),
    ('San Pablo', 'cerdos', 'Sección 3', 'Caseta Doble 1', 'engorda', 2200, 'cerdos', 2, 15, null, 58),
    ('San Pablo', 'cerdos', 'Sección 3', 'Caseta Doble 2', 'engorda', 2200, 'cerdos', 2, 15, null, 59),
    ('San Pablo', 'cerdos', 'Sección 3', 'Caseta Doble 3', 'engorda', 2200, 'cerdos', 2, 15, null, 60),
    ('San Pablo', 'cerdos', 'Sección 3', 'Caseta Doble 4', 'engorda', 2200, 'cerdos', 2, 15, null, 61),
    ('San Pablo', 'cerdos', 'Sección 4', 'Caseta 1', 'engorda', 1100, 'cerdos', 1, 15, null, 62),
    ('San Pablo', 'cerdos', 'Sección 4', 'Caseta 2', 'engorda', 1100, 'cerdos', 1, 15, null, 63),
    ('San Pablo', 'cerdos', 'Sección 4', 'Caseta 3', 'engorda', 1100, 'cerdos', 1, 15, null, 64),
    ('San Pablo', 'cerdos', 'Sección 4', 'Caseta 4', 'engorda', 1100, 'cerdos', 1, 15, null, 65),
    ('San Pablo', 'cerdos', 'Sección 4', 'Caseta 5', 'engorda', 1100, 'cerdos', 1, 15, null, 66),
    ('San Pablo', 'cerdos', 'Sección 4', 'Caseta 6', 'engorda', 1100, 'cerdos', 1, 15, null, 67),
    ('Princesita', 'aves', null, 'Caseta 1', 'postura', 20000, 'gallinas', 1, 10, null, 68),
    ('Princesita', 'aves', null, 'Caseta 2', 'postura', 20000, 'gallinas', 1, 10, null, 69),
    ('Princesita', 'aves', null, 'Caseta 3', 'postura', 20000, 'gallinas', 1, 10, null, 70),
    ('Princesita', 'aves', null, 'Caseta 4', 'postura', 20000, 'gallinas', 1, 10, null, 71),
    ('Princesita', 'aves', null, 'Caseta 5', 'postura', 20000, 'gallinas', 1, 10, null, 72),
    ('Princesita', 'aves', null, 'Caseta 6', 'postura', 20000, 'gallinas', 1, 6, null, 73),
    ('Durazno', 'aves', null, 'Caseta 1', 'postura', 17760, 'gallinas', 1, 10, null, 74),
    ('Durazno', 'aves', null, 'Caseta 2', 'postura', 17760, 'gallinas', 1, 10, null, 75),
    ('Durazno', 'aves', null, 'Caseta 3', 'postura', 17760, 'gallinas', 1, 10, null, 76),
    ('Durazno', 'aves', null, 'Caseta 4', 'postura', 17760, 'gallinas', 1, 10, null, 77),
    ('Durazno', 'aves', null, 'Caseta 5', 'postura', 17760, 'gallinas', 1, 10, null, 78),
    ('Durazno', 'aves', null, 'Caseta 6', 'postura', 26640, 'gallinas', 1, 10, null, 79),
    ('Durazno', 'aves', null, 'Caseta 7', 'postura', 17760, 'gallinas', 1, 10, null, 80),
    ('Durazno', 'aves', null, 'Caseta 8', 'postura', 26640, 'gallinas', 1, 12, null, 81),
    ('Durazno', 'aves', null, 'Caseta 9', 'postura', 33300, 'gallinas', 1, 12, null, 82),
    ('Paraíso', 'aves', null, 'Caseta 1', 'postura', 15000, 'gallinas', 1, 12, null, 83),
    ('Paraíso', 'aves', null, 'Caseta 2', 'postura', 15000, 'gallinas', 1, 12, null, 84),
    ('Paraíso', 'aves', null, 'Caseta 3', 'postura', 15000, 'gallinas', 1, 12, null, 85),
    ('Josefino', 'aves', null, 'Caseta 1', 'postura', 100000, 'gallinas', 2, 18.22, null, 86),
    ('Josefino', 'aves', null, 'Caseta 2', 'postura', 100000, 'gallinas', 2, 18.22, null, 87),
    ('La Mesa', 'aves', null, 'Caseta 1', 'postura', 100000, 'gallinas', 2, 18.22, null, 88),
    ('La Mesa', 'aves', null, 'Caseta 2', 'postura', 100000, 'gallinas', 2, 18.22, null, 89),
    ('Palenque', 'cerdos', 'Lactancia', 'Tolva 1', 'maternidad', null, 'animales', 1, 1.5, 'Capacidad de animales pendiente', 90),
    ('Palenque', 'cerdos', 'Lactancia', 'Tolva 2', 'maternidad', null, 'animales', 1, 1.5, 'Capacidad de animales pendiente', 91),
    ('Palenque', 'cerdos', 'Lactancia', 'Tolva 3', 'maternidad', null, 'animales', 1, 1.5, 'Capacidad de animales pendiente', 92),
    ('Palenque', 'cerdos', 'Gestación', 'Tolva 1', 'gestación', null, 'animales', 1, 3, 'Capacidad de animales pendiente', 93),
    ('Palenque', 'cerdos', 'Gestación', 'Tolva 2', 'gestación', null, 'animales', 1, 9, 'Capacidad de animales pendiente', 94),
    ('Palenque', 'cerdos', 'Gestación', 'Tolva 3', 'gestación', null, 'animales', 1, 9, 'Capacidad de animales pendiente', 95),
    ('Palenque', 'cerdos', 'Reemplazo', 'Tolva 1', 'reemplazos', null, 'animales', 1, 6, 'Capacidad de animales pendiente', 96),
    ('Palenque', 'cerdos', 'Reemplazo', 'Tolva 2', 'reemplazos', null, 'animales', 1, 9, 'Capacidad de animales pendiente', 97),
    ('Palenque', 'cerdos', 'Sitio 2-3', 'Tolva 1', 'destete y engorda', null, 'animales', 1, 4, 'Capacidad de animales pendiente', 98),
    ('Palenque', 'cerdos', 'Lactancia-iniciador', 'Tolva 1', 'maternidad', null, 'animales', 1, 10, 'Capacidad de animales pendiente', 99)
),
guardadas as (
  insert into casetas (granja_id, area, seccion, nombre, uso, capacidad_animales, unidad_capacidad, notas, orden)
  select g.id, d.area::area_productiva, d.seccion, d.nombre, d.uso, d.capacidad, d.unidad, d.notas, d.orden
  from datos d join granjas g on g.nombre = d.granja
  on conflict (granja_id, area, coalesce(seccion, ''), nombre) do update
    set uso = excluded.uso, capacidad_animales = excluded.capacidad_animales,
        unidad_capacidad = excluded.unidad_capacidad, notas = excluded.notas, orden = excluded.orden
  returning id, orden
)
insert into tolvas (caseta_id, nombre, capacidad_kg, activa)
select k.id, 'Tolva ' || n, round(d.ton_tolvas * 1000, 2), true
from guardadas k
join datos d on d.orden = k.orden
cross join generate_series(1, d.tolvas) as n
where d.tolvas > 0 and d.ton_tolvas > 0
on conflict (caseta_id, nombre) do update set capacidad_kg = excluded.capacidad_kg, activa = true;

-- 4) Resultado: casetas y tolvas por granja
select g.nombre as granja, k.area, count(distinct k.id) as casetas, count(t.id) as tolvas,
       round(sum(t.capacidad_kg) / 1000, 1) as toneladas_en_tolvas
from casetas k join granjas g on g.id = k.granja_id left join tolvas t on t.caseta_id = k.id and t.activa
group by g.nombre, k.area order by g.nombre, k.area;

-- >>>>>>>>>> migrations/0013_materias_nuevas.sql
-- =====================================================================
-- 0013_materias_nuevas.sql — Alta de materias primas desde la captura de llegadas
--   Cualquier capturista de planta puede agregar una materia prima nueva; queda "por revisar"
--   hasta que el administrador la revisa (nombre, categoría, mínimo, contrato…).
-- =====================================================================

alter table materias_primas add column revisada boolean not null default true;
alter table materias_primas add column creada_por uuid references auth.users (id);
alter table materias_primas add column creada_en timestamptz;

-- Nombre sin acentos, mayúsculas ni espacios de más (para detectar duplicados).
create or replace function nombre_normalizado(p text) returns text
language sql immutable as $$
  select regexp_replace(translate(upper(trim(p)), 'ÁÉÍÓÚÜÑ', 'AEIOUUN'), '\s+', ' ', 'g');
$$;

create or replace function crear_materia_prima(
  p_nombre text, p_categoria text default 'ingrediente', p_presentacion text default null,
  p_grupo_almacen_id bigint default null
) returns table (id bigint, nombre text)
language plpgsql security definer set search_path = public as $$
declare
  v_nombre text := regexp_replace(upper(trim(p_nombre)), '\s+', ' ', 'g');
  v_existe text;
begin
  if not (puede_capturar('planta') or puede_capturar('catalogos')) then
    raise exception 'No tienes permiso para agregar materias primas';
  end if;
  if coalesce(v_nombre, '') = '' then raise exception 'Escribe el nombre de la materia prima'; end if;
  select mp.nombre into v_existe from materias_primas mp
  where nombre_normalizado(mp.nombre) = nombre_normalizado(v_nombre) limit 1;
  if v_existe is not null then
    raise exception 'Ya existe la materia prima %', v_existe;
  end if;
  return query
    insert into materias_primas (nombre, categoria, presentacion, grupo_almacen_id, revisada, creada_por, creada_en)
    values (v_nombre, coalesce(nullif(p_categoria, ''), 'ingrediente'), nullif(trim(p_presentacion), ''),
            p_grupo_almacen_id, es_admin(), auth.uid(), now())
    returning materias_primas.id, materias_primas.nombre;
end $$;
revoke execute on function crear_materia_prima(text, text, text, bigint) from anon;

-- Catálogo completo para la pantalla de materias primas.
create or replace view v_materias_primas with (security_invoker = true) as
select mp.id, mp.nombre, mp.categoria, mp.presentacion, mp.kg_por_presentacion, mp.grupo_almacen_id,
       ga.nombre as grupo_almacen, mp.stock_minimo_kg, mp.requiere_contrato, mp.precio_referencia,
       mp.activa, mp.revisada, pf.nombre as creada_por, mp.creada_en,
       coalesce(s.existencia_kg, 0) as existencia_kg, coalesce(s.costo_promedio, 0) as costo_promedio
from materias_primas mp
left join grupos_almacen ga on ga.id = mp.grupo_almacen_id
left join saldos_mp s on s.materia_prima_id = mp.id
left join perfiles pf on pf.id = mp.creada_por;

alter publication supabase_realtime add table materias_primas;

-- >>>>>>>>>> migrations/0014_formulas_nuevas.sql
-- =====================================================================
-- 0014_formulas_nuevas.sql — Alta de fórmulas desde la orden de producción
--   Cualquier capturista de planta puede crear una fórmula (nombre, área, etapa), partiendo de otra
--   fórmula (copia sus ingredientes) o vacía. Si queda vacía, los ingredientes de su primera orden se
--   vuelven su base. Queda "por revisar" hasta que el administrador la revisa.
-- =====================================================================

alter table formulas add column revisada boolean not null default true;
alter table formulas add column creada_por uuid references auth.users (id);
alter table formulas add column creada_en timestamptz;
alter table formulas add column copiada_de bigint references formulas (id);

create or replace function crear_formula(
  p_nombre text, p_especie text, p_etapa text default null, p_copiar_de bigint default null
) returns table (id bigint, nombre text, especie text)
language plpgsql security definer set search_path = public as $$
declare
  v_nombre text := regexp_replace(upper(trim(p_nombre)), '\s+', ' ', 'g');
  v_existe text;
  v_id bigint;
begin
  if not (puede_capturar('planta') or puede_capturar('catalogos')) then
    raise exception 'No tienes permiso para agregar fórmulas';
  end if;
  if coalesce(v_nombre, '') = '' then raise exception 'Escribe el nombre de la fórmula'; end if;
  if p_especie not in ('cerdos', 'aves', 'ganado', 'borregos', 'otro') then raise exception 'Elige el área de la fórmula'; end if;
  select f.nombre into v_existe from formulas f where nombre_normalizado(f.nombre) = nombre_normalizado(v_nombre) limit 1;
  if v_existe is not null then raise exception 'Ya existe la fórmula %', v_existe; end if;

  insert into formulas (nombre, especie, etapa, revisada, creada_por, creada_en, copiada_de, vigente_desde)
  values (v_nombre, p_especie, nullif(trim(p_etapa), ''), es_admin(), auth.uid(), now(), p_copiar_de, current_date)
  returning formulas.id into v_id;

  if p_copiar_de is not null then
    insert into formula_ingredientes (formula_id, materia_prima_id, kg_por_tonelada)
    select v_id, materia_prima_id, kg_por_tonelada from formula_ingredientes where formula_id = p_copiar_de;
  end if;

  return query select f.id, f.nombre, f.especie from formulas f where f.id = v_id;
end $$;
revoke execute on function crear_formula(text, text, text, bigint) from anon;

-- Llena la base de una fórmula SOLO si todavía no tiene ingredientes (fórmula recién creada).
-- Devuelve true si la llenó. La puede usar quien captura en planta.
create or replace function base_formula_vacia(p_formula_id bigint, p_ingredientes jsonb) returns boolean
language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from formula_ingredientes where formula_id = p_formula_id)
     or jsonb_array_length(coalesce(p_ingredientes, '[]')) = 0 then
    return false;
  end if;
  if not (puede_capturar('planta') or puede_capturar('catalogos')) then
    raise exception 'No tienes permiso para capturar en planta';
  end if;
  insert into formula_ingredientes (formula_id, materia_prima_id, kg_por_tonelada)
  select p_formula_id, (x->>'materia_prima_id')::bigint, (x->>'kg_por_tonelada')::numeric
  from jsonb_array_elements(p_ingredientes) x;
  return true;
end $$;
revoke execute on function base_formula_vacia(bigint, jsonb) from anon;

-- guardar_orden(): igual que en 0010, más: una fórmula sin ingredientes toma los de su primera orden.
create or replace function guardar_orden(
  p_fecha date, p_formula_id bigint, p_kg numeric,
  p_ingredientes jsonb default '[]', p_extras jsonb default '[]',
  p_notas text default null, p_actualizar_formula boolean default false, p_orden_id bigint default null,
  p_granja_id bigint default null, p_area text default null, p_kg_reales numeric default null
) returns bigint
language plpgsql as $$
declare
  v_id bigint;
  v_mod boolean;
  v_area area_productiva;
begin
  -- Área: la que mandan; si no, la de la fórmula.
  v_area := coalesce(nullif(p_area, '')::area_productiva,
    (select case when especie in ('cerdos', 'aves', 'ganado', 'borregos') then especie::area_productiva end from formulas where id = p_formula_id));
  if coalesce(p_kg, 0) <= 0 then raise exception 'Los kg solicitados deben ser mayores a cero'; end if;
  if p_kg_reales is not null and p_kg_reales <= 0 then raise exception 'Los kg reales deben ser mayores a cero'; end if;

  -- ¿Lo usado es distinto de la fórmula base?
  select exists (
      select materia_prima_id, kg_por_tonelada::numeric(10,4) from formula_ingredientes where formula_id = p_formula_id
      except
      select (x->>'materia_prima_id')::bigint, (x->>'kg_por_tonelada')::numeric(10,4) from jsonb_array_elements(p_ingredientes) x
    ) or exists (
      select (x->>'materia_prima_id')::bigint, (x->>'kg_por_tonelada')::numeric(10,4) from jsonb_array_elements(p_ingredientes) x
      except
      select materia_prima_id, kg_por_tonelada::numeric(10,4) from formula_ingredientes where formula_id = p_formula_id
    )
  into v_mod;
  v_mod := v_mod and jsonb_array_length(p_ingredientes) > 0;

  -- Fórmula nueva sin ingredientes base: los de esta primera orden se vuelven su base.
  if base_formula_vacia(p_formula_id, p_ingredientes) then
    v_mod := false;
  end if;

  if p_orden_id is null then
    insert into ordenes_produccion (fecha, formula_id, kg_solicitados, kg_reales, kg_producidos, notas, formula_modificada, granja_id, area)
    values (p_fecha, p_formula_id, p_kg, p_kg_reales, coalesce(p_kg_reales, p_kg), nullif(trim(p_notas), ''), v_mod and not p_actualizar_formula, p_granja_id, v_area)
    returning id into v_id;
  else
    update ordenes_produccion
      set fecha = p_fecha, formula_id = p_formula_id, kg_solicitados = p_kg, kg_reales = p_kg_reales,
          kg_producidos = coalesce(p_kg_reales, p_kg),
          notas = nullif(trim(p_notas), ''), formula_modificada = v_mod and not p_actualizar_formula,
          granja_id = p_granja_id, area = v_area
      where id = p_orden_id
      returning id into v_id;
    if v_id is null then raise exception 'No se encontró la orden % o no tienes permiso para cambiarla', p_orden_id; end if;
  end if;

  -- La orden siempre guarda su propia copia de ingredientes (si no mandan lista, la de la fórmula de hoy).
  delete from orden_ingredientes where orden_id = v_id;
  if jsonb_array_length(p_ingredientes) > 0 then
    insert into orden_ingredientes (orden_id, materia_prima_id, kg_por_tonelada)
    select v_id, (x->>'materia_prima_id')::bigint, (x->>'kg_por_tonelada')::numeric
    from jsonb_array_elements(p_ingredientes) x;
  else
    insert into orden_ingredientes (orden_id, materia_prima_id, kg_por_tonelada)
    select v_id, materia_prima_id, kg_por_tonelada from formula_ingredientes where formula_id = p_formula_id;
  end if;

  delete from orden_extras where orden_id = v_id;
  insert into orden_extras (orden_id, materia_prima_id, cantidad, unidad, nota)
  select v_id, (x->>'materia_prima_id')::bigint, (x->>'cantidad')::numeric,
         coalesce(x->>'unidad', 'kg_por_tonelada'), nullif(trim(x->>'nota'), '')
  from jsonb_array_elements(p_extras) x;

  if p_actualizar_formula and jsonb_array_length(p_ingredientes) > 0 then
    if not puede_capturar('catalogos') then
      raise exception 'Solo quien tiene permiso de Catálogos puede cambiar la fórmula base';
    end if;
    delete from formula_ingredientes where formula_id = p_formula_id;
    insert into formula_ingredientes (formula_id, materia_prima_id, kg_por_tonelada)
    select p_formula_id, (x->>'materia_prima_id')::bigint, (x->>'kg_por_tonelada')::numeric
    from jsonb_array_elements(p_ingredientes) x;
  end if;

  perform sincronizar_movimientos('orden', v_id);
  return v_id;
end $$;


-- Catálogo de fórmulas para la pantalla.
create or replace view v_formulas with (security_invoker = true) as
select f.id, f.nombre, f.especie, f.etapa, f.activa, f.revisada, f.notas, f.vigente_desde,
       pf.nombre as creada_por, f.creada_en, fc.nombre as copiada_de,
       count(fi.materia_prima_id) as ingredientes, coalesce(sum(fi.kg_por_tonelada), 0) as kg_por_tonelada,
       (select count(*) from ordenes_produccion o where o.formula_id = f.id) as ordenes,
       (select max(o.fecha) from ordenes_produccion o where o.formula_id = f.id) as ultima_orden
from formulas f
left join formula_ingredientes fi on fi.formula_id = f.id
left join perfiles pf on pf.id = f.creada_por
left join formulas fc on fc.id = f.copiada_de
group by f.id, pf.nombre, fc.nombre;

-- Ingredientes de cada fórmula con nombre (para ver el detalle).
create or replace view v_formula_ingredientes with (security_invoker = true) as
select fi.formula_id, fi.materia_prima_id, mp.nombre as materia_prima, mp.categoria, fi.kg_por_tonelada,
       coalesce(s.costo_promedio, 0) as costo_promedio
from formula_ingredientes fi
join materias_primas mp on mp.id = fi.materia_prima_id
left join saldos_mp s on s.materia_prima_id = fi.materia_prima_id;

-- >>>>>>>>>> datos/0002_formulas_maiz.sql
-- FÓRMULAS CON MAÍZ v1 (20-nov-2026) — 8 SMC y 9 NX, transcritas de la hoja "FORMULA DE MATERIAS" (sección MAIZ).
-- Cada fórmula suma 1,000 kg/t. Se puede volver a correr: actualiza las fórmulas y sus ingredientes sin duplicar.
-- Las órdenes ya registradas no cambian (cada orden guarda su propia copia de ingredientes).

-- 1) Núcleo que no existía en el catálogo (SMC Reemplazos 2). Queda por revisar.
insert into materias_primas (nombre, categoria, revisada, creada_en)
values ('NÚCLEO REEMPLAZOS 2 SMC', 'nucleo', false, now())
on conflict (nombre) do nothing;

-- 2) Fórmulas
insert into formulas (nombre, especie, etapa, notas, vigente_desde)
select x.nombre, 'cerdos', x.etapa, x.notas, date '2026-11-20' from (values
  ('SMC PREINICIADOR MAÍZ', 'Preiniciador', 'Código SMC P-200 A. Fórmula con maíz (20-nov-2026).'),
  ('SMC FASE 4 MAÍZ', 'Fase 4', 'Código SMC P-120 A. Fórmula con maíz (20-nov-2026).'),
  ('SMC CRECIMIENTO MAÍZ', 'Crecimiento', 'Código SMC P-121 A. Fórmula con maíz (20-nov-2026).'),
  ('SMC DESARROLLO MAÍZ', 'Desarrollo', 'Código SMC P-122 A. Fórmula con maíz (20-nov-2026).'),
  ('SMC FINALIZADOR MAÍZ', 'Finalizador', 'Código SMC P-125 A. Fórmula con maíz (20-nov-2026).'),
  ('SMC GESTACIÓN MAÍZ', 'Gestación', 'Código SMC P-130 A. Fórmula con maíz (20-nov-2026).'),
  ('SMC LACTANCIA MAÍZ', 'Lactancia', 'Código SMC P-133 A. Fórmula con maíz (20-nov-2026).'),
  ('SMC REEMPLAZOS 2 MAÍZ', 'Reemplazos 2', 'Código SMC P-223 A. Fórmula con maíz (20-nov-2026).'),
  ('NX INICIADOR MAÍZ', 'Iniciador', 'Fórmula con maíz (20-nov-2026).'),
  ('NX CRECIMIENTO MAÍZ', 'Crecimiento', 'Fórmula con maíz (20-nov-2026).'),
  ('NX DESARROLLO MAÍZ', 'Desarrollo', 'Fórmula con maíz (20-nov-2026).'),
  ('NX FINALIZADOR MAÍZ', 'Finalizador', 'Fórmula con maíz (20-nov-2026).'),
  ('NX GESTACIÓN MAÍZ', 'Gestación', 'Fórmula con maíz (20-nov-2026).'),
  ('NX LACTANCIA MAÍZ', 'Lactancia', 'Fórmula con maíz (20-nov-2026).'),
  ('NX REEMPLAZOS 1 MAÍZ', 'Reemplazos 1', 'Fórmula con maíz (20-nov-2026).'),
  ('NX REEMPLAZOS 2 MAÍZ', 'Reemplazos 2', 'Fórmula con maíz (20-nov-2026).'),
  ('NX REEMPLAZOS 3 MAÍZ', 'Reemplazos 3', 'Fórmula con maíz (20-nov-2026).')
) as x (nombre, etapa, notas)
on conflict (nombre) do update set especie = excluded.especie, etapa = excluded.etapa, notas = excluded.notas, activa = true;

-- 3) Ingredientes (kg por tonelada): se reemplazan los de estas fórmulas
delete from formula_ingredientes fi using formulas f
where fi.formula_id = f.id and f.nombre in ('SMC PREINICIADOR MAÍZ', 'SMC FASE 4 MAÍZ', 'SMC CRECIMIENTO MAÍZ', 'SMC DESARROLLO MAÍZ', 'SMC FINALIZADOR MAÍZ', 'SMC GESTACIÓN MAÍZ', 'SMC LACTANCIA MAÍZ', 'SMC REEMPLAZOS 2 MAÍZ', 'NX INICIADOR MAÍZ', 'NX CRECIMIENTO MAÍZ', 'NX DESARROLLO MAÍZ', 'NX FINALIZADOR MAÍZ', 'NX GESTACIÓN MAÍZ', 'NX LACTANCIA MAÍZ', 'NX REEMPLAZOS 1 MAÍZ', 'NX REEMPLAZOS 2 MAÍZ', 'NX REEMPLAZOS 3 MAÍZ');

insert into formula_ingredientes (formula_id, materia_prima_id, kg_por_tonelada)
select f.id, m.id, x.kg from (values
  ('SMC PREINICIADOR MAÍZ', 'NÚCLEO PREINICIADOR 2-3', 175),
  ('SMC PREINICIADOR MAÍZ', 'MAIZ', 559),
  ('SMC PREINICIADOR MAÍZ', 'PASTA DE SOYA', 260),
  ('SMC PREINICIADOR MAÍZ', 'LIPOFEED', 6),
  ('SMC FASE 4 MAÍZ', 'NÚCLEO INICIADOR SMC', 40),
  ('SMC FASE 4 MAÍZ', 'MAIZ', 696),
  ('SMC FASE 4 MAÍZ', 'PASTA DE SOYA', 260),
  ('SMC FASE 4 MAÍZ', 'LIPOFEED', 4),
  ('SMC CRECIMIENTO MAÍZ', 'NÚCLEO CRECIMIENTO SMC', 25),
  ('SMC CRECIMIENTO MAÍZ', 'MAIZ', 764),
  ('SMC CRECIMIENTO MAÍZ', 'PASTA DE SOYA', 210),
  ('SMC CRECIMIENTO MAÍZ', 'LIPOFEED', 1),
  ('SMC DESARROLLO MAÍZ', 'NÚCLEO DESARROLLO SMC', 25),
  ('SMC DESARROLLO MAÍZ', 'MAIZ', 795),
  ('SMC DESARROLLO MAÍZ', 'PASTA DE SOYA', 180),
  ('SMC FINALIZADOR MAÍZ', 'NÚCLEO FINALIZADOR SMC', 25),
  ('SMC FINALIZADOR MAÍZ', 'MAIZ', 739),
  ('SMC FINALIZADOR MAÍZ', 'PASTA DE SOYA', 235),
  ('SMC FINALIZADOR MAÍZ', 'LIPOFEED', 1),
  ('SMC GESTACIÓN MAÍZ', 'NÚCLEO SMC GESTACIÓN', 35),
  ('SMC GESTACIÓN MAÍZ', 'MAIZ', 649),
  ('SMC GESTACIÓN MAÍZ', 'PASTA DE SOYA', 105),
  ('SMC GESTACIÓN MAÍZ', 'LIPOFEED', 1),
  ('SMC GESTACIÓN MAÍZ', 'SALVADO', 210),
  ('SMC LACTANCIA MAÍZ', 'NÚCLEO SMC LACTANCIA', 50),
  ('SMC LACTANCIA MAÍZ', 'MAIZ', 633),
  ('SMC LACTANCIA MAÍZ', 'PASTA DE SOYA', 230),
  ('SMC LACTANCIA MAÍZ', 'LIPOFEED', 7),
  ('SMC LACTANCIA MAÍZ', 'SALVADO', 80),
  ('SMC REEMPLAZOS 2 MAÍZ', 'NÚCLEO REEMPLAZOS 2 SMC', 30),
  ('SMC REEMPLAZOS 2 MAÍZ', 'MAIZ', 643),
  ('SMC REEMPLAZOS 2 MAÍZ', 'PASTA DE SOYA', 175),
  ('SMC REEMPLAZOS 2 MAÍZ', 'LIPOFEED', 2),
  ('SMC REEMPLAZOS 2 MAÍZ', 'SALVADO', 150),
  ('NX INICIADOR MAÍZ', 'NÚCLEO INICIADOR REFORZADO NX', 24),
  ('NX INICIADOR MAÍZ', 'MAIZ', 673),
  ('NX INICIADOR MAÍZ', 'PASTA DE SOYA', 285),
  ('NX INICIADOR MAÍZ', 'LIPOFEED', 4),
  ('NX INICIADOR MAÍZ', 'ORTOFOSFATO', 5),
  ('NX INICIADOR MAÍZ', 'CALCIO QUEBRADO / GRANULADO', 9),
  ('NX CRECIMIENTO MAÍZ', 'NÚCLEO CRECIMIENTO NX', 18),
  ('NX CRECIMIENTO MAÍZ', 'MAIZ', 731),
  ('NX CRECIMIENTO MAÍZ', 'PASTA DE SOYA', 235),
  ('NX CRECIMIENTO MAÍZ', 'LIPOFEED', 2),
  ('NX CRECIMIENTO MAÍZ', 'ORTOFOSFATO', 4),
  ('NX CRECIMIENTO MAÍZ', 'CALCIO QUEBRADO / GRANULADO', 10),
  ('NX DESARROLLO MAÍZ', 'NÚCLEO DESARROLLO NX', 19),
  ('NX DESARROLLO MAÍZ', 'MAIZ', 773),
  ('NX DESARROLLO MAÍZ', 'PASTA DE SOYA', 195),
  ('NX DESARROLLO MAÍZ', 'LIPOFEED', 1),
  ('NX DESARROLLO MAÍZ', 'ORTOFOSFATO', 2),
  ('NX DESARROLLO MAÍZ', 'CALCIO QUEBRADO / GRANULADO', 10),
  ('NX FINALIZADOR MAÍZ', 'NÚCLEO FINALIZADOR NX', 19),
  ('NX FINALIZADOR MAÍZ', 'MAIZ', 728),
  ('NX FINALIZADOR MAÍZ', 'PASTA DE SOYA', 240),
  ('NX FINALIZADOR MAÍZ', 'LIPOFEED', 2),
  ('NX FINALIZADOR MAÍZ', 'ORTOFOSFATO', 2),
  ('NX FINALIZADOR MAÍZ', 'CALCIO QUEBRADO / GRANULADO', 9),
  ('NX GESTACIÓN MAÍZ', 'NÚCLEO GESTACIÓN NX', 10),
  ('NX GESTACIÓN MAÍZ', 'MAIZ', 623),
  ('NX GESTACIÓN MAÍZ', 'PASTA DE SOYA', 150),
  ('NX GESTACIÓN MAÍZ', 'SALVADO', 200),
  ('NX GESTACIÓN MAÍZ', 'ORTOFOSFATO', 6),
  ('NX GESTACIÓN MAÍZ', 'CALCIO QUEBRADO / GRANULADO', 11),
  ('NX LACTANCIA MAÍZ', 'NÚCLEO LACTANCIA NX', 22),
  ('NX LACTANCIA MAÍZ', 'MAIZ', 700),
  ('NX LACTANCIA MAÍZ', 'PASTA DE SOYA', 255),
  ('NX LACTANCIA MAÍZ', 'LIPOFEED', 4),
  ('NX LACTANCIA MAÍZ', 'ORTOFOSFATO', 8),
  ('NX LACTANCIA MAÍZ', 'CALCIO QUEBRADO / GRANULADO', 11),
  ('NX REEMPLAZOS 1 MAÍZ', 'NÚCLEO REEMPLAZOS 1 NX', 15),
  ('NX REEMPLAZOS 1 MAÍZ', 'MAIZ', 733),
  ('NX REEMPLAZOS 1 MAÍZ', 'PASTA DE SOYA', 235),
  ('NX REEMPLAZOS 1 MAÍZ', 'LIPOFEED', 2),
  ('NX REEMPLAZOS 1 MAÍZ', 'ORTOFOSFATO', 5),
  ('NX REEMPLAZOS 1 MAÍZ', 'CALCIO QUEBRADO / GRANULADO', 10),
  ('NX REEMPLAZOS 2 MAÍZ', 'NÚCLEO REEMPLAZOS 2 NX', 15),
  ('NX REEMPLAZOS 2 MAÍZ', 'MAIZ', 806),
  ('NX REEMPLAZOS 2 MAÍZ', 'PASTA DE SOYA', 165),
  ('NX REEMPLAZOS 2 MAÍZ', 'ORTOFOSFATO', 3),
  ('NX REEMPLAZOS 2 MAÍZ', 'CALCIO QUEBRADO / GRANULADO', 11),
  ('NX REEMPLAZOS 3 MAÍZ', 'NÚCLEO REEMPLAZOS 3 NX', 15),
  ('NX REEMPLAZOS 3 MAÍZ', 'MAIZ', 786),
  ('NX REEMPLAZOS 3 MAÍZ', 'PASTA DE SOYA', 125),
  ('NX REEMPLAZOS 3 MAÍZ', 'SALVADO', 60),
  ('NX REEMPLAZOS 3 MAÍZ', 'ORTOFOSFATO', 3),
  ('NX REEMPLAZOS 3 MAÍZ', 'CALCIO QUEBRADO / GRANULADO', 11)
) as x (formula, materia, kg)
join formulas f on f.nombre = x.formula
join materias_primas m on m.nombre = x.materia;

-- 4) Códigos SMC como nombres alternos (para buscar la fórmula por su código)
insert into formula_alias (alias, formula_id)
select x.alias, f.id from (values
  ('P-200 A', 'SMC PREINICIADOR MAÍZ'),
  ('P-120 A', 'SMC FASE 4 MAÍZ'),
  ('P-121 A', 'SMC CRECIMIENTO MAÍZ'),
  ('P-122 A', 'SMC DESARROLLO MAÍZ'),
  ('P-125 A', 'SMC FINALIZADOR MAÍZ'),
  ('P-130 A', 'SMC GESTACIÓN MAÍZ'),
  ('P-133 A', 'SMC LACTANCIA MAÍZ'),
  ('P-223 A', 'SMC REEMPLAZOS 2 MAÍZ')
) as x (alias, formula) join formulas f on f.nombre = x.formula
on conflict (alias) do update set formula_id = excluded.formula_id;

-- 5) Revisión: cada fórmula con su número de ingredientes y su total (debe dar 1,000)
select f.nombre, f.etapa, count(fi.materia_prima_id) as ingredientes, sum(fi.kg_por_tonelada) as total_kg_t
from formulas f left join formula_ingredientes fi on fi.formula_id = f.id
where f.nombre in ('SMC PREINICIADOR MAÍZ', 'SMC FASE 4 MAÍZ', 'SMC CRECIMIENTO MAÍZ', 'SMC DESARROLLO MAÍZ', 'SMC FINALIZADOR MAÍZ', 'SMC GESTACIÓN MAÍZ', 'SMC LACTANCIA MAÍZ', 'SMC REEMPLAZOS 2 MAÍZ', 'NX INICIADOR MAÍZ', 'NX CRECIMIENTO MAÍZ', 'NX DESARROLLO MAÍZ', 'NX FINALIZADOR MAÍZ', 'NX GESTACIÓN MAÍZ', 'NX LACTANCIA MAÍZ', 'NX REEMPLAZOS 1 MAÍZ', 'NX REEMPLAZOS 2 MAÍZ', 'NX REEMPLAZOS 3 MAÍZ')
group by f.nombre, f.etapa order by f.nombre;

-- >>>>>>>>>> migrations/0015_llegadas_pendientes.sql
-- =====================================================================
-- 0015_llegadas_pendientes.sql — Editar llegadas, información pendiente y excedente de contrato
--   * precio_provisional: el precio o el tipo de cambio aún no es el definitivo (no se ha pagado).
--   * Pendientes de una llegada: sin factura, precio provisional.
--   * Excedente de contrato: lo que una llegada rebasó de lo contratado; se registra al precio del contrato.
--   * Quién modificó la llegada.
-- =====================================================================

alter table llegadas_mp add column precio_provisional boolean not null default false;
alter table llegadas_mp add column modificado_por uuid references auth.users (id);

create or replace function trg_modifico_llegada() returns trigger language plpgsql as $$
begin
  new.modificado_por := auth.uid();
  return new;
end $$;
create trigger modifico before update on llegadas_mp for each row execute function trg_modifico_llegada();

-- Historial de llegadas (columnas nuevas al final).
create or replace view v_llegadas with (security_invoker = true) as
select l.id, l.fecha, l.kg_bruto, l.kg_tara, l.kg_neto, l.humedad_pct, l.precio_kg, l.total,
       l.factura, l.boleta, l.notas, l.capturado_en,
       l.materia_prima_id, mp.nombre as materia_prima,
       l.proveedor_id, pr.nombre as proveedor,
       l.bodega_id, b.nombre as bodega,
       pf.nombre as capturado_por,
       l.contrato_id, coalesce(c.folio, '#' || c.id) as contrato, l.tipo_cambio,
       l.precio_provisional, c.moneda as moneda_contrato, c.precio as precio_contrato,
       -- Parte de esta llegada que rebasó lo contratado (diferencial), en orden de fecha
       case when l.contrato_id is null then 0 else
         greatest(0, sum(l.kg_neto) over w - c.kg_contratados) - greatest(0, sum(l.kg_neto) over w - l.kg_neto - c.kg_contratados)
       end as kg_excedente_contrato,
       array_remove(array[
         case when nullif(trim(l.factura), '') is null then 'factura' end,
         case when l.precio_provisional then 'precio' end
       ], null) as pendientes,
       pm.nombre as modificado_por, l.modificado_en
from llegadas_mp l
join materias_primas mp on mp.id = l.materia_prima_id
left join proveedores pr on pr.id = l.proveedor_id
left join bodegas b on b.id = l.bodega_id
left join perfiles pf on pf.id = l.capturado_por
left join contratos_mp c on c.id = l.contrato_id
left join perfiles pm on pm.id = l.modificado_por
window w as (partition by l.contrato_id order by l.fecha, l.id);


-- Contratos con el excedente surtido (columna nueva al final).
create or replace view v_contratos with (security_invoker = true) as
select c.id, c.folio, c.fecha, c.proveedor_id, pr.nombre as proveedor, c.materia_prima_id, mp.nombre as materia_prima,
       c.kg_contratados, c.moneda, c.precio, c.fecha_inicio, c.fecha_fin, c.estado, c.notas,
       coalesce(s.kg, 0) as kg_surtidos,
       greatest(c.kg_contratados - coalesce(s.kg, 0), 0) as kg_pendientes,
       round(100 * coalesce(s.kg, 0) / c.kg_contratados, 1) as pct_surtido,
       coalesce(s.n, 0) as llegadas, s.ultima as ultima_llegada,
       case when c.estado <> 'abierto' then c.estado
            when coalesce(s.kg, 0) >= c.kg_contratados then 'surtido'
            when c.fecha_fin < current_date then 'vencido'
            else 'abierto' end as estado_actual,
       c.fecha_fin - current_date as dias_para_vencer,
       pf.nombre as capturado_por,
       greatest(coalesce(s.kg, 0) - c.kg_contratados, 0) as kg_excedente
from contratos_mp c
join proveedores pr on pr.id = c.proveedor_id
join materias_primas mp on mp.id = c.materia_prima_id
left join perfiles pf on pf.id = c.capturado_por
left join lateral (
  select sum(l.kg_neto) as kg, count(*) as n, max(l.fecha) as ultima
  from llegadas_mp l where l.contrato_id = c.id
) s on true;
;

-- >>>>>>>>>> migrations/0016_folios_unicos.sql
-- =====================================================================
-- 0016_folios_unicos.sql — No se repiten folios de contrato ni boletas de báscula
--   Se compara sin espacios de más ni diferencias de mayúsculas/acentos ("prv-101" = "PRV-101").
--   Se valida al guardar (no rompe si ya hubiera repetidos capturados antes).
-- =====================================================================

create or replace function trg_folio_contrato_unico() returns trigger language plpgsql as $$
declare v_otro bigint;
begin
  if nullif(trim(new.folio), '') is null then new.folio := null; return new; end if;
  new.folio := regexp_replace(upper(trim(new.folio)), '\s+', ' ', 'g');
  select id into v_otro from contratos_mp
  where nombre_normalizado(folio) = nombre_normalizado(new.folio) and id <> coalesce(new.id, -1) limit 1;
  if v_otro is not null then
    raise exception 'El folio de contrato % ya existe. No puede repetirse.', new.folio;
  end if;
  return new;
end $$;
create trigger folio_unico before insert or update of folio on contratos_mp
  for each row execute function trg_folio_contrato_unico();

create or replace function trg_boleta_unica() returns trigger language plpgsql as $$
declare v_otra record;
begin
  if nullif(trim(new.boleta), '') is null then new.boleta := null; return new; end if;
  new.boleta := regexp_replace(upper(trim(new.boleta)), '\s+', ' ', 'g');
  select l.id, l.fecha into v_otra from llegadas_mp l
  where nombre_normalizado(l.boleta) = nombre_normalizado(new.boleta) and l.id <> coalesce(new.id, -1) limit 1;
  if v_otra.id is not null then
    raise exception 'La boleta % ya está registrada en la llegada del %. No puede repetirse.', new.boleta, to_char(v_otra.fecha, 'DD/MM/YYYY');
  end if;
  return new;
end $$;
create trigger boleta_unica before insert or update of boleta on llegadas_mp
  for each row execute function trg_boleta_unica();

-- Para avisar en pantalla antes de guardar.
create index on contratos_mp (nombre_normalizado(folio));
create index on llegadas_mp (nombre_normalizado(boleta));
create index on llegadas_mp (nombre_normalizado(factura));

-- >>>>>>>>>> migrations/0017_pesadas_y_notas.sql
-- =====================================================================
-- 0017_pesadas_y_notas.sql — Varios alimentos en una pesada; varios productos en una nota de entrada
--
--   Pesada conjunta: varias órdenes (cada una con su fórmula y kg ordenados) se cargan y pesan juntas.
--     El total de la báscula se reparte en proporción a lo ordenado de cada una:
--     kg reales de la orden = kg ordenados × total pesado ÷ total ordenado.
--   Nota de entrada: una nota con varios productos (encostalados). Cada producto es una llegada propia
--     (aparece individual en el historial), ligada a la nota. Se usan los pesos de la nota; el total de
--     báscula es opcional (para comparar, o para ajustar en proporción si así se pide).
-- =====================================================================

-- ---------- Pesada conjunta de órdenes ----------
create table pesadas_conjuntas (
  id             bigint generated always as identity primary key,
  fecha          date not null default current_date,
  kg_total       numeric(14,2) not null check (kg_total > 0),
  notas          text,
  capturado_por  uuid references auth.users (id),
  capturado_en   timestamptz,
  modificado_en  timestamptz
);
create trigger captura before insert or update on pesadas_conjuntas for each row execute function marcar_captura();
select aplicar_seguridad('pesadas_conjuntas', 'planta');

alter table ordenes_produccion add column pesada_conjunta_id bigint references pesadas_conjuntas (id) on delete set null;

-- Registra (o corrige, con p_pesada_id) una pesada de varias órdenes y reparte el total.
create or replace function registrar_pesada_conjunta(
  p_orden_ids bigint[], p_kg_total numeric, p_pesada_id bigint default null, p_notas text default null
) returns bigint
language plpgsql as $$
declare
  v_id bigint;
  v_sol numeric;
  v_n int;
  v_asignado numeric := 0;
  r record;
  i int := 0;
  v_kg numeric;
begin
  if coalesce(array_length(p_orden_ids, 1), 0) < 2 then raise exception 'Elige al menos dos órdenes para una pesada conjunta'; end if;
  if coalesce(p_kg_total, 0) <= 0 then raise exception 'El total de la pesada debe ser mayor a cero'; end if;
  select count(*), sum(kg_solicitados) into v_n, v_sol from ordenes_produccion where id = any(p_orden_ids);
  if v_n <> array_length(p_orden_ids, 1) then raise exception 'Alguna orden no existe o no tienes permiso para verla'; end if;

  if p_pesada_id is null then
    insert into pesadas_conjuntas (fecha, kg_total, notas)
    select max(fecha), p_kg_total, nullif(trim(p_notas), '') from ordenes_produccion where id = any(p_orden_ids)
    returning id into v_id;
  else
    update pesadas_conjuntas set kg_total = p_kg_total, notas = coalesce(nullif(trim(p_notas), ''), notas)
    where id = p_pesada_id returning id into v_id;
    if v_id is null then raise exception 'No se encontró la pesada %', p_pesada_id; end if;
    -- Órdenes que salieron de la pesada: quedan pendientes de pesada.
    update ordenes_produccion set pesada_conjunta_id = null, kg_reales = null
    where pesada_conjunta_id = v_id and not (id = any(p_orden_ids));
  end if;

  -- Reparto proporcional; la última orden absorbe el redondeo para que la suma sea exacta.
  for r in select id, kg_solicitados from ordenes_produccion where id = any(p_orden_ids) order by id loop
    i := i + 1;
    v_kg := case when i = v_n then p_kg_total - v_asignado
                 else round(r.kg_solicitados * p_kg_total / v_sol, 2) end;
    v_asignado := v_asignado + v_kg;
    update ordenes_produccion set kg_reales = v_kg, pesada_conjunta_id = v_id where id = r.id;
  end loop;
  return v_id;
end $$;
revoke execute on function registrar_pesada_conjunta(bigint[], numeric, bigint, text) from anon;

-- Pesada individual: si la orden estaba en una pesada conjunta, sale de ella.
create or replace function registrar_pesada(p_orden_id bigint, p_kg_reales numeric) returns void
language plpgsql as $$
begin
  if p_kg_reales is not null and p_kg_reales <= 0 then raise exception 'Los kg reales deben ser mayores a cero'; end if;
  update ordenes_produccion set kg_reales = p_kg_reales, pesada_conjunta_id = null where id = p_orden_id;
  if not found then raise exception 'No se encontró la orden % o no tienes permiso para cambiarla', p_orden_id; end if;
end $$;

-- Órdenes con su pesada conjunta (columnas nuevas al final).
create or replace view v_ordenes with (security_invoker = true) as
select o.id, o.fecha, o.formula_id, f.nombre as formula, f.especie, o.kg_producidos, o.notas,
       o.formula_modificada,
       (select count(*) from orden_extras e where e.orden_id = o.id) as extras,
       coalesce(c.costo_mp, 0) as costo_mp,
       case when o.kg_producidos > 0 then round(coalesce(c.costo_mp, 0) / o.kg_producidos, 4) end as costo_kg,
       pf.nombre as capturado_por, o.capturado_en,
       o.granja_id, g.nombre as granja, o.area,
       o.kg_solicitados, o.kg_reales,
       o.kg_reales - o.kg_solicitados as kg_diferencia,
       case when o.kg_reales is not null and o.kg_solicitados > 0
            then round(100 * (o.kg_reales - o.kg_solicitados) / o.kg_solicitados, 2) end as pct_diferencia,
       (o.kg_reales is null) as pendiente_pesada,
       pm.nombre as modificado_por, o.modificado_en,
       o.pesada_conjunta_id, pc.kg_total as pesada_kg_total,
       (select count(*) from ordenes_produccion o2 where o2.pesada_conjunta_id = o.pesada_conjunta_id) as pesada_ordenes,
       (select sum(o2.kg_solicitados) from ordenes_produccion o2 where o2.pesada_conjunta_id = o.pesada_conjunta_id) as pesada_kg_solicitados
from ordenes_produccion o
join formulas f on f.id = o.formula_id
left join granjas g on g.id = o.granja_id
left join perfiles pf on pf.id = o.capturado_por
left join perfiles pm on pm.id = o.modificado_por
left join pesadas_conjuntas pc on pc.id = o.pesada_conjunta_id
left join lateral (
  select round(sum(-m.kg * m.costo_kg), 2) as costo_mp
  from movimientos_mp m where m.origen = 'orden' and m.origen_id = o.id
) c on true;


-- ---------- Nota de entrada con varios productos ----------
create table notas_entrada (
  id             bigint generated always as identity primary key,
  fecha          date not null default current_date,
  proveedor_id   bigint references proveedores (id),
  folio          text,                 -- folio de la nota o boleta
  factura        text,
  kg_bascula     numeric(14,2) check (kg_bascula > 0),   -- total pesado (opcional)
  ajustada       boolean not null default false,          -- true = los kg se ajustaron a la báscula
  notas          text,
  capturado_por  uuid references auth.users (id),
  capturado_en   timestamptz,
  modificado_en  timestamptz
);
create trigger captura before insert or update on notas_entrada for each row execute function marcar_captura();
select aplicar_seguridad('notas_entrada', 'planta');

-- El folio de la nota tampoco se repite (ni contra otras notas ni contra boletas de llegadas).
create or replace function trg_folio_nota_unico() returns trigger language plpgsql as $$
declare v_fecha date;
begin
  if nullif(trim(new.folio), '') is null then new.folio := null; return new; end if;
  new.folio := regexp_replace(upper(trim(new.folio)), '\s+', ' ', 'g');
  select fecha into v_fecha from notas_entrada
  where nombre_normalizado(folio) = nombre_normalizado(new.folio) and id <> coalesce(new.id, -1) limit 1;
  if v_fecha is null then
    select fecha into v_fecha from llegadas_mp where nombre_normalizado(boleta) = nombre_normalizado(new.folio) limit 1;
  end if;
  if v_fecha is not null then
    raise exception 'El folio % ya está registrado (llegada del %). No puede repetirse.', new.folio, to_char(v_fecha, 'DD/MM/YYYY');
  end if;
  return new;
end $$;
create trigger folio_unico before insert or update of folio on notas_entrada
  for each row execute function trg_folio_nota_unico();

alter table llegadas_mp add column nota_id bigint references notas_entrada (id) on delete cascade;
create index on llegadas_mp (nota_id);

-- p_lineas = [{"materia_prima_id": 12, "kg": 500, "precio_kg": 8.5}, …]  (kg según la nota)
-- p_ajustar = true: reparte el total de báscula en proporción a los kg de la nota.
create or replace function crear_nota_entrada(
  p_fecha date, p_proveedor_id bigint, p_folio text, p_factura text, p_lineas jsonb,
  p_kg_bascula numeric default null, p_ajustar boolean default false,
  p_precio_provisional boolean default false, p_notas text default null
) returns bigint
language plpgsql as $$
declare
  v_id bigint;
  v_suma numeric;
  v_n int;
  v_asignado numeric := 0;
  x jsonb;
  i int := 0;
  v_kg numeric;
begin
  v_n := jsonb_array_length(coalesce(p_lineas, '[]'));
  if v_n < 1 then raise exception 'La nota necesita al menos un producto'; end if;
  select sum((e->>'kg')::numeric) into v_suma from jsonb_array_elements(p_lineas) e;
  if coalesce(v_suma, 0) <= 0 then raise exception 'Captura los kg de cada producto'; end if;
  if p_ajustar and coalesce(p_kg_bascula, 0) <= 0 then raise exception 'Para ajustar a la báscula captura el total pesado'; end if;

  insert into notas_entrada (fecha, proveedor_id, folio, factura, kg_bascula, ajustada, notas)
  values (p_fecha, p_proveedor_id, p_folio, nullif(trim(p_factura), ''), p_kg_bascula, p_ajustar, nullif(trim(p_notas), ''))
  returning id into v_id;

  for x in select * from jsonb_array_elements(p_lineas) loop
    i := i + 1;
    v_kg := (x->>'kg')::numeric;
    if p_ajustar then
      v_kg := case when i = v_n then p_kg_bascula - v_asignado else round(v_kg * p_kg_bascula / v_suma, 2) end;
      v_asignado := v_asignado + v_kg;
    end if;
    insert into llegadas_mp (fecha, materia_prima_id, proveedor_id, kg_neto, precio_kg, factura, notas,
                             precio_provisional, nota_id)
    values (p_fecha, (x->>'materia_prima_id')::bigint, p_proveedor_id, v_kg, (x->>'precio_kg')::numeric,
            nullif(trim(p_factura), ''),
            case when p_ajustar then 'Kg según nota: ' || (x->>'kg') || '; ajustado a báscula' end,
            p_precio_provisional, v_id);
  end loop;
  return v_id;
end $$;
revoke execute on function crear_nota_entrada(date, bigint, text, text, jsonb, numeric, boolean, boolean, text) from anon;

-- Completar la factura de toda la nota (cuando llega después).
create or replace function factura_nota(p_nota_id bigint, p_factura text) returns void
language plpgsql as $$
begin
  update notas_entrada set factura = nullif(trim(p_factura), '') where id = p_nota_id;
  update llegadas_mp set factura = nullif(trim(p_factura), '') where nota_id = p_nota_id;
end $$;
revoke execute on function factura_nota(bigint, text) from anon;

-- Historial de llegadas con su nota (columnas nuevas al final).
create or replace view v_llegadas with (security_invoker = true) as
select l.id, l.fecha, l.kg_bruto, l.kg_tara, l.kg_neto, l.humedad_pct, l.precio_kg, l.total,
       l.factura, l.boleta, l.notas, l.capturado_en,
       l.materia_prima_id, mp.nombre as materia_prima,
       l.proveedor_id, pr.nombre as proveedor,
       l.bodega_id, b.nombre as bodega,
       pf.nombre as capturado_por,
       l.contrato_id, coalesce(c.folio, '#' || c.id) as contrato, l.tipo_cambio,
       l.precio_provisional, c.moneda as moneda_contrato, c.precio as precio_contrato,
       -- Parte de esta llegada que rebasó lo contratado (diferencial), en orden de fecha
       case when l.contrato_id is null then 0 else
         greatest(0, sum(l.kg_neto) over w - c.kg_contratados) - greatest(0, sum(l.kg_neto) over w - l.kg_neto - c.kg_contratados)
       end as kg_excedente_contrato,
       array_remove(array[
         case when nullif(trim(l.factura), '') is null then 'factura' end,
         case when l.precio_provisional then 'precio' end
       ], null) as pendientes,
       pm.nombre as modificado_por, l.modificado_en,
       l.nota_id, ne.folio as nota_folio, ne.kg_bascula as nota_kg_bascula,
       (select count(*) from llegadas_mp l2 where l2.nota_id = l.nota_id) as nota_productos
from llegadas_mp l
join materias_primas mp on mp.id = l.materia_prima_id
left join proveedores pr on pr.id = l.proveedor_id
left join bodegas b on b.id = l.bodega_id
left join perfiles pf on pf.id = l.capturado_por
left join contratos_mp c on c.id = l.contrato_id
left join perfiles pm on pm.id = l.modificado_por
left join notas_entrada ne on ne.id = l.nota_id
window w as (partition by l.contrato_id order by l.fecha, l.id);

-- >>>>>>>>>> migrations/0018_ventas.sql
-- =====================================================================
-- 0018_ventas.sql — Ventas de huevo, cerdo, ganado y borregos
--
--   venta            : encabezado (fecha, cliente, destino, pago, factura, flete, descuento, anticipo).
--   venta_renglones  : granja + calidad + cantidad (cajas, cerdos o cabezas) + kg + precio por kg.
--   Huevo: kg = pesados en báscula; merma = 2 kg por caja (configurable en la venta);
--          kg netos = kg − merma; precio total por kg = precio base México + flete por kg.
--   Total = Σ kg netos × (precio + flete) − descuento. Saldo = total − anticipo (0 si es de contado).
--   Se guarda con guardar_venta() (encabezado y renglones en un solo paso); es editable después.
-- =====================================================================

insert into modulos (codigo, nombre, orden) values ('ventas', 'Ventas', 2), ('compras', 'Compras', 2)
on conflict (codigo) do nothing;

-- Razones sociales con las que se factura (solo como distintivo).
create table empresas_factura (
  id      bigint generated always as identity primary key,
  nombre  text not null unique,
  activa  boolean not null default true
);
insert into empresas_factura (nombre) values ('Pecuaria Real Victoria'), ('Maront'), ('Humberto Martínez');
select aplicar_seguridad('empresas_factura', 'catalogos');

-- Calidades por especie.
create table calidades_venta (
  especie  text not null check (especie in ('huevo', 'cerdo', 'ganado', 'borrego')),
  nombre   text not null,
  orden    int not null default 0,
  activa   boolean not null default true,
  primary key (especie, nombre)
);
insert into calidades_venta (especie, nombre, orden) values
  ('huevo', 'Línea', 1), ('huevo', 'Sucio', 2), ('huevo', 'Semisucio', 3), ('huevo', 'Canica/Chico', 4),
  ('huevo', 'Roto', 5), ('huevo', 'Líquido', 6),
  ('cerdo', 'C1', 1), ('cerdo', 'C1.5', 2), ('cerdo', 'C2', 3), ('cerdo', 'Caídas', 4), ('cerdo', 'Canal', 5),
  ('cerdo', 'Línea', 6), ('cerdo', 'Chiclanes', 7),
  ('ganado', 'Registro', 1), ('ganado', 'Comercial', 2), ('ganado', 'Desecho', 3);
-- Borrego: calidades pendientes; mientras tanto se escriben libres.
select aplicar_seguridad('calidades_venta', 'catalogos');

-- Clientes: también los da de alta quien captura ventas.
alter table clientes add column razon_social text;
alter table clientes add column notas text;
create policy capturar_ventas on clientes for insert to authenticated with check (puede_capturar('ventas'));
create policy editar_ventas on clientes for update to authenticated
  using (puede_capturar('ventas')) with check (puede_capturar('ventas'));

create table ventas (
  id                 bigint generated always as identity primary key,
  especie            text not null check (especie in ('huevo', 'cerdo', 'ganado', 'borrego')),
  fecha              date not null default current_date,
  cliente_id         bigint not null references clientes (id),
  destino            text,
  tipo_pago          text not null default 'factura' check (tipo_pago in ('efectivo', 'factura')),
  empresa_factura_id bigint references empresas_factura (id),
  factura            text,
  forma_pago         text not null default 'contado' check (forma_pago in ('contado', 'credito')),
  anticipo           numeric(14,2) not null default 0 check (anticipo >= 0),
  flete_kg           numeric(10,4) not null default 0 check (flete_kg >= 0),      -- huevo
  merma_kg_caja      numeric(6,3) not null default 0 check (merma_kg_caja >= 0), -- huevo: 2 kg por caja
  muertos            int not null default 0 check (muertos >= 0),                -- cerdo
  descuento          numeric(14,2) not null default 0 check (descuento >= 0),
  motivo_descuento   text,
  notas              text,
  capturado_por      uuid references auth.users (id),
  capturado_en       timestamptz,
  modificado_por     uuid references auth.users (id),
  modificado_en      timestamptz
);
create index on ventas (especie, fecha);
create index on ventas (cliente_id);
create trigger captura before insert or update on ventas for each row execute function marcar_captura();
create or replace function trg_modifico_venta() returns trigger language plpgsql as $$
begin new.modificado_por := auth.uid(); return new; end $$;
create trigger modifico before update on ventas for each row execute function trg_modifico_venta();
select aplicar_seguridad('ventas', 'ventas');

create table venta_renglones (
  id         bigint generated always as identity primary key,
  venta_id   bigint not null references ventas (id) on delete cascade,
  granja_id  bigint references granjas (id),
  calidad    text,
  cantidad   numeric(12,2) not null default 0 check (cantidad >= 0),   -- cajas, cerdos o cabezas
  kg         numeric(14,2) not null check (kg > 0),                     -- kg pesados (brutos)
  precio_kg  numeric(12,4) not null check (precio_kg >= 0)              -- huevo: precio base México
);
create index on venta_renglones (venta_id);
select aplicar_seguridad('venta_renglones', 'ventas');
create policy borrar_ventas on venta_renglones for delete to authenticated using (puede_capturar('ventas'));

-- Guarda encabezado + renglones (nuevo o, con p_id, corrección).
create or replace function guardar_venta(p_venta jsonb, p_renglones jsonb, p_id bigint default null) returns bigint
language plpgsql as $$
declare
  v_id bigint;
  v_cliente bigint := (p_venta->>'cliente_id')::bigint;
begin
  if v_cliente is null then raise exception 'Elige el cliente'; end if;
  if jsonb_array_length(coalesce(p_renglones, '[]')) = 0 then raise exception 'La venta necesita al menos un renglón'; end if;
  if p_venta->>'tipo_pago' = 'factura' and nullif(p_venta->>'empresa_factura_id', '') is null then
    raise exception 'Elige la razón social con la que se factura';
  end if;

  if p_id is null then
    insert into ventas (especie, fecha, cliente_id, destino, tipo_pago, empresa_factura_id, factura, forma_pago, anticipo,
                        flete_kg, merma_kg_caja, muertos, descuento, motivo_descuento, notas)
    values (p_venta->>'especie', (p_venta->>'fecha')::date, v_cliente, nullif(trim(p_venta->>'destino'), ''),
            coalesce(p_venta->>'tipo_pago', 'factura'), nullif(p_venta->>'empresa_factura_id', '')::bigint,
            nullif(trim(p_venta->>'factura'), ''), coalesce(p_venta->>'forma_pago', 'contado'),
            coalesce((p_venta->>'anticipo')::numeric, 0), coalesce((p_venta->>'flete_kg')::numeric, 0),
            coalesce((p_venta->>'merma_kg_caja')::numeric, 0), coalesce((p_venta->>'muertos')::int, 0),
            coalesce((p_venta->>'descuento')::numeric, 0), nullif(trim(p_venta->>'motivo_descuento'), ''),
            nullif(trim(p_venta->>'notas'), ''))
    returning id into v_id;
  else
    update ventas set fecha = (p_venta->>'fecha')::date, cliente_id = v_cliente,
        destino = nullif(trim(p_venta->>'destino'), ''), tipo_pago = coalesce(p_venta->>'tipo_pago', 'factura'),
        empresa_factura_id = nullif(p_venta->>'empresa_factura_id', '')::bigint, factura = nullif(trim(p_venta->>'factura'), ''),
        forma_pago = coalesce(p_venta->>'forma_pago', 'contado'), anticipo = coalesce((p_venta->>'anticipo')::numeric, 0),
        flete_kg = coalesce((p_venta->>'flete_kg')::numeric, 0), merma_kg_caja = coalesce((p_venta->>'merma_kg_caja')::numeric, 0),
        muertos = coalesce((p_venta->>'muertos')::int, 0), descuento = coalesce((p_venta->>'descuento')::numeric, 0),
        motivo_descuento = nullif(trim(p_venta->>'motivo_descuento'), ''), notas = nullif(trim(p_venta->>'notas'), '')
      where id = p_id returning id into v_id;
    if v_id is null then raise exception 'No se encontró la venta % o no tienes permiso para cambiarla', p_id; end if;
    delete from venta_renglones where venta_id = v_id;
  end if;

  insert into venta_renglones (venta_id, granja_id, calidad, cantidad, kg, precio_kg)
  select v_id, nullif(x->>'granja_id', '')::bigint, nullif(trim(x->>'calidad'), ''),
         coalesce((x->>'cantidad')::numeric, 0), (x->>'kg')::numeric, (x->>'precio_kg')::numeric
  from jsonb_array_elements(p_renglones) x;
  return v_id;
end $$;
revoke execute on function guardar_venta(jsonb, jsonb, bigint) from anon;

-- Renglones con sus cálculos.
create or replace view v_venta_renglones with (security_invoker = true) as
select r.id, r.venta_id, r.granja_id, g.nombre as granja, r.calidad, r.cantidad, r.kg as kg_brutos,
       round(r.cantidad * v.merma_kg_caja, 2) as merma_kg,
       r.kg - round(r.cantidad * v.merma_kg_caja, 2) as kg_netos,
       case when r.cantidad > 0 then round(r.kg / r.cantidad, 2) end as peso_promedio,
       r.precio_kg, v.flete_kg, r.precio_kg + v.flete_kg as precio_total_kg,
       round((r.kg - r.cantidad * v.merma_kg_caja) * (r.precio_kg + v.flete_kg), 2) as importe
from venta_renglones r
join ventas v on v.id = r.venta_id
left join granjas g on g.id = r.granja_id;

-- Ventas con totales, saldo y quién capturó.
create or replace view v_ventas with (security_invoker = true) as
select v.id, v.especie, v.fecha, v.cliente_id, c.nombre as cliente, c.rfc, v.destino,
       v.tipo_pago, v.empresa_factura_id, e.nombre as empresa_factura, v.factura, v.forma_pago, v.anticipo,
       v.flete_kg, v.merma_kg_caja, v.muertos, v.descuento, v.motivo_descuento, v.notas,
       coalesce(t.cantidad, 0) as cantidad, coalesce(t.kg_brutos, 0) as kg_brutos, coalesce(t.merma_kg, 0) as merma_kg,
       coalesce(t.kg_netos, 0) as kg_netos,
       case when t.cantidad > 0 then round(t.kg_brutos / t.cantidad, 2) end as peso_promedio,
       coalesce(t.importe, 0) as subtotal,
       coalesce(t.importe, 0) - v.descuento as total,
       case when t.kg_netos > 0 then round((coalesce(t.importe, 0) - v.descuento) / t.kg_netos, 4) end as precio_promedio_kg,
       case when v.forma_pago = 'contado' then 0 else greatest(coalesce(t.importe, 0) - v.descuento - v.anticipo, 0) end as saldo,
       t.calidades, t.granjas,
       pf.nombre as capturado_por, v.capturado_en, pm.nombre as modificado_por, v.modificado_en
from ventas v
join clientes c on c.id = v.cliente_id
left join empresas_factura e on e.id = v.empresa_factura_id
left join perfiles pf on pf.id = v.capturado_por
left join perfiles pm on pm.id = v.modificado_por
left join lateral (
  select sum(r.cantidad) as cantidad, sum(r.kg_brutos) as kg_brutos, sum(r.merma_kg) as merma_kg, sum(r.kg_netos) as kg_netos,
         sum(r.importe) as importe,
         string_agg(distinct r.calidad, ', ') as calidades, string_agg(distinct r.granja, ', ') as granjas
  from v_venta_renglones r where r.venta_id = v.id
) t on true;

alter publication supabase_realtime add table ventas;

-- >>>>>>>>>> migrations/0019_berries_generales_cobranza.sql
-- =====================================================================
-- 0019_berries_generales_cobranza.sql — Ventas de berries, ventas generales y cobranza
--
--   Berries: presentación (12×18 oz, 6 oz, 18 mm, rejilla 8 kg, granel…), calidad libre con sugerencias,
--            precio por kg o por caja, pesos o dólares, folio interno y externo, merma por renglón.
--   Generales: productos extraordinarios (abono, gallina de desecho a rastro…) de un catálogo que se va armando.
--   Cobranza: pagos de clientes aplicados a una o varias ventas; saldo por venta y por cliente.
-- =====================================================================

-- ---------- Especies nuevas ----------
alter table ventas drop constraint ventas_especie_check;
alter table ventas add constraint ventas_especie_check
  check (especie in ('huevo', 'cerdo', 'ganado', 'borrego', 'berries', 'general'));
alter table calidades_venta drop constraint calidades_venta_especie_check;
alter table calidades_venta add constraint calidades_venta_especie_check
  check (especie in ('huevo', 'cerdo', 'ganado', 'borrego', 'berries', 'general'));
-- Sugerencias de calidad de berries (tomadas de VTA BERRIES 2026); la calidad se puede escribir libre.
insert into calidades_venta (especie, nombre, orden) values
  ('berries', 'Jumbo', 1), ('berries', 'Pinta', 2), ('berries', 'Código 1', 3), ('berries', 'Código 2', 4), ('berries', 'Proceso', 5)
on conflict do nothing;

alter table ventas add column folio text;
alter table ventas add column folio_externo text;
alter table ventas add column moneda text not null default 'MXN' check (moneda in ('MXN', 'USD'));
alter table ventas add column tipo_cambio numeric(10,4) check (tipo_cambio > 0);

-- ---------- Catálogos ----------
create table productos_venta (
  id               bigint generated always as identity primary key,
  nombre           text not null unique,
  unidad           text not null default 'kg',       -- kg, pieza, tonelada, viaje, costal…
  area             text,                              -- aves, cerdos, ganado, borregos, berries, planta, otro
  precio_sugerido  numeric(12,4),
  activo           boolean not null default true,
  creado_por       uuid references auth.users (id),
  creado_en        timestamptz default now()
);
insert into productos_venta (nombre, unidad, area) values
  ('GALLINA DE DESECHO (RASTRO)', 'pieza', 'aves'),
  ('ABONO', 'tonelada', 'otro');
select aplicar_seguridad('productos_venta', 'catalogos');
create policy capturar_ventas on productos_venta for insert to authenticated with check (puede_capturar('ventas'));

create table presentaciones_venta (
  especie      text not null,
  nombre       text not null,
  kg_por_caja  numeric(10,3),
  orden        int not null default 0,
  primary key (especie, nombre)
);
-- Tomadas de VTA BERRIES 2026 (kg netos por caja); se pueden escribir otras.
insert into presentaciones_venta (especie, nombre, kg_por_caja, orden) values
  ('berries', '12 x 18 oz', 6.12, 1), ('berries', '6 oz', 2.04, 2), ('berries', '6 oz en 12-16 mm', 2.04, 3),
  ('berries', '18 mm', 3.36, 4), ('berries', '12 mm', 3.74, 5), ('berries', '12 x 11 oz', 3.4, 6),
  ('berries', '18 oz', null, 7), ('berries', 'Rejilla 8 kg', 8, 8), ('berries', 'Rejilla 4 kg', 4, 9),
  ('berries', 'Granel', null, 10);
select aplicar_seguridad('presentaciones_venta', 'catalogos');

-- ---------- Renglones más flexibles ----------
alter table venta_renglones alter column kg drop not null;
alter table venta_renglones drop constraint venta_renglones_kg_check;
alter table venta_renglones add constraint venta_renglones_kg_check check (kg is null or kg >= 0);
alter table venta_renglones add column presentacion text;
alter table venta_renglones add column producto_id bigint references productos_venta (id);
alter table venta_renglones add column precio_por text not null default 'kg' check (precio_por in ('kg', 'unidad'));
alter table venta_renglones add column merma_kg numeric(12,3) check (merma_kg >= 0);   -- merma capturada (berries)

-- Las vistas cambian tipos de columnas: se vuelven a crear (v_ventas depende de v_venta_renglones).
drop view v_ventas;
drop view v_venta_renglones;

-- Importe: por kg = kg netos × (precio + flete); por unidad = cantidad × precio.
create or replace view v_venta_renglones with (security_invoker = true) as
select r.id, r.venta_id, r.granja_id, g.nombre as granja, r.calidad, r.cantidad, coalesce(r.kg, 0) as kg_brutos,
       round(coalesce(r.merma_kg, r.cantidad * v.merma_kg_caja), 2) as merma_kg,
       coalesce(r.kg, 0) - round(coalesce(r.merma_kg, r.cantidad * v.merma_kg_caja), 2) as kg_netos,
       case when r.cantidad > 0 and r.kg > 0 then round(r.kg / r.cantidad, 2) end as peso_promedio,
       r.precio_kg, v.flete_kg,
       case when r.precio_por = 'unidad' then r.precio_kg else r.precio_kg + v.flete_kg end as precio_total_kg,
       case when r.precio_por = 'unidad' then round(r.cantidad * r.precio_kg, 2)
            else round((coalesce(r.kg, 0) - coalesce(r.merma_kg, r.cantidad * v.merma_kg_caja)) * (r.precio_kg + v.flete_kg), 2)
       end as importe,
       r.presentacion, r.producto_id, p.nombre as producto, p.unidad, r.precio_por
from venta_renglones r
join ventas v on v.id = r.venta_id
left join granjas g on g.id = r.granja_id
left join productos_venta p on p.id = r.producto_id;

-- ---------- Cobranza ----------
create table pagos_cliente (
  id             bigint generated always as identity primary key,
  cliente_id     bigint not null references clientes (id),
  fecha          date not null default current_date,
  monto          numeric(14,2) not null check (monto > 0),
  moneda         text not null default 'MXN' check (moneda in ('MXN', 'USD')),
  tipo_cambio    numeric(10,4) check (tipo_cambio > 0),
  forma          text not null default 'transferencia' check (forma in ('transferencia', 'efectivo', 'cheque', 'otro')),
  banco          text,
  referencia     text,          -- vale, folio de transferencia…
  factura        text,
  notas          text,
  capturado_por  uuid references auth.users (id),
  capturado_en   timestamptz,
  modificado_en  timestamptz
);
create index on pagos_cliente (cliente_id, fecha);
create trigger captura before insert or update on pagos_cliente for each row execute function marcar_captura();
select aplicar_seguridad('pagos_cliente', 'ventas');

create table pago_aplicaciones (
  pago_id   bigint not null references pagos_cliente (id) on delete cascade,
  venta_id  bigint not null references ventas (id) on delete cascade,
  monto     numeric(14,2) not null check (monto > 0),
  primary key (pago_id, venta_id)
);
create index on pago_aplicaciones (venta_id);
select aplicar_seguridad('pago_aplicaciones', 'ventas');
create policy borrar_ventas on pago_aplicaciones for delete to authenticated using (puede_capturar('ventas'));

-- Ventas con totales, pagos y saldo (columnas nuevas al final).
create or replace view v_ventas with (security_invoker = true) as
select v.id, v.especie, v.fecha, v.cliente_id, c.nombre as cliente, c.rfc, v.destino,
       v.tipo_pago, v.empresa_factura_id, e.nombre as empresa_factura, v.factura, v.forma_pago, v.anticipo,
       v.flete_kg, v.merma_kg_caja, v.muertos, v.descuento, v.motivo_descuento, v.notas,
       coalesce(t.cantidad, 0) as cantidad, coalesce(t.kg_brutos, 0) as kg_brutos, coalesce(t.merma_kg, 0) as merma_kg,
       coalesce(t.kg_netos, 0) as kg_netos,
       case when t.cantidad > 0 and t.kg_brutos > 0 then round(t.kg_brutos / t.cantidad, 2) end as peso_promedio,
       coalesce(t.importe, 0) as subtotal,
       coalesce(t.importe, 0) - v.descuento as total,
       case when t.kg_netos > 0 then round((coalesce(t.importe, 0) - v.descuento) / t.kg_netos, 4) end as precio_promedio_kg,
       case when v.forma_pago = 'contado' then 0
            else greatest(coalesce(t.importe, 0) - v.descuento - v.anticipo - coalesce(pg.pagado, 0), 0) end as saldo,
       t.calidades, t.granjas,
       pf.nombre as capturado_por, v.capturado_en, pm.nombre as modificado_por, v.modificado_en,
       v.folio, v.folio_externo, v.moneda, v.tipo_cambio,
       coalesce(pg.pagado, 0) as pagado, t.productos, t.presentaciones
from ventas v
join clientes c on c.id = v.cliente_id
left join empresas_factura e on e.id = v.empresa_factura_id
left join perfiles pf on pf.id = v.capturado_por
left join perfiles pm on pm.id = v.modificado_por
left join lateral (
  select sum(r.cantidad) as cantidad, sum(r.kg_brutos) as kg_brutos, sum(r.merma_kg) as merma_kg, sum(r.kg_netos) as kg_netos,
         sum(r.importe) as importe,
         string_agg(distinct r.calidad, ', ') as calidades, string_agg(distinct r.granja, ', ') as granjas,
         string_agg(distinct r.producto, ', ') as productos, string_agg(distinct r.presentacion, ', ') as presentaciones
  from v_venta_renglones r where r.venta_id = v.id
) t on true
left join lateral (select sum(a.monto) as pagado from pago_aplicaciones a where a.venta_id = v.id) pg on true;

-- Guarda encabezado + renglones (nuevo o, con p_id, corrección). Reemplaza la versión de 0018.
create or replace function guardar_venta(p_venta jsonb, p_renglones jsonb, p_id bigint default null) returns bigint
language plpgsql as $$
declare
  v_id bigint;
  v_cliente bigint := (p_venta->>'cliente_id')::bigint;
begin
  if v_cliente is null then raise exception 'Elige el cliente'; end if;
  if jsonb_array_length(coalesce(p_renglones, '[]')) = 0 then raise exception 'La venta necesita al menos un renglón'; end if;
  if p_venta->>'tipo_pago' = 'factura' and nullif(p_venta->>'empresa_factura_id', '') is null then
    raise exception 'Elige la razón social con la que se factura';
  end if;
  if exists (select 1 from jsonb_array_elements(p_renglones) x
             where coalesce(x->>'precio_por', 'kg') = 'kg' and coalesce((x->>'kg')::numeric, 0) <= 0) then
    raise exception 'Captura los kg de cada renglón que se cobra por kg';
  end if;

  if p_id is null then
    insert into ventas (especie, fecha, cliente_id, destino, tipo_pago, empresa_factura_id, factura, forma_pago, anticipo,
                        flete_kg, merma_kg_caja, muertos, descuento, motivo_descuento, notas, folio, folio_externo, moneda, tipo_cambio)
    values (p_venta->>'especie', (p_venta->>'fecha')::date, v_cliente, nullif(trim(p_venta->>'destino'), ''),
            coalesce(p_venta->>'tipo_pago', 'factura'), nullif(p_venta->>'empresa_factura_id', '')::bigint,
            nullif(trim(p_venta->>'factura'), ''), coalesce(p_venta->>'forma_pago', 'contado'),
            coalesce((p_venta->>'anticipo')::numeric, 0), coalesce((p_venta->>'flete_kg')::numeric, 0),
            coalesce((p_venta->>'merma_kg_caja')::numeric, 0), coalesce((p_venta->>'muertos')::int, 0),
            coalesce((p_venta->>'descuento')::numeric, 0), nullif(trim(p_venta->>'motivo_descuento'), ''),
            nullif(trim(p_venta->>'notas'), ''), nullif(trim(p_venta->>'folio'), ''), nullif(trim(p_venta->>'folio_externo'), ''),
            coalesce(nullif(p_venta->>'moneda', ''), 'MXN'), nullif(p_venta->>'tipo_cambio', '')::numeric)
    returning id into v_id;
  else
    update ventas set fecha = (p_venta->>'fecha')::date, cliente_id = v_cliente,
        destino = nullif(trim(p_venta->>'destino'), ''), tipo_pago = coalesce(p_venta->>'tipo_pago', 'factura'),
        empresa_factura_id = nullif(p_venta->>'empresa_factura_id', '')::bigint, factura = nullif(trim(p_venta->>'factura'), ''),
        forma_pago = coalesce(p_venta->>'forma_pago', 'contado'), anticipo = coalesce((p_venta->>'anticipo')::numeric, 0),
        flete_kg = coalesce((p_venta->>'flete_kg')::numeric, 0), merma_kg_caja = coalesce((p_venta->>'merma_kg_caja')::numeric, 0),
        muertos = coalesce((p_venta->>'muertos')::int, 0), descuento = coalesce((p_venta->>'descuento')::numeric, 0),
        motivo_descuento = nullif(trim(p_venta->>'motivo_descuento'), ''), notas = nullif(trim(p_venta->>'notas'), ''),
        folio = nullif(trim(p_venta->>'folio'), ''), folio_externo = nullif(trim(p_venta->>'folio_externo'), ''),
        moneda = coalesce(nullif(p_venta->>'moneda', ''), 'MXN'), tipo_cambio = nullif(p_venta->>'tipo_cambio', '')::numeric
      where id = p_id returning id into v_id;
    if v_id is null then raise exception 'No se encontró la venta % o no tienes permiso para cambiarla', p_id; end if;
    delete from venta_renglones where venta_id = v_id;
  end if;

  insert into venta_renglones (venta_id, granja_id, calidad, cantidad, kg, precio_kg, presentacion, producto_id, precio_por, merma_kg)
  select v_id, nullif(x->>'granja_id', '')::bigint, nullif(trim(x->>'calidad'), ''),
         coalesce((x->>'cantidad')::numeric, 0), nullif(x->>'kg', '')::numeric, (x->>'precio_kg')::numeric,
         nullif(trim(x->>'presentacion'), ''), nullif(x->>'producto_id', '')::bigint,
         coalesce(nullif(x->>'precio_por', ''), 'kg'), nullif(x->>'merma_kg', '')::numeric
  from jsonb_array_elements(p_renglones) x;
  return v_id;
end $$;

-- Registra (o corrige, con p_id) un pago y lo aplica a ventas del mismo cliente y moneda.
-- p_aplicaciones = [{"venta_id": 12, "monto": 5000}, …]  (lo no aplicado queda a favor del cliente)
create or replace function registrar_pago(p_pago jsonb, p_aplicaciones jsonb default '[]', p_id bigint default null) returns bigint
language plpgsql as $$
declare
  v_id bigint;
  v_cliente bigint := (p_pago->>'cliente_id')::bigint;
  v_moneda text := coalesce(nullif(p_pago->>'moneda', ''), 'MXN');
  v_monto numeric := (p_pago->>'monto')::numeric;
  x jsonb;
  v record;
begin
  if v_cliente is null then raise exception 'Elige el cliente'; end if;
  if coalesce(v_monto, 0) <= 0 then raise exception 'El monto del pago debe ser mayor a cero'; end if;
  if (select coalesce(sum((a->>'monto')::numeric), 0) from jsonb_array_elements(coalesce(p_aplicaciones, '[]')) a) > v_monto + 0.005 then
    raise exception 'Lo aplicado a las ventas es mayor que el pago';
  end if;

  if p_id is null then
    insert into pagos_cliente (cliente_id, fecha, monto, moneda, tipo_cambio, forma, banco, referencia, factura, notas)
    values (v_cliente, (p_pago->>'fecha')::date, v_monto, v_moneda, nullif(p_pago->>'tipo_cambio', '')::numeric,
            coalesce(nullif(p_pago->>'forma', ''), 'transferencia'), nullif(trim(p_pago->>'banco'), ''),
            nullif(trim(p_pago->>'referencia'), ''), nullif(trim(p_pago->>'factura'), ''), nullif(trim(p_pago->>'notas'), ''))
    returning id into v_id;
  else
    update pagos_cliente set cliente_id = v_cliente, fecha = (p_pago->>'fecha')::date, monto = v_monto, moneda = v_moneda,
        tipo_cambio = nullif(p_pago->>'tipo_cambio', '')::numeric, forma = coalesce(nullif(p_pago->>'forma', ''), 'transferencia'),
        banco = nullif(trim(p_pago->>'banco'), ''), referencia = nullif(trim(p_pago->>'referencia'), ''),
        factura = nullif(trim(p_pago->>'factura'), ''), notas = nullif(trim(p_pago->>'notas'), '')
      where id = p_id returning id into v_id;
    if v_id is null then raise exception 'No se encontró el pago % o no tienes permiso para cambiarlo', p_id; end if;
    delete from pago_aplicaciones where pago_id = v_id;
  end if;

  for x in select * from jsonb_array_elements(coalesce(p_aplicaciones, '[]')) loop
    select vv.id, vv.cliente_id, vv.moneda, vv.saldo, vv.folio, vv.fecha into v from v_ventas vv where vv.id = (x->>'venta_id')::bigint;
    if v.id is null then raise exception 'No se encontró la venta %', x->>'venta_id'; end if;
    if v.cliente_id <> v_cliente then raise exception 'La venta del % es de otro cliente', to_char(v.fecha, 'DD/MM/YYYY'); end if;
    if v.moneda <> v_moneda then raise exception 'La venta del % es en %, el pago en %', to_char(v.fecha, 'DD/MM/YYYY'), v.moneda, v_moneda; end if;
    if (x->>'monto')::numeric > v.saldo + 0.005 then
      raise exception 'A la venta del % solo le quedan % de saldo', to_char(v.fecha, 'DD/MM/YYYY'), v.saldo;
    end if;
    insert into pago_aplicaciones (pago_id, venta_id, monto) values (v_id, v.id, (x->>'monto')::numeric);
  end loop;
  return v_id;
end $$;
revoke execute on function registrar_pago(jsonb, jsonb, bigint) from anon;

create or replace view v_pagos with (security_invoker = true) as
select p.id, p.cliente_id, c.nombre as cliente, p.fecha, p.monto, p.moneda, p.tipo_cambio, p.forma, p.banco, p.referencia,
       p.factura, p.notas, coalesce(a.aplicado, 0) as aplicado, p.monto - coalesce(a.aplicado, 0) as sin_aplicar,
       a.ventas, pf.nombre as capturado_por, p.capturado_en
from pagos_cliente p
join clientes c on c.id = p.cliente_id
left join perfiles pf on pf.id = p.capturado_por
left join lateral (
  select sum(pa.monto) as aplicado,
         string_agg(coalesce(v.folio, to_char(v.fecha, 'DD/MM')) || ' (' || to_char(pa.monto, 'FM999,999,990.00') || ')', ', ' order by v.fecha) as ventas
  from pago_aplicaciones pa join ventas v on v.id = pa.venta_id where pa.pago_id = p.id
) a on true;

-- Saldo por cliente y moneda: lo que deben las ventas a crédito menos pagos sin aplicar.
create or replace view v_saldos_clientes with (security_invoker = true) as
with ventas_c as (
  select cliente_id, moneda, count(*) filter (where saldo > 0) as ventas_con_saldo, sum(saldo) as saldo_ventas,
         sum(total) as vendido, min(fecha) filter (where saldo > 0) as venta_mas_antigua
  from v_ventas group by cliente_id, moneda
), pagos_c as (
  select cliente_id, moneda, sum(sin_aplicar) as a_favor, sum(monto) as pagado, max(fecha) as ultimo_pago
  from v_pagos group by cliente_id, moneda
)
select c.id as cliente_id, c.nombre as cliente, c.rfc, coalesce(v.moneda, p.moneda) as moneda,
       coalesce(v.vendido, 0) as vendido, coalesce(p.pagado, 0) as pagado,
       coalesce(v.ventas_con_saldo, 0) as ventas_con_saldo, coalesce(v.saldo_ventas, 0) as saldo_ventas,
       coalesce(p.a_favor, 0) as a_favor, coalesce(v.saldo_ventas, 0) - coalesce(p.a_favor, 0) as saldo,
       v.venta_mas_antigua, p.ultimo_pago
from ventas_c v
full join pagos_c p on p.cliente_id = v.cliente_id and p.moneda = v.moneda
join clientes c on c.id = coalesce(v.cliente_id, p.cliente_id);

alter publication supabase_realtime add table pagos_cliente;

-- >>>>>>>>>> migrations/0020_flete_por_caja.sql
-- =====================================================================
-- 0020_flete_por_caja.sql — El flete del huevo se cobra por caja (varía según la ciudad destino)
--
--   Precio de venta = precio base México (CDMX) $/kg × kg netos + flete $/caja × cajas.
--   ventas.flete_caja reemplaza a flete_kg en la captura; flete_kg se conserva solo para ventas viejas
--   y las ventas ya capturadas con flete por kg se pasan a flete por caja (mismo flete total, redondeado).
-- =====================================================================

alter table ventas add column flete_caja numeric(10,4) not null default 0 check (flete_caja >= 0);

-- Ventas capturadas con flete por kg → flete por caja equivalente.
update ventas v set flete_caja = round(x.flete / x.cajas, 4), flete_kg = 0
from (select r.venta_id, sum((coalesce(r.kg, 0) - coalesce(r.merma_kg, r.cantidad * v2.merma_kg_caja)) * v2.flete_kg) as flete, sum(r.cantidad) as cajas
      from venta_renglones r join ventas v2 on v2.id = r.venta_id
      where v2.flete_kg > 0 and r.precio_por = 'kg' group by r.venta_id) x
where v.id = x.venta_id and x.cajas > 0;

drop view v_saldos_clientes;
drop view v_ventas;
drop view v_venta_renglones;

-- Importe: por kg = kg netos × (precio + flete_kg) + cajas × flete_caja; por unidad = cantidad × precio + cantidad × flete_caja.
-- precio_total_kg = precio base + flete repartido por kg neto.
create view v_venta_renglones with (security_invoker = true) as
with b as (
  select r.*, v.merma_kg_caja, v.flete_kg, v.flete_caja,
         round(coalesce(r.merma_kg, r.cantidad * v.merma_kg_caja), 2) as merma_calc,
         round(r.cantidad * v.flete_caja, 2) as flete_importe
  from venta_renglones r join ventas v on v.id = r.venta_id
)
select b.id, b.venta_id, b.granja_id, g.nombre as granja, b.calidad, b.cantidad, coalesce(b.kg, 0) as kg_brutos,
       b.merma_calc as merma_kg,
       coalesce(b.kg, 0) - b.merma_calc as kg_netos,
       case when b.cantidad > 0 and b.kg > 0 then round(b.kg / b.cantidad, 2) end as peso_promedio,
       b.precio_kg, b.flete_kg,
       case when b.precio_por = 'unidad' then b.precio_kg + b.flete_caja
            when coalesce(b.kg, 0) - b.merma_calc > 0 then round(b.precio_kg + b.flete_kg + b.flete_importe / (coalesce(b.kg, 0) - b.merma_calc), 4)
            else b.precio_kg + b.flete_kg end as precio_total_kg,
       case when b.precio_por = 'unidad' then round(b.cantidad * b.precio_kg, 2) + b.flete_importe
            else round((coalesce(b.kg, 0) - b.merma_calc) * (b.precio_kg + b.flete_kg), 2) + b.flete_importe
       end as importe,
       b.presentacion, b.producto_id, p.nombre as producto, p.unidad, b.precio_por,
       b.flete_caja, b.flete_importe
from b
left join granjas g on g.id = b.granja_id
left join productos_venta p on p.id = b.producto_id;

-- Ventas con totales, pagos y saldo (igual que 0019 + flete por caja al final).
create view v_ventas with (security_invoker = true) as
select v.id, v.especie, v.fecha, v.cliente_id, c.nombre as cliente, c.rfc, v.destino,
       v.tipo_pago, v.empresa_factura_id, e.nombre as empresa_factura, v.factura, v.forma_pago, v.anticipo,
       v.flete_kg, v.merma_kg_caja, v.muertos, v.descuento, v.motivo_descuento, v.notas,
       coalesce(t.cantidad, 0) as cantidad, coalesce(t.kg_brutos, 0) as kg_brutos, coalesce(t.merma_kg, 0) as merma_kg,
       coalesce(t.kg_netos, 0) as kg_netos,
       case when t.cantidad > 0 and t.kg_brutos > 0 then round(t.kg_brutos / t.cantidad, 2) end as peso_promedio,
       coalesce(t.importe, 0) as subtotal,
       coalesce(t.importe, 0) - v.descuento as total,
       case when t.kg_netos > 0 then round((coalesce(t.importe, 0) - v.descuento) / t.kg_netos, 4) end as precio_promedio_kg,
       case when v.forma_pago = 'contado' then 0
            else greatest(coalesce(t.importe, 0) - v.descuento - v.anticipo - coalesce(pg.pagado, 0), 0) end as saldo,
       t.calidades, t.granjas,
       pf.nombre as capturado_por, v.capturado_en, pm.nombre as modificado_por, v.modificado_en,
       v.folio, v.folio_externo, v.moneda, v.tipo_cambio,
       coalesce(pg.pagado, 0) as pagado, t.productos, t.presentaciones,
       v.flete_caja, coalesce(t.flete, 0) as flete_total,
       case when t.kg_netos > 0 then round((coalesce(t.importe, 0) - coalesce(t.flete, 0) - v.descuento) / t.kg_netos, 4) end as precio_base_promedio_kg
from ventas v
join clientes c on c.id = v.cliente_id
left join empresas_factura e on e.id = v.empresa_factura_id
left join perfiles pf on pf.id = v.capturado_por
left join perfiles pm on pm.id = v.modificado_por
left join lateral (
  select sum(r.cantidad) as cantidad, sum(r.kg_brutos) as kg_brutos, sum(r.merma_kg) as merma_kg, sum(r.kg_netos) as kg_netos,
         sum(r.importe) as importe, sum(r.flete_importe) as flete,
         string_agg(distinct r.calidad, ', ') as calidades, string_agg(distinct r.granja, ', ') as granjas,
         string_agg(distinct r.producto, ', ') as productos, string_agg(distinct r.presentacion, ', ') as presentaciones
  from v_venta_renglones r where r.venta_id = v.id
) t on true
left join lateral (select sum(a.monto) as pagado from pago_aplicaciones a where a.venta_id = v.id) pg on true;


-- Saldo por cliente y moneda: lo que deben las ventas a crédito menos pagos sin aplicar.
create view v_saldos_clientes with (security_invoker = true) as
with ventas_c as (
  select cliente_id, moneda, count(*) filter (where saldo > 0) as ventas_con_saldo, sum(saldo) as saldo_ventas,
         sum(total) as vendido, min(fecha) filter (where saldo > 0) as venta_mas_antigua
  from v_ventas group by cliente_id, moneda
), pagos_c as (
  select cliente_id, moneda, sum(sin_aplicar) as a_favor, sum(monto) as pagado, max(fecha) as ultimo_pago
  from v_pagos group by cliente_id, moneda
)
select c.id as cliente_id, c.nombre as cliente, c.rfc, coalesce(v.moneda, p.moneda) as moneda,
       coalesce(v.vendido, 0) as vendido, coalesce(p.pagado, 0) as pagado,
       coalesce(v.ventas_con_saldo, 0) as ventas_con_saldo, coalesce(v.saldo_ventas, 0) as saldo_ventas,
       coalesce(p.a_favor, 0) as a_favor, coalesce(v.saldo_ventas, 0) - coalesce(p.a_favor, 0) as saldo,
       v.venta_mas_antigua, p.ultimo_pago
from ventas_c v
full join pagos_c p on p.cliente_id = v.cliente_id and p.moneda = v.moneda
join clientes c on c.id = coalesce(v.cliente_id, p.cliente_id);


-- Guarda encabezado + renglones. Reemplaza la de 0019 (agrega flete_caja).
create or replace function guardar_venta(p_venta jsonb, p_renglones jsonb, p_id bigint default null) returns bigint
language plpgsql as $$
declare
  v_id bigint;
  v_cliente bigint := (p_venta->>'cliente_id')::bigint;
begin
  if v_cliente is null then raise exception 'Elige el cliente'; end if;
  if jsonb_array_length(coalesce(p_renglones, '[]')) = 0 then raise exception 'La venta necesita al menos un renglón'; end if;
  if p_venta->>'tipo_pago' = 'factura' and nullif(p_venta->>'empresa_factura_id', '') is null then
    raise exception 'Elige la razón social con la que se factura';
  end if;
  if exists (select 1 from jsonb_array_elements(p_renglones) x
             where coalesce(x->>'precio_por', 'kg') = 'kg' and coalesce((x->>'kg')::numeric, 0) <= 0) then
    raise exception 'Captura los kg de cada renglón que se cobra por kg';
  end if;

  if p_id is null then
    insert into ventas (especie, fecha, cliente_id, destino, tipo_pago, empresa_factura_id, factura, forma_pago, anticipo,
                        flete_kg, merma_kg_caja, muertos, descuento, motivo_descuento, notas, folio, folio_externo, moneda, tipo_cambio, flete_caja)
    values (p_venta->>'especie', (p_venta->>'fecha')::date, v_cliente, nullif(trim(p_venta->>'destino'), ''),
            coalesce(p_venta->>'tipo_pago', 'factura'), nullif(p_venta->>'empresa_factura_id', '')::bigint,
            nullif(trim(p_venta->>'factura'), ''), coalesce(p_venta->>'forma_pago', 'contado'),
            coalesce((p_venta->>'anticipo')::numeric, 0), coalesce((p_venta->>'flete_kg')::numeric, 0),
            coalesce((p_venta->>'merma_kg_caja')::numeric, 0), coalesce((p_venta->>'muertos')::int, 0),
            coalesce((p_venta->>'descuento')::numeric, 0), nullif(trim(p_venta->>'motivo_descuento'), ''),
            nullif(trim(p_venta->>'notas'), ''), nullif(trim(p_venta->>'folio'), ''), nullif(trim(p_venta->>'folio_externo'), ''),
            coalesce(nullif(p_venta->>'moneda', ''), 'MXN'), nullif(p_venta->>'tipo_cambio', '')::numeric,
            coalesce(nullif(p_venta->>'flete_caja', '')::numeric, 0))
    returning id into v_id;
  else
    update ventas set fecha = (p_venta->>'fecha')::date, cliente_id = v_cliente,
        destino = nullif(trim(p_venta->>'destino'), ''), tipo_pago = coalesce(p_venta->>'tipo_pago', 'factura'),
        empresa_factura_id = nullif(p_venta->>'empresa_factura_id', '')::bigint, factura = nullif(trim(p_venta->>'factura'), ''),
        forma_pago = coalesce(p_venta->>'forma_pago', 'contado'), anticipo = coalesce((p_venta->>'anticipo')::numeric, 0),
        flete_kg = coalesce((p_venta->>'flete_kg')::numeric, 0), merma_kg_caja = coalesce((p_venta->>'merma_kg_caja')::numeric, 0),
        muertos = coalesce((p_venta->>'muertos')::int, 0), descuento = coalesce((p_venta->>'descuento')::numeric, 0),
        motivo_descuento = nullif(trim(p_venta->>'motivo_descuento'), ''), notas = nullif(trim(p_venta->>'notas'), ''),
        folio = nullif(trim(p_venta->>'folio'), ''), folio_externo = nullif(trim(p_venta->>'folio_externo'), ''),
        moneda = coalesce(nullif(p_venta->>'moneda', ''), 'MXN'), tipo_cambio = nullif(p_venta->>'tipo_cambio', '')::numeric,
        flete_caja = coalesce(nullif(p_venta->>'flete_caja', '')::numeric, 0)
      where id = p_id returning id into v_id;
    if v_id is null then raise exception 'No se encontró la venta % o no tienes permiso para cambiarla', p_id; end if;
    delete from venta_renglones where venta_id = v_id;
  end if;

  insert into venta_renglones (venta_id, granja_id, calidad, cantidad, kg, precio_kg, presentacion, producto_id, precio_por, merma_kg)
  select v_id, nullif(x->>'granja_id', '')::bigint, nullif(trim(x->>'calidad'), ''),
         coalesce((x->>'cantidad')::numeric, 0), nullif(x->>'kg', '')::numeric, (x->>'precio_kg')::numeric,
         nullif(trim(x->>'presentacion'), ''), nullif(x->>'producto_id', '')::bigint,
         coalesce(nullif(x->>'precio_por', ''), 'kg'), nullif(x->>'merma_kg', '')::numeric
  from jsonb_array_elements(p_renglones) x;
  return v_id;
end $$;


-- >>>>>>>>>> migrations/0021_flete_descuenta.sql
-- =====================================================================
-- 0021_flete_descuenta.sql — Corrige 0020: el flete NO se suma, se descuenta
--
--   El precio base México (CDMX) ya incluye el flete. Total de la venta (factura y cobranza) = kg netos × precio − descuento.
--   El flete (cajas × flete $/caja, según destino) lo paga la empresa: neto recibido = total − flete;
--   precio neto $/kg = neto ÷ kg netos.
-- =====================================================================

drop view v_saldos_clientes;
drop view v_ventas;
drop view v_venta_renglones;

-- Importe = kg netos × precio (o cantidad × precio si es por unidad); el flete va aparte en flete_importe.
create view v_venta_renglones with (security_invoker = true) as
with b as (
  select r.*, v.merma_kg_caja, v.flete_kg, v.flete_caja,
         round(coalesce(r.merma_kg, r.cantidad * v.merma_kg_caja), 2) as merma_calc,
         round(r.cantidad * v.flete_caja, 2) as flete_importe
  from venta_renglones r join ventas v on v.id = r.venta_id
)
select b.id, b.venta_id, b.granja_id, g.nombre as granja, b.calidad, b.cantidad, coalesce(b.kg, 0) as kg_brutos,
       b.merma_calc as merma_kg,
       coalesce(b.kg, 0) - b.merma_calc as kg_netos,
       case when b.cantidad > 0 and b.kg > 0 then round(b.kg / b.cantidad, 2) end as peso_promedio,
       b.precio_kg, b.flete_kg,
       case when b.precio_por = 'unidad' then b.precio_kg else b.precio_kg + b.flete_kg end as precio_total_kg,
       case when b.precio_por = 'unidad' then round(b.cantidad * b.precio_kg, 2)
            else round((coalesce(b.kg, 0) - b.merma_calc) * (b.precio_kg + b.flete_kg), 2)
       end as importe,
       b.presentacion, b.producto_id, p.nombre as producto, p.unidad, b.precio_por,
       b.flete_caja, b.flete_importe,
       case when coalesce(b.kg, 0) - b.merma_calc > 0 and b.precio_por = 'kg'
            then round(b.precio_kg + b.flete_kg - b.flete_importe / (coalesce(b.kg, 0) - b.merma_calc), 4) end as precio_neto_kg
from b
left join granjas g on g.id = b.granja_id
left join productos_venta p on p.id = b.producto_id;

-- Ventas: total = factura (precio base ya incluye flete); neto = total − flete que paga la empresa.
create view v_ventas with (security_invoker = true) as
select v.id, v.especie, v.fecha, v.cliente_id, c.nombre as cliente, c.rfc, v.destino,
       v.tipo_pago, v.empresa_factura_id, e.nombre as empresa_factura, v.factura, v.forma_pago, v.anticipo,
       v.flete_kg, v.merma_kg_caja, v.muertos, v.descuento, v.motivo_descuento, v.notas,
       coalesce(t.cantidad, 0) as cantidad, coalesce(t.kg_brutos, 0) as kg_brutos, coalesce(t.merma_kg, 0) as merma_kg,
       coalesce(t.kg_netos, 0) as kg_netos,
       case when t.cantidad > 0 and t.kg_brutos > 0 then round(t.kg_brutos / t.cantidad, 2) end as peso_promedio,
       coalesce(t.importe, 0) as subtotal,
       coalesce(t.importe, 0) - v.descuento as total,
       case when t.kg_netos > 0 then round((coalesce(t.importe, 0) - v.descuento) / t.kg_netos, 4) end as precio_promedio_kg,
       case when v.forma_pago = 'contado' then 0
            else greatest(coalesce(t.importe, 0) - v.descuento - v.anticipo - coalesce(pg.pagado, 0), 0) end as saldo,
       t.calidades, t.granjas,
       pf.nombre as capturado_por, v.capturado_en, pm.nombre as modificado_por, v.modificado_en,
       v.folio, v.folio_externo, v.moneda, v.tipo_cambio,
       coalesce(pg.pagado, 0) as pagado, t.productos, t.presentaciones,
       v.flete_caja, coalesce(t.flete, 0) as flete_total,
       coalesce(t.importe, 0) - v.descuento - coalesce(t.flete, 0) as neto,
       case when t.kg_netos > 0 then round((coalesce(t.importe, 0) - v.descuento - coalesce(t.flete, 0)) / t.kg_netos, 4) end as precio_neto_kg
from ventas v
join clientes c on c.id = v.cliente_id
left join empresas_factura e on e.id = v.empresa_factura_id
left join perfiles pf on pf.id = v.capturado_por
left join perfiles pm on pm.id = v.modificado_por
left join lateral (
  select sum(r.cantidad) as cantidad, sum(r.kg_brutos) as kg_brutos, sum(r.merma_kg) as merma_kg, sum(r.kg_netos) as kg_netos,
         sum(r.importe) as importe, sum(r.flete_importe) as flete,
         string_agg(distinct r.calidad, ', ') as calidades, string_agg(distinct r.granja, ', ') as granjas,
         string_agg(distinct r.producto, ', ') as productos, string_agg(distinct r.presentacion, ', ') as presentaciones
  from v_venta_renglones r where r.venta_id = v.id
) t on true
left join lateral (select sum(a.monto) as pagado from pago_aplicaciones a where a.venta_id = v.id) pg on true;


-- Saldo por cliente y moneda: lo que deben las ventas a crédito menos pagos sin aplicar.
create view v_saldos_clientes with (security_invoker = true) as
with ventas_c as (
  select cliente_id, moneda, count(*) filter (where saldo > 0) as ventas_con_saldo, sum(saldo) as saldo_ventas,
         sum(total) as vendido, min(fecha) filter (where saldo > 0) as venta_mas_antigua
  from v_ventas group by cliente_id, moneda
), pagos_c as (
  select cliente_id, moneda, sum(sin_aplicar) as a_favor, sum(monto) as pagado, max(fecha) as ultimo_pago
  from v_pagos group by cliente_id, moneda
)
select c.id as cliente_id, c.nombre as cliente, c.rfc, coalesce(v.moneda, p.moneda) as moneda,
       coalesce(v.vendido, 0) as vendido, coalesce(p.pagado, 0) as pagado,
       coalesce(v.ventas_con_saldo, 0) as ventas_con_saldo, coalesce(v.saldo_ventas, 0) as saldo_ventas,
       coalesce(p.a_favor, 0) as a_favor, coalesce(v.saldo_ventas, 0) - coalesce(p.a_favor, 0) as saldo,
       v.venta_mas_antigua, p.ultimo_pago
from ventas_c v
full join pagos_c p on p.cliente_id = v.cliente_id and p.moneda = v.moneda
join clientes c on c.id = coalesce(v.cliente_id, p.cliente_id);



-- >>>>>>>>>> migrations/0022_destino_huevo.sql
-- =====================================================================
-- 0022_destino_huevo.sql — Huevo: sin flete; destino (colonia, ciudad, estado) y aumento al destino
--
--   El flete ya no se captura ni se descuenta (la empresa ya lo considera en su precio): flete_caja queda en 0.
--   aumento_centavos_kg = cuántos centavos por kg aumenta el precio en ese destino. Es solo un dato de referencia:
--   no cambia el precio, el total ni el saldo.
-- =====================================================================

alter table ventas add column destino_colonia text;
alter table ventas add column destino_ciudad text;
alter table ventas add column destino_estado text;
alter table ventas add column aumento_centavos_kg numeric(10,2) check (aumento_centavos_kg >= 0);

update ventas set flete_caja = 0 where flete_caja <> 0;

drop view v_saldos_clientes;
drop view v_ventas;

-- Ventas (igual que 0021 + destino desglosado y aumento al destino al final).
create view v_ventas with (security_invoker = true) as
select v.id, v.especie, v.fecha, v.cliente_id, c.nombre as cliente, c.rfc, v.destino,
       v.tipo_pago, v.empresa_factura_id, e.nombre as empresa_factura, v.factura, v.forma_pago, v.anticipo,
       v.flete_kg, v.merma_kg_caja, v.muertos, v.descuento, v.motivo_descuento, v.notas,
       coalesce(t.cantidad, 0) as cantidad, coalesce(t.kg_brutos, 0) as kg_brutos, coalesce(t.merma_kg, 0) as merma_kg,
       coalesce(t.kg_netos, 0) as kg_netos,
       case when t.cantidad > 0 and t.kg_brutos > 0 then round(t.kg_brutos / t.cantidad, 2) end as peso_promedio,
       coalesce(t.importe, 0) as subtotal,
       coalesce(t.importe, 0) - v.descuento as total,
       case when t.kg_netos > 0 then round((coalesce(t.importe, 0) - v.descuento) / t.kg_netos, 4) end as precio_promedio_kg,
       case when v.forma_pago = 'contado' then 0
            else greatest(coalesce(t.importe, 0) - v.descuento - v.anticipo - coalesce(pg.pagado, 0), 0) end as saldo,
       t.calidades, t.granjas,
       pf.nombre as capturado_por, v.capturado_en, pm.nombre as modificado_por, v.modificado_en,
       v.folio, v.folio_externo, v.moneda, v.tipo_cambio,
       coalesce(pg.pagado, 0) as pagado, t.productos, t.presentaciones,
       v.flete_caja, coalesce(t.flete, 0) as flete_total,
       coalesce(t.importe, 0) - v.descuento - coalesce(t.flete, 0) as neto,
       case when t.kg_netos > 0 then round((coalesce(t.importe, 0) - v.descuento - coalesce(t.flete, 0)) / t.kg_netos, 4) end as precio_neto_kg,
       v.destino_colonia, v.destino_ciudad, v.destino_estado, v.aumento_centavos_kg
from ventas v
join clientes c on c.id = v.cliente_id
left join empresas_factura e on e.id = v.empresa_factura_id
left join perfiles pf on pf.id = v.capturado_por
left join perfiles pm on pm.id = v.modificado_por
left join lateral (
  select sum(r.cantidad) as cantidad, sum(r.kg_brutos) as kg_brutos, sum(r.merma_kg) as merma_kg, sum(r.kg_netos) as kg_netos,
         sum(r.importe) as importe, sum(r.flete_importe) as flete,
         string_agg(distinct r.calidad, ', ') as calidades, string_agg(distinct r.granja, ', ') as granjas,
         string_agg(distinct r.producto, ', ') as productos, string_agg(distinct r.presentacion, ', ') as presentaciones
  from v_venta_renglones r where r.venta_id = v.id
) t on true
left join lateral (select sum(a.monto) as pagado from pago_aplicaciones a where a.venta_id = v.id) pg on true;



-- Saldo por cliente y moneda: lo que deben las ventas a crédito menos pagos sin aplicar.
create view v_saldos_clientes with (security_invoker = true) as
with ventas_c as (
  select cliente_id, moneda, count(*) filter (where saldo > 0) as ventas_con_saldo, sum(saldo) as saldo_ventas,
         sum(total) as vendido, min(fecha) filter (where saldo > 0) as venta_mas_antigua
  from v_ventas group by cliente_id, moneda
), pagos_c as (
  select cliente_id, moneda, sum(sin_aplicar) as a_favor, sum(monto) as pagado, max(fecha) as ultimo_pago
  from v_pagos group by cliente_id, moneda
)
select c.id as cliente_id, c.nombre as cliente, c.rfc, coalesce(v.moneda, p.moneda) as moneda,
       coalesce(v.vendido, 0) as vendido, coalesce(p.pagado, 0) as pagado,
       coalesce(v.ventas_con_saldo, 0) as ventas_con_saldo, coalesce(v.saldo_ventas, 0) as saldo_ventas,
       coalesce(p.a_favor, 0) as a_favor, coalesce(v.saldo_ventas, 0) - coalesce(p.a_favor, 0) as saldo,
       v.venta_mas_antigua, p.ultimo_pago
from ventas_c v
full join pagos_c p on p.cliente_id = v.cliente_id and p.moneda = v.moneda
join clientes c on c.id = coalesce(v.cliente_id, p.cliente_id);



-- Guarda encabezado + renglones. Reemplaza la de 0020 (agrega destino desglosado y aumento al destino).
create or replace function guardar_venta(p_venta jsonb, p_renglones jsonb, p_id bigint default null) returns bigint
language plpgsql as $$
declare
  v_id bigint;
  v_cliente bigint := (p_venta->>'cliente_id')::bigint;
begin
  if v_cliente is null then raise exception 'Elige el cliente'; end if;
  if jsonb_array_length(coalesce(p_renglones, '[]')) = 0 then raise exception 'La venta necesita al menos un renglón'; end if;
  if p_venta->>'tipo_pago' = 'factura' and nullif(p_venta->>'empresa_factura_id', '') is null then
    raise exception 'Elige la razón social con la que se factura';
  end if;
  if exists (select 1 from jsonb_array_elements(p_renglones) x
             where coalesce(x->>'precio_por', 'kg') = 'kg' and coalesce((x->>'kg')::numeric, 0) <= 0) then
    raise exception 'Captura los kg de cada renglón que se cobra por kg';
  end if;

  if p_id is null then
    insert into ventas (especie, fecha, cliente_id, destino, tipo_pago, empresa_factura_id, factura, forma_pago, anticipo,
                        flete_kg, merma_kg_caja, muertos, descuento, motivo_descuento, notas, folio, folio_externo, moneda, tipo_cambio, flete_caja,
                        destino_colonia, destino_ciudad, destino_estado, aumento_centavos_kg)
    values (p_venta->>'especie', (p_venta->>'fecha')::date, v_cliente, nullif(trim(p_venta->>'destino'), ''),
            coalesce(p_venta->>'tipo_pago', 'factura'), nullif(p_venta->>'empresa_factura_id', '')::bigint,
            nullif(trim(p_venta->>'factura'), ''), coalesce(p_venta->>'forma_pago', 'contado'),
            coalesce((p_venta->>'anticipo')::numeric, 0), coalesce((p_venta->>'flete_kg')::numeric, 0),
            coalesce((p_venta->>'merma_kg_caja')::numeric, 0), coalesce((p_venta->>'muertos')::int, 0),
            coalesce((p_venta->>'descuento')::numeric, 0), nullif(trim(p_venta->>'motivo_descuento'), ''),
            nullif(trim(p_venta->>'notas'), ''), nullif(trim(p_venta->>'folio'), ''), nullif(trim(p_venta->>'folio_externo'), ''),
            coalesce(nullif(p_venta->>'moneda', ''), 'MXN'), nullif(p_venta->>'tipo_cambio', '')::numeric,
            coalesce(nullif(p_venta->>'flete_caja', '')::numeric, 0),
            nullif(trim(p_venta->>'destino_colonia'), ''), nullif(trim(p_venta->>'destino_ciudad'), ''),
            nullif(trim(p_venta->>'destino_estado'), ''), nullif(p_venta->>'aumento_centavos_kg', '')::numeric)
    returning id into v_id;
  else
    update ventas set fecha = (p_venta->>'fecha')::date, cliente_id = v_cliente,
        destino = nullif(trim(p_venta->>'destino'), ''), tipo_pago = coalesce(p_venta->>'tipo_pago', 'factura'),
        empresa_factura_id = nullif(p_venta->>'empresa_factura_id', '')::bigint, factura = nullif(trim(p_venta->>'factura'), ''),
        forma_pago = coalesce(p_venta->>'forma_pago', 'contado'), anticipo = coalesce((p_venta->>'anticipo')::numeric, 0),
        flete_kg = coalesce((p_venta->>'flete_kg')::numeric, 0), merma_kg_caja = coalesce((p_venta->>'merma_kg_caja')::numeric, 0),
        muertos = coalesce((p_venta->>'muertos')::int, 0), descuento = coalesce((p_venta->>'descuento')::numeric, 0),
        motivo_descuento = nullif(trim(p_venta->>'motivo_descuento'), ''), notas = nullif(trim(p_venta->>'notas'), ''),
        folio = nullif(trim(p_venta->>'folio'), ''), folio_externo = nullif(trim(p_venta->>'folio_externo'), ''),
        moneda = coalesce(nullif(p_venta->>'moneda', ''), 'MXN'), tipo_cambio = nullif(p_venta->>'tipo_cambio', '')::numeric,
        flete_caja = coalesce(nullif(p_venta->>'flete_caja', '')::numeric, 0),
        destino_colonia = nullif(trim(p_venta->>'destino_colonia'), ''), destino_ciudad = nullif(trim(p_venta->>'destino_ciudad'), ''),
        destino_estado = nullif(trim(p_venta->>'destino_estado'), ''), aumento_centavos_kg = nullif(p_venta->>'aumento_centavos_kg', '')::numeric
      where id = p_id returning id into v_id;
    if v_id is null then raise exception 'No se encontró la venta % o no tienes permiso para cambiarla', p_id; end if;
    delete from venta_renglones where venta_id = v_id;
  end if;

  insert into venta_renglones (venta_id, granja_id, calidad, cantidad, kg, precio_kg, presentacion, producto_id, precio_por, merma_kg)
  select v_id, nullif(x->>'granja_id', '')::bigint, nullif(trim(x->>'calidad'), ''),
         coalesce((x->>'cantidad')::numeric, 0), nullif(x->>'kg', '')::numeric, (x->>'precio_kg')::numeric,
         nullif(trim(x->>'presentacion'), ''), nullif(x->>'producto_id', '')::bigint,
         coalesce(nullif(x->>'precio_por', ''), 'kg'), nullif(x->>'merma_kg', '')::numeric
  from jsonb_array_elements(p_renglones) x;
  return v_id;
end $$;


-- >>>>>>>>>> migrations/0023_sorgo_maiz_pagos.sql
-- =====================================================================
-- 0023_sorgo_maiz_pagos.sql — Sorgo y maíz como almacenes separados; corrección de pagos de clientes
--
--   Sorgo: zona roja 4,800 t + 10 t de tolvas. Maíz: zona amarilla 1,350 t + 10 t de tolvas.
--   Pagos: quien captura ventas puede eliminar un pago registrado por error (antes solo el administrador).
--   Repetible: se puede volver a correr.
-- =====================================================================

update grupos_almacen set nombre = 'Sorgo', capacidad_planta_kg = 4800000, capacidad_tolvas_kg = 10000,
       notas = 'Zona roja 4,800 t + 10 t en tolvas de la planta.'
where nombre = 'Sorgo y maíz';

update grupos_almacen set orden = orden + 1 where orden >= 2 and nombre <> 'Maíz'
  and not exists (select 1 from grupos_almacen where nombre = 'Maíz');

insert into grupos_almacen (nombre, capacidad_planta_kg, capacidad_tolvas_kg, orden, notas)
values ('Maíz', 1350000, 10000, 2, 'Zona amarilla 1,350 t + 10 t en tolvas de la planta.')
on conflict (nombre) do nothing;

-- Las materias primas de maíz que estaban en el grupo compartido pasan al grupo Maíz.
update materias_primas mp set grupo_almacen_id = (select id from grupos_almacen where nombre = 'Maíz')
where mp.grupo_almacen_id = (select id from grupos_almacen where nombre = 'Sorgo')
  and nombre_normalizado(mp.nombre) like '%MAIZ%';

drop policy if exists borrar_ventas on pagos_cliente;
create policy borrar_ventas on pagos_cliente for delete to authenticated using (puede_capturar('ventas'));

-- >>>>>>>>>> migrations/0024_pesada_unica_facturas.sql
-- =====================================================================
-- 0024_pesada_unica_facturas.sql — Huevo con una sola pesada; varias facturas por venta
--
--   kg_bascula: peso bruto de toda la venta (cajas de varias granjas en una pesada). Se reparte entre renglones
--   en proporción a las cajas; kg netos = brutos − cajas × merma por caja.
--   venta_facturas: una venta puede llevar varias facturas (número, razón social, monto, fecha).
-- =====================================================================

alter table ventas add column kg_bascula numeric(12,2) check (kg_bascula > 0);

create table venta_facturas (
  id                  bigint generated always as identity primary key,
  venta_id            bigint not null references ventas (id) on delete cascade,
  numero              text not null,
  empresa_factura_id  bigint references empresas_factura (id),
  monto               numeric(14,2) check (monto >= 0),
  fecha               date
);
create index on venta_facturas (venta_id);
select aplicar_seguridad('venta_facturas', 'ventas');
create policy borrar_ventas on venta_facturas for delete to authenticated using (puede_capturar('ventas'));

-- Las facturas ya capturadas pasan a la lista.
insert into venta_facturas (venta_id, numero, empresa_factura_id)
select id, factura, empresa_factura_id from ventas where nullif(trim(factura), '') is not null;

drop view v_saldos_clientes;
drop view v_ventas;

-- Ventas (igual que 0022 + pesada única y facturas al final).
create view v_ventas with (security_invoker = true) as
select v.id, v.especie, v.fecha, v.cliente_id, c.nombre as cliente, c.rfc, v.destino,
       v.tipo_pago, v.empresa_factura_id, e.nombre as empresa_factura, v.factura, v.forma_pago, v.anticipo,
       v.flete_kg, v.merma_kg_caja, v.muertos, v.descuento, v.motivo_descuento, v.notas,
       coalesce(t.cantidad, 0) as cantidad, coalesce(t.kg_brutos, 0) as kg_brutos, coalesce(t.merma_kg, 0) as merma_kg,
       coalesce(t.kg_netos, 0) as kg_netos,
       case when t.cantidad > 0 and t.kg_brutos > 0 then round(t.kg_brutos / t.cantidad, 2) end as peso_promedio,
       coalesce(t.importe, 0) as subtotal,
       coalesce(t.importe, 0) - v.descuento as total,
       case when t.kg_netos > 0 then round((coalesce(t.importe, 0) - v.descuento) / t.kg_netos, 4) end as precio_promedio_kg,
       case when v.forma_pago = 'contado' then 0
            else greatest(coalesce(t.importe, 0) - v.descuento - v.anticipo - coalesce(pg.pagado, 0), 0) end as saldo,
       t.calidades, t.granjas,
       pf.nombre as capturado_por, v.capturado_en, pm.nombre as modificado_por, v.modificado_en,
       v.folio, v.folio_externo, v.moneda, v.tipo_cambio,
       coalesce(pg.pagado, 0) as pagado, t.productos, t.presentaciones,
       v.flete_caja, coalesce(t.flete, 0) as flete_total,
       coalesce(t.importe, 0) - v.descuento - coalesce(t.flete, 0) as neto,
       case when t.kg_netos > 0 then round((coalesce(t.importe, 0) - v.descuento - coalesce(t.flete, 0)) / t.kg_netos, 4) end as precio_neto_kg,
       v.destino_colonia, v.destino_ciudad, v.destino_estado, v.aumento_centavos_kg,
       v.kg_bascula, coalesce(fc.n, 0) as num_facturas, fc.facturas, fc.facturado
from ventas v
join clientes c on c.id = v.cliente_id
left join empresas_factura e on e.id = v.empresa_factura_id
left join perfiles pf on pf.id = v.capturado_por
left join perfiles pm on pm.id = v.modificado_por
left join lateral (
  select sum(r.cantidad) as cantidad, sum(r.kg_brutos) as kg_brutos, sum(r.merma_kg) as merma_kg, sum(r.kg_netos) as kg_netos,
         sum(r.importe) as importe, sum(r.flete_importe) as flete,
         string_agg(distinct r.calidad, ', ') as calidades, string_agg(distinct r.granja, ', ') as granjas,
         string_agg(distinct r.producto, ', ') as productos, string_agg(distinct r.presentacion, ', ') as presentaciones
  from v_venta_renglones r where r.venta_id = v.id
) t on true
left join lateral (select sum(a.monto) as pagado from pago_aplicaciones a where a.venta_id = v.id) pg on true
left join lateral (
  select count(*) as n, sum(f.monto) as facturado,
         string_agg(f.numero || coalesce(' · ' || ef.nombre, ''), ', ' order by f.id) as facturas
  from venta_facturas f left join empresas_factura ef on ef.id = f.empresa_factura_id where f.venta_id = v.id
) fc on true;




-- Saldo por cliente y moneda: lo que deben las ventas a crédito menos pagos sin aplicar.
create view v_saldos_clientes with (security_invoker = true) as
with ventas_c as (
  select cliente_id, moneda, count(*) filter (where saldo > 0) as ventas_con_saldo, sum(saldo) as saldo_ventas,
         sum(total) as vendido, min(fecha) filter (where saldo > 0) as venta_mas_antigua
  from v_ventas group by cliente_id, moneda
), pagos_c as (
  select cliente_id, moneda, sum(sin_aplicar) as a_favor, sum(monto) as pagado, max(fecha) as ultimo_pago
  from v_pagos group by cliente_id, moneda
)
select c.id as cliente_id, c.nombre as cliente, c.rfc, coalesce(v.moneda, p.moneda) as moneda,
       coalesce(v.vendido, 0) as vendido, coalesce(p.pagado, 0) as pagado,
       coalesce(v.ventas_con_saldo, 0) as ventas_con_saldo, coalesce(v.saldo_ventas, 0) as saldo_ventas,
       coalesce(p.a_favor, 0) as a_favor, coalesce(v.saldo_ventas, 0) - coalesce(p.a_favor, 0) as saldo,
       v.venta_mas_antigua, p.ultimo_pago
from ventas_c v
full join pagos_c p on p.cliente_id = v.cliente_id and p.moneda = v.moneda
join clientes c on c.id = coalesce(v.cliente_id, p.cliente_id);




-- Guarda encabezado + renglones + facturas. Reemplaza la de 0022 (agrega pesada única y facturas).
create or replace function guardar_venta(p_venta jsonb, p_renglones jsonb, p_id bigint default null) returns bigint
language plpgsql as $$
declare
  v_id bigint;
  v_cliente bigint := (p_venta->>'cliente_id')::bigint;
  v_bascula numeric := nullif(p_venta->>'kg_bascula', '')::numeric;
  v_cajas numeric;
begin
  -- Pesada única (huevo): los kg de báscula se reparten entre los renglones en proporción a las cajas;
  -- el último renglón se lleva el redondeo para que la suma sea exacta.
  if v_bascula > 0 then
    select sum(coalesce((x->>'cantidad')::numeric, 0)) into v_cajas from jsonb_array_elements(p_renglones) x;
    if coalesce(v_cajas, 0) <= 0 then raise exception 'Captura las cajas de cada renglón para repartir la pesada'; end if;
    select jsonb_agg(case when n = total_n then x || jsonb_build_object('kg', v_bascula - acumulado)
                          else x || jsonb_build_object('kg', kg) end order by n)
      into p_renglones
    from (select x, n, count(*) over () as total_n, kg,
                 coalesce(sum(kg) over (order by n rows between unbounded preceding and 1 preceding), 0) as acumulado
          from (select x, n, round(v_bascula * coalesce((x->>'cantidad')::numeric, 0) / v_cajas, 2) as kg
                from jsonb_array_elements(p_renglones) with ordinality as e (x, n)) a) b;
  end if;
  if v_cliente is null then raise exception 'Elige el cliente'; end if;
  if jsonb_array_length(coalesce(p_renglones, '[]')) = 0 then raise exception 'La venta necesita al menos un renglón'; end if;
  if p_venta->>'tipo_pago' = 'factura' and nullif(p_venta->>'empresa_factura_id', '') is null then
    raise exception 'Elige la razón social con la que se factura';
  end if;
  if exists (select 1 from jsonb_array_elements(p_renglones) x
             where coalesce(x->>'precio_por', 'kg') = 'kg' and coalesce((x->>'kg')::numeric, 0) <= 0) then
    raise exception 'Captura los kg de cada renglón que se cobra por kg';
  end if;

  if p_id is null then
    insert into ventas (especie, fecha, cliente_id, destino, tipo_pago, empresa_factura_id, factura, forma_pago, anticipo,
                        flete_kg, merma_kg_caja, muertos, descuento, motivo_descuento, notas, folio, folio_externo, moneda, tipo_cambio, flete_caja,
                        destino_colonia, destino_ciudad, destino_estado, aumento_centavos_kg, kg_bascula)
    values (p_venta->>'especie', (p_venta->>'fecha')::date, v_cliente, nullif(trim(p_venta->>'destino'), ''),
            coalesce(p_venta->>'tipo_pago', 'factura'), nullif(p_venta->>'empresa_factura_id', '')::bigint,
            nullif(trim(p_venta->>'factura'), ''), coalesce(p_venta->>'forma_pago', 'contado'),
            coalesce((p_venta->>'anticipo')::numeric, 0), coalesce((p_venta->>'flete_kg')::numeric, 0),
            coalesce((p_venta->>'merma_kg_caja')::numeric, 0), coalesce((p_venta->>'muertos')::int, 0),
            coalesce((p_venta->>'descuento')::numeric, 0), nullif(trim(p_venta->>'motivo_descuento'), ''),
            nullif(trim(p_venta->>'notas'), ''), nullif(trim(p_venta->>'folio'), ''), nullif(trim(p_venta->>'folio_externo'), ''),
            coalesce(nullif(p_venta->>'moneda', ''), 'MXN'), nullif(p_venta->>'tipo_cambio', '')::numeric,
            coalesce(nullif(p_venta->>'flete_caja', '')::numeric, 0),
            nullif(trim(p_venta->>'destino_colonia'), ''), nullif(trim(p_venta->>'destino_ciudad'), ''),
            nullif(trim(p_venta->>'destino_estado'), ''), nullif(p_venta->>'aumento_centavos_kg', '')::numeric,
            v_bascula)
    returning id into v_id;
  else
    update ventas set fecha = (p_venta->>'fecha')::date, cliente_id = v_cliente,
        destino = nullif(trim(p_venta->>'destino'), ''), tipo_pago = coalesce(p_venta->>'tipo_pago', 'factura'),
        empresa_factura_id = nullif(p_venta->>'empresa_factura_id', '')::bigint, factura = nullif(trim(p_venta->>'factura'), ''),
        forma_pago = coalesce(p_venta->>'forma_pago', 'contado'), anticipo = coalesce((p_venta->>'anticipo')::numeric, 0),
        flete_kg = coalesce((p_venta->>'flete_kg')::numeric, 0), merma_kg_caja = coalesce((p_venta->>'merma_kg_caja')::numeric, 0),
        muertos = coalesce((p_venta->>'muertos')::int, 0), descuento = coalesce((p_venta->>'descuento')::numeric, 0),
        motivo_descuento = nullif(trim(p_venta->>'motivo_descuento'), ''), notas = nullif(trim(p_venta->>'notas'), ''),
        folio = nullif(trim(p_venta->>'folio'), ''), folio_externo = nullif(trim(p_venta->>'folio_externo'), ''),
        moneda = coalesce(nullif(p_venta->>'moneda', ''), 'MXN'), tipo_cambio = nullif(p_venta->>'tipo_cambio', '')::numeric,
        flete_caja = coalesce(nullif(p_venta->>'flete_caja', '')::numeric, 0),
        destino_colonia = nullif(trim(p_venta->>'destino_colonia'), ''), destino_ciudad = nullif(trim(p_venta->>'destino_ciudad'), ''),
        destino_estado = nullif(trim(p_venta->>'destino_estado'), ''), aumento_centavos_kg = nullif(p_venta->>'aumento_centavos_kg', '')::numeric,
        kg_bascula = v_bascula
      where id = p_id returning id into v_id;
    if v_id is null then raise exception 'No se encontró la venta % o no tienes permiso para cambiarla', p_id; end if;
    delete from venta_renglones where venta_id = v_id;
  end if;

  insert into venta_renglones (venta_id, granja_id, calidad, cantidad, kg, precio_kg, presentacion, producto_id, precio_por, merma_kg)
  select v_id, nullif(x->>'granja_id', '')::bigint, nullif(trim(x->>'calidad'), ''),
         coalesce((x->>'cantidad')::numeric, 0), nullif(x->>'kg', '')::numeric, (x->>'precio_kg')::numeric,
         nullif(trim(x->>'presentacion'), ''), nullif(x->>'producto_id', '')::bigint,
         coalesce(nullif(x->>'precio_por', ''), 'kg'), nullif(x->>'merma_kg', '')::numeric
  from jsonb_array_elements(p_renglones) x;

  -- Facturas: si se manda la lista, reemplaza las de la venta; ventas.factura guarda los números juntos.
  if p_venta ? 'facturas' then
    delete from venta_facturas where venta_id = v_id;
    insert into venta_facturas (venta_id, numero, empresa_factura_id, monto, fecha)
    select v_id, trim(f->>'numero'),
           coalesce(nullif(f->>'empresa_factura_id', '')::bigint, nullif(p_venta->>'empresa_factura_id', '')::bigint),
           nullif(f->>'monto', '')::numeric, nullif(f->>'fecha', '')::date
    from jsonb_array_elements(p_venta->'facturas') f
    where nullif(trim(f->>'numero'), '') is not null;
    update ventas set factura = (select string_agg(numero, ', ' order by id) from venta_facturas where venta_id = v_id) where id = v_id;
  end if;
  return v_id;
end $$;


-- >>>>>>>>>> migrations/0025_cuentas_bancarias.sql
-- =====================================================================
-- 0025_cuentas_bancarias.sql — A qué cuenta se depositó o transfirió cada cobro
--
--   cuentas_bancarias: catálogo de cuentas de la empresa (banco, terminación, razón social, moneda) más la caja de
--   efectivo. Se registra la cuenta en la venta (cobro de contado o anticipo) y en cada pago de cliente.
--   v_depositos junta todos los cobros por cuenta: base para la futura sección de Bancos.
-- =====================================================================

create table cuentas_bancarias (
  id                  bigint generated always as identity primary key,
  nombre              text not null unique,           -- cómo se le conoce: "BBVA Pecuaria 1234", "Caja efectivo"
  tipo                text not null default 'banco' check (tipo in ('banco', 'caja')),
  banco               text,
  numero              text,                            -- terminación o CLABE
  empresa_factura_id  bigint references empresas_factura (id),
  moneda              text not null default 'MXN' check (moneda in ('MXN', 'USD')),
  activa              boolean not null default true,
  creado_por          uuid references auth.users (id),
  creado_en           timestamptz default now()
);
select aplicar_seguridad('cuentas_bancarias', 'catalogos');
create policy capturar_ventas on cuentas_bancarias for insert to authenticated with check (puede_capturar('ventas'));
insert into cuentas_bancarias (nombre, tipo) values ('CAJA (EFECTIVO)', 'caja') on conflict (nombre) do nothing;

alter table ventas add column cuenta_id bigint references cuentas_bancarias (id);
alter table pagos_cliente add column cuenta_id bigint references cuentas_bancarias (id);

drop view v_saldos_clientes;
drop view v_pagos;
drop view v_ventas;

-- Ventas (igual que 0024 + cuenta de depósito al final).
create view v_ventas with (security_invoker = true) as
select v.id, v.especie, v.fecha, v.cliente_id, c.nombre as cliente, c.rfc, v.destino,
       v.tipo_pago, v.empresa_factura_id, e.nombre as empresa_factura, v.factura, v.forma_pago, v.anticipo,
       v.flete_kg, v.merma_kg_caja, v.muertos, v.descuento, v.motivo_descuento, v.notas,
       coalesce(t.cantidad, 0) as cantidad, coalesce(t.kg_brutos, 0) as kg_brutos, coalesce(t.merma_kg, 0) as merma_kg,
       coalesce(t.kg_netos, 0) as kg_netos,
       case when t.cantidad > 0 and t.kg_brutos > 0 then round(t.kg_brutos / t.cantidad, 2) end as peso_promedio,
       coalesce(t.importe, 0) as subtotal,
       coalesce(t.importe, 0) - v.descuento as total,
       case when t.kg_netos > 0 then round((coalesce(t.importe, 0) - v.descuento) / t.kg_netos, 4) end as precio_promedio_kg,
       case when v.forma_pago = 'contado' then 0
            else greatest(coalesce(t.importe, 0) - v.descuento - v.anticipo - coalesce(pg.pagado, 0), 0) end as saldo,
       t.calidades, t.granjas,
       pf.nombre as capturado_por, v.capturado_en, pm.nombre as modificado_por, v.modificado_en,
       v.folio, v.folio_externo, v.moneda, v.tipo_cambio,
       coalesce(pg.pagado, 0) as pagado, t.productos, t.presentaciones,
       v.flete_caja, coalesce(t.flete, 0) as flete_total,
       coalesce(t.importe, 0) - v.descuento - coalesce(t.flete, 0) as neto,
       case when t.kg_netos > 0 then round((coalesce(t.importe, 0) - v.descuento - coalesce(t.flete, 0)) / t.kg_netos, 4) end as precio_neto_kg,
       v.destino_colonia, v.destino_ciudad, v.destino_estado, v.aumento_centavos_kg,
       v.kg_bascula, coalesce(fc.n, 0) as num_facturas, fc.facturas, fc.facturado,
       v.cuenta_id, cb.nombre as cuenta
from ventas v
join clientes c on c.id = v.cliente_id
left join empresas_factura e on e.id = v.empresa_factura_id
left join cuentas_bancarias cb on cb.id = v.cuenta_id
left join perfiles pf on pf.id = v.capturado_por
left join perfiles pm on pm.id = v.modificado_por
left join lateral (
  select sum(r.cantidad) as cantidad, sum(r.kg_brutos) as kg_brutos, sum(r.merma_kg) as merma_kg, sum(r.kg_netos) as kg_netos,
         sum(r.importe) as importe, sum(r.flete_importe) as flete,
         string_agg(distinct r.calidad, ', ') as calidades, string_agg(distinct r.granja, ', ') as granjas,
         string_agg(distinct r.producto, ', ') as productos, string_agg(distinct r.presentacion, ', ') as presentaciones
  from v_venta_renglones r where r.venta_id = v.id
) t on true
left join lateral (select sum(a.monto) as pagado from pago_aplicaciones a where a.venta_id = v.id) pg on true
left join lateral (
  select count(*) as n, sum(f.monto) as facturado,
         string_agg(f.numero || coalesce(' · ' || ef.nombre, ''), ', ' order by f.id) as facturas
  from venta_facturas f left join empresas_factura ef on ef.id = f.empresa_factura_id where f.venta_id = v.id
) fc on true;





create view v_pagos with (security_invoker = true) as
select p.id, p.cliente_id, c.nombre as cliente, p.fecha, p.monto, p.moneda, p.tipo_cambio, p.forma, p.banco, p.referencia,
       p.factura, p.notas, coalesce(a.aplicado, 0) as aplicado, p.monto - coalesce(a.aplicado, 0) as sin_aplicar,
       a.ventas, pf.nombre as capturado_por, p.capturado_en,
       p.cuenta_id, cb.nombre as cuenta
from pagos_cliente p
join clientes c on c.id = p.cliente_id
left join cuentas_bancarias cb on cb.id = p.cuenta_id
left join perfiles pf on pf.id = p.capturado_por
left join lateral (
  select sum(pa.monto) as aplicado,
         string_agg(coalesce(v.folio, to_char(v.fecha, 'DD/MM')) || ' (' || to_char(pa.monto, 'FM999,999,990.00') || ')', ', ' order by v.fecha) as ventas
  from pago_aplicaciones pa join ventas v on v.id = pa.venta_id where pa.pago_id = p.id
) a on true;


-- Saldo por cliente y moneda: lo que deben las ventas a crédito menos pagos sin aplicar.
create view v_saldos_clientes with (security_invoker = true) as
with ventas_c as (
  select cliente_id, moneda, count(*) filter (where saldo > 0) as ventas_con_saldo, sum(saldo) as saldo_ventas,
         sum(total) as vendido, min(fecha) filter (where saldo > 0) as venta_mas_antigua
  from v_ventas group by cliente_id, moneda
), pagos_c as (
  select cliente_id, moneda, sum(sin_aplicar) as a_favor, sum(monto) as pagado, max(fecha) as ultimo_pago
  from v_pagos group by cliente_id, moneda
)
select c.id as cliente_id, c.nombre as cliente, c.rfc, coalesce(v.moneda, p.moneda) as moneda,
       coalesce(v.vendido, 0) as vendido, coalesce(p.pagado, 0) as pagado,
       coalesce(v.ventas_con_saldo, 0) as ventas_con_saldo, coalesce(v.saldo_ventas, 0) as saldo_ventas,
       coalesce(p.a_favor, 0) as a_favor, coalesce(v.saldo_ventas, 0) - coalesce(p.a_favor, 0) as saldo,
       v.venta_mas_antigua, p.ultimo_pago
from ventas_c v
full join pagos_c p on p.cliente_id = v.cliente_id and p.moneda = v.moneda
join clientes c on c.id = coalesce(v.cliente_id, p.cliente_id);





-- Cobros por cuenta: ventas de contado (total), anticipos de ventas a crédito y pagos de clientes.
create view v_depositos with (security_invoker = true) as
select 'venta' as origen, v.id as origen_id, v.fecha, v.cliente_id, v.cliente, v.especie, v.folio,
       v.total as monto, v.moneda, v.cuenta_id, v.cuenta, 'Venta de contado' as concepto
from v_ventas v where v.forma_pago = 'contado' and v.total > 0
union all
select 'anticipo', v.id, v.fecha, v.cliente_id, v.cliente, v.especie, v.folio,
       v.anticipo, v.moneda, v.cuenta_id, v.cuenta, 'Anticipo de venta a crédito'
from v_ventas v where v.forma_pago = 'credito' and v.anticipo > 0
union all
select 'pago', p.id, p.fecha, p.cliente_id, p.cliente, null, p.referencia,
       p.monto, p.moneda, p.cuenta_id, p.cuenta, 'Pago de cliente'
from v_pagos p;

-- Guarda encabezado + renglones + facturas. Reemplaza la de 0024 (agrega cuenta de depósito).
create or replace function guardar_venta(p_venta jsonb, p_renglones jsonb, p_id bigint default null) returns bigint
language plpgsql as $$
declare
  v_id bigint;
  v_cliente bigint := (p_venta->>'cliente_id')::bigint;
  v_bascula numeric := nullif(p_venta->>'kg_bascula', '')::numeric;
  v_cajas numeric;
begin
  -- Pesada única (huevo): los kg de báscula se reparten entre los renglones en proporción a las cajas;
  -- el último renglón se lleva el redondeo para que la suma sea exacta.
  if v_bascula > 0 then
    select sum(coalesce((x->>'cantidad')::numeric, 0)) into v_cajas from jsonb_array_elements(p_renglones) x;
    if coalesce(v_cajas, 0) <= 0 then raise exception 'Captura las cajas de cada renglón para repartir la pesada'; end if;
    select jsonb_agg(case when n = total_n then x || jsonb_build_object('kg', v_bascula - acumulado)
                          else x || jsonb_build_object('kg', kg) end order by n)
      into p_renglones
    from (select x, n, count(*) over () as total_n, kg,
                 coalesce(sum(kg) over (order by n rows between unbounded preceding and 1 preceding), 0) as acumulado
          from (select x, n, round(v_bascula * coalesce((x->>'cantidad')::numeric, 0) / v_cajas, 2) as kg
                from jsonb_array_elements(p_renglones) with ordinality as e (x, n)) a) b;
  end if;
  if v_cliente is null then raise exception 'Elige el cliente'; end if;
  if jsonb_array_length(coalesce(p_renglones, '[]')) = 0 then raise exception 'La venta necesita al menos un renglón'; end if;
  if p_venta->>'tipo_pago' = 'factura' and nullif(p_venta->>'empresa_factura_id', '') is null then
    raise exception 'Elige la razón social con la que se factura';
  end if;
  if exists (select 1 from jsonb_array_elements(p_renglones) x
             where coalesce(x->>'precio_por', 'kg') = 'kg' and coalesce((x->>'kg')::numeric, 0) <= 0) then
    raise exception 'Captura los kg de cada renglón que se cobra por kg';
  end if;

  if p_id is null then
    insert into ventas (especie, fecha, cliente_id, destino, tipo_pago, empresa_factura_id, factura, forma_pago, anticipo,
                        flete_kg, merma_kg_caja, muertos, descuento, motivo_descuento, notas, folio, folio_externo, moneda, tipo_cambio, flete_caja,
                        destino_colonia, destino_ciudad, destino_estado, aumento_centavos_kg, kg_bascula, cuenta_id)
    values (p_venta->>'especie', (p_venta->>'fecha')::date, v_cliente, nullif(trim(p_venta->>'destino'), ''),
            coalesce(p_venta->>'tipo_pago', 'factura'), nullif(p_venta->>'empresa_factura_id', '')::bigint,
            nullif(trim(p_venta->>'factura'), ''), coalesce(p_venta->>'forma_pago', 'contado'),
            coalesce((p_venta->>'anticipo')::numeric, 0), coalesce((p_venta->>'flete_kg')::numeric, 0),
            coalesce((p_venta->>'merma_kg_caja')::numeric, 0), coalesce((p_venta->>'muertos')::int, 0),
            coalesce((p_venta->>'descuento')::numeric, 0), nullif(trim(p_venta->>'motivo_descuento'), ''),
            nullif(trim(p_venta->>'notas'), ''), nullif(trim(p_venta->>'folio'), ''), nullif(trim(p_venta->>'folio_externo'), ''),
            coalesce(nullif(p_venta->>'moneda', ''), 'MXN'), nullif(p_venta->>'tipo_cambio', '')::numeric,
            coalesce(nullif(p_venta->>'flete_caja', '')::numeric, 0),
            nullif(trim(p_venta->>'destino_colonia'), ''), nullif(trim(p_venta->>'destino_ciudad'), ''),
            nullif(trim(p_venta->>'destino_estado'), ''), nullif(p_venta->>'aumento_centavos_kg', '')::numeric,
            v_bascula, nullif(p_venta->>'cuenta_id', '')::bigint)
    returning id into v_id;
  else
    update ventas set fecha = (p_venta->>'fecha')::date, cliente_id = v_cliente,
        destino = nullif(trim(p_venta->>'destino'), ''), tipo_pago = coalesce(p_venta->>'tipo_pago', 'factura'),
        empresa_factura_id = nullif(p_venta->>'empresa_factura_id', '')::bigint, factura = nullif(trim(p_venta->>'factura'), ''),
        forma_pago = coalesce(p_venta->>'forma_pago', 'contado'), anticipo = coalesce((p_venta->>'anticipo')::numeric, 0),
        flete_kg = coalesce((p_venta->>'flete_kg')::numeric, 0), merma_kg_caja = coalesce((p_venta->>'merma_kg_caja')::numeric, 0),
        muertos = coalesce((p_venta->>'muertos')::int, 0), descuento = coalesce((p_venta->>'descuento')::numeric, 0),
        motivo_descuento = nullif(trim(p_venta->>'motivo_descuento'), ''), notas = nullif(trim(p_venta->>'notas'), ''),
        folio = nullif(trim(p_venta->>'folio'), ''), folio_externo = nullif(trim(p_venta->>'folio_externo'), ''),
        moneda = coalesce(nullif(p_venta->>'moneda', ''), 'MXN'), tipo_cambio = nullif(p_venta->>'tipo_cambio', '')::numeric,
        flete_caja = coalesce(nullif(p_venta->>'flete_caja', '')::numeric, 0),
        destino_colonia = nullif(trim(p_venta->>'destino_colonia'), ''), destino_ciudad = nullif(trim(p_venta->>'destino_ciudad'), ''),
        destino_estado = nullif(trim(p_venta->>'destino_estado'), ''), aumento_centavos_kg = nullif(p_venta->>'aumento_centavos_kg', '')::numeric,
        kg_bascula = v_bascula, cuenta_id = nullif(p_venta->>'cuenta_id', '')::bigint
      where id = p_id returning id into v_id;
    if v_id is null then raise exception 'No se encontró la venta % o no tienes permiso para cambiarla', p_id; end if;
    delete from venta_renglones where venta_id = v_id;
  end if;

  insert into venta_renglones (venta_id, granja_id, calidad, cantidad, kg, precio_kg, presentacion, producto_id, precio_por, merma_kg)
  select v_id, nullif(x->>'granja_id', '')::bigint, nullif(trim(x->>'calidad'), ''),
         coalesce((x->>'cantidad')::numeric, 0), nullif(x->>'kg', '')::numeric, (x->>'precio_kg')::numeric,
         nullif(trim(x->>'presentacion'), ''), nullif(x->>'producto_id', '')::bigint,
         coalesce(nullif(x->>'precio_por', ''), 'kg'), nullif(x->>'merma_kg', '')::numeric
  from jsonb_array_elements(p_renglones) x;

  -- Facturas: si se manda la lista, reemplaza las de la venta; ventas.factura guarda los números juntos.
  if p_venta ? 'facturas' then
    delete from venta_facturas where venta_id = v_id;
    insert into venta_facturas (venta_id, numero, empresa_factura_id, monto, fecha)
    select v_id, trim(f->>'numero'),
           coalesce(nullif(f->>'empresa_factura_id', '')::bigint, nullif(p_venta->>'empresa_factura_id', '')::bigint),
           nullif(f->>'monto', '')::numeric, nullif(f->>'fecha', '')::date
    from jsonb_array_elements(p_venta->'facturas') f
    where nullif(trim(f->>'numero'), '') is not null;
    update ventas set factura = (select string_agg(numero, ', ' order by id) from venta_facturas where venta_id = v_id) where id = v_id;
  end if;
  return v_id;
end $$;


-- Registra (o corrige) un pago. Reemplaza la de 0019 (agrega cuenta de depósito).
create or replace function registrar_pago(p_pago jsonb, p_aplicaciones jsonb default '[]', p_id bigint default null) returns bigint
language plpgsql as $$
declare
  v_id bigint;
  v_cliente bigint := (p_pago->>'cliente_id')::bigint;
  v_moneda text := coalesce(nullif(p_pago->>'moneda', ''), 'MXN');
  v_monto numeric := (p_pago->>'monto')::numeric;
  x jsonb;
  v record;
begin
  if v_cliente is null then raise exception 'Elige el cliente'; end if;
  if coalesce(v_monto, 0) <= 0 then raise exception 'El monto del pago debe ser mayor a cero'; end if;
  if (select coalesce(sum((a->>'monto')::numeric), 0) from jsonb_array_elements(coalesce(p_aplicaciones, '[]')) a) > v_monto + 0.005 then
    raise exception 'Lo aplicado a las ventas es mayor que el pago';
  end if;

  if p_id is null then
    insert into pagos_cliente (cliente_id, fecha, monto, moneda, tipo_cambio, forma, banco, referencia, factura, notas, cuenta_id)
    values (v_cliente, (p_pago->>'fecha')::date, v_monto, v_moneda, nullif(p_pago->>'tipo_cambio', '')::numeric,
            coalesce(nullif(p_pago->>'forma', ''), 'transferencia'), nullif(trim(p_pago->>'banco'), ''),
            nullif(trim(p_pago->>'referencia'), ''), nullif(trim(p_pago->>'factura'), ''), nullif(trim(p_pago->>'notas'), ''),
            nullif(p_pago->>'cuenta_id', '')::bigint)
    returning id into v_id;
  else
    update pagos_cliente set cliente_id = v_cliente, fecha = (p_pago->>'fecha')::date, monto = v_monto, moneda = v_moneda,
        tipo_cambio = nullif(p_pago->>'tipo_cambio', '')::numeric, forma = coalesce(nullif(p_pago->>'forma', ''), 'transferencia'),
        banco = nullif(trim(p_pago->>'banco'), ''), referencia = nullif(trim(p_pago->>'referencia'), ''),
        factura = nullif(trim(p_pago->>'factura'), ''), notas = nullif(trim(p_pago->>'notas'), ''),
        cuenta_id = nullif(p_pago->>'cuenta_id', '')::bigint
      where id = p_id returning id into v_id;
    if v_id is null then raise exception 'No se encontró el pago % o no tienes permiso para cambiarlo', p_id; end if;
    delete from pago_aplicaciones where pago_id = v_id;
  end if;

  for x in select * from jsonb_array_elements(coalesce(p_aplicaciones, '[]')) loop
    select vv.id, vv.cliente_id, vv.moneda, vv.saldo, vv.folio, vv.fecha into v from v_ventas vv where vv.id = (x->>'venta_id')::bigint;
    if v.id is null then raise exception 'No se encontró la venta %', x->>'venta_id'; end if;
    if v.cliente_id <> v_cliente then raise exception 'La venta del % es de otro cliente', to_char(v.fecha, 'DD/MM/YYYY'); end if;
    if v.moneda <> v_moneda then raise exception 'La venta del % es en %, el pago en %', to_char(v.fecha, 'DD/MM/YYYY'), v.moneda, v_moneda; end if;
    if (x->>'monto')::numeric > v.saldo + 0.005 then
      raise exception 'A la venta del % solo le quedan % de saldo', to_char(v.fecha, 'DD/MM/YYYY'), v.saldo;
    end if;
    insert into pago_aplicaciones (pago_id, venta_id, monto) values (v_id, v.id, (x->>'monto')::numeric);
  end loop;
  return v_id;
end $$;

-- >>>>>>>>>> migrations/0026_permisos_ver.sql
-- =====================================================================
-- 0026_permisos_ver.sql — Permisos para VER y para CAPTURAR, por módulo y por tipo de venta
--
--   Antes: todo usuario activo veía todo; los módulos marcados eran los que podía capturar.
--   Ahora cada permiso tiene nivel 'ver' o 'capturar' (capturar incluye ver) y nadie ve un módulo que el
--   administrador no le haya dado. El administrador y el director ven todo; el administrador captura todo.
--   Permisos: avisos (Inicio), planta, granjas, ventas_huevo, ventas_cerdo, ventas_ganado, ventas_borrego,
--   ventas_berries, ventas_general, cobranza. Los catálogos generales (granjas, clientes, razones sociales,
--   cuentas) los siguen leyendo todos porque los formularios los usan.
--   Quien tenía el permiso 'ventas' recibe todos los tipos de venta y cobranza; todos los usuarios que ya
--   existían conservan ver planta, granjas y avisos (como hasta hoy). Repetible.
-- =====================================================================

alter table modulos add column if not exists activo boolean not null default true;
alter table modulos add column if not exists grupo text;

insert into modulos (codigo, nombre, orden, grupo) values
  ('avisos',         'Avisos en Inicio',      0, 'General'),
  ('granjas',        'Granjas y casetas',     1, 'General'),
  ('ventas_huevo',   'Ventas de huevo',      20, 'Ventas'),
  ('ventas_cerdo',   'Ventas de cerdo',      21, 'Ventas'),
  ('ventas_ganado',  'Ventas de ganado',     22, 'Ventas'),
  ('ventas_borrego', 'Ventas de borregos',   23, 'Ventas'),
  ('ventas_berries', 'Ventas de berries',    24, 'Ventas'),
  ('ventas_general', 'Ventas generales',     25, 'Ventas'),
  ('cobranza',       'Cobranza y saldos',    26, 'Ventas')
on conflict (codigo) do update set nombre = excluded.nombre, orden = excluded.orden, grupo = excluded.grupo;
update modulos set grupo = 'Planta', orden = 10 where codigo = 'planta';
update modulos set grupo = 'Catálogos', orden = 90, nombre = 'Catálogos (fórmulas, materias primas, casetas)' where codigo = 'catalogos';
-- 'ventas' se reemplaza por los permisos por tipo; finanzas y compras aún no tienen pantalla.
update modulos set activo = false where codigo in ('ventas', 'finanzas', 'compras');
update modulos set grupo = 'Próximamente', orden = 50 + orden where codigo in ('cerdos', 'aves', 'almacen', 'ganado', 'borregos', 'berries', 'gastos', 'nomina', 'reportes') and grupo is null;

alter table perfil_modulos add column if not exists nivel text not null default 'capturar' check (nivel in ('ver', 'capturar'));

-- Usuarios existentes: 'ventas' → todos los tipos de venta + cobranza; todos conservan ver planta, granjas y avisos.
insert into perfil_modulos (perfil_id, modulo, nivel)
select pm.perfil_id, m.codigo, 'capturar' from perfil_modulos pm
cross join (values ('ventas_huevo'), ('ventas_cerdo'), ('ventas_ganado'), ('ventas_borrego'), ('ventas_berries'), ('ventas_general'), ('cobranza')) m (codigo)
where pm.modulo = 'ventas'
on conflict (perfil_id, modulo) do nothing;
delete from perfil_modulos where modulo = 'ventas';
insert into perfil_modulos (perfil_id, modulo, nivel)
select p.id, m.codigo, 'ver' from perfiles p cross join (values ('planta'), ('granjas'), ('avisos')) m (codigo)
where p.rol not in ('administrador', 'director')
  and not exists (select 1 from perfil_modulos x where x.modulo = 'avisos')   -- solo la primera vez
on conflict (perfil_id, modulo) do nothing;

-- ---------- Funciones de permiso ----------
create or replace function puede_ver(p_modulo text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from perfiles where id = auth.uid() and activo and rol in ('administrador', 'director'))
      or exists (select 1 from perfil_modulos pm join perfiles p on p.id = pm.perfil_id
                 where pm.perfil_id = auth.uid() and p.activo and pm.modulo = p_modulo);
$$;

create or replace function puede_capturar(p_modulo text) returns boolean
language sql stable security definer set search_path = public as $$
  select es_admin() or exists (
    select 1 from perfil_modulos pm join perfiles p on p.id = pm.perfil_id
    where pm.perfil_id = auth.uid() and p.activo and pm.modulo = p_modulo and pm.nivel = 'capturar');
$$;

-- Alguna venta o cobranza (para clientes, productos y cuentas que se dan de alta desde Ventas).
create or replace function puede_capturar_ventas() returns boolean
language sql stable security definer set search_path = public as $$
  select es_admin() or exists (
    select 1 from perfil_modulos pm join perfiles p on p.id = pm.perfil_id
    where pm.perfil_id = auth.uid() and p.activo and pm.nivel = 'capturar' and (pm.modulo like 'ventas\_%' or pm.modulo = 'cobranza'));
$$;
revoke execute on function puede_ver(text) from anon;
revoke execute on function puede_capturar_ventas() from anon;

-- ---------- Planta: solo con permiso de planta ----------
do $$
declare t text;
begin
  foreach t in array array['llegadas_mp', 'pedidos_alimento', 'pedido_detalle', 'ordenes_produccion', 'orden_medicacion',
    'salidas_alimento', 'salida_detalle', 'ajustes_mp', 'conteos_mp', 'movimientos_mp', 'saldos_mp', 'inventario_inicial',
    'orden_ingredientes', 'orden_extras', 'contratos_mp', 'pesadas_conjuntas', 'notas_entrada',
    'materias_primas', 'formulas', 'formula_ingredientes', 'formula_alias', 'bodegas', 'camiones', 'grupos_almacen'] loop
    execute format('drop policy if exists leer on %I', t);
    execute format('create policy leer on %I for select to authenticated using (puede_ver(''planta''))', t);
  end loop;
end $$;

-- ---------- Ventas: cada tipo con su permiso; cobranza ve todas las ventas para aplicar pagos ----------
drop policy if exists leer on ventas;
drop policy if exists capturar on ventas;
drop policy if exists editar on ventas;
create policy leer on ventas for select to authenticated using (puede_ver('ventas_' || especie) or puede_ver('cobranza'));
create policy capturar on ventas for insert to authenticated with check (puede_capturar('ventas_' || especie));
create policy editar on ventas for update to authenticated
  using (puede_capturar('ventas_' || especie)) with check (puede_capturar('ventas_' || especie));

do $$
declare t text;
begin
  foreach t in array array['venta_renglones', 'venta_facturas'] loop
    execute format('drop policy if exists leer on %I', t);
    execute format('drop policy if exists capturar on %I', t);
    execute format('drop policy if exists editar on %I', t);
    execute format('drop policy if exists borrar_ventas on %I', t);
    -- la subconsulta a ventas ya pasa por su propia regla de lectura
    execute format('create policy leer on %I for select to authenticated using (exists (select 1 from ventas v where v.id = venta_id))', t);
    execute format('create policy capturar on %I for insert to authenticated with check (exists (select 1 from ventas v where v.id = venta_id and puede_capturar(''ventas_'' || v.especie)))', t);
    execute format('create policy editar on %I for update to authenticated using (exists (select 1 from ventas v where v.id = venta_id and puede_capturar(''ventas_'' || v.especie)))', t);
    execute format('create policy borrar_ventas on %I for delete to authenticated using (exists (select 1 from ventas v where v.id = venta_id and puede_capturar(''ventas_'' || v.especie)))', t);
  end loop;
  foreach t in array array['pagos_cliente', 'pago_aplicaciones'] loop
    execute format('drop policy if exists leer on %I', t);
    execute format('drop policy if exists capturar on %I', t);
    execute format('drop policy if exists editar on %I', t);
    execute format('drop policy if exists borrar_ventas on %I', t);
    execute format('create policy leer on %I for select to authenticated using (puede_ver(''cobranza''))', t);
    execute format('create policy capturar on %I for insert to authenticated with check (puede_capturar(''cobranza''))', t);
    execute format('create policy editar on %I for update to authenticated using (puede_capturar(''cobranza'')) with check (puede_capturar(''cobranza''))', t);
    execute format('create policy borrar_ventas on %I for delete to authenticated using (puede_capturar(''cobranza''))', t);
  end loop;
end $$;

-- Quien ve una venta ve también lo que se le ha pagado (para que su saldo salga bien sin permiso de cobranza).
drop policy leer on pago_aplicaciones;
create policy leer on pago_aplicaciones for select to authenticated
  using (puede_ver('cobranza') or exists (select 1 from ventas v where v.id = venta_id));

drop policy if exists capturar_ventas on clientes;
drop policy if exists editar_ventas on clientes;
create policy capturar_ventas on clientes for insert to authenticated with check (puede_capturar_ventas());
create policy editar_ventas on clientes for update to authenticated using (puede_capturar_ventas()) with check (puede_capturar_ventas());
drop policy if exists capturar_ventas on productos_venta;
create policy capturar_ventas on productos_venta for insert to authenticated with check (puede_capturar_ventas());
drop policy if exists capturar_ventas on cuentas_bancarias;
create policy capturar_ventas on cuentas_bancarias for insert to authenticated with check (puede_capturar_ventas());

-- ---------- Usuarios: alta con permisos de ver y de capturar ----------
drop function if exists guardar_perfil(text, text, rol_usuario, text[], boolean);
create or replace function guardar_perfil(p_email text, p_nombre text, p_rol rol_usuario, p_ver text[], p_capturar text[], p_activo boolean default true)
returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if not es_admin() then raise exception 'Solo el administrador puede dar de alta usuarios'; end if;
  select id into v_id from auth.users where lower(email) = lower(trim(p_email));
  if v_id is null then
    raise exception 'No existe el correo %. Primero créalo en Supabase → Authentication → Users', p_email;
  end if;
  if v_id = auth.uid() and (p_rol <> 'administrador' or not p_activo) then
    raise exception 'No puedes quitarte a ti mismo el rol de administrador';
  end if;
  insert into perfiles (id, nombre, rol, activo) values (v_id, trim(p_nombre), p_rol, p_activo)
  on conflict (id) do update set nombre = excluded.nombre, rol = excluded.rol, activo = excluded.activo;
  delete from perfil_modulos where perfil_id = v_id;
  insert into perfil_modulos (perfil_id, modulo, nivel)
  select v_id, m, case when m = any (coalesce(p_capturar, '{}')) then 'capturar' else 'ver' end
  from (select unnest(coalesce(p_ver, '{}')) union select unnest(coalesce(p_capturar, '{}'))) x (m)
  where m in (select codigo from modulos where activo);
  return v_id;
end $$;

drop function if exists listar_usuarios();
create or replace function listar_usuarios()
returns table (id uuid, email text, nombre text, rol rol_usuario, activo boolean, modulos text[], captura text[])
language plpgsql stable security definer set search_path = public as $$
begin
  if not es_admin() then raise exception 'Solo el administrador puede ver los usuarios'; end if;
  return query
    select p.id, u.email::text, p.nombre, p.rol, p.activo,
           coalesce(array_agg(pm.modulo order by pm.modulo) filter (where pm.modulo is not null), '{}'),
           coalesce(array_agg(pm.modulo order by pm.modulo) filter (where pm.nivel = 'capturar'), '{}')
    from perfiles p
    join auth.users u on u.id = p.id
    left join perfil_modulos pm on pm.perfil_id = p.id
    group by p.id, u.email
    order by p.nombre;
end $$;

-- Mis permisos (para armar el menú): modulos = lo que puedo ver; captura = lo que puedo capturar.
drop function if exists mi_perfil();
create or replace function mi_perfil()
returns table (id uuid, nombre text, rol rol_usuario, activo boolean, modulos text[], captura text[])
language sql stable security definer set search_path = public as $$
  select p.id, p.nombre, p.rol, p.activo,
         case when p.rol in ('administrador', 'director') then array(select codigo from modulos where activo order by orden)
              else coalesce(array_agg(pm.modulo) filter (where pm.modulo is not null), '{}') end,
         case when p.rol = 'administrador' then array(select codigo from modulos where activo order by orden)
              else coalesce(array_agg(pm.modulo) filter (where pm.nivel = 'capturar'), '{}') end
  from perfiles p
  left join perfil_modulos pm on pm.perfil_id = p.id
  where p.id = auth.uid()
  group by p.id;
$$;
revoke execute on function guardar_perfil(text, text, rol_usuario, text[], text[], boolean) from anon;
revoke execute on function listar_usuarios() from anon;
revoke execute on function mi_perfil() from anon;

-- >>>>>>>>>> migrations/0027_pagos_por_factura.sql
-- =====================================================================
-- 0027_pagos_por_factura.sql — Los pagos de clientes se aplican a facturas; cada factura con su saldo y estado
--
--   pago_aplicaciones.factura_id: el abono va a una factura (y por ella a su venta/viaje). Sin factura_id se abona a la
--   venta completa, como antes. v_facturas_venta: monto, pagado, saldo y estado (pendiente / parcial / pagada) de cada
--   factura. El anticipo y los abonos a la venta completa se reparten entre sus facturas en orden.
--   Una factura sin monto, si es la única de la venta, vale el total de la venta.
--   guardar_venta ya no borra y vuelve a crear las facturas: conserva las que siguen para no perder sus pagos.
-- =====================================================================

alter table pago_aplicaciones drop constraint pago_aplicaciones_pkey;
alter table pago_aplicaciones add column id bigint generated always as identity primary key;
alter table pago_aplicaciones add column factura_id bigint references venta_facturas (id) on delete cascade;
create unique index pago_aplicaciones_unica on pago_aplicaciones (pago_id, venta_id, coalesce(factura_id, 0));
create index on pago_aplicaciones (factura_id);

create view v_facturas_venta with (security_invoker = true) as
with f as (
  select f.id, f.venta_id, f.numero, f.empresa_factura_id, f.fecha, vv.fecha as fecha_venta, vv.cliente_id, vv.cliente,
         vv.especie, vv.moneda, vv.folio, vv.forma_pago,
         coalesce(f.monto, case when count(*) over (partition by f.venta_id) = 1 then vv.total end) as monto,
         coalesce((select sum(a.monto) from pago_aplicaciones a where a.factura_id = f.id), 0) as aplicado,
         vv.anticipo + coalesce((select sum(a.monto) from pago_aplicaciones a where a.venta_id = f.venta_id and a.factura_id is null), 0) as general
  from venta_facturas f
  join v_ventas vv on vv.id = f.venta_id
), g as (
  select f.*, greatest(coalesce(f.monto, 0) - f.aplicado, 0) as propio,
         coalesce(sum(greatest(coalesce(f.monto, 0) - f.aplicado, 0)) over (partition by f.venta_id order by f.id
                  rows between unbounded preceding and 1 preceding), 0) as antes
  from f
), h as (
  select g.*, case when g.forma_pago = 'contado' then g.monto
                   else g.aplicado + greatest(0, least(g.propio, g.general - g.antes)) end as pagado
  from g
)
select h.id, h.venta_id, h.numero, h.empresa_factura_id, e.nombre as empresa, h.fecha, h.fecha_venta, h.cliente_id, h.cliente,
       h.especie, h.moneda, h.folio, h.monto, h.pagado,
       case when h.monto is not null then greatest(h.monto - h.pagado, 0) end as saldo,
       case when h.monto is null then 'sin_monto'
            when h.monto - h.pagado <= 0.005 then 'pagada'
            when h.pagado > 0.005 then 'parcial'
            else 'pendiente' end as estado
from h left join empresas_factura e on e.id = h.empresa_factura_id;

-- Pagos: "aplicado a" ahora dice la factura (o el folio/fecha de la venta si se abonó a la venta completa).
create or replace view v_pagos with (security_invoker = true) as
select p.id, p.cliente_id, c.nombre as cliente, p.fecha, p.monto, p.moneda, p.tipo_cambio, p.forma, p.banco, p.referencia,
       p.factura, p.notas, coalesce(a.aplicado, 0) as aplicado, p.monto - coalesce(a.aplicado, 0) as sin_aplicar,
       a.ventas, pf.nombre as capturado_por, p.capturado_en,
       p.cuenta_id, cb.nombre as cuenta
from pagos_cliente p
join clientes c on c.id = p.cliente_id
left join cuentas_bancarias cb on cb.id = p.cuenta_id
left join perfiles pf on pf.id = p.capturado_por
left join lateral (
  select sum(pa.monto) as aplicado,
         string_agg(coalesce('Fact. ' || vf.numero, v.folio, to_char(v.fecha, 'DD/MM')) || ' (' || to_char(pa.monto, 'FM999,999,990.00') || ')',
                    ', ' order by v.fecha, pa.id) as ventas
  from pago_aplicaciones pa join ventas v on v.id = pa.venta_id left join venta_facturas vf on vf.id = pa.factura_id
  where pa.pago_id = p.id
) a on true;

-- Guarda encabezado + renglones + facturas. Reemplaza la de 0025 (conserva facturas con pagos).
create or replace function guardar_venta(p_venta jsonb, p_renglones jsonb, p_id bigint default null) returns bigint
language plpgsql as $$
declare
  v_id bigint;
  v_cliente bigint := (p_venta->>'cliente_id')::bigint;
  v_bascula numeric := nullif(p_venta->>'kg_bascula', '')::numeric;
  v_cajas numeric;
  v_quitada text;
begin
  -- Pesada única (huevo): los kg de báscula se reparten entre los renglones en proporción a las cajas;
  -- el último renglón se lleva el redondeo para que la suma sea exacta.
  if v_bascula > 0 then
    select sum(coalesce((x->>'cantidad')::numeric, 0)) into v_cajas from jsonb_array_elements(p_renglones) x;
    if coalesce(v_cajas, 0) <= 0 then raise exception 'Captura las cajas de cada renglón para repartir la pesada'; end if;
    select jsonb_agg(case when n = total_n then x || jsonb_build_object('kg', v_bascula - acumulado)
                          else x || jsonb_build_object('kg', kg) end order by n)
      into p_renglones
    from (select x, n, count(*) over () as total_n, kg,
                 coalesce(sum(kg) over (order by n rows between unbounded preceding and 1 preceding), 0) as acumulado
          from (select x, n, round(v_bascula * coalesce((x->>'cantidad')::numeric, 0) / v_cajas, 2) as kg
                from jsonb_array_elements(p_renglones) with ordinality as e (x, n)) a) b;
  end if;
  if v_cliente is null then raise exception 'Elige el cliente'; end if;
  if jsonb_array_length(coalesce(p_renglones, '[]')) = 0 then raise exception 'La venta necesita al menos un renglón'; end if;
  if p_venta->>'tipo_pago' = 'factura' and nullif(p_venta->>'empresa_factura_id', '') is null then
    raise exception 'Elige la razón social con la que se factura';
  end if;
  if exists (select 1 from jsonb_array_elements(p_renglones) x
             where coalesce(x->>'precio_por', 'kg') = 'kg' and coalesce((x->>'kg')::numeric, 0) <= 0) then
    raise exception 'Captura los kg de cada renglón que se cobra por kg';
  end if;

  if p_id is null then
    insert into ventas (especie, fecha, cliente_id, destino, tipo_pago, empresa_factura_id, factura, forma_pago, anticipo,
                        flete_kg, merma_kg_caja, muertos, descuento, motivo_descuento, notas, folio, folio_externo, moneda, tipo_cambio, flete_caja,
                        destino_colonia, destino_ciudad, destino_estado, aumento_centavos_kg, kg_bascula, cuenta_id)
    values (p_venta->>'especie', (p_venta->>'fecha')::date, v_cliente, nullif(trim(p_venta->>'destino'), ''),
            coalesce(p_venta->>'tipo_pago', 'factura'), nullif(p_venta->>'empresa_factura_id', '')::bigint,
            nullif(trim(p_venta->>'factura'), ''), coalesce(p_venta->>'forma_pago', 'contado'),
            coalesce((p_venta->>'anticipo')::numeric, 0), coalesce((p_venta->>'flete_kg')::numeric, 0),
            coalesce((p_venta->>'merma_kg_caja')::numeric, 0), coalesce((p_venta->>'muertos')::int, 0),
            coalesce((p_venta->>'descuento')::numeric, 0), nullif(trim(p_venta->>'motivo_descuento'), ''),
            nullif(trim(p_venta->>'notas'), ''), nullif(trim(p_venta->>'folio'), ''), nullif(trim(p_venta->>'folio_externo'), ''),
            coalesce(nullif(p_venta->>'moneda', ''), 'MXN'), nullif(p_venta->>'tipo_cambio', '')::numeric,
            coalesce(nullif(p_venta->>'flete_caja', '')::numeric, 0),
            nullif(trim(p_venta->>'destino_colonia'), ''), nullif(trim(p_venta->>'destino_ciudad'), ''),
            nullif(trim(p_venta->>'destino_estado'), ''), nullif(p_venta->>'aumento_centavos_kg', '')::numeric,
            v_bascula, nullif(p_venta->>'cuenta_id', '')::bigint)
    returning id into v_id;
  else
    update ventas set fecha = (p_venta->>'fecha')::date, cliente_id = v_cliente,
        destino = nullif(trim(p_venta->>'destino'), ''), tipo_pago = coalesce(p_venta->>'tipo_pago', 'factura'),
        empresa_factura_id = nullif(p_venta->>'empresa_factura_id', '')::bigint, factura = nullif(trim(p_venta->>'factura'), ''),
        forma_pago = coalesce(p_venta->>'forma_pago', 'contado'), anticipo = coalesce((p_venta->>'anticipo')::numeric, 0),
        flete_kg = coalesce((p_venta->>'flete_kg')::numeric, 0), merma_kg_caja = coalesce((p_venta->>'merma_kg_caja')::numeric, 0),
        muertos = coalesce((p_venta->>'muertos')::int, 0), descuento = coalesce((p_venta->>'descuento')::numeric, 0),
        motivo_descuento = nullif(trim(p_venta->>'motivo_descuento'), ''), notas = nullif(trim(p_venta->>'notas'), ''),
        folio = nullif(trim(p_venta->>'folio'), ''), folio_externo = nullif(trim(p_venta->>'folio_externo'), ''),
        moneda = coalesce(nullif(p_venta->>'moneda', ''), 'MXN'), tipo_cambio = nullif(p_venta->>'tipo_cambio', '')::numeric,
        flete_caja = coalesce(nullif(p_venta->>'flete_caja', '')::numeric, 0),
        destino_colonia = nullif(trim(p_venta->>'destino_colonia'), ''), destino_ciudad = nullif(trim(p_venta->>'destino_ciudad'), ''),
        destino_estado = nullif(trim(p_venta->>'destino_estado'), ''), aumento_centavos_kg = nullif(p_venta->>'aumento_centavos_kg', '')::numeric,
        kg_bascula = v_bascula, cuenta_id = nullif(p_venta->>'cuenta_id', '')::bigint
      where id = p_id returning id into v_id;
    if v_id is null then raise exception 'No se encontró la venta % o no tienes permiso para cambiarla', p_id; end if;
    delete from venta_renglones where venta_id = v_id;
  end if;

  insert into venta_renglones (venta_id, granja_id, calidad, cantidad, kg, precio_kg, presentacion, producto_id, precio_por, merma_kg)
  select v_id, nullif(x->>'granja_id', '')::bigint, nullif(trim(x->>'calidad'), ''),
         coalesce((x->>'cantidad')::numeric, 0), nullif(x->>'kg', '')::numeric, (x->>'precio_kg')::numeric,
         nullif(trim(x->>'presentacion'), ''), nullif(x->>'producto_id', '')::bigint,
         coalesce(nullif(x->>'precio_por', ''), 'kg'), nullif(x->>'merma_kg', '')::numeric
  from jsonb_array_elements(p_renglones) x;

  -- Facturas: si se manda la lista, reemplaza las de la venta; ventas.factura guarda los números juntos.
  if p_venta ? 'facturas' then
    -- Se conservan las facturas que siguen (por número) para no perder sus pagos; las que se quitan no deben tener pagos.
    select f.numero into v_quitada from venta_facturas f
    where f.venta_id = v_id
      and upper(trim(f.numero)) not in (select upper(trim(x->>'numero')) from jsonb_array_elements(p_venta->'facturas') x
                                        where nullif(trim(x->>'numero'), '') is not null)
      and exists (select 1 from pago_aplicaciones a where a.factura_id = f.id)
    limit 1;
    if v_quitada is not null then
      raise exception 'La factura % ya tiene pagos aplicados; primero quita o cambia el pago en Cobranza', v_quitada;
    end if;
    delete from venta_facturas f where f.venta_id = v_id
      and upper(trim(f.numero)) not in (select upper(trim(x->>'numero')) from jsonb_array_elements(p_venta->'facturas') x
                                        where nullif(trim(x->>'numero'), '') is not null);
    update venta_facturas f set
        empresa_factura_id = coalesce(nullif(x->>'empresa_factura_id', '')::bigint, nullif(p_venta->>'empresa_factura_id', '')::bigint),
        monto = nullif(x->>'monto', '')::numeric, fecha = nullif(x->>'fecha', '')::date
    from jsonb_array_elements(p_venta->'facturas') x
    where f.venta_id = v_id and upper(trim(f.numero)) = upper(trim(x->>'numero'));
    insert into venta_facturas (venta_id, numero, empresa_factura_id, monto, fecha)
    select v_id, trim(x->>'numero'),
           coalesce(nullif(x->>'empresa_factura_id', '')::bigint, nullif(p_venta->>'empresa_factura_id', '')::bigint),
           nullif(x->>'monto', '')::numeric, nullif(x->>'fecha', '')::date
    from jsonb_array_elements(p_venta->'facturas') x
    where nullif(trim(x->>'numero'), '') is not null
      and not exists (select 1 from venta_facturas f where f.venta_id = v_id and upper(trim(f.numero)) = upper(trim(x->>'numero')));
    update ventas set factura = (select string_agg(numero, ', ' order by id) from venta_facturas where venta_id = v_id) where id = v_id;
  end if;
  return v_id;
end $$;



-- Registra (o corrige) un pago aplicado a facturas o a ventas. Reemplaza la de 0025.
create or replace function registrar_pago(p_pago jsonb, p_aplicaciones jsonb default '[]', p_id bigint default null) returns bigint
language plpgsql as $$
declare
  v_id bigint;
  v_cliente bigint := (p_pago->>'cliente_id')::bigint;
  v_moneda text := coalesce(nullif(p_pago->>'moneda', ''), 'MXN');
  v_monto numeric := (p_pago->>'monto')::numeric;
  x jsonb;
  v record;
  fa record;
  v_venta bigint;
  v_factura bigint;
begin
  if v_cliente is null then raise exception 'Elige el cliente'; end if;
  if coalesce(v_monto, 0) <= 0 then raise exception 'El monto del pago debe ser mayor a cero'; end if;
  if (select coalesce(sum((a->>'monto')::numeric), 0) from jsonb_array_elements(coalesce(p_aplicaciones, '[]')) a) > v_monto + 0.005 then
    raise exception 'Lo aplicado a las ventas es mayor que el pago';
  end if;

  if p_id is null then
    insert into pagos_cliente (cliente_id, fecha, monto, moneda, tipo_cambio, forma, banco, referencia, factura, notas, cuenta_id)
    values (v_cliente, (p_pago->>'fecha')::date, v_monto, v_moneda, nullif(p_pago->>'tipo_cambio', '')::numeric,
            coalesce(nullif(p_pago->>'forma', ''), 'transferencia'), nullif(trim(p_pago->>'banco'), ''),
            nullif(trim(p_pago->>'referencia'), ''), nullif(trim(p_pago->>'factura'), ''), nullif(trim(p_pago->>'notas'), ''),
            nullif(p_pago->>'cuenta_id', '')::bigint)
    returning id into v_id;
  else
    update pagos_cliente set cliente_id = v_cliente, fecha = (p_pago->>'fecha')::date, monto = v_monto, moneda = v_moneda,
        tipo_cambio = nullif(p_pago->>'tipo_cambio', '')::numeric, forma = coalesce(nullif(p_pago->>'forma', ''), 'transferencia'),
        banco = nullif(trim(p_pago->>'banco'), ''), referencia = nullif(trim(p_pago->>'referencia'), ''),
        factura = nullif(trim(p_pago->>'factura'), ''), notas = nullif(trim(p_pago->>'notas'), ''),
        cuenta_id = nullif(p_pago->>'cuenta_id', '')::bigint
      where id = p_id returning id into v_id;
    if v_id is null then raise exception 'No se encontró el pago % o no tienes permiso para cambiarlo', p_id; end if;
    delete from pago_aplicaciones where pago_id = v_id;
  end if;

  for x in select * from jsonb_array_elements(coalesce(p_aplicaciones, '[]')) loop
    -- Aplicación a una factura (factura_id) o a la venta completa (venta_id).
    v_factura := nullif(x->>'factura_id', '')::bigint;
    if v_factura is not null then
      select * into fa from v_facturas_venta where id = (x->>'factura_id')::bigint;
      if fa.id is null then raise exception 'No se encontró la factura %', x->>'factura_id'; end if;
      if fa.saldo is null then raise exception 'La factura % no tiene monto; captúralo en la venta para poder abonarle', fa.numero; end if;
      if (x->>'monto')::numeric > fa.saldo + 0.005 then
        raise exception 'A la factura % solo le quedan % de saldo', fa.numero, fa.saldo;
      end if;
      v_venta := fa.venta_id;
    else
      v_venta := (x->>'venta_id')::bigint;
    end if;
    select vv.id, vv.cliente_id, vv.moneda, vv.saldo, vv.folio, vv.fecha into v from v_ventas vv where vv.id = v_venta;
    if v.id is null then raise exception 'No se encontró la venta %', x->>'venta_id'; end if;
    if v.cliente_id <> v_cliente then raise exception 'La venta del % es de otro cliente', to_char(v.fecha, 'DD/MM/YYYY'); end if;
    if v.moneda <> v_moneda then raise exception 'La venta del % es en %, el pago en %', to_char(v.fecha, 'DD/MM/YYYY'), v.moneda, v_moneda; end if;
    if (x->>'monto')::numeric > v.saldo + 0.005 then
      raise exception 'A la venta del % solo le quedan % de saldo', to_char(v.fecha, 'DD/MM/YYYY'), v.saldo;
    end if;
    insert into pago_aplicaciones (pago_id, venta_id, factura_id, monto) values (v_id, v.id, v_factura, (x->>'monto')::numeric);
  end loop;
  return v_id;
end $$;

-- >>>>>>>>>> migrations/0028_almacen.sql
-- =====================================================================
-- 0028_almacen.sql — Almacén central y almacenes de granja
--
--   Almacenes: el central (sin granja) y, por granja, uno general y uno por área productiva.
--   Artículos: catálogo con código, unidad, categoría y mínimo (los nuevos quedan por revisar).
--   Movimientos (kárdex movimientos_alm, solo lo escriben las funciones de aquí): inventario inicial, entradas con
--   factura, salidas, pedidos surtidos y ajustes por conteo. Costo = promedio ponderado móvil por almacén y artículo,
--   recalculado en orden de fecha. Toda salida se carga a una granja y un área (sin área = gasto general de la granja,
--   que después se reparte entre sus áreas).
--   Pedidos de granja: solicitado → listo para recoger (Almacén surte: baja el inventario y se carga el costo; puede
--   surtir menos o un sustituto) → recibido (la granja confirma y anota diferencias). También se puede cancelar.
--   Conteos (corte semanal): existencia física contra sistema; la diferencia se ajusta con su motivo.
--   Permisos: 'almacen' (central y todos los almacenes) y 'almacen_granja' (pedidos y almacenes de SUS granjas;
--   perfil_granjas dice cuáles; sin renglones = todas). Todo se escribe con funciones que revisan permisos.
-- =====================================================================

insert into modulos (codigo, nombre, orden, grupo) values
  ('almacen',        'Almacén central (surtir, entradas, conteos)', 30, 'Almacén'),
  ('almacen_granja', 'Almacén de granja (pedidos y su almacén)',   31, 'Almacén')
on conflict (codigo) do update set nombre = excluded.nombre, orden = excluded.orden, grupo = excluded.grupo, activo = true;

-- ---------- Granjas de cada usuario ----------
create table if not exists perfil_granjas (
  perfil_id  uuid not null references perfiles (id) on delete cascade,
  granja_id  bigint not null references granjas (id),
  primary key (perfil_id, granja_id)
);
alter table perfil_granjas enable row level security;
create policy leer on perfil_granjas for select to authenticated using (perfil_id = auth.uid() or es_admin());

create or replace function granja_permitida(p_granja bigint) returns boolean
language sql stable security definer set search_path = public as $$
  select es_admin() or puede_ver('almacen')
      or not exists (select 1 from perfil_granjas where perfil_id = auth.uid())
      or exists (select 1 from perfil_granjas where perfil_id = auth.uid() and granja_id = p_granja);
$$;

create or replace function guardar_granjas_usuario(p_perfil uuid, p_granjas bigint[]) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not es_admin() then raise exception 'Solo el administrador asigna granjas a los usuarios'; end if;
  delete from perfil_granjas where perfil_id = p_perfil;
  insert into perfil_granjas (perfil_id, granja_id) select p_perfil, unnest(coalesce(p_granjas, '{}'));
end $$;

-- ---------- Catálogos ----------
create table almacenes (
  id         bigint generated always as identity primary key,
  nombre     text not null unique,
  granja_id  bigint references granjas (id),          -- null = almacén central
  area       area_productiva,                          -- null = general de la granja
  activo     boolean not null default true
);
insert into almacenes (nombre) values ('ALMACÉN CENTRAL');
insert into almacenes (nombre, granja_id)
select g.nombre || ' · General', g.id from granjas g where g.activa order by g.id;
insert into almacenes (nombre, granja_id, area)
select distinct g.nombre || ' · ' || initcap(ga.area::text), g.id, ga.area
from granja_areas ga join granjas g on g.id = ga.granja_id where g.activa;

create table articulos (
  id             bigint generated always as identity primary key,
  codigo         text unique,
  nombre         text not null,
  unidad         text not null default 'pieza',
  categoria      text not null default 'otro' check (categoria in ('medicamento', 'vacuna', 'material veterinario',
                   'limpieza y desinfección', 'ferretería', 'eléctrico', 'refacción', 'herramienta', 'equipo de protección',
                   'uniforme', 'papelería', 'empaque', 'combustible y lubricante', 'otro')),
  minimo         numeric(12,2),
  revisado       boolean not null default true,
  activo         boolean not null default true,
  creado_por     uuid references auth.users (id),
  creado_en      timestamptz default now()
);
create unique index articulos_nombre_unico on articulos (nombre_normalizado(nombre));

-- ---------- Documentos ----------
create table inventario_inicial_alm (
  almacen_id      bigint not null references almacenes (id),
  articulo_id     bigint not null references articulos (id),
  fecha           date not null default current_date,
  cantidad        numeric(14,3) not null check (cantidad >= 0),
  costo_unitario  numeric(14,4) check (costo_unitario >= 0),     -- null = costo desconocido (lo fija la 1.ª entrada)
  primary key (almacen_id, articulo_id)
);

create table entradas_alm (
  id             bigint generated always as identity primary key,
  fecha          date not null default current_date,
  almacen_id     bigint not null references almacenes (id),
  proveedor_id   bigint references proveedores (id),
  factura        text,
  archivo        text,            -- ruta del PDF o foto de la factura en Storage (bucket facturas)
  notas          text,
  capturado_por  uuid references auth.users (id),
  capturado_en   timestamptz,
  modificado_en  timestamptz
);
create trigger captura before insert or update on entradas_alm for each row execute function marcar_captura();
create table entrada_alm_renglones (
  id              bigint generated always as identity primary key,
  entrada_id      bigint not null references entradas_alm (id) on delete cascade,
  articulo_id     bigint not null references articulos (id),
  cantidad        numeric(14,3) not null check (cantidad > 0),
  costo_unitario  numeric(14,4) not null check (costo_unitario >= 0)
);

create table salidas_alm (
  id             bigint generated always as identity primary key,
  fecha          date not null default current_date,
  almacen_id     bigint not null references almacenes (id),
  granja_id      bigint not null references granjas (id),
  area           area_productiva,                        -- null = general de la granja
  recibe         text,
  notas          text,
  capturado_por  uuid references auth.users (id),
  capturado_en   timestamptz,
  modificado_en  timestamptz
);
create trigger captura before insert or update on salidas_alm for each row execute function marcar_captura();
create table salida_alm_renglones (
  id           bigint generated always as identity primary key,
  salida_id    bigint not null references salidas_alm (id) on delete cascade,
  articulo_id  bigint not null references articulos (id),
  cantidad     numeric(14,3) not null check (cantidad > 0)
);

create table pedidos_alm (
  id              bigint generated always as identity primary key,
  fecha           date not null default current_date,
  almacen_id      bigint not null references almacenes (id),     -- de dónde se surte (central)
  granja_id       bigint not null references granjas (id),
  area            area_productiva,
  estado          text not null default 'solicitado' check (estado in ('solicitado', 'listo', 'recibido', 'cancelado')),
  notas           text,
  fecha_surtido   date,
  surtido_por     uuid references auth.users (id),
  surtido_en      timestamptz,
  nota_surtido    text,
  recibido_por    uuid references auth.users (id),
  recibido_en     timestamptz,
  recibido_completo boolean,
  nota_recepcion  text,
  cancelado_por   uuid references auth.users (id),
  motivo_cancelacion text,
  capturado_por   uuid references auth.users (id),
  capturado_en    timestamptz,
  modificado_en   timestamptz
);
create trigger captura before insert or update on pedidos_alm for each row execute function marcar_captura();
create index on pedidos_alm (estado, fecha);
create table pedido_alm_renglones (
  id                   bigint generated always as identity primary key,
  pedido_id            bigint not null references pedidos_alm (id) on delete cascade,
  articulo_id          bigint not null references articulos (id),       -- lo que se pidió
  cantidad_solicitada  numeric(14,3) not null check (cantidad_solicitada > 0),
  articulo_surtido_id  bigint references articulos (id),                -- lo que se entregó (sustituto si es otro)
  cantidad_surtida     numeric(14,3) check (cantidad_surtida >= 0),
  nota                 text
);

create table conteos_alm (
  id                 bigint generated always as identity primary key,
  fecha              date not null default current_date,
  almacen_id         bigint not null references almacenes (id),
  articulo_id        bigint not null references articulos (id),
  cantidad_fisica    numeric(14,3) not null check (cantidad_fisica >= 0),
  cantidad_sistema   numeric(14,3) not null,
  costo_unitario     numeric(14,4),
  ajustado           boolean not null default true,
  motivo             text,
  capturado_por      uuid references auth.users (id),
  capturado_en       timestamptz,
  modificado_en      timestamptz
);
create trigger captura before insert or update on conteos_alm for each row execute function marcar_captura();

-- ---------- Kárdex ----------
create table movimientos_alm (
  id                  bigint generated always as identity primary key,
  fecha               date not null,
  almacen_id          bigint not null references almacenes (id),
  articulo_id         bigint not null references articulos (id),
  tipo                text not null check (tipo in ('inicial', 'entrada', 'ajuste', 'salida')),
  cantidad            numeric(14,3) not null,           -- + entra, − sale
  costo_unitario      numeric(14,4),                    -- entradas: precio; salidas/ajustes: promedio al momento
  existencia_despues  numeric(14,3),
  origen              text not null check (origen in ('inicial', 'entrada', 'salida', 'pedido', 'conteo')),
  origen_id           bigint not null,
  renglon_id          bigint,
  granja_id           bigint references granjas (id),   -- a quién se carga (salidas y pedidos)
  area                area_productiva
);
create index on movimientos_alm (almacen_id, articulo_id, fecha);
create index on movimientos_alm (origen, origen_id);
create index on movimientos_alm (granja_id, fecha) where tipo = 'salida';

create table saldos_alm (
  almacen_id      bigint not null references almacenes (id),
  articulo_id     bigint not null references articulos (id),
  existencia      numeric(14,3) not null default 0,
  costo_promedio  numeric(14,4),
  actualizado_en  timestamptz,
  primary key (almacen_id, articulo_id)
);

-- Recalcula en orden cronológico el costo promedio y la existencia de un artículo en un almacén.
create or replace function recalcular_alm(p_almacen bigint, p_articulo bigint) returns void
language plpgsql security definer set search_path = public as $$
declare
  r record;
  v_ex numeric := 0;
  v_cost numeric := null;
begin
  for r in
    select * from movimientos_alm where almacen_id = p_almacen and articulo_id = p_articulo
    order by fecha, case tipo when 'inicial' then 0 when 'entrada' then 1 when 'ajuste' then 2 else 3 end, id
  loop
    if r.tipo in ('inicial', 'entrada') and r.costo_unitario is not null then
      if v_cost is null or v_ex <= 0 then v_cost := r.costo_unitario;
      else v_cost := (v_ex * v_cost + r.cantidad * r.costo_unitario) / (v_ex + r.cantidad);
      end if;
    end if;
    v_ex := v_ex + r.cantidad;
    update movimientos_alm set existencia_despues = round(v_ex, 3),
           costo_unitario = case when r.tipo in ('ajuste', 'salida') then round(v_cost, 4) else costo_unitario end
     where id = r.id;
  end loop;
  insert into saldos_alm (almacen_id, articulo_id, existencia, costo_promedio, actualizado_en)
  values (p_almacen, p_articulo, round(v_ex, 3), round(v_cost, 4), now())
  on conflict (almacen_id, articulo_id) do update
    set existencia = excluded.existencia, costo_promedio = excluded.costo_promedio, actualizado_en = now();
end $$;

-- Rehace los movimientos de un documento y recalcula lo afectado (antes y después del cambio).
create or replace function sincronizar_alm(p_origen text, p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare
  afectados text[];   -- 'almacen:articulo'
  par text;
begin
  select coalesce(array_agg(distinct almacen_id || ':' || articulo_id), '{}') into afectados
  from movimientos_alm where origen = p_origen and origen_id = p_id;
  delete from movimientos_alm where origen = p_origen and origen_id = p_id;

  if p_origen = 'entrada' then
    insert into movimientos_alm (fecha, almacen_id, articulo_id, tipo, cantidad, costo_unitario, origen, origen_id, renglon_id)
    select e.fecha, e.almacen_id, r.articulo_id, 'entrada', r.cantidad, r.costo_unitario, 'entrada', e.id, r.id
    from entradas_alm e join entrada_alm_renglones r on r.entrada_id = e.id where e.id = p_id;
  elsif p_origen = 'salida' then
    insert into movimientos_alm (fecha, almacen_id, articulo_id, tipo, cantidad, origen, origen_id, renglon_id, granja_id, area)
    select s.fecha, s.almacen_id, r.articulo_id, 'salida', -r.cantidad, 'salida', s.id, r.id, s.granja_id, s.area
    from salidas_alm s join salida_alm_renglones r on r.salida_id = s.id where s.id = p_id;
  elsif p_origen = 'pedido' then
    insert into movimientos_alm (fecha, almacen_id, articulo_id, tipo, cantidad, origen, origen_id, renglon_id, granja_id, area)
    select coalesce(p.fecha_surtido, p.fecha), p.almacen_id, coalesce(r.articulo_surtido_id, r.articulo_id), 'salida',
           -r.cantidad_surtida, 'pedido', p.id, r.id, p.granja_id, p.area
    from pedidos_alm p join pedido_alm_renglones r on r.pedido_id = p.id
    where p.id = p_id and p.estado in ('listo', 'recibido') and coalesce(r.cantidad_surtida, 0) > 0;
  elsif p_origen = 'conteo' then
    insert into movimientos_alm (fecha, almacen_id, articulo_id, tipo, cantidad, origen, origen_id)
    select c.fecha, c.almacen_id, c.articulo_id, 'ajuste', c.cantidad_fisica - c.cantidad_sistema, 'conteo', c.id
    from conteos_alm c where c.id = p_id and c.ajustado and c.cantidad_fisica <> c.cantidad_sistema;
  elsif p_origen = 'inicial' then
    -- p_id = almacén: rehace todo su inventario inicial
    insert into movimientos_alm (fecha, almacen_id, articulo_id, tipo, cantidad, costo_unitario, origen, origen_id)
    select i.fecha, i.almacen_id, i.articulo_id, 'inicial', i.cantidad, i.costo_unitario, 'inicial', i.almacen_id
    from inventario_inicial_alm i where i.almacen_id = p_id;
  end if;

  select afectados || coalesce(array_agg(distinct almacen_id || ':' || articulo_id), '{}') into afectados
  from movimientos_alm where origen = p_origen and origen_id = p_id;
  foreach par in array coalesce((select array_agg(distinct x) from unnest(afectados) x), '{}') loop
    perform recalcular_alm(split_part(par, ':', 1)::bigint, split_part(par, ':', 2)::bigint);
  end loop;
end $$;

-- Al borrar un documento (solo administrador) se quitan sus movimientos.
create or replace function quitar_movimientos_alm() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform sincronizar_alm(tg_argv[0], old.id);
  return old;
end $$;
create trigger quitar_movimientos after delete on entradas_alm for each row execute function quitar_movimientos_alm('entrada');
create trigger quitar_movimientos after delete on salidas_alm for each row execute function quitar_movimientos_alm('salida');
create trigger quitar_movimientos after delete on pedidos_alm for each row execute function quitar_movimientos_alm('pedido');
create trigger quitar_movimientos after delete on conteos_alm for each row execute function quitar_movimientos_alm('conteo');

-- ---------- Permisos por almacén ----------
create or replace function almacen_ver(p_almacen bigint) returns boolean
language sql stable security definer set search_path = public as $$
  select puede_ver('almacen') or (puede_ver('almacen_granja') and exists (
    select 1 from almacenes a where a.id = p_almacen and (a.granja_id is null or granja_permitida(a.granja_id))));
$$;
create or replace function almacen_capturar(p_almacen bigint) returns boolean
language sql stable security definer set search_path = public as $$
  select puede_capturar('almacen') or (puede_capturar('almacen_granja') and exists (
    select 1 from almacenes a where a.id = p_almacen and a.granja_id is not null and granja_permitida(a.granja_id)));
$$;
create or replace function pedido_granja_ok(p_granja bigint, p_capturar boolean) returns boolean
language sql stable security definer set search_path = public as $$
  select case when p_capturar then puede_capturar('almacen') or (puede_capturar('almacen_granja') and granja_permitida(p_granja))
              else puede_ver('almacen') or (puede_ver('almacen_granja') and granja_permitida(p_granja)) end;
$$;

-- Lectura: catálogos para quien tenga algún permiso de almacén; documentos según almacén o granja. Escritura: solo
-- con las funciones de abajo (security definer, revisan permisos). Borrar: administrador.
do $$
declare t text;
begin
  foreach t in array array['almacenes', 'articulos', 'inventario_inicial_alm', 'entradas_alm', 'entrada_alm_renglones',
    'salidas_alm', 'salida_alm_renglones', 'pedidos_alm', 'pedido_alm_renglones', 'conteos_alm', 'movimientos_alm', 'saldos_alm'] loop
    execute format('alter table %I enable row level security', t);
    execute format('create policy borrar on %I for delete to authenticated using (es_admin())', t);
  end loop;
end $$;
create policy leer on almacenes for select to authenticated using (puede_ver('almacen') or puede_ver('almacen_granja'));
create policy leer on articulos for select to authenticated using (puede_ver('almacen') or puede_ver('almacen_granja'));
create policy leer on inventario_inicial_alm for select to authenticated using (almacen_ver(almacen_id));
create policy leer on entradas_alm for select to authenticated using (almacen_ver(almacen_id));
create policy leer on entrada_alm_renglones for select to authenticated using (exists (select 1 from entradas_alm e where e.id = entrada_id));
create policy leer on salidas_alm for select to authenticated using (almacen_ver(almacen_id) or pedido_granja_ok(granja_id, false));
create policy leer on salida_alm_renglones for select to authenticated using (exists (select 1 from salidas_alm s where s.id = salida_id));
create policy leer on pedidos_alm for select to authenticated using (pedido_granja_ok(granja_id, false));
create policy leer on pedido_alm_renglones for select to authenticated using (exists (select 1 from pedidos_alm p where p.id = pedido_id));
create policy leer on conteos_alm for select to authenticated using (almacen_ver(almacen_id));
create policy leer on movimientos_alm for select to authenticated using (almacen_ver(almacen_id));
create policy leer on saldos_alm for select to authenticated using (almacen_ver(almacen_id));
-- El administrador da de alta y modifica almacenes y artículos directamente (catálogo).
create policy capturar on almacenes for insert to authenticated with check (es_admin());
create policy editar on almacenes for update to authenticated using (es_admin());
create policy editar on articulos for update to authenticated using (es_admin() or puede_capturar('almacen'));
-- Proveedores nuevos desde las entradas de almacén.
create policy capturar_almacen on proveedores for insert to authenticated with check (puede_capturar('almacen') or puede_capturar('almacen_granja'));

-- ---------- Funciones de captura ----------
create or replace function crear_articulo(p_nombre text, p_unidad text default 'pieza', p_categoria text default 'otro',
                                          p_codigo text default null, p_minimo numeric default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint; v_nombre text := regexp_replace(upper(trim(p_nombre)), '\s+', ' ', 'g');
begin
  if not (puede_capturar('almacen') or puede_capturar('almacen_granja')) then raise exception 'No tienes permiso para agregar artículos'; end if;
  if coalesce(v_nombre, '') = '' then raise exception 'Escribe el nombre del artículo'; end if;
  select id into v_id from articulos where nombre_normalizado(nombre) = nombre_normalizado(v_nombre);
  if v_id is not null then raise exception 'Ya existe el artículo %', (select nombre from articulos where id = v_id); end if;
  insert into articulos (codigo, nombre, unidad, categoria, minimo, revisado, creado_por)
  values (nullif(trim(p_codigo), ''), v_nombre, coalesce(nullif(trim(p_unidad), ''), 'pieza'), coalesce(nullif(p_categoria, ''), 'otro'),
          p_minimo, es_admin(), auth.uid())
  returning id into v_id;
  return v_id;
end $$;

-- Inventario de arranque de un almacén: [{articulo_id, cantidad, costo_unitario}] (reemplaza los artículos enviados).
create or replace function guardar_inventario_inicial_alm(p_almacen bigint, p_fecha date, p_renglones jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not almacen_capturar(p_almacen) then raise exception 'No tienes permiso para capturar en este almacén'; end if;
  insert into inventario_inicial_alm (almacen_id, articulo_id, fecha, cantidad, costo_unitario)
  select p_almacen, (x->>'articulo_id')::bigint, p_fecha, (x->>'cantidad')::numeric, nullif(x->>'costo_unitario', '')::numeric
  from jsonb_array_elements(p_renglones) x
  on conflict (almacen_id, articulo_id) do update set fecha = excluded.fecha, cantidad = excluded.cantidad, costo_unitario = excluded.costo_unitario;
  perform sincronizar_alm('inicial', p_almacen);
end $$;

-- Entrada (compra o llegada directa): p_entrada {fecha, almacen_id, proveedor_id, factura, archivo, notas};
-- p_renglones [{articulo_id, cantidad, costo_unitario}]. Con p_id corrige una existente.
create or replace function guardar_entrada_alm(p_entrada jsonb, p_renglones jsonb, p_id bigint default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint; v_alm bigint := (p_entrada->>'almacen_id')::bigint;
begin
  if not almacen_capturar(v_alm) then raise exception 'No tienes permiso para capturar entradas en este almacén'; end if;
  if jsonb_array_length(coalesce(p_renglones, '[]')) = 0 then raise exception 'La entrada necesita al menos un artículo'; end if;
  if p_id is null then
    insert into entradas_alm (fecha, almacen_id, proveedor_id, factura, archivo, notas)
    values ((p_entrada->>'fecha')::date, v_alm, nullif(p_entrada->>'proveedor_id', '')::bigint, nullif(trim(p_entrada->>'factura'), ''),
            nullif(p_entrada->>'archivo', ''), nullif(trim(p_entrada->>'notas'), ''))
    returning id into v_id;
  else
    if not almacen_capturar((select almacen_id from entradas_alm where id = p_id)) then raise exception 'No tienes permiso para cambiar esta entrada'; end if;
    update entradas_alm set fecha = (p_entrada->>'fecha')::date, almacen_id = v_alm, proveedor_id = nullif(p_entrada->>'proveedor_id', '')::bigint,
           factura = nullif(trim(p_entrada->>'factura'), ''), archivo = coalesce(nullif(p_entrada->>'archivo', ''), archivo),
           notas = nullif(trim(p_entrada->>'notas'), '')
     where id = p_id returning id into v_id;
    delete from entrada_alm_renglones where entrada_id = v_id;
  end if;
  insert into entrada_alm_renglones (entrada_id, articulo_id, cantidad, costo_unitario)
  select v_id, (x->>'articulo_id')::bigint, (x->>'cantidad')::numeric, coalesce(nullif(x->>'costo_unitario', '')::numeric, 0)
  from jsonb_array_elements(p_renglones) x;
  perform sincronizar_alm('entrada', v_id);
  return v_id;
end $$;

-- Salida directa (sin pedido) o consumo del almacén de una granja: p_salida {fecha, almacen_id, granja_id, area, recibe, notas}.
create or replace function guardar_salida_alm(p_salida jsonb, p_renglones jsonb, p_id bigint default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint; v_alm bigint := (p_salida->>'almacen_id')::bigint; v_granja bigint;
begin
  if not almacen_capturar(v_alm) then raise exception 'No tienes permiso para dar salidas de este almacén'; end if;
  v_granja := coalesce(nullif(p_salida->>'granja_id', '')::bigint, (select granja_id from almacenes where id = v_alm));
  if v_granja is null then raise exception 'Elige la granja a la que se carga la salida'; end if;
  if jsonb_array_length(coalesce(p_renglones, '[]')) = 0 then raise exception 'La salida necesita al menos un artículo'; end if;
  if p_id is null then
    insert into salidas_alm (fecha, almacen_id, granja_id, area, recibe, notas)
    values ((p_salida->>'fecha')::date, v_alm, v_granja, nullif(p_salida->>'area', '')::area_productiva,
            nullif(trim(p_salida->>'recibe'), ''), nullif(trim(p_salida->>'notas'), ''))
    returning id into v_id;
  else
    if not almacen_capturar((select almacen_id from salidas_alm where id = p_id)) then raise exception 'No tienes permiso para cambiar esta salida'; end if;
    update salidas_alm set fecha = (p_salida->>'fecha')::date, almacen_id = v_alm, granja_id = v_granja,
           area = nullif(p_salida->>'area', '')::area_productiva, recibe = nullif(trim(p_salida->>'recibe'), ''),
           notas = nullif(trim(p_salida->>'notas'), '')
     where id = p_id returning id into v_id;
    delete from salida_alm_renglones where salida_id = v_id;
  end if;
  insert into salida_alm_renglones (salida_id, articulo_id, cantidad)
  select v_id, (x->>'articulo_id')::bigint, (x->>'cantidad')::numeric from jsonb_array_elements(p_renglones) x;
  perform sincronizar_alm('salida', v_id);
  return v_id;
end $$;

-- Pedido de granja (nuevo o, mientras siga 'solicitado', corrección): p_pedido {fecha, almacen_id, granja_id, area, notas};
-- p_renglones [{articulo_id, cantidad}].
create or replace function guardar_pedido_alm(p_pedido jsonb, p_renglones jsonb, p_id bigint default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint; v_granja bigint := (p_pedido->>'granja_id')::bigint;
begin
  if v_granja is null then raise exception 'Elige la granja que pide'; end if;
  if not pedido_granja_ok(v_granja, true) then raise exception 'No tienes permiso para pedir para esta granja'; end if;
  if jsonb_array_length(coalesce(p_renglones, '[]')) = 0 then raise exception 'El pedido necesita al menos un artículo'; end if;
  if p_id is null then
    insert into pedidos_alm (fecha, almacen_id, granja_id, area, notas)
    values (coalesce((p_pedido->>'fecha')::date, current_date),
            coalesce(nullif(p_pedido->>'almacen_id', '')::bigint, (select id from almacenes where granja_id is null order by id limit 1)),
            v_granja, nullif(p_pedido->>'area', '')::area_productiva, nullif(trim(p_pedido->>'notas'), ''))
    returning id into v_id;
  else
    if (select estado from pedidos_alm where id = p_id) <> 'solicitado' then raise exception 'El pedido ya se surtió; ya no se puede cambiar'; end if;
    if not pedido_granja_ok((select granja_id from pedidos_alm where id = p_id), true) then raise exception 'No tienes permiso para cambiar este pedido'; end if;
    update pedidos_alm set fecha = coalesce((p_pedido->>'fecha')::date, fecha), granja_id = v_granja,
           area = nullif(p_pedido->>'area', '')::area_productiva, notas = nullif(trim(p_pedido->>'notas'), '')
     where id = p_id returning id into v_id;
    delete from pedido_alm_renglones where pedido_id = v_id;
  end if;
  insert into pedido_alm_renglones (pedido_id, articulo_id, cantidad_solicitada)
  select v_id, (x->>'articulo_id')::bigint, (x->>'cantidad')::numeric from jsonb_array_elements(p_renglones) x;
  return v_id;
end $$;

-- Surtir (o corregir el surtido mientras no se reciba): [{renglon_id, articulo_surtido_id, cantidad_surtida, nota}].
-- Deja el pedido 'listo para recoger', baja el inventario y carga el costo a la granja y área.
create or replace function surtir_pedido_alm(p_id bigint, p_renglones jsonb, p_nota text default null, p_fecha date default null) returns void
language plpgsql security definer set search_path = public as $$
declare v_estado text;
begin
  if not puede_capturar('almacen') then raise exception 'Solo almacén puede surtir pedidos'; end if;
  select estado into v_estado from pedidos_alm where id = p_id;
  if v_estado is null then raise exception 'No se encontró el pedido %', p_id; end if;
  if v_estado not in ('solicitado', 'listo') then raise exception 'El pedido está %; ya no se puede surtir', v_estado; end if;
  update pedido_alm_renglones r set
      articulo_surtido_id = coalesce(nullif(x->>'articulo_surtido_id', '')::bigint, r.articulo_id),
      cantidad_surtida = coalesce(nullif(x->>'cantidad_surtida', '')::numeric, 0),
      nota = nullif(trim(x->>'nota'), '')
  from jsonb_array_elements(p_renglones) x
  where r.pedido_id = p_id and r.id = (x->>'renglon_id')::bigint;
  if not exists (select 1 from pedido_alm_renglones where pedido_id = p_id and coalesce(cantidad_surtida, 0) > 0) then
    raise exception 'No se surtió nada; si no hay existencia, cancela el pedido con su motivo';
  end if;
  update pedidos_alm set estado = 'listo', fecha_surtido = coalesce(p_fecha, current_date), surtido_por = auth.uid(),
         surtido_en = now(), nota_surtido = nullif(trim(p_nota), '')
   where id = p_id;
  perform sincronizar_alm('pedido', p_id);
end $$;

-- La granja confirma que lo surtido llegó (p_completo = false si faltó algo; la nota dice qué).
create or replace function recibir_pedido_alm(p_id bigint, p_completo boolean, p_nota text default null) returns void
language plpgsql security definer set search_path = public as $$
declare p record;
begin
  select * into p from pedidos_alm where id = p_id;
  if p.id is null then raise exception 'No se encontró el pedido %', p_id; end if;
  if not (es_admin() or (puede_capturar('almacen_granja') and granja_permitida(p.granja_id))) then
    raise exception 'Solo la granja que pidió confirma la recepción';
  end if;
  if p.estado <> 'listo' then raise exception 'El pedido está %; solo se recibe cuando está listo para recoger', p.estado; end if;
  if not p_completo and coalesce(trim(p_nota), '') = '' then raise exception 'Anota qué faltó o llegó diferente'; end if;
  update pedidos_alm set estado = 'recibido', recibido_por = auth.uid(), recibido_en = now(), recibido_completo = p_completo,
         nota_recepcion = nullif(trim(p_nota), '')
   where id = p_id;
end $$;

-- Cancelar: la granja mientras esté solicitado; almacén también si ya estaba listo (regresa el inventario).
create or replace function cancelar_pedido_alm(p_id bigint, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare p record;
begin
  select * into p from pedidos_alm where id = p_id;
  if p.id is null then raise exception 'No se encontró el pedido %', p_id; end if;
  if coalesce(trim(p_motivo), '') = '' then raise exception 'Escribe el motivo de la cancelación'; end if;
  if p.estado = 'recibido' then raise exception 'El pedido ya se recibió; no se puede cancelar'; end if;
  if not (puede_capturar('almacen') or (p.estado = 'solicitado' and pedido_granja_ok(p.granja_id, true))) then
    raise exception 'No tienes permiso para cancelar este pedido';
  end if;
  update pedidos_alm set estado = 'cancelado', cancelado_por = auth.uid(), motivo_cancelacion = trim(p_motivo) where id = p_id;
  perform sincronizar_alm('pedido', p_id);
end $$;

-- Conteo (corte): [{articulo_id, cantidad, motivo}]. Compara con el sistema a esa fecha y, si p_ajustar, corrige.
create or replace function registrar_conteo_alm(p_almacen bigint, p_fecha date, p_conteos jsonb, p_ajustar boolean default true)
returns table (articulo_id bigint, articulo text, sistema numeric, fisico numeric, diferencia numeric, valor numeric)
language plpgsql security definer set search_path = public as $$
declare x jsonb; v_sis numeric; v_costo numeric; v_id bigint;
begin
  if not almacen_capturar(p_almacen) then raise exception 'No tienes permiso para contar en este almacén'; end if;
  for x in select * from jsonb_array_elements(p_conteos) loop
    select coalesce(sum(m.cantidad), 0) into v_sis from movimientos_alm m
     where m.almacen_id = p_almacen and m.articulo_id = (x->>'articulo_id')::bigint and m.fecha <= p_fecha;
    select costo_promedio into v_costo from saldos_alm s where s.almacen_id = p_almacen and s.articulo_id = (x->>'articulo_id')::bigint;
    insert into conteos_alm (fecha, almacen_id, articulo_id, cantidad_fisica, cantidad_sistema, costo_unitario, ajustado, motivo)
    values (p_fecha, p_almacen, (x->>'articulo_id')::bigint, (x->>'cantidad')::numeric, v_sis, v_costo, p_ajustar, nullif(trim(x->>'motivo'), ''))
    returning id into v_id;
    if p_ajustar then perform sincronizar_alm('conteo', v_id); end if;
  end loop;
  return query
    select c.articulo_id, a.nombre, c.cantidad_sistema, c.cantidad_fisica, c.cantidad_fisica - c.cantidad_sistema,
           round((c.cantidad_fisica - c.cantidad_sistema) * coalesce(c.costo_unitario, 0), 2)
    from conteos_alm c join articulos a on a.id = c.articulo_id
    where c.almacen_id = p_almacen and c.fecha = p_fecha and c.capturado_en >= now() - interval '1 minute'
    order by a.nombre;
end $$;

-- ---------- Vistas ----------
create view v_existencias_alm with (security_invoker = true) as
select s.almacen_id, al.nombre as almacen, al.granja_id, al.area, s.articulo_id, a.codigo, a.nombre as articulo, a.unidad,
       a.categoria, a.minimo, s.existencia, s.costo_promedio, round(s.existencia * coalesce(s.costo_promedio, 0), 2) as valor,
       (a.minimo is not null and s.existencia < a.minimo) as bajo_minimo, s.costo_promedio is null as sin_costo,
       (select max(m.fecha) from movimientos_alm m where m.almacen_id = s.almacen_id and m.articulo_id = s.articulo_id) as ultimo_movimiento,
       (select max(c.fecha) from conteos_alm c where c.almacen_id = s.almacen_id and c.articulo_id = s.articulo_id) as ultimo_conteo
from saldos_alm s join almacenes al on al.id = s.almacen_id join articulos a on a.id = s.articulo_id;

create view v_kardex_alm with (security_invoker = true) as
select m.id, m.fecha, m.almacen_id, al.nombre as almacen, m.articulo_id, a.nombre as articulo, a.unidad, m.tipo, m.cantidad,
       m.costo_unitario, round(abs(m.cantidad) * coalesce(m.costo_unitario, 0), 2) as importe, m.existencia_despues,
       m.origen, m.origen_id, m.granja_id, g.nombre as granja, m.area
from movimientos_alm m join almacenes al on al.id = m.almacen_id join articulos a on a.id = m.articulo_id
left join granjas g on g.id = m.granja_id;

-- Lo que se cargó a cada granja y área (base del costo): salidas y pedidos surtidos.
create view v_cargos_alm with (security_invoker = true) as
select m.fecha, m.granja_id, g.nombre as granja, m.area, m.almacen_id, al.nombre as almacen, a.categoria, m.articulo_id,
       a.nombre as articulo, a.unidad, -m.cantidad as cantidad, m.costo_unitario,
       round(-m.cantidad * coalesce(m.costo_unitario, 0), 2) as importe, m.costo_unitario is null as sin_costo, m.origen, m.origen_id
from movimientos_alm m join granjas g on g.id = m.granja_id join almacenes al on al.id = m.almacen_id
join articulos a on a.id = m.articulo_id
where m.tipo = 'salida';

create view v_pedidos_alm with (security_invoker = true) as
select p.id, p.fecha, p.almacen_id, al.nombre as almacen, p.granja_id, g.nombre as granja, p.area, p.estado, p.notas,
       p.fecha_surtido, ps.nombre as surtido_por, p.surtido_en, p.nota_surtido,
       pr.nombre as recibido_por, p.recibido_en, p.recibido_completo, p.nota_recepcion, p.motivo_cancelacion,
       pc.nombre as pedido_por, p.capturado_en,
       (select count(*) from pedido_alm_renglones r where r.pedido_id = p.id) as renglones,
       (select count(*) from pedido_alm_renglones r where r.pedido_id = p.id and p.estado in ('listo', 'recibido')
          and (coalesce(r.cantidad_surtida, 0) < r.cantidad_solicitada or r.articulo_surtido_id <> r.articulo_id)) as con_cambios,
       (select round(sum(-m.cantidad * coalesce(m.costo_unitario, 0)), 2) from movimientos_alm m where m.origen = 'pedido' and m.origen_id = p.id) as importe
from pedidos_alm p join almacenes al on al.id = p.almacen_id join granjas g on g.id = p.granja_id
left join perfiles ps on ps.id = p.surtido_por left join perfiles pr on pr.id = p.recibido_por left join perfiles pc on pc.id = p.capturado_por;

create view v_pedido_alm_renglones with (security_invoker = true) as
select r.id, r.pedido_id, r.articulo_id, a.nombre as articulo, a.unidad, r.cantidad_solicitada,
       r.articulo_surtido_id, s.nombre as articulo_surtido, r.cantidad_surtida, r.nota,
       (select x.existencia from saldos_alm x join pedidos_alm p on p.id = r.pedido_id where x.almacen_id = p.almacen_id and x.articulo_id = r.articulo_id) as existencia
from pedido_alm_renglones r join articulos a on a.id = r.articulo_id left join articulos s on s.id = r.articulo_surtido_id;

create view v_entradas_alm with (security_invoker = true) as
select e.id, e.fecha, e.almacen_id, al.nombre as almacen, e.proveedor_id, pv.nombre as proveedor, e.factura, e.archivo, e.notas,
       pf.nombre as capturado_por, e.capturado_en,
       (select count(*) from entrada_alm_renglones r where r.entrada_id = e.id) as renglones,
       (select round(sum(r.cantidad * r.costo_unitario), 2) from entrada_alm_renglones r where r.entrada_id = e.id) as importe
from entradas_alm e join almacenes al on al.id = e.almacen_id left join proveedores pv on pv.id = e.proveedor_id
left join perfiles pf on pf.id = e.capturado_por;

create view v_salidas_alm with (security_invoker = true) as
select s.id, s.fecha, s.almacen_id, al.nombre as almacen, s.granja_id, g.nombre as granja, s.area, s.recibe, s.notas,
       pf.nombre as capturado_por, s.capturado_en,
       (select count(*) from salida_alm_renglones r where r.salida_id = s.id) as renglones,
       (select round(sum(-m.cantidad * coalesce(m.costo_unitario, 0)), 2) from movimientos_alm m where m.origen = 'salida' and m.origen_id = s.id) as importe
from salidas_alm s join almacenes al on al.id = s.almacen_id join granjas g on g.id = s.granja_id
left join perfiles pf on pf.id = s.capturado_por;

-- Diferencias de los conteos (para vigilar faltantes): repetidas en un artículo = alerta.
create view v_conteos_alm with (security_invoker = true) as
select c.id, c.fecha, c.almacen_id, al.nombre as almacen, c.articulo_id, a.nombre as articulo, a.unidad,
       c.cantidad_sistema, c.cantidad_fisica, c.cantidad_fisica - c.cantidad_sistema as diferencia,
       round((c.cantidad_fisica - c.cantidad_sistema) * coalesce(c.costo_unitario, 0), 2) as valor_diferencia,
       c.ajustado, c.motivo, pf.nombre as capturado_por,
       (select count(*) from conteos_alm c2 where c2.almacen_id = c.almacen_id and c2.articulo_id = c.articulo_id
          and c2.fecha > c.fecha - 90 and c2.fecha <= c.fecha and c2.cantidad_fisica < c2.cantidad_sistema) as faltantes_90_dias
from conteos_alm c join almacenes al on al.id = c.almacen_id join articulos a on a.id = c.articulo_id
left join perfiles pf on pf.id = c.capturado_por;

-- Sugerencia del corte semanal: por almacén, lo de más valor y movimiento que no se ha contado en 4 semanas.
create view v_corte_sugerido_alm with (security_invoker = true) as
select * from (
  select e.*, (select count(*) from movimientos_alm m where m.almacen_id = e.almacen_id and m.articulo_id = e.articulo_id
                and m.tipo = 'salida' and m.fecha > current_date - 30) as salidas_30_dias,
         row_number() over (partition by e.almacen_id order by
           (e.ultimo_conteo is null) desc,
           e.valor * (1 + (select count(*) from movimientos_alm m where m.almacen_id = e.almacen_id and m.articulo_id = e.articulo_id
                and m.tipo = 'salida' and m.fecha > current_date - 30)) desc) as prioridad
  from v_existencias_alm e
  where (e.ultimo_conteo is null or e.ultimo_conteo < current_date - 28) and (e.existencia <> 0 or e.ultimo_movimiento > current_date - 60)
) x where prioridad <= 15;

do $$ begin
  revoke execute on function crear_articulo(text, text, text, text, numeric) from anon;
  revoke execute on function guardar_inventario_inicial_alm(bigint, date, jsonb) from anon;
  revoke execute on function guardar_entrada_alm(jsonb, jsonb, bigint) from anon;
  revoke execute on function guardar_salida_alm(jsonb, jsonb, bigint) from anon;
  revoke execute on function guardar_pedido_alm(jsonb, jsonb, bigint) from anon;
  revoke execute on function surtir_pedido_alm(bigint, jsonb, text, date) from anon;
  revoke execute on function recibir_pedido_alm(bigint, boolean, text) from anon;
  revoke execute on function cancelar_pedido_alm(bigint, text) from anon;
  revoke execute on function registrar_conteo_alm(bigint, date, jsonb, boolean) from anon;
  revoke execute on function guardar_granjas_usuario(uuid, bigint[]) from anon;
  revoke execute on function recalcular_alm(bigint, bigint) from anon, authenticated;
  revoke execute on function sincronizar_alm(text, bigint) from anon, authenticated;
end $$;

-- Facturas de compra (PDF o foto) en Storage, bucket privado 'facturas'. Solo si existe Storage (en Supabase sí).
do $$ begin
  if exists (select 1 from information_schema.schemata where schema_name = 'storage') then
    insert into storage.buckets (id, name, public) values ('facturas', 'facturas', false) on conflict (id) do nothing;
    execute $p$create policy facturas_leer on storage.objects for select to authenticated
      using (bucket_id = 'facturas' and (puede_ver('almacen') or puede_ver('almacen_granja')))$p$;
    execute $p$create policy facturas_subir on storage.objects for insert to authenticated
      with check (bucket_id = 'facturas' and (puede_capturar('almacen') or puede_capturar('almacen_granja')))$p$;
  end if;
end $$;

alter publication supabase_realtime add table pedidos_alm;

-- >>>>>>>>>> datos/0003_articulos_almacen.sql
-- GENERADO por scripts/generar_articulos.py desde docs/almacen/Listado_de_Articulos_almacen.xlsx — no editar a mano.
-- Catálogo de artículos de almacén (241) e inventario de arranque del ALMACÉN CENTRAL. Repetible.
-- Precio vacío = costo desconocido: el promedio toma el precio de la primera entrada. Existencias negativas no entran.

with datos (codigo, nombre, categoria, unidad, existencia, precio) as (values
  ('AL0389', 'SUIGEN PCV 100ML', 'vacuna', 'frasco', 100.0, 1600.0),
  ('AL0384', 'POLVO SECANTE 25KG', 'limpieza y desinfección', 'garrafa', 28.0, 1650.0),
  ('AL0382', 'BALSAMO BLANCO', 'medicamento', 'frasco', 6.0, null),
  ('AL0381', 'HARDFOOT', 'medicamento', 'frasco', 1.0, null),
  ('AL0380', 'BAYTRIL', 'medicamento', 'frasco', 8.0, null),
  ('AL0379', 'SUIGEN DONOVAN', 'vacuna', 'frasco', 100.0, null),
  ('AL0378', 'VETAAZUL 1LT', 'medicamento', 'garrafa', 65.0, 178.0),
  ('AL0377', 'TIAMULINA 5LTS', 'medicamento', 'garrafa', 40.0, 1618.0),
  ('AL0376', 'ZYTRA 1LT', 'medicamento', 'garrafa', 1000.0, 295.0),
  ('AL0375', 'HIERRO HEMOTRAT 100ML', 'medicamento', 'frasco', 2000.0, 77.0),
  ('AL0374', 'AMIN FORTE 500ML', 'medicamento', 'frasco', 100.0, 136.0),
  (null, 'DIAMAL', 'medicamento', 'frasco', 10.0, null),
  (null, 'GERMIZOO 2OLT', 'limpieza y desinfección', 'pieza', 6.0, 1653.0),
  ('AL0373', 'ECOTHERM 20 KG', 'medicamento', 'bulto', 50.0, 2211.0),
  ('AL0371', 'LINCO K', 'medicamento', 'frasco', 120.0, 922.0),
  (null, 'DIAMAL ROD CEREAL', 'medicamento', 'frasco', 10.0, 2995.0),
  ('AL0372', 'JABON ROMA', 'limpieza y desinfección', 'pieza', 50.0, null),
  ('AL0225', 'BOQUILLA PARA LATA DE GAS', 'refacción', 'pieza', 7.0, null),
  ('AL0223', 'RODILLO DE PINTURA', 'herramienta', 'pieza', 2.0, null),
  ('AL0222', 'CLAVOS', 'ferretería', 'pieza', 171.0, null),
  ('AL0221', 'GRAPAS 14MM 1000 PIEZAS', 'ferretería', 'pieza', 3.0, null),
  ('AL0220', 'PALAS TRUPER T2000', 'herramienta', 'pieza', 12.0, null),
  ('AL0218', 'PISTOLA MECÁNICA PARA RIEGO', 'herramienta', 'pieza', 11.0, null),
  ('AL0219', 'TUBOS CON ROSCA 1M', 'ferretería', 'pieza', 16.0, null),
  ('AL0217', 'CEPILLO DE PLÁSTICO TIPO ESCOBETA', 'limpieza y desinfección', 'pieza', 23.0, null),
  ('AL0216', 'T DE 2"', 'ferretería', 'pieza', 20.0, null),
  ('AL0215', 'TOALLAS', 'limpieza y desinfección', 'pieza', 70.0, null),
  ('AL0214', 'VALVULA DE LLENADO ROTOPLAS', 'refacción', 'pieza', 3.0, null),
  ('AL0213', 'CEPILLO PARA ROPA DE PLÁSTICO TIPO PLANCHA', 'limpieza y desinfección', 'pieza', 39.0, null),
  ('AL0212', 'RODAMIENTO EUR 15123', 'refacción', 'pieza', 11.0, null),
  ('AL0211', 'RODAMIENTO DPI 523', 'refacción', 'pieza', 10.0, null),
  ('AL0210', 'RODAMIENTO NTN 6206', 'refacción', 'pieza', 1.0, null),
  ('AL0208', 'RODAMIENTO KOYO 15125', 'refacción', 'pieza', 16.0, null),
  ('AL0209', 'RODAMIENTO KOYO 2210', 'refacción', 'pieza', 8.0, null),
  ('AL0207', 'RODAMIENTO KOYO 15243', 'refacción', 'pieza', 11.0, null),
  ('AL0206', 'RODAMIENTO KOYO 2102', 'refacción', 'pieza', 30.0, null),
  ('AL0205', 'RODAMIENTO KOYO 2105', 'refacción', 'pieza', 3.0, null),
  ('AL0204', 'CINTA MASKING TROPER', 'ferretería', 'pieza', 14.0, null),
  ('AL0203', 'CINTA CAUCHO 3M', 'ferretería', 'pieza', 48.0, null),
  ('AL0202', 'CINTA TRANSPARENTE', 'ferretería', 'pieza', 8.0, null),
  ('AL0201', 'CINTA AMERICANA GRIS', 'ferretería', 'pieza', 3.0, null),
  ('AL0200', 'TEFLON CINTA TROPER', 'ferretería', 'pieza', 72.0, null),
  ('AL0199', 'DISCO CORTE GRANDE 7"', 'herramienta', 'pieza', 7.0, null),
  ('AL0198', 'DISCO DIAMANTE CORTE', 'herramienta', 'pieza', 2.0, null),
  ('AL0197', 'DISCO CORTE 1/5X1.2', 'herramienta', 'pieza', 256.0, null),
  ('AL0196', 'CHAPA PHILLIPS', 'ferretería', 'pieza', 1.0, null),
  ('AL0195', 'HOJAS PARA SEGUETA', 'herramienta', 'pieza', 19.0, null),
  ('AL0194', 'CONEXIÓN DE MANGUERA PARA GRIFO', 'ferretería', 'pieza', 10.0, null),
  ('AL0193', 'CHUMASERA DODGE 1"', 'refacción', 'pieza', 3.0, null),
  ('AL0192', 'CHUMASERA 1 1/2" BROWNING', 'refacción', 'pieza', 2.0, null),
  ('AL0191', 'CHUMASERA 1" BROWNING', 'refacción', 'pieza', 5.0, null),
  ('AL0190', 'CHUMASERA 2" BROWNING', 'refacción', 'pieza', 3.0, null),
  ('AL0189', 'LLAVE GRIFO', 'ferretería', 'pieza', 2.0, null),
  ('AL0188', 'CANDADO 40MM', 'ferretería', 'pieza', 12.0, null),
  ('AL0187', 'CANDADO LAMINADO', 'ferretería', 'pieza', 4.0, null),
  ('AL0186', 'CANDADO HIERRO', 'ferretería', 'pieza', 2.0, null),
  ('AL0185', 'CANDADO AMARILLO', 'ferretería', 'pieza', 1.0, null),
  ('AL0184', 'CANDADO CORTINA', 'ferretería', 'pieza', 12.0, null),
  ('AL0183', 'TRIANGULO', 'herramienta', 'pieza', 1.0, null),
  ('AL0182', 'COPLE MANGUERA 3"', 'ferretería', 'pieza', 2.0, null),
  ('AL0181', 'CEPILLO GRANDE', 'limpieza y desinfección', 'pieza', 41.0, null),
  ('AL0180', 'CEMENTO PVC 473ML', 'ferretería', 'pieza', 1.0, null),
  ('AL0178', 'RODILLERAS', 'equipo de protección', 'pieza', 5.0, null),
  ('AL0179', 'ESTOPA 1KG', 'limpieza y desinfección', 'garrafa', 3.0, null),
  ('AL0177', 'OREJERA ANTIRUIDO', 'equipo de protección', 'pieza', 4.0, null),
  ('AL0176', 'GANCHO ROPA', 'ferretería', 'pieza', 372.0, null),
  ('AL0175', 'ASPIRINA BOLSA 100GM', 'medicamento', 'frasco', 370.0, null),
  ('AL0174', 'GRASA MULTIUSOS', 'combustible y lubricante', 'pieza', 7.0, null),
  ('AL0173', 'ACEITE LUBRICANTE MOTOR DE DIESEL SUPER 40', 'combustible y lubricante', 'pieza', 9.0, null),
  ('AL0172', 'ACEITE HIDRÁULICOMH 300 NARANJA', 'combustible y lubricante', 'pieza', 15.0, null),
  ('AL0171', 'TRAPEADORES', 'limpieza y desinfección', 'pieza', 11.0, null),
  ('AL0170', 'ESCOBAS CUADRADAS NARANJAS', 'limpieza y desinfección', 'pieza', 6.0, null),
  ('AL0169', 'ESCOBAS LARGAS', 'limpieza y desinfección', 'pieza', 21.0, null),
  ('AL0168', 'BOTA TALLA 26 SEMIINDUSTRIAL', 'equipo de protección', 'pieza', 24.0, null),
  ('AL0167', 'BOTA TALLA 22 SEMIINDUSTRIAL', 'equipo de protección', 'pieza', 8.0, null),
  ('AL0166', 'BOTA TALLA 23 SEMIINDUSTRIAL', 'equipo de protección', 'pieza', 16.0, null),
  ('AL0165', 'BOTA TALLA 25 SEMIINDUSTRIAL', 'equipo de protección', 'pieza', 19.0, null),
  ('AL0164', 'BOTA TALLA 24 SEMIINDUSTRIAL', 'equipo de protección', 'pieza', 20.0, null),
  ('AL0163', 'BOTA TALLA 28 SEMIINDUSTRIAL', 'equipo de protección', 'pieza', 34.0, null),
  ('AL0162', 'BOTA TALLA 27 SEMIINDUSTRIAL', 'equipo de protección', 'pieza', 25.0, null),
  ('AL0161', 'DERMO CLEEN 4L', 'limpieza y desinfección', 'garrafa', 21.0, null),
  ('AL0160', 'TINTURA MADERA', 'ferretería', 'pieza', 9.0, null),
  ('AL0158', 'LEIKOPLAST CINTA ADHESIVA TELA', 'material veterinario', 'pieza', 66.0, null),
  ('AL0159', 'GEL LUBRICANTE MUSYDER', 'material veterinario', 'pieza', 26.0, null),
  ('AL0157', 'LUTALYSE ZOETIS', 'medicamento', 'frasco', 97.0, null),
  ('AL0156', 'DRAXXIN ZOOETIS', 'medicamento', 'frasco', 70.0, null),
  ('AL0155', 'PORCILIS BACTERINA ILEITIS', 'vacuna', 'frasco', 175.0, null),
  ('AL0154', 'VETERIN ANESTRO', 'medicamento', 'frasco', 11.0, null),
  ('AL0153', 'SUISENG HIPRA', 'vacuna', 'frasco', 64.0, null),
  ('AL0152', 'GRIPORK HIPRA', 'vacuna', 'frasco', 180.0, null),
  ('AL0151', 'BACTERINA TRIPLE BOVINA 3 BIOZOO', 'vacuna', 'frasco', 6.0, null),
  ('AL0150', 'BOVIMUNE SINGLESHOT', 'vacuna', 'frasco', 5.0, null),
  ('AL0149', 'INNOVAC OJO AZUL', 'vacuna', 'frasco', 6.0, null),
  ('AL0148', 'BRUCELOSIS TORNEL 100ML', 'vacuna', 'frasco', 1.0, null),
  ('AL0147', 'PORCILIS COLICLOS', 'vacuna', 'frasco', 80.0, null),
  ('AL0146', 'SUISCOX SANFER', 'vacuna', 'frasco', 135.0, null),
  ('AL0145', 'PORCILIS PCV M HYLO', 'vacuna', 'frasco', 110.0, null),
  ('AL0144', 'VACUNA CIRCUVIRUS PORCINO MSD', 'vacuna', 'frasco', 373.0, null),
  ('AL0143', 'ENTERISOL', 'vacuna', 'frasco', 259.0, null),
  ('AL0141', 'CIRCOVAC', 'vacuna', 'frasco', 20.0, null),
  ('AL0142', 'INNOVAC IP INFLUENZA PORCINA', 'vacuna', 'frasco', 209.0, null),
  ('AL0139', 'VACUNA CONTRA DIARRE EPIDEMICA ZOETIS', 'vacuna', 'frasco', 44.0, null),
  ('AL0140', 'COLLIPEN LA', 'vacuna', 'frasco', 109.0, null),
  ('AL0138', 'PORCILIS AR T DF', 'vacuna', 'frasco', 79.0, null),
  ('AL0137', 'PORCILIS ERY PARVO LEPTO', 'vacuna', 'frasco', 258.0, null),
  ('AL0136', 'PROGESTÁGENO ACTIVO VIRBAGEST', 'medicamento', 'frasco', 6.0, null),
  ('AL0135', 'TIAMBROXOL', 'medicamento', 'frasco', -19.0, null),
  ('AL0134', 'GENTATIL 250ML', 'medicamento', 'frasco', 42.0, null),
  ('AL0133', 'VIRACOL VIRBAC 500ML', 'medicamento', 'frasco', 29.0, null),
  ('AL0132', 'DIBAC GEN INYECTABLE 250 ML', 'medicamento', 'frasco', 101.0, null),
  ('AL0131', 'POTENCIL INYECTABLE 250ML', 'medicamento', 'frasco', 80.0, null),
  ('AL0130', 'LINCO FLOR 250ML', 'medicamento', 'frasco', 32.0, null),
  ('AL0129', 'RAIDEX MARCADOR ANIMALES VERDE', 'material veterinario', 'pieza', 151.0, null),
  ('AL0128', 'RAIDEX MARCADOR ANIMALES ROJO', 'material veterinario', 'pieza', 139.0, null),
  ('AL0127', 'RAIDEX MARCADOR ANIMALES AZUL', 'material veterinario', 'pieza', 121.0, null),
  ('AL0126', 'GUANTE OBSTÉTRICO VETCO', 'material veterinario', 'pieza', 900.0, null),
  ('AL0125', 'GUANTES DE LATEX NO ESTERILES MEDIANO', 'material veterinario', 'pieza', 300.0, null),
  ('AL0124', 'JERINGA DESECHABLE 10ML 20G X 1 1/4"', 'material veterinario', 'pieza', 219.0, null),
  ('AL0123', 'JERINGA 5ML 20GX 1 1/4"', 'material veterinario', 'pieza', 113.0, null),
  ('AL0122', 'JERINGA 1ML DESECHABLE 25X5/8', 'material veterinario', 'pieza', 200.0, null),
  ('AL0121', 'AGUJA DESECHABLE 20GX1/2', 'material veterinario', 'pieza', 1100.0, null),
  ('AL0120', 'JERINGA DESECHABLE 3ML 20GX1 1/4"', 'material veterinario', 'pieza', 100.0, null),
  ('AL0119', 'AGUJA DESECHABLE 18X1/2 SUPERVET', 'material veterinario', 'pieza', 200.0, null),
  ('AL0118', 'AGUJA DESECHABLE 18X1 1/2', 'material veterinario', 'pieza', 400.0, null),
  ('AL0117', 'POLVO OPTICO SULFAMIX 29 G', 'medicamento', 'frasco', 2.0, null),
  ('AL0116', 'JERINGA REUSABLE PLATICO', 'material veterinario', 'pieza', 8.0, null),
  ('AL0115', 'VIBRIL T-200 250ML', 'medicamento', 'frasco', 12.0, null),
  ('AL0114', 'HOJAS BISTURI', 'material veterinario', 'pieza', 96.0, null),
  ('AL0113', 'HISTAFIN 100ML', 'medicamento', 'frasco', 5.0, null),
  ('AL0112', 'SEBACICLINA 500ML', 'medicamento', 'frasco', 50.0, null),
  ('AL0111', 'FORTIUS LA 250 ML', 'medicamento', 'frasco', 17.0, null),
  ('AL0110', 'DYSXURAL PORCINO 100 ML', 'medicamento', 'frasco', 20.0, null),
  ('AL0109', 'VITAMINA K 100ML', 'medicamento', 'frasco', 10.0, null),
  ('AL0108', 'CALCIPROTEIN FUERTE 250 ML', 'medicamento', 'frasco', 9.0, null),
  ('AL0107', 'BAYTRIL MAX 250ML', 'medicamento', 'frasco', 8.0, null),
  ('AL0106', 'ATRAMAT SUTURAS QUIRURJICAS', 'material veterinario', 'pieza', 60.0, null),
  ('AL0105', 'BALSAMO BLANCO 240G', 'medicamento', 'frasco', 8.0, null),
  ('AL0104', 'AGUJA DESECHABLE 18X1', 'material veterinario', 'pieza', 200.0, null),
  ('AL0103', 'AGUJA DERMASTEEL 16.5', 'material veterinario', 'pieza', 67.0, null),
  ('AL0102', 'AGUJAS DERMASTEEL 18X1/2', 'material veterinario', 'pieza', 72.0, null),
  ('AL0101', 'GUANTE NITRILO GRANDE AZUL', 'material veterinario', 'pieza', 200.0, null),
  ('AL0100', 'AGUJA GREINER BIO ONE AMARILLO', 'material veterinario', 'pieza', 329.0, null),
  ('AL0099', 'BAMITOL 200G', 'medicamento', 'frasco', 1.0, null),
  ('AL0097', 'TYLOSIN 200 250ML', 'medicamento', 'frasco', 82.0, null),
  ('AL0098', 'AMOXIGEN 15% LA', 'medicamento', 'frasco', 56.0, null),
  ('AL0096', 'ECOFLOR PLUS 250ML', 'medicamento', 'frasco', 48.0, null),
  ('AL0095', 'MEGLU ZOO', 'medicamento', 'frasco', 60.0, null),
  ('AL0094', 'GENTA ZOO 10%250ML', 'medicamento', 'frasco', 202.0, null),
  ('AL0093', 'AMOXIGEN POLVO', 'medicamento', 'frasco', 139.0, null),
  ('AL0092', 'ENROBLOX 10% 250ML', 'medicamento', 'frasco', 333.0, null),
  ('AL0091', 'DIPIRON 500 250ML', 'medicamento', 'frasco', 340.0, null),
  ('AL0090', 'ECO ENROFLOX 10% 250ML', 'medicamento', 'frasco', 178.0, null),
  ('AL0089', 'ECOX 2.5% ORAL', 'medicamento', 'frasco', 102.0, null),
  ('AL0088', 'IVER ZOO 1%', 'medicamento', 'frasco', 188.0, null),
  ('AL0087', 'OXITO ZOO 20 UI', 'medicamento', 'frasco', 39.0, null),
  ('AL0086', 'DEXA ZOO 0.2%', 'medicamento', 'frasco', 49.0, null),
  ('AL0085', 'CEFTIO ZOO PLUS 100ML', 'medicamento', 'frasco', 236.0, null),
  ('AL0084', 'LINCO ESPECTINO 15% 100ML', 'medicamento', 'frasco', 572.0, null),
  ('AL0083', 'ECOVIT 100ML', 'medicamento', 'frasco', 703.0, null),
  ('AL0082', 'DECAVIT C CONCENTRADO 100G', 'medicamento', 'frasco', 580.0, null),
  ('AL0080', 'ASUNTOL LIQUIDO 20%', 'medicamento', 'frasco', 3.0, null),
  ('AL0081', 'TIAMULINA INYECTABLE 100ML', 'medicamento', 'frasco', 5.0, null),
  ('AL0078', 'ECOX 5% 250ML', 'medicamento', 'frasco', 215.0, null),
  ('AL0079', 'MUCOLIT 100G', 'medicamento', 'frasco', 496.0, null),
  ('AL0076', 'VETAZUL 1L', 'medicamento', 'garrafa', 25.0, null),
  ('AL0077', 'COMBIKEL 250 ML', 'medicamento', 'frasco', 36.0, null),
  ('AL0075', 'TUBOS DE RECOLECCIÓN', 'material veterinario', 'pieza', 200.0, null),
  ('AL0074', 'CALOSTRO BOVINO 225 GR', 'medicamento', 'frasco', 2.0, null),
  ('AL0073', 'ECO SELENIUM E INY 100ML', 'medicamento', 'frasco', 4.0, null),
  ('AL0072', 'DYSCURAL 100ML', 'medicamento', 'frasco', 2.0, null),
  ('AL0071', 'HEPATONIC 100ML', 'medicamento', 'frasco', 4.0, null),
  ('AL0070', 'FLOK 3.15% 500ML', 'medicamento', 'frasco', 2.0, null),
  ('AL0069', 'BAYVAROL TIRAS', 'medicamento', 'frasco', 27.0, null),
  ('AL0067', 'INSECTRIN 1L', 'medicamento', 'garrafa', 10.0, null),
  ('AL0066', 'ECOFLOR 100ML', 'medicamento', 'frasco', 1056.0, null),
  ('AL0068', 'TOPAZONE 400ML', 'medicamento', 'frasco', 2.0, null),
  ('AL0065', 'PIPETAS 5ML PUMP IT NEGRAS', 'material veterinario', 'pieza', 42.0, null),
  ('AL0064', 'LIMPIADORES CHEQUEO DE MASTITIS', 'material veterinario', 'pieza', 15.0, null),
  ('AL0063', 'TOALLAS MOCAMBO', 'material veterinario', 'pieza', 188.0, null),
  ('AL0062', 'CORDÓN BLANCO', 'material veterinario', 'pieza', 132.0, null),
  ('AL0060', 'PENIESTREP PLUS 50', 'medicamento', 'frasco', 85.0, null),
  ('AL0061', 'HEMO TRAT HIERRO 100ML', 'medicamento', 'frasco', 693.0, null),
  ('AL0059', 'ESTREPTOBIOTIC', 'medicamento', 'frasco', 71.0, null),
  ('AL0057', 'RAIDEX PINTURA SPRAY AZUL', 'material veterinario', 'pieza', 108.0, null),
  ('AL0058', 'RAIDEX PINTURA SPRAY NARANJA', 'material veterinario', 'pieza', 8.0, null),
  ('AL0056', 'RAIDEX PINTURA SPRAY ROJA', 'material veterinario', 'pieza', 90.0, null),
  ('AL0055', 'NOKALT AMITRAZ 1LT', 'medicamento', 'garrafa', 17.0, null),
  ('AL0054', 'KARIMULINA 12.5% 1 LT', 'medicamento', 'garrafa', 72.0, null),
  ('AL0053', 'LINCO K 40% POLVOS SOLUBLES 1 KG', 'medicamento', 'bulto', 128.0, null),
  ('AL0052', 'ECO THERM 20KG', 'medicamento', 'bulto', 3.0, null),
  ('AL0051', 'ELECTRO ZOO VITAMINADO 10 KG', 'medicamento', 'bulto', 16.0, null),
  ('AL0050', 'AMOXI ZOO PS 10 KG', 'medicamento', 'bulto', 15.0, null),
  ('AL0049', 'AMIDAN VITAMINADO 500ML', 'medicamento', 'frasco', 420.0, null),
  ('AL0048', 'BOVITRAZ 12.5% 10 LTS', 'medicamento', 'garrafa', 12.0, null),
  ('AL0047', 'TILMICODES SOL 5LTS', 'medicamento', 'garrafa', 5.0, null),
  ('AL0046', 'FOSFO DES LQ 5LTS', 'limpieza y desinfección', 'garrafa', 8.0, null),
  ('AL0045', 'ACTIYODO 5', 'limpieza y desinfección', 'pieza', 2.0, null),
  ('AL0044', 'CLEAN DES 20 LTS', 'limpieza y desinfección', 'garrafa', 1.0, null),
  ('AL0043', 'GERMI ZOO 20 LTS', 'limpieza y desinfección', 'garrafa', 8.0, null),
  ('AL0042', 'GLUTALAB REFORT 20 LTS', 'limpieza y desinfección', 'garrafa', 2.0, null),
  ('AL0041', 'FOSFO DES LQ 20LTS', 'limpieza y desinfección', 'garrafa', 3.0, null),
  ('AL0040', 'HIGACUR 25LTS', 'limpieza y desinfección', 'garrafa', 9.0, null),
  ('AL0039', 'AGUA BIDESTILADA 20LTS', 'medicamento', 'garrafa', 4.0, null),
  ('AL0038', 'SELKO ALPHA 25 LTS', 'limpieza y desinfección', 'garrafa', 9.0, null),
  ('AL0037', 'TAYLOSIN 200 ORAL 20 LTS', 'medicamento', 'garrafa', 4.0, null),
  ('AL0036', 'QUAT DES 20LTS', 'limpieza y desinfección', 'garrafa', 5.0, null),
  ('AL0035', 'CORPODES 20 LTS', 'limpieza y desinfección', 'garrafa', 2.0, null),
  ('AL0034', 'EXPECTRIN CONCENTRADO 20LTS', 'medicamento', 'garrafa', 2.0, null),
  ('AL0033', 'TRIANBROXOL 20 LTS', 'medicamento', 'garrafa', 6.0, null),
  ('AL0032', 'ECOFLOR 10% ORAL 20 LTS', 'medicamento', 'garrafa', 8.0, null),
  ('AL0031', 'NORFLORDES 200 LQ 20LTS', 'medicamento', 'garrafa', 8.0, null),
  ('AL0030', 'GROFACTOR 5 KG MICRO BOVINO', 'medicamento', 'bulto', 12.0, null),
  ('AL0029', 'PRESTO DESINFECTANTE EN POLVO 5 KG', 'limpieza y desinfección', 'garrafa', 43.0, null),
  ('AL0028', 'BARILLA PARA SOLDAR 10KG', 'herramienta', 'pieza', 2.0, null),
  ('AL0027', 'BARILLA PARA SOLDAR 22KG', 'herramienta', 'pieza', 8.0, null),
  ('AL0026', 'CAJA DE FUSIBLES CHICAS', 'eléctrico', 'pieza', 6.0, null),
  ('AL0025', 'CAJA DE FUSIBLES', 'eléctrico', 'pieza', 5.0, null),
  ('AL0024', 'ENCHUFE EXTENSIÓN AMARILLO', 'eléctrico', 'pieza', 4.0, null),
  ('AL0023', 'ESLABON DE FUSIBLE UNIVERSAL', 'eléctrico', 'pieza', 20.0, null),
  ('AL0022', 'INTERRUPTOR BLANCO', 'eléctrico', 'pieza', 10.0, null),
  ('AL0020', 'CONECTOR DE PARED BLANCO', 'eléctrico', 'pieza', 6.0, null),
  ('AL0021', 'PINZAS PEQUEÑAS DE CORRIENTE', 'eléctrico', 'pieza', 21.0, null),
  ('AL0018', 'ENCHUFE MADRE PLASTICO NEGRO', 'eléctrico', 'pieza', 43.0, null),
  ('AL0019', 'SWITCH DE PARED BLANCO', 'eléctrico', 'pieza', 19.0, null),
  ('AL0016', 'CANOA DE ALUMINIO', 'eléctrico', 'pieza', 9.0, null),
  ('AL0017', 'ENCHUFES PLATICO NEGRO', 'eléctrico', 'pieza', 60.0, null),
  ('AL0015', 'PLACA PARA INTERPERIE 2 MODULOS', 'eléctrico', 'pieza', 4.0, null),
  ('AL0014', 'PLACA DE ALUMINIO 3 MODULO', 'eléctrico', 'pieza', 6.0, null),
  ('AL0013', 'PLACA DE ALUMINIO 2 MODULO', 'eléctrico', 'pieza', 7.0, null),
  ('AL0012', 'PLACA DE ALUMINIO 1 MODULO', 'eléctrico', 'pieza', 3.0, null),
  ('AL0011', 'ENCHUFE HEMBRA', 'eléctrico', 'pieza', 68.0, null),
  ('AL0010', 'ENCHUFE MACHO', 'eléctrico', 'pieza', 75.0, null),
  ('AL0009', 'PORTALAMPARAS DE HULE', 'eléctrico', 'pieza', 175.0, null),
  ('AL0008', 'INYECTOR DE GRASA', 'refacción', 'pieza', 4.0, null),
  ('AL0007', 'ARRANCADOR MAGNÉTICO A TENSIÓN PLENA 5 HP', 'eléctrico', 'pieza', 4.0, null),
  ('AL0006', 'ARRANCADOR MAGNÉTICO A TENSIÓN PLENA 7.5 HP', 'eléctrico', 'pieza', 6.0, null),
  ('AL0005', 'ARRANCADOR MAGNÉTICO A TENSIÓN PLENA 25 HP', 'eléctrico', 'pieza', 2.0, null),
  ('AL0004', 'ARRANCADOR MAGNÉTICO A TENSIÓN PLENA 10 HP', 'eléctrico', 'pieza', 9.0, null),
  ('AL0003', 'ARRANCADOR MAGNÉTICO A TENSIÓN PLENA 1.5 HP', 'eléctrico', 'pieza', 6.0, null),
  ('AL0002', 'CONECTOR DE MANGERA MACHO', 'ferretería', 'pieza', 44.0, null),
  ('AL0001', 'CONECTOR DE MANGERA HEMBRA', 'ferretería', 'pieza', 43.0, null)
), nuevos as (
  insert into articulos (codigo, nombre, categoria, unidad, revisado)
  select d.codigo, d.nombre, d.categoria, d.unidad, true from datos d
  where not exists (select 1 from articulos a where (d.codigo is not null and a.codigo = d.codigo)
                                                  or nombre_normalizado(a.nombre) = nombre_normalizado(d.nombre))
  returning id
)
select count(*) as articulos_nuevos from nuevos;

with datos (codigo, nombre, existencia, precio) as (values
  ('AL0389', 'SUIGEN PCV 100ML', 100.0, 1600.0),
  ('AL0384', 'POLVO SECANTE 25KG', 28.0, 1650.0),
  ('AL0382', 'BALSAMO BLANCO', 6.0, null),
  ('AL0381', 'HARDFOOT', 1.0, null),
  ('AL0380', 'BAYTRIL', 8.0, null),
  ('AL0379', 'SUIGEN DONOVAN', 100.0, null),
  ('AL0378', 'VETAAZUL 1LT', 65.0, 178.0),
  ('AL0377', 'TIAMULINA 5LTS', 40.0, 1618.0),
  ('AL0376', 'ZYTRA 1LT', 1000.0, 295.0),
  ('AL0375', 'HIERRO HEMOTRAT 100ML', 2000.0, 77.0),
  ('AL0374', 'AMIN FORTE 500ML', 100.0, 136.0),
  (null, 'DIAMAL', 10.0, null),
  (null, 'GERMIZOO 2OLT', 6.0, 1653.0),
  ('AL0373', 'ECOTHERM 20 KG', 50.0, 2211.0),
  ('AL0371', 'LINCO K', 120.0, 922.0),
  (null, 'DIAMAL ROD CEREAL', 10.0, 2995.0),
  ('AL0372', 'JABON ROMA', 50.0, null),
  ('AL0225', 'BOQUILLA PARA LATA DE GAS', 7.0, null),
  ('AL0223', 'RODILLO DE PINTURA', 2.0, null),
  ('AL0222', 'CLAVOS', 171.0, null),
  ('AL0221', 'GRAPAS 14MM 1000 PIEZAS', 3.0, null),
  ('AL0220', 'PALAS TRUPER T2000', 12.0, null),
  ('AL0218', 'PISTOLA MECÁNICA PARA RIEGO', 11.0, null),
  ('AL0219', 'TUBOS CON ROSCA 1M', 16.0, null),
  ('AL0217', 'CEPILLO DE PLÁSTICO TIPO ESCOBETA', 23.0, null),
  ('AL0216', 'T DE 2"', 20.0, null),
  ('AL0215', 'TOALLAS', 70.0, null),
  ('AL0214', 'VALVULA DE LLENADO ROTOPLAS', 3.0, null),
  ('AL0213', 'CEPILLO PARA ROPA DE PLÁSTICO TIPO PLANCHA', 39.0, null),
  ('AL0212', 'RODAMIENTO EUR 15123', 11.0, null),
  ('AL0211', 'RODAMIENTO DPI 523', 10.0, null),
  ('AL0210', 'RODAMIENTO NTN 6206', 1.0, null),
  ('AL0208', 'RODAMIENTO KOYO 15125', 16.0, null),
  ('AL0209', 'RODAMIENTO KOYO 2210', 8.0, null),
  ('AL0207', 'RODAMIENTO KOYO 15243', 11.0, null),
  ('AL0206', 'RODAMIENTO KOYO 2102', 30.0, null),
  ('AL0205', 'RODAMIENTO KOYO 2105', 3.0, null),
  ('AL0204', 'CINTA MASKING TROPER', 14.0, null),
  ('AL0203', 'CINTA CAUCHO 3M', 48.0, null),
  ('AL0202', 'CINTA TRANSPARENTE', 8.0, null),
  ('AL0201', 'CINTA AMERICANA GRIS', 3.0, null),
  ('AL0200', 'TEFLON CINTA TROPER', 72.0, null),
  ('AL0199', 'DISCO CORTE GRANDE 7"', 7.0, null),
  ('AL0198', 'DISCO DIAMANTE CORTE', 2.0, null),
  ('AL0197', 'DISCO CORTE 1/5X1.2', 256.0, null),
  ('AL0196', 'CHAPA PHILLIPS', 1.0, null),
  ('AL0195', 'HOJAS PARA SEGUETA', 19.0, null),
  ('AL0194', 'CONEXIÓN DE MANGUERA PARA GRIFO', 10.0, null),
  ('AL0193', 'CHUMASERA DODGE 1"', 3.0, null),
  ('AL0192', 'CHUMASERA 1 1/2" BROWNING', 2.0, null),
  ('AL0191', 'CHUMASERA 1" BROWNING', 5.0, null),
  ('AL0190', 'CHUMASERA 2" BROWNING', 3.0, null),
  ('AL0189', 'LLAVE GRIFO', 2.0, null),
  ('AL0188', 'CANDADO 40MM', 12.0, null),
  ('AL0187', 'CANDADO LAMINADO', 4.0, null),
  ('AL0186', 'CANDADO HIERRO', 2.0, null),
  ('AL0185', 'CANDADO AMARILLO', 1.0, null),
  ('AL0184', 'CANDADO CORTINA', 12.0, null),
  ('AL0183', 'TRIANGULO', 1.0, null),
  ('AL0182', 'COPLE MANGUERA 3"', 2.0, null),
  ('AL0181', 'CEPILLO GRANDE', 41.0, null),
  ('AL0180', 'CEMENTO PVC 473ML', 1.0, null),
  ('AL0178', 'RODILLERAS', 5.0, null),
  ('AL0179', 'ESTOPA 1KG', 3.0, null),
  ('AL0177', 'OREJERA ANTIRUIDO', 4.0, null),
  ('AL0176', 'GANCHO ROPA', 372.0, null),
  ('AL0175', 'ASPIRINA BOLSA 100GM', 370.0, null),
  ('AL0174', 'GRASA MULTIUSOS', 7.0, null),
  ('AL0173', 'ACEITE LUBRICANTE MOTOR DE DIESEL SUPER 40', 9.0, null),
  ('AL0172', 'ACEITE HIDRÁULICOMH 300 NARANJA', 15.0, null),
  ('AL0171', 'TRAPEADORES', 11.0, null),
  ('AL0170', 'ESCOBAS CUADRADAS NARANJAS', 6.0, null),
  ('AL0169', 'ESCOBAS LARGAS', 21.0, null),
  ('AL0168', 'BOTA TALLA 26 SEMIINDUSTRIAL', 24.0, null),
  ('AL0167', 'BOTA TALLA 22 SEMIINDUSTRIAL', 8.0, null),
  ('AL0166', 'BOTA TALLA 23 SEMIINDUSTRIAL', 16.0, null),
  ('AL0165', 'BOTA TALLA 25 SEMIINDUSTRIAL', 19.0, null),
  ('AL0164', 'BOTA TALLA 24 SEMIINDUSTRIAL', 20.0, null),
  ('AL0163', 'BOTA TALLA 28 SEMIINDUSTRIAL', 34.0, null),
  ('AL0162', 'BOTA TALLA 27 SEMIINDUSTRIAL', 25.0, null),
  ('AL0161', 'DERMO CLEEN 4L', 21.0, null),
  ('AL0160', 'TINTURA MADERA', 9.0, null),
  ('AL0158', 'LEIKOPLAST CINTA ADHESIVA TELA', 66.0, null),
  ('AL0159', 'GEL LUBRICANTE MUSYDER', 26.0, null),
  ('AL0157', 'LUTALYSE ZOETIS', 97.0, null),
  ('AL0156', 'DRAXXIN ZOOETIS', 70.0, null),
  ('AL0155', 'PORCILIS BACTERINA ILEITIS', 175.0, null),
  ('AL0154', 'VETERIN ANESTRO', 11.0, null),
  ('AL0153', 'SUISENG HIPRA', 64.0, null),
  ('AL0152', 'GRIPORK HIPRA', 180.0, null),
  ('AL0151', 'BACTERINA TRIPLE BOVINA 3 BIOZOO', 6.0, null),
  ('AL0150', 'BOVIMUNE SINGLESHOT', 5.0, null),
  ('AL0149', 'INNOVAC OJO AZUL', 6.0, null),
  ('AL0148', 'BRUCELOSIS TORNEL 100ML', 1.0, null),
  ('AL0147', 'PORCILIS COLICLOS', 80.0, null),
  ('AL0146', 'SUISCOX SANFER', 135.0, null),
  ('AL0145', 'PORCILIS PCV M HYLO', 110.0, null),
  ('AL0144', 'VACUNA CIRCUVIRUS PORCINO MSD', 373.0, null),
  ('AL0143', 'ENTERISOL', 259.0, null),
  ('AL0141', 'CIRCOVAC', 20.0, null),
  ('AL0142', 'INNOVAC IP INFLUENZA PORCINA', 209.0, null),
  ('AL0139', 'VACUNA CONTRA DIARRE EPIDEMICA ZOETIS', 44.0, null),
  ('AL0140', 'COLLIPEN LA', 109.0, null),
  ('AL0138', 'PORCILIS AR T DF', 79.0, null),
  ('AL0137', 'PORCILIS ERY PARVO LEPTO', 258.0, null),
  ('AL0136', 'PROGESTÁGENO ACTIVO VIRBAGEST', 6.0, null),
  ('AL0135', 'TIAMBROXOL', -19.0, null),
  ('AL0134', 'GENTATIL 250ML', 42.0, null),
  ('AL0133', 'VIRACOL VIRBAC 500ML', 29.0, null),
  ('AL0132', 'DIBAC GEN INYECTABLE 250 ML', 101.0, null),
  ('AL0131', 'POTENCIL INYECTABLE 250ML', 80.0, null),
  ('AL0130', 'LINCO FLOR 250ML', 32.0, null),
  ('AL0129', 'RAIDEX MARCADOR ANIMALES VERDE', 151.0, null),
  ('AL0128', 'RAIDEX MARCADOR ANIMALES ROJO', 139.0, null),
  ('AL0127', 'RAIDEX MARCADOR ANIMALES AZUL', 121.0, null),
  ('AL0126', 'GUANTE OBSTÉTRICO VETCO', 900.0, null),
  ('AL0125', 'GUANTES DE LATEX NO ESTERILES MEDIANO', 300.0, null),
  ('AL0124', 'JERINGA DESECHABLE 10ML 20G X 1 1/4"', 219.0, null),
  ('AL0123', 'JERINGA 5ML 20GX 1 1/4"', 113.0, null),
  ('AL0122', 'JERINGA 1ML DESECHABLE 25X5/8', 200.0, null),
  ('AL0121', 'AGUJA DESECHABLE 20GX1/2', 1100.0, null),
  ('AL0120', 'JERINGA DESECHABLE 3ML 20GX1 1/4"', 100.0, null),
  ('AL0119', 'AGUJA DESECHABLE 18X1/2 SUPERVET', 200.0, null),
  ('AL0118', 'AGUJA DESECHABLE 18X1 1/2', 400.0, null),
  ('AL0117', 'POLVO OPTICO SULFAMIX 29 G', 2.0, null),
  ('AL0116', 'JERINGA REUSABLE PLATICO', 8.0, null),
  ('AL0115', 'VIBRIL T-200 250ML', 12.0, null),
  ('AL0114', 'HOJAS BISTURI', 96.0, null),
  ('AL0113', 'HISTAFIN 100ML', 5.0, null),
  ('AL0112', 'SEBACICLINA 500ML', 50.0, null),
  ('AL0111', 'FORTIUS LA 250 ML', 17.0, null),
  ('AL0110', 'DYSXURAL PORCINO 100 ML', 20.0, null),
  ('AL0109', 'VITAMINA K 100ML', 10.0, null),
  ('AL0108', 'CALCIPROTEIN FUERTE 250 ML', 9.0, null),
  ('AL0107', 'BAYTRIL MAX 250ML', 8.0, null),
  ('AL0106', 'ATRAMAT SUTURAS QUIRURJICAS', 60.0, null),
  ('AL0105', 'BALSAMO BLANCO 240G', 8.0, null),
  ('AL0104', 'AGUJA DESECHABLE 18X1', 200.0, null),
  ('AL0103', 'AGUJA DERMASTEEL 16.5', 67.0, null),
  ('AL0102', 'AGUJAS DERMASTEEL 18X1/2', 72.0, null),
  ('AL0101', 'GUANTE NITRILO GRANDE AZUL', 200.0, null),
  ('AL0100', 'AGUJA GREINER BIO ONE AMARILLO', 329.0, null),
  ('AL0099', 'BAMITOL 200G', 1.0, null),
  ('AL0097', 'TYLOSIN 200 250ML', 82.0, null),
  ('AL0098', 'AMOXIGEN 15% LA', 56.0, null),
  ('AL0096', 'ECOFLOR PLUS 250ML', 48.0, null),
  ('AL0095', 'MEGLU ZOO', 60.0, null),
  ('AL0094', 'GENTA ZOO 10%250ML', 202.0, null),
  ('AL0093', 'AMOXIGEN POLVO', 139.0, null),
  ('AL0092', 'ENROBLOX 10% 250ML', 333.0, null),
  ('AL0091', 'DIPIRON 500 250ML', 340.0, null),
  ('AL0090', 'ECO ENROFLOX 10% 250ML', 178.0, null),
  ('AL0089', 'ECOX 2.5% ORAL', 102.0, null),
  ('AL0088', 'IVER ZOO 1%', 188.0, null),
  ('AL0087', 'OXITO ZOO 20 UI', 39.0, null),
  ('AL0086', 'DEXA ZOO 0.2%', 49.0, null),
  ('AL0085', 'CEFTIO ZOO PLUS 100ML', 236.0, null),
  ('AL0084', 'LINCO ESPECTINO 15% 100ML', 572.0, null),
  ('AL0083', 'ECOVIT 100ML', 703.0, null),
  ('AL0082', 'DECAVIT C CONCENTRADO 100G', 580.0, null),
  ('AL0080', 'ASUNTOL LIQUIDO 20%', 3.0, null),
  ('AL0081', 'TIAMULINA INYECTABLE 100ML', 5.0, null),
  ('AL0078', 'ECOX 5% 250ML', 215.0, null),
  ('AL0079', 'MUCOLIT 100G', 496.0, null),
  ('AL0076', 'VETAZUL 1L', 25.0, null),
  ('AL0077', 'COMBIKEL 250 ML', 36.0, null),
  ('AL0075', 'TUBOS DE RECOLECCIÓN', 200.0, null),
  ('AL0074', 'CALOSTRO BOVINO 225 GR', 2.0, null),
  ('AL0073', 'ECO SELENIUM E INY 100ML', 4.0, null),
  ('AL0072', 'DYSCURAL 100ML', 2.0, null),
  ('AL0071', 'HEPATONIC 100ML', 4.0, null),
  ('AL0070', 'FLOK 3.15% 500ML', 2.0, null),
  ('AL0069', 'BAYVAROL TIRAS', 27.0, null),
  ('AL0067', 'INSECTRIN 1L', 10.0, null),
  ('AL0066', 'ECOFLOR 100ML', 1056.0, null),
  ('AL0068', 'TOPAZONE 400ML', 2.0, null),
  ('AL0065', 'PIPETAS 5ML PUMP IT NEGRAS', 42.0, null),
  ('AL0064', 'LIMPIADORES CHEQUEO DE MASTITIS', 15.0, null),
  ('AL0063', 'TOALLAS MOCAMBO', 188.0, null),
  ('AL0062', 'CORDÓN BLANCO', 132.0, null),
  ('AL0060', 'PENIESTREP PLUS 50', 85.0, null),
  ('AL0061', 'HEMO TRAT HIERRO 100ML', 693.0, null),
  ('AL0059', 'ESTREPTOBIOTIC', 71.0, null),
  ('AL0057', 'RAIDEX PINTURA SPRAY AZUL', 108.0, null),
  ('AL0058', 'RAIDEX PINTURA SPRAY NARANJA', 8.0, null),
  ('AL0056', 'RAIDEX PINTURA SPRAY ROJA', 90.0, null),
  ('AL0055', 'NOKALT AMITRAZ 1LT', 17.0, null),
  ('AL0054', 'KARIMULINA 12.5% 1 LT', 72.0, null),
  ('AL0053', 'LINCO K 40% POLVOS SOLUBLES 1 KG', 128.0, null),
  ('AL0052', 'ECO THERM 20KG', 3.0, null),
  ('AL0051', 'ELECTRO ZOO VITAMINADO 10 KG', 16.0, null),
  ('AL0050', 'AMOXI ZOO PS 10 KG', 15.0, null),
  ('AL0049', 'AMIDAN VITAMINADO 500ML', 420.0, null),
  ('AL0048', 'BOVITRAZ 12.5% 10 LTS', 12.0, null),
  ('AL0047', 'TILMICODES SOL 5LTS', 5.0, null),
  ('AL0046', 'FOSFO DES LQ 5LTS', 8.0, null),
  ('AL0045', 'ACTIYODO 5', 2.0, null),
  ('AL0044', 'CLEAN DES 20 LTS', 1.0, null),
  ('AL0043', 'GERMI ZOO 20 LTS', 8.0, null),
  ('AL0042', 'GLUTALAB REFORT 20 LTS', 2.0, null),
  ('AL0041', 'FOSFO DES LQ 20LTS', 3.0, null),
  ('AL0040', 'HIGACUR 25LTS', 9.0, null),
  ('AL0039', 'AGUA BIDESTILADA 20LTS', 4.0, null),
  ('AL0038', 'SELKO ALPHA 25 LTS', 9.0, null),
  ('AL0037', 'TAYLOSIN 200 ORAL 20 LTS', 4.0, null),
  ('AL0036', 'QUAT DES 20LTS', 5.0, null),
  ('AL0035', 'CORPODES 20 LTS', 2.0, null),
  ('AL0034', 'EXPECTRIN CONCENTRADO 20LTS', 2.0, null),
  ('AL0033', 'TRIANBROXOL 20 LTS', 6.0, null),
  ('AL0032', 'ECOFLOR 10% ORAL 20 LTS', 8.0, null),
  ('AL0031', 'NORFLORDES 200 LQ 20LTS', 8.0, null),
  ('AL0030', 'GROFACTOR 5 KG MICRO BOVINO', 12.0, null),
  ('AL0029', 'PRESTO DESINFECTANTE EN POLVO 5 KG', 43.0, null),
  ('AL0028', 'BARILLA PARA SOLDAR 10KG', 2.0, null),
  ('AL0027', 'BARILLA PARA SOLDAR 22KG', 8.0, null),
  ('AL0026', 'CAJA DE FUSIBLES CHICAS', 6.0, null),
  ('AL0025', 'CAJA DE FUSIBLES', 5.0, null),
  ('AL0024', 'ENCHUFE EXTENSIÓN AMARILLO', 4.0, null),
  ('AL0023', 'ESLABON DE FUSIBLE UNIVERSAL', 20.0, null),
  ('AL0022', 'INTERRUPTOR BLANCO', 10.0, null),
  ('AL0020', 'CONECTOR DE PARED BLANCO', 6.0, null),
  ('AL0021', 'PINZAS PEQUEÑAS DE CORRIENTE', 21.0, null),
  ('AL0018', 'ENCHUFE MADRE PLASTICO NEGRO', 43.0, null),
  ('AL0019', 'SWITCH DE PARED BLANCO', 19.0, null),
  ('AL0016', 'CANOA DE ALUMINIO', 9.0, null),
  ('AL0017', 'ENCHUFES PLATICO NEGRO', 60.0, null),
  ('AL0015', 'PLACA PARA INTERPERIE 2 MODULOS', 4.0, null),
  ('AL0014', 'PLACA DE ALUMINIO 3 MODULO', 6.0, null),
  ('AL0013', 'PLACA DE ALUMINIO 2 MODULO', 7.0, null),
  ('AL0012', 'PLACA DE ALUMINIO 1 MODULO', 3.0, null),
  ('AL0011', 'ENCHUFE HEMBRA', 68.0, null),
  ('AL0010', 'ENCHUFE MACHO', 75.0, null),
  ('AL0009', 'PORTALAMPARAS DE HULE', 175.0, null),
  ('AL0008', 'INYECTOR DE GRASA', 4.0, null),
  ('AL0007', 'ARRANCADOR MAGNÉTICO A TENSIÓN PLENA 5 HP', 4.0, null),
  ('AL0006', 'ARRANCADOR MAGNÉTICO A TENSIÓN PLENA 7.5 HP', 6.0, null),
  ('AL0005', 'ARRANCADOR MAGNÉTICO A TENSIÓN PLENA 25 HP', 2.0, null),
  ('AL0004', 'ARRANCADOR MAGNÉTICO A TENSIÓN PLENA 10 HP', 9.0, null),
  ('AL0003', 'ARRANCADOR MAGNÉTICO A TENSIÓN PLENA 1.5 HP', 6.0, null),
  ('AL0002', 'CONECTOR DE MANGERA MACHO', 44.0, null),
  ('AL0001', 'CONECTOR DE MANGERA HEMBRA', 43.0, null)
)
insert into inventario_inicial_alm (almacen_id, articulo_id, fecha, cantidad, costo_unitario)
select (select id from almacenes where nombre = 'ALMACÉN CENTRAL'), a.id, current_date, d.existencia, d.precio
from datos d join articulos a on (d.codigo is not null and a.codigo = d.codigo) or (d.codigo is null and nombre_normalizado(a.nombre) = nombre_normalizado(d.nombre))
where d.existencia > 0
on conflict (almacen_id, articulo_id) do update set cantidad = excluded.cantidad, costo_unitario = excluded.costo_unitario;

select sincronizar_alm('inicial', (select id from almacenes where nombre = 'ALMACÉN CENTRAL'));

-- >>>>>>>>>> migrations/0029_entradas_granja.sql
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

-- >>>>>>>>>> migrations/0030_razones_fotos_pesada.sql
-- =====================================================================
-- 0030_razones_fotos_pesada.sql — Razones sociales con su nombre completo; foto de la pesada en las ventas
--
--   Razones sociales: Pecuaria Real Victoria, Carlos Humberto Martínez Ontiveros y Agropecuaria Maront (las ventas ya
--   capturadas conservan su razón social, solo cambia el nombre).
--   ventas.fotos_pesada: rutas de las fotos del ticket o la báscula (huevo, cerdo, ganado, borregos) en Storage,
--   bucket privado 'pesadas'. La página reduce cada foto antes de subirla. Repetible.
-- =====================================================================

update empresas_factura set nombre = 'Carlos Humberto Martínez Ontiveros' where nombre in ('Humberto Martínez', 'Humberto Martinez');
update empresas_factura set nombre = 'Agropecuaria Maront' where nombre = 'Maront';
insert into empresas_factura (nombre)
select x from unnest(array['Pecuaria Real Victoria', 'Carlos Humberto Martínez Ontiveros', 'Agropecuaria Maront']) x
where not exists (select 1 from empresas_factura where nombre = x);

alter table ventas add column if not exists fotos_pesada text[] not null default '{}';

do $$ begin
  if exists (select 1 from information_schema.schemata where schema_name = 'storage') then
    insert into storage.buckets (id, name, public) values ('pesadas', 'pesadas', false) on conflict (id) do nothing;
    drop policy if exists pesadas_leer on storage.objects;
    drop policy if exists pesadas_subir on storage.objects;
    execute $p$create policy pesadas_leer on storage.objects for select to authenticated
      using (bucket_id = 'pesadas' and (puede_ver('cobranza') or puede_ver('ventas_huevo') or puede_ver('ventas_cerdo')
                                        or puede_ver('ventas_ganado') or puede_ver('ventas_borrego')))$p$;
    execute $p$create policy pesadas_subir on storage.objects for insert to authenticated
      with check (bucket_id = 'pesadas' and puede_capturar_ventas())$p$;
  end if;
end $$;

-- >>>>>>>>>> migrations/0031_actualizar_inventario_alm.sql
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

-- >>>>>>>>>> migrations/0032_aves.sql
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

-- >>>>>>>>>> datos/0004_aves_historia.sql
-- Generado por scripts/generar_aves_historia.py desde los Excel de datos productivos. Repetible.
-- Días omitidos por venir en 0: Paraíso 2026-11-26

with datos (codigo, granja, linea, nacimiento, inicio) as (values
  ('DURAZNO BOVANS', 'Durazno', 'Bovans', date '2025-07-08', date '2026-09-30'),
  ('PARAÍSO BOVANS', 'Paraíso', 'Bovans', date '2025-12-02', date '2026-09-30'),
  ('PRINCESITA HY-LINE', 'Princesita', 'Hy-Line', date '2024-09-03', date '2026-09-30')
),
nuevos as (
  insert into lotes (area, tipo, codigo, granja_id, fecha_inicio, notas)
  select 'aves', 'parvada', d.codigo, g.id, d.inicio, 'Parvada en postura al iniciar el registro'
  from datos d join granjas g on g.nombre = d.granja
  on conflict (area, codigo) do update set granja_id = excluded.granja_id
  returning id, codigo
)
insert into parvadas (lote_id, linea_genetica, fecha_nacimiento, etapa, notas)
select n.id, d.linea, d.nacimiento, 'postura', 'Nacimiento aproximado: edad en semanas al 30 jun 2026 (archivo de costos de aves)'
from nuevos n join datos d on d.codigo = n.codigo
on conflict (lote_id) do nothing;

delete from aves_movimientos where caseta_id is null and (notas = 'Inventario al iniciar el registro (Excel)' or notas like 'Diferencia entre el inventario del Excel%');
with datos (fecha, granja, tipo, cantidad, notas) as (values
  (date '2026-09-30', 'Durazno', 'inicial', 169334, 'Inventario al iniciar el registro (Excel)'),
  (date '2026-11-30', 'Durazno', 'ajuste', -389, 'Diferencia entre el inventario del Excel y su mortalidad (30/11/2026)'),
  (date '2026-09-30', 'Paraíso', 'inicial', 40443, 'Inventario al iniciar el registro (Excel)'),
  (date '2026-11-30', 'Paraíso', 'ajuste', -30, 'Diferencia entre el inventario del Excel y su mortalidad (30/11/2026)'),
  (date '2026-09-30', 'Princesita', 'inicial', 68662, 'Inventario al iniciar el registro (Excel)'),
  (date '2026-11-30', 'Princesita', 'ajuste', -101, 'Diferencia entre el inventario del Excel y su mortalidad (30/11/2026)')
)
insert into aves_movimientos (fecha, granja_id, tipo, cantidad, notas)
select d.fecha, g.id, d.tipo, d.cantidad, d.notas from datos d join granjas g on g.nombre = d.granja;

with datos (fecha, granja, mortalidad, huevo_linea, huevo_sucio, huevo_semisucio, huevo_jumbo, huevo_roto, huevo_blando, peso, notas) as (values
  (date '2026-09-30', 'Durazno', 85, 116654, 2973, 8177, 588, 4592, 742, 63.25, null),
  (date '2026-10-01', 'Durazno', 61, 117301, 2729, 8565, 756, 3960, 710, 63.17, null),
  (date '2026-10-02', 'Durazno', 61, 117301, 2729, 8565, 756, 3960, 710, 63.17, null),
  (date '2026-10-03', 'Durazno', 78, 115313, 2914, 8858, 724, 3921, 745, 63.06, null),
  (date '2026-10-04', 'Durazno', 72, 113532, 1975, 8872, 730, 4225, 758, 63.17, null),
  (date '2026-10-05', 'Durazno', 53, 111240, 2874, 8990, 699, 4132, 734, 62.78, null),
  (date '2026-10-06', 'Durazno', 65, 113921, 2005, 9258, 774, 4360, 796, 62.69, null),
  (date '2026-10-07', 'Durazno', 67, 112380, 2759, 7947, 946, 4317, 721, 62.83, null),
  (date '2026-10-08', 'Durazno', 70, 113785, 2538, 7872, 769, 4372, 667, 62.69, null),
  (date '2026-10-09', 'Durazno', 64, 111593, 2625, 7929, 777, 5041, 813, 63.0, null),
  (date '2026-10-10', 'Durazno', 73, 112107, 2594, 7909, 739, 4787, 781, 62.47, null),
  (date '2026-10-11', 'Durazno', 63, 112105, 2592, 7410, 963, 4594, 550, 62.75, null),
  (date '2026-10-12', 'Durazno', 75, 110933, 2819, 8491, 956, 4014, 879, 62.83, null),
  (date '2026-10-13', 'Durazno', 76, 110576, 2681, 7498, 757, 4423, 854, 62.81, null),
  (date '2026-10-14', 'Durazno', 94, 111932, 2641, 7854, 920, 4290, 1048, 61.67, null),
  (date '2026-10-15', 'Durazno', 87, 111897, 1594, 7007, 727, 4212, 1136, 62.5, null),
  (date '2026-10-16', 'Durazno', 85, 110098, 2327, 7426, 984, 4327, 914, 62.44, null),
  (date '2026-10-17', 'Durazno', 85, 111385, 2407, 6574, 1310, 4737, 818, 62.36, null),
  (date '2026-10-18', 'Durazno', 65, 111413, 1890, 6210, 758, 4215, 751, 62.36, null),
  (date '2026-10-19', 'Durazno', 107, 109783, 3120, 7290, 2010, 4581, 884, 62.39, null),
  (date '2026-10-20', 'Durazno', 111, 108138, 2869, 7151, 1076, 3814, 838, 62.31, null),
  (date '2026-10-21', 'Durazno', 75, 110398, 2910, 6417, 968, 4929, 838, 62.42, null),
  (date '2026-10-22', 'Durazno', 101, 110398, 2910, 6417, 968, 4929, 838, 62.42, null),
  (date '2026-10-23', 'Durazno', 69, 108146, 2062, 6895, 1187, 4086, 1672, 62.78, null),
  (date '2026-10-24', 'Durazno', 80, 108765, 2068, 7340, 1227, 4832, 965, 62.69, null),
  (date '2026-10-25', 'Durazno', 43, 109542, 2879, 6188, 1218, 4552, 755, 62.67, null),
  (date '2026-10-26', 'Durazno', 99, 108844, 3241, 7677, 1287, 4323, 1043, 62.67, null),
  (date '2026-10-27', 'Durazno', 93, 107201, 2951, 7139, 1208, 4218, 931, 62.97, null),
  (date '2026-10-28', 'Durazno', 100, 109775, 2283, 7208, 1004, 4448, 983, 62.67, null),
  (date '2026-10-29', 'Durazno', 67, 109672, 2168, 8333, 1043, 4004, 837, 62.89, null),
  (date '2026-10-30', 'Durazno', 92, 106625, 2159, 9897, 976, 4895, 1013, 62.94, null),
  (date '2026-10-31', 'Durazno', 63, 110441, 2873, 7603, 993, 4646, 807, 62.69, null),
  (date '2026-11-01', 'Durazno', 90, 109472, 3246, 6839, 1065, 4651, 788, 63.33, null),
  (date '2026-11-02', 'Durazno', 72, 110620, 3662, 6719, 848, 4342, 844, 62.61, null),
  (date '2026-11-03', 'Durazno', 106, 109110, 3492, 8225, 904, 3332, 834, 62.61, null),
  (date '2026-11-04', 'Durazno', 100, 109747, 3023, 7517, 754, 4346, 1008, 62.94, null),
  (date '2026-11-05', 'Durazno', 100, 109305, 3113, 7332, 740, 3630, 824, 62.64, null),
  (date '2026-11-06', 'Durazno', 84, 109996, 3263, 7256, 741, 4173, 752, 62.94, null),
  (date '2026-11-07', 'Durazno', 91, 108351, 3845, 6581, 822, 3661, 630, 62.56, null),
  (date '2026-11-08', 'Durazno', 87, 107086, 3270, 7768, 848, 4328, 736, 62.5, null),
  (date '2026-11-09', 'Durazno', 97, 106920, 3511, 7734, 972, 4058, 873, 62.5, null),
  (date '2026-11-10', 'Durazno', 80, 105888, 3409, 7479, 903, 3886, 805, 62.47, null),
  (date '2026-11-11', 'Durazno', 110, 104447, 3578, 7236, 439, 4117, 972, 63.17, null),
  (date '2026-11-12', 'Durazno', 90, 104536, 3242, 8316, 839, 3952, 762, 63.06, null),
  (date '2026-11-13', 'Durazno', 82, 103738, 1715, 8706, 792, 3650, 812, 62.89, null),
  (date '2026-11-14', 'Durazno', 68, 105303, 2703, 8169, 1026, 4071, 744, 62.67, null),
  (date '2026-11-15', 'Durazno', 76, 106196, 1993, 7719, 928, 3734, 1041, 62.83, null),
  (date '2026-11-16', 'Durazno', 95, 106978, 2936, 7358, 815, 4054, 781, 62.61, null),
  (date '2026-11-17', 'Durazno', 90, 103385, 3354, 7831, 1044, 3996, 968, 62.86, null),
  (date '2026-11-18', 'Durazno', 89, 102976, 2013, 7214, 809, 4099, 753, 62.75, null),
  (date '2026-11-19', 'Durazno', 100, 101468, 3175, 8424, 956, 3473, 821, 63.03, null),
  (date '2026-11-20', 'Durazno', 84, 102114, 2650, 7749, 906, 3675, 876, 63.11, null),
  (date '2026-11-21', 'Durazno', 96, 103524, 2872, 7728, 938, 2876, 757, 63.36, null),
  (date '2026-11-22', 'Durazno', 95, 105046, 2852, 7193, 1022, 3577, 748, 63.17, null),
  (date '2026-11-23', 'Durazno', 89, 104849, 2864, 7945, 858, 4309, 841, 62.44, null),
  (date '2026-11-24', 'Durazno', 100, 104622, 2756, 7490, 974, 3578, 785, 63.08, null),
  (date '2026-11-25', 'Durazno', 118, 105476, 2377, 6721, 783, 4114, 790, 62.92, null),
  (date '2026-11-26', 'Durazno', 91, 104744, 2546, 7278, 877, 3996, 815, 63.44, null),
  (date '2026-11-27', 'Durazno', 122, 104768, 2427, 8708, 884, 3193, 919, 63.17, null),
  (date '2026-11-28', 'Durazno', 124, 99498, 2434, 7937, 901, 3548, 762, 62.89, null),
  (date '2026-11-29', 'Durazno', 87, 101820, 2691, 7217, 732, 3449, 1011, 62.5, null),
  (date '2026-11-30', 'Durazno', 99, 104, 191, 2272, 772, 3498, 681, 62.81, null),
  (date '2026-09-30', 'Paraíso', 15, 27683, 984, 613, 151, 1616, 346, 58.75, null),
  (date '2026-10-01', 'Paraíso', 15, 27720, 991, 691, 180, 1693, 375, 58.75, null),
  (date '2026-10-02', 'Paraíso', 21, 28337, 1109, 369, 156, 1511, 257, 58.75, null),
  (date '2026-10-03', 'Paraíso', 18, 27360, 880, 406, 129, 1252, 260, 58.89, null),
  (date '2026-10-04', 'Paraíso', 5, 27660, 882, 468, 174, 1516, 229, 58.89, null),
  (date '2026-10-05', 'Paraíso', 7, 27660, 882, 468, 174, 1516, 229, 58.89, null),
  (date '2026-10-06', 'Paraíso', 15, 27133, 870, 492, 174, 1630, 228, 58.89, null),
  (date '2026-10-07', 'Paraíso', 22, 27526, 689, 670, 229, 1568, 287, 58.89, null),
  (date '2026-10-08', 'Paraíso', 19, 27210, 735, 736, 109, 1675, 259, 58.89, null),
  (date '2026-10-09', 'Paraíso', 19, 26640, 732, 561, 135, 1687, 267, 58.89, null),
  (date '2026-10-10', 'Paraíso', 17, 26331, 788, 362, 159, 1407, 248, 57.92, null),
  (date '2026-10-11', 'Paraíso', 18, 26310, 1080, 276, 144, 1545, 287, 57.78, null),
  (date '2026-10-12', 'Paraíso', 21, 26659, 802, 513, 180, 1671, 262, 57.92, null),
  (date '2026-10-13', 'Paraíso', 10, 26571, 720, 583, 204, 1474, 264, 57.78, null),
  (date '2026-10-14', 'Paraíso', 19, 26743, 874, 211, 145, 1576, 283, 57.72, null),
  (date '2026-10-15', 'Paraíso', 9, 26640, 766, 454, 137, 1458, 318, 57.5, null),
  (date '2026-10-16', 'Paraíso', 14, 26675, 663, 264, 133, 1413, 285, 57.5, null),
  (date '2026-10-17', 'Paraíso', 21, 26310, 742, 237, 163, 1328, 294, 57.64, null),
  (date '2026-10-18', 'Paraíso', 18, 26642, 739, 253, 157, 1421, 267, 57.56, null),
  (date '2026-10-19', 'Paraíso', 17, 26280, 776, 345, 190, 1584, 291, 57.5, null),
  (date '2026-10-20', 'Paraíso', 17, 26280, 840, 338, 186, 1499, 257, 59.72, null),
  (date '2026-10-21', 'Paraíso', 20, 26940, 813, 450, 170, 1437, 311, 60.28, null),
  (date '2026-10-22', 'Paraíso', 18, 27081, 767, 451, 168, 1260, 320, 60.0, null),
  (date '2026-10-23', 'Paraíso', 15, 27098, 811, 486, 150, 1292, 295, 60.0, null),
  (date '2026-10-24', 'Paraíso', 19, 27000, 879, 272, 143, 1318, 279, 60.14, null),
  (date '2026-10-25', 'Paraíso', 18, 27030, 816, 363, 147, 1245, 274, 60.14, null),
  (date '2026-10-26', 'Paraíso', 29, 27407, 795, 458, 171, 1306, 277, 59.75, null),
  (date '2026-10-27', 'Paraíso', 22, 27360, 835, 263, 257, 1157, 244, 59.72, null),
  (date '2026-10-28', 'Paraíso', 21, 27720, 871, 418, 173, 1144, 273, 59.92, null),
  (date '2026-10-29', 'Paraíso', 21, 27060, 751, 366, 161, 1056, 325, 59.89, null),
  (date '2026-10-30', 'Paraíso', 23, 25950, 876, 241, 152, 1242, 301, 59.89, null),
  (date '2026-10-31', 'Paraíso', 21, 25804, 904, 499, 172, 1026, 263, 59.81, null),
  (date '2026-11-01', 'Paraíso', 22, 26580, 1003, 311, 155, 966, 266, 59.81, null),
  (date '2026-11-02', 'Paraíso', 17, 26280, 840, 463, 108, 1078, 242, 60.0, null),
  (date '2026-11-03', 'Paraíso', 8, 26057, 921, 665, 120, 1027, 257, 60.61, null),
  (date '2026-11-04', 'Paraíso', 19, 26040, 1068, 310, 153, 1046, 300, 60.56, null),
  (date '2026-11-05', 'Paraíso', 19, 26680, 1050, 407, 118, 1045, 296, 60.5, null),
  (date '2026-11-06', 'Paraíso', 16, 26204, 1095, 178, 104, 1145, 230, 60.44, null),
  (date '2026-11-07', 'Paraíso', 20, 26640, 894, 366, 94, 1245, 163, 60.28, null),
  (date '2026-11-08', 'Paraíso', 17, 25920, 1201, 504, 116, 1071, 227, 60.28, null),
  (date '2026-11-09', 'Paraíso', 17, 26640, 1170, 497, 132, 1286, 340, 60.28, null),
  (date '2026-11-10', 'Paraíso', 30, 26640, 904, 325, 156, 1177, 313, 61.61, null),
  (date '2026-11-11', 'Paraíso', 22, 25910, 1128, 192, 129, 1048, 303, 61.64, null),
  (date '2026-11-12', 'Paraíso', 27, 25560, 1070, 487, 122, 1142, 303, 61.64, null),
  (date '2026-11-13', 'Paraíso', 22, 25560, 1013, 341, 102, 1254, 210, 61.75, null),
  (date '2026-11-14', 'Paraíso', 32, 26085, 977, 355, 102, 1093, 289, 61.67, null),
  (date '2026-11-15', 'Paraíso', 20, 25920, 958, 210, 108, 1101, 264, 61.75, null),
  (date '2026-11-16', 'Paraíso', 20, 26640, 912, 607, 159, 1018, 264, 61.75, null),
  (date '2026-11-17', 'Paraíso', 40, 27000, 903, 380, 152, 1108, 307, 61.81, null),
  (date '2026-11-18', 'Paraíso', 21, 25920, 753, 490, 104, 1233, 230, 61.67, null),
  (date '2026-11-19', 'Paraíso', 15, 25920, 831, 349, 126, 1143, 270, 61.81, null),
  (date '2026-11-20', 'Paraíso', 19, 26280, 999, 497, 110, 1070, 182, 61.67, null),
  (date '2026-11-21', 'Paraíso', 19, 26439, 1028, 306, 118, 946, 244, 61.83, null),
  (date '2026-11-22', 'Paraíso', 15, 25920, 882, 347, 157, 966, 252, 61.72, null),
  (date '2026-11-23', 'Paraíso', 19, 27000, 960, 607, 135, 1008, 326, 61.86, null),
  (date '2026-11-24', 'Paraíso', 23, 27720, 832, 542, 124, 1085, 259, 61.56, null),
  (date '2026-11-25', 'Paraíso', 17, 28080, 782, 495, 106, 869, 152, 61.61, null),
  (date '2026-11-26', 'Paraíso', 18, 0, 0, 0, 0, 0, 0, null, 'Sin huevo capturado en el Excel'),
  (date '2026-11-27', 'Paraíso', 20, 28092, 878, 435, 139, 665, 281, 62.5, null),
  (date '2026-11-28', 'Paraíso', 17, 27720, 769, 249, 113, 798, 208, 61.81, null),
  (date '2026-11-29', 'Paraíso', 21, 27000, 814, 704, 119, 868, 132, 61.67, null),
  (date '2026-11-30', 'Paraíso', 22, 27720, 355, 488, 114, 831, 130, 61.75, null),
  (date '2026-09-30', 'Princesita', 48, 47243, 1832, 1503, 283, 1410, 425, 62.78, null),
  (date '2026-10-01', 'Princesita', 50, 46391, 1755, 1960, 377, 1135, 461, 62.86, null),
  (date '2026-10-02', 'Princesita', 42, 46395, 2222, 1959, 357, 1729, 493, 62.78, null),
  (date '2026-10-03', 'Princesita', 52, 44115, 2222, 2390, 525, 1566, 480, 62.53, null),
  (date '2026-10-04', 'Princesita', 39, 44708, 1973, 2246, 468, 1591, 680, 62.53, null),
  (date '2026-10-05', 'Princesita', 64, 48444, 2000, 2172, 356, 1687, 502, 62.22, null),
  (date '2026-10-06', 'Princesita', 68, 46914, 1659, 1962, 345, 1386, 474, 62.08, null),
  (date '2026-10-07', 'Princesita', 58, 47583, 1743, 1651, 349, 1596, 474, 62.67, null),
  (date '2026-10-08', 'Princesita', 64, 46624, 1587, 1745, 288, 1572, 469, 62.69, null),
  (date '2026-10-09', 'Princesita', 65, 46908, 1616, 1674, 383, 1630, 516, 62.64, null),
  (date '2026-10-10', 'Princesita', 49, 44655, 1638, 1359, 329, 1588, 470, 62.5, null),
  (date '2026-10-11', 'Princesita', 64, 45977, 1711, 2142, 366, 1586, 494, 62.78, null),
  (date '2026-10-12', 'Princesita', 64, 46086, 1746, 2613, 373, 1586, 507, 62.94, null),
  (date '2026-10-13', 'Princesita', 58, 46003, 1432, 1981, 379, 1243, 475, 63.44, null),
  (date '2026-10-14', 'Princesita', 53, 46117, 1768, 1803, 557, 1238, 480, 62.72, null),
  (date '2026-10-15', 'Princesita', 68, 45359, 1648, 1998, 337, 1663, 514, 62.92, null),
  (date '2026-10-16', 'Princesita', 63, 45122, 1526, 1945, 667, 1577, 471, 62.92, null),
  (date '2026-10-17', 'Princesita', 52, 45033, 1310, 1537, 465, 1418, 543, 62.92, null),
  (date '2026-10-18', 'Princesita', 52, 45294, 1429, 1468, 410, 1236, 582, 62.94, null),
  (date '2026-10-19', 'Princesita', 66, 45357, 1492, 1639, 444, 1248, 591, 63.03, null),
  (date '2026-10-20', 'Princesita', 68, 46162, 1282, 1629, 466, 1594, 504, 62.67, null),
  (date '2026-10-21', 'Princesita', 68, 45706, 1372, 1437, 377, 1526, 574, 63.06, null),
  (date '2026-10-22', 'Princesita', 68, 44616, 1596, 1856, 487, 1714, 609, 63.06, null),
  (date '2026-10-23', 'Princesita', 63, 44204, 1756, 1376, 372, 1544, 601, 62.78, null),
  (date '2026-10-24', 'Princesita', 62, 44147, 1319, 1543, 480, 1617, 634, 63.11, null),
  (date '2026-10-25', 'Princesita', 50, 41893, 1462, 1587, 576, 1481, 512, 63.25, null),
  (date '2026-10-26', 'Princesita', 87, 44841, 1870, 1482, 475, 1682, 542, 63.03, null),
  (date '2026-10-27', 'Princesita', 76, 41911, 1547, 1781, 400, 1502, 568, 63.14, null),
  (date '2026-10-28', 'Princesita', 68, 41229, 1849, 2180, 492, 1827, 515, 62.89, null),
  (date '2026-10-29', 'Princesita', 72, 41277, 1853, 2453, 273, 1863, 576, 62.78, null),
  (date '2026-10-30', 'Princesita', 66, 40576, 2203, 2443, 331, 1750, 450, 62.92, null),
  (date '2026-10-31', 'Princesita', 66, 40476, 1846, 2133, 317, 2015, 512, 63.08, null),
  (date '2026-11-01', 'Princesita', 77, 41469, 1939, 2133, 551, 1931, 479, 63.17, null),
  (date '2026-11-02', 'Princesita', 64, 41480, 1640, 2070, 522, 1614, 462, 62.97, null),
  (date '2026-11-03', 'Princesita', 85, 40437, 2247, 3212, 420, 1836, 531, 63.22, null),
  (date '2026-11-04', 'Princesita', 75, 40179, 2103, 2159, 458, 2015, 513, 63.19, null),
  (date '2026-11-05', 'Princesita', 74, 41898, 1841, 1840, 473, 1728, 597, 62.83, null),
  (date '2026-11-06', 'Princesita', 52, 40515, 1951, 1633, 492, 2014, 537, 63.0, null),
  (date '2026-11-07', 'Princesita', 59, 39067, 1628, 1740, 654, 1949, 522, 62.75, null),
  (date '2026-11-08', 'Princesita', 47, 41870, 2061, 2208, 448, 1873, 569, 62.78, null),
  (date '2026-11-09', 'Princesita', 47, 42345, 1872, 1963, 497, 1573, 516, 62.94, null),
  (date '2026-11-10', 'Princesita', 47, 40455, 1759, 2287, 448, 1827, 534, 62.92, null),
  (date '2026-11-11', 'Princesita', 52, 39424, 1860, 2236, 384, 2244, 610, 63.33, null),
  (date '2026-11-12', 'Princesita', 68, 39789, 1975, 2272, 469, 2220, 573, 63.33, null),
  (date '2026-11-13', 'Princesita', 53, 38144, 2715, 2648, 454, 2138, 509, 63.25, null),
  (date '2026-11-14', 'Princesita', 54, 38309, 1621, 1781, 524, 2173, 599, 62.89, null),
  (date '2026-11-15', 'Princesita', 62, 42048, 1494, 1562, 489, 1509, 522, 62.78, null),
  (date '2026-11-16', 'Princesita', 70, 40402, 1633, 2071, 484, 2312, 603, 63.0, null),
  (date '2026-11-17', 'Princesita', 70, 42044, 1601, 2250, 485, 2222, 534, 62.83, null),
  (date '2026-11-18', 'Princesita', 54, 40593, 1674, 1903, 485, 2220, 534, 63.0, null),
  (date '2026-11-19', 'Princesita', 43, 40789, 1959, 2155, 546, 2098, 540, 62.94, null),
  (date '2026-11-20', 'Princesita', 58, 39822, 2075, 2067, 547, 2037, 578, 63.06, null),
  (date '2026-11-21', 'Princesita', 48, 37903, 1828, 2067, 486, 2309, 591, 62.75, null),
  (date '2026-11-22', 'Princesita', 54, 37815, 1963, 1912, 527, 2013, 597, 62.97, null),
  (date '2026-11-23', 'Princesita', 60, 41606, 1639, 1835, 577, 1645, 542, 62.97, null),
  (date '2026-11-24', 'Princesita', 57, 39788, 1576, 1804, 542, 1875, 666, 62.78, null),
  (date '2026-11-25', 'Princesita', 53, 40315, 1567, 1452, 469, 2007, 551, 62.89, null),
  (date '2026-11-26', 'Princesita', 53, 38842, 1507, 1584, 540, 1768, 595, 62.78, null),
  (date '2026-11-27', 'Princesita', 53, 38728, 1962, 1571, 462, 1814, 609, 62.86, null),
  (date '2026-11-28', 'Princesita', 74, 35161, 1239, 1258, 431, 1845, 637, 63.0, null),
  (date '2026-11-29', 'Princesita', 76, 36430, 1462, 1586, 539, 1834, 622, 62.94, null),
  (date '2026-11-30', 'Princesita', 100, 36689, 1230, 1313, 613, 1309, 589, 62.81, null)
)
insert into aves_diario (fecha, granja_id, mortalidad, huevo_linea, huevo_sucio, huevo_semisucio, huevo_jumbo, huevo_roto, huevo_blando, peso_huevo_g, notas)
select d.fecha, g.id, d.mortalidad, d.huevo_linea, d.huevo_sucio, d.huevo_semisucio, d.huevo_jumbo, d.huevo_roto, d.huevo_blando, d.peso, d.notas
from datos d join granjas g on g.nombre = d.granja
on conflict (fecha, granja_id, coalesce(caseta_id, 0)) do update set mortalidad = excluded.mortalidad, huevo_linea = excluded.huevo_linea, huevo_sucio = excluded.huevo_sucio, huevo_semisucio = excluded.huevo_semisucio, huevo_jumbo = excluded.huevo_jumbo, huevo_roto = excluded.huevo_roto, huevo_blando = excluded.huevo_blando, peso_huevo_g = excluded.peso_huevo_g, notas = excluded.notas;

-- >>>>>>>>>> migrations/0033_curvas_estandar_aves.sql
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

-- >>>>>>>>>> datos/0005_curvas_estandar_aves.sql
-- Generado por scripts/generar_curvas_aves.py desde las guías de las líneas (docs/aves/). Repetible.
with datos (linea, semana, postura_min, postura_max, postura_pct, peso_huevo_g, consumo_g, mortalidad_acum_pct) as (values
  ('Bovans White', 18, 3.0, 3.0, 3.0, 40.1, 78.0, 0.1),
  ('Bovans White', 19, 13.2, 13.2, 13.2, 43.0, 84.0, 0.2),
  ('Bovans White', 20, 44.5, 44.5, 44.5, 46.1, 89.0, 0.3),
  ('Bovans White', 21, 67.6, 67.6, 67.6, 48.6, 93.0, 0.3),
  ('Bovans White', 22, 82.4, 82.4, 82.4, 50.8, 97.0, 0.4),
  ('Bovans White', 23, 91.1, 91.1, 91.1, 52.7, 100.0, 0.5),
  ('Bovans White', 24, 94.8, 94.8, 94.8, 54.4, 102.0, 0.6),
  ('Bovans White', 25, 95.6, 95.6, 95.6, 55.7, 104.0, 0.7),
  ('Bovans White', 26, 96.1, 96.1, 96.1, 56.7, 105.0, 0.8),
  ('Bovans White', 27, 96.4, 96.4, 96.4, 57.6, 106.0, 0.8),
  ('Bovans White', 28, 96.6, 96.6, 96.6, 58.3, 107.0, 0.9),
  ('Bovans White', 29, 96.7, 96.7, 96.7, 58.9, 108.0, 1.0),
  ('Bovans White', 30, 96.8, 96.8, 96.8, 59.4, 109.0, 1.1),
  ('Bovans White', 31, 97.0, 97.0, 97.0, 59.8, 110.0, 1.2),
  ('Bovans White', 32, 96.9, 96.9, 96.9, 60.1, 110.0, 1.3),
  ('Bovans White', 33, 96.8, 96.8, 96.8, 60.3, 110.0, 1.3),
  ('Bovans White', 34, 96.7, 96.7, 96.7, 60.5, 110.0, 1.4),
  ('Bovans White', 35, 96.6, 96.6, 96.6, 60.7, 110.0, 1.5),
  ('Bovans White', 36, 96.5, 96.5, 96.5, 60.9, 110.0, 1.6),
  ('Bovans White', 37, 96.4, 96.4, 96.4, 61.0, 110.0, 1.7),
  ('Bovans White', 38, 96.2, 96.2, 96.2, 61.2, 110.0, 1.8),
  ('Bovans White', 39, 96.1, 96.1, 96.1, 61.3, 110.0, 1.8),
  ('Bovans White', 40, 95.9, 95.9, 95.9, 61.5, 110.0, 1.9),
  ('Bovans White', 41, 95.8, 95.8, 95.8, 61.6, 110.0, 2.0),
  ('Bovans White', 42, 95.6, 95.6, 95.6, 61.7, 110.0, 2.1),
  ('Bovans White', 43, 95.4, 95.4, 95.4, 61.8, 110.0, 2.2),
  ('Bovans White', 44, 95.3, 95.3, 95.3, 61.9, 110.0, 2.3),
  ('Bovans White', 45, 95.1, 95.1, 95.1, 62.0, 110.0, 2.4),
  ('Bovans White', 46, 94.9, 94.9, 94.9, 62.1, 110.0, 2.4),
  ('Bovans White', 47, 94.6, 94.6, 94.6, 62.1, 110.0, 2.5),
  ('Bovans White', 48, 94.4, 94.4, 94.4, 62.2, 110.0, 2.6),
  ('Bovans White', 49, 94.2, 94.2, 94.2, 62.3, 110.0, 2.7),
  ('Bovans White', 50, 93.9, 93.9, 93.9, 62.4, 110.0, 2.8),
  ('Bovans White', 51, 93.7, 93.7, 93.7, 62.4, 110.0, 2.9),
  ('Bovans White', 52, 93.4, 93.4, 93.4, 62.5, 110.0, 2.9),
  ('Bovans White', 53, 93.2, 93.2, 93.2, 62.6, 110.0, 3.0),
  ('Bovans White', 54, 92.9, 92.9, 92.9, 62.6, 110.0, 3.1),
  ('Bovans White', 55, 92.7, 92.7, 92.7, 62.7, 110.0, 3.2),
  ('Bovans White', 56, 92.4, 92.4, 92.4, 62.7, 110.0, 3.3),
  ('Bovans White', 57, 92.1, 92.1, 92.1, 62.8, 110.0, 3.4),
  ('Bovans White', 58, 91.8, 91.8, 91.8, 62.8, 110.0, 3.4),
  ('Bovans White', 59, 91.5, 91.5, 91.5, 62.9, 110.0, 3.5),
  ('Bovans White', 60, 91.2, 91.2, 91.2, 62.9, 110.0, 3.6),
  ('Bovans White', 61, 90.9, 90.9, 90.9, 63.0, 110.0, 3.7),
  ('Bovans White', 62, 90.6, 90.6, 90.6, 63.0, 110.0, 3.8),
  ('Bovans White', 63, 90.3, 90.3, 90.3, 63.0, 110.0, 3.9),
  ('Bovans White', 64, 90.0, 90.0, 90.0, 63.1, 110.0, 3.9),
  ('Bovans White', 65, 89.6, 89.6, 89.6, 63.1, 110.0, 4.0),
  ('Bovans White', 66, 89.3, 89.3, 89.3, 63.1, 110.0, 4.1),
  ('Bovans White', 67, 89.0, 89.0, 89.0, 63.1, 110.0, 4.2),
  ('Bovans White', 68, 88.6, 88.6, 88.6, 63.1, 110.0, 4.3),
  ('Bovans White', 69, 88.3, 88.3, 88.3, 63.1, 110.0, 4.4),
  ('Bovans White', 70, 87.9, 87.9, 87.9, 63.1, 110.0, 4.5),
  ('Bovans White', 71, 87.5, 87.5, 87.5, 63.2, 110.0, 4.5),
  ('Bovans White', 72, 87.2, 87.2, 87.2, 63.2, 110.0, 4.6),
  ('Bovans White', 73, 86.8, 86.8, 86.8, 63.2, 110.0, 4.7),
  ('Bovans White', 74, 86.3, 86.3, 86.3, 63.2, 110.0, 4.8),
  ('Bovans White', 75, 85.9, 85.9, 85.9, 63.2, 110.0, 4.9),
  ('Bovans White', 76, 85.6, 85.6, 85.6, 63.2, 110.0, 5.0),
  ('Bovans White', 77, 85.2, 85.2, 85.2, 63.2, 110.0, 5.0),
  ('Bovans White', 78, 84.8, 84.8, 84.8, 63.2, 110.0, 5.1),
  ('Bovans White', 79, 84.4, 84.4, 84.4, 63.2, 110.0, 5.2),
  ('Bovans White', 80, 84.0, 84.0, 84.0, 63.2, 110.0, 5.3),
  ('Bovans White', 81, 83.6, 83.6, 83.6, 63.3, 110.0, 5.4),
  ('Bovans White', 82, 83.2, 83.2, 83.2, 63.3, 110.0, 5.5),
  ('Bovans White', 83, 82.9, 82.9, 82.9, 63.3, 110.0, 5.5),
  ('Bovans White', 84, 82.5, 82.5, 82.5, 63.3, 110.0, 5.6),
  ('Bovans White', 85, 82.1, 82.1, 82.1, 63.3, 110.0, 5.7),
  ('Bovans White', 86, 81.7, 81.7, 81.7, 63.3, 110.0, 5.8),
  ('Bovans White', 87, 81.3, 81.3, 81.3, 63.3, 110.0, 5.9),
  ('Bovans White', 88, 80.9, 80.9, 80.9, 63.3, 110.0, 6.0),
  ('Bovans White', 89, 80.6, 80.6, 80.6, 63.3, 110.0, 6.0),
  ('Bovans White', 90, 80.2, 80.2, 80.2, 63.3, 110.0, 6.1),
  ('Bovans White', 91, 79.8, 79.8, 79.8, 63.4, 110.0, 6.2),
  ('Bovans White', 92, 79.4, 79.4, 79.4, 63.4, 110.0, 6.3),
  ('Bovans White', 93, 79.1, 79.1, 79.1, 63.4, 110.0, 6.4),
  ('Bovans White', 94, 78.7, 78.7, 78.7, 63.4, 110.0, 6.5),
  ('Bovans White', 95, 78.3, 78.3, 78.3, 63.4, 110.0, 6.6),
  ('Bovans White', 96, 78.0, 78.0, 78.0, 63.4, 110.0, 6.6),
  ('Bovans White', 97, 77.7, 77.7, 77.7, 63.4, 110.0, 6.7),
  ('Bovans White', 98, 77.3, 77.3, 77.3, 63.4, 110.0, 6.8),
  ('Bovans White', 99, 77.0, 77.0, 77.0, 63.4, 110.0, 6.9),
  ('Bovans White', 100, 76.7, 76.7, 76.7, 63.4, 110.0, 7.0),
  ('Hy-Line W-80', 18, 0.1, 0.2, 0.15, 42.8, 77.2, 0.04),
  ('Hy-Line W-80', 19, 6.5, 6.7, 6.6, 45.35, 80.7, 0.2),
  ('Hy-Line W-80', 20, 42.5, 44.2, 43.35, 47.9, 84.5, 0.33),
  ('Hy-Line W-80', 21, 72.3, 75.3, 73.8, 49.65, 88.2, 0.46),
  ('Hy-Line W-80', 22, 81.8, 85.2, 83.5, 51.4, 91.2, 0.6),
  ('Hy-Line W-80', 23, 86.9, 90.5, 88.7, 52.85, 93.6, 0.73),
  ('Hy-Line W-80', 24, 89.8, 93.5, 91.65, 54.3, 95.7, 0.86),
  ('Hy-Line W-80', 25, 91.4, 95.1, 93.25, 55.5, 97.4, 0.99),
  ('Hy-Line W-80', 26, 92.5, 96.3, 94.4, 56.7, 99.0, 1.12),
  ('Hy-Line W-80', 27, 93.4, 97.2, 95.3, 57.6, 100.2, 1.25),
  ('Hy-Line W-80', 28, 93.9, 97.7, 95.8, 58.5, 101.3, 1.38),
  ('Hy-Line W-80', 29, 94.0, 97.8, 95.9, 59.15, 102.2, 1.51),
  ('Hy-Line W-80', 30, 94.3, 98.1, 96.2, 59.8, 103.0, 1.64),
  ('Hy-Line W-80', 31, 94.4, 98.2, 96.3, 60.25, 103.9, 1.77),
  ('Hy-Line W-80', 32, 94.3, 98.1, 96.2, 60.7, 104.9, 1.9),
  ('Hy-Line W-80', 33, 94.2, 98.0, 96.1, 61.05, 105.6, 2.02),
  ('Hy-Line W-80', 34, 94.1, 97.9, 96.0, 61.4, 106.3, 2.15),
  ('Hy-Line W-80', 35, 94.0, 97.8, 95.9, 61.7, 107.1, 2.27),
  ('Hy-Line W-80', 36, 93.8, 97.6, 95.7, 62.0, 107.6, 2.4),
  ('Hy-Line W-80', 37, 93.6, 97.4, 95.5, 62.2, 107.9, 2.52),
  ('Hy-Line W-80', 38, 93.4, 97.2, 95.3, 62.4, 108.3, 2.64),
  ('Hy-Line W-80', 39, 93.2, 97.0, 95.1, 62.55, 108.6, 2.76),
  ('Hy-Line W-80', 40, 93.1, 96.9, 95.0, 62.7, 108.8, 2.87),
  ('Hy-Line W-80', 41, 92.9, 96.7, 94.8, 62.85, 108.8, 2.99),
  ('Hy-Line W-80', 42, 92.7, 96.5, 94.6, 63.0, 108.9, 3.11),
  ('Hy-Line W-80', 43, 92.6, 96.3, 94.45, 63.1, 108.9, 3.22),
  ('Hy-Line W-80', 44, 92.4, 96.2, 94.3, 63.2, 108.9, 3.33),
  ('Hy-Line W-80', 45, 92.2, 96.0, 94.1, 63.3, 108.9, 3.44),
  ('Hy-Line W-80', 46, 92.0, 95.8, 93.9, 63.4, 108.9, 3.57),
  ('Hy-Line W-80', 47, 91.9, 95.7, 93.8, 63.45, 108.9, 3.68),
  ('Hy-Line W-80', 48, 91.7, 95.5, 93.6, 63.5, 108.9, 3.78),
  ('Hy-Line W-80', 49, 91.6, 95.3, 93.45, 63.6, 108.9, 3.88),
  ('Hy-Line W-80', 50, 91.4, 95.1, 93.25, 63.7, 108.9, 3.98),
  ('Hy-Line W-80', 51, 91.2, 95.0, 93.1, 63.75, 108.9, 4.08),
  ('Hy-Line W-80', 52, 91.1, 94.8, 92.95, 63.8, 108.9, 4.17),
  ('Hy-Line W-80', 53, 90.9, 94.6, 92.75, 63.85, 108.9, 4.27),
  ('Hy-Line W-80', 54, 90.7, 94.4, 92.55, 63.9, 108.9, 4.36),
  ('Hy-Line W-80', 55, 90.6, 94.3, 92.45, 63.95, 108.9, 4.46),
  ('Hy-Line W-80', 56, 90.4, 94.1, 92.25, 64.0, 108.9, 4.55),
  ('Hy-Line W-80', 57, 90.2, 93.9, 92.05, 64.05, 108.9, 4.64),
  ('Hy-Line W-80', 58, 90.1, 93.8, 91.95, 64.1, 108.9, 4.74),
  ('Hy-Line W-80', 59, 89.9, 93.6, 91.75, 64.15, 108.9, 4.83),
  ('Hy-Line W-80', 60, 89.7, 93.4, 91.55, 64.2, 108.9, 4.92),
  ('Hy-Line W-80', 61, 89.6, 93.2, 91.4, 64.2, 108.9, 5.02),
  ('Hy-Line W-80', 62, 89.4, 93.1, 91.25, 64.2, 108.9, 5.11),
  ('Hy-Line W-80', 63, 89.2, 92.9, 91.05, 64.25, 108.9, 5.21),
  ('Hy-Line W-80', 64, 89.1, 92.7, 90.9, 64.3, 108.9, 5.31),
  ('Hy-Line W-80', 65, 88.9, 92.5, 90.7, 64.35, 108.9, 5.4),
  ('Hy-Line W-80', 66, 88.7, 92.4, 90.55, 64.4, 108.9, 5.5),
  ('Hy-Line W-80', 67, 88.6, 92.2, 90.4, 64.4, 108.9, 5.6),
  ('Hy-Line W-80', 68, 88.4, 92.0, 90.2, 64.4, 108.9, 5.71),
  ('Hy-Line W-80', 69, 88.3, 91.9, 90.1, 64.45, 108.9, 5.81),
  ('Hy-Line W-80', 70, 88.1, 91.7, 89.9, 64.5, 108.9, 5.92),
  ('Hy-Line W-80', 71, 87.9, 91.5, 89.7, 64.5, 108.9, 6.03),
  ('Hy-Line W-80', 72, 87.7, 91.3, 89.5, 64.5, 108.9, 6.14),
  ('Hy-Line W-80', 73, 87.5, 91.1, 89.3, 64.55, 108.9, 6.28),
  ('Hy-Line W-80', 74, 87.2, 90.8, 89.0, 64.6, 108.9, 6.4),
  ('Hy-Line W-80', 75, 86.9, 90.5, 88.7, 64.6, 108.9, 6.52),
  ('Hy-Line W-80', 76, 86.6, 90.1, 88.35, 64.6, 108.9, 6.64),
  ('Hy-Line W-80', 77, 86.2, 89.8, 88.0, 64.65, 108.9, 6.77),
  ('Hy-Line W-80', 78, 85.9, 89.4, 87.65, 64.7, 108.9, 6.9),
  ('Hy-Line W-80', 79, 85.6, 89.0, 87.3, 64.7, 108.9, 7.02),
  ('Hy-Line W-80', 80, 85.2, 88.7, 86.95, 64.7, 108.9, 7.15),
  ('Hy-Line W-80', 81, 84.9, 88.3, 86.6, 64.75, 108.9, 7.29),
  ('Hy-Line W-80', 82, 84.5, 88.0, 86.25, 64.8, 108.9, 7.42),
  ('Hy-Line W-80', 83, 84.2, 87.6, 85.9, 64.8, 108.9, 7.56),
  ('Hy-Line W-80', 84, 83.9, 87.3, 85.6, 64.8, 108.9, 7.69),
  ('Hy-Line W-80', 85, 83.5, 86.9, 85.2, 64.8, 108.9, 7.83),
  ('Hy-Line W-80', 86, 83.2, 86.6, 84.9, 64.8, 108.9, 7.97),
  ('Hy-Line W-80', 87, 82.8, 86.2, 84.5, 64.85, 108.9, 8.11),
  ('Hy-Line W-80', 88, 82.5, 85.9, 84.2, 64.9, 108.9, 8.25),
  ('Hy-Line W-80', 89, 82.2, 85.5, 83.85, 64.9, 108.9, 8.4),
  ('Hy-Line W-80', 90, 81.8, 85.2, 83.5, 64.9, 108.9, 8.54),
  ('Hy-Line W-80', 91, 81.5, 84.8, 83.15, 64.9, 108.9, 8.68),
  ('Hy-Line W-80', 92, 81.2, 84.5, 82.85, 64.9, 108.9, 8.83),
  ('Hy-Line W-80', 93, 80.8, 84.1, 82.45, 64.9, 108.9, 8.97),
  ('Hy-Line W-80', 94, 80.5, 83.8, 82.15, 64.9, 108.9, 9.12),
  ('Hy-Line W-80', 95, 80.1, 83.4, 81.75, 64.9, 108.9, 9.26),
  ('Hy-Line W-80', 96, 79.8, 83.1, 81.45, 64.9, 108.9, 9.41),
  ('Hy-Line W-80', 97, 79.5, 82.7, 81.1, 64.9, 108.9, 9.56),
  ('Hy-Line W-80', 98, 79.1, 82.4, 80.75, 64.9, 108.9, 9.7),
  ('Hy-Line W-80', 99, 78.8, 82.0, 80.4, 64.9, 108.9, 9.85),
  ('Hy-Line W-80', 100, 78.4, 81.6, 80.0, 64.9, 108.9, 9.99)
)
insert into curvas_estandar_aves (linea, semana, postura_min, postura_max, postura_pct, peso_huevo_g, consumo_g, mortalidad_acum_pct)
select * from datos
on conflict (linea, semana) do update set postura_min = excluded.postura_min, postura_max = excluded.postura_max,
  postura_pct = excluded.postura_pct, peso_huevo_g = excluded.peso_huevo_g, consumo_g = excluded.consumo_g,
  mortalidad_acum_pct = excluded.mortalidad_acum_pct;

-- >>>>>>>>>> migrations/0034_crianza_bodega_huevo.sql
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

-- >>>>>>>>>> datos/0006_aves_chat.sql
-- Generado por scripts/generar_aves_chat.py desde el chat de la División Avícola. Repetible.

with g as (select id from granjas where nombre = 'La Red'),
nuevo as (
  insert into lotes (area, tipo, codigo, granja_id, fecha_inicio, notas)
  select 'aves', 'parvada', 'LA RED OCT 2026', g.id, date '2026-10-09', 'Crianza La Red: pollita recibida el viernes 9 oct 2026 (reportes del chat)' from g
  on conflict (area, codigo) do update set fecha_inicio = excluded.fecha_inicio
  returning id
)
insert into parvadas (lote_id, linea_genetica, fecha_nacimiento, etapa, granja_crianza_id, aves_recibidas, notas)
select nuevo.id, 'Bovans White', date '2026-10-09', 'crianza', (select id from g), 124746,
       'Línea por confirmar. Aves recibidas = total + mortalidad del primer reporte (15 oct). Falta el costo de compra.'
from nuevo on conflict (lote_id) do nothing;

delete from aves_movimientos where notas in ('Llegada de pollita (reporte del chat)', 'Diferencia entre el reporte del chat y su mortalidad');
insert into aves_movimientos (fecha, granja_id, lote_id, tipo, cantidad, notas)
select date '2026-10-09', g.id, l.id, 'compra', 124746, 'Llegada de pollita (reporte del chat)'
from granjas g join lotes l on l.codigo = 'LA RED OCT 2026' and l.area = 'aves' where g.nombre = 'La Red';

with datos (fecha, mortalidad, peso_ave_g, notas) as (values
  (date '2026-10-15', 746, 65, 'Semana 0'),
  (date '2026-10-16', 115, 72, 'Semana 1'),
  (date '2026-10-17', 26, 72, 'Semana 1'),
  (date '2026-10-18', 32, 72, 'Semana 1'),
  (date '2026-10-19', 26, 72, 'Semana 1'),
  (date '2026-10-20', 24, 72, 'Semana 1'),
  (date '2026-10-21', 14, 72, 'Semana 1'),
  (date '2026-10-22', 32, 72, 'Semana 1'),
  (date '2026-10-23', 39, 131, 'Semana 2'),
  (date '2026-10-24', 87, 131, 'Semana 2'),
  (date '2026-10-25', 31, 131, 'Semana 2'),
  (date '2026-10-26', 65, 131, 'Semana 2'),
  (date '2026-10-27', 52, 131, 'Semana 2'),
  (date '2026-10-28', 38, 131, 'Semana 2'),
  (date '2026-10-29', 62, 131, 'Semana 2'),
  (date '2026-10-30', 37, 203, 'Semana 3'),
  (date '2026-10-31', 24, 203, 'Semana 3'),
  (date '2026-11-01', 21, 203, 'Semana 3'),
  (date '2026-11-02', 28, 203, 'Semana 3'),
  (date '2026-11-03', 17, 203, 'Semana 3'),
  (date '2026-11-04', 6, 203, 'Semana 3'),
  (date '2026-11-05', 17, 203, 'Semana 3'),
  (date '2026-11-06', 11, 262, 'Semana 4'),
  (date '2026-11-07', 18, 262, 'Semana 4'),
  (date '2026-11-08', 15, 262, 'Semana 4'),
  (date '2026-11-09', 15, 262, 'Semana 4'),
  (date '2026-11-10', 5, 262, 'Semana 4'),
  (date '2026-11-11', 27, 262, 'Semana 4'),
  (date '2026-11-12', 11, 262, 'Semana 4'),
  (date '2026-11-13', 8, 351, 'Semana 5'),
  (date '2026-11-14', 13, 351, 'Semana 5'),
  (date '2026-11-15', 10, 351, 'Semana 5'),
  (date '2026-11-16', 15, 351, 'Semana 5'),
  (date '2026-11-17', 10, 351, 'Semana 5'),
  (date '2026-11-18', 17, 351, 'Semana 5'),
  (date '2026-11-19', 15, 351, 'Semana 5'),
  (date '2026-11-20', 13, 253, 'Semana 6'),
  (date '2026-11-21', 10, 461, 'Semana 6'),
  (date '2026-11-22', 12, 461, 'Semana 6'),
  (date '2026-11-23', 14, 461, 'Semana 6'),
  (date '2026-11-24', 5, 461, 'Semana 6'),
  (date '2026-11-25', 14, 461, 'Semana 6'),
  (date '2026-11-26', 44, 461, 'Semana 6'),
  (date '2026-11-27', 27, 508, 'Semana 7'),
  (date '2026-11-28', 20, 508, 'Semana 7'),
  (date '2026-11-29', 18, 508, 'Semana 7'),
  (date '2026-11-30', 13, 508, 'Semana 7'),
  (date '2026-12-01', 16, 508, 'Semana 7'),
  (date '2026-12-02', 14, 508, 'Semana 7'),
  (date '2026-12-03', 13, 508, 'Semana 7'),
  (date '2026-12-04', 12, 599, 'Semana 8'),
  (date '2026-12-05', 12, 599, 'Semana 8'),
  (date '2026-12-06', 14, 599, 'Semana 8; sacrificados 12')
)
insert into aves_diario (fecha, granja_id, mortalidad, peso_ave_g, notas)
select d.fecha, g.id, d.mortalidad, d.peso_ave_g, d.notas from datos d cross join granjas g where g.nombre = 'La Red'
  and not exists (select 1 from aves_diario x where x.granja_id = g.id and x.fecha = d.fecha and x.caseta_id is not null)
on conflict (fecha, granja_id, coalesce(caseta_id, 0)) do update set mortalidad = excluded.mortalidad,
  peso_ave_g = excluded.peso_ave_g, notas = excluded.notas where aves_diario.capturado_por is null;

with datos (fecha, caseta, kg, pct) as (values
  (date '2026-10-15', null, 9000, 50),
  (date '2026-10-16', null, 8000, 24),
  (date '2026-10-17', null, 4000, 12),
  (date '2026-10-18', null, 0, 0),
  (date '2026-10-20', null, 9000, 25),
  (date '2026-10-21', null, 7500, 15),
  (date '2026-10-22', null, 3000, 10),
  (date '2026-10-23', null, 20000, 55),
  (date '2026-10-24', null, 18000, 50),
  (date '2026-10-25', null, 16000, 45),
  (date '2026-10-26', null, 15000, 43),
  (date '2026-10-27', null, 12000, 40),
  (date '2026-10-28', null, 10500, 30),
  (date '2026-10-29', null, 9000, 25),
  (date '2026-10-30', null, 7000, 20),
  (date '2026-10-31', null, 21000, 58),
  (date '2026-11-01', null, 19000, 54),
  (date '2026-11-02', null, 17000, 46),
  (date '2026-11-03', null, 13900, 38),
  (date '2026-11-04', null, 9900, 27),
  (date '2026-11-05', null, 6200, 17),
  (date '2026-11-06', null, 2300, 13),
  (date '2026-11-07', null, 18000, 50),
  (date '2026-11-08', null, 11400, 31),
  (date '2026-11-09', null, 7900, 21),
  (date '2026-11-10', null, 6300, 17),
  (date '2026-11-11', null, 0, 0),
  (date '2026-11-12', null, 0, 0),
  (date '2026-11-13', null, 12300, 34),
  (date '2026-11-14', null, 6700, 18),
  (date '2026-11-15', null, 21500, 59),
  (date '2026-11-16', null, 16300, 43),
  (date '2026-11-17', null, 11500, 31),
  (date '2026-11-18', null, 6500, 17),
  (date '2026-11-19', null, 1000, 2),
  (date '2026-11-20', null, 11800, 32),
  (date '2026-11-21', null, 15500, 43),
  (date '2026-11-22', null, 9600, 26),
  (date '2026-11-23', null, 4500, 12),
  (date '2026-11-24', null, 0, 0),
  (date '2026-11-25', null, 19700, 54),
  (date '2026-11-26', null, 16400, 45),
  (date '2026-11-27', 'Caseta 1', 12700, 35),
  (date '2026-11-27', 'Caseta 2', 11300, 31),
  (date '2026-11-28', 'Caseta 1', 10300, 28),
  (date '2026-11-28', 'Caseta 2', 10700, 29),
  (date '2026-11-29', 'Caseta 1', 21600, 59),
  (date '2026-11-29', 'Caseta 2', 21300, 58),
  (date '2026-11-30', 'Caseta 1', 17100, 46),
  (date '2026-11-30', 'Caseta 2', 18600, 51),
  (date '2026-12-01', 'Caseta 1', 12800, 35),
  (date '2026-12-02', 'Caseta 1', 8200, 22),
  (date '2026-12-02', 'Caseta 2', 11100, 30),
  (date '2026-12-03', 'Caseta 1', 21400, 58),
  (date '2026-12-03', 'Caseta 2', 24300, 66),
  (date '2026-12-04', 'Caseta 1', 17800, 49),
  (date '2026-12-04', 'Caseta 2', 21900, 60),
  (date '2026-12-05', 'Caseta 1', 15500, 42),
  (date '2026-12-05', 'Caseta 2', 19300, 53),
  (date '2026-12-06', 'Caseta 1', 12700, 34),
  (date '2026-12-06', 'Caseta 2', 15300, 42)
)
insert into lecturas_tolvas (fecha, granja_id, caseta_id, kg, pct)
select d.fecha, g.id, c.id, d.kg, d.pct from datos d cross join granjas g
left join casetas c on c.granja_id = g.id and c.area = 'aves' and c.nombre = d.caseta where g.nombre = 'La Red'
  and not exists (select 1 from lecturas_tolvas x where x.fecha = d.fecha and x.granja_id = g.id
                    and x.caseta_id is not distinct from c.id);

with datos (fecha, granja, mortalidad, huevo_linea, huevo_semisucio, huevo_sucio, huevo_jumbo, huevo_roto, huevo_blando, peso) as (values
  (date '2026-11-26', 'Durazno', 91, 104744, 7278, 2546, 877, 3996, 815, 63.44),
  (date '2026-11-27', 'Durazno', 122, 104768, 8708, 2427, 884, 3193, 919, 63.17),
  (date '2026-11-28', 'Durazno', 124, 99498, 7937, 2434, 901, 3548, 762, 62.89),
  (date '2026-11-29', 'Durazno', 87, 101820, 7217, 2691, 732, 3449, 1011, 62.5),
  (date '2026-11-30', 'Durazno', 99, 104191, 6655, 2272, 772, 3498, 681, 62.81),
  (date '2026-12-01', 'Durazno', 95, 103260, 6282, 2227, 804, 3976, 708, 62.78),
  (date '2026-12-02', 'Durazno', 98, 103787, 6872, 2417, 900, 4080, 845, 62.72),
  (date '2026-12-03', 'Durazno', 108, 97227, 7117, 2527, 863, 3870, 806, 68.56),
  (date '2026-12-05', 'Durazno', 83, 102206, 6699, 2517, 951, 3979, 744, 68.39),
  (date '2026-12-06', 'Durazno', 106, 103574, 6451, 2614, 987, 3980, 740, 68.42),
  (date '2026-11-26', 'Paraíso', 18, 28080, 516, 786, 120, 783, 157, 61.67),
  (date '2026-11-27', 'Paraíso', 20, 28092, 435, 878, 139, 665, 281, 61.81),
  (date '2026-11-28', 'Paraíso', 17, 27720, 249, 769, 113, 798, 208, 61.81),
  (date '2026-11-29', 'Paraíso', 21, 27000, 704, 814, 119, 868, 132, 61.67),
  (date '2026-11-30', 'Paraíso', 22, 27720, 488, 355, 114, 831, 130, 61.75),
  (date '2026-12-01', 'Paraíso', 16, 27720, 508, 779, 129, 792, 270, 61.81),
  (date '2026-12-02', 'Paraíso', 24, 27360, 415, 777, 159, 728, 275, 61.89),
  (date '2026-12-03', 'Paraíso', 19, 27360, 489, 793, 99, 831, 120, 61.89),
  (date '2026-12-05', 'Paraíso', 17, 26640, 396, 853, 117, 849, 309, 61.94),
  (date '2026-12-06', 'Paraíso', 10, 26280, 564, 696, 76, 791, 164, 61.94),
  (date '2026-11-26', 'Princesita', 53, 38842, 1584, 1507, 540, 1768, 595, 62.78),
  (date '2026-11-28', 'Princesita', 74, 35161, 1258, 1239, 431, 1845, 637, 63.0),
  (date '2026-11-29', 'Princesita', 76, 36430, 1586, 1462, 539, 1834, 622, 62.94),
  (date '2026-11-30', 'Princesita', 100, 36689, 1313, 1230, 613, 1309, 589, 62.81),
  (date '2026-12-01', 'Princesita', 75, 36505, 1571, 1389, 486, 1722, 796, 63.03),
  (date '2026-12-02', 'Princesita', 54, 35308, 1334, 1503, 554, 1787, 607, 63.19),
  (date '2026-12-03', 'Princesita', 59, 34725, 1758, 1732, 801, 1806, 687, 63.06),
  (date '2026-12-05', 'Princesita', 66, 33183, 1592, 1199, 660, 1884, 554, 62.94),
  (date '2026-12-06', 'Princesita', 58, 36326, 1778, 1460, 668, 1930, 554, 62.5)
)
insert into aves_diario (fecha, granja_id, mortalidad, huevo_linea, huevo_semisucio, huevo_sucio, huevo_jumbo, huevo_roto, huevo_blando, peso_huevo_g, notas)
select d.fecha, g.id, d.mortalidad, d.huevo_linea, d.huevo_semisucio, d.huevo_sucio, d.huevo_jumbo, d.huevo_roto, d.huevo_blando, d.peso, 'Reporte del chat'
from datos d join granjas g on g.nombre = d.granja
where not exists (select 1 from aves_diario x where x.granja_id = g.id and x.fecha = d.fecha and x.caseta_id is not null)
on conflict (fecha, granja_id, coalesce(caseta_id, 0)) do update set mortalidad = excluded.mortalidad, huevo_linea = excluded.huevo_linea, huevo_semisucio = excluded.huevo_semisucio, huevo_sucio = excluded.huevo_sucio, huevo_jumbo = excluded.huevo_jumbo, huevo_roto = excluded.huevo_roto, huevo_blando = excluded.huevo_blando, peso_huevo_g = excluded.peso_huevo_g, notas = excluded.notas
  where aves_diario.capturado_por is null and (aves_diario.fecha > date '2026-11-30' or aves_diario.huevos < excluded.huevos * 0.5);

with obj (granja, fecha, aves) as (values
  ('Durazno', date '2026-12-06', 163164),
  ('La Red', date '2026-12-06', 122448),
  ('Paraíso', date '2026-12-06', 39131),
  ('Princesita', date '2026-12-06', 64441)
), calc as (
  select o.fecha, g.id as granja_id, o.aves,
         coalesce((select sum(m.cantidad) from aves_movimientos m where m.granja_id = g.id and m.fecha <= o.fecha), 0)
       - coalesce((select sum(a.mortalidad) from aves_diario a where a.granja_id = g.id and a.fecha <= o.fecha), 0) as calculado
  from obj o join granjas g on g.nombre = o.granja
)
insert into aves_movimientos (fecha, granja_id, tipo, cantidad, notas)
select fecha, granja_id, 'ajuste', aves - calculado, 'Diferencia entre el reporte del chat y su mortalidad' from calc
where aves <> calculado and not exists (select 1 from aves_movimientos m where m.granja_id = calc.granja_id and m.fecha > calc.fecha);

with datos (fecha, granja, calidad, piezas) as (values
  (date '2026-10-01', 'Durazno', 'huevo_linea', 324420),
  (date '2026-10-01', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-10-01', 'Durazno', 'huevo_sucio', 0),
  (date '2026-10-01', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-10-01', 'Durazno', 'huevo_roto', 0),
  (date '2026-10-01', 'Durazno', 'huevo_blando', 0),
  (date '2026-10-02', 'Durazno', 'huevo_linea', 139440),
  (date '2026-10-02', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-10-02', 'Durazno', 'huevo_sucio', 0),
  (date '2026-10-02', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-10-02', 'Durazno', 'huevo_roto', 0),
  (date '2026-10-02', 'Durazno', 'huevo_blando', 0),
  (date '2026-10-03', 'Durazno', 'huevo_linea', 61920),
  (date '2026-10-03', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-10-03', 'Durazno', 'huevo_sucio', 0),
  (date '2026-10-03', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-10-03', 'Durazno', 'huevo_roto', 0),
  (date '2026-10-03', 'Durazno', 'huevo_blando', 0),
  (date '2026-10-05', 'Durazno', 'huevo_linea', 199650),
  (date '2026-10-05', 'Durazno', 'huevo_semisucio', 13320),
  (date '2026-10-05', 'Durazno', 'huevo_sucio', 5400),
  (date '2026-10-05', 'Durazno', 'huevo_jumbo', 1800),
  (date '2026-10-05', 'Durazno', 'huevo_roto', 5040),
  (date '2026-10-05', 'Durazno', 'huevo_blando', 720),
  (date '2026-10-06', 'Durazno', 'huevo_linea', 127200),
  (date '2026-10-06', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-10-06', 'Durazno', 'huevo_sucio', 0),
  (date '2026-10-06', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-10-06', 'Durazno', 'huevo_roto', 0),
  (date '2026-10-06', 'Durazno', 'huevo_blando', 0),
  (date '2026-10-07', 'Durazno', 'huevo_linea', 60600),
  (date '2026-10-07', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-10-07', 'Durazno', 'huevo_sucio', 0),
  (date '2026-10-07', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-10-07', 'Durazno', 'huevo_roto', 0),
  (date '2026-10-07', 'Durazno', 'huevo_blando', 0),
  (date '2026-10-08', 'Durazno', 'huevo_linea', 810),
  (date '2026-10-08', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-10-08', 'Durazno', 'huevo_sucio', 0),
  (date '2026-10-08', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-10-08', 'Durazno', 'huevo_roto', 0),
  (date '2026-10-08', 'Durazno', 'huevo_blando', 0),
  (date '2026-10-09', 'Durazno', 'huevo_linea', 112470),
  (date '2026-10-09', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-10-09', 'Durazno', 'huevo_sucio', 0),
  (date '2026-10-09', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-10-09', 'Durazno', 'huevo_roto', 0),
  (date '2026-10-09', 'Durazno', 'huevo_blando', 0),
  (date '2026-10-10', 'Durazno', 'huevo_linea', 114810),
  (date '2026-10-10', 'Durazno', 'huevo_semisucio', 13320),
  (date '2026-10-10', 'Durazno', 'huevo_sucio', 13320),
  (date '2026-10-10', 'Durazno', 'huevo_jumbo', 2880),
  (date '2026-10-10', 'Durazno', 'huevo_roto', 15120),
  (date '2026-10-10', 'Durazno', 'huevo_blando', 3600),
  (date '2026-10-11', 'Durazno', 'huevo_linea', 5160),
  (date '2026-10-11', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-10-11', 'Durazno', 'huevo_sucio', 0),
  (date '2026-10-11', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-10-11', 'Durazno', 'huevo_roto', 0),
  (date '2026-10-11', 'Durazno', 'huevo_blando', 0),
  (date '2026-10-12', 'Durazno', 'huevo_linea', 108900),
  (date '2026-10-12', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-10-12', 'Durazno', 'huevo_sucio', 0),
  (date '2026-10-12', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-10-12', 'Durazno', 'huevo_roto', 0),
  (date '2026-10-12', 'Durazno', 'huevo_blando', 0),
  (date '2026-10-13', 'Durazno', 'huevo_linea', 150),
  (date '2026-10-13', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-10-13', 'Durazno', 'huevo_sucio', 0),
  (date '2026-10-13', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-10-13', 'Durazno', 'huevo_roto', 0),
  (date '2026-10-13', 'Durazno', 'huevo_blando', 0),
  (date '2026-10-14', 'Durazno', 'huevo_linea', 0),
  (date '2026-10-14', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-10-14', 'Durazno', 'huevo_sucio', 0),
  (date '2026-10-14', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-10-14', 'Durazno', 'huevo_roto', 0),
  (date '2026-10-14', 'Durazno', 'huevo_blando', 0),
  (date '2026-10-15', 'Durazno', 'huevo_linea', 111720),
  (date '2026-10-15', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-10-15', 'Durazno', 'huevo_sucio', 0),
  (date '2026-10-15', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-10-15', 'Durazno', 'huevo_roto', 0),
  (date '2026-10-15', 'Durazno', 'huevo_blando', 0),
  (date '2026-10-16', 'Durazno', 'huevo_linea', 270),
  (date '2026-10-16', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-10-16', 'Durazno', 'huevo_sucio', 0),
  (date '2026-10-16', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-10-16', 'Durazno', 'huevo_roto', 0),
  (date '2026-10-16', 'Durazno', 'huevo_blando', 0),
  (date '2026-10-23', 'Durazno', 'huevo_linea', 87780),
  (date '2026-10-23', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-10-23', 'Durazno', 'huevo_sucio', 0),
  (date '2026-10-23', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-10-23', 'Durazno', 'huevo_roto', 0),
  (date '2026-10-23', 'Durazno', 'huevo_blando', 0),
  (date '2026-10-24', 'Durazno', 'huevo_linea', 300),
  (date '2026-10-24', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-10-24', 'Durazno', 'huevo_sucio', 0),
  (date '2026-10-24', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-10-24', 'Durazno', 'huevo_roto', 0),
  (date '2026-10-24', 'Durazno', 'huevo_blando', 0),
  (date '2026-10-26', 'Durazno', 'huevo_linea', 82650),
  (date '2026-10-26', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-10-26', 'Durazno', 'huevo_sucio', 0),
  (date '2026-10-26', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-10-26', 'Durazno', 'huevo_roto', 0),
  (date '2026-10-26', 'Durazno', 'huevo_blando', 0),
  (date '2026-10-27', 'Durazno', 'huevo_linea', 90870),
  (date '2026-10-27', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-10-27', 'Durazno', 'huevo_sucio', 0),
  (date '2026-10-27', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-10-27', 'Durazno', 'huevo_roto', 0),
  (date '2026-10-27', 'Durazno', 'huevo_blando', 0),
  (date '2026-10-28', 'Durazno', 'huevo_linea', 11970),
  (date '2026-10-28', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-10-28', 'Durazno', 'huevo_sucio', 0),
  (date '2026-10-28', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-10-28', 'Durazno', 'huevo_roto', 0),
  (date '2026-10-28', 'Durazno', 'huevo_blando', 0),
  (date '2026-10-29', 'Durazno', 'huevo_linea', 122220),
  (date '2026-10-29', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-10-29', 'Durazno', 'huevo_sucio', 0),
  (date '2026-10-29', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-10-29', 'Durazno', 'huevo_roto', 0),
  (date '2026-10-29', 'Durazno', 'huevo_blando', 0),
  (date '2026-10-30', 'Durazno', 'huevo_linea', 89430),
  (date '2026-10-30', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-10-30', 'Durazno', 'huevo_sucio', 0),
  (date '2026-10-30', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-10-30', 'Durazno', 'huevo_roto', 0),
  (date '2026-10-30', 'Durazno', 'huevo_blando', 0),
  (date '2026-10-31', 'Durazno', 'huevo_linea', 199260),
  (date '2026-10-31', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-10-31', 'Durazno', 'huevo_sucio', 0),
  (date '2026-10-31', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-10-31', 'Durazno', 'huevo_roto', 0),
  (date '2026-10-31', 'Durazno', 'huevo_blando', 0),
  (date '2026-11-01', 'Durazno', 'huevo_linea', 308550),
  (date '2026-11-01', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-11-01', 'Durazno', 'huevo_sucio', 0),
  (date '2026-11-01', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-11-01', 'Durazno', 'huevo_roto', 0),
  (date '2026-11-01', 'Durazno', 'huevo_blando', 0),
  (date '2026-11-02', 'Durazno', 'huevo_linea', 5373),
  (date '2026-11-02', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-11-02', 'Durazno', 'huevo_sucio', 0),
  (date '2026-11-02', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-11-02', 'Durazno', 'huevo_roto', 0),
  (date '2026-11-02', 'Durazno', 'huevo_blando', 0),
  (date '2026-11-03', 'Durazno', 'huevo_linea', 348960),
  (date '2026-11-03', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-11-03', 'Durazno', 'huevo_sucio', 0),
  (date '2026-11-03', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-11-03', 'Durazno', 'huevo_roto', 0),
  (date '2026-11-03', 'Durazno', 'huevo_blando', 0),
  (date '2026-11-04', 'Durazno', 'huevo_linea', 8560),
  (date '2026-11-04', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-11-04', 'Durazno', 'huevo_sucio', 0),
  (date '2026-11-04', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-11-04', 'Durazno', 'huevo_roto', 0),
  (date '2026-11-04', 'Durazno', 'huevo_blando', 0),
  (date '2026-11-06', 'Durazno', 'huevo_linea', 69330),
  (date '2026-11-06', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-11-06', 'Durazno', 'huevo_sucio', 0),
  (date '2026-11-06', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-11-06', 'Durazno', 'huevo_roto', 0),
  (date '2026-11-06', 'Durazno', 'huevo_blando', 0),
  (date '2026-11-07', 'Durazno', 'huevo_linea', 210),
  (date '2026-11-07', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-11-07', 'Durazno', 'huevo_sucio', 0),
  (date '2026-11-07', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-11-07', 'Durazno', 'huevo_roto', 0),
  (date '2026-11-07', 'Durazno', 'huevo_blando', 0),
  (date '2026-11-09', 'Durazno', 'huevo_linea', 123150),
  (date '2026-11-09', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-11-09', 'Durazno', 'huevo_sucio', 0),
  (date '2026-11-09', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-11-09', 'Durazno', 'huevo_roto', 0),
  (date '2026-11-09', 'Durazno', 'huevo_blando', 0),
  (date '2026-11-10', 'Durazno', 'huevo_linea', 30000),
  (date '2026-11-10', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-11-10', 'Durazno', 'huevo_sucio', 0),
  (date '2026-11-10', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-11-10', 'Durazno', 'huevo_roto', 0),
  (date '2026-11-10', 'Durazno', 'huevo_blando', 0),
  (date '2026-11-11', 'Durazno', 'huevo_linea', 1260),
  (date '2026-11-11', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-11-11', 'Durazno', 'huevo_sucio', 0),
  (date '2026-11-11', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-11-11', 'Durazno', 'huevo_roto', 0),
  (date '2026-11-11', 'Durazno', 'huevo_blando', 0),
  (date '2026-11-12', 'Durazno', 'huevo_linea', 105540),
  (date '2026-11-12', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-11-12', 'Durazno', 'huevo_sucio', 0),
  (date '2026-11-12', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-11-12', 'Durazno', 'huevo_roto', 0),
  (date '2026-11-12', 'Durazno', 'huevo_blando', 0),
  (date '2026-11-13', 'Durazno', 'huevo_linea', 1200),
  (date '2026-11-13', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-11-13', 'Durazno', 'huevo_sucio', 0),
  (date '2026-11-13', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-11-13', 'Durazno', 'huevo_roto', 0),
  (date '2026-11-13', 'Durazno', 'huevo_blando', 0),
  (date '2026-11-14', 'Durazno', 'huevo_linea', 1020),
  (date '2026-11-14', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-11-14', 'Durazno', 'huevo_sucio', 0),
  (date '2026-11-14', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-11-14', 'Durazno', 'huevo_roto', 0),
  (date '2026-11-14', 'Durazno', 'huevo_blando', 0),
  (date '2026-11-16', 'Durazno', 'huevo_linea', 213240),
  (date '2026-11-16', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-11-16', 'Durazno', 'huevo_sucio', 0),
  (date '2026-11-16', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-11-16', 'Durazno', 'huevo_roto', 0),
  (date '2026-11-16', 'Durazno', 'huevo_blando', 0),
  (date '2026-11-17', 'Durazno', 'huevo_linea', 60),
  (date '2026-11-17', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-11-17', 'Durazno', 'huevo_sucio', 0),
  (date '2026-11-17', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-11-17', 'Durazno', 'huevo_roto', 0),
  (date '2026-11-17', 'Durazno', 'huevo_blando', 0),
  (date '2026-11-18', 'Durazno', 'huevo_linea', 68520),
  (date '2026-11-18', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-11-18', 'Durazno', 'huevo_sucio', 0),
  (date '2026-11-18', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-11-18', 'Durazno', 'huevo_roto', 0),
  (date '2026-11-18', 'Durazno', 'huevo_blando', 0),
  (date '2026-11-20', 'Durazno', 'huevo_linea', 169590),
  (date '2026-11-20', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-11-20', 'Durazno', 'huevo_sucio', 0),
  (date '2026-11-20', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-11-20', 'Durazno', 'huevo_roto', 0),
  (date '2026-11-20', 'Durazno', 'huevo_blando', 0),
  (date '2026-11-21', 'Durazno', 'huevo_linea', 128910),
  (date '2026-11-21', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-11-21', 'Durazno', 'huevo_sucio', 0),
  (date '2026-11-21', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-11-21', 'Durazno', 'huevo_roto', 0),
  (date '2026-11-21', 'Durazno', 'huevo_blando', 0),
  (date '2026-11-22', 'Durazno', 'huevo_linea', 232260),
  (date '2026-11-22', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-11-22', 'Durazno', 'huevo_sucio', 0),
  (date '2026-11-22', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-11-22', 'Durazno', 'huevo_roto', 0),
  (date '2026-11-22', 'Durazno', 'huevo_blando', 0),
  (date '2026-11-23', 'Durazno', 'huevo_linea', 12060),
  (date '2026-11-23', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-11-23', 'Durazno', 'huevo_sucio', 0),
  (date '2026-11-23', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-11-23', 'Durazno', 'huevo_roto', 0),
  (date '2026-11-23', 'Durazno', 'huevo_blando', 0),
  (date '2026-11-24', 'Durazno', 'huevo_linea', 44310),
  (date '2026-11-24', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-11-24', 'Durazno', 'huevo_sucio', 0),
  (date '2026-11-24', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-11-24', 'Durazno', 'huevo_roto', 0),
  (date '2026-11-24', 'Durazno', 'huevo_blando', 0),
  (date '2026-11-25', 'Durazno', 'huevo_linea', 150180),
  (date '2026-11-25', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-11-25', 'Durazno', 'huevo_sucio', 0),
  (date '2026-11-25', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-11-25', 'Durazno', 'huevo_roto', 0),
  (date '2026-11-25', 'Durazno', 'huevo_blando', 0),
  (date '2026-11-26', 'Durazno', 'huevo_linea', 110280),
  (date '2026-11-26', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-11-26', 'Durazno', 'huevo_sucio', 0),
  (date '2026-11-26', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-11-26', 'Durazno', 'huevo_roto', 0),
  (date '2026-11-26', 'Durazno', 'huevo_blando', 0),
  (date '2026-11-27', 'Durazno', 'huevo_linea', 5550),
  (date '2026-11-27', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-11-27', 'Durazno', 'huevo_sucio', 0),
  (date '2026-11-27', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-11-27', 'Durazno', 'huevo_roto', 0),
  (date '2026-11-27', 'Durazno', 'huevo_blando', 0),
  (date '2026-11-28', 'Durazno', 'huevo_linea', 107670),
  (date '2026-11-28', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-11-28', 'Durazno', 'huevo_sucio', 0),
  (date '2026-11-28', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-11-28', 'Durazno', 'huevo_roto', 0),
  (date '2026-11-28', 'Durazno', 'huevo_blando', 0),
  (date '2026-11-30', 'Durazno', 'huevo_linea', 57780),
  (date '2026-11-30', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-11-30', 'Durazno', 'huevo_sucio', 0),
  (date '2026-11-30', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-11-30', 'Durazno', 'huevo_roto', 0),
  (date '2026-11-30', 'Durazno', 'huevo_blando', 0),
  (date '2026-12-01', 'Durazno', 'huevo_linea', 630),
  (date '2026-12-01', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-12-01', 'Durazno', 'huevo_sucio', 0),
  (date '2026-12-01', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-12-01', 'Durazno', 'huevo_roto', 0),
  (date '2026-12-01', 'Durazno', 'huevo_blando', 0),
  (date '2026-12-02', 'Durazno', 'huevo_linea', 103450),
  (date '2026-12-02', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-12-02', 'Durazno', 'huevo_sucio', 0),
  (date '2026-12-02', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-12-02', 'Durazno', 'huevo_roto', 0),
  (date '2026-12-02', 'Durazno', 'huevo_blando', 0),
  (date '2026-12-03', 'Durazno', 'huevo_linea', 47358),
  (date '2026-12-03', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-12-03', 'Durazno', 'huevo_sucio', 0),
  (date '2026-12-03', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-12-03', 'Durazno', 'huevo_roto', 0),
  (date '2026-12-03', 'Durazno', 'huevo_blando', 0),
  (date '2026-12-05', 'Durazno', 'huevo_linea', 101895),
  (date '2026-12-05', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-12-05', 'Durazno', 'huevo_sucio', 0),
  (date '2026-12-05', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-12-05', 'Durazno', 'huevo_roto', 0),
  (date '2026-12-05', 'Durazno', 'huevo_blando', 0),
  (date '2026-12-06', 'Durazno', 'huevo_linea', 205455),
  (date '2026-12-06', 'Durazno', 'huevo_semisucio', 0),
  (date '2026-12-06', 'Durazno', 'huevo_sucio', 0),
  (date '2026-12-06', 'Durazno', 'huevo_jumbo', 0),
  (date '2026-12-06', 'Durazno', 'huevo_roto', 0),
  (date '2026-12-06', 'Durazno', 'huevo_blando', 0),
  (date '2026-10-01', 'Paraíso', 'huevo_linea', 91440),
  (date '2026-10-01', 'Paraíso', 'huevo_semisucio', 1020),
  (date '2026-10-01', 'Paraíso', 'huevo_sucio', 1290),
  (date '2026-10-01', 'Paraíso', 'huevo_jumbo', 630),
  (date '2026-10-01', 'Paraíso', 'huevo_roto', 1770),
  (date '2026-10-01', 'Paraíso', 'huevo_blando', 420),
  (date '2026-10-03', 'Paraíso', 'huevo_linea', 240),
  (date '2026-10-03', 'Paraíso', 'huevo_semisucio', 0),
  (date '2026-10-03', 'Paraíso', 'huevo_sucio', 120),
  (date '2026-10-03', 'Paraíso', 'huevo_jumbo', 330),
  (date '2026-10-03', 'Paraíso', 'huevo_roto', 210),
  (date '2026-10-03', 'Paraíso', 'huevo_blando', 210),
  (date '2026-10-04', 'Paraíso', 'huevo_linea', 27630),
  (date '2026-10-04', 'Paraíso', 'huevo_semisucio', 510),
  (date '2026-10-04', 'Paraíso', 'huevo_sucio', 960),
  (date '2026-10-04', 'Paraíso', 'huevo_jumbo', 540),
  (date '2026-10-04', 'Paraíso', 'huevo_roto', 1620),
  (date '2026-10-04', 'Paraíso', 'huevo_blando', 450),
  (date '2026-10-05', 'Paraíso', 'huevo_linea', 27930),
  (date '2026-10-05', 'Paraíso', 'huevo_semisucio', 630),
  (date '2026-10-05', 'Paraíso', 'huevo_sucio', 1140),
  (date '2026-10-05', 'Paraíso', 'huevo_jumbo', 810),
  (date '2026-10-05', 'Paraíso', 'huevo_roto', 1680),
  (date '2026-10-05', 'Paraíso', 'huevo_blando', 300),
  (date '2026-10-06', 'Paraíso', 'huevo_linea', 42120),
  (date '2026-10-06', 'Paraíso', 'huevo_semisucio', 750),
  (date '2026-10-06', 'Paraíso', 'huevo_sucio', 930),
  (date '2026-10-06', 'Paraíso', 'huevo_jumbo', 690),
  (date '2026-10-06', 'Paraíso', 'huevo_roto', 1860),
  (date '2026-10-06', 'Paraíso', 'huevo_blando', 540),
  (date '2026-10-07', 'Paraíso', 'huevo_linea', 27510),
  (date '2026-10-07', 'Paraíso', 'huevo_semisucio', 720),
  (date '2026-10-07', 'Paraíso', 'huevo_sucio', 900),
  (date '2026-10-07', 'Paraíso', 'huevo_jumbo', 540),
  (date '2026-10-07', 'Paraíso', 'huevo_roto', 1650),
  (date '2026-10-07', 'Paraíso', 'huevo_blando', 450),
  (date '2026-10-08', 'Paraíso', 'huevo_linea', 1650),
  (date '2026-10-08', 'Paraíso', 'huevo_semisucio', 720),
  (date '2026-10-08', 'Paraíso', 'huevo_sucio', 900),
  (date '2026-10-08', 'Paraíso', 'huevo_jumbo', 720),
  (date '2026-10-08', 'Paraíso', 'huevo_roto', 1890),
  (date '2026-10-08', 'Paraíso', 'huevo_blando', 360),
  (date '2026-10-09', 'Paraíso', 'huevo_linea', 49380),
  (date '2026-10-09', 'Paraíso', 'huevo_semisucio', 1500),
  (date '2026-10-09', 'Paraíso', 'huevo_sucio', 1740),
  (date '2026-10-09', 'Paraíso', 'huevo_jumbo', 870),
  (date '2026-10-09', 'Paraíso', 'huevo_roto', 1710),
  (date '2026-10-09', 'Paraíso', 'huevo_blando', 450),
  (date '2026-10-10', 'Paraíso', 'huevo_linea', 270),
  (date '2026-10-10', 'Paraíso', 'huevo_semisucio', 210),
  (date '2026-10-10', 'Paraíso', 'huevo_sucio', 270),
  (date '2026-10-10', 'Paraíso', 'huevo_jumbo', 90),
  (date '2026-10-10', 'Paraíso', 'huevo_roto', 300),
  (date '2026-10-10', 'Paraíso', 'huevo_blando', 150),
  (date '2026-10-11', 'Paraíso', 'huevo_linea', 26580),
  (date '2026-10-11', 'Paraíso', 'huevo_semisucio', 480),
  (date '2026-10-11', 'Paraíso', 'huevo_sucio', 1350),
  (date '2026-10-11', 'Paraíso', 'huevo_jumbo', 300),
  (date '2026-10-11', 'Paraíso', 'huevo_roto', 1830),
  (date '2026-10-11', 'Paraíso', 'huevo_blando', 450),
  (date '2026-10-12', 'Paraíso', 'huevo_linea', 26940),
  (date '2026-10-12', 'Paraíso', 'huevo_semisucio', 630),
  (date '2026-10-12', 'Paraíso', 'huevo_sucio', 1080),
  (date '2026-10-12', 'Paraíso', 'huevo_jumbo', 570),
  (date '2026-10-12', 'Paraíso', 'huevo_roto', 1710),
  (date '2026-10-12', 'Paraíso', 'huevo_blando', 360),
  (date '2026-10-13', 'Paraíso', 'huevo_linea', 27000),
  (date '2026-10-13', 'Paraíso', 'huevo_semisucio', 360),
  (date '2026-10-13', 'Paraíso', 'huevo_sucio', 870),
  (date '2026-10-13', 'Paraíso', 'huevo_jumbo', 360),
  (date '2026-10-13', 'Paraíso', 'huevo_roto', 1860),
  (date '2026-10-13', 'Paraíso', 'huevo_blando', 540),
  (date '2026-10-15', 'Paraíso', 'huevo_linea', 53640),
  (date '2026-10-15', 'Paraíso', 'huevo_semisucio', 810),
  (date '2026-10-15', 'Paraíso', 'huevo_sucio', 1620),
  (date '2026-10-15', 'Paraíso', 'huevo_jumbo', 570),
  (date '2026-10-15', 'Paraíso', 'huevo_roto', 3420),
  (date '2026-10-15', 'Paraíso', 'huevo_blando', 840),
  (date '2026-10-16', 'Paraíso', 'huevo_linea', 26670),
  (date '2026-10-16', 'Paraíso', 'huevo_semisucio', 360),
  (date '2026-10-16', 'Paraíso', 'huevo_sucio', 840),
  (date '2026-10-16', 'Paraíso', 'huevo_jumbo', 420),
  (date '2026-10-16', 'Paraíso', 'huevo_roto', 1590),
  (date '2026-10-16', 'Paraíso', 'huevo_blando', 420),
  (date '2026-10-17', 'Paraíso', 'huevo_linea', 26340),
  (date '2026-10-17', 'Paraíso', 'huevo_semisucio', 0),
  (date '2026-10-17', 'Paraíso', 'huevo_sucio', 210),
  (date '2026-10-17', 'Paraíso', 'huevo_jumbo', 870),
  (date '2026-10-17', 'Paraíso', 'huevo_roto', 660),
  (date '2026-10-17', 'Paraíso', 'huevo_blando', 1470),
  (date '2026-10-18', 'Paraíso', 'huevo_linea', 52980),
  (date '2026-10-18', 'Paraíso', 'huevo_semisucio', 480),
  (date '2026-10-18', 'Paraíso', 'huevo_sucio', 1620),
  (date '2026-10-18', 'Paraíso', 'huevo_jumbo', 900),
  (date '2026-10-18', 'Paraíso', 'huevo_roto', 2910),
  (date '2026-10-18', 'Paraíso', 'huevo_blando', 600),
  (date '2026-10-19', 'Paraíso', 'huevo_linea', 20940),
  (date '2026-10-19', 'Paraíso', 'huevo_semisucio', 450),
  (date '2026-10-19', 'Paraíso', 'huevo_sucio', 960),
  (date '2026-10-19', 'Paraíso', 'huevo_jumbo', 450),
  (date '2026-10-19', 'Paraíso', 'huevo_roto', 1590),
  (date '2026-10-19', 'Paraíso', 'huevo_blando', 540),
  (date '2026-10-20', 'Paraíso', 'huevo_linea', 26340),
  (date '2026-10-20', 'Paraíso', 'huevo_semisucio', 450),
  (date '2026-10-20', 'Paraíso', 'huevo_sucio', 1080),
  (date '2026-10-20', 'Paraíso', 'huevo_jumbo', 750),
  (date '2026-10-20', 'Paraíso', 'huevo_roto', 1650),
  (date '2026-10-20', 'Paraíso', 'huevo_blando', 420),
  (date '2026-10-21', 'Paraíso', 'huevo_linea', 13320),
  (date '2026-10-21', 'Paraíso', 'huevo_semisucio', 540),
  (date '2026-10-21', 'Paraíso', 'huevo_sucio', 810),
  (date '2026-10-21', 'Paraíso', 'huevo_jumbo', 630),
  (date '2026-10-21', 'Paraíso', 'huevo_roto', 1650),
  (date '2026-10-21', 'Paraíso', 'huevo_blando', 390),
  (date '2026-10-22', 'Paraíso', 'huevo_linea', 40410),
  (date '2026-10-22', 'Paraíso', 'huevo_semisucio', 270),
  (date '2026-10-22', 'Paraíso', 'huevo_sucio', 120),
  (date '2026-10-22', 'Paraíso', 'huevo_jumbo', 540),
  (date '2026-10-22', 'Paraíso', 'huevo_roto', 30),
  (date '2026-10-22', 'Paraíso', 'huevo_blando', 0),
  (date '2026-10-23', 'Paraíso', 'huevo_linea', 27180),
  (date '2026-10-23', 'Paraíso', 'huevo_semisucio', 750),
  (date '2026-10-23', 'Paraíso', 'huevo_sucio', 930),
  (date '2026-10-23', 'Paraíso', 'huevo_jumbo', 750),
  (date '2026-10-23', 'Paraíso', 'huevo_roto', 1320),
  (date '2026-10-23', 'Paraíso', 'huevo_blando', 270),
  (date '2026-10-24', 'Paraíso', 'huevo_linea', 27180),
  (date '2026-10-24', 'Paraíso', 'huevo_semisucio', 300),
  (date '2026-10-24', 'Paraíso', 'huevo_sucio', 1110),
  (date '2026-10-24', 'Paraíso', 'huevo_jumbo', 600),
  (date '2026-10-24', 'Paraíso', 'huevo_roto', 1560),
  (date '2026-10-24', 'Paraíso', 'huevo_blando', 570),
  (date '2026-10-25', 'Paraíso', 'huevo_linea', 54210),
  (date '2026-10-25', 'Paraíso', 'huevo_semisucio', 660),
  (date '2026-10-25', 'Paraíso', 'huevo_sucio', 1950),
  (date '2026-10-25', 'Paraíso', 'huevo_jumbo', 840),
  (date '2026-10-25', 'Paraíso', 'huevo_roto', 2820),
  (date '2026-10-25', 'Paraíso', 'huevo_blando', 840),
  (date '2026-10-26', 'Paraíso', 'huevo_linea', 22230),
  (date '2026-10-26', 'Paraíso', 'huevo_semisucio', 750),
  (date '2026-10-26', 'Paraíso', 'huevo_sucio', 930),
  (date '2026-10-26', 'Paraíso', 'huevo_jumbo', 720),
  (date '2026-10-26', 'Paraíso', 'huevo_roto', 1590),
  (date '2026-10-26', 'Paraíso', 'huevo_blando', 390),
  (date '2026-10-27', 'Paraíso', 'huevo_linea', 270),
  (date '2026-10-27', 'Paraíso', 'huevo_semisucio', 300),
  (date '2026-10-27', 'Paraíso', 'huevo_sucio', 300),
  (date '2026-10-27', 'Paraíso', 'huevo_jumbo', 630),
  (date '2026-10-27', 'Paraíso', 'huevo_roto', 240),
  (date '2026-10-27', 'Paraíso', 'huevo_blando', 270),
  (date '2026-10-28', 'Paraíso', 'huevo_linea', 270),
  (date '2026-10-28', 'Paraíso', 'huevo_semisucio', 0),
  (date '2026-10-28', 'Paraíso', 'huevo_sucio', 90),
  (date '2026-10-28', 'Paraíso', 'huevo_jumbo', 540),
  (date '2026-10-28', 'Paraíso', 'huevo_roto', 300),
  (date '2026-10-28', 'Paraíso', 'huevo_blando', 180),
  (date '2026-10-29', 'Paraíso', 'huevo_linea', 29130),
  (date '2026-10-29', 'Paraíso', 'huevo_semisucio', 360),
  (date '2026-10-29', 'Paraíso', 'huevo_sucio', 840),
  (date '2026-10-29', 'Paraíso', 'huevo_jumbo', 780),
  (date '2026-10-29', 'Paraíso', 'huevo_roto', 1350),
  (date '2026-10-29', 'Paraíso', 'huevo_blando', 510),
  (date '2026-10-30', 'Paraíso', 'huevo_linea', 0),
  (date '2026-10-30', 'Paraíso', 'huevo_semisucio', 240),
  (date '2026-10-30', 'Paraíso', 'huevo_sucio', 300),
  (date '2026-10-30', 'Paraíso', 'huevo_jumbo', 270),
  (date '2026-10-30', 'Paraíso', 'huevo_roto', 90),
  (date '2026-10-30', 'Paraíso', 'huevo_blando', 90),
  (date '2026-10-31', 'Paraíso', 'huevo_linea', 25800),
  (date '2026-10-31', 'Paraíso', 'huevo_semisucio', 750),
  (date '2026-10-31', 'Paraíso', 'huevo_sucio', 1200),
  (date '2026-10-31', 'Paraíso', 'huevo_jumbo', 540),
  (date '2026-10-31', 'Paraíso', 'huevo_roto', 1110),
  (date '2026-10-31', 'Paraíso', 'huevo_blando', 360),
  (date '2026-11-01', 'Paraíso', 'huevo_linea', 52380),
  (date '2026-11-01', 'Paraíso', 'huevo_semisucio', 1050),
  (date '2026-11-01', 'Paraíso', 'huevo_sucio', 2190),
  (date '2026-11-01', 'Paraíso', 'huevo_jumbo', 780),
  (date '2026-11-01', 'Paraíso', 'huevo_roto', 2070),
  (date '2026-11-01', 'Paraíso', 'huevo_blando', 630),
  (date '2026-11-02', 'Paraíso', 'huevo_linea', 78660),
  (date '2026-11-02', 'Paraíso', 'huevo_semisucio', 780),
  (date '2026-11-02', 'Paraíso', 'huevo_sucio', 870),
  (date '2026-11-02', 'Paraíso', 'huevo_jumbo', 570),
  (date '2026-11-02', 'Paraíso', 'huevo_roto', 990),
  (date '2026-11-02', 'Paraíso', 'huevo_blando', 510),
  (date '2026-11-03', 'Paraíso', 'huevo_linea', 86700),
  (date '2026-11-03', 'Paraíso', 'huevo_semisucio', 750),
  (date '2026-11-03', 'Paraíso', 'huevo_sucio', 1080),
  (date '2026-11-03', 'Paraíso', 'huevo_jumbo', 750),
  (date '2026-11-03', 'Paraíso', 'huevo_roto', 1290),
  (date '2026-11-03', 'Paraíso', 'huevo_blando', 390),
  (date '2026-11-04', 'Paraíso', 'huevo_linea', 112740),
  (date '2026-11-04', 'Paraíso', 'huevo_semisucio', 330),
  (date '2026-11-04', 'Paraíso', 'huevo_sucio', 1080),
  (date '2026-11-04', 'Paraíso', 'huevo_jumbo', 630),
  (date '2026-11-04', 'Paraíso', 'huevo_roto', 1260),
  (date '2026-11-04', 'Paraíso', 'huevo_blando', 330),
  (date '2026-11-05', 'Paraíso', 'huevo_linea', 67440),
  (date '2026-11-05', 'Paraíso', 'huevo_semisucio', 900),
  (date '2026-11-05', 'Paraíso', 'huevo_sucio', 1050),
  (date '2026-11-05', 'Paraíso', 'huevo_jumbo', 450),
  (date '2026-11-05', 'Paraíso', 'huevo_roto', 1230),
  (date '2026-11-05', 'Paraíso', 'huevo_blando', 630),
  (date '2026-11-06', 'Paraíso', 'huevo_linea', 28830),
  (date '2026-11-06', 'Paraíso', 'huevo_semisucio', 360),
  (date '2026-11-06', 'Paraíso', 'huevo_sucio', 1410),
  (date '2026-11-06', 'Paraíso', 'huevo_jumbo', 240),
  (date '2026-11-06', 'Paraíso', 'huevo_roto', 1290),
  (date '2026-11-06', 'Paraíso', 'huevo_blando', 510),
  (date '2026-11-07', 'Paraíso', 'huevo_linea', 26670),
  (date '2026-11-07', 'Paraíso', 'huevo_semisucio', 390),
  (date '2026-11-07', 'Paraíso', 'huevo_sucio', 1290),
  (date '2026-11-07', 'Paraíso', 'huevo_jumbo', 360),
  (date '2026-11-07', 'Paraíso', 'huevo_roto', 1470),
  (date '2026-11-07', 'Paraíso', 'huevo_blando', 390),
  (date '2026-11-08', 'Paraíso', 'huevo_linea', 52590),
  (date '2026-11-08', 'Paraíso', 'huevo_semisucio', 870),
  (date '2026-11-08', 'Paraíso', 'huevo_sucio', 2520),
  (date '2026-11-08', 'Paraíso', 'huevo_jumbo', 540),
  (date '2026-11-08', 'Paraíso', 'huevo_roto', 2520),
  (date '2026-11-08', 'Paraíso', 'huevo_blando', 600),
  (date '2026-11-10', 'Paraíso', 'huevo_linea', 26670),
  (date '2026-11-10', 'Paraíso', 'huevo_semisucio', 630),
  (date '2026-11-10', 'Paraíso', 'huevo_sucio', 990),
  (date '2026-11-10', 'Paraíso', 'huevo_jumbo', 270),
  (date '2026-11-10', 'Paraíso', 'huevo_roto', 1410),
  (date '2026-11-10', 'Paraíso', 'huevo_blando', 540),
  (date '2026-11-11', 'Paraíso', 'huevo_linea', 30),
  (date '2026-11-11', 'Paraíso', 'huevo_semisucio', 90),
  (date '2026-11-11', 'Paraíso', 'huevo_sucio', 330),
  (date '2026-11-11', 'Paraíso', 'huevo_jumbo', 90),
  (date '2026-11-11', 'Paraíso', 'huevo_roto', 270),
  (date '2026-11-11', 'Paraíso', 'huevo_blando', 2130),
  (date '2026-11-12', 'Paraíso', 'huevo_linea', 25590),
  (date '2026-11-12', 'Paraíso', 'huevo_semisucio', 570),
  (date '2026-11-12', 'Paraíso', 'huevo_sucio', 1350),
  (date '2026-11-12', 'Paraíso', 'huevo_jumbo', 270),
  (date '2026-11-12', 'Paraíso', 'huevo_roto', 1440),
  (date '2026-11-12', 'Paraíso', 'huevo_blando', 420),
  (date '2026-11-13', 'Paraíso', 'huevo_linea', 18750),
  (date '2026-11-13', 'Paraíso', 'huevo_semisucio', 570),
  (date '2026-11-13', 'Paraíso', 'huevo_sucio', 1290),
  (date '2026-11-13', 'Paraíso', 'huevo_jumbo', 420),
  (date '2026-11-13', 'Paraíso', 'huevo_roto', 1230),
  (date '2026-11-13', 'Paraíso', 'huevo_blando', 270),
  (date '2026-11-14', 'Paraíso', 'huevo_linea', 210),
  (date '2026-11-14', 'Paraíso', 'huevo_semisucio', 210),
  (date '2026-11-14', 'Paraíso', 'huevo_sucio', 120),
  (date '2026-11-14', 'Paraíso', 'huevo_jumbo', 210),
  (date '2026-11-14', 'Paraíso', 'huevo_roto', 180),
  (date '2026-11-14', 'Paraíso', 'huevo_blando', 210),
  (date '2026-11-15', 'Paraíso', 'huevo_linea', 26130),
  (date '2026-11-15', 'Paraíso', 'huevo_semisucio', 420),
  (date '2026-11-15', 'Paraíso', 'huevo_sucio', 1080),
  (date '2026-11-15', 'Paraíso', 'huevo_jumbo', 390),
  (date '2026-11-15', 'Paraíso', 'huevo_roto', 1260),
  (date '2026-11-15', 'Paraíso', 'huevo_blando', 450),
  (date '2026-11-16', 'Paraíso', 'huevo_linea', 52770),
  (date '2026-11-16', 'Paraíso', 'huevo_semisucio', 1020),
  (date '2026-11-16', 'Paraíso', 'huevo_sucio', 1980),
  (date '2026-11-16', 'Paraíso', 'huevo_jumbo', 540),
  (date '2026-11-16', 'Paraíso', 'huevo_roto', 2280),
  (date '2026-11-16', 'Paraíso', 'huevo_blando', 720),
  (date '2026-11-17', 'Paraíso', 'huevo_linea', 210),
  (date '2026-11-17', 'Paraíso', 'huevo_semisucio', 300),
  (date '2026-11-17', 'Paraíso', 'huevo_sucio', 450),
  (date '2026-11-17', 'Paraíso', 'huevo_jumbo', 420),
  (date '2026-11-17', 'Paraíso', 'huevo_roto', 150),
  (date '2026-11-17', 'Paraíso', 'huevo_blando', 300),
  (date '2026-11-18', 'Paraíso', 'huevo_linea', 26130),
  (date '2026-11-18', 'Paraíso', 'huevo_semisucio', 810),
  (date '2026-11-18', 'Paraíso', 'huevo_sucio', 750),
  (date '2026-11-18', 'Paraíso', 'huevo_jumbo', 570),
  (date '2026-11-18', 'Paraíso', 'huevo_roto', 1380),
  (date '2026-11-18', 'Paraíso', 'huevo_blando', 510),
  (date '2026-11-19', 'Paraíso', 'huevo_linea', 210),
  (date '2026-11-19', 'Paraíso', 'huevo_semisucio', 60),
  (date '2026-11-19', 'Paraíso', 'huevo_sucio', 150),
  (date '2026-11-19', 'Paraíso', 'huevo_jumbo', 390),
  (date '2026-11-19', 'Paraíso', 'huevo_roto', 0),
  (date '2026-11-19', 'Paraíso', 'huevo_blando', 60),
  (date '2026-11-20', 'Paraíso', 'huevo_linea', 26490),
  (date '2026-11-20', 'Paraíso', 'huevo_semisucio', 570),
  (date '2026-11-20', 'Paraíso', 'huevo_sucio', 1140),
  (date '2026-11-20', 'Paraíso', 'huevo_jumbo', 570),
  (date '2026-11-20', 'Paraíso', 'huevo_roto', 1260),
  (date '2026-11-20', 'Paraíso', 'huevo_blando', 330),
  (date '2026-11-21', 'Paraíso', 'huevo_linea', 26640),
  (date '2026-11-21', 'Paraíso', 'huevo_semisucio', 510),
  (date '2026-11-21', 'Paraíso', 'huevo_sucio', 1080),
  (date '2026-11-21', 'Paraíso', 'huevo_jumbo', 390),
  (date '2026-11-21', 'Paraíso', 'huevo_roto', 930),
  (date '2026-11-21', 'Paraíso', 'huevo_blando', 570),
  (date '2026-11-22', 'Paraíso', 'huevo_linea', 52560),
  (date '2026-11-22', 'Paraíso', 'huevo_semisucio', 870),
  (date '2026-11-22', 'Paraíso', 'huevo_sucio', 1980),
  (date '2026-11-22', 'Paraíso', 'huevo_jumbo', 630),
  (date '2026-11-22', 'Paraíso', 'huevo_roto', 1890),
  (date '2026-11-22', 'Paraíso', 'huevo_blando', 840),
  (date '2026-11-23', 'Paraíso', 'huevo_linea', 82440),
  (date '2026-11-23', 'Paraíso', 'huevo_semisucio', 750),
  (date '2026-11-23', 'Paraíso', 'huevo_sucio', 1140),
  (date '2026-11-23', 'Paraíso', 'huevo_jumbo', 450),
  (date '2026-11-23', 'Paraíso', 'huevo_roto', 1110),
  (date '2026-11-23', 'Paraíso', 'huevo_blando', 450),
  (date '2026-11-24', 'Paraíso', 'huevo_linea', 29160),
  (date '2026-11-24', 'Paraíso', 'huevo_semisucio', 570),
  (date '2026-11-24', 'Paraíso', 'huevo_sucio', 900),
  (date '2026-11-24', 'Paraíso', 'huevo_jumbo', 660),
  (date '2026-11-24', 'Paraíso', 'huevo_roto', 1110),
  (date '2026-11-24', 'Paraíso', 'huevo_blando', 330),
  (date '2026-11-25', 'Paraíso', 'huevo_linea', 28080),
  (date '2026-11-25', 'Paraíso', 'huevo_semisucio', 720),
  (date '2026-11-25', 'Paraíso', 'huevo_sucio', 960),
  (date '2026-11-25', 'Paraíso', 'huevo_jumbo', 450),
  (date '2026-11-25', 'Paraíso', 'huevo_roto', 900),
  (date '2026-11-25', 'Paraíso', 'huevo_blando', 570),
  (date '2026-11-26', 'Paraíso', 'huevo_linea', 7200),
  (date '2026-11-26', 'Paraíso', 'huevo_semisucio', 510),
  (date '2026-11-26', 'Paraíso', 'huevo_sucio', 1020),
  (date '2026-11-26', 'Paraíso', 'huevo_jumbo', 630),
  (date '2026-11-26', 'Paraíso', 'huevo_roto', 960),
  (date '2026-11-26', 'Paraíso', 'huevo_blando', 420),
  (date '2026-11-27', 'Paraíso', 'huevo_linea', 35280),
  (date '2026-11-27', 'Paraíso', 'huevo_semisucio', 930),
  (date '2026-11-27', 'Paraíso', 'huevo_sucio', 1890),
  (date '2026-11-27', 'Paraíso', 'huevo_jumbo', 840),
  (date '2026-11-27', 'Paraíso', 'huevo_roto', 1620),
  (date '2026-11-27', 'Paraíso', 'huevo_blando', 720),
  (date '2026-11-28', 'Paraíso', 'huevo_linea', 27720),
  (date '2026-11-28', 'Paraíso', 'huevo_semisucio', 480),
  (date '2026-11-28', 'Paraíso', 'huevo_sucio', 870),
  (date '2026-11-28', 'Paraíso', 'huevo_jumbo', 270),
  (date '2026-11-28', 'Paraíso', 'huevo_roto', 990),
  (date '2026-11-28', 'Paraíso', 'huevo_blando', 180),
  (date '2026-11-29', 'Paraíso', 'huevo_linea', 54720),
  (date '2026-11-29', 'Paraíso', 'huevo_semisucio', 1170),
  (date '2026-11-29', 'Paraíso', 'huevo_sucio', 1680),
  (date '2026-11-29', 'Paraíso', 'huevo_jumbo', 450),
  (date '2026-11-29', 'Paraíso', 'huevo_roto', 1830),
  (date '2026-11-29', 'Paraíso', 'huevo_blando', 390),
  (date '2026-11-30', 'Paraíso', 'huevo_linea', 59760),
  (date '2026-11-30', 'Paraíso', 'huevo_semisucio', 270),
  (date '2026-11-30', 'Paraíso', 'huevo_sucio', 240),
  (date '2026-11-30', 'Paraíso', 'huevo_jumbo', 270),
  (date '2026-11-30', 'Paraíso', 'huevo_roto', 150),
  (date '2026-11-30', 'Paraíso', 'huevo_blando', 210),
  (date '2026-12-01', 'Paraíso', 'huevo_linea', 0),
  (date '2026-12-01', 'Paraíso', 'huevo_semisucio', 120),
  (date '2026-12-01', 'Paraíso', 'huevo_sucio', 300),
  (date '2026-12-01', 'Paraíso', 'huevo_jumbo', 120),
  (date '2026-12-01', 'Paraíso', 'huevo_roto', 240),
  (date '2026-12-01', 'Paraíso', 'huevo_blando', 120),
  (date '2026-12-02', 'Paraíso', 'huevo_linea', 42840),
  (date '2026-12-02', 'Paraíso', 'huevo_semisucio', 540),
  (date '2026-12-02', 'Paraíso', 'huevo_sucio', 1080),
  (date '2026-12-02', 'Paraíso', 'huevo_jumbo', 330),
  (date '2026-12-02', 'Paraíso', 'huevo_roto', 960),
  (date '2026-12-02', 'Paraíso', 'huevo_blando', 390),
  (date '2026-12-03', 'Paraíso', 'huevo_linea', 0),
  (date '2026-12-03', 'Paraíso', 'huevo_semisucio', 300),
  (date '2026-12-03', 'Paraíso', 'huevo_sucio', 60),
  (date '2026-12-03', 'Paraíso', 'huevo_jumbo', 120),
  (date '2026-12-03', 'Paraíso', 'huevo_roto', 0),
  (date '2026-12-03', 'Paraíso', 'huevo_blando', 210),
  (date '2026-12-05', 'Paraíso', 'huevo_linea', 26640),
  (date '2026-12-05', 'Paraíso', 'huevo_semisucio', 360),
  (date '2026-12-05', 'Paraíso', 'huevo_sucio', 990),
  (date '2026-12-05', 'Paraíso', 'huevo_jumbo', 510),
  (date '2026-12-05', 'Paraíso', 'huevo_roto', 870),
  (date '2026-12-05', 'Paraíso', 'huevo_blando', 450),
  (date '2026-12-06', 'Paraíso', 'huevo_linea', 52920),
  (date '2026-12-06', 'Paraíso', 'huevo_semisucio', 930),
  (date '2026-12-06', 'Paraíso', 'huevo_sucio', 1680),
  (date '2026-12-06', 'Paraíso', 'huevo_jumbo', 600),
  (date '2026-12-06', 'Paraíso', 'huevo_roto', 1650),
  (date '2026-12-06', 'Paraíso', 'huevo_blando', 630),
  (date '2026-10-01', 'Princesita', 'huevo_linea', 93300),
  (date '2026-10-01', 'Princesita', 'huevo_semisucio', 1890),
  (date '2026-10-01', 'Princesita', 'huevo_sucio', 1920),
  (date '2026-10-01', 'Princesita', 'huevo_jumbo', 840),
  (date '2026-10-01', 'Princesita', 'huevo_roto', 2880),
  (date '2026-10-01', 'Princesita', 'huevo_blando', 420),
  (date '2026-10-03', 'Princesita', 'huevo_linea', 1320),
  (date '2026-10-03', 'Princesita', 'huevo_semisucio', 0),
  (date '2026-10-03', 'Princesita', 'huevo_sucio', 330),
  (date '2026-10-03', 'Princesita', 'huevo_jumbo', 60),
  (date '2026-10-03', 'Princesita', 'huevo_roto', 3150),
  (date '2026-10-03', 'Princesita', 'huevo_blando', 1140),
  (date '2026-10-04', 'Princesita', 'huevo_linea', 46050),
  (date '2026-10-04', 'Princesita', 'huevo_semisucio', 2040),
  (date '2026-10-04', 'Princesita', 'huevo_sucio', 1890),
  (date '2026-10-04', 'Princesita', 'huevo_jumbo', 510),
  (date '2026-10-04', 'Princesita', 'huevo_roto', 4470),
  (date '2026-10-04', 'Princesita', 'huevo_blando', 1500),
  (date '2026-10-05', 'Princesita', 'huevo_linea', 12720),
  (date '2026-10-05', 'Princesita', 'huevo_semisucio', 2160),
  (date '2026-10-05', 'Princesita', 'huevo_sucio', 2070),
  (date '2026-10-05', 'Princesita', 'huevo_jumbo', 690),
  (date '2026-10-05', 'Princesita', 'huevo_roto', 2430),
  (date '2026-10-05', 'Princesita', 'huevo_blando', 1620),
  (date '2026-10-06', 'Princesita', 'huevo_linea', 450),
  (date '2026-10-06', 'Princesita', 'huevo_semisucio', 330),
  (date '2026-10-06', 'Princesita', 'huevo_sucio', 60),
  (date '2026-10-06', 'Princesita', 'huevo_jumbo', 60),
  (date '2026-10-06', 'Princesita', 'huevo_roto', 0),
  (date '2026-10-06', 'Princesita', 'huevo_blando', 420),
  (date '2026-10-07', 'Princesita', 'huevo_linea', 3360),
  (date '2026-10-07', 'Princesita', 'huevo_semisucio', 1740),
  (date '2026-10-07', 'Princesita', 'huevo_sucio', 1800),
  (date '2026-10-07', 'Princesita', 'huevo_jumbo', 540),
  (date '2026-10-07', 'Princesita', 'huevo_roto', 1560),
  (date '2026-10-07', 'Princesita', 'huevo_blando', 870),
  (date '2026-10-08', 'Princesita', 'huevo_linea', 2460),
  (date '2026-10-08', 'Princesita', 'huevo_semisucio', 3300),
  (date '2026-10-08', 'Princesita', 'huevo_sucio', 3420),
  (date '2026-10-08', 'Princesita', 'huevo_jumbo', 1020),
  (date '2026-10-08', 'Princesita', 'huevo_roto', 3060),
  (date '2026-10-08', 'Princesita', 'huevo_blando', 1350),
  (date '2026-10-10', 'Princesita', 'huevo_linea', 3180),
  (date '2026-10-10', 'Princesita', 'huevo_semisucio', 1710),
  (date '2026-10-10', 'Princesita', 'huevo_sucio', 1680),
  (date '2026-10-10', 'Princesita', 'huevo_jumbo', 300),
  (date '2026-10-10', 'Princesita', 'huevo_roto', 3240),
  (date '2026-10-10', 'Princesita', 'huevo_blando', 480),
  (date '2026-10-11', 'Princesita', 'huevo_linea', 48180),
  (date '2026-10-11', 'Princesita', 'huevo_semisucio', 3660),
  (date '2026-10-11', 'Princesita', 'huevo_sucio', 3420),
  (date '2026-10-11', 'Princesita', 'huevo_jumbo', 780),
  (date '2026-10-11', 'Princesita', 'huevo_roto', 4680),
  (date '2026-10-11', 'Princesita', 'huevo_blando', 840),
  (date '2026-10-12', 'Princesita', 'huevo_linea', 39480),
  (date '2026-10-12', 'Princesita', 'huevo_semisucio', 2460),
  (date '2026-10-12', 'Princesita', 'huevo_sucio', 1950),
  (date '2026-10-12', 'Princesita', 'huevo_jumbo', 600),
  (date '2026-10-12', 'Princesita', 'huevo_roto', 1350),
  (date '2026-10-12', 'Princesita', 'huevo_blando', 450),
  (date '2026-10-13', 'Princesita', 'huevo_linea', 29400),
  (date '2026-10-13', 'Princesita', 'huevo_semisucio', 2100),
  (date '2026-10-13', 'Princesita', 'huevo_sucio', 1680),
  (date '2026-10-13', 'Princesita', 'huevo_jumbo', 780),
  (date '2026-10-13', 'Princesita', 'huevo_roto', 2520),
  (date '2026-10-13', 'Princesita', 'huevo_blando', 870),
  (date '2026-10-14', 'Princesita', 'huevo_linea', 3660),
  (date '2026-10-14', 'Princesita', 'huevo_semisucio', 1920),
  (date '2026-10-14', 'Princesita', 'huevo_sucio', 2040),
  (date '2026-10-14', 'Princesita', 'huevo_jumbo', 720),
  (date '2026-10-14', 'Princesita', 'huevo_roto', 1230),
  (date '2026-10-14', 'Princesita', 'huevo_blando', 480),
  (date '2026-10-15', 'Princesita', 'huevo_linea', 48990),
  (date '2026-10-15', 'Princesita', 'huevo_semisucio', 3810),
  (date '2026-10-15', 'Princesita', 'huevo_sucio', 3780),
  (date '2026-10-15', 'Princesita', 'huevo_jumbo', 1290),
  (date '2026-10-15', 'Princesita', 'huevo_roto', 2880),
  (date '2026-10-15', 'Princesita', 'huevo_blando', 990),
  (date '2026-10-16', 'Princesita', 'huevo_linea', 70920),
  (date '2026-10-16', 'Princesita', 'huevo_semisucio', 1950),
  (date '2026-10-16', 'Princesita', 'huevo_sucio', 1650),
  (date '2026-10-16', 'Princesita', 'huevo_jumbo', 810),
  (date '2026-10-16', 'Princesita', 'huevo_roto', 1860),
  (date '2026-10-16', 'Princesita', 'huevo_blando', 390),
  (date '2026-10-17', 'Princesita', 'huevo_linea', 1860),
  (date '2026-10-17', 'Princesita', 'huevo_semisucio', 1350),
  (date '2026-10-17', 'Princesita', 'huevo_sucio', 1530),
  (date '2026-10-17', 'Princesita', 'huevo_jumbo', 390),
  (date '2026-10-17', 'Princesita', 'huevo_roto', 3270),
  (date '2026-10-17', 'Princesita', 'huevo_blando', 1020),
  (date '2026-10-18', 'Princesita', 'huevo_linea', 47100),
  (date '2026-10-18', 'Princesita', 'huevo_semisucio', 2550),
  (date '2026-10-18', 'Princesita', 'huevo_sucio', 3030),
  (date '2026-10-18', 'Princesita', 'huevo_jumbo', 1020),
  (date '2026-10-18', 'Princesita', 'huevo_roto', 4380),
  (date '2026-10-18', 'Princesita', 'huevo_blando', 1500),
  (date '2026-10-19', 'Princesita', 'huevo_linea', 38010),
  (date '2026-10-19', 'Princesita', 'huevo_semisucio', 1170),
  (date '2026-10-19', 'Princesita', 'huevo_sucio', 1710),
  (date '2026-10-19', 'Princesita', 'huevo_jumbo', 930),
  (date '2026-10-19', 'Princesita', 'huevo_roto', 1260),
  (date '2026-10-19', 'Princesita', 'huevo_blando', 540),
  (date '2026-10-20', 'Princesita', 'huevo_linea', 5250),
  (date '2026-10-20', 'Princesita', 'huevo_semisucio', 1500),
  (date '2026-10-20', 'Princesita', 'huevo_sucio', 1590),
  (date '2026-10-20', 'Princesita', 'huevo_jumbo', 930),
  (date '2026-10-20', 'Princesita', 'huevo_roto', 2790),
  (date '2026-10-20', 'Princesita', 'huevo_blando', 990),
  (date '2026-10-21', 'Princesita', 'huevo_linea', 3030),
  (date '2026-10-21', 'Princesita', 'huevo_semisucio', 1320),
  (date '2026-10-21', 'Princesita', 'huevo_sucio', 1530),
  (date '2026-10-21', 'Princesita', 'huevo_jumbo', 780),
  (date '2026-10-21', 'Princesita', 'huevo_roto', 1680),
  (date '2026-10-21', 'Princesita', 'huevo_blando', 510),
  (date '2026-10-22', 'Princesita', 'huevo_linea', 47490),
  (date '2026-10-22', 'Princesita', 'huevo_semisucio', 180),
  (date '2026-10-22', 'Princesita', 'huevo_sucio', 270),
  (date '2026-10-22', 'Princesita', 'huevo_jumbo', 240),
  (date '2026-10-22', 'Princesita', 'huevo_roto', 6120),
  (date '2026-10-22', 'Princesita', 'huevo_blando', 1050),
  (date '2026-10-23', 'Princesita', 'huevo_linea', 6780),
  (date '2026-10-23', 'Princesita', 'huevo_semisucio', 1320),
  (date '2026-10-23', 'Princesita', 'huevo_sucio', 1950),
  (date '2026-10-23', 'Princesita', 'huevo_jumbo', 720),
  (date '2026-10-23', 'Princesita', 'huevo_roto', 3990),
  (date '2026-10-23', 'Princesita', 'huevo_blando', 450),
  (date '2026-10-24', 'Princesita', 'huevo_linea', 180),
  (date '2026-10-24', 'Princesita', 'huevo_semisucio', 1830),
  (date '2026-10-24', 'Princesita', 'huevo_sucio', 1500),
  (date '2026-10-24', 'Princesita', 'huevo_jumbo', 630),
  (date '2026-10-24', 'Princesita', 'huevo_roto', 1680),
  (date '2026-10-24', 'Princesita', 'huevo_blando', 1110),
  (date '2026-10-25', 'Princesita', 'huevo_linea', 41940),
  (date '2026-10-25', 'Princesita', 'huevo_semisucio', 2940),
  (date '2026-10-25', 'Princesita', 'huevo_sucio', 2970),
  (date '2026-10-25', 'Princesita', 'huevo_jumbo', 1500),
  (date '2026-10-25', 'Princesita', 'huevo_roto', 3000),
  (date '2026-10-25', 'Princesita', 'huevo_blando', 1530),
  (date '2026-10-26', 'Princesita', 'huevo_linea', 10740),
  (date '2026-10-26', 'Princesita', 'huevo_semisucio', 1890),
  (date '2026-10-26', 'Princesita', 'huevo_sucio', 1980),
  (date '2026-10-26', 'Princesita', 'huevo_jumbo', 780),
  (date '2026-10-26', 'Princesita', 'huevo_roto', 1860),
  (date '2026-10-26', 'Princesita', 'huevo_blando', 480),
  (date '2026-10-27', 'Princesita', 'huevo_linea', 30),
  (date '2026-10-27', 'Princesita', 'huevo_semisucio', 270),
  (date '2026-10-27', 'Princesita', 'huevo_sucio', 300),
  (date '2026-10-27', 'Princesita', 'huevo_jumbo', 270),
  (date '2026-10-27', 'Princesita', 'huevo_roto', 1440),
  (date '2026-10-27', 'Princesita', 'huevo_blando', 990),
  (date '2026-10-28', 'Princesita', 'huevo_linea', 4890),
  (date '2026-10-28', 'Princesita', 'huevo_semisucio', 90),
  (date '2026-10-28', 'Princesita', 'huevo_sucio', 30),
  (date '2026-10-28', 'Princesita', 'huevo_jumbo', 210),
  (date '2026-10-28', 'Princesita', 'huevo_roto', 3210),
  (date '2026-10-28', 'Princesita', 'huevo_blando', 450),
  (date '2026-10-29', 'Princesita', 'huevo_linea', 46230),
  (date '2026-10-29', 'Princesita', 'huevo_semisucio', 2340),
  (date '2026-10-29', 'Princesita', 'huevo_sucio', 2130),
  (date '2026-10-29', 'Princesita', 'huevo_jumbo', 600),
  (date '2026-10-29', 'Princesita', 'huevo_roto', 1800),
  (date '2026-10-29', 'Princesita', 'huevo_blando', 540),
  (date '2026-10-30', 'Princesita', 'huevo_linea', 2580),
  (date '2026-10-30', 'Princesita', 'huevo_semisucio', 2040),
  (date '2026-10-30', 'Princesita', 'huevo_sucio', 3000),
  (date '2026-10-30', 'Princesita', 'huevo_jumbo', 870),
  (date '2026-10-30', 'Princesita', 'huevo_roto', 1650),
  (date '2026-10-30', 'Princesita', 'huevo_blando', 450),
  (date '2026-10-31', 'Princesita', 'huevo_linea', 43050),
  (date '2026-10-31', 'Princesita', 'huevo_semisucio', 2100),
  (date '2026-10-31', 'Princesita', 'huevo_sucio', 1980),
  (date '2026-10-31', 'Princesita', 'huevo_jumbo', 570),
  (date '2026-10-31', 'Princesita', 'huevo_roto', 3600),
  (date '2026-10-31', 'Princesita', 'huevo_blando', 480),
  (date '2026-11-01', 'Princesita', 'huevo_linea', 84600),
  (date '2026-11-01', 'Princesita', 'huevo_semisucio', 3870),
  (date '2026-11-01', 'Princesita', 'huevo_sucio', 4020),
  (date '2026-11-01', 'Princesita', 'huevo_jumbo', 1380),
  (date '2026-11-01', 'Princesita', 'huevo_roto', 5460),
  (date '2026-11-01', 'Princesita', 'huevo_blando', 900),
  (date '2026-11-02', 'Princesita', 'huevo_linea', 126150),
  (date '2026-11-02', 'Princesita', 'huevo_semisucio', 1980),
  (date '2026-11-02', 'Princesita', 'huevo_sucio', 2010),
  (date '2026-11-02', 'Princesita', 'huevo_jumbo', 990),
  (date '2026-11-02', 'Princesita', 'huevo_roto', 1650),
  (date '2026-11-02', 'Princesita', 'huevo_blando', 420),
  (date '2026-11-03', 'Princesita', 'huevo_linea', 94590),
  (date '2026-11-03', 'Princesita', 'huevo_semisucio', 3240),
  (date '2026-11-03', 'Princesita', 'huevo_sucio', 2520),
  (date '2026-11-03', 'Princesita', 'huevo_jumbo', 870),
  (date '2026-11-03', 'Princesita', 'huevo_roto', 3420),
  (date '2026-11-03', 'Princesita', 'huevo_blando', 540),
  (date '2026-11-04', 'Princesita', 'huevo_linea', 135330),
  (date '2026-11-04', 'Princesita', 'huevo_semisucio', 2010),
  (date '2026-11-04', 'Princesita', 'huevo_sucio', 2130),
  (date '2026-11-04', 'Princesita', 'huevo_jumbo', 2160),
  (date '2026-11-04', 'Princesita', 'huevo_roto', 3420),
  (date '2026-11-04', 'Princesita', 'huevo_blando', 510),
  (date '2026-11-05', 'Princesita', 'huevo_linea', 51150),
  (date '2026-11-05', 'Princesita', 'huevo_semisucio', 1890),
  (date '2026-11-05', 'Princesita', 'huevo_sucio', 2220),
  (date '2026-11-05', 'Princesita', 'huevo_jumbo', 840),
  (date '2026-11-05', 'Princesita', 'huevo_roto', 3660),
  (date '2026-11-05', 'Princesita', 'huevo_blando', 570),
  (date '2026-11-06', 'Princesita', 'huevo_linea', 32610),
  (date '2026-11-06', 'Princesita', 'huevo_semisucio', 1530),
  (date '2026-11-06', 'Princesita', 'huevo_sucio', 2040),
  (date '2026-11-06', 'Princesita', 'huevo_jumbo', 2040),
  (date '2026-11-06', 'Princesita', 'huevo_roto', 3660),
  (date '2026-11-06', 'Princesita', 'huevo_blando', 570),
  (date '2026-11-07', 'Princesita', 'huevo_linea', 60),
  (date '2026-11-07', 'Princesita', 'huevo_semisucio', 150),
  (date '2026-11-07', 'Princesita', 'huevo_sucio', 150),
  (date '2026-11-07', 'Princesita', 'huevo_jumbo', 660),
  (date '2026-11-07', 'Princesita', 'huevo_roto', 3930),
  (date '2026-11-07', 'Princesita', 'huevo_blando', 570),
  (date '2026-11-08', 'Princesita', 'huevo_linea', 42210),
  (date '2026-11-08', 'Princesita', 'huevo_semisucio', 4200),
  (date '2026-11-08', 'Princesita', 'huevo_sucio', 3720),
  (date '2026-11-08', 'Princesita', 'huevo_jumbo', 1350),
  (date '2026-11-08', 'Princesita', 'huevo_roto', 5670),
  (date '2026-11-08', 'Princesita', 'huevo_blando', 1110),
  (date '2026-11-09', 'Princesita', 'huevo_linea', 38730),
  (date '2026-11-09', 'Princesita', 'huevo_semisucio', 2130),
  (date '2026-11-09', 'Princesita', 'huevo_sucio', 2010),
  (date '2026-11-09', 'Princesita', 'huevo_jumbo', 930),
  (date '2026-11-09', 'Princesita', 'huevo_roto', 1800),
  (date '2026-11-09', 'Princesita', 'huevo_blando', 480),
  (date '2026-11-10', 'Princesita', 'huevo_linea', 40710),
  (date '2026-11-10', 'Princesita', 'huevo_semisucio', 2370),
  (date '2026-11-10', 'Princesita', 'huevo_sucio', 2040),
  (date '2026-11-10', 'Princesita', 'huevo_jumbo', 870),
  (date '2026-11-10', 'Princesita', 'huevo_roto', 3540),
  (date '2026-11-10', 'Princesita', 'huevo_blando', 510),
  (date '2026-11-11', 'Princesita', 'huevo_linea', 150),
  (date '2026-11-11', 'Princesita', 'huevo_semisucio', 300),
  (date '2026-11-11', 'Princesita', 'huevo_sucio', 210),
  (date '2026-11-11', 'Princesita', 'huevo_jumbo', 300),
  (date '2026-11-11', 'Princesita', 'huevo_roto', 2490),
  (date '2026-11-11', 'Princesita', 'huevo_blando', 1080),
  (date '2026-11-12', 'Princesita', 'huevo_linea', 40380),
  (date '2026-11-12', 'Princesita', 'huevo_semisucio', 2460),
  (date '2026-11-12', 'Princesita', 'huevo_sucio', 2160),
  (date '2026-11-12', 'Princesita', 'huevo_jumbo', 1080),
  (date '2026-11-12', 'Princesita', 'huevo_roto', 4680),
  (date '2026-11-12', 'Princesita', 'huevo_blando', 600),
  (date '2026-11-13', 'Princesita', 'huevo_linea', 27870),
  (date '2026-11-13', 'Princesita', 'huevo_semisucio', 3000),
  (date '2026-11-13', 'Princesita', 'huevo_sucio', 2610),
  (date '2026-11-13', 'Princesita', 'huevo_jumbo', 420),
  (date '2026-11-13', 'Princesita', 'huevo_roto', 2040),
  (date '2026-11-13', 'Princesita', 'huevo_blando', 570),
  (date '2026-11-14', 'Princesita', 'huevo_linea', 3810),
  (date '2026-11-14', 'Princesita', 'huevo_semisucio', 1920),
  (date '2026-11-14', 'Princesita', 'huevo_sucio', 1710),
  (date '2026-11-14', 'Princesita', 'huevo_jumbo', 480),
  (date '2026-11-14', 'Princesita', 'huevo_roto', 4170),
  (date '2026-11-14', 'Princesita', 'huevo_blando', 660),
  (date '2026-11-15', 'Princesita', 'huevo_linea', 45900),
  (date '2026-11-15', 'Princesita', 'huevo_semisucio', 3300),
  (date '2026-11-15', 'Princesita', 'huevo_sucio', 3210),
  (date '2026-11-15', 'Princesita', 'huevo_jumbo', 1230),
  (date '2026-11-15', 'Princesita', 'huevo_roto', 5520),
  (date '2026-11-15', 'Princesita', 'huevo_blando', 1110),
  (date '2026-11-17', 'Princesita', 'huevo_linea', 5310),
  (date '2026-11-17', 'Princesita', 'huevo_semisucio', 2250),
  (date '2026-11-17', 'Princesita', 'huevo_sucio', 1770),
  (date '2026-11-17', 'Princesita', 'huevo_jumbo', 840),
  (date '2026-11-17', 'Princesita', 'huevo_roto', 240),
  (date '2026-11-17', 'Princesita', 'huevo_blando', 600),
  (date '2026-11-18', 'Princesita', 'huevo_linea', 45030),
  (date '2026-11-18', 'Princesita', 'huevo_semisucio', 3930),
  (date '2026-11-18', 'Princesita', 'huevo_sucio', 3540),
  (date '2026-11-18', 'Princesita', 'huevo_jumbo', 1470),
  (date '2026-11-18', 'Princesita', 'huevo_roto', 4530),
  (date '2026-11-18', 'Princesita', 'huevo_blando', 630),
  (date '2026-11-19', 'Princesita', 'huevo_linea', 3750),
  (date '2026-11-19', 'Princesita', 'huevo_semisucio', 120),
  (date '2026-11-19', 'Princesita', 'huevo_sucio', 150),
  (date '2026-11-19', 'Princesita', 'huevo_jumbo', 90),
  (date '2026-11-19', 'Princesita', 'huevo_roto', 2310),
  (date '2026-11-19', 'Princesita', 'huevo_blando', 60),
  (date '2026-11-20', 'Princesita', 'huevo_linea', 38100),
  (date '2026-11-20', 'Princesita', 'huevo_semisucio', 1920),
  (date '2026-11-20', 'Princesita', 'huevo_sucio', 2250),
  (date '2026-11-20', 'Princesita', 'huevo_jumbo', 840),
  (date '2026-11-20', 'Princesita', 'huevo_roto', 2040),
  (date '2026-11-20', 'Princesita', 'huevo_blando', 570),
  (date '2026-11-21', 'Princesita', 'huevo_linea', 48930),
  (date '2026-11-21', 'Princesita', 'huevo_semisucio', 2160),
  (date '2026-11-21', 'Princesita', 'huevo_sucio', 1890),
  (date '2026-11-21', 'Princesita', 'huevo_jumbo', 750),
  (date '2026-11-21', 'Princesita', 'huevo_roto', 4320),
  (date '2026-11-21', 'Princesita', 'huevo_blando', 690),
  (date '2026-11-22', 'Princesita', 'huevo_linea', 88920),
  (date '2026-11-22', 'Princesita', 'huevo_semisucio', 3840),
  (date '2026-11-22', 'Princesita', 'huevo_sucio', 3930),
  (date '2026-11-22', 'Princesita', 'huevo_jumbo', 1590),
  (date '2026-11-22', 'Princesita', 'huevo_roto', 6390),
  (date '2026-11-22', 'Princesita', 'huevo_blando', 1230),
  (date '2026-11-23', 'Princesita', 'huevo_linea', 130710),
  (date '2026-11-23', 'Princesita', 'huevo_semisucio', 1920),
  (date '2026-11-23', 'Princesita', 'huevo_sucio', 2040),
  (date '2026-11-23', 'Princesita', 'huevo_jumbo', 1020),
  (date '2026-11-23', 'Princesita', 'huevo_roto', 1920),
  (date '2026-11-23', 'Princesita', 'huevo_blando', 510),
  (date '2026-11-24', 'Princesita', 'huevo_linea', 53040),
  (date '2026-11-24', 'Princesita', 'huevo_semisucio', 1740),
  (date '2026-11-24', 'Princesita', 'huevo_sucio', 1800),
  (date '2026-11-24', 'Princesita', 'huevo_jumbo', 1080),
  (date '2026-11-24', 'Princesita', 'huevo_roto', 3810),
  (date '2026-11-24', 'Princesita', 'huevo_blando', 1080),
  (date '2026-11-25', 'Princesita', 'huevo_linea', 93570),
  (date '2026-11-25', 'Princesita', 'huevo_semisucio', 1590),
  (date '2026-11-25', 'Princesita', 'huevo_sucio', 1500),
  (date '2026-11-25', 'Princesita', 'huevo_jumbo', 750),
  (date '2026-11-25', 'Princesita', 'huevo_roto', 2250),
  (date '2026-11-25', 'Princesita', 'huevo_blando', 630),
  (date '2026-11-26', 'Princesita', 'huevo_linea', 61470),
  (date '2026-11-26', 'Princesita', 'huevo_semisucio', 1140),
  (date '2026-11-26', 'Princesita', 'huevo_sucio', 1560),
  (date '2026-11-26', 'Princesita', 'huevo_jumbo', 750),
  (date '2026-11-26', 'Princesita', 'huevo_roto', 3990),
  (date '2026-11-26', 'Princesita', 'huevo_blando', 1230),
  (date '2026-11-27', 'Princesita', 'huevo_linea', 35730),
  (date '2026-11-27', 'Princesita', 'huevo_semisucio', 2850),
  (date '2026-11-27', 'Princesita', 'huevo_sucio', 3120),
  (date '2026-11-27', 'Princesita', 'huevo_jumbo', 1500),
  (date '2026-11-27', 'Princesita', 'huevo_roto', 1770),
  (date '2026-11-27', 'Princesita', 'huevo_blando', 540),
  (date '2026-11-28', 'Princesita', 'huevo_linea', 33630),
  (date '2026-11-28', 'Princesita', 'huevo_semisucio', 1950),
  (date '2026-11-28', 'Princesita', 'huevo_sucio', 1410),
  (date '2026-11-28', 'Princesita', 'huevo_jumbo', 720),
  (date '2026-11-28', 'Princesita', 'huevo_roto', 3600),
  (date '2026-11-28', 'Princesita', 'huevo_blando', 1170),
  (date '2026-11-29', 'Princesita', 'huevo_linea', 70050),
  (date '2026-11-29', 'Princesita', 'huevo_semisucio', 3510),
  (date '2026-11-29', 'Princesita', 'huevo_sucio', 2820),
  (date '2026-11-29', 'Princesita', 'huevo_jumbo', 1500),
  (date '2026-11-29', 'Princesita', 'huevo_roto', 5100),
  (date '2026-11-29', 'Princesita', 'huevo_blando', 1770),
  (date '2026-11-30', 'Princesita', 'huevo_linea', 5640),
  (date '2026-11-30', 'Princesita', 'huevo_semisucio', 4620),
  (date '2026-11-30', 'Princesita', 'huevo_sucio', 3990),
  (date '2026-11-30', 'Princesita', 'huevo_jumbo', 2490),
  (date '2026-11-30', 'Princesita', 'huevo_roto', 1380),
  (date '2026-11-30', 'Princesita', 'huevo_blando', 630),
  (date '2026-12-01', 'Princesita', 'huevo_linea', 5970),
  (date '2026-12-01', 'Princesita', 'huevo_semisucio', 180),
  (date '2026-12-01', 'Princesita', 'huevo_sucio', 210),
  (date '2026-12-01', 'Princesita', 'huevo_jumbo', 300),
  (date '2026-12-01', 'Princesita', 'huevo_roto', 1950),
  (date '2026-12-01', 'Princesita', 'huevo_blando', 1230),
  (date '2026-12-02', 'Princesita', 'huevo_linea', 41280),
  (date '2026-12-02', 'Princesita', 'huevo_semisucio', 1350),
  (date '2026-12-02', 'Princesita', 'huevo_sucio', 1620),
  (date '2026-12-02', 'Princesita', 'huevo_jumbo', 990),
  (date '2026-12-02', 'Princesita', 'huevo_roto', 1140),
  (date '2026-12-02', 'Princesita', 'huevo_blando', 510),
  (date '2026-12-03', 'Princesita', 'huevo_linea', 6360),
  (date '2026-12-03', 'Princesita', 'huevo_semisucio', 1680),
  (date '2026-12-03', 'Princesita', 'huevo_sucio', 2040),
  (date '2026-12-03', 'Princesita', 'huevo_jumbo', 1080),
  (date '2026-12-03', 'Princesita', 'huevo_roto', 1680),
  (date '2026-12-03', 'Princesita', 'huevo_blando', 1170),
  (date '2026-12-05', 'Princesita', 'huevo_linea', 32730),
  (date '2026-12-05', 'Princesita', 'huevo_semisucio', 1980),
  (date '2026-12-05', 'Princesita', 'huevo_sucio', 1500),
  (date '2026-12-05', 'Princesita', 'huevo_jumbo', 720),
  (date '2026-12-05', 'Princesita', 'huevo_roto', 4440),
  (date '2026-12-05', 'Princesita', 'huevo_blando', 690),
  (date '2026-12-06', 'Princesita', 'huevo_linea', 69330),
  (date '2026-12-06', 'Princesita', 'huevo_semisucio', 3750),
  (date '2026-12-06', 'Princesita', 'huevo_sucio', 2970),
  (date '2026-12-06', 'Princesita', 'huevo_jumbo', 1710),
  (date '2026-12-06', 'Princesita', 'huevo_roto', 6360),
  (date '2026-12-06', 'Princesita', 'huevo_blando', 1320)
)
insert into bodega_huevo_conteos (fecha, granja_id, calidad, piezas, notas)
select d.fecha, g.id, d.calidad, d.piezas, 'Reporte del chat' from datos d join granjas g on g.nombre = d.granja
on conflict (fecha, granja_id, calidad) do update set piezas = excluded.piezas where bodega_huevo_conteos.capturado_por is null;

-- >>>>>>>>>> datos/0007_pesos_estandar_aves.sql
-- Generado por scripts/generar_curvas_aves.py: peso corporal de las curvas y semanas de crianza. Repetible.
with datos (linea, semana, peso_ave_min, peso_ave_max, peso_ave_g, consumo_g, mortalidad_acum_pct) as (values
  ('Bovans White', 1, 59.0, 62.0, 60.5, 9.0, null),
  ('Bovans White', 2, 117.0, 123.0, 120.0, 14.0, null),
  ('Bovans White', 3, 190.0, 200.0, 195.0, 20.0, null),
  ('Bovans White', 4, 258.0, 272.0, 265.0, 25.0, null),
  ('Bovans White', 5, 332.0, 349.0, 340.5, 30.0, null),
  ('Bovans White', 6, 410.0, 431.0, 420.5, 35.0, null),
  ('Bovans White', 7, 488.0, 513.0, 500.5, 40.0, null),
  ('Bovans White', 8, 566.0, 595.0, 580.5, 44.0, null),
  ('Bovans White', 9, 644.0, 677.0, 660.5, 47.0, null),
  ('Bovans White', 10, 722.0, 759.0, 740.5, 50.0, null),
  ('Bovans White', 11, 795.0, 835.0, 815.0, 53.0, null),
  ('Bovans White', 12, 873.0, 917.0, 895.0, 56.0, null),
  ('Bovans White', 13, 936.0, 984.0, 960.0, 59.0, null),
  ('Bovans White', 14, 1004.0, 1056.0, 1030.0, 62.0, null),
  ('Bovans White', 15, 1068.0, 1122.0, 1095.0, 65.0, null),
  ('Bovans White', 16, 1121.0, 1179.0, 1150.0, 68.0, null),
  ('Bovans White', 17, 1175.0, 1235.0, 1205.0, 73.0, null),
  ('Bovans White', 18, 1219.0, 1281.0, 1250.0, 78.0, null),
  ('Bovans White', 19, null, null, 1310.0, null, null),
  ('Bovans White', 20, null, null, 1370.0, null, null),
  ('Bovans White', 21, null, null, 1445.0, null, null),
  ('Bovans White', 22, null, null, 1495.0, null, null),
  ('Bovans White', 23, null, null, 1530.0, null, null),
  ('Bovans White', 24, null, null, 1550.0, null, null),
  ('Bovans White', 25, null, null, 1565.0, null, null),
  ('Bovans White', 26, null, null, 1580.0, null, null),
  ('Bovans White', 27, null, null, 1590.0, null, null),
  ('Bovans White', 28, null, null, 1602.0, null, null),
  ('Bovans White', 29, null, null, 1608.0, null, null),
  ('Bovans White', 30, null, null, 1616.0, null, null),
  ('Bovans White', 31, null, null, 1621.0, null, null),
  ('Bovans White', 32, null, null, 1626.0, null, null),
  ('Bovans White', 33, null, null, 1629.0, null, null),
  ('Bovans White', 34, null, null, 1632.0, null, null),
  ('Bovans White', 35, null, null, 1635.0, null, null),
  ('Bovans White', 36, null, null, 1638.0, null, null),
  ('Bovans White', 37, null, null, 1641.0, null, null),
  ('Bovans White', 38, null, null, 1644.0, null, null),
  ('Bovans White', 39, null, null, 1647.0, null, null),
  ('Bovans White', 40, null, null, 1650.0, null, null),
  ('Bovans White', 41, null, null, 1652.0, null, null),
  ('Bovans White', 42, null, null, 1654.0, null, null),
  ('Bovans White', 43, null, null, 1656.0, null, null),
  ('Bovans White', 44, null, null, 1658.0, null, null),
  ('Bovans White', 45, null, null, 1660.0, null, null),
  ('Bovans White', 46, null, null, 1661.0, null, null),
  ('Bovans White', 47, null, null, 1662.0, null, null),
  ('Bovans White', 48, null, null, 1663.0, null, null),
  ('Bovans White', 49, null, null, 1664.0, null, null),
  ('Bovans White', 50, null, null, 1665.0, null, null),
  ('Bovans White', 51, null, null, 1666.0, null, null),
  ('Bovans White', 52, null, null, 1667.0, null, null),
  ('Bovans White', 53, null, null, 1668.0, null, null),
  ('Bovans White', 54, null, null, 1669.0, null, null),
  ('Bovans White', 55, null, null, 1670.0, null, null),
  ('Bovans White', 56, null, null, 1671.0, null, null),
  ('Bovans White', 57, null, null, 1672.0, null, null),
  ('Bovans White', 58, null, null, 1673.0, null, null),
  ('Bovans White', 59, null, null, 1674.0, null, null),
  ('Bovans White', 60, null, null, 1675.0, null, null),
  ('Bovans White', 61, null, null, 1676.0, null, null),
  ('Bovans White', 62, null, null, 1677.0, null, null),
  ('Bovans White', 63, null, null, 1678.0, null, null),
  ('Bovans White', 64, null, null, 1679.0, null, null),
  ('Bovans White', 65, null, null, 1680.0, null, null),
  ('Bovans White', 66, null, null, 1681.0, null, null),
  ('Bovans White', 67, null, null, 1682.0, null, null),
  ('Bovans White', 68, null, null, 1683.0, null, null),
  ('Bovans White', 69, null, null, 1684.0, null, null),
  ('Bovans White', 70, null, null, 1685.0, null, null),
  ('Bovans White', 71, null, null, 1686.0, null, null),
  ('Bovans White', 72, null, null, 1687.0, null, null),
  ('Bovans White', 73, null, null, 1688.0, null, null),
  ('Bovans White', 74, null, null, 1689.0, null, null),
  ('Bovans White', 75, null, null, 1690.0, null, null),
  ('Bovans White', 76, null, null, 1691.0, null, null),
  ('Bovans White', 77, null, null, 1692.0, null, null),
  ('Bovans White', 78, null, null, 1693.0, null, null),
  ('Bovans White', 79, null, null, 1694.0, null, null),
  ('Bovans White', 80, null, null, 1695.0, null, null),
  ('Bovans White', 81, null, null, 1696.0, null, null),
  ('Bovans White', 82, null, null, 1697.0, null, null),
  ('Bovans White', 83, null, null, 1698.0, null, null),
  ('Bovans White', 84, null, null, 1699.0, null, null),
  ('Bovans White', 85, null, null, 1700.0, null, null),
  ('Bovans White', 86, null, null, 1700.0, null, null),
  ('Bovans White', 87, null, null, 1700.0, null, null),
  ('Bovans White', 88, null, null, 1700.0, null, null),
  ('Bovans White', 89, null, null, 1700.0, null, null),
  ('Bovans White', 90, null, null, 1700.0, null, null),
  ('Bovans White', 91, null, null, 1700.0, null, null),
  ('Bovans White', 92, null, null, 1700.0, null, null),
  ('Bovans White', 93, null, null, 1700.0, null, null),
  ('Bovans White', 94, null, null, 1700.0, null, null),
  ('Bovans White', 95, null, null, 1700.0, null, null),
  ('Bovans White', 96, null, null, 1700.0, null, null),
  ('Bovans White', 97, null, null, 1700.0, null, null),
  ('Bovans White', 98, null, null, 1700.0, null, null),
  ('Bovans White', 99, null, null, 1700.0, null, null),
  ('Bovans White', 100, null, null, 1700.0, null, null),
  ('Hy-Line W-80', 1, 67.0, 75.0, 71.0, 14.5, 1.0),
  ('Hy-Line W-80', 2, 125.0, 137.0, 131.0, 19.0, 1.4),
  ('Hy-Line W-80', 3, 187.0, 206.0, 196.5, 22.5, 1.6),
  ('Hy-Line W-80', 4, 256.0, 280.0, 268.0, 26.5, 1.71),
  ('Hy-Line W-80', 5, 331.0, 361.0, 346.0, 31.5, 1.81),
  ('Hy-Line W-80', 6, 414.0, 450.0, 432.0, 36.0, 1.9),
  ('Hy-Line W-80', 7, 504.0, 546.0, 525.0, 40.5, 2.02),
  ('Hy-Line W-80', 8, 598.0, 645.0, 621.5, 44.0, 2.12),
  ('Hy-Line W-80', 9, 692.0, 744.0, 718.0, 47.0, 2.21),
  ('Hy-Line W-80', 10, 783.0, 840.0, 811.5, 50.0, 2.31),
  ('Hy-Line W-80', 11, 867.0, 927.0, 897.0, 53.0, 2.4),
  ('Hy-Line W-80', 12, 942.0, 1004.0, 973.0, 56.0, 2.53),
  ('Hy-Line W-80', 13, 1008.0, 1070.0, 1039.0, 60.0, 2.65),
  ('Hy-Line W-80', 14, 1066.0, 1127.0, 1096.5, 63.0, 2.79),
  ('Hy-Line W-80', 15, 1116.0, 1177.0, 1146.5, 66.0, 2.91),
  ('Hy-Line W-80', 16, 1164.0, 1223.0, 1193.5, 70.0, 3.03),
  ('Hy-Line W-80', 17, 1212.0, 1269.0, 1240.5, 73.0, 3.2),
  ('Hy-Line W-80', 18, 1257.0, 1316.0, 1286.5, null, null),
  ('Hy-Line W-80', 19, 1299.0, 1360.0, 1329.5, null, null),
  ('Hy-Line W-80', 20, 1336.0, 1400.0, 1368.0, null, null),
  ('Hy-Line W-80', 21, 1368.0, 1435.0, 1401.5, null, null),
  ('Hy-Line W-80', 22, 1398.0, 1467.0, 1432.5, null, null),
  ('Hy-Line W-80', 23, 1425.0, 1496.0, 1460.5, null, null),
  ('Hy-Line W-80', 24, 1450.0, 1523.0, 1486.5, null, null),
  ('Hy-Line W-80', 25, 1474.0, 1548.0, 1511.0, null, null),
  ('Hy-Line W-80', 26, 1495.0, 1570.0, 1532.5, null, null),
  ('Hy-Line W-80', 27, 1513.0, 1590.0, 1551.5, null, null),
  ('Hy-Line W-80', 28, 1529.0, 1608.0, 1568.5, null, null),
  ('Hy-Line W-80', 29, 1543.0, 1623.0, 1583.0, null, null),
  ('Hy-Line W-80', 30, 1554.0, 1636.0, 1595.0, null, null),
  ('Hy-Line W-80', 31, 1565.0, 1647.0, 1606.0, null, null),
  ('Hy-Line W-80', 32, 1573.0, 1657.0, 1615.0, null, null),
  ('Hy-Line W-80', 33, 1581.0, 1665.0, 1623.0, null, null),
  ('Hy-Line W-80', 34, 1586.0, 1672.0, 1629.0, null, null),
  ('Hy-Line W-80', 35, 1591.0, 1677.0, 1634.0, null, null),
  ('Hy-Line W-80', 36, 1595.0, 1682.0, 1638.5, null, null),
  ('Hy-Line W-80', 37, 1598.0, 1686.0, 1642.0, null, null),
  ('Hy-Line W-80', 38, 1601.0, 1690.0, 1645.5, null, null),
  ('Hy-Line W-80', 39, 1603.0, 1693.0, 1648.0, null, null),
  ('Hy-Line W-80', 40, 1605.0, 1696.0, 1650.5, null, null),
  ('Hy-Line W-80', 41, 1607.0, 1699.0, 1653.0, null, null),
  ('Hy-Line W-80', 42, 1608.0, 1700.0, 1654.0, null, null),
  ('Hy-Line W-80', 43, 1609.0, 1702.0, 1655.5, null, null),
  ('Hy-Line W-80', 44, 1609.0, 1703.0, 1656.0, null, null),
  ('Hy-Line W-80', 45, 1610.0, 1705.0, 1657.5, null, null),
  ('Hy-Line W-80', 46, 1611.0, 1706.0, 1658.5, null, null),
  ('Hy-Line W-80', 47, 1611.0, 1708.0, 1659.5, null, null),
  ('Hy-Line W-80', 48, 1612.0, 1709.0, 1660.5, null, null),
  ('Hy-Line W-80', 49, 1613.0, 1710.0, 1661.5, null, null),
  ('Hy-Line W-80', 50, 1613.0, 1712.0, 1662.5, null, null),
  ('Hy-Line W-80', 51, 1614.0, 1713.0, 1663.5, null, null),
  ('Hy-Line W-80', 52, 1615.0, 1715.0, 1665.0, null, null),
  ('Hy-Line W-80', 53, 1615.0, 1716.0, 1665.5, null, null),
  ('Hy-Line W-80', 54, 1616.0, 1718.0, 1667.0, null, null),
  ('Hy-Line W-80', 55, 1617.0, 1719.0, 1668.0, null, null),
  ('Hy-Line W-80', 56, 1617.0, 1720.0, 1668.5, null, null),
  ('Hy-Line W-80', 57, 1618.0, 1722.0, 1670.0, null, null),
  ('Hy-Line W-80', 58, 1619.0, 1723.0, 1671.0, null, null),
  ('Hy-Line W-80', 59, 1619.0, 1725.0, 1672.0, null, null),
  ('Hy-Line W-80', 60, 1620.0, 1726.0, 1673.0, null, null),
  ('Hy-Line W-80', 61, 1621.0, 1727.0, 1674.0, null, null),
  ('Hy-Line W-80', 62, 1621.0, 1729.0, 1675.0, null, null),
  ('Hy-Line W-80', 63, 1622.0, 1730.0, 1676.0, null, null),
  ('Hy-Line W-80', 64, 1623.0, 1732.0, 1677.5, null, null),
  ('Hy-Line W-80', 65, 1623.0, 1733.0, 1678.0, null, null),
  ('Hy-Line W-80', 66, 1624.0, 1735.0, 1679.5, null, null),
  ('Hy-Line W-80', 67, 1625.0, 1736.0, 1680.5, null, null),
  ('Hy-Line W-80', 68, 1625.0, 1737.0, 1681.0, null, null),
  ('Hy-Line W-80', 69, 1626.0, 1739.0, 1682.5, null, null),
  ('Hy-Line W-80', 70, 1626.0, 1740.0, 1683.0, null, null),
  ('Hy-Line W-80', 71, 1627.0, 1742.0, 1684.5, null, null),
  ('Hy-Line W-80', 72, 1628.0, 1743.0, 1685.5, null, null),
  ('Hy-Line W-80', 73, 1628.0, 1744.0, 1686.0, null, null),
  ('Hy-Line W-80', 74, 1629.0, 1746.0, 1687.5, null, null),
  ('Hy-Line W-80', 75, 1630.0, 1747.0, 1688.5, null, null),
  ('Hy-Line W-80', 76, 1630.0, 1749.0, 1689.5, null, null),
  ('Hy-Line W-80', 77, 1631.0, 1750.0, 1690.5, null, null),
  ('Hy-Line W-80', 78, 1632.0, 1752.0, 1692.0, null, null),
  ('Hy-Line W-80', 79, 1632.0, 1753.0, 1692.5, null, null),
  ('Hy-Line W-80', 80, 1633.0, 1754.0, 1693.5, null, null),
  ('Hy-Line W-80', 81, 1634.0, 1756.0, 1695.0, null, null),
  ('Hy-Line W-80', 82, 1634.0, 1757.0, 1695.5, null, null),
  ('Hy-Line W-80', 83, 1635.0, 1759.0, 1697.0, null, null),
  ('Hy-Line W-80', 84, 1636.0, 1760.0, 1698.0, null, null),
  ('Hy-Line W-80', 85, 1636.0, 1762.0, 1699.0, null, null),
  ('Hy-Line W-80', 86, 1637.0, 1763.0, 1700.0, null, null),
  ('Hy-Line W-80', 87, 1638.0, 1764.0, 1701.0, null, null),
  ('Hy-Line W-80', 88, 1638.0, 1766.0, 1702.0, null, null),
  ('Hy-Line W-80', 89, 1639.0, 1767.0, 1703.0, null, null),
  ('Hy-Line W-80', 90, 1639.0, 1769.0, 1704.0, null, null),
  ('Hy-Line W-80', 91, 1640.0, 1770.0, 1705.0, null, null),
  ('Hy-Line W-80', 92, 1641.0, 1772.0, 1706.5, null, null),
  ('Hy-Line W-80', 93, 1641.0, 1773.0, 1707.0, null, null),
  ('Hy-Line W-80', 94, 1642.0, 1774.0, 1708.0, null, null),
  ('Hy-Line W-80', 95, 1643.0, 1776.0, 1709.5, null, null),
  ('Hy-Line W-80', 96, 1643.0, 1777.0, 1710.0, null, null),
  ('Hy-Line W-80', 97, 1644.0, 1779.0, 1711.5, null, null),
  ('Hy-Line W-80', 98, 1645.0, 1780.0, 1712.5, null, null),
  ('Hy-Line W-80', 99, 1645.0, 1782.0, 1713.5, null, null),
  ('Hy-Line W-80', 100, 1646.0, 1783.0, 1714.5, null, null)
)
insert into curvas_estandar_aves (linea, semana, postura_pct, peso_ave_min, peso_ave_max, peso_ave_g, consumo_g, mortalidad_acum_pct)
select d.linea, d.semana, 0, d.peso_ave_min, d.peso_ave_max, d.peso_ave_g, d.consumo_g, d.mortalidad_acum_pct from datos d
on conflict (linea, semana) do update set peso_ave_min = excluded.peso_ave_min, peso_ave_max = excluded.peso_ave_max,
  peso_ave_g = excluded.peso_ave_g, consumo_g = coalesce(excluded.consumo_g, curvas_estandar_aves.consumo_g),
  mortalidad_acum_pct = coalesce(excluded.mortalidad_acum_pct, curvas_estandar_aves.mortalidad_acum_pct);

-- >>>>>>>>>> migrations/0035_editar_parvada.sql
-- =====================================================================
-- 0035_editar_parvada.sql — Edición completa de una parvada, solo para el administrador.
--
--   editar_parvada(lote, p): nombre, granja, fechas de llegada y cierre, etapa, línea, nacimiento, pollitas recibidas,
--   costo de compra, fecha de traslado, valor por ave y su fecha, desecho, semana de desecho, kg que le quedan y notas.
--   No cambia el inventario de aves (eso va con movimientos y ajustes). kg vacío en postura = se calcula con la curva.
-- =====================================================================

create or replace function editar_parvada(p_lote bigint, p jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare v_etapa text := coalesce(nullif(p->>'etapa', ''), (select etapa from parvadas where lote_id = p_lote));
begin
  if not es_admin() then raise exception 'Solo el administrador edita los datos de la parvada'; end if;
  if not exists (select 1 from parvadas where lote_id = p_lote) then raise exception 'La parvada no existe'; end if;
  if v_etapa not in ('crianza', 'postura', 'cerrada') then raise exception 'Etapa no válida'; end if;
  if nullif(trim(p->>'codigo'), '') is null then raise exception 'Escribe el nombre de la parvada'; end if;
  update lotes set codigo = upper(trim(p->>'codigo')),
         granja_id = coalesce(nullif(p->>'granja_id', '')::bigint, granja_id),
         fecha_inicio = nullif(p->>'fecha_inicio', '')::date,
         fecha_cierre = nullif(p->>'fecha_cierre', '')::date
   where id = p_lote;
  update parvadas set etapa = v_etapa,
         linea_genetica = nullif(trim(p->>'linea_genetica'), ''),
         fecha_nacimiento = nullif(p->>'fecha_nacimiento', '')::date,
         aves_recibidas = nullif(p->>'aves_recibidas', '')::int,
         costo_compra = nullif(p->>'costo_compra', '')::numeric,
         fecha_traslado = nullif(p->>'fecha_traslado', '')::date,
         costo_ave_inicio = nullif(p->>'costo_ave_inicio', '')::numeric,
         fecha_valor = case when nullif(p->>'costo_ave_inicio', '') is null then null
                            else coalesce(nullif(p->>'fecha_valor', '')::date, nullif(p->>'fecha_traslado', '')::date, current_date) end,
         valor_desecho_ave = coalesce(nullif(p->>'valor_desecho_ave', '')::numeric, valor_desecho_ave),
         semana_desecho = coalesce(nullif(p->>'semana_desecho', '')::int, semana_desecho),
         notas = nullif(trim(p->>'notas'), '')
   where lote_id = p_lote;
  update parvadas set kg_huevo_ave = coalesce(nullif(p->>'kg_huevo_ave', '')::numeric,
           kg_esperados_curva(p_lote, coalesce(fecha_valor, fecha_traslado, current_date)), kg_huevo_ave)
   where lote_id = p_lote;
end $$;
revoke execute on function editar_parvada(bigint, jsonb) from anon;

-- >>>>>>>>>> migrations/0036_lectura_por_tolva.sql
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

-- >>>>>>>>>> migrations/0037_compras_pagos.sql
-- =====================================================================
-- 0037_compras_pagos.sql — Compras y pagos: compras con IVA por renglón, facturas de proveedor (XML del SAT), egresos
-- (pagos a compras, a materia prima en bodega, a contratos, o gastos sueltos), contratos con proveedor, traspasos,
-- saldo de cada cuenta, cuentas de la familia, generales por prorratear y revisión de pagos del dueño.
--
--   · compras + compra_renglones: proveedor, razón social, moneda (MXN/USD), destino = almacén (entra a inventario cuando
--     el almacén la recibe), planta, granja (gasto de la granja y área; sin área = general de la granja) o general (empresa).
--     Precio SIN IVA; cada renglón dice si lleva IVA (16 %). El costo siempre es sin IVA y en pesos.
--   · facturas_proveedor: serie, folio, UUID, totales y rutas del XML/PDF (bucket 'facturas'). Una compra puede tener varias.
--   · egresos + egreso_aplicaciones: todo dinero que sale de una cuenta. Se aplica a compras, a llegadas de materia prima
--     (planta las sigue capturando; aquí se pagan) o a contratos (anticipos); lo no aplicado es un gasto con categoría.
--   · contratos_proveedor: un monto pactado que se va facturando y pagando por partes.
--   · traspasos entre cuentas; cuentas_bancarias.saldo_inicial / fecha_saldo → saldos_cuentas() con ventas, cobros y egresos.
--   · familiares (los hermanos): egresos de categoría Familia; sin hermano = gasto de la familia que se reparte entre todos.
--   · Revisión del dueño: permiso explícito 'revision_pagos' (no lo da ser administrador): galería de comprobantes,
--     revisado / con duda y comentario. Los pagos NO necesitan autorización.
-- =====================================================================

update modulos set activo = true, grupo = 'Compras', orden = 40, nombre = 'Compras y pagos' where codigo = 'compras';
insert into modulos (codigo, nombre, orden, grupo, activo) values ('revision_pagos', 'Revisión de pagos (dueño)', 41, 'Compras', true)
on conflict (codigo) do update set activo = true, grupo = 'Compras', nombre = excluded.nombre;

alter table empresas_factura add column if not exists rfc text;
alter table cuentas_bancarias add column if not exists saldo_inicial numeric(16,2) not null default 0;
alter table cuentas_bancarias add column if not exists fecha_saldo date;
alter table proveedores add column if not exists creado_en timestamptz default now();

-- ---------- Catálogos ----------
create table familiares (
  id      bigint generated always as identity primary key,
  nombre  text not null unique,
  activo  boolean not null default true
);
insert into familiares (nombre) values ('LUPITA'), ('HUMBERTO'), ('ALEJANDRO'), ('RAMON'), ('JOSEFINA'), ('PAULINA'), ('ENRIQUE')
on conflict do nothing;

-- Categorías de egreso (provisionales hasta tener el catálogo de cuentas). rubro = renglón del formato de costos (null = no es costo).
create table categorias_egreso (
  id      bigint generated always as identity primary key,
  nombre  text not null unique,
  rubro   text,
  orden   int not null default 100,
  activa  boolean not null default true
);
insert into categorias_egreso (nombre, rubro, orden) values
  ('Nómina', 'personal', 1), ('Luz', 'luz', 2), ('Agua', 'agua', 3), ('Gas', 'gas', 4), ('Combustible', 'combustible', 5),
  ('Mantenimiento y reparaciones', 'mantenimiento', 6), ('Fletes', 'fletes', 7), ('Renta', 'renta', 8), ('Teléfono e internet', 'otros', 9),
  ('Honorarios', 'otros', 10), ('Seguros', 'otros', 11), ('Laboratorio', 'laboratorio', 12), ('Impuestos', null, 20),
  ('Comisiones bancarias', null, 21), ('Intereses y préstamos', null, 22), ('Familia', null, 30), ('Otros', 'otros', 99)
on conflict do nothing;

create or replace function rubros_costo() returns text[]
language sql immutable as $$
  select array['alimento', 'materia prima', 'medicamento', 'vacuna', 'material veterinario', 'detergentes y desinfectantes',
               'mantenimiento', 'útiles y herramientas', 'uniformes', 'papelería', 'empaque', 'luz', 'agua', 'gas', 'combustible',
               'personal', 'fletes', 'laboratorio', 'renta', 'pollita', 'animales', 'activo fijo', 'otros'];
$$;

-- ---------- Contratos con proveedor ----------
create table contratos_proveedor (
  id                  bigint generated always as identity primary key,
  fecha               date not null default current_date,
  proveedor_id        bigint not null references proveedores (id),
  empresa_factura_id  bigint references empresas_factura (id),
  descripcion         text not null check (length(trim(descripcion)) > 0),
  monto               numeric(16,2) not null check (monto > 0),
  moneda              text not null default 'MXN' check (moneda in ('MXN', 'USD')),
  granja_id           bigint references granjas (id),
  area                area_productiva,
  cerrado             boolean not null default false,
  notas               text,
  capturado_por       uuid references auth.users (id),
  capturado_en        timestamptz,
  modificado_en       timestamptz
);
create trigger captura before insert or update on contratos_proveedor for each row execute function marcar_captura();

-- ---------- Compras ----------
create table compras (
  id                  bigint generated always as identity primary key,
  fecha               date not null default current_date,
  proveedor_id        bigint not null references proveedores (id),
  empresa_factura_id  bigint references empresas_factura (id),
  moneda              text not null default 'MXN' check (moneda in ('MXN', 'USD')),
  tipo_cambio         numeric(10,4) check (tipo_cambio > 0),
  destino             text not null check (destino in ('almacen', 'planta', 'granja', 'general')),
  almacen_id          bigint references almacenes (id),
  granja_id           bigint references granjas (id),
  area                area_productiva,              -- null = general de la granja
  lote_id             bigint references lotes (id), -- p. ej. pollita para una parvada
  contrato_id         bigint references contratos_proveedor (id),
  forma_pago          text not null default 'credito' check (forma_pago in ('contado', 'credito')),
  entrega             text not null default 'llego' check (entrega in ('por_llegar', 'parcial', 'llego', 'no_aplica')),
  subtotal            numeric(16,2) not null default 0,
  iva                 numeric(16,2) not null default 0,
  total               numeric(16,2) not null default 0,
  notas               text,
  capturado_por       uuid references auth.users (id),
  capturado_en        timestamptz,
  modificado_en       timestamptz,
  check (destino <> 'almacen' or almacen_id is not null),
  check (destino <> 'granja' or granja_id is not null),
  check (moneda = 'MXN' or tipo_cambio is not null)
);
create index on compras (proveedor_id, fecha);
create trigger captura before insert or update on compras for each row execute function marcar_captura();

create table compra_renglones (
  id                 bigint generated always as identity primary key,
  compra_id          bigint not null references compras (id) on delete cascade,
  articulo_id        bigint references articulos (id),
  concepto           text not null check (length(trim(concepto)) > 0),
  rubro              text,
  cantidad           numeric(14,3) not null check (cantidad > 0),
  unidad             text,
  precio             numeric(16,4) not null check (precio >= 0),    -- sin IVA
  lleva_iva          boolean not null default true,
  importe            numeric(16,2) generated always as (round(cantidad * precio, 2)) stored,
  iva                numeric(16,2) generated always as (case when lleva_iva then round(cantidad * precio * 0.16, 2) else 0 end) stored,
  cantidad_recibida  numeric(14,3) not null default 0 check (cantidad_recibida >= 0)
);
create index on compra_renglones (compra_id);

create table facturas_proveedor (
  id                  bigint generated always as identity primary key,
  proveedor_id        bigint not null references proveedores (id),
  empresa_factura_id  bigint references empresas_factura (id),
  compra_id           bigint references compras (id) on delete set null,
  contrato_id         bigint references contratos_proveedor (id) on delete set null,
  serie               text,
  folio               text,
  uuid                text unique,
  fecha               date,
  moneda              text not null default 'MXN' check (moneda in ('MXN', 'USD')),
  subtotal            numeric(16,2),
  iva                 numeric(16,2),
  total               numeric(16,2) check (total >= 0),
  xml_ruta            text,
  pdf_ruta            text,
  notas               text,
  capturado_por       uuid references auth.users (id),
  capturado_en        timestamptz,
  modificado_en       timestamptz,
  check (coalesce(folio, uuid) is not null)
);
create index on facturas_proveedor (compra_id);
create trigger captura before insert or update on facturas_proveedor for each row execute function marcar_captura();

-- Entrada de almacén que salió de una compra (la recibe el almacén)
alter table entradas_alm add column if not exists compra_id bigint references compras (id) on delete set null;

-- ---------- Egresos (todo lo que sale de una cuenta) ----------
create table egresos (
  id                   bigint generated always as identity primary key,
  fecha                date not null default current_date,
  cuenta_id            bigint not null references cuentas_bancarias (id),
  monto                numeric(16,2) not null check (monto > 0),
  forma                text not null default 'transferencia' check (forma in ('transferencia', 'efectivo', 'cheque', 'tarjeta', 'otro')),
  referencia           text,
  proveedor_id         bigint references proveedores (id),
  categoria_egreso_id  bigint references categorias_egreso (id),   -- para lo que no se aplica a compras
  granja_id            bigint references granjas (id),              -- a dónde se carga el gasto (null = general)
  area                 area_productiva,
  familiar_id          bigint references familiares (id),           -- categoría Familia: de quién (null = de todos)
  beneficiario         text,
  notas                text,
  comprobantes         text[] not null default '{}',                -- fotos de la nota / comprobante (bucket 'comprobantes')
  revisado             boolean not null default false,
  duda                 boolean not null default false,
  comentario_revision  text,
  revisado_por         uuid references auth.users (id),
  revisado_en          timestamptz,
  capturado_por        uuid references auth.users (id),
  capturado_en         timestamptz,
  modificado_en        timestamptz
);
create index on egresos (cuenta_id, fecha);
create trigger captura before insert or update on egresos for each row execute function marcar_captura();

create table egreso_aplicaciones (
  id           bigint generated always as identity primary key,
  egreso_id    bigint not null references egresos (id) on delete cascade,
  compra_id    bigint references compras (id) on delete cascade,
  factura_id   bigint references facturas_proveedor (id) on delete set null,
  llegada_id   bigint references llegadas_mp (id) on delete cascade,
  contrato_id  bigint references contratos_proveedor (id) on delete cascade,
  monto        numeric(16,2) not null check (monto > 0),
  check (num_nonnulls(compra_id, llegada_id, contrato_id) = 1)
);
create index on egreso_aplicaciones (egreso_id);
create index on egreso_aplicaciones (compra_id);
create index on egreso_aplicaciones (llegada_id);
create index on egreso_aplicaciones (contrato_id);

create table traspasos (
  id                bigint generated always as identity primary key,
  fecha             date not null default current_date,
  cuenta_origen_id  bigint not null references cuentas_bancarias (id),
  cuenta_destino_id bigint not null references cuentas_bancarias (id),
  monto             numeric(16,2) not null check (monto > 0),
  monto_destino     numeric(16,2) check (monto_destino > 0),   -- si las cuentas son de distinta moneda
  notas             text,
  capturado_por     uuid references auth.users (id),
  capturado_en      timestamptz,
  modificado_en     timestamptz,
  check (cuenta_origen_id <> cuenta_destino_id)
);
create trigger captura before insert or update on traspasos for each row execute function marcar_captura();

-- ---------- Permisos ----------
-- El revisor de pagos se da explícitamente (ni el administrador lo tiene por omisión).
create or replace function soy_revisor_pagos() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from perfil_modulos pm join perfiles p on p.id = pm.perfil_id
                 where pm.perfil_id = auth.uid() and pm.modulo = 'revision_pagos' and p.activo);
$$;
do $$
declare t text;
begin
  foreach t in array array['contratos_proveedor', 'compras', 'compra_renglones', 'facturas_proveedor', 'egresos', 'egreso_aplicaciones',
                           'traspasos', 'familiares', 'categorias_egreso'] loop
    execute format('alter table %I enable row level security', t);
    execute format('create policy leer on %I for select to authenticated using (puede_ver(''compras'') or soy_revisor_pagos())', t);
    execute format('create policy borrar on %I for delete to authenticated using (es_admin())', t);
  end loop;
end $$;

-- ---------- Vistas ----------
create or replace view v_compras with (security_invoker = true) as
with pag as (select compra_id, sum(monto) as pagado from egreso_aplicaciones where compra_id is not null group by compra_id),
     fac as (select compra_id, string_agg(coalesce(nullif(serie || '-', '-'), '') || coalesce(folio, left(uuid, 8)), ', ' order by id) as facturas,
                    count(*) as n_facturas, count(xml_ruta) as n_xml from facturas_proveedor where compra_id is not null group by compra_id)
select c.id, c.fecha, c.proveedor_id, p.nombre as proveedor, p.rfc as proveedor_rfc, c.empresa_factura_id, e.nombre as razon_social,
       c.moneda, c.tipo_cambio, c.destino, c.almacen_id, a.nombre as almacen, c.granja_id, g.nombre as granja, c.area, c.lote_id,
       lo.codigo as parvada, c.contrato_id, ct.descripcion as contrato, c.forma_pago, c.entrega, c.subtotal, c.iva, c.total,
       coalesce(pg.pagado, 0) as pagado, c.total - coalesce(pg.pagado, 0) as saldo,
       case when c.total - coalesce(pg.pagado, 0) <= 0.005 then 'pagada' when coalesce(pg.pagado, 0) > 0 then 'parcial' else 'pendiente' end as estado_pago,
       case when c.total - coalesce(pg.pagado, 0) > 0.005 then current_date - c.fecha end as dias_sin_pagar,
       f.facturas, coalesce(f.n_facturas, 0) as n_facturas, coalesce(f.n_xml, 0) as n_xml,
       (select string_agg(r.concepto, ', ' order by r.id) from compra_renglones r where r.compra_id = c.id) as conceptos,
       c.notas, pf.nombre as capturado_por, c.capturado_en
from compras c join proveedores p on p.id = c.proveedor_id
left join empresas_factura e on e.id = c.empresa_factura_id left join almacenes a on a.id = c.almacen_id
left join granjas g on g.id = c.granja_id left join lotes lo on lo.id = c.lote_id left join contratos_proveedor ct on ct.id = c.contrato_id
left join pag pg on pg.compra_id = c.id left join fac f on f.compra_id = c.id left join perfiles pf on pf.id = c.capturado_por;

create or replace view v_facturas_proveedor with (security_invoker = true) as
select f.*, p.nombre as proveedor, e.nombre as razon_social,
       coalesce((select sum(x.monto) from egreso_aplicaciones x where x.factura_id = f.id), 0) as pagado
from facturas_proveedor f join proveedores p on p.id = f.proveedor_id left join empresas_factura e on e.id = f.empresa_factura_id;

create or replace view v_contratos_proveedor with (security_invoker = true) as
select ct.id, ct.fecha, ct.proveedor_id, p.nombre as proveedor, ct.empresa_factura_id, e.nombre as razon_social, ct.descripcion, ct.monto,
       ct.moneda, ct.granja_id, g.nombre as granja, ct.area, ct.cerrado, ct.notas,
       coalesce((select sum(c.total) from compras c where c.contrato_id = ct.id), 0)
         + coalesce((select sum(f.total) from facturas_proveedor f where f.contrato_id = ct.id and f.compra_id is null), 0) as facturado,
       coalesce((select sum(x.monto) from egreso_aplicaciones x where x.contrato_id = ct.id), 0)
         + coalesce((select sum(x.monto) from egreso_aplicaciones x join compras c on c.id = x.compra_id where c.contrato_id = ct.id), 0) as pagado
from contratos_proveedor ct join proveedores p on p.id = ct.proveedor_id
left join empresas_factura e on e.id = ct.empresa_factura_id left join granjas g on g.id = ct.granja_id;

create or replace view v_egresos with (security_invoker = true) as
select x.id, x.fecha, x.cuenta_id, cu.nombre as cuenta, cu.moneda, cu.empresa_factura_id, e.nombre as razon_social, x.monto, x.forma,
       x.referencia, x.proveedor_id, p.nombre as proveedor, x.categoria_egreso_id, ce.nombre as categoria, ce.rubro,
       x.granja_id, g.nombre as granja, x.area, x.familiar_id, fa.nombre as familiar, x.beneficiario, x.notas, x.comprobantes,
       x.revisado, x.duda, x.comentario_revision, rv.nombre as revisado_por, x.revisado_en,
       coalesce((select sum(a.monto) from egreso_aplicaciones a where a.egreso_id = x.id), 0) as aplicado,
       (select string_agg(case when a.compra_id is not null then 'Compra #' || a.compra_id when a.llegada_id is not null then 'Llegada #' || a.llegada_id
                               else 'Contrato #' || a.contrato_id end, ', ' order by a.id) from egreso_aplicaciones a where a.egreso_id = x.id) as aplicado_a,
       pf.nombre as capturado_por, x.capturado_en
from egresos x join cuentas_bancarias cu on cu.id = x.cuenta_id left join empresas_factura e on e.id = cu.empresa_factura_id
left join proveedores p on p.id = x.proveedor_id left join categorias_egreso ce on ce.id = x.categoria_egreso_id
left join granjas g on g.id = x.granja_id left join familiares fa on fa.id = x.familiar_id
left join perfiles rv on rv.id = x.revisado_por left join perfiles pf on pf.id = x.capturado_por;

-- ---------- Funciones de captura ----------
-- Proveedor por id, o por RFC/nombre (se da de alta si no existe).
create or replace function proveedor_de(p jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint := nullif(p->>'proveedor_id', '')::bigint; v_nombre text := nullif(trim(p->>'proveedor_nombre'), '');
        v_rfc text := upper(nullif(trim(p->>'proveedor_rfc'), ''));
begin
  if v_id is not null then return v_id; end if;
  if v_rfc is not null then select id into v_id from proveedores where upper(rfc) = v_rfc limit 1; end if;
  if v_id is null and v_nombre is not null then select id into v_id from proveedores where nombre_normalizado(nombre) = nombre_normalizado(v_nombre) limit 1; end if;
  if v_id is null then
    if v_nombre is null then raise exception 'Elige o escribe el proveedor'; end if;
    insert into proveedores (nombre, rfc) values (regexp_replace(upper(v_nombre), '\s+', ' ', 'g'), v_rfc) returning id into v_id;
  elsif v_rfc is not null then
    update proveedores set rfc = v_rfc where id = v_id and rfc is null;
  end if;
  return v_id;
end $$;

-- p_compra {fecha, proveedor_id | proveedor_nombre + proveedor_rfc, empresa_factura_id, moneda, tipo_cambio, destino, almacen_id,
--           granja_id, area, lote_id, contrato_id, forma_pago, entrega, notas}
-- p_renglones [{articulo_id | articulo_nuevo, concepto, rubro, cantidad, unidad, precio, lleva_iva}] (null = no cambiar; solo si nada se ha recibido)
-- p_facturas [{id, serie, folio, uuid, fecha, subtotal, iva, total, xml_ruta, pdf_ruta}] (null = no cambiar)
create or replace function guardar_compra(p_compra jsonb, p_renglones jsonb, p_facturas jsonb default null, p_id bigint default null)
returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint := p_id; v_prov bigint; v_destino text := p_compra->>'destino'; x jsonb; v_art bigint; v_fac bigint;
        v_moneda text := coalesce(nullif(p_compra->>'moneda', ''), 'MXN');
begin
  if not puede_capturar('compras') then raise exception 'No tienes permiso para capturar compras'; end if;
  v_prov := proveedor_de(p_compra);
  if v_destino not in ('almacen', 'planta', 'granja', 'general') then raise exception 'Elige a dónde va la compra'; end if;
  if v_destino = 'almacen' and nullif(p_compra->>'almacen_id', '') is null then raise exception 'Elige el almacén'; end if;
  if v_destino = 'granja' and nullif(p_compra->>'granja_id', '') is null then raise exception 'Elige la granja'; end if;
  if v_moneda = 'USD' and nullif(p_compra->>'tipo_cambio', '') is null then raise exception 'Escribe el tipo de cambio'; end if;
  if p_id is null then
    insert into compras (fecha, proveedor_id, empresa_factura_id, moneda, tipo_cambio, destino, almacen_id, granja_id, area, lote_id,
                         contrato_id, forma_pago, entrega, notas)
    values (coalesce(nullif(p_compra->>'fecha', '')::date, current_date), v_prov, nullif(p_compra->>'empresa_factura_id', '')::bigint, v_moneda,
            nullif(p_compra->>'tipo_cambio', '')::numeric, v_destino,
            case when v_destino = 'almacen' then (p_compra->>'almacen_id')::bigint end,
            case when v_destino = 'granja' then (p_compra->>'granja_id')::bigint end,
            case when v_destino = 'granja' then nullif(p_compra->>'area', '')::area_productiva end,
            nullif(p_compra->>'lote_id', '')::bigint, nullif(p_compra->>'contrato_id', '')::bigint,
            coalesce(nullif(p_compra->>'forma_pago', ''), 'credito'),
            case when v_destino = 'almacen' then 'por_llegar' else coalesce(nullif(p_compra->>'entrega', ''), 'llego') end,
            nullif(trim(p_compra->>'notas'), ''))
    returning id into v_id;
  else
    if p_renglones is not null and exists (select 1 from compra_renglones where compra_id = p_id and cantidad_recibida > 0) then
      raise exception 'El almacén ya recibió parte de esta compra; sus artículos ya no se cambian aquí';
    end if;
    update compras set fecha = coalesce(nullif(p_compra->>'fecha', '')::date, fecha), proveedor_id = v_prov,
           empresa_factura_id = nullif(p_compra->>'empresa_factura_id', '')::bigint, moneda = v_moneda,
           tipo_cambio = nullif(p_compra->>'tipo_cambio', '')::numeric, destino = v_destino,
           almacen_id = case when v_destino = 'almacen' then (p_compra->>'almacen_id')::bigint end,
           granja_id = case when v_destino = 'granja' then (p_compra->>'granja_id')::bigint end,
           area = case when v_destino = 'granja' then nullif(p_compra->>'area', '')::area_productiva end,
           lote_id = nullif(p_compra->>'lote_id', '')::bigint, contrato_id = nullif(p_compra->>'contrato_id', '')::bigint,
           forma_pago = coalesce(nullif(p_compra->>'forma_pago', ''), forma_pago),
           entrega = case when v_destino = 'almacen' then case when entrega in ('parcial', 'llego') then entrega else 'por_llegar' end
                          else coalesce(nullif(p_compra->>'entrega', ''), entrega) end,
           notas = nullif(trim(p_compra->>'notas'), '')
     where id = p_id;
    if not found then raise exception 'La compra no existe'; end if;
  end if;

  if p_renglones is not null then
    if jsonb_array_length(p_renglones) = 0 then raise exception 'La compra necesita al menos un renglón'; end if;
    delete from compra_renglones where compra_id = v_id;
    for x in select * from jsonb_array_elements(p_renglones) loop
      v_art := nullif(x->>'articulo_id', '')::bigint;
      if v_art is null and nullif(trim(x->>'articulo_nuevo'), '') is not null then   -- artículo nuevo: se da de alta para revisión
        select id into v_art from articulos where nombre_normalizado(nombre) = nombre_normalizado(x->>'articulo_nuevo');
        if v_art is null then
          insert into articulos (nombre, unidad, categoria, revisado, creado_por)
          values (regexp_replace(upper(trim(x->>'articulo_nuevo')), '\s+', ' ', 'g'), coalesce(nullif(trim(x->>'unidad'), ''), 'pieza'),
                  coalesce(nullif(x->>'categoria', ''), 'otro'), false, auth.uid())
          returning id into v_art;
        end if;
      end if;
      if v_destino = 'almacen' and v_art is null then raise exception 'Cada renglón de una compra para almacén debe ser un artículo del catálogo'; end if;
      if nullif(x->>'rubro', '') is not null and not (x->>'rubro' = any (rubros_costo())) then raise exception 'Rubro no válido: %', x->>'rubro'; end if;
      insert into compra_renglones (compra_id, articulo_id, concepto, rubro, cantidad, unidad, precio, lleva_iva)
      values (v_id, v_art, coalesce(nullif(trim(x->>'concepto'), ''), (select nombre from articulos where id = v_art)),
              case when v_art is not null then coalesce(nullif(x->>'rubro', ''), (select rubro_costo(categoria) from articulos where id = v_art)) else nullif(x->>'rubro', '') end,
              (x->>'cantidad')::numeric, nullif(trim(x->>'unidad'), ''), coalesce((x->>'precio')::numeric, 0),
              coalesce((x->>'lleva_iva')::boolean, true));
    end loop;
  end if;
  update compras c set subtotal = t.s, iva = t.i, total = t.s + t.i
    from (select coalesce(sum(importe), 0) as s, coalesce(sum(iva), 0) as i from compra_renglones where compra_id = v_id) t where c.id = v_id;

  if p_facturas is not null then
    delete from facturas_proveedor where compra_id = v_id
      and id not in (select (y->>'id')::bigint from jsonb_array_elements(p_facturas) y where nullif(y->>'id', '') is not null)
      and not exists (select 1 from egreso_aplicaciones a where a.factura_id = facturas_proveedor.id);
    for x in select * from jsonb_array_elements(p_facturas) loop
      v_fac := nullif(x->>'id', '')::bigint;
      if v_fac is null and nullif(x->>'uuid', '') is not null then select id into v_fac from facturas_proveedor where uuid = upper(x->>'uuid'); end if;
      if v_fac is not null and (select compra_id from facturas_proveedor where id = v_fac) is distinct from v_id
         and (select compra_id from facturas_proveedor where id = v_fac) is not null then
        raise exception 'La factura % ya está en la compra #%', coalesce(x->>'folio', x->>'uuid'), (select compra_id from facturas_proveedor where id = v_fac);
      end if;
      if v_fac is null then
        insert into facturas_proveedor (proveedor_id, empresa_factura_id, compra_id, contrato_id, serie, folio, uuid, fecha, moneda, subtotal, iva, total,
                                        xml_ruta, pdf_ruta, notas)
        values (v_prov, nullif(p_compra->>'empresa_factura_id', '')::bigint, v_id, nullif(p_compra->>'contrato_id', '')::bigint,
                nullif(trim(x->>'serie'), ''), nullif(trim(x->>'folio'), ''), upper(nullif(trim(x->>'uuid'), '')),
                coalesce(nullif(x->>'fecha', '')::date, nullif(p_compra->>'fecha', '')::date), v_moneda,
                nullif(x->>'subtotal', '')::numeric, nullif(x->>'iva', '')::numeric, nullif(x->>'total', '')::numeric,
                nullif(x->>'xml_ruta', ''), nullif(x->>'pdf_ruta', ''), nullif(trim(x->>'notas'), ''));
      else
        update facturas_proveedor set proveedor_id = v_prov, empresa_factura_id = nullif(p_compra->>'empresa_factura_id', '')::bigint, compra_id = v_id,
               serie = nullif(trim(x->>'serie'), ''), folio = nullif(trim(x->>'folio'), ''), uuid = upper(nullif(trim(x->>'uuid'), '')),
               fecha = coalesce(nullif(x->>'fecha', '')::date, fecha), moneda = v_moneda, subtotal = nullif(x->>'subtotal', '')::numeric,
               iva = nullif(x->>'iva', '')::numeric, total = nullif(x->>'total', '')::numeric,
               xml_ruta = coalesce(nullif(x->>'xml_ruta', ''), xml_ruta), pdf_ruta = coalesce(nullif(x->>'pdf_ruta', ''), pdf_ruta),
               notas = nullif(trim(x->>'notas'), '')
         where id = v_fac;
      end if;
    end loop;
  end if;
  return v_id;
end $$;

create or replace function eliminar_compra(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not puede_capturar('compras') then raise exception 'No tienes permiso'; end if;
  if exists (select 1 from compra_renglones where compra_id = p_id and cantidad_recibida > 0) then
    raise exception 'El almacén ya recibió parte de esta compra; no se puede eliminar';
  end if;
  if exists (select 1 from egreso_aplicaciones where compra_id = p_id) and not es_admin() then
    raise exception 'La compra tiene pagos; quítalos primero';
  end if;
  delete from facturas_proveedor where compra_id = p_id;
  delete from compras where id = p_id;
end $$;

-- Lo que el almacén espera de compras (para su apartado "Por llegar").
create or replace function compras_por_llegar()
returns table (compra_id bigint, fecha date, proveedor text, almacen_id bigint, almacen text, facturas text, renglon_id bigint, articulo_id bigint,
               articulo text, unidad text, cantidad numeric, recibida numeric, pendiente numeric, dias int)
language sql stable security definer set search_path = public as $$
  select c.id, c.fecha, p.nombre, c.almacen_id, a.nombre,
         (select string_agg(coalesce(f.folio, left(f.uuid, 8)), ', ') from facturas_proveedor f where f.compra_id = c.id),
         r.id, r.articulo_id, ar.nombre, ar.unidad, r.cantidad, r.cantidad_recibida, r.cantidad - r.cantidad_recibida, current_date - c.fecha
  from compras c join proveedores p on p.id = c.proveedor_id join almacenes a on a.id = c.almacen_id
  join compra_renglones r on r.compra_id = c.id join articulos ar on ar.id = r.articulo_id
  where c.destino = 'almacen' and c.entrega in ('por_llegar', 'parcial') and r.cantidad_recibida < r.cantidad
    and (almacen_ver(c.almacen_id) or puede_ver('compras'))
  order by c.fecha, c.id, r.id;
$$;

-- El almacén recibe (todo o parte): genera la entrada al inventario con el costo sin IVA en pesos.
-- p_renglones [{renglon_id, cantidad}]
create or replace function recibir_compra(p_compra bigint, p_fecha date, p_renglones jsonb, p_notas text default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_c compras; v_entrada bigint; x jsonb; v_r compra_renglones; v_cant numeric;
begin
  select * into v_c from compras where id = p_compra;
  if v_c.id is null or v_c.destino <> 'almacen' then raise exception 'La compra no es para almacén'; end if;
  if not (almacen_capturar(v_c.almacen_id) or puede_capturar('compras')) then raise exception 'No tienes permiso para recibir en este almacén'; end if;
  insert into entradas_alm (fecha, almacen_id, proveedor_id, factura, notas, compra_id)
  values (coalesce(p_fecha, current_date), v_c.almacen_id, v_c.proveedor_id,
          (select string_agg(coalesce(f.folio, left(f.uuid, 8)), ', ') from facturas_proveedor f where f.compra_id = p_compra),
          coalesce(nullif(trim(p_notas), ''), 'Compra #' || p_compra), p_compra)
  returning id into v_entrada;
  for x in select * from jsonb_array_elements(coalesce(p_renglones, '[]')) loop
    v_cant := coalesce(nullif(x->>'cantidad', '')::numeric, 0);
    if v_cant <= 0 then continue; end if;
    select * into v_r from compra_renglones where id = (x->>'renglon_id')::bigint and compra_id = p_compra;
    if v_r.id is null then raise exception 'El renglón no es de esta compra'; end if;
    if v_r.cantidad_recibida + v_cant > v_r.cantidad * 1.001 then
      raise exception 'De % se compraron % y ya se recibieron %', v_r.concepto, v_r.cantidad, v_r.cantidad_recibida;
    end if;
    insert into entrada_alm_renglones (entrada_id, articulo_id, cantidad, costo_unitario)
    values (v_entrada, v_r.articulo_id, v_cant, round(v_r.precio * coalesce(v_c.tipo_cambio, 1), 4));
    update compra_renglones set cantidad_recibida = cantidad_recibida + v_cant where id = v_r.id;
  end loop;
  if not exists (select 1 from entrada_alm_renglones where entrada_id = v_entrada) then
    delete from entradas_alm where id = v_entrada;
    raise exception 'Escribe cuánto llegó';
  end if;
  perform sincronizar_alm('entrada', v_entrada);
  update compras set entrega = case when exists (select 1 from compra_renglones where compra_id = p_compra and cantidad_recibida < cantidad) then 'parcial' else 'llego' end
   where id = p_compra;
  return v_entrada;
end $$;

-- Materia prima que ya está en bodega (llegadas de planta) y lo que falta pagarle.
create or replace function llegadas_por_pagar(p_todas boolean default false)
returns table (llegada_id bigint, fecha date, proveedor_id bigint, proveedor text, materia_prima text, kg_neto numeric, precio_kg numeric,
               total numeric, pagado numeric, saldo numeric, factura text, nota_id bigint, dias int)
language sql stable security definer set search_path = public as $$
  select l.id, l.fecha, l.proveedor_id, p.nombre, m.nombre, l.kg_neto, l.precio_kg, l.total,
         coalesce(a.pagado, 0), l.total - coalesce(a.pagado, 0), l.factura, l.nota_id, current_date - l.fecha
  from llegadas_mp l join materias_primas m on m.id = l.materia_prima_id left join proveedores p on p.id = l.proveedor_id
  left join (select llegada_id, sum(monto) as pagado from egreso_aplicaciones where llegada_id is not null group by 1) a on a.llegada_id = l.id
  where (puede_ver('compras') or soy_revisor_pagos()) and (p_todas or l.total - coalesce(a.pagado, 0) > 0.005)
  order by l.fecha, l.id;
$$;

-- Egreso: p {fecha, cuenta_id, monto, forma, referencia, proveedor_id | proveedor_nombre, categoria_egreso_id, granja_id, area,
--            familiar_id, beneficiario, notas}
-- p_aplicaciones [{compra_id | llegada_id | contrato_id, factura_id, monto}]. Lo no aplicado necesita categoría.
create or replace function guardar_egreso(p jsonb, p_aplicaciones jsonb default '[]', p_id bigint default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint := p_id; v_cuenta cuentas_bancarias; v_monto numeric := (p->>'monto')::numeric; v_aplicado numeric; x jsonb;
        v_saldo numeric; v_moneda text; v_prov bigint;
begin
  if not puede_capturar('compras') then raise exception 'No tienes permiso para registrar pagos'; end if;
  select * into v_cuenta from cuentas_bancarias where id = nullif(p->>'cuenta_id', '')::bigint;
  if v_cuenta.id is null then raise exception 'Elige la cuenta de la que salió el dinero'; end if;
  if coalesce(v_monto, 0) <= 0 then raise exception 'Escribe el monto'; end if;
  if p_id is not null and (select revisado from egresos where id = p_id) and not es_admin() then
    raise exception 'El dueño ya revisó este pago; solo el administrador lo cambia';
  end if;
  select coalesce(sum((y->>'monto')::numeric), 0) into v_aplicado from jsonb_array_elements(coalesce(p_aplicaciones, '[]')) y;
  if v_aplicado > v_monto + 0.005 then raise exception 'Lo aplicado (%) es más que el pago (%)', v_aplicado, v_monto; end if;
  if v_aplicado < v_monto - 0.005 and nullif(p->>'categoria_egreso_id', '') is null then
    raise exception 'Elige la categoría del gasto (lo que no se aplica a compras)';
  end if;
  v_prov := case when nullif(p->>'proveedor_id', '') is not null or nullif(trim(p->>'proveedor_nombre'), '') is not null then proveedor_de(p) end;
  if p_id is null then
    insert into egresos (fecha, cuenta_id, monto, forma, referencia, proveedor_id, categoria_egreso_id, granja_id, area, familiar_id, beneficiario, notas)
    values (coalesce(nullif(p->>'fecha', '')::date, current_date), v_cuenta.id, v_monto, coalesce(nullif(p->>'forma', ''), 'transferencia'),
            nullif(trim(p->>'referencia'), ''), v_prov, nullif(p->>'categoria_egreso_id', '')::bigint, nullif(p->>'granja_id', '')::bigint,
            nullif(p->>'area', '')::area_productiva, nullif(p->>'familiar_id', '')::bigint, nullif(trim(p->>'beneficiario'), ''), nullif(trim(p->>'notas'), ''))
    returning id into v_id;
  else
    update egresos set fecha = coalesce(nullif(p->>'fecha', '')::date, fecha), cuenta_id = v_cuenta.id, monto = v_monto,
           forma = coalesce(nullif(p->>'forma', ''), forma), referencia = nullif(trim(p->>'referencia'), ''), proveedor_id = v_prov,
           categoria_egreso_id = nullif(p->>'categoria_egreso_id', '')::bigint, granja_id = nullif(p->>'granja_id', '')::bigint,
           area = nullif(p->>'area', '')::area_productiva, familiar_id = nullif(p->>'familiar_id', '')::bigint,
           beneficiario = nullif(trim(p->>'beneficiario'), ''), notas = nullif(trim(p->>'notas'), '')
     where id = p_id;
    if not found then raise exception 'El pago no existe'; end if;
    delete from egreso_aplicaciones where egreso_id = v_id;
  end if;
  for x in select * from jsonb_array_elements(coalesce(p_aplicaciones, '[]')) loop
    if coalesce((x->>'monto')::numeric, 0) <= 0 then continue; end if;
    if nullif(x->>'compra_id', '') is not null then
      select c.total - coalesce((select sum(a.monto) from egreso_aplicaciones a where a.compra_id = c.id), 0), c.moneda
        into v_saldo, v_moneda from compras c where c.id = (x->>'compra_id')::bigint;
    elsif nullif(x->>'llegada_id', '') is not null then
      select l.total - coalesce((select sum(a.monto) from egreso_aplicaciones a where a.llegada_id = l.id), 0), 'MXN'
        into v_saldo, v_moneda from llegadas_mp l where l.id = (x->>'llegada_id')::bigint;
    else
      select ct.monto - coalesce((select sum(a.monto) from egreso_aplicaciones a where a.contrato_id = ct.id), 0)
                      - coalesce((select sum(a.monto) from egreso_aplicaciones a join compras c on c.id = a.compra_id where c.contrato_id = ct.id), 0), ct.moneda
        into v_saldo, v_moneda from contratos_proveedor ct where ct.id = (x->>'contrato_id')::bigint;
    end if;
    if v_saldo is null then raise exception 'No existe a lo que se aplica el pago'; end if;
    if v_moneda <> v_cuenta.moneda then raise exception 'La cuenta es en % y la compra en %', v_cuenta.moneda, v_moneda; end if;
    if (x->>'monto')::numeric > v_saldo + 0.005 then raise exception 'Se aplica % y solo se deben %', x->>'monto', round(v_saldo, 2); end if;
    insert into egreso_aplicaciones (egreso_id, compra_id, factura_id, llegada_id, contrato_id, monto)
    values (v_id, nullif(x->>'compra_id', '')::bigint, nullif(x->>'factura_id', '')::bigint, nullif(x->>'llegada_id', '')::bigint,
            nullif(x->>'contrato_id', '')::bigint, (x->>'monto')::numeric);
  end loop;
  return v_id;
end $$;

create or replace function fijar_comprobantes(p_egreso bigint, p_rutas text[]) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not puede_capturar('compras') then raise exception 'No tienes permiso'; end if;
  update egresos set comprobantes = coalesce(p_rutas, '{}') where id = p_egreso;
end $$;

create or replace function eliminar_egreso(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not puede_capturar('compras') then raise exception 'No tienes permiso'; end if;
  if (select revisado from egresos where id = p_id) and not es_admin() then raise exception 'El dueño ya revisó este pago; solo el administrador lo quita'; end if;
  delete from egresos where id = p_id;
end $$;

-- Revisión del dueño: revisado, con duda y comentario.
create or replace function revisar_egreso(p_id bigint, p_revisado boolean, p_duda boolean, p_comentario text default null) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not soy_revisor_pagos() then raise exception 'Solo el dueño revisa los pagos'; end if;
  update egresos set revisado = coalesce(p_revisado, false), duda = coalesce(p_duda, false), comentario_revision = nullif(trim(p_comentario), ''),
         revisado_por = auth.uid(), revisado_en = now()
   where id = p_id;
end $$;

-- Contratos con proveedor. p {fecha, proveedor_id | proveedor_nombre, empresa_factura_id, descripcion, monto, moneda, granja_id, area, cerrado, notas}
create or replace function guardar_contrato_proveedor(p jsonb, p_id bigint default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint;
begin
  if not puede_capturar('compras') then raise exception 'No tienes permiso'; end if;
  if p_id is null then
    insert into contratos_proveedor (fecha, proveedor_id, empresa_factura_id, descripcion, monto, moneda, granja_id, area, cerrado, notas)
    values (coalesce(nullif(p->>'fecha', '')::date, current_date), proveedor_de(p), nullif(p->>'empresa_factura_id', '')::bigint, trim(p->>'descripcion'),
            (p->>'monto')::numeric, coalesce(nullif(p->>'moneda', ''), 'MXN'), nullif(p->>'granja_id', '')::bigint, nullif(p->>'area', '')::area_productiva,
            coalesce((p->>'cerrado')::boolean, false), nullif(trim(p->>'notas'), ''))
    returning id into v_id;
  else
    update contratos_proveedor set fecha = coalesce(nullif(p->>'fecha', '')::date, fecha), proveedor_id = proveedor_de(p),
           empresa_factura_id = nullif(p->>'empresa_factura_id', '')::bigint, descripcion = trim(p->>'descripcion'), monto = (p->>'monto')::numeric,
           moneda = coalesce(nullif(p->>'moneda', ''), moneda), granja_id = nullif(p->>'granja_id', '')::bigint,
           area = nullif(p->>'area', '')::area_productiva, cerrado = coalesce((p->>'cerrado')::boolean, cerrado), notas = nullif(trim(p->>'notas'), '')
     where id = p_id returning id into v_id;
  end if;
  return v_id;
end $$;

create or replace function guardar_traspaso(p jsonb, p_id bigint default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint;
begin
  if not puede_capturar('compras') then raise exception 'No tienes permiso'; end if;
  if p_id is null then
    insert into traspasos (fecha, cuenta_origen_id, cuenta_destino_id, monto, monto_destino, notas)
    values (coalesce(nullif(p->>'fecha', '')::date, current_date), (p->>'cuenta_origen_id')::bigint, (p->>'cuenta_destino_id')::bigint,
            (p->>'monto')::numeric, nullif(p->>'monto_destino', '')::numeric, nullif(trim(p->>'notas'), ''))
    returning id into v_id;
  else
    update traspasos set fecha = (p->>'fecha')::date, cuenta_origen_id = (p->>'cuenta_origen_id')::bigint, cuenta_destino_id = (p->>'cuenta_destino_id')::bigint,
           monto = (p->>'monto')::numeric, monto_destino = nullif(p->>'monto_destino', '')::numeric, notas = nullif(trim(p->>'notas'), '')
     where id = p_id returning id into v_id;
  end if;
  return v_id;
end $$;

create or replace function eliminar_traspaso(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not puede_capturar('compras') then raise exception 'No tienes permiso'; end if;
  delete from traspasos where id = p_id;
end $$;

-- Saldo inicial de una cuenta y su razón social (administrador).
create or replace function configurar_cuenta(p_cuenta bigint, p_saldo numeric, p_fecha date, p_empresa bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not es_admin() then raise exception 'Solo el administrador configura las cuentas'; end if;
  update cuentas_bancarias set saldo_inicial = coalesce(p_saldo, 0), fecha_saldo = p_fecha, empresa_factura_id = coalesce(p_empresa, empresa_factura_id)
   where id = p_cuenta;
end $$;

create or replace function guardar_rfc_empresa(p_empresa bigint, p_rfc text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not es_admin() then raise exception 'Solo el administrador'; end if;
  update empresas_factura set rfc = upper(nullif(trim(p_rfc), '')) where id = p_empresa;
end $$;

-- ---------- Cuentas: movimientos y saldo ----------
-- Entradas: ventas de contado, anticipos y cobros a clientes (a esa cuenta), traspasos que llegan.
-- Salidas: egresos y traspasos que salen. Desde la fecha del saldo inicial (si no hay, desde siempre).
create or replace function movimientos_cuenta(p_cuenta bigint, p_desde date default null, p_hasta date default null)
returns table (fecha date, tipo text, origen_id bigint, concepto text, entrada numeric, salida numeric)
language sql stable security definer set search_path = public as $$
  with c as (select * from cuentas_bancarias where id = p_cuenta)
  select m.fecha, m.tipo, m.origen_id, m.concepto, m.entrada::numeric, m.salida::numeric from (
    select v.fecha, 'venta'::text, v.id, 'Venta de contado · ' || coalesce(v.cliente, ''), v.total, 0::numeric
    from v_ventas v, c where v.cuenta_id = c.id and v.forma_pago = 'contado' and v.total > 0
    union all
    select v.fecha, 'anticipo', v.id, 'Anticipo · ' || coalesce(v.cliente, ''), v.anticipo, 0 from v_ventas v, c
    where v.cuenta_id = c.id and v.forma_pago = 'credito' and v.anticipo > 0
    union all
    select p.fecha, 'cobro', p.id, 'Pago de cliente · ' || coalesce(p.cliente, ''), p.monto, 0 from v_pagos p, c where p.cuenta_id = c.id
    union all
    select x.fecha, 'egreso', x.id, coalesce(x.proveedor, x.categoria, 'Egreso') || coalesce(' · ' || x.aplicado_a, '') || coalesce(' · ' || x.familiar, ''),
           0, x.monto from v_egresos x, c where x.cuenta_id = c.id
    union all
    select t.fecha, 'traspaso', t.id, 'Traspaso de ' || o.nombre, coalesce(t.monto_destino, t.monto), 0
    from traspasos t join cuentas_bancarias o on o.id = t.cuenta_origen_id, c where t.cuenta_destino_id = c.id
    union all
    select t.fecha, 'traspaso', t.id, 'Traspaso a ' || d.nombre, 0, t.monto
    from traspasos t join cuentas_bancarias d on d.id = t.cuenta_destino_id, c where t.cuenta_origen_id = c.id
  ) m (fecha, tipo, origen_id, concepto, entrada, salida), c
  where (puede_ver('compras') or puede_ver('cobranza') or soy_revisor_pagos())
    and (c.fecha_saldo is null or m.fecha >= c.fecha_saldo)
    and (p_desde is null or m.fecha >= p_desde) and (p_hasta is null or m.fecha <= p_hasta)
  order by m.fecha, m.tipo, m.origen_id;
$$;

create or replace function saldos_cuentas()
returns table (cuenta_id bigint, cuenta text, tipo text, banco text, moneda text, razon_social text, saldo_inicial numeric, fecha_saldo date,
               entradas numeric, salidas numeric, saldo numeric, ultimo_movimiento date)
language sql stable security definer set search_path = public as $$
  select c.id, c.nombre, c.tipo, c.banco, c.moneda, e.nombre, c.saldo_inicial, c.fecha_saldo,
         coalesce(sum(m.entrada), 0), coalesce(sum(m.salida), 0), c.saldo_inicial + coalesce(sum(m.entrada), 0) - coalesce(sum(m.salida), 0), max(m.fecha)
  from cuentas_bancarias c left join empresas_factura e on e.id = c.empresa_factura_id
  left join lateral movimientos_cuenta(c.id) m on true
  where c.activa and (puede_ver('compras') or puede_ver('cobranza') or soy_revisor_pagos())
  group by c.id, c.nombre, c.tipo, c.banco, c.moneda, e.nombre, c.saldo_inicial, c.fecha_saldo
  order by e.nombre nulls last, c.nombre;
$$;

-- ---------- Familia ----------
-- Lo de cada hermano: sus egresos directos + la parte igual de los egresos de la familia sin hermano.
create or replace function saldos_familia(p_desde date default null, p_hasta date default null)
returns table (familiar_id bigint, familiar text, directo numeric, parte_general numeric, total numeric, movimientos bigint)
language sql stable security definer set search_path = public as $$
  with fam as (
    select x.* from egresos x join categorias_egreso c on c.id = x.categoria_egreso_id
    where c.nombre = 'Familia' and (p_desde is null or x.fecha >= p_desde) and (p_hasta is null or x.fecha <= p_hasta)
  ), gen as (select coalesce(sum(monto), 0) as monto from fam where familiar_id is null),
  n as (select count(*) as n from familiares where activo)
  select f.id, f.nombre, coalesce(sum(x.monto), 0), round((select monto from gen) / nullif((select n from n), 0), 2),
         coalesce(sum(x.monto), 0) + round((select monto from gen) / nullif((select n from n), 0), 2), count(x.id)
  from familiares f left join fam x on x.familiar_id = f.id
  where f.activo and (puede_ver('compras') or soy_revisor_pagos())
  group by f.id, f.nombre order by f.id;
$$;

-- ---------- Generales por prorratear ----------
-- Todo lo que no se cargó a un área: compras y egresos generales o de la granja sin área, gastos de granja sin área y
-- salidas de almacén sin área. Sirve para tener criterios al repartirlos después.
create or replace function generales_por_prorratear(p_desde date, p_hasta date)
returns table (fecha date, origen text, origen_id bigint, granja text, concepto text, rubro text, importe numeric, detalle text)
language sql stable security definer set search_path = public as $$
  select * from (
    select c.fecha, 'compra'::text, c.id, g.nombre, r.concepto, r.rubro, round(r.importe * coalesce(c.tipo_cambio, 1), 2),
           p.nombre || ' · ' || case c.destino when 'planta' then 'planta' when 'general' then 'empresa' else 'granja sin área' end
    from compras c join compra_renglones r on r.compra_id = c.id join proveedores p on p.id = c.proveedor_id left join granjas g on g.id = c.granja_id
    where (c.destino = 'general' or (c.destino = 'granja' and c.area is null))
    union all
    select x.fecha, 'egreso', x.id, g.nombre, ce.nombre || coalesce(' · ' || x.beneficiario, ''), ce.rubro,
           x.monto - coalesce((select sum(a.monto) from egreso_aplicaciones a where a.egreso_id = x.id), 0),
           coalesce(pr.nombre, '') || coalesce(' · ' || x.notas, '')
    from egresos x join categorias_egreso ce on ce.id = x.categoria_egreso_id left join granjas g on g.id = x.granja_id
    left join proveedores pr on pr.id = x.proveedor_id
    where x.area is null and ce.rubro is not null
    union all
    select x.fecha, 'gasto de granja', x.id, g.nombre, x.concepto, x.rubro, x.monto, coalesce(x.notas, '')
    from gastos_granja x join granjas g on g.id = x.granja_id where x.area is null
    union all
    select m.fecha, 'salida de almacén', m.origen_id, g.nombre, a.nombre, rubro_costo(a.categoria), round(-m.cantidad * coalesce(m.costo_unitario, 0), 2), al.nombre
    from movimientos_alm m join articulos a on a.id = m.articulo_id join almacenes al on al.id = m.almacen_id left join granjas g on g.id = m.granja_id
    where m.tipo = 'salida' and m.area is null and m.granja_id is not null
  ) t (fecha, origen, origen_id, granja, concepto, rubro, importe, detalle)
  where t.fecha between p_desde and p_hasta and t.importe > 0 and (puede_ver('compras') or soy_revisor_pagos())
  order by t.fecha desc, t.origen;
$$;

-- ---------- Revisión del dueño ----------
create or replace function egresos_revision(p_desde date, p_hasta date)
returns setof v_egresos
language sql stable security definer set search_path = public as $$
  select * from v_egresos where soy_revisor_pagos() and fecha between p_desde and p_hasta order by fecha desc, id desc;
$$;

-- ---------- Costos: las compras y egresos con granja también son de la granja ----------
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

-- Crianza: la compra de pollita sale de las compras ligadas a la parvada (si no hay, del costo capturado en la parvada);
-- las compras y egresos de la granja de crianza (área aves) se reparten como los demás gastos.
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
    select rubro_costo(a.categoria), -m.cantidad * coalesce(m.costo_unitario, 0) * pt.f
      from movimientos_alm m join articulos a on a.id = m.articulo_id join parte pt on pt.fecha = m.fecha
     where m.tipo = 'salida' and m.granja_id = v_g and m.area = 'aves'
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

-- ---------- Storage: XML/PDF de facturas (bucket 'facturas') y comprobantes de pago (bucket 'comprobantes') ----------
do $$ begin
  if exists (select 1 from information_schema.schemata where schema_name = 'storage') then
    insert into storage.buckets (id, name, public) values ('comprobantes', 'comprobantes', false) on conflict (id) do nothing;
    drop policy if exists facturas_leer on storage.objects;
    drop policy if exists facturas_subir on storage.objects;
    execute $p$create policy facturas_leer on storage.objects for select to authenticated
      using (bucket_id = 'facturas' and (puede_ver('almacen') or puede_ver('almacen_granja') or puede_ver('compras') or soy_revisor_pagos()))$p$;
    execute $p$create policy facturas_subir on storage.objects for insert to authenticated
      with check (bucket_id = 'facturas' and (puede_capturar('almacen') or puede_capturar('almacen_granja') or puede_capturar('compras')))$p$;
    drop policy if exists comprobantes_leer on storage.objects;
    drop policy if exists comprobantes_subir on storage.objects;
    execute $p$create policy comprobantes_leer on storage.objects for select to authenticated
      using (bucket_id = 'comprobantes' and (puede_ver('compras') or soy_revisor_pagos()))$p$;
    execute $p$create policy comprobantes_subir on storage.objects for insert to authenticated
      with check (bucket_id = 'comprobantes' and puede_capturar('compras'))$p$;
  end if;
end $$;

revoke execute on function proveedor_de(jsonb), guardar_compra(jsonb, jsonb, jsonb, bigint), eliminar_compra(bigint), compras_por_llegar(),
  recibir_compra(bigint, date, jsonb, text), llegadas_por_pagar(boolean), guardar_egreso(jsonb, jsonb, bigint), fijar_comprobantes(bigint, text[]),
  eliminar_egreso(bigint), revisar_egreso(bigint, boolean, boolean, text), guardar_contrato_proveedor(jsonb, bigint), guardar_traspaso(jsonb, bigint),
  eliminar_traspaso(bigint), configurar_cuenta(bigint, numeric, date, bigint), guardar_rfc_empresa(bigint, text), movimientos_cuenta(bigint, date, date),
  saldos_cuentas(), saldos_familia(date, date), generales_por_prorratear(date, date), egresos_revision(date, date), soy_revisor_pagos(),
  entradas_granja(bigint, date, date), costo_crianza(bigint) from anon;

-- >>>>>>>>>> migrations/0038_factura_varias_ventas.sql
-- =====================================================================
-- 0038_factura_varias_ventas.sql — Una factura para varias ventas (p. ej. Surexport paga 5–6 ventas de berries juntas).
--
--   facturar_ventas(numero, razón social, fecha, [venta_id…]): a cada venta (del mismo cliente y moneda) le pone la factura
--   con ese número por lo que le falta facturar. Así el estado de la factura, los pagos por factura y la cobranza siguen
--   funcionando venta por venta, y en Cobranza se puede pagar "la factura completa" de una vez.
-- =====================================================================

create or replace function facturar_ventas(p_numero text, p_empresa bigint, p_fecha date, p_ventas bigint[]) returns int
language plpgsql security definer set search_path = public as $$
declare v_id bigint; v_falta numeric; n int := 0;
begin
  if not puede_capturar_ventas() then raise exception 'No tienes permiso para facturar ventas'; end if;
  if nullif(trim(p_numero), '') is null then raise exception 'Escribe el número de la factura'; end if;
  if coalesce(array_length(p_ventas, 1), 0) = 0 then raise exception 'Elige las ventas'; end if;
  if (select count(distinct (cliente_id, moneda)) from ventas where id = any (p_ventas)) > 1 then
    raise exception 'Las ventas deben ser del mismo cliente y moneda';
  end if;
  foreach v_id in array p_ventas loop
    select v.total - coalesce((select sum(f.monto) from venta_facturas f where f.venta_id = v.id and f.numero <> trim(p_numero)), 0)
      into v_falta from v_ventas v where v.id = v_id;
    if v_falta is null then raise exception 'La venta % no existe', v_id; end if;
    if v_falta <= 0.005 then raise exception 'La venta % ya está facturada completa', v_id; end if;
    update venta_facturas set empresa_factura_id = p_empresa, monto = round(v_falta, 2), fecha = coalesce(p_fecha, fecha)
     where venta_id = v_id and numero = trim(p_numero);
    if not found then
      insert into venta_facturas (venta_id, numero, empresa_factura_id, monto, fecha)
      values (v_id, trim(p_numero), p_empresa, round(v_falta, 2), coalesce(p_fecha, current_date));
    end if;
    update ventas set factura = (select string_agg(numero, ', ' order by id) from venta_facturas where venta_id = v_id) where id = v_id;
    n := n + 1;
  end loop;
  return n;
end $$;
revoke execute on function facturar_ventas(text, bigint, date, bigint[]) from anon;

-- >>>>>>>>>> migrations/0039_correcciones_almacen.sql
-- 0039: Almacén → "Artículos y precios": corregir artículos y costos con bitácora, y compras por paquete.
--  * En almacén todo se cuenta por PIEZA. Lo que se compra en paquete (caja de 100 agujas) se captura en la compra como
--    paquetes + "piezas por paquete": al recibir entran cantidad × piezas, a precio ÷ piezas.
--  * articulos.piezas_por_paquete = cuántas trae el paquete en que se compra (lo sugiere en la siguiente compra).
--  * corregir_articulo_alm() y corregir_costo_alm() dejan bitácora en correcciones_alm (quién, cuándo, antes y después).
--    Corregir el costo cambia el costo del INVENTARIO INICIAL y recalcula el kárdex (salidas pasadas quedan con el costo bueno).

alter table articulos add column if not exists piezas_por_paquete numeric(12,3) check (piezas_por_paquete > 0);
alter table compra_renglones add column if not exists piezas_por_unidad numeric(12,3) not null default 1 check (piezas_por_unidad > 0);

create table if not exists correcciones_alm (
  id           bigint generated always as identity primary key,
  creado_en    timestamptz not null default now(),
  usuario_id   uuid references auth.users (id) default auth.uid(),
  articulo_id  bigint not null references articulos (id) on delete cascade,
  almacen_id   bigint references almacenes (id) on delete cascade,
  campo        text not null,
  antes        text,
  despues      text,
  motivo       text
);
create index if not exists correcciones_alm_articulo on correcciones_alm (articulo_id);
alter table correcciones_alm enable row level security;
drop policy if exists leer on correcciones_alm;
create policy leer on correcciones_alm for select to authenticated using (puede_ver('almacen'));

create or replace view v_correcciones_alm with (security_invoker = true) as
select c.id, c.creado_en, c.articulo_id, a.nombre as articulo, a.codigo, c.almacen_id, al.nombre as almacen,
       c.campo, c.antes, c.despues, c.motivo, p.nombre as usuario
from correcciones_alm c join articulos a on a.id = c.articulo_id
left join almacenes al on al.id = c.almacen_id left join perfiles p on p.id = c.usuario_id;

-- Corrige datos del artículo. p = {nombre, codigo, unidad, categoria, minimo, piezas_por_paquete, activo, revisado} (solo los que vengan;
-- revisado = aceptar un artículo nuevo, solo el administrador).
create or replace function corregir_articulo_alm(p_articulo bigint, p jsonb, p_motivo text default null) returns void
language plpgsql security definer set search_path = public as $$
declare v_a articulos; k text; v_antes text; v_nuevo text; v_igual boolean;
begin
  if not puede_capturar('almacen') then raise exception 'No tienes permiso para corregir artículos'; end if;
  select * into v_a from articulos where id = p_articulo;
  if v_a.id is null then raise exception 'El artículo no existe'; end if;
  if p ? 'revisado' and not es_admin() then raise exception 'Solo el administrador acepta artículos nuevos'; end if;
  if p ? 'nombre' then
    if nullif(trim(p->>'nombre'), '') is null then raise exception 'El nombre no puede quedar vacío'; end if;
    if exists (select 1 from articulos where id <> p_articulo and nombre_normalizado(nombre) = nombre_normalizado(p->>'nombre')) then
      raise exception 'Ya existe otro artículo llamado %', p->>'nombre';
    end if;
  end if;
  if p ? 'codigo' and nullif(trim(p->>'codigo'), '') is not null
     and exists (select 1 from articulos where id <> p_articulo and codigo = upper(trim(p->>'codigo'))) then
    raise exception 'El código % ya es de otro artículo', upper(trim(p->>'codigo'));
  end if;
  foreach k in array array['nombre', 'codigo', 'unidad', 'categoria', 'minimo', 'piezas_por_paquete', 'activo', 'revisado'] loop
    if not p ? k then continue; end if;
    v_antes := to_jsonb(v_a)->>k;
    v_nuevo := case k when 'nombre' then regexp_replace(upper(trim(p->>k)), '\s+', ' ', 'g')
                      when 'codigo' then upper(nullif(trim(p->>k), ''))
                      when 'unidad' then coalesce(nullif(trim(p->>k), ''), 'pieza')
                      else nullif(trim(p->>k), '') end;
    if k in ('minimo', 'piezas_por_paquete') then v_igual := v_antes::numeric is not distinct from v_nuevo::numeric;
    else v_igual := v_nuevo is not distinct from v_antes; end if;
    if v_igual then continue; end if;
    execute format('update articulos set %I = $1::%s where id = $2', k,
                   case k when 'minimo' then 'numeric' when 'piezas_por_paquete' then 'numeric' when 'activo' then 'boolean' when 'revisado' then 'boolean' else 'text' end)
      using v_nuevo, p_articulo;
    insert into correcciones_alm (articulo_id, campo, antes, despues, motivo) values (p_articulo, k, v_antes, v_nuevo, nullif(trim(p_motivo), ''));
  end loop;
end $$;

-- Corrige el costo unitario del inventario inicial de un artículo (null = sin costo). p_almacen null = todos los almacenes
-- donde tenga inventario inicial y donde el usuario puede capturar. Devuelve cuántos almacenes cambió.
create or replace function corregir_costo_alm(p_articulo bigint, p_costo numeric, p_almacen bigint default null, p_motivo text default null)
returns integer
language plpgsql security definer set search_path = public as $$
declare r record; n integer := 0;
begin
  if p_costo is not null and p_costo < 0 then raise exception 'El costo no puede ser negativo'; end if;
  for r in select i.almacen_id, i.costo_unitario from inventario_inicial_alm i
           where i.articulo_id = p_articulo and (p_almacen is null or i.almacen_id = p_almacen) and almacen_capturar(i.almacen_id) loop
    if r.costo_unitario is not distinct from round(p_costo, 4) then continue; end if;
    update inventario_inicial_alm set costo_unitario = round(p_costo, 4) where almacen_id = r.almacen_id and articulo_id = p_articulo;
    update movimientos_alm set costo_unitario = round(p_costo, 4)
     where origen = 'inicial' and almacen_id = r.almacen_id and articulo_id = p_articulo;
    perform recalcular_alm(r.almacen_id, p_articulo);
    insert into correcciones_alm (articulo_id, almacen_id, campo, antes, despues, motivo)
    values (p_articulo, r.almacen_id, 'costo', r.costo_unitario::text, round(p_costo, 4)::text, nullif(trim(p_motivo), ''));
    n := n + 1;
  end loop;
  if n = 0 and not exists (select 1 from inventario_inicial_alm i where i.articulo_id = p_articulo
                           and (p_almacen is null or i.almacen_id = p_almacen) and almacen_capturar(i.almacen_id)) then
    raise exception 'Este artículo no tiene inventario inicial en ese almacén: su costo viene de sus entradas (corrígelo en la entrada) o usa "Actualizar inventario"';
  end if;
  return n;
end $$;

-- Costo del inventario inicial por artículo (para la pantalla de correcciones).
create or replace function costos_iniciales_alm(p_almacen bigint)
returns table (articulo_id bigint, cantidad numeric, costo_unitario numeric)
language sql stable security definer set search_path = public as $$
  select i.articulo_id, i.cantidad, i.costo_unitario from inventario_inicial_alm i
  where i.almacen_id = p_almacen and almacen_ver(p_almacen);
$$;

-- guardar_compra: igual que 0037 + piezas_por_unidad por renglón (recuerda las piezas por paquete en el artículo).
create or replace function guardar_compra(p_compra jsonb, p_renglones jsonb, p_facturas jsonb default null, p_id bigint default null)
returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint := p_id; v_prov bigint; v_destino text := p_compra->>'destino'; x jsonb; v_art bigint; v_fac bigint;
        v_moneda text := coalesce(nullif(p_compra->>'moneda', ''), 'MXN'); v_piezas numeric;
begin
  if not puede_capturar('compras') then raise exception 'No tienes permiso para capturar compras'; end if;
  v_prov := proveedor_de(p_compra);
  if v_destino not in ('almacen', 'planta', 'granja', 'general') then raise exception 'Elige a dónde va la compra'; end if;
  if v_destino = 'almacen' and nullif(p_compra->>'almacen_id', '') is null then raise exception 'Elige el almacén'; end if;
  if v_destino = 'granja' and nullif(p_compra->>'granja_id', '') is null then raise exception 'Elige la granja'; end if;
  if v_moneda = 'USD' and nullif(p_compra->>'tipo_cambio', '') is null then raise exception 'Escribe el tipo de cambio'; end if;
  if p_id is null then
    insert into compras (fecha, proveedor_id, empresa_factura_id, moneda, tipo_cambio, destino, almacen_id, granja_id, area, lote_id,
                         contrato_id, forma_pago, entrega, notas)
    values (coalesce(nullif(p_compra->>'fecha', '')::date, current_date), v_prov, nullif(p_compra->>'empresa_factura_id', '')::bigint, v_moneda,
            nullif(p_compra->>'tipo_cambio', '')::numeric, v_destino,
            case when v_destino = 'almacen' then (p_compra->>'almacen_id')::bigint end,
            case when v_destino = 'granja' then (p_compra->>'granja_id')::bigint end,
            case when v_destino = 'granja' then nullif(p_compra->>'area', '')::area_productiva end,
            nullif(p_compra->>'lote_id', '')::bigint, nullif(p_compra->>'contrato_id', '')::bigint,
            coalesce(nullif(p_compra->>'forma_pago', ''), 'credito'),
            case when v_destino = 'almacen' then 'por_llegar' else coalesce(nullif(p_compra->>'entrega', ''), 'llego') end,
            nullif(trim(p_compra->>'notas'), ''))
    returning id into v_id;
  else
    if p_renglones is not null and exists (select 1 from compra_renglones where compra_id = p_id and cantidad_recibida > 0) then
      raise exception 'El almacén ya recibió parte de esta compra; sus artículos ya no se cambian aquí';
    end if;
    update compras set fecha = coalesce(nullif(p_compra->>'fecha', '')::date, fecha), proveedor_id = v_prov,
           empresa_factura_id = nullif(p_compra->>'empresa_factura_id', '')::bigint, moneda = v_moneda,
           tipo_cambio = nullif(p_compra->>'tipo_cambio', '')::numeric, destino = v_destino,
           almacen_id = case when v_destino = 'almacen' then (p_compra->>'almacen_id')::bigint end,
           granja_id = case when v_destino = 'granja' then (p_compra->>'granja_id')::bigint end,
           area = case when v_destino = 'granja' then nullif(p_compra->>'area', '')::area_productiva end,
           lote_id = nullif(p_compra->>'lote_id', '')::bigint, contrato_id = nullif(p_compra->>'contrato_id', '')::bigint,
           forma_pago = coalesce(nullif(p_compra->>'forma_pago', ''), forma_pago),
           entrega = case when v_destino = 'almacen' then case when entrega in ('parcial', 'llego') then entrega else 'por_llegar' end
                          else coalesce(nullif(p_compra->>'entrega', ''), entrega) end,
           notas = nullif(trim(p_compra->>'notas'), '')
     where id = p_id;
    if not found then raise exception 'La compra no existe'; end if;
  end if;

  if p_renglones is not null then
    if jsonb_array_length(p_renglones) = 0 then raise exception 'La compra necesita al menos un renglón'; end if;
    delete from compra_renglones where compra_id = v_id;
    for x in select * from jsonb_array_elements(p_renglones) loop
      v_piezas := case when v_destino = 'almacen' then coalesce(nullif(x->>'piezas_por_unidad', '')::numeric, 1) else 1 end;
      if v_piezas <= 0 then raise exception 'Las piezas por paquete deben ser mayores a cero'; end if;
      v_art := nullif(x->>'articulo_id', '')::bigint;
      if v_art is null and nullif(trim(x->>'articulo_nuevo'), '') is not null then   -- artículo nuevo: se da de alta para revisión
        select id into v_art from articulos where nombre_normalizado(nombre) = nombre_normalizado(x->>'articulo_nuevo');
        if v_art is null then
          insert into articulos (nombre, unidad, categoria, revisado, creado_por)
          values (regexp_replace(upper(trim(x->>'articulo_nuevo')), '\s+', ' ', 'g'),
                  case when v_piezas > 1 then 'pieza' else coalesce(nullif(trim(x->>'unidad'), ''), 'pieza') end,
                  coalesce(nullif(x->>'categoria', ''), 'otro'), false, auth.uid())
          returning id into v_art;
        end if;
      end if;
      if v_destino = 'almacen' and v_art is null then raise exception 'Cada renglón de una compra para almacén debe ser un artículo del catálogo'; end if;
      if nullif(x->>'rubro', '') is not null and not (x->>'rubro' = any (rubros_costo())) then raise exception 'Rubro no válido: %', x->>'rubro'; end if;
      insert into compra_renglones (compra_id, articulo_id, concepto, rubro, cantidad, unidad, precio, lleva_iva, piezas_por_unidad)
      values (v_id, v_art, coalesce(nullif(trim(x->>'concepto'), ''), (select nombre from articulos where id = v_art)),
              case when v_art is not null then coalesce(nullif(x->>'rubro', ''), (select rubro_costo(categoria) from articulos where id = v_art)) else nullif(x->>'rubro', '') end,
              (x->>'cantidad')::numeric, nullif(trim(x->>'unidad'), ''), coalesce((x->>'precio')::numeric, 0),
              coalesce((x->>'lleva_iva')::boolean, true), v_piezas);
      if v_destino = 'almacen' and v_piezas > 1 then
        update articulos set piezas_por_paquete = v_piezas where id = v_art and piezas_por_paquete is distinct from v_piezas;
      end if;
    end loop;
  end if;
  update compras c set subtotal = t.s, iva = t.i, total = t.s + t.i
    from (select coalesce(sum(importe), 0) as s, coalesce(sum(iva), 0) as i from compra_renglones where compra_id = v_id) t where c.id = v_id;

  if p_facturas is not null then
    delete from facturas_proveedor where compra_id = v_id
      and id not in (select (y->>'id')::bigint from jsonb_array_elements(p_facturas) y where nullif(y->>'id', '') is not null)
      and not exists (select 1 from egreso_aplicaciones a where a.factura_id = facturas_proveedor.id);
    for x in select * from jsonb_array_elements(p_facturas) loop
      v_fac := nullif(x->>'id', '')::bigint;
      if v_fac is null and nullif(x->>'uuid', '') is not null then select id into v_fac from facturas_proveedor where uuid = upper(x->>'uuid'); end if;
      if v_fac is not null and (select compra_id from facturas_proveedor where id = v_fac) is distinct from v_id
         and (select compra_id from facturas_proveedor where id = v_fac) is not null then
        raise exception 'La factura % ya está en la compra #%', coalesce(x->>'folio', x->>'uuid'), (select compra_id from facturas_proveedor where id = v_fac);
      end if;
      if v_fac is null then
        insert into facturas_proveedor (proveedor_id, empresa_factura_id, compra_id, contrato_id, serie, folio, uuid, fecha, moneda, subtotal, iva, total,
                                        xml_ruta, pdf_ruta, notas)
        values (v_prov, nullif(p_compra->>'empresa_factura_id', '')::bigint, v_id, nullif(p_compra->>'contrato_id', '')::bigint,
                nullif(trim(x->>'serie'), ''), nullif(trim(x->>'folio'), ''), upper(nullif(trim(x->>'uuid'), '')),
                coalesce(nullif(x->>'fecha', '')::date, nullif(p_compra->>'fecha', '')::date), v_moneda,
                nullif(x->>'subtotal', '')::numeric, nullif(x->>'iva', '')::numeric, nullif(x->>'total', '')::numeric,
                nullif(x->>'xml_ruta', ''), nullif(x->>'pdf_ruta', ''), nullif(trim(x->>'notas'), ''));
      else
        update facturas_proveedor set proveedor_id = v_prov, empresa_factura_id = nullif(p_compra->>'empresa_factura_id', '')::bigint, compra_id = v_id,
               serie = nullif(trim(x->>'serie'), ''), folio = nullif(trim(x->>'folio'), ''), uuid = upper(nullif(trim(x->>'uuid'), '')),
               fecha = coalesce(nullif(x->>'fecha', '')::date, fecha), moneda = v_moneda, subtotal = nullif(x->>'subtotal', '')::numeric,
               iva = nullif(x->>'iva', '')::numeric, total = nullif(x->>'total', '')::numeric,
               xml_ruta = coalesce(nullif(x->>'xml_ruta', ''), xml_ruta), pdf_ruta = coalesce(nullif(x->>'pdf_ruta', ''), pdf_ruta),
               notas = nullif(trim(x->>'notas'), '')
         where id = v_fac;
      end if;
    end loop;
  end if;
  return v_id;
end $$;

-- "Por llegar" muestra también las piezas por paquete (cambia el tipo de resultado: se vuelve a crear).
drop function if exists compras_por_llegar();
create function compras_por_llegar()
returns table (compra_id bigint, fecha date, proveedor text, almacen_id bigint, almacen text, facturas text, renglon_id bigint, articulo_id bigint,
               articulo text, unidad text, cantidad numeric, recibida numeric, pendiente numeric, dias int, piezas_por_unidad numeric)
language sql stable security definer set search_path = public as $$
  select c.id, c.fecha, p.nombre, c.almacen_id, a.nombre,
         (select string_agg(coalesce(f.folio, left(f.uuid, 8)), ', ') from facturas_proveedor f where f.compra_id = c.id),
         r.id, r.articulo_id, ar.nombre, ar.unidad, r.cantidad, r.cantidad_recibida, r.cantidad - r.cantidad_recibida, current_date - c.fecha,
         r.piezas_por_unidad
  from compras c join proveedores p on p.id = c.proveedor_id join almacenes a on a.id = c.almacen_id
  join compra_renglones r on r.compra_id = c.id join articulos ar on ar.id = r.articulo_id
  where c.destino = 'almacen' and c.entrega in ('por_llegar', 'parcial') and r.cantidad_recibida < r.cantidad
    and (almacen_ver(c.almacen_id) or puede_ver('compras'))
  order by c.fecha, c.id, r.id;
$$;

-- recibir_compra: la cantidad recibida va en las unidades de la compra (paquetes); al almacén entran piezas.
create or replace function recibir_compra(p_compra bigint, p_fecha date, p_renglones jsonb, p_notas text default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_c compras; v_entrada bigint; x jsonb; v_r compra_renglones; v_cant numeric;
begin
  select * into v_c from compras where id = p_compra;
  if v_c.id is null or v_c.destino <> 'almacen' then raise exception 'La compra no es para almacén'; end if;
  if not (almacen_capturar(v_c.almacen_id) or puede_capturar('compras')) then raise exception 'No tienes permiso para recibir en este almacén'; end if;
  insert into entradas_alm (fecha, almacen_id, proveedor_id, factura, notas, compra_id)
  values (coalesce(p_fecha, current_date), v_c.almacen_id, v_c.proveedor_id,
          (select string_agg(coalesce(f.folio, left(f.uuid, 8)), ', ') from facturas_proveedor f where f.compra_id = p_compra),
          coalesce(nullif(trim(p_notas), ''), 'Compra #' || p_compra), p_compra)
  returning id into v_entrada;
  for x in select * from jsonb_array_elements(coalesce(p_renglones, '[]')) loop
    v_cant := coalesce(nullif(x->>'cantidad', '')::numeric, 0);
    if v_cant <= 0 then continue; end if;
    select * into v_r from compra_renglones where id = (x->>'renglon_id')::bigint and compra_id = p_compra;
    if v_r.id is null then raise exception 'El renglón no es de esta compra'; end if;
    if v_r.cantidad_recibida + v_cant > v_r.cantidad * 1.001 then
      raise exception 'De % se compraron % y ya se recibieron %', v_r.concepto, v_r.cantidad, v_r.cantidad_recibida;
    end if;
    insert into entrada_alm_renglones (entrada_id, articulo_id, cantidad, costo_unitario)
    values (v_entrada, v_r.articulo_id, v_cant * v_r.piezas_por_unidad,
            round(v_r.precio * coalesce(v_c.tipo_cambio, 1) / v_r.piezas_por_unidad, 4));
    update compra_renglones set cantidad_recibida = cantidad_recibida + v_cant where id = v_r.id;
  end loop;
  if not exists (select 1 from entrada_alm_renglones where entrada_id = v_entrada) then
    delete from entradas_alm where id = v_entrada;
    raise exception 'Escribe cuánto llegó';
  end if;
  perform sincronizar_alm('entrada', v_entrada);
  update compras set entrega = case when exists (select 1 from compra_renglones where compra_id = p_compra and cantidad_recibida < cantidad) then 'parcial' else 'llego' end
   where id = p_compra;
  return v_entrada;
end $$;

do $$ begin
  revoke execute on function corregir_articulo_alm(bigint, jsonb, text) from anon;
  revoke execute on function corregir_costo_alm(bigint, numeric, bigint, text) from anon;
  revoke execute on function costos_iniciales_alm(bigint) from anon;
  revoke execute on function compras_por_llegar() from anon;
end $$;

-- >>>>>>>>>> migrations/0040_cuentas_bancarias_editar.sql
-- 0040: Cuentas de banco: alta y edición desde Compras y pagos → Cuentas (y desde Ventas/Cobranza).
-- Cada cuenta: tipo (banco o caja), banco, número de cuenta o CLABE, razón social y moneda (pesos o dólares).
-- guardar_cuenta_bancaria(p, id): la pueden usar quien captura compras, ventas o cobranza y el administrador.
--   * El nombre se arma solo si no se escribe: "BBVA · PECUARIA REAL VICTORIA · 1234 (USD)".
--   * La moneda no se cambia si la cuenta ya tiene movimientos. Desactivar una cuenta: solo el administrador.
-- El saldo inicial sigue siendo del administrador (configurar_cuenta).

create or replace function guardar_cuenta_bancaria(p jsonb, p_id bigint default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint := p_id; v_c cuentas_bancarias; v_tipo text := coalesce(nullif(p->>'tipo', ''), 'banco');
        v_banco text := upper(nullif(trim(p->>'banco'), '')); v_num text := nullif(regexp_replace(coalesce(p->>'numero', ''), '\s+', '', 'g'), '');
        v_emp bigint := nullif(p->>'empresa_factura_id', '')::bigint; v_mon text := coalesce(nullif(p->>'moneda', ''), 'MXN');
        v_nombre text := regexp_replace(upper(trim(coalesce(p->>'nombre', ''))), '\s+', ' ', 'g');
begin
  if not (es_admin() or puede_capturar('compras') or puede_capturar_ventas()) then raise exception 'No tienes permiso para dar de alta cuentas'; end if;
  if v_tipo not in ('banco', 'caja') then raise exception 'Tipo de cuenta no válido'; end if;
  if v_mon not in ('MXN', 'USD') then raise exception 'La moneda debe ser pesos o dólares'; end if;
  if v_tipo = 'banco' and v_banco is null then raise exception 'Escribe el banco'; end if;
  if v_tipo = 'banco' and v_emp is null then raise exception 'Elige la razón social de la cuenta'; end if;
  if v_nombre = '' then
    v_nombre := upper(concat_ws(' · ', coalesce(v_banco, 'CAJA'), (select nombre from empresas_factura where id = v_emp),
                               case when v_num is not null then right(v_num, 4) end))
                || case when v_mon = 'USD' then ' (USD)' else '' end;
  end if;
  if exists (select 1 from cuentas_bancarias where nombre_normalizado(nombre) = nombre_normalizado(v_nombre) and id is distinct from p_id) then
    raise exception 'Ya existe una cuenta llamada %', v_nombre;
  end if;
  if p_id is null then
    insert into cuentas_bancarias (nombre, tipo, banco, numero, empresa_factura_id, moneda, creado_por)
    values (v_nombre, v_tipo, v_banco, v_num, v_emp, v_mon, auth.uid())
    returning id into v_id;
  else
    select * into v_c from cuentas_bancarias where id = p_id;
    if v_c.id is null then raise exception 'La cuenta no existe'; end if;
    if v_c.moneda <> v_mon and (exists (select 1 from ventas where cuenta_id = p_id) or exists (select 1 from pagos_cliente where cuenta_id = p_id)
       or exists (select 1 from egresos where cuenta_id = p_id)
       or exists (select 1 from traspasos where cuenta_origen_id = p_id or cuenta_destino_id = p_id)) then
      raise exception 'La cuenta % ya tiene movimientos: no se le puede cambiar la moneda', v_c.nombre;
    end if;
    if p ? 'activa' and (p->>'activa')::boolean is distinct from v_c.activa and not es_admin() then
      raise exception 'Solo el administrador activa o desactiva cuentas';
    end if;
    update cuentas_bancarias set nombre = v_nombre, tipo = v_tipo, banco = v_banco, numero = v_num, empresa_factura_id = v_emp, moneda = v_mon,
           activa = case when p ? 'activa' then (p->>'activa')::boolean else activa end
     where id = p_id;
  end if;
  return v_id;
end $$;
revoke execute on function guardar_cuenta_bancaria(jsonb, bigint) from anon;

-- >>>>>>>>>> datos/0008_precios_y_proveedores.sql
-- Generado por scripts/generar_precios_almacen.py desde docs/compras/Reporte_de_Compras_2026.xlsx. Repetible.
-- (Los proveedores del reporte pasaron a datos/0011_proveedores.sql.)
-- 2) Costo de los artículos del almacén que no tenían precio: promedio de compra 2026 sin IVA.
--    Solo llena costos vacíos del inventario inicial; luego recalcula el kárdex de cada almacén tocado.
with datos (clave, producto_compras, precio) as (values
  ('AL0382', 'BALSAMO BLANCO 240 GRS', 102.82),
  ('AL0105', 'BALSAMO BLANCO 240 GRS', 102.82),
  ('AL0379', 'SUIGEN DONOBAN-10', 882.89),
  ('DIAMAL', 'DIAMAL. ROD CEREAL COSTAL 25KG', 2957.33),
  ('AL0052', 'ECO-THERM POLVO', 2026.31),
  ('AL0053', 'LINCO K 40% POLVO', 922.0),
  ('AL0157', 'LUTALYSE', 289.72),
  ('AL0156', 'DRAXXIN', 1612.86),
  ('AL0152', 'GRIPORK', 400.0),
  ('AL0147', 'PORCILIS COLICLOS 25 DS', 815.09),
  ('AL0146', 'SUISCOX', 370.68),
  ('AL0145', 'PORCILIS PCV', 1450.92),
  ('AL0144', 'CIRCUMVENT PCVM', 1024.44),
  ('AL0143', 'ENTERISOL', 483.0),
  ('AL0141', 'CIRCOVAC 50ML', 1716.0),
  ('AL0139', 'VACUNA CONTRA LA DIARREA EPIDEMICA PORCINA', 4750.0),
  ('AL0140', 'COLLIPEN L.A', 320.0),
  ('AL0138', 'PORCILIS AR-T', 846.89),
  ('AL0137', 'PORCILIS ERY-PARVO+LEPTO', 757.19),
  ('AL0134', 'GENTATIL', 333.0),
  ('AL0132', 'DIBACGEN 250 ML', 233.28),
  ('AL0131', 'POTENCIL 250 ML', 741.6),
  ('AL0130', 'LINCOFLOR', 280.0),
  ('AL0084', 'LINCOESPECTINO 15%', 72.0),
  ('AL0129', 'CRAYON RAIDEX', 30.48),
  ('AL0128', 'CRAYON RAIDEX', 30.48),
  ('AL0127', 'CRAYON RAIDEX', 30.48),
  ('AL0057', 'AEROSOL RAIDEX', 117.0),
  ('AL0058', 'AEROSOL RAIDEX', 117.0),
  ('AL0056', 'AEROSOL RAIDEX', 117.0),
  ('AL0117', 'POLVO OPTICO C/ SULFX', 66.15),
  ('AL0113', 'HISTAFIN 100ML', 136.86),
  ('AL0112', 'SEBACICLINA 50 SOL. INY 500ML', 208.0),
  ('AL0111', 'FORTIUS L.A. 250 ML', 680.0),
  ('AL0099', 'BAMITOL UNGUENTO 200 GRS', 203.11),
  ('AL0097', 'TYLOSIN-200 INY 250 ML', 275.92),
  ('AL0098', 'AMOXIGEN 15% INY', 134.03),
  ('AL0096', 'ECO-FLOR PLUS INY', 72.0),
  ('AL0095', 'MEGLU-ZOO INY 250 ML', 107.1),
  ('AL0094', 'GENTA-ZOO 10%', 147.35),
  ('AL0093', 'AMOXIGEN 15% POLVO', 103.35),
  ('AL0092', 'ENROBROX 10% INY 250 ML', 68.28),
  ('AL0091', 'DIPIRIN-500 INY 250 ML', 99.79),
  ('AL0090', 'ECO-ENFLOX 10 INY 250ML', 68.21),
  ('AL0078', 'ECOX 5%', 77.42),
  ('AL0088', 'IVER-ZOO 1% INY 250 ML', 72.0),
  ('AL0087', 'OXITO-ZOO 20 UI/ML INY 100 ML', 42.82),
  ('AL0086', 'DEXA-ZOO 0.2% INY 100 ML', 41.0),
  ('AL0085', 'CEFTIO-ZOO PLUS INY 100 ML', 55.22),
  ('AL0080', 'ASUNTOL LIQ 1LT', 1513.17),
  ('AL0081', 'TIAMULINA 20%', 145.12),
  ('AL0076', 'VETAZUL', 145.74),
  ('AL0061', 'HEMOTRAT 100 ML', 65.0),
  ('AL0071', 'HEPATONIC 100 ML', 217.3),
  ('AL0067', 'INSECRIN', 824.24),
  ('AL0068', 'TOPAZONE NF AEROSOL 400 ML', 183.38),
  ('AL0066', 'ECO-FLOR 30% INY 100ML', 68.4),
  ('AL0054', 'KARIMULINA 12.5% SOL', 280.0),
  ('AL0051', 'ELECTRO- ZOO', 1569.02),
  ('AL0049', 'AMIDAN VITAMINADO 500ML', 96.12),
  ('AL0047', 'TILMICODES LQ', 2750.0),
  ('AL0044', 'CLEAN DES', 1380.0),
  ('AL0042', 'GLUTALAB REFORT 20 L', 3513.33),
  ('AL0040', 'HIGACUR', 5909.09),
  ('AL0038', 'SELKO ALPHA', 1764.25),
  ('AL0036', 'QUAT DES 20 LTS', 2650.0),
  ('AL0034', 'EXPECTRIM CONCENTRADO', 4020.48),
  ('AL0032', 'ECO-FLOR 10% ORAL DE 20 LTS', 2407.74),
  ('AL0031', 'NORFLORDES 200 LQ', 6720.0),
  ('AL0161', 'DERMOCLEEN DESINFECTANTE', 392.94),
  ('AL0043', 'GERMI-ZOO PLUS', 744.23),
  ('AL0104', 'AGUJA DESECHABLE C/100', 0.6735),
  ('AL0118', 'AGUJA DESECHABLE C/100', 0.6735),
  ('AL0119', 'AGUJA DESECHABLE C/100', 0.6735),
  ('AL0121', 'AGUJA DESECHABLE C/100', 0.6735),
  ('AL0162', 'BOTAS EXTRAS FUERTES', 354.51),
  ('AL0163', 'BOTAS EXTRAS FUERTES', 354.51),
  ('AL0164', 'BOTAS EXTRAS FUERTES', 354.51),
  ('AL0165', 'BOTAS EXTRAS FUERTES', 354.51),
  ('AL0166', 'BOTAS EXTRAS FUERTES', 354.51),
  ('AL0167', 'BOTAS EXTRAS FUERTES', 354.51),
  ('AL0168', 'BOTAS EXTRAS FUERTES', 354.51),
  ('AL0372', 'ROMA DET 10K', 312.49),
  ('AL0159', 'GEL LUBRICANTE', 71.21),
  ('AL0200', 'CINTA DE TEFLON', 8.18),
  ('AL0183', 'TRIANGULO P/AFILAR', 35.35),
  ('AL0178', 'RODILLERAS', 435.34),
  ('AL0179', 'ESTOPA', 59.27),
  ('AL0171', 'TRAPEADOR', 66.53),
  ('AL0169', 'ESCOBAS', 71.91),
  ('AL0170', 'ESCOBAS', 71.91),
  ('AL0195', 'SEGUETAS', 30.17),
  ('AL0218', 'PISTOLA METALICA', 128.35),
  ('AL0220', 'PALA', 285.34),
  ('AL0223', 'RODILLOS DE PINTAR', 39.66),
  ('AL0214', 'VALVULA DE FLOTADOR', 226.25),
  ('AL0023', 'ESLABON FUSIBLE DE ALTA TENSION', 44.47),
  ('AL0009', 'SOQUET DE HULE', 35.37)
), arts as (
  select a.id, d.precio from datos d
  join articulos a on a.codigo = d.clave or (a.codigo is null and nombre_normalizado(a.nombre) = nombre_normalizado(d.clave))
)
update inventario_inicial_alm i set costo_unitario = arts.precio
from arts where i.articulo_id = arts.id and i.costo_unitario is null;

-- 3) Precios que se quitan (se ponen cuando llegue la siguiente factura).
update inventario_inicial_alm i set costo_unitario = null from articulos a
where a.id = i.articulo_id and a.codigo = 'AL0041' and i.costo_unitario = 6200;

-- 4) Piezas por paquete de lo que se compra en caja (en almacén salen por pieza).
update articulos set piezas_por_paquete = 100 where codigo = 'AL0104' and piezas_por_paquete is null;
update articulos set piezas_por_paquete = 100 where codigo = 'AL0118' and piezas_por_paquete is null;
update articulos set piezas_por_paquete = 100 where codigo = 'AL0119' and piezas_por_paquete is null;
update articulos set piezas_por_paquete = 100 where codigo = 'AL0121' and piezas_por_paquete is null;

select sincronizar_alm('inicial', a.id) from almacenes a
where exists (select 1 from inventario_inicial_alm i where i.almacen_id = a.id);

-- >>>>>>>>>> migrations/0041_clabe_cuentas.sql
-- 0041: CLABE interbancaria de cada cuenta (además del número de cuenta). 18 dígitos, única.
alter table cuentas_bancarias add column if not exists clabe text;
create unique index if not exists cuentas_bancarias_clabe on cuentas_bancarias (clabe) where clabe is not null;

-- guardar_cuenta_bancaria: igual que 0040 + clabe (si no viene, se conserva).
create or replace function guardar_cuenta_bancaria(p jsonb, p_id bigint default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint := p_id; v_c cuentas_bancarias; v_tipo text := coalesce(nullif(p->>'tipo', ''), 'banco');
        v_banco text := upper(nullif(trim(p->>'banco'), '')); v_num text := nullif(regexp_replace(coalesce(p->>'numero', ''), '\s+', '', 'g'), '');
        v_clabe text := nullif(regexp_replace(coalesce(p->>'clabe', ''), '[^0-9]', '', 'g'), '');
        v_emp bigint := nullif(p->>'empresa_factura_id', '')::bigint; v_mon text := coalesce(nullif(p->>'moneda', ''), 'MXN');
        v_nombre text := regexp_replace(upper(trim(coalesce(p->>'nombre', ''))), '\s+', ' ', 'g');
begin
  if not (es_admin() or puede_capturar('compras') or puede_capturar_ventas()) then raise exception 'No tienes permiso para dar de alta cuentas'; end if;
  if v_tipo not in ('banco', 'caja') then raise exception 'Tipo de cuenta no válido'; end if;
  if v_mon not in ('MXN', 'USD') then raise exception 'La moneda debe ser pesos o dólares'; end if;
  if v_tipo = 'banco' and v_banco is null then raise exception 'Escribe el banco'; end if;
  if v_clabe is not null and length(v_clabe) <> 18 then raise exception 'La CLABE debe tener 18 dígitos (tiene %)', length(v_clabe); end if;
  if v_clabe is not null and exists (select 1 from cuentas_bancarias where clabe = v_clabe and id is distinct from p_id) then
    raise exception 'La CLABE % ya es de otra cuenta', v_clabe;
  end if;
  if v_tipo = 'banco' and v_emp is null then raise exception 'Elige la razón social de la cuenta'; end if;
  if v_nombre = '' then
    v_nombre := upper(concat_ws(' · ', coalesce(v_banco, 'CAJA'), (select nombre from empresas_factura where id = v_emp),
                               case when v_num is not null then right(v_num, 4) end))
                || case when v_mon = 'USD' then ' (USD)' else '' end;
  end if;
  if exists (select 1 from cuentas_bancarias where nombre_normalizado(nombre) = nombre_normalizado(v_nombre) and id is distinct from p_id) then
    raise exception 'Ya existe una cuenta llamada %', v_nombre;
  end if;
  if p_id is null then
    insert into cuentas_bancarias (nombre, tipo, banco, numero, clabe, empresa_factura_id, moneda, creado_por)
    values (v_nombre, v_tipo, v_banco, v_num, v_clabe, v_emp, v_mon, auth.uid())
    returning id into v_id;
  else
    select * into v_c from cuentas_bancarias where id = p_id;
    if v_c.id is null then raise exception 'La cuenta no existe'; end if;
    if v_c.moneda <> v_mon and (exists (select 1 from ventas where cuenta_id = p_id) or exists (select 1 from pagos_cliente where cuenta_id = p_id)
       or exists (select 1 from egresos where cuenta_id = p_id)
       or exists (select 1 from traspasos where cuenta_origen_id = p_id or cuenta_destino_id = p_id)) then
      raise exception 'La cuenta % ya tiene movimientos: no se le puede cambiar la moneda', v_c.nombre;
    end if;
    if p ? 'activa' and (p->>'activa')::boolean is distinct from v_c.activa and not es_admin() then
      raise exception 'Solo el administrador activa o desactiva cuentas';
    end if;
    update cuentas_bancarias set nombre = v_nombre, tipo = v_tipo, banco = v_banco, numero = v_num, clabe = case when p ? 'clabe' then v_clabe else clabe end, empresa_factura_id = v_emp, moneda = v_mon,
           activa = case when p ? 'activa' then (p->>'activa')::boolean else activa end
     where id = p_id;
  end if;
  return v_id;
end $$;
revoke execute on function guardar_cuenta_bancaria(jsonb, bigint) from anon;

-- >>>>>>>>>> datos/0009_cuentas_bancarias.sql
-- Cuentas de banco de las tres razones sociales (datos bancarios enviados el 9 dic 2026). Repetible:
-- si ya existe una cuenta con esa CLABE o ese número, se actualizan sus datos; si no, se da de alta.
-- Bancomer = BBVA. Va después de la migración 0041 (columna clabe).
with datos (nombre, banco, clabe, numero, razon, moneda) as (values
  ('BANORTE FISCAL CHMO 2703',  'BANORTE', '072396001471727035', '0147172703', 'Carlos Humberto Martínez Ontiveros', 'MXN'),
  ('BBVA CHMO 0362',            'BBVA',    '012396004444703629', '0444470362', 'Carlos Humberto Martínez Ontiveros', 'MXN'),
  ('BANORTE MARONT 6531',       'BANORTE', '072396006550565317', '0655056531', 'Agropecuaria Maront',                'MXN'),
  ('BANORTE MARONT 4687 (USD)', 'BANORTE', '072396006267446871', '0626744687', 'Agropecuaria Maront',                'USD'),
  ('BBVA MARONT 2534',          'BBVA',    '012396001841225347', '0184122534', 'Agropecuaria Maront',                'MXN'),
  ('BBVA MARONT 3831 (USD)',    'BBVA',    '012396001064938314', '0106493831', 'Agropecuaria Maront',                'USD'),
  ('BANORTE PRV 6393',          'BANORTE', '072396005973763933', '0597376393', 'Pecuaria Real Victoria',             'MXN'),
  ('BBVA PRV 6759',             'BBVA',    '012396001129067599', '0112906759', 'Pecuaria Real Victoria',             'MXN'),
  ('BANORTE PRV 1302 (USD)',    'BANORTE', '072396003347313021', '0334731302', 'Pecuaria Real Victoria',             'USD')
), d as (
  select x.*, e.id as empresa_id from datos x join empresas_factura e on e.nombre = x.razon
), actualizadas as (
  update cuentas_bancarias c set banco = d.banco, clabe = d.clabe, numero = d.numero, empresa_factura_id = d.empresa_id, tipo = 'banco',
         moneda = case when exists (select 1 from egresos where cuenta_id = c.id) or exists (select 1 from ventas where cuenta_id = c.id)
                         or exists (select 1 from pagos_cliente where cuenta_id = c.id) then c.moneda else d.moneda end
  from d where c.clabe = d.clabe or c.numero = d.numero
  returning c.id
)
insert into cuentas_bancarias (nombre, tipo, banco, numero, clabe, empresa_factura_id, moneda)
select d.nombre, 'banco', d.banco, d.numero, d.clabe, d.empresa_id, d.moneda from d
where not exists (select 1 from cuentas_bancarias c where c.clabe = d.clabe or c.numero = d.numero or c.nombre = d.nombre);

-- >>>>>>>>>> migrations/0042_retenciones_productos_compra.sql
-- 0042: Compras: retenciones (IVA y ISR retenidos) y catálogo de productos de compra con buscador (sin duplicados).
--  * compras.ret_iva_pct / ret_isr_pct (%): ret_iva = % × importe que lleva IVA; ret_isr = % × subtotal.
--    compras.total = subtotal + IVA − retenciones = lo que se le paga al proveedor (saldo y pagos usan ese total).
--  * productos_compra: catálogo de lo que se compra fuera del almacén (servicios, refacciones, materiales…), cargado del
--    reporte de CONTPAQi (datos/0010). En cada renglón se elige del catálogo (artículo del almacén o producto); lo nuevo
--    se agrega a propósito y queda por revisar. compra_renglones.producto_id.

alter table compras add column if not exists ret_iva_pct numeric(10,6) not null default 0 check (ret_iva_pct between 0 and 16);
alter table compras add column if not exists ret_isr_pct numeric(10,6) not null default 0 check (ret_isr_pct between 0 and 35);
alter table compras add column if not exists ret_iva numeric(16,2) not null default 0;
alter table compras add column if not exists ret_isr numeric(16,2) not null default 0;

create table if not exists productos_compra (
  id          bigint generated always as identity primary key,
  codigo      text unique,                    -- código de CONTPAQi
  nombre      text not null,
  unidad      text,
  rubro       text,                           -- renglón del formato de costos (rubros_costo); null = se elige al comprar
  articulo_id bigint references articulos (id),
  revisado    boolean not null default true,
  activo      boolean not null default true,
  creado_por  uuid references auth.users (id),
  creado_en   timestamptz default now()
);
create unique index if not exists productos_compra_nombre on productos_compra (nombre_normalizado(nombre));
alter table productos_compra enable row level security;
drop policy if exists leer on productos_compra;
create policy leer on productos_compra for select to authenticated using (puede_ver('compras'));

alter table compra_renglones add column if not exists producto_id bigint references productos_compra (id);

-- Corregir un producto del catálogo (nombre, unidad, rubro, activo; revisado solo el administrador).
create or replace function corregir_producto_compra(p_id bigint, p jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not puede_capturar('compras') then raise exception 'No tienes permiso'; end if;
  if p ? 'revisado' and not es_admin() then raise exception 'Solo el administrador acepta productos nuevos'; end if;
  if p ? 'nombre' and exists (select 1 from productos_compra where id <> p_id and nombre_normalizado(nombre) = nombre_normalizado(p->>'nombre')) then
    raise exception 'Ya existe un producto llamado %', p->>'nombre';
  end if;
  if p ? 'rubro' and nullif(p->>'rubro', '') is not null and not (p->>'rubro' = any (rubros_costo())) then raise exception 'Rubro no válido'; end if;
  update productos_compra set
    nombre = case when p ? 'nombre' then regexp_replace(upper(trim(p->>'nombre')), '\s+', ' ', 'g') else nombre end,
    unidad = case when p ? 'unidad' then nullif(trim(p->>'unidad'), '') else unidad end,
    rubro = case when p ? 'rubro' then nullif(p->>'rubro', '') else rubro end,
    activo = case when p ? 'activo' then (p->>'activo')::boolean else activo end,
    revisado = case when p ? 'revisado' then (p->>'revisado')::boolean else revisado end
  where id = p_id;
end $$;

-- guardar_compra: igual que 0039 + producto del catálogo por renglón y retenciones.
create or replace function guardar_compra(p_compra jsonb, p_renglones jsonb, p_facturas jsonb default null, p_id bigint default null)
returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint := p_id; v_prov bigint; v_destino text := p_compra->>'destino'; x jsonb; v_art bigint; v_fac bigint;
        v_moneda text := coalesce(nullif(p_compra->>'moneda', ''), 'MXN'); v_piezas numeric; v_prod bigint;
        v_ret_iva numeric := coalesce(nullif(p_compra->>'ret_iva_pct', '')::numeric, 0); v_ret_isr numeric := coalesce(nullif(p_compra->>'ret_isr_pct', '')::numeric, 0);
begin
  if not puede_capturar('compras') then raise exception 'No tienes permiso para capturar compras'; end if;
  v_prov := proveedor_de(p_compra);
  if v_destino not in ('almacen', 'planta', 'granja', 'general') then raise exception 'Elige a dónde va la compra'; end if;
  if v_destino = 'almacen' and nullif(p_compra->>'almacen_id', '') is null then raise exception 'Elige el almacén'; end if;
  if v_destino = 'granja' and nullif(p_compra->>'granja_id', '') is null then raise exception 'Elige la granja'; end if;
  if v_moneda = 'USD' and nullif(p_compra->>'tipo_cambio', '') is null then raise exception 'Escribe el tipo de cambio'; end if;
  if v_ret_iva < 0 or v_ret_iva > 16 then raise exception 'La retención de IVA debe estar entre 0 y 16 %%'; end if;
  if v_ret_isr < 0 or v_ret_isr > 35 then raise exception 'La retención de ISR debe estar entre 0 y 35 %%'; end if;
  if p_id is null then
    insert into compras (fecha, proveedor_id, empresa_factura_id, moneda, tipo_cambio, destino, almacen_id, granja_id, area, lote_id,
                         contrato_id, forma_pago, entrega, notas, ret_iva_pct, ret_isr_pct)
    values (coalesce(nullif(p_compra->>'fecha', '')::date, current_date), v_prov, nullif(p_compra->>'empresa_factura_id', '')::bigint, v_moneda,
            nullif(p_compra->>'tipo_cambio', '')::numeric, v_destino,
            case when v_destino = 'almacen' then (p_compra->>'almacen_id')::bigint end,
            case when v_destino = 'granja' then (p_compra->>'granja_id')::bigint end,
            case when v_destino = 'granja' then nullif(p_compra->>'area', '')::area_productiva end,
            nullif(p_compra->>'lote_id', '')::bigint, nullif(p_compra->>'contrato_id', '')::bigint,
            coalesce(nullif(p_compra->>'forma_pago', ''), 'credito'),
            case when v_destino = 'almacen' then 'por_llegar' else coalesce(nullif(p_compra->>'entrega', ''), 'llego') end,
            nullif(trim(p_compra->>'notas'), ''), v_ret_iva, v_ret_isr)
    returning id into v_id;
  else
    if p_renglones is not null and exists (select 1 from compra_renglones where compra_id = p_id and cantidad_recibida > 0) then
      raise exception 'El almacén ya recibió parte de esta compra; sus artículos ya no se cambian aquí';
    end if;
    update compras set fecha = coalesce(nullif(p_compra->>'fecha', '')::date, fecha), proveedor_id = v_prov,
           empresa_factura_id = nullif(p_compra->>'empresa_factura_id', '')::bigint, moneda = v_moneda,
           tipo_cambio = nullif(p_compra->>'tipo_cambio', '')::numeric, destino = v_destino,
           almacen_id = case when v_destino = 'almacen' then (p_compra->>'almacen_id')::bigint end,
           granja_id = case when v_destino = 'granja' then (p_compra->>'granja_id')::bigint end,
           area = case when v_destino = 'granja' then nullif(p_compra->>'area', '')::area_productiva end,
           lote_id = nullif(p_compra->>'lote_id', '')::bigint, contrato_id = nullif(p_compra->>'contrato_id', '')::bigint,
           forma_pago = coalesce(nullif(p_compra->>'forma_pago', ''), forma_pago),
           entrega = case when v_destino = 'almacen' then case when entrega in ('parcial', 'llego') then entrega else 'por_llegar' end
                          else coalesce(nullif(p_compra->>'entrega', ''), entrega) end,
           notas = nullif(trim(p_compra->>'notas'), ''), ret_iva_pct = v_ret_iva, ret_isr_pct = v_ret_isr
     where id = p_id;
    if not found then raise exception 'La compra no existe'; end if;
  end if;

  if p_renglones is not null then
    if jsonb_array_length(p_renglones) = 0 then raise exception 'La compra necesita al menos un renglón'; end if;
    delete from compra_renglones where compra_id = v_id;
    for x in select * from jsonb_array_elements(p_renglones) loop
      v_piezas := case when v_destino = 'almacen' then coalesce(nullif(x->>'piezas_por_unidad', '')::numeric, 1) else 1 end;
      if v_piezas <= 0 then raise exception 'Las piezas por paquete deben ser mayores a cero'; end if;
      v_art := nullif(x->>'articulo_id', '')::bigint;
      v_prod := nullif(x->>'producto_id', '')::bigint;
      if v_prod is null and v_art is null and v_destino <> 'almacen' and nullif(trim(x->>'producto_nuevo'), '') is not null then
        -- producto nuevo del catálogo de compras (se revisa después); si ya existe con ese nombre, se usa ese
        select id into v_prod from productos_compra where nombre_normalizado(nombre) = nombre_normalizado(x->>'producto_nuevo');
        if v_prod is null then
          insert into productos_compra (nombre, unidad, rubro, revisado, creado_por)
          values (regexp_replace(upper(trim(x->>'producto_nuevo')), '\s+', ' ', 'g'), nullif(trim(x->>'unidad'), ''),
                  case when nullif(x->>'rubro', '') = any (rubros_costo()) then x->>'rubro' end, false, auth.uid())
          returning id into v_prod;
        end if;
      end if;
      if v_destino <> 'almacen' and v_art is null and v_prod is null and nullif(trim(x->>'articulo_nuevo'), '') is null then
        raise exception 'Elige "%" del catálogo de productos o agrégalo como producto nuevo', coalesce(x->>'concepto', '');
      end if;
      if v_art is null and nullif(trim(x->>'articulo_nuevo'), '') is not null then   -- artículo nuevo: se da de alta para revisión
        select id into v_art from articulos where nombre_normalizado(nombre) = nombre_normalizado(x->>'articulo_nuevo');
        if v_art is null then
          insert into articulos (nombre, unidad, categoria, revisado, creado_por)
          values (regexp_replace(upper(trim(x->>'articulo_nuevo')), '\s+', ' ', 'g'),
                  case when v_piezas > 1 then 'pieza' else coalesce(nullif(trim(x->>'unidad'), ''), 'pieza') end,
                  coalesce(nullif(x->>'categoria', ''), 'otro'), false, auth.uid())
          returning id into v_art;
        end if;
      end if;
      if v_destino = 'almacen' and v_art is null then raise exception 'Cada renglón de una compra para almacén debe ser un artículo del catálogo'; end if;
      if nullif(x->>'rubro', '') is not null and not (x->>'rubro' = any (rubros_costo())) then raise exception 'Rubro no válido: %', x->>'rubro'; end if;
      insert into compra_renglones (compra_id, articulo_id, producto_id, concepto, rubro, cantidad, unidad, precio, lleva_iva, piezas_por_unidad)
      values (v_id, v_art, v_prod, coalesce(nullif(trim(x->>'concepto'), ''), (select nombre from articulos where id = v_art), (select nombre from productos_compra where id = v_prod)),
              case when v_art is not null then coalesce(nullif(x->>'rubro', ''), (select rubro_costo(categoria) from articulos where id = v_art))
                   else coalesce(nullif(x->>'rubro', ''), (select rubro from productos_compra where id = v_prod)) end,
              (x->>'cantidad')::numeric, nullif(trim(x->>'unidad'), ''), coalesce((x->>'precio')::numeric, 0),
              coalesce((x->>'lleva_iva')::boolean, true), v_piezas);
      if v_destino = 'almacen' and v_piezas > 1 then
        update articulos set piezas_por_paquete = v_piezas where id = v_art and piezas_por_paquete is distinct from v_piezas;
      end if;
    end loop;
  end if;
  -- Retenciones: IVA retenido sobre lo que lleva IVA, ISR retenido sobre el subtotal. Total = lo que se le paga al proveedor.
  update compras c set subtotal = t.s, iva = t.i, ret_iva = round(t.b * c.ret_iva_pct / 100, 2), ret_isr = round(t.s * c.ret_isr_pct / 100, 2),
         total = t.s + t.i - round(t.b * c.ret_iva_pct / 100, 2) - round(t.s * c.ret_isr_pct / 100, 2)
    from (select coalesce(sum(importe), 0) as s, coalesce(sum(iva), 0) as i, coalesce(sum(importe) filter (where lleva_iva), 0) as b
          from compra_renglones where compra_id = v_id) t where c.id = v_id;

  if p_facturas is not null then
    delete from facturas_proveedor where compra_id = v_id
      and id not in (select (y->>'id')::bigint from jsonb_array_elements(p_facturas) y where nullif(y->>'id', '') is not null)
      and not exists (select 1 from egreso_aplicaciones a where a.factura_id = facturas_proveedor.id);
    for x in select * from jsonb_array_elements(p_facturas) loop
      v_fac := nullif(x->>'id', '')::bigint;
      if v_fac is null and nullif(x->>'uuid', '') is not null then select id into v_fac from facturas_proveedor where uuid = upper(x->>'uuid'); end if;
      if v_fac is not null and (select compra_id from facturas_proveedor where id = v_fac) is distinct from v_id
         and (select compra_id from facturas_proveedor where id = v_fac) is not null then
        raise exception 'La factura % ya está en la compra #%', coalesce(x->>'folio', x->>'uuid'), (select compra_id from facturas_proveedor where id = v_fac);
      end if;
      if v_fac is null then
        insert into facturas_proveedor (proveedor_id, empresa_factura_id, compra_id, contrato_id, serie, folio, uuid, fecha, moneda, subtotal, iva, total,
                                        xml_ruta, pdf_ruta, notas)
        values (v_prov, nullif(p_compra->>'empresa_factura_id', '')::bigint, v_id, nullif(p_compra->>'contrato_id', '')::bigint,
                nullif(trim(x->>'serie'), ''), nullif(trim(x->>'folio'), ''), upper(nullif(trim(x->>'uuid'), '')),
                coalesce(nullif(x->>'fecha', '')::date, nullif(p_compra->>'fecha', '')::date), v_moneda,
                nullif(x->>'subtotal', '')::numeric, nullif(x->>'iva', '')::numeric, nullif(x->>'total', '')::numeric,
                nullif(x->>'xml_ruta', ''), nullif(x->>'pdf_ruta', ''), nullif(trim(x->>'notas'), ''));
      else
        update facturas_proveedor set proveedor_id = v_prov, empresa_factura_id = nullif(p_compra->>'empresa_factura_id', '')::bigint, compra_id = v_id,
               serie = nullif(trim(x->>'serie'), ''), folio = nullif(trim(x->>'folio'), ''), uuid = upper(nullif(trim(x->>'uuid'), '')),
               fecha = coalesce(nullif(x->>'fecha', '')::date, fecha), moneda = v_moneda, subtotal = nullif(x->>'subtotal', '')::numeric,
               iva = nullif(x->>'iva', '')::numeric, total = nullif(x->>'total', '')::numeric,
               xml_ruta = coalesce(nullif(x->>'xml_ruta', ''), xml_ruta), pdf_ruta = coalesce(nullif(x->>'pdf_ruta', ''), pdf_ruta),
               notas = nullif(trim(x->>'notas'), '')
         where id = v_fac;
      end if;
    end loop;
  end if;
  return v_id;
end $$;


-- v_compras: igual que 0037 + retenciones al final.
create or replace view v_compras with (security_invoker = true) as
with pag as (select compra_id, sum(monto) as pagado from egreso_aplicaciones where compra_id is not null group by compra_id),
     fac as (select compra_id, string_agg(coalesce(nullif(serie || '-', '-'), '') || coalesce(folio, left(uuid, 8)), ', ' order by id) as facturas,
                    count(*) as n_facturas, count(xml_ruta) as n_xml from facturas_proveedor where compra_id is not null group by compra_id)
select c.id, c.fecha, c.proveedor_id, p.nombre as proveedor, p.rfc as proveedor_rfc, c.empresa_factura_id, e.nombre as razon_social,
       c.moneda, c.tipo_cambio, c.destino, c.almacen_id, a.nombre as almacen, c.granja_id, g.nombre as granja, c.area, c.lote_id,
       lo.codigo as parvada, c.contrato_id, ct.descripcion as contrato, c.forma_pago, c.entrega, c.subtotal, c.iva, c.total,
       coalesce(pg.pagado, 0) as pagado, c.total - coalesce(pg.pagado, 0) as saldo,
       case when c.total - coalesce(pg.pagado, 0) <= 0.005 then 'pagada' when coalesce(pg.pagado, 0) > 0 then 'parcial' else 'pendiente' end as estado_pago,
       case when c.total - coalesce(pg.pagado, 0) > 0.005 then current_date - c.fecha end as dias_sin_pagar,
       f.facturas, coalesce(f.n_facturas, 0) as n_facturas, coalesce(f.n_xml, 0) as n_xml,
       (select string_agg(r.concepto, ', ' order by r.id) from compra_renglones r where r.compra_id = c.id) as conceptos,
       c.notas, pf.nombre as capturado_por, c.capturado_en,
       c.ret_iva_pct, c.ret_isr_pct, c.ret_iva, c.ret_isr,
       (select count(*) from egreso_aplicaciones x where x.compra_id = c.id) as n_pagos
from compras c join proveedores p on p.id = c.proveedor_id
left join empresas_factura e on e.id = c.empresa_factura_id left join almacenes a on a.id = c.almacen_id
left join granjas g on g.id = c.granja_id left join lotes lo on lo.id = c.lote_id left join contratos_proveedor ct on ct.id = c.contrato_id
left join pag pg on pg.compra_id = c.id left join fac f on f.compra_id = c.id left join perfiles pf on pf.id = c.capturado_por;

do $$ begin
  revoke execute on function corregir_producto_compra(bigint, jsonb) from anon;
end $$;

-- >>>>>>>>>> datos/0010_productos_compra.sql
-- Generado por scripts/generar_productos_compra.py desde el reporte de compras de CONTPAQi. Repetible.
with datos (codigo, nombre, unidad, rubro) as (values
  ('MED00006', 'BICARBONATO DE SODIO', 'kg', 'medicamento'),
  ('MED00059', 'PMZ SECOFOS', 'pieza', 'medicamento'),
  ('MP0038', 'N. POST RV ENZ PIG (NUCLEO AMARILLO)', 'kg', 'materia prima'),
  ('GANADO0005', 'EMBRION FRESC DE CARNE', 'pieza', 'animales'),
  ('GA003', 'SEPARADORES', 'pieza', 'empaque'),
  ('GA004', 'CAJAS 360', 'pieza', 'empaque'),
  ('GA005', 'CONO', 'pieza', 'empaque'),
  ('PAPE051', 'SEPARADOR FIRST', 'pieza', 'empaque'),
  ('MP0019', 'FORRAJE', 'kg', 'materia prima'),
  ('FER0003', 'CINTA ADHESIVA', 'pieza', 'mantenimiento'),
  ('FER0168', 'MARCADOR ARDES', 'pieza', 'mantenimiento'),
  ('PAPE032', 'SOBRE PLASTICO T/CARTA', 'pieza', 'papelería'),
  ('PAPE034', 'REGISTRADOR T/CARTA AZUL', 'pieza', 'papelería'),
  ('PAPE041', 'MOUSE INALAMBRICO', 'pieza', 'papelería'),
  ('PAPE042', 'BLOCK REMISION', 'pieza', 'papelería'),
  ('PAPE044', 'FOLDER CARTA', 'pieza', 'papelería'),
  ('PAPE045', 'TABLA CLIP', 'pieza', 'papelería'),
  ('PAPE052', 'MEMORIA', 'pieza', 'papelería'),
  ('PAPE053', 'LIBRETA TAQUIGRAFIA', 'pieza', 'papelería'),
  ('PAPE054', 'CUADERNO', 'pieza', 'papelería'),
  ('PAPE055', 'MARCADOR PERM', 'pieza', 'papelería'),
  ('PAPE056', 'CARPETA', 'pieza', 'papelería'),
  ('PAPE057', 'ENTINTADOR', 'pieza', 'papelería'),
  ('PAPE058', 'ROLLO PRINTA', 'pieza', 'papelería'),
  ('PAPE059', 'CAJA DE SUJETADOCUMENTOS', 'pieza', 'papelería'),
  ('PAPE065', 'LAPIZ ADHESIVO', 'pieza', 'papelería'),
  ('PAPE066', 'GIS BACO DE COLORES', 'pieza', 'papelería'),
  ('PAPE067', 'PAPEL CARBON METALEX', 'pieza', 'papelería'),
  ('PAPE076', 'HOJA T/CARTA', 'pieza', 'papelería'),
  ('PAPE077', 'CORRECTOR DE CINTA', 'pieza', 'papelería'),
  ('ABA0016', 'CREMA P/CAFE', 'pieza', null),
  ('ACE0001', 'ACEITE DE MOTOR', 'pieza', 'mantenimiento'),
  ('REF0003', 'BATERIA', null, 'mantenimiento'),
  ('TA0003', 'FILTRO DE AIRE', 'pieza', 'mantenimiento'),
  ('TALL0121', 'MOBIL CUBETA UREA AIR BLUE', 'pieza', 'mantenimiento'),
  ('TALL033', 'CONTRA PARA SOPORTE DE MOTOR', null, 'mantenimiento'),
  ('TALL047', 'BANDA', 'pieza', 'mantenimiento'),
  ('TALL092', 'LIMPIA PARABRISAS', 'pieza', 'mantenimiento'),
  ('PT035', 'FECULA DE PAPA', 'pieza', null),
  ('PT045', 'SOSA CAUSTICA IND.', 'pieza', null),
  ('PT051', 'ACIDO ACETIL SALICILICO PURO', 'pieza', null),
  ('COB001', 'COBERTOR MAT', 'pieza', null),
  ('COB002', 'COBERTOR INV', 'pieza', null),
  ('FER0159', 'CHALECO', 'pieza', 'mantenimiento'),
  ('ABA0024', 'SOPA DE FIDEO', 'pieza', null),
  ('FAR0008', 'ENCENDEDOR BIC', 'pieza', 'medicamento'),
  ('MP01002', 'AZUCAR ESTANDAR', 'pieza', 'materia prima'),
  ('MS001', 'LIRIO JABON NEUTRO', 'pieza', 'detergentes y desinfectantes'),
  ('MS002', 'ROMA DET 10K', 'pieza', null),
  ('MS003', 'AZUCAR ESTANDAR AGRANEL', 'pieza', null),
  ('MS004', 'BIG QUALITY PAPEL', 'pieza', null),
  ('MS005', 'ENCENDEDOR', 'pieza', null),
  ('COM002', 'FLETE', null, 'fletes'),
  ('MP0060', 'CALCIO MOLIDO', 'kg', 'materia prima'),
  ('SER0001', 'SERVICIO', 'servicio', null),
  ('SER004', 'SERVICIO DE FLETE', 'servicio', 'fletes'),
  ('SER006', 'SERVICIO FLETE POR CAJA', 'servicio', 'fletes'),
  ('CERD027', 'LIGAS PARA DESCOLAR CAJA 100', 'pieza', null),
  ('DOCER0001', 'DOCUMENTACION DE CERDOS', 'servicio', null),
  ('FER317', 'PINZA ARRETADORA ALLFLEX', 'pieza', 'mantenimiento'),
  ('GANADO0008', 'PASTA DESCORNADORA 100GR', 'pieza', 'animales'),
  ('JER001', 'JERINGAS', 'pieza', 'material veterinario'),
  ('MED00001', 'AGUA HIPODERMICA', 'pieza', 'medicamento'),
  ('MED00005', 'BAYIRIL MAX', 'pieza', 'medicamento'),
  ('MED00023', 'DEXABIOTIC', 'pieza', 'medicamento'),
  ('MED00074', 'VETALGIN', 'pieza', 'medicamento'),
  ('MED00091', 'FORTE 4 POUR ON 1 LITRO', 'litro', 'medicamento'),
  ('MED00095', 'BALSAMO BLANCO 240 GRS', 'pieza', 'medicamento'),
  ('MED00163', 'YODURO DE SODIO DE 250 ML', 'pieza', 'medicamento'),
  ('MED00171', 'TERMOMETRO DIGITAL', 'pieza', 'medicamento'),
  ('MED00177', 'LAXOTONICO ORAL SOBRE', 'pieza', 'medicamento'),
  ('MED00178', 'HEPATONIC 100 ML', 'pieza', 'medicamento'),
  ('MED00179', 'SUERO GLUCOSAD 50% 500 ML', 'pieza', 'medicamento'),
  ('MED02011', 'TOPAZONE NF AEROSOL 400 ML', 'pieza', 'medicamento'),
  ('MED0205', 'POLVO OPTICO C/ SULFX', 'pieza', 'medicamento'),
  ('MED0206', 'IMIDOPAN B12 100 ML', 'pieza', 'medicamento'),
  ('MED0207', 'PIRODOXAN DUO', 'pieza', 'medicamento'),
  ('MED0208', 'CALFON FUERTE 100ML', 'pieza', 'medicamento'),
  ('MED0209', 'HARD FOOT 3.5 L', 'pieza', 'medicamento'),
  ('MED0210', 'BAMITOL UNGUENTO 200 GRS', 'pieza', 'medicamento'),
  ('VAC0018', 'OVUCEL PORCINO', 'pieza', 'vacuna'),
  ('FER0258', 'BASCULA', 'pieza', 'mantenimiento'),
  ('FER0286', 'GRASA BLANCA', 'pieza', 'mantenimiento'),
  ('FER0301', 'TERMOSTATO', 'pieza', 'mantenimiento'),
  ('TA0002', 'FILTROS', 'pieza', 'mantenimiento'),
  ('TA0004', 'ACEITE MOTOR', 'pieza', 'mantenimiento'),
  ('TALL052', 'SANITIZADOR', 'pieza', 'mantenimiento'),
  ('FER0178', 'TIJERAS TRUPER', 'pieza', 'mantenimiento'),
  ('FER0273', 'LAPIZ BICOLOR', 'pieza', 'mantenimiento'),
  ('FER412', 'EMBOLO METALICO', 'pieza', 'mantenimiento'),
  ('PAPE012', 'LAPICERA AZUL', 'pieza', 'papelería'),
  ('PAPE014', 'ETIQUETAS AUTOADERIBLES', 'pieza', 'papelería'),
  ('PAPE015', 'AIRE COMPRIMIDO', 'pieza', 'papelería'),
  ('PAPE019', 'ROLLO DE 1,000 ETIQUETAS TERMICAS', 'pieza', 'papelería'),
  ('PAPE025', 'IMPRESORA', 'pieza', 'papelería'),
  ('PAPE026', 'PAPEL BOND SCOOL AZUL', 'pieza', 'papelería'),
  ('PAPE027', 'ENMICADO T/CARTA', 'pieza', 'papelería'),
  ('PAPE028', 'FOTOCOPIAS', 'pieza', 'papelería'),
  ('PAPE029', 'CORTADO', 'pieza', 'papelería'),
  ('PAPE030', 'BLOCK POLIZA DE CHEQUE', 'pieza', 'papelería'),
  ('PAPE031', 'BLOCK CONTRARECIBO', 'pieza', 'papelería'),
  ('PAPE033', 'FOLDER CON COSTILLA', 'pieza', 'papelería'),
  ('PAPE035', 'ENGRAPADORA MAPED', 'pieza', 'papelería'),
  ('PAPE036', 'GRAPA STANDARD', 'pieza', 'papelería'),
  ('PAPE037', 'TAPETE DE GEL ANTIDERRAPANTE', 'pieza', 'papelería'),
  ('PAPE040', 'PLUMA BIC', 'pieza', 'papelería'),
  ('PAPE043', 'TECLADO', 'pieza', 'papelería'),
  ('PAPE046', 'AGENDA EJECUTIVA', 'pieza', 'papelería'),
  ('PAPE047', 'FOTOCOPIADORA', 'pieza', 'papelería'),
  ('PAPE048', 'COJIN P/SELLO', 'pieza', 'papelería'),
  ('PAPE049', 'CALCULADORA', 'pieza', 'papelería'),
  ('PAPE050', 'PERFORADORA', 'pieza', 'papelería'),
  ('PAPE060', 'TINTA PA SELLO', 'pieza', 'papelería'),
  ('PAPE061', 'DESPACHADOR CINTA', 'pieza', 'papelería'),
  ('PAPE062', 'SEÑALAMIENTO PROHIBIDO EL PASO', 'pieza', 'papelería'),
  ('PAPE063', 'CRAYON INDUSTRIAL NEGRO', 'pieza', 'papelería'),
  ('PAPE068', 'TINTA BROTHER', null, 'papelería'),
  ('PAPE069', 'SOBRE KRAFT', 'pieza', 'papelería'),
  ('PAPE070', 'POSTIES', 'pieza', 'papelería'),
  ('PAPE071', 'CORRECTOR ROLLER BAZZ', 'pieza', 'papelería'),
  ('PAPE073', 'BOTELLA TINTA BROTHER', 'pieza', 'papelería'),
  ('PAPE074', 'PUNTILLAS', 'pieza', 'papelería'),
  ('PAPE075', 'MULTIFUNCIONAL', 'pieza', 'papelería'),
  ('PAPE078', 'NOTAS ADHESIVAS', 'pieza', 'papelería'),
  ('PAPE079', 'SOBRE METALICO', 'pieza', 'papelería'),
  ('PAPE080', 'BORRADOR', 'pieza', 'papelería'),
  ('PAPE082', 'USB MEMORIA', 'pieza', 'papelería'),
  ('ABA003', 'DESENGRASANTE AZUL', 'pieza', null),
  ('ELE003', 'AISLADOR', 'pieza', 'mantenimiento'),
  ('ELE004', 'REGISTRO PVC', 'pieza', 'mantenimiento'),
  ('ELEC001', 'ZAPATAS', 'pieza', 'mantenimiento'),
  ('ELEC002', 'BLOQUE DE DISTRIBUCION', 'pieza', 'mantenimiento'),
  ('ELEC01', 'TERMINAL PUNTAFERRUL', 'pieza', 'mantenimiento'),
  ('ELEC02', 'TERMICO DE MONTAJE', 'pieza', 'mantenimiento'),
  ('ELEC03', 'CLEMA PARA TIERRA', 'pieza', 'mantenimiento'),
  ('ELEC04', 'CLEMA DE PASO', 'pieza', 'mantenimiento'),
  ('ELEC05', 'CAJA PLASTICA', 'pieza', 'mantenimiento'),
  ('ELEC07', 'BOTON EMERGENCIA', 'pieza', 'mantenimiento'),
  ('ELEC08', 'CAJA METALICA', 'pieza', 'mantenimiento'),
  ('ELEC09', 'PLACA ALUM', 'pieza', 'mantenimiento'),
  ('ELEC10', 'BOTON', 'pieza', 'mantenimiento'),
  ('FER0007', 'ACOPLES DE TUBOS', 'pieza', 'mantenimiento'),
  ('FER00100', 'COPLE 1.5"', 'pieza', 'mantenimiento'),
  ('FER0017', 'COPLE PVC', 'pieza', 'mantenimiento'),
  ('FER0023', 'MANGUERA', 'pieza', 'mantenimiento'),
  ('FER0028', 'CABLE', 'pieza', 'mantenimiento'),
  ('FER0029', 'INTERRUPTOR O SUICH', 'pieza', 'mantenimiento'),
  ('FER00295', 'CARTUCHO 60 AMPS', 'pieza', 'mantenimiento'),
  ('FER0045', 'PIJA PUNTA BROCA', 'pieza', 'mantenimiento'),
  ('FER0053', 'CINTA NEGRA', 'pieza', 'mantenimiento'),
  ('FER0054', 'GRAPA DE LAMINA', 'pieza', 'mantenimiento'),
  ('FER0061', 'LAMPARA', 'pieza', 'mantenimiento'),
  ('FER0074', 'PORTA LAMPARA DE BAQUELITA', null, 'mantenimiento'),
  ('FER0092', 'TUBO 3 PVC', null, 'mantenimiento'),
  ('FER0121', 'REFLECTOR DE LED', 'pieza', 'mantenimiento'),
  ('FER0123', 'BOQUILLA CON ENCENDIDO ELECTRICO', 'pieza', 'mantenimiento'),
  ('FER0130', 'INTERRUPTOR TERMOMAGNETICO', 'pieza', 'mantenimiento'),
  ('FER0197', 'MULTICONTACTO', 'pieza', 'mantenimiento'),
  ('FER0201', 'FOCO LED', 'pieza', 'mantenimiento'),
  ('FER0206', 'UNION DE GUARDACONTACTOR', 'pieza', 'mantenimiento'),
  ('FER0207', 'AUXILIAR LATERAL P/CONTACTOR', 'pieza', 'mantenimiento'),
  ('FER0208', 'GUARDAMOTOR', 'pieza', 'mantenimiento'),
  ('FER0209', 'AUXILIAR DE GUARDAMOTOR', 'pieza', 'mantenimiento'),
  ('FER0210', 'CONTACTOR', 'pieza', 'mantenimiento'),
  ('FER0211', 'CONDULET DE 3/4', 'pieza', 'mantenimiento'),
  ('FER0212', 'CONECTOR PARA TUBO DE AJUSTE', 'pieza', 'mantenimiento'),
  ('FER0213', 'UNICANAL DELGADA', 'pieza', 'mantenimiento'),
  ('FER0214', 'TUBO DE AJUSTE', null, 'mantenimiento'),
  ('FER0215', 'REDUCCION DE ALUMINIO', 'pieza', 'mantenimiento'),
  ('FER0216', 'BOTON DOBLE', 'pieza', 'mantenimiento'),
  ('FER0217', 'BLOCK SOPORTE PARA BOTON', 'pieza', 'mantenimiento'),
  ('FER0218', 'BLOCK CONTACTO', 'pieza', 'mantenimiento'),
  ('FER0219', 'CONTACTO SIN SOPORTE', 'pieza', 'mantenimiento'),
  ('FER0220', 'CONECTOR RECTO', 'pieza', 'mantenimiento'),
  ('FER0245', 'ABRAZADERA S/FIN', 'pieza', 'mantenimiento'),
  ('FER0304', 'CLAVIJA DE HULE', 'pieza', 'mantenimiento'),
  ('FER0327', 'SENSOR DE INC', 'pieza', 'mantenimiento'),
  ('FER303', 'CONTACTO DE SOBREPONER', 'pieza', 'mantenimiento'),
  ('FER326', 'SIRENA DOBLE', 'pieza', 'mantenimiento'),
  ('FER338', 'TIRALINEAS', 'pieza', 'mantenimiento'),
  ('FER366', 'CANALETA', 'pieza', 'mantenimiento'),
  ('FER385', 'EXTRACTOR DE AIRE', 'pieza', 'mantenimiento'),
  ('FER419', 'CAJA CERRADA', 'pieza', 'mantenimiento'),
  ('FER430', 'MORDAZA TROQUELADA', 'pieza', 'mantenimiento'),
  ('FER431', 'GABINETE', 'pieza', 'mantenimiento'),
  ('FER432', 'REMATE PREFORMADO', 'pieza', 'mantenimiento'),
  ('FER433', 'BASTIDOR', 'pieza', 'mantenimiento'),
  ('FER471', 'TUBO 2 PVC', 'pieza', 'mantenimiento'),
  ('FER499', 'FERRETERIA EN GENERAL', 'pieza', 'mantenimiento'),
  ('FER501', 'CHAROFIL', 'pieza', 'mantenimiento'),
  ('MT0002', 'VARILLA ESPARRAGO', 'pieza', null),
  ('REF0005', 'CONECTOR TIPO H', null, 'mantenimiento'),
  ('REF0006', 'VARILLA ROSCADA', null, 'mantenimiento'),
  ('REF0007', 'INTERRUPTOR DE SEGURIDAD', null, 'mantenimiento'),
  ('REF0008', 'MICROINTERRUPTOR', null, 'mantenimiento'),
  ('REF0009', 'FUSIBLE 100A', null, 'mantenimiento'),
  ('REF0010', 'CARTUCHO FUSIBLE', 'pieza', 'mantenimiento'),
  ('REF0011', 'BASE PARA MEDIDOR', 'pieza', 'mantenimiento'),
  ('REF0012', 'MUFA CONDUIT 2"', 'pieza', 'mantenimiento'),
  ('REF0013', 'COPLE 2.0', 'pieza', 'mantenimiento'),
  ('REF0016', 'CONECTOR HEMBRA PLUS', 'pieza', 'mantenimiento'),
  ('REF0106', 'ABRAZADERA UNICANAL', 'pieza', 'mantenimiento'),
  ('REF0117', 'FLEJE', 'pieza', 'mantenimiento'),
  ('REF0119', 'CONECTOR', 'pieza', 'mantenimiento'),
  ('REF0127', 'ESLABON FUSIBLE DE ALTA TENSION', 'pieza', 'mantenimiento'),
  ('SER0002', 'SERVICIO ELECTRICO', null, null),
  ('SER005', 'VUELTA A TEPA', null, null),
  ('TA028', 'COPLE RAPIDO', 'pieza', 'mantenimiento'),
  ('TALL0011', 'CRUCETA 28X75', 'pieza', 'mantenimiento'),
  ('TALL0016', 'SWITCH', 'pieza', 'mantenimiento'),
  ('TALL009', 'JUEGO DE CABLES', 'pieza', 'mantenimiento'),
  ('TALL035', 'SOLERA', null, 'mantenimiento'),
  ('TALL105', 'TERMINAL DE DIRECCION', 'pieza', 'mantenimiento'),
  ('TALL136', 'BOQUILLA', 'pieza', 'mantenimiento'),
  ('TUB006', 'TUBO CONDUIT ROSCADO', 'pieza', 'mantenimiento'),
  ('TUB010', 'TUBO', null, 'mantenimiento'),
  ('FER0120', 'ABRAZADERA DE TORNILLO', 'pieza', 'mantenimiento'),
  ('PAPE022', 'LONA', 'pieza', 'papelería'),
  ('TALL095', 'MALLA', 'pieza', 'mantenimiento'),
  ('AVES024', 'PISO 5 NIDOS 150X 68', 'pieza', null),
  ('BERR0044', 'REDUCCION CAMPANA GALVANIZADA', 'pieza', null),
  ('CEM001', 'CEMENTO GRIS', 'kg', 'mantenimiento'),
  ('FEER0298', 'LAVABO', 'pieza', null),
  ('FER0002', 'CINTA GRIS', 'pieza', 'mantenimiento'),
  ('FER0015', 'T PARA TUBO', 'pieza', 'mantenimiento'),
  ('FER0018', 'MARIPOSA LARGA', 'pieza', 'mantenimiento'),
  ('FER0019', 'DISCO JN', 'pieza', 'mantenimiento'),
  ('FER0020', 'PALANCA GRANDE', 'pieza', 'mantenimiento'),
  ('FER0021', 'PALANCA CHICA', 'pieza', 'mantenimiento'),
  ('FER0022', 'MEZCLADORA', 'pieza', 'mantenimiento'),
  ('FER0024', 'VALVULA ESFERA', 'pieza', 'mantenimiento'),
  ('FER0025', 'NIPLE LISO', 'pieza', 'mantenimiento'),
  ('FER0026', 'SILICON', 'pieza', 'mantenimiento'),
  ('FER0030', 'LLAVE INDUSTRIAL TEMPORIZADORA', 'pieza', 'mantenimiento'),
  ('FER0031', 'CONTRACANASTA PVC', 'pieza', 'mantenimiento'),
  ('FER0032', 'DESAGUE DOBLE', 'pieza', 'mantenimiento'),
  ('FER0038', 'CODO 4X90 PVC', 'pieza', 'mantenimiento'),
  ('FER0040', 'CODO 3X90 PVC', 'pieza', 'mantenimiento'),
  ('FER0047', 'CLAVO', 'pieza', 'mantenimiento'),
  ('FER0048', 'TUERCA GALVANIZADA', 'pieza', 'mantenimiento'),
  ('FER0049', 'CINTA DE TEFLON', 'pieza', 'mantenimiento'),
  ('FER0051', 'REDUCCION 3/4X1/2', 'pieza', 'mantenimiento'),
  ('FER0052', 'NIPLE GALVANIZADO', 'pieza', 'mantenimiento'),
  ('FER0057', 'VALVULA DE FLOTADOR', 'pieza', 'mantenimiento'),
  ('FER0059', 'FLOTADOR DE COBRE', 'pieza', 'mantenimiento'),
  ('FER0060', 'ABRAZADERA REFORZADA', 'pieza', 'mantenimiento'),
  ('FER0063', 'ADAPTADOR MACHO', 'pieza', 'mantenimiento'),
  ('FER0068', 'TAPON HEMBRA', 'pieza', 'mantenimiento'),
  ('FER0071', 'COPLE GALVANIZADO', 'pieza', 'mantenimiento'),
  ('FER0088', 'TUERCA', null, 'mantenimiento'),
  ('FER0091', 'TEE PPR 3/4', null, 'mantenimiento'),
  ('FER0093', 'TEE 3 PVC', null, 'mantenimiento'),
  ('FER0100', 'TEE 1/2 PLUS', 'pieza', 'mantenimiento'),
  ('FER0101', 'CORDON POT 2X12', 'pieza', 'mantenimiento'),
  ('FER0102', 'COPLE 1/2 PLUS', 'pieza', 'mantenimiento'),
  ('FER0103', 'CODO 1/2 PLUS', 'pieza', 'mantenimiento'),
  ('FER0105', 'UNICANAL PERFORADO', 'pieza', 'mantenimiento'),
  ('FER0107', 'TAQUETE FIJACION', 'pieza', 'mantenimiento'),
  ('FER0108', 'PIJA PARA LAMINA', 'pieza', 'mantenimiento'),
  ('FER0109', 'ARANDELA', null, 'mantenimiento'),
  ('FER0110', 'CONTRA SIN REBOSADERO SATIN', 'pieza', 'mantenimiento'),
  ('FER0111', 'TRAMPA LAVABO FLEXIBLE', 'pieza', 'mantenimiento'),
  ('FER0112', 'LLAVE CHORRO 1/2', 'pieza', 'mantenimiento'),
  ('FER0125', 'CODO 2X90 PVC', 'pieza', 'mantenimiento'),
  ('FER0126', 'CODO 2X45', 'pieza', 'mantenimiento'),
  ('FER0133', 'VALVULA PVC', 'pieza', 'mantenimiento'),
  ('FER0136', 'REGADERA CON BRAZO', 'pieza', 'mantenimiento'),
  ('FER0138', 'PEGAMENTO', 'pieza', 'mantenimiento'),
  ('FER0151', 'BRIDA MOVIBLE 4" C-80 C', 'pieza', 'mantenimiento'),
  ('FER0162', 'COPLE DE INSERCCION 1"', 'pieza', 'mantenimiento'),
  ('FER0170', 'REDUCCION BUSHING', 'pieza', 'mantenimiento'),
  ('FER0176', 'MOTOBOMBA TORNADO', 'pieza', 'mantenimiento'),
  ('FER0185', 'COPLE PVC 6', 'pieza', 'mantenimiento'),
  ('FER0195', 'ADAPTADOR', 'pieza', 'mantenimiento'),
  ('FER0198', 'CENTRO D/CARGA', 'pieza', 'mantenimiento'),
  ('FER0199', 'UNIDAD TERMICA', 'pieza', 'mantenimiento'),
  ('FER0222', 'BARRENO P/SANITARIO', 'pieza', 'mantenimiento'),
  ('FER0233', 'LLAVE ANGULAR PLOMER', 'pieza', 'mantenimiento'),
  ('FER0234', 'EMPAJE ESPONJOSO', null, 'mantenimiento'),
  ('FER0235', 'JACK PLASTICO', 'pieza', 'mantenimiento'),
  ('FER0236', 'BARILLA P/FLOTADOR', 'pieza', 'mantenimiento'),
  ('FER0240', 'NIPLE TERMINAL', 'pieza', 'mantenimiento'),
  ('FER0246', 'FRASCO DE PERMATEX 5J', 'pieza', 'mantenimiento'),
  ('FER0247', 'ASIENTO PREMIUM 92 REDONDO', 'pieza', 'mantenimiento'),
  ('FER0248', 'YEE PVC INSERCION', 'pieza', 'mantenimiento'),
  ('FER0277', 'TEE GALVANIZADO', 'pieza', 'mantenimiento'),
  ('FER0278', 'TEE INSERCION', 'pieza', 'mantenimiento'),
  ('FER0282', 'LENGUA P/REMOLQUE CON BOLA SENCILLA', 'pieza', 'mantenimiento'),
  ('FER0292', 'TAPA CEMENTAR PVC', 'pieza', 'mantenimiento'),
  ('FER0293', 'TAPA INSERCION PVC', 'pieza', 'mantenimiento'),
  ('FER0297', 'WC', 'pieza', 'mantenimiento'),
  ('FER0298', 'PL-B201 JGO. SOPORTE', 'pieza', 'mantenimiento'),
  ('FER0299', 'CESPOFLEX LAVABO PVC', 'pieza', 'mantenimiento'),
  ('FER0300', 'RANA', 'pieza', 'mantenimiento'),
  ('FER324', 'SOQUET DE HULE', 'pieza', 'mantenimiento'),
  ('FER325', 'LISTON ALTA TENSION', 'pieza', 'mantenimiento'),
  ('FER342', 'CRUZ 1/2 GALVANIZADA', 'pieza', 'mantenimiento'),
  ('FER372', 'LLAVE INDIVIDUAL', 'pieza', 'mantenimiento'),
  ('FER390', 'NIPLE CAMPANA DE LATON', 'pieza', 'mantenimiento'),
  ('FER402', 'CINTA ROJA', 'pieza', 'mantenimiento'),
  ('FER411', 'CODO', 'pieza', 'mantenimiento'),
  ('FER416', 'JUEGO DE BASE SLIM', 'pieza', 'mantenimiento'),
  ('FER439', 'KIT DE PRESION', 'pieza', 'mantenimiento'),
  ('FER459', 'PIEZA DE ARPON', 'pieza', 'mantenimiento'),
  ('FER460', 'FREGADOR', 'pieza', 'mantenimiento'),
  ('FER461', 'CRUZ PVC', 'pieza', 'mantenimiento'),
  ('FER470', 'TEE 2 PVC', 'pieza', 'mantenimiento'),
  ('FER494', 'TERMOPAR CON PILOTO', 'pieza', 'mantenimiento'),
  ('FER495', 'ROLLO PAPEL PARA ENMASCAR 12"', 'pieza', 'mantenimiento'),
  ('FER513', 'NUDO GALVANIZADO', 'pieza', 'mantenimiento'),
  ('FER517', 'TRAMO DE TUBO', 'pieza', 'mantenimiento'),
  ('FER518', 'CLAVIJA BLINDADA', 'pieza', 'mantenimiento'),
  ('REF0004', 'EMPAQUE', null, 'mantenimiento'),
  ('REF0014', 'CONECTOR MACHO PLUS', 'pieza', 'mantenimiento'),
  ('REF009', 'LLAVE AJUSTABLE', 'pieza', 'mantenimiento'),
  ('REF0112', 'TAPON', 'pieza', 'mantenimiento'),
  ('TALL026', 'COPLE HIDRAULICO', 'pieza', 'mantenimiento'),
  ('TALL057', 'CONEXION ESPIGA HEMBRA', 'pieza', 'mantenimiento'),
  ('TALL061', 'LLAVE COMBINADA', 'pieza', 'mantenimiento'),
  ('TUB007', 'TUBO 4" PVC', 'pieza', 'mantenimiento'),
  ('TUB009', 'TUBOPLUS', 'pieza', 'mantenimiento'),
  ('AGR0004', 'SULFATO DE MAGN', 'pieza', null),
  ('CRO001', 'CROQUETA GATO', 'pieza', null),
  ('MED00014', 'CHAPETES VET', 'pieza', 'medicamento'),
  ('MED00017', 'CLOSTRIGEN', 'pieza', 'medicamento'),
  ('MED00048', 'INSECRIN', 'pieza', 'medicamento'),
  ('MED00054', 'LUTALYSE', 'pieza', 'medicamento'),
  ('MED00086', 'DIBACGEN 250 ML', 'litro', 'medicamento'),
  ('MED00089', 'RB51 BRUCELOSIS BECERRAS 10 DS', 'pieza', 'medicamento'),
  ('MED00090', 'POMADA YODA', 'pieza', 'medicamento'),
  ('MED00093', 'HISTAFIN 100ML', 'pieza', 'medicamento'),
  ('MED00140', 'SURAL 50ML', 'pieza', 'medicamento'),
  ('MED00161', 'GNRH SANFER 50 ML', 'pieza', 'medicamento'),
  ('MED00162', 'FIBROCINE DE 100 ML', 'pieza', 'medicamento'),
  ('MED00164', 'PROGESTERONA 10 ML', 'pieza', 'medicamento'),
  ('MED00165', 'BAYTICOL DIP 100 ML', 'pieza', 'medicamento'),
  ('MED00166', 'ES3OUT-C 200 GRS', 'pieza', 'medicamento'),
  ('MED00167', 'BAYTRIL 10% 25 ML', 'pieza', 'medicamento'),
  ('MED00182', 'FIEBRE CSARBONOSA 50 DS 100 ML', 'pieza', 'medicamento'),
  ('MED0229', 'VETALGINA 100 ML', 'pieza', 'medicamento'),
  ('MED0230', 'RESPIFLOX 250ML', 'pieza', 'medicamento'),
  ('MED0245', 'AMIDAN VITAMINADO 500ML', 'pieza', 'medicamento'),
  ('VET001', 'TOALLAS INTERDOBLADAS MOCAMBO', 'pieza', null),
  ('MP0056', 'SOYA', 'kg', 'materia prima'),
  ('COM001', 'COMBUSTIBLE', 'litro', 'combustible'),
  ('MED00045', 'GENTATIL', 'pieza', 'medicamento'),
  ('MED00047', 'HIGACUR', 'pieza', 'medicamento'),
  ('MED00049', 'KARIMULINA 12.5% SOL', 'pieza', 'medicamento'),
  ('MED00050', 'KELAMOX 15% LA', 'pieza', 'medicamento'),
  ('MED00051', 'LINCO K 40% POLVO', 'pieza', 'medicamento'),
  ('MED0221', 'PRONYL GOLD 1L', 'pieza', 'medicamento'),
  ('MED0222', 'KELAPROFEN 10% 100ML', 'pieza', 'medicamento'),
  ('VAC0026', 'OLIGOVITAKEL INY 500ML', 'pieza', 'vacuna'),
  ('FER321', 'BOTAS EXTRAS FUERTES', 'pieza', 'uniformes'),
  ('AGR0001', 'ULTRASOL MKP', 'pieza', null),
  ('AGR0003', 'TRADECORP AZ SCO', 'pieza', null),
  ('AGR0007', 'YARABELA NITROMAG', 'kg', null),
  ('AGR0037', 'BUFFEX 4KG', 'pieza', null),
  ('AGR0052', 'SEMILLA', 'pieza', null),
  ('AGR0059', 'PHYTO HORMONAL XTRA 1LT', 'pieza', null),
  ('AGR0082', 'HAIFA MKP 25KG', 'pieza', null),
  ('BERR0054', 'BAYFOLAN FORTE 12X1', 'pieza', null),
  ('BERR0055', 'SIVANTO PRIME SL200 12X1 LT', 'pieza', null),
  ('BERR0056', 'YARALIVA CALCINIT ENVASADO 25KG', 'pieza', null),
  ('CAL001', 'CAL', 'kg', null),
  ('CEM002', 'CEMENTO GRANEL EN BIG BAG', 'pieza', 'mantenimiento'),
  ('FER463', 'MORTERO', 'kg', 'mantenimiento'),
  ('ALM', 'ALAMBRE ZINC ALUM', 'kg', null),
  ('ELE001', 'TRANSFORMADOR', 'pieza', 'mantenimiento'),
  ('FER0012', 'CORTADOR DE TUBO', 'pieza', 'mantenimiento'),
  ('FER00281', 'AISLADOR P/VARILLA', 'pieza', 'mantenimiento'),
  ('FER0056', 'TORNILLO', 'pieza', 'mantenimiento'),
  ('FER446', 'APARTARRAYO', 'pieza', 'mantenimiento'),
  ('FER447', 'GUARDACABO', 'pieza', 'mantenimiento'),
  ('FER448', 'POSTE DE CONCRETO', 'pieza', 'mantenimiento'),
  ('FER449', 'PROCTECTOR PARA RETENIDA', 'pieza', 'mantenimiento'),
  ('MT0001', 'VARILLAS 4 SALIDA', 'pieza', null),
  ('SOP001', 'SOPORTE PRESENCIAL', 'pieza', null),
  ('TALL0012', 'CRUCETA 23X62', 'pieza', 'mantenimiento'),
  ('TALL070', 'PERNOS', 'pieza', 'mantenimiento'),
  ('TALL115', 'TACONES', 'pieza', 'mantenimiento'),
  ('PAPE016', 'TONER', null, 'papelería'),
  ('PAPE018', 'DISCO DURO EXTERNO', 'pieza', 'papelería'),
  ('AUTO001', 'AUTO NUEVO', 'pieza', null),
  ('V001', 'CAMIONETA', 'pieza', null),
  ('AVES010', 'SILLETA ESPECIAL', 'pieza', null),
  ('AVES011', 'UNIDOR', 'pieza', null),
  ('AVES012', 'PIVOTE CORTO', 'pieza', null),
  ('AVES031', 'PUERTA 3 HILOS SEGUN MUESTRA', 'pieza', null),
  ('CAN001', 'CANAL COMEDERO EN PVC POSTURA', 'pieza', null),
  ('FER0132', 'ANGULO', 'pieza', 'mantenimiento'),
  ('FER0194', 'RUEDA DE HULE SÓLIDO', 'pieza', 'mantenimiento'),
  ('FER322', 'FRENTES SEGURO MUESTRA', 'pieza', 'mantenimiento'),
  ('FER393', 'EMPAQUE P/BEBEDERO', 'pieza', 'mantenimiento'),
  ('PAPE001', 'ENTREPAÑO 40 CM', 'pieza', 'papelería'),
  ('REF0118', 'REGULADOR', 'pieza', 'mantenimiento'),
  ('REF0124', 'CURVA 350 TRANSPORTADOR', null, 'mantenimiento'),
  ('REF0125', 'TUBO 350 TRANSPORTADOR', 'pieza', 'mantenimiento'),
  ('REF0126', 'BOTA SENCILLA NORMAL SISTTEMA 350', 'pieza', 'uniformes'),
  ('TUB001', 'TUBO BEBEDERO PVC NORMAL', 'pieza', 'mantenimiento'),
  ('TUB002', 'UNIDOR SILLETA NORMAL ESPECIAL', 'pieza', 'mantenimiento'),
  ('TUB003', 'UNIDOR TUBO LISO', 'pieza', 'mantenimiento'),
  ('TUB004', 'BEBEDERO AUTOMATICO DE INICIACION', 'pieza', 'mantenimiento'),
  ('TUB005', 'GANCHO REDONDO COMEDERO PVC', 'pieza', 'mantenimiento'),
  ('TUB012', 'BEBEDERO DE NIPLE ACERO. INOX. CUERPO PLASTICO', 'pieza', 'mantenimiento'),
  ('VAC0003', 'AVILAB NC + BI CONN', 'pieza', 'vacuna'),
  ('FER474', 'PTR ACERO', 'pieza', 'mantenimiento'),
  ('TALL082', 'OXIGENO INDUSTRIAL', 'pieza', 'mantenimiento'),
  ('TALL083', 'EQUIPO DE CORTE', 'pieza', 'mantenimiento'),
  ('AVES013', 'AGUJAS METALICA', 'pieza', null),
  ('CERD035', 'DESCOLADORA DE ACERO', 'pieza', null),
  ('FER0037', 'ARENA DE RIO', null, 'mantenimiento'),
  ('FER0075', 'GUANTES', null, 'mantenimiento'),
  ('FER320', 'OVEROL DESECHABLE', 'pieza', 'mantenimiento'),
  ('MED00056', 'NEUMOENTER PLUS', 'kg', 'medicamento'),
  ('MED00061', 'SACANTER RD', 'pieza', 'medicamento'),
  ('MED00068', 'TIAMULINA 20%', 'pieza', 'medicamento'),
  ('MED00085', 'HEMOTRAT 100 ML', 'litro', 'medicamento'),
  ('MED00094', 'PROCINA SOL. INY 50 ML', 'pieza', 'medicamento'),
  ('MED00096', 'LUBRICANTE DIVASA PARA JERINGA', 'pieza', 'medicamento'),
  ('MED00099', 'AGUA BIODESTILADA GARRAFA 20LT', 'pieza', 'medicamento'),
  ('MED00102', 'SEBACICLINA 50 SOL. INY 500ML', 'pieza', 'medicamento'),
  ('MED00136', 'ZYTRA INY 100ML', null, 'medicamento'),
  ('MED00147', 'VARMECTIN 1% DE 1 LT', 'pieza', 'medicamento'),
  ('MED00150', 'AMIN-FORTE 500 ML', 'servicio', 'medicamento'),
  ('MED00151', 'VETAZUL', 'litro', 'medicamento'),
  ('MED00152', 'UTEREX 20', 'pieza', 'medicamento'),
  ('MED00153', 'CATGUT CON AGUJA', 'pieza', 'medicamento'),
  ('MED00154', 'NAVAJA BISTURI', 'pieza', 'medicamento'),
  ('MED00155', 'GUANTE PARA PALPAR', 'pieza', 'medicamento'),
  ('MED00169', 'AGUA TRIDESTILADA GARRAFA 20 LT', 'pieza', 'medicamento'),
  ('MED00170', 'TUBO VACUTAINER TAPA ROJA', 'pieza', 'medicamento'),
  ('MED00172', 'TERMOMETRO HIGROMETRO VAED', 'pieza', 'medicamento'),
  ('MED00173', 'AGUJA DESECHABLE C/100', 'pieza', 'medicamento'),
  ('MED00174', 'FLORAN 400 FRASCO 250 ML', 'pieza', 'medicamento'),
  ('MED00185', 'IMPACTO PULV 1 LT', 'pieza', 'medicamento'),
  ('MED00186', 'QUINOFLUX 250 ML', 'pieza', 'medicamento'),
  ('MED00201', 'PIROTERM GARR 5 LTS', 'pieza', 'medicamento'),
  ('MED00202', 'SHAC REVITAGRO 10 LT', 'pieza', 'medicamento'),
  ('MED0189', 'SEGURO EMBOLO ULTRAMATIC 2 ML', 'pieza', 'medicamento'),
  ('MED0190', 'VASTAGO ULTRAMATIC 2 ML', 'pieza', 'medicamento'),
  ('MED0191', 'MULETILLA 2 ML', 'pieza', 'medicamento'),
  ('MED0203', 'TULAXX 500 ML', 'pieza', 'medicamento'),
  ('MED0213', 'TYLOSIN 50 CUB 5KG', 'pieza', 'medicamento'),
  ('MED0239', 'ZYTRA LT', 'litro', 'medicamento'),
  ('MED0241', 'ZYTRA 20 KG', 'pieza', 'medicamento'),
  ('PINZA001', 'PINZA MUESCADORA DE 12MM', 'pieza', null),
  ('VAC0022', 'CANULA DE ASPIRARACION', 'pieza', 'vacuna'),
  ('MP0054', 'SALVADO', 'kg', 'materia prima'),
  ('AVES020', 'SERVICIOS DE ASISTENCIA DE PERSONAL MEDICO', 'servicio', null),
  ('AVES023', 'HONORARIOS', 'servicio', null),
  ('MP0090', 'TRIGO', 'kg', 'materia prima'),
  ('FER0082', 'JUEGO DE DADOS', null, 'mantenimiento'),
  ('FER0090', 'GRASA LIQUIDA', null, 'mantenimiento'),
  ('FER0145', 'SOLDADURA', 'pieza', 'mantenimiento'),
  ('FER0158', 'PINZA PORTA ELECTRODO', 'pieza', 'mantenimiento'),
  ('FER0169', 'ADAPTADOR INSERCION 2 HEMBRA', 'pieza', 'mantenimiento'),
  ('FER0171', 'ADAPTADOR FIERRO 3/4 NIPLE BOTELLA', 'pieza', 'mantenimiento'),
  ('FER0188', 'LUBRICANTE PVC', 'pieza', 'mantenimiento'),
  ('FER0189', 'DÚO DE DESARMADOR', 'pieza', 'mantenimiento'),
  ('FER0190', 'JUEGO DE 20 LLAVES COMBINADAS', 'pieza', 'mantenimiento'),
  ('FER0191', 'MANGO ARTICULADO CROMADO', 'pieza', 'mantenimiento'),
  ('FER0192', 'GRASERA RECTA', 'pieza', 'mantenimiento'),
  ('FER0255', 'CONEXION ALUMINO', 'pieza', 'mantenimiento'),
  ('FER362', 'JUEGO DE 7 LLAVES ALLEN', 'pieza', 'mantenimiento'),
  ('FER410', 'PINZA DE CORTE', 'pieza', 'mantenimiento'),
  ('GAS', 'GAS LICUADO DEL PETROLEO', null, 'gas'),
  ('REF0108', 'PINZA DE PRESION', 'pieza', 'mantenimiento'),
  ('REF0123', 'ARRANCADOR', 'pieza', 'mantenimiento'),
  ('REF0131', 'CONEXION MACHO', 'pieza', 'mantenimiento'),
  ('REF0132', 'CONEXION HEMBRA', 'pieza', 'mantenimiento'),
  ('REF0133', 'DESINCRUSTADOR DE METALES', 'pieza', 'mantenimiento'),
  ('TALL0118', 'GATILLO MV', 'pieza', 'mantenimiento'),
  ('TALL024', 'MANGUERA HIDRAULICA', 'pieza', 'mantenimiento'),
  ('TALL027', 'CHUCK RAPIDO HIDRAULICO', 'pieza', 'mantenimiento'),
  ('TALL028', 'NIPLE MACHO', 'pieza', 'mantenimiento'),
  ('TALL029', 'BANDA POWER KING', 'pieza', 'mantenimiento'),
  ('TALL056', 'FERULA DE ALUMINIO PARA MANGUERA', 'pieza', 'mantenimiento'),
  ('TALL060', 'LIMPIADOR DE MANOS', 'pieza', 'mantenimiento'),
  ('TALL081', 'INSERTO ACERO INOX', null, 'mantenimiento'),
  ('TALL119', 'BOQUILLA ROTOJET', 'pieza', 'mantenimiento'),
  ('TALL120', 'BOQUILLA VARIOJET', 'pieza', 'mantenimiento'),
  ('MAN0001', 'MANO DE OBRA', 'servicio', 'mantenimiento'),
  ('SER003', 'SERVICIO A BOMBA', null, null),
  ('TA009', 'REPARACION DE MOTOR', null, 'mantenimiento'),
  ('MED00015', 'CIPROBAC', 'pieza', 'medicamento'),
  ('MED00058', 'PARAMIX', 'pieza', 'medicamento'),
  ('ABA0015', 'FIBRAS', 'pieza', null),
  ('AGR0057', 'ASPERSORA 1LT', 'pieza', null),
  ('AVES029', 'PLANTA ELECTRICA MARCA PLANELEC', 'pieza', null),
  ('CEM003', 'CEMENTO TOLTECA', 'pieza', 'mantenimiento'),
  ('FEER310', 'LIMA ESCOFINA C/MANGO', 'pieza', null),
  ('FER0001', 'BROCHAS', 'pieza', 'mantenimiento'),
  ('FER0004', 'ESCOBAS', 'pieza', 'mantenimiento'),
  ('FER0005', 'BOMBAS DE AIRE', 'pieza', 'mantenimiento'),
  ('FER0008', 'VALVULAS HIDRAULICAS', 'pieza', 'mantenimiento'),
  ('FER0009', 'RODILLOS DE PINTAR', 'pieza', 'mantenimiento'),
  ('FER0010', 'ESPUMA', 'pieza', 'mantenimiento'),
  ('FER0013', 'LENTES PROCTECTORES', 'pieza', 'mantenimiento'),
  ('FER0014', 'CADENA', 'pieza', 'mantenimiento'),
  ('FER0016', 'TANQUE O CILINDRO DE GAS', 'pieza', 'mantenimiento'),
  ('FER00288', 'BOMBA MANUAL', 'pieza', 'mantenimiento'),
  ('FER00289', 'CEPILLO DE PLASTICO', 'pieza', 'mantenimiento'),
  ('FER00291', 'BOLSA CON 25 CINCHOS', 'pieza', 'mantenimiento'),
  ('FER0033', 'SELLADOR TRANPARENTE', 'pieza', 'mantenimiento'),
  ('FER0034', 'ALAMBRON', 'kg', 'mantenimiento'),
  ('FER0035', 'POLVO DE CONO', 'pieza', 'empaque'),
  ('FER0036', 'FESTER SILICON', 'pieza', 'mantenimiento'),
  ('FER0039', 'CODO 4X45 PVC', 'pieza', 'mantenimiento'),
  ('FER0041', 'CODO 3X45 PVC', 'pieza', 'mantenimiento'),
  ('FER0042', 'REDUCCION 4X3 OVC', 'pieza', 'mantenimiento'),
  ('FER0043', 'TEE 4 PVC', 'pieza', 'mantenimiento'),
  ('FER0044', 'SOGA', 'kg', 'mantenimiento'),
  ('FER0046', 'ACEITE AFLOJATODO', 'pieza', 'mantenimiento'),
  ('FER0050', 'RONDANA PLANA', 'pieza', 'mantenimiento'),
  ('FER0055', 'CORTADOR DE RAMAS', 'pieza', 'mantenimiento'),
  ('FER0058', 'LATA DE GAS', 'pieza', 'mantenimiento'),
  ('FER0062', 'CANDADO', 'pieza', 'mantenimiento'),
  ('FER0064', 'MOTOSIERRA', 'pieza', 'mantenimiento'),
  ('FER0065', 'SOPLETE LANZA LLAMAS', 'pieza', 'mantenimiento'),
  ('FER0066', 'CAJA DE HERRAMIENTAS', 'pieza', 'mantenimiento'),
  ('FER0067', 'DESBROZADORA', 'pieza', 'mantenimiento'),
  ('FER0069', 'CEMENTO AZUL', 'pieza', 'mantenimiento'),
  ('FER0070', 'SEGUETAS', 'pieza', 'mantenimiento'),
  ('FER0072', 'COCTACTO DUPLEX MARFIL', null, 'mantenimiento'),
  ('FER0073', 'CHALUPA GALVANIZADA', null, 'mantenimiento'),
  ('FER0076', 'ESMERILADORA ANGULAR INALAMBRICA', null, 'mantenimiento'),
  ('FER0077', 'DISCO SABLE', null, 'mantenimiento'),
  ('FER0078', 'HERRAMIENTA ROTATIVA', null, 'mantenimiento'),
  ('FER0079', 'MARRO OCTAGONAL', null, 'mantenimiento'),
  ('FER0083', 'ELECTRODO ACERO INOX.', null, 'mantenimiento'),
  ('FER0085', 'QUEMADOR', 'pieza', 'mantenimiento'),
  ('FER0087', 'MECHERO PARA LATA DE GAS', 'pieza', 'mantenimiento'),
  ('FER0089', 'RONDANA DE PRESION', null, 'mantenimiento'),
  ('FER0094', 'EXTENCION DE 2-1/2', null, 'mantenimiento'),
  ('FER0095', 'EXTENSION DE 5 PARA MATRACA', null, 'mantenimiento'),
  ('FER0097', 'CUCHILLA', null, 'mantenimiento'),
  ('FER0098', 'LINTERNA RECARGABLE', null, 'mantenimiento'),
  ('FER0099', 'PIJA HEXAGORNAL', null, 'mantenimiento'),
  ('FER0113', 'COA PARA BARRA REFORZADA', 'pieza', 'mantenimiento'),
  ('FER0114', 'POLIN MONTEN 3X6', 'pieza', 'mantenimiento'),
  ('FER0115', 'LAMINA GALVANIZADA', 'pieza', 'mantenimiento'),
  ('FER0116', 'SUJETADOR CON MATRACA', 'pieza', 'mantenimiento'),
  ('FER0117', 'CALENTADOR ECOLOGICO', 'pieza', 'mantenimiento'),
  ('FER0118', 'DESPACHADOR DE BROCAS', 'pieza', 'mantenimiento'),
  ('FER0119', 'TAMBO 200 LTS', 'pieza', 'mantenimiento'),
  ('FER0122', 'LUMINARIO LED', 'pieza', 'mantenimiento'),
  ('FER0124', 'LAVADERO CHICO GRANITO', 'pieza', 'mantenimiento'),
  ('FER0127', 'GAS BUTANO', 'pieza', 'mantenimiento'),
  ('FER0128', 'CORDON DUPLEX', 'pieza', 'mantenimiento'),
  ('FER0137', 'FLEXOMETRO', 'pieza', 'mantenimiento'),
  ('FER0141', 'MALLA POLLERA', 'pieza', 'mantenimiento'),
  ('FER0142', 'TUBO GALVANIZADO', 'pieza', 'mantenimiento'),
  ('FER0143', 'TUERCA HEXAGONAL', 'pieza', 'mantenimiento'),
  ('FER0144', 'TUBO HIDRAULICO', 'pieza', 'mantenimiento'),
  ('FER0146', 'BISAGRA TABULAR 3/8', 'pieza', 'mantenimiento'),
  ('FER0147', 'CARRETILLA', 'pieza', 'mantenimiento'),
  ('FER0153', 'NAVAJA', 'pieza', 'mantenimiento'),
  ('FER0154', 'CUTTER', 'pieza', 'mantenimiento'),
  ('FER0156', 'CODO INSERCCION 3/4', 'pieza', 'mantenimiento'),
  ('FER0157', 'SHAMPOO PARA AUTO', null, 'mantenimiento'),
  ('FER0160', 'FRANELA DE MICROFIBRA', 'pieza', 'mantenimiento'),
  ('FER0161', 'TRAPEADOR', 'pieza', 'mantenimiento'),
  ('FER0173', 'CARRETE DE HILO', 'pieza', 'mantenimiento'),
  ('FER0174', 'BROCA DE ALTA VELOCIDAD', 'pieza', 'mantenimiento'),
  ('FER0175', 'REDUCCION CAMPANA', 'pieza', 'mantenimiento'),
  ('FER0177', 'LLAVE PARA TUBO', 'pieza', 'mantenimiento'),
  ('FER0181', 'PILAS ALCALINAS', 'pieza', 'mantenimiento'),
  ('FER0184', 'CODO PVC 90X6', 'pieza', 'mantenimiento'),
  ('FER0187', 'LIMPIADOR PVC', 'pieza', 'mantenimiento'),
  ('FER0203', 'CESPOL POLIPROPILENO', 'pieza', 'mantenimiento'),
  ('FER0204', 'DISCO CORTE FINO', 'pieza', 'mantenimiento'),
  ('FER0205', 'NUDO PARA CABLE', 'pieza', 'mantenimiento'),
  ('FER0221', 'SENSOR FOTOELECTRICO', 'pieza', 'mantenimiento'),
  ('FER0223', 'ARRASTRE GRAVA P/METRO', 'pieza', 'mantenimiento'),
  ('FER0224', 'BOVEDILLA', 'pieza', 'mantenimiento'),
  ('FER0225', 'RAFIA', 'pieza', 'mantenimiento'),
  ('FER0226', 'REPUESTO PARA CAUTIN', 'pieza', 'mantenimiento'),
  ('FER0227', 'VALVULA PICHANCHA', 'pieza', 'mantenimiento'),
  ('FER0229', 'CEPILLO DE ALAMBRE', 'pieza', 'mantenimiento'),
  ('FER0230', 'ESPATULA', 'pieza', 'mantenimiento'),
  ('FER0231', 'ARRASTRE ARENA AMARILLA', 'pieza', 'mantenimiento'),
  ('FER0232', 'BOMBA ELECTRICA JET', 'pieza', 'mantenimiento'),
  ('FER0237', 'BOLSA DE TORNILLOS', 'pieza', 'mantenimiento'),
  ('FER0238', 'PARRILLA DE GAS', 'pieza', 'mantenimiento'),
  ('FER0239', 'REGULADOR DE GAS', 'pieza', 'mantenimiento'),
  ('FER0241', 'TAQUETE DE PLASTICO', 'pieza', 'mantenimiento'),
  ('FER0242', 'JUEGO DE BROCAS', 'pieza', 'mantenimiento'),
  ('FER0243', 'ESMALTE GALON', 'pieza', 'mantenimiento'),
  ('FER0244', 'MASCARILLA PARA POLVO', 'pieza', 'mantenimiento'),
  ('FER0249', 'MARTILLO DEMODELOR', 'pieza', 'mantenimiento'),
  ('FER0250', 'MARTILLO', 'pieza', 'mantenimiento'),
  ('FER0251', 'PLASTIACEROS JERINGAS', 'pieza', 'mantenimiento'),
  ('FER0252', 'ARMEX 15X15X4 VARILLA', 'pieza', 'mantenimiento'),
  ('FER0253', 'PORTALAMPARA', 'pieza', 'mantenimiento'),
  ('FER0254', 'TALADRO', 'pieza', 'mantenimiento'),
  ('FER0256', 'COMBO ROTO', 'pieza', 'mantenimiento'),
  ('FER0257', 'EXHIBIDOR DE POSO', 'pieza', 'mantenimiento'),
  ('FER0259', 'POLVILLO', 'kg', 'mantenimiento'),
  ('FER0267', 'CAIMAN KLEY', 'pieza', 'mantenimiento'),
  ('FER0268', 'TINACO', 'pieza', 'mantenimiento'),
  ('FER0269', 'BASE P/TINACO', 'pieza', 'mantenimiento'),
  ('FER0270', 'TRIANGULO P/AFILAR', 'pieza', 'mantenimiento'),
  ('FER0272', 'AZADON', 'pieza', 'mantenimiento'),
  ('FER0274', 'TERMOFUSORA', 'pieza', 'mantenimiento'),
  ('FER0275', 'GRASA DE CALCIO', 'pieza', 'mantenimiento'),
  ('FER0276', 'DADO LARGO', 'pieza', 'mantenimiento'),
  ('FER0280', 'RIN AZUL PARA LLANTA', 'pieza', 'mantenimiento'),
  ('FER0283', 'PALANCA FRONTAL METALICA', 'pieza', 'mantenimiento'),
  ('FER0284', 'SAPO PVC', 'pieza', 'mantenimiento'),
  ('FER0285', 'CINCEL DE CORTE FRIO', 'pieza', 'mantenimiento'),
  ('FER0287', 'PISTOLA METALICA', 'pieza', 'mantenimiento'),
  ('FER0294', 'CAZANGA CHICA', 'pieza', 'mantenimiento'),
  ('FER0295', 'MAZO DE HULE', 'pieza', 'mantenimiento'),
  ('FER0296', 'MATRACA CUADRO', 'pieza', 'mantenimiento'),
  ('FER0307', 'ALAMBRE RECOCIDO', 'pieza', 'mantenimiento'),
  ('FER086', 'CUERO DE CERA CON GUIA WC', 'pieza', 'mantenimiento'),
  ('FER301', 'ARMEX VARILLA 12X12X3', 'pieza', 'mantenimiento'),
  ('FER302', 'PUNTA POL', 'pieza', 'mantenimiento'),
  ('FER305', 'BARRETA DE UÑA', 'pieza', 'mantenimiento'),
  ('FER306', 'ACEITE SEMI-SINTETICO', 'pieza', 'mantenimiento'),
  ('FER307', 'CRISTAL P/CARETA', 'pieza', 'mantenimiento'),
  ('FER308', 'CAJA CUBREBOCAS', 'pieza', 'mantenimiento'),
  ('FER309', 'BANDOLA MOSQUETON DE ACERO', 'pieza', 'mantenimiento'),
  ('FER311', 'MANDRIL P/BROCA SIERRA', 'pieza', 'mantenimiento'),
  ('FER314', 'PINZA DE PUNTA Y CORTE 7"', 'pieza', 'mantenimiento'),
  ('FER315', 'HILO DE ARRANQUE DE MOTOR', 'pieza', 'mantenimiento'),
  ('FER316', 'PANOS DE MICROFIBRA 40X40', 'pieza', 'mantenimiento'),
  ('FER318', 'MACHETE', 'pieza', 'mantenimiento'),
  ('FER323', 'RASTRILLO RECTO', 'pieza', 'mantenimiento'),
  ('FER329', 'COMPRESOR DE AIRE', 'pieza', 'mantenimiento'),
  ('FER330', 'ESCALERA DE TIJERA', 'pieza', 'mantenimiento'),
  ('FER331', 'NIVEL LASER 20M', 'pieza', 'mantenimiento'),
  ('FER332', 'NIVEL 18', 'pieza', 'mantenimiento'),
  ('FER333', 'PLOMADA', 'pieza', 'mantenimiento'),
  ('FER334', 'REMACHADORA NEUMATICA', 'pieza', 'mantenimiento'),
  ('FER335', 'ROTOMARTILLO', 'pieza', 'mantenimiento'),
  ('FER336', 'ESCUADRA DE COMBINACION', 'pieza', 'mantenimiento'),
  ('FER337', 'PERICO PROFESIONAL', 'pieza', 'mantenimiento'),
  ('FER339', 'ARCO PROFESIONAL ALTA TENSION', 'pieza', 'mantenimiento'),
  ('FER340', 'ESLINGA', 'pieza', 'mantenimiento'),
  ('FER341', 'TOALLA DE MICROFIBRA', 'pieza', 'mantenimiento'),
  ('FER343', 'PLACA ARMADA ACERO', 'pieza', 'mantenimiento'),
  ('FER344', 'BLISTER CON 20 CLAVOS', 'pieza', 'mantenimiento'),
  ('FER345', 'TROZADORA/ CORTADORA', 'pieza', 'mantenimiento'),
  ('FER346', 'ALCAYATA', 'kg', 'mantenimiento'),
  ('FER347', 'GARRUCHA', 'pieza', 'mantenimiento'),
  ('FER348', 'PASTILLA TERMICA', 'pieza', 'mantenimiento'),
  ('FER349', 'FUMIGADOR DE MOCHILA', 'pieza', 'mantenimiento'),
  ('FER350', 'APAGADOR DE PALANCA', 'pieza', 'mantenimiento'),
  ('FER351', 'TELA MOSQUITERA', 'pieza', 'mantenimiento'),
  ('FER352', 'PEINE PARA TARRJAS', 'pieza', 'mantenimiento'),
  ('FER353', 'MONTACARGAS GASOLINS', 'pieza', 'mantenimiento'),
  ('FER354', 'HIDROLAVADORA ELECTRICA', 'pieza', 'mantenimiento'),
  ('FER356', 'ESTUCHE CON 4 DADOS MAGNETICOS', 'pieza', 'mantenimiento'),
  ('FER357', 'MACHUELO', 'pieza', 'mantenimiento'),
  ('FER358', 'ESLINGA OJO A OJO', 'pieza', 'mantenimiento'),
  ('FER359', 'MULTIHERRAMIENTA 13 FUNCIONES', 'pieza', 'mantenimiento'),
  ('FER363', 'IMPERMEABILIZANTE AKRIL', 'pieza', 'mantenimiento'),
  ('FER364', 'LADRILLO', 'pieza', 'mantenimiento'),
  ('FER365', 'UNIBLOCK UNITALE PEGAPISO', 'pieza', 'mantenimiento'),
  ('FER369', 'TIJERA PARA PODA', 'pieza', 'mantenimiento'),
  ('FER373', 'BIELDO PARA PAJA', 'pieza', 'mantenimiento'),
  ('FER374', 'LLAVE COMBINADA PRETUL', 'pieza', 'mantenimiento'),
  ('FER378', 'PASADOR DE CROMO', 'pieza', 'mantenimiento'),
  ('FER379', 'PINZA PROFESIONAL P/ELECTRICISTA', 'pieza', 'mantenimiento'),
  ('FER380', 'VALVULA PARA INFLAR', 'pieza', 'mantenimiento'),
  ('FER381', 'PINTURA EN AEROSOL', 'pieza', 'mantenimiento'),
  ('FER382', 'TIJERAS PARA RAMAS', 'pieza', 'mantenimiento'),
  ('FER383', 'LIMA REDONDA', 'pieza', 'mantenimiento'),
  ('FER384', 'MALLA GANADERA', 'pieza', 'mantenimiento'),
  ('FER386', 'YEE 4X2 PVC SANITARIO', 'pieza', 'mantenimiento'),
  ('FER387', 'COSTAL DE RAFIA', 'pieza', 'mantenimiento'),
  ('FER388', 'TANQUE BAJO CERAMICO', 'pieza', 'mantenimiento'),
  ('FER389', 'TAZA CERAMICA', 'pieza', 'mantenimiento'),
  ('FER391', 'CEPILLO IXTLE', 'pieza', 'mantenimiento'),
  ('FER396', 'BRIDA PARA TINACO', 'pieza', 'mantenimiento'),
  ('FER397', 'TANQUE NEGRO HORIZONTAL', 'pieza', 'mantenimiento'),
  ('FER398', 'DESTORNILLADOR', 'pieza', 'mantenimiento'),
  ('FER399', 'BLOCK SOLIDO', 'pieza', 'mantenimiento'),
  ('FER400', 'DADO CUADRO', 'pieza', 'mantenimiento'),
  ('FER401', 'FIJADOR DE ROSCAS', 'pieza', 'mantenimiento'),
  ('FER404', 'MALACATE', 'pieza', 'mantenimiento'),
  ('FER408', 'PALA', 'pieza', 'mantenimiento'),
  ('FER409', 'JUEGO DE DESARMADORES', 'pieza', 'mantenimiento'),
  ('FER420', 'ROLLO DE PLASTICO', 'pieza', 'mantenimiento'),
  ('FER422', 'SEMBRADORA MANUAL', 'pieza', 'mantenimiento'),
  ('FER423', 'GRAVA MTS', 'servicio', 'mantenimiento'),
  ('FER427', 'CINCHO PLASTICO', 'pieza', 'mantenimiento'),
  ('FER437', 'CARETE', 'pieza', 'mantenimiento'),
  ('FER438', 'VIGA', 'pieza', 'mantenimiento'),
  ('FER441', 'TEPETATE', 'pieza', 'mantenimiento'),
  ('FER442', 'RADIO', 'pieza', 'mantenimiento'),
  ('FER444', 'IMAN', 'pieza', 'mantenimiento'),
  ('FER445', 'GARRAFON', 'pieza', 'mantenimiento'),
  ('FER452', 'COPLE REPARACION PVC 4', 'pieza', 'mantenimiento'),
  ('FER457', 'DESARMADOR PLANO', 'pieza', 'mantenimiento'),
  ('FER464', 'CAMA DE ACERO', 'pieza', 'mantenimiento'),
  ('FER467', 'MANGO REPUESTO', 'pieza', 'mantenimiento'),
  ('FER468', 'INFLADOR CABEZA', 'pieza', 'mantenimiento'),
  ('FER469', 'CINTA IMPERMEABLE', 'pieza', 'mantenimiento'),
  ('FER472', 'REPUESTO DE MICAS', 'pieza', 'mantenimiento'),
  ('FER473', 'JUEGO DE LLAVES 8 ALLEN', 'pieza', 'mantenimiento'),
  ('FER475', 'RODILLERAS', 'pieza', 'mantenimiento'),
  ('FER476', 'ESTOPA', 'pieza', 'mantenimiento'),
  ('FER477', 'GUARDAPOLVO', 'pieza', 'mantenimiento'),
  ('FER478', 'CUERDA DE POLIESTER', 'pieza', 'mantenimiento'),
  ('FER479', 'GAVETA PLASTICO', 'pieza', 'mantenimiento'),
  ('FER480', 'MARMOLINA', 'kg', 'mantenimiento'),
  ('FER481', 'TANQUE BAJO', 'pieza', 'mantenimiento'),
  ('FER482', 'CASCAJO', 'kg', 'mantenimiento'),
  ('FER483', 'POSTE GANADERO', 'pieza', 'mantenimiento'),
  ('FER484', 'MALLA ELECTROSOLDAD', 'pieza', 'mantenimiento'),
  ('FER485', 'SOPLADORA', 'pieza', 'mantenimiento'),
  ('FER486', 'REDONDO', 'pieza', 'mantenimiento'),
  ('FER487', 'EMPLAYE', 'pieza', 'mantenimiento'),
  ('FER488', 'BARRETA', 'pieza', 'mantenimiento'),
  ('FER489', 'CAMARA P/LLANTA', 'pieza', 'mantenimiento'),
  ('FER490', 'CERRADURA', 'pieza', 'mantenimiento'),
  ('FER502', 'PLASTICERO', 'pieza', 'mantenimiento'),
  ('FER503', 'RECOGEDOR', 'pieza', 'mantenimiento'),
  ('FER504', 'JALADOR DE CONCRETO', 'pieza', 'mantenimiento'),
  ('FER505', 'CAZANGA GRANDE', 'pieza', 'mantenimiento'),
  ('FER506', 'MEDIDOR', 'pieza', 'mantenimiento'),
  ('GANADO0007', 'ARETE MED AMARILLO', 'pieza', 'animales'),
  ('LLAN001', 'LLANTAS PARA CAMIONES PESADO', 'pieza', 'mantenimiento'),
  ('MP1003', 'CASCARA COCIDA Y MOLIDA DE SOYA', 'kg', 'materia prima'),
  ('PAPE003', 'POSTE 2M', 'pieza', 'papelería'),
  ('PAPE038', 'RODAJA', 'pieza', 'papelería'),
  ('PIN001', 'PINTURA', 'pieza', 'mantenimiento'),
  ('REF0113', 'RONDANA', 'pieza', 'mantenimiento'),
  ('TALL003', 'THINNER AMERICADO', 'litro', 'mantenimiento'),
  ('TALL025', 'EMBUDO PLASTICO PARA LIQUIDO', 'pieza', 'mantenimiento'),
  ('TALL030', 'VARILLA PARA SOLDAR', null, 'mantenimiento'),
  ('TALL040', 'CAMARA PIONEER', 'pieza', 'mantenimiento'),
  ('TALL049', 'DISCOS', 'pieza', 'mantenimiento'),
  ('TALL066', 'LLANTAS', 'pieza', 'mantenimiento'),
  ('TALL071', 'CHAVETA', 'pieza', 'mantenimiento'),
  ('TALL090', 'PROBADOR DE CORRIENTE 20 CM', 'pieza', 'mantenimiento'),
  ('TALL091', 'PARCHE P/BICICLETA', 'pieza', 'mantenimiento'),
  ('TALL104', 'VARILLA DE DIRECCION', 'pieza', 'mantenimiento'),
  ('TALL107', 'KIT DE HERRAMIENTAS', 'pieza', 'mantenimiento'),
  ('TALL129', 'BOMBA', 'pieza', 'mantenimiento'),
  ('TALL135', 'CUBRE ASIENTOS', 'pieza', 'mantenimiento'),
  ('TUB0010', 'TUBO 6 SERIE 25', 'pieza', 'mantenimiento'),
  ('MP0030', 'MAIZ', 'kg', 'materia prima'),
  ('TALL038', 'FILTRO AGUA', null, 'mantenimiento'),
  ('TALL058', 'UNIDOR MACHO', 'pieza', 'mantenimiento'),
  ('TALL068', 'FILTRO DE COMBUSTIBLE', 'pieza', 'combustible'),
  ('TALL106', 'BAYONETA 155', 'pieza', 'mantenimiento'),
  ('TALL128', 'BASE FILTRO P/COMBUSTIBLE SENCILLA', 'pieza', 'combustible'),
  ('ABA002', 'BOLSA NEGRA', 'pieza', null),
  ('ABA009', 'CUCHARAS', 'pieza', null),
  ('FEE373', 'CAJA DE COMBINACION', 'pieza', null),
  ('FER0139', 'SOLDERA', 'pieza', 'mantenimiento'),
  ('FER0152', 'LIJA DE AGUA', 'pieza', 'mantenimiento'),
  ('FER0155', 'PUNTILLA DE CRUZ PARA TALADRO', 'pieza', 'mantenimiento'),
  ('FER0163', 'MASCARILLA TIPO CONCHA', 'pieza', 'mantenimiento'),
  ('FER0164', 'ROLLO DE RAFIA', 'pieza', 'mantenimiento'),
  ('FER0165', 'CONJUNTO IMPERMEABLE', 'pieza', 'mantenimiento'),
  ('FER0166', 'CALIBRADOR DIGITAL', 'pieza', 'mantenimiento'),
  ('FER0179', 'AEROSOL FLOUROSENTE PRETUL', 'pieza', 'mantenimiento'),
  ('FER0193', 'CASCO DE SEGURIDAD', 'pieza', 'mantenimiento'),
  ('FER0266', 'FAJA LUMBAR', 'pieza', 'mantenimiento'),
  ('FER0271', 'VENENO P/PLAGA EN ATOMIZADOR', 'pieza', 'mantenimiento'),
  ('FER0290', 'OREJA AJUSTABLE', 'pieza', 'mantenimiento'),
  ('FER0328', 'PIEDRA', 'kg', 'mantenimiento'),
  ('FER319', 'SUGETADOR DE MATRACA', 'pieza', 'mantenimiento'),
  ('FER375', 'LIMA PARA MOTOSIERRA', 'pieza', 'mantenimiento'),
  ('FER376', 'ACEITE MULTIUSOS AEROSOL', 'pieza', 'mantenimiento'),
  ('FER405', 'BALERO', 'pieza', 'mantenimiento'),
  ('FER456', 'BOMBA PRESURIZADORA', 'pieza', 'mantenimiento'),
  ('FER498', 'PORCELANA SANITARIA', 'pieza', 'mantenimiento'),
  ('FER500', 'RAQUETA MATA MOSCAS', 'pieza', 'mantenimiento'),
  ('FER507', 'DISCO ABRASIVO', 'pieza', 'mantenimiento'),
  ('FER508', 'DISCO LAMINADO', 'pieza', 'mantenimiento'),
  ('FER509', 'SOLADURA INFRA 6013', 'pieza', 'mantenimiento'),
  ('FER510', 'DESARMADOR DE CRUZ', 'pieza', 'mantenimiento'),
  ('FER511', 'FLEXOMETRO CONTRA IMPACTOS', 'pieza', 'mantenimiento'),
  ('FER514', 'PIJA GALVANIZADA', 'pieza', 'mantenimiento'),
  ('FER515', 'PARRILLA ELECTRICA', 'pieza', 'mantenimiento'),
  ('TA0001', 'ADICTIVO LIMPIADOR', 'pieza', 'mantenimiento'),
  ('TA0008', 'ARANDELAS', 'pieza', 'mantenimiento'),
  ('TALL0119', 'TAPAS DE ACEITE O COMBUSTIBLE', 'pieza', 'combustible'),
  ('TALL103', 'TENSOR', 'pieza', 'mantenimiento'),
  ('TALL138', 'CILINDRO', 'pieza', 'mantenimiento'),
  ('FER0167', 'CRAYON RAIDEX', 'pieza', 'mantenimiento'),
  ('FER455', 'AEROSOL RAIDEX', 'pieza', 'mantenimiento'),
  ('GANADO0006', 'ARETE MED BLANCO', 'pieza', 'animales'),
  ('GANADO0012', 'ARETE REDONDO AZUL', 'pieza', 'animales'),
  ('MED0240', 'AGUJA DERMASTEEL', 'pieza', 'medicamento'),
  ('FER327', 'BIRLOS', 'pieza', 'mantenimiento'),
  ('FER428', 'MONTE GALVANIZADO', 'pieza', 'mantenimiento'),
  ('MTO', 'ESTRUCTURAS', null, null),
  ('CHU0001', 'CHUMACERA', 'pieza', null),
  ('FER328', 'CATARINA', 'pieza', 'mantenimiento'),
  ('FER491', 'CONJUNTO ECONOMICO', 'pieza', 'empaque'),
  ('TALL004', 'ROTULA 5/8', 'pieza', 'mantenimiento'),
  ('TALL006', 'GRASA ALTA SKF', 'pieza', 'mantenimiento'),
  ('TALL117', 'ATP', 'pieza', 'mantenimiento'),
  ('REF0107', 'MUELLE', 'pieza', 'mantenimiento'),
  ('REF0114', 'PERCHA', 'pieza', 'mantenimiento'),
  ('TALL007', 'AMORTIGUADOR', 'pieza', 'mantenimiento'),
  ('TALL0105', 'GRANADA', 'pieza', 'mantenimiento'),
  ('TALL034', 'KIT BUJES', null, 'mantenimiento'),
  ('GANADO0011', 'APLICADOR CRONIPRES', 'pieza', 'animales'),
  ('MED00008', 'BIOESTROGEN', 'pieza', 'medicamento'),
  ('MED00020', 'CRONIPRES', 'pieza', 'medicamento'),
  ('MED00031', 'ECEGON', 'pieza', 'medicamento'),
  ('MED0224', 'CRONIBEN 20 ML', 'pieza', 'medicamento'),
  ('MED0225', 'CRONI-CIP 100 ML', 'pieza', 'medicamento'),
  ('MED0227', 'HERBALVET TA 1 LTR', 'pieza', 'medicamento'),
  ('MED0228', 'KIT ADAPTADOR MIN 7 VIT 500 ML', 'pieza', 'medicamento'),
  ('AGR0050', 'HAIFA SOP GG 25KG', 'kg', null),
  ('AGR0005', 'ENVASE GALON', 'pieza', null),
  ('OFICINA001', 'ESCRITORIO', 'pieza', 'papelería'),
  ('OFICINA002', 'ISO-SILLA VISITA', 'pieza', 'papelería'),
  ('OFICINA003', 'SILLA EJECUTIVA', 'pieza', 'papelería'),
  ('FER370', 'GOMAS PARA INICIAL', 'pieza', 'mantenimiento'),
  ('FER429', 'HULE NEOPRENO', 'pieza', 'mantenimiento'),
  ('REF0121', 'VALVULA LATERAL', 'pieza', 'mantenimiento'),
  ('REF0128', 'VALVULA TR-413', 'pieza', 'mantenimiento'),
  ('TAL141', 'BUJE CILINDRO', 'pieza', null),
  ('TALL0015', 'ROTULA', 'pieza', 'mantenimiento'),
  ('TALL0018', 'BALATAS', 'pieza', 'mantenimiento'),
  ('TALL037', 'ENGRASADO EN GENERAL', null, 'mantenimiento'),
  ('TALL053', 'BALANCEO', 'servicio', 'mantenimiento'),
  ('TALL054', 'DURATRAC RT', 'pieza', 'mantenimiento'),
  ('TALL055', 'WRANGLER DURATRAC', 'pieza', 'mantenimiento'),
  ('TALL065', 'ALINEACION', 'servicio', 'mantenimiento'),
  ('TALL067', 'RIN', 'pieza', 'mantenimiento'),
  ('TALL069', 'BRAZO DIRECCION', 'pieza', 'mantenimiento'),
  ('TALL072', 'KIT DE FRENOS', 'pieza', 'mantenimiento'),
  ('TALL089', 'EVOLUTION ATT 120/117R', 'pieza', 'mantenimiento'),
  ('TALL093', 'TERRA PLUS R-1 TT', 'pieza', 'mantenimiento'),
  ('TALL094', 'AGRI KING 85-122B-TL', 'pieza', 'mantenimiento'),
  ('TALL125', 'HORQUILLA', 'pieza', 'mantenimiento'),
  ('TALL126', 'KIT DE CALIPER', 'pieza', 'mantenimiento'),
  ('TALL134', 'EVOLUTION SPORT', 'pieza', 'mantenimiento'),
  ('TALL140', 'SOPORTE', 'pieza', 'mantenimiento'),
  ('TALL142', 'MAZA DE RUEDA', 'pieza', 'mantenimiento'),
  ('TALL151', 'CREMALLERA', 'pieza', 'mantenimiento'),
  ('TALL152', 'LIQUIDO DIRECCION', 'pieza', 'mantenimiento'),
  ('AVES027', 'BOQUILLAS ESPUMANTE MV CON VASO 1 LT', 'pieza', null),
  ('BERR0034', 'MODULO DE CALIBRACION', 'pieza', null),
  ('FER394', 'PLASTICO NEGRO', 'pieza', 'mantenimiento'),
  ('FER403', 'CHUPON BEBEDERO', 'pieza', 'mantenimiento'),
  ('RE001', 'REFRESCO', 'pieza', null),
  ('TALL141', 'REPARACION', null, 'mantenimiento'),
  ('TALL046', 'KIT CLUTCH', 'pieza', 'mantenimiento'),
  ('FER492', 'BOMBA DE GASOLINA', 'pieza', 'combustible'),
  ('GA002', 'GPS', 'pieza', null),
  ('REF0001', 'BOBINA', null, 'mantenimiento'),
  ('REF0002', 'BULBO MOTOVENTILADOR', null, 'mantenimiento'),
  ('TALL0104', 'BUJIA', 'pieza', 'mantenimiento'),
  ('TALL051', 'GALON DE ACEITE CASTROL', 'pieza', 'mantenimiento'),
  ('TALL064', 'LIMPIADORES DE AUTOMOTORES', 'pieza', 'mantenimiento'),
  ('TALL076', 'TAPA DELANTERA DE ALUMINIO', 'pieza', 'mantenimiento'),
  ('TALL077', 'TERMINAL DE OJO 210', 'pieza', 'mantenimiento'),
  ('TALL087', 'ADITIVO', 'pieza', 'mantenimiento'),
  ('TALL127', 'ROTOR DE DISTRIBUIDOR', 'pieza', 'mantenimiento'),
  ('FER00292', 'MADERA PARA CONSTRUCCION', 'pieza', 'mantenimiento'),
  ('FER0129', 'TRIPLAY DE PINO', 'pieza', 'mantenimiento'),
  ('GANADO0013', 'EMBRIONES RED BLAIR´S MEG 45F', 'pieza', 'animales'),
  ('HU001', 'HUEVO DE LINEA', null, null),
  ('MED00027', 'DILUENTE ESTERIL OCULAR', 'pieza', 'medicamento'),
  ('MED00055', 'MUCOLIT', 'pieza', 'medicamento'),
  ('MED00138', 'INNOVAC FCO. 100ML', 'pieza', 'medicamento'),
  ('MED0192', 'VAXIGEN R RND-H5 CONGELADA BLISTER', 'pieza', 'medicamento'),
  ('MED0193', 'BRONI-MEX R VAC. EMULSIONADA FCO. 500ML', 'pieza', 'medicamento'),
  ('MED0219', 'MUCOSOL 5 KG (50 SOBRES)', 'pieza', 'medicamento'),
  ('VAC0011', 'EMULCOR', 'pieza', 'vacuna'),
  ('VAC0013', 'L-PRRS CONGELADO', 'pieza', 'vacuna'),
  ('AVES0010', 'REACCIONES FEBRILES', 'servicio', null),
  ('AVES0011', 'COPROPARASITOSCOPICO', 'servicio', null),
  ('AVES0012', 'EXUDADO FARINGEO', 'servicio', null),
  ('AVES001', 'RT-PCR EN TIEMPO REAL DE BONQUITIS INFECCIOSA', 'servicio', null),
  ('AVES002', 'PCR TIEMPO REAL DE MYCOPLASMA MULTIPLEX', 'servicio', null),
  ('AVES003', 'AISLAMIENTO BACTERIOLOGICO GENERAL', 'servicio', null),
  ('AVES004', 'TOMA DE MUESTRA AVES', 'servicio', null),
  ('AVES005', 'ELISA MICROPLASMA GALLISEPTICUM', 'servicio', 'laboratorio'),
  ('AVES006', 'ELISA BI (IBV)', 'pieza', 'laboratorio'),
  ('AVES007', 'ELISA MICROPLASMA SINOVIAE', 'servicio', 'laboratorio'),
  ('AVES008', 'INHIBICION DE LA HEMAGLUTINACION (HI) DE MG, MS', 'servicio', null),
  ('AVES009', 'INHIBICION DE LA HEMAGLUTINACION (HI) DE NC', 'servicio', null),
  ('MED00032', 'ECO- ENROFLOR 10% ORAL', 'pieza', 'medicamento'),
  ('MED00033', 'ECO-FLOR PLUS INY', 'pieza', 'medicamento'),
  ('MED00034', 'ECOMUTIN CTC PREM', 'pieza', 'medicamento'),
  ('MED00035', 'ECO-THERM POLVO', 'pieza', 'medicamento'),
  ('MED00036', 'ECOX 5%', 'pieza', 'medicamento'),
  ('MED00037', 'ELECTRO- ZOO', 'pieza', 'medicamento'),
  ('MED00046', 'GERMI-ZOO PLUS', 'pieza', 'medicamento'),
  ('MED00052', 'LINCOESPECTINO 15%', 'pieza', 'medicamento'),
  ('MED00072', 'TYLOSIN FOSFATO', 'pieza', 'medicamento'),
  ('MED00082', 'FLOXA-ZOO 20% PEMIX DE 25 KG', 'pieza', 'medicamento'),
  ('MED00106', 'AMOXI-ZOO 50%', 'pieza', 'medicamento'),
  ('MED00107', 'AMOXIGEN 15% INY', 'pieza', 'medicamento'),
  ('MED00108', 'AMOXIGEN 15% POLVO', 'pieza', 'medicamento'),
  ('MED00125', 'DIPIRIN-500 INY 250 ML', 'pieza', 'medicamento'),
  ('MED00126', 'ECO-ENFLOX 10 INY 250ML', 'pieza', 'medicamento'),
  ('MED00127', 'SULTRI-ZOO PS DE 20 KG', 'pieza', 'medicamento'),
  ('MED00128', 'ECO-FLOR 10% ORAL DE 20 LTS', 'pieza', 'medicamento'),
  ('MED00130', 'ENROBROX 10% INY 250 ML', 'pieza', 'medicamento'),
  ('MED00131', 'IVER-ZOO 1% INY 250 ML', 'pieza', 'medicamento'),
  ('MED00132', 'OXITO-ZOO 20 UI/ML INY 100 ML', 'pieza', 'medicamento'),
  ('MED00141', 'TILMICO-ZOO ORAL DE 5 LTS', 'pieza', 'medicamento'),
  ('MED00156', 'GENTA-ZOO 10%', 'pieza', 'medicamento'),
  ('MED00157', 'TYLOSIN-200 INY 250 ML', 'pieza', 'medicamento'),
  ('MED00158', 'TIAN-BROXOL DE 20 LTS', 'pieza', 'medicamento'),
  ('MED00159', 'ECO-VIT B INY DE 100 ML', 'pieza', 'medicamento'),
  ('MED00160', 'CEFTIO-ZOO PLUS INY 100 ML', 'pieza', 'medicamento'),
  ('MED0223', 'DEXA-ZOO 0.2% INY 100 ML', 'pieza', 'medicamento'),
  ('MED0243', 'DETER-Z00 CLORADO DE 20 L', 'pieza', 'medicamento'),
  ('MED0248', 'MEGLU-ZOO INY 250 ML', 'pieza', 'medicamento'),
  ('MED0249', 'ECO-FLOR 30% INY 100ML', 'pieza', 'medicamento'),
  ('MP0085', 'LINCO-ZOO 11% PREMIX 25KG', 'pieza', 'materia prima'),
  ('MP0101', 'TIAMU-ZOO 10% PREMIX 25KG', 'kg', 'materia prima'),
  ('MP111', 'ECO-FLOR 4% PREM DE 25KG', 'kg', 'materia prima'),
  ('PT036', 'ECO-FLOR PREM', 'kg', null),
  ('MED00021', 'DECAVIT C CONCENTRADO', 'pieza', 'medicamento'),
  ('MED00026', 'DILUENTE OCULAR', 'pieza', 'medicamento'),
  ('MED00040', 'EXPECTRIM CONCENTRADO', 'pieza', 'medicamento'),
  ('MED00062', 'SANODEZ PLUS', 'pieza', 'medicamento'),
  ('MED00066', 'TERRADYNE', 'pieza', 'medicamento'),
  ('MED00187', 'CITRUS-FLEX 5LTS', 'pieza', 'medicamento'),
  ('MED0188', 'AVIMEX - ST 5KG', 'pieza', 'medicamento'),
  ('MED0211', 'BIOMAX AEROSOL', 'pieza', 'medicamento'),
  ('MED0212', 'ULTRA-LITE 20KG', 'pieza', 'medicamento'),
  ('MED0218', 'FOSFOMICINA SODICA AVILAB 10 KG', 'pieza', 'medicamento'),
  ('MED0450', 'THERANEKRON D6 50 ML', 'pieza', 'medicamento'),
  ('MED0451', 'ENROTRIM 20% 5L', 'pieza', 'medicamento'),
  ('MP112', 'IVERMIX 0.6% 5KG', 'kg', 'materia prima'),
  ('PT041', 'GLUTALAB REFORT 20 L', null, null),
  ('VAC0001', 'AVILAB FOSFOMICINA 20%', 'pieza', 'vacuna'),
  ('VAC0002', 'AVILAB NC + BI', 'pieza', 'vacuna'),
  ('VAC0005', 'AVILAB NEWCASTLE + BONQUITIS', 'pieza', 'vacuna'),
  ('VAC0007', 'AVILAB REVGEN H7N3', 'pieza', 'vacuna'),
  ('VAC0009', 'BIOBRON 10', 'pieza', 'vacuna'),
  ('VAC0023', 'VACUNA CONTRA ENCEFALOMIELITIS Y VIRUELA', 'pieza', 'vacuna'),
  ('VAC0024', 'DILUENTE ESTERIL PUNCION 10 M', 'pieza', 'vacuna'),
  ('TA0005', 'ACEITE DE TRANSMISION', 'pieza', 'mantenimiento'),
  ('TALL0126', 'MEX.DE LUB.HIDRA MH-300 CUB/19LT', 'pieza', 'mantenimiento'),
  ('TALL0127', 'MEX.DE LUB.GRASA MULTILITIO', 'pieza', 'mantenimiento'),
  ('TALL0128', 'MEX.DE LUB TRANS SAE', 'pieza', 'mantenimiento'),
  ('TALL050', 'GRASA MULTILITIO', 'pieza', 'mantenimiento'),
  ('FER0196', 'ARMELLA CERRADA', 'pieza', 'mantenimiento'),
  ('FER407', 'ANTENA', 'pieza', 'mantenimiento'),
  ('FER312', 'IMPERFEST E 19 L', 'pieza', 'mantenimiento'),
  ('FER355', 'REVOLVEDORA DE PINTURA', 'pieza', 'mantenimiento'),
  ('FER368', 'MICROLASTIC', 'pieza', 'mantenimiento'),
  ('FER496', 'GALON DE CEMENT PLASTIC', 'pieza', 'mantenimiento'),
  ('PIN002', 'VINILICA GLOSS', 'pieza', 'mantenimiento'),
  ('FER493', 'SOLDADORA', 'pieza', 'mantenimiento'),
  ('REF0116', 'PALANCA DE CAMBIOS', 'pieza', 'mantenimiento'),
  ('REF0129', 'ESPEJO CAMION', 'pieza', 'mantenimiento'),
  ('TALL0124', 'FLECHAS', 'pieza', 'mantenimiento'),
  ('TALL0125', 'RETEN', 'pieza', 'mantenimiento'),
  ('TALL043', 'MOTOR HIDRAULICO', 'pieza', 'mantenimiento'),
  ('TALL150', 'ENGRANE', 'pieza', 'mantenimiento'),
  ('DOL001', 'DOLARES', 'servicio', null),
  ('TALL015', 'MANITA ROJA UNIVERSAL', null, 'mantenimiento'),
  ('TALL016', 'MANITA AZUL UNIVERSAL', null, 'mantenimiento'),
  ('TALL017', 'ENSAMBLE 3 EN 1 ELECTRICO Y AIRE', null, 'mantenimiento'),
  ('TALL019', 'COMPUTADORA', null, 'mantenimiento'),
  ('TALL020', 'MEDIA LUNA', null, 'mantenimiento'),
  ('TALL021', 'PLAFON LED AMLOYA GPL-3070', null, 'mantenimiento'),
  ('TALL023', 'KIT DE MUELAS', null, 'mantenimiento'),
  ('MUE003', 'LAVADORA', 'pieza', null),
  ('MP0055', 'SORGO', 'kg', 'materia prima'),
  ('TALL031', 'POSTENFRIADOR KENWORTH', null, 'mantenimiento'),
  ('TALL032', 'RADIADOR', null, 'mantenimiento'),
  ('TALL048', 'FRENO DE DISCO', 'pieza', 'mantenimiento'),
  ('TALL085', 'SENSOR POSICION ISM', 'pieza', 'mantenimiento'),
  ('TALL116', 'LIQUIDO FRENOS', 'pieza', 'mantenimiento'),
  ('TALL148', 'FILTRO DE ACEITE DE MOTOR', 'pieza', 'mantenimiento'),
  ('MP0058', 'NUMIFOS 25 KG', 'kg', 'materia prima'),
  ('MP0001', 'CERD- DESARROLLO NUTRIX', 'kg', 'materia prima'),
  ('MP0002', 'CERD-CRECIMIENTO NUTRIX', 'kg', 'materia prima'),
  ('MP0004', 'CERD-FINALIZADOR NUTRIX', 'kg', 'materia prima'),
  ('MP0006', 'CERD-GESTACION NUTRIX', 'kg', 'materia prima'),
  ('MP0007', 'CERD-INICIADOR NUTRIX', 'kg', 'materia prima'),
  ('MP0047', 'RAMARI LACTANCIA REFORZADO', 'kg', 'materia prima'),
  ('MP0050', 'REEMPLAZO 1 NX', 'kg', 'materia prima'),
  ('MP0051', 'REEMPLAZO 2 NX', 'kg', 'materia prima'),
  ('MP0052', 'REEMPLAZO 3 NX', 'kg', 'materia prima'),
  ('PT003', 'NX CRECIMIENTO NUTRIX', null, null),
  ('PT004', 'NX DESARROLLO NUTRIX', 'kg', null),
  ('PT005', 'NX FINALIZADOR NUTRIX', 'kg', null),
  ('PT006', 'NX GESTACION NUTRIX', 'kg', null),
  ('PT007', 'NX INICIADOR REFORZADO', 'kg', null),
  ('PT008', 'NX LACTANCIA NUTRIX', 'kg', null),
  ('PT010', 'NX REEMPLAZOS 2 NUTRIX', 'kg', null),
  ('PT011', 'NX REEMPLAZOS 3 NUTRIX', 'kg', null),
  ('TALL131', 'TIMMER RELOJ MECANICO', 'pieza', 'mantenimiento'),
  ('AVES022', 'SELLO', 'servicio', null),
  ('CERD018', 'GEL LUBRICANTE', 'pieza', null),
  ('FER0262', 'INYECTOR VENTURI PLASTICO', 'pieza', 'mantenimiento'),
  ('FER421', 'PATA', 'pieza', 'mantenimiento'),
  ('FER440', 'CABINA', 'pieza', 'mantenimiento'),
  ('PAPE087', 'PEDAL', 'pieza', 'papelería'),
  ('REF0110', 'JUEGO NUDO', 'pieza', 'mantenimiento'),
  ('REF0111', 'PLUMA EQ PESADO', 'pieza', 'mantenimiento'),
  ('REF0115', 'VALVULA DE ESCAPE', 'pieza', 'mantenimiento'),
  ('REF0120', 'GASOLINA TOTAL', 'pieza', 'combustible'),
  ('REF0130', 'SEGURO EXTERNO', 'pieza', 'mantenimiento'),
  ('TALL0102', 'GANCHO PARA COFRE', 'pieza', 'mantenimiento'),
  ('TALL0103', 'MARCADOR TEMPERATURA', 'pieza', 'mantenimiento'),
  ('TALL0146', 'MIRILLA', 'pieza', 'mantenimiento'),
  ('TALL041', 'PLAFON LED', 'pieza', 'mantenimiento'),
  ('TALL062', 'LIMPIADORES DE PROPOSITO GENERAL', 'pieza', 'mantenimiento'),
  ('TALL073', 'RETEN DELANTERO', 'pieza', 'mantenimiento'),
  ('TALL074', 'INTERRUPTOR PALANCA', 'pieza', 'mantenimiento'),
  ('TALL075', 'ENCHUFE ZINC AZUL', 'pieza', 'mantenimiento'),
  ('TALL078', 'BARRIL 1/4 FRENOS DE AIRE', null, 'mantenimiento'),
  ('TALL079', 'TERMINAL INSTALACION UNION #14', 'pieza', 'mantenimiento'),
  ('TALL080', 'TUERCA 1/4 FRENOS DE AIRE', 'pieza', 'mantenimiento'),
  ('TALL086', 'DIAGNOSTICO', 'pieza', 'mantenimiento'),
  ('TALL096', 'MARCHA', 'pieza', 'mantenimiento'),
  ('TALL101', 'EJE ROTACION', 'pieza', 'mantenimiento'),
  ('TALL109', 'PRESTONE ANTICONGELANTE', 'pieza', 'mantenimiento'),
  ('TALL110', 'PATINES', 'pieza', 'mantenimiento'),
  ('TALL112', 'CAJA DIRECCION', 'pieza', 'mantenimiento'),
  ('TALL113', 'BOLSA HEMBRA KW', 'pieza', 'mantenimiento'),
  ('TALL114', 'LUZ POSICIONAL MICA', 'pieza', 'mantenimiento'),
  ('TALL133', 'FLECHA EJE DELANTERO', 'pieza', 'mantenimiento'),
  ('TALL146', 'SINCHO', 'pieza', 'mantenimiento'),
  ('TALL147', 'FARO', 'pieza', 'mantenimiento'),
  ('TUB011', 'TERMOFIL', 'pieza', 'mantenimiento'),
  ('REF0109', 'ADILUB ATF', 'pieza', 'mantenimiento'),
  ('TALL0130', 'MOBIL DELVAC', 'pieza', 'mantenimiento'),
  ('TALL0131', 'VALVOLINE ALL-FLEET', 'pieza', 'mantenimiento'),
  ('TALL042', 'CASE CAT', 'pieza', 'mantenimiento'),
  ('TALL124', 'MOBIL DELVA LEGEND HIDRAULICO 19 LT', 'pieza', 'mantenimiento'),
  ('TA0006', 'PURIFICADOR DE AIRE', 'pieza', 'mantenimiento'),
  ('TA0007', 'LIMPIADOR DE VIDRIOS', 'pieza', 'mantenimiento'),
  ('PASE0001', 'PASE', 'servicio', null),
  ('TALL059', 'O RING NITRILO', 'pieza', 'mantenimiento'),
  ('TALL098', 'PINO DESODORANTE', 'pieza', 'mantenimiento'),
  ('TALL144', 'HOJA LIMPIA PARA BRISAS', 'pieza', 'mantenimiento'),
  ('BER001', 'ANALISIS DE ESXTRACTO SATURADO', 'servicio', 'laboratorio'),
  ('BER002', 'ANALISIS DE FOLIAR CON NITROGENO TOTAL', 'servicio', 'laboratorio'),
  ('BERR0032', 'ANALISIS DE FERTILIDAD', 'servicio', 'laboratorio'),
  ('BERR0042', 'ANALISIS FITOPATOLOGICO (HONGO, BACTERIAS, NEMATODOS)', 'servicio', 'laboratorio'),
  ('MED00044', 'GENETICA LIQUIDA 410', 'pieza', 'medicamento'),
  ('MED00092', 'GENETICA LIQUIDA 337', 'pieza', 'medicamento'),
  ('AVES014', 'BROMATOLOGICO', 'servicio', null),
  ('AVES015', 'PAQUETE DE MICOTOXINAS', 'servicio', null),
  ('AVES016', 'ANALISIS BACTERIOLOGICO', 'servicio', 'laboratorio'),
  ('AVES017', 'FISICO QUIMICO', 'servicio', null),
  ('AVES030', 'TERMONEBULIZADOR', 'pieza', null),
  ('FER0228', 'JUEGO REF ULTRAMTIC 2ML', 'pieza', 'mantenimiento'),
  ('FER413', 'CILINDRO CRISTAL ULTRAMATIC', 'pieza', 'mantenimiento'),
  ('FER414', 'APOYO PARA DEDOS', 'pieza', 'mantenimiento'),
  ('FER415', 'CASQUETE DE METAL', 'pieza', 'mantenimiento'),
  ('GANADO0001', 'ARGOLLAS PARA TOTO', 'pieza', 'animales'),
  ('GANADO0002', 'ARGOLLA P/BECERRO', 'pieza', 'animales'),
  ('GANADO0003', 'VITABEVERRAS HP 25%', 'kg', 'animales'),
  ('MED00013', 'CAOLIN', 'pieza', 'medicamento'),
  ('MED00077', 'VITA- CEEP FEEDING', 'pieza', 'medicamento'),
  ('MED0214', 'BUTOX 1 LITRO', 'pieza', 'medicamento'),
  ('MED0215', 'BIO-FLEX 1LT', 'pieza', 'medicamento'),
  ('MED0236', 'FAENA FUERTE 1LT', 'pieza', 'medicamento'),
  ('MED0237', 'ASUNTOL LIQ 1LT', 'pieza', 'medicamento'),
  ('MP0107', 'VITACAT MICHI 10 KG', 'kg', 'materia prima'),
  ('MP113', 'BLOCK OVI-PHOS 5% OVINOS 10 KG', 'pieza', 'materia prima'),
  ('MED00060', 'PORCIGUERVER', 'kg', 'medicamento'),
  ('MP0094', 'PASTA DE SOYA', 'kg', 'materia prima'),
  ('MED00018', 'COLLIPEN L.A', 'pieza', 'medicamento'),
  ('FER047', 'BARRA DE DIRECCION', 'pieza', 'mantenimiento'),
  ('REF0122', 'COLLARIN', 'pieza', 'mantenimiento'),
  ('TALL0019', 'KIY DE HERRAJES', 'pieza', 'mantenimiento'),
  ('TALL0029', 'TAMBOR', 'pieza', 'mantenimiento'),
  ('TALL008', 'TAZA DELANTERA', 'pieza', 'mantenimiento'),
  ('TALL0122', 'MAZA MOTRIZ', 'pieza', 'mantenimiento'),
  ('TALL0123', 'CONO Y TAZA', 'pieza', 'empaque'),
  ('TALL014', 'YUGO', 'pieza', 'mantenimiento'),
  ('OFI001', 'PANTALON', 'pieza', null),
  ('OFI002', 'PLAYERA', 'pieza', null),
  ('MED00028', 'DIP SABOR A FRUTAL E', 'pieza', 'medicamento'),
  ('MP0106', 'DIP SABOR VAINILLA', 'kg', 'materia prima'),
  ('FER00279', 'CRIBA PARA MOLINO', 'pieza', 'mantenimiento'),
  ('AGR0065', 'QUAT DES 20 LTS', 'pieza', null),
  ('MED00016', 'CLEAN DES', 'pieza', 'medicamento'),
  ('MED00053', 'LINCOFLOR', 'pieza', 'medicamento'),
  ('MED00063', 'SECANTE DE', 'pieza', 'medicamento'),
  ('MED00067', 'THERMODES LQ', 'pieza', 'medicamento'),
  ('MED00069', 'TILMICODES LQ', 'pieza', 'medicamento'),
  ('MED00080', 'NORFLORDES 200 LQ', 'litro', 'medicamento'),
  ('MED00081', 'FOSFODES 100 LQ 20 LTS', 'litro', 'medicamento'),
  ('MED00097', 'BOLFO 100G TALCO', 'pieza', 'medicamento'),
  ('MED00203', 'TILODES SOL 20 LTS', 'pieza', 'medicamento'),
  ('MED0452', 'TILOSINA 200 DE 250 ML', 'pieza', 'medicamento'),
  ('MED00119', 'DIAMAL. ROD CEREAL COSTAL 25KG', 'kg', 'medicamento'),
  ('MED0202', 'AGITA 10% 400 GRS', 'pieza', 'medicamento'),
  ('ELEC11', 'DIELECTRONIC DPF', 'pieza', 'mantenimiento'),
  ('FER450', 'RELEVADOR BIOMETALICO', 'pieza', 'mantenimiento'),
  ('FER516', 'CUÑA MEDIA LUNA', 'pieza', 'mantenimiento'),
  ('TALL108', 'POLEA', 'pieza', 'mantenimiento'),
  ('TALL130', 'CUADRADO', 'pieza', 'mantenimiento'),
  ('TALL139', '''60B30 S,M SPROCKET', 'pieza', 'mantenimiento'),
  ('TALL149', 'REDUCTOR', 'pieza', 'mantenimiento'),
  ('CERD010', 'MAQUILA DOSIS TN REX 90 ML', 'pieza', null),
  ('CERD011', 'CAJA TRANSPORTE 5', 'pieza', null),
  ('CERD012', 'CAJA TRANSPORTE 3', 'pieza', null),
  ('CERD013', 'CAJA TRANSPORTE 4', 'pieza', null),
  ('CERD014', 'TRANSPORTE SCM', 'servicio', null),
  ('CERD016', 'ANALISIS PCR POR DOSIS SEMEN', 'servicio', 'laboratorio'),
  ('CERD026', 'CAJA TRANSPORTE 2', 'pieza', null),
  ('CERD038', 'HOSPEDEJE CUARENTENA PIC 410', 'servicio', null),
  ('CERD09', 'ANALITICA ENTRADA / SALIDA CENTRO', 'pieza', null),
  ('CERDO06', 'CAJA TRANSPORTE 1', 'pieza', null),
  ('MED00112', 'MAQUILA DOSID LD DANISH GENETIC', 'servicio', 'medicamento'),
  ('MED00113', 'MAQUILA DE DOSIS TN REX 90ML', 'servicio', 'medicamento'),
  ('MED00114', 'MAQUILA DE DOSIS 410 90ML', 'servicio', 'medicamento'),
  ('MED00115', 'DOSIS LW DANISH GENETICS', 'pieza', 'medicamento'),
  ('MED00116', 'DOSIS LD DANISH GENETIC', 'pieza', 'medicamento'),
  ('MED00117', 'DOSIS P18 90ML', 'pieza', 'medicamento'),
  ('MED00118', 'DOSIS 410 90ML', 'pieza', 'medicamento'),
  ('MED0194', 'MAQUILA DE DOSIS LW DANISH GENETICS 90 ML', 'servicio', 'medicamento'),
  ('MED0195', 'MAQUILA DE DOSIS LW DANISH GENETICS C60M', 'servicio', 'medicamento'),
  ('MED0204', 'MAQUILA DE DOSIS LD DANISH GENETICS', 'pieza', 'medicamento'),
  ('AGR0051', 'AQUA PAK MINI SMART', 'pieza', null),
  ('AGRO0050', 'NEBULIZADOR VERDE MICRO 180°', 'pieza', null),
  ('BERR0045', 'ENLACE SEGURIDAD', 'pieza', null),
  ('FER0186', 'TUBERIA PVC', 'pieza', 'mantenimiento'),
  ('FER0261', 'HEMBRAS PVC 1 1/2', 'pieza', 'mantenimiento'),
  ('FER451', 'CONECTOR INICIAL C/GOMA INSERCION GESTIRRIEGO', 'pieza', 'mantenimiento'),
  ('FER453', 'MANGUERA CON GOTERO', 'pieza', 'mantenimiento'),
  ('FER454', 'MINIVALVULA', 'pieza', 'mantenimiento'),
  ('MED00004', 'BASE BECERRO', 'pieza', 'medicamento'),
  ('MP0012', 'CORRAL ELITE 150 F', 'kg', 'materia prima'),
  ('MP0013', 'CORRAL ELITE 150 MR', 'kg', 'materia prima'),
  ('MP0014', 'CORRAL OVINO', 'kg', 'materia prima'),
  ('MED00065', 'SUISCOX', 'pieza', 'medicamento'),
  ('TALL036', 'HOST MENSUAL CON REPORTES SECUENSIALES', 'servicio', 'mantenimiento'),
  ('MP0031', 'MICRO CERDOS CRECIMIENTO TURBO SORGO', 'kg', 'materia prima'),
  ('MP0032', 'MICRO CERDOS DESARROLLO TURBO SORGO', 'kg', 'materia prima'),
  ('MP0033', 'MICRO CERDOS ENGORDA', 'kg', 'materia prima'),
  ('MP0034', 'MICRO CERDOS INICIADOR TURBO SORGO', 'kg', 'materia prima'),
  ('MP0042', 'POWER FEED DOS', 'kg', 'materia prima'),
  ('MP0043', 'POWER FEED TRES', 'kg', 'materia prima'),
  ('MP0044', 'POWER FEED UNO', 'kg', 'materia prima'),
  ('MP0097', 'MICRO CERDOS PREINICIADOR', null, 'materia prima'),
  ('MP0098', 'MICRO CERDAS GESTACION TURBO SORGO', null, 'materia prima'),
  ('MP0099', 'MICRO CERDAS LACTANCIA', null, 'materia prima'),
  ('MP0105', 'MICRO CERDAS REEMPLAZOS', 'kg', 'materia prima'),
  ('MP0110', 'POWER FEED CUATRO TLM', 'kg', 'materia prima'),
  ('MP110', 'CERTYL CG 40', 'kg', 'materia prima'),
  ('MED0220', 'AMANTADINA CLORHIDRATO 25 KG', 'pieza', 'medicamento'),
  ('VAC0010', 'CIRCUMVENT PCVM', 'pieza', 'vacuna'),
  ('VAC0015', 'PORCILIS PCV', 'pieza', 'vacuna'),
  ('VAC0020', 'PORCILIS AR-T', null, 'vacuna'),
  ('VAC0021', 'PORCILIS COLICLOS 25 DS', 'pieza', 'vacuna'),
  ('VAC0025', 'PORCILIS ERY-PARVO+LEPTO', 'pieza', 'vacuna'),
  ('VAC0030', 'PORCILIS PORCOLI DF 25 DS 50 ML', 'pieza', 'vacuna'),
  ('FER0140', 'TAQUETE BLANCO', 'pieza', 'mantenimiento'),
  ('PT032', 'BZ-FARM', 'kg', null),
  ('MED00142', 'SEMEN', null, 'medicamento'),
  ('MED0235', 'SEMEN TN REX', 'pieza', 'medicamento'),
  ('PAPE072', 'ENVIO DE CARTA', 'pieza', 'papelería'),
  ('MED00123', 'SUIGEN DONOBAN-10', null, 'medicamento'),
  ('MED00175', 'LT-IVAX 1X1000DS 117 LA', 'pieza', 'medicamento'),
  ('MED00176', 'DILUENTE 1X30 ML', 'pieza', 'medicamento'),
  ('MED0200', 'SUIGEN PVC2/100 ML', 'pieza', 'medicamento'),
  ('MED0216', 'FORTIUS L.A. 250 ML', 'pieza', 'medicamento'),
  ('MED0217', 'POTENCIL 250 ML', 'pieza', 'medicamento'),
  ('MP0068', 'SURAMOX', 'kg', 'materia prima'),
  ('MP0074', 'LIQUITRACE', 'kg', 'materia prima'),
  ('PT043', 'LIDERCAN ADULTO', null, null),
  ('CERD015', 'CAJA MONTERREY CERRADA', 'pieza', null),
  ('FER0148', 'CESTAS GIGANTES', 'pieza', 'mantenimiento'),
  ('FER0149', 'DOSIFICADOR', 'pieza', 'mantenimiento'),
  ('FER0150', 'ATOMIZADOR INDUSTRIAL', 'pieza', 'mantenimiento'),
  ('MED00030', 'DRAXXIN', 'pieza', 'medicamento'),
  ('MED00122', 'EXCEDE SWINE 1X100 ML', 'pieza', 'medicamento'),
  ('VAC0019', 'VACUNA CONTRA LA DIARREA EPIDEMICA PORCINA', 'pieza', 'vacuna'),
  ('VAC0028', 'LARYNGO-VAC 10 VL X 1000 DS', 'pieza', 'vacuna'),
  ('VAC0029', 'FARROWSURE GOLD B 1X 100 ML', 'pieza', 'vacuna'),
  ('TALL010', 'SPOILER DE ESTRIBO DELANTERO', 'pieza', 'mantenimiento'),
  ('CERD017', 'CATETER DESECHABLE', 'pieza', null),
  ('CERD019', 'ELECTRO GEL', 'pieza', null),
  ('CERD036', 'COMEDEROS DE PLATO PARA LECHON', 'pieza', null),
  ('MUE004', 'HORNO DE MICRONDAS', 'pieza', null),
  ('AGR0064', 'CAJA PORTABALERO CUADRADA', 'pieza', null),
  ('CERD028', 'BACTERIOLOGICO RESPIRATORIO', 'servicio', null),
  ('CERD029', 'ANTIBIOGRAMA', 'servicio', null),
  ('CERD030', 'PCR AREA CERDOS', 'servicio', null),
  ('CERD031', 'ELISA CIRCOVIRUS PORCINO', 'servicio', 'laboratorio'),
  ('CERD032', 'ELISA INFLUENZA PORCINA', 'servicio', 'laboratorio'),
  ('CERD033', 'ELISA PRRS (IDEXX)', 'servicio', 'laboratorio'),
  ('CERD034', 'BIOMETRIA HEMATICA', 'servicio', null),
  ('VAC0016', 'CIRCOVAC 50ML', 'pieza', 'vacuna'),
  ('AGR0015', 'AGREX F 1LT', 'pieza', null),
  ('AGR0018', 'MIX PROTECTIVE C 1LTS', 'pieza', null),
  ('AGR0019', 'BIOFRUT 660GR', 'pieza', null),
  ('AGR0020', 'MIX PROTECTIVE G 1LT', 'pieza', null),
  ('AGR0021', 'MIX PROTECTIVE CU 1LT', 'pieza', null),
  ('AGR0023', 'CALIBITT KG', 'pieza', null),
  ('AGR0024', 'K-TIONIC GARRAFA 20 LT', 'pieza', null),
  ('AGR0029', 'CARBOXY MICRO SACO DE 20 KG', 'pieza', null),
  ('AGR0030', 'MIX PROTECTIVE M 1LTS', 'pieza', null),
  ('AGR0031', 'BAMYBOOST LT', 'pieza', null),
  ('AGR0033', 'DELFAN PLUS 20 LTS', 'pieza', null),
  ('AGR0034', 'ACAIDAN GARRAFA 10LTS', 'pieza', null),
  ('AGR0035', 'MEGACULIUM 1 LT', 'pieza', null),
  ('AGR0036', 'BENEVIA 1LTS', 'pieza', null),
  ('AGR0038', 'PEROXIDO DE HIDROGENO GARRA 20LTS', 'pieza', null),
  ('AGR0040', 'STIMPLEX GARRAFA 10LTS', 'pieza', null),
  ('AGR0041', 'GREEN MAGNESIO 20LT', 'pieza', null),
  ('AGR0042', 'SELECTO BERRIES 10LTS', 'pieza', null),
  ('AGR0047', 'HARZIBOOST LT', 'pieza', null),
  ('AGR0048', 'VIGOFOL 90 PS PIEZA DE 500 GRAMOS', 'pieza', null),
  ('AGR0049', 'ALLECTUS GRANULADO SACO DE 5 KG', 'pieza', null),
  ('AGR0054', 'CLEAR 20 LTS', 'pieza', null),
  ('AGR0055', 'MALATHION 1000 1LTS', 'pieza', null),
  ('AGR0056', 'CAPTAN 50WP 1KG', 'pieza', null),
  ('AGR0058', 'ROOTING 1LTS', 'pieza', null),
  ('AGR0060', 'BUD FEED 5LT', 'pieza', null),
  ('AGR0061', 'NERTHUS VIGORE 1LT', 'pieza', null),
  ('AGR0067', 'NALED ANAJALSA 1LTS', 'pieza', null),
  ('AGR0068', 'AQUATEY 20LTS', 'pieza', null),
  ('AGR0069', 'MAXTROBYN PRONTO 1LTS', 'pieza', null),
  ('AGR0070', 'BREAK THRU LTS', 'pieza', null),
  ('AGR0071', 'BASSO GARRAFA 20L', 'pieza', null),
  ('AGR0072', 'AZPIBGROEI LT F', 'litro', null),
  ('AGR0073', 'BACIBOOST LT', 'litro', null),
  ('AGR0074', 'PSEUDOMAX LT', 'litro', null),
  ('AGR0075', 'MYCO ROOT 1 KG', 'pieza', null),
  ('AGR0076', 'ZIGNAL LTS', 'pieza', null),
  ('AGR0077', 'QUILT 800 ML', 'pieza', null),
  ('AGR0078', 'STEMICOL KG', 'pieza', null),
  ('AGR0079', 'GALIL LTS', 'pieza', null),
  ('AGR0080', 'MIX PROTECTIVE N 1LTS', 'pieza', null),
  ('AGR0081', 'ACIDO GLUTAMICO 1 KG', 'pieza', null),
  ('BERR0010', 'AC.SULFURICO GARRAFA 20LTS', 'pieza', null),
  ('BERR0011', 'CARBOXY MICRO 5KG', 'pieza', null),
  ('BERR0012', 'ROOTFEED 25KG', 'pieza', null),
  ('BERR0013', 'CALIBITT FOLIAR 1KG', 'pieza', null),
  ('BERR0014', 'ACADIAN GARRAFA 10LTS', 'pieza', null),
  ('BERR0015', 'STIMPLEX 1LTS', 'pieza', null),
  ('BERR0016', 'BOMBARDIER 1LTS', 'pieza', null),
  ('BERR0017', 'HAIFA-PROTEK STANDAR 10KG', 'pieza', null),
  ('BERR0018', 'TURAL 1LT', 'pieza', null),
  ('BERR0019', 'PRO ZINC 25KG', 'pieza', null),
  ('BERR0020', 'DEFLECT PRO LTS', 'pieza', null),
  ('BERR0021', 'CUEVA 1LTS', 'pieza', null),
  ('BERR0035', 'ALGAK 1LT', 'pieza', null),
  ('BERR0036', 'EXALT 1LTS', 'pieza', null),
  ('BERR0037', 'BOMBARDIER 20 LTS', 'pieza', null),
  ('BERR0046', 'HADDAK 1LTS', 'pieza', null),
  ('BERR0047', 'STRETOBOOST LT', 'pieza', null),
  ('FER367', 'CAJA PVC', 'pieza', 'mantenimiento'),
  ('PAPE064', 'RENOVACION CONTPAQ', 'servicio', 'papelería'),
  ('BERR0039', 'SUPER CALCIO', 'kg', null),
  ('BERR0040', 'N32 PLUS 20I', 'pieza', null),
  ('FER406', 'MICRO ALAMBRE', 'pieza', 'mantenimiento'),
  ('PAPE081', 'GISES', 'pieza', 'papelería'),
  ('TALL097', 'LTH', 'pieza', 'mantenimiento'),
  ('MED00043', 'FORMULA "G" MILKLAC', 'pieza', 'medicamento'),
  ('MP0103', 'CARBONATO DE CALCIO', 'kg', 'materia prima'),
  ('BERR0030', 'EQUIPO DE REFUERZO', 'pieza', null),
  ('MED00148', 'COD 32-GS IGENITY BEEF PROFILE', 'pieza', 'medicamento'),
  ('MP0092', 'SELKO ALPHA', 'kg', 'materia prima'),
  ('MP0066', 'MYCO-AD ZT', 'kg', 'materia prima'),
  ('PT034', 'MAYCO 25KG', 'kg', null),
  ('MED00039', 'ENTERISOL', 'pieza', 'medicamento'),
  ('FER0131', 'GRAVILLA TRITURADA', 'kg', 'mantenimiento'),
  ('CERD020', 'CUOTA GENETICA POR USO DE GL', 'pieza', null),
  ('MED00083', 'ERRADIC', 'litro', 'medicamento'),
  ('TALL044', 'CONDENSADOR CHEVROLET SILVERADO', 'pieza', 'mantenimiento'),
  ('TALL045', 'CAMBIAR SILENCIADOR', 'pieza', 'mantenimiento'),
  ('REN0003', 'PERFORACION CANGILON', 'pieza', null),
  ('MP0053', 'SAL MOLIDA', 'kg', 'materia prima'),
  ('TALL022', 'EXTENCION DE COFRE DE INTERNATIONAL', 'pieza', 'mantenimiento'),
  ('CERD007', 'LAMINA ANTIDERRAPANTES', 'pieza', null),
  ('AVES026', 'PAQUETE NIVEL OPTICO GOL 32D', 'pieza', null),
  ('MED00143', 'BIODETT SP DE 25 LTS', 'pieza', 'medicamento'),
  ('MED00146', 'BIOTEX L DE 25 LTS', 'pieza', 'medicamento'),
  ('QUI001', 'DESINCRUSTOL-3 DE 25 LT', 'litro', null),
  ('QUI002', 'ALKALI-FOM DE 25 LT', 'litro', null),
  ('FER360', 'TEJA', 'pieza', 'mantenimiento'),
  ('FER361', 'CUBRERA', 'pieza', 'mantenimiento'),
  ('TALL0101', 'CHICOTE PARA FRENO', 'pieza', 'mantenimiento'),
  ('FER434', 'BANCAS A CARROCERIA', 'pieza', 'mantenimiento'),
  ('FAR0004', 'VENDA ELASTICA 7CM', 'pieza', 'medicamento'),
  ('FAR0005', 'AGUA OXIGENADA FRASCO 112 ML', 'pieza', 'medicamento'),
  ('FAR0006', 'BANDITAS ADHESIVAS REGULARES', 'pieza', 'medicamento'),
  ('FAR0007', 'LARITOL 10 MG TAB C/10 LARATADINA', 'pieza', 'medicamento'),
  ('MED0196', 'BACTROPIN TAB 80/400 C720', 'pieza', 'medicamento'),
  ('MED0197', 'ALCOHOL DESNATURALIZADO 250 ML', 'pieza', 'medicamento'),
  ('MED0198', 'BIOMESINA COMP 10MG/250MG', 'pieza', 'medicamento'),
  ('MED0199', 'DOLPROFEN GRAGEAS 600 MG C/10', 'pieza', 'medicamento'),
  ('MED0231', 'PARACETAMOL', 'pieza', 'medicamento'),
  ('MED0232', 'IBUPROFENO', 'pieza', 'medicamento'),
  ('MED0233', 'ROLLOS DE COLOR', 'pieza', 'medicamento'),
  ('MED0234', 'DERMOCLEEN DESINFECTANTE', 'pieza', 'detergentes y desinfectantes'),
  ('MED0244', 'KETOROLACO', 'pieza', 'medicamento'),
  ('MP0100', 'FREVEZOL 80', 'kg', 'materia prima'),
  ('FER424', 'CUBETA 19 LTS MATERIAL RECICLADO COLOR BEIGE', 'pieza', 'mantenimiento'),
  ('MP0026', 'LIPOFEED', 'kg', 'materia prima'),
  ('MED00134', 'TOXAD PLUS 25KG', 'pieza', 'medicamento'),
  ('TALL013', 'CRUCETA 32X80', 'pieza', 'mantenimiento'),
  ('TALL100', 'CORONA', 'pieza', 'mantenimiento'),
  ('TALL102', 'PIÑON Z14', 'pieza', 'mantenimiento'),
  ('VAC0012', 'GRIPORK', 'pieza', 'vacuna'),
  ('AVES018', 'METROS CUADRADOS', 'servicio', null),
  ('REN0001', 'RENTA DE MAQUINARIA', 'servicio', null),
  ('BERR0038', 'AWA 5 LITROS', 'pieza', null),
  ('REF0136', 'BARRA LED', 'pieza', 'mantenimiento'),
  ('MED00009', 'BIRTH RIGHT', 'pieza', 'medicamento'),
  ('BERR0008', 'ACRILICO 2MM DE ESPESOR MEDIDA 50X30CM', null, null),
  ('BERR0009', 'CHAROLA DE TROVICEL 6MM EN NEGRO', 'pieza', null),
  ('MED00137', 'ICEN-SL (CUBETA 5ITS)', 'pieza', 'medicamento'),
  ('SOLAR001', 'GENERADOR SOLAR', 'pieza', null),
  ('PAPE002', 'ENTREPAÑO 60CM', 'pieza', 'papelería'),
  ('PAPE004', 'SILLA ECO VISITA', 'pieza', 'papelería'),
  ('PAPE005', 'ORGANIZADOR 5NIV', 'pieza', 'papelería'),
  ('PAPE006', 'BOTIQUIN MED', 'pieza', 'papelería'),
  ('PAPE007', 'LOCKER DEPORTIVO', 'pieza', 'papelería'),
  ('PAPE008', 'RACK NEGRO METAL', 'pieza', 'papelería'),
  ('PAPE009', 'RACK POSTE', 'pieza', 'papelería'),
  ('PAPE010', 'RACK ENTREPAÑO', null, 'papelería'),
  ('PAPE011', 'CONTENEDOR EN VENTA', 'pieza', 'papelería'),
  ('BERR0028', 'SISTEMA DE RIEGO AGRICOLA', 'pieza', null),
  ('BERR0031', 'MANÓMETRO DE GLICERINA', 'pieza', null),
  ('BERR0041', 'SOLENOIDE G75 1/8 NPT', 'pieza', null),
  ('FER0260', 'VALVULA MARIPOSA', 'pieza', 'mantenimiento'),
  ('FER417', 'PRIMER P-68 WELD-ON TRANSP 236 ML', 'pieza', 'mantenimiento'),
  ('FER418', 'B. AQUAPARK P/ACHIQUE SIGMA 350A', 'pieza', 'mantenimiento'),
  ('ABA001', 'PAPEL HIGENICO', 'pieza', null),
  ('ABA004', 'JABONES DE PARED', 'pieza', 'detergentes y desinfectantes'),
  ('ABA005', 'ENVASE PET 500ML', 'pieza', null),
  ('ABA006', 'DETERGENTE NATURAL', 'pieza', null),
  ('PAPE017', 'IMPRESORA TERMICA RIBETEC', 'pieza', 'papelería'),
  ('ABA0012', 'JABON TRASTES', 'pieza', 'detergentes y desinfectantes'),
  ('ABA0017', 'BOLSA DE JALALPEÑOS', 'pieza', null),
  ('ABA0018', 'ACEITE COMESTIBLE', 'pieza', null),
  ('ABA010', 'CAFE', 'pieza', null),
  ('ABA011', 'MAYONESA', 'pieza', null),
  ('ABA012', 'PINOL', 'pieza', null),
  ('ABA013', 'REFRESCADOR DE AIRE', 'pieza', null),
  ('ABA016', 'PAÑOS LIMPIADORES', 'pieza', null),
  ('ABA017', 'POLIETILENO', 'pieza', null),
  ('FER0180', 'MESA', 'pieza', 'mantenimiento'),
  ('FER0183', 'SILLAS PLEGABLES', 'pieza', 'mantenimiento'),
  ('TALL0100', 'PORALIZADO', 'servicio', 'mantenimiento'),
  ('TALL018', 'TINAS PARA CAJON PICK UP S-10', 'pieza', 'mantenimiento'),
  ('TALL099', 'TINTA PARA CAJON', 'pieza', 'mantenimiento'),
  ('AVES028', 'CARTERILLA PARA ABONO', 'pieza', null),
  ('FER0200', 'BOCINA', 'pieza', 'mantenimiento'),
  ('FER0202', 'ESTEREO JVC', 'pieza', 'mantenimiento'),
  ('REF0134', 'PANTALLA STEELPRO', 'pieza', 'mantenimiento'),
  ('REF0135', 'MEDIO KRACK KTM-804', 'pieza', 'mantenimiento'),
  ('PAPE020', 'CALENDARIOS', 'pieza', 'papelería'),
  ('PAPE023', 'HOJAS MEMBRETADAS', 'pieza', 'papelería'),
  ('PAPE024', 'NOTAS DE ENTRADA', 'pieza', 'papelería'),
  ('PAPE039', 'NOTA DE VENTA', 'pieza', 'papelería'),
  ('TALL143', 'ALTERNADOR', 'pieza', 'mantenimiento'),
  ('BERR0029', 'PROYNMA', 'pieza', null),
  ('MP0029', 'L-TREONINA 98%', 'kg', 'materia prima'),
  ('MP0063', 'DL METIONINA 99%', 'kg', 'materia prima'),
  ('AVES019', 'MIAPHOS 5LT', 'pieza', null),
  ('TALL063', 'LIMPIADORES CÁUSTICOS', 'pieza', 'mantenimiento'),
  ('AVES021', 'COORDINACION LOGISTUCA DE CONTENEDORES', 'pieza', null),
  ('MUE001', 'COLCHON MATRIMONIAL', 'pieza', null),
  ('MUE002', 'PROTECTOR PARA COLCHO', 'pieza', null),
  ('MP0086', 'L-VALINA 98% C', 'kg', 'materia prima'),
  ('MP0104', 'L-TRIPTOFANO 98%', 'kg', 'materia prima'),
  ('BERR0043', 'CAM LOCK E ALUMINO', 'pieza', null),
  ('MED00168', 'MAXIFLOW 3000 4 L', 'pieza', 'medicamento'),
  ('REN0002', 'GRUA', 'servicio', null),
  ('FER436', 'SCANNER', 'pieza', 'mantenimiento'),
  ('BERR0033', 'BANDA TRANSPORTADORA', 'pieza', null),
  ('MP0096', 'ELAN C-12', 'kg', 'materia prima'),
  ('MP0049', 'RASTROJO', 'kg', 'materia prima'),
  ('TALL088', 'CRISTAL MEDALLON', 'pieza', 'mantenimiento'),
  ('GANAD0012', 'PAJA DE MAIZ', 'kg', null),
  ('MED00184', 'TM G3 1000ML', 'pieza', 'medicamento'),
  ('AVES025', 'ANILLADORA MEITE', 'pieza', null),
  ('VIAJ001', 'VIAJE DE MATERIAL TEZONTLE', 'servicio', null),
  ('ABA0010', 'GLADE', 'pieza', null),
  ('ABA0011', 'SALSA COSTABRAVA', 'pieza', null),
  ('ABA0013', 'STEVIA', 'pieza', null),
  ('ABA0014', 'TÉS', 'pieza', null),
  ('ABA0019', 'LICUADORA', 'pieza', null),
  ('ABA0020', 'PAQUETE D/BOTELLAS DE AGUA 450ML', 'pieza', null),
  ('ABA0021', 'JABON BOLT', 'pieza', 'detergentes y desinfectantes'),
  ('ABA0022', 'CURITAS P/PIES', 'pieza', null),
  ('ABA007', 'SERVILLETAS', 'pieza', null),
  ('ABA008', 'VASOS 16 OZ', 'pieza', null),
  ('OFICINA004', 'LAPTOP', 'pieza', 'papelería'),
  ('MED0201', 'HERBANOPLEX CP SACO 20 KG', 'pieza', 'medicamento'),
  ('TALL122', 'CUBRE VOLANTE PIEL', 'pieza', 'mantenimiento'),
  ('TALL123', 'RESPALDO BOLITAS', 'pieza', 'mantenimiento'),
  ('TALL132', 'FUNDAS', 'pieza', 'mantenimiento'),
  ('AGR0062', 'PASTO RYEGRASS 22.7K', 'pieza', null),
  ('AGR0063', 'SEMILLA AVENA', 'pieza', null),
  ('FER392', 'ESTACA', 'pieza', 'mantenimiento'),
  ('FER395', 'CANAL', null, 'mantenimiento'),
  ('MP0109', 'CLORURO DE AMONIO', 'kg', 'materia prima'),
  ('BERR0048', 'NOVATEC SOLUB 45 25KG', 'pieza', null),
  ('BERR0049', 'BLAUKORN 25KG', 'pieza', null),
  ('INT001', 'MENSUALIDAD DE FASTNET', 'servicio', null),
  ('INT002', 'MENSUALIDAD BASICO', 'servicio', null),
  ('INT003', 'RENTA DE ONU', 'pieza', null),
  ('ALIM001', 'ALIMENTO', 'pieza', null),
  ('BERR0050', 'ARANDANOS SEKOYA POP', 'pieza', null),
  ('GANADO0010', 'EMBRIONES ANGUS NEGRO', 'pieza', 'animales'),
  ('MED0247', 'VS-ES3 "C" DE 10 KG', 'pieza', 'medicamento'),
  ('ELEC12', 'KIT DE INTERNET', 'pieza', 'mantenimiento'),
  ('AVES037', 'FOLECHON 20KG', 'pieza', null),
  ('CERD021', 'SINDROME PRRS X3', 'servicio', null),
  ('CERD022', 'SEROLOGIA PCV2', 'servicio', null),
  ('CERD023', 'PCR PRRS TIEMPO REAL (T)', 'servicio', null),
  ('CERD024', 'PCR PCV2', 'servicio', null),
  ('CERD039', 'APLICACION DE POLIURETANO', 'servicio', null),
  ('CERD040', 'LOGISTICA', 'servicio', null),
  ('FER435', 'ESPREAS', 'pieza', 'mantenimiento'),
  ('MP0028', 'L-LISINA HCL 98%', 'kg', 'materia prima'),
  ('MP0093', 'L-ISOLECINA', 'kg', 'materia prima'),
  ('MP114', 'L-VALINA 98% FG', 'kg', 'materia prima'),
  ('AGR0053', 'SUBSUELO CRUZADO', 'servicio', null),
  ('MP0108', 'JEFO L-ISOLEUCINE', 'kg', 'materia prima'),
  ('GANADO0009', 'MICRO CONCENTRATE BEEF 400GRS', 'pieza', 'animales'),
  ('GANADO0014', '''10-G MICRO CONCENTRATE BEEF', 'pieza', 'animales'),
  ('VEI001', 'MOTO', 'pieza', null),
  ('CERD037', 'CAMPANA CALEFACCION', 'pieza', null),
  ('BERR0051', 'SUSTRATO', 'litro', null),
  ('BERR0052', 'PHEROCON BAW / MOSCA DEL VINAGRE DE LAS ALAS', 'pieza', null),
  ('AVES033', 'NOVAMUNE 2000D STD ENG', 'pieza', null),
  ('AVES034', 'VECTORMUNE H7 4000D MX', 'pieza', null),
  ('AVES035', 'STERILE SOLVENT 800ML', 'pieza', null),
  ('AVES036', 'STERILE BLUE DYE (20ML)', 'pieza', null),
  ('FER462', 'VAPORIZADOR 80', 'pieza', 'mantenimiento'),
  ('FER458', 'PLASTICO DE GEOMEMBRANA NEGRO', 'pieza', 'mantenimiento'),
  ('FER497', 'VALVULA DE RETENCION', 'pieza', 'mantenimiento'),
  ('TALL137', 'ROSCA', 'pieza', 'mantenimiento'),
  ('MED0242', 'AMOXI 30 PLUS 10 KG', 'pieza', 'medicamento'),
  ('MED0246', 'VEO LIQUIDO VX101L1 5 LITROS', 'pieza', 'medicamento'),
  ('BERR0053', 'EXPLORER 1KG (10X1)', 'pieza', null),
  ('TALL145', 'COFRE TIPO 4900 AIR INTAKE', 'pieza', 'mantenimiento'),
  ('DED001', 'DEDUSIBLE', 'servicio', null),
  ('AGR0066', 'GRAMOXONE 20% SL', 'litro', null),
  ('VET002', 'LARVODAN', 'pieza', null),
  ('GANADO0004', 'EMBRION CONGELADO DE CARNE', 'pieza', 'animales'),
  ('BERR0057', 'BIONITRO RIEGO BIO-FERTILIZANTE 1LT', 'pieza', null),
  ('BERR0058', 'SHOGUN 50% WS FUNGICIDA 12X1', 'litro', null),
  ('MP115', 'AM80 25KG', 'kg', 'materia prima'),
  ('FER519', 'TEZONTLE BASE', 'servicio', 'mantenimiento')
)
insert into productos_compra (codigo, nombre, unidad, rubro)
select d.codigo, d.nombre, d.unidad, d.rubro from datos d
where not exists (select 1 from productos_compra p where (d.codigo is not null and p.codigo = d.codigo)
                  or nombre_normalizado(p.nombre) = nombre_normalizado(d.nombre));

-- >>>>>>>>>> migrations/0043_proveedores_duplicados.sql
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

-- >>>>>>>>>> datos/0011_proveedores.sql
-- Generado por scripts/generar_precios_almacen.py desde docs/compras/Reporte_de_Compras_2026.xlsx. Repetible.
-- Proveedores del reporte de compras de CONTPAQi: uno por clave_proveedor() (sin SA DE CV, acentos ni signos).
-- Va después de la migración 0043. Al final junta los repetidos que ya hubiera.
with datos (nombre, giro) as (values
  ('ACEROS Y PERFILES DE OCCIDENTE', 'taller y refacciones'),
  ('ACUMULADORES DE LOS ALTOS SA DE CV', 'servicios'),
  ('ADOLFO RAMIREZ MERCADO', 'taller y refacciones'),
  ('ADRIAN GUTIERREZ ALONSO', 'agrícola'),
  ('ADRIAN MOISES HERNANDEZ RUBIO', 'materia prima'),
  ('ADRIANA YECCERY ROJAS BENAVENTE', 'cerdos'),
  ('AGRICOLA Y SISTEMAS INTEGRALES', 'ferretería'),
  ('AGROHEROES', 'agrícola'),
  ('AGROINDUSTRIAS AVICOLAS SA DE CV', 'empaque'),
  ('AGRONATURA SUPPLY', 'agrícola'),
  ('AGRONOMIA ORGANICA MEXICANA', 'agrícola'),
  ('AGROPECUARIA GIRO SA DE CV', 'materia prima'),
  ('AGROPECUARIA MARROQUIN', 'medicamento'),
  ('AGROSETAS MEXICANAS', 'empaque'),
  ('AGROSOLUCIONES DE LOS ALTOS', 'agrícola'),
  ('AGROVET', 'medicamento'),
  ('ALDO AGUSTIN DE LA MORA LOPEZ', 'materia prima'),
  ('ALEJANDRA DEL CARMEN RUBIO CASILLAS', 'combustible y fletes'),
  ('ALEJANDRA MIRANDA GOMEZ', 'taller y refacciones'),
  ('ALEJANDRA NOEMI MARTINEZ CARRANZA', 'papelería'),
  ('ALEJANDRO CORTES REYNOSO', 'empaque'),
  ('ALFONSO NAVARRO MUÑOZ', 'servicios'),
  ('ALFREDO GONZALEZ PERALTA', 'agrícola'),
  ('ALFREDO GUTIERREZ RIOS', 'materia prima'),
  ('ALICIA BERENICE CAMARENAS ALDRETE', 'taller y refacciones'),
  ('ALICIA MARTIN PLASCENCIA', 'empaque'),
  ('ALMACEN DE DROGAS LA PAZ SA DE CV', 'otro'),
  ('ALTA TECNOLOGIA INDUSTRIAL PARA LA SALUD ANIMAL ATISA', 'medicamento'),
  ('ALTAGRACIA HERNANDEZ FRANCO', 'otro'),
  ('ALTOSDRIP', 'agrícola'),
  ('ALVARO BARBA MARTINEZ', 'empaque'),
  ('ALVARO NOEL ALCANTAR NAVARRO', 'ferretería'),
  ('AMEALCO FORESTA', 'empaque'),
  ('AMERO DESIGN', 'empaque'),
  ('ANA COMPAÑIA DE SEGUROS', 'empaque'),
  ('ANA LAURA PILIDO LOZANO', 'taller y refacciones'),
  ('ANA ROSA GONZALEZ CASTELLANOS', 'otro'),
  ('ANTONIO CORTES LOZA', 'combustible y fletes'),
  ('ANTONIO MIGUEL HERNANDEZ GONZALEZ', 'combustible y fletes'),
  ('ARACELI FRANCO PRECIADO', 'abarrotes y limpieza'),
  ('ARACELI LIMON LOZANO', 'taller y refacciones'),
  ('ARCELIA JIMENEZ CORONADO', 'servicios'),
  ('ARIANA DE LOA GONZALEZ', 'combustible y fletes'),
  ('ARKEL SERVIS IN', 'servicios'),
  ('ASOCIACION DE AVICULTORES DE TEPATITLAN', 'empaque'),
  ('ASOCIACION GANADERA LOCAL DE TEPATITLAN DE MORELOS JALISCO', 'medicamento'),
  ('ASOCIACION LOCAL DE PORCICULTORES DE SAN JULIAN JALISCO', 'otro'),
  ('ASOCIACION LOCAL DE PORCICULTORES DE TEPATITLAN DE MORELOS J', 'otro'),
  ('ASOCIACION MEXICANA DE CRIADORES DE GANADO BRANGUS', 'servicios'),
  ('ATB CONTRATISTA DE INFRAESTRUCTURA', 'ferretería'),
  ('AUTOZONE DE MEXICO', 'ferretería'),
  ('AXEL RIOS BARAJAS', 'combustible y fletes'),
  ('BANCO BASE', 'empaque'),
  ('BASCULA Y REFACCIONES', 'ferretería'),
  ('BENJAMIN LOPEZ NAVARRO', 'taller y refacciones'),
  ('CALIDAD AGROALIMENTARIA', 'empaque'),
  ('CAMARENA AUTOMOTRIZ DE OCCIDENTE SA DE CV', 'servicios'),
  ('CARLOS FELIPE MARTINEZ CARRANZA', 'papelería'),
  ('CARLOS OCTAVIO GONZALEZ ANAYA "MG"', 'servicios'),
  ('CARLOS SUAREZ ARCEO', 'ferretería'),
  ('CARMEN GABRIELA HERNANDEZ PEREZ', 'otro'),
  ('CASILLAS Y CASILLAS NOTARIOS', 'empaque'),
  ('CENTRAL DE PISOS TEPA SA DE CV', 'ferretería'),
  ('CESAR HERNANDEZ ACEVES', 'ferretería'),
  ('CESAR HERRERA JIMENES "HE LECHE"', 'medicamento'),
  ('CESAR VAZQUEZ MARTIN', 'papelería'),
  ('CEVA SALUD ANIMAL S.A. DE C.V.', 'equipo de aves'),
  ('CFE', 'empaque'),
  ('CHRISTIAN PEREZ HERNANDEZ', 'servicios'),
  ('CHUBB SEGUROS MEXICO SA', 'empaque'),
  ('CLAUDIA IÑIGUEZ CASTELLANOS', 'combustible y fletes'),
  ('COFCO', 'materia prima'),
  ('COMBUSTIBLES Y ADICTIVOS TEP SA DE CV', 'combustible y fletes'),
  ('COMERCIAL AUTOMOTRIZ DE LOS ALTOS', 'taller y refacciones'),
  ('COMERCIALIZADORA DE LOS ALTOS GDS', 'medicamento'),
  ('COMERCIALIZADORA DE MOTOCICLETAS DE CALIDAD', 'otro'),
  ('COMERCIALIZADORA ECOZOO SA DE CV', 'ferretería'),
  ('COMERCIALIZADORA EL CARRIL', 'servicios'),
  ('COMERCIALIZADORA JUPAKA', 'otro'),
  ('COMERCIALIZADORA MIRAGRO SA DE CV', 'agrícola'),
  ('COMERCIALIZADORA PEGUEROS', 'empaque'),
  ('COMERCIO INTEGRADO DE MEXICO SA DE CV', 'ferretería'),
  ('CONCRETOS SAN JULIO ALVAREZ', 'ferretería'),
  ('CONSTRUCTORA ELECTRICA MEZCALA SA DE CV', 'servicios'),
  ('CONSULTORES EMPRESARIALES IVMEKA', 'papelería'),
  ('COPPEL', 'papelería'),
  ('COSTCO', 'ferretería'),
  ('CRISTIAN GONZALEZ GUZMAN', 'papelería'),
  ('CRISTIAN RODOLFO GONZALEZ RAMIREZ', 'materia prima'),
  ('DAISY YOLANDA ACEVES GUTIERREZ', 'combustible y fletes'),
  ('DALTON AUTOMOTRIZ S DE RL DE C', 'otro'),
  ('DANIEL EDUARDO LEYVA IDIARTE', 'combustible y fletes'),
  ('DANIEL SANTOS LOZANO VILLASEÑOR', 'ferretería'),
  ('DANIELA SOLEDAD RAMIREZ DURAN', 'servicios'),
  ('DANTE OMAR LOCENA RESENDIZ', 'empaque'),
  ('DE ANDA GRUPO INDUSTRIAL SA DE CV', 'ferretería'),
  ('DEGRANJA ALIMENTOS', 'ganado'),
  ('DIAGNOSTICOS INTEGRALES EN PATOLOGIA ANIMAL', 'cerdos'),
  ('DIMOBILI', 'otro'),
  ('DIPSA PHARMA', 'materia prima'),
  ('DISTRIBUCIONES DARKIM', 'empaque'),
  ('DISTRIBUIDORA AVILAB', 'medicamento'),
  ('DISTRIBUIDORA DE ACEROS GONZALEZ GALLO SA DE CV', 'ferretería'),
  ('DISTRIBUIDORA PAVET SA DE CV', 'medicamento'),
  ('DISTRIBUIDORA VETERINARIA DE LOS ALTOS', 'materia prima'),
  ('DULCERIA DE LOS ALTOS', 'empaque'),
  ('EDGAR RIGOBERTO GOMEZ RAYAS', 'equipo de aves'),
  ('EDITH MIRELLA RAMIREZ MORA', 'materia prima'),
  ('EDUARDO CASILLAS FRANCO', 'materia prima'),
  ('EDUARDO LOZANO VILLASEÑOR', 'ferretería'),
  ('EDUARDO NAZARIO PLASCENCIA FERNANDEZ', 'empaque'),
  ('EDUARDO VALLE ARELLANO', 'taller y refacciones'),
  ('EFRAIN JIMENEZ ORTIZ', 'materia prima'),
  ('EFREN MACIAS MARQUEZ', 'taller y refacciones'),
  ('ELPIDIO GONZALEZ GONZALEZ', 'taller y refacciones'),
  ('EMANUEL ACEVES MARTIN DEL CAMPO', 'materia prima'),
  ('EMERITA HERNANDEZ HERNANDEZ', 'combustible y fletes'),
  ('EMERSON GUALBERTO SANCHEZ SALAZAR', 'ferretería'),
  ('EMMANUEL OLIVA ROJAS', 'servicios'),
  ('ENERGYMET TRASFORMACION DE ENERGIA RENOVABLES SA DE CV', 'servicios'),
  ('ERIKA CORONADO GONZALEZ', 'combustible y fletes'),
  ('ESMERALDA GONZALEZ RAMIREZ', 'combustible y fletes'),
  ('FARMACIA TEPA', 'medicamento'),
  ('FELIPE ANGEL VARGAS HERNANDEZ', 'combustible y fletes'),
  ('FERREMATERIALES EL GALLO SA DE CV', 'ferretería'),
  ('FERTILIZANTES BIOTERRA', 'empaque'),
  ('FIAGRO INDUSTRIAL', 'servicios'),
  ('FLAVIO BUSTOS DE LA MORA', 'combustible y fletes'),
  ('FLOCAR AUTOMOTRIZ DE LOS ALTOS SUC TEPA', 'otro'),
  ('FORRAJES Y MATERIAS PRIMAS JJ DE LOS ALTOS', 'materia prima'),
  ('FRANCISCO JAVIER TAPIA MARTINEZ', 'combustible y fletes'),
  ('FRANCISCO JAVIER VELAZQUEZ JAUREGUI', 'otro'),
  ('GABRIEL HERNANDEZ LOZANO', 'materia prima'),
  ('GABRIEL ROMERO OCHOA I.G.R.O.', 'equipo de aves'),
  ('GABRIELA ISAAC GONZALEZ', 'materia prima'),
  ('GAS BUTEP SA', 'combustible y fletes'),
  ('GAS TULE', 'combustible y fletes'),
  ('GASTOS VARIOS', 'empaque'),
  ('GERARDO FRANCO SANCHEZ', 'papelería'),
  ('GERARDO GONZALEZ LEON', 'servicios'),
  ('GILDARDO GUTIERREZ GOMEZ', 'servicios'),
  ('GLORIA FRANCO GONZALEZ', 'ferretería'),
  ('GRANOS ALED', 'materia prima'),
  ('GRANOS FORJAL', 'materia prima'),
  ('GRUAS Y TRANSPORTES GOMEZ', 'empaque'),
  ('GRUPO CONSULTOR IJ', 'equipo de aves'),
  ('GRUPO GAMTHOR', 'equipo de aves'),
  ('GRUPO GASOLINERO EL CAPULIN SA DE CV', 'combustible y fletes'),
  ('GRUPO GONZALEZ LOZANO SA DE CV', 'empaque'),
  ('GRUPO LOGISTICO GEFRASA', 'papelería'),
  ('GRUPO RESTAURANTERO OCHO AGAVES', 'otro'),
  ('GRUPO UNIVETZOO', 'empaque'),
  ('GUADALUPE GOMEZ VILLALOBOS', 'empaque'),
  ('GUELA GUTIERREZ RAMIREZ', 'ferretería'),
  ('GUILLERMO MUÑOZ JAUREGUI', 'taller y refacciones'),
  ('GUILLERMO PADILLA PADILLA', 'materia prima'),
  ('GUIZA DISTRIBUIDORA', 'ganado'),
  ('GUSTAVO DAVID GALLARDO BASTIDAS', 'ganado'),
  ('GUSTAVO JIMENEZ ESQUIVIASZ', 'otro'),
  ('HDI SEGUROS SA DE CV', 'empaque'),
  ('HECTOR EDUARDO CAMPO CAMPOS', 'combustible y fletes'),
  ('HECTOR EMANUEL MARTIN ALCALA', 'empaque'),
  ('HIPRA MEXICO LABORATORIO VETERINARIO', 'medicamento'),
  ('HORACIO VARGAS CASTELLANOA', 'combustible y fletes'),
  ('HUGO MANUEL PADILLA VARGAS', 'taller y refacciones'),
  ('HUMBERTO VAZQUEZ VEGA', 'taller y refacciones'),
  ('IG TYRES DE MEXICO', 'taller y refacciones'),
  ('IGNACIO RODRIGUEZ VAZQUEZ', 'servicios'),
  ('IMPLEMENTOS AGROPECUARIOS DE OCCIDENTE SA DE CV', 'medicamento'),
  ('IMPLEMENTOS QUIMICOS PARA MANTENIMIENTO Y LIMPIEZA', 'medicamento'),
  ('IMPORTADORA DE GRANOS TEPA SA DE CV', 'materia prima'),
  ('IMPROVA', 'materia prima'),
  ('INAMOSA', 'materia prima'),
  ('INDUSTRIAS AGRICOLAS UNIDAS SA DE CV', 'agrícola'),
  ('INMOBILIARIA SAMICH', 'combustible y fletes'),
  ('INOMOSA', 'materia prima'),
  ('INSUMOS Y SOLUCIONES INDUSTRIALES', 'materia prima'),
  ('INTERNACIONAL QUIMICA CARTE', 'materia prima'),
  ('INVERNADEROS ESPEACIALIZADOS', 'agrícola'),
  ('INYECCION PLASTICA DE LOS ALTOS "ECOPLASTIC DE LOS ALTOS "', 'agrícola'),
  ('IRENE ALCANTAR NAVARRO', 'medicamento'),
  ('ISAIAS AVILA LUGO', 'empaque'),
  ('JAIME BARBOZA NAVARRO', 'papelería'),
  ('JAIME IÑIGUEZ ALVAREZ', 'taller y refacciones'),
  ('JALISCO MOTORS', 'servicios'),
  ('JAZMIN GUADALUPE HERNANDEZ', 'materia prima'),
  ('JORGE ESCOBEDO ESCOTO', 'ferretería'),
  ('JORGE FRANCISCO GARCIA MADRAZO', 'ferretería'),
  ('JORGE MARTINEZ GONZALEZ', 'otro'),
  ('JOSE ALBERTO BECERRA VELAZQUEZ', 'servicios'),
  ('JOSE ALBERTO LOPEZ PEREZ', 'ferretería'),
  ('JOSE ALEJANDRO LOPEZ MAGAÑAN', 'materia prima'),
  ('JOSE ANTONIO HERNANDEZ ANGEL', 'ferretería'),
  ('JOSE DE JESUS MARTINEZ SANCHEZ', 'empaque'),
  ('JOSE DE JESUS RUVALCABA GUTIERREZ', 'combustible y fletes'),
  ('JOSE GUADALUPE GOMEZ VILLALOBOS', 'servicios'),
  ('JOSE GUADALUPE RAMIREZ SERRANO', 'servicios'),
  ('JOSE LUIS GOMEZ ARIAS', 'papelería'),
  ('JOSE LUIZ IPUCHIMA CABRAL', 'ganado'),
  ('JOSE MANUEL CASILLAS FRANCO', 'papelería'),
  ('JOSE TRINIDAD CORDOVA GUTIERREZ', 'empaque'),
  ('JUAN CARLOS BARBA PEREZ', 'abarrotes y limpieza'),
  ('JUAN CARLOS CABRERA ESPARZA', 'empaque'),
  ('JUAN CARLOS PLASCENCIA DIAZ', 'servicios'),
  ('JUAN CARLOS RODRIGUEZ RAMIREZ', 'materia prima'),
  ('JUAN CARLOS TORRES RAMIREZ', 'empaque'),
  ('JUAN CARLOS VILLASEÑOR GUTIERREZ', 'combustible y fletes'),
  ('JUAN FELIPE ANGELES VARGAS ROMAN', 'combustible y fletes'),
  ('JUAN HERNANDEZ ATILANO', 'taller y refacciones'),
  ('JUAN MANUEL DE LA TORRE AGUIRRE', 'taller y refacciones'),
  ('JUAN MANUEL DE LA TORRE MEDINA', 'ferretería'),
  ('JUAN MANUEL ESTRADA FRANCO', 'taller y refacciones'),
  ('JUAN MANUEL GOMEZ NAVARRO', 'combustible y fletes'),
  ('JUAN MARTIN GALLO GUTIERREZ', 'combustible y fletes'),
  ('JUAN PABLO CONTRERAS HERNADEZ', 'combustible y fletes'),
  ('JULIO CESAR GUZMAN SANCHEZ', 'ferretería'),
  ('KARINA GOMEZ DE LA MORA', 'taller y refacciones'),
  ('KATIA GUSDALUPE GOMEZ MARTIN', 'combustible y fletes'),
  ('LA BONANZA DE LOS ALTOS SA DE CV', 'ganado'),
  ('LA UNION TEPATITLAN SA DE CV', 'otro'),
  ('LABORATORIO AVIMEX SA DE CV', 'medicamento'),
  ('LABORATORIO DE ANALISIS CLINIOS SAN FRANCISCO DE ASIS', 'equipo de aves'),
  ('LABORATORIO DE INMUNOLOGIA VETERINARIA', 'cerdos'),
  ('LABORATORIO DE INVESTIGACION PECUARIA Y PATOLOGICA SA DE CV', 'equipo de aves'),
  ('LABORATORIOS AVILAB SA DE CV', 'medicamento'),
  ('LABORATORIOS ECOZOO SA DE CV', 'medicamento'),
  ('LABORATORIOS KALAN', 'agrícola'),
  ('LANDUS AGRICOLA', 'materia prima'),
  ('LENIN SANCHEZ HERNANDEZ', 'ferretería'),
  ('LEONARDO CHAVEZ VARGAS', 'taller y refacciones'),
  ('LOGISTICA Y SERVICIOS AVICOLAS', 'servicios'),
  ('LOGISTICA Y SERVICIOS HERMANOS VARGAS', 'combustible y fletes'),
  ('LUBRICANTES DE LOS ALTOS SA DE CV', 'taller y refacciones'),
  ('LUIS ALBERTO CASILLAS MOJICA', 'otro'),
  ('LUIS ALFONSO NAVARRO DE LOZA', 'ferretería'),
  ('LUIS ANTONIO PONCE CORDOBA', 'papelería'),
  ('LUIS ARMANDO GUEVARA VIURQUEZ', 'taller y refacciones'),
  ('LUIS ARTURO HUERTA RODRIGUEZ', 'servicios'),
  ('LUIS DAVID ENRIQUEZ PADILLA', 'empaque'),
  ('LUIS EDUARDO VARGAS DE LA TORRE', 'combustible y fletes'),
  ('LUIS MARIO PEREZ LEON', 'taller y refacciones'),
  ('MA. MARIBEL LOPEZ GOMEZ', 'empaque'),
  ('MACROTUNELES DE OCCIDENTE', 'ferretería'),
  ('MALTA TEXO DE MEXICO ADM', 'medicamento'),
  ('MANUEL DAVILA RIZO', 'empaque'),
  ('MAPFRE TEPEYAC SA', 'empaque'),
  ('MAQUINA Y EQUIPO DE TEPATITLAN "MASSEY FERGUSON', 'servicios'),
  ('MARCO DIONISIO BARBA GONZALEZ', 'ferretería'),
  ('MARIA DEL REFUGIO HUERTA GONZALEZ', 'combustible y fletes'),
  ('MARIA DEL SOCORRO GONZALEZ DELGADO', 'combustible y fletes'),
  ('MARIA EMILIA GARCIA IBARRA', 'ferretería'),
  ('MARIA EUGENIA MOJICA LOPEZ', 'materia prima'),
  ('MARIA FERNANDA HERNANDEZ DE ANDA', 'taller y refacciones'),
  ('MARIA GLORIA GUTIERREZ SANDOVAL', 'agrícola'),
  ('MARIA ISABEL SANTANA RIVERA', 'servicios'),
  ('MARIBEL NAVARRO CASTELLANOS', 'empaque'),
  ('MARICELA PEREZ TAPIA', 'equipo de aves'),
  ('MARIEL COMERCIALIZADORA VETERINARIA', 'medicamento'),
  ('MARISOL RAMIREZ GONZALEZ', 'combustible y fletes'),
  ('MARTINA MARGARITA TORRES CERVANTES', 'ferretería'),
  ('MASARI CASA DE BOLSA SA DE CV', 'empaque'),
  ('MAXIMO TRUJILLO', 'ferretería'),
  ('MAYRA SUGEY RODRIGUEZ NAVARRO', 'servicios'),
  ('MB PLASTICS', 'ferretería'),
  ('ME DE LOS ALTOS', 'otro'),
  ('MERCADO LIBRE', 'eléctrico'),
  ('METLIFE MEXICO', 'empaque'),
  ('MIGUEL ARTURO ACOSTA RODRIGUEZ', 'servicios'),
  ('MIGUEL GALLO GUTIERREZ', 'combustible y fletes'),
  ('MIGUEL MOJICA LOPEZ', 'ferretería'),
  ('MIGUEL TAPIA NARVAEZ', 'combustible y fletes'),
  ('MONICA ESMERALDA MUÑOZ VILLA', 'combustible y fletes'),
  ('MOTORES, CONTROLES Y MATERIAL ELECTRICO', 'taller y refacciones'),
  ('MUEBLERIA LAS COLONIAS', 'otro'),
  ('MUEBLERIA RABAGO DE LOS ALTOS', 'otro'),
  ('MULTIMERCADO FORRAJERO SA DE CV', 'materia prima'),
  ('MUNICIPIO DE SAN IGNACIO CERRO GORDO. JALISCO', 'empaque'),
  ('NEOGEN LATINOAMERICANO', 'medicamento'),
  ('NOE MOTA PLASCENCIA', 'otro'),
  ('NOEL RODRIGUEZ DIAZ', 'empaque'),
  ('NORMA EDITH SANCHEZ AGUILAR', 'materia prima'),
  ('NUEVA AUTOMOTRIZ OCCIDENTE SA DE CV', 'empaque'),
  ('NUTRIMENTOS MINERALES DE HIDALGO SA DE CV', 'materia prima'),
  ('NUTRIX SA DE CV', 'materia prima'),
  ('NUVA3 DE MEXICO', 'medicamento'),
  ('OFELIA DELGADO GOMEZ', 'combustible y fletes'),
  ('OLGA LIDIA PEREZ CASILLAS', 'ferretería'),
  ('OLIVIA REYES ESPINOZA', 'servicios'),
  ('OMAR SANCHEZ ZAVALZA', 'empaque'),
  ('OPERADORA DE HOTEL DAMAGO', 'empaque'),
  ('OSCAR GOMEZ NAVARRO', 'combustible y fletes'),
  ('OSCAR HUMBERTO RODRIGUEZ DIAZ', 'taller y refacciones'),
  ('OSVALDO GOMEZ ARIAS', 'ferretería'),
  ('OSWALDO NOEL GOMEZ PEREZ', 'taller y refacciones'),
  ('OZ AUTOMOTRIZ', 'servicios'),
  ('PAPELERIA HERRERA CORNEJON DE OCCIDENTE', 'equipo de aves'),
  ('PASE SERVICIOS ELECTRONICOS SA DE CV', 'otro'),
  ('PATRICIA VAZQUEZ ALCALA', 'taller y refacciones'),
  ('PECUARIA PITIC', 'medicamento'),
  ('PEDRO DE LA TORRE NAVARRO', 'taller y refacciones'),
  ('PEDRO LIMON GONZALEZ', 'empaque'),
  ('PHYTO AMERICA', 'otro'),
  ('PIG IMPROVEMENT COMPANY DE MEXICO', 'medicamento'),
  ('PLANTAS ELECTRICAS GUADALAJARA', 'equipo de aves'),
  ('PLASTICOS VECAM', 'abarrotes y limpieza'),
  ('PREMEZCLAS ENERGETICAS PECUARIAS', 'materia prima'),
  ('PREMEZCLAS VETERINARIAS DE SONORA', 'materia prima'),
  ('PREMEZCLAS Y VITAMINAS TEPA SA DE CV "PREVITEP"', 'materia prima'),
  ('PREMIUM PROTECCION EXTENDIDA', 'empaque'),
  ('PROAN ALIMENTOS DE RL DE CV', 'empaque'),
  ('PRODUCTOS PECUARIOS ALTEÑOS', 'medicamento'),
  ('PROFECIONALES EN TECNOLOGIA DE INFORMACION', 'papelería'),
  ('PROMOCIONES BIOGENETICAS', 'agrícola'),
  ('PROTEINA LACTEA PROLAC SA DE CV', 'medicamento'),
  ('PROTEINAS Y OLEICOS SA DE CV', 'materia prima'),
  ('PROVEEDORA AGROPECUARIA ALTEÑA SA DE CV', 'medicamento'),
  ('PROVEEDORA DE EQUIPO PARA ALUMBRADO', 'ferretería'),
  ('PROVEEDORA DE INSUMO AGROPECUARIOS', 'materia prima'),
  ('PROVETESP', 'medicamento'),
  ('PYD GRUPO AUTOMOTRIZ', 'empaque'),
  ('QUALITAS COMPANÍA DE SEGUROS SA DE CV', 'empaque'),
  ('RAFAEL FRANCO FRANCO', 'ferretería'),
  ('RAFAEL VARGAS SERRANO', 'combustible y fletes'),
  ('RAMON ALEJANDRO RIOS CORNEJO', 'combustible y fletes'),
  ('RAMON BECERRA BRAVO', 'taller y refacciones'),
  ('RAMON ISAAC ALCALA', 'taller y refacciones'),
  ('RAMON TRUJILLO LARA', 'empaque'),
  ('RAQUEL SALCEDO OLIDE', 'empaque'),
  ('RAUL MUÑOZ MARTINEZ', 'combustible y fletes'),
  ('REBECA GOMEZ NAVARRO', 'combustible y fletes'),
  ('RECUBRIMIENTOS DE ANTIBIOTICOS', 'materia prima'),
  ('REFACCIONARIA ZAPOTLAN SA DE CV', 'taller y refacciones'),
  ('REFRIGERACION EN JALISCO', 'empaque'),
  ('RIEGOS PRIMAVERA', 'agrícola'),
  ('ROBERTO CARLOS SANCRISTOBAL CASTRO', 'medicamento'),
  ('RODOLFO ERNESTO ALCALA ESTRADA', 'taller y refacciones'),
  ('RODRIGO ACEVES PADILLA', 'empaque'),
  ('RODRIGO GOMEZ ARIAS', 'taller y refacciones'),
  ('ROGELIO LOZA HERNANDEZ', 'empaque'),
  ('ROSALBA LOPEZ ALCARAZ', 'medicamento'),
  ('ROSALINDA LOMELI HERNANDEZ', 'ferretería'),
  ('RUVALVERDE S DE RL DE CV', 'agrícola'),
  ('S.M.C. NUTRITION SA DE CV', 'materia prima'),
  ('SALUD AMBIENTAL INTEGRAL', 'servicios'),
  ('SALVADOR ALEJANDRO VELAZQUEZ HERNANDEZ', 'otro'),
  ('SALVADOR NAVARRO NAVARRO', 'ferretería'),
  ('SALVADOR VAZQUEZ ZARATE', 'medicamento'),
  ('SAMS', 'abarrotes y limpieza'),
  ('SAN JERONIMO CORPORACION VETERINARIA SA DE CV', 'medicamento'),
  ('SAULO OLIVER RAMIREZ GUTIERREZ', 'materia prima'),
  ('SEARS OPERADORA MEXICO', 'taller y refacciones'),
  ('SECRETARIA DE LA HACIENDA PUBLICA DEL ESTADO DE JALISCO', 'empaque'),
  ('SEGUROS BANORTE SA DE CV', 'empaque'),
  ('SEGUROS EL POTOSI', 'empaque'),
  ('SEGUROS INBURSA SA GRUPO FINACIERO INBURSA', 'empaque'),
  ('SELECTROMIN SA DE CV', 'taller y refacciones'),
  ('SEMEN CARDONA MEXICO SA DE CV', 'medicamento'),
  ('SERGIO DE JESUS ALDRETE DE LA TORRE "PRIMAVERA"', 'empaque'),
  ('SERGIO GUADALUPE HUERTA CONTRERAS', 'servicios'),
  ('SERGIO LOZA RAMIREZ', 'materia prima'),
  ('SERVICIO BETULIAS', 'combustible y fletes'),
  ('SERVICIO DE GRUAS ALCANTAR DE TEPATITLAN', 'empaque'),
  ('SERVICIO HIPERGAS', 'combustible y fletes'),
  ('SERVICIO RAMIREZ DE TEPATITLAN SA DE CV', 'combustible y fletes'),
  ('SERVICIOS AVICOLAS DE TEPATITLAN', 'equipo de aves'),
  ('SERVICIOS PECUARIOS DE OCCIDENTE', 'cerdos'),
  ('SERVICIOS Y TECNOLOGIAS AGROPECUARIAS DE OCCIDENTE SA DE CV', 'medicamento'),
  ('SILVIA RODRIGUEZ JIMENEZ', 'combustible y fletes'),
  ('SISTEMAS ARGUS SA DE CV', 'empaque'),
  ('SNI NUTRICION Y SALUD SINERGICA SA DE CV', 'medicamento'),
  ('SOLUCIONES AGROINDUSTRIALES DE OCCIDENTE', 'agrícola'),
  ('SOLUCIONES EN INGENIERIA Y DISEÑO SOLID', 'agrícola'),
  ('SONIGAS SA DE CV', 'combustible y fletes'),
  ('SUREXPORT FRUTAS DE MEXICO', 'agrícola'),
  ('TELCEL', 'empaque'),
  ('TELEVISION POR CABLE TEPA', 'otro'),
  ('TELMEX', 'empaque'),
  ('TEODORO RUVALCABA GONZALEZ', 'combustible y fletes'),
  ('TERESA PADILLA MARZQUEZ', 'ferretería'),
  ('THERRAREY', 'agrícola'),
  ('TMV FARM SA DE CV', 'otro'),
  ('TOPIGS NORSVIN MEXICO SA DE CV', 'medicamento'),
  ('TRACTOCAMIONES Y REPRESENTACIONES', 'taller y refacciones'),
  ('TRACTORES Y EQUIPOS ALTEÑOS SA DE CV', 'servicios'),
  ('TRACTOSOL', 'taller y refacciones'),
  ('TRANSPORTES DIAZ PADILLA', 'combustible y fletes'),
  ('TRITURACIONES Y MOLIENDAS TEPA', 'materia prima'),
  ('TRITURADORA DE PIEDRA GRAVAMEX', 'ferretería'),
  ('TROUW NUTRITION', 'materia prima'),
  ('TUBERIA VALVULAS Y CONEXIONES DE LOS ALTOS', 'ferretería'),
  ('VALUDOR PRODUCTS MEXICO', 'empaque'),
  ('VERIFICACION COMERCIAL DG', 'ferretería'),
  ('VERONICA SALAS QUEZADA', 'servicios'),
  ('VICENTE PADILLA GONZALEZ', 'otro'),
  ('VIMITEP SA DE CV', 'medicamento'),
  ('VITERRA', 'materia prima'),
  ('WALDO ESTRADA GUTIERREZ', 'cerdos'),
  ('WALMART DE MEXICO', 'taller y refacciones'),
  ('YEFFRANDI', 'combustible y fletes'),
  ('YESENIA GODOY MADRIZ', 'combustible y fletes'),
  ('YESENIA MUÑOZ GONZALEZ', 'combustible y fletes'),
  ('YOLANDA GUZMAN', 'ferretería'),
  ('ZOO COMERCIALIZADORA AGROPECUARIA SA DE CV', 'medicamento')
)
insert into proveedores (nombre, giro)
select d.nombre, d.giro from datos d
where not exists (select 1 from proveedores p where clave_proveedor(p.nombre) = clave_proveedor(d.nombre));

-- Errores de dedo del reporte: se juntan con el bueno
select fusionar_proveedores(b.id, array_agg(m.id)) from proveedores b, proveedores m
where clave_proveedor(b.nombre) = clave_proveedor('PROTEINA LACTEA PROLAC SA DE CV') and clave_proveedor(m.nombre) = clave_proveedor('PROTEINA LACTEAS PROLAC') group by b.id;

select fusionar_proveedores_iguales();

-- >>>>>>>>>> migrations/0044_existencias_fisicas_alm.sql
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

-- >>>>>>>>>> migrations/0045_descuentos_compras.sql
-- 0045: Descuentos en compras.
--  * En la factura: compras.descuento_pct. El descuento baja el subtotal antes del IVA; el IVA, las retenciones y el COSTO de los
--    productos (almacén, granja, crianza, generales) se calculan sobre lo descontado.
--    total = subtotal − descuento + IVA − retenciones.
--  * Al pagar (pronto pago): egreso_aplicaciones.descuento. La factura viene completa; el pago liquida la compra con menos dinero:
--    saldo = total − pagado − descuentos al pagar. No cambia el costo de los productos (queda como descuento financiero).

alter table compras add column if not exists descuento_pct numeric(8,4) not null default 0 check (descuento_pct >= 0 and descuento_pct < 100);
alter table compras add column if not exists descuento numeric(16,2) not null default 0;
alter table egreso_aplicaciones add column if not exists descuento numeric(16,2) not null default 0 check (descuento >= 0);

-- guardar_compra: igual que 0042 + descuento en la factura.
create or replace function guardar_compra(p_compra jsonb, p_renglones jsonb, p_facturas jsonb default null, p_id bigint default null)
returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint := p_id; v_prov bigint; v_destino text := p_compra->>'destino'; x jsonb; v_art bigint; v_fac bigint;
        v_moneda text := coalesce(nullif(p_compra->>'moneda', ''), 'MXN'); v_piezas numeric; v_prod bigint;
        v_ret_iva numeric := coalesce(nullif(p_compra->>'ret_iva_pct', '')::numeric, 0); v_desc numeric := coalesce(nullif(p_compra->>'descuento_pct', '')::numeric, 0); v_ret_isr numeric := coalesce(nullif(p_compra->>'ret_isr_pct', '')::numeric, 0);
begin
  if not puede_capturar('compras') then raise exception 'No tienes permiso para capturar compras'; end if;
  v_prov := proveedor_de(p_compra);
  if v_destino not in ('almacen', 'planta', 'granja', 'general') then raise exception 'Elige a dónde va la compra'; end if;
  if v_destino = 'almacen' and nullif(p_compra->>'almacen_id', '') is null then raise exception 'Elige el almacén'; end if;
  if v_destino = 'granja' and nullif(p_compra->>'granja_id', '') is null then raise exception 'Elige la granja'; end if;
  if v_moneda = 'USD' and nullif(p_compra->>'tipo_cambio', '') is null then raise exception 'Escribe el tipo de cambio'; end if;
  if v_ret_iva < 0 or v_ret_iva > 16 then raise exception 'La retención de IVA debe estar entre 0 y 16 %%'; end if;
  if v_ret_isr < 0 or v_ret_isr > 35 then raise exception 'La retención de ISR debe estar entre 0 y 35 %%'; end if;
  if v_desc < 0 or v_desc >= 100 then raise exception 'El descuento debe ser de 0 a menos de 100 %%'; end if;
  if p_id is null then
    insert into compras (fecha, proveedor_id, empresa_factura_id, moneda, tipo_cambio, destino, almacen_id, granja_id, area, lote_id,
                         contrato_id, forma_pago, entrega, notas, ret_iva_pct, ret_isr_pct, descuento_pct)
    values (coalesce(nullif(p_compra->>'fecha', '')::date, current_date), v_prov, nullif(p_compra->>'empresa_factura_id', '')::bigint, v_moneda,
            nullif(p_compra->>'tipo_cambio', '')::numeric, v_destino,
            case when v_destino = 'almacen' then (p_compra->>'almacen_id')::bigint end,
            case when v_destino = 'granja' then (p_compra->>'granja_id')::bigint end,
            case when v_destino = 'granja' then nullif(p_compra->>'area', '')::area_productiva end,
            nullif(p_compra->>'lote_id', '')::bigint, nullif(p_compra->>'contrato_id', '')::bigint,
            coalesce(nullif(p_compra->>'forma_pago', ''), 'credito'),
            case when v_destino = 'almacen' then 'por_llegar' else coalesce(nullif(p_compra->>'entrega', ''), 'llego') end,
            nullif(trim(p_compra->>'notas'), ''), v_ret_iva, v_ret_isr, v_desc)
    returning id into v_id;
  else
    if p_renglones is not null and exists (select 1 from compra_renglones where compra_id = p_id and cantidad_recibida > 0) then
      raise exception 'El almacén ya recibió parte de esta compra; sus artículos ya no se cambian aquí';
    end if;
    update compras set fecha = coalesce(nullif(p_compra->>'fecha', '')::date, fecha), proveedor_id = v_prov,
           empresa_factura_id = nullif(p_compra->>'empresa_factura_id', '')::bigint, moneda = v_moneda,
           tipo_cambio = nullif(p_compra->>'tipo_cambio', '')::numeric, destino = v_destino,
           almacen_id = case when v_destino = 'almacen' then (p_compra->>'almacen_id')::bigint end,
           granja_id = case when v_destino = 'granja' then (p_compra->>'granja_id')::bigint end,
           area = case when v_destino = 'granja' then nullif(p_compra->>'area', '')::area_productiva end,
           lote_id = nullif(p_compra->>'lote_id', '')::bigint, contrato_id = nullif(p_compra->>'contrato_id', '')::bigint,
           forma_pago = coalesce(nullif(p_compra->>'forma_pago', ''), forma_pago),
           entrega = case when v_destino = 'almacen' then case when entrega in ('parcial', 'llego') then entrega else 'por_llegar' end
                          else coalesce(nullif(p_compra->>'entrega', ''), entrega) end,
           notas = nullif(trim(p_compra->>'notas'), ''), ret_iva_pct = v_ret_iva, ret_isr_pct = v_ret_isr, descuento_pct = v_desc
     where id = p_id;
    if not found then raise exception 'La compra no existe'; end if;
  end if;

  if p_renglones is not null then
    if jsonb_array_length(p_renglones) = 0 then raise exception 'La compra necesita al menos un renglón'; end if;
    delete from compra_renglones where compra_id = v_id;
    for x in select * from jsonb_array_elements(p_renglones) loop
      v_piezas := case when v_destino = 'almacen' then coalesce(nullif(x->>'piezas_por_unidad', '')::numeric, 1) else 1 end;
      if v_piezas <= 0 then raise exception 'Las piezas por paquete deben ser mayores a cero'; end if;
      v_art := nullif(x->>'articulo_id', '')::bigint;
      v_prod := nullif(x->>'producto_id', '')::bigint;
      if v_prod is null and v_art is null and v_destino <> 'almacen' and nullif(trim(x->>'producto_nuevo'), '') is not null then
        -- producto nuevo del catálogo de compras (se revisa después); si ya existe con ese nombre, se usa ese
        select id into v_prod from productos_compra where nombre_normalizado(nombre) = nombre_normalizado(x->>'producto_nuevo');
        if v_prod is null then
          insert into productos_compra (nombre, unidad, rubro, revisado, creado_por)
          values (regexp_replace(upper(trim(x->>'producto_nuevo')), '\s+', ' ', 'g'), nullif(trim(x->>'unidad'), ''),
                  case when nullif(x->>'rubro', '') = any (rubros_costo()) then x->>'rubro' end, false, auth.uid())
          returning id into v_prod;
        end if;
      end if;
      if v_destino <> 'almacen' and v_art is null and v_prod is null and nullif(trim(x->>'articulo_nuevo'), '') is null then
        raise exception 'Elige "%" del catálogo de productos o agrégalo como producto nuevo', coalesce(x->>'concepto', '');
      end if;
      if v_art is null and nullif(trim(x->>'articulo_nuevo'), '') is not null then   -- artículo nuevo: se da de alta para revisión
        select id into v_art from articulos where nombre_normalizado(nombre) = nombre_normalizado(x->>'articulo_nuevo');
        if v_art is null then
          insert into articulos (nombre, unidad, categoria, revisado, creado_por)
          values (regexp_replace(upper(trim(x->>'articulo_nuevo')), '\s+', ' ', 'g'),
                  case when v_piezas > 1 then 'pieza' else coalesce(nullif(trim(x->>'unidad'), ''), 'pieza') end,
                  coalesce(nullif(x->>'categoria', ''), 'otro'), false, auth.uid())
          returning id into v_art;
        end if;
      end if;
      if v_destino = 'almacen' and v_art is null then raise exception 'Cada renglón de una compra para almacén debe ser un artículo del catálogo'; end if;
      if nullif(x->>'rubro', '') is not null and not (x->>'rubro' = any (rubros_costo())) then raise exception 'Rubro no válido: %', x->>'rubro'; end if;
      insert into compra_renglones (compra_id, articulo_id, producto_id, concepto, rubro, cantidad, unidad, precio, lleva_iva, piezas_por_unidad)
      values (v_id, v_art, v_prod, coalesce(nullif(trim(x->>'concepto'), ''), (select nombre from articulos where id = v_art), (select nombre from productos_compra where id = v_prod)),
              case when v_art is not null then coalesce(nullif(x->>'rubro', ''), (select rubro_costo(categoria) from articulos where id = v_art))
                   else coalesce(nullif(x->>'rubro', ''), (select rubro from productos_compra where id = v_prod)) end,
              (x->>'cantidad')::numeric, nullif(trim(x->>'unidad'), ''), coalesce((x->>'precio')::numeric, 0),
              coalesce((x->>'lleva_iva')::boolean, true), v_piezas);
      if v_destino = 'almacen' and v_piezas > 1 then
        update articulos set piezas_por_paquete = v_piezas where id = v_art and piezas_por_paquete is distinct from v_piezas;
      end if;
    end loop;
  end if;
  -- Descuento en factura: baja el subtotal antes del IVA (y el costo). Retenciones sobre lo ya descontado.
  -- Total = subtotal − descuento + IVA − retenciones = lo que se le paga al proveedor.
  update compras c set subtotal = t.s, descuento = round(t.s * c.descuento_pct / 100, 2),
         iva = round(t.i * (1 - c.descuento_pct / 100), 2),
         ret_iva = round(t.b * (1 - c.descuento_pct / 100) * c.ret_iva_pct / 100, 2),
         ret_isr = round(t.s * (1 - c.descuento_pct / 100) * c.ret_isr_pct / 100, 2),
         total = t.s - round(t.s * c.descuento_pct / 100, 2) + round(t.i * (1 - c.descuento_pct / 100), 2)
                 - round(t.b * (1 - c.descuento_pct / 100) * c.ret_iva_pct / 100, 2) - round(t.s * (1 - c.descuento_pct / 100) * c.ret_isr_pct / 100, 2)
    from (select coalesce(sum(importe), 0) as s, coalesce(sum(iva), 0) as i, coalesce(sum(importe) filter (where lleva_iva), 0) as b
          from compra_renglones where compra_id = v_id) t where c.id = v_id;

  if p_facturas is not null then
    delete from facturas_proveedor where compra_id = v_id
      and id not in (select (y->>'id')::bigint from jsonb_array_elements(p_facturas) y where nullif(y->>'id', '') is not null)
      and not exists (select 1 from egreso_aplicaciones a where a.factura_id = facturas_proveedor.id);
    for x in select * from jsonb_array_elements(p_facturas) loop
      v_fac := nullif(x->>'id', '')::bigint;
      if v_fac is null and nullif(x->>'uuid', '') is not null then select id into v_fac from facturas_proveedor where uuid = upper(x->>'uuid'); end if;
      if v_fac is not null and (select compra_id from facturas_proveedor where id = v_fac) is distinct from v_id
         and (select compra_id from facturas_proveedor where id = v_fac) is not null then
        raise exception 'La factura % ya está en la compra #%', coalesce(x->>'folio', x->>'uuid'), (select compra_id from facturas_proveedor where id = v_fac);
      end if;
      if v_fac is null then
        insert into facturas_proveedor (proveedor_id, empresa_factura_id, compra_id, contrato_id, serie, folio, uuid, fecha, moneda, subtotal, iva, total,
                                        xml_ruta, pdf_ruta, notas)
        values (v_prov, nullif(p_compra->>'empresa_factura_id', '')::bigint, v_id, nullif(p_compra->>'contrato_id', '')::bigint,
                nullif(trim(x->>'serie'), ''), nullif(trim(x->>'folio'), ''), upper(nullif(trim(x->>'uuid'), '')),
                coalesce(nullif(x->>'fecha', '')::date, nullif(p_compra->>'fecha', '')::date), v_moneda,
                nullif(x->>'subtotal', '')::numeric, nullif(x->>'iva', '')::numeric, nullif(x->>'total', '')::numeric,
                nullif(x->>'xml_ruta', ''), nullif(x->>'pdf_ruta', ''), nullif(trim(x->>'notas'), ''));
      else
        update facturas_proveedor set proveedor_id = v_prov, empresa_factura_id = nullif(p_compra->>'empresa_factura_id', '')::bigint, compra_id = v_id,
               serie = nullif(trim(x->>'serie'), ''), folio = nullif(trim(x->>'folio'), ''), uuid = upper(nullif(trim(x->>'uuid'), '')),
               fecha = coalesce(nullif(x->>'fecha', '')::date, fecha), moneda = v_moneda, subtotal = nullif(x->>'subtotal', '')::numeric,
               iva = nullif(x->>'iva', '')::numeric, total = nullif(x->>'total', '')::numeric,
               xml_ruta = coalesce(nullif(x->>'xml_ruta', ''), xml_ruta), pdf_ruta = coalesce(nullif(x->>'pdf_ruta', ''), pdf_ruta),
               notas = nullif(trim(x->>'notas'), '')
         where id = v_fac;
      end if;
    end loop;
  end if;
  return v_id;
end $$;



create or replace view v_compras with (security_invoker = true) as
with pag as (select compra_id, sum(monto) as pagado, sum(descuento) as desc_pago from egreso_aplicaciones where compra_id is not null group by compra_id),
     fac as (select compra_id, string_agg(coalesce(nullif(serie || '-', '-'), '') || coalesce(folio, left(uuid, 8)), ', ' order by id) as facturas,
                    count(*) as n_facturas, count(xml_ruta) as n_xml from facturas_proveedor where compra_id is not null group by compra_id)
select c.id, c.fecha, c.proveedor_id, p.nombre as proveedor, p.rfc as proveedor_rfc, c.empresa_factura_id, e.nombre as razon_social,
       c.moneda, c.tipo_cambio, c.destino, c.almacen_id, a.nombre as almacen, c.granja_id, g.nombre as granja, c.area, c.lote_id,
       lo.codigo as parvada, c.contrato_id, ct.descripcion as contrato, c.forma_pago, c.entrega, c.subtotal, c.iva, c.total,
       coalesce(pg.pagado, 0) as pagado, c.total - coalesce(pg.pagado, 0) - coalesce(pg.desc_pago, 0) as saldo,
       case when c.total - coalesce(pg.pagado, 0) - coalesce(pg.desc_pago, 0) <= 0.005 then 'pagada' when coalesce(pg.pagado, 0) > 0 then 'parcial' else 'pendiente' end as estado_pago,
       case when c.total - coalesce(pg.pagado, 0) - coalesce(pg.desc_pago, 0) > 0.005 then current_date - c.fecha end as dias_sin_pagar,
       f.facturas, coalesce(f.n_facturas, 0) as n_facturas, coalesce(f.n_xml, 0) as n_xml,
       (select string_agg(r.concepto, ', ' order by r.id) from compra_renglones r where r.compra_id = c.id) as conceptos,
       c.notas, pf.nombre as capturado_por, c.capturado_en,
       c.ret_iva_pct, c.ret_isr_pct, c.ret_iva, c.ret_isr,
       (select count(*) from egreso_aplicaciones x where x.compra_id = c.id) as n_pagos,
       c.descuento_pct, c.descuento, coalesce(pg.desc_pago, 0) as descuento_pago
from compras c join proveedores p on p.id = c.proveedor_id
left join empresas_factura e on e.id = c.empresa_factura_id left join almacenes a on a.id = c.almacen_id
left join granjas g on g.id = c.granja_id left join lotes lo on lo.id = c.lote_id left join contratos_proveedor ct on ct.id = c.contrato_id
left join pag pg on pg.compra_id = c.id left join fac f on f.compra_id = c.id left join perfiles pf on pf.id = c.capturado_por;


create or replace function guardar_egreso(p jsonb, p_aplicaciones jsonb default '[]', p_id bigint default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint := p_id; v_cuenta cuentas_bancarias; v_monto numeric := (p->>'monto')::numeric; v_aplicado numeric; x jsonb;
        v_saldo numeric; v_moneda text; v_prov bigint; v_desc numeric;
begin
  if not puede_capturar('compras') then raise exception 'No tienes permiso para registrar pagos'; end if;
  select * into v_cuenta from cuentas_bancarias where id = nullif(p->>'cuenta_id', '')::bigint;
  if v_cuenta.id is null then raise exception 'Elige la cuenta de la que salió el dinero'; end if;
  if coalesce(v_monto, 0) <= 0 then raise exception 'Escribe el monto'; end if;
  if p_id is not null and (select revisado from egresos where id = p_id) and not es_admin() then
    raise exception 'El dueño ya revisó este pago; solo el administrador lo cambia';
  end if;
  select coalesce(sum((y->>'monto')::numeric), 0) into v_aplicado from jsonb_array_elements(coalesce(p_aplicaciones, '[]')) y;
  if v_aplicado > v_monto + 0.005 then raise exception 'Lo aplicado (%) es más que el pago (%)', v_aplicado, v_monto; end if;
  if v_aplicado < v_monto - 0.005 and nullif(p->>'categoria_egreso_id', '') is null then
    raise exception 'Elige la categoría del gasto (lo que no se aplica a compras)';
  end if;
  v_prov := case when nullif(p->>'proveedor_id', '') is not null or nullif(trim(p->>'proveedor_nombre'), '') is not null then proveedor_de(p) end;
  if p_id is null then
    insert into egresos (fecha, cuenta_id, monto, forma, referencia, proveedor_id, categoria_egreso_id, granja_id, area, familiar_id, beneficiario, notas)
    values (coalesce(nullif(p->>'fecha', '')::date, current_date), v_cuenta.id, v_monto, coalesce(nullif(p->>'forma', ''), 'transferencia'),
            nullif(trim(p->>'referencia'), ''), v_prov, nullif(p->>'categoria_egreso_id', '')::bigint, nullif(p->>'granja_id', '')::bigint,
            nullif(p->>'area', '')::area_productiva, nullif(p->>'familiar_id', '')::bigint, nullif(trim(p->>'beneficiario'), ''), nullif(trim(p->>'notas'), ''))
    returning id into v_id;
  else
    update egresos set fecha = coalesce(nullif(p->>'fecha', '')::date, fecha), cuenta_id = v_cuenta.id, monto = v_monto,
           forma = coalesce(nullif(p->>'forma', ''), forma), referencia = nullif(trim(p->>'referencia'), ''), proveedor_id = v_prov,
           categoria_egreso_id = nullif(p->>'categoria_egreso_id', '')::bigint, granja_id = nullif(p->>'granja_id', '')::bigint,
           area = nullif(p->>'area', '')::area_productiva, familiar_id = nullif(p->>'familiar_id', '')::bigint,
           beneficiario = nullif(trim(p->>'beneficiario'), ''), notas = nullif(trim(p->>'notas'), '')
     where id = p_id;
    if not found then raise exception 'El pago no existe'; end if;
    delete from egreso_aplicaciones where egreso_id = v_id;
  end if;
  for x in select * from jsonb_array_elements(coalesce(p_aplicaciones, '[]')) loop
    if coalesce((x->>'monto')::numeric, 0) <= 0 then continue; end if;
    if nullif(x->>'compra_id', '') is not null then
      select c.total - coalesce((select sum(a.monto + a.descuento) from egreso_aplicaciones a where a.compra_id = c.id), 0), c.moneda
        into v_saldo, v_moneda from compras c where c.id = (x->>'compra_id')::bigint;
    elsif nullif(x->>'llegada_id', '') is not null then
      select l.total - coalesce((select sum(a.monto) from egreso_aplicaciones a where a.llegada_id = l.id), 0), 'MXN'
        into v_saldo, v_moneda from llegadas_mp l where l.id = (x->>'llegada_id')::bigint;
    else
      select ct.monto - coalesce((select sum(a.monto) from egreso_aplicaciones a where a.contrato_id = ct.id), 0)
                      - coalesce((select sum(a.monto + a.descuento) from egreso_aplicaciones a join compras c on c.id = a.compra_id where c.contrato_id = ct.id), 0), ct.moneda
        into v_saldo, v_moneda from contratos_proveedor ct where ct.id = (x->>'contrato_id')::bigint;
    end if;
    if v_saldo is null then raise exception 'No existe a lo que se aplica el pago'; end if;
    if v_moneda <> v_cuenta.moneda then raise exception 'La cuenta es en % y la compra en %', v_cuenta.moneda, v_moneda; end if;
    v_desc := case when nullif(x->>'compra_id', '') is not null then coalesce(nullif(x->>'descuento', '')::numeric, 0) else 0 end;
    if v_desc < 0 then raise exception 'El descuento no puede ser negativo'; end if;
    if (x->>'monto')::numeric + v_desc > v_saldo + 0.005 then
      raise exception 'Se aplica % y solo se deben %', round((x->>'monto')::numeric + v_desc, 2), round(v_saldo, 2);
    end if;
    insert into egreso_aplicaciones (egreso_id, compra_id, factura_id, llegada_id, contrato_id, monto, descuento)
    values (v_id, nullif(x->>'compra_id', '')::bigint, nullif(x->>'factura_id', '')::bigint, nullif(x->>'llegada_id', '')::bigint,
            nullif(x->>'contrato_id', '')::bigint, (x->>'monto')::numeric, v_desc);
  end loop;
  return v_id;
end $$;


create or replace view v_contratos_proveedor with (security_invoker = true) as
select ct.id, ct.fecha, ct.proveedor_id, p.nombre as proveedor, ct.empresa_factura_id, e.nombre as razon_social, ct.descripcion, ct.monto,
       ct.moneda, ct.granja_id, g.nombre as granja, ct.area, ct.cerrado, ct.notas,
       coalesce((select sum(c.total) from compras c where c.contrato_id = ct.id), 0)
         + coalesce((select sum(f.total) from facturas_proveedor f where f.contrato_id = ct.id and f.compra_id is null), 0) as facturado,
       coalesce((select sum(x.monto) from egreso_aplicaciones x where x.contrato_id = ct.id), 0)
         + coalesce((select sum(x.monto + x.descuento) from egreso_aplicaciones x join compras c on c.id = x.compra_id where c.contrato_id = ct.id), 0) as pagado
from contratos_proveedor ct join proveedores p on p.id = ct.proveedor_id
left join empresas_factura e on e.id = ct.empresa_factura_id left join granjas g on g.id = ct.granja_id;


-- recibir_compra, entradas_granja, costo_crianza y generales: el costo ya con el descuento de la factura.
create or replace function recibir_compra(p_compra bigint, p_fecha date, p_renglones jsonb, p_notas text default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_c compras; v_entrada bigint; x jsonb; v_r compra_renglones; v_cant numeric;
begin
  select * into v_c from compras where id = p_compra;
  if v_c.id is null or v_c.destino <> 'almacen' then raise exception 'La compra no es para almacén'; end if;
  if not (almacen_capturar(v_c.almacen_id) or puede_capturar('compras')) then raise exception 'No tienes permiso para recibir en este almacén'; end if;
  insert into entradas_alm (fecha, almacen_id, proveedor_id, factura, notas, compra_id)
  values (coalesce(p_fecha, current_date), v_c.almacen_id, v_c.proveedor_id,
          (select string_agg(coalesce(f.folio, left(f.uuid, 8)), ', ') from facturas_proveedor f where f.compra_id = p_compra),
          coalesce(nullif(trim(p_notas), ''), 'Compra #' || p_compra), p_compra)
  returning id into v_entrada;
  for x in select * from jsonb_array_elements(coalesce(p_renglones, '[]')) loop
    v_cant := coalesce(nullif(x->>'cantidad', '')::numeric, 0);
    if v_cant <= 0 then continue; end if;
    select * into v_r from compra_renglones where id = (x->>'renglon_id')::bigint and compra_id = p_compra;
    if v_r.id is null then raise exception 'El renglón no es de esta compra'; end if;
    if v_r.cantidad_recibida + v_cant > v_r.cantidad * 1.001 then
      raise exception 'De % se compraron % y ya se recibieron %', v_r.concepto, v_r.cantidad, v_r.cantidad_recibida;
    end if;
    insert into entrada_alm_renglones (entrada_id, articulo_id, cantidad, costo_unitario)
    values (v_entrada, v_r.articulo_id, v_cant * v_r.piezas_por_unidad,
            round(v_r.precio * (1 - v_c.descuento_pct / 100) * coalesce(v_c.tipo_cambio, 1) / v_r.piezas_por_unidad, 4));
    update compra_renglones set cantidad_recibida = cantidad_recibida + v_cant where id = v_r.id;
  end loop;
  if not exists (select 1 from entrada_alm_renglones where entrada_id = v_entrada) then
    delete from entradas_alm where id = v_entrada;
    raise exception 'Escribe cuánto llegó';
  end if;
  perform sincronizar_alm('entrada', v_entrada);
  update compras set entrega = case when exists (select 1 from compra_renglones where compra_id = p_compra and cantidad_recibida < cantidad) then 'parcial' else 'llego' end
   where id = p_compra;
  return v_entrada;
end $$;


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
    select c.fecha, c.area, coalesce(r.rubro, 'otros'), r.concepto, r.cantidad, r.unidad, round(r.importe * (1 - c.descuento_pct / 100) * coalesce(c.tipo_cambio, 1), 2), false, true,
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
  select sum(round(r.importe * (1 - c.descuento_pct / 100) * coalesce(c.tipo_cambio, 1), 2)) into v_pollita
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
    select coalesce(r.rubro, 'otros'), r.importe * (1 - c.descuento_pct / 100) * coalesce(c.tipo_cambio, 1) * pt.f
      from compras c join compra_renglones r on r.compra_id = c.id join parte pt on pt.fecha = c.fecha
     where c.destino = 'granja' and c.granja_id = v_g and c.area = 'aves' and c.lote_id is null
    union all
    select coalesce(ce.rubro, 'otros'), (x.monto - coalesce((select sum(a.monto) from egreso_aplicaciones a where a.egreso_id = x.id), 0)) * pt.f
      from egresos x join categorias_egreso ce on ce.id = x.categoria_egreso_id join parte pt on pt.fecha = x.fecha
     where x.granja_id = v_g and x.area = 'aves' and ce.rubro is not null
  )
  select c.r, round(sum(c.imp), 2), count(*) from cargos c where c.imp <> 0 group by c.r order by 2 desc;
end $$;


create or replace function generales_por_prorratear(p_desde date, p_hasta date)
returns table (fecha date, origen text, origen_id bigint, granja text, concepto text, rubro text, importe numeric, detalle text)
language sql stable security definer set search_path = public as $$
  select * from (
    select c.fecha, 'compra'::text, c.id, g.nombre, r.concepto, r.rubro, round(r.importe * (1 - c.descuento_pct / 100) * coalesce(c.tipo_cambio, 1), 2),
           p.nombre || ' · ' || case c.destino when 'planta' then 'planta' when 'general' then 'empresa' else 'granja sin área' end
    from compras c join compra_renglones r on r.compra_id = c.id join proveedores p on p.id = c.proveedor_id left join granjas g on g.id = c.granja_id
    where (c.destino = 'general' or (c.destino = 'granja' and c.area is null))
    union all
    select x.fecha, 'egreso', x.id, g.nombre, ce.nombre || coalesce(' · ' || x.beneficiario, ''), ce.rubro,
           x.monto - coalesce((select sum(a.monto) from egreso_aplicaciones a where a.egreso_id = x.id), 0),
           coalesce(pr.nombre, '') || coalesce(' · ' || x.notas, '')
    from egresos x join categorias_egreso ce on ce.id = x.categoria_egreso_id left join granjas g on g.id = x.granja_id
    left join proveedores pr on pr.id = x.proveedor_id
    where x.area is null and ce.rubro is not null
    union all
    select x.fecha, 'gasto de granja', x.id, g.nombre, x.concepto, x.rubro, x.monto, coalesce(x.notas, '')
    from gastos_granja x join granjas g on g.id = x.granja_id where x.area is null
    union all
    select m.fecha, 'salida de almacén', m.origen_id, g.nombre, a.nombre, rubro_costo(a.categoria), round(-m.cantidad * coalesce(m.costo_unitario, 0), 2), al.nombre
    from movimientos_alm m join articulos a on a.id = m.articulo_id join almacenes al on al.id = m.almacen_id left join granjas g on g.id = m.granja_id
    where m.tipo = 'salida' and m.area is null and m.granja_id is not null
  ) t (fecha, origen, origen_id, granja, concepto, rubro, importe, detalle)
  where t.fecha between p_desde and p_hasta and t.importe > 0 and (puede_ver('compras') or soy_revisor_pagos())
  order by t.fecha desc, t.origen;
$$;

-- >>>>>>>>>> migrations/0046_respaldo_mensual.sql
-- 0046: Respaldo mensual en Excel. respaldo_mes(desde, hasta) devuelve, en un solo JSON (con las columnas en orden), todo lo
-- capturado en el periodo, una hoja por tema: ventas, cobranza, compras, pagos, bancos, aves, almacén, planta y catálogos.
-- La página arma el .xlsx (app/xlsx.js). Solo administrador y director. respaldos_descargados guarda qué mes se descargó
-- (el aviso en Inicio se quita cuando el mes anterior ya se descargó).

create table if not exists respaldos_descargados (
  id            bigint generated always as identity primary key,
  mes           date not null,                 -- primer día del mes respaldado
  descargado_por uuid references auth.users (id) default auth.uid(),
  descargado_en timestamptz not null default now()
);
alter table respaldos_descargados enable row level security;
drop policy if exists leer on respaldos_descargados;
create policy leer on respaldos_descargados for select to authenticated using (es_admin() or puede_ver('respaldos'));

create or replace function puede_respaldar() returns boolean
language sql stable security definer set search_path = public as $$
  select es_admin() or exists (select 1 from perfiles where id = auth.uid() and activo and rol = 'director');
$$;

create or replace function registrar_respaldo(p_mes date) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not puede_respaldar() then raise exception 'Solo el administrador o el director descargan respaldos'; end if;
  insert into respaldos_descargados (mes) values (date_trunc('month', p_mes)::date);
end $$;

-- ¿Ya se descargó el respaldo del mes pasado? (para el aviso de Inicio)
create or replace function respaldo_pendiente() returns date
language sql stable security definer set search_path = public as $$
  select case when puede_respaldar() and not exists (
      select 1 from respaldos_descargados where mes = (date_trunc('month', current_date) - interval '1 month')::date)
    then (date_trunc('month', current_date) - interval '1 month')::date end;
$$;

create or replace function respaldo_mes(p_desde date, p_hasta date) returns json
language plpgsql stable security definer set search_path = public as $$
declare v json;
begin
  if not puede_respaldar() then raise exception 'Solo el administrador o el director descargan respaldos'; end if;
  select json_build_object(
    'Ventas',              (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_ventas x where x.fecha between p_desde and p_hasta),
    'Renglones de venta',  (select coalesce(json_agg(x order by x.venta_id, x.id), '[]') from v_venta_renglones x
                             where x.venta_id in (select id from ventas where fecha between p_desde and p_hasta)),
    'Facturas de venta',   (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_facturas_venta x where x.fecha between p_desde and p_hasta),
    'Cobranza',            (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_pagos x where x.fecha between p_desde and p_hasta),
    'Saldos de clientes',  (select coalesce(json_agg(x), '[]') from v_saldos_clientes x),
    'Compras',             (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_compras x where x.fecha between p_desde and p_hasta),
    'Renglones de compra', (select coalesce(json_agg(x order by x.compra_id, x.id), '[]') from (
                              select r.compra_id, c.fecha, p.nombre as proveedor, r.concepto, r.rubro, r.cantidad, r.unidad, r.piezas_por_unidad,
                                     r.precio, r.lleva_iva, r.importe, r.iva, r.cantidad_recibida, r.id
                              from compra_renglones r join compras c on c.id = r.compra_id join proveedores p on p.id = c.proveedor_id
                              where c.fecha between p_desde and p_hasta) x),
    'Facturas de compra',  (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from (
                              select f.id, f.fecha, f.proveedor, f.razon_social, f.serie, f.folio, f.uuid, f.moneda, f.subtotal, f.iva, f.total,
                                     f.pagado, f.compra_id, f.contrato_id, f.xml_ruta, f.pdf_ruta
                              from v_facturas_proveedor f where f.fecha between p_desde and p_hasta) x),
    'Pagos y egresos',     (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_egresos x where x.fecha between p_desde and p_hasta),
    'Pagos aplicados',     (select coalesce(json_agg(x order by x.egreso_id, x.id), '[]') from (
                              select a.id, a.egreso_id, e.fecha, a.compra_id, a.llegada_id, a.contrato_id, a.factura_id, a.monto, a.descuento
                              from egreso_aplicaciones a join egresos e on e.id = a.egreso_id where e.fecha between p_desde and p_hasta) x),
    'Contratos proveedor', (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_contratos_proveedor x),
    'Bancos movimientos',  (select coalesce(json_agg(x), '[]') from (
                              select c.nombre as cuenta, c.banco, c.numero, c.clabe, c.moneda, m.*
                              from cuentas_bancarias c, lateral movimientos_cuenta(c.id, p_desde, p_hasta) m order by c.nombre) x),
    'Bancos saldos',       (select coalesce(json_agg(x), '[]') from saldos_cuentas() x),
    'Traspasos',           (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from (
                              select t.id, t.fecha, o.nombre as de_cuenta, d.nombre as a_cuenta, t.monto, t.monto_destino, t.notas
                              from traspasos t join cuentas_bancarias o on o.id = t.cuenta_origen_id join cuentas_bancarias d on d.id = t.cuenta_destino_id
                              where t.fecha between p_desde and p_hasta) x),
    'Aves diario',         (select coalesce(json_agg(x order by x.fecha, x.granja_id), '[]') from v_aves_diario x where x.fecha between p_desde and p_hasta),
    'Aves por granja',     (select coalesce(json_agg(x order by x.fecha, x.granja_id), '[]') from v_aves_granja_dia x where x.fecha between p_desde and p_hasta),
    'Aves movimientos',    (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_aves_movimientos x where x.fecha between p_desde and p_hasta),
    'Parvadas',            (select coalesce(json_agg(x), '[]') from v_parvadas x),
    'Bodega de huevo',     (select coalesce(json_agg(x order by x.fecha, x.granja), '[]') from (
                              select b.fecha, g.nombre as granja, b.calidad, b.piezas, b.notas from bodega_huevo_conteos b join granjas g on g.id = b.granja_id
                              where b.fecha between p_desde and p_hasta) x),
    'Tolvas',              (select coalesce(json_agg(x order by x.fecha), '[]') from (
                              select l.fecha, g.nombre as granja, c.nombre as caseta, t.nombre as tolva, l.pct, l.kg
                              from lecturas_tolvas l join granjas g on g.id = l.granja_id left join casetas c on c.id = l.caseta_id
                              left join tolvas t on t.id = l.tolva_id where l.fecha between p_desde and p_hasta) x),
    'Gastos de granja',    (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_gastos_granja x where x.fecha between p_desde and p_hasta),
    'Almacén movimientos', (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_kardex_alm x where x.fecha between p_desde and p_hasta),
    'Almacén entradas',    (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_entradas_alm x where x.fecha between p_desde and p_hasta),
    'Almacén salidas',     (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_salidas_alm x where x.fecha between p_desde and p_hasta),
    'Almacén pedidos',     (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_pedidos_alm x where x.fecha between p_desde and p_hasta),
    'Almacén conteos',     (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_conteos_alm x where x.fecha between p_desde and p_hasta),
    'Cargos a granjas',    (select coalesce(json_agg(x order by x.fecha), '[]') from v_cargos_alm x where x.fecha between p_desde and p_hasta),
    'Almacén existencias', (select coalesce(json_agg(x order by x.almacen, x.articulo), '[]') from v_existencias_alm x where x.existencia <> 0),
    'Planta llegadas',     (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_llegadas x where x.fecha between p_desde and p_hasta),
    'Planta órdenes',      (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_ordenes x where x.fecha between p_desde and p_hasta),
    'Planta salidas',      (select coalesce(json_agg(x order by x.fecha, x.salida_id), '[]') from v_salidas x where x.fecha between p_desde and p_hasta),
    'Planta conteos',      (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_conteos x where x.fecha between p_desde and p_hasta),
    'Planta existencias',  (select coalesce(json_agg(x order by x.nombre), '[]') from v_existencias_mp x),
    'Proveedores',         (select coalesce(json_agg(x order by x.nombre), '[]') from (select id, nombre, rfc, giro, telefono, activo from proveedores) x),
    'Clientes',            (select coalesce(json_agg(x order by x.nombre), '[]') from (select * from clientes) x),
    'Artículos',           (select coalesce(json_agg(x order by x.nombre), '[]') from (
                              select id, codigo, nombre, unidad, categoria, presentacion, piezas_por_paquete, minimo, revisado, activo from articulos) x),
    'Productos de compra', (select coalesce(json_agg(x order by x.nombre), '[]') from (
                              select id, codigo, nombre, unidad, rubro, revisado, activo from productos_compra) x),
    'Cuentas',             (select coalesce(json_agg(x order by x.nombre), '[]') from (
                              select c.id, c.nombre, c.tipo, c.banco, c.numero, c.clabe, e.nombre as razon_social, c.moneda, c.saldo_inicial, c.fecha_saldo, c.activa
                              from cuentas_bancarias c left join empresas_factura e on e.id = c.empresa_factura_id) x)
  ) into v;
  return v;
end $$;

do $$ begin
  revoke execute on function respaldo_mes(date, date), registrar_respaldo(date), respaldo_pendiente(), puede_respaldar() from anon;
end $$;

-- >>>>>>>>>> migrations/0047_costos.sql
-- 0047: Costos por actividad (aves, cerdos, ganado bovino, borregos, arándanos, agricultura). Se calcula desde lo que ya se registra:
--  * Directo: lo que cada granja carga a un área (alimento de planta, almacén, inventario inicial de sus almacenes, compras y pagos
--    con granja y área, gastos de granja) → entradas_granja().
--  * General de la granja (sin área): se reparte entre las actividades de esa granja según lo que vendió cada una en el periodo
--    (si no vendió, por partes iguales entre sus áreas).
--  * Planta (compras con destino planta): se reparte según los kg de alimento que se mandaron a cada actividad.
--  * Generales de la empresa (compras generales y pagos sin granja, con rubro): se reparten por % de ventas de cada actividad.
--  * Depreciación de la parvada y pérdida por mortalidad (aves en postura) → depreciacion_aves().
--  * Crianza: lo de las granjas de crianza (área aves) NO es costo del mes: es inversión en la pollita y se deprecia en la postura.
--    Se muestra aparte como "inversión en crianza".
-- Nómina, talleres y vehículos se agregan aquí cuando existan sus módulos. Permiso 'costos' (admin y director lo ven siempre).

alter type area_productiva add value if not exists 'agricultura';
insert into modulos (codigo, nombre, orden, grupo, activo) values ('costos', 'Costos', 60, 'Reportes', true) on conflict (codigo) do nothing;

-- Actividad de una venta (por su especie; en ventas generales, la gallina de desecho es de aves)
create or replace function actividad_venta(p_venta bigint) returns text
language sql stable security definer set search_path = public as $$
  select case v.especie when 'huevo' then 'aves' when 'cerdo' then 'cerdos' when 'ganado' then 'ganado' when 'borrego' then 'borregos'
                        when 'berries' then 'berries'
           else case when exists (select 1 from venta_renglones r join productos_venta p on p.id = r.producto_id where r.venta_id = v.id and p.es_ave)
                     then 'aves' else 'otros' end end
  from ventas v where v.id = p_venta;
$$;

-- Ventas del periodo por actividad (en pesos) y por granja y actividad (para repartir los generales de cada granja)
create or replace function ventas_actividades(p_desde date, p_hasta date)
returns table (actividad text, granja_id bigint, ingresos numeric, kg numeric, cantidad numeric)
language sql stable security definer set search_path = public as $$
  select actividad_venta(v.id), r.granja_id, sum(r.importe * coalesce(case when v.moneda = 'USD' then v.tipo_cambio end, 1)),
         sum(r.kg_netos), sum(r.cantidad)
  from ventas v join v_venta_renglones r on r.venta_id = v.id
  where v.fecha between p_desde and p_hasta and puede_ver('costos')
  group by 1, 2;
$$;

create or replace function costos_actividades(p_desde date, p_hasta date)
returns table (actividad text, tipo text, rubro text, importe numeric)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
begin
  if not puede_ver('costos') then raise exception 'No tienes permiso para ver costos'; end if;
  return query
  with base as (
    -- 1) Lo de cada granja
    select case when e.area is null then null else e.area::text end as actividad,
           case when e.area is null then 'general de granja'
                when e.area = 'aves' and exists (select 1 from parvadas p join lotes l on l.id = p.lote_id
                                                 where p.granja_crianza_id = g.id and l.fecha_inicio <= e.fecha
                                                   and coalesce(p.fecha_traslado - 1, current_date) >= e.fecha) then 'inversión en crianza'
                else 'directo' end as tipo,
           coalesce(e.rubro, 'otros') as rubro, e.importe, g.id as granja_id
    from granjas g, lateral entradas_granja(g.id, p_desde, p_hasta) e
    where g.activa and e.carga_costo and coalesce(e.importe, 0) <> 0
    union all
    -- 2) Planta (compras con destino planta)
    select null, 'planta', coalesce(r.rubro, 'otros'), r.importe * (1 - c.descuento_pct / 100) * coalesce(c.tipo_cambio, 1), null
    from compras c join compra_renglones r on r.compra_id = c.id where c.destino = 'planta' and c.fecha between p_desde and p_hasta
    union all
    -- 3) Generales de la empresa: compras generales y pagos sin granja con rubro (lo no aplicado a compras)
    select null, 'generales empresa', coalesce(r.rubro, 'otros'), r.importe * (1 - c.descuento_pct / 100) * coalesce(c.tipo_cambio, 1), null
    from compras c join compra_renglones r on r.compra_id = c.id where c.destino = 'general' and c.fecha between p_desde and p_hasta
    union all
    select null, 'generales empresa', ce.rubro, x.monto - coalesce((select sum(a.monto) from egreso_aplicaciones a where a.egreso_id = x.id), 0), null
    from egresos x join categorias_egreso ce on ce.id = x.categoria_egreso_id
    where x.granja_id is null and ce.rubro is not null and x.fecha between p_desde and p_hasta
      and x.monto - coalesce((select sum(a.monto) from egreso_aplicaciones a where a.egreso_id = x.id), 0) > 0
    union all
    -- 4) Depreciación de parvadas en postura y pérdida por mortalidad
    select 'aves', 'depreciación', x.r, x.imp, x.granja_id
    from depreciacion_aves(p_desde, p_hasta) d,
         lateral (values ('depreciación de parvada', d.depreciacion, d.granja_id), ('pérdida por mortalidad', d.perdida_mortalidad, d.granja_id)) x(r, imp, granja_id)
    where coalesce(x.imp, 0) <> 0
  ),
  vg as (select v.granja_id, v.actividad, sum(v.ingresos) as ing from ventas_actividades(p_desde, p_hasta) v
         where v.actividad <> 'otros' group by 1, 2),
  partes_granja as (select x.granja_id, x.actividad, x.ing / nullif(sum(x.ing) over (partition by x.granja_id), 0) as f from vg x),
  con_ventas as (select distinct z.granja_id from partes_granja z where z.f is not null),
  areas_granja as (select ga.granja_id, ga.area::text as actividad, 1.0 / count(*) over (partition by ga.granja_id) as f
                   from (select distinct granja_id, area from granja_areas) ga),
  partes_g as (select granja_id, actividad, f from partes_granja where f is not null
               union all select a.granja_id, a.actividad, a.f from areas_granja a where a.granja_id not in (select granja_id from con_ventas)),
  alimento as (select o.area::text as actividad, sum(o.kg_producidos) as kg from v_ordenes o
               where o.fecha between p_desde and p_hasta and o.area is not null group by 1),
  partes_planta as (select a.actividad, a.kg / nullif(sum(a.kg) over (), 0) as f from alimento a),
  ventas_tot as (select v.actividad, sum(v.ingresos) as ing from ventas_actividades(p_desde, p_hasta) v where v.actividad <> 'otros' group by 1),
  partes_empresa as (select v.actividad, v.ing / nullif(sum(v.ing) over (), 0) as f from ventas_tot v)
  select b.actividad, b.tipo, b.rubro, round(sum(b.importe), 2) from base b where b.actividad is not null group by 1, 2, 3
  union all
  select coalesce(pg.actividad, 'sin repartir'), 'general de granja', b.rubro, round(sum(b.importe * coalesce(pg.f, 1)), 2)
  from base b left join partes_g pg on pg.granja_id = b.granja_id where b.tipo = 'general de granja' group by 1, 2, 3
  union all
  select coalesce(pp.actividad, 'sin repartir'), 'planta', b.rubro, round(sum(b.importe * coalesce(pp.f, 1)), 2)
  from base b left join partes_planta pp on pp.f is not null where b.tipo = 'planta' group by 1, 2, 3
  union all
  select coalesce(pe.actividad, 'sin repartir'), 'generales empresa', b.rubro, round(sum(b.importe * coalesce(pe.f, 1)), 2)
  from base b left join partes_empresa pe on pe.f is not null where b.tipo = 'generales empresa' group by 1, 2, 3;
end $$;

-- Producción del periodo por actividad (por ahora aves: kg de huevo y piezas)
create or replace function produccion_actividades(p_desde date, p_hasta date)
returns table (actividad text, unidad text, cantidad numeric)
language sql stable security definer set search_path = public as $$
  select 'aves', 'kg de huevo', coalesce(sum(d.kg_huevo), 0) from v_aves_granja_dia d where d.fecha between p_desde and p_hasta and puede_ver('costos')
  union all
  select 'aves', 'piezas de huevo', coalesce(sum(d.huevos), 0) from v_aves_granja_dia d where d.fecha between p_desde and p_hasta and puede_ver('costos');
$$;

do $$ begin
  revoke execute on function costos_actividades(date, date), ventas_actividades(date, date), produccion_actividades(date, date), actividad_venta(bigint) from anon;
end $$;

-- >>>>>>>>>> migrations/0048_costos_por_granja.sql
-- 0048: Costos por granja dentro de cada actividad (como los formatos de costos: una columna por granja).
--  * costos_detalle(desde, hasta) → (actividad, granja_id, granja, tipo, rubro, importe). Mismos repartos que 0047, ahora hasta la granja:
--    directo y depreciación: de su granja; general de granja: entre las actividades de esa granja por sus ventas (o partes iguales);
--    planta: por kg de alimento de cada granja y área (como el "% kg alimento" del formato de huevo);
--    generales empresa: por ventas de cada granja y actividad.
--  * costos_actividades() queda como la suma de costos_detalle().
--  * produccion_granjas(desde, hasta): kg y piezas de huevo por granja.

create or replace function costos_detalle(p_desde date, p_hasta date)
returns table (actividad text, granja_id bigint, granja text, tipo text, rubro text, importe numeric)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
begin
  if not puede_ver('costos') then raise exception 'No tienes permiso para ver costos'; end if;
  return query
  with base as (
    select case when e.area is null then null else e.area::text end as actividad,
           case when e.area is null then 'general de granja'
                when e.area = 'aves' and exists (select 1 from parvadas p join lotes l on l.id = p.lote_id
                                                 where p.granja_crianza_id = g.id and l.fecha_inicio <= e.fecha
                                                   and coalesce(p.fecha_traslado - 1, current_date) >= e.fecha) then 'inversión en crianza'
                else 'directo' end as tipo,
           coalesce(e.rubro, 'otros') as rubro, e.importe, g.id as granja_id
    from granjas g, lateral entradas_granja(g.id, p_desde, p_hasta) e
    where g.activa and e.carga_costo and coalesce(e.importe, 0) <> 0
    union all
    select null, 'planta', coalesce(r.rubro, 'otros'), r.importe * (1 - c.descuento_pct / 100) * coalesce(c.tipo_cambio, 1), null
    from compras c join compra_renglones r on r.compra_id = c.id where c.destino = 'planta' and c.fecha between p_desde and p_hasta
    union all
    select null, 'generales empresa', coalesce(r.rubro, 'otros'), r.importe * (1 - c.descuento_pct / 100) * coalesce(c.tipo_cambio, 1), null
    from compras c join compra_renglones r on r.compra_id = c.id where c.destino = 'general' and c.fecha between p_desde and p_hasta
    union all
    select null, 'generales empresa', ce.rubro, x.monto - coalesce((select sum(a.monto) from egreso_aplicaciones a where a.egreso_id = x.id), 0), null
    from egresos x join categorias_egreso ce on ce.id = x.categoria_egreso_id
    where x.granja_id is null and ce.rubro is not null and x.fecha between p_desde and p_hasta
      and x.monto - coalesce((select sum(a.monto) from egreso_aplicaciones a where a.egreso_id = x.id), 0) > 0
    union all
    select 'aves', 'depreciación', x.r, x.imp, x.g
    from depreciacion_aves(p_desde, p_hasta) d,
         lateral (values ('depreciación de parvada', d.depreciacion, d.granja_id), ('pérdida por mortalidad', d.perdida_mortalidad, d.granja_id)) x(r, imp, g)
    where coalesce(x.imp, 0) <> 0
  ),
  vga as (select v.granja_id, v.actividad, sum(v.ingresos) as ing from ventas_actividades(p_desde, p_hasta) v where v.actividad <> 'otros' group by 1, 2),
  partes_granja as (select x.granja_id, x.actividad, x.ing / nullif(sum(x.ing) over (partition by x.granja_id), 0) as f from vga x where x.granja_id is not null),
  con_ventas as (select distinct z.granja_id from partes_granja z where z.f is not null),
  areas_granja as (select ga.granja_id, ga.area::text as actividad, 1.0 / count(*) over (partition by ga.granja_id) as f
                   from (select distinct granja_id, area from granja_areas) ga),
  partes_g as (select granja_id, actividad, f from partes_granja where f is not null
               union all select a.granja_id, a.actividad, a.f from areas_granja a where a.granja_id not in (select granja_id from con_ventas)),
  alimento as (select o.granja_id, o.area::text as actividad, sum(o.kg_producidos) as kg from v_ordenes o
               where o.fecha between p_desde and p_hasta and o.area is not null group by 1, 2),
  partes_planta as (select a.granja_id, a.actividad, a.kg / nullif(sum(a.kg) over (), 0) as f from alimento a),
  partes_empresa as (select v.granja_id, v.actividad, v.ing / nullif(sum(v.ing) over (), 0) as f from vga v),
  todo as (
    select b.actividad, b.granja_id, b.tipo, b.rubro, b.importe from base b where b.actividad is not null
    union all
    select coalesce(pg.actividad, 'sin repartir'), b.granja_id, 'general de granja', b.rubro, b.importe * coalesce(pg.f, 1)
    from base b left join partes_g pg on pg.granja_id = b.granja_id where b.tipo = 'general de granja'
    union all
    select coalesce(pp.actividad, 'sin repartir'), pp.granja_id, 'planta', b.rubro, b.importe * coalesce(pp.f, 1)
    from base b left join partes_planta pp on pp.f is not null where b.tipo = 'planta'
    union all
    select coalesce(pe.actividad, 'sin repartir'), pe.granja_id, 'generales empresa', b.rubro, b.importe * coalesce(pe.f, 1)
    from base b left join partes_empresa pe on pe.f is not null where b.tipo = 'generales empresa'
  )
  select t.actividad, t.granja_id, g.nombre, t.tipo, t.rubro, round(sum(t.importe), 2)
  from todo t left join granjas g on g.id = t.granja_id
  group by 1, 2, 3, 4, 5 having round(sum(t.importe), 2) <> 0;
end $$;

create or replace function costos_actividades(p_desde date, p_hasta date)
returns table (actividad text, tipo text, rubro text, importe numeric)
language sql stable security definer set search_path = public as $$
  select d.actividad, d.tipo, d.rubro, sum(d.importe) from costos_detalle(p_desde, p_hasta) d group by 1, 2, 3;
$$;

create or replace function produccion_granjas(p_desde date, p_hasta date)
returns table (actividad text, granja_id bigint, unidad text, cantidad numeric)
language sql stable security definer set search_path = public as $$
  select 'aves', d.granja_id, x.u, sum(x.c)
  from v_aves_granja_dia d, lateral (values ('kg de huevo', d.kg_huevo::numeric), ('piezas de huevo', d.huevos::numeric)) x(u, c)
  where d.fecha between p_desde and p_hasta and puede_ver('costos')
  group by 1, 2, 3;
$$;

do $$ begin
  revoke execute on function costos_detalle(date, date), produccion_granjas(date, date) from anon;
end $$;

-- >>>>>>>>>> migrations/0049_cerdos_sitio1.sql
-- 0049: Cerdos sitio 1 — resumen semanal de productividad y costo por lechón destetado (formato "Costo de Producción" Nutrix).
--  * Módulo 'cerdos' activo (grupo Cerdos). Escritura por guardar_cerdos_semana() (permiso 'cerdos' + granja permitida).
--  * cerdos_semana: una fila por granja y semana (fecha = cierre de la semana): hembras, partos, nacidos vivos/muertos/momias,
--    destetados, kg al destete, edad al destete, muertes de lechón en maternidad, hembras de desecho.
--  * formulas.sitio_cerdos: 'sitio 1' (gestación, lactancia, reemplazos, preiniciadores/churro) o 'sitio 2-3' (iniciador en adelante).
--    El administrador lo puede cambiar en la fórmula.
--  * calidades_venta.desecho_sitio1: ventas de cerdo de esas calidades (hembras de desecho, lechonas de 2ª) se RESTAN al costo de sitio 1.
--  * costo_sitio1(desde, hasta) → json por granja: costo de sitio 1 por rubro y tipo, alimento por etapa, ventas de desecho y productividad.
--    Reparto en granjas con sitio 1 y sitio 2-3 (Durazno, La Red, Palenque): alimento por la fórmula de cada orden; lo demás de cerdos
--    de la granja (almacén, compras, generales repartidos) en proporción a los kg de alimento de cada sitio. Sin alimento en el
--    periodo: todo a sitio 1 si la granja solo tiene casetas de sitio 1, si no queda "sin repartir entre sitios".

update modulos set activo = true, grupo = 'Cerdos', orden = 32, nombre = 'Cerdos (sitio 1: productividad semanal)' where codigo = 'cerdos';
insert into modulos (codigo, nombre, orden, activo, grupo)
select 'cerdos', 'Cerdos (sitio 1: productividad semanal)', 32, true, 'Cerdos' where not exists (select 1 from modulos where codigo = 'cerdos');

alter table formulas add column if not exists sitio_cerdos text check (sitio_cerdos in ('sitio 1', 'sitio 2-3'));
update formulas set sitio_cerdos = case
    when lower(coalesce(etapa, '') || ' ' || nombre) ~ '(gestaci|lactanc|reemplazo|preinic|churro|power feed)' then 'sitio 1'
    else 'sitio 2-3' end
where especie = 'cerdos' and sitio_cerdos is null;

alter table calidades_venta add column if not exists desecho_sitio1 boolean not null default false;

create table if not exists cerdos_semana (
  id bigint generated always as identity primary key,
  granja_id bigint not null references granjas(id),
  fecha date not null,                      -- cierre de la semana
  hembras int,                              -- inventario de hembras al cierre (incluye primerizas servidas)
  partos int,
  nacidos_vivos int,
  nacidos_muertos int,
  momias int,
  muertes_lactancia int,                    -- lechones muertos en maternidad
  destetados int,
  kg_destetados numeric(12,2),              -- peso total de lo destetado
  edad_destete numeric(5,1),                -- días promedio
  hembras_desecho int,
  servicios int,
  notas text,
  capturado_por uuid references auth.users(id) default auth.uid(),
  capturado_en timestamptz not null default now(),
  modificado_en timestamptz,
  unique (granja_id, fecha)
);
select aplicar_seguridad('cerdos_semana', 'cerdos');
drop policy if exists leer on cerdos_semana;
create policy leer on cerdos_semana for select to authenticated using (puede_ver('cerdos') or puede_ver('costos'));

create or replace function guardar_cerdos_semana(p jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint; v_granja bigint := nullif(p->>'granja_id', '')::bigint; v_fecha date := nullif(p->>'fecha', '')::date;
  n jsonb := '{}'; k text;
begin
  if v_granja is null or v_fecha is null then raise exception 'Falta la granja o la fecha'; end if;
  if not (puede_capturar('cerdos') and granja_permitida(v_granja)) then raise exception 'No tienes permiso para capturar cerdos en esta granja'; end if;
  if v_fecha > current_date then raise exception 'La fecha no puede ser futura'; end if;
  foreach k in array array['hembras', 'partos', 'nacidos_vivos', 'nacidos_muertos', 'momias', 'muertes_lactancia', 'destetados', 'hembras_desecho', 'servicios'] loop
    if nullif(p->>k, '') is not null and (p->>k)::numeric < 0 then raise exception 'No se permiten números negativos'; end if;
  end loop;
  if nullif(p->>'kg_destetados', '') is not null and nullif(p->>'destetados', '') is null then raise exception 'Captura cuántos lechones se destetaron'; end if;
  if nullif(p->>'destetados', '')::int > 0 and nullif(p->>'kg_destetados', '') is not null
     and (p->>'kg_destetados')::numeric / (p->>'destetados')::int not between 2 and 15 then
    raise exception 'El peso promedio al destete (%) no es lógico: revisa los kg', round((p->>'kg_destetados')::numeric / (p->>'destetados')::int, 2);
  end if;
  insert into cerdos_semana (granja_id, fecha, hembras, partos, nacidos_vivos, nacidos_muertos, momias, muertes_lactancia, destetados,
                             kg_destetados, edad_destete, hembras_desecho, servicios, notas)
  values (v_granja, v_fecha, nullif(p->>'hembras', '')::int, nullif(p->>'partos', '')::int, nullif(p->>'nacidos_vivos', '')::int,
          nullif(p->>'nacidos_muertos', '')::int, nullif(p->>'momias', '')::int, nullif(p->>'muertes_lactancia', '')::int,
          nullif(p->>'destetados', '')::int, nullif(p->>'kg_destetados', '')::numeric, nullif(p->>'edad_destete', '')::numeric,
          nullif(p->>'hembras_desecho', '')::int, nullif(p->>'servicios', '')::int, nullif(p->>'notas', ''))
  on conflict (granja_id, fecha) do update set hembras = excluded.hembras, partos = excluded.partos, nacidos_vivos = excluded.nacidos_vivos,
    nacidos_muertos = excluded.nacidos_muertos, momias = excluded.momias, muertes_lactancia = excluded.muertes_lactancia,
    destetados = excluded.destetados, kg_destetados = excluded.kg_destetados, edad_destete = excluded.edad_destete,
    hembras_desecho = excluded.hembras_desecho, servicios = excluded.servicios, notas = excluded.notas, modificado_en = now()
  returning id into v_id;
  return v_id;
end $$;

create or replace function eliminar_cerdos_semana(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare v cerdos_semana;
begin
  select * into v from cerdos_semana where id = p_id;
  if v.id is null then raise exception 'No existe ese registro'; end if;
  if not (puede_capturar('cerdos') and granja_permitida(v.granja_id)) then raise exception 'No tienes permiso'; end if;
  delete from cerdos_semana where id = p_id;
end $$;

create or replace function fijar_sitio_formula(p_formula bigint, p_sitio text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not es_admin() then raise exception 'Solo el administrador cambia el sitio de una fórmula'; end if;
  if p_sitio is not null and p_sitio not in ('sitio 1', 'sitio 2-3') then raise exception 'Sitio no válido'; end if;
  update formulas set sitio_cerdos = p_sitio where id = p_formula and especie = 'cerdos';
end $$;

create or replace function fijar_desecho_sitio1(p_especie text, p_nombre text, p_valor boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not es_admin() then raise exception 'Solo el administrador cambia esta opción'; end if;
  update calidades_venta set desecho_sitio1 = coalesce(p_valor, false) where especie = p_especie and nombre = p_nombre;
end $$;

-- Granjas con sitio 1: tienen casetas de maternidad/gestación o capturas semanales.
create or replace function granjas_sitio1() returns table (granja_id bigint, granja text, solo_sitio1 boolean)
language sql stable security definer set search_path = public as $$
  select g.id, g.nombre,
         not exists (select 1 from casetas c where c.granja_id = g.id and c.area = 'cerdos' and c.activa
                     and coalesce(c.uso, '') !~* '(maternidad|gestaci|reemplazo)')
  from granjas g
  where g.activa and (exists (select 1 from casetas c where c.granja_id = g.id and c.area = 'cerdos' and c.uso ~* '(maternidad|gestaci)')
                      or exists (select 1 from cerdos_semana s where s.granja_id = g.id))
  order by g.nombre;
$$;

create or replace function costo_sitio1(p_desde date, p_hasta date) returns json
language plpgsql stable security definer set search_path = public as $$
declare r record; v_out jsonb := '[]'; v_costos jsonb; v_alim jsonb; v_prod jsonb; v_desecho jsonb;
  kg_s1 numeric; kg_tot numeric; imp_s1 numeric; imp_tot numeric; f numeric;
begin
  if not (puede_ver('costos') or puede_ver('cerdos')) then raise exception 'No tienes permiso para ver costos'; end if;
  for r in select * from granjas_sitio1() loop
    -- alimento de cerdos que recibió la granja, por fórmula
    select coalesce(sum(o.kg_producidos) filter (where coalesce(fo.sitio_cerdos, 'sitio 2-3') = 'sitio 1'), 0), coalesce(sum(o.kg_producidos), 0),
           coalesce(sum(o.costo_mp) filter (where coalesce(fo.sitio_cerdos, 'sitio 2-3') = 'sitio 1'), 0), coalesce(sum(o.costo_mp), 0),
           coalesce(jsonb_agg(jsonb_build_object('etapa', coalesce(fo.etapa, fo.nombre), 'formula', fo.nombre, 'kg', o.kg_producidos, 'importe', o.costo_mp))
                    filter (where coalesce(fo.sitio_cerdos, 'sitio 2-3') = 'sitio 1'), '[]')
      into kg_s1, kg_tot, imp_s1, imp_tot, v_alim
    from v_ordenes o join formulas fo on fo.id = o.formula_id
    where o.granja_id = r.granja_id and o.area = 'cerdos' and o.fecha between p_desde and p_hasta;
    f := case when kg_tot > 0 then kg_s1 / kg_tot when r.solo_sitio1 then 1 else null end;

    -- costos de cerdos de la granja (todos los tipos) menos el alimento de órdenes, repartidos por f; más el alimento de sitio 1
    select coalesce(jsonb_agg(jsonb_build_object('tipo', x.tipo, 'rubro', x.rubro, 'importe', x.importe)), '[]') into v_costos
    from (
      select d.tipo, d.rubro,
             round(case when d.tipo = 'directo' and d.rubro = 'alimento'
                        then imp_s1 + greatest(sum(d.importe) - imp_tot, 0) * coalesce(f, 1)
                        else sum(d.importe) * coalesce(f, 1) end, 2) as importe
      from costos_detalle(p_desde, p_hasta) d
      where d.actividad = 'cerdos' and d.granja_id = r.granja_id
      group by d.tipo, d.rubro
    ) x where x.importe <> 0;
    if imp_s1 > 0 and not exists (select 1 from jsonb_array_elements(v_costos) e where e->>'tipo' = 'directo' and e->>'rubro' = 'alimento') then
      v_costos := v_costos || jsonb_build_array(jsonb_build_object('tipo', 'directo', 'rubro', 'alimento', 'importe', imp_s1));
    end if;

    select jsonb_build_object('semanas', count(*), 'hembras', round(avg(hembras), 0), 'partos', sum(partos), 'nacidos_vivos', sum(nacidos_vivos),
             'nacidos_muertos', sum(nacidos_muertos), 'momias', sum(momias), 'muertes_lactancia', sum(muertes_lactancia),
             'destetados', sum(destetados), 'kg_destetados', sum(kg_destetados),
             'edad_destete', round(sum(edad_destete * destetados) / nullif(sum(destetados) filter (where edad_destete is not null), 0), 1),
             'hembras_desecho', sum(hembras_desecho), 'servicios', sum(servicios))
      into v_prod from cerdos_semana where granja_id = r.granja_id and fecha between p_desde and p_hasta;

    select jsonb_build_object('importe', coalesce(round(sum(vr.importe * coalesce(case when v.moneda = 'USD' then v.tipo_cambio end, 1)), 2), 0),
             'cabezas', coalesce(sum(vr.cantidad), 0), 'kg', coalesce(sum(vr.kg_netos), 0))
      into v_desecho
    from ventas v join v_venta_renglones vr on vr.venta_id = v.id
    join calidades_venta cv on cv.especie = 'cerdo' and cv.nombre = vr.calidad and cv.desecho_sitio1
    where vr.granja_id = r.granja_id and v.fecha between p_desde and p_hasta;

    v_out := v_out || jsonb_build_array(jsonb_build_object('granja_id', r.granja_id, 'granja', r.granja, 'solo_sitio1', r.solo_sitio1,
      'fraccion', f, 'kg_alimento_s1', kg_s1, 'kg_alimento_cerdos', kg_tot, 'costos', v_costos, 'alimento', v_alim,
      'produccion', v_prod, 'desecho', v_desecho));
  end loop;
  return v_out::json;
end $$;

-- Respaldo mensual con la hoja de cerdos.
create or replace function respaldo_mes(p_desde date, p_hasta date) returns json
language plpgsql stable security definer set search_path = public as $$
declare v json;
begin
  if not puede_respaldar() then raise exception 'Solo el administrador o el director descargan respaldos'; end if;
  select json_build_object(
    'Ventas',              (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_ventas x where x.fecha between p_desde and p_hasta),
    'Renglones de venta',  (select coalesce(json_agg(x order by x.venta_id, x.id), '[]') from v_venta_renglones x
                             where x.venta_id in (select id from ventas where fecha between p_desde and p_hasta)),
    'Facturas de venta',   (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_facturas_venta x where x.fecha between p_desde and p_hasta),
    'Cobranza',            (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_pagos x where x.fecha between p_desde and p_hasta),
    'Saldos de clientes',  (select coalesce(json_agg(x), '[]') from v_saldos_clientes x),
    'Compras',             (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_compras x where x.fecha between p_desde and p_hasta),
    'Renglones de compra', (select coalesce(json_agg(x order by x.compra_id, x.id), '[]') from (
                              select r.compra_id, c.fecha, p.nombre as proveedor, r.concepto, r.rubro, r.cantidad, r.unidad, r.piezas_por_unidad,
                                     r.precio, r.lleva_iva, r.importe, r.iva, r.cantidad_recibida, r.id
                              from compra_renglones r join compras c on c.id = r.compra_id join proveedores p on p.id = c.proveedor_id
                              where c.fecha between p_desde and p_hasta) x),
    'Facturas de compra',  (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from (
                              select f.id, f.fecha, f.proveedor, f.razon_social, f.serie, f.folio, f.uuid, f.moneda, f.subtotal, f.iva, f.total,
                                     f.pagado, f.compra_id, f.contrato_id, f.xml_ruta, f.pdf_ruta
                              from v_facturas_proveedor f where f.fecha between p_desde and p_hasta) x),
    'Pagos y egresos',     (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_egresos x where x.fecha between p_desde and p_hasta),
    'Pagos aplicados',     (select coalesce(json_agg(x order by x.egreso_id, x.id), '[]') from (
                              select a.id, a.egreso_id, e.fecha, a.compra_id, a.llegada_id, a.contrato_id, a.factura_id, a.monto, a.descuento
                              from egreso_aplicaciones a join egresos e on e.id = a.egreso_id where e.fecha between p_desde and p_hasta) x),
    'Contratos proveedor', (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_contratos_proveedor x),
    'Bancos movimientos',  (select coalesce(json_agg(x), '[]') from (
                              select c.nombre as cuenta, c.banco, c.numero, c.clabe, c.moneda, m.*
                              from cuentas_bancarias c, lateral movimientos_cuenta(c.id, p_desde, p_hasta) m order by c.nombre) x),
    'Bancos saldos',       (select coalesce(json_agg(x), '[]') from saldos_cuentas() x),
    'Traspasos',           (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from (
                              select t.id, t.fecha, o.nombre as de_cuenta, d.nombre as a_cuenta, t.monto, t.monto_destino, t.notas
                              from traspasos t join cuentas_bancarias o on o.id = t.cuenta_origen_id join cuentas_bancarias d on d.id = t.cuenta_destino_id
                              where t.fecha between p_desde and p_hasta) x),
    'Aves diario',         (select coalesce(json_agg(x order by x.fecha, x.granja_id), '[]') from v_aves_diario x where x.fecha between p_desde and p_hasta),
    'Aves por granja',     (select coalesce(json_agg(x order by x.fecha, x.granja_id), '[]') from v_aves_granja_dia x where x.fecha between p_desde and p_hasta),
    'Aves movimientos',    (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_aves_movimientos x where x.fecha between p_desde and p_hasta),
    'Parvadas',            (select coalesce(json_agg(x), '[]') from v_parvadas x),
    'Bodega de huevo',     (select coalesce(json_agg(x order by x.fecha, x.granja), '[]') from (
                              select b.fecha, g.nombre as granja, b.calidad, b.piezas, b.notas from bodega_huevo_conteos b join granjas g on g.id = b.granja_id
                              where b.fecha between p_desde and p_hasta) x),
    'Tolvas',              (select coalesce(json_agg(x order by x.fecha), '[]') from (
                              select l.fecha, g.nombre as granja, c.nombre as caseta, t.nombre as tolva, l.pct, l.kg
                              from lecturas_tolvas l join granjas g on g.id = l.granja_id left join casetas c on c.id = l.caseta_id
                              left join tolvas t on t.id = l.tolva_id where l.fecha between p_desde and p_hasta) x),
    'Gastos de granja',    (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_gastos_granja x where x.fecha between p_desde and p_hasta),
    'Cerdos semanal',      (select coalesce(json_agg(x order by x.fecha, x.granja), '[]') from (
                              select s.fecha, g.nombre as granja, s.hembras, s.partos, s.nacidos_vivos, s.nacidos_muertos, s.momias, s.muertes_lactancia,
                                     s.destetados, s.kg_destetados, s.edad_destete, s.hembras_desecho, s.servicios, s.notas
                              from cerdos_semana s join granjas g on g.id = s.granja_id where s.fecha between p_desde and p_hasta) x),
    'Almacén movimientos', (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_kardex_alm x where x.fecha between p_desde and p_hasta),
    'Almacén entradas',    (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_entradas_alm x where x.fecha between p_desde and p_hasta),
    'Almacén salidas',     (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_salidas_alm x where x.fecha between p_desde and p_hasta),
    'Almacén pedidos',     (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_pedidos_alm x where x.fecha between p_desde and p_hasta),
    'Almacén conteos',     (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_conteos_alm x where x.fecha between p_desde and p_hasta),
    'Cargos a granjas',    (select coalesce(json_agg(x order by x.fecha), '[]') from v_cargos_alm x where x.fecha between p_desde and p_hasta),
    'Almacén existencias', (select coalesce(json_agg(x order by x.almacen, x.articulo), '[]') from v_existencias_alm x where x.existencia <> 0),
    'Planta llegadas',     (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_llegadas x where x.fecha between p_desde and p_hasta),
    'Planta órdenes',      (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_ordenes x where x.fecha between p_desde and p_hasta),
    'Planta salidas',      (select coalesce(json_agg(x order by x.fecha, x.salida_id), '[]') from v_salidas x where x.fecha between p_desde and p_hasta),
    'Planta conteos',      (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_conteos x where x.fecha between p_desde and p_hasta),
    'Planta existencias',  (select coalesce(json_agg(x order by x.nombre), '[]') from v_existencias_mp x),
    'Proveedores',         (select coalesce(json_agg(x order by x.nombre), '[]') from (select id, nombre, rfc, giro, telefono, activo from proveedores) x),
    'Clientes',            (select coalesce(json_agg(x order by x.nombre), '[]') from (select * from clientes) x),
    'Artículos',           (select coalesce(json_agg(x order by x.nombre), '[]') from (
                              select id, codigo, nombre, unidad, categoria, presentacion, piezas_por_paquete, minimo, revisado, activo from articulos) x),
    'Productos de compra', (select coalesce(json_agg(x order by x.nombre), '[]') from (
                              select id, codigo, nombre, unidad, rubro, revisado, activo from productos_compra) x),
    'Cuentas',             (select coalesce(json_agg(x order by x.nombre), '[]') from (
                              select c.id, c.nombre, c.tipo, c.banco, c.numero, c.clabe, e.nombre as razon_social, c.moneda, c.saldo_inicial, c.fecha_saldo, c.activa
                              from cuentas_bancarias c left join empresas_factura e on e.id = c.empresa_factura_id) x)
  ) into v;
  return v;
end $$;

do $$ begin
  revoke execute on function costo_sitio1(date, date), granjas_sitio1(), guardar_cerdos_semana(jsonb), eliminar_cerdos_semana(bigint),
    fijar_sitio_formula(bigint, text), fijar_desecho_sitio1(text, text, boolean) from anon;
end $$;

-- >>>>>>>>>> migrations/0050_quitar_cerdos.sql
-- 0050: Quita lo de cerdos sitio 1 (0049). Se rehará más completo cuando empiece el módulo de cerdos.
-- Repetible: si la 0049 no se corrió, no pasa nada.

drop function if exists costo_sitio1(date, date);
drop function if exists granjas_sitio1();
drop function if exists guardar_cerdos_semana(jsonb);
drop function if exists eliminar_cerdos_semana(bigint);
drop function if exists fijar_sitio_formula(bigint, text);
drop function if exists fijar_desecho_sitio1(text, text, boolean);
drop table if exists cerdos_semana;
alter table formulas drop column if exists sitio_cerdos;
alter table calidades_venta drop column if exists desecho_sitio1;
update modulos set nombre = 'Cerdos', grupo = 'Próximamente', orden = 53 where codigo = 'cerdos';

-- Respaldo mensual otra vez sin la hoja de cerdos (como en 0046).
create or replace function respaldo_mes(p_desde date, p_hasta date) returns json
language plpgsql stable security definer set search_path = public as $$
declare v json;
begin
  if not puede_respaldar() then raise exception 'Solo el administrador o el director descargan respaldos'; end if;
  select json_build_object(
    'Ventas',              (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_ventas x where x.fecha between p_desde and p_hasta),
    'Renglones de venta',  (select coalesce(json_agg(x order by x.venta_id, x.id), '[]') from v_venta_renglones x
                             where x.venta_id in (select id from ventas where fecha between p_desde and p_hasta)),
    'Facturas de venta',   (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_facturas_venta x where x.fecha between p_desde and p_hasta),
    'Cobranza',            (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_pagos x where x.fecha between p_desde and p_hasta),
    'Saldos de clientes',  (select coalesce(json_agg(x), '[]') from v_saldos_clientes x),
    'Compras',             (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_compras x where x.fecha between p_desde and p_hasta),
    'Renglones de compra', (select coalesce(json_agg(x order by x.compra_id, x.id), '[]') from (
                              select r.compra_id, c.fecha, p.nombre as proveedor, r.concepto, r.rubro, r.cantidad, r.unidad, r.piezas_por_unidad,
                                     r.precio, r.lleva_iva, r.importe, r.iva, r.cantidad_recibida, r.id
                              from compra_renglones r join compras c on c.id = r.compra_id join proveedores p on p.id = c.proveedor_id
                              where c.fecha between p_desde and p_hasta) x),
    'Facturas de compra',  (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from (
                              select f.id, f.fecha, f.proveedor, f.razon_social, f.serie, f.folio, f.uuid, f.moneda, f.subtotal, f.iva, f.total,
                                     f.pagado, f.compra_id, f.contrato_id, f.xml_ruta, f.pdf_ruta
                              from v_facturas_proveedor f where f.fecha between p_desde and p_hasta) x),
    'Pagos y egresos',     (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_egresos x where x.fecha between p_desde and p_hasta),
    'Pagos aplicados',     (select coalesce(json_agg(x order by x.egreso_id, x.id), '[]') from (
                              select a.id, a.egreso_id, e.fecha, a.compra_id, a.llegada_id, a.contrato_id, a.factura_id, a.monto, a.descuento
                              from egreso_aplicaciones a join egresos e on e.id = a.egreso_id where e.fecha between p_desde and p_hasta) x),
    'Contratos proveedor', (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_contratos_proveedor x),
    'Bancos movimientos',  (select coalesce(json_agg(x), '[]') from (
                              select c.nombre as cuenta, c.banco, c.numero, c.clabe, c.moneda, m.*
                              from cuentas_bancarias c, lateral movimientos_cuenta(c.id, p_desde, p_hasta) m order by c.nombre) x),
    'Bancos saldos',       (select coalesce(json_agg(x), '[]') from saldos_cuentas() x),
    'Traspasos',           (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from (
                              select t.id, t.fecha, o.nombre as de_cuenta, d.nombre as a_cuenta, t.monto, t.monto_destino, t.notas
                              from traspasos t join cuentas_bancarias o on o.id = t.cuenta_origen_id join cuentas_bancarias d on d.id = t.cuenta_destino_id
                              where t.fecha between p_desde and p_hasta) x),
    'Aves diario',         (select coalesce(json_agg(x order by x.fecha, x.granja_id), '[]') from v_aves_diario x where x.fecha between p_desde and p_hasta),
    'Aves por granja',     (select coalesce(json_agg(x order by x.fecha, x.granja_id), '[]') from v_aves_granja_dia x where x.fecha between p_desde and p_hasta),
    'Aves movimientos',    (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_aves_movimientos x where x.fecha between p_desde and p_hasta),
    'Parvadas',            (select coalesce(json_agg(x), '[]') from v_parvadas x),
    'Bodega de huevo',     (select coalesce(json_agg(x order by x.fecha, x.granja), '[]') from (
                              select b.fecha, g.nombre as granja, b.calidad, b.piezas, b.notas from bodega_huevo_conteos b join granjas g on g.id = b.granja_id
                              where b.fecha between p_desde and p_hasta) x),
    'Tolvas',              (select coalesce(json_agg(x order by x.fecha), '[]') from (
                              select l.fecha, g.nombre as granja, c.nombre as caseta, t.nombre as tolva, l.pct, l.kg
                              from lecturas_tolvas l join granjas g on g.id = l.granja_id left join casetas c on c.id = l.caseta_id
                              left join tolvas t on t.id = l.tolva_id where l.fecha between p_desde and p_hasta) x),
    'Gastos de granja',    (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_gastos_granja x where x.fecha between p_desde and p_hasta),
    'Almacén movimientos', (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_kardex_alm x where x.fecha between p_desde and p_hasta),
    'Almacén entradas',    (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_entradas_alm x where x.fecha between p_desde and p_hasta),
    'Almacén salidas',     (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_salidas_alm x where x.fecha between p_desde and p_hasta),
    'Almacén pedidos',     (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_pedidos_alm x where x.fecha between p_desde and p_hasta),
    'Almacén conteos',     (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_conteos_alm x where x.fecha between p_desde and p_hasta),
    'Cargos a granjas',    (select coalesce(json_agg(x order by x.fecha), '[]') from v_cargos_alm x where x.fecha between p_desde and p_hasta),
    'Almacén existencias', (select coalesce(json_agg(x order by x.almacen, x.articulo), '[]') from v_existencias_alm x where x.existencia <> 0),
    'Planta llegadas',     (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_llegadas x where x.fecha between p_desde and p_hasta),
    'Planta órdenes',      (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_ordenes x where x.fecha between p_desde and p_hasta),
    'Planta salidas',      (select coalesce(json_agg(x order by x.fecha, x.salida_id), '[]') from v_salidas x where x.fecha between p_desde and p_hasta),
    'Planta conteos',      (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_conteos x where x.fecha between p_desde and p_hasta),
    'Planta existencias',  (select coalesce(json_agg(x order by x.nombre), '[]') from v_existencias_mp x),
    'Proveedores',         (select coalesce(json_agg(x order by x.nombre), '[]') from (select id, nombre, rfc, giro, telefono, activo from proveedores) x),
    'Clientes',            (select coalesce(json_agg(x order by x.nombre), '[]') from (select * from clientes) x),
    'Artículos',           (select coalesce(json_agg(x order by x.nombre), '[]') from (
                              select id, codigo, nombre, unidad, categoria, presentacion, piezas_por_paquete, minimo, revisado, activo from articulos) x),
    'Productos de compra', (select coalesce(json_agg(x order by x.nombre), '[]') from (
                              select id, codigo, nombre, unidad, rubro, revisado, activo from productos_compra) x),
    'Cuentas',             (select coalesce(json_agg(x order by x.nombre), '[]') from (
                              select c.id, c.nombre, c.tipo, c.banco, c.numero, c.clabe, e.nombre as razon_social, c.moneda, c.saldo_inicial, c.fecha_saldo, c.activa
                              from cuentas_bancarias c left join empresas_factura e on e.id = c.empresa_factura_id) x)
  ) into v;
  return v;
end $$;

-- >>>>>>>>>> migrations/0051_areas_oficina_taller.sql
-- 0051: Áreas nuevas para compras, pagos, almacén y nómina: oficina y taller.
-- Va sola porque un valor nuevo de un enum no se puede usar en la misma transacción en que se crea.
-- En costos, oficina y taller son gastos generales de la empresa (se reparten por % de ventas).
alter type area_productiva add value if not exists 'oficina';
alter type area_productiva add value if not exists 'taller';

-- >>>>>>>>>> migrations/0052_nomina.sql
-- 0052: Nómina semanal (permiso 'nomina'): empleados, grupos de nómina, préstamos y cálculo semanal.
--  * grupos_nomina = las hojas de la nómina (RAMARI, PALENQUE, OFICINA…): a dónde va el costo y tarifas de domingo, cargada y encerrada.
--    destino: 'granja' (granja + área; sin área = general de la granja; oficina/taller = generales de la empresa),
--             'actividad' (una actividad completa sin granja: vacunadoras de aves se reparten por kg de huevo de cada granja;
--              mezcal = agricultura con etiqueta 'mezcal'), 'planta' (por kg de alimento), 'general' (empresa, por % de ventas).
--    La etiqueta distingue el renglón en costos (nómina · mezcal). El empleado puede tener su propio destino (si no, el del grupo).
--  * Parte fiscal (tarjeta): por empleado fiscal_modo = 'global' (% global de la semana), 'pct' (su %), 'monto' (fijo) o 'nada';
--    en la semana se puede escribir la tarjeta a mano. Efectivo = neto − tarjeta (en pesos cerrados).
--  * Cálculo: percepciones = sueldo + días extra × diario + domingos/cargadas/encerradas × tarifa + otros extras;
--    deducciones = faltas × diario + abono de préstamo + infonavit + otros descuentos. Costo = percepciones − faltas.
--  * Préstamos: los abonos salen de las nóminas aplicadas (se acomodan al préstamo más viejo). Al crear la nómina se sugiere el abono.
--  * Nómina: borrador → aplicada (no se aplica con efectivo negativo); reabrir solo administrador.
--    Aplicada entra a costos (v_nomina_costos, fecha = fin de semana) y al costo de la pollita si es de la granja de crianza.

update modulos set activo = true, grupo = 'Nómina', orden = 45, nombre = 'Nómina (empleados, préstamos y nómina semanal)' where codigo = 'nomina';
insert into modulos (codigo, nombre, orden, activo, grupo)
select 'nomina', 'Nómina (empleados, préstamos y nómina semanal)', 45, true, 'Nómina' where not exists (select 1 from modulos where codigo = 'nomina');

create table if not exists nomina_config (
  id int primary key default 1 check (id = 1),
  fiscal_pct_global numeric(6,2) not null default 0 check (fiscal_pct_global between 0 and 100),
  tarifa_domingo numeric(10,2) not null default 90,
  tarifa_cargada numeric(10,2) not null default 50,
  tarifa_encerrada numeric(10,2) not null default 25,
  denominaciones int[] not null default '{200,100,50,20,10,5,1}',
  modificado_en timestamptz
);
insert into nomina_config (id) values (1) on conflict do nothing;

create table if not exists grupos_nomina (
  id bigint generated always as identity primary key,
  nombre text not null unique,
  destino text not null default 'granja' check (destino in ('granja', 'actividad', 'planta', 'general')),
  granja_id bigint references granjas(id),
  area area_productiva,
  etiqueta text,
  tarifa_domingo numeric(10,2),             -- null = la de la configuración
  tarifa_cargada numeric(10,2),
  tarifa_encerrada numeric(10,2),
  orden int not null default 0,
  activo boolean not null default true,
  check (destino <> 'granja' or granja_id is not null),
  check (destino <> 'actividad' or area is not null)
);

-- La tabla vieja `empleados` de la 0001 nunca se usó: se cambia por la de nómina (si tuviera datos, se detiene).
do $$
begin
  if exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'empleados' and column_name = 'alta') then
    if exists (select 1 from empleados) then raise exception 'La tabla empleados vieja tiene datos; revisarla antes de correr la 0052'; end if;
    drop table empleados;
  end if;
end $$;

create table if not exists empleados (
  id bigint generated always as identity primary key,
  numero int unique,
  nombre text not null,
  puesto text,
  grupo_id bigint not null references grupos_nomina(id),
  destino text check (destino in ('granja', 'actividad', 'planta', 'general')),   -- null = el del grupo
  granja_id bigint references granjas(id),
  area area_productiva,
  etiqueta text,
  salario_semanal numeric(12,2) not null check (salario_semanal >= 0),
  fiscal_modo text not null default 'global' check (fiscal_modo in ('global', 'pct', 'monto', 'nada')),
  fiscal_pct numeric(6,2) check (fiscal_pct between 0 and 100),
  fiscal_monto numeric(12,2) check (fiscal_monto >= 0),
  infonavit_semanal numeric(12,2) not null default 0 check (infonavit_semanal >= 0),
  fecha_alta date not null default current_date,
  fecha_baja date,
  activo boolean not null default true,
  notas text,
  creado_en timestamptz not null default now(),
  modificado_en timestamptz
);

create table if not exists prestamos_nomina (
  id bigint generated always as identity primary key,
  empleado_id bigint not null references empleados(id),
  fecha date not null default current_date,
  monto numeric(12,2) not null check (monto > 0),
  abono_semanal numeric(12,2) not null check (abono_semanal > 0),
  notas text,
  cancelado boolean not null default false,
  capturado_por uuid references auth.users(id) default auth.uid(),
  capturado_en timestamptz not null default now()
);

create table if not exists nominas (
  id bigint generated always as identity primary key,
  fecha_inicio date not null unique,
  fecha_fin date not null,
  semana int not null,
  anio int not null,
  estado text not null default 'borrador' check (estado in ('borrador', 'aplicada')),
  fiscal_pct_global numeric(6,2) not null default 0,
  notas text,
  creada_por uuid references auth.users(id) default auth.uid(),
  creada_en timestamptz not null default now(),
  aplicada_por uuid references auth.users(id),
  aplicada_en timestamptz
);

create table if not exists nomina_renglones (
  id bigint generated always as identity primary key,
  nomina_id bigint not null references nominas(id) on delete cascade,
  empleado_id bigint not null references empleados(id),
  -- copia del empleado al crear la semana
  numero int, nombre text not null, puesto text, grupo text, grupo_orden int,
  destino text not null, granja_id bigint references granjas(id), area text, etiqueta text,
  salario_semanal numeric(12,2) not null,
  fiscal_modo text not null, fiscal_pct numeric(6,2), fiscal_monto numeric(12,2),
  tarifa_domingo numeric(10,2) not null, tarifa_cargada numeric(10,2) not null, tarifa_encerrada numeric(10,2) not null,
  -- captura de la semana
  faltas numeric(4,1) not null default 0 check (faltas between 0 and 7),
  dias_extra numeric(4,1) not null default 0 check (dias_extra >= 0),
  domingos int not null default 0 check (domingos >= 0),
  cargadas int not null default 0 check (cargadas >= 0),
  encerradas int not null default 0 check (encerradas >= 0),
  otros_extras numeric(12,2) not null default 0 check (otros_extras >= 0),
  concepto text,
  abono_prestamo numeric(12,2) not null default 0 check (abono_prestamo >= 0),
  infonavit numeric(12,2) not null default 0 check (infonavit >= 0),
  otros_descuentos numeric(12,2) not null default 0 check (otros_descuentos >= 0),
  motivo_descuento text,
  tarjeta_manual numeric(12,2) check (tarjeta_manual >= 0),
  -- calculado
  percepciones numeric(12,2) not null default 0,
  deducciones numeric(12,2) not null default 0,
  neto numeric(12,2) not null default 0,
  tarjeta numeric(12,2) not null default 0,
  efectivo numeric(12,2) not null default 0,
  costo numeric(12,2) not null default 0,
  unique (nomina_id, empleado_id)
);

do $$
declare t text;
begin
  foreach t in array array['nomina_config', 'grupos_nomina', 'empleados', 'prestamos_nomina', 'nominas', 'nomina_renglones'] loop
    perform aplicar_seguridad(t, 'nomina');
    execute format('drop policy if exists leer on %I', t);
    execute format('create policy leer on %I for select to authenticated using (puede_ver(''nomina''))', t);
  end loop;
end $$;

-- Cálculo de un renglón (misma fórmula que la pantalla).
create or replace function nomina_calcular(r nomina_renglones, p_global numeric) returns nomina_renglones
language plpgsql immutable as $$
declare d numeric := r.salario_semanal / 7; faltas numeric;
begin
  r.percepciones := round(r.salario_semanal + round(r.dias_extra * d) + r.domingos * r.tarifa_domingo + r.cargadas * r.tarifa_cargada
                          + r.encerradas * r.tarifa_encerrada + r.otros_extras, 2);
  faltas := round(r.faltas * d);
  r.deducciones := round(faltas + r.abono_prestamo + r.infonavit + r.otros_descuentos, 2);
  r.neto := r.percepciones - r.deducciones;
  r.tarjeta := coalesce(r.tarjeta_manual, case r.fiscal_modo
                 when 'monto' then coalesce(r.fiscal_monto, 0)
                 when 'pct' then round(r.percepciones * coalesce(r.fiscal_pct, 0) / 100)
                 when 'global' then round(r.percepciones * coalesce(p_global, 0) / 100)
                 else 0 end);
  r.efectivo := round(r.neto - r.tarjeta);
  r.costo := r.percepciones - faltas;
  return r;
end $$;

create or replace function nomina_capturar() returns boolean language sql stable security definer set search_path = public as $$
  select puede_capturar('nomina');
$$;

create or replace function guardar_config_nomina(p jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not nomina_capturar() then raise exception 'No tienes permiso para la nómina'; end if;
  update nomina_config set fiscal_pct_global = coalesce(nullif(p->>'fiscal_pct_global', '')::numeric, fiscal_pct_global),
         tarifa_domingo = coalesce(nullif(p->>'tarifa_domingo', '')::numeric, tarifa_domingo),
         tarifa_cargada = coalesce(nullif(p->>'tarifa_cargada', '')::numeric, tarifa_cargada),
         tarifa_encerrada = coalesce(nullif(p->>'tarifa_encerrada', '')::numeric, tarifa_encerrada),
         denominaciones = coalesce((select array_agg(x::int order by x::int desc) from jsonb_array_elements_text(p->'denominaciones') x), denominaciones),
         modificado_en = now()
   where id = 1;
end $$;

create or replace function guardar_grupo_nomina(p jsonb, p_id bigint default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint; v_destino text := coalesce(nullif(p->>'destino', ''), 'granja');
begin
  if not nomina_capturar() then raise exception 'No tienes permiso para la nómina'; end if;
  if nullif(trim(p->>'nombre'), '') is null then raise exception 'Falta el nombre del grupo'; end if;
  if v_destino = 'granja' and nullif(p->>'granja_id', '') is null then raise exception 'Elige la granja del grupo'; end if;
  if v_destino = 'actividad' and nullif(p->>'area', '') is null then raise exception 'Elige la actividad del grupo'; end if;
  if p_id is null then
    insert into grupos_nomina (nombre, destino, granja_id, area, etiqueta, tarifa_domingo, tarifa_cargada, tarifa_encerrada, orden)
    values (upper(trim(p->>'nombre')), v_destino, case when v_destino = 'granja' then nullif(p->>'granja_id', '')::bigint end,
            case when v_destino in ('granja', 'actividad') then nullif(p->>'area', '')::area_productiva end, nullif(lower(trim(p->>'etiqueta')), ''),
            nullif(p->>'tarifa_domingo', '')::numeric, nullif(p->>'tarifa_cargada', '')::numeric, nullif(p->>'tarifa_encerrada', '')::numeric,
            coalesce(nullif(p->>'orden', '')::int, (select coalesce(max(orden), 0) + 1 from grupos_nomina)))
    returning id into v_id;
  else
    update grupos_nomina set nombre = upper(trim(p->>'nombre')), destino = v_destino,
           granja_id = case when v_destino = 'granja' then nullif(p->>'granja_id', '')::bigint end,
           area = case when v_destino in ('granja', 'actividad') then nullif(p->>'area', '')::area_productiva end,
           etiqueta = nullif(lower(trim(p->>'etiqueta')), ''),
           tarifa_domingo = nullif(p->>'tarifa_domingo', '')::numeric, tarifa_cargada = nullif(p->>'tarifa_cargada', '')::numeric,
           tarifa_encerrada = nullif(p->>'tarifa_encerrada', '')::numeric, orden = coalesce(nullif(p->>'orden', '')::int, orden),
           activo = coalesce((p->>'activo')::boolean, activo)
     where id = p_id returning id into v_id;
  end if;
  return v_id;
end $$;

create or replace function guardar_empleado(p jsonb, p_id bigint default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint; v_modo text := coalesce(nullif(p->>'fiscal_modo', ''), 'global'); v_destino text := nullif(p->>'destino', '');
begin
  if not nomina_capturar() then raise exception 'No tienes permiso para la nómina'; end if;
  if nullif(trim(p->>'nombre'), '') is null then raise exception 'Falta el nombre'; end if;
  if nullif(p->>'grupo_id', '') is null then raise exception 'Elige el grupo de nómina'; end if;
  if nullif(p->>'salario_semanal', '') is null then raise exception 'Falta el sueldo semanal'; end if;
  if v_modo = 'pct' and nullif(p->>'fiscal_pct', '') is null then raise exception 'Escribe el %% fiscal del empleado'; end if;
  if v_modo = 'monto' and nullif(p->>'fiscal_monto', '') is null then raise exception 'Escribe cuánto va a tarjeta'; end if;
  if v_destino = 'granja' and nullif(p->>'granja_id', '') is null then raise exception 'Elige la granja a la que se carga'; end if;
  if v_destino = 'actividad' and nullif(p->>'area', '') is null then raise exception 'Elige la actividad a la que se carga'; end if;
  if exists (select 1 from empleados where numero = nullif(p->>'numero', '')::int and id is distinct from p_id) then
    raise exception 'Ya hay un empleado con el número %', p->>'numero';
  end if;
  if p_id is null then
    insert into empleados (numero, nombre, puesto, grupo_id, destino, granja_id, area, etiqueta, salario_semanal, fiscal_modo, fiscal_pct, fiscal_monto,
                           infonavit_semanal, fecha_alta, notas)
    values (coalesce(nullif(p->>'numero', '')::int, (select coalesce(max(numero), 0) + 1 from empleados)), upper(trim(p->>'nombre')),
            nullif(upper(trim(p->>'puesto')), ''), (p->>'grupo_id')::bigint, v_destino,
            case when v_destino = 'granja' then nullif(p->>'granja_id', '')::bigint end,
            case when v_destino in ('granja', 'actividad') then nullif(p->>'area', '')::area_productiva end, nullif(lower(trim(p->>'etiqueta')), ''),
            (p->>'salario_semanal')::numeric, v_modo, nullif(p->>'fiscal_pct', '')::numeric, nullif(p->>'fiscal_monto', '')::numeric,
            coalesce(nullif(p->>'infonavit_semanal', '')::numeric, 0), coalesce(nullif(p->>'fecha_alta', '')::date, current_date), nullif(trim(p->>'notas'), ''))
    returning id into v_id;
  else
    update empleados set numero = coalesce(nullif(p->>'numero', '')::int, numero), nombre = upper(trim(p->>'nombre')),
           puesto = nullif(upper(trim(p->>'puesto')), ''), grupo_id = (p->>'grupo_id')::bigint, destino = v_destino,
           granja_id = case when v_destino = 'granja' then nullif(p->>'granja_id', '')::bigint end,
           area = case when v_destino in ('granja', 'actividad') then nullif(p->>'area', '')::area_productiva end,
           etiqueta = nullif(lower(trim(p->>'etiqueta')), ''), salario_semanal = (p->>'salario_semanal')::numeric, fiscal_modo = v_modo,
           fiscal_pct = nullif(p->>'fiscal_pct', '')::numeric, fiscal_monto = nullif(p->>'fiscal_monto', '')::numeric,
           infonavit_semanal = coalesce(nullif(p->>'infonavit_semanal', '')::numeric, 0),
           fecha_alta = coalesce(nullif(p->>'fecha_alta', '')::date, fecha_alta), notas = nullif(trim(p->>'notas'), ''),
           activo = coalesce((p->>'activo')::boolean, activo),
           fecha_baja = case when coalesce((p->>'activo')::boolean, activo) then null else coalesce(fecha_baja, nullif(p->>'fecha_baja', '')::date, current_date) end,
           modificado_en = now()
     where id = p_id returning id into v_id;
    if v_id is null then raise exception 'No existe ese empleado'; end if;
  end if;
  return v_id;
end $$;

-- Préstamos con lo abonado en nóminas aplicadas (acomodado al préstamo más viejo).
create or replace view v_prestamos_nomina with (security_invoker = true) as
with abonado as (
  select r.empleado_id, sum(r.abono_prestamo) as total from nomina_renglones r join nominas n on n.id = r.nomina_id
  where n.estado = 'aplicada' group by 1
), acum as (
  select p.*, sum(p.monto) over (partition by p.empleado_id order by p.fecha, p.id) as hasta
  from prestamos_nomina p where not p.cancelado
)
select a.id, a.empleado_id, e.numero, e.nombre, g.nombre as grupo, a.fecha, a.monto, a.abono_semanal, a.notas,
       least(a.monto, greatest(0, coalesce(ab.total, 0) - (a.hasta - a.monto))) as pagado,
       a.monto - least(a.monto, greatest(0, coalesce(ab.total, 0) - (a.hasta - a.monto))) as saldo
from acum a join empleados e on e.id = a.empleado_id join grupos_nomina g on g.id = e.grupo_id
left join abonado ab on ab.empleado_id = a.empleado_id;

create or replace function guardar_prestamo_nomina(p jsonb, p_id bigint default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint;
begin
  if not nomina_capturar() then raise exception 'No tienes permiso para la nómina'; end if;
  if nullif(p->>'empleado_id', '') is null then raise exception 'Elige el empleado'; end if;
  if coalesce(nullif(p->>'monto', '')::numeric, 0) <= 0 then raise exception 'Escribe el monto del préstamo'; end if;
  if coalesce(nullif(p->>'abono_semanal', '')::numeric, 0) <= 0 then raise exception 'Escribe el abono semanal'; end if;
  if p_id is null then
    insert into prestamos_nomina (empleado_id, fecha, monto, abono_semanal, notas)
    values ((p->>'empleado_id')::bigint, coalesce(nullif(p->>'fecha', '')::date, current_date), (p->>'monto')::numeric,
            (p->>'abono_semanal')::numeric, nullif(trim(p->>'notas'), ''))
    returning id into v_id;
  else
    update prestamos_nomina set fecha = coalesce(nullif(p->>'fecha', '')::date, fecha), monto = (p->>'monto')::numeric,
           abono_semanal = (p->>'abono_semanal')::numeric, notas = nullif(trim(p->>'notas'), ''),
           cancelado = coalesce((p->>'cancelado')::boolean, cancelado)
     where id = p_id returning id into v_id;
  end if;
  return v_id;
end $$;

-- Crea la nómina de la semana (lunes a domingo) o agrega a la que ya existe los empleados activos que falten.
create or replace function crear_nomina(p_inicio date) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint; v_fin date := p_inicio + 6; c nomina_config; v_estado text;
begin
  if not nomina_capturar() then raise exception 'No tienes permiso para la nómina'; end if;
  if p_inicio is null then raise exception 'Elige la semana'; end if;
  select * into c from nomina_config where id = 1;
  select id, estado into v_id, v_estado from nominas where fecha_inicio = p_inicio;
  if v_id is null then
    if exists (select 1 from nominas where fecha_inicio between p_inicio - 6 and v_fin) then
      raise exception 'Ya hay una nómina que se cruza con esa semana';
    end if;
    insert into nominas (fecha_inicio, fecha_fin, semana, anio, fiscal_pct_global)
    values (p_inicio, v_fin, extract(week from p_inicio)::int, extract(isoyear from p_inicio)::int, c.fiscal_pct_global)
    returning id into v_id;
  elsif v_estado = 'aplicada' then
    return v_id;
  end if;
  insert into nomina_renglones (nomina_id, empleado_id, numero, nombre, puesto, grupo, grupo_orden, destino, granja_id, area, etiqueta,
                                salario_semanal, fiscal_modo, fiscal_pct, fiscal_monto, tarifa_domingo, tarifa_cargada, tarifa_encerrada,
                                infonavit, abono_prestamo)
  select v_id, e.id, e.numero, e.nombre, e.puesto, g.nombre, g.orden,
         coalesce(e.destino, g.destino),
         case when coalesce(e.destino, g.destino) = 'granja' then coalesce(case when e.destino is not null then e.granja_id end, g.granja_id) end,
         case when coalesce(e.destino, g.destino) in ('granja', 'actividad') then coalesce(case when e.destino is not null then e.area end, g.area)::text end,
         coalesce(e.etiqueta, g.etiqueta),
         e.salario_semanal, e.fiscal_modo, e.fiscal_pct, e.fiscal_monto,
         coalesce(g.tarifa_domingo, c.tarifa_domingo), coalesce(g.tarifa_cargada, c.tarifa_cargada), coalesce(g.tarifa_encerrada, c.tarifa_encerrada),
         e.infonavit_semanal,
         coalesce((select least(sum(p.abono_semanal), sum(p.saldo)) from v_prestamos_nomina p where p.empleado_id = e.id and p.saldo > 0), 0)
  from empleados e join grupos_nomina g on g.id = e.grupo_id
  where e.activo and e.fecha_alta <= v_fin
    and not exists (select 1 from nomina_renglones r where r.nomina_id = v_id and r.empleado_id = e.id);
  update nomina_renglones r set (percepciones, deducciones, neto, tarjeta, efectivo, costo) =
    (select x.percepciones, x.deducciones, x.neto, x.tarjeta, x.efectivo, x.costo from nomina_calcular(r, (select fiscal_pct_global from nominas where id = v_id)) x)
  where r.nomina_id = v_id;
  return v_id;
end $$;

-- Guarda la captura de la semana (solo en borrador): [{empleado_id, faltas, dias_extra, domingos, cargadas, encerradas, otros_extras,
-- concepto, abono_prestamo, infonavit, otros_descuentos, motivo_descuento, tarjeta_manual}] y el % fiscal global de esa semana.
create or replace function guardar_nomina(p_id bigint, p_global numeric, p_renglones jsonb, p_notas text default null) returns int
language plpgsql security definer set search_path = public as $$
declare n int := 0; x jsonb; v_estado text;
begin
  if not nomina_capturar() then raise exception 'No tienes permiso para la nómina'; end if;
  select estado into v_estado from nominas where id = p_id;
  if v_estado is null then raise exception 'No existe esa nómina'; end if;
  if v_estado = 'aplicada' then raise exception 'La nómina ya está aplicada; pide al administrador que la reabra para corregirla'; end if;
  if p_global is not null and (p_global < 0 or p_global > 100) then raise exception 'El %% fiscal debe estar entre 0 y 100'; end if;
  update nominas set fiscal_pct_global = coalesce(p_global, fiscal_pct_global), notas = coalesce(p_notas, notas) where id = p_id;
  for x in select * from jsonb_array_elements(coalesce(p_renglones, '[]')) loop
    update nomina_renglones set
      faltas = coalesce(nullif(x->>'faltas', '')::numeric, 0), dias_extra = coalesce(nullif(x->>'dias_extra', '')::numeric, 0),
      domingos = coalesce(nullif(x->>'domingos', '')::int, 0), cargadas = coalesce(nullif(x->>'cargadas', '')::int, 0),
      encerradas = coalesce(nullif(x->>'encerradas', '')::int, 0), otros_extras = coalesce(nullif(x->>'otros_extras', '')::numeric, 0),
      concepto = nullif(trim(x->>'concepto'), ''), abono_prestamo = coalesce(nullif(x->>'abono_prestamo', '')::numeric, 0),
      infonavit = coalesce(nullif(x->>'infonavit', '')::numeric, 0), otros_descuentos = coalesce(nullif(x->>'otros_descuentos', '')::numeric, 0),
      motivo_descuento = nullif(trim(x->>'motivo_descuento'), ''), tarjeta_manual = nullif(x->>'tarjeta_manual', '')::numeric
    where nomina_id = p_id and empleado_id = (x->>'empleado_id')::bigint;
    if found then n := n + 1; end if;
  end loop;
  if exists (select 1 from nomina_renglones r where r.nomina_id = p_id and r.abono_prestamo >
             coalesce((select sum(p.saldo) from v_prestamos_nomina p where p.empleado_id = r.empleado_id), 0)) then
    raise exception 'Un abono es mayor que lo que el empleado debe: %',
      (select string_agg(nombre, ', ') from nomina_renglones r where r.nomina_id = p_id and r.abono_prestamo >
        coalesce((select sum(p.saldo) from v_prestamos_nomina p where p.empleado_id = r.empleado_id), 0));
  end if;
  update nomina_renglones r set (percepciones, deducciones, neto, tarjeta, efectivo, costo) =
    (select x.percepciones, x.deducciones, x.neto, x.tarjeta, x.efectivo, x.costo from nomina_calcular(r, (select fiscal_pct_global from nominas where id = p_id)) x)
  where r.nomina_id = p_id;
  return n;
end $$;

create or replace function quitar_de_nomina(p_id bigint, p_empleado bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not nomina_capturar() then raise exception 'No tienes permiso para la nómina'; end if;
  if (select estado from nominas where id = p_id) <> 'borrador' then raise exception 'La nómina ya está aplicada'; end if;
  delete from nomina_renglones where nomina_id = p_id and empleado_id = p_empleado;
end $$;

create or replace function aplicar_nomina(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare v_neg text;
begin
  if not nomina_capturar() then raise exception 'No tienes permiso para la nómina'; end if;
  if (select estado from nominas where id = p_id) is distinct from 'borrador' then raise exception 'La nómina no está en borrador'; end if;
  select string_agg(nombre, ', ') into v_neg from nomina_renglones where nomina_id = p_id and efectivo < 0;
  if v_neg is not null then raise exception 'Efectivo negativo (la tarjeta es mayor que el neto): %', v_neg; end if;
  update nominas set estado = 'aplicada', aplicada_por = auth.uid(), aplicada_en = now() where id = p_id;
end $$;

create or replace function reabrir_nomina(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not es_admin() then raise exception 'Solo el administrador reabre una nómina aplicada'; end if;
  update nominas set estado = 'borrador', aplicada_por = null, aplicada_en = null where id = p_id;
end $$;

create or replace view v_empleados with (security_invoker = true) as
select e.id, e.numero, e.nombre, e.puesto, e.grupo_id, g.nombre as grupo, g.orden as grupo_orden,
       e.destino, e.granja_id, ge.nombre as granja, e.area::text as area, e.etiqueta,
       coalesce(e.destino, g.destino) as destino_costo,
       case when e.destino is null then gg.nombre else ge.nombre end as granja_costo,
       coalesce(case when e.destino is not null then e.area end, g.area)::text as area_costo,
       coalesce(e.etiqueta, g.etiqueta) as etiqueta_costo,
       e.salario_semanal, round(e.salario_semanal / 7, 2) as salario_diario, e.fiscal_modo, e.fiscal_pct, e.fiscal_monto, e.infonavit_semanal,
       e.fecha_alta, e.fecha_baja, e.activo, e.notas,
       coalesce((select sum(p.saldo) from v_prestamos_nomina p where p.empleado_id = e.id), 0) as saldo_prestamos
from empleados e join grupos_nomina g on g.id = e.grupo_id
left join granjas ge on ge.id = e.granja_id left join granjas gg on gg.id = g.granja_id;

create or replace view v_nominas with (security_invoker = true) as
select n.*, count(r.id) as empleados, coalesce(sum(r.percepciones), 0) as percepciones, coalesce(sum(r.deducciones), 0) as deducciones,
       coalesce(sum(r.neto), 0) as neto, coalesce(sum(r.tarjeta), 0) as tarjeta, coalesce(sum(r.efectivo), 0) as efectivo,
       coalesce(sum(r.abono_prestamo), 0) as abonos, coalesce(sum(r.costo), 0) as costo
from nominas n left join nomina_renglones r on r.nomina_id = n.id group by n.id;

create or replace view v_nomina_renglones with (security_invoker = true) as
select n.semana, n.anio, n.fecha_inicio, n.fecha_fin, n.estado, r.*, g.nombre as granja
from nomina_renglones r join nominas n on n.id = r.nomina_id left join granjas g on g.id = r.granja_id;

-- Costo de la nómina aplicada (lo lee costos y el costo de crianza; security definer en quien la usa).
create or replace view v_nomina_costos as
select n.fecha_fin as fecha, r.destino, r.granja_id,
       case when r.destino in ('granja', 'actividad') then r.area end as area,
       'nómina' || coalesce(' · ' || r.etiqueta, '') as rubro, sum(r.costo) as importe
from nomina_renglones r join nominas n on n.id = r.nomina_id
where n.estado = 'aplicada' and r.costo <> 0
group by 1, 2, 3, 4, 5;
revoke all on v_nomina_costos from anon, authenticated;

-- Costos con la nómina, oficina y taller como generales, y vacunadoras de aves repartidas por kg de huevo.
create or replace function costos_detalle(p_desde date, p_hasta date)
returns table (actividad text, granja_id bigint, granja text, tipo text, rubro text, importe numeric)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
begin
  if not puede_ver('costos') then raise exception 'No tienes permiso para ver costos'; end if;
  return query
  with src as (
    select e.fecha, e.area::text as area, coalesce(e.rubro, 'otros') as rubro, e.importe, g.id as granja_id
    from granjas g, lateral entradas_granja(g.id, p_desde, p_hasta) e
    where g.activa and e.carga_costo and coalesce(e.importe, 0) <> 0
    union all
    select n.fecha, n.area, n.rubro, n.importe, n.granja_id from v_nomina_costos n
    where n.destino = 'granja' and n.fecha between p_desde and p_hasta
  ),
  base as (
    select case when s.area is null or s.area in ('oficina', 'taller') then null else s.area end as actividad,
           case when s.area in ('oficina', 'taller') then 'generales empresa'
                when s.area is null then 'general de granja'
                when s.area = 'aves' and exists (select 1 from parvadas p join lotes l on l.id = p.lote_id
                                                 where p.granja_crianza_id = s.granja_id and l.fecha_inicio <= s.fecha
                                                   and coalesce(p.fecha_traslado - 1, current_date) >= s.fecha) then 'inversión en crianza'
                else 'directo' end as tipo,
           case when s.area in ('oficina', 'taller') then s.rubro || ' · ' || s.area else s.rubro end as rubro, s.importe,
           case when s.area in ('oficina', 'taller') then null else s.granja_id end as granja_id
    from src s
    union all
    -- nómina de planta, de la empresa y de una actividad completa (p. ej. vacunadoras de aves, mezcal en agricultura)
    select n.area, case n.destino when 'planta' then 'planta' when 'general' then 'generales empresa'
                               when 'actividad' then case when n.area = 'aves' then 'general de actividad' else 'directo' end end,
           n.rubro, n.importe, null
    from v_nomina_costos n where n.destino <> 'granja' and n.fecha between p_desde and p_hasta
    union all
    select null, 'planta', coalesce(r.rubro, 'otros'), r.importe * (1 - c.descuento_pct / 100) * coalesce(c.tipo_cambio, 1), null
    from compras c join compra_renglones r on r.compra_id = c.id where c.destino = 'planta' and c.fecha between p_desde and p_hasta
    union all
    select null, 'generales empresa', coalesce(r.rubro, 'otros'), r.importe * (1 - c.descuento_pct / 100) * coalesce(c.tipo_cambio, 1), null
    from compras c join compra_renglones r on r.compra_id = c.id where c.destino = 'general' and c.fecha between p_desde and p_hasta
    union all
    select null, 'generales empresa', ce.rubro, x.monto - coalesce((select sum(a.monto) from egreso_aplicaciones a where a.egreso_id = x.id), 0), null
    from egresos x join categorias_egreso ce on ce.id = x.categoria_egreso_id
    where x.granja_id is null and ce.rubro is not null and x.fecha between p_desde and p_hasta
      and x.monto - coalesce((select sum(a.monto) from egreso_aplicaciones a where a.egreso_id = x.id), 0) > 0
    union all
    select 'aves', 'depreciación', x.r, x.imp, x.g
    from depreciacion_aves(p_desde, p_hasta) d,
         lateral (values ('depreciación de parvada', d.depreciacion, d.granja_id), ('pérdida por mortalidad', d.perdida_mortalidad, d.granja_id)) x(r, imp, g)
    where coalesce(x.imp, 0) <> 0
  ),
  vga as (select v.granja_id, v.actividad, sum(v.ingresos) as ing from ventas_actividades(p_desde, p_hasta) v where v.actividad <> 'otros' group by 1, 2),
  partes_granja as (select x.granja_id, x.actividad, x.ing / nullif(sum(x.ing) over (partition by x.granja_id), 0) as f from vga x where x.granja_id is not null),
  con_ventas as (select distinct z.granja_id from partes_granja z where z.f is not null),
  areas_granja as (select ga.granja_id, ga.area::text as actividad, 1.0 / count(*) over (partition by ga.granja_id) as f
                   from (select distinct granja_id, area from granja_areas) ga),
  partes_g as (select granja_id, actividad, f from partes_granja where f is not null
               union all select a.granja_id, a.actividad, a.f from areas_granja a where a.granja_id not in (select granja_id from con_ventas)),
  alimento as (select o.granja_id, o.area::text as actividad, sum(o.kg_producidos) as kg from v_ordenes o
               where o.fecha between p_desde and p_hasta and o.area is not null group by 1, 2),
  partes_planta as (select a.granja_id, a.actividad, a.kg / nullif(sum(a.kg) over (), 0) as f from alimento a),
  huevo as (select p.granja_id, p.cantidad / nullif(sum(p.cantidad) over (), 0) as f from produccion_granjas(p_desde, p_hasta) p where p.unidad = 'kg de huevo'),
  partes_empresa as (select v.granja_id, v.actividad, v.ing / nullif(sum(v.ing) over (), 0) as f from vga v),
  todo as (
    select b.actividad, b.granja_id, b.tipo, b.rubro, b.importe from base b where b.actividad is not null and b.tipo <> 'general de actividad'
    union all
    select b.actividad, h.granja_id, 'general de actividad', b.rubro, b.importe * coalesce(h.f, 1)
    from base b left join huevo h on h.f is not null where b.tipo = 'general de actividad'
    union all
    select coalesce(pg.actividad, 'sin repartir'), b.granja_id, 'general de granja', b.rubro, b.importe * coalesce(pg.f, 1)
    from base b left join partes_g pg on pg.granja_id = b.granja_id where b.tipo = 'general de granja'
    union all
    select coalesce(pp.actividad, 'sin repartir'), pp.granja_id, 'planta', b.rubro, b.importe * coalesce(pp.f, 1)
    from base b left join partes_planta pp on pp.f is not null where b.tipo = 'planta' and b.actividad is null
    union all
    select coalesce(pe.actividad, 'sin repartir'), pe.granja_id, 'generales empresa', b.rubro, b.importe * coalesce(pe.f, 1)
    from base b left join partes_empresa pe on pe.f is not null where b.tipo = 'generales empresa' and b.actividad is null
  )
  select t.actividad, t.granja_id, g.nombre, t.tipo, t.rubro, round(sum(t.importe), 2)
  from todo t left join granjas g on g.id = t.granja_id
  group by 1, 2, 3, 4, 5 having round(sum(t.importe), 2) <> 0;
end $$;

-- Costo de la pollita con la nómina de la granja de crianza.
create or replace function costo_crianza(p_lote bigint)
returns table (rubro text, importe numeric, movimientos bigint)
language plpgsql stable security definer set search_path = public as $$
declare v_g bigint; v_desde date; v_hasta date; v_pollita numeric;
begin
  if not puede_ver('aves') then raise exception 'No tienes permiso para ver aves'; end if;
  select p.granja_crianza_id, l.fecha_inicio, coalesce(p.fecha_traslado - 1, current_date) into v_g, v_desde, v_hasta
  from parvadas p join lotes l on l.id = p.lote_id where p.lote_id = p_lote;
  if v_g is null then return; end if;
  select sum(round(r.importe * (1 - c.descuento_pct / 100) * coalesce(c.tipo_cambio, 1), 2)) into v_pollita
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
    select coalesce(r.rubro, 'otros'), r.importe * (1 - c.descuento_pct / 100) * coalesce(c.tipo_cambio, 1) * pt.f
      from compras c join compra_renglones r on r.compra_id = c.id join parte pt on pt.fecha = c.fecha
     where c.destino = 'granja' and c.granja_id = v_g and c.area = 'aves' and c.lote_id is null
    union all
    select coalesce(ce.rubro, 'otros'), (x.monto - coalesce((select sum(a.monto) from egreso_aplicaciones a where a.egreso_id = x.id), 0)) * pt.f
      from egresos x join categorias_egreso ce on ce.id = x.categoria_egreso_id join parte pt on pt.fecha = x.fecha
     where x.granja_id = v_g and x.area = 'aves' and ce.rubro is not null
    union all
    -- nómina de la granja de crianza (vacunadoras y personal de crianza): va al valor de la pollita
    select 'nómina', n.importe * pt.f from v_nomina_costos n join parte pt on pt.fecha = n.fecha
     where n.destino = 'granja' and n.granja_id = v_g and n.area = 'aves'
  )
  select c.r, round(sum(c.imp), 2), count(*) from cargos c where c.imp <> 0 group by c.r order by 2 desc;
end $$;

-- Respaldo mensual con las hojas de nómina.
create or replace function respaldo_mes(p_desde date, p_hasta date) returns json
language plpgsql stable security definer set search_path = public as $$
declare v json;
begin
  if not puede_respaldar() then raise exception 'Solo el administrador o el director descargan respaldos'; end if;
  select json_build_object(
    'Ventas',              (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_ventas x where x.fecha between p_desde and p_hasta),
    'Renglones de venta',  (select coalesce(json_agg(x order by x.venta_id, x.id), '[]') from v_venta_renglones x
                             where x.venta_id in (select id from ventas where fecha between p_desde and p_hasta)),
    'Facturas de venta',   (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_facturas_venta x where x.fecha between p_desde and p_hasta),
    'Cobranza',            (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_pagos x where x.fecha between p_desde and p_hasta),
    'Saldos de clientes',  (select coalesce(json_agg(x), '[]') from v_saldos_clientes x),
    'Compras',             (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_compras x where x.fecha between p_desde and p_hasta),
    'Renglones de compra', (select coalesce(json_agg(x order by x.compra_id, x.id), '[]') from (
                              select r.compra_id, c.fecha, p.nombre as proveedor, r.concepto, r.rubro, r.cantidad, r.unidad, r.piezas_por_unidad,
                                     r.precio, r.lleva_iva, r.importe, r.iva, r.cantidad_recibida, r.id
                              from compra_renglones r join compras c on c.id = r.compra_id join proveedores p on p.id = c.proveedor_id
                              where c.fecha between p_desde and p_hasta) x),
    'Facturas de compra',  (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from (
                              select f.id, f.fecha, f.proveedor, f.razon_social, f.serie, f.folio, f.uuid, f.moneda, f.subtotal, f.iva, f.total,
                                     f.pagado, f.compra_id, f.contrato_id, f.xml_ruta, f.pdf_ruta
                              from v_facturas_proveedor f where f.fecha between p_desde and p_hasta) x),
    'Pagos y egresos',     (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_egresos x where x.fecha between p_desde and p_hasta),
    'Pagos aplicados',     (select coalesce(json_agg(x order by x.egreso_id, x.id), '[]') from (
                              select a.id, a.egreso_id, e.fecha, a.compra_id, a.llegada_id, a.contrato_id, a.factura_id, a.monto, a.descuento
                              from egreso_aplicaciones a join egresos e on e.id = a.egreso_id where e.fecha between p_desde and p_hasta) x),
    'Contratos proveedor', (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_contratos_proveedor x),
    'Bancos movimientos',  (select coalesce(json_agg(x), '[]') from (
                              select c.nombre as cuenta, c.banco, c.numero, c.clabe, c.moneda, m.*
                              from cuentas_bancarias c, lateral movimientos_cuenta(c.id, p_desde, p_hasta) m order by c.nombre) x),
    'Bancos saldos',       (select coalesce(json_agg(x), '[]') from saldos_cuentas() x),
    'Traspasos',           (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from (
                              select t.id, t.fecha, o.nombre as de_cuenta, d.nombre as a_cuenta, t.monto, t.monto_destino, t.notas
                              from traspasos t join cuentas_bancarias o on o.id = t.cuenta_origen_id join cuentas_bancarias d on d.id = t.cuenta_destino_id
                              where t.fecha between p_desde and p_hasta) x),
    'Aves diario',         (select coalesce(json_agg(x order by x.fecha, x.granja_id), '[]') from v_aves_diario x where x.fecha between p_desde and p_hasta),
    'Aves por granja',     (select coalesce(json_agg(x order by x.fecha, x.granja_id), '[]') from v_aves_granja_dia x where x.fecha between p_desde and p_hasta),
    'Aves movimientos',    (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_aves_movimientos x where x.fecha between p_desde and p_hasta),
    'Parvadas',            (select coalesce(json_agg(x), '[]') from v_parvadas x),
    'Bodega de huevo',     (select coalesce(json_agg(x order by x.fecha, x.granja), '[]') from (
                              select b.fecha, g.nombre as granja, b.calidad, b.piezas, b.notas from bodega_huevo_conteos b join granjas g on g.id = b.granja_id
                              where b.fecha between p_desde and p_hasta) x),
    'Tolvas',              (select coalesce(json_agg(x order by x.fecha), '[]') from (
                              select l.fecha, g.nombre as granja, c.nombre as caseta, t.nombre as tolva, l.pct, l.kg
                              from lecturas_tolvas l join granjas g on g.id = l.granja_id left join casetas c on c.id = l.caseta_id
                              left join tolvas t on t.id = l.tolva_id where l.fecha between p_desde and p_hasta) x),
    'Gastos de granja',    (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_gastos_granja x where x.fecha between p_desde and p_hasta),
    'Nómina',              (select coalesce(json_agg(x order by x.fecha_fin, x.grupo_orden, x.numero), '[]') from v_nomina_renglones x
                             where x.fecha_fin between p_desde and p_hasta and x.estado = 'aplicada'),
    'Empleados',           (select coalesce(json_agg(x order by x.numero), '[]') from v_empleados x),
    'Préstamos',           (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_prestamos_nomina x),
    'Almacén movimientos', (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_kardex_alm x where x.fecha between p_desde and p_hasta),
    'Almacén entradas',    (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_entradas_alm x where x.fecha between p_desde and p_hasta),
    'Almacén salidas',     (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_salidas_alm x where x.fecha between p_desde and p_hasta),
    'Almacén pedidos',     (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_pedidos_alm x where x.fecha between p_desde and p_hasta),
    'Almacén conteos',     (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_conteos_alm x where x.fecha between p_desde and p_hasta),
    'Cargos a granjas',    (select coalesce(json_agg(x order by x.fecha), '[]') from v_cargos_alm x where x.fecha between p_desde and p_hasta),
    'Almacén existencias', (select coalesce(json_agg(x order by x.almacen, x.articulo), '[]') from v_existencias_alm x where x.existencia <> 0),
    'Planta llegadas',     (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_llegadas x where x.fecha between p_desde and p_hasta),
    'Planta órdenes',      (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_ordenes x where x.fecha between p_desde and p_hasta),
    'Planta salidas',      (select coalesce(json_agg(x order by x.fecha, x.salida_id), '[]') from v_salidas x where x.fecha between p_desde and p_hasta),
    'Planta conteos',      (select coalesce(json_agg(x order by x.fecha, x.id), '[]') from v_conteos x where x.fecha between p_desde and p_hasta),
    'Planta existencias',  (select coalesce(json_agg(x order by x.nombre), '[]') from v_existencias_mp x),
    'Proveedores',         (select coalesce(json_agg(x order by x.nombre), '[]') from (select id, nombre, rfc, giro, telefono, activo from proveedores) x),
    'Clientes',            (select coalesce(json_agg(x order by x.nombre), '[]') from (select * from clientes) x),
    'Artículos',           (select coalesce(json_agg(x order by x.nombre), '[]') from (
                              select id, codigo, nombre, unidad, categoria, presentacion, piezas_por_paquete, minimo, revisado, activo from articulos) x),
    'Productos de compra', (select coalesce(json_agg(x order by x.nombre), '[]') from (
                              select id, codigo, nombre, unidad, rubro, revisado, activo from productos_compra) x),
    'Cuentas',             (select coalesce(json_agg(x order by x.nombre), '[]') from (
                              select c.id, c.nombre, c.tipo, c.banco, c.numero, c.clabe, e.nombre as razon_social, c.moneda, c.saldo_inicial, c.fecha_saldo, c.activa
                              from cuentas_bancarias c left join empresas_factura e on e.id = c.empresa_factura_id) x)
  ) into v;
  return v;
end $$;

do $$ begin
  revoke execute on function guardar_config_nomina(jsonb), guardar_grupo_nomina(jsonb, bigint), guardar_empleado(jsonb, bigint),
    guardar_prestamo_nomina(jsonb, bigint), crear_nomina(date), guardar_nomina(bigint, numeric, jsonb, text), quitar_de_nomina(bigint, bigint),
    aplicar_nomina(bigint), reabrir_nomina(bigint), nomina_capturar() from anon;
end $$;

-- >>>>>>>>>> migrations/0053_nomina_ajustes.sql
-- 0053: Nómina, correcciones antes de la primera semana completa.
--  * Razón social por empleado (la del grupo si no tiene propia) y si está dado de alta: la tarjeta sale de las cuentas de cada razón social.
--  * Préstamo nuevo dentro de la semana: monto, en cuántas semanas se paga y semanas de gracia antes del primer abono. El monto se paga
--    con la nómina (suma al neto y al efectivo, NO al costo); al aplicar se crea el préstamo. Reabrir lo quita si aún no tiene abonos.
--  * Gracia en la semana: un empleado con préstamo puede no abonar esa semana (abono = 0).
--  * Préstamos: semanas e inicio de descuento; el abono se sugiere solo desde ese inicio.

alter table grupos_nomina add column if not exists empresa_factura_id bigint references empresas_factura(id);
alter table empleados add column if not exists empresa_factura_id bigint references empresas_factura(id);
alter table empleados add column if not exists dado_alta boolean not null default false;
alter table prestamos_nomina add column if not exists semanas int check (semanas > 0);
alter table prestamos_nomina add column if not exists inicio_descuento date;
alter table prestamos_nomina add column if not exists nomina_id bigint references nominas(id) on delete cascade;
alter table nomina_renglones add column if not exists empresa_factura_id bigint references empresas_factura(id);
alter table nomina_renglones add column if not exists razon_social text;
alter table nomina_renglones add column if not exists dado_alta boolean not null default false;
alter table nomina_renglones add column if not exists gracia boolean not null default false;
alter table nomina_renglones add column if not exists prestamo_nuevo numeric(12,2) not null default 0 check (prestamo_nuevo >= 0);
alter table nomina_renglones add column if not exists prestamo_semanas int check (prestamo_semanas > 0);
alter table nomina_renglones add column if not exists prestamo_gracia int not null default 0 check (prestamo_gracia >= 0);


create or replace function nomina_calcular(r nomina_renglones, p_global numeric) returns nomina_renglones
language plpgsql immutable as $$
declare d numeric := r.salario_semanal / 7; faltas numeric;
begin
  if r.gracia then r.abono_prestamo := 0; end if;
  r.percepciones := round(r.salario_semanal + round(r.dias_extra * d) + r.domingos * r.tarifa_domingo + r.cargadas * r.tarifa_cargada
                          + r.encerradas * r.tarifa_encerrada + r.otros_extras, 2);
  faltas := round(r.faltas * d);
  r.deducciones := round(faltas + r.abono_prestamo + r.infonavit + r.otros_descuentos, 2);
  r.neto := r.percepciones - r.deducciones + coalesce(r.prestamo_nuevo, 0);   -- el préstamo nuevo se entrega con la nómina
  r.tarjeta := coalesce(r.tarjeta_manual, case r.fiscal_modo
                 when 'monto' then coalesce(r.fiscal_monto, 0)
                 when 'pct' then round(r.percepciones * coalesce(r.fiscal_pct, 0) / 100)
                 when 'global' then round(r.percepciones * coalesce(p_global, 0) / 100)
                 else 0 end);
  r.efectivo := round(r.neto - r.tarjeta);
  r.costo := r.percepciones - faltas;
  return r;
end $$;

create or replace function guardar_grupo_nomina(p jsonb, p_id bigint default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint; v_destino text := coalesce(nullif(p->>'destino', ''), 'granja');
begin
  if not nomina_capturar() then raise exception 'No tienes permiso para la nómina'; end if;
  if nullif(trim(p->>'nombre'), '') is null then raise exception 'Falta el nombre del grupo'; end if;
  if v_destino = 'granja' and nullif(p->>'granja_id', '') is null then raise exception 'Elige la granja del grupo'; end if;
  if v_destino = 'actividad' and nullif(p->>'area', '') is null then raise exception 'Elige la actividad del grupo'; end if;
  if p_id is null then
    insert into grupos_nomina (nombre, destino, granja_id, area, etiqueta, tarifa_domingo, tarifa_cargada, tarifa_encerrada, orden, empresa_factura_id)
    values (upper(trim(p->>'nombre')), v_destino, case when v_destino = 'granja' then nullif(p->>'granja_id', '')::bigint end,
            case when v_destino in ('granja', 'actividad') then nullif(p->>'area', '')::area_productiva end, nullif(lower(trim(p->>'etiqueta')), ''),
            nullif(p->>'tarifa_domingo', '')::numeric, nullif(p->>'tarifa_cargada', '')::numeric, nullif(p->>'tarifa_encerrada', '')::numeric,
            coalesce(nullif(p->>'orden', '')::int, (select coalesce(max(orden), 0) + 1 from grupos_nomina)), nullif(p->>'empresa_factura_id', '')::bigint)
    returning id into v_id;
  else
    update grupos_nomina set nombre = upper(trim(p->>'nombre')), destino = v_destino,
           granja_id = case when v_destino = 'granja' then nullif(p->>'granja_id', '')::bigint end,
           area = case when v_destino in ('granja', 'actividad') then nullif(p->>'area', '')::area_productiva end,
           etiqueta = nullif(lower(trim(p->>'etiqueta')), ''),
           tarifa_domingo = nullif(p->>'tarifa_domingo', '')::numeric, tarifa_cargada = nullif(p->>'tarifa_cargada', '')::numeric,
           tarifa_encerrada = nullif(p->>'tarifa_encerrada', '')::numeric, orden = coalesce(nullif(p->>'orden', '')::int, orden),
           activo = coalesce((p->>'activo')::boolean, activo), empresa_factura_id = nullif(p->>'empresa_factura_id', '')::bigint
     where id = p_id returning id into v_id;
  end if;
  return v_id;
end $$;

create or replace function guardar_empleado(p jsonb, p_id bigint default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint; v_modo text := coalesce(nullif(p->>'fiscal_modo', ''), 'global'); v_destino text := nullif(p->>'destino', '');
begin
  if not nomina_capturar() then raise exception 'No tienes permiso para la nómina'; end if;
  if nullif(trim(p->>'nombre'), '') is null then raise exception 'Falta el nombre'; end if;
  if nullif(p->>'grupo_id', '') is null then raise exception 'Elige el grupo de nómina'; end if;
  if nullif(p->>'salario_semanal', '') is null then raise exception 'Falta el sueldo semanal'; end if;
  if v_modo = 'pct' and nullif(p->>'fiscal_pct', '') is null then raise exception 'Escribe el %% fiscal del empleado'; end if;
  if v_modo = 'monto' and nullif(p->>'fiscal_monto', '') is null then raise exception 'Escribe cuánto va a tarjeta'; end if;
  if v_destino = 'granja' and nullif(p->>'granja_id', '') is null then raise exception 'Elige la granja a la que se carga'; end if;
  if v_destino = 'actividad' and nullif(p->>'area', '') is null then raise exception 'Elige la actividad a la que se carga'; end if;
  if exists (select 1 from empleados where numero = nullif(p->>'numero', '')::int and id is distinct from p_id) then
    raise exception 'Ya hay un empleado con el número %', p->>'numero';
  end if;
  if p_id is null then
    insert into empleados (numero, nombre, puesto, grupo_id, destino, granja_id, area, etiqueta, salario_semanal, fiscal_modo, fiscal_pct, fiscal_monto,
                           infonavit_semanal, fecha_alta, notas, empresa_factura_id, dado_alta)
    values (coalesce(nullif(p->>'numero', '')::int, (select coalesce(max(numero), 0) + 1 from empleados)), upper(trim(p->>'nombre')),
            nullif(upper(trim(p->>'puesto')), ''), (p->>'grupo_id')::bigint, v_destino,
            case when v_destino = 'granja' then nullif(p->>'granja_id', '')::bigint end,
            case when v_destino in ('granja', 'actividad') then nullif(p->>'area', '')::area_productiva end, nullif(lower(trim(p->>'etiqueta')), ''),
            (p->>'salario_semanal')::numeric, v_modo, nullif(p->>'fiscal_pct', '')::numeric, nullif(p->>'fiscal_monto', '')::numeric,
            coalesce(nullif(p->>'infonavit_semanal', '')::numeric, 0), coalesce(nullif(p->>'fecha_alta', '')::date, current_date), nullif(trim(p->>'notas'), ''),
            nullif(p->>'empresa_factura_id', '')::bigint, coalesce((p->>'dado_alta')::boolean, false))
    returning id into v_id;
  else
    update empleados set numero = coalesce(nullif(p->>'numero', '')::int, numero), nombre = upper(trim(p->>'nombre')),
           puesto = nullif(upper(trim(p->>'puesto')), ''), grupo_id = (p->>'grupo_id')::bigint, destino = v_destino,
           granja_id = case when v_destino = 'granja' then nullif(p->>'granja_id', '')::bigint end,
           area = case when v_destino in ('granja', 'actividad') then nullif(p->>'area', '')::area_productiva end,
           etiqueta = nullif(lower(trim(p->>'etiqueta')), ''), salario_semanal = (p->>'salario_semanal')::numeric, fiscal_modo = v_modo,
           fiscal_pct = nullif(p->>'fiscal_pct', '')::numeric, fiscal_monto = nullif(p->>'fiscal_monto', '')::numeric,
           infonavit_semanal = coalesce(nullif(p->>'infonavit_semanal', '')::numeric, 0),
           fecha_alta = coalesce(nullif(p->>'fecha_alta', '')::date, fecha_alta), notas = nullif(trim(p->>'notas'), ''),
           activo = coalesce((p->>'activo')::boolean, activo), empresa_factura_id = nullif(p->>'empresa_factura_id', '')::bigint,
           dado_alta = coalesce((p->>'dado_alta')::boolean, dado_alta),
           fecha_baja = case when coalesce((p->>'activo')::boolean, activo) then null else coalesce(fecha_baja, nullif(p->>'fecha_baja', '')::date, current_date) end,
           modificado_en = now()
     where id = p_id returning id into v_id;
    if v_id is null then raise exception 'No existe ese empleado'; end if;
  end if;
  return v_id;
end $$;

-- Vistas con los datos nuevos (se recrean: cambian sus columnas).
drop view if exists v_empleados;
drop view if exists v_prestamos_nomina;
drop view if exists v_nomina_renglones;


create or replace view v_prestamos_nomina with (security_invoker = true) as
with abonado as (
  select r.empleado_id, sum(r.abono_prestamo) as total from nomina_renglones r join nominas n on n.id = r.nomina_id
  where n.estado = 'aplicada' group by 1
), acum as (
  select p.*, sum(p.monto) over (partition by p.empleado_id order by p.fecha, p.id) as hasta
  from prestamos_nomina p where not p.cancelado
)
select a.id, a.empleado_id, e.numero, e.nombre, g.nombre as grupo, a.fecha, a.monto, a.abono_semanal, a.notas, a.semanas, a.inicio_descuento, a.nomina_id,
       least(a.monto, greatest(0, coalesce(ab.total, 0) - (a.hasta - a.monto))) as pagado,
       a.monto - least(a.monto, greatest(0, coalesce(ab.total, 0) - (a.hasta - a.monto))) as saldo
from acum a join empleados e on e.id = a.empleado_id join grupos_nomina g on g.id = e.grupo_id
left join abonado ab on ab.empleado_id = a.empleado_id;

create or replace function guardar_prestamo_nomina(p jsonb, p_id bigint default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint;
begin
  if not nomina_capturar() then raise exception 'No tienes permiso para la nómina'; end if;
  if nullif(p->>'empleado_id', '') is null then raise exception 'Elige el empleado'; end if;
  if coalesce(nullif(p->>'monto', '')::numeric, 0) <= 0 then raise exception 'Escribe el monto del préstamo'; end if;
  if coalesce(nullif(p->>'abono_semanal', '')::numeric, 0) <= 0 then raise exception 'Escribe el abono semanal'; end if;
  if p_id is null then
    insert into prestamos_nomina (empleado_id, fecha, monto, abono_semanal, notas, semanas, inicio_descuento)
    values ((p->>'empleado_id')::bigint, coalesce(nullif(p->>'fecha', '')::date, current_date), (p->>'monto')::numeric,
            (p->>'abono_semanal')::numeric, nullif(trim(p->>'notas'), ''), nullif(p->>'semanas', '')::int, nullif(p->>'inicio_descuento', '')::date)
    returning id into v_id;
  else
    update prestamos_nomina set fecha = coalesce(nullif(p->>'fecha', '')::date, fecha), monto = (p->>'monto')::numeric,
           abono_semanal = (p->>'abono_semanal')::numeric, notas = nullif(trim(p->>'notas'), ''),
           cancelado = coalesce((p->>'cancelado')::boolean, cancelado),
           semanas = nullif(p->>'semanas', '')::int, inicio_descuento = nullif(p->>'inicio_descuento', '')::date
     where id = p_id returning id into v_id;
  end if;
  return v_id;
end $$;

create or replace function crear_nomina(p_inicio date) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint; v_fin date := p_inicio + 6; c nomina_config; v_estado text;
begin
  if not nomina_capturar() then raise exception 'No tienes permiso para la nómina'; end if;
  if p_inicio is null then raise exception 'Elige la semana'; end if;
  select * into c from nomina_config where id = 1;
  select id, estado into v_id, v_estado from nominas where fecha_inicio = p_inicio;
  if v_id is null then
    if exists (select 1 from nominas where fecha_inicio between p_inicio - 6 and v_fin) then
      raise exception 'Ya hay una nómina que se cruza con esa semana';
    end if;
    insert into nominas (fecha_inicio, fecha_fin, semana, anio, fiscal_pct_global)
    values (p_inicio, v_fin, extract(week from p_inicio)::int, extract(isoyear from p_inicio)::int, c.fiscal_pct_global)
    returning id into v_id;
  elsif v_estado = 'aplicada' then
    return v_id;
  end if;
  insert into nomina_renglones (nomina_id, empleado_id, numero, nombre, puesto, grupo, grupo_orden, destino, granja_id, area, etiqueta,
                                salario_semanal, fiscal_modo, fiscal_pct, fiscal_monto, tarifa_domingo, tarifa_cargada, tarifa_encerrada,
                                infonavit, abono_prestamo, empresa_factura_id, razon_social, dado_alta)
  select v_id, e.id, e.numero, e.nombre, e.puesto, g.nombre, g.orden,
         coalesce(e.destino, g.destino),
         case when coalesce(e.destino, g.destino) = 'granja' then coalesce(case when e.destino is not null then e.granja_id end, g.granja_id) end,
         case when coalesce(e.destino, g.destino) in ('granja', 'actividad') then coalesce(case when e.destino is not null then e.area end, g.area)::text end,
         coalesce(e.etiqueta, g.etiqueta),
         e.salario_semanal, e.fiscal_modo, e.fiscal_pct, e.fiscal_monto,
         coalesce(g.tarifa_domingo, c.tarifa_domingo), coalesce(g.tarifa_cargada, c.tarifa_cargada), coalesce(g.tarifa_encerrada, c.tarifa_encerrada),
         e.infonavit_semanal,
         coalesce((select least(sum(p.abono_semanal), sum(p.saldo)) from v_prestamos_nomina p
                   where p.empleado_id = e.id and p.saldo > 0 and coalesce(p.inicio_descuento, p.fecha) <= v_fin), 0),
         coalesce(e.empresa_factura_id, g.empresa_factura_id), (select nombre from empresas_factura where id = coalesce(e.empresa_factura_id, g.empresa_factura_id)),
         e.dado_alta
  from empleados e join grupos_nomina g on g.id = e.grupo_id
  where e.activo and e.fecha_alta <= v_fin
    and not exists (select 1 from nomina_renglones r where r.nomina_id = v_id and r.empleado_id = e.id);
  update nomina_renglones r set (percepciones, deducciones, neto, tarjeta, efectivo, costo) =
    (select x.percepciones, x.deducciones, x.neto, x.tarjeta, x.efectivo, x.costo from nomina_calcular(r, (select fiscal_pct_global from nominas where id = v_id)) x)
  where r.nomina_id = v_id;
  return v_id;
end $$;

create or replace function guardar_nomina(p_id bigint, p_global numeric, p_renglones jsonb, p_notas text default null) returns int
language plpgsql security definer set search_path = public as $$
declare n int := 0; x jsonb; v_estado text;
begin
  if not nomina_capturar() then raise exception 'No tienes permiso para la nómina'; end if;
  select estado into v_estado from nominas where id = p_id;
  if v_estado is null then raise exception 'No existe esa nómina'; end if;
  if v_estado = 'aplicada' then raise exception 'La nómina ya está aplicada; pide al administrador que la reabra para corregirla'; end if;
  if p_global is not null and (p_global < 0 or p_global > 100) then raise exception 'El %% fiscal debe estar entre 0 y 100'; end if;
  update nominas set fiscal_pct_global = coalesce(p_global, fiscal_pct_global), notas = coalesce(p_notas, notas) where id = p_id;
  for x in select * from jsonb_array_elements(coalesce(p_renglones, '[]')) loop
    update nomina_renglones set
      faltas = coalesce(nullif(x->>'faltas', '')::numeric, 0), dias_extra = coalesce(nullif(x->>'dias_extra', '')::numeric, 0),
      domingos = coalesce(nullif(x->>'domingos', '')::int, 0), cargadas = coalesce(nullif(x->>'cargadas', '')::int, 0),
      encerradas = coalesce(nullif(x->>'encerradas', '')::int, 0), otros_extras = coalesce(nullif(x->>'otros_extras', '')::numeric, 0),
      concepto = nullif(trim(x->>'concepto'), ''),
      abono_prestamo = case when coalesce((x->>'gracia')::boolean, false) then 0 else coalesce(nullif(x->>'abono_prestamo', '')::numeric, 0) end,
      infonavit = coalesce(nullif(x->>'infonavit', '')::numeric, 0), otros_descuentos = coalesce(nullif(x->>'otros_descuentos', '')::numeric, 0),
      motivo_descuento = nullif(trim(x->>'motivo_descuento'), ''), tarjeta_manual = nullif(x->>'tarjeta_manual', '')::numeric,
      gracia = coalesce((x->>'gracia')::boolean, false), prestamo_nuevo = coalesce(nullif(x->>'prestamo_nuevo', '')::numeric, 0),
      prestamo_semanas = nullif(x->>'prestamo_semanas', '')::int, prestamo_gracia = coalesce(nullif(x->>'prestamo_gracia', '')::int, 0)
    where nomina_id = p_id and empleado_id = (x->>'empleado_id')::bigint;
    if found then n := n + 1; end if;
  end loop;
  if exists (select 1 from nomina_renglones where nomina_id = p_id and prestamo_nuevo > 0 and prestamo_semanas is null) then
    raise exception 'Escribe en cuántas semanas se paga el préstamo nuevo de %',
      (select string_agg(nombre, ', ') from nomina_renglones where nomina_id = p_id and prestamo_nuevo > 0 and prestamo_semanas is null);
  end if;
  if exists (select 1 from nomina_renglones r where r.nomina_id = p_id and not r.gracia and r.abono_prestamo >
             coalesce((select sum(p.saldo) from v_prestamos_nomina p where p.empleado_id = r.empleado_id), 0)) then
    raise exception 'Un abono es mayor que lo que el empleado debe: %',
      (select string_agg(nombre, ', ') from nomina_renglones r where r.nomina_id = p_id and r.abono_prestamo >
        coalesce((select sum(p.saldo) from v_prestamos_nomina p where p.empleado_id = r.empleado_id), 0));
  end if;
  update nomina_renglones r set (percepciones, deducciones, neto, tarjeta, efectivo, costo) =
    (select x.percepciones, x.deducciones, x.neto, x.tarjeta, x.efectivo, x.costo from nomina_calcular(r, (select fiscal_pct_global from nominas where id = p_id)) x)
  where r.nomina_id = p_id;
  return n;
end $$;

create or replace function aplicar_nomina(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare v_neg text;
begin
  if not nomina_capturar() then raise exception 'No tienes permiso para la nómina'; end if;
  if (select estado from nominas where id = p_id) is distinct from 'borrador' then raise exception 'La nómina no está en borrador'; end if;
  select string_agg(nombre, ', ') into v_neg from nomina_renglones where nomina_id = p_id and efectivo < 0;
  if v_neg is not null then raise exception 'Efectivo negativo (la tarjeta es mayor que el neto): %', v_neg; end if;
  update nominas set estado = 'aplicada', aplicada_por = auth.uid(), aplicada_en = now() where id = p_id;
  -- préstamos nuevos de la semana: se entregan con esta nómina y se empiezan a descontar después de la gracia
  insert into prestamos_nomina (empleado_id, fecha, monto, abono_semanal, semanas, inicio_descuento, notas, nomina_id)
  select r.empleado_id, n.fecha_fin, r.prestamo_nuevo, ceil(r.prestamo_nuevo / r.prestamo_semanas), r.prestamo_semanas,
         n.fecha_fin + 1 + 7 * r.prestamo_gracia, 'Préstamo en la nómina de la semana ' || n.semana, p_id
  from nomina_renglones r join nominas n on n.id = r.nomina_id
  where r.nomina_id = p_id and r.prestamo_nuevo > 0;
end $$;

create or replace function reabrir_nomina(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not es_admin() then raise exception 'Solo el administrador reabre una nómina aplicada'; end if;
  if exists (select 1 from v_prestamos_nomina where nomina_id = p_id and pagado > 0) then
    raise exception 'Un préstamo dado en esta nómina ya tiene abonos de otras semanas; reabre primero esas semanas';
  end if;
  delete from prestamos_nomina where nomina_id = p_id;
  update nominas set estado = 'borrador', aplicada_por = null, aplicada_en = null where id = p_id;
end $$;

create or replace view v_empleados with (security_invoker = true) as
select e.id, e.numero, e.nombre, e.puesto, e.grupo_id, g.nombre as grupo, g.orden as grupo_orden,
       e.destino, e.granja_id, ge.nombre as granja, e.area::text as area, e.etiqueta,
       coalesce(e.destino, g.destino) as destino_costo,
       case when e.destino is null then gg.nombre else ge.nombre end as granja_costo,
       coalesce(case when e.destino is not null then e.area end, g.area)::text as area_costo,
       coalesce(e.etiqueta, g.etiqueta) as etiqueta_costo,
       e.salario_semanal, round(e.salario_semanal / 7, 2) as salario_diario, e.fiscal_modo, e.fiscal_pct, e.fiscal_monto, e.infonavit_semanal,
       e.fecha_alta, e.fecha_baja, e.activo, e.notas, e.empresa_factura_id, e.dado_alta,
       coalesce(e.empresa_factura_id, g.empresa_factura_id) as empresa_costo, rs.nombre as razon_social,
       coalesce((select sum(p.saldo) from v_prestamos_nomina p where p.empleado_id = e.id), 0) as saldo_prestamos
from empleados e join grupos_nomina g on g.id = e.grupo_id
left join granjas ge on ge.id = e.granja_id left join granjas gg on gg.id = g.granja_id
left join empresas_factura rs on rs.id = coalesce(e.empresa_factura_id, g.empresa_factura_id);

create or replace view v_nomina_renglones with (security_invoker = true) as
select n.semana, n.anio, n.fecha_inicio, n.fecha_fin, n.estado, r.*, g.nombre as granja
from nomina_renglones r join nominas n on n.id = r.nomina_id left join granjas g on g.id = r.granja_id;

drop view if exists v_nominas;
create or replace view v_nominas with (security_invoker = true) as
select n.*, count(r.id) as empleados, coalesce(sum(r.percepciones), 0) as percepciones, coalesce(sum(r.deducciones), 0) as deducciones,
       coalesce(sum(r.neto), 0) as neto, coalesce(sum(r.tarjeta), 0) as tarjeta, coalesce(sum(r.efectivo), 0) as efectivo,
       coalesce(sum(r.abono_prestamo), 0) as abonos, coalesce(sum(r.prestamo_nuevo), 0) as prestamos_nuevos, coalesce(sum(r.costo), 0) as costo
from nominas n left join nomina_renglones r on r.nomina_id = n.id group by n.id;

-- Las semanas que ya estaban en borrador se recalculan con la fórmula nueva.
update nomina_renglones r set (percepciones, deducciones, neto, tarjeta, efectivo, costo) =
  (select x.percepciones, x.deducciones, x.neto, x.tarjeta, x.efectivo, x.costo from nomina_calcular(r, n.fiscal_pct_global) x)
from nominas n where n.id = r.nomina_id and n.estado = 'borrador';


-- >>>>>>>>>> migrations/0054_tipo_cambio_pagos.sql
-- 0054: Compras en dólares pagadas en pesos al tipo de cambio real.
--  * egreso_aplicaciones.tipo_cambio: pesos por dólar con que se pagó realmente.
--    Compra o contrato en USD desde una cuenta en pesos: monto en dólares (lo que se liquida) × tipo de cambio = pesos que salen de la cuenta.
--    Materia prima de contrato en USD (llegadas_mp.tipo_cambio): monto en pesos pagados; dólares que liquida = pesos ÷ tipo de cambio.
--  * Al pagar, el tipo de cambio de la compra / llegada pasa a ser el real (promedio de sus pagos) y el de la factura queda en
--    tipo_cambio_factura. Así cambia el COSTO: compras (almacén, granja, planta, generales) y el precio por kg de la materia prima
--    (el kárdex se recalcula). Si se borra el pago, regresa el de la factura.

alter table egreso_aplicaciones add column if not exists tipo_cambio numeric(12,6) check (tipo_cambio > 0);
alter table compras add column if not exists tipo_cambio_factura numeric(10,4);
alter table llegadas_mp add column if not exists tipo_cambio_factura numeric(10,4);

create or replace function ajustar_tc_compra(p_compra bigint) returns void
language plpgsql security definer set search_path = public as $$
declare c compras; v_pesos numeric; v_usd numeric; v_nuevo numeric; e record;
begin
  select * into c from compras where id = p_compra;
  if c.id is null or c.moneda <> 'USD' then return; end if;
  select sum(monto * tipo_cambio), sum(monto) into v_pesos, v_usd from egreso_aplicaciones where compra_id = p_compra and tipo_cambio is not null;
  v_nuevo := case when coalesce(v_usd, 0) > 0 then round(v_pesos / v_usd, 4) else c.tipo_cambio_factura end;
  if v_nuevo is null or v_nuevo = c.tipo_cambio then
    if coalesce(v_usd, 0) = 0 and c.tipo_cambio_factura is not null then update compras set tipo_cambio_factura = null where id = p_compra; end if;
    return;
  end if;
  update compras set tipo_cambio_factura = case when coalesce(v_usd, 0) > 0 then coalesce(tipo_cambio_factura, tipo_cambio) end,
                     tipo_cambio = v_nuevo
   where id = p_compra;
  -- lo que ya entró al almacén cambia de costo
  for e in select id from entradas_alm where compra_id = p_compra loop
    update entrada_alm_renglones set costo_unitario = round(costo_unitario * v_nuevo / c.tipo_cambio, 4) where entrada_id = e.id;
    perform sincronizar_alm('entrada', e.id);
  end loop;
end $$;

create or replace function ajustar_tc_llegada(p_llegada bigint) returns void
language plpgsql security definer set search_path = public as $$
declare l llegadas_mp; v_pesos numeric; v_usd numeric; v_nuevo numeric;
begin
  select * into l from llegadas_mp where id = p_llegada;
  if l.id is null or l.tipo_cambio is null then return; end if;
  select sum(monto), sum(monto / tipo_cambio) into v_pesos, v_usd from egreso_aplicaciones where llegada_id = p_llegada and tipo_cambio is not null;
  v_nuevo := case when coalesce(v_usd, 0) > 0 then round(v_pesos / v_usd, 4) else l.tipo_cambio_factura end;
  if v_nuevo is null or v_nuevo = l.tipo_cambio then
    if coalesce(v_usd, 0) = 0 and l.tipo_cambio_factura is not null then update llegadas_mp set tipo_cambio_factura = null where id = p_llegada; end if;
    return;
  end if;
  -- el precio por kg (en pesos) se ajusta al tipo de cambio real; el trigger de la llegada recalcula el kárdex
  update llegadas_mp set tipo_cambio_factura = case when coalesce(v_usd, 0) > 0 then coalesce(tipo_cambio_factura, tipo_cambio) end,
                         precio_kg = round(precio_kg * v_nuevo / l.tipo_cambio, 4), tipo_cambio = v_nuevo
   where id = p_llegada;
end $$;

create or replace function trg_tc_aplicacion() returns trigger
language plpgsql security definer set search_path = public as $$
declare r egreso_aplicaciones := case when tg_op = 'DELETE' then old else new end;
begin
  if r.compra_id is not null then perform ajustar_tc_compra(r.compra_id); end if;
  if r.llegada_id is not null then perform ajustar_tc_llegada(r.llegada_id); end if;
  if tg_op = 'UPDATE' and old.compra_id is distinct from new.compra_id and old.compra_id is not null then perform ajustar_tc_compra(old.compra_id); end if;
  if tg_op = 'UPDATE' and old.llegada_id is distinct from new.llegada_id and old.llegada_id is not null then perform ajustar_tc_llegada(old.llegada_id); end if;
  return null;
end $$;
drop trigger if exists tc_real on egreso_aplicaciones;
create trigger tc_real after insert or update or delete on egreso_aplicaciones for each row execute function trg_tc_aplicacion();

create or replace function guardar_egreso(p jsonb, p_aplicaciones jsonb default '[]', p_id bigint default null) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint := p_id; v_cuenta cuentas_bancarias; v_monto numeric := (p->>'monto')::numeric; v_aplicado numeric; x jsonb;
        v_saldo numeric; v_moneda text; v_prov bigint; v_desc numeric; v_tc numeric; v_l llegadas_mp;
begin
  if not puede_capturar('compras') then raise exception 'No tienes permiso para registrar pagos'; end if;
  select * into v_cuenta from cuentas_bancarias where id = nullif(p->>'cuenta_id', '')::bigint;
  if v_cuenta.id is null then raise exception 'Elige la cuenta de la que salió el dinero'; end if;
  if coalesce(v_monto, 0) <= 0 then raise exception 'Escribe el monto'; end if;
  if p_id is not null and (select revisado from egresos where id = p_id) and not es_admin() then
    raise exception 'El dueño ya revisó este pago; solo el administrador lo cambia';
  end if;
  -- lo aplicado en la moneda de la cuenta: una compra o contrato en dólares pagado desde pesos trae su tipo de cambio real
  select coalesce(sum(case when nullif(y->>'llegada_id', '') is null and nullif(y->>'tipo_cambio', '') is not null
                           then (y->>'monto')::numeric * (y->>'tipo_cambio')::numeric else (y->>'monto')::numeric end), 0)
    into v_aplicado from jsonb_array_elements(coalesce(p_aplicaciones, '[]')) y;
  if exists (select 1 from jsonb_array_elements(coalesce(p_aplicaciones, '[]')) y join compras c on c.id = nullif(y->>'compra_id', '')::bigint
             where c.moneda <> v_cuenta.moneda and nullif(y->>'tipo_cambio', '') is null and coalesce((y->>'monto')::numeric, 0) > 0) then
    raise exception 'La compra es en dólares y la cuenta en pesos: escribe cuántos pesos se pagaron realmente';
  end if;
  if v_aplicado > v_monto + 0.005 then raise exception 'Lo aplicado (%) es más que el pago (%)', v_aplicado, v_monto; end if;
  if v_aplicado < v_monto - 0.005 and nullif(p->>'categoria_egreso_id', '') is null then
    raise exception 'Elige la categoría del gasto (lo que no se aplica a compras)';
  end if;
  v_prov := case when nullif(p->>'proveedor_id', '') is not null or nullif(trim(p->>'proveedor_nombre'), '') is not null then proveedor_de(p) end;
  if p_id is null then
    insert into egresos (fecha, cuenta_id, monto, forma, referencia, proveedor_id, categoria_egreso_id, granja_id, area, familiar_id, beneficiario, notas)
    values (coalesce(nullif(p->>'fecha', '')::date, current_date), v_cuenta.id, v_monto, coalesce(nullif(p->>'forma', ''), 'transferencia'),
            nullif(trim(p->>'referencia'), ''), v_prov, nullif(p->>'categoria_egreso_id', '')::bigint, nullif(p->>'granja_id', '')::bigint,
            nullif(p->>'area', '')::area_productiva, nullif(p->>'familiar_id', '')::bigint, nullif(trim(p->>'beneficiario'), ''), nullif(trim(p->>'notas'), ''))
    returning id into v_id;
  else
    update egresos set fecha = coalesce(nullif(p->>'fecha', '')::date, fecha), cuenta_id = v_cuenta.id, monto = v_monto,
           forma = coalesce(nullif(p->>'forma', ''), forma), referencia = nullif(trim(p->>'referencia'), ''), proveedor_id = v_prov,
           categoria_egreso_id = nullif(p->>'categoria_egreso_id', '')::bigint, granja_id = nullif(p->>'granja_id', '')::bigint,
           area = nullif(p->>'area', '')::area_productiva, familiar_id = nullif(p->>'familiar_id', '')::bigint,
           beneficiario = nullif(trim(p->>'beneficiario'), ''), notas = nullif(trim(p->>'notas'), '')
     where id = p_id;
    if not found then raise exception 'El pago no existe'; end if;
    delete from egreso_aplicaciones where egreso_id = v_id;
  end if;
  for x in select * from jsonb_array_elements(coalesce(p_aplicaciones, '[]')) loop
    if coalesce((x->>'monto')::numeric, 0) <= 0 then continue; end if;
    v_tc := nullif(x->>'tipo_cambio', '')::numeric;
    if v_tc is not null and v_tc <= 0 then raise exception 'El tipo de cambio debe ser mayor que cero'; end if;
    if nullif(x->>'compra_id', '') is not null then
      select c.total - coalesce((select sum(a.monto + a.descuento) from egreso_aplicaciones a where a.compra_id = c.id), 0), c.moneda
        into v_saldo, v_moneda from compras c where c.id = (x->>'compra_id')::bigint;
    elsif nullif(x->>'llegada_id', '') is not null then
      select l.total - coalesce((select sum(a.monto) from egreso_aplicaciones a where a.llegada_id = l.id), 0), 'MXN'
        into v_saldo, v_moneda from llegadas_mp l where l.id = (x->>'llegada_id')::bigint;
      if v_tc is not null then   -- materia prima de contrato en dólares pagada al tipo de cambio real: se revisa en dólares
        select * into v_l from llegadas_mp where id = (x->>'llegada_id')::bigint;
        if v_l.tipo_cambio is null then raise exception 'Esa materia prima no es en dólares: no lleva tipo de cambio'; end if;
        v_saldo := (v_l.total / v_l.tipo_cambio - coalesce((select sum(a.monto / coalesce(a.tipo_cambio, v_l.tipo_cambio)) from egreso_aplicaciones a
                                                            where a.llegada_id = v_l.id), 0)) * v_tc;
      end if;
    else
      select ct.monto - coalesce((select sum(a.monto) from egreso_aplicaciones a where a.contrato_id = ct.id), 0)
                      - coalesce((select sum(a.monto + a.descuento) from egreso_aplicaciones a join compras c on c.id = a.compra_id where c.contrato_id = ct.id), 0), ct.moneda
        into v_saldo, v_moneda from contratos_proveedor ct where ct.id = (x->>'contrato_id')::bigint;
    end if;
    if v_saldo is null then raise exception 'No existe a lo que se aplica el pago'; end if;
    if v_moneda <> v_cuenta.moneda then
      if not (v_moneda = 'USD' and v_cuenta.moneda = 'MXN') then raise exception 'La cuenta es en % y la compra en %', v_cuenta.moneda, v_moneda; end if;
      if v_tc is null then raise exception 'La compra es en dólares y la cuenta en pesos: escribe cuántos pesos se pagaron realmente'; end if;
    elsif v_tc is not null and nullif(x->>'llegada_id', '') is null then
      v_tc := null;   -- misma moneda: no hay tipo de cambio que ajustar
    end if;
    v_desc := case when nullif(x->>'compra_id', '') is not null then coalesce(nullif(x->>'descuento', '')::numeric, 0) else 0 end;
    if v_desc < 0 then raise exception 'El descuento no puede ser negativo'; end if;
    if (x->>'monto')::numeric + v_desc > v_saldo + 0.005 then
      raise exception 'Se aplica % y solo se deben %', round((x->>'monto')::numeric + v_desc, 2), round(v_saldo, 2);
    end if;
    insert into egreso_aplicaciones (egreso_id, compra_id, factura_id, llegada_id, contrato_id, monto, descuento, tipo_cambio)
    values (v_id, nullif(x->>'compra_id', '')::bigint, nullif(x->>'factura_id', '')::bigint, nullif(x->>'llegada_id', '')::bigint,
            nullif(x->>'contrato_id', '')::bigint, (x->>'monto')::numeric, v_desc, v_tc);
  end loop;
  return v_id;
end $$;

drop function if exists llegadas_por_pagar(boolean);
create or replace function llegadas_por_pagar(p_todas boolean default false)
returns table (llegada_id bigint, fecha date, proveedor_id bigint, proveedor text, materia_prima text, kg_neto numeric, precio_kg numeric,
               total numeric, pagado numeric, saldo numeric, factura text, nota_id bigint, dias int, tipo_cambio numeric, saldo_usd numeric)
language sql stable security definer set search_path = public as $$
  select l.id, l.fecha, l.proveedor_id, p.nombre, m.nombre, l.kg_neto, l.precio_kg, l.total,
         coalesce(a.pagado, 0), l.total - coalesce(a.pagado, 0), l.factura, l.nota_id, current_date - l.fecha, l.tipo_cambio,
         case when l.tipo_cambio is not null then round(l.total / l.tipo_cambio - coalesce(a.usd, 0), 2) end
  from llegadas_mp l join materias_primas m on m.id = l.materia_prima_id left join proveedores p on p.id = l.proveedor_id
  left join (select x.llegada_id, sum(x.monto) as pagado, sum(x.monto / coalesce(x.tipo_cambio, ll.tipo_cambio)) as usd
             from egreso_aplicaciones x join llegadas_mp ll on ll.id = x.llegada_id group by 1) a on a.llegada_id = l.id
  where (puede_ver('compras') or soy_revisor_pagos()) and (p_todas or l.total - coalesce(a.pagado, 0) > 0.005)
  order by l.fecha, l.id;
$$;

drop view if exists v_compras_tc;
create view v_compras_tc with (security_invoker = true) as
select id as compra_id, tipo_cambio_factura, tipo_cambio as tipo_cambio_real from compras where tipo_cambio_factura is not null;

do $$ begin
  revoke execute on function ajustar_tc_compra(bigint), ajustar_tc_llegada(bigint) from anon, authenticated;
end $$;

-- >>>>>>>>>> migrations/0055_nomina_historica.sql
-- 0055: Nóminas históricas (cargadas del Excel de RH): cuentan en costos y en el historial, pero sus abonos NO bajan los préstamos
-- (los préstamos se dan de alta con lo que se debe hoy). Se cargan con el archivo de historia que genera scripts/generar_nomina_historia.py.
alter table nominas add column if not exists historica boolean not null default false;

drop view if exists v_nominas;
create or replace view v_nominas with (security_invoker = true) as
select n.*, count(r.id) as empleados, coalesce(sum(r.percepciones), 0) as percepciones, coalesce(sum(r.deducciones), 0) as deducciones,
       coalesce(sum(r.neto), 0) as neto, coalesce(sum(r.tarjeta), 0) as tarjeta, coalesce(sum(r.efectivo), 0) as efectivo,
       coalesce(sum(r.abono_prestamo), 0) as abonos, coalesce(sum(r.prestamo_nuevo), 0) as prestamos_nuevos, coalesce(sum(r.costo), 0) as costo
from nominas n left join nomina_renglones r on r.nomina_id = n.id group by n.id;

drop view if exists v_empleados;
drop view if exists v_prestamos_nomina;
create or replace view v_prestamos_nomina with (security_invoker = true) as
with abonado as (
  select r.empleado_id, sum(r.abono_prestamo) as total from nomina_renglones r join nominas n on n.id = r.nomina_id
  where n.estado = 'aplicada' and not n.historica group by 1
), acum as (
  select p.*, sum(p.monto) over (partition by p.empleado_id order by p.fecha, p.id) as hasta
  from prestamos_nomina p where not p.cancelado
)
select a.id, a.empleado_id, e.numero, e.nombre, g.nombre as grupo, a.fecha, a.monto, a.abono_semanal, a.notas, a.semanas, a.inicio_descuento, a.nomina_id,
       least(a.monto, greatest(0, coalesce(ab.total, 0) - (a.hasta - a.monto))) as pagado,
       a.monto - least(a.monto, greatest(0, coalesce(ab.total, 0) - (a.hasta - a.monto))) as saldo
from acum a join empleados e on e.id = a.empleado_id join grupos_nomina g on g.id = e.grupo_id
left join abonado ab on ab.empleado_id = a.empleado_id;

create or replace view v_empleados with (security_invoker = true) as
select e.id, e.numero, e.nombre, e.puesto, e.grupo_id, g.nombre as grupo, g.orden as grupo_orden,
       e.destino, e.granja_id, ge.nombre as granja, e.area::text as area, e.etiqueta,
       coalesce(e.destino, g.destino) as destino_costo,
       case when e.destino is null then gg.nombre else ge.nombre end as granja_costo,
       coalesce(case when e.destino is not null then e.area end, g.area)::text as area_costo,
       coalesce(e.etiqueta, g.etiqueta) as etiqueta_costo,
       e.salario_semanal, round(e.salario_semanal / 7, 2) as salario_diario, e.fiscal_modo, e.fiscal_pct, e.fiscal_monto, e.infonavit_semanal,
       e.fecha_alta, e.fecha_baja, e.activo, e.notas, e.empresa_factura_id, e.dado_alta,
       coalesce(e.empresa_factura_id, g.empresa_factura_id) as empresa_costo, rs.nombre as razon_social,
       coalesce((select sum(p.saldo) from v_prestamos_nomina p where p.empleado_id = e.id), 0) as saldo_prestamos
from empleados e join grupos_nomina g on g.id = e.grupo_id
left join granjas ge on ge.id = e.granja_id left join granjas gg on gg.id = g.granja_id
left join empresas_factura rs on rs.id = coalesce(e.empresa_factura_id, g.empresa_factura_id);

-- >>>>>>>>>> migrations/0056_nombres_alternos.sql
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

-- >>>>>>>>>> migrations/0057_productos_repetidos.sql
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
