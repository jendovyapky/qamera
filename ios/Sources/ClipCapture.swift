import AVFoundation
import CoreImage
import Metal
import UIKit

// 5s klip z webové spouště (režim KLIP): web pustí svou kameru, appka na chvíli spustí AVCaptureSession,
// natočí klip v Apple Logu (iPhone 15 Pro a novější; jinak běžné video), ClipDevelop na něj nanese film
// (log LUT z luts/log/ = stejný film v2 jako u fotek) a zrno → HEVC .mp4 + náhled .jpg. Soubory si web stáhne
// přes LocalServer (/__cap/…) stejně jako RAW.
final class ClipCapture: NSObject, AVCaptureFileOutputRecordingDelegate {
    private let queue = DispatchQueue(label: "qamera.clip")
    private var session: AVCaptureSession?
    private var finished: ((URL?, Error?) -> Void)?
    private var movieOut: AVCaptureMovieFileOutput?
    func stopRecording() { movieOut?.stopRecording() }

    struct Opts {
        var seconds = 5.0
        var note: [String: Any] = [:]   // recept klipu k originálu (ClipPend)
        var zoom = 1.0, ultra = false, tele = false
        var film = "NONE", str = 1.0, grain = 0.5, hal = 0.5, vig = 0.0, apl = 0.5
        // z foťáku: korekce expozice (EV), kontrast a sytost (push / pull), počet zrn na delší stranu políčka – stejné hodnoty, jaké má hledáček
        var ev = 0.0, con = 0.0, sat = 0.0, gn = 4250.0
        var bloom = 0.0, glow = 0.0 // záře jako ve fotce (už vynásobené sílou filmu)
        var rot = 0 // natočení telefonu při natáčení: o kolik stupňů po směru hodin otočit obraz (0 / 90 / 180 / 270)
        var shader: [String: Any]? // hodnoty filmového shaderu z webu (Engine.render) → klip vyvolá FilmShader stejně jako fotku
        var lut: Data? // barevná tabulka z webu (PNG 64³) = přesně barvy fotky; když chybí, počítá se film postaru v ClipDevelop.cube
    }

    struct Result {
        var mp4 = "", jpg = ""
        var src = "", sjpg = "" // uložený originál klipu (ClipStore) a jeho první snímek jako v hledáčku – pro pozdější změnu filmu
        var log = false
        var lensZoom = 1.0
        var fail = ""       // vyvolání selhalo, originál je uložený (src) → web ho vyvolá znovu
        var keepErr = false // hotový klip je, ale originál se neuložil (nepůjde změnit film)
        var tmp = false     // vyvolání i uložení originálu selhaly, soubor zůstal jen v dočasné složce
    }

