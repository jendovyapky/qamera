// Bokeh / hloubková Halation na Honzově fotce: node thz.js dir name map out  (mapa dir/<name>_<map>.png, fotka dir/<name>_src.jpg)
// varianty: ostření na lampu, na postavu (bv 3, f/1,4), hloubková Halation 100
const { chromium } = require('playwright-core'); const fs = require('fs');
(async () => {
  const [dir, name, map, out] = process.argv.slice(2);
  const b = await chromium.launch({ channel: 'chrome', args: ['--use-gl=angle'] });
  const p = await b.newPage({ serviceWorkers: 'block', viewport: { width: 1440, height: 900 } });
  const errs = []; p.on('pageerror', e => errs.push(e.message)); p.on('console', m => { if (m.type() === 'error' && !/Failed to load resource/.test(m.text())) errs.push(m.text()); });
  await p.route('**/__f/*', r => { const f = decodeURIComponent(r.request().url().split('/__f/')[1]); r.fulfill({ body: fs.readFileSync(dir + '/' + f), contentType: f.endsWith('.png') ? 'image/png' : 'image/jpeg' }); });
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(4000);
  if (process.env.GUIDE) await p.evaluate(() => { window.QTEST_REFINE = (d, s) => { const c = mk(d.width, d.height); c.getContext('2d').drawImage(s, 0, 0, d.width, d.height); const o = mk(d.width, d.height); o.getContext('2d').drawImage(d, 0, 0); const t0 = performance.now(); guideDepth(o, c); console.log('guide ms', performance.now() - t0); return o; }; });
  const res = await p.evaluate(async ([name, map]) => {
    const ld = async u => { const im = new Image(); im.src = u; await im.decode(); const c = mk(im.naturalWidth, im.naturalHeight); c.getContext('2d').drawImage(im, 0, 0); return c; };
    const s = await ld('/__f/' + name + '_src.jpg'), W = s.width, H = s.height, o = {};
    let d = await ld('/__f/' + name + '_' + map + '.png'); if (window.QTEST_REFINE) d = QTEST_REFINE(d, s) || d;
    const at = (x, y) => d.getContext('2d').getImageData(Math.round(x * d.width), Math.round(y * d.height), 1, 1).data[0] / 255;
    const V = { lampa: { mode: 'bokeh', amt: .7, focus: at(.573, .2), bv: 3, f: 1.4 }, postava: { mode: 'bokeh', amt: .7, focus: at(.3, .55), bv: 3, f: 1.4 }, halation: { mode: 'hal', amt: 1, focus: at(.3, .55) } };
    for (const v in V) { const P = Object.assign(DEF(), { film: 'NONE', grain: 0, vig: 0, depth: V[v] });
      if (!util.e || util.e.dead) utilReset(); utilRender(s, P, W, H, { seed: 7, depth: d }); await new Promise(r => setTimeout(r, 300));
      util.e.bkKey = null; const c = utilRender(s, P, W, H, { seed: 7, depth: d }); util.e.gl.finish(); o[v] = copyCanvas(c).toDataURL('image/jpeg', .92); }
    const dc = mk(W, H); dc.getContext('2d').drawImage(d, 0, 0, W, H); o.mapa = dc.toDataURL('image/jpeg', .92);
    return o; }, [name, map]);
  for (const k in res) fs.writeFileSync(`${out}_${k}.jpg`, Buffer.from(res[k].split(',')[1], 'base64'));
  console.log('chyby', errs); await b.close();
})();
