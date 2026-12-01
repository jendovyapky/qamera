// ukázka nativního editoru: web dodá hodnoty shaderu (__qDemoUni) a přijme úpravy (__qDemoSave).  node tdemo.js
const { chromium } = require('playwright-core');
(async () => {
  const b = await chromium.launch({ channel: 'chrome', args: ['--use-gl=angle'] });
  const c = await b.newContext({ serviceWorkers: 'block', viewport: { width: 390, height: 844 } });
  const p = await c.newPage(), errs = []; p.on('pageerror', e => errs.push(e.message));
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(3500);
  const r = await p.evaluate(async () => {
    const s = mk(800, 600); const g = s.getContext('2d'); g.fillStyle = '#c84'; g.fillRect(0, 0, 800, 600); g.fillStyle = '#fff'; g.fillRect(300, 200, 80, 80);
    const ph = addPhoto(s, DEF(), 'kamera', ['kamera'], true, uid()); ph.blob = { __n: 'x-blob.jpg' };
    const msgs = []; window.webkit = { messageHandlers: { qamera: { postMessage: m => msgs.push(JSON.parse(JSON.stringify(m))) } } };
    nativeDemo(ph);
    const m = msgs.find(x => x.kind === 'demo');
    const t0 = performance.now(); while (!(LUTL && LUTL.P400) && performance.now() - t0 < 4000) await new Promise(r => setTimeout(r, 100));
    const P = JSON.parse(JSON.stringify(ph.P)); P.exp = .5; P.film = 'C200';
    const u = JSON.parse(__qDemoUni(JSON.stringify(P), 1200, 1600));
    const t1 = performance.now(); for (let i = 0; i < 20; i++) __qDemoUni(JSON.stringify(P), 1200, 1600); const ms = (performance.now() - t1) / 20;
    __qDemoSave(JSON.stringify(P));
    return { msg: m && [m.file, m.films.length, m.films[0], m.w, m.h], n: Object.keys(u.u).length, exp: u.u.uExp, lut: u.lut, curve: !!u.curve, ms: ms.toFixed(1), saved: [ph.P.film, ph.P.exp, ph.film] };
  });
  console.log(JSON.stringify(r), errs.length ? errs : 'chyby žádné'); await b.close();
})();
