// Nativní intro, O appce a Novinky (NativeIntro / NativeAbout.swift): web s QNATIVE.nintro/nabout/nnews nehraje intro, pošle ready, menu O appce a Novinky jdou do appky, Úsporné animace z appky.   node tnintro.js
const { chromium } = require('playwright-core');
(async () => {
  const b = await chromium.launch({ channel: 'chrome' });
  const out = [], ok = (n, v) => { out.push((v ? 'OK  ' : 'CHYBA ') + n); return v; };
  for (const nat of [1, 0]) {
    const c = await b.newContext({ serviceWorkers: 'block', viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, hasTouch: true, isMobile: true });
    const p = await c.newPage(), errs = [];
    p.on('pageerror', e => errs.push(e.message));
    await p.addInitScript(nat => { localStorage.setItem('qamera.introSeen', '"0.17"'); localStorage.setItem('qamera.newsSeen', '"0.17"');
      window.__msgs = []; if (nat) { window.QNATIVE = { qstore: 1, nintro: 1, nabout: 1, nnews: 1 }; window.webkit = { messageHandlers: { qamera: { postMessage: m => window.__msgs.push(m) } } }; } }, nat);
    await p.goto('http://localhost:8765/docs/preview/'); await p.waitForTimeout(1200);
    const a = await p.evaluate(() => ({ intro: !!INTRO, ready: __msgs.some(m => m.kind === 'ready') }));
    if (nat) {
      ok('appka: bez webového intra, ready ' + JSON.stringify(a), !a.intro && a.ready);
      await p.waitForTimeout(1500);
      const n = await p.evaluate(() => ({ dom: !!document.querySelector('.newsmod'), m: __msgs.find(m => m.kind === 'news') }));
      ok('appka: novinky do appky (' + (n.m ? n.m.v + ', ' + n.m.items.length + ' položek' : '—') + '), bez DOM okna', !n.dom && n.m && n.m.items.length > 3);
      await p.evaluate(() => { const b = [...document.querySelectorAll('[data-k="about"]')][0]; if (b) b.click(); });
      const ab = await p.evaluate(() => ({ m: __msgs.some(m => m.kind === 'about'), sc: S.screen }));
      ok('appka: O appce → appka, web zůstane ' + JSON.stringify(ab), ab.m && ab.sc !== 'about');
      await p.evaluate(() => __qNc('sset', 'lowmo', true));
      const lw = await p.evaluate(() => ({ L: LOWMO, st: store.get('lowmo'), on: document.querySelector('#lowMo').classList.contains('on') }));
      ok('appka: úsporné animace z appky ' + JSON.stringify(lw), lw.L === true && lw.st === true && lw.on);
    } else {
      ok('web: intro hraje ' + JSON.stringify(a), a.intro);
      await p.waitForTimeout(5000);
      ok('web: novinky v DOM', await p.evaluate(() => !!document.querySelector('.newsmod')));
    }
    ok((nat ? 'appka' : 'web') + ': bez chyb JS ' + errs.join(' | '), !errs.length);
    await c.close();
  }
  console.log(out.join('\n')); console.log(out.filter(x => x.startsWith('OK')).length + '/' + out.length);
  await b.close();
})();
