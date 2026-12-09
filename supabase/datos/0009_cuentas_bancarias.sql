-- Cuentas de banco de las tres razones sociales (datos bancarios enviados el 9 dic 2026). Repetible:
-- si ya existe una cuenta con esa CLABE o ese número, se actualizan sus datos; si no, se da de alta.
-- Bancomer = BBVA. Va después de la migración 0041 (columna clabe).
with datos (nombre, banco, clabe, numero, razon, moneda) as (values
  ('BANORTE FISCAL CHMO 2703',  'BANORTE', '072396001471727035', '0147172703', 'Carlos Humberto Martínez Ontiveros', 'MXN'),
  ('BBVA CHMO 0362',            'BBVA',    '012396004444703629', '0444470362', 'Carlos Humberto Martínez Ontiveros', 'MXN'),
  ('BANORTE MARONT 6531',       'BANORTE', '072396006550565317', '0655056531', 'Agropecuaria Maront',                'MXN'),
  ('BANORTE MARONT 4687 (USD)', 'BANORTE', '072396006267446871', '0626744687', 'Agropecuaria Maront',                'USD'),
  ('BBVA MARONT 2534',          'BBVA',    '012396001841225347', '0184122534', 'Agropecuaria Maront',                'MXN'),
  ('BBVA MARONT 3831 (USD)',    'BBVA',    '012396001064938314', '0106493831', 'Agropecuaria Maront',                'USD'),
  ('BANORTE PRV 6393',          'BANORTE', '072396005973763933', '0597376393', 'Pecuaria Real Victoria',             'MXN'),
  ('BBVA PRV 6759',             'BBVA',    '012396001129067599', '0112906759', 'Pecuaria Real Victoria',             'MXN'),
  ('BANORTE PRV 1302 (USD)',    'BANORTE', '072396003347313021', '0334731302', 'Pecuaria Real Victoria',             'USD')
), d as (
  select x.*, e.id as empresa_id from datos x join empresas_factura e on e.nombre = x.razon
), actualizadas as (
  update cuentas_bancarias c set banco = d.banco, clabe = d.clabe, numero = d.numero, empresa_factura_id = d.empresa_id, tipo = 'banco',
         moneda = case when exists (select 1 from egresos where cuenta_id = c.id) or exists (select 1 from ventas where cuenta_id = c.id)
                         or exists (select 1 from pagos_cliente where cuenta_id = c.id) then c.moneda else d.moneda end
  from d where c.clabe = d.clabe or c.numero = d.numero
  returning c.id
)
insert into cuentas_bancarias (nombre, tipo, banco, numero, clabe, empresa_factura_id, moneda)
select d.nombre, 'banco', d.banco, d.numero, d.clabe, d.empresa_id, d.moneda from d
where not exists (select 1 from cuentas_bancarias c where c.clabe = d.clabe or c.numero = d.numero or c.nombre = d.nombre);
