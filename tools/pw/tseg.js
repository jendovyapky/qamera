// Obrys předmětu pro Bokeh: node tseg.js out → out_{fotka,mapa,mapa2,bez,s}.jpg
// syntetická postava před listím se sluncem; „model“ = rozmazaná hloubka se svatozáří, maska = přesný tvar (podvržený /__seg jako z Vision)
const { chromium } = require('playwright-core'); const fs = require('fs');
(async () => {
  const out = process.argv[2] || 'seg';
  const b = await chromium.launch({ channel: 'chrome', args: ['--use-gl=angle'] });
  const p = await b.newPage({ serviceWorkers: 'block', viewport: { width: 1440, height: 900 } });
  const errs = []; p.on('pageerror', e => errs.push(e.message)); p.on('console', m => { if (m.type() === 'error' && !/Failed to load resource/.test(m.text())) errs.push(m.text()); });
  let maskPng = null;
  await p.route('**/__seg', r => r.fulfill(maskPng ? { status: 200, body: maskPng, contentType: 'image/png' } : { status: 204, body: '' }));
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(4000);
  const m64 = await p.evaluate(() => {
    const W = 1200, H = 1600, m = mk(W, H), g = m.getContext('2d'); g.fillStyle = '#000'; g.fillRect(0, 0, W, H); g.fillStyle = '#fff';
    g.beginPath(); g.ellipse(600, 1250, 330, 520, 0, 0, 7); g.fill(); g.beginPath(); g.arc(600, 560, 170, 0, 7); g.fill(); // trup, hlava
    g.fillRect(250, 900, 90, 500); g.fillRect(860, 900, 90, 500); // ruce
    g.strokeStyle = '#fff'; g.lineWidth = 3; let r = 3; const rnd = () => (r = (r * 16807) % 2147483647) / 2147483647;
    for (let i = 0; i < 70; i++) { const a = -2.6 + rnd() * 2.2; g.beginPath(); g.moveTo(600 + Math.cos(a) * 150, 560 + Math.sin(a) * 150); g.quadraticCurveTo(600 + Math.cos(a) * 210, 560 + Math.sin(a) * 210 - 20, 600 + Math.cos(a + .2) * (230 + rnd() * 50), 560 + Math.sin(a + .2) * (230 + rnd() * 50)); g.stroke(); } // vlasy
    window.__m = m; return m.toDataURL('image/png').split(',')[1]; });
  maskPng = Buffer.from(m64, 'base64');
  const res = await p.evaluate(async () => {
    const W = 1200, H = 1600, s = mk(W, H), x = s.getContext('2d'), m = window.__m; let r = 7; const rnd = () => (r = (r * 16807) % 2147483647) / 2147483647;
    x.fillStyle = '#16240f'; x.fillRect(0, 0, W, H);
    for (let i = 0; i < 2600; i++) { const px = rnd() * W, py = rnd() * H, rr = 6 + rnd() * 26; x.fillStyle = `hsl(${85 + rnd() * 30},${40 + rnd() * 30}%,${8 + rnd() * 14}%)`; x.beginPath(); x.ellipse(px, py, rr, rr * .6, rnd() * 3, 0, 7); x.fill(); }
    for (let i = 0; i < 260; i++) { const px = rnd() * W, py = rnd() * H * .9, rr = 1.5 + rnd() * 5; x.fillStyle = rnd() < .7 ? '#e9f28a' : '#fffbe0'; x.beginPath(); x.arc(px, py, rr, 0, 7); x.fill(); }
    const pc = mk(W, H), pg = pc.getContext('2d'); pg.fillStyle = '#b39572'; pg.fillRect(0, 0, W, H); pg.fillStyle = '#d7b48f'; pg.beginPath(); pg.arc(600, 560, 170, 0, 7); pg.fill(); pg.fillStyle = '#6b4a2e'; pg.fillRect(0, 300, W, 330);
    const ma = mk(W, H), mg = ma.getContext('2d'), id = m.getContext('2d').getImageData(0, 0, W, H); for (let i = 0; i < id.data.length; i += 4) id.data[i + 3] = id.data[i]; mg.putImageData(id, 0, 0); pg.globalCompositeOperation = 'destination-in'; pg.drawImage(ma, 0, 0); x.drawImage(pc, 0, 0); // postava
    // „model“: hloubka 640 px, rozmazaná (svatozář blízké hloubky kolem postavy, vlasy chybí)
    const dW = 480, dH = 640, d = mk(dW, dH), dg = d.getContext('2d'); dg.fillStyle = '#383838'; dg.fillRect(0, 0, dW, dH); dg.filter = 'blur(9px)'; dg.fillStyle = '#e8e8e8';
    dg.beginPath(); dg.ellipse(240, 500, 140, 215, 0, 0, 7); dg.fill(); dg.beginPath(); dg.arc(240, 224, 72, 0, 7); dg.fill(); dg.fillRect(100, 360, 36, 200); dg.fillRect(344, 360, 36, 200); dg.filter = 'none';
    const d0 = mk(dW, dH); d0.getContext('2d').drawImage(d, 0, 0);
    window.QNATIVE = { seg: 1 }; const sm = await subjectMask(s), rd = sm && refineDepth(d, sm); if (!rd) return { err: 'bez masky' };
    const o = { fotka: s.toDataURL('image/jpeg', .9), mapa: d0.toDataURL('image/jpeg', .9), mapa2: rd.c.toDataURL('image/jpeg', .9), f: rd.f };
    for (const [k, dm] of [['bez', d0], ['s', rd.c]]) { const P = Object.assign(DEF(), { film: 'NONE', grain: 0, vig: 0, depth: { mode: 'bokeh', amt: .7, focus: rd.f, bv: 3, f: 2, lens: 'helios' } });
      if (!util.e || util.e.dead) utilReset(); utilRender(s, P, W, H, { seed: 7, depth: dm }); await new Promise(r => setTimeout(r, 400)); util.e.bkKey = null;
      o[k] = copyCanvas(utilRender(s, P, W, H, { seed: 7, depth: dm })).toDataURL('image/jpeg', .9); }
    return o; });
  if (res.err) console.log(res.err);
  for (const k of ['fotka', 'mapa', 'mapa2', 'bez', 's']) if (res[k]) fs.writeFileSync(`${out}_${k}.jpg`, Buffer.from(res[k].split(',')[1], 'base64'));
  console.log('ostření', res.f, 'chyby', errs); await b.close();
})();
