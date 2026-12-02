import Foundation
import CoreML
import Vision
import CoreVideo
import CoreGraphics

/* Hloubka pro masku „Hloubka“ v nativním editoru: Apple Depth Anything V2 Small (apple/coreml-depth-anything-v2-small, Apache-2.0,
   varianta F16P8 = 8bit paleta, ~25 MB; workflow ji stáhne do ios/Models/DepthV2.mlpackage, Xcode ji přeloží na DepthV2.mlmodelc).
   Výstup = relativní disparita (větší = blíž). Vrací pole gw×gh (řádek 0 = horní okraj), 0 = nejdál, 1 = nejblíž (1.–99. percentil),
   vyhlazené podle fotky (guided filter jako guideDepth ve webu – okraje sednou na hrany fotky). Bez modelu nil. */
enum DepthSeg {
    private static let lock = NSLock()
    private static var tried = false
    private static var vm: VNCoreMLModel?

    private static func load() -> VNCoreMLModel? {
        lock.lock(); defer { lock.unlock() }
        if tried { return vm }
        tried = true
        guard let url = Bundle.main.url(forResource: "DepthV2", withExtension: "mlmodelc") else { Ladeni.log("hloubka AI: model v balíčku není"); return nil }
        do {
            let cfg = MLModelConfiguration(); cfg.computeUnits = .all
            vm = try VNCoreMLModel(for: MLModel(contentsOf: url, configuration: cfg))
            Ladeni.log("hloubka AI: model načtený")
        } catch { Ladeni.log("hloubka AI: model nejde načíst \(error.localizedDescription)") }
        return vm
    }

    static func depth(_ cg: CGImage, _ gw: Int, _ gh: Int) -> [Float]? {
        var out: [Float]?
        let err = QCatch.run { out = make(cg, gw, gh) }
        if let err { Ladeni.log("hloubka AI: výjimka \(err)") }
        return out
    }

    private static func make(_ cg: CGImage, _ gw: Int, _ gh: Int) -> [Float]? {
        guard gw > 1, gh > 1, let vm = load() else { return nil }
        let t0 = Date()
        let req = VNCoreMLRequest(model: vm)
        req.imageCropAndScaleOption = .scaleFill
        do { try VNImageRequestHandler(cgImage: cg, orientation: .up, options: [:]).perform([req]) }
        catch { Ladeni.log("hloubka AI: chyba \(error.localizedDescription)"); return nil }
        // výstup: obrázek (pixel buffer), nebo pole
        var W = 0, H = 0, raw: [Float] = []
        if let pb = (req.results?.first as? VNPixelBufferObservation)?.pixelBuffer {
            CVPixelBufferLockBaseAddress(pb, .readOnly); defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
            W = CVPixelBufferGetWidth(pb); H = CVPixelBufferGetHeight(pb)
            guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
            let bpr = CVPixelBufferGetBytesPerRow(pb), fmt = CVPixelBufferGetPixelFormatType(pb)
            raw = [Float](repeating: 0, count: W * H)
            for y in 0..<H {
                let row = base.advanced(by: y * bpr)
                for x in 0..<W {
                    switch fmt {
                    case kCVPixelFormatType_OneComponent16Half: raw[y * W + x] = Float(row.assumingMemoryBound(to: Float16.self)[x])
                    case kCVPixelFormatType_OneComponent32Float: raw[y * W + x] = row.assumingMemoryBound(to: Float.self)[x]
                    case kCVPixelFormatType_OneComponent16: raw[y * W + x] = Float(row.assumingMemoryBound(to: UInt16.self)[x])
                    default: raw[y * W + x] = Float(row.assumingMemoryBound(to: UInt8.self)[x])
                    }
                }
            }
        } else if let a = (req.results?.first as? VNCoreMLFeatureValueObservation)?.featureValue.multiArrayValue {
            let sh = a.shape.map { $0.intValue }, st = a.strides.map { $0.intValue }
            guard sh.count >= 2 else { return nil }
            H = sh[sh.count - 2]; W = sh[sh.count - 1]
            let sy = st[st.count - 2], sx = st[st.count - 1]
            raw = [Float](repeating: 0, count: W * H)
            for y in 0..<H { for x in 0..<W { raw[y * W + x] = a[y * sy + x * sx].floatValue } }
        } else { Ladeni.log("hloubka AI: model nevrátil obrázek ani pole"); return nil }
        guard W > 1, H > 1 else { return nil }
        // 1.–99. percentil → 0…1
        let srt = raw.filter { $0.isFinite }.sorted()
        guard srt.count > 10 else { return nil }
        let lo = srt[srt.count / 100], hi = srt[srt.count * 99 / 100], k = 1 / max(hi - lo, 1e-6)
        // převzorkovat na gw×gh (bilineárně)
        var d = [Float](repeating: 0, count: gw * gh)
        for y in 0..<gh {
            let fy = max(0, min(Float(H - 1), (Float(y) + 0.5) * Float(H) / Float(gh) - 0.5)), y0 = Int(fy), y1 = min(H - 1, y0 + 1), ty = fy - Float(y0)
            for x in 0..<gw {
                let fx = max(0, min(Float(W - 1), (Float(x) + 0.5) * Float(W) / Float(gw) - 0.5)), x0 = Int(fx), x1 = min(W - 1, x0 + 1), tx = fx - Float(x0)
                let v = (raw[y0 * W + x0] * (1 - tx) + raw[y0 * W + x1] * tx) * (1 - ty) + (raw[y1 * W + x0] * (1 - tx) + raw[y1 * W + x1] * tx) * ty
                d[y * gw + x] = max(0, min(1, (v - lo) * k))
            }
        }
        // vyhlazení podle fotky (šedý guided filter, r 1,2 % delší strany, eps 1e-3)
        if let g = gray(cg, gw, gh) {
            d = guided(g, d, gw, gh, max(2, Int((Double(max(gw, gh)) * 0.012).rounded())), 1e-3).map { max(0, min(1, $0)) }
        }
        Ladeni.log(String(format: "hloubka AI: %dx%d → %dx%d, %.0f ms", W, H, gw, gh, Date().timeIntervalSince(t0) * 1000))
        return d
    }

