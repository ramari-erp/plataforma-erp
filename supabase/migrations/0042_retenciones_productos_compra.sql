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
