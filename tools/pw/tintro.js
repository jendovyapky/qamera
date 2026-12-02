// Úvodní animace jen při prvním spuštění / po aktualizaci: node tintro.js → 1. načtení intro, 2. načtení bez intra
const { chromium } = require('playwright-core');
(async () => {
  const b = await chromium.launch({ channel: 'chrome', args: ['--use-gl=angle'] });
  const c = await b.newContext({ serviceWorkers: 'block', viewport: { width: 390, height: 844 }, hasTouch: true, isMobile: true });
  const p = await c.newPage(); const errs = []; p.on('pageerror', e => errs.push(String(e)));
  const run = async () => { await p.goto('http://localhost:8765/docs/preview/'); await p.waitForTimeout(700); return p.evaluate(() => !!document.querySelector('canvas.intro')); };
  const a = await run(), bb = await run();
  console.log('1. spuštění intro:', a, '| 2. spuštění intro:', bb, errs.length ? 'CHYBY ' + errs : 'bez chyb');
  await b.close();
})();
