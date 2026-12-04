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
