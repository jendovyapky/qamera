// Doba renderu shaderu (hledáček 1080×1440): staré × nové zrno a negativ
const { chromium } = require('playwright-core');
(async () => {
  const b = await chromium.launch({ channel: 'chrome', args: ['--use-gl=angle'] });
  const p = await b.newPage({ serviceWorkers: 'block', viewport: { width: 1440, height: 900 } });
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(3500);
  console.log(await p.evaluate(async () => { const s = mk(1080, 1440), g = s.getContext('2d'); for (let i = 0; i < 400; i++) { g.fillStyle = `hsl(${i * 37 % 360},60%,${20 + i % 60}%)`; g.fillRect(Math.random() * 1080, Math.random() * 1440, 80, 80); } s._sh = true;
    const out = {}; if (!util.e || util.e.dead) utilReset();
    for (const [k, grv, nv] of [['stare', 3, 0], ['nove', 4, 1], ['stare2', 3, 0], ['nove2', 4, 1]]) { const P = Object.assign(DEF(), { film: 'P400', grv, nv }); utilRender(s, P, 1080, 1440, { time: 1 }); await new Promise(r => setTimeout(r, 800));
      const gl = util.e.gl, px = new Uint8Array(4), t0 = performance.now(); for (let i = 0; i < 20; i++) { util.e.render(P, { time: i }); gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, px); } out[k] = ((performance.now() - t0) / 20).toFixed(1) + ' ms'; }
    return out; }));
  await b.close();
})();
