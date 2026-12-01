// křížky na zapnutých efektech: node tfxx.js out
const { chromium } = require('playwright-core');
(async () => {
  const out = process.argv[2] || 'fxx';
  const b = await chromium.launch({ channel: 'chrome', args: ['--use-gl=angle'] });
  const p = await b.newPage({ serviceWorkers: 'block', viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, hasTouch: true, isMobile: true });
  const errs = []; p.on('pageerror', e => errs.push(String(e)));
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(4500);
  await p.evaluate(() => document.querySelectorAll('#intro, .intro').forEach(e => e.remove()));
  await p.evaluate(() => { openEditor(S.photos[0]); });
  await p.waitForTimeout(1500);
  await p.evaluate(() => { S.P.style = { type: 'dither', size: 3 }; setTab('fx', true); });
  await p.waitForTimeout(1200); await p.screenshot({ path: out + '_on.png' });
  const r = await p.evaluate(() => [...document.querySelectorAll('.fx-x')].map(x => x.dataset.rm));
  await p.evaluate(() => document.querySelector('.fx-x[data-rm="dither"]').click()); await p.waitForTimeout(900);
  await p.screenshot({ path: out + '_off.png' });
  console.log(JSON.stringify({ xs: r, after: await p.evaluate(() => [S.P.style, !!S.P.frame, S.fxOpen]), errs }));
  await b.close();
})();
