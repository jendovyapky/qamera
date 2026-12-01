// Vlastní kamera appky (QNATIVE.ncam): podvržený most + /__live (pakety: u32 délka, u16 délka meta, meta JSON, JPEG)
// node tncam.js → ncam_live.png, ncam_after.png
const { chromium } = require('playwright-core');
(async () => {
  const sm = await chromium.launch({ channel: 'chrome' }), sp = await sm.newPage();
  const frames = (await sp.evaluate(() => Array.from({ length: 6 }, (_, i) => { const c = document.createElement('canvas'); c.width = 720; c.height = 960; const g = c.getContext('2d'), gr = g.createLinearGradient(0, 0, 0, 960);
    gr.addColorStop(0, '#7aa6c8'); gr.addColorStop(.55, '#c9b89a'); gr.addColorStop(1, '#3d4a2a'); g.fillStyle = gr; g.fillRect(0, 0, 720, 960);
    g.fillStyle = '#222'; g.fillRect(80 + i * 20, 500, 220, 300); g.fillStyle = '#fff'; g.beginPath(); g.arc(520, 260, 26, 0, 7); g.fill();
    return c.toDataURL('image/jpeg', .85).split(',')[1]; }))).map(b => Buffer.from(b, 'base64'));
  const jpg = Buffer.from(await sp.evaluate(() => { const c = document.createElement('canvas'); c.width = 1512; c.height = 2016; const g = c.getContext('2d'); g.fillStyle = '#8a7'; g.fillRect(0, 0, 1512, 2016); g.fillStyle = '#fff'; g.beginPath(); g.arc(1100, 540, 60, 0, 7); g.fill(); return c.toDataURL('image/jpeg', .9).split(',')[1]; }), 'base64');
  await sm.close();
  const meta = Buffer.from(JSON.stringify({ w: 720, h: 960, log: true, lens: 'wide' }));
  const pkt = f => { const h = Buffer.alloc(6); h.writeUInt32BE(2 + meta.length + f.length, 0); h.writeUInt16BE(meta.length, 4); return Buffer.concat([h, meta, f]); };
  const body = Buffer.concat(frames.map(pkt));
  const b = await chromium.launch({ channel: 'chrome' });
  const c = await b.newContext({ serviceWorkers: 'block', viewport: { width: 390, height: 844 }, deviceScaleFactor: 2 }), p = await c.newPage();
  const errs = []; p.on('pageerror', e => errs.push(e.message));
  await p.route('**/__live', r => r.fulfill({ body, contentType: 'application/octet-stream' }));
  await p.addInitScript(() => {
    window.QNATIVE = { raw: 2, clip: 1, ncam: 1 }; window.__m = [];
    window.webkit = { messageHandlers: { qamera: { postMessage: m => { if (m.kind === 'ncam') window.__m.push(m);
      if (m.kind === 'ncam' && m.op === 'start') setTimeout(() => window.__qCam(m.id, true, { log: true, lens: m.lens, lensZoom: 1, w: 720, h: 960, maxZoom: 8, torch: true, label: 'Back Camera' }), 200); } } } };
  });
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(3500);
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(3500);
  await p.evaluate(() => liveOn()); await p.waitForTimeout(1800);
  const lf = () => p.evaluate(() => { const U = clipUni(camParams(), camE && camE.st, 400, 600, 1); return U ? U.u.uLF.map(x => +x.toFixed(3)) : null; });
  console.log('bez awb', JSON.stringify(await p.evaluate(() => camParams().awb)), await lf());
  for (const [t, film] of [[3000, 'P400'], [3000, 'V3-500T'], [5500, 'V3-500T'], [3000, 'TX400'], [3000, 'NONE'], [5500, 'P400']]) {
    await p.evaluate(([t, film]) => { __qCtl('awb', [t, 2]); S.film = film; }, [t, film]);
    console.log(t, film, JSON.stringify(await p.evaluate(() => camParams().awb)), JSON.stringify(await lf()));
  }
  // uložená fotka bez awb = beze změny, změna filmu v editoru přepočítá
  console.log('wbGain staré', await p.evaluate(() => wbGain(Object.assign(DEF(), { film: 'P400' }))));
  console.log('bias + EV', await p.evaluate(() => { S.ev = 0; __qCtl('bias', -1); return camParams().exp; }));
  await p.screenshot({ path: 'wb_cam.png' });
  console.log('chyby', errs.length ? errs : 'žádné'); await b.close();
})();
