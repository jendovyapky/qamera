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
    const data = { films: Object.fromEntries(Object.entries(FILM).map(([k, f]) => [k, strip(f)])), grains: GRAINS, ffmt: FFMT, lfs: LFS, scanOk: [...SCAN_OK], labk: LABK, slides: SLIDES, def: DEF(),
      // pro nativní foťák: popisy filmů (pořadí = FILMS), formáty, sada filmů v DEV, ISO, řádky nastavení filmu, tovární hodnoty
      meta: FILMS.map(f => ({ code: f.code, c: f.c || [], sub: f.sub || '', desc: f.desc || '', chem: f.chem || '' })), formats: FORMATS, fmtOrder: FMT_ORDER, devset: DEVSET,
      isoStops: ISO_STOPS, frows: FROWS, aplk: APLK, metaX: [FILM.NONE].map(f => ({ code: f.code, c: f.c || [], sub: f.sub || '', desc: f.desc || '', chem: f.chem || '' })) };
    // testovací případy výběru filmu ve foťáku (ncFilmOf v appce = DEV sada): stav + uložené nastavení → data okna
    const own1 = Object.assign(JSON.parse(JSON.stringify(FILM.P400)), { code: 'P400-JEM', own: 1, base: 'P400', sub: 'portrait 400 · jemná', desc: 'Tvoje varianta filmu P400 (jemná).', chr: .4, gl: .2, fsoft: .3 });
    const own2 = Object.assign(JSON.parse(JSON.stringify(FILM.TX400)), { code: 'TX400-TV', own: 1, base: 'TX400', sub: 'tri-x 400 · tvrdá', desc: 'Tvoje varianta filmu TX400.', chr: .9 });
    const SH = [{ film: 'P400' }, { film: 'G200', iso: '800', fmt: '66', fav: ['C200', 'G200'] }, { film: 'TX400', iso: '100', klip: true, hidden: ['P800P'] },
      { film: 'C200', camSet: { C200: { grain: 1.2, str: .7, scan: 'frontier' } }, myDef: { C200: { hal: .5, lf: '85' } } }, { film: 'V3-500T', iso: '3200', fmt: 'half' },
      { film: 'E100', hidden: ['P400'] }, { film: 'KC64', iso: '25' }, { film: 'IR' }, { film: 'NONE' }, { film: 'P400-JEM', scans: [own1, own2], fav: ['TX400-TV'] },
      { film: 'ULICE', camSet: { ULICE: { nexp: -1.5, gsize: 2.6 } }, myDef: { ULICE: { str: .8 } } }, { film: 'AC100', camSet: { AC100: { lf: 'R', grain: 3 } } }, { film: 'P800C', iso: '1600', camSet: { P800C: {} } }];
    const keepS = { fav: FAV, hidden: HIDDEN, cs: CAMSET, md: MYDEF };
    const sheetcases = SH.map(c0 => { const c = Object.assign({ iso: 'A', fmt: 'full', klip: false, fav: [], hidden: [], camSet: {}, myDef: {}, scans: [] }, c0);
      FAV = c.fav; HIDDEN = c.hidden; CAMSET = JSON.parse(JSON.stringify(c.camSet)); MYDEF = JSON.parse(JSON.stringify(c.myDef)); c.scans.forEach(addFilm);
      const out = JSON.parse(JSON.stringify(ncFilmOf({ film: c.film, iso: c.iso, fmt: c.fmt, klip: c.klip }, true)));
      for (const f of c.scans) { const i = FILMS.indexOf(FILM[f.code]); if (i >= 0) FILMS.splice(i, 1); delete FILM[f.code]; }
      return { in: c, out }; });
    FAV = keepS.fav; HIDDEN = keepS.hidden; CAMSET = keepS.cs; MYDEF = keepS.md;
    // testovací případy nastavení foťáku (camParams / liveP): stav foťáku → úpravy fotky
    const ST = [{ film: 'P400' }, { film: 'P800C', ev: 1.3, bias: .7, awb: [3200, 4, 9] }, { film: 'G200', iso: '800' }, { film: 'TX400', iso: '100', fmt: 'half' },
      { film: 'C200', fmt: '66', camSet: { grain: 1.2, str: .7 } }, { film: 'V3-500T', myDef: { hal: .5, lf: '85' }, iso: '3200', fmt: '67' },
      { film: 'ULICE', recipe: { exp: .2, sat: .1, film: 'P400', grain: .3 }, myDef: { grain: .9 } }, { film: 'P400', nat: false }, { film: 'P400', live: false, ev: .7 },
      { film: 'PAN50', nlog: false, ev: -1, bias: -.3, iso: '200' }, { film: 'G200P', ev: 1, bias: .7, eb: .2 }, { film: 'G200P', ev: 1, bias: .7, eb: 9 },
      { film: 'C200C', fmt: 'tall', camSet: { nexp: -1.5, scan: 'frontier' }, myDef: { str: .8 } }, { film: 'XXX9', live: true }];
    const keep = { film: S.film, ev: S.ev, iso: S.isoIdx, fmt: S.fmt, rec: S.camRecipe, live: CAM.live, nat: CAM.nat, nlog: CAM.nlog, bias: NCAM.bias, eb: NCAM.eb, awb: NCAM.awb };
    const camcases = [];
    for (const st0 of ST) { const st = Object.assign({ ev: 0, bias: 0, iso: 'A', fmt: 'full', live: true, nat: true, nlog: true, awb: null, recipe: null, camSet: null, myDef: null, eb: null, aplcam: APLCAM }, st0);
      if (!FILM[st.film]) continue;
      S.film = st.film; S.ev = st.ev; S.isoIdx = ISO_STOPS.indexOf(st.iso); S.fmt = st.fmt; S.camRecipe = st.recipe; CAM.live = st.live; CAM.nat = st.nat; CAM.nlog = st.nlog; NCAM.bias = st.bias; NCAM.eb = st.eb == null ? undefined : st.eb; NCAM.awb = st.awb;
      const cs0 = CAMSET[st.film], md0 = MYDEF[st.film]; if (st.camSet) CAMSET[st.film] = st.camSet; else delete CAMSET[st.film]; if (st.myDef) MYDEF[st.film] = st.myDef; else delete MYDEF[st.film];
      camcases.push({ st, cam: JSON.parse(JSON.stringify(camParams())), live: JSON.parse(JSON.stringify(liveP())) });
      if (cs0) CAMSET[st.film] = cs0; else delete CAMSET[st.film]; if (md0) MYDEF[st.film] = md0; else delete MYDEF[st.film]; }
    S.film = keep.film; S.ev = keep.ev; S.isoIdx = keep.iso; S.fmt = keep.fmt; S.camRecipe = keep.rec; CAM.live = keep.live; CAM.nat = keep.nat; CAM.nlog = keep.nlog; NCAM.bias = keep.bias; NCAM.eb = keep.eb; NCAM.awb = keep.awb;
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
    add({ gv: 1 }); add({ tf: .2 }); add({ film: 'IR' }); add({ film: 'IRC' }); add({ film: 'IRG' }); add({ film: 'IR400' }); add({ gv: 1, film: 'G200' }); add({ tf: .3, vflash: .3, film: 'C200' }); add({ vflash: .5 }); add({ style: { type: 'dither', pal: ['#000', '#fff'] } }); add({ film: 'XXX' });
    add({ chr: .3, fsoft: .4, glow: 0 }); add({ film: 'BW400', grv: 4 }); add({ film: 'D3200' }); add({ film: 'FOMA', grv: 2 });
    // hledáček v Metalu (CamBrain): hasE, digitální zoom, ISO push / pull
    const VF = [[{ film: 'P400' }, 1080, 1920, 2, 1600], [{ film: 'C200C', grain: .8 }, 720, 1280, 1.5, 200], [{ film: 'TX400' }, 1080, 1440, 3, 400], [{ film: 'V3-500T', awb: [3200, 2] }, 1080, 1920, 1, 500]];
    const cases = V.map(([P, w, h]) => { util.e.hasE = false; const U = shaderUni(util.e, Object.assign(DEF(), P), w, h, { iso: (FILM[P.film] || {}).iso || 400, seed: 7 }); return { P, w, h, out: U }; })
      .concat(VF.map(([P0, w, h, zoom, iso]) => { const P = Object.assign(JSON.parse(JSON.stringify(base)), P0); util.e.hasE = true; const U = shaderUni(util.e, Object.assign(DEF(), P), w, h, { iso, seed: 7, zoom }); util.e.hasE = false; return { P, w, h, zoom, iso, hasE: true, out: U }; }));
    // testovací případy jádra foťáku (cMode / cPath / cStrip / cShut / cModeApply / cStep): stav + co zařízení umí → výsledek
    const S0 = { film: 'P400', iso: 'A', fmt: 'full', fmt0: '', dbl: false, nclip: false, nraw: true, timeIdx: 0, time0: 0, slow: 0, q: 'p12', clen: 60, grid: false, timer: 0, zebra: 0, vz: 1, flash: 0 };
    const R0 = { live: true, nat: true, nlog: true, front: false, dispo: false, busy: '', half: false, dbl1: false, recT: 0, qraw: true, qrawf: true, qclip: true };
    const CC = [[{}, {}], [{ iso: '800', film: 'G200' }, {}], [{ iso: '100', film: 'P400', q: 'raw', fmt: '66' }, {}], [{ nclip: true, clen: 15 }, {}], [{ nclip: true }, { busy: 'clip', recT: 75 }],
      [{ nclip: true }, { front: true }], [{ nclip: true }, { qclip: false }], [{ timeIdx: 3, slow: 2 }, {}], [{ timeIdx: 5, nclip: true }, { qclip: false }], [{ fmt: 'half', fmt0: '66' }, { half: true }],
      [{ dbl: true, nraw: true }, { dbl1: true }], [{ dbl: true }, { qraw: false }], [{ nraw: false }, {}], [{}, { front: true, qrawf: false }], [{}, { front: true, nat: false }], [{}, { live: false }],
      [{}, { nlog: false, qraw: false }], [{ q: 'p48', grid: true }, { dispo: true }], [{ film: 'V3-500T', iso: '1600' }, { busy: 'raw' }], [{ film: 'TX400', iso: '3200', time0: 6 }, { busy: 'timer' }],
      [{ film: 'KC64', iso: '200' }, {}], [{ film: 'E100', iso: '125' }, {}]];
    const corecases = CC.map(([a, b]) => { const st = Object.assign({}, S0, a), rt = Object.assign({}, R0, b);
      const ap = {}; CAM_MODES.forEach(m => { const r = cModeApply(st, rt, m); ap[m] = r ? { st: r.st, lost: r.lost } : null; });
      const sp = {}; ['fmt', 'time', 'slow', 'q', 'len'].forEach(k => { sp[k + '+'] = cStep(st, k, 1); sp[k + '-'] = cStep(st, k, -1); sp[k + '0'] = cSet(st, k, 0); });
      return { st, rt, out: JSON.parse(JSON.stringify({ mode: cMode(st, rt), modes: cModes(rt), path: cPath(st, rt), strip: cStrip(st, rt), shut: cShut(st, rt), push: cPush(st), apply: ap, step: sp })) }; });
    // testovací případy parametrů klipu (clipParams): úpravy + ISO natočení + apl → parametry vyvolání v appce
    const own3 = Object.assign(JSON.parse(JSON.stringify(FILM.P400)), { code: 'P400-K', own: 1, base: 'P400', vm: { str: .8, grain: 1.4, gsize: 1.2, bloom: .5 }, gl: .3 }); addFilm(own3);
    const CP = [[{}, 400, 0], [{ film: 'G200' }, 800, 0], [{ film: 'TX400', grain: .9 }, 3200, 0], [{ film: 'P800C', str: .6, bloom: .4, glow: .3, vig: .5 }, 0, 0], [{ film: 'V3-500T', hal: 1.4, exp: .7, con: .2, sat: -.3 }, 500, .5],
      [{ film: 'P400-K', gsize: 1.6 }, 200, 0], [{ film: 'ULICE', str: .9 }, 800, 0], [{ film: 'NONE' }, 0, 0], [{ film: 'AC100', grain: 2, glow: null }, 100, 0], [{ film: 'C200C', str: 0 }, 400, -.5]];
    const clipcases = CP.map(([o, iso, apl]) => { const P = Object.assign(DEF(), o); return { P, iso, apl, out: JSON.parse(JSON.stringify(clipParams(P, iso, apl))) }; });
    { const i = FILMS.indexOf(FILM['P400-K']); if (i >= 0) FILMS.splice(i, 1); delete FILM['P400-K']; }
    return { data, cases, camcases, sheetcases, corecases, clipcases, own3 };
  });
  const js = JSON.stringify(r.data);
  fs.writeFileSync(path.join(ROOT, 'ios/Sources/FilmData.swift'),
    '// Vygenerováno z webu (tools/pw/genfilm.js) – filmy, typy zrna, formáty, filtry a výchozí úpravy. Ručně neupravovat.\n' +
    'enum FilmData {\n    static let json = ##"' + js + '"##\n}\n');
  fs.mkdirSync(path.join(ROOT, 'ios/Tests'), { recursive: true });
  fs.writeFileSync(path.join(ROOT, 'ios/Tests/unicases.json'), JSON.stringify(r.cases));
  fs.writeFileSync(path.join(ROOT, 'ios/Tests/camcases.json'), JSON.stringify(r.camcases));
  fs.writeFileSync(path.join(ROOT, 'ios/Tests/sheetcases.json'), JSON.stringify(r.sheetcases));
  console.log('výběr filmu případy', r.sheetcases.length);
  fs.writeFileSync(path.join(ROOT, 'ios/Tests/corecases.json'), JSON.stringify(r.corecases));
  console.log('jádro foťáku případy', r.corecases.length);
  fs.writeFileSync(path.join(ROOT, 'ios/Tests/clipcases.json'), JSON.stringify({ own: r.own3, cases: r.clipcases }));
  console.log('klip případy', r.clipcases.length);
  console.log('foťák případy', r.camcases.length);
  console.log('filmy', Object.keys(r.data.films).length, 'případy', r.cases.length, 'null', r.cases.filter(x => !x.out).length, errs.length ? errs : 'chyby žádné');
  await b.close();
})();
