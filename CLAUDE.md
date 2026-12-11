# Plataforma ERP — Pecuaria Real Victoria (Ramari)

Plataforma web para que capturistas registren la operación diaria y el director la consulte actualizada.
Empresa pecuaria: planta de alimentos, cerdos (S1 maternidad, S2 destete, S3 engorda, reemplazos, gestación),
aves (postura y crianza), ganado (registro y comercial), borregos, berries.
Todo en español: tablas, columnas, interfaz y mensajes.

## Stack
- Supabase (PostgreSQL + Auth + Storage). Migraciones en `supabase/migrations/` numeradas; se ejecutan en orden
  en el SQL Editor de Supabase. Nunca editar una migración ya aplicada: crear una nueva.
- Vercel para la página web. Sin compilación ni paquetes npm (la cuenta no permite instalar paquetes):
  `index.html` + módulos ES en `app/`; supabase-js se carga desde jsDelivr con versión fija en `app/api.js`.
  `.vercelignore` deja fuera supabase/, docs/ y scripts/. Las pantallas solo hablan con la base vía `app/api.js`.
- Probar la página: `tests/navegador/correr.sh` (Playwright preinstalado; sirve el repo con `page.route` y reemplaza
  `app/api.js` por `tests/navegador/api_falsa.js`). Cada prueba revisa errores y scroll horizontal a 1280 y 390 px.
  Al cambiar una pantalla, actualizar su prueba y la api falsa; todas deben quedar en "bien".
- Ventas está dividido: `ventas.js` (pantalla y pestañas), `ventas_tipos.js` (config. por tipo y utilidades),
  `ventas_formulario.js`, `ventas_historial.js`; cobranza en `cobranza.js`, cuentas en `cuentas.js`.
- Cuenta de la empresa: sistemas@ramarierp.com (GitHub `ramari-erp`).

## Reglas de diseño
- Los inventarios no se capturan, se calculan desde movimientos (llegadas, órdenes de producción, salidas,
  ajustes, mortalidad, ventas, vales).
- Materia prima: kárdex `movimientos_mp` lo escriben solo triggers; costo = promedio ponderado móvil,
  recalculado en orden cronológico por `recalcular_mp()` (fechas atrasadas quedan bien).
- La materia prima se descuenta al registrar la orden de producción. Cada orden guarda su copia de ingredientes
  (`orden_ingredientes`, modificable) + extras (`orden_extras`, kg/t o kg totales); se guarda con `guardar_orden()`.
  `kg_solicitados` / `kg_reales` (pesada del total); `kg_producidos` = real si existe, si no solicitado (trigger).
  Ingredientes se descuentan proporcional a `kg_producidos`. `registrar_pesada()` captura solo la pesada.
  La salida a granja descuenta producto terminado y se carga a granja, caseta y lote/banda
  (lote automático vía `caseta_lotes`).
- Contratos de materia prima (`contratos_mp`): las llegadas se ligan con `contrato_id`; surtido/pendiente en
  `v_contratos`; alertas por `materias_primas.requiere_contrato` en `v_cobertura_mp` (consumo últimos 30 días).
- Llegadas: editables por planta (`modificado_por`); `precio_provisional` + sin factura = `pendientes` en `v_llegadas`;
  `kg_excedente_contrato` (ventana por contrato) y `v_contratos.kg_excedente`.
- Pesada conjunta (`pesadas_conjuntas`, `registrar_pesada_conjunta()`): el total se reparte entre órdenes en proporción
  a `kg_solicitados`. Nota de entrada (`notas_entrada`, `crear_nota_entrada()`): una llegada por producto con `nota_id`;
  pesos de la nota, o ajustados a báscula si `p_ajustar`. `factura_nota()` aplica la factura a toda la nota.
