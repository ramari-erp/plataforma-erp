-- 0051: Áreas nuevas para compras, pagos, almacén y nómina: oficina y taller.
-- Va sola porque un valor nuevo de un enum no se puede usar en la misma transacción en que se crea.
-- En costos, oficina y taller son gastos generales de la empresa (se reparten por % de ventas).
alter type area_productiva add value if not exists 'oficina';
alter type area_productiva add value if not exists 'taller';
