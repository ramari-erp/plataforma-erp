-- 0049: Cerdos sitio 1 — resumen semanal de productividad y costo por lechón destetado (formato "Costo de Producción" Nutrix).
--  * Módulo 'cerdos' activo (grupo Cerdos). Escritura por guardar_cerdos_semana() (permiso 'cerdos' + granja permitida).
--  * cerdos_semana: una fila por granja y semana (fecha = cierre de la semana): hembras, partos, nacidos vivos/muertos/momias,
--    destetados, kg al destete, edad al destete, muertes de lechón en maternidad, hembras de desecho.
--  * formulas.sitio_cerdos: 'sitio 1' (gestación, lactancia, reemplazos, preiniciadores/churro) o 'sitio 2-3' (iniciador en adelante).
--    El administrador lo puede cambiar en la fórmula.
--  * calidades_venta.desecho_sitio1: ventas de cerdo de esas calidades (hembras de desecho, lechonas de 2ª) se RESTAN al costo de sitio 1.
--  * costo_sitio1(desde, hasta) → json por granja: costo de sitio 1 por rubro y tipo, alimento por etapa, ventas de desecho y productividad.
--    Reparto en granjas con sitio 1 y sitio 2-3 (Durazno, La Red, Palenque): alimento por la fórmula de cada orden; lo demás de cerdos
--    de la granja (almacén, compras, generales repartidos) en proporción a los kg de alimento de cada sitio. Sin alimento en el
--    periodo: todo a sitio 1 si la granja solo tiene casetas de sitio 1, si no queda "sin repartir entre sitios".

update modulos set activo = true, grupo = 'Cerdos', orden = 32, nombre = 'Cerdos (sitio 1: productividad semanal)' where codigo = 'cerdos';
insert into modulos (codigo, nombre, orden, activo, grupo)
select 'cerdos', 'Cerdos (sitio 1: productividad semanal)', 32, true, 'Cerdos' where not exists (select 1 from modulos where codigo = 'cerdos');

alter table formulas add column if not exists sitio_cerdos text check (sitio_cerdos in ('sitio 1', 'sitio 2-3'));
update formulas set sitio_cerdos = case
    when lower(coalesce(etapa, '') || ' ' || nombre) ~ '(gestaci|lactanc|reemplazo|preinic|churro|power feed)' then 'sitio 1'
    else 'sitio 2-3' end
where especie = 'cerdos' and sitio_cerdos is null;

alter table calidades_venta add column if not exists desecho_sitio1 boolean not null default false;

create table if not exists cerdos_semana (
  id bigint generated always as identity primary key,
  granja_id bigint not null references granjas(id),
  fecha date not null,                      -- cierre de la semana
  hembras int,                              -- inventario de hembras al cierre (incluye primerizas servidas)
  partos int,
  nacidos_vivos int,
  nacidos_muertos int,
  momias int,
  muertes_lactancia int,                    -- lechones muertos en maternidad
  destetados int,
  kg_destetados numeric(12,2),              -- peso total de lo destetado
  edad_destete numeric(5,1),                -- días promedio
  hembras_desecho int,
  servicios int,
  notas text,
  capturado_por uuid references auth.users(id) default auth.uid(),
  capturado_en timestamptz not null default now(),
  modificado_en timestamptz,
  unique (granja_id, fecha)
);
select aplicar_seguridad('cerdos_semana', 'cerdos');
drop policy if exists leer on cerdos_semana;
create policy leer on cerdos_semana for select to authenticated using (puede_ver('cerdos') or puede_ver('costos'));

