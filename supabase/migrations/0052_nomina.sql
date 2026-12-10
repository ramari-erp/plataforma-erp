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