- Ventas (`ventas` + `venta_renglones`, `guardar_venta()`, módulo 'ventas'): renglón = granja, calidad, cantidad, kg, precio.
  Huevo: merma = cajas × `merma_kg_caja` (2). Total (factura y cobranza) = Σ kg netos × precio − descuento.
  Sin flete (0022: `flete_kg` y `flete_caja` quedan en 0; columnas neto/flete de las vistas solo por compatibilidad).
  Destino: `destino_colonia`, `destino_ciudad`, `destino_estado` (+ `destino` armado); `aumento_centavos_kg` = dato de
  referencia, no cambia precio ni total.
  Pesada única (0024): `ventas.kg_bascula` se reparte entre renglones por cajas (último renglón = redondeo), en
  `guardar_venta()`. Facturas: `venta_facturas` (número, razón social, monto); `ventas.factura` = números juntos.
  Calidades en `calidades_venta` (borrego pendiente: texto libre).
  Razones sociales (0030): Pecuaria Real Victoria, Carlos Humberto Martínez Ontiveros, Agropecuaria Maront.
  Fotos de la pesada (0030): `ventas.fotos_pesada text[]` (rutas en bucket privado 'pesadas'; huevo, cerdo, ganado,
  borregos = `fotoPesada` en ventas_tipos.js). Se suben después de `guardar_venta()` y se fijan con un update;
  app/fotos.js reduce la imagen (1600 px, JPEG) antes de subir.
  Berries: `presentacion` (sugerencias en `presentaciones_venta` con kg por caja), `merma_kg` por renglón, moneda MXN/USD,
  folio y folio_externo. Generales: `producto_id` → `productos_venta` (catálogo que crece desde la captura).
  `precio_por` = 'kg' (kg netos × (precio + flete)) o 'unidad' (cantidad × precio; kg opcional).
- Cobranza (`pagos_cliente` + `pago_aplicaciones`, `registrar_pago()`): un pago se aplica a una o varias ventas a crédito
  del mismo cliente y moneda; lo no aplicado queda a favor. Saldo de venta = total − anticipo − pagado (`v_ventas`);
  por cliente y moneda en `v_saldos_clientes`. Pantalla Ventas → Cobranza y saldos (cobranza.js).
  Pagos: editar y eliminar desde Pagos recibidos o el estado de cuenta; eliminar lo puede quien captura ventas (0023).
  Pagos por factura (0027): `pago_aplicaciones.factura_id` (o sin factura = a la venta completa). `v_facturas_venta`:
  monto (si falta y es la única, el total de la venta), pagado, saldo, estado pendiente/parcial/pagada; anticipo y abonos
  a la venta se reparten entre sus facturas en orden. `guardar_venta()` conserva facturas por número (no borra las que
  tienen pagos). Una factura es de un solo viaje (venta).
- Cuentas (0025): `cuentas_bancarias` (banco o caja, alta en línea desde Ventas/Cobranza, app/cuentas.js); `cuenta_id` en
  `ventas` (contado/anticipo) y `pagos_cliente`. `v_depositos` = cobros por cuenta: base de la futura sección Bancos.
