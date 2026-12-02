// Pomůcky ze stavu (cPop) × z DOM (ncPop) v různých stavech foťáku; s GEN=1 zapíše ios/Tests/popcases.json pro CI (CamPop.swift)
const { chromium } = require('playwright-core'); const fs = require('fs');
(async () => {
  const b = await chromium.launch({ channel: 'chrome' });
  const c = await b.newContext({ serviceWorkers: 'block', viewport: { width: 390, height: 844 } }), p = await c.newPage();
  const errs = []; p.on('pageerror', e => errs.push(e.message));
  await p.addInitScript(() => { window.QNATIVE = { raw: 2, rawf: 1, clip: 1, og: 1, uhd: 1, ncam: 1, ncore: 1, npop: 1 }; window.webkit = { messageHandlers: { qamera: { postMessage: () => {} } } }; });
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(3000);
  const cases = await p.evaluate(() => {
    const base = { fw: 3840, fh: 2160, og: false, ogAvail: true, photo: [[4032, 3024], [8064, 6048]] };
    const V = [
      {}, { grid: 1, timer: 3, zebra: 1 }, { timer: 10, zebra: 2 }, { q: 'p48' }, { q: 'raw', keepDng: true }, { fmt: '66', zoom: 2 }, { fmt: 'tall', orient: 90 },
      { nclip: true }, { nclip: true, uhd: true }, { nclip: true, og: true, info: { fw: 1920, fh: 1440, og: true } }, { nclip: true, nmic: false, orient: 270 },
      { fmt: 'half' }, { dbl: true }, { timeIdx: 3 }, { ogf: false }, { info: { ogAvail: false } }, { front: true }, { live: false }, { nraw: false }, { sun: 'ZLATÁ 18:42' },
      { dispo: true }, { q: 'p48', fmt: '35', zoom: 1.5, orient: 180 },
    ];
    const S0 = JSON.stringify({ grid: S.grid, timer: S.timer, zebra: S.zebra, q: S.q, keepDng: S.keepDng, fmt: S.fmt, zoom: S.zoom, orient: S.orient, nclip: S.nclip, uhd: S.uhd, og: S.og, ogf: S.ogf, nmic: S.nmic, dbl: S.dbl, timeIdx: S.timeIdx, nraw: S.nraw, dispo: S.dispo, sunTxt: S.sunTxt });
    const out = [];
    for (const v of V) {
      Object.assign(S, JSON.parse(S0), { nraw: true, grid: false, timer: 0, zebra: 0, q: 'p12', keepDng: false, fmt: 'full', zoom: 1, orient: 0, nclip: false, uhd: false, og: false, ogf: true, nmic: true, dbl: false, timeIdx: 0, dispo: null, sunTxt: '' });
      for (const k of ['grid', 'timer', 'zebra', 'q', 'keepDng', 'fmt', 'zoom', 'orient', 'nclip', 'uhd', 'og', 'ogf', 'nmic', 'dbl', 'timeIdx', 'nraw']) if (k in v) S[k] = v[k];
      if (v.dispo) S.dispo = { n: 1 }; if (v.sun) S.sunTxt = v.sun;
      CAM.nat = true; CAM.nlog = true; CAM.live = v.live !== false; CAM.facing = v.front ? 'user' : 'environment';
      NCAM.info = Object.assign({}, base, v.info || {});
      modeKey = ''; updModes(); updPop(); camUi();
      const a = ncPop(), st = coreSt(), rt = coreRt(), x = popX(), b2 = cPop(st, rt, x);
      out.push({ v, st, rt, x, pop: b2, same: JSON.stringify(a) === JSON.stringify(b2), dom: a });
    }
    return out;
  });
  let ok = 0; for (const k of cases) { if (k.same) ok++; else { console.log('✗', JSON.stringify(k.v)); console.log('  DOM ', JSON.stringify(k.dom)); console.log('  cPop', JSON.stringify(k.pop)); } }
  console.log('shoda', ok + '/' + cases.length, errs.length ? 'chyby ' + errs.join(' | ') : '');
  if (process.env.GEN) { fs.writeFileSync(__dirname + '/../../ios/Tests/popcases.json', JSON.stringify(cases.map(k => ({ st: k.st, rt: k.rt, x: k.x, pop: k.pop })))); console.log('popcases.json zapsán'); }
  await b.close();
})();
