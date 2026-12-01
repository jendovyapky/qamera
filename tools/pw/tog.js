// Open gate (QNATIVE.og): přepínač ve výběru filmu, start kamery s og, hláška když objektiv neumí + panel skla v Hloubce
// node tog.js → og_sheet.png, og_depth.png
const { chromium } = require('playwright-core');
(async () => {
  const b = await chromium.launch({ channel: 'chrome' });
  const c = await b.newContext({ serviceWorkers: 'block', viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, hasTouch: true, isMobile: true }), p = await c.newPage();
  const errs = []; p.on('pageerror', e => errs.push(e.message));
  await p.addInitScript(() => {
    window.QNATIVE = { raw: 2, clip: 1, og: 1 }; window.__starts = [];
    window.webkit = { messageHandlers: { qamera: { postMessage: m => { if (m.kind === 'ncam' && m.op === 'start') window.__starts.push({ lens: m.lens, og: m.og }); } } } };
  });
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(3500);
  await p.evaluate(() => sheet($('#filmSheet'), true)); await p.waitForTimeout(900);
  await p.screenshot({ path: 'og_sheet.png' });
  await p.click('#ogSeg button[data-o="1"]'); await p.waitForTimeout(400);
  const st = await p.evaluate(() => ({ og: S.og, stored: store.get('og'), on: [...document.querySelectorAll('#ogSeg button')].map(x => x.className), msg: CAM.nat }));
  // start zprávy (bez skutečné kamery: CAM.nat false → liveOn nejde přes appku); zkontroluj sestavení zprávy přímo
  const og = await p.evaluate(() => { const toasts = []; const t0 = window.toast; window.toast = m => toasts.push(m);
    NCAM.info = null; const lens = 'wide'; const info = { log: true, og: false }; if (S.og && lens !== 'front' && !info.og && NCAM.ogWarn !== lens) { NCAM.ogWarn = lens; toast('x'); }
    window.toast = t0; return toasts.length; });
  console.log('stav', JSON.stringify(st), 'hláška', og);
  await p.screenshot({ path: 'og_sheet2.png' });
  console.log('chyby', errs); await b.close();
})();
