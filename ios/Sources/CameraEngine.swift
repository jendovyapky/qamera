import AVFoundation
import CoreImage
import ImageIO
import UIKit
import UniformTypeIdentifiers
import VideoToolbox

// Vlastní kamera appky (krok 1): hledáček ze snímků v Apple Logu místo getUserMedia ve WebKitu.
// Obraz z WebKitu je už zpracovaný Applem (lokální tone mapping po částech, sytost) → hledáček nikdy neseděl s RAW fotkou ani klipem.
// Tady se log (= skutečné světlo scény, bez úprav Applu) převede přesně jako vyvolaný RAW (RawDevelop): lineární Rec.709,
// měkké rameno světel, sRGB → JPEG ~1280 px → web ho přes /__live dostane jako zdroj hledáčku a dá na něj stejný film jako na RAW.
// Fotka bez RAW = plný snímek z logu (4K) vyvolaný stejně (RawDevelop bez měření expozice) – hledáček se kvůli ní nezastaví.
final class CameraEngine: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    static let shared = CameraEngine()

    private let q = DispatchQueue(label: "qamera.cam")
    private let vq = DispatchQueue(label: "qamera.cam.frames")
    private var session: AVCaptureSession?
    private var device: AVCaptureDevice?
    private(set) var log = false
    private(set) var lens = "wide"
    private(set) var lensZoom = 1.0
    private var size = CGSize(width: 1080, height: 1920)
    var frameSize: CGSize { size }
    private(set) var reqZoom = 1.0 // zoom z tlačítek objektivů (jako webový natTrack)
    private let ctx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .cacheIntermediates: false])
    private lazy var viewCube: CIFilter = Self.cubeFilter(Self.logCube(n: 48, linearScale: nil))
    private var stillWait: ((CIImage) -> Void)?
    private var grabSink: ((CIImage) -> Bool)?   // dlouhá expozice v appce: každý snímek, false = konec
    /// každý další snímek z kamery (fronta snímků) dokud f nevrátí false
    func grab(_ f: @escaping (CIImage) -> Bool) { vq.async { self.grabSink = f } }
    func grabStop() { vq.async { self.grabSink = nil } }
    private var refWait: ((CIImage) -> Void)?
    private var videoOut: AVCaptureVideoDataOutput?
    // klip ze stejné session (hledáček běží dál): snímky v logu jdou rovnou do AVAssetWriter; jen na frontě vq
    private final class Rec {
        let writer: AVAssetWriter, input: AVAssetWriterInput, url: URL, dur: Double
        var audio: AVAssetWriterInput?
        var t0: CMTime?
        var started: (() -> Void)?
        var done: ((URL?, String?) -> Void)?
        var vN = 0, vDrop = 0, aN = 0, aDrop = 0, maxGap = 0.0, lastV: CMTime? // vynechané snímky / vzorky a nejdelší mezera (deník)
        init(writer: AVAssetWriter, input: AVAssetWriterInput, url: URL, dur: Double) { self.writer = writer; self.input = input; self.url = url; self.dur = dur }
    }
    private var rec: Rec?
    // mikrofon jen v režimu KLIP (oranžová tečka a dotaz na mikrofon jen tam, kde se natáčí); přidá se do běžící session
    private var audioOut: AVCaptureAudioDataOutput?
    private var audioIn: AVCaptureDeviceInput?
    private var wantAudio = false
    func setAudio(_ on: Bool) { q.async { self.wantAudio = on; self.applyAudio(); self.applyFps() } }
    // režim KLIP (= mikrofon zapnutý) jede filmových 24 snímků/s (hledáček i záznam), foto 30
    private var fps: Int32 { wantAudio ? 24 : 30 }
    private func applyFps() {
        guard let d = device, d.activeFormat.videoSupportedFrameRateRanges.contains(where: { $0.minFrameRate <= Double(fps) + 0.01 && $0.maxFrameRate >= Double(fps) - 0.01 }),
              d.activeVideoMinFrameDuration != CMTime(value: 1, timescale: fps), (try? d.lockForConfiguration()) != nil else { return }
        let e = QCatch.run { d.activeVideoMinFrameDuration = CMTime(value: 1, timescale: self.fps); d.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: self.fps) }
        d.unlockForConfiguration()
        Ladeni.log("kamera \(fps) fps\(e.map { " CHYBA " + $0 } ?? "")")
    }
    // jen na frontě q
    private func applyAudio() {
        guard let s = session else { return }
        if wantAudio, audioOut == nil {
            let st = AVCaptureDevice.authorizationStatus(for: .audio)
            if st == .notDetermined { AVCaptureDevice.requestAccess(for: .audio) { ok in if ok { self.q.async { self.applyAudio() } } }; return }
            guard st == .authorized, let mic = AVCaptureDevice.default(for: .audio) else { Ladeni.log("mikrofon nepovolený / chybí"); return }
            let exc = QCatch.run {
                s.beginConfiguration()
                defer { s.commitConfiguration() }
                guard let i = try? AVCaptureDeviceInput(device: mic), s.canAddInput(i) else { return }
                s.addInput(i)
                let o = AVCaptureAudioDataOutput()
                o.setSampleBufferDelegate(self, queue: self.vq)
                guard s.canAddOutput(o) else { s.removeInput(i); return }
                s.addOutput(o)
                Self.noDeferred(s, "mikrofon")
                self.audioIn = i; self.audioOut = o
            }
            Ladeni.log("mikrofon zap=\(audioOut != nil)\(exc.map { " CHYBA " + $0 } ?? "")")
        } else if !wantAudio, let o = audioOut {
            _ = QCatch.run { s.beginConfiguration(); s.removeOutput(o); if let i = self.audioIn { s.removeInput(i) }; s.commitConfiguration() }
            audioOut = nil; audioIn = nil
            Ladeni.log("mikrofon vyp")
        }
    }
    // spoušť během natáčení = konec klipu
    func stopRecording() { vq.async { if let r = self.rec { self.finishRec(r) } } }
    private static let dbgCtx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
    private var lastFrame = 0.0
    private var sent = 0
    private var framesOut = 0
    /// web snímky skoro nepotřebuje (hledáček v Metalu, focení dělá appka): jen meta 2×/s a malý JPEG každé 2 s (přechod z foťáku)
    var feedLow = false
    private var lowN = 0
    /// geometrický průměr jasu hledáčku na světle scény (jako webové liveMean) – jas pro vyvolání RAW, měří appka sama
    private(set) var viewMean: Double?
    private var meanT = 0.0
    /// bodové měření: bod v obraze na výšku (0…1), appka každých 0,2 s pošle onCtl("spot", EV bodu proti šedé 18 %)
    var spotPt: CGPoint?
    private var spotT = 0.0
    private var afWatch = 0.0, afSaw = false   // haptika po doostření (onCtl "focused")
    private var pktMs = 0.0
    var onFrame: ((Data) -> Void)?   // LocalServer → /__live
    private var lastISO: Float = 0
    var currentISO: Float { device?.iso ?? lastISO }
    // boční tlačítko Ovládání fotoaparátu (iOS 18+): film, objektiv, EV, ruční ISO a čas, síla filmu
    private var ctlFilms: [String] = []
    private var ctlFilm = 0
    private var ctlEv = 0.0
    private var ctlLenses: [String] = []
    private var ctlLens = 0
    private var ctlStr = 100.0
    private var ctlObjs: [AnyObject] = []
    // ruční expozice (nil = AUTO); když je nastavená jen jedna hodnota, druhá se dopočítá ze stejné expozice
    private var manIso: Float?
    private var manDur: Double?
    // ruční ostření: poloha čočky 0 (nejblíž) … 1 (dálka), nil = AF; peaking svítí, když se ostří ručně a ovládání je otevřené (nebo chvíli po změně)
    private var manFocus: Float?
    // EV z foťáku = skutečná expozice kamery (exposureTargetBias v AUTO); web odečte, co kamera opravdu nastavila (__qCtl('bias'))
    private var evBias: Float = 0
    // podržení v hledáčku: zaostřit na bod a zamknout (do dalšího ťuknutí / ručního ostření)
    private var afLock = false
    private var lockPos: Float?
    // podržení zamkne i expozici (ruční se stejným ISO a časem – RAW pak fotí stejně) a bílou; jas snímku proti neutrální (eb) zamrzne
    private var aeLock = false, wbLock = false
    private var wbGains: AVCaptureDevice.WhiteBalanceGains?
    // zámek přežije restart kamery na stejném objektivu (RAW si kameru na chvíli bere, po snímku se zámek vrátí)
    private var lockSaved: (lens: String, pos: Float?, iso: Float?, dur: Double?, wb: AVCaptureDevice.WhiteBalanceGains?, eb: Float)?
    /// zamčené zisky bílé pro RAW (nil = bílá není zamčená)
    var wbLockNow: AVCaptureDevice.WhiteBalanceGains? { q.sync { wbLock ? wbGains : nil } }
    /// pro RAW (vlastní session): stejná korekce expozice a stejná poloha čočky jako hledáček
    var rawHints: (Float, Float?) { q.sync { ((manIso == nil && manDur == nil && !aeLock) ? evBias + protBias : 0, manFocus ?? (afLock ? lockPos : nil)) } }
    private var peakUntil = 0.0
    /* chytré měření světel (fronta vq): přepálené místo senzoru = ostrá špička v histogramu kódů Apple Logu (oříznuté hodnoty nemají šum).
       Kamera pak sama ubere expozici (po ⅓ EV, nejvýš podle ISO), web ji vrátí v obraze před filmem (P.exp = EV − bias) → střed zůstane,
       světla dostanou rezervu a stočí je rameno filmu. Strop z histogramu zároveň nastavuje práh zebry SENZOR. */
    static var zebCode: Float = 0.855
    private var protBias: Float = 0 // jen na q
    private var autoExpo = true
    // skutečný jas snímku proti „neutrální“ expozici v EV (jen vq čte, q zapisuje cíl): web / Metal ho vrací v obraze → bez skoku při změně EV, ochrany nebo ručního ISO
    private var ebFrom: Float = 0, ebTo: Float = 0, ebT = 0.0, ebSm: Float = 0, aeNeutral = 0.0, semiT = 0.0, mtLim: Float = -2
    private(set) var ebNow: Float = 0
    private var mtProt: Float = 0, mtStepT = 0.0, mtDownT = 0.0, mtCeil: Float = 0, mtCeilT = 0.0, mtCand: Float = 0, mtCandN = 0, mtLogT = 0.0, mtClip: Float = 0
    // bílá: kamera vyvažuje automaticky, web dostane teplotu (__qCtl('awb')) a převede obraz na vyvážení filmu (jako lab)
    private var awbLast: Float = 0
    private var ctlActive = false
    var peakNow: Float { (manFocus != nil && (ctlActive || CACurrentMediaTime() < peakUntil)) ? 1 : 0 }
    private var isoTitles: [Float] = []
    private var durTitles: [Double] = []
    var onCtl: ((String, Any) -> Void)?
    /// skutečné ISO a čas, když je zapnutá ruční expozice (RAW je pak fotí stejně); nil = AUTO
    var manualNow: (Float, Double)? { q.sync { (manIso == nil && manDur == nil && !aeLock) ? nil : device.map { ($0.iso, $0.exposureDuration.seconds) } } }
    func setCtl(films: [String]?, film: Int?, ev: Double?, lenses: [String]? = nil, lens: Int? = nil, str: Double? = nil) {
        var rebuild = false
        if let films, films != ctlFilms { ctlFilms = films; rebuild = true }
        if let lenses, lenses != ctlLenses { ctlLenses = lenses; rebuild = true }
        if let film { ctlFilm = film }
        if let ev { ctlEv = ev; setBias(ev) }
        if let lens { ctlLens = lens }
        if let str { ctlStr = str }
        guard #available(iOS 18.0, *) else { return }
        if rebuild {
            // názvy v nabídce bočního tlačítka jsou dané při vytvoření → nový seznam (oblíbené, jiná sada) = ovládání postavit znovu
            q.async {
                guard let s = self.session else { return }
                Ladeni.log("boční tlačítko: nový seznam filmů (\(self.ctlFilms.count)) / objektivů (\(self.ctlLenses.count)), vybraný \(self.ctlFilm)")
                _ = QCatch.run { s.beginConfiguration(); self.addControls(s); s.commitConfiguration() }
            }
        } else { DispatchQueue.main.async { self.syncCtl() } }
    }
    var canSend: () -> Bool = { true }

    // MARK: převod Apple Log → stejný formát jako vyvolaný RAW

    /* 3D LUT z kódů Apple Logu (Rec.2020): linearScale nil = hledáček (lineární Rec.709 → rameno nad 0,55 se zachovaným odstínem → sRGB,
       přesně jako RawDevelop / raw.js), jinak lineární světlo / linearScale (pro vyvolání fotky) */
    static func logCube(n: Int, linearScale: Double?, p3: Bool = false) -> (Int, Data) { // p3 = výstup v Display P3 (rameno podle Rec.709 jako jinde)
        let M: [Double] = [1.6605, -0.5876, -0.0728, -0.1246, 1.1329, -0.0083, -0.0182, -0.1006, 1.1187]
        var out = [Float](repeating: 0, count: n * n * n * 4)
        for bi in 0..<n { for gi in 0..<n { for ri in 0..<n {
            let d = Double(n - 1)
            let r0: Double = ClipDevelop.appleLogToLinear(Double(ri) / d)
            let g0: Double = ClipDevelop.appleLogToLinear(Double(gi) / d)
            let b0: Double = ClipDevelop.appleLogToLinear(Double(bi) / d)
            var r1: Double = M[0] * r0; r1 += M[1] * g0; r1 += M[2] * b0
            var g1: Double = M[3] * r0; g1 += M[4] * g0; g1 += M[5] * b0
            var b1: Double = M[6] * r0; b1 += M[7] * g0; b1 += M[8] * b0
            var l: [Double] = p3 ? [r1, g1, b1] : [max(r1, 0), max(g1, 0), max(b1, 0)]
            if let s = linearScale { l = l.map { min($0 / s, 1) } } else {
                let m = l.max() ?? 0
                if m > 0.55 { let f = 0.55 + 0.45 * (1 - exp(-(m - 0.55) / 0.45)); l = l.map { $0 * f / m } }
                if p3 {
                    let ar = l[0], ag = l[1], ab = l[2]
                    let pr: Double = 0.8225337 * ar + 0.1775458 * ag
                    let pg: Double = 0.0331171 * ar + 0.9668481 * ag
                    var pb: Double = 0.0170564 * ar + 0.0724006 * ag
                    pb += 0.9104893 * ab
                    l = [min(max(pr, 0), 1), min(max(pg, 0), 1), min(max(pb, 0), 1)]
                }
                l = l.map { ClipDevelop.linearToSrgb($0) }
            }
            let i = ((bi * n + gi) * n + ri) * 4
            out[i] = Float(l[0]); out[i + 1] = Float(l[1]); out[i + 2] = Float(l[2]); out[i + 3] = 1
        } } }
        return (n, out.withUnsafeBufferPointer { Data(buffer: $0) })
    }
    /* iOS 26+: odložený start výstupů (Deferred Start) – fotovýstup a zápis do souboru se standardně spustí až po prvním snímku náhledu.
       Naše session (RAW, klip, kamera appky) chtějí všechno hned → vypnout na všech výstupech. Volat před commitConfiguration. */
    static func noDeferred(_ s: AVCaptureSession, _ tag: String) {
        let set = NSSelectorFromString("setDeferredStartEnabled:")
        var n = 0
        for o in s.outputs where o.responds(to: set) {
            if let e = QCatch.run({ o.setValue(false, forKey: "deferredStartEnabled") }) { Ladeni.log("deferred start \(tag): \(e)") } else { n += 1 }
        }
        if n > 0 && !loggedDeferred { loggedDeferred = true; Ladeni.log("deferred start vypnutý (\(tag), výstupů \(n))") }
    }
    private static var loggedDeferred = false
    static func cubeFilter(_ c: (Int, Data)) -> CIFilter {
        let f = CIFilter(name: "CIColorCube")!
        f.setValue(c.0, forKey: "inputCubeDimension"); f.setValue(c.1, forKey: "inputCubeData")
        return f
    }

    // MARK: zařízení a formát

    /// natočení telefonu z akcelerometru (WebApp): o kolik stupňů po směru hodin otočit snímek na výšku, aby byl rovně
    static var orient = 0
    /* úhel pro obraz na výšku: zadní kamery 90 (ověřené), přední se zeptá systému (RotationCoordinator dává úhel pro rovinu podle
       natočení telefonu → odečte se natočení). Na 17 Pro má přední kamera jiný (čtvercový) senzor a napevno 90 ji otočilo a převrátilo */
    static func portraitAngle(_ d: AVCaptureDevice) -> CGFloat {
        guard d.position == .front else { return 90 }
        let rc = AVCaptureDevice.RotationCoordinator(device: d, previewLayer: nil)
        let lv = Int(rc.videoRotationAngleForHorizonLevelCapture.rounded())
        let a = ((lv - orient) % 360 + 360) % 360
        Ladeni.log("přední kamera: úhel pro rovinu \(lv), natočení \(orient) → na výšku \(a)")
        return CGFloat(a)
    }

    /// přední kamera: Center Stage (čtvercový senzor, iPhone 17 / Air) je v systému přední ultraširokáč → přednost; jinak přední širokáč
    static func frontDevice() -> AVCaptureDevice? {
        let found = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInUltraWideCamera, .builtInWideAngleCamera], mediaType: .video, position: .front).devices
        if !loggedFront { loggedFront = true; Ladeni.log("přední zařízení: " + found.map { "\($0.localizedName) (\($0.deviceType.rawValue.replacingOccurrences(of: "AVCaptureDeviceTypeBuiltIn", with: "")))" }.joined(separator: ", ")) }
        return found.first(where: { $0.deviceType == .builtInUltraWideCamera }) ?? found.first(where: { $0.deviceType == .builtInWideAngleCamera })
    }
    private static var loggedFront = false
    private func pick(_ lens: String) -> (AVCaptureDevice, Double)? {
        if lens == "front" {
            guard let d = Self.frontDevice() else { return nil }
            return (d, 1)
        }
        let found = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInUltraWideCamera, .builtInWideAngleCamera, .builtInTelephotoCamera],
                                                     mediaType: .video, position: .back).devices
        guard let wide = found.first(where: { $0.deviceType == .builtInWideAngleCamera }) else { return nil }
        let fov = { (d: AVCaptureDevice) in tan(Double(d.activeFormat.videoFieldOfView) * .pi / 360) }
        let factor = { (d: AVCaptureDevice) in fov(wide) / max(fov(d), 0.0001) }
        if lens == "ultra", let u = found.first(where: { $0.deviceType == .builtInUltraWideCamera }) { return (u, factor(u)) }
        if lens == "tele", let t = found.first(where: { $0.deviceType == .builtInTelephotoCamera }) { return (t, factor(t)) }
        return (wide, 1)
    }

    // 4K s Apple Logem a 30 fps (fotka z logu 8 Mpx); jinak 1080p; když log není (přední, starší iPhone), běžné video (web pak dá převod jako dřív)
    private static var fmtLogged = Set<String>()
    private func format(_ d: AVCaptureDevice, full: Bool = false, og: Bool = false) -> (AVCaptureDevice.Format, Bool)? {
        let fps30 = { (f: AVCaptureDevice.Format) in f.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= 29.9 && $0.minFrameRate <= 30.1 } }
        let w = { (f: AVCaptureDevice.Format) in Int(CMVideoFormatDescriptionGetDimensions(f.formatDescription).width) }
        if d.position == .front {
            // přední: full = nejširší záběr (celý senzor – u 17 Pro čtverec), jinak běžný (nejužší) záběr; pak nejvíc pixelů do 4096; log, když ho má
            let dm = { (f: AVCaptureDevice.Format) in CMVideoFormatDescriptionGetDimensions(f.formatDescription) }
            let fl = d.formats.filter { fps30($0) && Int(max(dm($0).width, dm($0).height)) <= 4096 && Int(min(dm($0).width, dm($0).height)) >= 720 }
            Ladeni.log("přední formáty: " + fl.map { "\(dm($0).width)x\(dm($0).height) fov\(Int($0.videoFieldOfView))\($0.supportedColorSpaces.contains(.appleLog) ? " log" : "")" }.joined(separator: ", "))
            let key = { (f: AVCaptureDevice.Format) in (full ? 1 : -1) * Double(f.videoFieldOfView).rounded() * 1e9 + Double(dm(f).width) * Double(dm(f).height) }
            if let f = fl.max(by: { key($0) < key($1) }) { return (f, f.supportedColorSpaces.contains(.appleLog)) }
        }
        let ok = d.formats.filter { fps30($0) && w($0) >= 1920 && w($0) <= 4096 }
        let logF = ok.filter { $0.supportedColorSpaces.contains(.appleLog) }
        let dmB = { (f: AVCaptureDevice.Format) in CMVideoFormatDescriptionGetDimensions(f.formatDescription) }
        let asp = { (f: AVCaptureDevice.Format) in Double(max(dmB(f).width, dmB(f).height)) / Double(max(1, min(dmB(f).width, dmB(f).height))) }
        if !Self.fmtLogged.contains(d.localizedName) {
            Self.fmtLogged.insert(d.localizedName)
            let all = d.formats.filter { w($0) >= 1280 && w($0) <= 8192 }
            Ladeni.log("formáty \(d.localizedName): " + all.map { f in
                let mx = f.videoSupportedFrameRateRanges.map { $0.maxFrameRate }.max() ?? 0
                return "\(dmB(f).width)x\(dmB(f).height)@\(Int(mx))\(f.supportedColorSpaces.contains(.appleLog) ? " log" : "")"
            }.joined(separator: ", "))
        }
        // open gate: 4:3 přes celý senzor (24–30 fps), s logem; když objektiv nemá, běžné 16:9 (web dostane og: false)
        if og {
            let fps24 = { (f: AVCaptureDevice.Format) in f.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= 23.9 } }
            let g = d.formats.filter { fps24($0) && asp($0) < 1.4 && w($0) >= 1920 && w($0) <= 4096 && $0.supportedColorSpaces.contains(.appleLog) }
            if let f = g.max(by: { w($0) < w($1) }) { return (f, true) }
            Ladeni.log("open gate: \(d.localizedName) nemá 4:3 s logem")
        }
        if let f = logF.max(by: { w($0) < w($1) }) { return (f, true) }
        if let f = ok.filter({ w($0) == 1920 && !$0.isVideoHDRSupported }).first ?? ok.min(by: { w($0) < w($1) }) { return (f, false) }
        return nil
    }

    // MARK: ovládání (z mostu WebApp)

    func start(lens: String, zoom: Double, full: Bool = false, og: Bool = false, done: @escaping (Swift.Result<[String: Any], Error>) -> Void) {
        CameraEngine.markStarting()
        reqZoom = zoom
        q.async {
            self.stopNow()
            self.sent = 0; self.errRetry = 0; self.lowN = 0; self.viewMean = nil
            do {
                guard let (dev, lz) = self.pick(lens) else { throw QError(message: "kamera nenalezena") }
                guard let (fmt, log) = self.format(dev, full: full, og: og && dev.position != .front) else { throw QError(message: "kamera neumí video") }
                let s = AVCaptureSession()
                var cfgErr: Error?
                // celé nastavení v QCatch: špatná kombinace (formát, pixely, fps) = výjimka ObjC → chyba v hledáčku místo pádu appky
                let exc = QCatch.run {
                    do {
                        s.beginConfiguration()
                        defer { s.commitConfiguration() }
                        s.automaticallyConfiguresCaptureDeviceForWideColor = false
                        s.automaticallyConfiguresApplicationAudioSession = false // audio session řídí VolumeShutter (s mikrofonem playAndRecord)
                        s.sessionPreset = .inputPriority
                        let input = try AVCaptureDeviceInput(device: dev)
                        guard s.canAddInput(input) else { throw QError(message: "kamera je obsazená") }
                        s.addInput(input)
                        let out = AVCaptureVideoDataOutput()
                        out.alwaysDiscardsLateVideoFrames = true
                        out.setSampleBufferDelegate(self, queue: self.vq)
                        guard s.canAddOutput(out) else { throw QError(message: "nejde číst obraz") }
                        s.addOutput(out)
                        try dev.lockForConfiguration()
                        dev.activeFormat = fmt
                        if log { dev.activeColorSpace = .appleLog } else if fmt.supportedColorSpaces.contains(.sRGB) { dev.activeColorSpace = .sRGB }
                        let f0 = self.fps
                        if fmt.videoSupportedFrameRateRanges.contains(where: { $0.minFrameRate <= Double(f0) && $0.maxFrameRate >= Double(f0) }) {
                            dev.activeVideoMinFrameDuration = CMTime(value: 1, timescale: f0)
                            dev.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: f0)
                        }
                        if dev.isFocusModeSupported(.continuousAutoFocus) { dev.focusMode = .continuousAutoFocus }
                        if dev.isExposureModeSupported(.continuousAutoExposure) { dev.exposureMode = .continuousAutoExposure }
                        dev.videoZoomFactor = max(dev.minAvailableVideoZoomFactor, min(dev.activeFormat.videoMaxZoomFactor, zoom))
                        dev.unlockForConfiguration()
                        // pixely až po nastavení formátu (10 bit jen u formátu, který ho má) a jen z nabídky výstupu
                        let avail = out.availableVideoPixelFormatTypes
                        let want: [OSType] = log ? [kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr10BiPlanarFullRange]
                                                 : [kCVPixelFormatType_32BGRA]
                        if let pf = want.first(where: { avail.contains($0) }) {
                            out.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: pf]
                        }
                        if #available(iOS 18.0, *) { self.addControls(s) }
                        Self.noDeferred(s, "kamera")
                        if let c = out.connection(with: .video) {
                            let ang = Self.portraitAngle(dev)
                            if c.isVideoRotationAngleSupported(ang) { c.videoRotationAngle = ang }
                            if c.isVideoMirroringSupported { c.automaticallyAdjustsVideoMirroring = false; c.isVideoMirrored = false } // přední zrcadlí web sám
                        }
                    } catch { cfgErr = error }
                }
                if let exc { throw QError(message: exc) }
                if let cfgErr { throw cfgErr }
                self.session = s; self.device = dev; self.log = log; self.lens = lens; self.lensZoom = lz
                self.errObs = NotificationCenter.default.addObserver(forName: .AVCaptureSessionRuntimeError, object: s, queue: nil) { [weak self] n in
                    Ladeni.log("kamera CHYBA běhu \(lens)\(og ? " og" : ""): \((n.userInfo?[AVCaptureSessionErrorKey] as? Error)?.localizedDescription ?? "?")")
                    // session po chybě stojí (žádné snímky) → jednou znovu rozjet, ať hledáček nezamrzne
                    self?.q.asyncAfter(deadline: .now() + 0.3) { guard let self, self.session === s, !s.isRunning, self.errRetry < 2 else { return }
                        self.errRetry += 1; _ = QCatch.run { s.startRunning() }; Ladeni.log("kamera znovu rozjetá po chybě: \(s.isRunning)") }
                }
                self.videoOut = s.outputs.compactMap { $0 as? AVCaptureVideoDataOutput }.first
                let dm = CMVideoFormatDescriptionGetDimensions(fmt.formatDescription)
                self.size = CGSize(width: Int(min(dm.width, dm.height)), height: Int(max(dm.width, dm.height)))
                if let e2 = QCatch.run({ s.startRunning() }) { throw QError(message: e2) }
                guard s.isRunning else { throw QError(message: "kamera se nespustila") }
                if og && dev.position != .front {
                    let t0 = CACurrentMediaTime(); while self.sent == 0 && CACurrentMediaTime() - t0 < 3 { usleep(50_000) }
                    Ladeni.log("open gate: první snímek \(self.sent > 0 ? "za \(Int((CACurrentMediaTime() - t0) * 1000)) ms" : "NEPŘIŠEL")")
                    if self.sent == 0 { throw QError(message: "open gate neposílá obraz") }
                }
                if self.manIso != nil || self.manDur != nil { self.q.asyncAfter(deadline: .now() + 0.6) { self.applyExposure() } }
                if self.manFocus != nil { self.q.asyncAfter(deadline: .now() + 0.6) { self.applyFocus() } }
                self.afLock = false; self.lockPos = nil; self.aeLock = false; self.wbLock = false; self.autoExpo = self.manIso == nil && self.manDur == nil
                if let ls = self.lockSaved { if ls.lens == lens { self.q.asyncAfter(deadline: .now() + 0.6) { self.restoreLock(ls) } } else { self.lockSaved = nil; self.onCtl?("aflock", 0) } }
                self.protBias = 0; self.vq.async { self.mtProt = 0; self.mtCandN = 0; self.awbLast = 0 }
                self.q.asyncAfter(deadline: .now() + 0.3) { self.applyBias() }
                if self.wantAudio { self.applyAudio() }
                Ladeni.log("kamera barvy \(dev.localizedName): " + fmt.supportedColorSpaces.map { String($0.rawValue) }.joined(separator: ",") + " (3 = Apple Log, 4 = nejspíš Apple Log 2)")
                Ladeni.log("kamera start \(lens)\(full ? " full" : "")\(og ? " og" : "") fov\(Int(fmt.videoFieldOfView)) \(dev.localizedName) \(dm.width)x\(dm.height) log=\(log) lensZoom=\(String(format: "%.2f", lz)) pix=\(self.videoOut?.videoSettings?[kCVPixelBufferPixelFormatTypeKey as String] ?? "?")")
                let ogOk = og && Double(max(dm.width, dm.height)) / Double(max(1, min(dm.width, dm.height))) < 1.4
                // pro řádek v Pomůckách: skutečný formát kamery, rozměry fotek (ProRAW 12 / 48) a jestli objektiv umí open gate
                var pdSet = Set<String>(), pd: [[Int]] = []
                for f in dev.formats { for d in f.supportedMaxPhotoDimensions where pdSet.insert("\(d.width)x\(d.height)").inserted { pd.append([Int(d.width), Int(d.height)]) } }
                let ogAv = dev.position != .front && dev.formats.contains { f in let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
                    return Double(max(d.width, d.height)) / Double(max(1, min(d.width, d.height))) < 1.4 && max(d.width, d.height) >= 1920 && f.supportedColorSpaces.contains(.appleLog) }
                done(.success(["fw": Int(dm.width), "fh": Int(dm.height), "photo": pd, "ogAvail": ogAv, "log": log, "og": ogOk, "lens": lens, "lensZoom": lz, "w": Int(self.size.width), "h": Int(self.size.height),
                               "maxZoom": Double(min(dev.activeFormat.videoMaxZoomFactor, 10)), "torch": dev.hasTorch,
                               "label": dev.localizedName]))
            } catch { Ladeni.log("kamera start CHYBA \(lens): \(error.localizedDescription)"); self.stopNow(); done(.failure(error)) }
        }
    }

    // Synchronně: RawCapture / ClipCapture si hned potom otevřou vlastní session
    func stop() { q.sync { self.stopNow() }; CameraEngine.markOk() }
    private var errObs: NSObjectProtocol?
    private var errRetry = 0
    private func stopNow() {
        vq.sync { if let r = self.rec { Ladeni.log("klip: kamera se zastavuje – záznam se dokončí"); self.finishRec(r) } } // hovor / zamčení / odchod: natočené se uloží, nezahodí
        if let o = errObs { NotificationCenter.default.removeObserver(o); errObs = nil }
        session?.stopRunning(); session = nil; device = nil; videoOut = nil; paused = false; audioOut = nil; audioIn = nil
    }

    // Klip z běžící kamery: HEVC 1080p z těch samých snímků, které vidí hledáček. started = první zapsaný snímek.
    // done se nikdy nevolá na hlavním vlákně → volající nesmí hned volat stop() (ten čeká na frontu kamery), jen přes main.async
    func record(seconds: Double, uhd: Bool = false, began: ((URL, Bool) -> Void)? = nil, started: @escaping () -> Void, done: @escaping (Swift.Result<(URL, Bool, Double), Error>) -> Void) {
        q.async {
            guard self.session?.isRunning == true, let out = self.videoOut else { return done(.failure(QError(message: "kamera neběží"))) }
            // rovnou do úložiště originálů: když appka při natáčení spadne, záběr zůstane a po startu se vyvolá (ClipPend)
            for d in [ClipStore.dir, RawCapture.dir] { try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
            let url = ClipStore.url(UUID().uuidString)
            let log = self.log, lz = self.lensZoom, size = self.size
            var made: Rec?
            var err: String?
            let exc = QCatch.run {
                _ = out
                let k = uhd ? 1 : min(1, 1080 / max(1, min(size.width, size.height)))   // 4K = celý snímek kamery
                var st: [String: Any] = [AVVideoCodecKey: AVVideoCodecType.hevc,
                                         AVVideoWidthKey: Int((size.width * k / 2).rounded()) * 2,
                                         AVVideoHeightKey: Int((size.height * k / 2).rounded()) * 2]
                guard let w = try? AVAssetWriter(outputURL: url, fileType: .mov) else { err = "nejde zapisovat"; return }
                w.movieFragmentInterval = CMTime(value: 1, timescale: 1) // průběžně zapsaný obsah: i nedokončený soubor jde přečíst
                // 10 bitů (log potřebuje jemné stupně); když to kodér odmítne, výchozí profil
                let px = Double(size.width * k) * Double(size.height * k)
                let main10: [String: Any] = [AVVideoAverageBitRateKey: Int(min(80e6, 24e6 * pow(max(1, px / (1920 * 1080)), 0.8))), AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main10_AutoLevel as String]
                var st10 = st
                st10[AVVideoCompressionPropertiesKey] = main10
                if w.canApply(outputSettings: st10, forMediaType: .video) { st = st10 }
                guard w.canApply(outputSettings: st, forMediaType: .video) else { err = "nastavení klipu nejde použít"; return }
                let i = AVAssetWriterInput(mediaType: .video, outputSettings: st)
                i.expectsMediaDataInRealTime = true
                guard w.canAdd(i) else { err = "klip nejde přidat"; return }
                w.add(i)
                // zvuk z mikrofonu (jen když je v session – režim KLIP a povolený mikrofon); AAC
                var ai: AVAssetWriterInput?
                if let ao = self.audioOut {
                    let rs = ao.recommendedAudioSettingsForAssetWriter(writingTo: .mov) as? [String: Any]
                    let aset: [String: Any] = rs ?? [AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: 1, AVSampleRateKey: 48000, AVEncoderBitRateKey: 128000]
                    if w.canApply(outputSettings: aset, forMediaType: .audio) {
                        let a = AVAssetWriterInput(mediaType: .audio, outputSettings: aset)
                        a.expectsMediaDataInRealTime = true
                        if w.canAdd(a) { w.add(a); ai = a }
                    }
                }
                guard w.startWriting() else { err = w.error?.localizedDescription ?? "zápis nezačal"; return }
                made = Rec(writer: w, input: i, url: url, dur: seconds)
                made?.audio = ai
            }
            guard exc == nil, err == nil, let r = made else { try? FileManager.default.removeItem(at: url); Ladeni.log("klip ze session NEJDE: \(exc ?? err ?? "?")"); return done(.failure(QError(message: exc ?? err ?? "klip nejde natočit"))) }
            Ladeni.log("klip ze session start zvuk=\(r.audio != nil) \(Int(size.width))x\(Int(size.height)) → \(r.input.outputSettings?[AVVideoWidthKey] ?? "?")x\(r.input.outputSettings?[AVVideoHeightKey] ?? "?")")
            began?(url, log)
            r.started = started
            r.done = { u, e in
                if let u { done(.success((u, log, lz))) } else { done(.failure(QError(message: e ?? "klip se nenatočil"))) }
            }
            self.vq.sync { self.rec = r }
            // pojistka: kdyby snímky přestaly chodit
            self.q.asyncAfter(deadline: .now() + seconds + 4) { self.vq.async { if self.rec === r { self.finishRec(r) } } }
        }
    }
    // jen na frontě vq
    private func finishRec(_ r: Rec) {
        rec = nil
        guard r.t0 != nil, r.writer.status == .writing else {
            let e = r.writer.error?.localizedDescription ?? "kamera neposlala snímky"
            if r.t0 != nil, r.writer.status == .failed, let u = Self.salvage(r.url) { Ladeni.log("klip ze session: zápis selhal (\(e)), zůstává natočená část"); r.done?(u, nil); return }
            r.writer.cancelWriting(); try? FileManager.default.removeItem(at: r.url); r.done?(nil, e); return
        }
        Ladeni.log("klip ze session: snímků \(r.vN), vynecháno \(r.vDrop), zvuk \(r.aN) / vynecháno \(r.aDrop), nejdelší mezera \(Int(r.maxGap * 1000)) ms\(r.writer.error.map { ", chyba zápisu " + $0.localizedDescription } ?? "")")
        _ = QCatch.run { r.input.markAsFinished(); r.audio?.markAsFinished() }
        r.writer.finishWriting { Ladeni.log("klip ze session konec stav=\(r.writer.status.rawValue) \(r.writer.error?.localizedDescription ?? "ok")"); r.done?(r.writer.status == .completed ? r.url : Self.salvage(r.url), r.writer.error?.localizedDescription) }
    }
    /// nedokončený záznam: části po sekundách jsou čitelné → když v souboru něco je, nezahazovat
    private static func salvage(_ u: URL) -> URL? {
        let n = ((try? FileManager.default.attributesOfItem(atPath: u.path))?[.size] as? NSNumber)?.intValue ?? 0
        return n > 100_000 ? u : nil
    }

    var isOn: Bool { q.sync { session != nil } }

    // mimo foťák: session se zastaví, ale zůstane nastavená (návrat = jen startRunning, žádné nové hledání formátu)
    private var paused = false
    func pause(_ off: Bool) {
        q.async {
            guard let s = self.session else { return }
            if off {
                guard !self.paused, self.vq.sync(execute: { self.rec == nil && self.stillWait == nil }) else { return }
                s.stopRunning(); self.paused = true; Ladeni.log("kamera pauza (mimo foťák)")
            } else if self.paused {
                self.paused = false
                if let e = QCatch.run({ s.startRunning() }) { Ladeni.log("kamera po pauze CHYBA \(e)") }
                Ladeni.log("kamera po pauze běží=\(s.isRunning)")
            }
        }
    }

    // jen na frontě q: AUTO, nebo ruční ISO / čas (chybějící hodnota = stejná expozice jako teď)
    private func applyExposure() {
        if (manIso != nil || manDur != nil) && aeLock { aeLock = false; lockSaved?.iso = nil; lockSaved?.dur = nil; lockReport() }
        autoExpo = manIso == nil && manDur == nil && !aeLock
        guard let d = device, (try? d.lockForConfiguration()) != nil else { return }
        defer { d.unlockForConfiguration() }
        if manIso == nil && manDur == nil {
            if aeLock { return }
            if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
            Ladeni.log("expozice AUTO"); applyBias(); return
        }
        guard d.isExposureModeSupported(.custom) else { return }
        let f = d.activeFormat
        let maxDur = min(f.maxExposureDuration.seconds, 1.0 / 30) // hledáček jede 30 snímků/s → nejdelší čas 1/30
        let curIso = Double(d.iso), curDur = max(d.exposureDuration.seconds, 1e-6), ev = aeNeutral > 0 ? aeNeutral : curIso * curDur
        if d.exposureTargetBias != 0 { d.setExposureTargetBias(0, completionHandler: nil) } // v ručním EV jen v obraze; offset pak měří proti neutrální
        var dur = manDur ?? (manIso.map { ev / Double($0) } ?? curDur)
        dur = min(max(dur, f.minExposureDuration.seconds), maxDur)
        var iso = Double(manIso ?? Float(ev / dur))
        iso = min(max(iso, Double(f.minISO)), Double(f.maxISO))
        d.setExposureModeCustom(duration: CMTime(seconds: dur, preferredTimescale: 1_000_000), iso: Float(iso), completionHandler: nil)
        Ladeni.log("expozice ručně iso=\(Int(iso)) čas=1/\(Int((1 / dur).rounded())) (neutrální \(String(format: "%.4f", ev)), \(manIso != nil && manDur != nil ? "obojí ručně" : manIso != nil ? "čas dorovnává" : "ISO dorovnává"))")
        onCtl?("expo", "[\(Int(iso.rounded())), \(dur)]")
        onCtl?("bias", 0) // ruční ISO / čas: EV zůstává jen v obraze
    }
    // jen na vq, každý snímek: o kolik EV je snímek světlejší než neutrální expozice
    private func effBias(_ d: AVCaptureDevice) -> Float {
        let off = d.exposureTargetOffset // kolik je měřená expozice nad cílem (cíl = neutrální + bias)
        guard off.isFinite else { return ebNow }
        if aeLock { return ebNow } // zamčená expozice: změna scény je vidět (jako u foťáku), EV jen v obraze
        let now = CACurrentMediaTime()
        if !autoExpo {
            if manIso != nil && manDur != nil { ebSm = 0 } // obojí ručně = skutečný jas, EV jen v obraze
            else { ebSm += (max(-6, min(6, off)) - ebSm) * 0.35 } // jedno ručně: zbytek, který automatika nedorovná (čas max 1/30 s, rozsah ISO), vrátí obraz
            ebNow = ebSm
            if (manIso == nil) != (manDur == nil), abs(off) > 0.2, now - semiT > 0.3 { semiT = now; q.async { self.semiStep(off) } }
            return ebNow
        }
        // rozsah: od 0 (neutrální) po cíl EV, v přechodu i od staré hodnoty. Když kamera cíl nedosáhne (tma: ISO i čas na maximu, EV +1,7),
        // zůstane offset záporný → chybějící část vrátí obraz (dřív po 2,5 s skok na cíl = obraz se sám ztmavil)
        let tr = now - ebT < 2.5
        let lo = min(0, ebTo, tr ? ebFrom : 0), hi = max(0, ebTo, tr ? ebFrom : 0)
        let e = min(hi, max(lo, ebTo + off))
        ebSm += (e - ebSm) * (tr ? 0.6 : 0.25)
        ebNow = abs(ebSm - ebTo) < 0.02 ? ebTo : ebSm
        if sent % 10 == 3, abs(off) < 0.25 { aeNeutral = Double(d.iso) * d.exposureDuration.seconds / Double(exp2(ebTo + off)) }
        return ebNow
    }
    // jen q: ruční ISO → čas průběžně dorovná automatika (a naopak), plynule po krocích
    private func semiStep(_ off: Float) {
        guard let d = device, (manIso == nil) != (manDur == nil), d.exposureMode == .custom, (try? d.lockForConfiguration()) != nil else { return }
        defer { d.unlockForConfiguration() }
        let f = d.activeFormat, maxDur = min(f.maxExposureDuration.seconds, 1.0 / 30), k = Double(exp2(-off * 0.7))
        var dur = d.exposureDuration.seconds, iso = Double(d.iso)
        if manIso != nil { dur = min(max(dur * k, f.minExposureDuration.seconds), maxDur) } else { iso = min(max(iso * k, Double(f.minISO)), Double(f.maxISO)) }
        guard abs(dur / d.exposureDuration.seconds - 1) > 0.02 || abs(iso / Double(d.iso) - 1) > 0.02 else { return }
        d.setExposureModeCustom(duration: CMTime(seconds: dur, preferredTimescale: 1_000_000), iso: Float(iso), completionHandler: nil)
        onCtl?("expo", "[\(Int(iso.rounded())), \(dur)]")
    }
    func setBias(_ ev: Double) { q.async { let v = Float(ev); guard v != self.evBias else { return }; self.evBias = v; self.applyBias() } }
    // jen na frontě q
    private func applyBias() {
        guard let d = device else { return }
        guard manIso == nil, manDur == nil, !aeLock else { onCtl?("bias", 0); return }
        guard (try? d.lockForConfiguration()) != nil else { return }
        let b = min(max(evBias + protBias, d.minExposureTargetBias), d.maxExposureTargetBias)
        if abs(b - ebTo) > 0.001 { ebFrom = ebNow; ebTo = b; ebT = CACurrentMediaTime() } // přechod: kamera dojíždí postupně, obraz se dorovná po snímcích
        d.setExposureTargetBias(b) { [weak self] _ in self?.onCtl?("bias", Double(b)) } // až snímky jedou s novou expozicí
        d.unlockForConfiguration()
        Ladeni.log("expozice EV kamery \(String(format: "%+.2f", Double(b)))\(protBias != 0 ? String(format: " (ochrana světel %+.2f)", Double(protBias)) : "")")
    }
    /// ostření tahem po hledáčku (jako kroužek): posun polohy čočky o dv (0 = nejblíž … 1 = dálka)
    func focusBy(_ dv: Double) {
        q.async {
            guard let dev = self.device else { return }
            let base = self.manFocus ?? (self.afLock ? self.lockPos : nil) ?? dev.lensPosition
            let p = max(0, min(1, base + Float(dv)))
            if self.afLock { self.afLock = false; self.lockPos = nil; self.lockSaved?.pos = nil; self.lockReport() }
            self.manFocus = p; self.peakUntil = CACurrentMediaTime() + 1.5
            self.applyFocus()
            DispatchQueue.main.async { if #available(iOS 18.0, *) { self.syncCtl() }; self.onCtl?("focus", 1 + Double(p) * 99) }
        }
    }
    // jen na frontě q: po doostření zamknout čočku
    private func lockAfterAF(_ n: Int) {
        q.asyncAfter(deadline: .now() + 0.1) {
            guard self.afLock, self.manFocus == nil, let d = self.device else { return }
            if (d.isAdjustingFocus || d.isAdjustingExposure || d.isAdjustingWhiteBalance) && n < 25 { return self.lockAfterAF(n + 1) }
            guard (try? d.lockForConfiguration()) != nil else { return }
            if d.isFocusModeSupported(.locked) { d.focusMode = .locked }
            if self.manIso == nil, self.manDur == nil, d.isExposureModeSupported(.custom) {
                let f = d.activeFormat, dur = min(max(d.exposureDuration.seconds, f.minExposureDuration.seconds), f.maxExposureDuration.seconds)
                if QCatch.run({ d.setExposureModeCustom(duration: CMTime(seconds: dur, preferredTimescale: 1_000_000), iso: min(max(d.iso, f.minISO), f.maxISO), completionHandler: nil) }) == nil {
                    self.aeLock = true; self.autoExpo = false
                }
            }
            if d.isWhiteBalanceModeSupported(.locked) { self.wbGains = d.deviceWhiteBalanceGains; d.whiteBalanceMode = .locked; self.wbLock = true }
            d.unlockForConfiguration()
            self.lockPos = d.lensPosition
            self.lockSaved = (self.lens, d.lensPosition, self.aeLock ? d.iso : nil, self.aeLock ? d.exposureDuration.seconds : nil, self.wbLock ? self.wbGains : nil, self.ebNow)
            Ladeni.log("zámek: čočka \(String(format: "%.3f", Double(d.lensPosition)))\(self.aeLock ? " · expozice iso=\(Int(d.iso)) čas=\(Self.durLabel(d.exposureDuration.seconds))" : "")\(self.wbLock ? " · bílá" : "")")
            self.lockReport()
        }
    }
    // jen na frontě q: ruční poloha čočky, nebo zpět průběžné ostření
    private func applyFocus() {
        guard let d = device, (try? d.lockForConfiguration()) != nil else { return }
        defer { d.unlockForConfiguration() }
        if let p = manFocus, d.isLockingFocusWithCustomLensPositionSupported { d.setFocusModeLocked(lensPosition: max(0, min(1, p)), completionHandler: nil) }
        else if d.isFocusModeSupported(.continuousAutoFocus) { d.focusMode = .continuousAutoFocus }
    }
    // jen na q: stav zámku → web (bity: 1 ostření, 2 expozice, 4 bílá)
    private func lockReport() { onCtl?("aflock", (afLock ? 1 : 0) | (aeLock ? 2 : 0) | (wbLock ? 4 : 0)) }
    static func clampWB(_ g: AVCaptureDevice.WhiteBalanceGains, _ d: AVCaptureDevice) -> AVCaptureDevice.WhiteBalanceGains {
        let m = d.maxWhiteBalanceGain
        return .init(redGain: min(max(g.redGain, 1), m), greenGain: min(max(g.greenGain, 1), m), blueGain: min(max(g.blueGain, 1), m))
    }
    // jen na q: po restartu kamery (RAW, oživení) na stejném objektivu vrátit zámek
    private func restoreLock(_ ls: (lens: String, pos: Float?, iso: Float?, dur: Double?, wb: AVCaptureDevice.WhiteBalanceGains?, eb: Float)) {
        guard lockSaved != nil, lens == ls.lens, let d = device, (try? d.lockForConfiguration()) != nil else { return }
        defer { d.unlockForConfiguration() }
        if let p = ls.pos, manFocus == nil, d.isLockingFocusWithCustomLensPositionSupported { d.setFocusModeLocked(lensPosition: p, completionHandler: nil); afLock = true; lockPos = p }
        if let iso = ls.iso, let dur = ls.dur, manIso == nil, manDur == nil, d.isExposureModeSupported(.custom) {
            let f = d.activeFormat
            if QCatch.run({ d.setExposureModeCustom(duration: CMTime(seconds: min(max(dur, f.minExposureDuration.seconds), f.maxExposureDuration.seconds), preferredTimescale: 1_000_000), iso: min(max(iso, f.minISO), f.maxISO), completionHandler: nil) }) == nil {
                aeLock = true; autoExpo = false; ebNow = ls.eb; ebSm = ls.eb
            }
        }
        if let g = ls.wb, d.isWhiteBalanceModeSupported(.locked) {
            if QCatch.run({ d.setWhiteBalanceModeLocked(with: Self.clampWB(g, d), completionHandler: nil) }) == nil { wbLock = true; wbGains = g }
        }
        Ladeni.log("zámek vrácený po restartu kamery (\(afLock ? "AF " : "")\(aeLock ? "AE " : "")\(wbLock ? "WB" : ""))")
        lockReport()
    }
    static func durLabel(_ s: Double) -> String { s >= 0.3 ? String(format: "%.1f s", s) : "1/\(Int((1 / s).rounded()))" }

    /// zoom z tlačítek objektivů: plynule (rampa), ne skokem
    func setZoom(_ z: Double) {
        reqZoom = z
        q.async { guard let d = self.device, (try? d.lockForConfiguration()) != nil else { return }
            let t = max(d.minAvailableVideoZoomFactor, min(d.activeFormat.videoMaxZoomFactor, z))
            if abs(d.videoZoomFactor - t) > 0.01 { d.ramp(toVideoZoomFactor: t, withRate: 5) }
            d.unlockForConfiguration() }
    }
    func torch(_ on: Bool) {
        q.async { guard let d = self.device, d.hasTorch, (try? d.lockForConfiguration()) != nil else { return }
            if on { try? d.setTorchModeOn(level: 1) } else { d.torchMode = .off }; d.unlockForConfiguration() }
    }
    // ťuknutí do hledáčku: x, y 0…1 v obraze na výšku → bod v senzoru (na šířku, otočený o 90°)
    func focus(x: Double, y: Double, lock: Bool = false, expo expo0: Bool = true) {
        afWatch = CACurrentMediaTime(); afSaw = false
        if manFocus != nil { // ťuknutí = zpět AF (posuvník Ostření na bočním tlačítku na AF)
            manFocus = nil
            DispatchQueue.main.async { if #available(iOS 18.0, *) { self.syncCtl() }; self.onCtl?("focus", 0) }
        }
        q.async { guard let d = self.device, (try? d.lockForConfiguration()) != nil else { return }
            let p = CGPoint(x: y, y: 1 - x)
            let wasLocked = self.afLock || self.aeLock || self.wbLock
            let expo = expo0 || wasLocked || lock   // bodové měření: ťuknutí jen ostří, expozice zůstane
            if self.aeLock { self.aeLock = false; self.ebFrom = self.ebNow; self.ebT = CACurrentMediaTime() }
            self.autoExpo = self.manIso == nil && self.manDur == nil
            if self.wbLock { self.wbLock = false; if d.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { d.whiteBalanceMode = .continuousAutoWhiteBalance } }
            self.lockSaved = nil
            if d.isFocusPointOfInterestSupported { d.focusPointOfInterest = p; if d.isFocusModeSupported(.autoFocus) { d.focusMode = .autoFocus } }
            if expo, d.isExposurePointOfInterestSupported, self.manIso == nil, self.manDur == nil { d.exposurePointOfInterest = p; if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure } }
            d.unlockForConfiguration()
            if wasLocked && self.autoExpo { self.applyBias() } // EV kamery zpět (zamčená expozice ho nebrala)
            self.afLock = lock; self.lockPos = nil
            if wasLocked && !lock { self.onCtl?("aflock", 0) }
            if lock { self.lockAfterAF(0); return }
            // po zaostření zpět na průběžné ostření (až se scéna změní)
            self.q.asyncAfter(deadline: .now() + 3) { guard self.manFocus == nil, !self.afLock, let d = self.device, (try? d.lockForConfiguration()) != nil else { return }
                if d.isFocusModeSupported(.continuousAutoFocus) { d.focusMode = .continuousAutoFocus }; d.unlockForConfiguration() }
        }
    }

    // MARK: snímky

    func captureOutput(_ output: AVCaptureOutput, didOutput sb: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output is AVCaptureAudioDataOutput { // zvuk jen do běžícího klipu, od prvního snímku obrazu (stejné hodiny session)
            if let r = rec, let a = r.audio, let t0 = r.t0, r.writer.status == .writing, a.isReadyForMoreMediaData,
               CMTimeCompare(CMSampleBufferGetPresentationTimeStamp(sb), t0) >= 0 { var ok = false; _ = QCatch.run { ok = a.append(sb) }; if ok { r.aN += 1 } else { r.aDrop += 1 } }
            else if let r = rec, r.t0 != nil, r.writer.status == .writing { r.aDrop += 1 }
            return
        }
        guard let pb = CMSampleBufferGetImageBuffer(sb) else { return }
        let img = CIImage(cvPixelBuffer: pb, options: [.colorSpace: NSNull()])
        if let w = stillWait { stillWait = nil; w(img) }
        if let w = refWait { refWait = nil; w(img) }
        if let g = grabSink, !g(img) { grabSink = nil }
        if let r = rec {
            let ts = CMSampleBufferGetPresentationTimeStamp(sb)
            if r.t0 == nil { r.t0 = ts; r.writer.startSession(atSourceTime: ts); r.started?(); r.started = nil }
            if let l = r.lastV { r.maxGap = max(r.maxGap, CMTimeSubtract(ts, l).seconds) }; r.lastV = ts
            if r.writer.status == .writing, r.input.isReadyForMoreMediaData { var ok = false; _ = QCatch.run { ok = r.input.append(sb) }; if ok { r.vN += 1 } else { r.vDrop += 1 } } else { r.vDrop += 1 }
            if r.writer.status != .writing || CMTimeGetSeconds(CMTimeSubtract(ts, r.t0 ?? ts)) >= r.dur { finishRec(r) }
        }
        sent += 1
        if sent % 10 == 0, let d = device { lastISO = d.iso }
        if log, rec == nil, sent % 8 == 4, let d = device { _ = QCatch.run { self.meter(img, d) } }
        if sent % 15 == 7, let d = device { awbReport(d) }
        if sent % 300 == 1, let d = device { // jednou za ~10 s: v jakém světle kamera jede
            var mx = [Float](repeating: 0, count: 4)
            if log, let am = CIFilter(name: "CIAreaMaximum", parameters: [kCIInputImageKey: img, kCIInputExtentKey: CIVector(cgRect: img.extent)])?.outputImage {
                ctx.render(am, toBitmap: &mx, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: nil) }
            Ladeni.log("snímky \(sent) max kód \(String(format: "%.3f/%.3f/%.3f", mx[0], mx[1], mx[2])) iso=\(Int(d.iso)) čas=1/\(Int((1 / max(d.exposureDuration.seconds, 0.0001)).rounded())) zoom=\(String(format: "%.2f", Double(d.videoZoomFactor))) posláno=\(framesOut) převod=\(String(format: "%.1f", pktMs)) ms awb=\(Int(awbLast))K ochrana=\(String(format: "%.2f", mtProt)) cíl=\(String(format: "%+.2f", ebTo)) offset=\(String(format: "%+.2f", d.exposureTargetOffset)) jas=\(String(format: "%+.2f", ebNow)) strop=\(String(format: "%.3f", mtCeil))")
        }
        if sent == 90 { CameraEngine.markOk() } // ~3 s snímků bez pádu = kamera appky v pořádku
        // hledáček v Metalu kreslí každý snímek sám; web pak dostává jen malé JPEG ~4/s (měření jasu, hlídač) – méně tepla
        if let d = device { _ = effBias(d) }
        let mv = MetalViewfinder.current
        mv?.frame(img, log: log, peak: peakNow > 0 ? Float(min(4, max(1, device?.videoZoomFactor ?? 1))) : 0, eb: ebNow) // krok peakingu = zoom kamery
        let now = CACurrentMediaTime(), mvLive = mv?.live ?? false
        if log, now - meanT > 0.25 { meanT = now; _ = QCatch.run { self.viewMean = self.measureMean(img) } }
        if log, let sp = spotPt, now - spotT > 0.2 {
            spotT = now
            var e: Double?
            _ = QCatch.run { e = self.measureSpot(img, sp) }
            if let e { onCtl?("spot", e - Double(ebNow)) }
        }
        if afWatch > 0, sent % 2 == 0, let d = device {
            if d.isAdjustingFocus { afSaw = true; if now - afWatch > 1.5 { afWatch = 0 } }
            else if afSaw || now - afWatch > 0.5 { afWatch = 0; onCtl?("focused", 1) }
        }
        let low = mvLive && feedLow, minDt = low ? 0.5 : mvLive ? 1.0 / 4 : 1.0 / 31
        guard onFrame != nil, canSend(), now - lastFrame > minDt else { return }
        lastFrame = now
        let metaOnly = low && lowN % 4 != 0
        lowN += 1
        var pkt: Data?
        if QCatch.run({ pkt = self.packet(img, side: low ? 480 : mvLive ? 720 : 1600, metaOnly: metaOnly) }) != nil { return }
        guard let pkt else { return }
        pktMs = pktMs * 0.9 + (CACurrentMediaTime() - now) * 100
        framesOut += 1
        onFrame?(pkt)
    }

    // jen na vq: histogram kódů po kanálech (1024 přihrádek ≈ 1 kód 10bit), špička u horního konce = oříznutý senzor
    private func meter(_ img: CIImage, _ d: AVCaptureDevice) {
        let n = 1024
        guard let h = CIFilter(name: "CIAreaHistogram", parameters: [kCIInputImageKey: img, kCIInputExtentKey: CIVector(cgRect: img.extent), "inputScale": 1.0, "inputCount": n])?.outputImage else { return }
        var hb = [Float](repeating: 0, count: n * 4)
        ctx.render(h, toBitmap: &hb, rowBytes: n * 16, bounds: CGRect(x: 0, y: 0, width: n, height: 1), format: .RGBAf, colorSpace: nil)
        var spikeC: Float = 1, clip: Float = 0, p999: Float = 0
        for c in 0..<3 {
            var tot: Float = 0
            for i in 0..<n { tot += hb[i * 4 + c] }
            guard tot > 0 else { continue }
            func f(_ i: Int) -> Float { hb[max(0, min(n - 1, i)) * 4 + c] / tot }
            var top = 0
            for i in stride(from: n - 1, through: 1, by: -1) where f(i) >= 2e-5 { top = i; break }
            var acc: Float = 0, p = 0
            for i in stride(from: n - 1, through: 1, by: -1) { acc += f(i); if acc >= 0.001 { p = i; break } }
            p999 = max(p999, (Float(p) + 0.5) / Float(n))
            guard top > 600 else { continue }
            var s = top
            for i in (top - 3)...top where f(i) > f(s) { s = i }
            var base: Float = 0
            for i in (s - 14)...(s - 5) { base = max(base, f(i)) }
            var above: Float = 0
            if s + 2 < n { for i in (s + 2)..<n { above += f(i) } }
            if f(s) >= 3e-4, f(s) >= 6 * base + 2e-5, above < 0.15 * f(s) { spikeC = min(spikeC, (Float(s) + 0.5) / Float(n)); clip = max(clip, f(s - 1) + f(s) + f(s + 1) + above) }
        }
        let now = CACurrentMediaTime()
        var spike = false
        if spikeC < 1 { // strop musí sedět 2× po sobě (oříznutí je pevné, světlá plocha se s expozicí posouvá)
            if abs(spikeC - mtCand) <= 0.003 { mtCandN += 1 } else { mtCand = spikeC; mtCandN = 1 }
            if mtCandN >= 2 { spike = true; mtCeil = spikeC; mtCeilT = now; mtClip = clip }
        } else { mtCandN = 0 }
        Self.zebCode = (mtCeil > 0 && now - mtCeilT < 3) ? mtCeil - 0.02 : 0.855
        guard autoExpo else { if mtProt != 0 { mtProt = 0; q.async { self.protBias = 0 } }; return }
        let isoU = d.iso * exp2(-mtProt) // ISO bez ochrany: v šeru nechránit (šum by vytáhl víc, než světla získají)
        if mtLim <= -2 { if isoU > 480 { mtLim = isoU > 1500 ? 0 : -1 } }
        else if mtLim <= -1 { if isoU < 213 { mtLim = -2 } else if isoU > 1500 { mtLim = 0 } }
        else if isoU < 667 { mtLim = isoU < 213 ? -2 : -1 }
        let lim = mtLim
        var np = mtProt
        if mtProt < lim - 0.01, now - mtStepT > 1.5 { np = min(0, mtProt + 1.0 / 3) }
        else if spike, clip > 0.0015, mtProt > lim + 0.01, now - mtStepT > 0.8 { np = max(lim, mtProt - 1.0 / 3); mtDownT = now }
        else if !spike, mtProt < 0, now - mtStepT > 1.2, now - mtDownT > 3, p999 < (mtCeil > 0 ? mtCeil : 0.86) - 0.06 { np = min(0, mtProt + 1.0 / 3) }
        if abs(np - mtProt) > 0.01 {
            mtProt = abs(np) < 0.01 ? 0 : np; mtStepT = now; let v = mtProt
            Ladeni.log("světla: ochrana \(String(format: "%+.2f", Double(v))) EV · strop \(String(format: "%.3f", Double(mtCeil))) přepal \(String(format: "%.2f", Double(clip * 100))) % p99,9 \(String(format: "%.3f", Double(p999))) iso=\(Int(d.iso))")
            q.async { self.protBias = v; self.applyBias() }
        } else if spike, now - mtLogT > 10 {
            mtLogT = now
            Ladeni.log("světla: strop kódu \(String(format: "%.3f", Double(spikeC))) iso=\(Int(d.iso)) čas=1/\(Int((1 / max(d.exposureDuration.seconds, 0.0001)).rounded())) přepal \(String(format: "%.2f", Double(clip * 100))) %")
        }
    }
    // jen na vq: teplota, na kterou kamera vyvážila bílou (AWB) → web (vyvážení filmu se počítá tam, i pro pozdější změnu filmu v editoru)
    private func awbReport(_ d: AVCaptureDevice) {
        var tt = AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(temperature: 0, tint: 0)
        if QCatch.run({ tt = d.temperatureAndTintValues(for: d.deviceWhiteBalanceGains) }) != nil { return }
        guard tt.temperature.isFinite, tt.temperature > 0 else { return }
        let t = max(1800, min(12000, tt.temperature))
        if awbLast > 0 && abs(1e6 / t - 1e6 / awbLast) < 4 { return }
        awbLast = t
        onCtl?("awb", "[\(Int(t.rounded())), \(String(format: "%.1f", tt.tint.isFinite ? tt.tint : 0))]")
    }

    // pojistka proti pádu: když appka spadne během startu kamery, příští spuštění jede postaru (kamera z WebKitu) – do dalšího buildu
    static let buildKey = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
    static func markStarting() { UserDefaults.standard.set(buildKey, forKey: "ncamPending") }
    static func markOk() { let d = UserDefaults.standard; d.removeObject(forKey: "ncamPending"); if crashChecked != nil { d.removeObject(forKey: "ncamCrashes") } }
    // volá se při startu appky (výsledek platí pro celý proces): true = kamera appky minule spadla během startu → toto spuštění jede
    // kamera z WebKitu; další spuštění to zkusí znovu. Natrvalo (do dalšího buildu) až po 3 pádech za sebou.
    // 0.8.24: dřív stačil jeden „pád“ a kamera appky byla pryč až do nového buildu – i když appka nespadla, jen se znovu postavila scéna.
    private static var crashChecked: Bool?
    static func crashedBefore() -> Bool {
        if let c = crashChecked { return c }
        let d = UserDefaults.standard
        var off = d.string(forKey: "ncamOff") == buildKey
        if d.string(forKey: "ncamPending") == buildKey {
            d.removeObject(forKey: "ncamPending")
            let n = d.integer(forKey: "ncamCrashes") + 1
            d.set(n, forKey: "ncamCrashes")
            off = true
            if n >= 3 { d.set(buildKey, forKey: "ncamOff") }
            Ladeni.log("kamera appky minule spadla během startu (\(n)× za sebou)\(n >= 3 ? " – vypnutá do dalšího buildu" : " – teď jednou postaru")")
        }
        crashChecked = off
        return off
    }

    /// jas malého bodu (3 % kratší strany) ve zdroji hledáčku → EV proti šedé 18 % (rameno vrácené jako measureMean)
    private func measureSpot(_ img: CIImage, _ sp: CGPoint) -> Double? {
        let e = img.extent, s = max(8, min(e.width, e.height) * 0.03)
        let cx = e.minX + sp.x * e.width, cy = e.minY + (1 - sp.y) * e.height
        let r = CGRect(x: cx - s / 2, y: cy - s / 2, width: s, height: s).intersection(e)
        guard !r.isNull, r.width > 1, r.height > 1 else { return nil }
        viewCube.setValue(img.cropped(to: r), forKey: kCIInputImageKey)
        guard let v = viewCube.outputImage,
              let av = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: v, kCIInputExtentKey: CIVector(cgRect: r)])?.outputImage else { return nil }
        var px = [Float](repeating: 0, count: 4)
        ctx.render(av, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: av.extent.minX, y: av.extent.minY, width: 1, height: 1), format: .RGBAf, colorSpace: nil)
        func lin(_ f: Float) -> Double {
            var x = Double(max(0, min(1, f)))
            x = x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
            return x > 0.55 ? 0.55 - 0.45 * Foundation.log(max(1e-4, 1 - (x - 0.55) / 0.45)) : x
        }
        let L = 0.2126 * lin(px[0]) + 0.7152 * lin(px[1]) + 0.0722 * lin(px[2])
        return log2(max(1e-5, L) / 0.18)
    }
    /// ohnisko v násobcích delší strany snímku (gyroskop u dlouhé expozice)
    func focalK() -> CGFloat? {
        guard let d = device else { return nil }
        let fov = Double(d.activeFormat.videoFieldOfView)
        guard fov > 1 else { return nil }
        return CGFloat(0.5 / tan(fov * .pi / 360) * Double(d.videoZoomFactor))
    }

    /// jako webové liveMean: zdroj hledáčku 48 px → sRGB na lineární → vrácené rameno → jas → geometrický průměr
    private func measureMean(_ img: CIImage) -> Double? {
        let e = img.extent, k = 48 / max(1, e.width)
        var v = img.transformed(by: CGAffineTransform(scaleX: k, y: k))
        viewCube.setValue(v, forKey: kCIInputImageKey); v = viewCube.outputImage ?? v
        let W = 48, H = max(1, Int((e.height * k).rounded()))
        var px = [UInt8](repeating: 0, count: W * H * 4)
        px.withUnsafeMutableBytes { p in ctx.render(v, toBitmap: p.baseAddress!, rowBytes: W * 4, bounds: CGRect(x: 0, y: 0, width: W, height: H), format: .RGBA8, colorSpace: nil) }
        func lin(_ b: UInt8) -> Double {
            var x = Double(b) / 255
            x = x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
            return x > 0.55 ? 0.55 - 0.45 * Foundation.log(max(1e-4, 1 - (x - 0.55) / 0.45)) : x
        }
        var s = 0.0, n = 0
        for i in stride(from: 0, to: px.count, by: 4) {
            s += log2(max(1e-5, 0.2126 * lin(px[i]) + 0.7152 * lin(px[i + 1]) + 0.0722 * lin(px[i + 2]))); n += 1
        }
        return n > 0 ? pow(2, s / Double(n)) : nil
    }

    private func packet(_ img: CIImage, side: CGFloat = 1600, metaOnly: Bool = false) -> Data? {
        if metaOnly { // jen „žiju“ + jas pro web (hlídač, dojíždění expozice), bez obrazu
            let mj = (try? JSONSerialization.data(withJSONObject: ["w": 0, "h": 0, "log": log, "lens": lens, "eb": Double(ebNow)] as [String: Any])) ?? Data("{}".utf8)
            var pkt = Data()
            var n = UInt32(2 + mj.count).bigEndian, m = UInt16(mj.count).bigEndian
            pkt.append(Data(bytes: &n, count: 4)); pkt.append(Data(bytes: &m, count: 2)); pkt.append(mj)
            return pkt
        }
        let e = img.extent, k = min(1, side / max(e.width, e.height))
        var v = img.transformed(by: CGAffineTransform(scaleX: k, y: k))
        if log { viewCube.setValue(v, forKey: kCIInputImageKey); v = viewCube.outputImage ?? v }
        let W = Int((e.width * k).rounded(.down)), H = Int((e.height * k).rounded(.down))
        guard W > 0, H > 0 else { return nil }
        var px = [UInt8](repeating: 255, count: W * H * 4)
        px.withUnsafeMutableBytes { p in ctx.render(v, toBitmap: p.baseAddress!, rowBytes: W * 4, bounds: CGRect(x: 0, y: 0, width: W, height: H), format: .RGBA8, colorSpace: nil) }
        guard let jpg = Self.jpeg(&px, w: W, h: H, q: 0.7) else { return nil }
        let meta: [String: Any] = ["w": W, "h": H, "log": log, "lens": lens, "eb": Double(ebNow)]
        let mj = (try? JSONSerialization.data(withJSONObject: meta)) ?? Data("{}".utf8)
        var pkt = Data()
        var n = UInt32(2 + mj.count + jpg.count).bigEndian, m = UInt16(mj.count).bigEndian
        pkt.append(Data(bytes: &n, count: 4)); pkt.append(Data(bytes: &m, count: 2)); pkt.append(mj); pkt.append(jpg)
        return pkt
    }

    static func jpeg(_ px: inout [UInt8], w: Int, h: Int, q: Double) -> Data? {
        let out = NSMutableData()
        guard let prov = CGDataProvider(data: Data(px) as CFData),
              let cg = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: prov, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let dst = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dst, cg, [kCGImageDestinationLossyCompressionQuality: q] as CFDictionary)
        return CGImageDestinationFinalize(dst) ? out as Data : nil
    }

    /// snímek hledáčku na srovnání RAW (jas, bílá – RAW je z jiné session): další snímek z kamery převedený jako zdroj hledáčku
    /// (log → stejná kostka jako /__live), oříznutý jako hledáček (formát, digitální zoom), 64 px na šířku. Jen v logu (jako web viewRef)
    func viewRef(ar: Double, z: Double) -> CaptureSave.Px? {
        guard session?.isRunning == true, log else { return nil }
        let sem = DispatchSemaphore(value: 0)
        var out: CaptureSave.Px?
        vq.sync { self.refWait = { [weak self] img in _ = QCatch.run { out = self?.refPx(img, ar: ar, z: z) }; sem.signal() } }
        if sem.wait(timeout: .now() + 0.3) == .timedOut { vq.sync { self.refWait = nil }; Ladeni.log("snímek hledáčku na srovnání RAW nepřišel"); return nil }
        return out
    }
    // jen na vq (viewCube patří frontě snímků)
    private func refPx(_ img: CIImage, ar: Double, z: Double) -> CaptureSave.Px? {
        let e = img.extent
        let r = CaptureSave.cropRect(Int(e.width), Int(e.height), ar: ar, z: z, va: 0)
        let cr = CGRect(x: e.minX + r.minX, y: e.minY + (e.height - r.maxY), width: r.width, height: r.height)
        var v = img.cropped(to: cr).transformed(by: CGAffineTransform(translationX: -cr.minX, y: -cr.minY))
        viewCube.setValue(v, forKey: kCIInputImageKey); v = viewCube.outputImage ?? v // kostka před zmenšením (web průměruje už převedené hodnoty)
        let w = 64, h = max(8, Int((64 * r.height / r.width).rounded()))
        let kx = CGFloat(w) / r.width, ky = CGFloat(h) / r.height
        if let f = CIFilter(name: "CILanczosScaleTransform") { // scale = svisle, aspectRatio = vodorovně navíc
            f.setValue(v, forKey: kCIInputImageKey); f.setValue(ky, forKey: kCIInputScaleKey); f.setValue(kx / ky, forKey: kCIInputAspectRatioKey)
            v = f.outputImage ?? v.transformed(by: CGAffineTransform(scaleX: kx, y: ky))
        }
        var px = [UInt8](repeating: 255, count: w * h * 4)
        px.withUnsafeMutableBytes { p in ctx.render(v, toBitmap: p.baseAddress!, rowBytes: w * 4, bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .RGBA8, colorSpace: nil) }
        return CaptureSave.Px(w: w, h: h, d: px)
    }

    // Fotka bez RAW: další celý snímek z logu → lineární světlo → RawDevelop (bez měření: expozice = jak ji změřil iPhone, stejně jako hledáček)
    func still(done: @escaping (Swift.Result<RawCapture.Result, Error>) -> Void) {
        q.async {
            guard self.session?.isRunning == true else { return done(.failure(QError(message: "kamera neběží"))) }
            let sem = DispatchSemaphore(value: 0)
            var got: CIImage?
            self.vq.sync { self.stillWait = { img in got = img; sem.signal() } }
            if sem.wait(timeout: .now() + 2) == .timedOut { self.vq.sync { self.stillWait = nil }; return done(.failure(QError(message: "kamera neposlala snímek"))) }
            guard let src = got else { return done(.failure(QError(message: "prázdný snímek"))) }
            let log = self.log, lz = self.lensZoom
            // vyvolání mimo frontu kamery, ať hledáček běží dál
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    // ladění: snímek z kamery tak, jak přišel (16bit TIFF, kódy Apple Logu bez převodu barev)
                    let st = Ladeni.stamp()
                    if log { try? Self.dbgCtx.writeTIFFRepresentation(of: src, to: Ladeni.url("log-\(st).tiff"), format: .RGBA16, colorSpace: CGColorSpace(name: CGColorSpace.itur_2020)!) }
                    // log se převede na světlo až v RawDevelop ve float (přes CIColorCube se stíny ztrácely v 8 bitech = černé díry a barevné fleky)
                    let o = log ? try RawDevelop.develop(image: src, fixedEV: 0, logInput: true, logOut: true)
                                : try RawDevelop.develop(image: src.applyingFilter("CISRGBToneCurveToLinear"), fixedEV: 0)
                    let id = UUID().uuidString
                    try? FileManager.default.createDirectory(at: RawCapture.dir, withIntermediateDirectories: true)
                    var res = RawCapture.Result(label: log ? "LOG" : "VIDEO", lensZoom: lz, ev: o.ev)
                    Ladeni.json("log-\(st).json", ["log": log, "ev": o.ev, "lensZoom": lz, "iso": Double(self.currentISO)])
                    if log { Ladeni.toPhotos("log-\(st).tiff", as: "qamera-log-\(st)-ev\(String(format: "%.2f", Double(o.ev)))-iso\(Int(self.currentISO)).tiff") }
                    try o.jpg.write(to: RawCapture.dir.appendingPathComponent(id + ".jpg")); res.files["jpg"] = id + ".jpg"
                    if let hl = o.hl { try hl.write(to: RawCapture.dir.appendingPathComponent(id + "-hl.png")); res.files["hl"] = id + "-hl.png" }
                    if let lg = o.log { try lg.write(to: RawCapture.dir.appendingPathComponent(id + "-l.heic")); res.files["log"] = id + "-l.heic" }
                    Ladeni.log("fotka z logu ev=\(String(format: "%.2f", Double(o.ev))) iso=\(Int(self.currentISO)) jpg=\(o.jpg.count / 1024) kB")
                    done(.success(res))
                } catch { Ladeni.log("fotka z logu CHYBA: \(error.localizedDescription)"); done(.failure(error)) }
            }
        }
    }
}

