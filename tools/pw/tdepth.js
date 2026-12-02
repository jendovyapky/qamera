// Hloubka modelem appky (Depth Anything V2 Small, transformers.js): node tdepth.js foto out_depth.png
const { chromium } = require('playwright-core'); const fs = require('fs');
(async () => {
  const [img, out] = process.argv.slice(2);
  const b = await chromium.launch({ channel: 'chrome' }), c = await b.newContext({ serviceWorkers: 'block' }), p = await c.newPage();
  await p.route('**/__f', r => r.fulfill({ body: fs.readFileSync(img), contentType: 'image/jpeg' }));
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(3000);
  const url = await p.evaluate(async () => { const s = await decodeTo(await (await fetch('/__f')).blob(), 2048), ph = { src: s }; window.dbPut = () => {};
    const d = await computeDepth(ph); return d.toDataURL('image/png'); });
  fs.writeFileSync(out, Buffer.from(url.split(',')[1], 'base64')); console.log('ok'); await b.close();
})();
