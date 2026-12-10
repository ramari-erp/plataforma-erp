const { chromium } = require('playwright'); const fs = require('fs');
const path = require('path'); const os = require('os');
const S = __dirname, R = path.resolve(__dirname, '../..'), OUT = process.env.SALIDA || os.tmpdir();
const txt = async (pg, s) => (await pg.textContent(s)).replace(/\s+/g, ' ').trim();

async function abrir(b, vp, perfil, errores) {
  const pg = await b.newPage({ viewport: vp });
  pg.on('pageerror', (e) => errores.push(e.message)); pg.on('console', (m) => m.type() === 'error' && errores.push(m.text()));
  if (perfil) await pg.addInitScript((p) => { window.__perfilPrueba = p.perfil; window.__misGranjas = p.granjas; }, perfil);
  await pg.route('http://local/**', (r) => { let ruta = new URL(r.request().url()).pathname; if (ruta === '/') ruta = '/index.html';
    const a = ruta === '/app/api.js' ? `${S}/api_falsa.js` : R + ruta;
    r.fulfill({ body: fs.readFileSync(a), contentType: a.endsWith('.js') ? 'text/javascript' : a.endsWith('.css') ? 'text/css' : 'text/html' }); });
  await pg.goto('http://local/'); await pg.fill('input[name=email]', 'a@b.c'); await pg.fill('input[name=password]', 'bien'); await pg.click('button[type=submit]');
  await pg.waitForSelector('.accesos');
  return pg;
}

