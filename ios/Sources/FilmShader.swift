import Metal
import CoreImage
import CoreVideo
import UIKit

/* Filmový shader fotky v Metalu (FilmShader.metal = přepis FS / HS z webu). Hodnoty počítá web (Engine.render → rec) a posílá je
   jako slovník {u: {uExp: …, uGE: [r, g, b], …}, lut: "luts/log/P400.png", curve: base64 256×RGBA}; appka jen dodá snímek.
   Postup jako ve webu: snímek z logu → „zdroj hledáčku“ (lineární světlo → rameno → sRGB, CIColorCube) → mapa světel (≤ 512 px,
   mipmapy) → hlavní shader (výřez na poměr cíle, zoom, film, halation, bloom, glow, zrno …) do cílové textury. */
final class FilmGPU {
    static let shared: FilmGPU? = FilmGPU()
    let dev: MTLDevice
    let queue: MTLCommandQueue
    let filmPS: MTLRenderPipelineState
    let hiPS: MTLRenderPipelineState
    let wdPS: MTLRenderPipelineState?   // zdroj v Display P3 → sRGB kódování se zápornými složkami (qwide)
    let bkPS: MTLRenderPipelineState?   // hloubka (bokeh / mlha / mapa) v nativním editoru
    let lgPS: MTLRenderPipelineState?   // 10bit originál v logu → sRGB kódování se světly nad bílou (qlogsrc)
    let ci: CIContext
    let ciFlip: Bool          // Core Image píše do textury zdola nahoru → obraz před zápisem převrátit
    let dummy3D: MTLTexture
    let identCurve: MTLTexture
    static let viewCube = CameraEngine.logCube(n: 48, linearScale: nil, p3: true)
    private var luts: [String: MTLTexture] = [:]
    private let lock = NSLock()

