// Hledání podle barvy: webové ciOf / autoTol / colScore / colMatches / colName na náhodných obrázcích; s GEN=1 zapíše ios/Tests/colcases.json pro CI (ColorSearch.swift)
const { chromium } = require('playwright-core'); const fs = require('fs');
(async () => {
  const b = await chromium.launch({ channel: 'chrome' });
  const c = await b.newContext({ serviceWorkers: 'block', viewport: { width: 390, height: 844 } }), p = await c.newPage();
  const errs = []; p.on('pageerror', e => errs.push(e.message));
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(2500);
  const out = await p.evaluate(() => {
    let seed = 7; const rnd = () => (seed = (seed * 1103515245 + 12345) % 2147483648) / 2147483648;
    const imgs = [];
    for (let k = 0; k < 14; k++) { const N = 48 * 12, d = []; // každý obrázek má převládající barvu + šum + neutrální kusy
      const h0 = rnd() * 360, s0 = .2 + rnd() * .8, v0 = .15 + rnd() * .85;
      for (let i = 0; i < N; i++) { let r, g, bb; const q = rnd();
        if (q < .25) { const v = rnd(); r = g = bb = v; } else if (q < .3) { r = rnd(); g = rnd(); bb = rnd(); }
        else { const h = (h0 + (rnd() - .5) * 40 + 360) % 360, s = Math.min(1, s0 * (.7 + rnd() * .6)), v = Math.min(1, v0 * (.7 + rnd() * .6)), f = n => { const kk = (n + h / 60) % 6; return v - v * s * Math.max(0, Math.min(kk, 4 - kk, 1)); }; r = f(5); g = f(3); bb = f(1); }
        d.push(Math.round(r * 255), Math.round(g * 255), Math.round(bb * 255), 255); }
      imgs.push(d); }
    const cis = imgs.map(d => ciOf(new Uint8ClampedArray(d)));
    const ps = cis.map((ci, i) => ({ id: i, _ci: ci }));
    const Cs = [{ h: 60, s: .75 }, { h: 5, s: .9 }, { h: 120, s: .5 }, { h: 210, s: .3 }, { h: 300, s: 1 }, { h: 35, s: .15 }, { h: 359, s: .6 }, { h: 185, s: .8 }, { n: 0 }, { n: 1 }, { n: 2 }];
    const mt = Cs.map(C => ({ C, tol: C.n == null ? autoTol(C) : null, name: colName(C), order: colMatches(ps, C).map(x => x.id), sub: colMatches(ps.slice(0, 4), C).map(x => x.id) }));
    return { imgs, cis: cis.map(c => ({ hb: [...c.hb], sb: [...c.sb], nb: c.nb })), mt };
  });
  console.log('obrázků', out.imgs.length, 'barev', out.mt.length, out.mt.map(m => m.name + ':' + m.order.length).join(' '), errs.length ? 'chyby ' + errs.join(' | ') : '');
  if (process.env.GEN) { fs.writeFileSync(__dirname + '/../../ios/Tests/colcases.json', JSON.stringify(out)); console.log('colcases.json zapsán'); }
  await b.close();
})();
