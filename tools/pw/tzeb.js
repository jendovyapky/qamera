// zebra: VYP → SENZOR → FILM, webový render i hodnota uZeb do Metalu
const { chromium } = require('playwright-core');
(async () => {
  const b = await chromium.launch({ channel: 'chrome', args: ['--use-gl=angle'] });
  const c = await b.newContext({ viewport: { width: 390, height: 844 }, serviceWorkers: 'block' });
  const p = await c.newPage(); const errs = [];
  p.on('pageerror', e => errs.push(e.message)); p.on('console', m => { if (m.type() === 'error' && !/404/.test(m.text())) errs.push(m.text()); });
  await p.goto('http://localhost:8765/docs/preview/'); await p.waitForTimeout(4000);
  await p.mouse.click(195, 400); await p.waitForTimeout(800);
  const out = [];
  for (let i = 0; i < 3; i++) {
    await p.evaluate(() => document.querySelector('#tMeter').click()); await p.waitForTimeout(600);
    out.push(await p.evaluate(() => [S.zebra, document.querySelector('#tMeter em').textContent, document.querySelector('#qBadges') ? document.querySelector('#qBadges').textContent : '']));
    await p.screenshot({ path: `zeb${i}.png` });
  }
  console.log(JSON.stringify(out)); console.log('chyby', errs); await b.close();
})();
