// Klip: vyvolání selže → originál zůstane (clipPend) a web ho vyvolá znovu z originálu; keepErr → hláška
// node tclipfail.js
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
  await p.route('**/__cap/*', r => r.fulfill({ body: f, contentType: r.request().url().endsWith('.mp4') ? 'video/mp4' : 'image/jpeg' }));
  await p.addInitScript(() => {
    window.QNATIVE = { raw: 2, clip: 1, crec: 1, ncam: 1, og: 1, cedit: 1 }; window.__log = [];
    window.webkit = { messageHandlers: { qamera: { postMessage: m => {
      if (m.kind === 'ncam' && m.op === 'start') { __log.push('start' + (m.og ? '-og' : '')); setTimeout(() => window.__qCam(m.id, true, { log: true, og: !!m.og, lens: m.lens, lensZoom: 1, w: 720, h: 1280, maxZoom: 8, torch: true, label: 'Back Camera' }), 100); }
      if (m.kind === 'clip') { __log.push(m.src ? 'redev:' + m.src : 'clip'); setTimeout(() => m.src ? __qClip(m.id, true, { mp4: '/__cap/v.mp4', jpg: '/__cap/a.jpg', log: true, src: m.src, same: true }) : __qClip(m.id, true, { log: true, src: 'SRC1', fail: 'Metal: test', same: true }), 200); }
} } } };
  });
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(3500);
  await p.evaluate(() => liveOn()); await p.waitForTimeout(600);
  await p.evaluate(() => { window.__t = []; const t0 = toast; window.toast = (m, ...x) => { __t.push(m); return t0(m, ...x); }; });
  const n0 = await p.evaluate(() => S.photos.length);
  await p.evaluate(() => { S.nclip = true; return captureNativeClip(); }); await p.waitForTimeout(400);
  console.log('pend po chybě', await p.evaluate(() => JSON.stringify(clipPend().map(x => [x.src, x.film, x.err]))));
  await p.waitForTimeout(2500);
  console.log(JSON.stringify(await p.evaluate(n0 => ({ log: __log, pend: clipPend().length, nove: S.photos.length - n0, csrc: S.photos[0].csrc, clip: !!S.photos[0].clip, t: __t }), n0)));
  console.log('chyby', errs); await b.close();
})();
