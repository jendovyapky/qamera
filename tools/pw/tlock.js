// Podržení v hledáčku = zámek ostření + expozice + bílé (bity aflock 1/2/4): popisek rámečku, ťuk = odemknout
// node tlock.js
const { chromium } = require('playwright-core');
(async () => {
  const b = await chromium.launch({ channel: 'chrome' });
  const c = await b.newContext({ serviceWorkers: 'block', viewport: { width: 390, height: 844 }, deviceScaleFactor: 2 }), p = await c.newPage();
  const errs = []; p.on('pageerror', e => errs.push(e.message));
  await p.route('**/__live', r => r.fulfill({ body: Buffer.alloc(0), contentType: 'application/octet-stream' }));
  await p.addInitScript(() => {
    window.QNATIVE = { raw: 2, clip: 1, ncam: 1 }; window.__m = [];
    window.webkit = { messageHandlers: { qamera: { postMessage: m => { if (m.kind === 'ncam') window.__m.push(m);
      if (m.kind === 'ncam' && m.op === 'start') setTimeout(() => window.__qCam(m.id, true, { log: true, lens: m.lens, lensZoom: 1, w: 720, h: 960, maxZoom: 8, torch: true, label: 'Back Camera' }), 200);
      // appka: podržení → po doostření zámek všeho, ťuk → odemknout
      if (m.kind === 'ncam' && m.op === 'focus') setTimeout(() => window.__qCtl('aflock', m.lock ? 7 : 0), 120); } } } };
  });
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(3000);
  await p.evaluate(() => { liveOn(); }); await p.waitForTimeout(1200);
  await p.evaluate(() => { CAM.nat = true; CAM.live = true; if (!CAM.video) CAM.video = {}; CAM.video.videoWidth = CAM.video.videoWidth || 720; });
  const box = await p.evaluate(() => { const r = $('#vf').getBoundingClientRect(); return [r.left + r.width / 2, r.top + r.height / 2]; });
  let ok = 0, n = 0; const chk = (t, v) => { n++; if (v) ok++; console.log(v ? '✓' : '✗', t); };
  await p.mouse.move(box[0], box[1]); await p.mouse.down(); await p.waitForTimeout(750); await p.mouse.up(); await p.waitForTimeout(300);
  const st = await p.evaluate(() => [$('#focus').classList.contains('lock'), $('#focus').dataset.lk, __m.filter(m => m.op === 'focus').map(m => !!m.lock)]);
  chk('podržení pošle focus s lock', st[2].includes(true)); chk('rámeček zamčený', st[0]); chk('popisek AE AF WB ZÁMEK: ' + st[1], st[1] === 'AE AF WB ZÁMEK');
  const after = await p.evaluate(() => getComputedStyle($('#focus'), '::after').content); chk('::after bere popisek: ' + after, after.includes('AE AF WB'));
  await p.evaluate(() => __qCtl('aflock', 1)); chk('jen ostření: ' + await p.evaluate(() => $('#focus').dataset.lk), await p.evaluate(() => $('#focus').dataset.lk === 'AF ZÁMEK'));
  await p.mouse.click(box[0] + 30, box[1]); await p.waitForTimeout(400);
  chk('ťuk odemkne', !(await p.evaluate(() => $('#focus').classList.contains('lock'))));
  chk('bez chyb ' + errs.join(' | '), !errs.length);
  console.log(ok + '/' + n); await b.close();
})();
