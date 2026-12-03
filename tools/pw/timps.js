// Import uložený appkou (ImportSave, QNATIVE.isave): podvržený most posílá {saved, pv}, web fotku jen načte; z nativní galerie (ng) bez webového okna, výsledek galReload.   node timps.js
const { chromium } = require('playwright-core');
(async () => {
  const b = await chromium.launch({ channel: 'chrome' });
  const c = await b.newContext({ serviceWorkers: 'block', viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, hasTouch: true, isMobile: true });
  const mk = await c.newPage();
  const jpg = Buffer.from(await mk.evaluate(() => { const c = document.createElement('canvas'); c.width = 480; c.height = 640; const g = c.getContext('2d'); g.fillStyle = '#58a'; g.fillRect(0, 0, 480, 640); return c.toDataURL('image/jpeg', .9).split(',')[1]; }), 'base64');
  await mk.close();
  await c.route('**/__cap/*', r => r.fulfill({ body: jpg, contentType: 'image/jpeg' }));
  const p = await c.newPage(), errs = [];
  p.on('pageerror', e => errs.push(e.message));
  await p.addInitScript(() => {
    window.QNATIVE = { pick: 1, isave: 1 }; window.__msgs = [];
    const rec = (id, d) => ({ id, kind: 'import', tags: ['import', 'moje'], date: d, P: Object.assign(DEF(), { film: 'NONE' }), blob: { __n: id + '-blob-x.jpg', t: 'image/jpeg', n: 1000 }, depth: null, hl: null, raw: null, clip: null, csrc: null, cframe: null, dng: null, dngx: null, dirty: true });
    window.webkit = { messageHandlers: { qamera: { postMessage: m => { window.__msgs.push(m);
      if (m.kind === 'pick') { const id = m.id;
        setTimeout(() => window.__qPick(id, 'start', 2), 100);
        setTimeout(() => window.__qPick(id, 'item', { i: 0, saved: rec(17650000000001, Date.UTC(2026, 10, 20, 13, 5)), pv: '/__cap/imp-a-p.jpg' }), 250);
        setTimeout(() => window.__qPick(id, 'item', { i: 1, saved: rec(17650000000002, Date.UTC(2026, 10, 21, 9)), pv: '/__cap/imp-b-p.jpg' }), 350);
        setTimeout(() => window.__qPick(id, 'done', { ok: 2, bad: 0, err: '' }), 450); } } } } };
  });
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(3500);
  const n0 = await p.evaluate(() => S.photos.length);
  await p.evaluate(() => natPick(true)); await p.waitForTimeout(250);
  const modal = await p.evaluate(() => !!document.querySelector('.xmod'));
  await p.waitForTimeout(1500);
  const r = await p.evaluate(() => S.photos.filter(x => String(x.id).startsWith('1765')).map(x => ({ id: x.id, saved: x.saved, dirty: x.dirty, w: x.src.width, film: x.P.film, date: x.date.toISOString().slice(0, 10) })));
  const msgs = await p.evaluate(() => __msgs.filter(m => ['pick', 'galReload', 'rawDone'].includes(m.kind)).map(m => m.kind + (m.t != null ? ':' + m.t : '') + (m.ns != null ? ':ns=' + m.ns : '')));
  console.log('fail', await p.evaluate(() => NPICK.fail)); const ok = !modal && r.length === 2 && r.every(x => x.saved && x.dirty && x.film === 'NONE') && msgs.some(m => m.startsWith('galReload:2 fotky'));
  console.log('fotky před', n0, 'nové', JSON.stringify(r)); console.log('webové okno', modal, 'zprávy', msgs.join(' | '));
  console.log(ok ? 'OK' : 'CHYBA', 'chyby', errs);
  await b.close();
})();
