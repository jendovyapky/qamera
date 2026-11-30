// Prostorové jevy negativu (nv 1) × spektrafilm: node tfx.js FILM src.png outprefix [pxum=8.5]
// → <out>_q0.png (nv 0 = dosavadní), <out>_q1.png (nv 1); zrno, bloom, glow a vinětace vypnuté
const { chromium } = require('playwright-core'); const fs = require('fs');
(async () => {
  const [film, src, out, um] = process.argv.slice(2);
  const b = await chromium.launch({ channel: 'chrome', args: ['--use-gl=angle'] });
  const p = await b.newPage({ serviceWorkers: 'block', viewport: { width: 1440, height: 900 } });
  const errs = []; p.on('pageerror', e => errs.push(e.message)); p.on('console', m => { if (m.type() === 'error') errs.push(m.text()); });
  await p.route('**/__f', r => r.fulfill({ body: fs.readFileSync(src), contentType: 'image/png' }));
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(4000);
  const res = await p.evaluate(async ([film, um]) => {
    const s = await decodeTo(await (await fetch('/__f')).blob(), 4096); s._sh = true; const o = {};
    for (const nv of [0, 1]) { const P = Object.assign(DEF(), { film, nv, grain: 0, bloom: 0, glow: 0, vig: 0 }); if (!util.e || util.e.dead) utilReset();
      utilRender(s, P, s.width, s.height, { seed: 7, pxum: um }); await new Promise(r => setTimeout(r, 1500));
      const t0 = performance.now(); const c = copyCanvas(utilRender(s, P, s.width, s.height, { seed: 7, pxum: um })); o['ms' + nv] = Math.round(performance.now() - t0);
      o['q' + nv] = c.toDataURL('image/png'); }
    return o; }, [film, +(um || 8.5)]);
  for (const k in res) if (k[0] === 'q') fs.writeFileSync(out + '_' + k + '.png', Buffer.from(res[k].split(',')[1], 'base64'));
  console.log('ms', res.ms0, res.ms1, 'chyby', errs); await b.close();
})();
