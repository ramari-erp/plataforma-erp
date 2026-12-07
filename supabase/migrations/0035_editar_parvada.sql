-- =====================================================================
-- 0035_editar_parvada.sql — Edición completa de una parvada, solo para el administrador.
--
--   editar_parvada(lote, p): nombre, granja, fechas de llegada y cierre, etapa, línea, nacimiento, pollitas recibidas,
--   costo de compra, fecha de traslado, valor por ave y su fecha, desecho, semana de desecho, kg que le quedan y notas.
--   No cambia el inventario de aves (eso va con movimientos y ajustes). kg vacío en postura = se calcula con la curva.
-- =====================================================================

create or replace function editar_parvada(p_lote bigint, p jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare v_etapa text := coalesce(nullif(p->>'etapa', ''), (select etapa from parvadas where lote_id = p_lote));
begin
  if not es_admin() then raise exception 'Solo el administrador edita los datos de la parvada'; end if;
  if not exists (select 1 from parvadas where lote_id = p_lote) then raise exception 'La parvada no existe'; end if;
  if v_etapa not in ('crianza', 'postura', 'cerrada') then raise exception 'Etapa no válida'; end if;
  if nullif(trim(p->>'codigo'), '') is null then raise exception 'Escribe el nombre de la parvada'; end if;
  update lotes set codigo = upper(trim(p->>'codigo')),
         granja_id = coalesce(nullif(p->>'granja_id', '')::bigint, granja_id),
         fecha_inicio = nullif(p->>'fecha_inicio', '')::date,
         fecha_cierre = nullif(p->>'fecha_cierre', '')::date
   where id = p_lote;
  update parvadas set etapa = v_etapa,
         linea_genetica = nullif(trim(p->>'linea_genetica'), ''),
         fecha_nacimiento = nullif(p->>'fecha_nacimiento', '')::date,
         aves_recibidas = nullif(p->>'aves_recibidas', '')::int,
         costo_compra = nullif(p->>'costo_compra', '')::numeric,
         fecha_traslado = nullif(p->>'fecha_traslado', '')::date,
         costo_ave_inicio = nullif(p->>'costo_ave_inicio', '')::numeric,
         fecha_valor = case when nullif(p->>'costo_ave_inicio', '') is null then null
                            else coalesce(nullif(p->>'fecha_valor', '')::date, nullif(p->>'fecha_traslado', '')::date, current_date) end,
         valor_desecho_ave = coalesce(nullif(p->>'valor_desecho_ave', '')::numeric, valor_desecho_ave),
         semana_desecho = coalesce(nullif(p->>'semana_desecho', '')::int, semana_desecho),
         notas = nullif(trim(p->>'notas'), '')
   where lote_id = p_lote;
  update parvadas set kg_huevo_ave = coalesce(nullif(p->>'kg_huevo_ave', '')::numeric,
           kg_esperados_curva(p_lote, coalesce(fecha_valor, fecha_traslado, current_date)), kg_huevo_ave)
   where lote_id = p_lote;
end $$;
revoke execute on function editar_parvada(bigint, jsonb) from anon;
