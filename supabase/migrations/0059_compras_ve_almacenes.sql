-- 0059: Quien captura compras necesita ver los almacenes y los artículos del almacén para registrar una compra con destino almacén.
-- Antes solo los veían los permisos 'almacen' y 'almacen_granja': a un usuario de compras sin esos permisos la lista le salía vacía.
drop policy if exists leer on almacenes;
create policy leer on almacenes for select to authenticated using (puede_ver('almacen') or puede_ver('almacen_granja') or puede_ver('compras'));
drop policy if exists leer on articulos;
create policy leer on articulos for select to authenticated using (puede_ver('almacen') or puede_ver('almacen_granja') or puede_ver('compras'));
