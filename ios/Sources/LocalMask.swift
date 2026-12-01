import Foundation
import Vision
import CoreImage
import UIKit

/* Masky pro lokální úpravy v nativním editoru: R = předmět (Vision, jako „vyjmout předmět“ ve Fotkách), G = obloha.
   Obloha: iOS na ni nemá funkci → odhad z barvy (modrá / světle šedá / jasná), hladkosti (nebe nemá kresbu) a toho, že souvisle sahá
   k hornímu okraji (záplava z horní řady), bez předmětu; měkký okraj. Pozadí = všechno mimo předmět (počítá shader z R).
   Výsledek má poměr stran fotky (extent od 0), shader si ho natáhne na zdroj. */
enum LocalMask {
    struct Result { let image: CIImage; let subj: Double; let sky: Double; let info: String }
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
        // obloha na mřížce ≤ 256 px
        let k = min(1, 256 / Double(max(W, H))), gw = max(8, Int((Double(W) * k).rounded())), gh = max(8, Int((Double(H) * k).rounded()))
        let gr = CGRect(x: 0, y: 0, width: gw, height: gh)
        let small = CIImage(cgImage: cg).applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: Double(gw) / Double(W), kCIInputAspectRatioKey: (Double(gh) / Double(H)) / (Double(gw) / Double(W))])
        var px = [UInt8](repeating: 0, count: gw * gh * 4), sp = [UInt8](repeating: 0, count: gw * gh)
        ctx.render(small.clampedToExtent().cropped(to: gr), toBitmap: &px, rowBytes: gw * 4, bounds: gr, format: .RGBA8, colorSpace: nil)
        let sSmall = S.transformed(by: CGAffineTransform(scaleX: CGFloat(gw) / CGFloat(W), y: CGFloat(gh) / CGFloat(H)))
        ctx.render(sSmall.clampedToExtent().cropped(to: gr), toBitmap: &sp, rowBytes: gw, bounds: gr, format: .L8, colorSpace: nil)
        // render do bitmapy má řádek 0 nahoře
        let n = gw * gh
        var lum = [Float](repeating: 0, count: n), cand = [Bool](repeating: false, count: n)
        for i in 0..<n { let r = Float(px[i * 4]) / 255, g = Float(px[i * 4 + 1]) / 255, b = Float(px[i * 4 + 2]) / 255; lum[i] = 0.2126 * r + 0.7152 * g + 0.0722 * b }
        for y in 0..<gh { for x in 0..<gw {
            let i = y * gw + x
            let r = Float(px[i * 4]) / 255, g = Float(px[i * 4 + 1]) / 255, b = Float(px[i * 4 + 2]) / 255
            let v = max(r, g, b), mn = min(r, g, b), sat = (v - mn) / max(v, 1e-3)
            var gsum: Float = 0 // kresba: průměrný rozdíl jasu se sousedy
            for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1), (2, 0), (-2, 0), (0, 2), (0, -2)] {
                let xx = min(gw - 1, max(0, x + dx)), yy = min(gh - 1, max(0, y + dy)); gsum += abs(lum[yy * gw + xx] - lum[i]) }
            let tex = gsum / 8, low = Float(y) < Float(gh) * 0.85
            let blue = b >= r * 1.02 && b >= g * 0.92 && sat > 0.06 && v > 0.3
            let pale = sat < 0.2 && v > 0.58
            let glow = v > 0.75 && tex < 0.015 // jasné nebe u slunce / západ
            cand[i] = low && tex < 0.045 && (blue || pale || glow) && sp[i] < 100
        } }
        var sky = [Float](repeating: 0, count: n), q: [Int] = []
        for x in 0..<gw where cand[x] { sky[x] = 1; q.append(x) }
        var h = 0
        while h < q.count { let i = q[h]; h += 1; let x = i % gw, y = i / gw
            for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] { let xx = x + dx, yy = y + dy
                if xx >= 0, yy >= 0, xx < gw, yy < gh { let j = yy * gw + xx; if cand[j] && sky[j] == 0 { sky[j] = 1; q.append(j) } } } }
        var skyA = Double(sky.reduce(0, +)) / Double(n)
        if skyA < 0.015 { sky = [Float](repeating: 0, count: n); skyA = 0 }
        // měkký okraj: dvakrát rámečkové rozmazání r 1, předmět pryč
        for _ in 0..<2 { var o = sky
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
        // R = předmět, G = obloha
        let R = S.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 1, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                                                              "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
        let G = K.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 1, y: 0, z: 0, w: 0),
                                                              "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 0)])
        let img = G.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: R]).cropped(to: ext)
        // render do pevného obrázku (ať se Vision a rozmazání nepočítají při každém snímku)
        guard let fixed = ctx.createCGImage(img, from: ext, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB()) else { return nil }
        let subjA = Double(sp.reduce(0) { $0 + Int($1) }) / Double(n * 255)
        return Result(image: CIImage(cgImage: fixed), subj: subjA, sky: skyA, info: "\(how), předmět \(Int(subjA * 100)) %, obloha \(Int(skyA * 100)) %")
    }
}
