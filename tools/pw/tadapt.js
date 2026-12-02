// Nastavení podle režimu (0.18.100): node tadapt.js → co je vidět v Pomůckách a ve výběru filmu v každém režimu
const { chromium } = require('playwright-core');
(async () => { const b = await chromium.launch({ channel: 'chrome' }); const p = await b.newPage({ serviceWorkers: 'block', viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true });
  const errs = []; p.on('pageerror', e => errs.push(String(e)));
  await p.addInitScript(() => { window.QNATIVE = { raw: 2, clip: 1, og: 1, store: 1 }; window.webkit = { messageHandlers: { qamera: { postMessage() {} } } }; });
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(4000);
  const st = () => p.evaluate(() => { const v = s => { const e = document.querySelector(s); return e && !e.hidden ? 1 : 0; }; return { mode: camMode(), path: capPath(), klip: v('#tMic'), raw: v('#tRawMp'), fmtPop: v('#popFmt'), fmtH: document.querySelector('#popFmtH').textContent, fmtRow: v('#fmtRow'), og: v('#ogRow') }; });
  const steps = [['FOTO', () => { S.nraw = false; setMode('FOTO'); }], ['FOTO+RAW', () => { S.nraw = true; modeKey = ''; updModes(); }], ['KLIP', () => setMode('KLIP')], ['DOUBLE', () => setMode('DOUBLE')], ['HALF', () => setMode('HALF')], ['DLOUHÁ', () => setMode('DLOUHÁ')], ['FOTO og', () => { setMode('FOTO'); S.og = true; adaptUi(); }]];
  for (const [n, f] of steps) { await p.evaluate(f); await p.waitForTimeout(300); console.log(n.padEnd(9), JSON.stringify(await st())); }
  console.log(errs.length ? 'CHYBY ' + errs.join('\n') : 'bez chyb'); await b.close(); })();
