import Metal
import CoreImage
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/* Dlouhá expozice v appce bez webu: snímky z běžící kamery (Apple Log) se v Metalu sčítají na lineárním světle ve float32
   (FrameStack.metal). Na konci: STOPY = průměr + jen to, co je výrazně jasnější než průměr (světla aut), POHYB = průměr,
   HEDVÁBÍ = průměr, ale kde se nic nehýbe (malý rozptyl mezi snímky), se vrací ostrost prvního snímku.
   Výsledek = lineární obraz (RGBAh) → RawDevelop (stejné vyvolání jako fotka z logu) → CaptureSave. Dřív web: 8bit snímky hledáčku. */
final class FrameStack {
    let w: Int, h: Int, mode: Int
    private let gpu: FilmGPU
    private let ps: MTLComputePipelineState
    private let src: MTLBuffer, sum: MTLBuffer
    private let mx: MTLBuffer?, sq: MTLBuffer?, fst: MTLBuffer?
    private let dummy: MTLBuffer
    private let q = DispatchQueue(label: "qamera.stack")
    private let lock = NSLock()
    private var inFlight = false
    private(set) var n = 0
    private var dropped = 0

    static func make(size: CGSize, mode: Int, maxSide: Int = 2048) -> FrameStack? {
        guard size.width > 8, size.height > 8, let g = FilmGPU.shared else { return nil }
        let k = min(1, Double(maxSide) / Double(max(size.width, size.height)))
        let w = max(8, Int((Double(size.width) * k).rounded())), h = max(8, Int((Double(size.height) * k).rounded()))
        return FrameStack(g, w, h, mode)
    }

    private init?(_ g: FilmGPU, _ w: Int, _ h: Int, _ mode: Int) {
        guard let lib = g.dev.makeDefaultLibrary(), let fn = lib.makeFunction(name: "qstack"), let p = try? g.dev.makeComputePipelineState(function: fn) else {
            Ladeni.log("dlouhá expozice: shader chybí"); return nil }
        let N = w * h
        guard let s = g.dev.makeBuffer(length: N * 8, options: .storageModeShared), let su = g.dev.makeBuffer(length: N * 16, options: .storageModeShared),
              let d = g.dev.makeBuffer(length: 16, options: .storageModeShared) else { return nil }
        self.gpu = g; self.ps = p; self.w = w; self.h = h; self.mode = mode
        src = s; sum = su; dummy = d
        mx = mode == 0 ? g.dev.makeBuffer(length: N * 8, options: .storageModeShared) : nil
        sq = mode == 2 ? g.dev.makeBuffer(length: N * 16, options: .storageModeShared) : nil
        fst = mode == 2 ? g.dev.makeBuffer(length: N * 8, options: .storageModeShared) : nil
        if (mode == 0 && mx == nil) || (mode == 2 && (sq == nil || fst == nil)) { return nil }
    }

    /// z fronty kamery: když se předchozí snímek ještě počítá, tenhle vypadne (hledáček nečeká)
    func add(_ img: CIImage) {
        lock.lock()
        if inFlight { dropped += 1; lock.unlock(); return }
        inFlight = true
        lock.unlock()
        q.async { [self] in
            defer { lock.lock(); inFlight = false; lock.unlock() }
            let e = img.extent
            guard e.width > 0, e.height > 0 else { return }
            let t = CGAffineTransform(translationX: -e.minX, y: -e.minY).concatenating(CGAffineTransform(scaleX: CGFloat(w) / e.width, y: CGFloat(h) / e.height))
            let im = img.transformed(by: t)
            gpu.ci.render(im, toBitmap: src.contents(), rowBytes: w * 8, bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .RGBAh, colorSpace: nil)
            guard let cb = gpu.queue.makeCommandBuffer(), let enc = cb.makeComputeCommandEncoder() else { return }
            var P: [UInt32] = [UInt32(w), UInt32(h), n == 0 ? 1 : 0, (mode == 0 ? 1 : 0) | (mode == 2 ? 2 : 0)]
            enc.setComputePipelineState(ps)
            enc.setBuffer(src, offset: 0, index: 0)
            enc.setBuffer(sum, offset: 0, index: 1)
            enc.setBuffer(mx ?? dummy, offset: 0, index: 2)
            enc.setBuffer(sq ?? dummy, offset: 0, index: 3)
            enc.setBuffer(fst ?? dummy, offset: 0, index: 4)
            enc.setBytes(&P, length: 16, index: 5)
            let tg = MTLSize(width: 16, height: 16, depth: 1)
            enc.dispatchThreadgroups(MTLSize(width: (w + 15) / 16, height: (h + 15) / 16, depth: 1), threadsPerThreadgroup: tg)
            enc.endEncoding()
            cb.commit(); cb.waitUntilCompleted()
            n += 1
        }
    }

