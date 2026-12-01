// 0.18.73: Pomůcky s RAW volbami (12/48 Mpx, Uložit DNG) a okno Úložiště s podvrženým /__st/usage.  node tst73.js out
const { chromium } = require('playwright-core');
const out = process.argv[2] || '.';
(async () => {
  const b = await chromium.launch({ channel: 'chrome', args: ['--use-gl=angle', '--use-fake-ui-for-media-stream', '--use-fake-device-for-media-stream'] });
  const c = await b.newContext({ serviceWorkers: 'block', viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, hasTouch: true, isMobile: true, permissions: ['camera'] });
  const recs = new Map(), files = new Map(), DAY = 864e5, now = Date.now();
  let usage = null;
  await c.route('**/__st/**', r => { const q = r.request(), u = new URL(q.url()), m = q.method(), rest = decodeURIComponent(u.pathname.slice(6));
    const js = o => r.fulfill({ body: JSON.stringify(o), contentType: 'application/json' });
    if (rest === 'list') return r.fulfill({ body: '[' + [...recs.values()].join(',') + ']', contentType: 'application/json' });
    if (rest === 'usage') return js(usage);
    if (rest === 'heicprobe') return r.fulfill({ status: 404, body: '' });
    if (rest.startsWith('rec/') && m === 'PUT') { recs.set(rest.slice(4), q.postData()); return js({ ok: true }); }
    if (rest.startsWith('f/')) { const n = rest.slice(2); if (m === 'PUT') { files.set(n, { d: q.postDataBuffer(), heic: u.searchParams.get('heic') }); return js({ ok: true }); }
      return files.has(n) ? r.fulfill({ body: files.get(n).d, contentType: 'image/jpeg' }) : r.fulfill({ status: 404, body: '' }); }
    js({ ok: true }); });
  const p = await c.newPage(), errs = []; p.on('pageerror', e => errs.push(e.message));
  await p.addInitScript(() => { window.QNATIVE = { store: 1, raw: 2, clip: 1, cedit: 1, ncam: 0 }; window.__msgs = [];
    window.webkit = { messageHandlers: { qamera: { postMessage: m => window.__msgs.push(JSON.stringify(m)) } } }; });
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(4000);
  // fotka v úložišti appky (JPEG fallback, protože HEIC sonda selže)
  await p.evaluate(() => { const P = DEF(); P.film = 'P400'; keep(addPhoto(drawScene('les', 720, 960, 5), P, 'import', ['import'], true, uid())); }); await p.waitForTimeout(2500);
  console.log('soubory', [...files.entries()].map(([n, f]) => n.split('-')[1] + (f.heic ? '(heic)' : '')).join(','));
  // Pomůcky
  await p.evaluate(() => go('camera')); await p.waitForTimeout(1200);
  await p.click('#toolsBtn'); await p.waitForTimeout(600);
  console.log('RAW volby viditelné', await p.evaluate(() => [...document.querySelectorAll('.rawopt')].map(e => !e.hidden && e.offsetHeight > 0)));
  await p.click('#tRawMp'); await p.click('#tKeepDng'); await p.waitForTimeout(400);
  console.log('stav', await p.evaluate(() => [S.mp48, S.keepDng, $('#tRawMp em').textContent, $('#tKeepDng em').textContent]));
  await p.screenshot({ path: out + '/st73-pomucky.png' });
  // most RAW nese mp48 a keep
  console.log('raw zpráva', await p.evaluate(() => { const s = String(captureNativeRaw); return /mp48/.test(s) && /keep/.test(s); }));
  // Úložiště
  const id = await p.evaluate(() => { const ph = S.photos.find(x => x.saved); ph.dng = { __n: ph.id + '-dng-x.dng', n: 25e6 }; ph.csrc = 'S1'; return ph.id; });
  usage = { by: { blob: 5.2e6, hl: 1e5, depth: 2e5, clip: 3.1e7, cframe: 1e5, rec: 2e4, dng: 25e6 }, per: { [id]: { dng: [25e6, now - 40 * DAY], clip: [3.1e7, now - 20 * DAY] } },
    klipy: [{ id: 'S1', n: 9e7, t: now - 20 * DAY }, { id: 'S2', n: 4e7, t: now }], ladeni: 4e6, tmp: 1e6, free: 3.2e10 };
  await p.evaluate(() => go('gallery')); await p.waitForTimeout(800);
  await p.evaluate(() => openStorage()); await p.waitForTimeout(900);
  console.log('úložiště', await p.evaluate(() => [...document.querySelectorAll('#actSheet .strow')].map(r => r.innerText.replace(/\n/g, ' | ')).join(' ## ')));
  console.log('tlačítka', await p.evaluate(() => [...document.querySelectorAll('#actSheet [data-a]')].map(b => b.innerText).join(' ## ')));
  await p.screenshot({ path: out + '/st73-uloziste.png' });
  // smazat staré DNG → zpráva až po 8 s, fotka přijde o dng
  await p.click('#actSheet [data-a=olddng]'); await p.waitForTimeout(500);
  console.log('dng po smazání', await p.evaluate(i => !!S.photos.find(x => x.id === i).dng, id));
  console.log('chyby', errs.length ? errs : 'žádné');
  await b.close();
})();
