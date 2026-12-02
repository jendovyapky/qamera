import CoreGraphics
import CoreImage
import Foundation

/* Tone fusion (P.tf) bez webu: přepis webové tfMap – Mertens na jasu ze tří expozic (−2,5 / 0 / +1,5 EV, rameno + sRGB) v ≤ 640 px
   → mapa zisku v EV minus medián, uložená jako šedá R = (EV + 4) / 8. Shader ji přičte na světle scény před filmem (gTF v shTone). */
enum ToneFusion {
    static func map(_ src: CGImage) -> CIImage? {
        let sw = Double(src.width), sh = Double(src.height), k = min(1, 640 / max(sw, sh))
        let w = max(16, Int((sw * k).rounded())), h = max(16, Int((sh * k).rounded())), N = w * h
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.interpolationQuality = .high
        c.draw(src, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let px = c.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        func s2l(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        func l2s(_ v0: Double) -> Double { let v = min(max(v0, 0), 1); return v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055 }
        var T = [Double](repeating: 0, count: 256)
        for i in 0..<256 { let y = min(s2l(Double(i) / 255), 0.9999); T[i] = y <= 0.55 ? y : 0.55 - 0.45 * log(1 - (y - 0.55) / 0.45) }
        var L0 = [Double](repeating: 0, count: N); var ls = 0.0
        for i in 0..<N { let v = max(1e-5, T[Int(px[i * 4])] * 0.2126 + T[Int(px[i * 4 + 1])] * 0.7152 + T[Int(px[i * 4 + 2])] * 0.0722); L0[i] = v; ls += log(v) }
        let ex = pow(2, min(4, max(-4, log2(0.17 / exp(ls / Double(N))))))
        let K = [1.0, 4, 6, 4, 1].map { $0 / 16 }
        func blur(_ a: [Double], _ W: Int, _ H: Int) -> [Double] {
            var t = [Double](repeating: 0, count: W * H), o = t
            for y in 0..<H { for x in 0..<W { var s = 0.0; for j in -2...2 { s += a[y * W + min(W - 1, max(0, x + j))] * K[j + 2] }; t[y * W + x] = s } }
            for y in 0..<H { for x in 0..<W { var s = 0.0; for j in -2...2 { s += t[min(H - 1, max(0, y + j)) * W + x] * K[j + 2] }; o[y * W + x] = s } }
            return o
        }
        func down(_ a: [Double], _ W: Int, _ H: Int) -> ([Double], Int, Int) {
            let b = blur(a, W, H), w2 = (W + 1) >> 1, h2 = (H + 1) >> 1
            var o = [Double](repeating: 0, count: w2 * h2)
            for y in 0..<h2 { for x in 0..<w2 { o[y * w2 + x] = b[(y * 2) * W + x * 2] } }
            return (o, w2, h2)
        }
        func up(_ a: [Double], _ w2: Int, _ h2: Int, _ W: Int, _ H: Int) -> [Double] {
            var o = [Double](repeating: 0, count: W * H)
            for y in 0..<H { for x in 0..<W {
                let fx = min(Double(w2) - 1.001, Double(x) / 2), fy = min(Double(h2) - 1.001, Double(y) / 2), x0 = Int(fx), y0 = Int(fy), tx = fx - Double(x0), ty = fy - Double(y0)
                o[y * W + x] = (a[y0 * w2 + x0] * (1 - tx) + a[y0 * w2 + x0 + 1] * tx) * (1 - ty) + (a[(y0 + 1) * w2 + x0] * (1 - tx) + a[(y0 + 1) * w2 + x0 + 1] * tx) * ty
            } }
            return o
        }
        let n = max(1, Int(floor(log2(Double(min(w, h))))) - 3)
        func gp(_ a: [Double]) -> [([Double], Int, Int)] { var p = [(a, w, h)]; for i in 0..<n { let (b, W, H) = p[i]; p.append(down(b, W, H)) }; return p }
        var Wsum = [Double](repeating: 0, count: N), Ds: [[Double]] = [], Ws: [[Double]] = []
        for e in [-2.5, 0, 1.5] {
            let m = ex * pow(2, e); var d = [Double](repeating: 0, count: N)
            for i in 0..<N { let x = L0[i] * m; d[i] = l2s(x <= 0.55 ? x : 0.55 + 0.45 * (1 - exp(-(x - 0.55) / 0.45))) }
            let bl = blur(d, w, h); var wt = [Double](repeating: 0, count: N)
            for i in 0..<N { wt[i] = exp(-((d[i] - 0.5) * (d[i] - 0.5)) / 0.08) * (abs(d[i] - bl[i]) * 8 + 0.2) + 1e-6; Wsum[i] += wt[i] }
            Ds.append(d); Ws.append(wt)
        }
        var F: [([Double], Int, Int)]?
        for k2 in 0..<Ds.count {
            var wt = Ws[k2]; for i in 0..<N { wt[i] /= Wsum[i] }
            let G = gp(Ds[k2]), Gw = gp(wt); var Lp: [([Double], Int, Int)] = []
            for i in 0..<n {
                let (a, W, H) = G[i], (b, w2, h2) = G[i + 1], u2 = up(b, w2, h2, W, H), ww = Gw[i].0
                var l = [Double](repeating: 0, count: W * H); for j in 0..<l.count { l[j] = (a[j] - u2[j]) * ww[j] }
                Lp.append((l, W, H))
            }
            var top = G[n].0; for j in 0..<top.count { top[j] *= Gw[n].0[j] }
            Lp.append((top, G[n].1, G[n].2))
            if F == nil { F = Lp } else { for i in 0..<Lp.count { for j in 0..<Lp[i].0.count { F![i].0[j] += Lp[i].0[j] } } }
        }
        guard let FF = F else { return nil }
        var a = FF[n].0
        for i in stride(from: n - 1, through: 0, by: -1) {
            let (l, W, H) = FF[i]; var u2 = up(a, FF[i + 1].1, FF[i + 1].2, W, H)
            for j in 0..<l.count { u2[j] += l[j] }
            a = u2
        }
        var Gm = [Double](repeating: 0, count: N)
        for i in 0..<N { let y = min(s2l(min(max(a[i], 0), 0.9999)), 0.9999), sc = y <= 0.55 ? y : 0.55 - 0.45 * log(1 - (y - 0.55) / 0.45); Gm[i] = log2(max(sc, 1e-6) / (L0[i] * ex)) }
        let med = Gm.sorted()[N >> 1]
        var out = [UInt8](repeating: 0, count: N)
        for i in 0..<N { out[i] = UInt8((min(1, max(0, (Gm[i] - med + 4) / 8)) * 255).rounded()) }
        guard let pr = CGDataProvider(data: Data(out) as CFData),
              let cg = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: pr, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return CIImage(cgImage: cg, options: [.colorSpace: NSNull()])
    }
}
