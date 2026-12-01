// 0.18.79: export z DNG v appce (dngDev mode film) a pokus „čisté vyvolání“ (mode src) s podvrženou appkou.  node tdngx.js out
const { chromium } = require('playwright-core');
const out = process.argv[2] || '.';
(async () => {
  const b = await chromium.launch({ channel: 'chrome', args: ['--use-gl=angle'] });
  const c = await b.newContext({ serviceWorkers: 'block', viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, hasTouch: true, isMobile: true });
  const recs = new Map(), files = new Map(); let capJpg = null, capHl = null;
  await c.route('**/__st/**', r => { const q = r.request(), u = new URL(q.url()), m = q.method(), rest = decodeURIComponent(u.pathname.slice(6));
    const js = o => r.fulfill({ body: JSON.stringify(o), contentType: 'application/json' });
    if (rest === 'list') return r.fulfill({ body: '[' + [...recs.values()].join(',') + ']', contentType: 'application/json' });
    if (rest === 'heicprobe') return r.fulfill({ status: 404, body: '' });
    if (rest.startsWith('rec/') && m === 'PUT') { recs.set(rest.slice(4), (q.postDataBuffer() || Buffer.from('')).toString()); return js({ ok: true }); }
    if (rest.startsWith('f/')) { const n = rest.slice(2); if (m === 'PUT') { files.set(n, q.postDataBuffer()); return js({ ok: true }); }
      return files.has(n) ? r.fulfill({ body: files.get(n), contentType: 'image/jpeg' }) : r.fulfill({ status: 404, body: '' }); }
    js({ ok: true }); });
  await c.route('**/__cap/**', r => { const n = new URL(r.request().url()).pathname; const d = /-hl/.test(n) ? capHl : capJpg;
    return d ? r.fulfill({ body: d, contentType: /png$/.test(n) ? 'image/png' : 'image/jpeg' }) : r.fulfill({ status: 404, body: '' }); });
  const p = await c.newPage(), errs = []; p.on('pageerror', e => errs.push(e.message));
  await p.addInitScript(() => { window.__puts = {}; const of = window.fetch; window.fetch = (u, o) => { if (o && o.method === 'PUT' && /__st\/rec\//.test(String(u))) window.__puts[String(u).split('/').pop()] = o.body; return of(u, o); }; window.QNATIVE = { store: 1, raw: 2, cedit: 1, dngx: 1, ncam: 0 }; window.__msgs = [];
    window.webkit = { messageHandlers: { qamera: { postMessage: m => { window.__msgs.push(m);
      if (m.kind === 'dngDev') setTimeout(() => window.__qDng(m.id, true, m.mode === 'src' ? { jpg: '/__cap/dx-1.jpg', hl: '/__cap/dx-1-hl.png' } : { jpg: '/__cap/dx-2.jpg' }), 50); } } } }; });
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(4000);
  // „vyvolané DNG“ = scéna 4032×3024 (jako ProRAW 12 Mpx), mapa světel
  capJpg = Buffer.from(await p.evaluate(async () => { const s = drawScene('mesto', 1600, 1200, 3); const bl = await new Promise(r => s.toBlob(r, 'image/jpeg', .9)); return [...new Uint8Array(await bl.arrayBuffer())]; }));
  capHl = Buffer.from(await p.evaluate(async () => { const s = mk(160, 120); const g = s.getContext('2d'); g.fillStyle = '#000'; g.fillRect(0, 0, 160, 120); g.fillStyle = '#fff'; g.fillRect(70, 50, 8, 8); const bl = await new Promise(r => s.toBlob(r, 'image/png')); return [...new Uint8Array(await bl.arrayBuffer())]; }));
  const id = await p.evaluate(() => { const P = DEF(); P.film = 'P400'; const ph = keep(addPhoto(drawScene('mesto', 900, 1200, 3), P, 'live', ['kamera', 'raw'], true, uid()));
    ph.dng = { __n: ph.id + '-dng-x.dng', n: 2e7 }; ph.dngx = { ev: 1.2, cw: .5625, ch: 1, dev: 1600, mir: false, rot: 90, gains: [1.02, 1, .97] }; ph.tags.push('dng'); dbPut(ph); return ph.id; });
  await p.waitForTimeout(1500);
  console.log('záznam má dngx', await p.evaluate(i => String(__puts[i] || '').match(/"dngx":[^}]*}/), id));
  // nabídka fotky → pokus
  await p.evaluate(i => { go('gallery'); }, id); await p.waitForTimeout(800);
  const n0 = await p.evaluate(() => S.photos.length);
  await p.evaluate(i => photoActs(S.photos.find(x => x.id === i)), id).catch(() => {});
  await p.waitForTimeout(700);
  const btns = await p.evaluate(() => [...document.querySelectorAll('#actSheet [data-a]')].map(x => x.dataset.a));
  console.log('tlačítka', btns.join(','));
  if (btns.includes('dngpz')) { await p.click('#actSheet [data-a=dngpz]'); } else await p.evaluate(i => dngClean(S.photos.find(x => x.id === i)), id);
  await p.waitForTimeout(2500);
  const pz = await p.evaluate(n0 => { const n = S.photos.find(x => x.tags.includes('pokus')); return n ? [S.photos.length - n0, n.src.width, n.src.height, n.tags.join(' '), !!n.dng, !!n.hl] : null; }, n0);
  console.log('pokus (nové, w, h, štítky, dng, hl)', pz);
  const src = await p.evaluate(() => { const m = __msgs.find(m => m.kind === 'dngDev' && m.mode === 'src'); return m && [m.clean, m.file, JSON.stringify(m.x)]; });
  console.log('zpráva src', src);
  // export z DNG: ořez + otočení
  const ex = await p.evaluate(async i => { const ph = S.photos.find(x => x.id === i); ph.P.crop = Object.assign(ph.P.crop, { ar: 1, s: 1.3, x: .05, y: -.03, rot: 4 });
    const c = await renderFull(ph, ph.P); const m = __msgs.filter(m => m.kind === 'dngDev' && m.mode === 'film').pop();
    return { c: [c.width, c.height], crop: m && m.crop, max: m && m.max, uniN: m && m.uni && Object.keys(m.uni.u).length, lut: m && m.uni.lut, rawDone: __msgs.filter(m => m.kind === 'rawDone').length }; }, id);
  console.log('export film', JSON.stringify(ex));
  // Metal neumí (Hloubka) → postaru bez zprávy
  const fb = await p.evaluate(async i => { const ph = S.photos.find(x => x.id === i); const k = __msgs.length; ph.P.depth = { mode: 'bokeh', amt: .5, f: 2.8, bv: 3 }; ph.depth = drawScene('les', 90, 120, 1);
    const c = await renderFull(ph, ph.P); return [c.width, c.height, __msgs.slice(k).filter(m => m.kind === 'dngDev').length]; }, id);
  console.log('hloubka → web (w, h, zpráv dngDev)', fb);
  // stará appka bez dngx → žádná zpráva
  const old = await p.evaluate(async i => { QNATIVE.dngx = 0; const ph = S.photos.find(x => x.id === i); ph.P.depth = null; const k = __msgs.length; await renderFull(ph, ph.P); return __msgs.slice(k).filter(m => m.kind === 'dngDev').length; }, id);
  console.log('bez QNATIVE.dngx zpráv', old);
  console.log('chyby', errs.length ? errs : 'žádné');
  await b.close();
})();
