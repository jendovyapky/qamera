// Klip rovnou do galerie appky (QNATIVE.clsave, CaptureSave.saveClip): podvržená appka „natočí“ klip, zapíše video, náhled, první snímek
// a záznam do podvrženého /__st a vrátí {saved}; web jen načte. Obnova nevyvolaného klipu jde stejně. Bez clsave most save neposílá.   node tclsave.js
const { chromium } = require('playwright-core');
(async () => {
  const sm = await chromium.launch({ channel: 'chrome' }), sp = await sm.newPage();
  const jpg = Buffer.from(await sp.evaluate(() => { const c = document.createElement('canvas'); c.width = 540; c.height = 960; const g = c.getContext('2d'), gr = g.createLinearGradient(0, 0, 0, 960);
    gr.addColorStop(0, '#3a6'); gr.addColorStop(1, '#fc8'); g.fillStyle = gr; g.fillRect(0, 0, 540, 960); return c.toDataURL('image/jpeg', .9).split(',')[1]; }), 'base64');
  await sm.close();
  const b = await chromium.launch({ channel: 'chrome', args: ['--use-fake-ui-for-media-stream', '--use-fake-device-for-media-stream'] });
  const out = [], ok = (n, v) => { out.push((v ? 'OK  ' : 'CHYBA ') + n); return v; };
  for (const flag of [1, 0]) {
    const c = await b.newContext({ serviceWorkers: 'block', viewport: { width: 390, height: 844 }, hasTouch: true, isMobile: true, permissions: ['camera'] });
    const recs = new Map(), files = new Map();
    await c.route('**/__cap/*', r => r.fulfill({ body: jpg, contentType: 'image/jpeg' }));
    await c.route('**/__st/**', r => { const q = r.request(), u = new URL(q.url()), m = q.method(), rest = decodeURIComponent(u.pathname.slice(6));
      const js = o => r.fulfill({ body: JSON.stringify(o), contentType: 'application/json' });
      if (rest === 'list') return r.fulfill({ body: '[' + [...recs.values()].join(',') + ']', contentType: 'application/json' });
      if (rest === 'heicprobe') return r.fulfill({ status: 404, body: '' });
      if (rest.startsWith('rec/') && m === 'PUT') { recs.set(rest.slice(4), q.postData()); return js({ ok: true }); }
      if (rest.startsWith('f/')) { const n = rest.slice(2); if (m === 'PUT') { const d = q.postDataBuffer() || Buffer.alloc(0); files.set(n, d); return js({ ok: true, n: d.length }); }
        if (!files.has(n)) return r.fulfill({ status: 404, body: '404' }); return r.fulfill({ body: files.get(n), contentType: n.endsWith('.mp4') ? 'video/mp4' : 'image/jpeg' }); }
      if (rest.startsWith('adopt')) { const to = u.searchParams.get('to'); files.set(to, jpg); return js({ ok: true, n: jpg.length }); }
      r.fulfill({ status: 400, body: '' }); });
    const p = await c.newPage(), errs = []; p.on('pageerror', e => errs.push(e.message));
    await p.addInitScript(flag => {
      window.QNATIVE = Object.assign({ store: 1, clip: 1, crec: 1, cedit: 1, nclipp: 1 }, flag ? { clsave: 1 } : {}); window.__msgs = [];
      const native = async m => { const sv = m.save, id = sv.rid, put = async (n, t) => { const bl = await (await fetch('/__cap/k.jpg')).blob(); await fetch('/__st/f/' + n, { method: 'PUT', body: bl }); return { __n: n, t, n: bl.size }; };
        const P = Object.assign({}, sv.P, { clog: true });
        const rec = { id, kind: 'klip', tags: sv.tags.concat(['log']), date: Date.now(), P, blob: await put(id + '-blob-a.jpg', 'image/jpeg'), depth: null, hl: null, raw: null,
          clip: await put(id + '-clip-b.mp4', 'video/mp4'), csrc: 'SRC' + id, cframe: await put(id + '-cframe-c.jpg', 'image/jpeg'), dng: null, dngx: null, dirty: false };
        await fetch('/__st/rec/' + id, { method: 'PUT', body: JSON.stringify(rec) });
        window.__qClip(m.id, true, { saved: rec, log: true, lensZoom: 1, same: true, src: rec.csrc }); };
      window.webkit = { messageHandlers: { qamera: { postMessage: m => { window.__msgs.push(m);
        if (m.kind === 'clip') { setTimeout(() => window.__qClipRec(m.id), 200); setTimeout(() => { if (m.save) native(m); else window.__qClip(m.id, true, { mp4: '/__cap/k.mp4', jpg: '/__cap/k.jpg', log: true, lensZoom: 1, same: true, src: 'OLD' }); }, 700); } } } } };
    }, flag);
    await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(3500);
    await p.evaluate(() => setFilm('P400')); await p.waitForTimeout(300);
    const n0 = await p.evaluate(() => S.photos.length);
    await p.evaluate(() => { captureNativeClip(); }); await p.waitForTimeout(400);
    await p.evaluate(() => clipStopReq());
    for (let i = 0; i < 30; i++) { await p.waitForTimeout(300); if (await p.evaluate(() => !S.busy)) break; }
    await p.waitForTimeout(1200);
    const r = await p.evaluate(n0 => { const m = __msgs.find(x => x.kind === 'clip'), ph = S.photos[0];
      return { save: m && m.save ? { rid: m.save.rid, film: m.save.P.film, cf: m.save.P.cf, cp: !!m.save.P.cp } : null, n: S.photos.length - n0, film: ph.film, clip: ph.clip && (ph.clip.__n || ph.clip.size), csrc: ph.csrc, id: ph.id, cf: ph.P.cf, clog: ph.P.clog,
        rawDone: __msgs.filter(x => x.kind === 'rawDone').map(x => x.files) }; }, n0);
    if (flag) {
      ok('most posílá save (rid, bez filmu, cf P400) ' + JSON.stringify(r.save), r.save && r.save.film === 'NONE' && r.save.cf === 'P400' && r.save.cp);
      ok('klip v galerii z appky ' + JSON.stringify({ n: r.n, film: r.film, clip: r.clip, csrc: r.csrc, cf: r.cf, clog: r.clog }), r.n === 1 && r.film === 'P400' && /-clip-b\.mp4$/.test(r.clip) && r.csrc === 'SRC' + r.id && r.cf === 'P400' && r.clog === true && r.id === r.save.rid);
      ok('web nic nenahrával (záznam 1×, žádné rawDone mp4) ' + recs.size + ' ' + JSON.stringify(r.rawDone), recs.size === 1 && !r.rawDone.some(f => f.some(x => /mp4/.test(x))));
      // obnova nevyvolaného klipu
      await p.evaluate(() => { store.set('clipPend', [{ src: 'PEND1', nid: 17770000000001, log: true, film: 'G200', rot: 0, ciso: 200, cp: {}, n: 0, t: Date.now() }]); });
      await p.evaluate(() => clipPendRun()); await p.waitForTimeout(2500);
      const pr = await p.evaluate(() => { const ph = S.photos.find(x => x.id === 17770000000001); const m = __msgs.filter(x => x.kind === 'clip').pop(); return { ph: ph && [ph.film, !!ph.clip], save: m.save && m.save.rid, pend: clipPend().length }; });
      ok('obnova: uloží appka ' + JSON.stringify(pr), pr.ph && pr.ph[0] === 'G200' && pr.ph[1] && pr.save === 17770000000001 && pr.pend === 0);
      await p.reload(); await p.waitForTimeout(4000);
      const rl = await p.evaluate(id => { const ph = S.photos.find(x => x.id === id); return ph && [ph.film, !!ph.clip, ph.csrc]; }, r.id);
      ok('po restartu klip v galerii ' + JSON.stringify(rl), rl && rl[0] === 'P400' && rl[1]);
    } else {
      ok('bez clsave: most bez save, uloží web ' + JSON.stringify({ save: r.save, n: r.n, film: r.film }), !r.save && r.n === 1 && r.film === 'P400');
    }
    ok((flag ? 'clsave' : 'postaru') + ': bez chyb JS ' + errs.join(' | '), !errs.length);
    await c.close();
  }
  console.log(out.join('\n')); console.log(out.filter(x => x.startsWith('OK')).length + '/' + out.length);
  await b.close();
})();
