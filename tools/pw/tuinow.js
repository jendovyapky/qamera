// Současné UI pro návrh redesignu: node tuinow.js out → out_{kamera,kamera-sbalena,film,editor,editor-adv,editor-fx,galerie}.png
const { chromium } = require('playwright-core');
(async () => {
  const out = process.argv[2] || 'ui';
  const b = await chromium.launch({ channel: 'chrome', args: ['--use-gl=angle'] });
  const p = await b.newPage({ serviceWorkers: 'block', viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, hasTouch: true, isMobile: true });
  await p.addInitScript(() => { try { localStorage.setItem('qamera:ctlHidden', 'false'); } catch {} });
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(4500);
  await p.evaluate(() => { document.querySelectorAll('#intro, .intro').forEach(e => e.remove()); if (S.collapsed) setCollapsed(false, true); });
  await p.waitForTimeout(600); await p.screenshot({ path: out + '_kamera.png' });
  await p.evaluate(() => setCollapsed(true, true)); await p.waitForTimeout(400); await p.screenshot({ path: out + '_kamera-sbalena.png' });
  await p.evaluate(() => openFilmSheet()); await p.waitForTimeout(700); await p.screenshot({ path: out + '_film.png' });
  await p.evaluate(() => { closeSheets(); openEditor(S.photos[0]); }); await p.waitForTimeout(1500); await p.screenshot({ path: out + '_editor.png' });
  await p.evaluate(() => setTab('adj', true)); await p.waitForTimeout(600); await p.screenshot({ path: out + '_editor-upravy.png' });
  await p.evaluate(() => setTab('fx', true)); await p.waitForTimeout(600); await p.screenshot({ path: out + '_editor-fx.png' });
  await p.evaluate(() => { toggleAdv(); }); await p.waitForTimeout(800); await p.screenshot({ path: out + '_editor-adv.png' });
  await p.evaluate(() => go('gallery')); await p.waitForTimeout(1200); await p.screenshot({ path: out + '_galerie.png' });
  await b.close();
})();