    // Zařízení: ultraširokáč / tele / hlavní (stejně jako RAW)
    private func device(_ o: Opts) -> (AVCaptureDevice, Double)? {
        let found = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInUltraWideCamera, .builtInWideAngleCamera, .builtInTelephotoCamera],
                                                     mediaType: .video, position: .back).devices
        guard let wide = found.first(where: { $0.deviceType == .builtInWideAngleCamera }) else { return nil }
        let fov = { (d: AVCaptureDevice) in tan(Double(d.activeFormat.videoFieldOfView) * .pi / 360) }
        let factor = { (d: AVCaptureDevice) in fov(wide) / max(fov(d), 0.0001) }
        if o.ultra, let u = found.first(where: { $0.deviceType == .builtInUltraWideCamera }) { return (u, factor(u)) }
        if let t = found.first(where: { $0.deviceType == .builtInTelephotoCamera }), o.tele || o.zoom >= factor(t) * 0.95 { return (t, factor(t)) }
        return (wide, 1)
    }

    // Formát: 1080p (nebo nejbližší větší) s Apple Logem a 30 fps; když Apple Log není, běžné 1080p
    private func pickFormat(_ d: AVCaptureDevice) -> (AVCaptureDevice.Format, Bool)? {
        let fps30 = { (f: AVCaptureDevice.Format) in f.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= 29.9 && $0.minFrameRate <= 30.1 } }
        let w = { (f: AVCaptureDevice.Format) in Int(CMVideoFormatDescriptionGetDimensions(f.formatDescription).width) }
        let ok = d.formats.filter { fps30($0) && w($0) >= 1920 }
        let byW = { (a: AVCaptureDevice.Format, b: AVCaptureDevice.Format) in w(a) < w(b) }
        if let f = ok.filter({ $0.supportedColorSpaces.contains(.appleLog) }).min(by: byW) { return (f, true) }
        if let f = ok.filter({ w($0) == 1920 && !$0.isVideoHDRSupported }).first ?? ok.min(by: byW) { return (f, false) }
        return nil
    }

    func capture(_ o: Opts, recording: @escaping () -> Void, progress: @escaping (Double) -> Void,
                 done: @escaping (Swift.Result<Result, Error>) -> Void) {
        queue.async {
            Thread.sleep(forTimeInterval: 0.15) // WebKit uvolní kameru
            try? FileManager.default.createDirectory(at: RawCapture.dir, withIntermediateDirectories: true)
            do {
                guard let (dev, lensZoom) = self.device(o) else { throw QError(message: "kamera nenalezena") }
                guard let (fmt, log) = self.pickFormat(dev) else { throw QError(message: "kamera neumí video 1080p") }
                let s = AVCaptureSession()
                s.beginConfiguration()
                s.automaticallyConfiguresCaptureDeviceForWideColor = false
                let input = try AVCaptureDeviceInput(device: dev)
                guard s.canAddInput(input) else { s.commitConfiguration(); throw QError(message: "kamera je obsazená") }
                s.addInput(input)
                let out = AVCaptureMovieFileOutput()
                guard s.canAddOutput(out) else { s.commitConfiguration(); throw QError(message: "nejde natáčet") }
                s.addOutput(out)
                try dev.lockForConfiguration()
                dev.activeFormat = fmt
                if log { dev.activeColorSpace = .appleLog } else if fmt.supportedColorSpaces.contains(.sRGB) { dev.activeColorSpace = .sRGB }
                let f0: Int32 = fmt.videoSupportedFrameRateRanges.contains(where: { $0.minFrameRate <= 24 }) ? 24 : 30 // klip = filmových 24 snímků/s
                dev.activeVideoMinFrameDuration = CMTime(value: 1, timescale: f0)
                dev.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: f0)
                if dev.isFocusModeSupported(.continuousAutoFocus) { dev.focusMode = .continuousAutoFocus }
                if dev.isExposureModeSupported(.continuousAutoExposure) { dev.exposureMode = .continuousAutoExposure }
                if o.zoom > lensZoom * 1.01 { dev.videoZoomFactor = min(dev.activeFormat.videoMaxZoomFactor, o.zoom / lensZoom) }
                dev.unlockForConfiguration()
                if let c = out.connection(with: .video) {
                    if c.isVideoRotationAngleSupported(90) { c.videoRotationAngle = 90 }
                    if c.isVideoStabilizationSupported { c.preferredVideoStabilizationMode = .standard }
                    // HEVC, když ho kamera v tomhle režimu dovolí (ProRes by měl stovky MB)
                    if out.availableVideoCodecTypes.contains(.hevc) { out.setOutputSettings([AVVideoCodecKey: AVVideoCodecType.hevc], for: c) }
                }
                out.maxRecordedDuration = CMTime(seconds: o.seconds, preferredTimescale: 600)
                CameraEngine.noDeferred(s, "klip")
                s.commitConfiguration()
                self.session = s
                s.startRunning()
                guard s.isRunning else { throw QError(message: "kamera se nespustila") }
                // usadit expozici a ostření
                let t0 = Date()
                Thread.sleep(forTimeInterval: 0.4)
                while (dev.isAdjustingExposure || dev.isAdjustingFocus) && Date().timeIntervalSince(t0) < 1.5 { Thread.sleep(forTimeInterval: 0.05) }

                let id = UUID().uuidString
                try? FileManager.default.createDirectory(at: ClipStore.dir, withIntermediateDirectories: true)
                let src = ClipStore.url(id) // rovnou do úložiště + recept: pád při natáčení záběr nezahodí
                ClipPend.note(id, o.note, log: log)
                out.movieFragmentInterval = CMTime(value: 1, timescale: 1)
                let sem = DispatchSemaphore(value: 0)
                var recErr: Error?
                var recURL: URL?
                self.finished = { url, err in recURL = url; recErr = err; sem.signal() }
                self.movieOut = out
                out.startRecording(to: src, recordingDelegate: self)
                recording()
                if sem.wait(timeout: .now() + o.seconds + 6) == .timedOut { out.stopRecording(); _ = sem.wait(timeout: .now() + 3) }
                s.stopRunning()
                self.session = nil
                self.movieOut = nil
                guard let url = recURL else { ClipStore.remove(id); throw recErr ?? QError(message: "klip se nenatočil") }

                var res = Result()
                res.log = log
                res.lensZoom = lensZoom
                let mp4 = RawCapture.dir.appendingPathComponent(id + ".mp4"), jpg = RawCapture.dir.appendingPathComponent(id + ".jpg")
                let sj = RawCapture.dir.appendingPathComponent(id + "-s.jpg")
                let kid = ClipStore.keep(url), su = kid.map { ClipStore.url($0) } ?? url
                if let kid { ClipPend.note(kid, o.note, log: log) }
                do {
                    try ClipDevelop.process(src: su, dst: mp4, thumb: jpg, log: log, film: o.film, rot: o.rot, str: o.str, grain: o.grain, hal: o.hal, vig: o.vig, apl: o.apl, ev: o.ev, con: o.con, sat: o.sat, gn: o.gn, bloom: o.bloom, glow: o.glow, srcThumb: sj, webLut: o.lut, shader: o.shader, progress: progress)
                } catch {
                    guard let kid = kid ?? ClipStore.keep(url) else {
                        Ladeni.log("klip: vyvolání i uložení originálu selhaly, zůstává v tmp: \(error.localizedDescription)")
                        res.fail = error.localizedDescription; res.tmp = true; done(.success(res)); return
                    }
                    Ladeni.log("klip: vyvolání selhalo, originál zůstává \(kid.prefix(8)): \(error.localizedDescription)")
                    res.src = kid; res.fail = error.localizedDescription; done(.success(res)); return
                }
                if let kid { res.src = kid; if FileManager.default.fileExists(atPath: sj.path) { res.sjpg = id + "-s.jpg" } } else { res.keepErr = true; try? FileManager.default.removeItem(at: url) }
                res.mp4 = id + ".mp4"; res.jpg = id + ".jpg"
                done(.success(res))
            } catch {
                self.session?.stopRunning()
                self.session = nil
                done(.failure(error))
            }
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo url: URL, from connections: [AVCaptureConnection], error: Error?) {
        // dosažení maxRecordedDuration chodí jako „chyba“, ale soubor je v pořádku
        var ok = error == nil
        if let e = error as NSError?, (e.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) == true { ok = true }
        // plný telefon a podobně: natočená část v souboru zůstává → vyvolat aspoň ji
        if !ok, ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.intValue ?? 0 > 100_000 { ok = true }
        finished?(ok ? url : nil, ok ? nil : error)
        finished = nil
    }
}

