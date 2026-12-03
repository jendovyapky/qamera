import UIKit
import UniformTypeIdentifiers

/* Screenshoty ze simulátoru v CI: appka spuštěná s „-qshot <obrazovka>“ (UserDefaults z argumentů) přeskočí intro,
   naplní galerii syntetickými fotkami (jen když je prázdná – v simulátoru vždy) a otevře danou obrazovku.
   CI pak udělá `simctl io screenshot`. Na telefonu se nic z toho nespustí (argument tam nikdo nepředá). */
enum SimShots {
    static var name: String? { UserDefaults.standard.string(forKey: "qshot") }

    /// 6 syntetických fotek do galerie (obloha, slunce, budovy, pleť, barevné plošky), každá jiný film
    static func seed() {
        if let a = (try? JSONSerialization.jsonObject(with: GalleryStore.list())) as? [Any], !a.isEmpty { return }
        let films = ["P400", "G200", "C200", "V3-500T", "TX400", "NONE"]
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        for (i, f) in films.enumerated() {
            let portrait = i % 2 == 0
            let w = portrait ? 1200 : 1600, h = portrait ? 1600 : 1200
            guard let jpg = scene(w, h, i) else { continue }
            let rid = now * 10 + Int64(i), id = String(rid)
            let bn = "\(id)-blob-sim.jpg"
            guard let sz = GalleryStore.putData(bn, jpg) else { continue }
            var P = FilmParams.db.def; P["film"] = f
            let rec: [String: Any] = ["id": NSNumber(value: rid), "kind": "import", "tags": ["import", "moje"], "date": NSNumber(value: now - Int64(i) * 3_600_000),
                                      "P": P, "blob": ["__n": bn, "t": "image/jpeg", "n": sz], "depth": NSNull(), "hl": NSNull(), "raw": NSNull(),
                                      "clip": NSNull(), "csrc": NSNull(), "cframe": NSNull(), "dng": NSNull(), "dngx": NSNull(), "dirty": i == 0]
            if let d = try? JSONSerialization.data(withJSONObject: rec) { _ = GalleryStore.putRecord(id, data: d) }
        }
        Ladeni.log("simulátor: galerie naplněná testovacími fotkami")
    }
    static func sampleJPEG() -> Data? { scene(1200, 900, 7) }

    static func scene(_ w: Int, _ h: Int, _ k: Int) -> Data? {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let W = CGFloat(w), H = CGFloat(h), hue = CGFloat(k) * 0.13
        func col(_ h: CGFloat, _ s: CGFloat, _ b: CGFloat) -> CGColor { UIColor(hue: h.truncatingRemainder(dividingBy: 1), saturation: s, brightness: b, alpha: 1).cgColor }
        // obloha (y nahoru = horní část obrázku)
        let sky = CGGradient(colorsSpace: cs, colors: [col(0.58 + hue * 0.1, 0.55, 0.95), col(0.08 + hue * 0.05, 0.35, 1)] as CFArray, locations: [0, 1])!
        c.drawLinearGradient(sky, start: CGPoint(x: 0, y: H), end: CGPoint(x: 0, y: H * 0.45), options: [.drawsAfterEndLocation])
        // slunce
        c.setFillColor(col(0.12, 0.2, 1)); c.fillEllipse(in: CGRect(x: W * 0.68, y: H * 0.72, width: W * 0.12, height: W * 0.12))
        // zem
        c.setFillColor(col(0.25 + hue * 0.2, 0.45, 0.35)); c.fill(CGRect(x: 0, y: 0, width: W, height: H * 0.45))
        // budovy
        for b in 0..<6 {
            let bx = W * (0.04 + CGFloat(b) * 0.16), bh = H * (0.18 + CGFloat((b * 37 + k * 11) % 23) / 70)
            c.setFillColor(col(0.05 + CGFloat(b) * 0.11 + hue, 0.35, 0.55 + CGFloat(b % 3) * 0.12))
            c.fill(CGRect(x: bx, y: H * 0.35, width: W * 0.13, height: bh))
            c.setFillColor(col(0.13, 0.5, 0.95))
            for wy in stride(from: H * 0.38, to: H * 0.35 + bh - 20, by: H * 0.05) { c.fill(CGRect(x: bx + W * 0.02, y: wy, width: W * 0.025, height: H * 0.025)) }
        }
        // postava: pleť + oblečení
        c.setFillColor(col(0.6 + hue, 0.6, 0.4)); c.fill(CGRect(x: W * 0.42, y: H * 0.05, width: W * 0.16, height: H * 0.3))
        c.setFillColor(col(0.07, 0.42, 0.85)); c.fillEllipse(in: CGRect(x: W * 0.44, y: H * 0.33, width: W * 0.12, height: W * 0.14))
        // barevné plošky (jako ColorChecker)
        let cols: [(CGFloat, CGFloat, CGFloat)] = [(0, 0.8, 0.8), (0.08, 0.8, 0.9), (0.15, 0.8, 0.9), (0.33, 0.7, 0.6), (0.55, 0.7, 0.8), (0.75, 0.6, 0.6), (0, 0, 0.95), (0, 0, 0.5), (0, 0, 0.12)]
        for (i, p) in cols.enumerated() {
            c.setFillColor(col(p.0, p.1, p.2)); c.fill(CGRect(x: W * 0.05 + CGFloat(i) * W * 0.04, y: H * 0.08, width: W * 0.035, height: W * 0.035))
        }
        guard let cg = c.makeImage() else { return nil }
        let d = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(d, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dst, cg, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        return CGImageDestinationFinalize(dst) ? d as Data : nil
    }
}
