// Jednorázovka a arch z nativní galerie (DispoArch.swift): __qDispoStart, __qDispoEnd, __qGalAdd (arch uložený appkou), __qRollDone (role vyvolaná appkou), zrcadlo rolls / dispo do QStore.   node tdispo.js
const { chromium } = require('playwright-core');
(async () => {
  const b = await chromium.launch({ channel: 'chrome' });
  const c = await b.newContext({ serviceWorkers: 'block', viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, hasTouch: true, isMobile: true });
  const p = await c.newPage(), errs = [];
  p.on('pageerror', e => errs.push(e.message));
  await p.addInitScript(() => { window.QNATIVE = { qstore: 1 }; window.__msgs = []; window.webkit = { messageHandlers: { qamera: { postMessage: m => window.__msgs.push(m) } } }; });
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(3500);
  const out = [], ok = (n, v) => { out.push((v ? 'OK  ' : 'CHYBA ') + n); return v; };
  // start
  await p.evaluate(() => __qDispoStart('G200', '07:00', '22:00', '09:30')); await p.waitForTimeout(300);
  const d = await p.evaluate(() => ({ film: S.dispo && S.dispo.film, from: S.dispo && S.dispo.from, dev: S.dispo && S.dispo.dev, sc: S.screen, mir: __msgs.filter(m => m.kind === 'store' && m.k === 'dispo').map(m => m.v && m.v.film) }));
  ok('start: film / časy / foťák ' + JSON.stringify(d), d.film === 'G200' && d.from === '07:00' && d.dev === '09:30' && d.sc === 'camera');
  ok('dispo zrcadlené do appky', d.mir.includes('G200'));
  // dva snímky a konec → role zrcadlená
  await p.evaluate(async () => { for (let i = 0; i < 2; i++) { const c = mk(320, 240); c.getContext('2d').fillStyle = '#a63'; c.getContext('2d').fillRect(0, 0, 320, 240); S.dispo.shots.push({ id: uid(), src: c, P: Object.assign(DEF(), { film: 'G200' }), date: new Date(), roll: 'active' }); } });
  await p.evaluate(() => __qDispoEnd()); await p.waitForTimeout(800);
  const r = await p.evaluate(() => { const m = __msgs.filter(x => x.kind === 'store' && x.k === 'rolls').pop(); return { dispo: !!S.dispo, rolls: m ? m.v : null, rid: ROLLS[0] && ROLLS[0].id }; });
  ok('ukončení: role v zrcadle ' + JSON.stringify(r.rolls && r.rolls.map(x => [x.name, x.meta, x.film])), !r.dispo && r.rolls && r.rolls.some(x => x.id === r.rid && x.film === 'G200' && x.lock));
  // appka roli vyvolala → web roli odebere a snímky načte
  const n0 = await p.evaluate(() => S.photos.length);
  await p.evaluate(async rid => { const shots = ROLLS.find(x => x.id === rid).shots;
    const recs = shots.map(s => ({ id: s.id, kind: 'dispo', tags: ['jednorázovka', 'výlet', 'G200'], date: +s.date, P: s.P, blob: s.blob || null, roll: null }));
    for (const x of recs) if (!x.blob) x.blob = await new Promise(res => mk(320, 240).toBlob(res, 'image/jpeg', .9));
    await __qRollDone(rid, recs); }, r.rid);
  const v = await p.evaluate(rid => ({ left: ROLLS.some(x => x.id === rid), n: S.photos.length, tags: S.photos[0].tags, mir: (__msgs.filter(x => x.kind === 'store' && x.k === 'rolls').pop() || {}).v }), r.rid);
  ok('vyvolání: role pryč, +2 fotky ' + (v.n - n0) + ' ' + JSON.stringify(v.tags), !v.left && v.n - n0 === 2 && v.tags.includes('jednorázovka') && !(v.mir || []).some(x => x.id === r.rid));
  // arch uložený appkou
  await p.evaluate(async () => { const c = mk(2004, 498); c.getContext('2d').fillStyle = '#efeae0'; c.getContext('2d').fillRect(0, 0, 2004, 498); const bl = await new Promise(res => c.toBlob(res, 'image/jpeg', .9));
    const P = Object.assign(DEF(), { str: 0, grain: 0, hal: 0, bloom: 0, glow: 0, vig: 0 });
    await __qGalAdd({ id: 17660000000001, kind: 'arch', tags: ['arch', 'výběr'], date: Date.now(), P, blob: bl, depth: null, hl: null, raw: null, clip: null, csrc: null, cframe: null, dng: null, dngx: null, dirty: false }); });
  const a = await p.evaluate(() => { const x = S.photos.find(q => q.id === 17660000000001); return x && { film: x.film, kind: x.kind, w: x.src.width }; });
  ok('arch v paměti webu ' + JSON.stringify(a), a && a.film === 'ARCH' && a.kind === 'arch');
  ok('bez chyb JS ' + errs.join(' | '), !errs.length);
  console.log(out.join('\n')); console.log(out.filter(x => x.startsWith('OK')).length + '/' + out.length);
  await b.close();
})();