(async () => {
  const b = await chromium.launch();
  for (const [nombre, vp] of [['escritorio', { width: 1280, height: 900 }], ['celular', { width: 390, height: 844 }]]) {
    const errores = [];
    // 1) Granja Durazno: pide y recibe
    let pg = await abrir(b, vp, { perfil: { id: 'g', nombre: 'Granja Durazno', rol: 'encargado_granja', activo: true, modulos: ['almacen_granja'], captura: ['almacen_granja'] }, granjas: [{ granja_id: 3 }] }, errores);
    console.log(nombre, 'granja menú:', await pg.$$eval('#menu a', (x) => x.map((a) => a.textContent.trim()).join(' | ')));
    await pg.goto('http://local/#/almacen/pedidos'); await pg.waitForSelector('#form-pedido'); await pg.waitForSelector('#lista-pedidos table');
    console.log(nombre, 'pestañas granja:', await pg.$$eval('.pestanas a', (x) => x.map((a) => a.textContent).join(' | ')));
    console.log(nombre, 'granjas para pedir:', await pg.$$eval('#form-pedido [name=granja] option', (o) => o.map((x) => x.textContent).join(',')), '| elegida:', await pg.inputValue('#form-pedido [name=granja]'));
    const r = '#renglones-pedido tr';
    await pg.fill(`${r} >> nth=0 >> [name=articulo]`, 'AL0376 · ZYTRA 1LT'); await pg.fill(`${r} >> nth=0 >> [name=cantidad]`, '20');
    console.log(nombre, 'hay en almacén:', await pg.textContent(`${r} >> nth=0 >> .hay`));
    await pg.fill(`${r} >> nth=1 >> [name=articulo]`, 'baytril'); await pg.fill(`${r} >> nth=1 >> [name=cantidad]`, '5');
    await pg.selectOption('#form-pedido [name=area]', 'cerdos');
    await pg.screenshot({ path: `${OUT}/${nombre}-almacen-pedido.png`, fullPage: true });
    await pg.click('#form-pedido button[type=submit]'); await pg.waitForTimeout(200);
    console.log(nombre, 'pedido enviado:', JSON.stringify(await pg.evaluate(() => window.__pedido)));
    console.log(nombre, 'botones granja:', await pg.$$eval('#lista-pedidos tbody tr td.acciones', (x) => x.map((t) => t.textContent.replace(/\s+/g, ' ').trim()).join(' || ')));
    await pg.click('[data-recibir="2"]');
    await pg.fill('[name=nota_rec]', 'faltó 1 caja'); await pg.click('[data-rec="no"]'); await pg.waitForTimeout(150);
    console.log(nombre, 'recibido:', JSON.stringify(await pg.evaluate(() => window.__recibido)));
    const ancho1 = await pg.evaluate(() => document.documentElement.scrollWidth);
    console.log(nombre, 'scroll granja:', ancho1 > vp.width ? `SÍ ${ancho1}` : 'no');
    await pg.close();

    // 2) Administrador / almacén: surtir, entrada, salida, existencias, corte, cargos, artículos
    pg = await abrir(b, vp, null, errores);
    await pg.goto('http://local/#/almacen/pedidos'); await pg.waitForSelector('[data-surtir="1"]');
    await pg.click('[data-surtir="1"]'); await pg.waitForSelector('[data-form-surtir]');
    console.log(nombre, 'surtir propuesto:', await pg.$$eval('[data-form-surtir] [name=cantidad]', (x) => x.map((i) => i.value).join(',')));
    await pg.fill('[data-form-surtir] tr[data-renglon="12"] [name=surtido]', 'AL0222 · CLAVOS');
    await pg.click('[data-form-surtir] button[type=submit]'); await pg.waitForTimeout(200);
    console.log(nombre, 'surtido:', JSON.stringify(await pg.evaluate(() => window.__surtido)));

    await pg.goto('http://local/#/almacen/entradas'); await pg.waitForSelector('#form-entrada'); await pg.waitForSelector('#historial-entradas table');
    const re = '#renglones-entrada tbody tr';
    await pg.fill(`${re} >> nth=0 >> [name=articulo]`, 'ZYTRA 1LT'); await pg.fill(`${re} >> nth=0 >> [name=cantidad]`, '100'); await pg.fill(`${re} >> nth=0 >> [name=costo]`, '300');
    await pg.fill('#form-entrada [name=factura]', 'FV-78');
    await pg.setInputFiles('#form-entrada [name=archivo]', { name: 'factura FV-78.pdf', mimeType: 'application/pdf', buffer: Buffer.from('%PDF-1.4') });
    console.log(nombre, 'total entrada:', await pg.textContent('#total-entrada'));
    await pg.click('#form-entrada [data-no-esta]'); await pg.fill('[name=na_nombre]', 'cono'); await pg.waitForTimeout(100);
    console.log(nombre, 'parecidos:', await txt(pg, '[data-na-parecidos]'));
    await pg.fill('[name=na_nombre]', 'Cinta canela'); await pg.selectOption('[name=na_categoria]', 'papelería'); await pg.click('[data-na-guardar]'); await pg.waitForTimeout(150);
    console.log(nombre, 'artículo nuevo:', JSON.stringify(await pg.evaluate(() => window.__articulo)), await pg.inputValue(`${re} >> nth=1 >> [name=articulo]`));
    await pg.fill(`${re} >> nth=1 >> [name=cantidad]`, '10'); await pg.fill(`${re} >> nth=1 >> [name=costo]`, '25');
    await pg.screenshot({ path: `${OUT}/${nombre}-almacen-entrada.png`, fullPage: true });
    await pg.click('#form-entrada button[type=submit]'); await pg.waitForTimeout(200);
    console.log(nombre, 'entrada:', JSON.stringify(await pg.evaluate(() => [window.__archivo, window.__entrada])));

    await pg.goto('http://local/#/almacen/salidas'); await pg.waitForSelector('#form-salida'); await pg.waitForSelector('#historial-salidas table');
    const rs = '#renglones-salida tbody tr';
    await pg.selectOption('#form-salida [name=granja]', '7'); await pg.selectOption('#form-salida [name=area]', 'aves');
    await pg.fill(`${rs} >> nth=0 >> [name=articulo]`, 'BAYTRIL'); await pg.fill(`${rs} >> nth=0 >> [name=cantidad]`, '40');
    console.log(nombre, 'hay salida (40 > 15 en rojo):', await pg.innerHTML(`${rs} >> nth=0 >> .hay`));
    await pg.click('#form-salida button[type=submit]'); await pg.waitForTimeout(200);
    console.log(nombre, 'salida:', JSON.stringify(await pg.evaluate(() => window.__salida)));
    await pg.selectOption('#form-salida [name=almacen]', '3'); await pg.waitForTimeout(150);
    console.log(nombre, 'almacén de granja fija la granja:', await pg.inputValue('#form-salida [name=granja]'), await pg.isDisabled('#form-salida [name=granja]'), await pg.inputValue('#form-salida [name=area]'));

    // Existencias físicas: inventario inicial del almacén de aves de Durazno, con un producto nuevo
    pg.on('dialog', (d) => d.accept());
    await pg.goto('http://local/#/almacen/fisicas'); await pg.waitForSelector('#elige-fisicas');
    await pg.selectOption('#elige-fisicas [name=almacen]', '3'); await pg.waitForSelector('#form-fisicas');
    console.log(nombre, 'estado físicas:', await txt(pg, '#zona-fisicas .caja'));
    await pg.fill('#tabla-fisicas tr[data-id="1"] [name=cantidad]', '900'); await pg.fill('#tabla-fisicas tr[data-id="1"] [name=costo]', '280');
    await pg.fill('#form-fisicas [name=buscar]', 'clavo'); await pg.waitForTimeout(50);
    await pg.fill('#tabla-fisicas tr[data-id="3"] [name=cantidad]', '150');
    await pg.click('#agregar-fisicas summary');
    await pg.fill('#agregar-fisicas [name=n_nombre]', 'Vitamina AD3E 500 ml'); await pg.click('#agregar-fisicas [data-agregar]'); await pg.waitForTimeout(250);
    await pg.fill('#agregar-fisicas [name=n_proveedor]', 'ecozoo'); await pg.waitForSelector('.sugerencias:not(.oculto) li');
    console.log(nombre, 'proveedores sugeridos:', await txt(pg, '.sugerencias:not(.oculto)'));
    await pg.click('.sugerencias li[data-i]');
    await pg.fill('#agregar-fisicas [name=n_presentacion]', 'caja'); await pg.fill('#agregar-fisicas [name=n_piezas]', '12');
    await pg.fill('#agregar-fisicas [name=n_precio]', '240'); await pg.fill('#agregar-fisicas [name=n_cantidad]', '30');
    console.log(nombre, 'costo nuevo:', await txt(pg, '#costo-nuevo'));
    await pg.click('#agregar-fisicas [data-agregar]'); await pg.waitForTimeout(50);
    console.log(nombre, 'resumen físicas:', await txt(pg, '#resumen-fisicas'));
    await pg.screenshot({ path: `${OUT}/${nombre}-almacen-fisicas.png`, fullPage: true });
    { const w = await pg.evaluate(() => document.documentElement.scrollWidth); if (w > vp.width) console.log(nombre, `scroll horizontal en existencias físicas: SÍ (${w})`); }
    await pg.click('#form-fisicas button[type=submit]'); await pg.waitForSelector('#confirmar-fisicas:not(.oculto)');
    console.log(nombre, 'confirmar:', await txt(pg, '#confirmar-fisicas'));
    await pg.click('#form-fisicas button[type=submit]'); await pg.waitForTimeout(200);
    console.log(nombre, 'guardado físicas:', JSON.stringify(await pg.evaluate(() => window.__fisicas)));
    await pg.click('#zona-fisicas [data-bloquear]'); await pg.waitForTimeout(200);
    console.log(nombre, 'bloqueo:', JSON.stringify(await pg.evaluate(() => window.__bloqueo)), await txt(pg, '#zona-fisicas .caja'));

    await pg.goto('http://local/#/almacen/existencias');     await pg.waitForSelector('#lista-exis table');
    console.log(nombre, 'existencias:', (await txt(pg, '#lista-exis .kpis')));
    await pg.click('[data-kardex="1"]'); await pg.waitForSelector('#lista-exis .tabla-detalle');
    console.log(nombre, 'kárdex:', (await txt(pg, '#lista-exis .tabla-detalle tbody')));

    await pg.goto('http://local/#/almacen/corte'); await pg.waitForSelector('#tabla-corte table');
    await pg.fill('#tabla-corte tr[data-i="0"] [name=fisico]', '1065'); await pg.fill('#tabla-corte tr[data-i="1"] [name=fisico]', '12');
    console.log(nombre, 'diferencia:', await pg.textContent('#tabla-corte tr[data-i="1"] .dif'));
    await pg.click('#btn-guardar-corte'); await pg.waitForTimeout(150);
    await pg.fill('#tabla-corte tr[data-i="1"] [name=motivo]', 'se rompieron'); await pg.click('#btn-guardar-corte'); await pg.waitForTimeout(200);
    console.log(nombre, 'conteo:', JSON.stringify(await pg.evaluate(() => window.__conteo)), '|', await txt(pg, '#resultado-corte'));
    console.log(nombre, 'alerta faltantes:', await txt(pg, '#diferencias .caja-alerta'));
    await pg.screenshot({ path: `${OUT}/${nombre}-almacen-corte.png`, fullPage: true });

    await pg.goto('http://local/#/almacen/cargos'); await pg.waitForSelector('#lista-cargos table');
    console.log(nombre, 'cargos:', await txt(pg, '#lista-cargos tbody'));
    await pg.goto('http://local/#/almacen/articulos'); await pg.waitForSelector('#lista-precios table');
    await pg.click('#lista-precios tr[data-id="4"] [data-aceptar]'); await pg.waitForTimeout(150);
    await pg.fill('[name=motivo]', 'caja de 100');
    await pg.fill('#lista-precios tr[data-id="3"] [name=piezas_por_paquete]', '100'); await pg.fill('#lista-precios tr[data-id="3"] [name=costo]', '0.69');
    await pg.fill('#lista-precios tr[data-id="3"] [name=nombre]', 'clavos  2 pulgadas');
    await pg.screenshot({ path: `${OUT}/${nombre}-almacen-precios.png`, fullPage: true });
    await pg.click('#lista-precios tr[data-id="3"] [data-guardar]'); await pg.waitForTimeout(200);
    console.log(nombre, 'correcciones:', JSON.stringify(await pg.evaluate(() => [window.__correcciones, window.__costos])));
    console.log(nombre, 'bitácora:', await txt(pg, '#bitacora-precios tbody'));
    const ancho = await pg.evaluate(() => document.documentElement.scrollWidth);
    console.log(nombre, 'scroll horizontal:', ancho > vp.width ? `SÍ (${ancho})` : 'no', 'errores:', errores);
    await pg.close();
  }
  await b.close();
})();
