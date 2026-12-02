// Podklady pro návrh UI: ikony, kazety, spoušť a fotky ze současné appky → out.json
const { chromium } = require('playwright-core'); const fs = require('fs');
(async () => {
  const out = process.argv[2] || 'ui-assets.json';
  const b = await chromium.launch({ channel: 'chrome', args: ['--use-gl=angle'] });
  const p = await b.newPage({ serviceWorkers: 'block', viewport: { width: 390, height: 844 } });
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(4500);
  const r = await p.evaluate(() => {
    const ic = {}; for (const k of Object.keys(ICONS)) ic[k] = iconSVG(k);
    const cas = {}; for (const c of ['P400', 'G200', 'P800P', 'C200', '400H', 'P400U', 'P800C', 'G200P', 'V3-500T', 'C200C', 'TX400', 'AC100', 'PAN50', 'ORTHO']) if (FILM[c]) cas[c] = cassette(FILM[c]);
    const shut = document.querySelector('#shutSvg') ? document.querySelector('#shutSvg').outerHTML : '';
    const photos = S.photos.slice(0, 8).map(ph => ({ film: ph.film, src: utilRender(ph.src, ph.P, 900, Math.round(900 / (ph.src.width / ph.src.height)), {}).toDataURL('image/jpeg', .82) }));
    const vf = copyCanvas(LIVE.canvas).toDataURL('image/jpeg', .85);
    return { ic, cas, shut, photos, vf, names: Object.fromEntries(Object.keys(FILM).filter(k => FILM[k].sub).map(k => [k, FILM[k].sub])) }; });
  fs.writeFileSync(out, JSON.stringify(r)); console.log(Object.keys(r.ic).join(' ')); console.log(Object.keys(r.cas).join(' '), r.photos.length, (fs.statSync(out).size / 1e6).toFixed(1) + ' MB');
  await b.close();
})();
