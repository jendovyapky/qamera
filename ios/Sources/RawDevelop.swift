import AVFoundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers

// Nativní vyvolání RAW (Core Image) – stejná matematika jako develop() v docs/preview/raw.js:
// expozice podle telefonu doladěná k průměru 0,17 (bez přepálení velkých světlých ploch), měkké filmové rameno
// světel se zachovaným odstínem (film v2 ho vrátí), mapa světel (jen světla nad 1,2) pro halation a bloom.
// Rychlejší než wasm ve WebView a zvládne i 48 Mpx ProRAW (zmenší se na 4096 px jako export).
enum RawDevelop {
    struct Output {
        let jpg: Data
        let hl: Data?
        let ev: Double
        var log: Data? = nil   // 10bit HEIC v logu (P3, bez ramene) = „bloblog“
    }

    /// kód 10bit originálu: c = (log2(v / 0,18 + 2^-8) + 8) / 14 (−8 … +6 EV kolem šedé, černá = 0); qlogsrc v shaderu je inverze
    @inline(__always) static func logEnc(_ v: Float) -> Float { min(1, max(0, (log2(max(v, 0) / 0.18 + 0.00390625) + 8) / 14)) }
    private static let p3c = CGColorSpace(name: CGColorSpace.displayP3)!
    /// 16bit kódy (RGBX, řádky shora) → CIImage bez správy barev
    static func logImage(_ px: [UInt16], w: Int, h: Int) -> CIImage? {
        let d = px.withUnsafeBytes { Data($0) }
        guard let pr = CGDataProvider(data: d as CFData),
              let cg = CGImage(width: w, height: h, bitsPerComponent: 16, bitsPerPixel: 64, bytesPerRow: w * 8, space: p3c,
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue),
                               provider: pr, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        return CIImage(cgImage: cg, options: [.colorSpace: NSNull()])
    }
    /// 10bit HEIC z kódů logu; ověří, že soubor má ≥ 10 bitů a že se kódy přečtou zpátky stejně (jinak nil = fotka bez logu)
    static func heif10(_ img0: CIImage) -> Data? {
        let img = img0.transformed(by: CGAffineTransform(translationX: -img0.extent.minX, y: -img0.extent.minY))
        guard let d = try? rawCtx.heif10Representation(of: img, colorSpace: p3c, options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.9]) else {
            Ladeni.log("10bit originál: HEIC se nezapsal"); return nil }
        let depth = CGImageSourceCreateWithData(d as CFData, nil).flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] }?[kCGImagePropertyDepth] as? Int ?? 0
        guard depth >= 10, let back = CIImage(data: d, options: [.colorSpace: NSNull()]) else { Ladeni.log("10bit originál: hloubka \(depth) bitů → bez logu"); return nil }
        func probe(_ i: CIImage) -> [Float] {
            let e = i.extent, k = 32 / max(e.width, e.height)
            let s = i.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY)).transformed(by: CGAffineTransform(scaleX: k, y: k))
            let r = CGRect(x: 0, y: 0, width: 32, height: 32).intersection(s.extent).integral
            var b = [Float](repeating: 0, count: max(1, Int(r.width * r.height)) * 4)
            b.withUnsafeMutableBytes { p in rawCtx.render(s, toBitmap: p.baseAddress!, rowBytes: Int(r.width) * 16, bounds: r, format: .RGBAf, colorSpace: nil) }
            return b
        }
        let a = probe(img), b = probe(back)
        var mx: Float = 0, sm: Float = 0
        for i in 0..<min(a.count, b.count) where i % 4 != 3 { let dd = abs(a[i] - b[i]); mx = max(mx, dd); sm += dd }
        let avg = sm / Float(max(1, min(a.count, b.count) * 3 / 4))
        guard avg < 0.01, mx < 0.08 else { Ladeni.log("10bit originál: kódy po načtení nesedí (průměr \(avg), max \(mx)) → bez logu"); return nil }
        return d
    }

    private static let lin = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
    private static let p3cs = CGColorSpace(name: CGColorSpace.displayP3)!
    /// lineární Rec.709 (i se zápornými složkami) → lineární Display P3
    @inline(__always) static func toP3(_ r: inout Float, _ g: inout Float, _ b: inout Float) {
        let r0 = r, g0 = g, b0 = b
        r = max(0, 0.8225337 * r0 + 0.1775458 * g0)
        g = max(0, 0.0331171 * r0 + 0.9668481 * g0)
        b = max(0, 0.0170564 * r0 + 0.0724006 * g0 + 0.9104893 * b0)
    }
    private static let ctx = CIContext(options: [.workingColorSpace: lin, .cacheIntermediates: false])
    // bez správy barev, plovoucí mezivýsledky (kódy logu projdou beze změny)
    private static let rawCtx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .workingFormat: CIFormat.RGBAh, .cacheIntermediates: false])
    private static let srgbLUT: [UInt8] = (0...4096).map { i in
        let v = Double(i) / 4096
        return UInt8((255 * (v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055)).rounded())
    }

    /// RAW filtr se stejným nastavením pro vyvolání do galerie i pro export z DNG.
    /// clean = pokus „čisté vyvolání“ (rozbor Process Zero od Codexu): doostření, kontrast, detail, moaré a stíny na nulu,
    /// bez stlačení gamutu, s korekcí objektivu. Hodnoty před a po jdou do deníku.
    static func rawFilter(_ data: Data, maxSide: Int, denoise: Bool, clean: Bool, wide: Bool = true) throws -> CIRAWFilter {
        guard let f = CIRAWFilter(imageData: data, identifierHint: UTType("com.adobe.raw-image")?.identifier) else {
            throw QError(message: "RAW se nepodařilo otevřít")
        }
        let n = f.nativeSize
        f.scaleFactor = Float(min(1, Double(maxSide) / Double(max(n.width, n.height, 1))))
        func st() -> String {
            String(format: "ostrost %@ kontrast %@ detail %@ moaré %@ stíny %.2f gamut %@ čočka %@ šum jas %.2f barva %.2f baseline %.2f",
                   f.isSharpnessSupported ? String(format: "%.2f", f.sharpnessAmount) : "–", f.isContrastSupported ? String(format: "%.2f", f.contrastAmount) : "–",
                   f.isDetailSupported ? String(format: "%.2f", f.detailAmount) : "–", f.isMoireReductionSupported ? String(format: "%.2f", f.moireReductionAmount) : "–",
                   f.shadowBias, f.isGamutMappingEnabled ? "zap" : "vyp", f.isLensCorrectionSupported ? (f.isLensCorrectionEnabled ? "zap" : "vyp") : "–",
                   f.luminanceNoiseReductionAmount, f.colorNoiseReductionAmount, f.baselineExposure)
        }
        let before = st()
        // Expozice podle telefonu (baselineExposure z DNG = co změřil iPhone), jen lineární odezva bez Apple tónové křivky
        f.boostAmount = 0
        if wide { f.isGamutMappingEnabled = false } // syté barvy (LED, neon) nestlačovat do sRGB, uloží se do Display P3
        f.exposure = 0
        if f.isLocalToneMapSupported { f.localToneMapAmount = 0 }
        // odšumění navíc jen pro jeden snímek ze senzoru (Bayer); ProRAW je už odšuměný Applem – další odšumění ho jen rozmaže do fleků
        if denoise {
            if f.isColorNoiseReductionSupported { f.colorNoiseReductionAmount = 1 }
            if f.isLuminanceNoiseReductionSupported { f.luminanceNoiseReductionAmount = max(f.luminanceNoiseReductionAmount, 0.5) }
        }
        if clean {
            if f.isSharpnessSupported { f.sharpnessAmount = 0 }
            if f.isContrastSupported { f.contrastAmount = 0 }
            if f.isDetailSupported { f.detailAmount = 0 }
            if f.isMoireReductionSupported { f.moireReductionAmount = 0 }
            f.shadowBias = 0
            f.isGamutMappingEnabled = false
            if f.isLensCorrectionSupported { f.isLensCorrectionEnabled = true }
        }
        Ladeni.log("RAW filtr\(clean ? " ČISTÝ" : "") \(n.width)x\(n.height): před \(before) | po \(st())")
        return f
    }

    /// Import: celkový jas, jaký RAW dostane ve Fotkách (výchozí vyvolání Applu ve zmenšenině, geometrický průměr jasu na lineárním světle).
    /// Jen jako cíl expozice (targetMean) – tónovou křivku ani lokální úpravy Applu nepřebíráme.
    static func appleMean(_ data: Data) -> Double? {
        guard let f = CIRAWFilter(imageData: data, identifierHint: UTType("com.adobe.raw-image")?.identifier) else { return nil }
        let n = f.nativeSize
        f.scaleFactor = Float(min(1, 256 / Double(max(n.width, n.height, 1))))
        guard let img = f.outputImage else { return nil }
        let e = img.extent.integral, w = Int(e.width), h = Int(e.height)
        guard w > 0, h > 0 else { return nil }
        var b = [Float](repeating: 0, count: w * h * 4)
        b.withUnsafeMutableBytes { p in ctx.render(img, toBitmap: p.baseAddress!, rowBytes: w * 16, bounds: e, format: .RGBAf, colorSpace: lin) }
        var s = 0.0, c = 0.0
        for i in stride(from: 0, to: w * h * 4, by: 4) {
            let y = 0.2126 * Double(b[i]) + 0.7152 * Double(b[i + 1]) + 0.0722 * Double(b[i + 2])
            s += log2(max(y, 1e-5)); c += 1 }
        guard c > 0 else { return nil }
        let m = pow(2, s / c)
        return m.isFinite && m > 0 ? m : nil
    }

    static func develop(_ data: Data, maxSide: Int = 4096, hlMax: Int = 512, targetMean: Double? = nil, denoise: Bool = true, fixedEV: Double? = nil, clean: Bool = false, logOut: Bool = false, meter: ((Int, Int) -> CGRect)? = nil) throws -> Output {
        let f = try rawFilter(data, maxSide: maxSide, denoise: denoise, clean: clean)
        guard let img = f.outputImage else { throw QError(message: "RAW se nepodařilo vyvolat") }
        return try develop(image: img, maxSide: maxSide, hlMax: hlMax, fixedEV: fixedEV, targetMean: targetMean, logOut: logOut, meter: meter)
    }

    /// Vyvolání pro export z DNG: stejná expozice a rameno jako fotka v galerii, ale bez 8bitového mezikroku –
    /// výsledek je CIImage s plovoucími hodnotami ve stejném kódování jako JPEG galerie (sRGB přes rameno).
    /// gains = srovnání na hledáček z webu (po kanálech, na světle před ramenem jako applyGains).
    static func developFloat(_ data: Data, maxSide: Int, ev: Double, gains: [Float], denoise: Bool, clean: Bool, wide: Bool = false) throws -> CIImage {
        let f = try rawFilter(data, maxSide: maxSide, denoise: denoise, clean: clean, wide: wide)
        guard var img = f.outputImage else { throw QError(message: "RAW se nepodařilo vyvolat") }
        let e0 = img.extent, ks = min(1, CGFloat(maxSide) / max(e0.width, e0.height, 1))
        if ks < 1 { img = img.transformed(by: CGAffineTransform(scaleX: ks, y: ks)) }
        let ext = img.extent.integral, W = Int(ext.width), H = Int(ext.height)
        guard W > 0, H > 0 else { throw QError(message: "prázdný RAW") }
        let g = Float(pow(2, ev)), gr = g * (gains.count > 0 ? gains[0] : 1), gg = g * (gains.count > 1 ? gains[1] : 1), gb = g * (gains.count > 2 ? gains[2] : 1)
        var out = [Float16](repeating: 1, count: W * H * 4)
        let band = 256
        var buf = [Float16](repeating: 0, count: W * band * 4)
        @inline(__always) func enc(_ v: Float) -> Float { v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055 }
        for y0 in stride(from: 0, to: H, by: band) {
            let bh = min(band, H - y0)
            let r = CGRect(x: ext.minX, y: ext.maxY - CGFloat(y0 + bh), width: CGFloat(W), height: CGFloat(bh))
            buf.withUnsafeMutableBytes { p in ctx.render(img, toBitmap: p.baseAddress!, rowBytes: W * 8, bounds: r, format: .RGBAh, colorSpace: lin) }
            for yy in 0..<bh {
                for x in 0..<W {
                    let s = (yy * W + x) * 4
                    // wide: jako fotka „blobp3“ – jas a rameno v Rec.709 se zápornými složkami, zisky a výstup v Display P3
                    var rr = Float(buf[s]) * (wide ? g : gr), g2 = Float(buf[s + 1]) * (wide ? g : gg), b = Float(buf[s + 2]) * (wide ? g : gb)
                    if !wide { rr = max(0, rr); g2 = max(0, g2); b = max(0, b) }
                    let m = max(rr, g2, b)
                    if m > 0.55 { let fm = 0.55 + 0.45 * (1 - exp(-(m - 0.55) / 0.45)), kk = fm / m; rr *= kk; g2 *= kk; b *= kk }
                    if wide {
                        toP3(&rr, &g2, &b)
                        if gains.count > 2 { rr = gainEnc(rr, gains[0]); g2 = gainEnc(g2, gains[1]); b = gainEnc(b, gains[2]) }
                    }
                    let o = ((y0 + yy) * W + x) * 4
                    out[o] = Float16(enc(min(rr, 1))); out[o + 1] = Float16(enc(min(g2, 1))); out[o + 2] = Float16(enc(min(b, 1)))
                }
            }
        }
        let d = out.withUnsafeBytes { Data($0) }
        return CIImage(bitmapData: d, bytesPerRow: W * 8, size: CGSize(width: W, height: H), format: .RGBAh, colorSpace: nil)
    }

    /// zisk na světle po kanálu, hodnota je za ramenem (jako CaptureSave.applyGains)
    @inline(__always) private static func gainEnc(_ v: Float, _ k: Float) -> Float {
        if abs(k - 1) < 0.001 { return v }
        let x: Float = (v > 0.55 ? 0.55 - 0.45 * log(max(1e-4, 1 - (v - 0.55) / 0.45)) : v) * k
        return x > 0.55 ? 0.55 + 0.45 * (1 - exp(-(x - 0.55) / 0.45)) : x
    }

    // Vyvolání z lineárního obrazu (RAW, nebo snímek z Apple Logu z CameraEngine): fixedEV = bez měření expozice
    // Apple Log (Rec.2020) → lineární Rec.709: tabulka 4096 bodů + matice, počítá se ve float po pixelech
    private static let logTab: [Float] = (0...4096).map { Float(ClipDevelop.appleLogToLinear(Double($0) / 4096)) }
    private static let m2020: [Float] = [1.6605, -0.5876, -0.0728, -0.1246, 1.1329, -0.0083, -0.0182, -0.1006, 1.1187]
    @inline(__always) private static func fromLog(_ r: inout Float, _ g: inout Float, _ b: inout Float) {
        let t = logTab
        @inline(__always) func L(_ v: Float) -> Float {
            let x = min(4096, max(0, v * 4096)), i = min(4095, Int(x)), f = x - Float(i)
            return t[i] + (t[i + 1] - t[i]) * f
        }
        let r0 = L(r), g0 = L(g), b0 = L(b), m = m2020
        r = m[0] * r0 + m[1] * g0 + m[2] * b0 // záporné = mimo Rec.709
        g = m[3] * r0 + m[4] * g0 + m[5] * b0
        b = m[6] * r0 + m[7] * g0 + m[8] * b0
    }

    static func develop(image img0: CIImage, maxSide: Int = 4096, hlMax: Int = 512, fixedEV: Double?, logInput: Bool = false, targetMean: Double? = nil, logOut: Bool = false, meter: ((Int, Int) -> CGRect)? = nil) throws -> Output {
        var img = img0
        let e0 = img.extent, ks = min(1, CGFloat(maxSide) / max(e0.width, e0.height, 1))
        if ks < 1 { img = img.transformed(by: CGAffineTransform(scaleX: ks, y: ks)) }
        let ext = img.extent.integral
        let W = Int(ext.width), H = Int(ext.height)
        guard W > 0, H > 0 else { throw QError(message: "prázdný RAW") }

        // 1) expozice ze zmenšeniny (~200 px)
        let k = min(1, 220 / CGFloat(max(W, H)))
        let small = img.transformed(by: CGAffineTransform(scaleX: k, y: k)).cropped(to: CGRect(x: ext.minX * k, y: ext.minY * k, width: ext.width * k, height: ext.height * k).integral)
        let se = small.extent.integral, sw = Int(se.width), sh = Int(se.height)
        var sb = [Float](repeating: 0, count: max(1, sw * sh * 4))
        sb.withUnsafeMutableBytes { p in (logInput ? rawCtx : ctx).render(small, toBitmap: p.baseAddress!, rowBytes: sw * 16, bounds: se, format: .RGBAf, colorSpace: logInput ? nil : lin) }
        var ls = 0.0, ln = 0.0
        var mx = [Float]()
        // měřit jen výřez, který bude ve fotce (= co měřil hledáček: formát, digitální a optický zoom); dřív celý snímek → při 2× jiný jas
        let mr = meter?(sw, sh) ?? CGRect(x: 0, y: 0, width: sw, height: sh)
        let mx0 = Int(mr.minX), mx1 = Int(mr.maxX), my0 = Int(mr.minY), my1 = Int(mr.maxY)
        mx.reserveCapacity(sw * sh)
        for i in stride(from: 0, to: sw * sh * 4, by: 4) {
            if logInput { var r = sb[i], g = sb[i + 1], b = sb[i + 2]; fromLog(&r, &g, &b); sb[i] = r; sb[i + 1] = g; sb[i + 2] = b }
            let y = 0.2126 * Double(sb[i]) + 0.7152 * Double(sb[i + 1]) + 0.0722 * Double(sb[i + 2])
            let px = (i / 4) % sw, py = (i / 4) / sw
            if px >= mx0, px < mx1, py >= my0, py < my1 { ls += log2(max(y, 1e-5)); ln += 1 }
            mx.append(max(sb[i], sb[i + 1], sb[i + 2]))
        }
        mx.sort()
        // Doladění k průměru 0,17 (= jako iPhone měří hledáček i Apple Log); světla chrání jen o max 0,5 EV
        // (99,5. percentil do 2,0 = rozsah, který film v2 ve webu vrátí z ramene). Dřív strop 0,92 ztmavil protisvětlo až o 3,5 EV oproti hledáčku.
        let p995 = Double(mx.isEmpty ? 0 : mx[min(mx.count - 1, mx.count * 995 / 1000)])
        let evMean = max(-2, min(1, log2(0.17) - ls / max(ln, 1)))
        let evHi = p995 > 0 ? log2(2.0 / p995) : 4
        var ev = max(evMean - 0.5, min(evMean, evHi))
        // hledáček = fotka: geometrický průměr jasu jako v hledáčku těsně před spouští (web ho změří na zdroji hledáčku, stejná měřítka)
        if let tm = targetMean, tm > 0 { ev = max(-4, min(6, log2(tm) - ls / max(ln, 1))) }
        if let fe = fixedEV { ev = fe }
        if !ev.isFinite { ev = 0 }
        let g = Float(pow(2, ev))

        // 2) po pásech: rameno světel, sRGB, mapa světel
        let hk = min(1, Double(hlMax) / Double(max(W, H)))
        let hw = max(1, Int((Double(W) * hk).rounded())), hh = max(1, Int((Double(H) * hk).rounded()))
        var hv = [Float](repeating: 0, count: hw * hh), hn = [Float](repeating: 0, count: hw * hh)
        var out = [UInt8](repeating: 255, count: W * H * 4)
        var lgx = logOut ? [UInt16](repeating: 65535, count: W * H * 4) : []
        let band = 256
        var buf = [Float16](repeating: 0, count: W * band * 4)
        let lut = srgbLUT
        for y0 in stride(from: 0, to: H, by: band) {
            let bh = min(band, H - y0)
            let r = CGRect(x: ext.minX, y: ext.maxY - CGFloat(y0 + bh), width: CGFloat(W), height: CGFloat(bh))
            buf.withUnsafeMutableBytes { p in (logInput ? rawCtx : ctx).render(img, toBitmap: p.baseAddress!, rowBytes: W * 8, bounds: r, format: .RGBAh, colorSpace: logInput ? nil : lin) }
            for yy in 0..<bh {
                let y = y0 + yy, hy = min(hh - 1, Int(Double(y) * hk))
                for x in 0..<W {
                    let s = (yy * W + x) * 4
                    var pr = Float(buf[s]), pg = Float(buf[s + 1]), pb = Float(buf[s + 2])
                    if logInput { fromLog(&pr, &pg, &pb) }
                    var r = pr * g, gg = pg * g, b = pb * g
                    if logOut { // 10bit originál: světlo před ramenem v Display P3
                        var lr = r, lg2 = gg, lb = b
                        toP3(&lr, &lg2, &lb)
                        let o = (y * W + x) * 4
                        lgx[o] = UInt16(logEnc(lr) * 65535); lgx[o + 1] = UInt16(logEnc(lg2) * 65535); lgx[o + 2] = UInt16(logEnc(lb) * 65535)
                    }
                    let m = max(r, gg, b)
                    if m > 0.55 {
                        // zachová odstín (bez míchání do bílé) – film v2 ve webu rameno přesně vrátí a světla stočí sám
                        let fm = 0.55 + 0.45 * (1 - exp(-(m - 0.55) / 0.45)), kk = fm / m
                        r *= kk; gg *= kk; b *= kk
                    }
                    toP3(&r, &gg, &b) // originál je v Display P3 (soubor „blobp3“)
                    let o = (y * W + x) * 4
                    out[o] = lut[min(4096, Int(r * 4096))]
                    out[o + 1] = lut[min(4096, Int(gg * 4096))]
                    out[o + 2] = lut[min(4096, Int(b * 4096))]
                    let hi = hy * hw + min(hw - 1, Int(Double(x) * hk))
                    // jen skutečně přepálená světla (lampy, slunce, odlesky: nad 2,0 ≈ 3,5 EV nad šedou), ne nebe ani bílá zeď
                    hv[hi] += m > 2.0 ? min(1, 0.25 + log2(m / 2.0) / 3) : 0
                    hn[hi] += 1
                }
            }
        }

        guard let jpg = encode(&out, w: W, h: H, gray: false, type: UTType.jpeg, quality: 0.95) else {
            throw QError(message: "JPEG se nepodařilo uložit")
        }
        var any: Float = 0
        var hm = [UInt8](repeating: 0, count: hw * hh)
        for i in 0..<(hw * hh) {
            let v = hn[i] > 0 ? hv[i] / hn[i] : 0
            any += v
            hm[i] = UInt8(min(255, max(0, (v * 255).rounded())))
        }
        let hl = any > 0 ? encode(&hm, w: hw, h: hh, gray: true, type: UTType.png, quality: 1) : nil
        var lgData: Data?
        if logOut, let li = logImage(lgx, w: W, h: H) { lgData = heif10(li) }
        return Output(jpg: jpg, hl: hl, ev: ev, log: lgData)
    }

    // Hloubka z LiDARu → šedá PNG jako výstup Depth Anything (blízko = světlé), orientace jako fotka
    static func depthPNG(_ d: AVDepthData, orientation: CGImagePropertyOrientation) -> Data? {
        let disp = d.converting(toDepthDataType: kCVPixelFormatType_DisparityFloat32).applyingExifOrientation(orientation)
        let pb = disp.depthDataMap
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb), rb = CVPixelBufferGetBytesPerRow(pb)
        var v = [Float](repeating: .nan, count: w * h)
        for y in 0..<h {
            let row = (base + y * rb).assumingMemoryBound(to: Float32.self)
            for x in 0..<w { v[y * w + x] = row[x] }
        }
        let ok = v.filter { $0.isFinite && $0 > 0 }.sorted()
        guard ok.count > 16 else { return nil }
        let lo = ok[ok.count * 2 / 100], hi = ok[ok.count * 98 / 100], span = max(hi - lo, 1e-6)
        var px = v.map { $0.isFinite && $0 > 0 ? UInt8(min(255, max(0, ((($0 - lo) / span) * 255).rounded()))) : 0 }
        return encode(&px, w: w, h: h, gray: true, type: UTType.png, quality: 1)
    }

    private static func encode(_ px: inout [UInt8], w: Int, h: Int, gray: Bool, type: UTType, quality: Double) -> Data? {
        let cs = gray ? CGColorSpaceCreateDeviceGray() : p3cs
        let info = gray ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue
        let cg: CGImage? = px.withUnsafeMutableBytes { p in
            CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: gray ? w : w * 4,
                      space: cs, bitmapInfo: info)?.makeImage()
        }
        guard let cg else { return nil }
        let data = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dst, cg, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dst) else { return nil }
        return data as Data
    }
}
