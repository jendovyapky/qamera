// Import v appce (i video → originál klipu → vyvolání s filmem)
// Import v appce (QNATIVE.pick): podvržený most + /__cap/… (jako ImportPicker), 2 fotky + 1 RAW s mapou světel + 1 chyba.
// Navíc: spoušť z tlačítka hned po přepnutí KLIP (audio session) se ignoruje.   node tpick.js
const { chromium } = require('playwright-core');
(async () => {
  const b = await chromium.launch({ channel: 'chrome' });
  const c = await b.newContext({ serviceWorkers: 'block', viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, hasTouch: true, isMobile: true });
  const mk = await (await c.newPage());
  const jpg = Buffer.from(await mk.evaluate(() => { const c = document.createElement('canvas'); c.width = 3000; c.height = 4000; const g = c.getContext('2d'); g.fillStyle = '#7a5'; g.fillRect(0, 0, 3000, 4000); g.fillStyle = '#fff'; g.fillRect(1400, 900, 200, 200); return c.toDataURL('image/jpeg', .9).split(',')[1]; }), 'base64');
  const png = Buffer.from(await mk.evaluate(() => { const c = document.createElement('canvas'); c.width = 384; c.height = 512; const g = c.getContext('2d'); g.fillStyle = '#000'; g.fillRect(0, 0, 384, 512); g.fillStyle = '#fff'; g.fillRect(180, 110, 30, 30); return c.toDataURL('image/png').split(',')[1]; }), 'base64');
  await mk.close();
  const served = [];
  await c.route('**/__cap/*', r => { const n = r.request().url().split('/').pop(); served.push(n); r.fulfill({ body: n.endsWith('.png') ? png : jpg, contentType: n.endsWith('.png') ? 'image/png' : 'image/jpeg' }); });
  const p = await c.newPage(), errs = [];
  p.on('pageerror', e => errs.push(e.message));
  await p.addInitScript(() => {
    window.QNATIVE = { pick: 1, clip: 1 }; window.__msgs = [];
    window.webkit = { messageHandlers: { qamera: { postMessage: m => { window.__msgs.push(m.kind + (m.op ? ':' + m.op : '') + (m.kind === 'rawDone' ? ':' + m.files.length : ''));
      if (m.kind === 'clip' && m.src) setTimeout(() => window.__qClipProg(m.id, .5), 50), setTimeout(() => window.__qClip(m.id, true, { mp4: '/__cap/v.mp4', jpg: '/__cap/v.jpg', log: false }), 150);
      if (m.kind === 'pick') { const id = m.id;
        setTimeout(() => window.__qPick(id, 'start', 5), 200);
        setTimeout(() => window.__qPick(id, 'item', { i: 0, jpg: '/__cap/imp-a.jpg', date: '2026:11:20 14:05:09' }), 400);
        setTimeout(() => window.__qPick(id, 'item', { i: 1, jpg: '/__cap/imp-b.jpg' }), 500);
        setTimeout(() => window.__qPick(id, 'item', { i: 3, jpg: '/__cap/imp-c.jpg', hl: '/__cap/imp-c-hl.png', raw: 'RAW' }), 700);
        setTimeout(() => window.__qPick(id, 'item', { i: 4, video: true, src: 'SRC-1', sjpg: '/__cap/imp-v-s.jpg', dur: 60, cut: true, date: '2026:11:21 10:00:00' }), 750);
        setTimeout(() => window.__qPick(id, 'done', { ok: 4, bad: 1, err: 'fotka se nenačetla (iCloud?)' }), 800); } } } } };
  });
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(3500);
  const n0 = await p.evaluate(() => S.photos.filter(x => x.kind === 'import').length);
  await p.evaluate(() => { go('gallery'); }); await p.waitForTimeout(600);
  await p.evaluate(() => pickImport()); await p.waitForTimeout(450);
  await p.screenshot({ path: 'tpick_modal.png' });
  await p.waitForTimeout(2500);
  const r = await p.evaluate(() => S.photos.filter(x => x.kind === 'import').map(x => ({ w: x.src.width, h: x.src.height, raw: x.raw || null, hl: !!x.hl, date: x.date.toISOString().slice(0, 16), blob: x.blob && x.blob.size })));
  console.log('video', JSON.stringify(await p.evaluate(() => S.photos.filter(x => x.clip).map(x => ({ csrc: x.csrc, film: x.film, cf: x.P.cf, apl: x.P.cp && x.P.cp.apl, date: x.date.toISOString().slice(0, 10), clip: !!x.clip, saved: !!x.saved })))));
  console.log('import: před', n0, 'po', r.length, JSON.stringify(r.slice(0, 3)));
  console.log('stažené', served.join(','), 'zprávy', (await p.evaluate(() => __msgs)).filter(m => m.startsWith('rawDone') || m === 'pick').join(' '));
  console.log('toast', await p.evaluate(() => { const t = document.querySelector('.toast, #toast'); return t && t.textContent; }), 'okno pryč', await p.evaluate(() => !document.querySelector('.xmod')));
  await p.screenshot({ path: 'tpick_gal.png' });
  // spoušť: hned po zapnutí KLIP se ignoruje, po 2 s projde
  await p.evaluate(() => { go('camera'); }); await p.waitForTimeout(800);
  const shots = () => p.evaluate(() => window.__shots || 0);
  await p.evaluate(() => { window.__shots = 0; const o = shoot; window.shoot = shoot = () => { window.__shots++; }; CAM.nat = true; S.nclip = true; natAudioOn = null; natAudio(); });
  await p.evaluate(() => __qShutter()); const a = await shots();
  await p.waitForTimeout(2000); await p.evaluate(() => __qShutter()); const bb = await shots();
  await p.evaluate(() => __qShutter()); const cc = await shots();
  console.log('spoušť: hned po přepnutí', a, '· po 2 s', bb, '· dvakrát za sebou', cc);
  console.log('chyby', errs);
  await b.close();
})();
