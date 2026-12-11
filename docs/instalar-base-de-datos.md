# Cómo instalar la base de datos en Supabase

> **Proyecto nuevo (vacío):** basta con correr un solo archivo, `supabase/base_completa.sql`, que trae todos los pasos de
> abajo ya juntos y en orden. **La base que ya está en uso no se reinstala:** ahí solo se corren las migraciones nuevas,
> una por una, como siempre.

1. Entra a supabase.com con la cuenta de la empresa y abre el proyecto **ramari-erp**.
2. En el menú de la izquierda abre **SQL Editor** → **New query**.
3. Copia todo el contenido de `supabase/migrations/0001_base.sql`, pégalo y presiona **Run**.
   Debe decir "Success. No rows returned".
4. Repite con `supabase/migrations/0002_planta.sql`.
5. Repite con `supabase/seed/0001_catalogo_planta.sql` (carga 67 materias primas y medicamentos,
   y 29 fórmulas con sus ingredientes, tomadas del archivo de costo de alimento jul–sep 2026).
6. Repite con `supabase/migrations/0003_capacidades_planta.sql` (capacidades de la planta por grupo de
   materias primas: sorgo y maíz, soya, calcios, salvado/cáscara, ortofosfato). Va DESPUÉS del paso 5.
7. Repite con `supabase/migrations/0004_pantallas_planta.sql` (historial de llegadas, alta de usuarios
   desde la plataforma y actualización en vivo).
8. Repite con `supabase/migrations/0005_inventario_fisico.sql` (inventario de arranque, conteo físico
   semanal con ajustes, precios de referencia de septiembre).
9. Repite con `supabase/migrations/0006_ordenes_produccion.sql` (órdenes de producción con fórmula
   ajustable por orden y extras).
10. Repite con `supabase/migrations/0007_contratos_granos.sql` (contratos de materia prima, corte con
    las llegadas y alertas de cobertura de sorgo, maíz y pasta de soya).
11. Repite con `supabase/migrations/0008_orden_granja_destino.sql` (granja destino en las órdenes).
12. Repite con `supabase/migrations/0009_orden_area.sql` (área de cada orden: cerdos, aves, ganado, borregos).
13. Repite con `supabase/migrations/0010_pesada_real.sql` (kg solicitados y kg reales de la pesada; edición de
    órdenes por capturistas de planta).
14. Repite con `supabase/migrations/0011_casetas_secciones.sql` (sección, unidad de capacidad y notas en casetas).
15. Repite con `supabase/migrations/0012_superficie_granjas.sql` (superficie en hectáreas, para berries).
16. Repite con `supabase/datos/0001_casetas_tolvas.sql` (100 casetas y sus tolvas del archivo de capacidades).
    Este archivo de datos se puede volver a correr: actualiza las casetas y reemplaza sus tolvas.
17. Repite con `supabase/migrations/0013_materias_nuevas.sql` (alta de materias primas desde llegadas, con revisión
    del administrador).
18. Repite con `supabase/migrations/0014_formulas_nuevas.sql` (alta de fórmulas desde la orden de producción, con
    revisión del administrador).
19. Repite con `supabase/datos/0002_formulas_maiz.sql` (17 fórmulas de cerdo con maíz: 8 SMC y 9 NX). Repetible.
20. Repite con `supabase/migrations/0015_llegadas_pendientes.sql` (editar llegadas, precio provisional,
    información pendiente y excedente de contrato).
21. Repite con `supabase/migrations/0016_folios_unicos.sql` (folio de contrato y boleta de báscula no se repiten).
22. Repite con `supabase/migrations/0017_pesadas_y_notas.sql` (pesada conjunta de varias órdenes; nota de
    entrada con varios productos).
23. Repite con `supabase/migrations/0018_ventas.sql` (ventas de huevo, cerdo, ganado y borregos; clientes con RFC;
    razones sociales; calidades).
24. Repite con `supabase/migrations/0019_berries_generales_cobranza.sql` (ventas de berries, ventas generales con
    catálogo de productos, y cobranza: pagos de clientes y saldos).
25. Repite con `supabase/migrations/0020_flete_por_caja.sql` (flete del huevo por caja según destino; las ventas
    ya capturadas con flete por kg pasan a flete por caja con el mismo total).
26. Repite con `supabase/migrations/0021_flete_descuenta.sql` (corrige 0020: el precio base ya incluye el flete; el flete
    se descuenta del total para sacar el neto recibido).
27. Repite con `supabase/migrations/0022_destino_huevo.sql` (huevo sin flete; destino con colonia, ciudad y estado, y
    aumento al destino en centavos por kg como dato de referencia).
28. Repite con `supabase/migrations/0023_sorgo_maiz_pagos.sql` (sorgo y maíz como almacenes separados; quien captura
    ventas puede eliminar un pago registrado por error). Repetible.
29. Repite con `supabase/migrations/0024_pesada_unica_facturas.sql` (huevo con una sola pesada repartida por cajas;
    varias facturas por venta).
30. Repite con `supabase/migrations/0025_cuentas_bancarias.sql` (cuenta de banco o caja donde se depositó cada cobro;
    depósitos por cuenta).