    private static func gray(_ cg: CGImage, _ w: Int, _ h: Int) -> [Float]? {
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        c.interpolationQuality = .medium
        c.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let p = c.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var o = [Float](repeating: 0, count: w * h)
        for i in 0..<(w * h) { o[i] = Float(p[i]) / 255 }
        return o
    }

    /// průměr v okně (2r+1)² přes integrální obraz, okraje zrcadlené ořezem okna
    private static func box(_ a: [Float], _ w: Int, _ h: Int, _ r: Int) -> [Float] {
        var s = [Double](repeating: 0, count: (w + 1) * (h + 1))
        for y in 0..<h { var row = 0.0; for x in 0..<w { row += Double(a[y * w + x]); s[(y + 1) * (w + 1) + x + 1] = s[y * (w + 1) + x + 1] + row } }
        var o = [Float](repeating: 0, count: w * h)
        for y in 0..<h {
            let y0 = max(0, y - r), y1 = min(h, y + r + 1)
            for x in 0..<w {
                let x0 = max(0, x - r), x1 = min(w, x + r + 1)
                let v = s[y1 * (w + 1) + x1] - s[y0 * (w + 1) + x1] - s[y1 * (w + 1) + x0] + s[y0 * (w + 1) + x0]
                o[y * w + x] = Float(v / Double((y1 - y0) * (x1 - x0)))
            }
        }
        return o
    }

    private static func guided(_ I: [Float], _ p: [Float], _ w: Int, _ h: Int, _ r: Int, _ eps: Float) -> [Float] {
        let n = w * h
        var ip = [Float](repeating: 0, count: n), ii = [Float](repeating: 0, count: n)
        for i in 0..<n { ip[i] = I[i] * p[i]; ii[i] = I[i] * I[i] }
        let mI = box(I, w, h, r), mp = box(p, w, h, r), mIp = box(ip, w, h, r), mII = box(ii, w, h, r)
        var a = [Float](repeating: 0, count: n), b = [Float](repeating: 0, count: n)
        for i in 0..<n { let va = mII[i] - mI[i] * mI[i]; a[i] = (mIp[i] - mI[i] * mp[i]) / (va + eps); b[i] = mp[i] - a[i] * mI[i] }
        let ma = box(a, w, h, r), mb = box(b, w, h, r)
        var o = [Float](repeating: 0, count: n)
        for i in 0..<n { o[i] = ma[i] * I[i] + mb[i] }
        return o
    }
}
