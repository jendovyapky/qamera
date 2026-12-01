// KLIP: hledáček = poměr videa (16:9 → 9:16, open gate → 3:4); RAW: __qRawShot vrátí hledáček před vyvoláním; délka 5 s
// node tklipar.js
const { chromium } = require('playwright-core');
(async () => {
  const sm = await chromium.launch({ channel: 'chrome' }), sp = await sm.newPage();
  const f = Buffer.from(await sp.evaluate(() => { const c = document.createElement('canvas'); c.width = 720; c.height = 1280; const g = c.getContext('2d'); g.fillStyle = '#8a7'; g.fillRect(0, 0, 720, 1280); return c.toDataURL('image/jpeg', .85).split(',')[1]; }), 'base64');
  await sm.close();
  const meta = Buffer.from(JSON.stringify({ w: 720, h: 1280, log: true, lens: 'wide' }));
  const h = Buffer.alloc(6); h.writeUInt32BE(2 + meta.length + f.length, 0); h.writeUInt16BE(meta.length, 4); const body = Buffer.concat([h, meta, f, h, meta, f]);
  const b = await chromium.launch({ channel: 'chrome' });
  const c = await b.newContext({ serviceWorkers: 'block', viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, hasTouch: true, isMobile: true }), p = await c.newPage();
  const errs = []; p.on('pageerror', e => errs.push(e.message));
  await p.route('**/__live', r => r.fulfill({ body, contentType: 'application/octet-stream' }));
  await p.route('**/__cap/*', r => r.fulfill({ body: f, contentType: 'image/jpeg' }));
  await p.addInitScript(() => {
    window.QNATIVE = { raw: 2, clip: 1, crec: 1, ncam: 1, og: 1 }; window.__log = [];
    window.webkit = { messageHandlers: { qamera: { postMessage: m => {
      if (m.kind === 'ncam' && m.op === 'start') { __log.push('start' + (m.og ? '-og' : '')); setTimeout(() => window.__qCam(m.id, true, { log: true, og: !!m.og, lens: m.lens, lensZoom: 1, w: 720, h: 1280, maxZoom: 8, torch: true, label: 'Back Camera' }), 100); }
      if (m.kind === 'raw') { __log.push('raw'); setTimeout(() => { __log.push('shot'); __qRawShot(m.id); }, 300); setTimeout(() => { __log.push('raw-done'); __qRaw(m.id, true, { jpg: '/__cap/a.jpg', label: 'ProRAW', lensZoom: 1, ev: 0 }); }, 1500); } } } } };
  });
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(3500);
  await p.evaluate(() => liveOn()); await p.waitForTimeout(600);
  const ar = () => p.evaluate(() => { const r = $('#vf').getBoundingClientRect(); return +(r.width / r.height).toFixed(3); });
  console.log('FOTO', await ar());
  await p.evaluate(() => setMode('KLIP')); await p.waitForTimeout(900); console.log('KLIP 16:9', await ar());
  await p.evaluate(() => { S.og = true; return liveOn(); }); await p.waitForTimeout(900); console.log('KLIP og', await ar());
  await p.evaluate(() => { S.og = false; setMode('FOTO'); return liveOn(); }); await p.waitForTimeout(900); console.log('FOTO zpět', await ar());
  console.log('délky', await p.evaluate(() => CTX.len ? CTX.len.vals() : 'n/a').catch(e => e.message));
  await p.evaluate(() => { S.nraw = true; return captureNativeRaw(); }).catch(e => console.log('raw err', e.message)); await p.waitForTimeout(800);
  console.log('log', await p.evaluate(() => __log.join(' ')));
  console.log('chyby', errs); await b.close();
})();
