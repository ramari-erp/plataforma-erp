const { chromium } = require('playwright'); const fs = require('fs');
const path = require('path'); const os = require('os');
const S = __dirname, R = path.resolve(__dirname, '../..'), OUT = process.env.SALIDA || os.tmpdir();
const FALSAS = { '/app/api.js': 'api_falsa_compras.js', '/app/api_falsa.js': 'api_falsa.js' };
// Factura CFDI 4.0 de ejemplo: un concepto con IVA y otro sin IVA
const XML = `<?xml version="1.0" encoding="UTF-8"?>
<cfdi:Comprobante xmlns:cfdi="http://www.sat.gob.mx/cfd/4" xmlns:tfd="http://www.sat.gob.mx/TimbreFiscalDigital" Version="4.0" Serie="A" Folio="1002"
  Fecha="2026-12-08T10:00:00" SubTotal="7000.00" Moneda="MXN" Total="7640.00" TipoDeComprobante="I">
  <cfdi:Emisor Rfc="VNO010101AAA" Nombre="VETERINARIA DEL NORTE"/><cfdi:Receptor Rfc="PRV990101AB1" Nombre="PECUARIA REAL VICTORIA"/>
  <cfdi:Conceptos>
    <cfdi:Concepto Cantidad="10" Unidad="Frasco" Descripcion="BAYTRIL" ValorUnitario="400.00" Importe="4000.00">
      <cfdi:Impuestos><cfdi:Traslados><cfdi:Traslado Base="4000.00" Impuesto="002" TipoFactor="Tasa" TasaOCuota="0.160000" Importe="640.00"/></cfdi:Traslados></cfdi:Impuestos></cfdi:Concepto>
    <cfdi:Concepto Cantidad="20" Unidad="Caja" Descripcion="GUANTES DE NITRILO" ValorUnitario="150.00" Importe="3000.00"/>
  </cfdi:Conceptos>
  <cfdi:Impuestos TotalImpuestosTrasladados="640.00"><cfdi:Traslados><cfdi:Traslado Base="4000.00" Impuesto="002" TipoFactor="Tasa" TasaOCuota="0.160000" Importe="640.00"/></cfdi:Traslados></cfdi:Impuestos>
  <cfdi:Complemento><tfd:TimbreFiscalDigital UUID="bbbb-2222-cccc"/></cfdi:Complemento>
</cfdi:Comprobante>`;
const txt2 = async (pg, s) => (await pg.textContent(s)).replace(/\s+/g, ' ').trim();
(async () => {
  const b = await chromium.launch();
  for (const [nombre, vp] of [['escritorio', { width: 1280, height: 900 }], ['celular', { width: 390, height: 844 }]]) {
    const pg = await b.newPage({ viewport: vp }); const errores = []; pg.on('dialog', (d) => d.accept());
    pg.on('pageerror', (e) => errores.push(e.message)); pg.on('console', (m) => m.type() === 'error' && errores.push(m.text()));
    await pg.route('http://local/**', (r) => { let ruta = new URL(r.request().url()).pathname; if (ruta === '/') ruta = '/index.html';
      const a = FALSAS[ruta] ? `${S}/${FALSAS[ruta]}` : R + ruta;
      r.fulfill({ body: fs.readFileSync(a), contentType: a.endsWith('.js') ? 'text/javascript' : a.endsWith('.css') ? 'text/css' : 'text/html' }); });
    await pg.goto('http://local/'); await pg.fill('input[name=email]', 'a@b.c'); await pg.fill('input[name=password]', 'bien'); await pg.click('button[type=submit]');
    await pg.waitForSelector('#avisos-inicio');
    const scroll = async (e) => { const w = await pg.evaluate(() => document.documentElement.scrollWidth); if (w > vp.width) console.log(nombre, `scroll horizontal en ${e}: SÍ (${w})`); };

    // Compras: nueva compra con XML, pago parcial
    await pg.goto('http://local/#/compras'); await pg.waitForSelector('#form-compra'); await pg.waitForSelector('#tabla-compras');
    console.log(nombre, 'menú tiene Compras:', await pg.$$eval('#menu a', (l) => l.some((a) => a.textContent.includes('Compras y pagos') && !a.classList.contains('pendiente'))));
    console.log(nombre, 'pestañas:', await pg.$$eval('#zona-compras .pestanas a', (l) => l.map((a) => a.textContent).join(', ')));
    await pg.setInputFiles('#form-compra [data-xml]', { name: 'factura.xml', mimeType: 'text/xml', buffer: Buffer.from(XML) });
    await pg.waitForFunction(() => document.querySelector('#form-compra [name=proveedor]').value);
    console.log(nombre, 'del XML:', await pg.inputValue('#form-compra [name=proveedor]'), '|', await pg.inputValue('#form-compra [name=proveedor_rfc]'), '| razón',
      await pg.$eval('#form-compra [name=empresa_factura_id]', (s) => s.selectedOptions[0].textContent), '|', (await pg.textContent('#totales-compra')).replace(/\s+/g, ' '));
    console.log(nombre, 'renglones:', await pg.$$eval('#renglones-compra tbody tr', (l) => l.map((tr) => `${tr.querySelector('[name=concepto]').value} ${tr.querySelector('[name=lleva_iva]').checked ? 'IVA' : 'sin IVA'}`).join(' | ')));
    if (await pg.isVisible('#renglones-compra tbody tr >> nth=0 >> [name=piezas]')) {
      await pg.fill('#renglones-compra tbody tr >> nth=0 >> [name=piezas]', '100');
      console.log(nombre, 'importe por paquete:', await txt2(pg, '#renglones-compra tbody tr >> nth=0 >> .importe'));
    }
    await pg.check('#form-compra [name=pago][value=parcial]');
    await pg.selectOption('#form-compra [name=cuenta_id]', '2'); await pg.fill('#form-compra [name=monto_pago]', '3000');
    await pg.setInputFiles('#form-compra [name=comprobantes]', { name: 'nota.jpg', mimeType: 'image/jpeg', buffer: Buffer.from([255, 216, 255]) });
    await pg.click('#form-compra button[type=submit]'); await pg.waitForTimeout(200);   // falta elegir los guantes del catálogo
    console.log(nombre, 'sin elegir:', await pg.evaluate(() => !window.__compra), await pg.$$eval('#renglones-compra input.sin-elegir', (l) => l.map((i) => i.value).join(',')));
    await pg.click('#renglones-compra tbody tr >> nth=1 >> [name=concepto]'); await pg.waitForSelector('.sugerencias li[data-nuevo]');
    console.log(nombre, 'sugerencias guantes:', await txt2(pg, '.sugerencias'));
    await pg.click('.sugerencias li[data-nuevo]');
    await pg.fill('#form-compra [name=ret_isr_pct]', '1.25');
    console.log(nombre, 'totales con retención:', await txt2(pg, '#totales-compra'));
    await pg.click('#form-compra button[type=submit]'); await pg.waitForFunction(() => window.__egreso);
    console.log(nombre, 'compra:', JSON.stringify(await pg.evaluate(() => ({ d: window.__compra.compra.destino, ret: [window.__compra.compra.ret_iva_pct, window.__compra.compra.ret_isr_pct], r: window.__compra.renglones.map((x) => [x.articulo_id, x.articulo_nuevo, x.lleva_iva, x.piezas_por_unidad]), f: window.__compra.facturas }))));
    console.log(nombre, 'pago con la compra:', JSON.stringify(await pg.evaluate(() => [window.__egreso.aplicaciones, window.__comprobantes, window.__subidos])));
    // Compra para granja (sin IVA), rubro obligatorio
    await pg.check('#form-compra [name=destino][value=granja]');
    await pg.selectOption('#form-compra [name=granja_id]', '1'); await pg.selectOption('#form-compra [name=area]', 'aves');
    console.log(nombre, 'pollita visible:', await pg.isVisible('#form-compra [name=lote_id]'));
    await scroll('compras');
    await pg.screenshot({ path: `${OUT}/${nombre}-compras.png`, fullPage: true });
    // Pagar una compra desde la lista
    await pg.evaluate(() => { window.__egreso = null; });
    await pg.click('[data-pagar="8"]'); await pg.waitForSelector('#tabla-aplicar');
    console.log(nombre, 'pago preparado:', await pg.inputValue('#form-pago [name=proveedor]'), '|', await pg.$$eval('#tabla-aplicar tbody tr', (l) => l.map((tr) => tr.innerText.replace(/\s+/g, ' ').slice(0, 60)).join(' | ')));
    await pg.fill('#form-pago [name=monto]', '');
    await pg.fill('#form-pago [name=desc_pago_pct]', '3');
    await pg.click('[data-todo]');
    console.log(nombre, 'resumen con pronto pago:', await txt2(pg, '#resumen-pago'));
    console.log(nombre, 'monto al pagar todo:', await pg.inputValue('#form-pago [name=monto]'));
    await pg.click('#form-pago button[type=submit]'); await pg.waitForFunction(() => window.__egreso);
    console.log(nombre, 'pago:', JSON.stringify(await pg.evaluate(() => [window.__egreso.e.monto, window.__egreso.aplicaciones])));
    // Pago de nómina (gasto suelto) con familia
    await pg.selectOption('#form-pago [name=cuenta_id]', '1'); await pg.fill('#form-pago [name=monto]', '7000');
    await pg.selectOption('#form-pago [name=categoria_egreso_id]', '16');
    console.log(nombre, 'hermano visible:', await pg.isVisible('#form-pago [name=familiar_id]'));
    await pg.evaluate(() => { window.__egreso = null; });
    await pg.click('#form-pago button[type=submit]'); await pg.waitForFunction(() => window.__egreso);
    console.log(nombre, 'pago familia:', JSON.stringify(await pg.evaluate(() => [window.__egreso.e.categoria_egreso_id, window.__egreso.e.familiar_id])));
    console.log(nombre, 'lista de pagos:', await pg.$$eval('#tabla-pagos tbody tr', (l) => l.length));
    await scroll('pagos');
    await pg.screenshot({ path: `${OUT}/${nombre}-pagos.png`, fullPage: true });

    // Por pagar: materia prima en bodega
    await pg.goto('http://local/#/compras/porpagar'); await pg.waitForSelector('#tabla-mp-sin-pagar');
    console.log(nombre, 'por pagar:', (await pg.textContent('#por-pagar .kpis')).replace(/\s+/g, ' ').trim());
    console.log(nombre, 'días:', await pg.$$eval('#tabla-por-pagar tbody tr', (l) => l.map((tr) => tr.cells[5].innerText).join(' | ')));
    await pg.check('[data-llegada="2"]'); await pg.click('#pagar-mp'); await pg.waitForSelector('#tabla-aplicar');
    console.log(nombre, 'pago MP:', await pg.inputValue('#form-pago [name=monto]'), (await pg.textContent('#tabla-aplicar')).includes('SORGO'));
    await scroll('por pagar');

    // Un pago para varias facturas (XML) y una en dólares pagada en pesos
    const xml = (uuid, total, moneda, folio) => `<?xml version="1.0"?><cfdi:Comprobante xmlns:cfdi="http://www.sat.gob.mx/cfd/4" xmlns:tfd="http://www.sat.gob.mx/TimbreFiscalDigital" Version="4.0" Serie="A" Folio="${folio}" Fecha="2026-12-01T10:00:00" Moneda="${moneda}" SubTotal="${total}" Total="${total}" TipoDeComprobante="I"><cfdi:Emisor Rfc="VNO010101AAA" Nombre="VETERINARIA DEL NORTE"/><cfdi:Receptor Rfc="PRV990101AB1" Nombre="PRV"/><cfdi:Conceptos><cfdi:Concepto Cantidad="1" Descripcion="X" Importe="${total}"/></cfdi:Conceptos><cfdi:Complemento><tfd:TimbreFiscalDigital UUID="${uuid}"/></cfdi:Complemento></cfdi:Comprobante>`;
    await pg.goto('http://local/#/compras/pagos'); await pg.waitForSelector('#form-pago');
    await pg.evaluate(() => { window.__egreso = null; });
    await pg.selectOption('#form-pago [name=cuenta_id]', '2');
    await pg.setInputFiles('#form-pago [name=xmls]', [
      { name: 'a.xml', mimeType: 'text/xml', buffer: Buffer.from(xml('aaaa-1111', 3000, 'MXN', '1001')) },
      { name: 'b.xml', mimeType: 'text/xml', buffer: Buffer.from(xml('bbbb-2222', 500, 'USD', '9')) },
      { name: 'c.xml', mimeType: 'text/xml', buffer: Buffer.from(xml('cccc-3333', 800, 'MXN', '5')) }]);
    await pg.waitForSelector('#xml-pago li');
    console.log(nombre, 'xml leídos:', (await pg.textContent('#xml-pago')).replace(/\s+/g, ' ').trim());
    console.log(nombre, 'proveedor del xml:', await pg.inputValue('#form-pago [name=proveedor]'), '| pesos visible:', await pg.isVisible('#tabla-aplicar [name=pesos]'));
    await pg.fill('#tabla-aplicar tr[data-fila="compra_id:10"] [name=pesos]', '9250');
    await pg.fill('#form-pago [name=monto]', '12250');
    console.log(nombre, 'resumen USD:', await txt2(pg, '#resumen-pago'), '|', await txt2(pg, '#tabla-aplicar tr[data-fila="compra_id:10"] [data-tc]'));
    await pg.click('#form-pago button[type=submit]'); await pg.waitForFunction(() => window.__egreso);
    console.log(nombre, 'pago varias facturas:', JSON.stringify(await pg.evaluate(() => [window.__egreso.e.monto, window.__egreso.aplicaciones])));
    await scroll('pago xml');
    await pg.screenshot({ path: `${OUT}/${nombre}-pago-xml.png`, fullPage: true });

    // Compra de un servicio: el catálogo filtra al escribir
    await pg.goto('http://local/#/compras/compras'); await pg.waitForSelector('#form-compra'); await pg.waitForSelector('#tabla-compras');
    console.log(nombre, 'botón pagar:', await pg.$$eval('#tabla-compras [data-pagar]', (l) => l.map((x) => x.textContent).join(' | ')));
    await pg.check('#form-compra [name=destino][value=general]');
    await pg.fill('#form-compra [name=proveedor]', 'TRANSPORTES DEL BAJIO'); await pg.selectOption('#form-compra [name=empresa_factura_id]', '1');
    await pg.fill('#renglones-compra tbody tr >> nth=0 >> [name=concepto]', 'flete caja');
    await pg.waitForSelector('.sugerencias:not(.oculto) li[data-i]');
    console.log(nombre, 'buscar "flete caja":', await txt2(pg, '.sugerencias'));
    await pg.keyboard.press('ArrowDown'); await pg.keyboard.press('Enter');
    console.log(nombre, 'elegido:', await pg.inputValue('#renglones-compra tbody tr >> nth=0 >> [name=concepto]'), await pg.inputValue('#renglones-compra tbody tr >> nth=0 >> [name=rubro]'));
    await pg.fill('#renglones-compra tbody tr >> nth=0 >> [name=cantidad]', '1'); await pg.fill('#renglones-compra tbody tr >> nth=0 >> [name=precio]', '10000');
    await pg.fill('#form-compra [name=ret_iva_pct]', '4');
    console.log(nombre, 'flete con retención:', await txt2(pg, '#totales-compra'));
    await pg.fill('#form-compra [name=descuento_pct]', '5');
    console.log(nombre, 'flete con descuento:', await txt2(pg, '#totales-compra'));
    await scroll('compra con buscador');
    await pg.screenshot({ path: `${OUT}/${nombre}-compra-buscador.png`, fullPage: true });
    await pg.evaluate(() => { window.__compra = null; });
    await pg.click('#form-compra button[type=submit]'); await pg.waitForFunction(() => window.__compra);
    console.log(nombre, 'compra servicio:', JSON.stringify(await pg.evaluate(() => [window.__compra.compra.ret_iva_pct, window.__compra.compra.descuento_pct, window.__compra.renglones.map((x) => [x.producto_id, x.producto_nuevo, x.rubro])])));

    await pg.goto('http://local/#/compras/productos'); await pg.waitForSelector('#tabla-productos');
    await pg.fill('#filtros-productos [name=buscar]', 'honorarios'); await pg.waitForTimeout(100);
    console.log(nombre, 'productos:', await txt2(pg, '#lista-productos'));
    // "Es el mismo que…": el nuevo pasa a ser otro nombre de uno que ya existe
    await pg.fill('#tabla-productos tr[data-id="4"] [name=mismo]', 'flete'); await pg.waitForSelector('.sugerencias:not(.oculto) li');
    await pg.click('.sugerencias:not(.oculto) li'); await pg.click('#tabla-productos tr[data-id="4"] [data-relacionar]');
    await pg.waitForFunction(() => window.__relacion);
    console.log(nombre, 'relacionado:', JSON.stringify(await pg.evaluate(() => window.__relacion)));
    await pg.fill('#filtros-productos [name=buscar]', 'torton'); await pg.waitForTimeout(100);
    console.log(nombre, 'busca por el otro nombre:', await txt2(pg, '#lista-productos'));
    await pg.click('#tabla-productos tr[data-id="1"] [data-otro-nombre]'); await pg.fill('#tabla-productos tr[data-id="1"] [name=otro_nombre]', 'Flete local');
    await pg.click('#tabla-productos tr[data-id="1"] [data-agregar-nombre]'); await pg.waitForFunction(() => window.__otroNombre);
    console.log(nombre, 'otro nombre:', JSON.stringify(await pg.evaluate(() => window.__otroNombre)));
    await pg.goto('http://local/#/compras/compras'); await pg.goto('http://local/#/compras/productos'); await pg.waitForSelector('#tabla-productos');
    // Repetidos del catálogo
    await pg.waitForSelector('#tabla-prod-parecidos');
    await pg.click('#tabla-prod-parecidos tr[data-a="2"] [data-distintos]'); await pg.waitForFunction(() => window.__prodDistintos);
    await pg.waitForSelector('#tabla-prod-parecidos'); await pg.click('#tabla-prod-parecidos tr[data-a="2"] [data-quedar="b"]'); await pg.waitForFunction(() => window.__fusionProd);
    await pg.fill('#filtros-productos [name=buscar]', ''); await pg.waitForTimeout(100);
    await pg.check('#tabla-productos tr[data-id="3"] [data-marcar]');
    console.log(nombre, 'barra juntar:', await txt2(pg, '#cuantos-marcados'));
    await pg.fill('#juntar-marcados [name=destino_marcados]', 'honorarios'); await pg.waitForSelector('.sugerencias:not(.oculto) li');
    await pg.click('.sugerencias:not(.oculto) li'); await pg.click('[data-juntar-marcados]');
    await pg.waitForFunction(() => window.__fusionProd.length > 1);
    console.log(nombre, 'repetidos:', JSON.stringify(await pg.evaluate(() => [window.__prodDistintos, window.__fusionProd])));
    await scroll('productos repetidos');
    await pg.screenshot({ path: `${OUT}/${nombre}-productos-repetidos.png`, fullPage: true });
    await pg.goto('http://local/#/compras/compras'); await pg.goto('http://local/#/compras/productos'); await pg.waitForSelector('#tabla-productos');
    await pg.fill('#filtros-productos [name=buscar]', 'honorarios'); await pg.waitForTimeout(100);
    await pg.click('#tabla-productos tr[data-id="4"] [data-aceptar]'); await pg.waitForTimeout(150);
    console.log(nombre, 'producto aceptado:', JSON.stringify(await pg.evaluate(() => window.__productos)));
    // Un producto de factura que es materia prima de la planta (VIMIFOS 21% = ORTOFOSFATO)
    await pg.evaluate(() => { window.__relacion = null; });
    await pg.fill('#filtros-productos [name=buscar]', 'vimifos'); await pg.waitForTimeout(100);
    await pg.fill('#tabla-productos tr[data-id="5"] [name=mismo]', 'ortofos'); await pg.waitForSelector('.sugerencias:not(.oculto) li');
    await pg.click('.sugerencias:not(.oculto) li'); await pg.click('#tabla-productos tr[data-id="5"] [data-relacionar]');
    await pg.waitForFunction(() => window.__relacion);
    await pg.waitForSelector('#tabla-productos tr[data-id="5"] [data-quitar-mp]');
    console.log(nombre, 'materia prima:', JSON.stringify(await pg.evaluate(() => window.__relacion)), await txt2(pg, '#tabla-productos tr[data-id="5"]'));
    await scroll('productos');

    // Proveedores repetidos
    // (diálogos aceptados desde el inicio)
    await pg.goto('http://local/#/compras/proveedores'); await pg.waitForSelector('#tabla-parecidos');
    console.log(nombre, 'parecidos:', await txt2(pg, '#tabla-parecidos tbody'));
    await pg.click('#tabla-parecidos tr[data-a="5"] [data-quedar="a"]'); await pg.waitForTimeout(150);
    await pg.waitForSelector('#tabla-parecidos'); await pg.click('#tabla-parecidos tr[data-a="7"] [data-distintos]'); await pg.waitForTimeout(150);
    await pg.waitForSelector('#tabla-proveedores');
    await pg.fill('#filtros-proveedores [name=buscar]', 'ecozoo'); await pg.waitForTimeout(80);
    await pg.click('#tabla-proveedores tr[data-id="4"] [data-juntar]');
    await pg.fill('#tabla-proveedores tr[data-de="4"] [name=destino]', 'landus'); await pg.waitForSelector('.sugerencias:not(.oculto) li[data-i]');
    await pg.click('.sugerencias li[data-i]'); await pg.waitForTimeout(150);
    console.log(nombre, 'fusiones:', JSON.stringify(await pg.evaluate(() => [window.__fusiones, window.__distintos])));
    await scroll('proveedores');
    await pg.screenshot({ path: `${OUT}/${nombre}-proveedores.png`, fullPage: true });

    // Cuentas
    await pg.goto('http://local/#/compras/cuentas'); await pg.waitForSelector('#tabla-saldos');
    console.log(nombre, 'saldos:', (await pg.textContent('#saldos-cuentas .kpis')).replace(/\s+/g, ' ').trim());
    await pg.click('[data-movs="2"]'); await pg.waitForSelector('#tabla-movs');
    console.log(nombre, 'movimientos:', await pg.$$eval('#tabla-movs tbody tr', (l) => l.map((tr) => tr.cells[4].innerText).join(' → ')));
    await pg.click('#saldos-cuentas ~ details summary, details summary');
    await pg.fill('#tabla-config-cuentas tr[data-cuenta="1"] [name=saldo]', '25000'); await pg.fill('#tabla-config-cuentas tr[data-cuenta="1"] [name=fecha]', '2026-12-01');
    await pg.click('#tabla-config-cuentas tr[data-cuenta="1"] [data-guardar-cuenta]'); await pg.waitForFunction(() => window.__cuenta);
    console.log(nombre, 'cuenta configurada:', JSON.stringify(await pg.evaluate(() => window.__cuenta)));
    await pg.waitForSelector('#form-cuenta-nueva');
    await pg.fill('#form-cuenta-nueva [name=banco]', 'Banorte'); await pg.fill('#form-cuenta-nueva [name=numero]', '072 320 0123 4567 8901');
    await pg.selectOption('#form-cuenta-nueva [name=moneda]', 'USD');
    await pg.click('#form-cuenta-nueva button[type=submit]'); await pg.waitForTimeout(150);
    console.log(nombre, 'sin razón social:', await pg.evaluate(() => (window.__cuentasGuardadas || []).filter((x) => !x.id).length));
    await pg.selectOption('#form-cuenta-nueva [name=empresa_factura_id]', { index: 1 });
    await pg.click('#form-cuenta-nueva button[type=submit]'); await pg.waitForTimeout(200);
    console.log(nombre, 'cuentas guardadas:', JSON.stringify(await pg.evaluate(() => window.__cuentasGuardadas)));
    await scroll('cuentas');
    await pg.screenshot({ path: `${OUT}/${nombre}-cuentas.png`, fullPage: true });

    // Generales y familia
    await pg.goto('http://local/#/compras/generales'); await pg.waitForSelector('#tabla-generales');
    console.log(nombre, 'generales:', (await pg.textContent('#lista-generales .kpis')).replace(/\s+/g, ' ').trim());
    await pg.goto('http://local/#/compras/familia'); await pg.waitForSelector('#tabla-familia');
    console.log(nombre, 'familia:', await pg.$$eval('#tabla-familia tbody tr', (l) => l.map((tr) => tr.innerText.replace(/\s+/g, ' ')).join(' | ')));
    await scroll('familia');

    // Revisión del dueño
    await pg.goto('http://local/#/compras/revision'); await pg.waitForSelector('.pago-revision');
    console.log(nombre, 'revisión:', (await pg.textContent('#contador-revision')).replace(/\s+/g, ' ').trim(), '| tarjetas', await pg.$$eval('.pago-revision', (l) => l.length));
    await pg.check('.pago-revision[data-id="2"] [data-revisado]'); await pg.waitForFunction(() => window.__revision?.length);
    await pg.selectOption('#filtros-revision [name=ver]', 'todos'); await pg.waitForSelector('.pago-revision[data-id="1"]');
    console.log(nombre, 'contador después:', (await pg.textContent('#contador-revision .kpi')).replace(/\s+/g, ' ').trim());
    await scroll('revisión');
    await pg.screenshot({ path: `${OUT}/${nombre}-revision.png`, fullPage: true });

    // Almacén: por llegar
    await pg.evaluate(() => { window.__perfilPrueba = { id: 'a', nombre: 'Rafael', rol: 'administrador', activo: true, modulos: [], captura: [] }; });
    await pg.goto('http://local/#/almacen/porllegar'); await pg.waitForSelector('.compra-por-llegar');
    await pg.fill('[data-renglon="2"]', '60'); await pg.click('[data-recibir]'); await pg.waitForFunction(() => window.__recibir);
    console.log(nombre, 'recibido:', JSON.stringify(await pg.evaluate(() => window.__recibir.renglones)));
    await scroll('por llegar');

    // Cobranza: una factura para varias ventas de Surexport
    await pg.goto('http://local/#/ventas/cobranza'); await pg.waitForSelector('[data-estado="3"]');
    await pg.click('[data-estado="3"]'); await pg.waitForSelector('#facturar-juntas');
    await pg.click('#facturar-juntas summary');
    await pg.check('[data-facturar="10"]'); await pg.check('[data-facturar="11"]'); await pg.fill('[name=fj_numero]', 'SX-900');
    await pg.click('#btn-facturar-juntas'); await pg.waitForFunction(() => window.__facturar);
    console.log(nombre, 'facturar juntas:', JSON.stringify(await pg.evaluate(() => window.__facturar)));
    await scroll('cobranza');
    console.log(nombre, 'errores:', errores);
    await pg.close();
  }
  await b.close();
})();
