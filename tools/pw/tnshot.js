// Spoušť v appce (QNATIVE.nshot, NativeShot.swift): web při RAW / fotce z logu jen pošle {kind:'nshot'}; appka fotí a uloží sama
// (__qNcCap start → shot → done), web načte hotovou fotku. Když appka neumí → __qNcCap('no') → web postaru (raw se save).  node tnshot.js
const { chromium } = require('playwright-core');
(async () => {
  const sm = await chromium.launch({ channel: 'chrome' }), sp = await sm.newPage();
  const mkImg = (w, h) => sp.evaluate(([w, h]) => { const c = document.createElement('canvas'); c.width = w; c.height = h; const g = c.getContext('2d'); const gr = g.createLinearGradient(0, 0, w, h); gr.addColorStop(0, '#244'); gr.addColorStop(1, '#fc8'); g.fillStyle = gr; g.fillRect(0, 0, w, h); return c.toDataURL('image/jpeg', .9).split(',')[1]; }, [w, h]).then(b => Buffer.from(b, 'base64'));
  const big = await mkImg(2268, 3024), pv = await mkImg(480, 640); await sm.close();
  const b = await chromium.launch({ channel: 'chrome', args: ['--use-fake-ui-for-media-stream', '--use-fake-device-for-media-stream'] });
  const c = await b.newContext({ serviceWorkers: 'block', viewport: { width: 390, height: 844 }, hasTouch: true, isMobile: true, permissions: ['camera'] });
  const recs = new Map(), files = new Map(), cap = { 'p.jpg': pv, 't.jpg': big };
  await c.route('**/__cap/*', r => { const n = r.request().url().split('/').pop(); if (!cap[n]) return r.fulfill({ status: 404, body: '' }); r.fulfill({ body: cap[n], contentType: 'image/jpeg' }); });
  await c.route('**/__st/**', r => { const q = r.request(), u = new URL(q.url()), m = q.method(), rest = decodeURIComponent(u.pathname.slice(6)), js = o => r.fulfill({ body: JSON.stringify(o), contentType: 'application/json' });
    if (rest === 'list') return r.fulfill({ body: '[' + [...recs.values()].join(',') + ']', contentType: 'application/json' });
    if (rest === 'heicprobe') return r.fulfill({ status: 404, body: '' });
    if (rest.startsWith('rec/') && m === 'PUT') { recs.set(rest.slice(4), q.postData()); return js({ ok: true }); }
    if (rest.startsWith('f/')) { const n = rest.slice(2); if (m === 'PUT') { files.set(n, q.postDataBuffer() || Buffer.alloc(0)); return js({ ok: true }); } if (!files.has(n)) return r.fulfill({ status: 404, body: '' }); return r.fulfill({ body: files.get(n), contentType: 'image/jpeg' }); }
    r.fulfill({ status: 400, body: '' }); });
  const p = await c.newPage(), errs = []; p.on('pageerror', e => errs.push(e.message));
  await p.addInitScript(() => {
    window.QNATIVE = { store: 1, raw: 2, csave: 1, ncore: 1, nshot: 1 }; window.__msgs = []; window.__mode = 'native'; window.__ph = [];
    const rec = async (id, raw, P) => { const bl = await (await fetch('/__cap/t.jpg')).blob(); const n = id + '-blob-x1.jpg'; await fetch('/__st/f/' + n, { method: 'PUT', body: bl });
      const r = { id, kind: 'live', tags: ['kamera', 'raw'], date: Date.now(), P, blob: { __n: n, t: 'image/jpeg', n: bl.size }, depth: null, hl: null, raw, clip: null, csrc: null, cframe: null, dng: null, dngx: null, dirty: false };
      await fetch('/__st/rec/' + id, { method: 'PUT', body: JSON.stringify(r) }); return r; };
    const orig = window.__qNcCap;
    window.webkit = { messageHandlers: { qamera: { postMessage: m => { if (m.kind !== 'ncui' && m.kind !== 'ncam' && m.kind !== 'store') window.__msgs.push(m.kind + (m.mode ? ':' + m.mode : '') + (m.kind === 'log' ? ' ' + JSON.stringify(m.a || m.m || m).slice(0, 160) : ''));
      if (m.kind === 'nshot') setTimeout(async () => { if (window.__mode === 'no') return __qNcCap('no', m.mode);
        __qNcCap('start', m.mode); window.__ph.push(['start', S.busy, CAM.switching]); if (m.mode === 'raw') { await new Promise(r => setTimeout(r, 200)); __qNcCap('shot'); window.__ph.push(['shot', S.busy]); }
        await new Promise(r => setTimeout(r, 200)); if (window.__mode === 'fail') return __qNcCap('fail', 'test'); const r = await rec(Date.now() * 10 + 3, m.mode === 'raw' ? 'ProRAW' : 'LOG', liveP());
        __qNcCap('done', { saved: r, pv: '/__cap/p.jpg', label: r.raw, still: m.mode === 'still' }); }, 50);
      if (m.kind === 'raw' || m.kind === 'still') setTimeout(async () => { const r = await rec(m.save.rid, 'ProRAW', m.save.P); __qRaw(m.id, true, { label: 'ProRAW', lensZoom: 1, ev: 0, saved: r, pv: '/__cap/p.jpg' }); }, 200); } } } };
  });
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(3500);
  await p.evaluate(() => { S.nraw = true; }); await p.evaluate(() => liveOn()); await p.waitForTimeout(2000); await p.evaluate(() => { CAM.nat = true; CAM.nlog = true; });
  let ok = 0, n = 0; const chk = (t, v, x) => { n++; if (v) ok++; console.log(v ? 'OK ' : 'CHYBA', t, x === undefined ? '' : JSON.stringify(x)); };
  const shoot = async () => { const n0 = await p.evaluate(() => S.photos.length); await p.evaluate(() => { __msgs.length = 0; __ph.length = 0; lastShot = 0; capture(); });
    for (let i = 0; i < 30; i++) { await p.waitForTimeout(200); if (await p.evaluate(() => !S.busy)) break; } await p.waitForTimeout(900); const d = await p.evaluate(n0 => S.photos.length - n0, n0); await p.evaluate(() => { CAM.nat = true; CAM.nlog = true; CAM.live = true; }); return d; };
  chk('cesta RAW', await p.evaluate(() => capPath()) === 'raw');
  const n1 = await shoot(), m1 = await p.evaluate(() => ({ msgs: __msgs.slice(), ph: __ph.slice(), raw: S.photos[0].raw, ref: isRef(S.photos[0].blob), busy: S.busy }));
  chk('RAW: jen nshot (žádné parametry z webu)', m1.msgs.includes('nshot:raw') && !m1.msgs.includes('raw'), m1.msgs);
  chk('RAW: start = busy + rozmazání', m1.ph[0] && m1.ph[0][1] === 'raw' && m1.ph[0][2] === true, m1.ph);
  chk('RAW: fotka v galerii', n1 === 1 && m1.raw === 'ProRAW' && m1.ref && !m1.busy, m1);
  await p.evaluate(() => { S.nraw = false; });
  chk('cesta still', await p.evaluate(() => capPath()) === 'still');
  const n2 = await shoot(), m2 = await p.evaluate(() => ({ msgs: __msgs.slice(), raw: S.photos[0].raw }));
  chk('still: nshot + fotka', n2 === 1 && m2.msgs.includes('nshot:still') && m2.raw === 'LOG', m2);
  await p.evaluate(() => { S.nraw = true; __mode = 'no'; });
  const n3 = await shoot(), m3 = await p.evaluate(() => ({ msgs: __msgs.slice() }));
  chk('appka neumí → web postaru', n3 === 1 && m3.msgs.includes('nshot:raw') && m3.msgs.includes('raw'), m3.msgs);
  await p.evaluate(() => { __mode = 'fail'; });
  const n4 = await shoot(), m4 = await p.evaluate(() => ({ busy: S.busy, toast: ($('#toast') || {}).textContent || '' }));
  chk('chyba → bez fotky, spoušť volná', n4 === 0 && !m4.busy, m4);
  chk('bez chyb JS', errs.length === 0); if (errs.length) console.log(errs);
  console.log(ok + '/' + n); await b.close();
})();
