const { chromium } = require('playwright'); const fs = require('fs');
const path = require('path'); const os = require('os');
const S = __dirname, R = path.resolve(__dirname, '../..'), OUT = process.env.SALIDA || os.tmpdir();
const FALSAS = { '/app/api.js': 'api_falsa_aves.js', '/app/api_falsa_granjas.js': 'api_falsa_granjas.js' };
(async () => {
  const b = await chromium.launch();
  for (const [nombre, vp] of [['escritorio', { width: 1280, height: 900 }], ['celular', { width: 390, height: 844 }]]) {
    const pg = await b.newPage({ viewport: vp }); const errores = [];
    pg.on('pageerror', (e) => errores.push(e.message)); pg.on('console', (m) => m.type() === 'error' && errores.push(m.text()));
    await pg.route('http://local/**', (r) => { let ruta = new URL(r.request().url()).pathname; if (ruta === '/') ruta = '/index.html';
      const a = FALSAS[ruta] ? `${S}/${FALSAS[ruta]}` : R + ruta;
      r.fulfill({ body: fs.readFileSync(a), contentType: a.endsWith('.js') ? 'text/javascript' : a.endsWith('.css') ? 'text/css' : 'text/html' }); });
    await pg.goto('http://local/'); await pg.fill('input[name=email]', 'a@b.c'); await pg.fill('input[name=password]', 'bien'); await pg.click('button[type=submit]');
    await pg.waitForSelector('#avisos-inicio');
    const anchoMax = async (etiqueta) => { const w = await pg.evaluate(() => document.documentElement.scrollWidth); if (w > vp.width) console.log(nombre, `scroll horizontal en ${etiqueta}: SÍ (${w})`); };

    // Resumen
    await pg.goto('http://local/#/aves'); await pg.waitForSelector('#g-postura svg');
    console.log(nombre, 'menú tiene Aves:', await pg.$$eval('#menu a', (l) => l.some((a) => a.textContent.trim().startsWith('Aves') && !a.classList.contains('pendiente'))));
    console.log(nombre, 'kpis:', (await pg.textContent('#resumen-aves .kpis')).replace(/\s+/g, ' ').trim());
    console.log(nombre, 'tarjetas:', await pg.$$eval('.tarjeta-granja h3', (l) => l.map((x) => x.textContent).join(', ')));
    console.log(nombre, 'alerta:', (await pg.textContent('#alertas-aves').catch(() => 'sin alerta')).replace(/\s+/g, ' ').trim().slice(0, 160));
    console.log(nombre, 'gráficas:', await pg.$$eval('.graficas svg', (l) => l.length), 'barras alimento:', await pg.$$eval('#g-alimento path', (l) => l.length));
    const caja = await pg.$('#g-postura svg'); await caja.scrollIntoViewIfNeeded(); const bb = await caja.boundingBox();
    await pg.mouse.move(bb.x + bb.width * 0.7, bb.y + bb.height / 2, { steps: 3 });
    console.log(nombre, 'cuadro al pasar:', (await pg.textContent('#g-postura .grafica-cuadro')).replace(/\s+/g, ' ').trim());
    await pg.waitForSelector('#pasteles-calidad .pastel');
    console.log(nombre, 'pasteles:', await pg.$$eval('#pasteles-calidad .pasteles > div', (l) => l.map((x) => x.querySelector('h4').textContent + ' ' + x.querySelector('.pastel-centro').textContent + ' ' + x.querySelector('.pastel-leyenda li b').textContent).join(' | ')));
    const diaAntes = await pg.inputValue('#pasteles-calidad input');
    await pg.fill('#pasteles-calidad input', await pg.evaluate(() => { const d = new Date(); d.setDate(d.getDate() - 20); return d.toISOString().slice(0, 10); }));
    await pg.dispatchEvent('#pasteles-calidad input', 'change'); await pg.waitForFunction(() => document.querySelector('#pasteles-calidad [data-rango]').textContent.length > 0);
    await pg.waitForSelector('#pasteles-calidad .pastel');
    console.log(nombre, 'semana elegida:', diaAntes, '→', (await pg.textContent('#pasteles-calidad [data-rango]')).trim());
    await pg.waitForSelector('#crianza-1 [data-g="tolvas"] svg');
    console.log(nombre, 'crianza:', (await pg.textContent('#crianza-1 .kpis')).replace(/\s+/g, ' ').trim());
    await pg.waitForSelector('#curvas-aves svg');
    console.log(nombre, 'curvas sin la crianza:', await pg.$$eval('#curvas-aves h4', (l) => l.map((x) => x.textContent).join(', ')));
    console.log(nombre, 'curvas:', await pg.$$eval('#curvas-aves .curvas-parvadas > div', (l) => l.map((x) => x.querySelector('.nota').textContent.replace(/\s+/g, ' ').trim()).join(' | ')));
    await anchoMax('resumen');
    await pg.screenshot({ path: `${OUT}/${nombre}-aves-resumen.png`, fullPage: true });

    // Registro diario por caseta (Paraíso)
    await pg.goto('http://local/#/aves/registro'); await pg.waitForSelector('#form-dia');
    await pg.selectOption('#filtros-registro [name=granja]', '7'); await pg.waitForSelector('#form-dia .unidad-dia:nth-child(3)');
    console.log(nombre, 'casetas en el formulario:', await pg.$$eval('.unidad-dia legend', (l) => l.map((x) => x.textContent.replace(/\s+/g, ' ').trim()).join(' | ')));
    await pg.click('.unidad-dia[data-i="0"] [name=mortalidad]'); await pg.keyboard.type('5');
    await pg.fill('.unidad-dia[data-i="0"] [data-huevo="huevo_linea"][data-parte="cajas"]', ''); await pg.click('.unidad-dia[data-i="0"] [data-huevo="huevo_linea"][data-parte="cajas"]'); await pg.keyboard.type('25');
    await pg.fill('.unidad-dia[data-i="0"] [data-huevo="huevo_linea"][data-parte="resto"]', ''); await pg.click('.unidad-dia[data-i="0"] [data-huevo="huevo_linea"][data-parte="resto"]'); await pg.keyboard.type('17');
    await pg.fill('.unidad-dia[data-i="0"] [data-huevo="huevo_linea"][data-parte="conos"]', '3');
    for (const pt of ['cajas', 'conos', 'resto']) await pg.fill(`.unidad-dia[data-i="0"] [data-huevo="huevo_roto"][data-parte="${pt}"]`, '');
    await pg.fill('.unidad-dia[data-i="0"] [data-huevo="huevo_roto"][data-parte="conos"]', '4');
    for (const [pt, v] of [['cajas', '1'], ['conos', '3'], ['resto', '5']]) await pg.fill(`.unidad-dia[data-i="0"] [data-huevo="huevo_jumbo"][data-parte="${pt}"]`, v);
    console.log(nombre, 'etiqueta jumbo:', (await pg.textContent('.unidad-dia[data-i="0"] label:has([data-huevo="huevo_jumbo"])')).replace(/\s+/g, ' ').trim());
    await pg.click('.unidad-dia[data-i="0"] [name=peso_huevo_g]'); await pg.keyboard.type('61.5');
    console.log(nombre, 'resumen caseta 1:', (await pg.textContent('.unidad-dia[data-i="0"] .resumen-unidad')).replace(/\s+/g, ' ').trim());
    console.log(nombre, 'tolvas Paraíso:', await pg.$$eval('#tolvas-dia label', (l) => l.map((x) => x.innerText.replace(/\s+/g, ' ').trim()).join(' | ')));
    await pg.click('[data-tolva="530"]'); await pg.keyboard.type('75');
    console.log(nombre, 'kg tolva caseta 2:', await pg.textContent('[data-kg="530"]'));
    console.log(nombre, 'bodega cargada línea:', await pg.inputValue('[data-bodega="huevo_linea"][data-parte="cajas"]'), 'cajas', await pg.inputValue('[data-bodega="huevo_linea"][data-parte="conos"]'), 'conos');
    await pg.click('[data-bodega="huevo_roto"][data-parte="cajas"]'); await pg.keyboard.type('3');
    await pg.click('[data-bodega="huevo_roto"][data-parte="conos"]'); await pg.keyboard.type('4');
    await pg.fill('[data-bodega="huevo_jumbo"][data-parte="conos"]', '2'); await pg.fill('[data-bodega="huevo_jumbo"][data-parte="resto"]', '7');
    await pg.click('#form-dia button[type=submit]'); await pg.waitForSelector('#btn-confirmar-dia');
    console.log(nombre, 'pide revisar:', (await pg.textContent('#confirmar-dia')).replace(/\s+/g, ' ').trim().slice(0, 140));
    await pg.click('#btn-confirmar-dia'); await pg.waitForFunction(() => window.__dia);
    console.log(nombre, 'guardado:', JSON.stringify(await pg.evaluate(() => ({ g: window.__dia.granja, r: window.__dia.renglones[0] }))));
    await pg.waitForFunction(() => window.__bodega);
    console.log(nombre, 'tolvas guardadas:', JSON.stringify(await pg.evaluate(() => window.__tolvas)));
    console.log(nombre, 'bodega guardada:', JSON.stringify(await pg.evaluate(() => window.__bodega.conteos)));
    console.log(nombre, 'tabla del mes filas:', await pg.$$eval('.tabla-mes-aves tbody tr', (l) => l.length));
    await anchoMax('registro');
    await pg.screenshot({ path: `${OUT}/${nombre}-aves-registro.png`, fullPage: true });
    // Crianza La Red: mortalidad, peso del ave y tolvas
    await pg.selectOption('#filtros-registro [name=granja]', '1'); await pg.waitForSelector('#tolvas-dia');
    await pg.click('.unidad-dia [name=mortalidad]'); await pg.keyboard.type('14');
    await pg.click('.unidad-dia [name=peso_ave_g]'); await pg.keyboard.type('599');
    console.log(nombre, 'aviso del chat:', (await pg.textContent('#tolvas-dia')).includes('sin tolva'));
    await pg.click('[data-tolva="510"]'); await pg.keyboard.type('46');
    await pg.click('[data-tolva="511"]'); await pg.keyboard.type('42');
    await pg.evaluate(() => { window.__dia = null; window.__tolvas = null; });
    await pg.click('#form-dia button[type=submit]'); await pg.waitForFunction(() => window.__tolvas);
    console.log(nombre, 'crianza guardada:', JSON.stringify(await pg.evaluate(() => [window.__dia?.renglones[0], window.__tolvas.lecturas])));
    // Durazno se captura completa: ofrece repartir
    await pg.selectOption('#filtros-registro [name=granja]', '2'); await pg.waitForSelector('#btn-repartir');
    await pg.click('#btn-repartir'); await pg.fill('#form-reparto [data-caseta]:nth-of-type(1) >> nth=0', '17000');
    await pg.click('#form-reparto button[type=submit]'); await pg.waitForFunction(() => window.__reparto);
    console.log(nombre, 'reparto:', JSON.stringify(await pg.evaluate(() => window.__reparto.casetas)));

    // Bodega de huevo
    await pg.goto('http://local/#/aves/bodega'); await pg.waitForSelector('#tabla-bodega');
    await pg.selectOption('#filtros-bodega [name=granja]', '7'); await pg.waitForSelector('#tabla-bodega');
    console.log(nombre, 'bodega kpis:', (await pg.textContent('#resultado-bodega .kpis')).replace(/\s+/g, ' ').trim());
    console.log(nombre, 'bodega aviso:', (await pg.textContent('#resultado-bodega .caja-alerta')).trim());
    await pg.click('[data-calidad="huevo_linea"]'); await pg.waitForSelector('[data-calidad="huevo_linea"].chip-activo');
    console.log(nombre, 'bodega línea (3 días):', await pg.$$eval('#tabla-bodega tbody tr', (l) => l.slice(-3).map((r) => r.innerText.replace(/\s+/g, ' ')).join(' | ')));
    await anchoMax('bodega');
    await pg.screenshot({ path: `${OUT}/${nombre}-aves-bodega.png`, fullPage: true });

    // Consumos y gastos
    await pg.goto('http://local/#/aves/consumos'); await pg.waitForSelector('#form-consumo');
    await pg.selectOption('#filtros-consumos [name=granja]', '7'); await pg.waitForSelector('#form-consumo');
    await pg.click('#form-consumo [name=articulo] >> nth=0'); await pg.keyboard.type('SUIGEN PCV 100ML · Aves');
    await pg.click('#form-consumo [name=cantidad] >> nth=0'); await pg.keyboard.type('3');
    await pg.click('#form-consumo [name=articulo] >> nth=1'); await pg.keyboard.type('ESCOBA');
    await pg.click('#form-consumo [name=cantidad] >> nth=1'); await pg.keyboard.type('2');
    console.log(nombre, 'costo renglón:', await pg.textContent('#form-consumo tbody tr .costo'));
    await pg.click('#form-consumo button[type=submit]'); await pg.waitForFunction(() => window.__consumos?.length === 2);
    console.log(nombre, 'consumos por almacén:', JSON.stringify(await pg.evaluate(() => window.__consumos.map((c) => [c.almacen, c.renglones]))));
    await pg.check('[name=que][value=gasto]'); await pg.waitForSelector('#form-gasto');
    await pg.selectOption('#form-gasto [name=rubro]', 'luz'); await pg.fill('#form-gasto [name=concepto]', 'Recibo CFE noviembre'); await pg.fill('#form-gasto [name=monto]', '18500');
    await pg.click('#form-gasto button[type=submit]'); await pg.waitForFunction(() => window.__gasto);
    console.log(nombre, 'gasto:', JSON.stringify(await pg.evaluate(() => window.__gasto.g)));
    await pg.click('[data-editar]'); console.log(nombre, 'corrigiendo:', await pg.inputValue('#form-gasto [name=concepto]'));
    console.log(nombre, 'lista:', (await pg.textContent('#lista-consumos .kpis')).replace(/\s+/g, ' ').trim());
    await anchoMax('consumos');
    await pg.screenshot({ path: `${OUT}/${nombre}-aves-consumos.png`, fullPage: true });

    // Parvadas
    await pg.goto('http://local/#/aves/parvadas'); await pg.waitForSelector('.parvada'); await pg.waitForSelector('#depreciacion-aves table');
    console.log(nombre, 'parvadas:', await pg.$$eval('.parvada h3', (l) => l.map((x) => x.textContent).join(', ')));
    await pg.click('.parvada[data-lote="4"] [data-costo]'); await pg.waitForSelector('.parvada[data-lote="4"] table');
    console.log(nombre, 'costo pollita:', (await pg.textContent('.parvada[data-lote="4"] .fila-grupo')).replace(/\s+/g, ' ').trim());
    console.log(nombre, 'faltan datos:', await pg.$$eval('.parvada', (l) => l.map((a) => a.querySelector('h3').textContent + ': ' + (a.querySelector('.faltan')?.textContent.replace(/\s+/g, ' ').trim() || 'completa')).join(' | ')));
    await pg.click('.parvada[data-lote="4"] [data-editar]'); await pg.waitForSelector('#form-parvada-4');
    await pg.fill('#form-parvada-4 [name=costo_compra]', '350000');
    console.log(nombre, 'por pollita:', await pg.textContent('#form-parvada-4 [data-por-pollita]'));
    await pg.click('#form-parvada-4 [data-cancelar]');
    await pg.click('.parvada[data-lote="2"] [data-editar]'); await pg.waitForSelector('[data-sugerencia] [data-usar]');
    console.log(nombre, 'sugerencia curva:', (await pg.textContent('[data-sugerencia]')).replace(/\s+/g, ' ').trim());
    await pg.fill('.parvada[data-lote="2"] [name=costo_ave_inicio]', '84.42'); await pg.click('[data-sugerencia] [data-usar]');
    await pg.click('.parvada[data-lote="2"] form button[type=submit]'); await pg.waitForFunction(() => window.__parvadaEditada);
    console.log(nombre, 'parvada editada:', JSON.stringify(await pg.evaluate(() => window.__parvadaEditada.p)));
    await pg.waitForSelector('.parvada[data-lote="4"] [data-trasladar]');
    await pg.click('.parvada[data-lote="4"] [data-trasladar]'); await pg.selectOption('#form-traslado [name=destino]', '7');
    await pg.fill('#form-traslado [data-caseta] >> nth=0', '9800'); await pg.fill('#form-traslado [data-caseta] >> nth=1', '9700');
    await pg.click('#form-traslado button[type=submit]'); await pg.waitForFunction(() => window.__traslado);
    console.log(nombre, 'traslado:', JSON.stringify(await pg.evaluate(() => window.__traslado)));
    console.log(nombre, 'depreciación:', (await pg.textContent('#depreciacion-aves .fila-grupo')).replace(/\s+/g, ' ').trim());
    await pg.waitForSelector('#form-mov-aves');
    await pg.selectOption('#form-mov-aves [name=granja_id]', '7'); await pg.selectOption('#form-mov-aves [name=venta_id]', '40');
    await pg.fill('#form-mov-aves [name=cantidad]', '200'); await pg.click('#form-mov-aves button[type=submit]'); await pg.waitForFunction(() => window.__mov);
    console.log(nombre, 'salida de gallina:', JSON.stringify(await pg.evaluate(() => window.__mov)));
    await pg.click('#btn-nueva-parvada'); await pg.waitForSelector('#form-nueva-parvada');
    await pg.fill('#form-nueva-parvada [name=codigo]', 'RMR 2027-2'); await pg.fill('#form-nueva-parvada [name=costo_compra]', '360000');
    await pg.fill('#form-nueva-parvada [data-caseta] >> nth=0', '20000');
    await pg.click('#form-nueva-parvada button[type=submit]'); await pg.waitForFunction(() => window.__parvada);
    console.log(nombre, 'nueva parvada:', JSON.stringify(await pg.evaluate(() => window.__parvada)));
    await anchoMax('parvadas');
    await pg.screenshot({ path: `${OUT}/${nombre}-aves-parvadas.png`, fullPage: true });
    const ancho = await pg.evaluate(() => document.documentElement.scrollWidth);
    console.log(nombre, 'scroll horizontal:', ancho > vp.width ? `SÍ (${ancho})` : 'no', 'errores:', errores);
    await pg.close();
  }
  await b.close();
})();
