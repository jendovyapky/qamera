import AVKit
import CoreMotion
import ImageIO
import Photos
import SwiftUI
import UIKit
import WebKit

// Webová Qamera zabalená v appce (soubory z balíčku přes LocalServer, bez internetu a bez jendovyapky.eu).
// Most JS → Swift: navigator.share (soubory → nabídka sdílení / Uložit do Fotek), navigator.vibrate (haptika).
struct WebAppView: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> WebAppController {
        if WebAppController.made { Ladeni.log("scéna znovu – stejný kontroler") }
        WebAppController.made = true
        return WebAppController.shared
    }
    func updateUIViewController(_ vc: WebAppController, context: Context) {}
}

final class WebAppController: UIViewController, WKUIDelegate, WKNavigationDelegate, WKScriptMessageHandler {
    static let shared = WebAppController()
    static var made = false
    private var picker: ImportPicker?
    private var web: WKWebView!
    private var server: LocalServer?
    private let thump = UIImpactFeedbackGenerator(style: .light)
    private let raw = RawCapture()
    private let clip = ClipCapture()
    private var vol: VolumeShutter?
    private var camWasOn = false
    // natočení telefonu (UI je jen na výšku): kolik stupňů po směru hodin otočit snímek, aby byl rovně; jen když je otevřený foťák
    private let motion = CMMotionManager()
    private var orient = 0
    private var camScreen = false
    private var gx = 0.0, gy = -1.0
    private var mvf: MetalViewfinder?   // hledáček v Metalu pod průhledným webem
    private let nc = NcModel()          // nativní ovládání foťáku nad webem
    private var ncHost: NcHost?
    private var intro: IntroModel?          // nativní intro nad vším (krok 6)
    private var introHC: UIViewController?
    private var newsPending: [String: Any]?
    private var introAsked = false

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
    override var prefersHomeIndicatorAutoHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.047, green: 0.043, blue: 0.039, alpha: 1)
        if Self.nativeOnly { nativeLoad(); return }

        if let webRoot = Bundle.main.resourceURL?.appendingPathComponent("Web") {
            let s = LocalServer(root: webRoot)
            s.start()
            server = s
            let gs = GalleryStore.summary(); Ladeni.log("start appky \(UIDevice.current.systemName) \(UIDevice.current.systemVersion), galerie v appce: \(gs.n) záznamů, \(gs.bytes / 1_000_000) MB")
            // vlastní kamera appky: snímky hledáčku jdou rovnou do /__live
            let cam = CameraEngine.shared
            cam.onFrame = { [weak s] d in s?.pushFrame(d) }
            cam.canSend = { [weak s] in s?.liveReady ?? false }
        }

        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.websiteDataStore = .default()
        let ucc = WKUserContentController()
        ucc.add(self, name: "qamera")
        ucc.addUserScript(WKUserScript(source: "window.__qLens = " + RawCapture.lensJSON() + ";", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        if CameraEngine.crashedBefore() {
            ucc.addUserScript(WKUserScript(source: "window.__qNcamOff = true;", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        ucc.addUserScript(WKUserScript(source: Self.bridgeJS, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        cfg.userContentController = ucc

        web = WKWebView(frame: view.bounds, configuration: cfg)
        web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        web.isOpaque = false
        web.backgroundColor = .clear   // pod webem je hledáček v Metalu (stránka ve foťáku průhledná jen v místě #vf)
        web.scrollView.backgroundColor = .clear
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.scrollView.bounces = false
        web.allowsLinkPreview = false
        web.uiDelegate = self
        web.navigationDelegate = self
        #if DEBUG
        web.isInspectable = true
        #endif
        view.addSubview(web)
        let mv = MetalViewfinder(frame: .zero)
        view.insertSubview(mv, belowSubview: web)
        mv.onState = { [weak self] ok, msg in self?.js("window.__qMvf && window.__qMvf(\(ok), \(Self.jsStr(msg ?? "")))") }
        mvf = mv
        setupNativeCamera()

        // Boční tlačítko Ovládání fotoaparátu a tlačítka hlasitosti = spoušť (iOS je pošle, jen když běží kamera)
        if #available(iOS 17.2, *) {
            let shutter = AVCaptureEventInteraction { [weak self] event in
                if event.phase == .ended { self?.js("window.__qShutter && window.__qShutter()") }
            }
            view.addInteraction(shutter)
        }

        // Tlačítka hlasitosti = spoušť i s kamerou ve WebKitu (boční Ovládání fotoaparátu jen s vlastní kamerou appky)
        vol = VolumeShutter(host: view) { [weak self] in self?.js("window.__qShutter && window.__qShutter()") }
        NotificationCenter.default.addObserver(self, selector: #selector(background),
                                               name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(foreground),
                                               name: UIApplication.willEnterForegroundNotification, object: nil)
        // Server se rozjede za pár ms; načtení se při chybě zopakuje (didFail)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self.load() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if introAsked { return }
        introAsked = true
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        let low = (QStore.shared.get("lowmo") as? Bool) ?? false
        if UserDefaults.standard.string(forKey: "introBuild") != build {
            UserDefaults.standard.set(build, forKey: "introBuild")
            if !low { showIntro(webReady: Self.nativeOnly) }
        }
    }

    /// intro objektivu s maskotem (NativeIntro) přes celé okno; appka se pod ním na konci vynoří (zvětšení 1,09 → 1)
    private func showIntro(webReady: Bool) {
        guard intro == nil, let win = view.window else { return }
        let m = IntroModel()
        m.ready = webReady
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
            if let n = self.newsPending { self.newsPending = nil; self.showNews(n) }
        }
        Ladeni.log("intro (nativní)")
    }

    private func showNews(_ m: [String: Any]) {
        let items = (m["items"] as? [String]) ?? []
        if items.isEmpty { return }
        weak var wk: UIViewController?
        let hc = UIHostingController(rootView: NewsView(version: (m["v"] as? String) ?? "", items: items) { wk?.dismiss(animated: false) })
        hc.view.backgroundColor = .clear
        hc.modalPresentationStyle = .overFullScreen
        hc.overrideUserInterfaceStyle = .dark
        wk = hc
        topVC().present(hc, animated: false)
    }

    private func showAbout() {
        weak var wk: UIViewController?
        let v = AboutView(close: { wk?.dismiss(animated: true) },
                          replay: { [weak self] in wk?.dismiss(animated: true) { self?.showIntro(webReady: true) } },
                          setLow: { [weak self] on in self?.js("window.__qNc && __qNc('sset', 'lowmo', \(on))") })
        let hc = UIHostingController(rootView: v)
        hc.modalPresentationStyle = .fullScreen
        hc.modalTransitionStyle = .crossDissolve
        hc.overrideUserInterfaceStyle = .dark
        wk = hc
        topVC().present(hc, animated: true)
    }

    private func load() {
        web.load(URLRequest(url: LocalServer.baseURL.appendingPathComponent("docs/preview/")))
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
            if o != self.orient { self.orient = o; CameraEngine.orient = o; self.napp?.push(); self.js("window.__qOrient && window.__qOrient(\(o))") }
        }
    }

    @objc private func foreground() {
        Ladeni.log("návrat do popředí")
        if let napp { vol?.resume(); napp.foreground(); return }
        motionOn(camScreen)
        server?.restart()
        camWasOn = false
        js("window.__qCamResume && window.__qCamResume()")
        vol?.resume()
    }

    @objc private func background() {
        Ladeni.log("do pozadí, kamera běžela=\(CameraEngine.shared.isOn)")
        CameraEngine.markOk()
        vol?.pause()
        motionOn(false)
        if CameraEngine.shared.isOn { CameraEngine.shared.stop(); camWasOn = true }
        napp?.background()
        server?.liveClose()
    }

    // Kamera ve webu: povolit bez dalšího dotazu (systémový dotaz na kameru iOS ukáže sám)
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(origin.host == "127.0.0.1" ? .grant : .deny)
    }

    // Odkazy ven (O appce, licence) do Safari
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let url = action.request.url, let host = url.host, host != "127.0.0.1",
           url.scheme == "http" || url.scheme == "https", action.targetFrame?.isMainFrame ?? true,
           action.navigationType == .linkActivated || action.targetFrame == nil {
            UIApplication.shared.open(url)
            return decisionHandler(.cancel)
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url { UIApplication.shared.open(url) }
        return nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        server?.ensureRunning()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.load() }
    }

    // Webový obsah spadl (paměť) → načíst znovu
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        Ladeni.log("WEB SPADL (webový obsah ukončen – nejspíš paměť), načítám znovu")
        server?.ensureRunning()
        load()
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        present(a, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Zrušit", style: .cancel) { _ in completionHandler(false) })
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        present(a, animated: true)
    }

    // Zprávy z JS
    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let m0 = message.body as? [String: Any] else { return }
        handle(m0)
    }
    /// zpráva mostu (z webu, nebo bez webu z NativeApp)
    func handle(_ m0: [String: Any]) {
        guard let kind = m0["kind"] as? String else { return }
        let m = kind == "clip" ? Self.clipFill(m0) : m0
        if kind == "log" { Ladeni.log("web: " + ((m["t"] as? String) ?? "")); return }
        if kind != "vibrate", kind != "ncui", kind != "store", !(kind == "ncam" && ["ctl", "zoom", "focus", "focusBy", "vf", "uni", "look", "cst"].contains((m["op"] as? String) ?? "")) {
            let skip: Set<String> = ["kind", "op", "films", "files", "data", "datas", "items", "lut", "ids"]
            let args: [String] = m.filter { !skip.contains($0.key) }.map { $0.key + "=" + String(describing: $0.value) }.sorted()
            Ladeni.log("most " + kind + " " + ((m["op"] as? String) ?? "") + " " + String(args.joined(separator: " ").prefix(300)))
        }
        switch kind {
        case "vibrate":
            thump.impactOccurred(intensity: min(1, max(0.3, CGFloat((m["ms"] as? Double) ?? 6) / 20)))
        case "share":
            share(m)
        case "pick":
            let id = m["id"] as? Int ?? 0
            let ip = ImportPicker()
            picker = ip
            ip.native = (m["ns"] as? Bool) ?? false
            var total = 0
            ip.onStart = { [weak self] n in DispatchQueue.main.async { total = n; self?.gal?.say("Import 0 / \(n)…", 60); self?.js("window.__qPick && window.__qPick(\(id), 'start', \(n))") } }
            ip.onItem = { [weak self] it in
                let json = (try? JSONSerialization.data(withJSONObject: it)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                DispatchQueue.main.async { self?.js("window.__qPick && window.__qPick(\(id), 'item', \(json))") }
            }
            ip.onPhase = { [weak self] i, st, f in
                DispatchQueue.main.async {
                    self?.gal?.say("Import \(i + 1) / \(max(total, i + 1)) · \(st.replacingOccurrences(of: "…", with: ""))…", 60) // nad nativní galerií
                    self?.js("window.__qPick && window.__qPick(\(id), 'phase', {i: \(i), st: \(Self.jsStr(st)), p: \(f)})")
                }
            }
            ip.onDone = { [weak self] ok, bad, e in
                DispatchQueue.main.async {
                    self?.js("window.__qPick && window.__qPick(\(id), 'done', {ok: \(ok), bad: \(bad), err: \(Self.jsStr(e ?? ""))})")
                    self?.picker = nil
                }
            }
            ip.present(from: topVC()) // i nad nativní galerií
        case "galReload": // web dokončil změnu galerie (import…) → nativní galerie se načte znovu a ukáže výsledek
            if let t = m["t"] as? String, !t.isEmpty { gal?.say(t, 3.2) }
            gal?.reloadSoon()
        case "shareStored":
            let id = m["id"] as? Int ?? 0
            guard let name = m["name"] as? String, let src = GalleryStore.file(name) else { return finish(id, ok: false, abort: false) }
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("v-\(id)-" + name)
            try? FileManager.default.removeItem(at: tmp)
            guard (try? FileManager.default.copyItem(at: src, to: tmp)) != nil else { return finish(id, ok: false, abort: false) }
            saveVideoFile(tmp, id: id)
        case "ncam": // vlastní kamera appky (CameraEngine): start / stop / zoom / torch / focus
            let op = m["op"] as? String ?? ""
            let cam = CameraEngine.shared
            switch op {
            case "start":
                let id = m["id"] as? Int ?? 0
                cam.start(lens: (m["lens"] as? String) ?? "wide", zoom: (m["zoom"] as? Double) ?? 1, full: (m["full"] as? Bool) ?? false, og: (m["og"] as? Bool) ?? false) { [weak self] r in
                    DispatchQueue.main.async {
                        switch r {
                        case .success(let o):
                            let json = (try? JSONSerialization.data(withJSONObject: o)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                            self?.js("window.__qCam && window.__qCam(\(id), true, \(json))")
                        case .failure(let e):
                        Ladeni.log("CHYBA \(kind): \(e.localizedDescription)")
                            self?.js("window.__qCam && window.__qCam(\(id), false, \(Self.jsStr(e.localizedDescription)))")
                        }
                    }
                }
            case "ctl":
                cam.onCtl = { [weak self] k, v in DispatchQueue.main.async {
                    // EV kamery a bílá jdou i do hodnot hledáčku počítaných ve Swiftu
                    if k == "bias", let b = FilmParams.num(v) { CamBrain.shared.setBias(b) }
                    if k == "awb", let s = v as? String, let d = s.data(using: .utf8), let a = (try? JSONSerialization.jsonObject(with: d)) as? [Any] { CamBrain.shared.setAwb(a.compactMap { FilmParams.num($0) }) }
                    self?.js("window.__qCtl && window.__qCtl('\(k)', \(v))") } }
                cam.setCtl(films: m["films"] as? [String], film: m["film"] as? Int, ev: m["ev"] as? Double,
                           lenses: m["lenses"] as? [String], lens: m["lens"] as? Int, str: m["str"] as? Double)
            case "stop": cam.stop(); server?.liveClose()
            case "feed": // web snímky z kamery (ne)potřebuje: half, double, jednorázovka, dlouhý čas, stream, film scan
                CameraEngine.shared.feedLow = !((m["on"] as? Bool) ?? true)
                Ladeni.log("snímky pro web: \(CameraEngine.shared.feedLow ? "jen meta" : "plné")")
            case "audio": // režim KLIP: mikrofon do session + audio session na nahrávání
                let on = (m["on"] as? Bool) ?? false
                if let vol { vol.setRecord(on) { cam.setAudio(on) } } else { cam.setAudio(on) }
            case "vf": mvf?.configure(m)
            case "uni": CamBrain.shared.stop(); mvf?.setUni(m)
            case "cst": // stav foťáku → hodnoty shaderu spočítá appka (CamBrain), web nekreslí naprázdno
                let b = CamBrain.shared
                if b.apply == nil {
                    b.apply = { [weak self] U in self?.mvf?.setUni(U) }
                    b.failed = { [weak self] f in self?.js("window.__qNuniBad && window.__qNuniBad(\(Self.jsStr(f)))") }
                }
                b.update(m)
            case "zoom": cam.setZoom((m["z"] as? Double) ?? 1)
            case "torch": cam.torch((m["on"] as? Bool) ?? false)
            case "focus": cam.focus(x: (m["x"] as? Double) ?? 0.5, y: (m["y"] as? Double) ?? 0.5, lock: (m["lock"] as? Bool) ?? false)
            case "focusBy": cam.focusBy((m["d"] as? Double) ?? 0)
            default: break
            }
        case "still": // fotka bez RAW z běžící kamery appky (log → jako vyvolaný RAW), hledáček se nezastaví
            let id = m["id"] as? Int ?? 0
            let sv = m["save"] as? [String: Any]
            CameraEngine.shared.still { [weak self] result in
                DispatchQueue.main.async {
                    switch result {
                    case .success(let r) where sv != nil:
                        self?.saveShot(id, r, sv ?? [:], ref: nil, zoom: 1, ultra: false, still: true)
                    case .success(let r):
                        var o: [String: Any] = ["label": r.label, "lensZoom": r.lensZoom, "ev": r.ev]
                        for (k, f) in r.files { o[k] = "/__cap/" + f }
                        let json = (try? JSONSerialization.data(withJSONObject: o)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                        self?.js("window.__qRaw && window.__qRaw(\(id), true, \(json))")
                    case .failure(let e):
                        Ladeni.log("CHYBA \(kind): \(e.localizedDescription)")
                        self?.js("window.__qRaw && window.__qRaw(\(id), false, \(Self.jsStr(e.localizedDescription)))")
                    }
                }
            }
        case "raw":
            // RAW bez úprav = jeden snímek bez skládání: v tmě (vysoké ISO hledáčku) by byl jen šum → automaticky ProRAW (skládaný z víc snímků)
            let isoNow = CameraEngine.shared.currentISO
            let manual = CameraEngine.shared.manualNow // ruční ISO / čas z bočního tlačítka → RAW stejně
            let hints = CameraEngine.shared.rawHints // EV kamery a zamčené / ruční ostření → RAW stejně
            let wbg = CameraEngine.shared.wbLockNow // zamčená bílá → RAW stejně
            // fotka rovnou do galerie appky: snímek hledáčku na srovnání jasu a bílé ještě z běžící kamery
            let sv = m["save"] as? [String: Any]
            let ref = sv != nil ? CameraEngine.shared.viewRef(ar: (sv?["ar"] as? Double) ?? 0.75, z: (sv?["vz"] as? Double) ?? 1) : nil
            CameraEngine.shared.stop() // RAW si zatím otevírá vlastní session (krok 2: ze stejné)
            let id = m["id"] as? Int ?? 0
            let rzoom = (m["zoom"] as? Double) ?? 1, rultra = (m["ultra"] as? Bool) ?? false
            // kvalita RAW (jeden snímek ze senzoru bez Applu): jen do dobrého světla, v šeru ProRAW (web to podle label řekne)
            let bayer = ((m["bayer"] as? Bool) ?? false) && !(isoNow > 400)
            raw.capture(zoom: (m["zoom"] as? Double) ?? 1, ultra: (m["ultra"] as? Bool) ?? false,
                        flash: (m["flash"] as? Bool) ?? false, tele: (m["tele"] as? Bool) ?? false, front: (m["front"] as? Bool) ?? false, bayer: bayer, mean: CameraEngine.shared.viewMean ?? (m["mean"] as? Double), manual: manual, bias: hints.0, lens: ((m["front"] as? Bool) ?? false) ? nil : hints.1, wb: ((m["front"] as? Bool) ?? false) ? nil : wbg, mp48: (m["mp48"] as? Bool) ?? false, keep: (m["keep"] as? Bool) ?? false,
                        shot: { [weak self] in DispatchQueue.main.async { self?.js("window.__qRawShot && window.__qRawShot(\(id))") } }) { [weak self] result in
                DispatchQueue.main.async {
                    switch result {
                    case .success(let r) where sv != nil && r.files["jpg"] != nil:
                        self?.saveShot(id, r, sv ?? [:], ref: ref, zoom: rzoom, ultra: rultra, still: false)
                    case .success(let r):
                        var o: [String: Any] = ["label": r.label, "lensZoom": r.lensZoom, "ev": r.ev]
                        for (k, f) in r.files { o[k] = "/__cap/" + f }
                        let json = (try? JSONSerialization.data(withJSONObject: o)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                        self?.js("window.__qRaw && window.__qRaw(\(id), true, \(json))")
                    case .failure(let e):
                        Ladeni.log("CHYBA \(kind): \(e.localizedDescription)")
                        self?.js("window.__qRaw && window.__qRaw(\(id), false, \(Self.jsStr(e.localizedDescription)))")
                    }
                }
            }
        case "clip":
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
            if let s = m["lut"] as? String, let c = s.range(of: ",") { o.lut = Data(base64Encoded: String(s[c.upperBound...])) }
            o.shader = m["uni"] as? [String: Any] // hodnoty filmového shaderu fotky (klip = stejný výpočet jako fotka)
            let opts = o
            let recording: () -> Void = { [weak self] in
                DispatchQueue.main.async { if let k = self?.clipSink { k("rec", id, nil) } else { self?.js("window.__qClipRec && window.__qClipRec(\(id))") } }
            }
            let progress: (Double) -> Void = { [weak self] p in
                DispatchQueue.main.async { if let k = self?.clipSink { k("prog", id, p) } else { self?.js("window.__qClipProg && window.__qClipProg(\(id), \(p))") } }
            }
            let saveSpec = m["save"] as? [String: Any]   // klip rovnou do galerie appky (web ho jen načte)
            let finish: (Swift.Result<ClipCapture.Result, Error>, Bool) -> Void = { [weak self] result, same in
                var saved: [String: Any]? = nil
                if case .success(let r) = result, let sv = saveSpec, r.fail.isEmpty, !r.mp4.isEmpty {
                    do { saved = try CaptureSave.saveClip(r, sv) } catch { Ladeni.log("klip do galerie appky CHYBA: \(error.localizedDescription) → postaru přes web") }
                }
                DispatchQueue.main.async {
                    switch result {
                    case .success(let r):
                        var o: [String: Any] = ["log": r.log, "lensZoom": r.lensZoom, "same": same]
                        if let saved { o["saved"] = saved }
                        if saved == nil, !r.mp4.isEmpty { o["mp4"] = "/__cap/" + r.mp4 }
                        if saved == nil, !r.jpg.isEmpty { o["jpg"] = "/__cap/" + r.jpg }
                        if !r.fail.isEmpty { o["fail"] = r.fail }
                        if r.keepErr { o["keepErr"] = true }
                        if r.tmp { o["tmp"] = true }
                        if !r.src.isEmpty { o["src"] = r.src }
                        if saved == nil, !r.sjpg.isEmpty { o["sjpg"] = "/__cap/" + r.sjpg }
                        let json = (try? JSONSerialization.data(withJSONObject: o)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                        if let k = self?.clipSink { k("ok", id, o) } else { self?.js("window.__qClip && window.__qClip(\(id), true, \(json))") }
                    case .failure(let e):
                        Ladeni.log("CHYBA \(kind): \(e.localizedDescription)")
                        if let k = self?.clipSink { k("fail", id, e.localizedDescription) } else { self?.js("window.__qClip && window.__qClip(\(id), false, \(Self.jsStr(e.localizedDescription)))") }
                    }
                }
            }
            // změna filmu u hotového klipu: znovu vyvolat uložený originál (kamera se nepoužije)
            if let cid = m["src"] as? String {
                let srcURL = ClipStore.url(cid), isLog = (m["log"] as? Bool) ?? true
                Ladeni.log("klip znovu z originálu \(cid.prefix(8)) film=\(opts.film)")
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        guard FileManager.default.fileExists(atPath: srcURL.path) else { throw QError(message: "originál klipu už v telefonu není") }
                        try? FileManager.default.createDirectory(at: RawCapture.dir, withIntermediateDirectories: true)
                        var res = ClipCapture.Result()
                        res.log = isLog
                        res.src = cid
                        let rid = UUID().uuidString
                        try ClipDevelop.process(src: srcURL, dst: RawCapture.dir.appendingPathComponent(rid + ".mp4"), thumb: RawCapture.dir.appendingPathComponent(rid + ".jpg"),
                                                log: isLog, film: opts.film, rot: opts.rot, str: opts.str, grain: opts.grain, hal: opts.hal, vig: opts.vig, apl: opts.apl, ev: opts.ev, con: opts.con, sat: opts.sat, gn: opts.gn, bloom: opts.bloom, glow: opts.glow, webLut: opts.lut, shader: opts.shader, progress: progress)
                        res.mp4 = rid + ".mp4"; res.jpg = rid + ".jpg"
                        finish(.success(res), true)
                    } catch { finish(.failure(error), true) }
                }
                break
            }
            // postaru: kamera appky se zastaví a klip si otevře vlastní session (hledáček po dobu klipu stojí)
            let old: () -> Void = { [weak self] in
                CameraEngine.shared.stop()
                self?.server?.liveClose()
                self?.clip.capture(opts, recording: recording, progress: progress) { r in finish(r, false) }
            }
            // kamera appky běží: klip ze stejné session, hledáček jede dál; když to nejde, postaru
            if (m["same"] as? Bool) == true, CameraEngine.shared.isOn {
                CameraEngine.shared.record(seconds: opts.seconds, uhd: (m["uhd"] as? Bool) ?? false, started: recording) { rr in
                    switch rr {
                    case .failure:
                        DispatchQueue.main.async { old() }
                    case .success(let v):
                        let (url, log, lz) = v
                        DispatchQueue.global(qos: .userInitiated).async {
                            do {
                                var res = ClipCapture.Result()
                                res.log = log
                                res.lensZoom = lz
                                let cid = UUID().uuidString
                                let sj = RawCapture.dir.appendingPathComponent(cid + "-s.jpg")
                                // originál nejdřív do úložiště: když vyvolání selže, natočený záběr zůstane a web ho vyvolá znovu
                                let kid = ClipStore.keep(url), su = kid.map { ClipStore.url($0) } ?? url
                                do { try ClipDevelop.process(src: su, dst: RawCapture.dir.appendingPathComponent(cid + ".mp4"), thumb: RawCapture.dir.appendingPathComponent(cid + ".jpg"),
                                                        log: log, film: opts.film, rot: opts.rot, str: opts.str, grain: opts.grain, hal: opts.hal, vig: opts.vig, apl: opts.apl, ev: opts.ev, con: opts.con, sat: opts.sat, gn: opts.gn, bloom: opts.bloom, glow: opts.glow, srcThumb: sj, webLut: opts.lut, shader: opts.shader, progress: progress) }
                                catch {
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
                            } catch {
                                try? FileManager.default.removeItem(at: url)
                                finish(.failure(error), true)
                            }
                        }
                    }
                }
            } else { old() }
        case "clipStop": // spoušť během natáčení = konec klipu
            CameraEngine.shared.stopRecording()
            clip.stopRecording()
        case "clipKeep": // úklid osiřelých originálů klipů
            let ids = (m["ids"] as? [String]) ?? []
            DispatchQueue.global(qos: .utility).async { ClipStore.sweep(keep: ids) }
        case "clipOrig": // nevyvolaný klip: uložit originál (Apple Log .mov) do Fotek
            if let cid = m["src"] as? String {
                let src = ClipStore.url(cid), tmp = FileManager.default.temporaryDirectory.appendingPathComponent("orig-" + cid + ".mov")
                try? FileManager.default.removeItem(at: tmp)
                if (try? FileManager.default.copyItem(at: src, to: tmp)) != nil { saveVideoFile(tmp, id: 0) } else { js("window.toast && toast('Originál klipu v telefonu není')") }
            }
        case "demo": // ukázka nativního editoru (SwiftUI + Metal) nad webem
            guard let name = m["file"] as? String, let url = GalleryStore.file(name) else { js("toast('Originál fotky v appce chybí')"); return }
            FilmParams.addFilms((m["defs"] as? [[String: Any]]) ?? [])
            let model = DemoModel(file: url, P: (m["P"] as? [String: Any]) ?? [:], films: (m["films"] as? [[String: Any]]) ?? [])
            model.uni = { [weak self] pj, w, h, done in
                guard let self else { done(nil); return }
                self.web.evaluateJavaScript("window.__qDemoUni ? window.__qDemoUni(\(Self.jsStr(pj)), \(w), \(h)) : ''") { r, e in
                    if let e { Ladeni.log("ukázka editoru: hodnoty z webu \(e.localizedDescription)") }
                    done(r as? String)
                }
            }
            model.onSave = { [weak self] pj in self?.js("window.__qDemoSave && window.__qDemoSave(\(Self.jsStr(pj)))") }
            weak var wk: UIViewController?
            let hc = UIHostingController(rootView: DemoView(model: model) { [weak self] in wk?.dismiss(animated: true); self?.gal?.reloadSoon() })
            wk = hc
            hc.modalPresentationStyle = .fullScreen
            hc.overrideUserInterfaceStyle = .dark
            topVC().present(hc, animated: true) // nad nativní galerií, když je otevřená
        case "ncui": // nativní ovládání foťáku: stav z webu, náhled galerie, toast
            nc.apply(m)
        case "nshot": // webová spoušť (samospoušť, hlasitost) → RAW / fotku z logu udělá appka, jinak web postaru
            if NativeShot.shared.js == nil { NativeShot.shared.js = { [weak self] s in self?.js(s) } }
            if !(nc.hasCore && NativeShot.shared.shoot(nc.core, nc.rt, web: true)) { js("window.__qNcCap && __qNcCap('no', \(Self.jsStr((m["mode"] as? String) ?? "")))") }
        case "ready": intro?.ready = true   // web načtený → intro může otevřít clonu
        case "about": showAbout()
        case "news": if intro != nil { newsPending = m } else { showNews(m) }
        case "store": // zrcadlo nastavení z webu (QStore)
            if QStore.shared.onChange == nil { QStore.shared.onChange = { [weak self] _ in self?.nc.sheetSwift() } }
            if let all = m["all"] as? [String: Any] { QStore.shared.setAll(all); Ladeni.log("nastavení z webu: \(all.count) klíčů") }
            else if let k = m["k"] as? String { QStore.shared.set(k, m["v"]) }
        case "gallery": // nativní galerie (krok 3 k appce bez webu)
            if gal != nil { return }
            FilmParams.addFilms((m["defs"] as? [[String: Any]]) ?? [])
            let model = GalleryModel(films: (m["films"] as? [[String: Any]]) ?? [], pending: ((m["del"] as? [Any]) ?? []).compactMap { ($0 as? NSNumber)?.intValue })
            gal = model
            model.onEdit = { [weak self] id in self?.js("window.__qGalEdit && __qGalEdit(\(id))") }
            model.onWeb = { [weak self] s in self?.js(s) }
            weak var wk: UIViewController?
            model.onClose = { [weak self] after in
                guard let self else { return }
                self.gal = nil
                self.js(after ?? "window.__qGalClose && __qGalClose()")
                wk?.dismiss(animated: !model.noAnim)
            }
            let hc = UIHostingController(rootView: GalleryView(model: model))
            hc.view.backgroundColor = .clear   // při tahu zpět je pod galerií vidět foťák
            wk = hc
            hc.modalPresentationStyle = .overFullScreen
            hc.modalTransitionStyle = .crossDissolve
            hc.overrideUserInterfaceStyle = .dark
            topVC().present(hc, animated: true)
        case "galClose": // web potřebuje obrazovku (starý editor) → galerie pryč
            gal?.onClose?("0")
        case "dngDev": // export / nové vyvolání fotky z uloženého DNG (DngExport), výsledek do tmp/qcap → web si ho stáhne přes /__cap/
            let id = m["id"] as? Int ?? 0
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                var res: Result<[String: String], Error> = .failure(QError(message: "?"))
                autoreleasepool { if let exc = QCatch.run({ res = Result { try DngExport.run(m) } }) { res = .failure(QError(message: exc)) } }
                DispatchQueue.main.async {
                    switch res {
                    case .success(let f):
                        let o = f.mapValues { "/__cap/" + $0 }
                        let json = (try? JSONSerialization.data(withJSONObject: o)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                        self?.js("window.__qDng && window.__qDng(\(id), true, \(json))")
                    case .failure(let e):
                        Ladeni.log("CHYBA DNG: \(e.localizedDescription)")
                        self?.js("window.__qDng && window.__qDng(\(id), false, \(Self.jsStr(e.localizedDescription)))")
                    }
                }
            }
        case "saveDng": // ponechané DNG fotky z galerie appky → Fotky
            if let n = m["name"] as? String, let u = GalleryStore.file(n), FileManager.default.fileExists(atPath: u.path) {
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("Qamera-" + ((m["title"] as? String) ?? "RAW") + ".dng")
                try? FileManager.default.removeItem(at: tmp)
                guard (try? FileManager.default.copyItem(at: u, to: tmp)) != nil else { js("window.toast && toast('DNG se nepodařilo připravit')"); break }
                PHPhotoLibrary.requestAuthorization(for: .addOnly) { st in
                    guard st == .authorized || st == .limited else { try? FileManager.default.removeItem(at: tmp); DispatchQueue.main.async { self.js("window.toast && toast('Qamera nemá povolené ukládání do Fotek (Nastavení → Qamera)')") }; return }
                    PHPhotoLibrary.shared().performChanges({
                        let o = PHAssetResourceCreationOptions(); o.originalFilename = tmp.lastPathComponent
                        PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: tmp, options: o)
                    }) { ok, e in
                        try? FileManager.default.removeItem(at: tmp)
                        if !ok { Ladeni.log("DNG do Fotek: \(e?.localizedDescription ?? "?")") }
                        DispatchQueue.main.async {
                            if ok { UINotificationFeedbackGenerator().notificationOccurred(.success) }
                            self.js("window.toast && toast(\(Self.jsStr(ok ? "DNG uložené do Fotek" : "DNG se do Fotek uložit nepovedlo")))")
                        }
                    }
                }
            } else { js("window.toast && toast('DNG u fotky v telefonu není')") }
        case "clipDel": // klip smazaný v galerii → smazat i jeho originál
            if let cid = m["src"] as? String { ClipStore.remove(cid) }
        case "cam":
            let on = (m["on"] as? Bool) ?? false
            vol?.set(on)
            camScreen = on
            motionOn(on)
            // kamera appky běží jen ve foťáku (galerie / editor = žádné snímky, méně baterky a tepla); session zůstane připravená
            let cam = CameraEngine.shared
            if cam.isOn { cam.pause(!on) } else if on { js("window.__qCamResume && window.__qCamResume()") }
        case "server": // web nedostal soubor ze serveru (Load failed) → nový listener
            server?.restart()
        case "rawDone":
            for f in (m["files"] as? [String]) ?? [] { raw.remove(f) }
        default:
            break
        }
    }

    /// fotka z nativní spouště rovnou do galerie appky (CaptureSave); když to nejde, web dostane soubory postaru
    /// klip s np = {P, iso, apl, uni} (QNATIVE.nclipp): parametry vyvolání a hodnoty shaderu spočítá appka (ClipParams), ne web
    static func clipFill(_ m: [String: Any]) -> [String: Any] {
        guard let np = m["np"] as? [String: Any], let P = np["P"] as? [String: Any] else { return m }
        var o = m
        let iso = FilmParams.num(np["iso"]) ?? 0, apl = FilmParams.num(np["apl"]) ?? 0
        for (k, v) in ClipParams.params(P, iso: iso, apl: apl) where o[k] == nil { o[k] = v }
        if (np["uni"] as? Bool) == true, o["uni"] == nil {
            if let u = ClipParams.uni(P, iso: iso) { o["uni"] = u } else { Ladeni.log("klip: hodnoty shaderu ve Swiftu neumí \(P["film"] ?? "?") → záloha") }
        }
        Ladeni.log("klip: parametry ze Swiftu \(o["film"] ?? "?") síla \(o["str"] ?? 0) zrno \(o["grain"] ?? 0) shader \(o["uni"] != nil)")
        return o
    }

    private func saveShot(_ id: Int, _ r: RawCapture.Result, _ sv: [String: Any], ref: CaptureSave.Px?, zoom: Double, ultra: Bool, still: Bool) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var o: [String: Any] = ["label": r.label, "lensZoom": r.lensZoom, "ev": r.ev]
            do {
                let s = try CaptureSave.save(r, sv, ref: ref, zoom: zoom, ultra: ultra, still: still)
                o["saved"] = s.rec; o["pv"] = "/__cap/" + s.pv
            } catch {
                Ladeni.log("fotka do galerie appky CHYBA: \(error.localizedDescription) → postaru přes web")
                for (k, f) in r.files { o[k] = "/__cap/" + f }
            }
            let json = (try? JSONSerialization.data(withJSONObject: o)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            DispatchQueue.main.async { self?.js("window.__qRaw && window.__qRaw(\(id), true, \(json))") }
        }
    }

    private func share(_ m: [String: Any]) {
        let id = m["id"] as? Int ?? 0
        // Jen fotky (export) → rovnou do Fotek, bez nabídky sdílení
        let files = (m["files"] as? [[String: Any]]) ?? []
        let photoTypes: Set<String> = ["image/jpeg", "image/png", "image/heic"]
        if !files.isEmpty, m["url"] as? String == nil,
           files.allSatisfy({ photoTypes.contains(($0["type"] as? String) ?? "") }) {
            let datas = files.compactMap { f in (f["data"] as? String).flatMap { Data(base64Encoded: $0) }.map { Self.tagged($0, kw: (f["kw"] as? [String]) ?? []) } }
            return saveToPhotos(datas, id: id)
        }
        if files.count == 1, m["url"] as? String == nil, (files[0]["type"] as? String ?? "").hasPrefix("video/"),
           let b64 = files[0]["data"] as? String, let data = Data(base64Encoded: b64) {
            return saveVideoToPhotos(data, name: files[0]["name"] as? String ?? "qamera.mp4", id: id)
        }
        var items: [Any] = []
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("share-\(id)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for f in (m["files"] as? [[String: Any]]) ?? [] {
            guard let name = f["name"] as? String, let b64 = f["data"] as? String,
                  let data = Data(base64Encoded: b64) else { continue }
            let type = f["type"] as? String ?? ""
            if type.hasPrefix("image/"), type != "image/svg+xml", let img = UIImage(data: data) {
                // Obrázek jako soubor (zachová EXIF a název) – „Uložit obrázek“ ho dá do Fotek
                let url = dir.appendingPathComponent(name)
                if (try? data.write(to: url)) != nil { items.append(url) } else { items.append(img) }
            } else {
                let url = dir.appendingPathComponent(name)
                if (try? data.write(to: url)) != nil { items.append(url) }
            }
        }
        if let s = m["url"] as? String, let u = URL(string: s) { items.append(u) }
        if items.isEmpty { return finish(id, ok: false, abort: false) }

        let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
        vc.completionWithItemsHandler = { [weak self] _, done, _, err in
            try? FileManager.default.removeItem(at: dir)
            self?.finish(id, ok: done, abort: !done && err == nil)
        }
        if let pop = vc.popoverPresentationController {
            pop.sourceView = view
            pop.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.maxY - 80, width: 1, height: 1)
        }
        present(vc, animated: true)
    }

    /* klíčová slova (Qamera, kód filmu, podtitul) a popisek do IPTC – Fotky popisek ukážou a dá se podle něj hledat.
       CGImageDestinationCopyImageSource jen přepíše metadata, obraz se znovu nekomprimuje */
    static func tagged(_ d: Data, kw: [String]) -> Data {
        guard !kw.isEmpty, let src = CGImageSourceCreateWithData(d as CFData, nil), let type = CGImageSourceGetType(src) else { return d }
        let out = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(out, type, 1, nil) else { return d }
        let md = CGImageMetadataCreateMutable()
        _ = CGImageMetadataSetValueMatchingImageProperty(md, kCGImagePropertyIPTCDictionary, kCGImagePropertyIPTCKeywords, kw as CFArray)
        _ = CGImageMetadataSetValueMatchingImageProperty(md, kCGImagePropertyIPTCDictionary, kCGImagePropertyIPTCCaptionAbstract, kw.joined(separator: " · ") as CFString)
        let opts: [CFString: Any] = [kCGImageDestinationMetadata: md, kCGImageDestinationMergeMetadata: true]
        guard CGImageDestinationCopyImageSource(dst, src, opts as CFDictionary, nil) else { Ladeni.log("klíčová slova do fotky nešla"); return d }
        return out as Data
    }
    private func saveToPhotos(_ datas: [Data], id: Int) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async {
                    self.finish(id, ok: false, abort: false)
                    self.js("window.toast && toast('Qamera nemá povolené ukládání do Fotek (Nastavení → Qamera)')")
                }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                for d in datas { PHAssetCreationRequest.forAsset().addResource(with: .photo, data: d, options: nil) }
            }) { ok, _ in
                DispatchQueue.main.async {
                    if ok { UINotificationFeedbackGenerator().notificationOccurred(.success) }
                    self.finish(id, ok: ok, abort: false)
                    self.js("window.toast && toast(\(Self.jsStr(ok ? (datas.count == 1 ? "Uloženo do Fotek" : "Uloženo do Fotek (\(datas.count))") : "Uložení do Fotek se nepovedlo")))")
                }
            }
        }
    }

    private func saveVideoToPhotos(_ data: Data, name: String, id: Int) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("v-\(id)-" + name)
        guard (try? data.write(to: url)) != nil else { return finish(id, ok: false, abort: false) }
        saveVideoFile(url, id: id)
    }

    /// video (dočasný soubor, po uložení se smaže) do Fotek
    private func saveVideoFile(_ url: URL, id: Int) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                try? FileManager.default.removeItem(at: url)
                DispatchQueue.main.async {
                    self.finish(id, ok: false, abort: false)
                    self.js("window.toast && toast('Qamera nemá povolené ukládání do Fotek (Nastavení → Qamera)')")
                }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: nil)
            }) { ok, _ in
                try? FileManager.default.removeItem(at: url)
                DispatchQueue.main.async {
                    if ok { UINotificationFeedbackGenerator().notificationOccurred(.success) }
                    self.finish(id, ok: ok, abort: false)
                    self.js("window.toast && toast(\(Self.jsStr(ok ? "Klip uložen do Fotek" : "Uložení do Fotek se nepovedlo")))")
                }
            }
        }
    }

    private func finish(_ id: Int, ok: Bool, abort: Bool) {
        js("window.__qShareDone && window.__qShareDone(\(id), \(ok), \(abort))")
    }

    weak var gal: GalleryModel?
    var clipSink: ((String, Int, Any?) -> Void)?   // appka bez webu: průběh a výsledek klipu do NativeApp
    private var napp: NativeApp?
    func topController() -> UIViewController { topVC() }
    func presentAbout() { showAbout() }
    func volRecord(_ on: Bool, _ then: @escaping () -> Void) { if let vol { vol.setRecord(on, done: then) } else { then() } }
    func volCam(_ on: Bool) { vol?.set(on); camScreen = on; motionOn(on) }
    /// appka bez webu (výchozí od 0.18.126): foťák, galerie a editor jen nativně; webová verze jde zapnout v O appce
    static let nativeOnly: Bool = {
        let d = UserDefaults.standard
        if d.string(forKey: "appMode") == "web" { return false }
        // pojistka: dvakrát po sobě spadlo hned po startu → tentokrát web
        let n = d.integer(forKey: "nativePending")
        if n >= 2 { d.set(0, forKey: "nativePending"); Ladeni.log("appka bez webu dvakrát spadla po startu → tentokrát webová verze"); return false }
        d.set(n + 1, forKey: "nativePending")
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { d.set(0, forKey: "nativePending") }
        return true
    }()
    private func nativeLoad() {
        let gs = GalleryStore.summary(); Ladeni.log("start appky BEZ WEBU \(UIDevice.current.systemName) \(UIDevice.current.systemVersion), galerie: \(gs.n) záznamů, \(gs.bytes / 1_000_000) MB")
        let mv = MetalViewfinder(frame: .zero)
        view.addSubview(mv)
        mvf = mv
        let touch = NativeTouch(frame: view.bounds)
        touch.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(touch)
        setupNativeCamera()
        let app = NativeApp(ctl: self, nc: nc, mvf: mv, touch: touch)
        napp = app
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

    /// nativní foťák: SwiftUI nad webem, v hledáčku propouští dotyky na web (NcHost)
    private func setupNativeCamera() {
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
        nc.run = { [weak self] s in self?.js(s) }
        NativeShot.shared.js = { [weak self] s in self?.js(s) }
        nc.onVis = { [weak self, weak host] v in
            guard let host else { return }
            if v {
                host.isHidden = false
                UIView.animate(withDuration: 0.12, animations: { host.alpha = 1 }) { _ in self?.js("window.__qNc && __qNc('shown')") }
            } else {
                host.alpha = 0; host.isHidden = true
            }
        }
        Ladeni.log("nativní foťák připravený")
    }
    private func topVC() -> UIViewController { var t: UIViewController = self; while let p = t.presentedViewController, !p.isBeingDismissed { t = p }; return t }
    private func js(_ s: String) {
        guard web != nil else { return }
        web.evaluateJavaScript(s, completionHandler: nil)
    }

    // Bezpečný JS řetězec (JSON)
    static func jsStr(_ s: String) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: [s]), let a = String(data: d, encoding: .utf8) else { return "\"\"" }
        return String(a.dropFirst().dropLast())
    }

    static let iosVer = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?") + " (" + (Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?") + ")"
    // Shim pro web: sdílení souborů a vibrace přes nativní most
    static let bridgeJS = """
    (() => {
      const post = (m) => window.webkit.messageHandlers.qamera.postMessage(m);
      window.QNATIVE = Object.assign({ iosv: '\(WebAppController.iosVer)', seg: 1, pick: 1, isave: 1, store: 1, raw: 2, rawf: 1, mvf: 1, og: 1, bayer: false, uhd: 1, clip: 1, crec: 1, cedit: 1, dngx: 1, demo: 1, ngal: 1, ncui: 1, csave: 1, nuni: 1, qstore: 1, nsheet: 1, ncore: 1, nshot: 1, nclipp: 1, npop: 1, nwin: 1, nintro: 1, nabout: 1, nnews: 1, clsave: 1, ncam: window.__qNcamOff ? 0 : 1 }, window.__qLens || {});
      navigator.vibrate = (ms) => { post({ kind: 'vibrate', ms: Array.isArray(ms) ? (ms[0] || 6) : (+ms || 6) }); return true; };
      const pend = new Map(); let seq = 0;
      window.__qShareDone = (id, ok, abort) => {
        const p = pend.get(id); if (!p) return; pend.delete(id);
        if (ok) p.res(); else { const e = new Error(abort ? 'Zrušeno' : 'Sdílení se nepovedlo'); e.name = abort ? 'AbortError' : 'Error'; p.rej(e); }
      };
      const b64 = (blob) => new Promise((res, rej) => { const r = new FileReader(); r.onload = () => res(String(r.result).split(',')[1] || ''); r.onerror = rej; r.readAsDataURL(blob); });
      navigator.canShare = (d) => !!d && ((Array.isArray(d.files) && d.files.length > 0) || !!d.url || !!d.text);
      navigator.share = async (d = {}) => {
        const files = [];
        for (const f of (d.files || [])) files.push({ name: f.name || 'qamera', type: f.type || '', data: await b64(f), kw: f._kw || null });
        const id = ++seq;
        return new Promise((res, rej) => { pend.set(id, { res, rej }); post({ kind: 'share', id, files, url: d.url || null, title: d.title || null }); });
      };
      // soubor z galerie appky (klip) rovnou do Fotek – bez převodu přes most
      window.__qSaveStored = (name) => { const id = ++seq; return new Promise((res, rej) => { pend.set(id, { res, rej }); post({ kind: 'shareStored', id, name }); }); };
    })();
    """
}
