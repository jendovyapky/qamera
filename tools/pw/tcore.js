// Jádro foťáku (QNATIVE.ncore): web posílá v ncui stavu cq = {st, rt}; přepínání režimů přes cModeApply chová jako dřív.  node tcore.js
const { chromium } = require('playwright-core');
(async () => {
  const b = await chromium.launch({ channel: 'chrome' });
  const c = await b.newContext({ serviceWorkers: 'block', viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, hasTouch: true, isMobile: true }), p = await c.newPage();
  const errs = []; p.on('pageerror', e => errs.push(e.message));
  await p.addInitScript(() => {
    window.QNATIVE = { raw: 2, rawf: 1, clip: 1, ncui: 1, ncore: 1 }; window.__m = [];
    window.webkit = { messageHandlers: { qamera: { postMessage: m => { if (m.kind === 'ncui' && m.s) window.__m.push(m.s); } } } };
  });
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(3500);
  let ok = 0, n = 0; const chk = (t, v, x) => { n++; if (v) ok++; console.log(v ? 'OK ' : 'CHYBA', t, x === undefined ? '' : JSON.stringify(x)); };
  const last = () => p.evaluate(() => __m.filter(s => s.v).pop());
  const s0 = await last();
  chk('cq ve stavu', !!(s0 && s0.cq && s0.cq.st && s0.cq.rt), s0 && s0.cq);
  chk('cq.st.film = S.film', s0.cq.st.film === await p.evaluate(() => S.film));
  const seq = await p.evaluate(async () => { const o = []; const w = () => new Promise(r => setTimeout(r, 120));
    S.fmt = '66'; updFmt(); setMode('HALF'); await w(); o.push([camMode(), S.fmt]);
    setMode('FOTO'); await w(); o.push([camMode(), S.fmt]);
    setMode('DLOUHÁ'); await w(); o.push([camMode(), S.timeIdx]); S.timeIdx = 6;
    setMode('KLIP'); await w(); o.push([camMode(), S.timeIdx, S.time0, S.nclip]);
    setMode('DLOUHÁ'); await w(); o.push([camMode(), S.timeIdx, S.nclip]);
    setMode('DOUBLE'); await w(); o.push([camMode(), S.dbl, S.timeIdx]);
    setMode('FOTO'); await w(); o.push([camMode(), S.dbl]); return o; });
  chk('HALF z 6×6', seq[0][0] === 'HALF' && seq[0][1] === 'half', seq[0]);
  chk('zpět FOTO vrátí 6×6', seq[1][0] === 'FOTO' && seq[1][1] === '66', seq[1]);
  chk('DLOUHÁ výchozí 4', seq[2][0] === 'DLOUHÁ' && seq[2][1] === 4, seq[2]);
  chk('KLIP pamatuje čas', seq[3][0] === 'KLIP' && seq[3][1] === 0 && seq[3][2] === 6 && seq[3][3] === true, seq[3]);
  chk('DLOUHÁ vrátí 6', seq[4][0] === 'DLOUHÁ' && seq[4][1] === 6 && seq[4][2] === false, seq[4]);
  chk('DOUBLE', seq[5][0] === 'DOUBLE' && seq[5][1] && seq[5][2] === 0, seq[5]);
  chk('FOTO vypne Double', seq[6][0] === 'FOTO' && !seq[6][1], seq[6]);
  await p.waitForTimeout(300);
  const s1 = await last();
  chk('cq odpovídá stavu', s1.cq.st.fmt === '66' && s1.cq.st.time0 === 6 && !s1.cq.st.dbl, s1.cq.st);
  chk('pásek z jádra = ncStrip', JSON.stringify(await p.evaluate(() => cStrip(coreSt(), coreRt()))) === JSON.stringify(s1.strip));
  chk('bez chyb JS', errs.length === 0); if (errs.length) console.log(errs);
  console.log(ok + '/' + n); await b.close();
})();