- Almacén (0028; pantallas almacen*.js): `almacenes` (central sin granja; por granja general y por área), `articulos`
  (catálogo; nuevos `revisado = false`). Kárdex `movimientos_alm` lo escribe solo `sincronizar_alm(origen, id)` (orígenes
  inicial/entrada/salida/pedido/conteo); promedio ponderado por almacén+artículo en `recalcular_alm()`; costo desconocido
  (null) lo fija la primera entrada. Toda salida lleva granja + área (null = general de la granja, se prorratea después):
  `v_cargos_alm` es la base del costo. Pedidos: solicitado → listo (al surtir se descuenta y se carga el costo; surtido
  parcial y sustitutos) → recibido (la granja confirma; diferencias con nota) | cancelado. Conteos: `registrar_conteo_alm()`
  ajusta; `v_conteos_alm.faltantes_90_dias` y `v_corte_sugerido_alm`. Escritura SOLO por funciones security definer que
  revisan permisos: 'almacen' (todo) y 'almacen_granja' (pedidos y almacenes de sus granjas, `perfil_granjas`; sin
  renglones = todas). Facturas de compra en Storage, bucket privado 'facturas'. Catálogo inicial: `scripts/generar_articulos.py`
  → `supabase/datos/0003_articulos_almacen.sql` (desde docs/almacen/Listado_de_Articulos_almacen.xlsx).
  Actualizar inventario (0031): `actualizar_inventario_alm(almacén, fecha, [{articulo_id, cantidad, costo_unitario}])` corrige el
  INICIAL (inicial = contado − movimientos hasta esa fecha, fechado al inicio del kárdex) sin generar faltantes; bitácora
  `arranques_alm`. Para diferencias/robos se usa el corte semanal (conteos con ajuste).
  Precios y proveedores (datos/0008): `scripts/generar_precios_almacen.py` lee docs/compras/Reporte_de_Compras_2026.xlsx (CONTPAQi,
  compras por proveedor) → proveedores (giro por prefijo de código) y costo de artículos sin precio (promedio sin IVA; solo
  equivalentes claros en `PRECIOS`; solo llena `inventario_inicial_alm.costo_unitario` null y re-sincroniza).
  Artículos y precios (0039, almacen_precios.js, pestaña 'articulos'): todo se cuenta POR PIEZA; `corregir_articulo_alm()` (nombre, código,
  unidad, categoría, mínimo, `piezas_por_paquete`; revisado solo admin) y `corregir_costo_alm()` (costo del INICIAL; null = sin costo;
  almacén null = todos; recalcula kárdex) con bitácora `correcciones_alm`/`v_correcciones_alm`. Compras por paquete:
  `compra_renglones.piezas_por_unidad`; `recibir_compra()` mete cantidad × piezas a precio ÷ piezas.
  Existencias físicas (0044, almacen_fisicas.js, pestaña 'fisicas'; reemplaza el botón "Actualizar inventario"): `existencias_fisicas_alm`
  (lo contado por almacén a `almacenes.inicial_fecha`); `guardar_existencias_fisicas(almacén, fecha, items)` (artículos nuevos con
  proveedor, presentación, piezas y precio de la presentación → `articulos.presentacion/proveedor_id/piezas_por_paquete`, revisado=false;
  llama a `actualizar_inventario_alm`). `bloquear_inventario_alm()` admin; bloqueado no se cambia (ni actualizar_inventario_alm).
  Almacén de granja: lo contado se carga a la granja/área el día del conteo y `v_salidas_cubiertas_alm` hace que las salidas
  posteriores gasten primero esas piezas sin volver a cargarlas (v_cargos_alm, entradas_granja, costo_crianza).
  Medicamentos del alimento llegan directo a planta (no pasan por almacén); el empaque de huevo llega directo a los
  almacenes de aves de Durazno, Paraíso y Princesita (entradas en el almacén de la granja).
- Granjas → granja → "Lo que entró" (0029, granjas.js): `entradas_granja(granja, desde, hasta)` (security definer; respeta
  `granja_permitida`) junta alimento (órdenes con granja destino, costo MP), salidas de almacén cargadas a la granja y
  compras directas a su almacén (`carga_costo = false` hasta que se usan). `rubro_costo(categoria)` = renglones del
  formato de costos (alimento, medicamento, vacuna, material veterinario, detergentes y desinfectantes, mantenimiento,
  útiles y herramientas, uniformes, papelería, empaque, otros).