    /// po posledním snímku: lineární obraz (nil = žádný snímek)
    func finish(_ done: @escaping (CIImage?, Int, Int) -> Void) {
        q.async { [self] in
            guard n > 0 else { return done(nil, 0, dropped) }
            let N = w * h, inv = 1 / Float(n)
            let S = sum.contents().bindMemory(to: Float.self, capacity: N * 4)
            let M = mx?.contents().bindMemory(to: Float16.self, capacity: N * 4)
            let Q = sq?.contents().bindMemory(to: Float.self, capacity: N * 4)
            let F = fst?.contents().bindMemory(to: Float16.self, capacity: N * 4)
            var still: [Float]? = nil
            var sw = 0, sh = 0
            if mode == 2, let Q {
                // mapa pohybu: relativní rozptyl mezi snímky ve čtvrtinovém rozlišení, rozmazaná (přechod ostrá / rozmazaná část ne po pixelech)
                sw = max(1, w / 4); sh = max(1, h / 4)
                var v = [Float](repeating: 0, count: sw * sh), c = [Float](repeating: 0, count: sw * sh)
                for y in 0..<h {
                    let yy = min(sh - 1, y / 4)
                    for x in 0..<w {
                        let i = (y * w + x) * 4
                        var a: Float = 0, m: Float = 0
                        for k in 0..<3 { let av = S[i + k] * inv; a += max(0, Q[i + k] * inv - av * av); m += av }
                        m /= 3
                        let j = yy * sw + min(sw - 1, x / 4)
                        v[j] += a / 3 / (m * m + 0.0004); c[j] += 1
                    }
                }
                for j in 0..<(sw * sh) { v[j] /= max(1, c[j]) }
                let r = max(2, sw / 96)
                v = Self.box(Self.box(v, sw, sh, r), sw, sh, r)
                still = v.map { expf(-$0 / 0.025) }
            }
            var out = [Float16](repeating: 1, count: N * 4)
            for y in 0..<h {
                for x in 0..<w {
                    let i = (y * w + x) * 4
                    var stl: Float = 0
                    if let still { stl = still[min(sh - 1, y / 4) * sw + min(sw - 1, x / 4)] * 0.8 }
                    for k in 0..<3 {
                        let avg = S[i + k] * inv
                        var o = avg
                        if mode == 0, let M { o = avg + max(0, Float(M[i + k]) - avg * 1.5 - 0.004) }
                        else if mode == 2, let F { o = avg + (Float(F[i + k]) - avg) * stl }
                        out[i + k] = Float16(min(60000, max(0, o)))
                    }
                }
            }
            let d = out.withUnsafeBytes { Data($0) }
            done(CIImage(bitmapData: d, bytesPerRow: w * 8, size: CGSize(width: w, height: h), format: .RGBAh, colorSpace: nil), n, dropped)
        }
    }

    private static func box(_ a: [Float], _ w: Int, _ h: Int, _ r: Int) -> [Float] {
        var t = [Float](repeating: 0, count: a.count), o = [Float](repeating: 0, count: a.count)
        for y in 0..<h {
            for x in 0..<w {
                var s: Float = 0, c: Float = 0
                for dx in -r...r { let xx = x + dx; if xx >= 0 && xx < w { s += a[y * w + xx]; c += 1 } }
                t[y * w + x] = s / c
            }
        }
        for y in 0..<h {
            for x in 0..<w {
                var s: Float = 0, c: Float = 0
                for dy in -r...r { let yy = y + dy; if yy >= 0 && yy < h { s += t[yy * w + x]; c += 1 } }
                o[y * w + x] = s / c
            }
        }
        return o
    }
}

/* Half a Double v appce bez webu: dva vyvolané snímky (fotka z logu) → jeden obrázek. Half = dvě půlky 3:4 vedle sebe
   s tmavou mezerou (jako web), Double = prolnutí screen (jako web). Mapa světel: vedle sebe / maximum. Výsledek jde do CaptureSave. */
enum Compose {
    private static let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let gray = CGColorSpaceCreateDeviceGray()

    static func load(_ u: URL) -> CGImage? {
        guard let s = CGImageSourceCreateWithURL(u as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(s, 0, nil)
    }
    /// výřez na poměr a digitální zoom (jako CaptureSave.cropRect bez videa)
    static func crop(_ cg: CGImage, ar: Double, z: Double) -> CGImage? {
        cg.cropping(to: CaptureSave.cropRect(cg.width, cg.height, ar: ar, z: z, va: 0))
    }
    private static func ctx(_ w: Int, _ h: Int, _ g: Bool) -> CGContext? {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: g ? gray : srgb,
                  bitmapInfo: g ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue)
    }
    static func half(_ a: CGImage, _ b: CGImage, gray g: Bool = false) -> CGImage? {
        let w = a.width, h = a.height, gap = Int((Double(w) * 0.035).rounded())
        guard let c = ctx(w * 2 + gap, h, g) else { return nil }
        c.setFillColor(red: 0x10 / 255.0, green: 0x0d / 255.0, blue: 0x0a / 255.0, alpha: 1)
        if g { c.setFillColor(gray: 0, alpha: 1) }
        c.fill(CGRect(x: 0, y: 0, width: w * 2 + gap, height: h))
        c.interpolationQuality = .high
        c.draw(a, in: CGRect(x: 0, y: 0, width: w, height: h))
        c.draw(b, in: CGRect(x: w + gap, y: 0, width: w, height: h))
        return c.makeImage()
    }
    static func screen(_ a: CGImage, _ b: CGImage, gray g: Bool = false) -> CGImage? {
        guard let c = ctx(a.width, a.height, g) else { return nil }
        let r = CGRect(x: 0, y: 0, width: a.width, height: a.height)
        c.interpolationQuality = .high
        c.draw(a, in: r)
        c.setBlendMode(g ? .lighten : .screen)
        c.draw(b, in: r)
        return c.makeImage()
    }
    static func write(_ cg: CGImage, _ u: URL, png: Bool) -> Bool {
        guard let d = CGImageDestinationCreateWithURL(u as CFURL, (png ? UTType.png : UTType.jpeg).identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(d, cg, [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
        return CGImageDestinationFinalize(d)
    }
}