    private init?() {
        guard let d = MTLCreateSystemDefaultDevice(), let q = d.makeCommandQueue() else { Ladeni.log("filmový shader: Metal chybí"); return nil }
        guard let lib = d.makeDefaultLibrary(), let vf = lib.makeFunction(name: "qvert"), let ff = lib.makeFunction(name: "qfilm"), let hf = lib.makeFunction(name: "qhi") else {
            Ladeni.log("filmový shader: knihovna shaderů chybí"); return nil }
        do {
            let pd = MTLRenderPipelineDescriptor()
            pd.vertexFunction = vf; pd.fragmentFunction = ff; pd.colorAttachments[0].pixelFormat = .bgra8Unorm
            filmPS = try d.makeRenderPipelineState(descriptor: pd)
            let hd = MTLRenderPipelineDescriptor()
            hd.vertexFunction = vf; hd.fragmentFunction = hf; hd.colorAttachments[0].pixelFormat = .rgba16Float
            hiPS = try d.makeRenderPipelineState(descriptor: hd)
            guard let wf = lib.makeFunction(name: "qwide") else { Ladeni.log("filmový shader: qwide chybí"); return nil }
            let wdD = MTLRenderPipelineDescriptor()
            wdD.vertexFunction = vf; wdD.fragmentFunction = wf; wdD.colorAttachments[0].pixelFormat = .rgba16Float
            wdPS = try d.makeRenderPipelineState(descriptor: wdD)
            if let lf = lib.makeFunction(name: "qlogsrc") {
                let ld = MTLRenderPipelineDescriptor()
                ld.vertexFunction = vf; ld.fragmentFunction = lf; ld.colorAttachments[0].pixelFormat = .rgba16Float
                lgPS = try? d.makeRenderPipelineState(descriptor: ld)
            } else { lgPS = nil }
            if let bf = lib.makeFunction(name: "qbokeh") {
                let bd = MTLRenderPipelineDescriptor()
                bd.vertexFunction = vf; bd.fragmentFunction = bf; bd.colorAttachments[0].pixelFormat = .rgba16Float
                bkPS = try? d.makeRenderPipelineState(descriptor: bd)
            } else { bkPS = nil }
        } catch { Ladeni.log("filmový shader: \(error.localizedDescription)"); return nil }
        dev = d; queue = q
        let ctx = CIContext(mtlDevice: d, options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .workingFormat: CIFormat.RGBAh, .cacheIntermediates: false])
        ci = ctx
        let t3 = MTLTextureDescriptor(); t3.textureType = .type3D; t3.pixelFormat = .rgba16Float; t3.width = 1; t3.height = 1; t3.depth = 1
        guard let dm = d.makeTexture(descriptor: t3) else { return nil }
        dummy3D = dm
        let cd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 256, height: 1, mipmapped: false)
        guard let ct = d.makeTexture(descriptor: cd) else { return nil }
        var px = [UInt8](repeating: 255, count: 1024)
        for i in 0..<256 { px[i * 4] = UInt8(i); px[i * 4 + 1] = UInt8(i); px[i * 4 + 2] = UInt8(i) }
        ct.replace(region: MTLRegionMake2D(0, 0, 256, 1), mipmapLevel: 0, withBytes: px, bytesPerRow: 1024)
        identCurve = ct
        ciFlip = FilmGPU.calibrate(ctx, d, q)
    }

    /* Na jakou stranu Core Image píše do textury Metalu (dokumentace to neříká jasně): bílý horní řádek (v CI y = 1) → je v řádku 0? */
    private static func calibrate(_ ci: CIContext, _ d: MTLDevice, _ q: MTLCommandQueue) -> Bool {
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 2, height: 2, mipmapped: false)
        td.usage = [.shaderRead, .shaderWrite, .renderTarget]; td.storageMode = .shared
        guard let t = d.makeTexture(descriptor: td), let cb = q.makeCommandBuffer() else { return false }
        let top = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: CGRect(x: 0, y: 1, width: 2, height: 1))
        let img = top.composited(over: CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 2, height: 2)))
        let dst = CIRenderDestination(mtlTexture: t, commandBuffer: cb)
        dst.colorSpace = nil
        do { _ = try ci.startTask(toRender: img, from: CGRect(x: 0, y: 0, width: 2, height: 2), to: dst, at: .zero) } catch { return false }
        cb.commit(); cb.waitUntilCompleted()
        var px = [UInt8](repeating: 0, count: 16)
        t.getBytes(&px, bytesPerRow: 8, from: MTLRegionMake2D(0, 0, 2, 2), mipmapLevel: 0)
        let flip = px[0] < 128
        Ladeni.log("filmový shader: Core Image píše do textury \(flip ? "zdola" : "shora") (\(px[0]) / \(px[8]))")
        return flip
    }

    /// LUT filmu z balíčku (Web/luts/…, řezy podle modré vedle sebe) jako 3D textura
    func lut(_ path: String) -> MTLTexture? {
        lock.lock(); defer { lock.unlock() }
        if let t = luts[path] { return t }
        guard !path.contains(".."), let url = Bundle.main.resourceURL?.appendingPathComponent("Web/" + path),
              let img = UIImage(contentsOfFile: url.path)?.cgImage, let (n, px) = ClipDevelop.lutPixels(img) else { Ladeni.log("filmový shader: LUT \(path) chybí"); return nil }
        var h = [Float16](repeating: 1, count: n * n * n * 4)
        for b in 0..<n { for g in 0..<n { for r in 0..<n {
            let si = (g * n * n + b * n + r) * 4, di = ((b * n + g) * n + r) * 4
            h[di] = Float16(px[si]); h[di + 1] = Float16(px[si + 1]); h[di + 2] = Float16(px[si + 2])
        } } }
        let td = MTLTextureDescriptor(); td.textureType = .type3D; td.pixelFormat = .rgba16Float; td.width = n; td.height = n; td.depth = n
        guard let t = dev.makeTexture(descriptor: td) else { return nil }
        h.withUnsafeBytes { t.replace(region: MTLRegionMake3D(0, 0, 0, n, n, n), mipmapLevel: 0, slice: 0, withBytes: $0.baseAddress!, bytesPerRow: n * 8, bytesPerImage: n * n * 8) }
        luts[path] = t
        return t
    }
}