31. Repite con `supabase/migrations/0026_permisos_ver.sql` (permisos de ver y de capturar por módulo y por tipo de venta;
    cada quien ve solo lo autorizado). Repetible.
32. Repite con `supabase/migrations/0027_pagos_por_factura.sql` (pagos de clientes aplicados a facturas; estado de cada
    factura: pagada, pago parcial o sin pagar).
33. Repite con `supabase/migrations/0028_almacen.sql` (almacén central y de granjas: artículos, entradas con factura,
    pedidos de granja, salidas, existencias a costo promedio, corte semanal).
34. Repite con `supabase/datos/0003_articulos_almacen.sql` (241 artículos del listado del almacén y su inventario de
    arranque en el ALMACÉN CENTRAL). Repetible.
35. Repite con `supabase/migrations/0029_entradas_granja.sql` (Granjas → "Lo que entró": alimento, medicamentos,
    vacunas e insumos de cada granja, por rubro de costo y área).
36. Repite con `supabase/migrations/0030_razones_fotos_pesada.sql` (nombres completos de las razones sociales; foto de la
    pesada en ventas de huevo, cerdo, ganado y borregos). Repetible.
37. Repite con `supabase/migrations/0031_actualizar_inventario_alm.sql` (Almacén → Existencias → "Actualizar inventario":
    conteo completo que corrige el inventario de arranque). Repetible.
38. Repite con `supabase/migrations/0032_aves.sql` (Aves: registro diario por caseta, inventario de aves, parvadas con costo
    de la pollita y depreciación por kg de huevo, consumos y gastos de la granja; permiso "Aves").
39. Repite con `supabase/datos/0004_aves_historia.sql` (historia del 30 sep al 30 nov de Paraíso, Princesita y Durazno desde los
    Excel de datos productivos, y sus parvadas actuales). Repetible.
40. Repite con `supabase/migrations/0033_curvas_estandar_aves.sql` (curvas estándar de las líneas, postura real contra estándar
    y kg de huevo esperados con la curva para la depreciación).
41. Repite con `supabase/datos/0005_curvas_estandar_aves.sql` (curvas Bovans White y Hy-Line W-80, semanas 18–100). Repetible.
42. Repite con `supabase/migrations/0034_crianza_bodega_huevo.sql` (peso del ave, alimento en tolvas, bodega de huevo contra ventas).
43. Repite con `supabase/datos/0006_aves_chat.sql` (del chat de la División Avícola: crianza de La Red desde el 9 oct, días de
    postura del 26 nov en adelante y conteos de bodega desde el 30 sep). Repetible; no pisa lo capturado en la plataforma.
44. Repite con `supabase/datos/0007_pesos_estandar_aves.sql` (peso corporal y semanas de crianza de las curvas). Repetible.
45. Repite con `supabase/migrations/0035_editar_parvada.sql` (Aves → Parvadas → "Editar datos", solo administrador). Repetible.
46. Repite con `supabase/migrations/0036_lectura_por_tolva.sql` (registro diario: % de capacidad de cada tolva).
47. Repite con `supabase/migrations/0037_compras_pagos.sql` (Compras y pagos: compras con IVA y XML, pagos y egresos, materia prima
    en bodega sin pagar, contratos, saldo de cuentas, familia, generales por prorratear, revisión del dueño, "Por llegar" en almacén).
48. Repite con `supabase/migrations/0038_factura_varias_ventas.sql` (una factura para varias ventas, p. ej. Surexport).
49. Repite con `supabase/migrations/0039_correcciones_almacen.sql` (Almacén → Artículos y precios: corregir artículos y costos con
    bitácora; compras por paquete con piezas por paquete).
50. Repite con `supabase/migrations/0040_cuentas_bancarias_editar.sql` (Compras y pagos → Cuentas: agregar y corregir cuentas de
    banco con banco, número o CLABE, razón social y moneda).
51. Repite con `supabase/datos/0008_precios_y_proveedores.sql` (el precio de
    los artículos del almacén que no tenían costo; solo llena costos vacíos). Repetible.
52. Repite con `supabase/migrations/0041_clabe_cuentas.sql` (CLABE de cada cuenta).
53. Repite con `supabase/datos/0009_cuentas_bancarias.sql` (las 9 cuentas de banco de las tres razones sociales). Repetible.
54. Repite con `supabase/migrations/0042_retenciones_productos_compra.sql` (retenciones de IVA e ISR en compras y catálogo de
    productos de compra con buscador).
55. Repite con `supabase/datos/0010_productos_compra.sql` (1,449 productos del reporte de compras de CONTPAQi). Repetible.
56. Repite con `supabase/migrations/0043_proveedores_duplicados.sql` (proveedores sin duplicados: junta los que solo cambian en
    "SA DE CV", acentos o signos, impide dar de alta repetidos y deja Compras y pagos → Proveedores para revisar los parecidos).
