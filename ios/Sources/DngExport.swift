import CoreGraphics
import CoreImage
import ImageIO
import Metal
import UniformTypeIdentifiers

/// Fotka z uloženého DNG („Uložit DNG“) bez 8bitového mezikroku:
/// - mode "film" (export): DNG → RawDevelop.developFloat (stejná expozice a srovnání na hledáček jako fotka v galerii, ve float)
///   → výřez hledáčku, zrcadlo, natočení telefonu (jako při focení ve webu) → ořez a otočení z editoru (stejná matematika jako
///   qToUv ve webu) → filmový shader v Metalu (hodnoty z webu, shaderUni) → JPEG.
/// - mode "src" (pokus): stejné DNG vyvolané znovu (clean = RAW filtr na nule) → JPEG + mapa světel jako při focení,
///   výřez a natočení udělá web stejně jako u nové fotky.
enum DngExport {
    static func run(_ m: [String: Any]) throws -> [String: String] {
        guard let name = m["file"] as? String, let url = GalleryStore.file(name), let data = try? Data(contentsOf: url) else {
            throw QError(message: "DNG u fotky chybí")
        }
        let id = (m["id"] as? Int) ?? 0, clean = (m["clean"] as? Bool) ?? false
        let x = (m["x"] as? [String: Any]) ?? [:]
        let noev = (m["noev"] as? Bool) ?? false, ev = noev ? 0 : ((x["ev"] as? Double) ?? 0)
        let gains = ((x["gains"] as? [Double]) ?? [1, 1, 1]).map { Float($0) }
        let t0 = Date()
        try? FileManager.default.createDirectory(at: RawCapture.dir, withIntermediateDirectories: true)
        let tag = "dx-\(Int(t0.timeIntervalSince1970 * 1000) % 100000000)-\(id)"

        if (m["mode"] as? String) == "src" {
            let o = try RawDevelop.develop(data, maxSide: 4096, denoise: false, fixedEV: ev, clean: clean)
            var files = ["jpg": tag + ".jpg"]
            try o.jpg.write(to: RawCapture.dir.appendingPathComponent(tag + ".jpg"))
            if let hl = o.hl { try hl.write(to: RawCapture.dir.appendingPathComponent(tag + "-hl.png")); files["hl"] = tag + "-hl.png" }
            Ladeni.log("DNG znovu\(clean ? " čistě" : "")\(noev ? " bez EV (jen baseline)" : "") ev=\(String(format: "%.2f", ev)) \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
            return files
        }

        // 1) vyvolání ve float; větší výřez hledáčku = vyvolat větší, ať má výřez stejné rozlišení jako fotka v galerii
        let cw = max(0.05, min(1, (x["cw"] as? Double) ?? 1)), ch = max(0.05, min(1, (x["ch"] as? Double) ?? 1))
        let dev = Double((x["dev"] as? Int) ?? 4096)
        let big = ((m["max"] as? Int) ?? 4096) > 4096   // velký export: vyvolat v plném rozlišení DNG
        let ms = big ? 16384 : Int(min(5120, dev / max(cw, ch)))
        var img = try RawDevelop.developFloat(data, maxSide: ms, ev: ev, gains: gains, denoise: false, clean: clean, wide: (x["p3"] as? Bool) ?? false)
        let E = img.extent
        // 2) výřez hledáčku (uprostřed), zrcadlo přední kamery, natočení telefonu (rotCanvas ve webu = po směru hodin)
        let vw = (E.width * cw).rounded(), vh = (E.height * ch).rounded()
        img = img.cropped(to: CGRect(x: E.minX + (E.width - vw) / 2, y: E.minY + (E.height - vh) / 2, width: vw, height: vh))
        img = img.transformed(by: CGAffineTransform(translationX: -img.extent.minX, y: -img.extent.minY))
        if (x["mir"] as? Bool) ?? false { img = img.transformed(by: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: vw, ty: 0)) }
        let rot = (x["rot"] as? Double) ?? 0
        if rot != 0 {
            img = img.transformed(by: CGAffineTransform(rotationAngle: CGFloat(-rot * .pi / 180)))
            let r = img.extent
            img = img.transformed(by: CGAffineTransform(translationX: -r.minX, y: -r.minY)).cropped(to: CGRect(x: 0, y: 0, width: r.width.rounded(), height: r.height.rounded()))
        }
        var W1 = Double(img.extent.width), H1 = Double(img.extent.height)
        let galW = big ? W1 : W1 * dev / Double(ms) // šířka fotky v galerii (web počítá výstup z ní)
        // 3) ořez z editoru: výstup jako renderFull ve webu
        let cr = (m["crop"] as? [String: Any]) ?? [:]
        let mx = Double((m["max"] as? Int) ?? 4096)
        let ar = ((cr["ar"] as? Double) ?? 0) > 0 ? (cr["ar"] as! Double) : W1 / H1
        var ow = (min(galW, mx)).rounded(), oh = (ow / ar).rounded()
        if oh > mx { oh = mx; ow = (oh * ar).rounded() }
        let z = max(0.01, (cr["s"] as? Double) ?? 1), offX = (cr["x"] as? Double) ?? 0, offY = (cr["y"] as? Double) ?? 0
        let th = ((cr["rot"] as? Double) ?? 0) * .pi / 180, cs = cos(th), sn = sin(th)
        // zmenšit předem Lanczosem, ať transformace nevzorkuje přes mnoho pixelů
        do {
            let sAR = W1 / H1, dAR = ow / oh, covY = dAR > sAR ? sAR / dAR : 1
            let k = z * oh / (H1 * covY)
            if k < 0.9 { img = img.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: k, kCIInputAspectRatioKey: 1])
                let r = img.extent; img = img.transformed(by: CGAffineTransform(translationX: -r.minX, y: -r.minY)); W1 = Double(r.width); H1 = Double(r.height) }
        }
        let sAR = W1 / H1, dAR = ow / oh
        let cov = dAR > sAR ? (1.0, sAR / dAR) : (dAR / sAR, 1.0)
        // výstupní pixel o (osa y nahoru jako WebGL s FLIP_Y i Core Image) → pixel zdroje: H1·R·diag(cov.x·sAR/(z·ow), cov.y/(z·oh))·o + t
        let sx = cov.0 * sAR / (z * ow), sy = cov.1 / (z * oh)
        let m00 = H1 * cs * sx, m01 = H1 * sn * sy, m10 = -H1 * sn * sx, m11 = H1 * cs * sy
        let tx = (0.5 + offX) * W1 - (m00 * ow / 2 + m01 * oh / 2), ty = (0.5 + offY) * H1 - (m10 * ow / 2 + m11 * oh / 2)
        let fwd = CGAffineTransform(a: m00, b: m10, c: m01, d: m11, tx: tx, ty: ty)
        let outR = CGRect(x: 0, y: 0, width: ow, height: oh)
        let src = img.clampedToExtent().transformed(by: fwd.inverted()).cropped(to: outR)
        // 4) filmový shader v Metalu
        guard let uni = m["uni"] as? [String: Any], let fs = FilmShader() else { throw QError(message: "Metal tu nejde") }
        fs.configure(uni)
        guard fs.ready else { throw QError(message: "chybí hodnoty filmu") }
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Int(ow), height: Int(oh), mipmapped: false)
        td.usage = [.renderTarget, .shaderRead]; td.storageMode = .shared
        guard let out = fs.gpu.dev.makeTexture(descriptor: td), let cb = fs.gpu.queue.makeCommandBuffer() else { throw QError(message: "není paměť na výstup") }
        try fs.encode(src, log: false, mirror: false, zoom: 1, time: 0, maxSide: CGFloat(max(ow, oh)) + 1, out: out, cb: cb, still: true)
        cb.commit(); cb.waitUntilCompleted()
        if cb.status == .error { throw QError(message: "Metal: " + (cb.error?.localizedDescription ?? "chyba GPU")) }
        let w = Int(ow), h = Int(oh)
        var px = [UInt8](repeating: 0, count: w * h * 4)
        px.withUnsafeMutableBytes { out.getBytes($0.baseAddress!, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0) }
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let cg: CGImage? = px.withUnsafeMutableBytes { p in
            CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: srgb, bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue)?.makeImage()
        }
        guard let cg else { throw QError(message: "obrázek se nepodařilo složit") }
        let jd = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(jd, UTType.jpeg.identifier as CFString, 1, nil) else { throw QError(message: "JPEG nejde") }
        CGImageDestinationAddImage(dst, cg, [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
        guard CGImageDestinationFinalize(dst) else { throw QError(message: "JPEG se nepodařilo uložit") }
        try (jd as Data).write(to: RawCapture.dir.appendingPathComponent(tag + ".jpg"))
        Ladeni.log("export z DNG\(clean ? " čistě" : "") \(w)x\(h) z \(Int(E.width))x\(Int(E.height)) ev=\(String(format: "%.2f", ev)) ořez s\(String(format: "%.2f", z)) rot\(String(format: "%.1f", th * 180 / .pi)) LUT \((uni["lut"] as? String) ?? "–") · \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
        return ["jpg": tag + ".jpg"]
    }
}