- Aves (0032; pantallas aves*.js + graficas.js; permiso 'aves', granjas por `perfil_granjas`): `aves_diario` = un renglón por día y
  caseta (o `caseta_id` null = granja completa, como la historia del Excel; no se mezclan el mismo día): mortalidad y huevo por calidad
  (línea, sucio, semisucio, jumbo, roto, blando) en PIEZAS (caja = 360; la pantalla captura en piezas o cajas), peso g → `kg_huevo`.
  Aves vivas NO se capturan: `aves_movimientos` (inicial, compra, traslado, reparto, venta ligada a `venta_id` de productos
  `es_ave`, ajuste con motivo) − mortalidad; `v_aves_saldos`, `v_aves_inventario`, `v_aves_granja_dia` (postura = huevos ÷ aves al
  cierre). `repartir_aves_casetas()` pasa una granja de completa a casetas. Parvadas = `lotes` tipo 'parvada' + `parvadas`
  (línea, nacimiento, etapa); lote de cada renglón por `lote_aves()` (caseta_lotes o la única parvada de la granja).
  Crianza (La Red): `costo_crianza()` suma compra de pollita, alimento (órdenes granja+área aves), almacén y gastos (reparto por
  pollitas si hay varias parvadas); `trasladar_parvada()` vacía la crianza, fija `costo_ave_inicio` = costo ÷ aves que llegan.
  Postura: `depreciacion_parvada()` baja el valor por ave (costo − desecho) ÷ `kg_huevo_ave` por cada kg de huevo por ave, hasta el
  desecho; pérdida por mortalidad = muertas × valor; `depreciacion_aves(desde, hasta)` por granja (va al costo del kg de huevo).
  Consumos: `registrar_consumo_aves()` = salida del almacén de la granja (general o aves) con recibe 'Consumo de granja';
  gastos directos en `gastos_granja` (rubros fijos; también salen en "Lo que entró"). Alimento del resumen = `alimento_aves()`
  (viajes de planta) hasta que existan las tolvas. Historia: `scripts/generar_aves_historia.py` → `supabase/datos/0004_aves_historia.sql`.
  Curvas (0033): `curvas_estandar_aves` (Bovans White, Hy-Line W-80; semanas 18–100, de las guías en docs/aves/ con
  `scripts/generar_curvas_aves.py` → datos/0005); `curva_linea(linea_genetica)`; `v_aves_semana_parvada` = real vs estándar por
  semana de edad (días < 20 % de postura no cuentan); `desempeno_parvada()` = % del estándar últimas 8 semanas. `kg_huevo_ave` =
  kg que LE QUEDAN por ave desde `fecha_valor` hasta `semana_desecho`: `kg_esperados_curva()` (curva ave-día × desempeño; pasada la
  semana 100 usa la 100); se llena solo al trasladar y en guardar_parvada si viene vacío.
  Crianza y bodega (0034): `aves_diario.peso_ave_g` contra `curvas_estandar_aves.peso_ave_min/max` (semanas 1–17 en datos/0007);
  `lecturas_tolvas` (kg por caseta o granja) y `tolvas_aves()` = consumo estimado (lectura anterior + órdenes área aves − hoy).
  Bodega de huevo: `bodega_huevo_conteos` (piezas por calidad al cierre; caja 360, cono 30); `bodega_huevo(granja, desde, hasta)` =
  producido, vendido (ventas de huevo con la granja; `calidades_venta.calidad_bodega` relaciona la calidad) y conteo por día;
  aves_bodega.js calcula "debería quedar" = conteo anterior + producido − vendido y la diferencia. Resumen: pastel de calidad por
  granja de los 7 días que terminan en el día elegido; sección de crianza (peso, tolvas, consumo).
  Edición de parvadas (0035): `editar_parvada(lote, p)` solo administrador (todos los datos; no toca inventario); la tarjeta
  marca "Faltan datos" (línea, nacimiento, pollitas y costo en crianza, valor por ave en postura). La crianza no entra a las
  curvas de postura: sus costos se acumulan y se deprecian al pasar a postura.
  Registro diario (aves_registro.js): huevo de cada calidad = cajas + conos + resto como en papel (`empaque(k)` en aves.js: caja 360 / cono 30;
  jumbo caja 240 / cono 20; también la bodega al cierre); tolvas (0036): % de cada tolva
  (`lecturas_tolvas.tolva_id`, kg = % × `tolvas.capacidad_kg` en `guardar_lecturas_tolvas`; vacío borra; al capturar por tolva se
  quitan las del día sin tolva).
  Datos del chat de WhatsApp: `scripts/leer_chat_aves.py` + `scripts/generar_aves_chat.py` → datos/0006 (el chat no se sube al repo).
