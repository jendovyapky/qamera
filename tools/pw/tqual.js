// Kvalita ve foťáku: node tqual.js out → Pomůcky (KVALITA, ZÁBĚR, řádek s formátem) ve FOTO a KLIP, pásek s kvalitou,
// zpráva RAW (bayer / mp48) a klipu (uhd). Podvržený most + odpověď kamery appky. Vždy serviceWorkers: 'block'.
const { chromium } = require('playwright-core');
(async () => {
  const out = process.argv[2] || 'qual';
  const b = await chromium.launch({ channel: 'chrome', args: ['--use-gl=angle'] });
  const p = await b.newPage({ serviceWorkers: 'block', viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, hasTouch: true, isMobile: true });
  const errs = []; p.on('pageerror', e => errs.push(String(e)));
  await p.addInitScript(() => { window.__msgs = []; window.QNATIVE = { raw: 1, clip: 1, crec: 1, og: 1, uhd: 1, tele: 4 };
    window.webkit = { messageHandlers: { qamera: { postMessage(m) { window.__msgs.push(m); } } } }; });
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(4500);
  await p.evaluate(() => document.querySelectorAll('#intro, .intro').forEach(e => e.remove()));
  const ok = [], bad = [];
  const chk = (c, t) => (c ? ok : bad).push(t);
  // podvržená kamera appky (jako po startu): 4K log, 48 Mpx fotky, open gate umí
  await p.evaluate(() => { CAM.nat = true; CAM.live = true; CAM.nlog = true; NCAM.info = { fw: 3840, fh: 2160, og: false, ogAvail: true, photo: [[4032, 3024], [8064, 6048], [5712, 4284]] }; updPop(); camUi(); });
  await p.click('#toolsBtn'); await p.waitForTimeout(400);
  let st = await p.evaluate(() => ({ info: $('#qInfo').textContent, qh: $('#popQ').hidden, og: $('#tOg').hidden, k4: $('#t4k').hidden, path: capPath(), strip: $('#ctxA').textContent }));
  console.log('FOTO', JSON.stringify(st));
  chk(!st.qh && !st.og && st.k4, 'FOTO: kvalita a open gate vidět, 4K ne');
  chk(/PRORAW 12 → 3:4 2268×3024/.test(st.info), 'FOTO P12 info ' + st.info);
  chk(/P12/.test(st.strip), 'pásek P12');
  await p.screenshot({ path: out + '_foto.png' });
  await p.click('#popQ button[data-q="p48"]'); await p.waitForTimeout(200);
  st = await p.evaluate(() => $('#qInfo').textContent); console.log('P48', st);
  chk(/PRORAW 48 → 3:4 4536×6048 · galerie 4096/.test(st), 'P48 info');
  await p.click('#popQ button[data-q="raw"]'); await p.waitForTimeout(200);
  // spoušť RAW → zpráva mostu
  await p.evaluate(() => $('#toolsBtn').click());
  await p.evaluate(() => { window.__msgs = []; try { captureNativeRaw && captureNativeRaw(); } catch (e) { window.__e = String(e); } });
  await p.waitForTimeout(500);
  const rm = await p.evaluate(() => (window.__msgs.find(m => m.kind === 'raw') || null));
  console.log('RAW msg', JSON.stringify(rm));
  chk(rm && rm.bayer === true && rm.mp48 === false, 'RAW zpráva bayer');
  // KLIP
  await p.evaluate(() => { NRAW.wait = null; S.busy = null; CAM.live = true; CAM.nat = true; CAM.switching = false; setMode('KLIP'); updPop(); });
  await p.waitForTimeout(400); await p.evaluate(() => { if (!$('#qPop').classList.contains('on')) $('#toolsBtn').click(); }); await p.waitForTimeout(400);
  st = await p.evaluate(() => ({ info: $('#qInfo').textContent, qh: $('#popQ').hidden, k4: $('#t4k').hidden, k4t: $('#t4k em').textContent }));
  console.log('KLIP', JSON.stringify(st));
  chk(st.qh && !st.k4 && /VIDEO 16:9 → KLIP 1080×1920/.test(st.info), 'KLIP 1080');
  await p.evaluate(() => $('#t4k').click()); await p.waitForTimeout(200);
  st = await p.evaluate(() => ({ info: $('#qInfo').textContent, k4t: $('#t4k em').textContent, og: ogEff() + '/' + S.og + '/' + camMode() }));
  chk(/KLIP 2160×3840/.test(st.info) && st.k4t === '4K', 'KLIP 4K ' + st.info + ' ' + st.k4t + ' og=' + st.og);
  await p.screenshot({ path: out + '_klip.png' });
  // open gate zapnout → 4K neplatí
  await p.evaluate(() => { S.og = true; NCAM.info = Object.assign(NCAM.info, { fw: 1920, fh: 1440, og: true }); updPop(); });
  st = await p.evaluate(() => ({ info: $('#qInfo').textContent, k4t: $('#t4k em').textContent }));
  console.log('OG', JSON.stringify(st));
  chk(/OPEN GATE 4:3 → KLIP 1440×1920/.test(st.info) && st.k4t === '1440P', 'KLIP open gate plné');
  await p.evaluate(() => $('#t4k').click()); st = await p.evaluate(() => ({ info: $('#qInfo').textContent, k4t: $('#t4k em').textContent }));
  chk(/KLIP 1080×1440/.test(st.info) && st.k4t === '1080P', 'KLIP open gate 1080 ' + st.info);
  await p.screenshot({ path: out + '_og.png' });
  await p.evaluate(() => __qOrient(90)); st = await p.evaluate(() => $('#qInfo').textContent); console.log('NA ŠÍŘKU', st);
  chk(/KLIP 1440×1080 NA ŠÍŘKU/.test(st), 'na šířku ' + st);
  console.log('OK', ok.length, 'CHYBY', bad.length ? '\n - ' + bad.join('\n - ') : 0);
  console.log(errs.length ? 'JS CHYBY ' + errs.join('\n') : 'bez JS chyb');
  await b.close();
})();
