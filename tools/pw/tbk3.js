// Bokeh bv 3 (kotoučky světel, clona) vs dnešní: node tbk3.js dir name fx fy model → dir/<name>_v_<varianta>.jpg
// mapa dir/<name>_<model>.png (blízko světlé), fotka dir/<name>_src.jpg; VARS = seznam variant (dnes, kruh2, helios2, ana2, kruh4 …)
const { chromium } = require('playwright-core'); const fs = require('fs');
(async () => {
  const [dir, name, fx, fy, model] = process.argv.slice(2), vars = (process.env.VARS || 'dnes,kruh2,helios2,ana2').split(',');
  const b = await chromium.launch({ channel: 'chrome', args: ['--use-gl=angle'] });
  const p = await b.newPage({ serviceWorkers: 'block', viewport: { width: 1440, height: 900 } });
  const errs = []; p.on('pageerror', e => errs.push(e.message)); p.on('console', m => { if (m.type() === 'error' && !/Failed to load resource/.test(m.text())) errs.push(m.text()); });
  await p.route('**/__f/*', r => { const f = decodeURIComponent(r.request().url().split('/__f/')[1]); r.fulfill({ body: fs.readFileSync(dir + '/' + f), contentType: f.endsWith('.png') ? 'image/png' : 'image/jpeg' }); });
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(4000);
  const res = await p.evaluate(async ([name, model, fx, fy, vars]) => {
    const ld = async u => { const im = new Image(); im.src = u; await im.decode(); const c = mk(im.naturalWidth, im.naturalHeight); c.getContext('2d').drawImage(im, 0, 0); return c; };
    const s = await ld('/__f/' + name + '_src.jpg'), W = s.width, H = s.height, o = {}, d = await ld('/__f/' + name + '_' + model + '.png');
    const px = d.getContext('2d').getImageData(Math.round(fx * W), Math.round(fy * H), 1, 1).data[0] / 255;
    for (const v of vars) { const m = /^(dnes|kruh|helios|ana)(\d+(?:\.\d)?)?$/.exec(v);
      const dp = m[1] === 'dnes' ? { mode: 'bokeh', amt: .7, focus: px, bv: 2 } : { mode: 'bokeh', amt: .7, focus: px, bv: 3, f: +(m[2] || 2.8) };
      if (m[1] === 'helios' || m[1] === 'ana') dp.lens = m[1];
      const P = Object.assign(DEF(), { film: 'NONE', grain: 0, vig: 0, depth: dp });
      if (!util.e || util.e.dead) utilReset(); utilRender(s, P, W, H, { seed: 7, depth: d }); await new Promise(r => setTimeout(r, 300));
      const t0 = performance.now(); util.e.bkKey = null; const c = utilRender(s, P, W, H, { seed: 7, depth: d }); util.e.gl.finish(); o[v] = [copyCanvas(c).toDataURL('image/jpeg', .92), Math.round(performance.now() - t0)]; }
    return o; }, [name, model, +fx, +fy, vars]);
  for (const k in res) { fs.writeFileSync(`${dir}/${name}_v_${k}.jpg`, Buffer.from(res[k][0].split(',')[1], 'base64')); console.log(k, res[k][1] + ' ms'); }
  console.log('chyby', errs); await b.close();
})();
