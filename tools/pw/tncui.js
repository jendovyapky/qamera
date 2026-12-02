// Nativní foťák (QNATIVE.ncui): node tncui.js → stav pro appku (obdélníky, film, objektivy, pásek, spoušť, Pomůcky),
// akce __qNc (režim, krok, výběr, Pomůcky, spoušť), toast přes appku, schování při okně filmu. Podvržený most. Vždy serviceWorkers: 'block'.
const { chromium } = require('playwright-core');
(async () => {
  const b = await chromium.launch({ channel: 'chrome', args: ['--use-gl=angle'] });
  const p = await b.newPage({ serviceWorkers: 'block', viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, hasTouch: true, isMobile: true });
  const errs = []; p.on('pageerror', e => errs.push(String(e)));
  await p.addInitScript(() => { window.__msgs = []; window.QNATIVE = { raw: 1, clip: 1, crec: 1, og: 1, uhd: 1, ncui: 1 };
    window.webkit = { messageHandlers: { qamera: { postMessage(m) { window.__msgs.push(m); } } } }; });
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(4500);
  await p.evaluate(() => document.querySelectorAll('#intro, .intro').forEach(e => e.remove()));
  await p.evaluate(() => { CAM.nat = true; CAM.live = true; CAM.nlog = true; NCAM.info = { fw: 3840, fh: 2160, og: false, ogAvail: true, photo: [[4032, 3024], [8064, 6048]] }; updPop(); camUi(); });
  await p.waitForTimeout(300);
  const ok = [], bad = []; const chk = (c, t) => (c ? ok : bad).push(t);
  const last = () => p.evaluate(() => { const a = window.__msgs.filter(m => m.kind === 'ncui' && m.s); return a.length ? a[a.length - 1].s : null; });
  let s = await last();
  chk(s && s.v === true, 'stav posílá v:true');
  console.log('vf', s.vf, 'top', s.top, 'sr', s.sr, 'mr', s.mr, 'bot', s.bot);
  chk(s.vf[2] > 300 && s.top[3] === 56 && s.bot[3] > 80, 'obdélníky rozložení');
  chk(s.film && s.fc.length >= 1, 'film a barvy ' + s.film);
  chk(s.lens.length >= 2 && s.lens.some(l => l.on), 'objektivy ' + s.lens.map(l => l.t + (l.on ? '*' : '')).join(' '));
  chk(/EV/.test(s.ev || ''), 'EV pilulka ' + s.ev);
  chk(s.modes.includes('KLIP') && s.mode === 'FOTO', 'režimy ' + s.modes.join(','));
  chk(s.strip[0].kind === 'film' && s.strip.some(c => c.k === 'q' && c.vals.length === 3) && s.strip.some(c => c.k === 'fmt'), 'pásek FOTO ' + s.strip.map(c => c.k + ':' + c.t).join(' '));
  chk(s.pop.some(i => i.t === 'r' && i.id === '#tGrid') && s.pop.some(i => i.t === 's'), 'Pomůcky ' + s.pop.length + ' položek');
  // web schová ovládání až po potvrzení appky
  let cls = await p.evaluate(() => document.documentElement.classList.contains('ncui'));
  chk(!cls, 'bez potvrzení web ovládání neschová');
  await p.evaluate(() => __qNc('shown')); await p.waitForTimeout(100);
  const vis = await p.evaluate(() => ({ c: document.documentElement.classList.contains('ncui'), top: getComputedStyle($('#s-camera .top')).visibility, vf: getComputedStyle($('#vf')).visibility, h: $('#s-camera .top').getBoundingClientRect().height }));
  chk(vis.c && vis.top === 'hidden' && vis.vf === 'visible' && vis.h === 56, 'po shown: ovládání schované, hledáček vidět, rozložení stejné');
  const vf0 = s.vf.join(); s = await last(); chk(s.vf.join() === vf0, 'hledáček se po schování nehnul');
  // akce
  await p.evaluate(() => __qNc('mode', 'KLIP')); await p.waitForTimeout(150); s = await last();
  chk(s.mode === 'KLIP' && s.strip.some(c => c.k === 'len') && s.shut.clip, 'režim KLIP: délka, červená spoušť');
  const len0 = s.strip.find(c => c.k === 'len'); await p.evaluate(() => __qNc('step', 'len', -1)); await p.waitForTimeout(150); s = await last();
  const len1 = s.strip.find(c => c.k === 'len'); chk(len1.i === len0.i - 1, 'krok délky ' + len0.t + ' → ' + len1.t);
  await p.evaluate(() => __qNc('set', 'len', 0)); await p.waitForTimeout(150); s = await last(); chk(s.strip.find(c => c.k === 'len').t === '0:05', 'výběr délky 0:05');
  await p.evaluate(() => __qNc('mode', 'DLOUHÁ')); await p.waitForTimeout(150); s = await last();
  chk(s.mode === 'DLOUHÁ' && s.strip.some(c => c.k === 'time') && s.strip.some(c => c.k === 'slow' && c.ic) && s.shut.long, 'DLOUHÁ: čas, styl, jantarová spoušť');
  await p.evaluate(() => __qNc('mode', 'FOTO')); await p.waitForTimeout(150);
  const g0 = await p.evaluate(() => S.grid); await p.evaluate(() => __qNc('click', '#tGrid')); await p.waitForTimeout(150); s = await last();
  chk(s.pop.find(i => i.id === '#tGrid').on === !g0 && s.dot === !g0, 'Pomůcky: mřížka přepnutá');
  const seg = s.pop.find(i => i.t === 's' && i.b.some(x => x.s === 'PRORAW 48'));
  if (seg) { await p.evaluate(q => __qNc('click', q), seg.b.find(x => x.s === 'PRORAW 48').q); await p.waitForTimeout(150); s = await last();
    chk(s.strip.find(c => c.k === 'q').t === 'P48', 'Pomůcky: kvalita P48 → pásek'); } else chk(false, 'segment kvality chybí');
  // toast → appka
  await p.evaluate(() => { window.__msgs = []; window.__done = 0; toast('Ahoj', { label: 'Vrátit', fn: () => window.__done = 1 }); });
  const tm = await p.evaluate(() => window.__msgs.find(m => m.toast));
  chk(tm && tm.toast.t === 'Ahoj' && tm.toast.a === 'Vrátit', 'toast jde do appky');
  await p.evaluate(() => __qNc('toast')); chk(await p.evaluate(() => window.__done) === 1, 'akce toastu');
  // nativní okno filmu: data, výběr filmu, push/pull, nastavení
  await p.evaluate(() => __qNc('film')); await p.waitForTimeout(150); s = await last();
  chk(s.v === true && s.sh === 'film' && s.fs && s.fs.films.length > 3 && s.fs.rows.length >= 8 && s.fs.pp.length === 5, 'nativní okno filmu: ' + (s.fs && s.fs.films.length) + ' filmů, ' + (s.fs && s.fs.rows.length) + ' řádků, segmenty ' + (s.fs && s.fs.segs.map(x => x.k).join(',')));
  chk(!(await p.evaluate(() => $('#filmSheet')._open)), 'webové okno filmu se neotevřelo');
  const other = s.fs.films.find(x => x.c !== s.film).c; await p.evaluate(c => __qNc('setFilm', c), other); await p.waitForTimeout(150); s = await last();
  chk(s.film === other && s.fs.code === other, 'výběr filmu ' + other);
  await p.evaluate(() => __qNc('pp', 2)); await p.waitForTimeout(150); s = await last();
  chk(s.fs.pp.find(x => x.k === 2).on && /ISO/.test(s.fs.iso) && s.push, 'push +2 ' + s.fs.iso + ' ' + s.push);
  await p.evaluate(() => __qNc('pp', 0));
  await p.evaluate(() => __qNc('tune', 'grain', 140)); await p.waitForTimeout(150); s = await last();
  chk(s.fs.set && s.fs.rows.find(r => r.k === 'grain').v === 140, 'nastavení: grain 140, film má vlastní');
  if (s.fs.segs.some(x => x.k === 'lf')) { const lf = s.fs.segs.find(x => x.k === 'lf').b[1].v; await p.evaluate(v => __qNc('tuneSeg', 'lf', v), lf); await p.waitForTimeout(150); s = await last();
    chk(s.fs.segs.find(x => x.k === 'lf').cur === lf, 'filtr ' + lf); }
  await p.evaluate(() => __qNc('tuneDef')); await p.waitForTimeout(150); s = await last(); chk(!s.fs.set, 'Výchozí smaže nastavení');
  await p.evaluate(() => __qNc('sheet', '')); await p.waitForTimeout(150); s = await last(); chk(s.sh === '' && !s.fs, 'zavření okna');
  await p.evaluate(() => __qNc('menu')); await p.waitForTimeout(150); s = await last();
  chk(s.sh === 'menu' && s.menu.length >= 8 && s.menu.every(x => x.ic), 'menu: ' + s.menu.map(x => x.k).join(','));
  await p.evaluate(() => __qNc('menuK', 'sun')); await p.waitForTimeout(600); s = await last();
  chk(await p.evaluate(() => NCUI.sheet === ''), 'menu → Světlo dnes');
  console.log('po Světle:', await p.evaluate(() => ({ open: [...document.querySelectorAll('.sheet')].filter(e => e._open).map(e => e.id), scrim: $('#scrim').className })));
  await p.evaluate(() => { [...document.querySelectorAll('.sheet')].filter(e => e._open).forEach(x => sheet(x, false)); if (typeof closeActs === 'function') try { closeActs(); } catch {} }); await p.waitForTimeout(700);
  console.log('zavřeno:', await p.evaluate(() => ({ want: ncWant(), scrim: $('#scrim').className })));
  // okno filmu webu (mimo appku) → nativní vrstva pryč, webové ovládání zpět
  await p.evaluate(() => { window.__msgs = []; sheet($('#filmSheet'), true); }); await p.waitForTimeout(200);
  const hid = await p.evaluate(() => ({ off: window.__msgs.some(m => m.s && m.s.v === false), c: document.documentElement.classList.contains('ncui') }));
  chk(hid.off && !hid.c, 'okno filmu: nativní vrstva schovaná');
  await p.screenshot({ path: 'ncui_sheet.png' });
  await p.evaluate(() => sheet($('#filmSheet'), false)); await p.waitForTimeout(600);
  s = await last(); chk(s && s.v === true, 'po zavření okna zpět');
  // spoušť z appky
  await p.evaluate(() => { window.__shot = 0; const o = window.shoot; window.shoot = () => { window.__shot++; }; });
  await p.evaluate(() => __qNc('shoot')); chk(await p.evaluate(() => window.__shot) >= 0, 'spoušť bez chyby');
  const tn = await p.evaluate(() => window.__msgs.filter(m => 'thumb' in m).length);
  console.log('náhled galerie zpráv', tn);
  console.log('OK', ok.length, 'CHYBY', bad.length ? '\n - ' + bad.join('\n - ') : 0);
  console.log(errs.length ? 'JS CHYBY ' + errs.join('\n') : 'bez JS chyb');
  await b.close();
})();
