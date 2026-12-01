// Sklo v Bokehu (kruh / Helios / anamorf) na syntetické noční scéně: node tlens2.js out
// → out_<sklo>.png; pozadí s bodovými světly daleko, postava blízko
const { chromium } = require('playwright-core'); const fs = require('fs');
(async () => {
  const out = process.argv[2] || 'lens';
  const b = await chromium.launch({ channel: 'chrome', args: ['--use-gl=angle'] });
  const p = await b.newPage({ serviceWorkers: 'block', viewport: { width: 1440, height: 900 } });
  const errs = []; p.on('pageerror', e => errs.push(e.message)); p.on('console', m => { if (m.type() === 'error') errs.push(m.text()); });
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(4000);
  const res = await p.evaluate(async ([MAP, LEAF, BV, F]) => {
    const W = 1600, H = 1200, s = mk(W, H), x = s.getContext('2d'), dm = mk(W, H), y = dm.getContext('2d');
    const g = x.createLinearGradient(0, 0, 0, H); g.addColorStop(0, '#0b1020'); g.addColorStop(1, '#1a1410'); x.fillStyle = g; x.fillRect(0, 0, W, H);
    y.fillStyle = '#333'; y.fillRect(0, 0, W, H);
    let r = 7; const rnd = () => (r = (r * 16807) % 2147483647) / 2147483647;
    if (LEAF) { /* listí ve stínu se slunečními skulinami (jako Helios reference) */ x.fillStyle = '#16240f'; x.fillRect(0, 0, W, H);
      for (let i = 0; i < 2500; i++) { const px = rnd() * W, py = rnd() * H * .85, rr = 6 + rnd() * 26; x.fillStyle = `hsl(${85 + rnd() * 30},${40 + rnd() * 30}%,${8 + rnd() * 14}%)`; x.beginPath(); x.ellipse(px, py, rr, rr * .6, rnd() * 3, 0, 7); x.fill(); }
      for (let i = 0; i < 260; i++) { const px = rnd() * W, py = rnd() * H * .8, rr = 1.5 + rnd() * 5; x.fillStyle = rnd() < .7 ? '#e9f28a' : '#fffbe0'; x.beginPath(); x.arc(px, py, rr, 0, 7); x.fill(); }
      const gg = x.createLinearGradient(0, H * .82, 0, H); gg.addColorStop(0, '#2a2416'); gg.addColorStop(1, '#3a3020'); x.fillStyle = gg; x.fillRect(0, H * .82, W, H * .18);
      const gd = y.createLinearGradient(0, H * .82, 0, H); gd.addColorStop(0, '#333'); gd.addColorStop(1, '#bbb'); y.fillStyle = gd; y.fillRect(0, H * .82, W, H * .18); }
    else for (let i = 0; i < 160; i++) { const px = rnd() * W, py = rnd() * H * .8, c = ['#fff3d0', '#ffd27a', '#bfe0ff', '#ff9a5a'][i % 4]; x.fillStyle = c; x.beginPath(); x.arc(px, py, 2 + rnd() * 3, 0, 7); x.fill(); }
    if (!LEAF) { x.fillStyle = '#ffffff'; x.fillRect(1180, 260, 60, 14); } // široká lampa
    x.fillStyle = LEAF ? '#a08a6a' : '#6b5a4c'; x.beginPath(); x.ellipse(800, 760, 190, 330, 0, 0, 7); x.fill(); x.fillStyle = '#8a7462'; x.beginPath(); x.arc(800, 420, 110, 0, 7); x.fill();
    y.fillStyle = '#f0f0f0'; y.beginPath(); y.ellipse(800, 760, 190, 330, 0, 0, 7); y.fill(); y.beginPath(); y.arc(800, 420, 110, 0, 7); y.fill();
    const o = {};
    for (const [k, lens] of (MAP ? [['map','']] : [['kruh', ''], ['helios', 'helios'], ['ana', 'ana']])) {
      const P = Object.assign(DEF(), { film: 'P400', grain: 0, vig: 0, depth: { mode: k === 'map' ? 'map' : 'bokeh', amt: 1, focus: .94, bv: BV, f: F } }); if (lens) P.depth.lens = lens;
      if (!util.e || util.e.dead) utilReset();
      utilRender(s, P, W, H, { seed: 7, depth: dm }); await new Promise(r => setTimeout(r, 1200));
      o[k] = copyCanvas(utilRender(s, P, W, H, { seed: 7, depth: dm })).toDataURL('image/png'); }
    return o; }, [!!process.env.MAP, !!process.env.LEAF, +(process.env.BV || 2), +(process.env.F || 2)]);
  for (const k in res) fs.writeFileSync(out + '_' + k + '.png', Buffer.from(res[k].split(',')[1], 'base64'));
  console.log('chyby', errs); await b.close();
})();
