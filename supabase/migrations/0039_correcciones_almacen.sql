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