- Compras y pagos (0037; compras.js, compras_formulario.js, compras_pagos.js, compras_cuentas.js, cfdi.js; permiso 'compras'):
  `compras` + `compra_renglones` (precio SIN IVA, `lleva_iva` por renglón 16 %; moneda MXN/USD con tipo de cambio; destino almacen |
  planta | granja (+área, sin área = general de la granja; `lote_id` = pollita de una parvada) | general; `entrega`; `contrato_id`);
  totales en `guardar_compra()` (proveedor por id o nombre/RFC con `proveedor_de()`, artículos nuevos `revisado = false`, facturas).
  `facturas_proveedor` (serie, folio, UUID único, XML/PDF en bucket 'facturas'; cfdi.js lee el XML del SAT en el navegador).
  Almacén: destino almacén queda "por llegar"; `recibir_compra()` (parcial) crea `entradas_alm.compra_id` a costo sin IVA en pesos;
  pestaña Almacén → Por llegar (`compras_por_llegar()`). `egresos` + `egreso_aplicaciones` (a compra, a llegada de MP o a contrato;
  lo no aplicado necesita `categoria_egreso_id`; misma moneda que la cuenta); `llegadas_por_pagar()` = MP en bodega sin pagar.
  `contratos_proveedor` (anticipos + compras del contrato). `traspasos`; `cuentas_bancarias.saldo_inicial/fecha_saldo`;
  `movimientos_cuenta()` / `saldos_cuentas()` (ventas contado, anticipos, cobros, egresos, traspasos). `familiares` (hermanos) +
  categoría Familia (sin hermano = se reparte igual) → `saldos_familia()`. `generales_por_prorratear()`. Revisión del dueño:
  permiso EXPLÍCITO 'revision_pagos' (`soy_revisor_pagos()`, ni el admin lo tiene por omisión), `revisar_egreso()`, comprobantes en
  bucket 'comprobantes'; un pago revisado solo lo cambia el admin. Compras/egresos con granja entran a `entradas_granja` y
  `costo_crianza` (pollita = compras con `lote_id`, si no `parvadas.costo_compra`). Categorías provisionales hasta el catálogo de cuentas.
  Cuentas (0040): `guardar_cuenta_bancaria(p, id)` (compras, ventas/cobranza o admin): tipo banco|caja, banco, número/CLABE, razón social
  (obligatoria en banco), moneda (no cambia con movimientos); nombre se arma solo; activar/desactivar solo admin. Compras → Cuentas.
  CLABE (0041, `cuentas_bancarias.clabe`, 18 dígitos, única); las 9 cuentas de las razones sociales en datos/0009.
  Retenciones y productos (0042): `compras.ret_iva_pct/ret_isr_pct` (IVA ret. × importe con IVA, ISR ret. × subtotal; total = subtotal + IVA −
  retenciones; cfdi.js las saca del XML). `productos_compra` (1,449 del reporte CONTPAQi en datos/0010, `scripts/generar_productos_compra.py`;
  nuevos `revisado = false`; `corregir_producto_compra()`; pestaña Compras → Productos). Cada renglón se ELIGE del catálogo con app/buscador.js
  (artículos del almacén + productos; "+ Agregar como nuevo" explícito → `articulo_nuevo` en almacén / `producto_nuevo` fuera);
  `guardar_compra()` rechaza conceptos sueltos. `api.productosCompra()` pagina de 1,000 en 1,000. Abonos: egresos parciales a la compra.
  Proveedores (0043, compras_proveedores.js, pestaña Compras → Proveedores): `clave_proveedor(nombre)` (sin acentos, signos, apodos entre
  comillas, "(DOLARES)" ni SA DE CV/S DE RL…); trigger `proveedor_repetido` impide alta o renombre con clave de otro; `proveedor_de()` busca
  por clave. `fusionar_proveedores(conservar, quitar[])` (admin; mueve llegadas_mp, contratos_mp, notas_entrada, entradas_alm,
  contratos_proveedor, compras, facturas_proveedor, egresos — si se agrega una tabla con proveedor_id, agregarla ahí y en
  `usos_proveedor`), `fusionar_proveedores_iguales()`, `proveedores_parecidos()` (distancia_texto propia, sin extensiones) y
  `proveedores_distintos`. Proveedores del reporte CONTPAQi en datos/0011 (generar_precios_almacen.py; ya no en datos/0008).
  Descuentos (0045): `compras.descuento_pct` = descuento en la factura (baja subtotal antes del IVA, retenciones y COSTO: recibir_compra,
  entradas_granja, costo_crianza, generales usan importe × (1 − descuento_pct/100)); `egreso_aplicaciones.descuento` = pronto pago (saldo =
  total − pagado − descuentos; no cambia el costo). v_compras: descuento_pct, descuento, descuento_pago.
  Tipo de cambio real (0054): `egreso_aplicaciones.tipo_cambio`. Compra/contrato en USD desde cuenta en pesos: monto en USD × TC = pesos de la cuenta.
  Materia prima de contrato en USD (`llegadas_mp.tipo_cambio`): monto en pesos, USD = pesos ÷ TC (saldo revisado en USD). Trigger `tc_real` →
  `ajustar_tc_compra()` / `ajustar_tc_llegada()`: el TC pasa a ser el promedio real de los pagos (original en `tipo_cambio_factura`) y cambia el COSTO
  (renglones de entradas de almacén + kárdex; `precio_kg` de la llegada → kárdex MP). Borrar el pago regresa el de la factura. `llegadas_por_pagar()`
  trae `tipo_cambio` y `saldo_usd`. Pantalla de pago: columna "Pesos pagados de verdad" y lectura de varios XML (UUID → `facturas_proveedor`
  → compra/contrato; folio → llegada) que llena lo que se aplica.
  Otros nombres (0056): `nombres_productos` (nombre de factura → `producto_id` o `articulo_id`; único por `nombre_normalizado`, no choca con productos ni
  artículos). `relacionar_producto_compra(nuevo, 'prod:ID'|'art:ID')` (admin, en Compras → Productos "Es el mismo que…"): el nombre del nuevo pasa al
  existente, sus `compra_renglones` se mueven y el nuevo queda inactivo; trigger `redirigir_producto` manda al catálogo los renglones que vuelvan a
  traer ese producto inactivo. `agregar_nombre_producto()` / `quitar_nombre_producto()` (compras). buscador.js busca y `exacto()` reconoce `otros`
  (los nombres alternos), así el XML encuentra el producto por el nombre de la factura.
  Repetidos (0057, admin, Compras → Productos): `productos_parecidos()` (`clave_producto()`: sin signos, número y letras separados, LTS/LT, KGS/KG,
  PZAS/PZA; igual sin espacios, mismas palabras o letra cambiada con los MISMOS números; no sugiere si solo cambia una letra suelta), `productos_distintos`
  + `marcar_productos_distintos()`, `fusionar_productos_compra(conservar, quitar[])` (hereda rubro/unidad/código y usa relacionar_producto_compra).
  Pantalla: posibles repetidos, "Es repetido de…" por producto y marcar varios → "Juntar los marcados en…".
  Materia prima (0058): `relacionar_producto_compra(nuevo, 'mp:ID')` liga el producto a la materia prima (`productos_compra.materia_prima_id`, sigue activo;
  su nombre queda en `nombres_productos.materia_prima_id`); `quitar_materia_prima_producto()`. Una compra destino planta de ese producto NO suma al costo de
  planta en `costos_detalle` (la MP entra por la llegada; la factura se paga aplicando el egreso a la llegada). El formulario de compra avisa.
  0059: `almacenes` y `articulos` también los lee `puede_ver('compras')` (compra con destino almacén); `api.articulos()` pagina de 1,000 en 1,000.
  Berries (0038): `facturar_ventas(numero, empresa, fecha, ventas[])` = una factura para varias ventas (cada venta guarda su parte);
  Cobranza → estado de cuenta "Una factura para varias ventas" y en el pago "Pagar la factura completa".
