// Bokeh z různých hloubkových map: node tdcmp.js dir name fx fy [lens] → dir/<name>_bk_<model>.png
// fx, fy = bod ostření (0..1); mapy dir/<name>_<model>.png (blízko světlé), fotka dir/<name>_src.jpg
const { chromium } = require('playwright-core'); const fs = require('fs');
(async () => {
  const [dir, name, fx, fy, lens] = process.argv.slice(2); const models = (process.env.MODELS || 'v2,base,mono518,mono1036').split(','), bv = +(process.env.BV || 2), suf = process.env.SUF || '';
  const b = await chromium.launch({ channel: 'chrome', args: ['--use-gl=angle'] });
  const p = await b.newPage({ serviceWorkers: 'block', viewport: { width: 1440, height: 900 } });
  const errs = []; p.on('pageerror', e => errs.push(e.message)); p.on('console', m => { if (m.type() === 'error') errs.push(m.text()); });
  await p.route('**/__f/*', r => { const f = decodeURIComponent(r.request().url().split('/__f/')[1]); r.fulfill({ body: fs.readFileSync(dir + '/' + f), contentType: f.endsWith('.png') ? 'image/png' : 'image/jpeg' }); });
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(4000);
  const res = await p.evaluate(async ([name, models, fx, fy, lens, bv, f]) => {
    const ld = async u => { const im = new Image(); im.src = u; await im.decode(); const c = mk(im.naturalWidth, im.naturalHeight); c.getContext('2d').drawImage(im, 0, 0); return c; };
    const s = await ld('/__f/' + name + '_src.jpg'), W = s.width, H = s.height, o = {};
    for (const m of models) { const d = await ld('/__f/' + name + '_' + m + '.png');
      const px = d.getContext('2d').getImageData(Math.round(fx * W), Math.round(fy * H), 1, 1).data[0] / 255;
      const P = Object.assign(DEF(), { film: 'NONE', grain: 0, vig: 0, depth: { mode: 'bokeh', amt: 1, focus: px, bv, f } }); if (lens) P.depth.lens = lens;
      if (!util.e || util.e.dead) utilReset(); utilRender(s, P, W, H, { seed: 7, depth: d }); await new Promise(r => setTimeout(r, 800));
      o[m] = copyCanvas(utilRender(s, P, W, H, { seed: 7, depth: d })).toDataURL('image/jpeg', .92); }
    return o; }, [name, models, +fx, +fy, lens || '', bv, +(process.env.F || 2.8)]);
  for (const k in res) fs.writeFileSync(`${dir}/${name}_bk_${k}${suf}.jpg`, Buffer.from(res[k].split(',')[1], 'base64'));
  console.log('chyby', errs); await b.close();
})();
