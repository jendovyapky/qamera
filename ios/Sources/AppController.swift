import AVKit
import CoreMotion
import ImageIO
import SwiftUI
import UIKit

/* Kontroler appky (od 0.18.133 bez webu – WKWebView, LocalServer a přibalená webová Qamera jsou pryč):
   Metal hledáček, dotyky v hledáčku (NativeTouch), nativní foťák (NcView nad tím), NativeApp = stav a rozhodování.
   Tady zůstává jen to, co potřebuje UIKit: intro, O appce, natočení telefonu, spoušť z tlačítek, popředí / pozadí
   a natáčení / nové vyvolání klipu (ClipCapture, CameraEngine.record, ClipDevelop) s výsledkem do NativeApp (clipSink). */
struct AppView: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> AppController {
        if AppController.made { Ladeni.log("scéna znovu – stejný kontroler") }
        AppController.made = true
        return AppController.shared
    }
    func updateUIViewController(_ vc: AppController, context: Context) {}
}

final class AppController: UIViewController {
    static let shared = AppController()
    static var made = false
    private let clip = ClipCapture()
    private var vol: VolumeShutter?
    // natočení telefonu (UI je jen na výšku): kolik stupňů po směru hodin otočit snímek, aby byl rovně; jen když je otevřený foťák
    private let motion = CMMotionManager()
    private var orient = 0
    private var gx = 0.0, gy = -1.0
    private let nc = NcModel()
    private var ncHost: NcHost?
    private var napp: NativeApp?
    private var intro: IntroModel?
    private var introHC: UIViewController?
    private var introAsked = false
    var clipSink: ((String, Int, Any?) -> Void)?   // průběh a výsledek klipu do NativeApp

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
    override var prefersHomeIndicatorAutoHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.047, green: 0.043, blue: 0.039, alpha: 1)
        let gs = GalleryStore.summary()
        Ladeni.log("start appky \(UIDevice.current.systemName) \(UIDevice.current.systemVersion) · \(Self.iosVer), galerie: \(gs.n) záznamů, \(gs.bytes / 1_000_000) MB")
        let mv = MetalViewfinder(frame: .zero)
        view.addSubview(mv)
        let touch = NativeTouch(frame: view.bounds)
        touch.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(touch)
        setupCameraUI()
        let app = NativeApp(ctl: self, nc: nc, mvf: mv, touch: touch)
        napp = app
        // boční tlačítko Ovládání fotoaparátu a tlačítka hlasitosti = spoušť
        if #available(iOS 17.2, *) {
            let shutter = AVCaptureEventInteraction { [weak app] event in if event.phase == .ended { app?.hwShutter() } }
            view.addInteraction(shutter)
        }
        vol = VolumeShutter(host: view) { [weak app] in app?.hwShutter() }
        NotificationCenter.default.addObserver(self, selector: #selector(background), name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(foreground), name: UIApplication.willEnterForegroundNotification, object: nil)
        app.start()
    }
    override func viewDidLayoutSubviews() { super.viewDidLayoutSubviews(); napp?.layout() }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if introAsked { return }
        introAsked = true
        if let n = SimShots.name { // simulátor v CI: bez intra rovnou obrazovka
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in self?.napp?.simShot(n) }
            return
        }
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        let low = (QStore.shared.get("lowmo") as? Bool) ?? false
        if UserDefaults.standard.string(forKey: "introBuild") != build {
            UserDefaults.standard.set(build, forKey: "introBuild")
            if !low { showIntro(); return } // novinky až po intru
        }
        showNews()
    }

    /// ovládání foťáku (SwiftUI) nad hledáčkem
    private func setupCameraUI() {
        let host = NcHost(frame: view.bounds)
        host.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.model = nc
        host.isHidden = true
        host.alpha = 0
        let hc = UIHostingController(rootView: NcView(m: nc))
        hc.view.backgroundColor = .clear
        hc.view.frame = host.bounds
        hc.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        if #available(iOS 16.4, *) { hc.safeAreaRegions = [] }
        addChild(hc)
        host.addSubview(hc.view)
        hc.didMove(toParent: self)
        view.addSubview(host)
        ncHost = host
        nc.onVis = { [weak host] v in
            guard let host else { return }
            if v { host.isHidden = false; UIView.animate(withDuration: 0.12) { host.alpha = 1 } } else { host.alpha = 0; host.isHidden = true }
        }
    }

    /// intro objektivu s maskotem (NativeIntro) přes celé okno; appka se pod ním na konci vynoří (zvětšení 1,09 → 1)
    private func showIntro() {
        guard intro == nil, let win = view.window else { return }
        let m = IntroModel()
        m.ready = true
        intro = m
        let hc = UIHostingController(rootView: IntroView(m: m))
        hc.view.backgroundColor = .clear
        hc.view.frame = win.bounds
        hc.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        hc.overrideUserInterfaceStyle = .dark
        win.addSubview(hc.view)
        introHC = hc
        m.onReveal = { [weak self] in self?.view.layer.sublayerTransform = CATransform3DMakeScale(1.09, 1.09, 1) }
        m.onProgress = { [weak self] ak in let k = 1.09 - 0.09 * ak; self?.view.layer.sublayerTransform = CATransform3DMakeScale(k, k, 1) }
        m.onDone = { [weak self] in
            guard let self else { return }
            self.view.layer.sublayerTransform = CATransform3DIdentity
            self.introHC?.view.removeFromSuperview()
            self.introHC = nil
            self.intro = nil
            self.showNews()
        }
        Ladeni.log("intro")
    }

    /// Co je nového (AppNews) – jednou po aktualizaci
    func showNews(force: Bool = false) {
        guard let n = AppNews.pending(force: force) else { return }
        let (v, items) = n
        weak var wk: UIViewController?
        let hc = UIHostingController(rootView: NewsView(version: v, items: items) { wk?.dismiss(animated: false) })
        hc.view.backgroundColor = .clear
        hc.modalPresentationStyle = .overFullScreen
        hc.overrideUserInterfaceStyle = .dark
        wk = hc
        topVC().present(hc, animated: false)
    }
    private func showAbout() {
        weak var wk: UIViewController?
        let v = AboutView(close: { wk?.dismiss(animated: true) },
                          replay: { [weak self] in wk?.dismiss(animated: true) { self?.showIntro() } },
                          setLow: { _ in })
        let hc = UIHostingController(rootView: v)
        hc.modalPresentationStyle = .fullScreen
        hc.modalTransitionStyle = .crossDissolve
        hc.overrideUserInterfaceStyle = .dark
        wk = hc
        topVC().present(hc, animated: true)
    }

    private func motionOn(_ on: Bool) {
        if !on { if motion.isAccelerometerActive { motion.stopAccelerometerUpdates() }; return }
        guard motion.isAccelerometerAvailable, !motion.isAccelerometerActive else { return }
        motion.accelerometerUpdateInterval = 0.1
        motion.startAccelerometerUpdates(to: .main) { [weak self] d, _ in
            guard let self, let a = d?.acceleration else { return }
            // vektor tíže v souřadnicích telefonu (na výšku rovně y = −1); hystereze 0,72, naplocho se nemění
            self.gx = self.gx * 0.6 + a.x * 0.4; self.gy = self.gy * 0.6 + a.y * 0.4
            var o = self.orient
            if abs(self.gx) > 0.72, abs(self.gx) > abs(self.gy) { o = self.gx < 0 ? 270 : 90 }
            else if abs(self.gy) > 0.72, abs(self.gy) > abs(self.gx) { o = self.gy < 0 ? 0 : 180 }
            if o != self.orient { self.orient = o; CameraEngine.orient = o; self.napp?.push() }
        }
    }

    @objc private func foreground() {
        Ladeni.log("návrat do popředí")
        vol?.resume()
        napp?.foreground()
    }

    @objc private func background() {
        Ladeni.log("do pozadí, kamera běžela=\(CameraEngine.shared.isOn)")
        CameraEngine.markOk()
        vol?.pause()
        motionOn(false)
        var bg = UIBackgroundTaskIdentifier.invalid
        bg = UIApplication.shared.beginBackgroundTask(withName: "klip") { UIApplication.shared.endBackgroundTask(bg); bg = .invalid } // čas na dopsání natáčeného klipu
        if CameraEngine.shared.isOn { CameraEngine.shared.stop() }
        napp?.background()
        DispatchQueue.main.asyncAfter(deadline: .now() + 25) { if bg != .invalid { UIApplication.shared.endBackgroundTask(bg); bg = .invalid } }
    }

    // MARK: pro NativeApp

    func topController() -> UIViewController { topVC() }
    func presentAbout() { showAbout() }
    func volRecord(_ on: Bool, _ then: @escaping () -> Void) { if let vol { vol.setRecord(on, done: then) } else { then() } }
    func volCam(_ on: Bool) { vol?.set(on); motionOn(on) }
    private func topVC() -> UIViewController { var t: UIViewController = self; while let p = t.presentedViewController, !p.isBeingDismissed { t = p }; return t }

    static let iosVer = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?") + " (" + (Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?") + ")"

    /// klíčová slova (film) do fotky pro Fotky: IPTC Keywords + Caption, bez nové komprese
    static func tagged(_ d: Data, kw: [String], date: Date? = nil) -> Data {
        guard !kw.isEmpty, let src = CGImageSourceCreateWithData(d as CFData, nil), let type = CGImageSourceGetType(src) else { return d }
        let out = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(out, type, 1, nil) else { return d }
        let md = CGImageMetadataCreateMutable()
        _ = CGImageMetadataSetValueMatchingImageProperty(md, kCGImagePropertyIPTCDictionary, kCGImagePropertyIPTCKeywords, kw as CFArray)
        _ = CGImageMetadataSetValueMatchingImageProperty(md, kCGImagePropertyIPTCDictionary, kCGImagePropertyIPTCCaptionAbstract, kw.joined(separator: " · ") as CFString)
        if let date, date.timeIntervalSince1970 > 1 {
            let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy:MM:dd HH:mm:ss"
            let s = f.string(from: date) as CFString
            _ = CGImageMetadataSetValueMatchingImageProperty(md, kCGImagePropertyExifDictionary, kCGImagePropertyExifDateTimeOriginal, s)
            _ = CGImageMetadataSetValueMatchingImageProperty(md, kCGImagePropertyExifDictionary, kCGImagePropertyExifDateTimeDigitized, s)
        }
        let opts: [CFString: Any] = [kCGImageDestinationMetadata: md, kCGImageDestinationMergeMetadata: true]
        guard CGImageDestinationCopyImageSource(dst, src, opts as CFDictionary, nil) else { Ladeni.log("klíčová slova do fotky nešla"); return d }
        return out as Data
    }

    // MARK: klip (natočení ze session kamery appky, záložní vlastní session, nové vyvolání z originálu)

    /// parametry klipu a hodnoty filmového shaderu ze Swiftu (ClipParams) podle receptu `np`
    static func clipFill(_ m: [String: Any]) -> [String: Any] {
        guard let np = m["np"] as? [String: Any], let P = np["P"] as? [String: Any] else { return m }
        var o = m
        let iso = FilmParams.num(np["iso"]) ?? 0, apl = FilmParams.num(np["apl"]) ?? 0
        for (k, v) in ClipParams.params(P, iso: iso, apl: apl) where o[k] == nil { o[k] = v }
        if (np["uni"] as? Bool) == true, o["uni"] == nil {
            if let u = ClipParams.uni(P, iso: iso) { o["uni"] = u } else { Ladeni.log("klip: hodnoty shaderu ve Swiftu neumí \(P["film"] ?? "?") → záloha") }
        }
        Ladeni.log("klip: parametry \(o["film"] ?? "?") síla \(o["str"] ?? 0) zrno \(o["grain"] ?? 0) shader \(o["uni"] != nil)")
        return o
    }

    func handle(_ m0: [String: Any]) {
        let kind = m0["kind"] as? String ?? ""
        if kind == "clipStop" { CameraEngine.shared.stopRecording(); clip.stopRecording(); return }
        guard kind == "clip" else { Ladeni.log("neznámý požadavek \(kind)"); return }
        let m = Self.clipFill(m0)
        Ladeni.log("klip \((m["src"] as? String).map { "znovu z originálu " + $0.prefix(8) } ?? "natáčení")")
        let id = m["id"] as? Int ?? 0
        var o = ClipCapture.Opts()
        o.seconds = min(60, max(1, (m["sec"] as? Double) ?? 5))
        o.zoom = (m["zoom"] as? Double) ?? 1
        o.ultra = (m["ultra"] as? Bool) ?? false
        o.tele = (m["tele"] as? Bool) ?? false
        o.film = (m["film"] as? String) ?? "NONE"
        o.str = (m["str"] as? Double) ?? 1
        o.grain = (m["grain"] as? Double) ?? 0.5
        o.hal = (m["hal"] as? Double) ?? 0.5
        o.apl = (m["apl"] as? Double) ?? 0.5
        o.vig = (m["vig"] as? Double) ?? 0
        o.ev = (m["ev"] as? Double) ?? 0
        o.con = (m["con"] as? Double) ?? 0
        o.sat = (m["sat"] as? Double) ?? 0
        o.gn = (m["gn"] as? Double) ?? 4250
        o.bloom = (m["bloom"] as? Double) ?? 0
        o.glow = (m["glow"] as? Double) ?? 0
        o.rot = (m["rot"] as? Int) ?? 0
        o.shader = m["uni"] as? [String: Any] // hodnoty filmového shaderu fotky (klip = stejný výpočet jako fotka)
        o.note = m0
        let opts = o
        let recording: () -> Void = { [weak self] in DispatchQueue.main.async { self?.clipSink?("rec", id, nil) } }
        let progress: (Double) -> Void = { [weak self] p in DispatchQueue.main.async { self?.clipSink?("prog", id, p) } }
        let saveSpec = m["save"] as? [String: Any]
        let finish: (Swift.Result<ClipCapture.Result, Error>, Bool) -> Void = { [weak self] result, same in
            var saved: [String: Any]? = nil
            if case .success(let r) = result, let sv = saveSpec, r.fail.isEmpty, !r.mp4.isEmpty {
                do { saved = try CaptureSave.saveClip(r, sv); ClipPend.clear(r.src) } catch { Ladeni.log("klip do galerie CHYBA: \(error.localizedDescription)") }
            }
            DispatchQueue.main.async {
                switch result {
                case .success(let r):
                    var o: [String: Any] = ["log": r.log, "lensZoom": r.lensZoom, "same": same]
                    if let saved { o["saved"] = saved }
                    if !r.fail.isEmpty { o["fail"] = r.fail }
                    if r.keepErr { o["keepErr"] = true }
                    if r.tmp { o["tmp"] = true }
                    if !r.src.isEmpty { o["src"] = r.src }
                    if saved == nil, r.fail.isEmpty { o["fail"] = "klip se nepodařilo uložit do galerie" } // originál zůstává → fronta nevyvolaných
                    if saved == nil { for f in [r.mp4, r.jpg, r.sjpg] where !f.isEmpty { try? FileManager.default.removeItem(at: RawCapture.dir.appendingPathComponent(f)) } }
                    self?.clipSink?("ok", id, o)
                case .failure(let e):
                    Ladeni.log("CHYBA klip: \(e.localizedDescription)")
                    self?.clipSink?("fail", id, e.localizedDescription)
                }
            }
        }
        // změna filmu u hotového klipu / nevyvolaný klip: znovu vyvolat uložený originál (kamera se nepoužije)
        if let cid = m["src"] as? String {
            let srcURL = ClipStore.url(cid), isLog = (m["log"] as? Bool) ?? true
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    guard FileManager.default.fileExists(atPath: srcURL.path) else { throw QError(message: "originál klipu už v telefonu není") }
                    try? FileManager.default.createDirectory(at: RawCapture.dir, withIntermediateDirectories: true)
                    var res = ClipCapture.Result()
                    res.log = isLog
                    res.src = cid
                    let rid = UUID().uuidString
                    try ClipDevelop.process(src: srcURL, dst: RawCapture.dir.appendingPathComponent(rid + ".mp4"), thumb: RawCapture.dir.appendingPathComponent(rid + ".jpg"),
                                            log: isLog, film: opts.film, rot: opts.rot, str: opts.str, grain: opts.grain, hal: opts.hal, vig: opts.vig, apl: opts.apl, ev: opts.ev, con: opts.con, sat: opts.sat, gn: opts.gn, bloom: opts.bloom, glow: opts.glow, webLut: nil, shader: opts.shader, progress: progress)
                    res.mp4 = rid + ".mp4"; res.jpg = rid + ".jpg"
                    finish(.success(res), true)
                } catch { finish(.failure(error), true) }
            }
            return
        }
        // záloha: kamera appky se zastaví a klip si otevře vlastní session (hledáček po dobu klipu stojí)
        let old: () -> Void = { [weak self] in
            CameraEngine.shared.stop()
            self?.clip.capture(opts, recording: recording, progress: progress) { r in finish(r, false) }
        }
        // kamera appky běží: klip ze stejné session, hledáček jede dál
        guard (m["same"] as? Bool) == true, CameraEngine.shared.isOn else { old(); return }
        final class Began { var kid: String?; var on = false }
        let bg = Began()
        CameraEngine.shared.record(seconds: opts.seconds, uhd: (m["uhd"] as? Bool) ?? false,
                                   began: { u, log in let k = u.deletingPathExtension().lastPathComponent; bg.kid = k; ClipPend.note(k, opts.note, log: log) },
                                   started: { bg.on = true; recording() }) { rr in
            switch rr {
            case .failure(let e):
                if let k = bg.kid { ClipStore.remove(k) }
                // záloha jen když se vůbec nezačalo natáčet – jinak by se po chybě samo spustilo druhé natáčení
                if bg.on { finish(.failure(e), true) } else { DispatchQueue.main.async { old() } }
            case .success(let v):
                let (url, log, lz) = v
                DispatchQueue.global(qos: .userInitiated).async {
                    var res = ClipCapture.Result()
                    res.log = log
                    res.lensZoom = lz
                    let cid = UUID().uuidString
                    let sj = RawCapture.dir.appendingPathComponent(cid + "-s.jpg")
                    // originál nejdřív do úložiště: když vyvolání selže, natočený záběr zůstane a vyvolá se znovu (fronta v NativeApp)
                    let kid = ClipStore.keep(url), su = kid.map { ClipStore.url($0) } ?? url
                    if let kid { ClipPend.note(kid, opts.note, log: log) }
                    do {
                        try ClipDevelop.process(src: su, dst: RawCapture.dir.appendingPathComponent(cid + ".mp4"), thumb: RawCapture.dir.appendingPathComponent(cid + ".jpg"),
                                                log: log, film: opts.film, rot: opts.rot, str: opts.str, grain: opts.grain, hal: opts.hal, vig: opts.vig, apl: opts.apl, ev: opts.ev, con: opts.con, sat: opts.sat, gn: opts.gn, bloom: opts.bloom, glow: opts.glow, srcThumb: sj, webLut: nil, shader: opts.shader, progress: progress)
                    } catch {
                        guard let kid = kid ?? ClipStore.keep(url) else {
                            Ladeni.log("klip: vyvolání i uložení originálu selhaly, zůstává v tmp: \(error.localizedDescription)")
                            res.fail = error.localizedDescription; res.tmp = true; finish(.success(res), true); return
                        }
                        Ladeni.log("klip: vyvolání selhalo, originál zůstává \(kid.prefix(8)): \(error.localizedDescription)")
                        res.src = kid; res.fail = error.localizedDescription; finish(.success(res), true); return
                    }
                    if let kid { res.src = kid; if FileManager.default.fileExists(atPath: sj.path) { res.sjpg = cid + "-s.jpg" } } else { res.keepErr = true; try? FileManager.default.removeItem(at: url) }
                    res.mp4 = cid + ".mp4"; res.jpg = cid + ".jpg"
                    finish(.success(res), true)
                }
            }
        }
    }
}
