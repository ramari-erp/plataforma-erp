const { chromium } = require('playwright'); const fs = require('fs');
const path = require('path'); const os = require('os');
const S = __dirname, R = path.resolve(__dirname, '../..'), OUT = process.env.SALIDA || os.tmpdir();
const FALSAS = { '/app/api.js': 'api_falsa.js' };
(async () => {
  const b = await chromium.launch();
  for (const [nombre, vp] of [['escritorio', { width: 1280, height: 900 }], ['celular', { width: 390, height: 844 }]]) {
    const pg = await b.newPage({ viewport: vp, acceptDownloads: true }); const errores = [];
    pg.on('dialog', (d) => d.accept());
    pg.on('pageerror', (e) => errores.push(e.message)); pg.on('console', (m) => m.type() === 'error' && errores.push(m.text()));
    await pg.route('http://local/**', (r) => { let ruta = new URL(r.request().url()).pathname; if (ruta === '/') ruta = '/index.html';
      const a = FALSAS[ruta] ? `${S}/${FALSAS[ruta]}` : R + ruta;
      r.fulfill({ body: fs.readFileSync(a), contentType: a.endsWith('.js') ? 'text/javascript' : a.endsWith('.css') ? 'text/css' : 'text/html' }); });
    await pg.goto('http://local/'); await pg.fill('input[name=email]', 'a@b.c'); await pg.fill('input[name=password]', 'bien'); await pg.click('button[type=submit]');
    await pg.waitForSelector('#avisos-inicio .lista-avisos, #avisos-inicio .vacio');
    await pg.evaluate(() => { window.__sinNomina = true; window.print = () => { window.__impreso = document.querySelectorAll('#zona-impresion .sobre, #zona-impresion .firmas-grupo').length; }; });
    await pg.goto('http://local/#/nomina'); await pg.waitForSelector('#btn-crear-nomina');
    await pg.click('#btn-crear-nomina'); await pg.waitForSelector('#tabla-nomina');
    console.log(nombre, 'creó:', await pg.evaluate(() => window.__crear));
    console.log(nombre, 'kpis:', (await pg.textContent('#nom-kpis')).replace(/\s+/g, ' ').trim());
    // Miguel: 1 falta y 2 domingos; Cecilia: tarjeta a mano 2000
    await pg.fill('tr[data-emp="12"] [name=faltas]', '1'); await pg.fill('tr[data-emp="12"] [name=domingos]', '2');
    await pg.fill('tr[data-emp="13"] [name=tarjeta_manual]', '2000');
    console.log(nombre, 'Miguel:', (await pg.textContent('tr[data-emp="12"]')).replace(/\s+/g, ' ').trim().slice(-60));
    await pg.fill('tr[data-emp="11"] [name=abono_prestamo]', '2000');
    console.log(nombre, 'abono mayor marcado:', await pg.$eval('tr[data-emp="11"] [name=abono_prestamo]', (e) => e.classList.contains('campo-error')));
    await pg.fill('tr[data-emp="11"] [name=abono_prestamo]', '500');
    await pg.fill('#nom-global', '70');
    console.log(nombre, 'kpis:', (await pg.textContent('#nom-kpis')).replace(/\s+/g, ' ').trim());
    await pg.selectOption('#nom-grupo', 'OFICINA');
    console.log(nombre, 'filtro oficina visibles:', await pg.$$eval('#tabla-nomina tr[data-emp]:not(.oculto)', (l) => l.length));
    await pg.selectOption('#nom-grupo', '');
    await pg.screenshot({ path: `${OUT}/${nombre}-nomina-semana.png`, fullPage: true });
    await pg.click('#btn-guardar-nom'); await pg.waitForFunction(() => window.__nomina);
    console.log(nombre, 'guardó:', JSON.stringify(await pg.evaluate(() => [window.__nomina.global, window.__nomina.renglones.find((r) => r.empleado_id === 12)])));
    await pg.waitForSelector('#btn-aplicar-nom'); await pg.click('#btn-aplicar-nom'); await pg.waitForFunction(() => window.__aplicada);
    await pg.waitForSelector('#btn-reabrir');
    console.log(nombre, 'aplicada; inputs editables:', await pg.$$eval('#tabla-nomina input', (l) => l.length));
    const [d] = await Promise.all([pg.waitForEvent('download'), pg.click('#btn-excel-nom')]);
    const destino = path.join(OUT, `${nombre}-${d.suggestedFilename()}`); await d.saveAs(destino);
    console.log(nombre, 'excel:', d.suggestedFilename(), fs.readFileSync(destino).slice(0, 2).toString() === 'PK');
    if (nombre === 'escritorio') fs.copyFileSync(destino, path.join(OUT, 'nomina_prueba.xlsx'));
    await pg.click('#btn-sobres'); console.log(nombre, 'sobres impresos:', await pg.evaluate(() => window.__impreso));
    await pg.click('#btn-firmas'); console.log(nombre, 'grupos de firmas:', await pg.evaluate(() => window.__impreso));
    { const w = await pg.evaluate(() => document.documentElement.scrollWidth); console.log(nombre, `scroll horizontal semana: ${w > vp.width ? `SÍ (${w})` : 'no'} errores: ${JSON.stringify(errores)}`); }
    await pg.goto('http://local/#/nomina/empleados'); await pg.waitForSelector('#tabla-empleados');
    console.log(nombre, 'empleados activos:', await pg.$$eval('#tabla-empleados tbody tr', (l) => l.length));
    await pg.click('#caja-empleado summary');
    await pg.fill('#form-empleado [name=nombre]', 'Nuevo Empleado'); await pg.selectOption('#form-empleado [name=grupo_id]', '2');
    await pg.fill('#form-empleado [name=salario_semanal]', '3500'); await pg.selectOption('#form-empleado [name=fiscal_modo]', 'pct');
    await pg.fill('#form-empleado [name=fiscal_pct]', '60'); await pg.selectOption('#form-empleado [name=destino]', 'actividad');
    await pg.selectOption('#form-empleado [name=area]', 'aves'); await pg.fill('#form-empleado [name=etiqueta]', 'vacunadoras');
    await pg.click('#form-empleado button[type=submit]'); await pg.waitForFunction(() => window.__empleado);
    console.log(nombre, 'empleado:', JSON.stringify(await pg.evaluate(() => window.__empleado.p)));
    await pg.click('#f-bajas'); console.log(nombre, 'con bajas:', await pg.$$eval('#tabla-empleados tbody tr', (l) => l.length));
    await pg.screenshot({ path: `${OUT}/${nombre}-nomina-empleados.png`, fullPage: true });
    { const w = await pg.evaluate(() => document.documentElement.scrollWidth); console.log(nombre, `scroll horizontal empleados: ${w > vp.width ? `SÍ (${w})` : 'no'} errores: ${JSON.stringify(errores)}`); }
    await pg.goto('http://local/#/nomina/prestamos'); await pg.waitForSelector('#tabla-prestamos');
    await pg.fill('#form-prestamo [name=empleado]', '28 · MIGUEL GARCIA CABRERA'); await pg.fill('#form-prestamo [name=monto]', '2000'); await pg.fill('#form-prestamo [name=abono_semanal]', '400');
    await pg.click('#form-prestamo button[type=submit]'); await pg.waitForFunction(() => window.__prestamo);
    console.log(nombre, 'préstamo:', JSON.stringify(await pg.evaluate(() => window.__prestamo.p)));
    await pg.goto('http://local/#/nomina/grupos'); await pg.waitForSelector('#tabla-grupos');
    console.log(nombre, 'grupos:', (await pg.textContent('#tabla-grupos tbody')).replace(/\s+/g, ' ').trim().slice(0, 160));
    await pg.goto('http://local/#/nomina/historial'); await pg.waitForSelector('#tabla-historial');
    await pg.screenshot({ path: `${OUT}/${nombre}-nomina-grupos.png`, fullPage: true });
    { const w = await pg.evaluate(() => document.documentElement.scrollWidth); console.log(nombre, `scroll horizontal nómina: ${w > vp.width ? `SÍ (${w})` : 'no'} errores: ${JSON.stringify(errores)}`); }
    await pg.close();
  }
  await b.close();
})();
