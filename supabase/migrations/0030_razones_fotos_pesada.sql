-- =====================================================================
-- 0030_razones_fotos_pesada.sql — Razones sociales con su nombre completo; foto de la pesada en las ventas
--
--   Razones sociales: Pecuaria Real Victoria, Carlos Humberto Martínez Ontiveros y Agropecuaria Maront (las ventas ya
--   capturadas conservan su razón social, solo cambia el nombre).
--   ventas.fotos_pesada: rutas de las fotos del ticket o la báscula (huevo, cerdo, ganado, borregos) en Storage,
--   bucket privado 'pesadas'. La página reduce cada foto antes de subirla. Repetible.
-- =====================================================================

update empresas_factura set nombre = 'Carlos Humberto Martínez Ontiveros' where nombre in ('Humberto Martínez', 'Humberto Martinez');
update empresas_factura set nombre = 'Agropecuaria Maront' where nombre = 'Maront';
insert into empresas_factura (nombre)
select x from unnest(array['Pecuaria Real Victoria', 'Carlos Humberto Martínez Ontiveros', 'Agropecuaria Maront']) x
where not exists (select 1 from empresas_factura where nombre = x);

alter table ventas add column if not exists fotos_pesada text[] not null default '{}';

do $$ begin
  if exists (select 1 from information_schema.schemata where schema_name = 'storage') then
    insert into storage.buckets (id, name, public) values ('pesadas', 'pesadas', false) on conflict (id) do nothing;
    drop policy if exists pesadas_leer on storage.objects;
    drop policy if exists pesadas_subir on storage.objects;
    execute $p$create policy pesadas_leer on storage.objects for select to authenticated
      using (bucket_id = 'pesadas' and (puede_ver('cobranza') or puede_ver('ventas_huevo') or puede_ver('ventas_cerdo')
                                        or puede_ver('ventas_ganado') or puede_ver('ventas_borrego')))$p$;
    execute $p$create policy pesadas_subir on storage.objects for insert to authenticated
      with check (bucket_id = 'pesadas' and puede_capturar_ventas())$p$;
  end if;
end $$;