- Respaldos (0046, respaldos.js + xlsx.js; menú solo admin y director): `respaldo_mes(desde, hasta)` = JSON con una lista por hoja (ventas,
  cobranza, compras, pagos, bancos, aves, almacén, planta, catálogos; json para conservar el orden de columnas); app/xlsx.js escribe el .xlsx
  sin librerías (ZIP sin compresión). `registrar_respaldo(mes)` / `respaldo_pendiente()` = aviso en Inicio si falta el mes pasado.
  Al agregar un módulo con datos, agregar su hoja en respaldo_mes.
- Costos (0047, costos.js; permiso 'costos'): actividades aves, cerdos, ganado (bovino), borregos, berries (arándanos), agricultura
  (`area_productiva` + 'agricultura'). `costos_actividades(desde, hasta)` → (actividad, tipo, rubro, importe): tipo directo (entradas_granja con
  área), general de granja (sin área; se reparte por ventas de cada actividad en esa granja, si no vendió por partes iguales entre sus áreas),
  planta (compras destino planta; por kg de alimento de v_ordenes), generales empresa (compras generales + egresos sin granja con rubro; por %
  de ventas), depreciación (depreciacion_aves), 'inversión en crianza' (área aves de granja de crianza mientras hay parvada en crianza: NO es
  costo, se muestra aparte), 'sin repartir'. `ventas_actividades()` (actividad_venta por especie; gallina = aves) y `produccion_actividades()`
  (kg y piezas de huevo). Nómina entra desde 0052; vehículos: sumarlo como nueva fuente cuando exista.
  Por granja (0048): `costos_detalle()` = lo mismo con granja_id (planta por kg de alimento de cada granja+área; generales empresa por ventas de
  cada granja+actividad); `costos_actividades()` = su suma. `produccion_granjas()`. Pantalla: estado de costos con columna por granja (directos,
  indirectos, gastos de operación, como los formatos COSTO_HUEVO/COSTOS_CERDOS) y panel lateral por granja con sus movimientos (entradas_granja).
  Oficina y taller (0051, `area_productiva`): en costos son 'generales empresa' (rubro "x · oficina"). Tipo 'general de actividad' = nómina de una
  actividad sin granja; aves se reparte por kg de huevo de cada granja.
