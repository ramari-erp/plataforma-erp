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