/// Jeden uživatel shaderu (hledáček, vyvolání klipu) – vlastní pomocné textury; volat vždy ze stejné fronty
final class FilmShader {
    static let table: [(String, Int, Int)] = [("uZoom", 0, 1), ("uTime", 1, 1), ("uStatic", 2, 1), ("uExp", 3, 1), ("uTemp", 4, 1), ("uTint", 5, 1), ("uCon", 6, 1), ("uSat", 7, 1), ("uStr", 8, 1), ("uHal", 9, 1), ("uBloom", 10, 1), ("uVig", 11, 1), ("uFade", 12, 1), ("uSharp", 13, 1), ("uShad", 14, 1), ("uHil", 15, 1), ("uGrain", 16, 1), ("uGFreq", 17, 1), ("uGSharp", 18, 1), ("uGChroma", 19, 1), ("uGClump", 20, 1), ("uGMot", 21, 1), ("uGN", 22, 1), ("uFCon", 23, 1), ("uFSat", 24, 1), ("uFFade", 25, 1), ("uChar", 26, 1), ("uFSoft", 27, 1), ("uBToe", 28, 1), ("uBWL", 29, 1), ("uTr", 30, 1), ("uSeed", 31, 1), ("uGlow", 32, 1), ("uPol", 33, 1), ("uLat", 34, 1), ("uHR", 35, 1), ("uFBlur", 36, 1), ("uGV", 37, 1), ("uFV", 38, 1), ("uNeg", 39, 1), ("uApl", 40, 1), ("uEst", 41, 1), ("uHV", 42, 1), ("uLut", 43, 1), ("uCover", 44, 2), ("uRes", 46, 2), ("uGE", 48, 3), ("uSh", 51, 3), ("uHi", 54, 3), ("uBW", 57, 3), ("uBTone", 60, 3), ("uGSh", 63, 3), ("uGMid", 66, 3), ("uGHi", 69, 3), ("uTrMs", 72, 3), ("uTrSs", 75, 3), ("uTrMr", 78, 3), ("uTrSr", 81, 3), ("uLF", 84, 3), ("uHsl", 87, 24), ("uPeak", 111, 1), ("uGP", 112, 1), ("uNV", 113, 1), ("uUmF", 114, 1), ("uNH", 115, 4), ("uHE", 119, 1), ("uDirA", 120, 1), ("uZeb", 121, 1), ("uMk", 122, 1), ("uMS", 123, 4), ("uMK", 127, 4), ("uMB", 131, 4), ("uMD", 135, 4), ("uMH", 139, 4), ("uMW", 143, 4), ("uVFlash", 147, 1), ("uIR", 148, 1), ("uIRHue", 149, 1), ("uTF", 150, 1), ("uDHal", 151, 1), ("uFocus", 152, 1), ("uDAmt", 153, 1), ("uWide", 154, 1), ("uMist", 155, 1), ("uMistP", 156, 1), ("uHdr", 157, 1)]
    static let count = 158
    static let idx: [String: Int] = Dictionary(uniqueKeysWithValues: table.map { ($0.0, $0.1) })
    let gpu: FilmGPU
    private var src: MTLTexture?
    private var hl: MTLTexture?
    private var zb: MTLTexture?
    private var mk: MTLTexture?
    private var md2: MTLTexture?
    private var dpT: MTLTexture?, bkT: MTLTexture?
    /// hloubka z nativního editoru: dfx = [režim, ostření, clona, sklo, síla mlhy], dimg = šedá hloubka (blízko = 1) ve stejném ořezu jako zdroj
    private var dfx: [Float] = []
    private var dimg: CIImage?
    /// tone fusion: mapa zisku (R = (EV + 4) / 8) ve stejném ořezu jako zdroj (nativní editor, tfMap)
    private var tfimg: CIImage?
    private var tfT: MTLTexture?
    private let cube: CIFilter
    private var base = [Float](repeating: 0, count: FilmShader.count)
    private var lutT: MTLTexture?
    private var lutW: MTLTexture?      // tatáž simulace filmu se vstupem v Display P3 (luts/p3/), jen pro barvy mimo Rec.709
    private var wideSrc = false        // zdroj je fotka v Display P3 („blobp3“)
    private var hdrSrc = false         // zdroj = 10bit originál v logu („bloblog“)
    private var lgT: MTLTexture?
    private var wdT: MTLTexture?
    private var curveT: MTLTexture?
    private(set) var ready = false