// MARK: boční tlačítko (iOS 18+): přejetí = film, ve výběru ovládání i EV
@available(iOS 18.0, *)
extension CameraEngine: AVCaptureSessionControlsDelegate {
    fileprivate static let evStops: [Float] = (-9...9).map { Float($0) / 3 }
    func addControls(_ s: AVCaptureSession) {
        guard s.supportsControls else { return }
        for c in s.controls { s.removeControl(c) }
        s.setControlsDelegate(self, queue: .main)
        var objs: [AnyObject] = []
        if !ctlFilms.isEmpty {
            let p = AVCaptureIndexPicker("Film", symbolName: "film", localizedIndexTitles: ctlFilms)
            p.selectedIndex = min(max(0, ctlFilm), ctlFilms.count - 1)
            p.setActionQueue(.main) { [weak self] i in
                guard let self, i != self.ctlFilm else { return }
                self.ctlFilm = i; self.onCtl?("film", i)
            }
            if s.canAddControl(p) { s.addControl(p); objs.append(p) }
        }
        if let d = s.inputs.compactMap({ ($0 as? AVCaptureDeviceInput)?.device }).first, d.isLockingFocusWithCustomLensPositionSupported {
            // 0 = AF, 1…100 = poloha čočky od nejbližší po dálku
            let f = AVCaptureSlider("Ostření", symbolName: "scope", in: 0...100, step: 1)
            f.prominentValues = [0]
            f.value = manFocus.map { 1 + $0 * 99 } ?? 0
            f.setActionQueue(.main) { [weak self] v in
                guard let self else { return }
                let p: Float? = v < 0.5 ? nil : (v - 1) / 99
                guard p != self.manFocus else { return }
                self.manFocus = p; self.peakUntil = CACurrentMediaTime() + 1.5
                self.q.async { self.applyFocus() }
                self.onCtl?("focus", Int(v.rounded()))
            }
            if s.canAddControl(f) { s.addControl(f); objs.append(f) }
        }
        if ctlLenses.count > 1 {
            let l = AVCaptureIndexPicker("Objektiv", symbolName: "camera.aperture", localizedIndexTitles: ctlLenses)
            l.selectedIndex = min(max(0, ctlLens), ctlLenses.count - 1)
            l.setActionQueue(.main) { [weak self] i in
                guard let self, i != self.ctlLens else { return }
                self.ctlLens = i; self.onCtl?("lens", i)
            }
            if s.canAddControl(l) { s.addControl(l); objs.append(l) }
        }
        let e = AVCaptureSlider("EV", symbolName: "plusminus.circle", values: Self.evStops)
        e.value = Float((ctlEv * 3).rounded() / 3)
        e.setActionQueue(.main) { [weak self] v in
            guard let self, abs(Double(v) - self.ctlEv) > 0.01 else { return }
            self.ctlEv = Double(v); self.onCtl?("ev", Double(v))
        }
        if s.canAddControl(e) { s.addControl(e); objs.append(e) }
        // ruční ISO a čas (třetiny clony), první položka AUTO
        if let d = s.inputs.compactMap({ ($0 as? AVCaptureDeviceInput)?.device }).first, d.isExposureModeSupported(.custom) {
            let f = d.activeFormat
            isoTitles = Self.isoStops.filter { $0 >= f.minISO && $0 <= f.maxISO }
            let maxDur = min(f.maxExposureDuration.seconds, 1.0 / 30)
            durTitles = Self.durStops.filter { $0 >= f.minExposureDuration.seconds && $0 <= maxDur + 1e-6 }
            let ip = AVCaptureIndexPicker("ISO", symbolName: "camera.metering.matrix", localizedIndexTitles: ["AUTO"] + isoTitles.map { String(Int($0)) })
            if let m = manIso, let i = isoTitles.firstIndex(where: { abs($0 - m) < 1 }) { ip.selectedIndex = i + 1 }
            ip.setActionQueue(.main) { [weak self] i in
                guard let self else { return }
                let v: Float? = i == 0 ? nil : self.isoTitles[i - 1]
                guard v != self.manIso else { return }
                self.manIso = v; self.q.async { self.applyExposure() }
                self.onCtl?("iso", Int(v ?? 0))
            }
            if s.canAddControl(ip) { s.addControl(ip); objs.append(ip) }
            let tp = AVCaptureIndexPicker("Čas", symbolName: "timer", localizedIndexTitles: ["AUTO"] + durTitles.map { Self.durLabel($0) })
            if let m = manDur, let i = durTitles.firstIndex(where: { abs($0 / m - 1) < 0.02 }) { tp.selectedIndex = i + 1 }
            tp.setActionQueue(.main) { [weak self] i in
                guard let self else { return }
                let v: Double? = i == 0 ? nil : self.durTitles[i - 1]
                guard v != self.manDur else { return }
                self.manDur = v; self.q.async { self.applyExposure() }
                self.onCtl?("dur", v ?? 0)
            }
            if s.canAddControl(tp) { s.addControl(tp); objs.append(tp) }
        }
        let st = AVCaptureSlider("Síla filmu", symbolName: "circle.lefthalf.filled", in: 0...100, step: 5)
        st.value = Float(ctlStr)
        st.setActionQueue(.main) { [weak self] v in
            guard let self, abs(Double(v) - self.ctlStr) > 0.5 else { return }
            self.ctlStr = Double(v); self.onCtl?("str", Double(v))
        }
        if s.canAddControl(st) { s.addControl(st); objs.append(st) }
        ctlObjs = objs
        Ladeni.log("boční tlačítko: \(objs.count) ovládání (max \(s.maxControlsCount))")
    }
    fileprivate static let isoStops: [Float] = [25, 32, 40, 50, 64, 80, 100, 125, 160, 200, 250, 320, 400, 500, 640, 800, 1000, 1250, 1600, 2000, 2500, 3200, 4000, 5000, 6400, 8000, 10000, 12800]
    fileprivate static let durStops: [Double] = [8000, 6400, 5000, 4000, 3200, 2500, 2000, 1600, 1250, 1000, 800, 640, 500, 400, 320, 250, 200, 160, 125, 100, 80, 60, 50, 40, 30].map { 1 / $0 }
    func syncCtl() {
        for o in ctlObjs {
            if let p = o as? AVCaptureIndexPicker, p.localizedTitle == "Film", ctlFilm >= 0, ctlFilm < p.localizedIndexTitles.count, p.selectedIndex != ctlFilm { p.selectedIndex = ctlFilm }
            if let p = o as? AVCaptureIndexPicker, p.localizedTitle == "Objektiv", ctlLens >= 0, ctlLens < p.localizedIndexTitles.count, p.selectedIndex != ctlLens { p.selectedIndex = ctlLens }
            if let e = o as? AVCaptureSlider, e.localizedTitle == "EV", abs(Double(e.value) - ctlEv) > 0.01 { e.value = Float(ctlEv) }
            if let e = o as? AVCaptureSlider, e.localizedTitle == "Síla filmu", abs(Double(e.value) - ctlStr) > 0.5 { e.value = Float(ctlStr) }
            if let e = o as? AVCaptureSlider, e.localizedTitle == "Ostření" { let v = manFocus.map { 1 + $0 * 99 } ?? 0; if abs(e.value - v) > 0.5 { e.value = v } }
        }
    }
    func sessionControlsDidBecomeActive(_ session: AVCaptureSession) { ctlActive = true }
    func sessionControlsWillEnterFullscreenAppearance(_ session: AVCaptureSession) {}
    func sessionControlsWillExitFullscreenAppearance(_ session: AVCaptureSession) {}
    func sessionControlsDidBecomeInactive(_ session: AVCaptureSession) { ctlActive = false; peakUntil = CACurrentMediaTime() + 0.6 }
}
