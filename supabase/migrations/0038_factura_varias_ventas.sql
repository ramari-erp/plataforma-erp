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
