// Hledáček v Metalu (podvržený most): web posílá obdélník a vzhled, po __qMvf(true) přestane kreslit sám; dlouhý čas → zpět na web.
// Natočení ikon (__qOrient) a přední kamera běžná / celý senzor (0,5×).  node tmvf.js (server na :8765)
const { chromium } = require('playwright-core');
(async () => {
  const sm = await chromium.launch({ channel: 'chrome' }), sp = await sm.newPage();
  const frame = Buffer.from(await sp.evaluate(() => { const c = document.createElement('canvas'); c.width = 720; c.height = 960; const g = c.getContext('2d'); g.fillStyle = '#7aa6c8'; g.fillRect(0, 0, 720, 960); return c.toDataURL('image/jpeg', .85).split(',')[1]; }), 'base64');
  await sm.close();
  const meta = Buffer.from(JSON.stringify({ w: 720, h: 960, log: true, lens: 'wide' }));
  const h = Buffer.alloc(6); h.writeUInt32BE(2 + meta.length + frame.length, 0); h.writeUInt16BE(meta.length, 4);
  const one = Buffer.concat([h, meta, frame]), body = Buffer.concat(Array(30).fill(one));
  const b = await chromium.launch({ channel: 'chrome' });
  const c = await b.newContext({ serviceWorkers: 'block', viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, hasTouch: true, isMobile: true }), p = await c.newPage();
  const errs = []; p.on('pageerror', e => errs.push(e.message));
  await p.route('**/__live', r => r.fulfill({ body, contentType: 'application/octet-stream' }));
  await p.addInitScript(() => {
    window.QNATIVE = { raw: 2, clip: 1, crec: 1, ncam: 1, mvf: 1, nuni: 1 }; window.__m = [];
    window.webkit = { messageHandlers: { qamera: { postMessage: m => { if (m.kind === 'ncam') window.__m.push(JSON.parse(JSON.stringify(m)));
      if (m.kind === 'ncam' && m.op === 'start') setTimeout(() => window.__qCam(m.id, true, { log: true, lens: m.lens, lensZoom: 1, w: 720, h: 960, maxZoom: 8, torch: true, label: 'Cam' }), 150); } } } };
  });
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(3500);
  await p.evaluate(() => { setFilm('P800C'); }); await p.evaluate(() => liveOn()); await p.waitForTimeout(1500);
  const ok = [], bad = [], chk = (n, v) => (v ? ok : bad).push(n);
  const ops = op => p.evaluate(op => __m.filter(m => m.op === op), op);
  let c1 = await ops('cst'), u1 = await ops('uni'), v = await ops('vf');
  console.log('cst', JSON.stringify(c1[c1.length - 1]));
  chk('cst místo uni', c1.length >= 1 && u1.length === 0); chk('stav', c1.length && c1[c1.length - 1].st.film === 'P800C' && c1[c1.length - 1].st.iso === 'A' && c1[c1.length - 1].w > 100);
  chk('vf zapnutý', v.length && v[v.length - 1].on === true);
  await p.waitForTimeout(500); chk('beze změny se neposílá znovu', (await ops('cst')).length === c1.length);
  await p.evaluate(() => { S.ev = 1; updLcd(); }); await p.waitForTimeout(400);
  let c2 = await ops('cst'); chk('EV → nový stav', c2.length === c1.length + 1 && c2[c2.length - 1].st.ev === 1);
  await p.evaluate(() => { CAMSET.P800C = { grain: 1.1 }; }); await p.waitForTimeout(400);
  c2 = await ops('cst'); chk('nastavení filmu', c2[c2.length - 1].st.camSet && c2[c2.length - 1].st.camSet.grain === 1.1); await p.evaluate(() => { delete CAMSET.P800C; });
  await p.evaluate(() => __qNuniBad('P800C')); await p.waitForTimeout(400);
  chk('Swift neumí → uni z webu', (await ops('uni')).length >= 1);
  await p.evaluate(() => setFilm('P400')); await p.waitForTimeout(400);
  c2 = await ops('cst'); chk('jiný film zase Swift', c2[c2.length - 1].st.film === 'P400');
  console.log('OK', ok.length, ok.join(' · ')); console.log('CHYBY', bad.length, bad.join(' · ')); console.log('js', errs);
  await b.close();
})();