- Cerdos: lo de sitio 1 (0049) se quitó en 0050; el trabajo de "sitio 1/2/3 en destinos" quedó en la rama `sitio-cerdos` (sin aplicar).
- Nómina (0052; nomina.js, nomina_semana.js, nomina_calculo.js; permiso 'nomina'): `grupos_nomina` (las hojas del Excel de RH: destino granja
  [+área] | actividad [área, se reparte] | planta | general, `etiqueta` = distintivo en costos como "nómina · mezcal", tarifas propias de domingo/
  cargada/encerrada), `empleados` (número único, sueldo semanal, destino propio opcional, `fiscal_modo` global|pct|monto|nada, infonavit),
  `prestamos_nomina` (abonos = los de nóminas aplicadas, FIFO en `v_prestamos_nomina`), `nomina_config` (% fiscal global, tarifas, billetes).
  `crear_nomina(lunes)` copia empleados activos (sueldo, tarifas, infonavit, abono sugerido) y también agrega los que falten; `guardar_nomina()`
  (borrador; abono ≤ saldo) recalcula con `nomina_calcular()` = misma fórmula que app/nomina_calculo.js (percepciones, faltas × diario, neto,
  tarjeta, efectivo en pesos cerrados, costo = percepciones − faltas). `aplicar_nomina()` (sin efectivo negativo) → entra a `v_nomina_costos`
  (costos_detalle, y costo_crianza si es aves de la granja de crianza); `reabrir_nomina()` solo admin. Excel (5 hojas: nómina, resumen, sobres con
  billetes, tarjeta, préstamos) e impresión de sobres y lista de firmas (#zona-impresion + @media print). Arranque: `scripts/generar_nomina_inicial.py
  NOMINA.xlsx salida.sql` (fuera del repo: trae sueldos). La tabla `empleados` vieja de 0001 (vacía) se reemplazó.
  Ajustes (0053): razón social (`empresa_factura_id`, la del grupo si no tiene) y `dado_alta` por empleado (copiados al renglón; Excel "Tarjeta" por razón
  social); préstamo nuevo en la semana (`prestamo_nuevo`, `prestamo_semanas`, `prestamo_gracia`): suma al neto/efectivo, no al costo; `aplicar_nomina()`
  crea el préstamo (`prestamos_nomina.nomina_id`, `inicio_descuento` = fin + 1 + 7 × gracia), `reabrir_nomina()` lo quita si no tiene abonos; `gracia` =
  sin abono esa semana; el abono se sugiere desde `inicio_descuento`. Pantalla: tabla en caja con encabezado fijo y su propia barra horizontal + botones
  ◀ ▶ / Captura / Préstamos / Totales. Impresión: etiquetas de sobre (@page dinámico, como Etiq.docx de RH)
  y "Excel formato RH" (columnas de Etiq.xlsx: grupo … SUELDO, DIA, EXT O CARG, PRESTAMO … ABONO, DIA, INFONAVIT, TARJETA, TOTAL).
  Etiquetas (0055): de fuera 7.5 × 5 cm (número, puesto o grupo, nombre) y de dentro 5 × 7.5 cm vertical (número + SUELDO, DIA, EXT O CARG, PRESTAMO,
  ABONO, INFONAVIT, MENOS DIA, TARJETA, TOTAL como Etiq - copia.docx); solo empleados con efectivo. Históricas: `nominas.historica` (cargadas del Excel
  con `scripts/generar_nomina_historia.py`): aplicadas, cuentan en costos, sus abonos NO bajan préstamos (v_prestamos_nomina las excluye). El Excel de RH
  repite números de empleado: el segundo recibe uno nuevo después del más alto (mismo orden en arranque e historia; nota en el empleado). Pagos por hora,
  destajo o "cargadas" sin sueldo fijo = empleados con sueldo 0 y todo en extras.
  Razón social inicial: `scripts/generar_nomina_razones.py` (hoja HOJASPARAFIRMARNOMINA, columna D: HTO/HBTO = Carlos Humberto, MRNT/MARONT = Maront,
  REAL = Pecuaria Real Victoria; con clave = dado de alta; la clave queda en notas). Fuera del repo.
- Almacenes de planta (`grupos_almacen`): Sorgo (zona roja 4,800 t + 10 t tolvas) y Maíz (zona amarilla 1,350 t + 10 t) separados (0023).
- Materias primas nuevas: `crear_materia_prima()` (capturista de planta) las deja `revisada = false`; el
  administrador las revisa en Planta → Materias primas. Duplicados por `nombre_normalizado()` (sin acentos).
- Fórmulas nuevas: `crear_formula()` (copia de otra o vacía, `revisada = false`). Una fórmula sin ingredientes toma
  los de su primera orden (`base_formula_vacia()` dentro de `guardar_orden()`). Revisión en Planta → Fórmulas.
- Seguridad: RLS en todas las tablas con `aplicar_seguridad(tabla, modulo)`: capturar = permiso del módulo en
  `perfil_modulos`, borrar = administrador. Desde 0026 `perfil_modulos.nivel` = 'ver' | 'capturar'; `puede_ver(m)`
  (admin y director ven todo) y `puede_capturar(m)`. Permisos: avisos, granjas, planta, ventas_<especie>, cobranza
  ('ventas' quedó inactivo). Planta y sus catálogos se leen con `puede_ver('planta')`; ventas por especie (cobranza
  ve todas); pagos con 'cobranza'. Catálogos generales (granjas, clientes, cuentas) los lee todo usuario activo.
  En la página: `sesion.puedeVer/puedeCapturar`; menú, Inicio y pestañas de Ventas se filtran por permiso.
  Al crear una tabla nueva de un módulo, su regla de lectura debe usar `puede_ver(modulo)`.
- Catálogos cerrados (fórmulas, casetas, materias primas); nada de nombres libres en movimientos.

## Probar SQL localmente
PostgreSQL 16 está disponible en el contenedor. `supabase/tests/supabase_stub.sql` simula `auth.users`,
`auth.uid()` y el rol `authenticated`. `supabase/tests/cargar_todo.sh` carga todo en el orden de Supabase (0001, 0002, seed, 0003…).
`supabase/tests/correr_sql.sh` corre todas las pruebas SQL (cada una en base nueva) y compara los errores esperados.
Al agregar una migración: agregarla a `cargar_todo.sh` y a `docs/instalar-base-de-datos.md`, y correr
`scripts/juntar_base.sh` (regenera `supabase/base_completa.sql`, la instalación en un solo archivo para proyectos nuevos).
Croquis y capacidades de la planta: `docs/planta/`.
Casetas y tolvas: `scripts/generar_casetas.py` genera `supabase/datos/0001_casetas_tolvas.sql` desde CAPACIDADES.xlsx
(una hoja por granja; la capacidad de tolvas de la hoja es la de CADA tolva). Los archivos de `supabase/datos/` son repetibles.
El SQL Editor de Supabase puede correr cada instrucción en otra conexión: no usar tablas temporales entre
instrucciones; usar una sola instrucción con CTE (`with datos as (values …)`) por cada paso.

## Plan
Plan de acción del proyecto (fases 0–8, tareas, formatos): documento "Plan de acción — Plataforma ERP
Pecuaria Real Victoria" en el proyecto de claude.ai.
