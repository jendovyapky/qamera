// Opravy z auditu 1. 12.: mazání / vrácení podle identity, hromadné vrácení, zápis IndexedDB, RAW / KLIP podle skutečné cesty, Half × Double
// node taudit.js → výpis OK / CHYBA
const { chromium } = require('playwright-core');
(async () => {
  const b = await chromium.launch({ channel: 'chrome', args: ['--use-gl=angle'] });
  const p = await b.newPage({ serviceWorkers: 'block', viewport: { width: 390, height: 844 } });
  const errs = []; p.on('pageerror', e => errs.push(e.message));
  await p.goto('http://localhost:8765/docs/preview/'); await p.waitForTimeout(3500);
  const r = await p.evaluate(async () => {
    const out = [], ok = (n, c, x) => out.push((c ? 'OK    ' : 'CHYBA ') + n + (x ? '  ' + x : '')), wait = ms => new Promise(r => setTimeout(r, ms));
    const mkp = n => { const c = mk(40, 30); c.getContext('2d').fillRect(0, 0, 9, 9); const ph = addPhoto(c, DEF(), 'photo', [], false, 9e8 + n.charCodeAt(0)); ph.saved = true; return ph; };
    const names = () => S.photos.filter(x => x.id > 9e8 && x.id < 9e8 + 200).map(x => String.fromCharCode(x.id - 9e8)).join('');
    const idbHas = async id => { const db = await idb(); return new Promise(res => { const q = db.transaction('photos').objectStore('photos').get(id); q.onsuccess = () => res(!!q.result); q.onerror = () => res(false); }); };
    // zápis čeká na transakci
    const C0 = mkp('C'), B0 = mkp('B'), A0 = mkp('A'); // addPhoto dává dopředu → A B C
    ok('dbPut vrací výsledek transakce', (await dbPut(A0)) === true && (await dbPut(B0)) === true && (await dbPut(C0)) === true);
    ok('pořadí A B C', names() === 'ABC', names());
    // dva rychlé požadavky na smazání (A, pak B za 100 ms) – smaže se A a B, ne C
    deletePhoto(A0); await wait(100); deletePhoto(B0); await wait(400);
    ok('rychlé mazání A a B nechá C', names() === 'C', names());
    ok('úložiště se před vypršením nesmaže', await idbHas(9e8+65) && await idbHas(9e8+66));
    delUndo(B0, { i: 0, prev: null, next: C0 }); delUndo(A0, { i: 0, prev: null, next: B0 });
    ok('vrácení podle sousedů', names() === 'ABC', names());
    await wait(7300); ok('po vrácení zůstanou data v úložišti', await idbHas(9e8+65) && await idbHas(9e8+66));
    // „Vrátit“ před doběhnutím animace
    deletePhoto(C0); await wait(80); delUndo(C0, slotOf(C0)); await wait(300);
    ok('Vrátit do 230 ms fotku nesmaže', names() === 'ABC' && !PDEL.has(9e8+67), names());
    // hromadné: smazat A+B, mezitím přidat D, vrátit → D zůstane
    deleteMany([A0, B0]); const D0 = mkp('D'); await wait(50);
    document.querySelector('#toast button').click(); await wait(50);
    ok('hromadné Vrátit nezahodí nově přidanou', names() === 'ABDC', names());
    // smazání po vypršení opravdu smaže
    deletePhoto(D0); await wait(7600); ok('po vypršení se smaže i z úložiště', !(await idbHas(9e8+68)) && names() === 'ABC', names());
    // RAW / KLIP podle skutečné cesty
    window.QNATIVE = { clip: 1, raw: 1, rawf: 0 }; CAM.live = true; CAM.nat = true; CAM.nlog = true; CAM.facing = 'environment';
    $('#tClip').hidden = false; $('#tRaw').hidden = false; S.nraw = true; S.nclip = false; S.timeIdx = 0; S.dbl = false; setFmt('35', true);
    ok('RAW svítí na zadní kameře', capPath() === 'raw' && $('#tRaw').classList.contains('on'));
    setFmt('half', true); ok('RAW + Half: RAW tlumený', capPath() !== 'raw' && $('#tRaw').classList.contains('wait') && !$('#tRaw').classList.contains('on'), capPath());
    setFmt('35', true); S.timeIdx = 3; updLcd(); ok('RAW + dlouhý čas: long, RAW tlumený', capPath() === 'long' && $('#tRaw').classList.contains('wait') && $('#lModeV').textContent !== 'FOTO');
    S.timeIdx = 0; S.nclip = true; updLcd(); ok('KLIP zadní: klip', capPath() === 'clip' && $('#tClip').classList.contains('on') && $('#lModeV').textContent === 'KLIP');
    S.timeIdx = 3; updLcd(); ok('KLIP + dlouhý čas: spoušť není slow', capPath() === 'clip' && !$('#shutter').classList.contains('slow'));
    S.timeIdx = 0; CAM.facing = 'user'; updLcd(); ok('KLIP + přední: tlumený, ne foto', capPath() !== 'clip' && $('#tClip').classList.contains('wait'));
    let shot = false; const fc = window.finishCapture; window.captureNativeRaw = () => { shot = true; }; await capture(); await wait(50);
    ok('spoušť s nemožným klipem nefotí', !shot && /Klip/.test($('#toast').textContent), $('#toast').textContent);
    CAM.facing = 'environment'; S.nclip = false;
    // Half × Double
    setFmt('half', true); S.dbl = false; document.querySelector('[data-k="dbl"]') ? document.querySelector('[data-k="dbl"]').click() : null;
    S.dbl = true; setFmt('half', true); ok('Half vypne Double', !S.dbl && S.fmt === 'half');
    // ISO (push) – hledáček v Metalu dostane hodnoty i s push
    const U = []; for (const i of [0, 3, 4, 3]) { S.isoIdx = i; U.push(!!clipUni(camParams(), null, 720, 960, 1)); }
    ok('shader appky dostane hodnoty i s ISO push', U.every(Boolean), U.join());
    return out; });
  console.log(r.join('\n')); console.log('chyby', errs); await b.close();
})();
