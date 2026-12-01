import Foundation
import Vision
import CoreImage
import UIKit

/* Masky pro lokální úpravy v nativním editoru: R = předmět (Vision, jako „vyjmout předmět“ ve Fotkách), G = obloha.
   Obloha: iOS na ni nemá funkci → odhad z barvy (modrá / světle šedá / jasná), hladkosti (nebe nemá kresbu) a toho, že souvisle sahá
   k hornímu okraji (záplava z horní řady), bez předmětu; měkký okraj. Pozadí = všechno mimo předmět (počítá shader z R).
   Výsledek má poměr stran fotky (extent od 0), shader si ho natáhne na zdroj. */
enum LocalMask {
    struct Result { let subj: CGImage; let sky: CGImage; let w: Int; let h: Int; let subjA: Double; let skyA: Double; let info: String }
    private static let ctx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])

    static func build(_ cg: CGImage) -> Result? {
        var out: Result?
        let err = QCatch.run { out = make(cg) }
        if let err { Ladeni.log("masky: výjimka \(err)") }
        return out
    }

    private static func make(_ cg: CGImage) -> Result? {
        let W = cg.width, H = cg.height
        guard W > 8, H > 8 else { return nil }
        let ext = CGRect(x: 0, y: 0, width: W, height: H)
        // předmět
        var subj: CIImage?, how = ""
        let handler = VNImageRequestHandler(cgImage: cg, orientation: .up, options: [:])
        if #available(iOS 17.0, *) {
            let r = VNGenerateForegroundInstanceMaskRequest()
            do {
                try handler.perform([r])
                if let o = r.results?.first, !o.allInstances.isEmpty {
                    subj = CIImage(cvPixelBuffer: try o.generateScaledMaskForImage(forInstances: o.allInstances, from: handler)); how = "předmět ×\(o.allInstances.count)"
                } else { how = "předmět nic" }
            } catch { how = "předmět chyba \(error.localizedDescription)" }
        }
        if subj == nil {
            let r = VNGeneratePersonSegmentationRequest(); r.qualityLevel = .accurate; r.outputPixelFormat = kCVPixelFormatType_OneComponent8
            do { try handler.perform([r]); if let pb = r.results?.first?.pixelBuffer { subj = CIImage(cvPixelBuffer: pb); how += ", osoba" } }
            catch { how += ", osoba chyba" }
        }
        var S = CIImage(color: .black).cropped(to: ext)
        if var m = subj, m.extent.width > 0 {
            m = m.transformed(by: CGAffineTransform(translationX: -m.extent.minX, y: -m.extent.minY))
            m = m.transformed(by: CGAffineTransform(scaleX: CGFloat(W) / m.extent.width, y: CGFloat(H) / m.extent.height))
            S = m.clampedToExtent().applyingGaussianBlur(sigma: Double(max(W, H)) * 0.002).cropped(to: ext) // jemně změkčit zubatý okraj
        }
        // obloha na mřížce ≤ 320 px; pixely přes CGContext (řádek 0 = horní okraj fotky, bez nejistoty Core Image)
        let k = min(1, 320 / Double(max(W, H))), gw = max(8, Int((Double(W) * k).rounded())), gh = max(8, Int((Double(H) * k).rounded()))
        let n = gw * gh
        var px = [UInt8](repeating: 0, count: n * 4), sp = [UInt8](repeating: 0, count: n)
        let srgb = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        px.withUnsafeMutableBytes { p in
            if let c = CGContext(data: p.baseAddress, width: gw, height: gh, bitsPerComponent: 8, bytesPerRow: gw * 4, space: srgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) {
                c.interpolationQuality = .high; c.draw(cg, in: CGRect(x: 0, y: 0, width: gw, height: gh)) } }
        let gray = CGColorSpaceCreateDeviceGray()
        guard let sc = ctx.createCGImage(S, from: ext, format: .L8, colorSpace: gray) else { return nil }
        sp.withUnsafeMutableBytes { p in
            if let c = CGContext(data: p.baseAddress, width: gw, height: gh, bitsPerComponent: 8, bytesPerRow: gw, space: gray, bitmapInfo: CGImageAlphaInfo.none.rawValue) {
                c.interpolationQuality = .high; c.draw(sc, in: CGRect(x: 0, y: 0, width: gw, height: gh)) } }
        var R = [Float](repeating: 0, count: n), G = R, B = R, V = R, lum = R
        for i in 0..<n { R[i] = Float(px[i * 4]) / 255; G[i] = Float(px[i * 4 + 1]) / 255; B[i] = Float(px[i * 4 + 2]) / 255
            V[i] = max(R[i], G[i], B[i]); lum[i] = 0.2126 * R[i] + 0.7152 * G[i] + 0.0722 * B[i] }
        // kandidát: modrá / světle šedá / jasná a hladká místa (kresba jen od nejbližších sousedů → projdou i malé mezery mezi listím)
        var cand = [Bool](repeating: false, count: n), blueA = cand
        var texA = [Float](repeating: 0, count: n)
        for y in 0..<gh { for x in 0..<gw {
            let i = y * gw + x, r = R[i], g = G[i], b = B[i], v = V[i], sat = (v - min(r, g, b)) / max(v, 1e-3)
            var t: Float = 0
            for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] { let xx = min(gw - 1, max(0, x + dx)), yy = min(gh - 1, max(0, y + dy)); t += abs(lum[yy * gw + xx] - lum[i]) }
            t /= 4; texA[i] = t
            let blue = b >= r * 1.03 && b >= g * 0.9 && sat > 0.05 && v > 0.25
            let pale = sat < 0.22 && v > 0.55
            let glow = v > 0.72 && t < 0.02
            blueA[i] = blue
            cand[i] = Float(y) < Float(gh) * 0.9 && t < 0.07 && (blue || pale || glow) && sp[i] < 110
        } }
        // souvislé oblasti: obloha = sahá k hornímu okraji, nebo je v horní části a modrá (mezery mezi stromy, nebe za střechou)
        var sky = [Float](repeating: 0, count: n)
        let ai = SkySeg.sky(cg, gw, gh)
        if let ai {
            // AI model (448 px, hrubé okraje): obloha = jeho obloha, okraj zpřesní barva a kresba (větve, listí na hraně pryč)
            for i in 0..<n where ai[i] > 0.5 && sp[i] < 110 && (cand[i] || texA[i] < 0.03) { sky[i] = 1 }
        } else {
        var lab = [Int32](repeating: -1, count: n)
        var keep: [Bool] = [], comps: [[Int]] = []
        for s0 in 0..<n where cand[s0] && lab[s0] < 0 {
            let id = Int32(comps.count); var q = [s0]; lab[s0] = id; var h = 0, top = false, sy = 0, nb = 0; var sv: Float = 0
            while h < q.count { let i = q[h]; h += 1; let x = i % gw, y = i / gw
                if y == 0 { top = true }; sy += y; sv += V[i]; if blueA[i] { nb += 1 }
                for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] { let xx = x + dx, yy = y + dy
                    if xx >= 0, yy >= 0, xx < gw, yy < gh { let j = yy * gw + xx; if cand[j] && lab[j] < 0 { lab[j] = id; q.append(j) } } } }
            comps.append(q)
            let c = Float(q.count), cy = Float(sy) / c / Float(gh), bf = Float(nb) / c, mv = sv / c
            let big: Bool = top && c >= Float(n) * 0.002
            let gapSky: Bool = bf >= 0.6 || (mv > 0.85 && cy < 0.4)
            let upper: Bool = cy < 0.55 && c >= Float(n) * 0.0004 && gapSky
            keep.append(big || upper)
        }
        var hasTop = false
        for (ci, q) in comps.enumerated() where keep[ci] { for i in q { sky[i] = 1; if i < gw { hasTop = true } } }
        // samotné jasné (nemodré) ostrůvky bez souvislé oblohy nahoře = spíš zeď / okno → pryč
        if !hasTop { for (ci, q) in comps.enumerated() where keep[ci] { let nb = q.reduce(0) { $0 + (blueA[$1] ? 1 : 0) }; if Float(nb) < Float(q.count) * 0.6 { for i in q { sky[i] = 0 } } } }
        }
        // doplnit drobné mezery v korunách: barva blízká průměru nalezené oblohy, do 4 % od ní
        var cnt = 0; var mr: Float = 0, mg: Float = 0, mb: Float = 0
        for i in 0..<n where sky[i] > 0 { mr += R[i]; mg += G[i]; mb += B[i]; cnt += 1 }
        if cnt > 0 {
            mr /= Float(cnt); mg /= Float(cnt); mb /= Float(cnt)
            var near = sky.map { $0 > 0 }
            let rad = max(2, Int(Double(max(gw, gh)) * 0.04))
            for _ in 0..<rad { var o = near
                for y in 0..<gh { for x in 0..<gw where !near[y * gw + x] {
                    if (x > 0 && near[y * gw + x - 1]) || (x < gw - 1 && near[y * gw + x + 1]) || (y > 0 && near[(y - 1) * gw + x]) || (y < gh - 1 && near[(y + 1) * gw + x]) { o[y * gw + x] = true } } }
                near = o }
            for i in 0..<n where sky[i] == 0 && near[i] && sp[i] < 110 && Float(i / gw) < Float(gh) * 0.9 {
                let d = abs(R[i] - mr) + abs(G[i] - mg) + abs(B[i] - mb)
                if d < 0.16 && V[i] > 0.4 { sky[i] = d < 0.08 ? 1 : (0.16 - d) / 0.08 } }
        }
        var skyA = Double(sky.reduce(0, +)) / Double(n)
        if skyA < 0.008 { sky = [Float](repeating: 0, count: n); skyA = 0 }
        // měkký okraj: rámečkové rozmazání r 1
        do { var o = sky
            for y in 0..<gh { for x in 0..<gw { var s: Float = 0, c: Float = 0
                for dy in -1...1 { for dx in -1...1 { let xx = x + dx, yy = y + dy; if xx >= 0, yy >= 0, xx < gw, yy < gh { s += sky[yy * gw + xx]; c += 1 } } }
                o[y * gw + x] = s / c } }
            sky = o }
        var g8 = [UInt8](repeating: 0, count: n)
        for i in 0..<n { g8[i] = UInt8(max(0, min(255, (sky[i] * (1 - Float(sp[i]) / 255) * 255).rounded()))) }
        guard let prov = CGDataProvider(data: Data(g8) as CFData),
              let gcg = CGImage(width: gw, height: gh, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: gw, space: CGColorSpaceCreateDeviceGray(),
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: prov, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        let K = CIImage(cgImage: gcg).transformed(by: CGAffineTransform(scaleX: CGFloat(W) / CGFloat(gw), y: CGFloat(H) / CGFloat(gh)))
            .clampedToExtent().applyingGaussianBlur(sigma: Double(W) / Double(gw) * 0.8).cropped(to: ext)
        // šedé obrázky (editor z nich skládá kanály R předmět, G obloha, B pozadí a kreslí do nich štětcem)
        guard let kc = ctx.createCGImage(K, from: ext, format: .L8, colorSpace: gray) else { return nil }
        let subjA = Double(sp.reduce(0) { $0 + Int($1) }) / Double(n * 255)
        return Result(subj: sc, sky: kc, w: W, h: H, subjA: subjA, skyA: skyA, info: "\(how), obloha \(ai == nil ? "odhadem" : "AI"), předmět \(Int(subjA * 100)) %, obloha \(Int(skyA * 100)) %")
    }
}
