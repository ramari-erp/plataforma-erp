-- 0050: Quita lo de cerdos sitio 1 (0049). Se rehará más completo cuando empiece el módulo de cerdos.
-- Repetible: si la 0049 no se corrió, no pasa nada.

drop function if exists costo_sitio1(date, date);
drop function if exists granjas_sitio1();
drop function if exists guardar_cerdos_semana(jsonb);
drop function if exists eliminar_cerdos_semana(bigint);
drop function if exists fijar_sitio_formula(bigint, text);
drop function if exists fijar_desecho_sitio1(text, text, boolean);
drop table if exists cerdos_semana;
alter table formulas drop column if exists sitio_cerdos;
alter table calidades_venta drop column if exists desecho_sitio1;
update modulos set nombre = 'Cerdos', grupo = 'Próximamente', orden = 53 where codigo = 'cerdos';

-- Respaldo mensual otra vez sin la hoja de cerdos (como en 0046).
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
