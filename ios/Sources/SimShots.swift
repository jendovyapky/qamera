import UIKit
import UniformTypeIdentifiers
import AVFoundation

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
            let rec: [String: Any] = ["id": NSNumber(value: rid), "kind": "import", "tags": ["import", "moje"], "date": NSNumber(value: now - Int64(i) * 13 * 3_600_000),
                                      "P": P, "blob": ["__n": bn, "t": "image/jpeg", "n": sz], "depth": NSNull(), "hl": NSNull(), "raw": NSNull(),
                                      "clip": NSNull(), "csrc": NSNull(), "cframe": NSNull(), "dng": NSNull(), "dngx": NSNull(), "dirty": i == 0]
            if let d = try? JSONSerialization.data(withJSONObject: rec) { _ = GalleryStore.putRecord(id, data: d) }
        }
        Ladeni.log("simulátor: galerie naplněná testovacími fotkami")
    }
    /// testovací klip 2 s (24 fps, číslo snímku přes obraz) – originál = běžné video; orphan = jen originál bez klipu v galerii
    static func seedClip(orphan: Bool = false) {
        let src = orphan ? "SIM-ORPHAN" : "SIM-CLIP"
        guard !FileManager.default.fileExists(atPath: ClipStore.url(src).path) else { return }
        try? FileManager.default.createDirectory(at: ClipStore.dir, withIntermediateDirectories: true)
        let u = ClipStore.url(src), W = 720, H = 1280
        guard let j = scene(W, H, 3), let bg = UIImage(data: j), let w = try? AVAssetWriter(outputURL: u, fileType: .mov) else { return }
        let i = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: W, AVVideoHeightKey: H])
        let ad = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: i, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: W, kCVPixelBufferHeightKey as String: H])
        w.add(i); w.startWriting(); w.startSession(atSourceTime: .zero)
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1
        for k in 0..<48 {
            var pb: CVPixelBuffer?
            guard let pool = ad.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb) == kCVReturnSuccess, let pb else { break }
            let im = UIGraphicsImageRenderer(size: CGSize(width: W, height: H), format: fmt).image { _ in
                bg.draw(in: CGRect(x: 0, y: 0, width: W, height: H))
                ("\(k)" as NSString).draw(at: CGPoint(x: 60, y: 90), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 220), .foregroundColor: UIColor.white])
            }
            CVPixelBufferLockBaseAddress(pb, [])
            if let c = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: W, height: H, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                 bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), let cg = im.cgImage { c.draw(cg, in: CGRect(x: 0, y: 0, width: W, height: H)) }
            CVPixelBufferUnlockBaseAddress(pb, [])
            while !i.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.002) }
            ad.append(pb, withPresentationTime: CMTime(value: CMTimeValue(k), timescale: 24))
        }
        i.markAsFinished()
        let sem = DispatchSemaphore(value: 0); w.finishWriting { sem.signal() }; sem.wait()
        if orphan { try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: u.path); return }
        let rid = Int64(Date().timeIntervalSince1970 * 1000) * 10 + 9, id = String(rid), cn = "\(id)-clip-sim.mp4", bn = "\(id)-blob-sim.jpg"
        guard let cu = GalleryStore.file(cn), (try? FileManager.default.copyItem(at: u, to: cu)) != nil, let bs = GalleryStore.putData(bn, j) else { return }
        var P = FilmParams.db.def; var cp = P; cp["film"] = nil
        P["film"] = "NONE"; P["cf"] = "P400"; P["clog"] = false; P["cp"] = cp; P["crot"] = 0
        let rec: [String: Any] = ["id": NSNumber(value: rid), "kind": "klip", "tags": ["klip", "video", "import"], "date": NSNumber(value: rid / 10), "P": P,
                                  "blob": ["__n": bn, "t": "image/jpeg", "n": bs], "clip": ["__n": cn, "t": "video/mp4", "n": 1], "csrc": src, "cframe": NSNull(),
                                  "depth": NSNull(), "hl": NSNull(), "raw": NSNull(), "dng": NSNull(), "dngx": NSNull(), "dirty": false]
        if let d = try? JSONSerialization.data(withJSONObject: rec) { _ = GalleryStore.putRecord(id, data: d) }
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
