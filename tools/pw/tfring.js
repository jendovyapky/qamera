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
  await p.evaluate(() => liveOn()); await p.waitForTimeout(1800);
  // EV do kamery
  await p.evaluate(() => { S.ev = -2; updLcd(); }); await p.waitForTimeout(300);
  console.log('ctl ev', JSON.stringify(await p.evaluate(() => __m.filter(m => m.op === 'ctl').map(m => m.ev).slice(-1))));
  console.log('exp bez potvrzení', await p.evaluate(() => camParams().exp));
  await p.evaluate(() => __qCtl('bias', -2)); console.log('exp s bias -2', await p.evaluate(() => camParams().exp));
  const box = await p.evaluate(() => { const r = $('#vf').getBoundingClientRect(); return [r.left + r.width / 2, r.top + r.height / 2, r.width]; });
  // podržení = zámek
  await p.evaluate(() => __m.length = 0);
  await p.mouse.move(box[0], box[1]); await p.mouse.down(); await p.waitForTimeout(750); await p.mouse.up(); await p.waitForTimeout(200);
  console.log('podržení', JSON.stringify(await p.evaluate(() => [__m.map(m => m.op + (m.lock ? ':lock' : '')), $('#focus').classList.contains('lock')])));
  // ťuk = odemknout (web pošle focus bez lock)
  await p.evaluate(() => __m.length = 0); await p.mouse.click(box[0] + 30, box[1]); await p.waitForTimeout(300);
  console.log('ťuk', JSON.stringify(await p.evaluate(() => [__m.map(m => m.op + (m.lock ? ':lock' : '')), $('#focus').classList.contains('lock')])));
  // tah: pomalu 120 px za ~1,2 s, rychle 120 px za ~60 ms
  const drag = async (px, ms) => { await p.evaluate(() => __m.length = 0); await p.mouse.move(box[0] - 60, box[1] + 40); await p.mouse.down(); const n = 30;
    for (let i = 1; i <= n; i++) { await p.mouse.move(box[0] - 60 + px * i / n, box[1] + 40); await p.waitForTimeout(ms / n); } await p.mouse.up(); await p.waitForTimeout(150);
    return p.evaluate(() => { const f = __m.filter(m => m.op === 'focusBy'); return [f.length, f.reduce((s, m) => s + m.d, 0).toFixed(4), S.ev, S.timeIdx]; }); };
  const fast = async px => { await p.evaluate(() => __m.length = 0); await p.mouse.move(box[0] - 60, box[1] + 40); await p.mouse.down(); await p.mouse.move(box[0] - 60 + px, box[1] + 40, { steps: 6 }); await p.mouse.up(); await p.waitForTimeout(150); return p.evaluate(() => { const f = __m.filter(m => m.op === 'focusBy'); return [f.length, f.reduce((s, m) => s + m.d, 0).toFixed(4)]; }); };
  console.log('švih', JSON.stringify(await fast(120)));
  console.log('pomalu', JSON.stringify(await drag(120, 1500)));
  console.log('rychle', JSON.stringify(await drag(120, 60)));
  console.log('doleva rychle', JSON.stringify(await drag(-120, 60)));
  console.log('chyby', errs.length ? errs : 'žádné'); await b.close();
})();
