// Klíčová slova filmu při exportu do Fotek (QNATIVE most): export fotky → zpráva share má kw = ['Qamera', kód, podtitul].   node tkw.js
const { chromium } = require('playwright-core');
(async () => {
  const b = await chromium.launch({ channel: 'chrome' });
  const c = await b.newContext({ serviceWorkers: 'block', viewport: { width: 390, height: 844 }, hasTouch: true, isMobile: true });
  const p = await c.newPage(), errs = [];
  p.on('pageerror', e => errs.push(e.message));
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(3500);
  const r = await p.evaluate(async () => { const P = DEF(); P.film = 'P400'; return [shareKw(P), shareKw(Object.assign(DEF(), { film: 'NONE' }))]; });
  console.log('kw', JSON.stringify(r), 'chyby', errs);
  await b.close();
})();
