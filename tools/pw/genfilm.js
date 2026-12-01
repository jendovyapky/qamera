// Data filmů pro nativní appku + testovací případy hodnot shaderu (web = vzor).
//   node genfilm.js   → ios/Sources/FilmData.swift (FILM, GRAINS, FFMT, LFS, DEF …) a ios/Tests/unicases.json (vstupy + očekávané hodnoty z webu)
// Po každé změně filmů / Engine.render ve webu pustit znovu; CI pak ověří, že FilmParams.swift počítá stejně (ios/Tests/main.swift).
const { chromium } = require('playwright-core');
const fs = require('fs'), path = require('path');
const ROOT = path.join(__dirname, '..', '..');
(async () => {
  const b = await chromium.launch({ channel: 'chrome', args: ['--use-gl=angle'] });
  const c = await b.newContext({ serviceWorkers: 'block', viewport: { width: 390, height: 844 } });
  const p = await c.newPage(), errs = []; p.on('pageerror', e => errs.push(e.message));
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(3000);
  const r = await p.evaluate(async () => {
    const t0 = performance.now(); while (!(LUTL && LUTL.P400 && LUTL.C200O && LUTD.P400) && performance.now() - t0 < 8000) await new Promise(r => setTimeout(r, 100));
    await ensureScan('frontier'); await ensureScan('noritsu');
    const strip = f => { const o = {}; for (const [k, v] of Object.entries(f)) if (!['desc', 'chem', 'c', 'sub'].includes(k)) o[k] = v; return o; };
    const data = { films: Object.fromEntries(Object.entries(FILM).map(([k, f]) => [k, strip(f)])), grains: GRAINS, ffmt: FFMT, lfs: LFS, scanOk: [...SCAN_OK], labk: LABK, slides: SLIDES, def: DEF() };
    // testovací případy: jako __qDemoUni (hasE false, iso filmu, seed 7)
    const s = mk(800, 600); const g = s.getContext('2d'); g.fillStyle = '#c84'; g.fillRect(0, 0, 800, 600); util.e || utilReset(); util.e.setSource(s);
    const base = DEF(), V = [];
    const add = (o, w = 1200, h = 1600) => V.push([Object.assign(JSON.parse(JSON.stringify(base)), o), w, h]);
    for (const code of Object.keys(FILM)) if (!FILM[code].scan) add({ film: code });
    add({ exp: .7, temp: -.3, tint: .2, con: .25, sat: -.4, hil: -.5, shad: .6 }); add({ str: .5, grain: .9, gsize: 1.6, hal: 1.5, bloom: .4, glow: .3, vig: .6, fade: .2, sharp: .4 });
    add({ film: 'NONE' }); add({ film: 'G200', lf: 'Y' }); add({ film: 'TX400', lf: 'R' }); add({ lf: '85' }); add({ lf: 'POL' }); add({ nexp: -2 }); add({ nexp: 1.5, ffmt: 'half' }); add({ ffmt: '67' });
    add({ awb: [3000, 0] }); add({ film: 'V3-500T', awb: [6500, 5] }); add({ film: 'KC64', awb: [2800, -3] }); add({ film: 'TX400', awb: [3000, 0] });
    add({ curve: { rgb: [[0, .05], [.3, .25], [.7, .8], [1, .95]], r: [[0, 0], [.5, .55], [1, 1]], g: [[0, 0], [1, 1]], b: [[0, .1], [1, .9]] } });
    add({ hsl: [[.1, .2, -.1], [0, 0, 0], [-.2, .3, 0], [0, -.5, .2], [.05, 0, 0], [0, .4, -.3], [0, 0, 0], [.3, 0, .1]] }); add({ grade: { sh: [3.3, .5], mid: [1, .2], hi: [.55, .35] } });
    add({ gtype: 'push' }); add({ gtype: 'expired', grv: 2 }); add({ grv: 1, fv: 1, gv: 2, nv: 0, hv: 1 }); add({ grv: 3 }); add({ fv: 2, film: 'C200' }); add({ fv: 3, film: 'V3-500T' }); add({ fv: 2, film: 'V3-500T' });
    add({ apl: .5 }); add({ apl: -2 }); add({ scan: 'frontier', film: 'P400' }); add({ scan: 'noritsu', film: 'C200' }); add({ scan: 'frontier', film: 'P800C' });
    add({ film: 'ULICE', str: .7 }); add({ film: 'RING' }); add({ film: 'PRACH', hsl: [[.1, .2, -.1], [0, 0, 0], [0, 0, 0], [0, 0, 0], [0, 0, 0], [0, 0, 0], [0, 0, 0], [0, 0, 0]] });
    add({ film: 'P400' }, 192, 240); add({ film: 'P800P' }, 4096, 3072); add({ film: 'TX400', grain: .8 }, 3000, 3000);
    add({ gv: 1 }); add({ tf: .2 }); add({ film: 'IR' }); add({ vflash: .5 }); add({ style: { type: 'dither', pal: ['#000', '#fff'] } }); add({ film: 'XXX' });
    add({ chr: .3, fsoft: .4, glow: 0 }); add({ film: 'BW400', grv: 4 }); add({ film: 'D3200' }); add({ film: 'FOMA', grv: 2 });
    const cases = V.map(([P, w, h]) => { util.e.hasE = false; const U = shaderUni(util.e, Object.assign(DEF(), P), w, h, { iso: (FILM[P.film] || {}).iso || 400, seed: 7 }); return { P, w, h, out: U }; });
    return { data, cases };
  });
  const js = JSON.stringify(r.data);
  fs.writeFileSync(path.join(ROOT, 'ios/Sources/FilmData.swift'),
    '// Vygenerováno z webu (tools/pw/genfilm.js) – filmy, typy zrna, formáty, filtry a výchozí úpravy. Ručně neupravovat.\n' +
    'enum FilmData {\n    static let json = #"' + js + '"#\n}\n');
  fs.mkdirSync(path.join(ROOT, 'ios/Tests'), { recursive: true });
  fs.writeFileSync(path.join(ROOT, 'ios/Tests/unicases.json'), JSON.stringify(r.cases));
  console.log('filmy', Object.keys(r.data.films).length, 'případy', r.cases.length, 'null', r.cases.filter(x => !x.out).length, errs.length ? errs : 'chyby žádné');
  await b.close();
})();
