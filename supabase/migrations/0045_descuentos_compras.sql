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
