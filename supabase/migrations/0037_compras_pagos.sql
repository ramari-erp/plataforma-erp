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
