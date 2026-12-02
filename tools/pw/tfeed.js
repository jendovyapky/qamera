// Snímky z kamery appky pro web jen když je web potřebuje (natFeed) + paket jen s meta (bez JPEG) = hlídač žije.  node tfeed.js
const { chromium } = require('playwright-core');
(async () => {
  const sm = await chromium.launch({ channel: 'chrome' }), sp = await sm.newPage();
  const frame = Buffer.from(await sp.evaluate(() => { const c = document.createElement('canvas'); c.width = 720; c.height = 960; const g = c.getContext('2d'); g.fillStyle = '#7aa6c8'; g.fillRect(0, 0, 720, 960); return c.toDataURL('image/jpeg', .85).split(',')[1]; }), 'base64');
  await sm.close();
  const pk = (img, m) => { const meta = Buffer.from(JSON.stringify(m)); const h = Buffer.alloc(6); h.writeUInt32BE(2 + meta.length + img.length, 0); h.writeUInt16BE(meta.length, 4); return Buffer.concat([h, meta, img]); };
  const one = pk(frame, { w: 720, h: 960, log: true, lens: 'wide' }), empty = pk(Buffer.alloc(0), { eb: -0.5 });
  const body = Buffer.concat([...Array(30).fill(one), ...Array(20).fill(empty)]);
  const b = await chromium.launch({ channel: 'chrome' });
  const c = await b.newContext({ serviceWorkers: 'block', viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, hasTouch: true, isMobile: true }), p = await c.newPage();
  const errs = []; p.on('pageerror', e => errs.push(e.message));
  await p.route('**/__live', r => r.fulfill({ body, contentType: 'application/octet-stream' }));
  await p.addInitScript(() => {
    window.QNATIVE = { raw: 2, clip: 1, crec: 1, ncam: 1, mvf: 1 }; window.__m = [];
    window.webkit = { messageHandlers: { qamera: { postMessage: m => { if (m.kind === 'ncam') window.__m.push({ op: m.op, on: m.on });
      if (m.kind === 'ncam' && m.op === 'start') setTimeout(() => window.__qCam(m.id, true, { log: true, lens: m.lens, lensZoom: 1, w: 720, h: 960, maxZoom: 8, torch: true, label: 'Cam' }), 150); } } } };
  });
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(3500);
  await p.evaluate(() => liveOn()); await p.waitForTimeout(1500);
  await p.evaluate(() => __qMvf(true)); await p.waitForTimeout(800);
  const feed = () => p.evaluate(() => { const l = __m.filter(m => m.op === 'feed'); return l.length ? l[l.length - 1].on : null; });
  let ok = 0, n = 0; const chk = (t, v) => { n++; if (v) ok++; console.log(v ? 'OK ' : 'CHYBA', t); };
  chk('FOTO + Metal → feed off', (await feed()) === false);
  chk('paket bez JPEG → NCAM.alive', await p.evaluate(() => NCAM.alive > 0 && performance.now() - NCAM.alive < 5000));
  await p.evaluate(() => { S.timeIdx = 2; }); await p.waitForTimeout(600);
  chk('DLOUHÁ → feed on', (await feed()) === true);
  await p.evaluate(() => { S.timeIdx = 0; }); await p.waitForFunction(() => NCAM.vfOn === true, null, { timeout: 5000 }); await p.evaluate(() => __qMvf(true)); await p.waitForTimeout(400);
  chk('zpět AUTO → feed off', (await feed()) === false);
  await p.evaluate(() => { S.fmt = 'half'; }); await p.waitForTimeout(600);
  chk('HALF → feed on', (await feed()) === true);
  await p.evaluate(() => { S.fmt = 'full'; }); await p.waitForTimeout(600);
  await p.evaluate(() => go('gallery')); await p.waitForTimeout(900);
  chk('galerie → feed on', (await feed()) === true);
  chk('bez chyb JS', errs.length === 0); if (errs.length) console.log(errs);
  console.log(ok + '/' + n); await b.close();
})();
