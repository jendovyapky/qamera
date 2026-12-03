// Tvary Blob karty pro nativní appku: každý tvar z webu (shapeSvg) → maska PNG 800×1000 (bílá = tvar) do ios/Blob/<id>.png
// + katalog ios/Sources/BlobData.swift (id, kategorie). Po změně tvarů v docs/preview/index.html pustit znovu (server na :8765).
const { chromium } = require('playwright-core'); const fs = require('fs'); const path = require('path');
(async () => {
  const b = await chromium.launch({ channel: 'chrome' });
  const c = await b.newContext({ serviceWorkers: 'block', viewport: { width: 390, height: 844 } }), p = await c.newPage();
  await p.goto('http://localhost:8765/docs/preview/#nahled'); await p.waitForTimeout(2500);
  const out = path.join(__dirname, '../../ios/Blob'); fs.mkdirSync(out, { recursive: true });
  for (const f of fs.readdirSync(out)) if (f.endsWith('.png')) fs.unlinkSync(path.join(out, f));
  const list = await p.evaluate(() => SHAPES.filter(s => !s.rnd && s.k !== 'draw' && s.k !== 'img').map(s => ({ k: s.k, s: s.s || 0, f: s.f || '', v: s.v || '', n: s.n || 0 })));
  const ids = []; const seen = new Set();
  for (let i = 0; i < list.length; i++) {
    const s = list[i]; let id = [s.k, s.s, s.f].filter(x => x !== '' && x !== 0).join('-'); while (seen.has(id)) id += 'x'; seen.add(id);
    const png = await p.evaluate(async (i) => {
      const sh = SHAPES.filter(s => !s.rnd && s.k !== 'draw' && s.k !== 'img')[i];
      const svg = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 125" width="800" height="1000"><defs><filter id="bsoft" x="-20%" y="-20%" width="140%" height="140%"><feGaussianBlur stdDeviation="2.4"/></filter></defs><rect width="100" height="125" fill="#000"/>${shapeSvg(sh, '#fff', '#000', 'bsoft')}</svg>`;
      const url = URL.createObjectURL(new Blob([svg], { type: 'image/svg+xml' })), img = new Image(); img.src = url; await img.decode();
      const cv = document.createElement('canvas'); cv.width = 800; cv.height = 1000; const g = cv.getContext('2d'); g.drawImage(img, 0, 0); URL.revokeObjectURL(url);
      return cv.toDataURL('image/png').split(',')[1];
    }, i);
    fs.writeFileSync(path.join(out, id + '.png'), Buffer.from(png, 'base64')); ids.push({ id, k: s.k });
  }
  const scat = await p.evaluate(() => SCAT);
  const cats = Object.fromEntries(Object.entries(scat).map(([k, v]) => [k, v]));
  const sw = `// Vygenerováno tools/pw/genblob.js z webu (SHAPES, SCAT) – neupravovat ručně
enum BlobData {
    /// tvary v pořadí webu: id = jméno masky v Blob/<id>.png, k = druh (kategorie)
    static let shapes: [(id: String, k: String)] = [
${ids.map(x => `        ("${x.id}", "${x.k}"),`).join('\n')}
    ]
    static let cats: [String: [String]] = [
${Object.entries(cats).map(([k, v]) => `        "${k}": [${v.map(x => `"${x}"`).join(', ')}],`).join('\n')}
    ]
}
`;
  fs.writeFileSync(path.join(__dirname, '../../ios/Sources/BlobData.swift'), sw);
  console.log(ids.length, 'tvarů');
  await b.close();
})();
