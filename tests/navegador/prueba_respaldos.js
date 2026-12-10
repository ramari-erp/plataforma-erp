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
    console.log(nombre, 'aviso respaldo:', (await pg.textContent('#avisos-inicio')).replace(/\s+/g, ' ').match(/Respaldo:[^.]*\./)?.[0]);
    await pg.click('#avisos-inicio a[href="#/respaldos"]'); await pg.waitForSelector('#form-respaldo');
    console.log(nombre, 'mes sugerido:', await pg.inputValue('#form-respaldo [name=mes]'));
    const [descarga] = await Promise.all([pg.waitForEvent('download'), pg.click('#form-respaldo button[type=submit]')]);
    const destino = path.join(OUT, `${nombre}-${descarga.suggestedFilename()}`); await descarga.saveAs(destino);
    const bytes = fs.readFileSync(destino);
    console.log(nombre, 'archivo:', descarga.suggestedFilename(), bytes.length, 'bytes, ZIP:', bytes.slice(0, 2).toString() === 'PK');
    await pg.waitForSelector('#historial-respaldos table');
    console.log(nombre, 'pedido:', JSON.stringify(await pg.evaluate(() => [window.__respaldo, window.__registrado])), '|', (await pg.textContent('#resumen-respaldo')).replace(/\s+/g, ' ').trim());
    const w = await pg.evaluate(() => document.documentElement.scrollWidth);
    await pg.screenshot({ path: `${OUT}/${nombre}-respaldos.png`, fullPage: true });
    console.log(nombre, `scroll horizontal: ${w > vp.width ? `SÍ (${w})` : 'no'} errores: ${JSON.stringify(errores)}`);
    // Costos
    await pg.goto('http://local/#/costos'); await pg.waitForSelector('#tabla-costos');
    console.log(nombre, 'costos resumen:', (await pg.textContent('#zona-costos .kpis')).replace(/\s+/g, ' ').trim());
    console.log(nombre, 'fila aves:', (await pg.textContent('#tabla-costos tbody tr:first-child')).replace(/\s+/g, ' ').trim());
    await pg.screenshot({ path: `${OUT}/${nombre}-costos.png`, fullPage: true });
    await pg.click('#tabla-costos a[href="#/costos/aves"]'); await pg.waitForSelector('#tabla-estado');
    console.log(nombre, 'costos aves:', (await pg.textContent('#zona-costos .kpis')).replace(/\s+/g, ' ').trim());
    console.log(nombre, 'crianza:', (await pg.textContent('#zona-costos .caja')).replace(/\s+/g, ' ').trim().slice(0, 90));
    console.log(nombre, 'encabezado granjas:', (await pg.textContent('#tabla-estado thead')).replace(/\s+/g, ' ').trim());
    await pg.screenshot({ path: `${OUT}/${nombre}-costos-aves.png`, fullPage: true });
    await pg.click('#tabla-estado [data-granja="5"]'); await pg.waitForSelector('#movs-granja table');
    console.log(nombre, 'panel granja:', (await pg.textContent('#panel-granja .kpis')).replace(/\s+/g, ' ').trim());
    await pg.screenshot({ path: `${OUT}/${nombre}-costos-panel.png` });
    await pg.click('#panel-granja [data-cerrar]');
    await pg.goto('http://local/#/costos/agricultura'); await pg.waitForSelector('#zona-costos .vacio');
    { const w2 = await pg.evaluate(() => document.documentElement.scrollWidth); console.log(nombre, `scroll horizontal costos: ${w2 > vp.width ? `SÍ (${w2})` : 'no'} errores: ${JSON.stringify(errores)}`); }
    if (nombre === 'escritorio') fs.copyFileSync(destino, path.join(OUT, 'respaldo_prueba.xlsx'));
    await pg.close();
  }
  await b.close();
})();