    init?() {
        guard let g = FilmGPU.shared else { return nil }
        gpu = g
        cube = CameraEngine.cubeFilter(FilmGPU.viewCube)
    }

    /// {u, lut, curve} z webu
    func configure(_ m: [String: Any]) {
        if let u = m["u"] as? [String: Any] {
            var b = [Float](repeating: 0, count: Self.count)
            for (n, o, c) in Self.table {
                guard let v = u[n] else { continue }
                if let a = v as? [Any] { for i in 0..<min(c, a.count) { b[o + i] = Float((a[i] as? Double) ?? 0) } }
                else if let d = v as? Double { b[o] = Float(d) }
            }
            base = b; ready = true
        }
        lutT = (m["lut"] as? String).flatMap { gpu.lut($0) }
        lutW = (m["lut"] as? String).flatMap { p in
            guard p.hasPrefix("luts/log/") else { return nil }
            let w = p.replacingOccurrences(of: "luts/log/", with: "luts/p3/")
            return FilmParams.has(w) ? gpu.lut(w) : nil
        }
        wideSrc = (m["wide"] as? Bool) ?? false
        hdrSrc = ((m["hdr"] as? Bool) ?? false) && gpu.lgPS != nil
        dfx = ((m["dfx"] as? [Double]) ?? []).map { Float($0) }; dimg = m["dimg"] as? CIImage; tfimg = m["tfimg"] as? CIImage
        if let s = m["curve"] as? String, let d = Data(base64Encoded: s), d.count == 1024 {
            if curveT == nil { curveT = gpu.dev.makeTexture(descriptor: MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 256, height: 1, mipmapped: false)) }
            d.withUnsafeBytes { curveT?.replace(region: MTLRegionMake2D(0, 0, 256, 1), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: 1024) }
        } else { curveT = nil }
    }

    /// Display P3 (jméno, nebo stejný ICC profil po načtení ze souboru)
    static func isP3(_ cs: CGColorSpace?) -> Bool {
        guard let cs, cs.model == .rgb else { return false }
        if (cs.name as String?) == (CGColorSpace.displayP3 as String) { return true }
        guard let a = cs.copyICCData() as Data?, let b = CGColorSpace(name: CGColorSpace.displayP3)?.copyICCData() as Data? else { return false }
        return a == b
    }

    private func tex(_ old: MTLTexture?, _ w: Int, _ h: Int) -> MTLTexture? {
        if let o = old, o.width == w, o.height == h { return o }
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: w, height: h, mipmapped: true)
        td.usage = [.shaderRead, .shaderWrite, .renderTarget]; td.storageMode = .private
        return gpu.dev.makeTexture(descriptor: td)
    }

    private func pass(_ cb: MTLCommandBuffer, _ ps: MTLRenderPipelineState, _ out: MTLTexture, _ u: [Float], _ ts: [MTLTexture]) {
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = out; rp.colorAttachments[0].loadAction = .dontCare; rp.colorAttachments[0].storeAction = .store
        guard let e = cb.makeRenderCommandEncoder(descriptor: rp) else { return }
        e.setRenderPipelineState(ps)
        u.withUnsafeBytes { e.setFragmentBytes($0.baseAddress!, length: $0.count, index: 0) }
        for (i, t) in ts.enumerated() { e.setFragmentTexture(t, index: i) }
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        e.endEncoding()
    }

    /// img = snímek kamery (kódy Apple Logu, když log), maxSide = zdroj zmenšit na nejvýš tolik px (hledáček 1280 jako ve webu)
    /// still = fotka (export z DNG): statické zrno a zdroj ve float → mapa světel z inverze ramene až do 0,9995
    func encode(_ img: CIImage, log: Bool, mirror: Bool, zoom: Float, time: Float, est: Float? = nil, peak: Float = 0, maxSide: CGFloat, out: MTLTexture, cb: MTLCommandBuffer, still: Bool = false, expAdj: Float = 0, mask: CIImage? = nil, mask2: CIImage? = nil) throws {
        let e = img.extent, k = min(1, maxSide / max(e.width, e.height))
        let W = max(1, Int((e.width * k).rounded())), H = max(1, Int((e.height * k).rounded()))
        var s = img
        if log { cube.setValue(s, forKey: kCIInputImageKey); s = cube.outputImage ?? s }
        s = s.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
        if k < 0.999 { s = s.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: k, kCIInputAspectRatioKey: 1]) }
        let r = CGRect(x: 0, y: 0, width: W, height: H)
        s = s.clampedToExtent().cropped(to: r)
        if mirror { s = s.transformed(by: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: CGFloat(W), ty: 0)) }
        if gpu.ciFlip { s = s.transformed(by: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(H))) }
        guard let st = tex(src, W, H) else { throw QError(message: "není paměť na snímek") }
        src = st
        let dst = CIRenderDestination(mtlTexture: st, commandBuffer: cb)
        dst.colorSpace = nil
        _ = try gpu.ci.startTask(toRender: s.cropped(to: r), from: r, to: dst, at: .zero)
        // Display P3 → sRGB kódování, barvy mimo Rec.709 jako záporné složky
        var stS: MTLTexture = st
        let wide = log || (wideSrc && !hdrSrc), wOK = (wide || hdrSrc) && lutW != nil
        if hdrSrc, let lp = gpu.lgPS {
            guard let lt = tex(lgT, W, H) else { throw QError(message: "není paměť na snímek") }
            lgT = lt; pass(cb, lp, lt, [wOK ? 1 : 0, 0], [st]); stS = lt
        } else if wide, let wp = gpu.wdPS {
            guard let wt = tex(wdT, W, H) else { throw QError(message: "není paměť na snímek") }
            wdT = wt; pass(cb, wp, wt, [wOK ? 1 : 0, 0], [st]); stS = wt
        }
        // zebra „senzor“: maska kódů Apple Logu nad stropem senzoru ((kód − 0,855)·60 po kanálech), stejná geometrie jako zdroj
        var zbT: MTLTexture?
        if log, let zi = Self.idx["uZeb"], base[zi] > 0.5, base[zi] < 1.5 {
            let zb0 = CGFloat(-60 * CameraEngine.zebCode) // práh = strop senzoru z histogramu (CameraEngine.meter), jinak 0,855
            var z = img.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 60, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 60, z: 0, w: 0),
                                                                     "inputBVector": CIVector(x: 0, y: 0, z: 60, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                                                                     "inputBiasVector": CIVector(x: zb0, y: zb0, z: zb0, w: 0)])
            z = z.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
            if k < 0.999 { z = z.transformed(by: CGAffineTransform(scaleX: k, y: k)) }
            z = z.clampedToExtent().cropped(to: r)
            if mirror { z = z.transformed(by: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: CGFloat(W), ty: 0)) }
            if gpu.ciFlip { z = z.transformed(by: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(H))) }
            if let zt = tex(zb, W, H) { zb = zt; let zd = CIRenderDestination(mtlTexture: zt, commandBuffer: cb); zd.colorSpace = nil
                _ = try gpu.ci.startTask(toRender: z.cropped(to: r), from: r, to: zd, at: .zero); zbT = zt }
        }
        // masky lokálních úprav (R předmět, G obloha) – natáhnout na zdroj, stejná geometrie
        var mkT: MTLTexture?, mdT: MTLTexture?
        // maska podle hloubky (šedá, blízko = 1) – vlastní textura, ať Core Image nepremultiplikuje kanály alfou
        if var m = mask2, m.extent.width > 0, let mi = Self.idx["uMk"], base[mi] > 0.5 {
            m = m.transformed(by: CGAffineTransform(translationX: -m.extent.minX, y: -m.extent.minY))
            m = m.transformed(by: CGAffineTransform(scaleX: CGFloat(W) / m.extent.width, y: CGFloat(H) / m.extent.height)).clampedToExtent().cropped(to: r)
            if mirror { m = m.transformed(by: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: CGFloat(W), ty: 0)) }
            if gpu.ciFlip { m = m.transformed(by: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(H))) }
            if let mt = tex(md2, W, H) { md2 = mt; let dd = CIRenderDestination(mtlTexture: mt, commandBuffer: cb); dd.colorSpace = nil
                _ = try gpu.ci.startTask(toRender: m.cropped(to: r), from: r, to: dd, at: .zero); mdT = mt }
        }
        if var m = mask, m.extent.width > 0, let mi = Self.idx["uMk"], base[mi] > 0.5 {
            m = m.transformed(by: CGAffineTransform(translationX: -m.extent.minX, y: -m.extent.minY))
            m = m.transformed(by: CGAffineTransform(scaleX: CGFloat(W) / m.extent.width, y: CGFloat(H) / m.extent.height)).clampedToExtent().cropped(to: r)
            if mirror { m = m.transformed(by: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: CGFloat(W), ty: 0)) }
            if gpu.ciFlip { m = m.transformed(by: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(H))) }
            if let mt = tex(mk, W, H) { mk = mt; let md = CIRenderDestination(mtlTexture: mt, commandBuffer: cb); md.colorSpace = nil
                _ = try gpu.ci.startTask(toRender: m.cropped(to: r), from: r, to: md, at: .zero); mkT = mt }
        }
        // tone fusion: mapa zisku natažená na zdroj
        var tfTex: MTLTexture?
        if var m = tfimg, m.extent.width > 0, let ti = Self.idx["uTF"], base[ti] > 0 {
            m = m.transformed(by: CGAffineTransform(translationX: -m.extent.minX, y: -m.extent.minY))
            m = m.transformed(by: CGAffineTransform(scaleX: CGFloat(W) / m.extent.width, y: CGFloat(H) / m.extent.height)).clampedToExtent().cropped(to: r)
            if mirror { m = m.transformed(by: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: CGFloat(W), ty: 0)) }
            if gpu.ciFlip { m = m.transformed(by: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(H))) }
            if let tt = tex(tfT, W, H) { tfT = tt; let td = CIRenderDestination(mtlTexture: tt, commandBuffer: cb); td.colorSpace = nil
                _ = try gpu.ci.startTask(toRender: m.cropped(to: r), from: r, to: td, at: .zero); tfTex = tt }
        }
        // hloubka (nativní editor): bokeh / mlha / mapa na zdroji před filmem; Halation (režim 3) jen hloubku pro hlavní shader
        var sT: MTLTexture = stS
        var dHalT: MTLTexture?
        if dfx.count >= 5, dfx[0] > 2.5, dfx[0] < 3.5, var dm = dimg, dm.extent.width > 0 {
            dm = dm.transformed(by: CGAffineTransform(translationX: -dm.extent.minX, y: -dm.extent.minY))
            dm = dm.transformed(by: CGAffineTransform(scaleX: CGFloat(W) / dm.extent.width, y: CGFloat(H) / dm.extent.height)).clampedToExtent().cropped(to: r)
            if mirror { dm = dm.transformed(by: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: CGFloat(W), ty: 0)) }
            if gpu.ciFlip { dm = dm.transformed(by: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(H))) }
            if let dt = tex(dpT, W, H) { dpT = dt; let dd = CIRenderDestination(mtlTexture: dt, commandBuffer: cb); dd.colorSpace = nil
                _ = try gpu.ci.startTask(toRender: dm.cropped(to: r), from: r, to: dd, at: .zero)
                if let b = cb.makeBlitCommandEncoder() { b.generateMipmaps(for: dt); b.endEncoding() }
                dHalT = dt }
        } else if dfx.count >= 5, dfx[0] > 0.5, var dm = dimg, dm.extent.width > 0, let bps = gpu.bkPS {
            dm = dm.transformed(by: CGAffineTransform(translationX: -dm.extent.minX, y: -dm.extent.minY))
            dm = dm.transformed(by: CGAffineTransform(scaleX: CGFloat(W) / dm.extent.width, y: CGFloat(H) / dm.extent.height)).clampedToExtent().cropped(to: r)
            if mirror { dm = dm.transformed(by: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: CGFloat(W), ty: 0)) }
            if gpu.ciFlip { dm = dm.transformed(by: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(H))) }
            if let dt = tex(dpT, W, H), let bt = tex(bkT, W, H) {
                dpT = dt; bkT = bt
                let dd = CIRenderDestination(mtlTexture: dt, commandBuffer: cb); dd.colorSpace = nil
                _ = try gpu.ci.startTask(toRender: dm.cropped(to: r), from: r, to: dd, at: .zero)
                if let b = cb.makeBlitCommandEncoder() { b.generateMipmaps(for: stS); b.endEncoding() }
                pass(cb, bps, bt, [dfx[0], dfx[1], dfx[2], dfx[3], Float(W), Float(H), dfx[4]], [stS, dt])
                sT = bt
            }
        }
        // mapa světel ≤ 512 px
        let kh = min(1, 512 / Double(max(W, H))), hw = max(1, Int((Double(W) * kh).rounded())), hh = max(1, Int((Double(H) * kh).rounded()))
        guard let ht = tex(hl, hw, hh) else { throw QError(message: "není paměť na mapu světel") }
        hl = ht
        if let b = cb.makeBlitCommandEncoder() { b.generateMipmaps(for: sT); b.endEncoding() }
        pass(cb, gpu.hiPS, ht, [1 / Float(hw), 1 / Float(hh), max(0, log2(Float(W) / Float(hw) / 4)), hdrSrc ? 3 : (log ? 1 : (still ? 2 : 0))], [sT])
        if let b = cb.makeBlitCommandEncoder() { b.generateMipmaps(for: ht); b.endEncoding() }
        // hlavní shader
        var u = base
        func set0(_ n: String, _ v: Float) { if let o = Self.idx[n] { u[o] = v } }
        if expAdj != 0, let o = Self.idx["uExp"] { u[o] += expAdj }
        set0("uWide", wOK ? 1 : 0)
        set0("uHdr", hdrSrc ? 1 : 0)
        if hdrSrc { set0("uHE", 0) } // skutečná světla už jsou ve zdroji – energie z mapy světel by se přičetla dvakrát
        if mdT == nil, let o = Self.idx["uMD"] { for j in 0..<4 { u[o + j] = 0 } }
        for n in ["uMH", "uMW"] { if let o = Self.idx[n] { if mkT == nil { for j in 0..<3 { u[o + j] = 0 } }; if mdT == nil { u[o + 3] = 0 } } }
        if mkT == nil, let o = Self.idx["uMS"] { for j in 0..<12 { u[o + j] = 0 } }
        if tfTex == nil, let o = Self.idx["uTF"] { u[o] = 0 }
        set0("uDHal", dHalT != nil ? 1 : 0)
        if let t = dHalT { _ = t; set0("uFocus", dfx[1]); set0("uDAmt", dfx[2]) }
        if mkT == nil && mdT == nil, let o = Self.idx["uMk"] { u[o] = 0 } // bez masky žádné lokální úpravy // kamera ještě dojíždí na novou expozici → dorovnat po snímcích
        let ow = Float(out.width), oh = Float(out.height), sAR = Float(W) / Float(H), dAR = ow / oh
        func set(_ n: String, _ v: [Float]) { if let o = Self.idx[n] { for (i, x) in v.enumerated() { u[o + i] = x } } }
        set("uZoom", [max(1, zoom)]); set("uTime", [time]); set("uStatic", [still ? 1 : 0]); set("uRes", [ow, oh])
        set("uCover", dAR > sAR ? [1, sAR / dAR] : [dAR / sAR, 1])
        if let est { set("uEst", [est]) }
        set("uPeak", [peak > 0 ? max(1, peak * Float(k)) : 0]) // krok v texelech zdroje = zoom kamery × zmenšení zdroje
        pass(cb, gpu.filmPS, out, u, [sT, curveT ?? gpu.identCurve, lutT ?? gpu.dummy3D, ht, zbT ?? gpu.identCurve, mkT ?? gpu.identCurve, mdT ?? gpu.identCurve, tfTex ?? gpu.identCurve, dHalT ?? gpu.identCurve, lutW ?? gpu.dummy3D])
    }
}
