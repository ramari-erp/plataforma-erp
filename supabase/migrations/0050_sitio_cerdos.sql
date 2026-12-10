-- 0050: Sitio de cerdos en los destinos (sitio 1, sitio 2, sitio 3 o general cerdo = null).
--  * Columna `sitio` en ordenes_produccion, compras, egresos, salidas_alm, pedidos_alm, gastos_granja y venta_renglones.
--    Solo aplica cuando el área es cerdos. La pantalla la fija justo después de guardar con fijar_sitio_cerdos() /
--    fijar_sitio_venta() (las funciones de guardado no cambian).
--  * Orden de alimento: el sitio de la orden manda; sin sitio, el de la fórmula (formulas.sitio_cerdos).
--  * costo_sitio1(): lo que trae sitio va completo a su sitio; lo "general cerdo" se reparte por kg de alimento de sitio 1.
--  * Desecho de sitio 1: C2, Caídas, Línea y Chiclanes (C1.5 no, a veces sí: se marca con el sitio del renglón de la venta).
--    Cuenta si el renglón dice sitio 1, o si no tiene sitio y la granja solo tiene sitio 1 o es Línea (hembras: siempre sitio 1). Las demás quedan "sin sitio" (aviso).

do $$
declare t text;
begin
  foreach t in array array['ordenes_produccion', 'compras', 'egresos', 'salidas_alm', 'pedidos_alm', 'gastos_granja', 'venta_renglones'] loop
    execute format('alter table %I add column if not exists sitio text check (sitio in (''sitio 1'', ''sitio 2'', ''sitio 3''))', t);
  end loop;
end $$;

update calidades_venta set desecho_sitio1 = nombre in ('C2', 'Caídas', 'Línea', 'Chiclanes') where especie = 'cerdo';

create or replace function fijar_sitio_cerdos(p_tabla text, p_id bigint, p_sitio text) returns void
language plpgsql security definer set search_path = public as $$
declare v_area text; v_ok boolean; v_sitio text := nullif(trim(coalesce(p_sitio, '')), '');
begin
  if v_sitio is not null and v_sitio not in ('sitio 1', 'sitio 2', 'sitio 3') then raise exception 'Sitio no válido: %', v_sitio; end if;
  if p_tabla = 'ordenes_produccion' then
    select area::text, puede_capturar('planta') into v_area, v_ok from ordenes_produccion where id = p_id;
  elsif p_tabla = 'compras' then
    select area::text, puede_capturar('compras') into v_area, v_ok from compras where id = p_id;
  elsif p_tabla = 'egresos' then
    select area::text, puede_capturar('compras') into v_area, v_ok from egresos where id = p_id;
  elsif p_tabla = 'salidas_alm' then
    select area::text, almacen_capturar(almacen_id) into v_area, v_ok from salidas_alm where id = p_id;
  elsif p_tabla = 'pedidos_alm' then
    select area::text, pedido_granja_ok(granja_id, true) into v_area, v_ok from pedidos_alm where id = p_id;
  elsif p_tabla = 'gastos_granja' then
    select area::text, puede_capturar('aves') or puede_capturar('cerdos') into v_area, v_ok from gastos_granja where id = p_id;
  else
    raise exception 'Tabla no válida: %', p_tabla;
  end if;
  if v_ok is null then raise exception 'No existe ese registro'; end if;
  if not v_ok then raise exception 'No tienes permiso para cambiar este registro'; end if;
  if v_sitio is not null and coalesce(v_area, '') <> 'cerdos' then raise exception 'El sitio solo aplica cuando el área es cerdos'; end if;
  execute format('update %I set sitio = $1 where id = $2', p_tabla) using v_sitio, p_id;
end $$;

