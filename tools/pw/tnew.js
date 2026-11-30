// Fotka přes Qameru: dosavadní (grv 3, nv 0) × nové zrno + negativ (grv 4, nv 1), výchozí nastavení filmu → <out>_old.png, <out>_new.png
// node tnew.js FILM dev.png out
const { chromium } = require('playwright-core'); const fs = require('fs');
(async () => {
  const [film, src, out] = process.argv.slice(2);
  const b = await chromium.launch({ channel: 'chrome', args: ['--use-gl=angle'] });
  const p = await b.newPage({ serviceWorkers: 'block', viewport: { width: 1440, height: 900 } });
  const errs = []; p.on('pageerror', e => errs.push(e.message));
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(3500);
  await p.evaluate(() => { const i = document.createElement('input'); i.type = 'file'; i.id = '__f'; document.body.appendChild(i); });
  await p.setInputFiles('#__f', src);
  const res = await p.evaluate(async film => {
    const s = await decodeTo(document.getElementById('__f').files[0], 4096); s._sh = true; const o = {};
    for (const [k, grv, nv] of [['old', 3, 0], ['new', 4, 1]]) { const P = Object.assign(DEF(), { film, grv, nv }); if (!util.e || util.e.dead) utilReset();
      utilRender(s, P, s.width, s.height, { seed: 7 }); await new Promise(r => setTimeout(r, 1500));
      o[k] = copyCanvas(utilRender(s, P, s.width, s.height, { seed: 7 })).toDataURL('image/png'); }
    return o; }, film);
  for (const k in res) fs.writeFileSync(out + '_' + k + '.png', Buffer.from(res[k].split(',')[1], 'base64'));
  console.log('chyby', errs); await b.close();
})();
