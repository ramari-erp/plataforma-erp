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
