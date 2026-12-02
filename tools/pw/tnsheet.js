// Výběr filmu počítá appka (QNATIVE.nsheet + qstore): web posílá jen {fq} a zrcadlí nastavení (store).  node tnsheet.js
const { chromium } = require('playwright-core');
(async () => {
  const b = await chromium.launch({ channel: 'chrome' });
  const c = await b.newContext({ serviceWorkers: 'block', viewport: { width: 390, height: 844 }, hasTouch: true, isMobile: true });
  const p = await c.newPage(), errs = []; p.on('pageerror', e => errs.push(e.message));
  await p.addInitScript(() => { window.QNATIVE = { ncui: 1, qstore: 1, nsheet: 1 }; window.__m = [];
    window.webkit = { messageHandlers: { qamera: { postMessage: m => { window.__m.push(JSON.parse(JSON.stringify(m))); if (m.kind === 'ncui' && m.s && m.s.v) setTimeout(() => window.__qNc && __qNc('shown'), 0); } } } }; });
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(4000);
  const ok = [], bad = [], chk = (n, v) => (v ? ok : bad).push(n);
  chk('nastavení při startu', await p.evaluate(() => __m.some(m => m.kind === 'store' && m.all)));
  await p.evaluate(() => { __m.length = 0; __qNc('sheet', 'film'); }); await p.waitForTimeout(400);
  const st = await p.evaluate(() => { const s = __m.filter(m => m.kind === 'ncui' && m.s && m.s.v).pop(); return s && s.s; });
  chk('fq místo fs', st && st.fq && !st.fs && st.fq.film === await p.evaluate(() => S.film));
  await p.evaluate(() => { __m.length = 0; __qNc('fav'); }); await p.waitForTimeout(200);
  chk('oblíbený → store fav', await p.evaluate(() => __m.some(m => m.kind === 'store' && m.k === 'fav')));
  await p.evaluate(() => { __m.length = 0; __qNc('tune', 'grain', 120); }); await p.waitForTimeout(200);
  chk('nastavení filmu → store camSet', await p.evaluate(() => __m.some(m => m.kind === 'store' && m.k === 'camSet' && m.v[S.film] && Math.abs(m.v[S.film].grain - 1.2) < 1e-9)));
  await p.evaluate(() => { __m.length = 0; __qNc('fsWeb', 'X'); }); await p.waitForTimeout(400);
  const st2 = await p.evaluate(() => { const s = __m.filter(m => m.kind === 'ncui' && m.s && m.s.v).pop(); return s && s.s; });
  chk('Swift neumí → fs z webu', st2 && st2.fs && !st2.fq && st2.fs.rows.length === 9);
  console.log('OK', ok.length, ok.join(' · ')); console.log('CHYBY', bad.length, bad.join(' · ')); console.log('js', errs);
  await b.close();
})();
