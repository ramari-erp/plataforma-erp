-- Generado por scripts/generar_precios_almacen.py desde docs/compras/Reporte_de_Compras_2026.xlsx. Repetible.
-- (Los proveedores del reporte pasaron a datos/0011_proveedores.sql.)
-- 2) Costo de los artículos del almacén que no tenían precio: promedio de compra 2026 sin IVA.
--    Solo llena costos vacíos del inventario inicial; luego recalcula el kárdex de cada almacén tocado.
with datos (clave, producto_compras, precio) as (values
  ('AL0382', 'BALSAMO BLANCO 240 GRS', 102.82),
  ('AL0105', 'BALSAMO BLANCO 240 GRS', 102.82),
  ('AL0379', 'SUIGEN DONOBAN-10', 882.89),
  ('DIAMAL', 'DIAMAL. ROD CEREAL COSTAL 25KG', 2957.33),
  ('AL0052', 'ECO-THERM POLVO', 2026.31),
  ('AL0053', 'LINCO K 40% POLVO', 922.0),
  ('AL0157', 'LUTALYSE', 289.72),
  ('AL0156', 'DRAXXIN', 1612.86),
  ('AL0152', 'GRIPORK', 400.0),
  ('AL0147', 'PORCILIS COLICLOS 25 DS', 815.09),
  ('AL0146', 'SUISCOX', 370.68),
  ('AL0145', 'PORCILIS PCV', 1450.92),
  ('AL0144', 'CIRCUMVENT PCVM', 1024.44),
  ('AL0143', 'ENTERISOL', 483.0),
  ('AL0141', 'CIRCOVAC 50ML', 1716.0),
  ('AL0139', 'VACUNA CONTRA LA DIARREA EPIDEMICA PORCINA', 4750.0),
  ('AL0140', 'COLLIPEN L.A', 320.0),
  ('AL0138', 'PORCILIS AR-T', 846.89),
  ('AL0137', 'PORCILIS ERY-PARVO+LEPTO', 757.19),
  ('AL0134', 'GENTATIL', 333.0),
  ('AL0132', 'DIBACGEN 250 ML', 233.28),
  ('AL0131', 'POTENCIL 250 ML', 741.6),
  ('AL0130', 'LINCOFLOR', 280.0),
  ('AL0084', 'LINCOESPECTINO 15%', 72.0),
  ('AL0129', 'CRAYON RAIDEX', 30.48),
  ('AL0128', 'CRAYON RAIDEX', 30.48),
  ('AL0127', 'CRAYON RAIDEX', 30.48),
  ('AL0057', 'AEROSOL RAIDEX', 117.0),
  ('AL0058', 'AEROSOL RAIDEX', 117.0),
  ('AL0056', 'AEROSOL RAIDEX', 117.0),
  ('AL0117', 'POLVO OPTICO C/ SULFX', 66.15),
  ('AL0113', 'HISTAFIN 100ML', 136.86),
  ('AL0112', 'SEBACICLINA 50 SOL. INY 500ML', 208.0),
  ('AL0111', 'FORTIUS L.A. 250 ML', 680.0),
  ('AL0099', 'BAMITOL UNGUENTO 200 GRS', 203.11),
  ('AL0097', 'TYLOSIN-200 INY 250 ML', 275.92),
  ('AL0098', 'AMOXIGEN 15% INY', 134.03),
  ('AL0096', 'ECO-FLOR PLUS INY', 72.0),
  ('AL0095', 'MEGLU-ZOO INY 250 ML', 107.1),
  ('AL0094', 'GENTA-ZOO 10%', 147.35),
  ('AL0093', 'AMOXIGEN 15% POLVO', 103.35),
  ('AL0092', 'ENROBROX 10% INY 250 ML', 68.28),
  ('AL0091', 'DIPIRIN-500 INY 250 ML', 99.79),
  ('AL0090', 'ECO-ENFLOX 10 INY 250ML', 68.21),
  ('AL0078', 'ECOX 5%', 77.42),
  ('AL0088', 'IVER-ZOO 1% INY 250 ML', 72.0),
  ('AL0087', 'OXITO-ZOO 20 UI/ML INY 100 ML', 42.82),
  ('AL0086', 'DEXA-ZOO 0.2% INY 100 ML', 41.0),
  ('AL0085', 'CEFTIO-ZOO PLUS INY 100 ML', 55.22),
  ('AL0080', 'ASUNTOL LIQ 1LT', 1513.17),
  ('AL0081', 'TIAMULINA 20%', 145.12),
  ('AL0076', 'VETAZUL', 145.74),
  ('AL0061', 'HEMOTRAT 100 ML', 65.0),
  ('AL0071', 'HEPATONIC 100 ML', 217.3),
  ('AL0067', 'INSECRIN', 824.24),
  ('AL0068', 'TOPAZONE NF AEROSOL 400 ML', 183.38),
  ('AL0066', 'ECO-FLOR 30% INY 100ML', 68.4),
  ('AL0054', 'KARIMULINA 12.5% SOL', 280.0),
  ('AL0051', 'ELECTRO- ZOO', 1569.02),
  ('AL0049', 'AMIDAN VITAMINADO 500ML', 96.12),
  ('AL0047', 'TILMICODES LQ', 2750.0),
  ('AL0044', 'CLEAN DES', 1380.0),
  ('AL0042', 'GLUTALAB REFORT 20 L', 3513.33),
  ('AL0040', 'HIGACUR', 5909.09),
  ('AL0038', 'SELKO ALPHA', 1764.25),
  ('AL0036', 'QUAT DES 20 LTS', 2650.0),
  ('AL0034', 'EXPECTRIM CONCENTRADO', 4020.48),
  ('AL0032', 'ECO-FLOR 10% ORAL DE 20 LTS', 2407.74),
  ('AL0031', 'NORFLORDES 200 LQ', 6720.0),
  ('AL0161', 'DERMOCLEEN DESINFECTANTE', 392.94),
  ('AL0043', 'GERMI-ZOO PLUS', 744.23),
  ('AL0104', 'AGUJA DESECHABLE C/100', 0.6735),
  ('AL0118', 'AGUJA DESECHABLE C/100', 0.6735),
  ('AL0119', 'AGUJA DESECHABLE C/100', 0.6735),
  ('AL0121', 'AGUJA DESECHABLE C/100', 0.6735),
  ('AL0162', 'BOTAS EXTRAS FUERTES', 354.51),
  ('AL0163', 'BOTAS EXTRAS FUERTES', 354.51),
  ('AL0164', 'BOTAS EXTRAS FUERTES', 354.51),
  ('AL0165', 'BOTAS EXTRAS FUERTES', 354.51),
  ('AL0166', 'BOTAS EXTRAS FUERTES', 354.51),
  ('AL0167', 'BOTAS EXTRAS FUERTES', 354.51),
  ('AL0168', 'BOTAS EXTRAS FUERTES', 354.51),
  ('AL0372', 'ROMA DET 10K', 312.49),
  ('AL0159', 'GEL LUBRICANTE', 71.21),
  ('AL0200', 'CINTA DE TEFLON', 8.18),
  ('AL0183', 'TRIANGULO P/AFILAR', 35.35),
  ('AL0178', 'RODILLERAS', 435.34),
  ('AL0179', 'ESTOPA', 59.27),
  ('AL0171', 'TRAPEADOR', 66.53),
  ('AL0169', 'ESCOBAS', 71.91),
  ('AL0170', 'ESCOBAS', 71.91),
  ('AL0195', 'SEGUETAS', 30.17),
  ('AL0218', 'PISTOLA METALICA', 128.35),
  ('AL0220', 'PALA', 285.34),
  ('AL0223', 'RODILLOS DE PINTAR', 39.66),
  ('AL0214', 'VALVULA DE FLOTADOR', 226.25),
  ('AL0023', 'ESLABON FUSIBLE DE ALTA TENSION', 44.47),
  ('AL0009', 'SOQUET DE HULE', 35.37)
), arts as (
  select a.id, d.precio from datos d
  join articulos a on a.codigo = d.clave or (a.codigo is null and nombre_normalizado(a.nombre) = nombre_normalizado(d.clave))
)
update inventario_inicial_alm i set costo_unitario = arts.precio
from arts where i.articulo_id = arts.id and i.costo_unitario is null;

-- 3) Precios que se quitan (se ponen cuando llegue la siguiente factura).
update inventario_inicial_alm i set costo_unitario = null from articulos a
where a.id = i.articulo_id and a.codigo = 'AL0041' and i.costo_unitario = 6200;

-- 4) Piezas por paquete de lo que se compra en caja (en almacén salen por pieza).
update articulos set piezas_por_paquete = 100 where codigo = 'AL0104' and piezas_por_paquete is null;
update articulos set piezas_por_paquete = 100 where codigo = 'AL0118' and piezas_por_paquete is null;
update articulos set piezas_por_paquete = 100 where codigo = 'AL0119' and piezas_por_paquete is null;
update articulos set piezas_por_paquete = 100 where codigo = 'AL0121' and piezas_por_paquete is null;

select sincronizar_alm('inicial', a.id) from almacenes a
where exists (select 1 from inventario_inicial_alm i where i.almacen_id = a.id);
