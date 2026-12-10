const { chromium } = require('playwright'); const fs = require('fs');
const path = require('path'); const os = require('os');
const S = __dirname, R = path.resolve(__dirname, '../..'), OUT = process.env.SALIDA || os.tmpdir();
const FALSAS = { '/app/api.js': 'api_falsa.js' };
(async () => {
  const b = await chromium.launch();
  for (const [nombre, vp] of [['escritorio', { width: 1280, height: 900 }], ['celular', { width: 390, height: 844 }]]) {
    const pg = await b.newPage({ viewport: vp, acceptDownloads: true }); const errores = [];
    pg.on('pageerror', (e) => errores.push(e.message)); pg.on('console', (m) => m.type() === 'error' && errores.push(m.text()));
    await pg.route('http://local/**', (r) => { let ruta = new URL(r.request().url()).pathname; if (ruta === '/') ruta = '/index.html';
      const a = FALSAS[ruta] ? `${S}/${FALSAS[ruta]}` : R + ruta;
      r.fulfill({ body: fs.readFileSync(a), contentType: a.endsWith('.js') ? 'text/javascript' : a.endsWith('.css') ? 'text/css' : 'text/html' }); });
    await pg.goto('http://local/'); await pg.fill('input[name=email]', 'a@b.c'); await pg.fill('input[name=password]', 'bien'); await pg.click('button[type=submit]');
    await pg.waitForSelector('#avisos-inicio .lista-avisos, #avisos-inicio .vacio');
    await pg.goto('http://local/#/cerdos'); await pg.waitForSelector('#hist-semana .vacio');
    await pg.selectOption('#form-semana [name=granja_id]', '3'); await pg.waitForSelector('#tabla-semanas');
    await pg.fill('#form-semana [name=fecha]', '2026-12-06'); await pg.dispatchEvent('#form-semana [name=fecha]', 'change');
    console.log(nombre, 'semana cargada:', await pg.inputValue('#form-semana [name=destetados]'), '|', await pg.textContent('#calc-semana'));
    await pg.fill('#form-semana [name=destetados]', '360'); await pg.click('#form-semana button[type=submit]');
    await pg.waitForFunction(() => window.__semana);
    console.log(nombre, 'guardó:', JSON.stringify(await pg.evaluate(() => [window.__semana.granja_id, window.__semana.destetados, window.__semana.kg_destetados])));
    await pg.screenshot({ path: `${OUT}/${nombre}-cerdos-semana.png`, fullPage: true });
    await pg.goto('http://local/#/cerdos/sitios'); await pg.waitForSelector('#tabla-sitios');
    await pg.selectOption('#tabla-sitios [data-formula="3"]', 'sitio 1'); await pg.click('#casillas-desecho [data-calidad="C1"]');
    await pg.waitForFunction(() => window.__desecho);
    console.log(nombre, 'sitios:', JSON.stringify(await pg.evaluate(() => [window.__sitio, window.__desecho])));
    { const w = await pg.evaluate(() => document.documentElement.scrollWidth); console.log(nombre, `scroll horizontal cerdos: ${w > vp.width ? `SÍ (${w})` : 'no'} errores: ${JSON.stringify(errores)}`); }
    await pg.goto('http://local/#/almacen/pedidos'); await pg.waitForSelector('#caja-pedido summary'); await pg.click('#caja-pedido summary');
    const antes = await pg.isVisible('#form-pedido [name=sitio]');
    await pg.selectOption('#form-pedido [name=area]', 'cerdos');
    console.log(nombre, 'sitio en pedido:', antes, '→', await pg.isVisible('#form-pedido [name=sitio]'), JSON.stringify(await pg.$$eval('#form-pedido [name=sitio] option', (o) => o.map((x) => x.textContent))));
    await pg.goto('http://local/#/ventas/cerdo'); await pg.waitForSelector('#form-venta [name=muertos]');
    console.log(nombre, 'venta cerdo con sitio:', await pg.$$eval('#renglones-venta [name=sitio]', (s) => s.length), await pg.$eval('#renglones-venta', (b) => b.closest('table').querySelector('thead').textContent.includes('Sitio')));
    await pg.goto('http://local/#/costos/cerdos'); await pg.waitForSelector('#tabla-sitio1');
    const filaLechon = await pg.$$eval('#tabla-sitio1 tr', (trs) => trs.map((t) => t.textContent.replace(/\s+/g, ' ').trim()).filter((t) => /lechón destetado|Costo neto|Lechones destetados/.test(t)));
    console.log(nombre, 'sitio 1:', JSON.stringify(filaLechon));
    console.log(nombre, 'aviso:', (await pg.textContent('#zona-sitio1 .caja')).replace(/\s+/g, ' ').trim());
    await pg.screenshot({ path: `${OUT}/${nombre}-costos-cerdos.png`, fullPage: true });
    { const w = await pg.evaluate(() => document.documentElement.scrollWidth); console.log(nombre, `scroll horizontal costos cerdos: ${w > vp.width ? `SÍ (${w})` : 'no'} errores: ${JSON.stringify(errores)}`); }
    await pg.close();
  }
  await b.close();
})();