// Originály klipů (Apple Log, HEVC 10 bit 1080p, ~15 MB / 5 s): zůstávají v Documents/Klipy, aby šel film změnit i po natočení.
// Hotové video je jen výstup – nové vyvolání jde vždy z originálu, nikdy z už vyvolaného klipu. Smaže se spolu s klipem v galerii.
enum ClipStore {
    static let dir: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Klipy", isDirectory: true)
    static func url(_ id: String) -> URL { dir.appendingPathComponent(id.filter { $0.isLetter || $0.isNumber || $0 == "-" } + ".mov") }
    // přesune čerstvý záznam do úložiště; vrátí id, nebo nil (pak se originál neuchová a klip nepůjde upravit)
    static func keep(_ tmp: URL) -> String? {
        if tmp.deletingLastPathComponent().lastPathComponent == dir.lastPathComponent { return FileManager.default.fileExists(atPath: tmp.path) ? tmp.deletingPathExtension().lastPathComponent : nil } // už tam je
        let id = UUID().uuidString
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        do { try FileManager.default.moveItem(at: tmp, to: url(id)); return id } catch { Ladeni.log("originál klipu se neuložil: \(error.localizedDescription)"); return nil }
    }
    static func remove(_ id: String) { try? FileManager.default.removeItem(at: url(id)); ClipPend.clear(id) }
}