-- Sitio de cada renglón de una venta de cerdo, en el mismo orden en que se mandaron los renglones (null = general cerdo).
create or replace function fijar_sitio_venta(p_venta bigint, p_sitios jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare v_especie text;
begin
  select especie into v_especie from ventas where id = p_venta;
  if v_especie is null then raise exception 'No existe la venta'; end if;
  if v_especie <> 'cerdo' then return; end if;
  if not puede_capturar('ventas_cerdo') then raise exception 'No tienes permiso para cambiar ventas de cerdo'; end if;
  if exists (select 1 from jsonb_array_elements_text(coalesce(p_sitios, '[]')) s where nullif(s, '') is not null and s not in ('sitio 1', 'sitio 2', 'sitio 3')) then
    raise exception 'Sitio no válido';
  end if;
  update venta_renglones r set sitio = nullif(s.sitio, '')
  from (select id, row_number() over (order by id) as n from venta_renglones where venta_id = p_venta) o
  join (select value as sitio, ordinality as n from jsonb_array_elements_text(coalesce(p_sitios, '[]')) with ordinality) s on s.n = o.n
  where r.id = o.id;
end $$;

create or replace function costo_sitio1(p_desde date, p_hasta date) returns json
language plpgsql stable security definer set search_path = public as $$
declare r record; v_out jsonb := '[]'; v_costos jsonb; v_alim jsonb; v_prod jsonb; v_desecho jsonb;
  kg_s1 numeric; kg_tot numeric; f numeric; v_general numeric;
begin
  if not (puede_ver('costos') or puede_ver('cerdos')) then raise exception 'No tienes permiso para ver costos'; end if;
  for r in select * from granjas_sitio1() loop
    -- Entradas de cerdos de la granja con su sitio: 's1', 'otro' o null (general cerdo). Una sola instrucción (función stable: sin tablas temporales).
    with e as (
      select e.rubro, e.importe, e.origen, case when e.origen = 'orden' then e.cantidad end as kg, coalesce(fo.etapa, fo.nombre) as etapa, fo.nombre as formula,
             case coalesce(o.sitio, s.sitio, pe.sitio, g.sitio, c.sitio, x.sitio,
                           case when e.origen = 'orden' then case fo.sitio_cerdos when 'sitio 1' then 'sitio 1' when 'sitio 2-3' then 'sitio 2' end end)
                  when 'sitio 1' then 's1' when 'sitio 2' then 'otro' when 'sitio 3' then 'otro' end as s
      from entradas_granja(r.granja_id, p_desde, p_hasta) e
      left join ordenes_produccion o on e.origen = 'orden' and o.id = e.origen_id
      left join formulas fo on fo.id = o.formula_id
      left join salidas_alm s on e.origen = 'salida' and s.id = e.origen_id
      left join pedidos_alm pe on e.origen = 'pedido' and pe.id = e.origen_id
      left join gastos_granja g on e.origen = 'gasto' and g.id = e.origen_id
      left join compras c on e.origen = 'compra' and c.id = e.origen_id
      left join egresos x on e.origen = 'egreso' and x.id = e.origen_id
      where e.area = 'cerdos' and e.carga_costo and (coalesce(e.importe, 0) <> 0 or e.origen = 'orden')
    ),
    k as (select coalesce(sum(kg) filter (where s = 's1'), 0) as kg_s1, coalesce(sum(kg), 0) as kg_tot from e where origen = 'orden'),
    fr as (select k.*, case when k.kg_tot > 0 then k.kg_s1 / k.kg_tot when r.solo_sitio1 then 1 end as f from k)
    select fr.kg_s1, fr.kg_tot, fr.f,
           (select coalesce(sum(importe), 0) from e where s is null),
           (select coalesce(jsonb_agg(jsonb_build_object('etapa', etapa, 'formula', formula, 'kg', kg, 'importe', importe)), '[]') from e where origen = 'orden' and s = 's1'),
           (select coalesce(jsonb_agg(jsonb_build_object('tipo', 'directo', 'rubro', d.rubro, 'importe', d.importe)), '[]')
              from (select rubro, round(coalesce(sum(importe) filter (where s = 's1'), 0) + coalesce(sum(importe) filter (where s is null), 0) * coalesce(fr.f, 1), 2) as importe
                    from e group by rubro) d where d.importe <> 0)
      into kg_s1, kg_tot, f, v_general, v_alim, v_costos
    from fr;
    -- Lo que no es directo (general de granja, planta, generales de empresa) se reparte por la parte de sitio 1.
    v_costos := v_costos || coalesce((select jsonb_agg(jsonb_build_object('tipo', t.tipo, 'rubro', t.rubro, 'importe', t.importe))
      from (select d.tipo, d.rubro, round(sum(d.importe) * coalesce(f, 1), 2) as importe from costos_detalle(p_desde, p_hasta) d
            where d.actividad = 'cerdos' and d.granja_id = r.granja_id and d.tipo <> 'directo' group by d.tipo, d.rubro) t where t.importe <> 0), '[]');

    select jsonb_build_object('semanas', count(*), 'hembras', round(avg(hembras), 0), 'partos', sum(partos), 'nacidos_vivos', sum(nacidos_vivos),
             'nacidos_muertos', sum(nacidos_muertos), 'momias', sum(momias), 'muertes_lactancia', sum(muertes_lactancia),
             'destetados', sum(destetados), 'kg_destetados', sum(kg_destetados),
             'edad_destete', round(sum(edad_destete * destetados) / nullif(sum(destetados) filter (where edad_destete is not null), 0), 1),
             'hembras_desecho', sum(hembras_desecho), 'servicios', sum(servicios))
      into v_prod from cerdos_semana where granja_id = r.granja_id and fecha between p_desde and p_hasta;

    select jsonb_build_object(
             'importe', coalesce(round(sum(vr.importe * tc) filter (where s1), 2), 0),
             'cabezas', coalesce(sum(vr.cantidad) filter (where s1), 0), 'kg', coalesce(sum(vr.kg_netos) filter (where s1), 0),
             'sin_sitio', coalesce(round(sum(vr.importe * tc) filter (where sin), 2), 0))
      into v_desecho
    from (select vr.*, coalesce(case when v.moneda = 'USD' then v.tipo_cambio end, 1) as tc,
                 (rr.sitio = 'sitio 1' or (rr.sitio is null and (r.solo_sitio1 or vr.calidad = 'Línea'))) as s1,
                 (rr.sitio is null and not r.solo_sitio1 and vr.calidad <> 'Línea') as sin
          from ventas v join v_venta_renglones vr on vr.venta_id = v.id join venta_renglones rr on rr.id = vr.id
          join calidades_venta cv on cv.especie = 'cerdo' and cv.nombre = vr.calidad and cv.desecho_sitio1
          where v.especie = 'cerdo' and vr.granja_id = r.granja_id and v.fecha between p_desde and p_hasta) vr;

    v_out := v_out || jsonb_build_array(jsonb_build_object('granja_id', r.granja_id, 'granja', r.granja, 'solo_sitio1', r.solo_sitio1,
      'fraccion', f, 'kg_alimento_s1', kg_s1, 'kg_alimento_cerdos', kg_tot, 'general_cerdo', v_general, 'costos', v_costos, 'alimento', v_alim,
      'produccion', v_prod, 'desecho', v_desecho));
  end loop;
  return v_out::json;
end $$;

do $$ begin
  revoke execute on function fijar_sitio_cerdos(text, bigint, text), fijar_sitio_venta(bigint, jsonb) from anon;
end $$;
