// Open gate se nespustí → hledáček spadne na 16:9 (místo vypnutí kamery); přepnutí zpět na 16:9 kameru znovu spustí
// node togf.js
const { chromium } = require('playwright-core');
(async () => {
  const sm = await chromium.launch({ channel: 'chrome' }), sp = await sm.newPage();
  const f = Buffer.from(await sp.evaluate(() => { const c = document.createElement('canvas'); c.width = 720; c.height = 960; const g = c.getContext('2d'); g.fillStyle = '#8a7'; g.fillRect(0, 0, 720, 960); return c.toDataURL('image/jpeg', .85).split(',')[1]; }), 'base64');
  await sm.close();
  const meta = Buffer.from(JSON.stringify({ w: 720, h: 960, log: true, lens: 'wide' }));
  const h = Buffer.alloc(6); h.writeUInt32BE(2 + meta.length + f.length, 0); h.writeUInt16BE(meta.length, 4); const body = Buffer.concat([h, meta, f, h, meta, f]);
  const b = await chromium.launch({ channel: 'chrome' });
  const c = await b.newContext({ serviceWorkers: 'block', viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, hasTouch: true, isMobile: true }), p = await c.newPage();
  const errs = []; p.on('pageerror', e => errs.push(e.message));
  await p.route('**/__live', r => r.fulfill({ body, contentType: 'application/octet-stream' }));
  await p.addInitScript(() => {
    window.QNATIVE = { raw: 2, clip: 1, ncam: 1, og: 1 }; window.__starts = []; window.__ogFail = true;
    window.webkit = { messageHandlers: { qamera: { postMessage: m => {
      if (m.kind === 'ncam' && m.op === 'start') { window.__starts.push(m.og ? 'og' : '169');
        setTimeout(() => (m.og && window.__ogFail) ? window.__qCam(m.id, false, 'open gate neposílá obraz') : window.__qCam(m.id, true, { log: true, og: !!m.og, lens: m.lens, lensZoom: 1, w: 720, h: 960, maxZoom: 8, torch: true, label: 'Back Camera' }), 150); } } } } };
  });
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(3500);
  await p.evaluate(() => { window.__t = []; const t0 = toast; window.toast = (m, ...a) => { __t.push(m); return t0(m, ...a); }; });
  console.log('start', await p.evaluate(() => liveOn()));
  await p.evaluate(() => sheet($('#filmSheet'), true)); await p.waitForTimeout(700);
  await p.click('#ogSeg button[data-o="1"]'); await p.waitForTimeout(1500);
  console.log('po OG (selže)', JSON.stringify(await p.evaluate(() => ({ live: CAM.live, nat: CAM.nat, starts: __starts, t: __t }))));
  await p.click('#ogSeg button[data-o="0"]'); await p.waitForTimeout(1200);
  console.log('zpět 16:9', JSON.stringify(await p.evaluate(() => ({ live: CAM.live, nat: CAM.nat, starts: __starts }))));
  // kamera předtím spadla úplně → přepínač ji znovu spustí
  await p.evaluate(() => { natStop(); CAM.live = false; window.__ogFail = false; }); await p.click('#ogSeg button[data-o="1"]'); await p.waitForTimeout(1200);
  console.log('OG po chybě', JSON.stringify(await p.evaluate(() => ({ live: CAM.live, nat: CAM.nat, starts: __starts }))));
  console.log('chyby', errs); await b.close();
})();
