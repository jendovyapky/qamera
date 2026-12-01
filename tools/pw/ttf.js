// Tone fusion v editoru: stejná fotka 0 / 15 / 30 %, čas výpočtu mapy. node ttf.js foto.jpg out.jpg
const { chromium } = require('playwright-core'); const fs = require('fs');
(async () => {
  const b = await chromium.launch({ channel: 'chrome', args: ['--use-gl=angle'] });
  const p = await b.newPage({ serviceWorkers: 'block', viewport: { width: 1200, height: 900 } }); const errs = [];
  p.on('pageerror', e => errs.push(e.message));
  await p.route('**/__test.jpg', r => r.fulfill({ body: fs.readFileSync(process.argv[2]), contentType: 'image/jpeg' }));
  await p.goto('http://localhost:8765/docs/preview/'); await p.waitForTimeout(3000);
  const r = await p.evaluate(async () => {
    const im = new Image(); im.src = '/__test.jpg'; await im.decode(); const k = 1400 / Math.max(im.width, im.height), src = mk(Math.round(im.width * k), Math.round(im.height * k)); src.getContext('2d').drawImage(im, 0, 0, src.width, src.height);
    await new Promise(r => setTimeout(r, 1500)); const t0 = performance.now(); tfMap(src); const ms = performance.now() - t0;
    const out = mk(src.width * 3 + 20, src.height), g = out.getContext('2d');
    for (const [i, tf] of [[0, 0], [1, .15], [2, .3]].entries ? [[0, 0], [1, .15], [2, .3]] : []) { const P = Object.assign(DEF(), { tf }); const c = utilRender(src, P, src.width, src.height); g.drawImage(c, i * (src.width + 10), 0); g.fillStyle = '#000'; g.fillRect(i * (src.width + 10), 0, 190, 44); g.fillStyle = '#fc3'; g.font = 'bold 30px sans-serif'; g.fillText(tf ? 'FUSION ' + Math.round(tf * 100) + ' %' : 'TEĎ', i * (src.width + 10) + 10, 32); }
    return { ms: Math.round(ms), img: out.toDataURL('image/jpeg', .88) }; });
  fs.writeFileSync(process.argv[3], Buffer.from(r.img.split(',')[1], 'base64')); console.log('mapa ms', r.ms, 'chyby', errs); await b.close();
})();
