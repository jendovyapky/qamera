// Obnova klipů (Codex 0.18.71): zápis do galerie selže → zůstane ve frontě; restart mezi zápisem a potvrzením = 1 klip;
// 5 chyb → stuck (originál zůstane, clipSweep ho zná); natáčení během obnovy (ID se nepletou); efektivní ISO při obnově
// node tclippend.js
const { chromium } = require('playwright-core');
(async () => {
  const sm = await chromium.launch({ channel: 'chrome' }), sp = await sm.newPage();
  const f = Buffer.from(await sp.evaluate(() => { const c = document.createElement('canvas'); c.width = 360; c.height = 640; const g = c.getContext('2d'); g.fillStyle = '#8a7'; g.fillRect(0, 0, 360, 640); return c.toDataURL('image/jpeg', .85).split(',')[1]; }), 'base64');
  await sm.close();
  const b = await chromium.launch({ channel: 'chrome' });
  const c = await b.newContext({ serviceWorkers: 'block', viewport: { width: 390, height: 844 }, deviceScaleFactor: 1, hasTouch: true, isMobile: true });
  const errs = [];
  await c.route('**/__cap/*', r => r.fulfill({ body: f, contentType: r.request().url().endsWith('.mp4') ? 'video/mp4' : 'image/jpeg' }));
  await c.addInitScript(() => {
    window.QNATIVE = { raw: 2, clip: 1, crec: 1, cedit: 1 }; window.__log = []; window.__mode = window.__mode || 'ok';
    window.webkit = { messageHandlers: { qamera: { postMessage: m => {
      if (m.kind === 'clipKeep') __log.push('keep:' + m.ids.join(','));
      if (m.kind === 'clipDel' || m.kind === 'clipOrig') __log.push(m.kind + ':' + m.src);
      if (m.kind !== 'clip') return; __log.push((m.src ? 'redev:' + m.src : 'cap') + '#' + m.id + (m.uni ? ' iso' : ''));
      const d = m.src ? (window.__slow || 200) : 150;
      setTimeout(() => { if (window.__fail) return __qClip(m.id, true, { log: true, src: m.src || 'S1', fail: 'Metal: test', same: true });
        __qClip(m.id, true, { mp4: '/__cap/v' + m.id + '.mp4', jpg: '/__cap/a.jpg', log: true, src: m.src || 'S1', same: true }); }, d); } } } };
  });
  const p = await c.newPage(); p.on('pageerror', e => errs.push(e.message));
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(3500);
  const pend = () => p.evaluate(() => clipPend().map(x => [x.src, x.n, !!x.stuck, x.err]));
  // A) zápis do galerie selže po úspěšném renderu → klip zůstane ve frontě obnovy, galerie bez polovičního záznamu
  await p.evaluate(() => { window.__dbFail = true; const o = dbPut; window.dbPut = async ph => window.__dbFail ? (ph._saveErr = true, false) : o(ph); });
  const n0 = await p.evaluate(() => S.photos.length);
  await p.evaluate(() => { S.nclip = true; S.isoIdx = Math.min(ISO_STOPS.length - 1, S.isoIdx + 2); return captureNativeClip(); }); await p.waitForTimeout(600);
  console.log('A zápis selhal: nových', await p.evaluate(n0 => S.photos.length - n0, n0), 'fronta', JSON.stringify(await pend()));
  // B) obnova po povolení zápisu → 1 klip, fronta prázdná; efektivní ISO zachované
  await p.evaluate(() => { window.__dbFail = false; }); await p.evaluate(() => clipPendRun()); await p.waitForTimeout(800);
  console.log('B obnova: nových', await p.evaluate(n0 => S.photos.length - n0, n0), 'fronta', JSON.stringify(await pend()), 'ciso', await p.evaluate(() => [S.photos[0].P.ciso, FILM[S.photos[0].P.cf].iso]));
  // C) znovu spuštěná obnova se stejnou položkou (restart mezi zápisem a odebráním) → žádný druhý klip
  await p.evaluate(() => { const ph = S.photos[0]; clipPendAdd({ src: 'S1', nid: ph.id, log: true, film: ph.P.cf, rot: 0, cp: ph.P.cp }); return clipPendRun(); }); await p.waitForTimeout(500);
  console.log('C duplicita: nových', await p.evaluate(n0 => S.photos.length - n0, n0), 'fronta', JSON.stringify(await pend()));
  // D) 5 chyb → stuck, záznam zůstane; clipSweep ho dál zná
  await p.evaluate(() => { window.__fail = true; clipPendAdd({ src: 'S9', log: true, film: 'P400', rot: 0, cp: {} }); });
  for (let i = 0; i < 6; i++) { await p.evaluate(() => clipPendRun()); await p.waitForTimeout(350); }
  console.log('D 5 chyb', JSON.stringify(await pend()));
  // E) natáčení během obnovy: odpovědi podle ID se nepletou
  await p.evaluate(() => { window.__fail = false; window.__slow = 1200; clipPendRun(true); }); await p.waitForTimeout(100);
  await p.evaluate(() => captureNativeClip()); await p.waitForTimeout(1800);
  console.log('E souběh', JSON.stringify(await pend()), 'nových', await p.evaluate(n0 => S.photos.length - n0, n0), 'čeká', await p.evaluate(() => Object.keys(NCLIP.waits).length));
  console.log('log', await p.evaluate(() => __log.join(' ')));
  console.log('chyby', errs); await b.close();
})();
