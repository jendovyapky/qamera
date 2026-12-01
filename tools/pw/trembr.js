// Recept REMBR přes skutečný shader: sondy (pleť, barvy, šedý klín) jako zdroj hledáčku z kamery appky (lineární světlo → rameno → sRGB)
// LOOK='{"exp":-.5,…}' node trembr.js out.json [FILM]   (bez LOOK = recept z appky)
const { chromium } = require('playwright-core'); const fs = require('fs');
const out = process.argv[2] || 'rembr.json', film = process.argv[3] || 'REMBR', looks = process.argv[4] ? JSON.parse(fs.readFileSync(process.argv[4], 'utf8')) : [process.env.LOOK ? JSON.parse(process.env.LOOK) : null];
(async () => {
  const b = await chromium.launch({ channel: 'chrome', args: ['--use-gl=angle'] });
  const c = await b.newContext({ serviceWorkers: 'block', viewport: { width: 390, height: 844 } });
  const p = await c.newPage(), errs = []; p.on('pageerror', e => errs.push(e.message));
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(3500);
  const r = await p.evaluate(async ([film, looks]) => {
    const PR = [[.45, .30, .22], [.20, .11, .07], [.40, .05, .05], [.50, .20, .04], [.55, .45, .05], [.08, .20, .05], [.05, .20, .30], [.04, .07, .35], [.25, .35, .55], [.20, .06, .30]];
    const cells = []; for (const ev of [-1.5, 0, 1.5]) for (const v of PR) cells.push(v.map(x => x * 2 ** ev));
    for (const e of [-4, -2, -1, 0, 1, 2, 4]) cells.push([1, 1, 1].map(() => .18 * 2 ** e));
    const S2 = l => { const x = Math.min(1, Math.max(0, l)); return x <= .0031308 ? x * 12.92 : 1.055 * x ** (1 / 2.4) - .055; };
    const sh = v => { const m = Math.max(...v); if (m <= .55) return v; const fm = .55 + .45 * (1 - Math.exp(-(m - .55) / .45)); return v.map(x => x * fm / m); };
    const N = cells.length, cw = 32, s = mk(cw * N, cw), g = s.getContext('2d');
    cells.forEach((v, i) => { const q = sh(v).map(x => Math.round(S2(x) * 255)); g.fillStyle = `rgb(${q})`; g.fillRect(i * cw, 0, cw, cw); });
    s._sh = 1;
    const t0 = performance.now(); while (!(LUTL && LUTL[FILM[film].base || film]) && performance.now() - t0 < 4000) await new Promise(r => setTimeout(r, 100));
    const L0 = FILM[film].look, res = [];
    for (const look of looks) { FILM[film].look = look || L0;
      const P = DEF(); P.film = film; P.grain = 0; P.hal = 0; P.bloom = 0; P.glow = 0; P.vig = 0;
      const cv = utilRender(s, P, cw * N, cw, { static: true }); const g2 = mk(cw * N, cw).getContext('2d'); g2.drawImage(cv, 0, 0);
      const d = g2.getImageData(0, 0, cw * N, cw).data; res.push(cells.map((_, i) => { const o = (16 * cw * N + i * cw + 16) * 4; return [d[o], d[o + 1], d[o + 2]]; })); }
    return res;
  }, [film, looks]);
  fs.writeFileSync(out, JSON.stringify(r)); console.log('ok', r.length, errs.length ? errs : '');
  await b.close();
})();
