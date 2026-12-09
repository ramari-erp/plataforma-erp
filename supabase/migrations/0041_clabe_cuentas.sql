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
