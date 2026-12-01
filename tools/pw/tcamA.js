// Foťák A (0.18.66): node tcamA.js out → out_{foto,pop,pk,dlouha,klip,rec,half,double,film,ev}.png + kontrola chyb
// KLIP / RAW přes podvržené QNATIVE (bez appky). Vždy serviceWorkers: 'block'.
const { chromium } = require('playwright-core');
(async () => {
  const out = process.argv[2] || 'camA';
  const b = await chromium.launch({ channel: 'chrome', args: ['--use-gl=angle'] });
  const errs = [];
  const run = async (nat, shots) => {
    const p = await b.newPage({ serviceWorkers: 'block', viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, hasTouch: true, isMobile: true });
    p.on('pageerror', e => errs.push(String(e))); p.on('console', m => { if (m.type() === 'error') errs.push(m.text()); });
    if (nat) await p.addInitScript(() => { window.QNATIVE = { raw: 1, clip: 1 }; window.webkit = { messageHandlers: { qamera: { postMessage() {} } } }; });
    await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(4500);
    await p.evaluate(() => document.querySelectorAll('#intro, .intro').forEach(e => e.remove()));
    await p.waitForTimeout(500);
    for (const [name, fn, wait] of shots) { if (fn) await p.evaluate(fn); await p.waitForTimeout(wait || 700); await p.evaluate(() => document.querySelectorAll('.toast,#toast').forEach(e => e.style.display = 'none')); await p.screenshot({ path: `${out}_${name}.png` }); }
    const info = await p.evaluate(() => ({ mode: camMode(), ty: getComputedStyle(document.documentElement).getPropertyValue('--ty'), strip: document.querySelector('#ctxA').textContent, vf: [document.querySelector('#vf').offsetWidth, document.querySelector('#vf').offsetHeight] }));
    console.log(nat ? 'nat' : 'web', JSON.stringify(info));
    await p.close();
  };
  await run(false, [
    ['foto', null],
    ['pop', () => document.querySelector('#toolsBtn').click()],
    ['pk', () => { document.querySelector('#toolsBtn').click(); document.querySelector('[data-pk="fmt"]').click(); }],
    ['dlouha', () => { pkClose(); setMode('DLOUHÁ'); }],
    ['half', () => setMode('HALF')],
    ['double', () => setMode('DOUBLE')],
    ['ev', () => { setMode('FOTO'); document.querySelector('#pEv').click(); }],
    ['film', () => { evOpen(false); openFilmSheet(); }, 900],
  ]);
  await run(true, [
    ['nfoto', null],
    ['klip', () => setMode('KLIP')],
    ['rec', () => { S.busy = 'clip'; NCLIP.wait = { id: 1, t0: performance.now() - 7400, len: 60 }; drawShutter(7.4 / 60); }, 900],
    ['long2', () => { S.busy = null; NCLIP.wait = null; setMode('DLOUHÁ'); drawShutter(); }],
  ]);
  console.log(errs.length ? 'CHYBY:\n' + errs.join('\n') : 'bez chyb');
  await b.close();
})();
