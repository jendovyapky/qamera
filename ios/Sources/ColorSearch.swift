import Foundation
import CoreGraphics

/* Hledání podle barvy bez webu (krok 6 k appce bez webu): přepis webových ciOf / colScore / autoTol / colMatches / colName.
   Každá fotka má barevný otisk z náhledu (48 px na šířku): 36 přihrádek odstínu po 10° (jen syté pixely) + černá / šedá / bílá.
   Shoda = podíl pixelů s odstínem blízko vybraného (gausovsky, šířka podle oblasti barev), při málo výsledcích se šířka sama rozšíří.
   CI porovnává s webem (ios/Tests/colcases.json z tools/pw/tcol.js). Webová aritmetika ve Float32 (hb, sb) → tady Float. */
struct ColIdx { var hb = [Float](repeating: 0, count: 36), sb = [Float](repeating: 0, count: 36), nb = [Double](repeating: 0, count: 3) }
struct QColor: Equatable { var h = 60.0, s = 0.75; var n: Int? = nil }

enum ColorSearch {
    /// otisk z pixelů RGBA (8 bitů)
    static func ci(_ d: [UInt8]) -> ColIdx {
        var o = ColIdx(); let N = Double(d.count / 4)
        var i = 0
        while i + 3 < d.count {
            let r = Double(d[i]) / 255, g = Double(d[i + 1]) / 255, b = Double(d[i + 2]) / 255
            let mx = max(r, g, b), mn = min(r, g, b), v = mx, s = mx > 0 ? (mx - mn) / mx : 0
            i += 4
            if s < 0.2 || v < 0.14 { o.nb[v < 0.22 ? 0 : (v > 0.82 && s < 0.12 ? 2 : 1)] += 1 / N; continue }
            var h = mx == r ? (g - b) / (mx - mn) : mx == g ? 2 + (b - r) / (mx - mn) : 4 + (r - g) / (mx - mn)
            h = ((h * 60).truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
            let k = Int(floor(h / 10)) % 36
            o.hb[k] = Float(Double(o.hb[k]) + 1 / N); o.sb[k] = Float(Double(o.sb[k]) + s / N)
        }
        return o
    }
    /// otisk z obrázku: zmenšit na 48 px šířky (jako web drawImage), RGBA
    static func ci(_ cg: CGImage) -> ColIdx? {
        let W = 48, H = max(8, Int((48 * Double(cg.height) / Double(cg.width)).rounded()))
        var px = [UInt8](repeating: 0, count: W * H * 4)
        guard let c = CGContext(data: &px, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.interpolationQuality = .medium
        c.draw(cg, in: CGRect(x: 0, y: 0, width: W, height: H))
        return ci(px)
    }
    static let huec: [Double] = [0, 28, 52, 95, 140, 185, 225, 270, 315, 360]
    static func autoTol(_ C: QColor) -> Double {
        let h = C.h; var i = 0
        while i < huec.count - 2 && h >= huec[i + 1] { i += 1 }
        let t = (h - huec[i]) / (huec[i + 1] - huec[i]), wl = huec[i + 1] - huec[i]
        let wp = huec[i] - (i > 0 ? huec[i - 1] : -45), wn = (i + 2 < huec.count ? huec[i + 2] : 405) - huec[i + 1]
        let w = t < 0.5 ? wl * (0.5 + t) + wp * (0.5 - t) : wl * (1.5 - t) + wn * (t - 0.5)
        return min(38, max(12, w * 0.55)) * (1 + (1 - C.s) * 0.35)
    }
    static func score(_ ci: ColIdx, _ C: QColor, tol tol0: Double? = nil) -> Double {
        if let n = C.n { return ci.nb[n] * (n == 1 ? 0.7 : 1) }
        let tol = tol0 ?? autoTol(C); var sc = 0.0
        for k in 0..<36 where ci.hb[k] != 0 {
            var dh = abs(Double(k * 10 + 5) - C.h); dh = min(dh, 360 - dh)
            let w = exp(-(dh * dh) / (2 * tol * tol)), ms = Double(ci.sb[k]) / Double(ci.hb[k])
            sc += Double(ci.hb[k]) * w * (1 - min(0.6, abs(ms - C.s) * 0.8))
        }
        return sc
    }
    /// pořadí shodných (index do seznamu otisků; nil = otisk ještě není → skóre 0), při málo výsledcích se šířka rozšíří (max 3×)
    static func matches(_ list: [ColIdx?], _ C: QColor) -> [Int] {
        var tol = autoTol(C); var out: [(Int, Double)] = []
        for _ in 0..<4 {
            out = list.enumerated().map { ($0.offset, $0.element.map { score($0, C, tol: tol) } ?? 0) }.filter { $0.1 > 0.025 }
            if out.count >= min(3, list.count) || C.n != nil { break }
            tol *= 1.35
        }
        return out.enumerated().sorted { $0.element.1 != $1.element.1 ? $0.element.1 > $1.element.1 : $0.offset < $1.offset }.map { $0.element.0 }
    }
    static let names: [(Double, String)] = [(15, "červená"), (40, "oranžová"), (68, "žlutá"), (160, "zelená"), (195, "tyrkysová"), (255, "modrá"), (290, "fialová"), (335, "růžová"), (361, "červená")]
    static func name(_ C: QColor) -> String { if let n = C.n { return ["černá", "šedá", "bílá"][n] }; return names.first { C.h < $0.0 }?.1 ?? "červená" }
    /// barva tečky (jako webové colCss: HSL)
    static func rgb(_ C: QColor) -> (Double, Double, Double) {
        if let n = C.n {
            let t: [[Double]] = [[0x12, 0x11, 0x10], [0x8a, 0x84, 0x7c], [0xf4, 0xef, 0xe6]]
            let c = t[max(0, min(2, n))]
            return (c[0] / 255, c[1] / 255, c[2] / 255)
        }
        let sat: Double = (40 + (C.s * 55).rounded()) / 100, lig: Double = (62 - (C.s * 12).rounded()) / 100
        return hsl(C.h, sat, lig)
    }
    static func hsl(_ h: Double, _ s: Double, _ l: Double) -> (Double, Double, Double) {
        let a = s * min(l, 1 - l)
        func f(_ n: Double) -> Double { let k = (n + h / 30).truncatingRemainder(dividingBy: 12); return l - a * max(-1, min(k - 3, 9 - k, 1)) }
        return (f(0), f(8), f(4))
    }
    /// kolečko barev jako web drawWheel (úhel = odstín, poloměr = sytost od 0,3)
    static func wheel(_ W: Int) -> CGImage? {
        var px = [UInt8](repeating: 0, count: W * W * 4); let R = Double(W) / 2
        for y in 0..<W { for x in 0..<W {
            let dx = Double(x) - R + 0.5, dy = Double(y) - R + 0.5, d = (dx * dx + dy * dy).squareRoot() / R
            if d > 1 { continue }
            let h = (atan2(dy, dx) * 180 / .pi + 450).truncatingRemainder(dividingBy: 360), s = min(1, max(0, (d - 0.3) / 0.7)), l = 0.97 - s * 0.42
            let c = hsl(h, s, l), al = min(1, (1 - d) * R / 1.5), i = (y * W + x) * 4
            // CGContext chce předem vynásobené alfou
            px[i] = UInt8(max(0, min(255, c.0 * 255 * al))); px[i + 1] = UInt8(max(0, min(255, c.1 * 255 * al))); px[i + 2] = UInt8(max(0, min(255, c.2 * 255 * al))); px[i + 3] = UInt8(255 * al)
        } }
        guard let pr = CGDataProvider(data: Data(px) as CFData) else { return nil }
        return CGImage(width: W, height: W, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: W * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: pr, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