create or replace function guardar_cerdos_semana(p jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_id bigint; v_granja bigint := nullif(p->>'granja_id', '')::bigint; v_fecha date := nullif(p->>'fecha', '')::date;
  n jsonb := '{}'; k text;
begin
  if v_granja is null or v_fecha is null then raise exception 'Falta la granja o la fecha'; end if;
  if not (puede_capturar('cerdos') and granja_permitida(v_granja)) then raise exception 'No tienes permiso para capturar cerdos en esta granja'; end if;
  if v_fecha > current_date then raise exception 'La fecha no puede ser futura'; end if;
  foreach k in array array['hembras', 'partos', 'nacidos_vivos', 'nacidos_muertos', 'momias', 'muertes_lactancia', 'destetados', 'hembras_desecho', 'servicios'] loop
    if nullif(p->>k, '') is not null and (p->>k)::numeric < 0 then raise exception 'No se permiten números negativos'; end if;
  end loop;
  if nullif(p->>'kg_destetados', '') is not null and nullif(p->>'destetados', '') is null then raise exception 'Captura cuántos lechones se destetaron'; end if;
  if nullif(p->>'destetados', '')::int > 0 and nullif(p->>'kg_destetados', '') is not null
     and (p->>'kg_destetados')::numeric / (p->>'destetados')::int not between 2 and 15 then
    raise exception 'El peso promedio al destete (%) no es lógico: revisa los kg', round((p->>'kg_destetados')::numeric / (p->>'destetados')::int, 2);
  end if;
  insert into cerdos_semana (granja_id, fecha, hembras, partos, nacidos_vivos, nacidos_muertos, momias, muertes_lactancia, destetados,
                             kg_destetados, edad_destete, hembras_desecho, servicios, notas)
  values (v_granja, v_fecha, nullif(p->>'hembras', '')::int, nullif(p->>'partos', '')::int, nullif(p->>'nacidos_vivos', '')::int,
          nullif(p->>'nacidos_muertos', '')::int, nullif(p->>'momias', '')::int, nullif(p->>'muertes_lactancia', '')::int,
          nullif(p->>'destetados', '')::int, nullif(p->>'kg_destetados', '')::numeric, nullif(p->>'edad_destete', '')::numeric,
          nullif(p->>'hembras_desecho', '')::int, nullif(p->>'servicios', '')::int, nullif(p->>'notas', ''))
  on conflict (granja_id, fecha) do update set hembras = excluded.hembras, partos = excluded.partos, nacidos_vivos = excluded.nacidos_vivos,
    nacidos_muertos = excluded.nacidos_muertos, momias = excluded.momias, muertes_lactancia = excluded.muertes_lactancia,
    destetados = excluded.destetados, kg_destetados = excluded.kg_destetados, edad_destete = excluded.edad_destete,
    hembras_desecho = excluded.hembras_desecho, servicios = excluded.servicios, notas = excluded.notas, modificado_en = now()
  returning id into v_id;
  return v_id;
end $$;

create or replace function eliminar_cerdos_semana(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare v cerdos_semana;
begin
  select * into v from cerdos_semana where id = p_id;
  if v.id is null then raise exception 'No existe ese registro'; end if;
  if not (puede_capturar('cerdos') and granja_permitida(v.granja_id)) then raise exception 'No tienes permiso'; end if;
  delete from cerdos_semana where id = p_id;
end $$;

create or replace function fijar_sitio_formula(p_formula bigint, p_sitio text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not es_admin() then raise exception 'Solo el administrador cambia el sitio de una fórmula'; end if;
  if p_sitio is not null and p_sitio not in ('sitio 1', 'sitio 2-3') then raise exception 'Sitio no válido'; end if;
  update formulas set sitio_cerdos = p_sitio where id = p_formula and especie = 'cerdos';
end $$;

create or replace function fijar_desecho_sitio1(p_especie text, p_nombre text, p_valor boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not es_admin() then raise exception 'Solo el administrador cambia esta opción'; end if;
  update calidades_venta set desecho_sitio1 = coalesce(p_valor, false) where especie = p_especie and nombre = p_nombre;
end $$;

-- Granjas con sitio 1: tienen casetas de maternidad/gestación o capturas semanales.
create or replace function granjas_sitio1() returns table (granja_id bigint, granja text, solo_sitio1 boolean)
language sql stable security definer set search_path = public as $$
  select g.id, g.nombre,
         not exists (select 1 from casetas c where c.granja_id = g.id and c.area = 'cerdos' and c.activa
                     and coalesce(c.uso, '') !~* '(maternidad|gestaci|reemplazo)')
  from granjas g
  where g.activa and (exists (select 1 from casetas c where c.granja_id = g.id and c.area = 'cerdos' and c.uso ~* '(maternidad|gestaci)')
                      or exists (select 1 from cerdos_semana s where s.granja_id = g.id))
  order by g.nombre;
$$;

create or replace function costo_sitio1(p_desde date, p_hasta date) returns json
language plpgsql stable security definer set search_path = public as $$
declare r record; v_out jsonb := '[]'; v_costos jsonb; v_alim jsonb; v_prod jsonb; v_desecho jsonb;
  kg_s1 numeric; kg_tot numeric; imp_s1 numeric; imp_tot numeric; f numeric;
begin
  if not (puede_ver('costos') or puede_ver('cerdos')) then raise exception 'No tienes permiso para ver costos'; end if;
  for r in select * from granjas_sitio1() loop
    -- alimento de cerdos que recibió la granja, por fórmula
    select coalesce(sum(o.kg_producidos) filter (where coalesce(fo.sitio_cerdos, 'sitio 2-3') = 'sitio 1'), 0), coalesce(sum(o.kg_producidos), 0),
           coalesce(sum(o.costo_mp) filter (where coalesce(fo.sitio_cerdos, 'sitio 2-3') = 'sitio 1'), 0), coalesce(sum(o.costo_mp), 0),
           coalesce(jsonb_agg(jsonb_build_object('etapa', coalesce(fo.etapa, fo.nombre), 'formula', fo.nombre, 'kg', o.kg_producidos, 'importe', o.costo_mp))
                    filter (where coalesce(fo.sitio_cerdos, 'sitio 2-3') = 'sitio 1'), '[]')
      into kg_s1, kg_tot, imp_s1, imp_tot, v_alim
    from v_ordenes o join formulas fo on fo.id = o.formula_id
    where o.granja_id = r.granja_id and o.area = 'cerdos' and o.fecha between p_desde and p_hasta;
    f := case when kg_tot > 0 then kg_s1 / kg_tot when r.solo_sitio1 then 1 else null end;

    -- costos de cerdos de la granja (todos los tipos) menos el alimento de órdenes, repartidos por f; más el alimento de sitio 1
    select coalesce(jsonb_agg(jsonb_build_object('tipo', x.tipo, 'rubro', x.rubro, 'importe', x.importe)), '[]') into v_costos
    from (
      select d.tipo, d.rubro,
             round(case when d.tipo = 'directo' and d.rubro = 'alimento'
                        then imp_s1 + greatest(sum(d.importe) - imp_tot, 0) * coalesce(f, 1)
                        else sum(d.importe) * coalesce(f, 1) end, 2) as importe
      from costos_detalle(p_desde, p_hasta) d
      where d.actividad = 'cerdos' and d.granja_id = r.granja_id
      group by d.tipo, d.rubro
    ) x where x.importe <> 0;
    if imp_s1 > 0 and not exists (select 1 from jsonb_array_elements(v_costos) e where e->>'tipo' = 'directo' and e->>'rubro' = 'alimento') then
      v_costos := v_costos || jsonb_build_array(jsonb_build_object('tipo', 'directo', 'rubro', 'alimento', 'importe', imp_s1));
    end if;

    select jsonb_build_object('semanas', count(*), 'hembras', round(avg(hembras), 0), 'partos', sum(partos), 'nacidos_vivos', sum(nacidos_vivos),
             'nacidos_muertos', sum(nacidos_muertos), 'momias', sum(momias), 'muertes_lactancia', sum(muertes_lactancia),
             'destetados', sum(destetados), 'kg_destetados', sum(kg_destetados),
             'edad_destete', round(sum(edad_destete * destetados) / nullif(sum(destetados) filter (where edad_destete is not null), 0), 1),
             'hembras_desecho', sum(hembras_desecho), 'servicios', sum(servicios))
      into v_prod from cerdos_semana where granja_id = r.granja_id and fecha between p_desde and p_hasta;

    select jsonb_build_object('importe', coalesce(round(sum(vr.importe * coalesce(case when v.moneda = 'USD' then v.tipo_cambio end, 1)), 2), 0),
             'cabezas', coalesce(sum(vr.cantidad), 0), 'kg', coalesce(sum(vr.kg_netos), 0))
      into v_desecho
    from ventas v join v_venta_renglones vr on vr.venta_id = v.id
    join calidades_venta cv on cv.especie = 'cerdo' and cv.nombre = vr.calidad and cv.desecho_sitio1
    where vr.granja_id = r.granja_id and v.fecha between p_desde and p_hasta;

    v_out := v_out || jsonb_build_array(jsonb_build_object('granja_id', r.granja_id, 'granja', r.granja, 'solo_sitio1', r.solo_sitio1,
      'fraccion', f, 'kg_alimento_s1', kg_s1, 'kg_alimento_cerdos', kg_tot, 'costos', v_costos, 'alimento', v_alim,
      'produccion', v_prod, 'desecho', v_desecho));
  end loop;
  return v_out::json;
end $$;

-- Respaldo mensual con la hoja de cerdos.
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
    'Cerdos semanal',      (select coalesce(json_agg(x order by x.fecha, x.granja), '[]') from (
                              select s.fecha, g.nombre as granja, s.hembras, s.partos, s.nacidos_vivos, s.nacidos_muertos, s.momias, s.muertes_lactancia,
                                     s.destetados, s.kg_destetados, s.edad_destete, s.hembras_desecho, s.servicios, s.notas
                              from cerdos_semana s join granjas g on g.id = s.granja_id where s.fecha between p_desde and p_hasta) x),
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
  revoke execute on function costo_sitio1(date, date), granjas_sitio1(), guardar_cerdos_semana(jsonb), eliminar_cerdos_semana(bigint),
    fijar_sitio_formula(bigint, text), fijar_desecho_sitio1(text, text, boolean) from anon;
end $$;
