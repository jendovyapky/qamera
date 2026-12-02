// Vycentrování ve foťáku: node tcenter.js out → změří střed ikon / textu proti středu tlačítka (px) + screenshot
// (horní lišta hledáčku vč. slunce, objektivy 0,5–8×, pilulka EV). Vždy serviceWorkers: 'block'.
const { chromium } = require('playwright-core');
(async () => {
  const out = process.argv[2] || 'cen';
  const b = await chromium.launch({ channel: 'chrome', args: ['--use-gl=angle'] });
  const p = await b.newPage({ serviceWorkers: 'block', viewport: { width: 390, height: 844 }, deviceScaleFactor: 3, hasTouch: true, isMobile: true, timezoneId: 'Europe/Prague' });
  if (process.env.T) await p.clock.install({ time: new Date(process.env.T) });
  const errs = []; p.on('pageerror', e => errs.push(String(e)));
  await p.addInitScript(() => { window.QNATIVE = { raw: 1, clip: 1, tele: 4, teleCrop: 1 }; window.webkit = { messageHandlers: { qamera: { postMessage() {} } } }; });
  await p.goto('http://localhost:8765/docs/preview/#nahled'); if (process.env.T) await p.clock.runFor(6000); await p.waitForTimeout(4500);
  await p.evaluate(() => document.querySelectorAll('#intro, .intro').forEach(e => e.remove()));
  await p.evaluate(() => { try { QNATIVE.tele = 4; buildZoom && buildZoom(); } catch {} try { S.timer = 3; S.zebra = 1; updPop && updPop(); } catch {} });
  await p.waitForTimeout(800);
  const r = await p.evaluate(() => {
    const res = [];
    const box = e => e.getBoundingClientRect();
    // vizuální obal obsahu: svg podle bboxu kreslených prvků, text podle Range
    const inkOf = el => {
      const svg = el.querySelector('svg');
      if (svg) { const rr = [...svg.querySelectorAll('rect,path,circle,polygon,line')].map(box).filter(q => q.width > 0 && q.height > 0);
        if (rr.length) return { l: Math.min(...rr.map(q => q.left)), r: Math.max(...rr.map(q => q.right)), t: Math.min(...rr.map(q => q.top)), b: Math.max(...rr.map(q => q.bottom)) }; }
      const rg = document.createRange(); rg.selectNodeContents(el); const q = rg.getBoundingClientRect(); return { l: q.left, r: q.right, t: q.top, b: q.bottom };
    };
    const add = (name, el) => { if (!el || !el.offsetParent) return; const a = box(el), k = inkOf(el);
      res.push({ name, dx: +(((k.l + k.r) / 2) - (a.left + a.width / 2)).toFixed(2), dy: +(((k.t + k.b) / 2) - (a.top + a.height / 2)).toFixed(2), w: Math.round(a.width), h: Math.round(a.height) }); };
    document.querySelectorAll('.vtools .ib, .vtools button').forEach((e, i) => add('lišta ' + (e.id || i), e));
    document.querySelectorAll('#zoomGrp button, #zoomGrp .z').forEach((e, i) => add('zoom ' + e.textContent.trim(), e));
    add('EV', document.querySelector('#pEv'));
    document.querySelectorAll('#qBadges span').forEach((e, i) => add('odznak ' + e.textContent, e));
    const g = document.querySelector('#zoomGrp'), vf = document.querySelector('#vf');
    if (g && vf) { const a = box(g), v = box(vf), ev = box(document.querySelector('#pEv')); res.push({ name: 'skupina zoom: střed − střed hledáčku', dx: +((a.left + a.width / 2) - (v.left + v.width / 2)).toFixed(2), dy: +((a.top + a.height / 2) - (ev.top + ev.height / 2)).toFixed(2) }); }
    return res;
  });
  const rects = await p.evaluate(() => [...document.querySelectorAll('.vtools .ib, #sunCard.on, #zoomGrp button, #pEv, #qBadges span')].filter(e => e.offsetParent).map(e => { const q = e.getBoundingClientRect(); return { n: e.id || e.textContent.trim(), x: q.left, y: q.top, w: q.width, h: q.height }; }));
  require('fs').writeFileSync(out + '_rects.json', JSON.stringify(rects));
  await p.screenshot({ path: out + '_full.png' });
  for (const x of r) console.log(x.name.padEnd(34), 'dx', String(x.dx).padStart(6), 'dy', String(x.dy).padStart(6), x.w ? `${x.w}×${x.h}` : '');
  await p.screenshot({ path: out + '_top.png', clip: { x: 0, y: 0, width: 390, height: 170 } });
  const vb = await p.evaluate(() => { const v = document.querySelector('#vf').getBoundingClientRect(); return { y: v.bottom - 90 }; });
  await p.screenshot({ path: out + '_bot.png', clip: { x: 0, y: vb.y, width: 390, height: 100 } });
  console.log(errs.length ? 'CHYBY ' + errs.join('\n') : 'bez chyb');
  await b.close();
})();