57. Repite con `supabase/datos/0011_proveedores.sql` (proveedores del reporte de CONTPAQi sin repetidos). Repetible.
58. Repite con `supabase/migrations/0044_existencias_fisicas_alm.sql` (Almacén → Existencias físicas: inventario inicial de cada almacén,
    bloqueo del administrador y cargo a la granja del inventario de sus almacenes).
59. Repite con `supabase/migrations/0045_descuentos_compras.sql` (descuentos en la factura y por pronto pago).
60. Repite con `supabase/migrations/0046_respaldo_mensual.sql` (Respaldos: Excel con todo lo capturado en el mes).
61. Repite con `supabase/migrations/0047_costos.sql` (Costos por actividad: aves, cerdos, ganado bovino, borregos, arándanos y agricultura).
62. Repite con `supabase/migrations/0048_costos_por_granja.sql` (Costos desglosados por granja dentro de cada actividad). Necesita 0044–0047.
63. Repite con `supabase/migrations/0049_cerdos_sitio1.sql` (si ya la corriste, sáltala; la 0050 la deshace).
64. Repite con `supabase/migrations/0050_quitar_cerdos.sql` (quita lo de cerdos sitio 1; se rehará con el módulo de cerdos).
65. Repite con `supabase/migrations/0051_areas_oficina_taller.sql` (áreas Oficina y Taller). Córrela SOLA, antes de la 0052.
66. Repite con `supabase/migrations/0052_nomina.sql` (Nómina semanal: empleados, préstamos, grupos, costos de nómina).
68. Repite con `supabase/migrations/0053_nomina_ajustes.sql` (razón social y alta por empleado, préstamo nuevo y gracia en la semana).
69. Repite con `supabase/migrations/0054_tipo_cambio_pagos.sql` (compras en dólares pagadas en pesos al tipo de cambio real).
70. Repite con `supabase/migrations/0055_nomina_historica.sql` (nóminas históricas del Excel: cuentan en costos, sus abonos no bajan préstamos).
71. Una sola vez, `nomina_arranque_empleados.sql` (la versión nueva, si ya corriste la anterior solo agrega a los que faltaban) y luego `nomina_historia_semana49.sql` (archivos que te entregó Claude; no están en el repositorio).
72. Una sola vez, `nomina_razones_sociales.sql` (razón social y alta de cada empleado, de la hoja para firmas; no está en el repositorio).
73. Repite con `supabase/migrations/0056_nombres_alternos.sql` (un producto con el nombre del catálogo y el de la factura).
74. Repite con `supabase/migrations/0057_productos_repetidos.sql` (juntar productos de compra repetidos).
75. Repite con `supabase/migrations/0058_productos_materia_prima.sql` (productos de factura que son materia prima de planta).
76. Repite con `supabase/migrations/0059_compras_ve_almacenes.sql` (compras ve los almacenes y artículos).
67. Una sola vez, el archivo de arranque de nómina que te entregó Claude (`nomina_arranque_empleados.sql`, no está en el repositorio porque trae sueldos).
62. Revisa en **Table Editor** que existan las tablas `granjas`, `materias_primas`, `formulas`.

Siempre en ese orden: 0001 → 0002 → seed → 0003 → 0004 → 0005 → 0006 → 0007 → 0008 → 0009 → 0010 → 0011 → 0012 → datos/0001 → 0013 → 0014 → datos/0002 → 0015 → 0016 → 0017 → 0018 → 0019 → 0020 → 0021 → 0022 → 0023 → 0024 → 0025 → 0026 → 0027 → 0028 → datos/0003 → 0029 → 0030 → 0031 → 0032 → datos/0004 → 0033 → datos/0005 → 0034 → datos/0006 → datos/0007 → 0035 → 0036 → 0037 → 0038 → 0039 → 0040 → datos/0008 → 0041 → datos/0009 → 0042 → datos/0010 → 0043 → datos/0011 → 0044 → 0045 → 0046 → 0047 → 0048 → 0049 → 0050 → 0051 → 0052 → arranque de nómina → 0053 → 0054 → 0055 → historia de nómina → razones sociales → 0056 → 0057.
Si un archivo marca "already exists", ese archivo ya se había ejecutado: pasa al siguiente. Si una ejecución marca error, no sigas con la siguiente: copia el mensaje y compártelo.

## Qué queda cargado
- Granjas: La Red, Durazno, Palenque, San Pablo, Rodadero, Ramari, Paraíso, Princesita, Josefino y La Mesa
  (las dos últimas inactivas mientras se construyen), con sus áreas.
- Materias primas, medicamentos y fórmulas.

## Qué falta capturar (catálogos del plan de acción)
Casetas, tolvas, bodegas y su capacidad, lote/banda actual en cada caseta, proveedores, clientes, camiones,
equivalencias de nombres de fórmulas, y el inventario físico de arranque.

## Antes del arranque real
Si hiciste capturas de prueba, ejecuta `supabase/limpiar_datos_de_prueba.sql`: borra llegadas, órdenes, contratos,
inventario de arranque, conteos y ajustes, y deja los catálogos (granjas, materias primas, fórmulas, proveedores,
usuarios). No se puede deshacer. Si en las pruebas cambiaste alguna fórmula base, revísala.
