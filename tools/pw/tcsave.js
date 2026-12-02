// Fotka z nativní spouště rovnou do galerie appky (QNATIVE.csave, CaptureSave.swift): podvržená appka zapíše originál, mapu světel,
// hloubku a záznam do podvrženého /__st a vrátí {saved, pv}; web si načte jen malý náhled. Záloha: appka vrátí soubory postaru.  node tcsave.js
const { chromium } = require('playwright-core');
(async () => {
  const sm = await chromium.launch({ channel: 'chrome' }), sp = await sm.newPage();
  const mkImg = (w, h, f) => sp.evaluate(([w, h, f]) => { const c = document.createElement('canvas'); c.width = w; c.height = h; const g = c.getContext('2d');
    if (f === 'jpg') { const gr = g.createLinearGradient(0, 0, w, h); gr.addColorStop(0, '#244'); gr.addColorStop(1, '#fc8'); g.fillStyle = gr; g.fillRect(0, 0, w, h); }
    else { g.fillStyle = '#000'; g.fillRect(0, 0, w, h); g.fillStyle = '#fff'; g.beginPath(); g.arc(w * .7, h * .3, w * .05, 0, 7); g.fill(); }
    return c.toDataURL(f === 'jpg' ? 'image/jpeg' : 'image/png', .9).split(',')[1]; }, [w, h, f]).then(b => Buffer.from(b, 'base64'));
  const big = await mkImg(2268, 3024, 'jpg'), pv = await mkImg(480, 640, 'jpg'), hl = await mkImg(384, 512, 'hl');
  await sm.close();
  const b = await chromium.launch({ channel: 'chrome', args: ['--use-fake-ui-for-media-stream', '--use-fake-device-for-media-stream'] });
  const c = await b.newContext({ serviceWorkers: 'block', viewport: { width: 390, height: 844 }, hasTouch: true, isMobile: true, permissions: ['camera'] });
  const recs = new Map(), files = new Map(), cap = { 'p.jpg': pv, 't.jpg': big, 't-hl.png': hl };
  await c.route('**/__cap/*', r => { const n = r.request().url().split('/').pop(); if (!cap[n]) return r.fulfill({ status: 404, body: '' }); r.fulfill({ body: cap[n], contentType: n.endsWith('.png') ? 'image/png' : 'image/jpeg' }); });
  await c.route('**/__st/**', r => { const q = r.request(), u = new URL(q.url()), m = q.method(), rest = decodeURIComponent(u.pathname.slice(6));
    const js = o => r.fulfill({ body: JSON.stringify(o), contentType: 'application/json' });
    if (rest === 'list') return r.fulfill({ body: '[' + [...recs.values()].join(',') + ']', contentType: 'application/json' });
    if (rest === 'heicprobe') return r.fulfill({ status: 404, body: '' });
    if (rest.startsWith('rec/') && m === 'PUT') { recs.set(rest.slice(4), q.postData()); return js({ ok: true }); }
    if (rest.startsWith('f/')) { const n = rest.slice(2); if (m === 'PUT') { const d = q.postDataBuffer() || Buffer.alloc(0); files.set(n, d); return js({ ok: true, n: d.length }); }
      if (!files.has(n)) return r.fulfill({ status: 404, body: '404' }); return r.fulfill({ body: files.get(n), contentType: n.endsWith('.png') ? 'image/png' : 'image/jpeg' }); }
    if (rest.startsWith('del/')) { const id = rest.slice(4); recs.delete(id); for (const n of [...files.keys()]) if (n.startsWith(id + '-')) files.delete(n); return js({ ok: true }); }
    r.fulfill({ status: 400, body: '' }); });
  const p = await c.newPage(), errs = []; p.on('pageerror', e => errs.push(e.message));
  await p.addInitScript(() => {
    window.QNATIVE = { store: 1, raw: 2, csave: 1 }; window.__msgs = []; window.__mode = 'save';
    // „appka“: zapíše soubory a záznam jako CaptureSave a vrátí {saved, pv}; v režimu 'old' vrátí soubory postaru
    const native = async m => { const sv = m.save, id = sv.rid, put = async (n, url) => { const b = await (await fetch(url)).blob(); await fetch('/__st/f/' + n, { method: 'PUT', body: b }); return { __n: n, t: b.type, n: b.size }; };
      const rec = { id, kind: sv.kind, tags: sv.tags, date: Date.now(), P: sv.P, blob: await put(id + '-blob-x1.jpg', '/__cap/t.jpg'), depth: null, hl: await put(id + '-hl-x2.png', '/__cap/t-hl.png'),
        raw: m.kind === 'still' ? 'LOG' : 'ProRAW', clip: null, csrc: null, cframe: null, dng: null, dngx: null, dirty: false };
      await fetch('/__st/rec/' + id, { method: 'PUT', body: JSON.stringify(rec) });
      window.__qRaw(m.id, true, { label: rec.raw, lensZoom: 1, ev: .5, saved: rec, pv: '/__cap/p.jpg' }); };
    window.webkit = { messageHandlers: { qamera: { postMessage: m => { window.__msgs.push(m.kind === 'rawDone' ? 'rawDone:' + m.files.join(',') : m.kind);
      if (m.kind === 'raw' || m.kind === 'still') { window.__last = m; setTimeout(() => { if (window.__mode === 'save' && m.save) native(m); else window.__qRaw(m.id, true, { jpg: '/__cap/t.jpg', hl: '/__cap/t-hl.png', label: 'ProRAW', lensZoom: 1, ev: 0 }); }, 300); } } } } };
  });
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(3500);
  await p.evaluate(() => { S.nraw = true; setFilm('P800C'); }); await p.evaluate(() => liveOn()); await p.waitForTimeout(2000);
  const ok = [], bad = [], chk = (n, v) => (v ? ok : bad).push(n);
  chk('RAW cesta', await p.evaluate(() => capPath() === 'raw'));
  const shoot = async () => { const n0 = await p.evaluate(() => S.photos.length); await p.evaluate(() => { lastShot = 0; __qShutter(); });
    for (let i = 0; i < 40; i++) { await p.waitForTimeout(300); if (await p.evaluate(() => !S.busy)) break; } await p.waitForTimeout(1200); return p.evaluate(n0 => S.photos.length - n0, n0); };
  // A) uloží appka
  const n1 = await shoot();
  const a = await p.evaluate(() => { const m = __last.save, ph = S.photos[0]; return { m: m && { rid: m.rid, ar: m.ar, vz: m.vz, va: m.va, mir: m.mir, rot: m.rot, film: m.P && m.P.film, apl: m.P && m.P.apl, kind: m.kind, tags: m.tags }, id: ph.id, saved: ph.saved, ref: isRef(ph.blob), w: Math.max(ph.src.width, ph.src.height), hl: !!ph.hl, tags: ph.tags, film: ph.film, raw: ph.raw, gal: $('#galThumb').src.slice(0, 22), msgs: __msgs.slice() }; });
  console.log('A', JSON.stringify(a));
  chk('A přidána 1 fotka', n1 === 1); chk('A zpráva má save', !!a.m && a.m.rid > 1e12 && Math.abs(a.m.ar - .75) < 1e-6 && a.m.vz === 1 && a.m.film === 'P800C' && a.m.kind === 'live');
  chk('A fotka = záznam appky', a.id === a.m.rid && a.saved && a.ref && a.raw === 'ProRAW' && a.film === 'P800C');
  chk('A v paměti jen náhled', a.w <= 640); chk('A mapa světel', a.hl);
  chk('A náhled uklizený', a.msgs.includes('rawDone:p.jpg')); chk('A web nic nenahrál', [...files.keys()].every(n => /-x\d\./.test(n)));
  chk('A náhled ve foťáku', a.gal.startsWith('data:image'));
  // plná verze z originálu v úložišti
  chk('A plná z originálu', await p.evaluate(async () => { const ph = S.photos[0]; ph._full = false; await ensureFull(ph); return Math.max(ph.src.width, ph.src.height) === 2048; }));
  // úprava = jen záznam
  const nf = files.size; await p.evaluate(() => { const ph = S.photos[0]; ph.P.exp = .7; return dbPut(ph); });
  chk('A úprava bez nahrání', files.size === nf && JSON.parse(recs.get(String(a.id))).P.exp === .7);
  // B) fotka z logu (still)
  await p.evaluate(() => { S.nraw = false; CAM.nat = true; CAM.nlog = true; }); const still = await p.evaluate(() => capPath());
  if (still === 'still') { const n2 = await shoot(); const bb = await p.evaluate(() => ({ k: __last.kind, s: !!__last.save, raw: S.photos[0].raw, ref: isRef(S.photos[0].blob) }));
    console.log('B', JSON.stringify(bb)); chk('B still uloží appka', n2 === 1 && bb.k === 'still' && bb.s && bb.raw === 'LOG' && bb.ref); }
  else console.log('B přeskočeno, cesta', still);
  await p.evaluate(() => { CAM.nat = false; CAM.nlog = false; S.nraw = true; });
  // C) appka neuloží (chyba) → web postaru
  await p.evaluate(() => { __mode = 'old'; }); const nr = recs.size; const n3 = await shoot();
  const cc = await p.evaluate(() => { const ph = S.photos[0]; return { saved: ph.saved, ref: isRef(ph.blob), w: Math.max(ph.src.width, ph.src.height), raw: ph.raw }; });
  console.log('C', JSON.stringify(cc), 'záznamy', nr, '→', recs.size);
  chk('C záloha postaru', n3 === 1 && cc.saved && recs.size === nr + 1 && cc.raw === 'ProRAW');
  // reload: všechny fotky z úložiště
  await p.reload(); await p.waitForTimeout(4500);
  chk('reload', await p.evaluate(n => S.photos.filter(x => x.saved).length === n, recs.size));
  await p.screenshot({ path: 'csave.png' });
  console.log('OK', ok.length, ok.join(' · ')); console.log('CHYBY', bad.length, bad.join(' · ')); console.log('js', errs);
  await b.close();
})();