// Film na klip: Apple Log (Rec.2020) → lineární světlo → log vstup filmu v2 (t = (log2(x/0,18)+8)/14) → LUT filmu.
// Celý převod je předpočítaný do jedné 3D tabulky 64³ (vstup = kódové hodnoty logu), takže jde po snímcích na GPU.
enum ClipDevelop {
    static func appleLogToLinear(_ p: Double) -> Double {
        let r0 = -0.05641088, rt = 0.01, c = 47.28711236, b = 0.00964052, g = 0.08550479, be = 0.69336945
        let pt = c * (rt - r0) * (rt - r0)
        if p >= pt { return pow(2, (p - be) / g) - b }
        if p >= 0 { return (p / c).squareRoot() + r0 }
        return r0
    }

    static func srgbToLinear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
    static func linearToSrgb(_ v: Double) -> Double { let x = min(1, max(0, v)); return x <= 0.0031308 ? x * 12.92 : 1.055 * pow(x, 1 / 2.4) - 0.055 }

    // LUT filmu z balíčku (Web/luts/log/KOD.png): n × n² px, y = zelená, x = červená + modrá·n, hodnoty sRGB
    static func filmLUT(_ code: String) -> (Int, [Float])? {
        guard code != "NONE", let url = Bundle.main.resourceURL?.appendingPathComponent("Web/luts/log/\(code).png"),
              let img = UIImage(contentsOfFile: url.path)?.cgImage else { return nil }
        return lutPixels(img)
    }
    static func lutFromPNG(_ data: Data) -> (Int, [Float])? {
        guard let img = UIImage(data: data)?.cgImage else { return nil }
        return lutPixels(img)
    }
    static func lutPixels(_ img: CGImage) -> (Int, [Float])? {
        let n = img.height, w = img.width
        guard w == n * n else { return nil }
        var px = [UInt8](repeating: 0, count: w * n * 4)
        guard let ctx = CGContext(data: &px, width: w, height: n, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: n))
        return (n, px.map { Float($0) / 255 })
    }

    static func sample(_ lut: (Int, [Float]), _ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let (n, d) = lut, m = Double(n - 1), w = n * n
        let fr = min(max(r, 0), 1) * m, fg = min(max(g, 0), 1) * m, fb = min(max(b, 0), 1) * m
        let r0 = Int(fr), g0 = Int(fg), b0 = Int(fb), r1 = min(r0 + 1, n - 1), g1 = min(g0 + 1, n - 1), b1 = min(b0 + 1, n - 1)
        let tr = fr - Double(r0), tg = fg - Double(g0), tb = fb - Double(b0)
        func at(_ ri: Int, _ gi: Int, _ bi: Int, _ k: Int) -> Double { Double(d[(gi * w + bi * n + ri) * 4 + k]) }
        var o = [0.0, 0.0, 0.0]
        for k in 0..<3 {
            let c00 = at(r0, g0, b0, k) * (1 - tr) + at(r1, g0, b0, k) * tr, c10 = at(r0, g1, b0, k) * (1 - tr) + at(r1, g1, b0, k) * tr
            let c01 = at(r0, g0, b1, k) * (1 - tr) + at(r1, g0, b1, k) * tr, c11 = at(r0, g1, b1, k) * (1 - tr) + at(r1, g1, b1, k) * tr
            o[k] = (c00 * (1 - tg) + c10 * tg) * (1 - tb) + (c01 * (1 - tg) + c11 * tg) * tb
        }
        return (o[0], o[1], o[2])
    }

    /* Tabulka klipu z barevné tabulky webu: kód videa → formát zdroje hledáčku (log: světlo scény Rec.709 → rameno se zachovaným odstínem → sRGB,
       přesně jako CameraEngine.logCube; běžné video: beze změny) → tabulka z foto shaderu. Barvy klipu = barvy fotky. */
    static func cubeFromWeb(_ lut: (Int, [Float]), log: Bool) -> Data {
        let n = 64
        let M = [1.6605, -0.5876, -0.0728, -0.1246, 1.1329, -0.0083, -0.0182, -0.1006, 1.1187]
        var out = [Float](repeating: 0, count: n * n * n * 4)
        for bi in 0..<n { for gi in 0..<n { for ri in 0..<n {
            let p = [Double(ri), Double(gi), Double(bi)].map { $0 / Double(n - 1) }
            var v = p
            if log {
                let a = p.map(appleLogToLinear)
                var r1: Double = M[0] * a[0]; r1 += M[1] * a[1]; r1 += M[2] * a[2]
                var g1: Double = M[3] * a[0]; g1 += M[4] * a[1]; g1 += M[5] * a[2]
                var b1: Double = M[6] * a[0]; b1 += M[7] * a[1]; b1 += M[8] * a[2]
                var l: [Double] = [max(r1, 0), max(g1, 0), max(b1, 0)]
                let m: Double = l.max() ?? 0
                if m > 0.55 { let f = 0.55 + 0.45 * (1 - exp(-(m - 0.55) / 0.45)); l = l.map { $0 * f / m } }
                v = l.map { linearToSrgb($0) }
            }
            let c = sample(lut, v[0], v[1], v[2])
            let i = ((bi * n + gi) * n + ri) * 4
            out[i] = Float(c.0); out[i + 1] = Float(c.1); out[i + 2] = Float(c.2); out[i + 3] = 1
        } } }
        return out.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    // Tabulka 64³ RGBA float: vstup = kódové hodnoty videa (log nebo sRGB), výstup = sRGB po filmu
    /* stejný převod jako aplInv / aplFwd ve webu (index.html): Apple Log = scéna → napůl k vzhledu iPhonu (jako RAW fotka a hledáček);
       běžné video bez logu je už zpracované Applem → napůl zpět ke scéně */
    static func aplEv(_ lg: Double) -> Double {
        let ss = { (a: Double, b: Double, x: Double) -> Double in let t = min(max((x - a) / (b - a), 0), 1); return t * t * (3 - 2 * t) }
        return min(2.4, 2.2 * pow(2, -(lg + 7.6) / 1.8)) * (1 - ss(-4.6, -2.7, lg)) - 0.22 * exp(-pow((lg + 1.8) / 0.8, 2)) + 1.2 * ss(-0.3, 1, lg)
    }
    static func aplSat(_ lg: Double) -> Double {
        let ss = { (a: Double, b: Double, x: Double) -> Double in let t = min(max((x - a) / (b - a), 0), 1); return t * t * (3 - 2 * t) }
        return lg < -5 ? 0.5 + 0.1 * ss(-7, -5, lg) : 0.6 + 0.15 * ss(-4.5, -2, lg)
    }
    static func luma(_ c: [Double]) -> Double { max(0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2], 1e-5) }
    static func aplInv(_ c: [Double], _ k: Double) -> [Double] {
        let L = luma(c), lg = log2(L), s = 1 + (aplSat(lg) - 1) * k, e = pow(2, aplEv(lg) * k)
        return c.map { max(L + ($0 - L) * s, 0) * e }
    }
    static func aplFwd(_ c: [Double], _ k: Double) -> [Double] {
        let lx = log2(luma(c)); var lg = lx
        for _ in 0..<3 { lg = lx - aplEv(lg) * k }
        let x = c.map { $0 * pow(2, -aplEv(lg) * k) }, L = luma(x), s = 1 + (aplSat(lg) - 1) * k
        return x.map { max(L + ($0 - L) / s, 0) }
    }

    static func cube(film: String, log: Bool, str: Double, apl: Double = 0.5, ev: Double = 0, con: Double = 0, sat: Double = 0) -> Data {
        let n = 64, lut = filmLUT(film)
        // Rec.2020 → Rec.709/sRGB (lineárně)
        let M = [1.6605, -0.5876, -0.0728, -0.1246, 1.1329, -0.0083, -0.0182, -0.1006, 1.1187]
        var out = [Float](repeating: 0, count: n * n * n * 4)
        for bi in 0..<n { for gi in 0..<n { for ri in 0..<n {
            let p = [Double(ri), Double(gi), Double(bi)].map { $0 / Double(n - 1) }
            var l: [Double]
            if log {
                let a = p.map(appleLogToLinear)
                l = [M[0] * a[0] + M[1] * a[1] + M[2] * a[2], M[3] * a[0] + M[4] * a[1] + M[5] * a[2], M[6] * a[0] + M[7] * a[1] + M[8] * a[2]]
            } else { l = p.map(srgbToLinear) }
            l = l.map { max($0, 0) }
            if apl > 0 { l = log ? aplFwd(l, apl) : aplInv(l, apl) }
            // jako filmLog ve webu: korekce expozice, sytost a kontrast (v log expozici) PŘED tabulkou filmu
            if ev != 0 { let k = pow(2, ev); l = l.map { $0 * k } }
            if sat != 0 { let L = luma(l); l = l.map { max(L + ($0 - L) * (1 + sat), 0) } }
            // bez filmu: lineární → sRGB s měkkým ramenem (log jinak přepálí)
            let plain = l.map { linearToSrgb($0 / (1 + $0 * 0.18)) }
            var c = plain
            if let lut {
                let t = l.map { min(max((log2(max($0, 1e-6) / 0.18) * (1 + con * 0.5) + 8) / 14, 0), 1) }
                let f = sample(lut, t[0], t[1], t[2])
                c = [plain[0] + (f.0 - plain[0]) * str, plain[1] + (f.1 - plain[1]) * str, plain[2] + (f.2 - plain[2]) * str]
            }
            let i = ((bi * n + gi) * n + ri) * 4
            out[i] = Float(c[0]); out[i + 1] = Float(c[1]); out[i + 2] = Float(c[2]); out[i + 3] = 1
        } } }
        return out.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    // zvuk na časovou osu hotového klipu (obraz začíná v nule)
    static func retime(_ sb: CMSampleBuffer, by off: CMTime) -> CMSampleBuffer? {
        if off.seconds == 0 || !off.isValid { return sb }
        var n: CMItemCount = 0
        CMSampleBufferGetSampleTimingInfoArray(sb, entryCount: 0, arrayToFill: nil, entriesNeededOut: &n)
        guard n > 0 else { return sb }
        var t = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: n)
        CMSampleBufferGetSampleTimingInfoArray(sb, entryCount: n, arrayToFill: &t, entriesNeededOut: &n)
        for i in 0..<n {
            t[i].presentationTimeStamp = CMTimeSubtract(t[i].presentationTimeStamp, off)
            if t[i].decodeTimeStamp.isValid { t[i].decodeTimeStamp = CMTimeSubtract(t[i].decodeTimeStamp, off) }
        }
        var o: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: sb, sampleTimingEntryCount: n, sampleTimingArray: &t, sampleBufferOut: &o)
        return o
    }

    static func process(src: URL, dst: URL, thumb: URL, log: Bool, film: String, rot: Int = 0, str: Double, grain: Double, hal: Double, vig: Double, apl: Double = 0.5, ev: Double = 0, con: Double = 0, sat: Double = 0, gn: Double = 4250, bloom: Double = 0, glow: Double = 0, srcThumb: URL? = nil, webLut: Data? = nil, shader: [String: Any]? = nil,
                        progress: (Double) -> Void) throws {
        let tStart = Date()
        let asset = AVURLAsset(url: src)
        guard let track = asset.tracks(withMediaType: .video).first else { throw QError(message: "klip je prázdný") }
        let size = track.naturalSize, dur = max(asset.duration.seconds, 0.1)
        let reader = try AVAssetReader(asset: asset)
        // nativní 10bit YUV bez převodu barev (hodnoty zůstanou v logu)
        let ro = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange])
        ro.alwaysCopiesSampleData = false
        reader.add(ro)
        try? FileManager.default.removeItem(at: dst)
        let writer = try AVAssetWriter(outputURL: dst, fileType: .mp4)
        let w = Int(size.width), h = Int(size.height)
        let codec: AVVideoCodecType = .hevc
        let wi = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: codec, AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: Int(min(50e6, 16e6 * pow(max(1, Double(w * h) / (1920 * 1080)), 0.8)))],   // 4K víc
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]])
        /* natočení: originál zůstává na výšku, otočení je jen v metadatech hotového videa (přehrávač, Fotky i náhled ho použijí);
           po transformaci originálu (záložní cesta ji má) se otočí ještě o rot po směru hodin */
        let pref = track.preferredTransform, disp = CGRect(origin: .zero, size: size).applying(pref)
        let dw = abs(disp.width), dh = abs(disp.height)
        var rt = CGAffineTransform.identity
        switch ((rot % 360) + 360) % 360 {
        case 90: rt = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: dh, ty: 0)
        case 180: rt = CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: dw, ty: dh)
        case 270: rt = CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: dw)
        default: break
        }
        let total = pref.concatenating(rt)
        wi.transform = total
        let ang = Int((atan2(Double(total.b), Double(total.a)) * 180 / .pi).rounded())
        let thumbOr: CGImagePropertyOrientation = ang == 90 ? .right : (ang == -90 || ang == 270) ? .left : abs(ang) == 180 ? .down : .up
        wi.expectsMediaDataInRealTime = false
        let ad = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: wi, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w,
            kCVPixelBufferHeightKey as String: h, kCVPixelBufferIOSurfacePropertiesKey as String: [:], kCVPixelBufferMetalCompatibilityKey as String: true])
        writer.add(wi)
        // zvuk z originálu beze změny (AAC) – vlastní fronta, aby se zápis obrazu a zvuku mohl prokládat
        var aro: AVAssetReaderTrackOutput?, awi: AVAssetWriterInput?
        if let at = asset.tracks(withMediaType: .audio).first, let fd = at.formatDescriptions.first {
            let o = AVAssetReaderTrackOutput(track: at, outputSettings: nil)
            let a = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: (fd as! CMFormatDescription))
            a.expectsMediaDataInRealTime = false
            if reader.canAdd(o), writer.canAdd(a) { reader.add(o); writer.add(a); aro = o; awi = a }
        }
        let vstart = track.timeRange.start

        let ctx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .workingFormat: CIFormat.RGBAh])
        var cut: String?
        // barvy: tabulka z foto shaderu webu (stejné jako fotka); bez ní vlastní výpočet filmu (starší web, chyba tabulky)
        let cubeData: Data
        if let wl = webLut.flatMap({ lutFromPNG($0) }), wl.0 >= 17 {
            cubeData = cubeFromWeb(wl, log: log)
            Ladeni.log("klip: barvy z tabulky webu \(wl.0)³, film \(film)")
        } else {
            cubeData = cube(film: film, log: log, str: str, apl: apl, ev: ev, con: con, sat: sat)
            Ladeni.log("klip: barvy vlastním výpočtem, film \(film)\(filmLUT(film) == nil && film != "NONE" ? " – LUT CHYBÍ" : "")")
        }
        let ext = CGRect(x: 0, y: 0, width: w, height: h)
        // zrno v negativu, tabulka filmu, halation, bloom, glow, vinětace = stejný řetězec jako hledáček v Metalu (FilmLook)
        let look = FilmLook(w: w, h: h, log: log, cube: cubeData, str: str, grain: grain, hal: hal, bloom: bloom, glow: glow, vig: vig, gn: gn)
        /* nově: filmový shader fotky v Metalu (hodnoty z webu) → klip vypadá jako fotka; FilmLook zůstává jako záloha */
        var fsh: FilmShader?, tcache: CVMetalTextureCache?
        if let sh = shader, let f = FilmShader() {
            f.configure(sh)
            if f.ready, CVMetalTextureCacheCreate(nil, nil, f.gpu.dev, nil, &tcache) == kCVReturnSuccess, tcache != nil { fsh = f }
        }
        Ladeni.log(fsh != nil ? "klip: filmový shader fotky (Metal), LUT \((shader?["lut"] as? String) ?? "–")" : "klip: řetězec FilmLook")

        guard reader.startReading() else { throw reader.error ?? QError(message: "klip nejde přečíst") }
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        let adone = DispatchSemaphore(value: 0)
        if let aro, let awi {
            awi.requestMediaDataWhenReady(on: DispatchQueue(label: "qamera.clip.audio")) {
                while awi.isReadyForMoreMediaData {
                    guard let sb = aro.copyNextSampleBuffer() else { awi.markAsFinished(); adone.signal(); return }
                    guard let s2 = Self.retime(sb, by: vstart), CMSampleBufferGetPresentationTimeStamp(s2).seconds >= 0 else { continue }
                    if !awi.append(s2) { awi.markAsFinished(); adone.signal(); return }
                }
            }
        } else { adone.signal() }
        var frame = 0
        var t0: CMTime?
        while let sb = ro.copyNextSampleBuffer() {
            guard let pb = CMSampleBufferGetImageBuffer(sb) else { continue }
            let pts = CMSampleBufferGetPresentationTimeStamp(sb)
            if t0 == nil { t0 = pts }
            let src = CIImage(cvPixelBuffer: pb, options: [.colorSpace: NSNull()])
            if frame == 0, let st = srcThumb {
                // první snímek originálu převedený jako hledáček (log → světlo → rameno → sRGB): web na něm ukáže náhled jiného filmu
                var sv = src
                if log { let vf = CameraEngine.cubeFilter(CameraEngine.logCube(n: 48, linearScale: nil)); vf.setValue(src, forKey: kCIInputImageKey); sv = vf.outputImage ?? src }
                if let j = ctx.jpegRepresentation(of: sv.cropped(to: ext).oriented(thumbOr), colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, options: [:]) { try? j.write(to: st) }
            }
            while !wi.isReadyForMoreMediaData && writer.status == .writing { Thread.sleep(forTimeInterval: 0.005) }
            if writer.status != .writing { cut = writer.error?.localizedDescription ?? "zápis se zastavil"; break }
            guard let pool = ad.pixelBufferPool else { cut = "došla paměť na snímky"; break }
            var outPB: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &outPB)
            guard let opb = outPB else { cut = "došla paměť na snímky"; break }
            if let f = fsh, let tc = tcache {
                var cvt: CVMetalTexture?
                CVMetalTextureCacheCreateTextureFromImage(nil, tc, opb, nil, .bgra8Unorm, w, h, 0, &cvt)
                guard let cvt, let mt = CVMetalTextureGetTexture(cvt), let cb = f.gpu.queue.makeCommandBuffer() else { cut = "Metal: textura snímku"; break }
                do { try f.encode(src, log: log, mirror: false, zoom: 1, time: Float(CMTimeSubtract(pts, t0!).seconds), est: log ? 0 : 1, maxSide: 4096, out: mt, cb: cb) }
                catch { cut = "Metal: " + error.localizedDescription; break }
                cb.commit(); cb.waitUntilCompleted()
                if cb.status == .error { cut = "Metal: " + (cb.error?.localizedDescription ?? "chyba GPU"); break }
            } else {
                ctx.render(look.apply(src, frame: frame), to: opb, bounds: ext, colorSpace: nil)
            }
            CVBufferSetAttachment(opb, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
            CVBufferSetAttachment(opb, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
            CVBufferSetAttachment(opb, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
            if !ad.append(opb, withPresentationTime: CMTimeSubtract(pts, t0!)) { cut = writer.error?.localizedDescription ?? "snímek se nezapsal"; break }
            frame += 1
            progress(min(1, CMTimeSubtract(pts, t0!).seconds / dur))
        }
        wi.markAsFinished()
        if adone.wait(timeout: .now() + 15) == .timedOut { Ladeni.log("klip: zvuk nedoběhl"); awi?.markAsFinished() }
        let sem = DispatchSemaphore(value: 0)
        writer.finishWriting { sem.signal() }
        sem.wait()
        guard writer.status == .completed else { throw writer.error ?? QError(message: "klip se nepodařilo uložit") }
        if let cut { Ladeni.log("klip vyvolání přerušeno po \(frame) snímcích: \(cut)"); throw QError(message: "klip se nevyvolal celý (" + cut + ")") }
        if reader.status == .failed { throw reader.error ?? QError(message: "klip nejde přečíst") }

        let szIn = ((try? FileManager.default.attributesOfItem(atPath: src.path))?[.size] as? Int ?? 0) / 1024, szOut = ((try? FileManager.default.attributesOfItem(atPath: dst.path))?[.size] as? Int ?? 0) / 1024
        Ladeni.log("klip vyvolán: \(frame) snímků za \(String(format: "%.1f", Date().timeIntervalSince(tStart))) s, originál \(szIn) kB → hotový \(szOut) kB, bloom \(bloom) glow \(glow)")
        // náhled = první snímek (otočený jako video)
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: dst))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 1440, height: 1440)
        if let cg = try? gen.copyCGImage(at: .zero, actualTime: nil), let j = UIImage(cgImage: cg).jpegData(compressionQuality: 0.9) {
            try j.write(to: thumb)
        }
    }
}
