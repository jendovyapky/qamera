// Světlo dnes: výpočet Slunce z webu (sunDay) pro různé dny a polohy; s GEN=1 zapíše ios/Tests/suncases.json pro CI (SunCalc.swift)
const { chromium } = require('playwright-core'); const fs = require('fs');
(async () => {
  const b = await chromium.launch({ channel: 'chrome' });
  const c = await b.newContext({ serviceWorkers: 'block', viewport: { width: 390, height: 844 }, timezoneId: 'Europe/Prague' }), p = await c.newPage();
  const errs = []; p.on('pageerror', e => errs.push(e.message));
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(2500);
  const cases = await p.evaluate(() => {
    const P = [[50.08, 14.43], [69.65, 18.96], [-33.87, 151.21], [0.3, 32.58], [78.22, 15.65], [40.71, -74.01]];
    const days = ['2026-01-15', '2026-03-20', '2026-06-21', '2026-09-23', '2026-12-02', '2026-12-21'];
    const out = [];
    for (const [lat, lng] of P) for (const d of days) {
      const D = sunDay(new Date(d + 'T12:00:00'), { lat, lng });
      out.push({ t0: D.t0, lat, lng, blueAm: D.blueAm, goldAm: D.goldAm, goldPm: D.goldPm, bluePm: D.bluePm, rise: D.rise, set: D.set,
        alt: [0, 333, 720, 1111, 1440].map(i => [i, D.alt[i]]), hm: hm(D.rise) });
    }
    return out;
  });
  const n = cases.filter(k => k.rise == null).length;
  console.log('případů', cases.length, 'bez východu', n, errs.length ? 'chyby ' + errs.join(' | ') : '');
  if (process.env.GEN) { fs.writeFileSync(__dirname + '/../../ios/Tests/suncases.json', JSON.stringify(cases)); console.log('suncases.json zapsán'); }
  await b.close();
})();
