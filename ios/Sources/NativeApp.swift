import AVFoundation
import ImageIO
import Photos
import SwiftUI
import UIKit

/* Appka bez webu (0.18.126): foťák, galerie a editor jedou jen nativně, WKWebView se vůbec nevytvoří.
   NativeApp drží stav foťáku (CoreSt – ukládá se do QStore), počítá rozložení obrazovky (stejné obdélníky jako dřív web),
   pouští kameru appky (CameraEngine) s hledáčkem v Metalu (MetalViewfinder + CamBrain), fotí přes NativeShot,
   natáčí klip stejnou cestou jako dřív most (WebAppController.handle s clipSink) a ukládá rovnou do galerie appky.
   Nativní ovládání (NcModel / NcView) dostává stav ve stejném tvaru jako dřív z webu (apply {s}), akce jdou sem (nc.native).
   Zatím bez: Double, Half, Dlouhá, jednorázovka, recepty, Film scan (ve webové verzi – přepínač v O appce). */
final class NativeApp {
    private weak var ctl: WebAppController?
    private let nc: NcModel
    private let mvf: MetalViewfinder
    private let touch: NativeTouch
    private let cam = CameraEngine.shared
    private let store = QStore.shared
    private var st = CoreSt()
    private var rt = CoreRt()
    private var ev = 0.0
    private var lens = "wide"          // objektiv kamery: wide / ultra / tele / front
    private var zsel = 1.0             // vybrané tlačítko objektivu
    private var info: [String: Any] = [:]
    private let tele: Double
    private let hasUltra: Bool
    private var screen = "camera"
    private var sheet = ""
    private var startGen = 0
    private var camFails = 0
    private var ogBad = Set<String>()
    private var camOg = false
    private var audioOn = false
    private var blur = false
    private var toastAct: (() -> Void)?
    private var recT0: Date?
    private var tick: Timer?
    private var developing = false
    private var clipN = 0
    private var evT0 = 0.0
    private var countdown: Timer?
    private weak var gal: GalleryModel?
    private var pendDel: [Int: DispatchWorkItem] = [:]
    private var L = Lay()

    struct Lay { var top = CGRect.zero, strip = CGRect.zero, modes = CGRect.zero, bot = CGRect.zero, vf = CGRect.zero, zr = CGRect.zero, er = CGRect.zero, cmp = false }
    static let isoStops = ["100", "200", "400", "800", "1600", "3200"]

    init(ctl: WebAppController, nc: NcModel, mvf: MetalViewfinder, touch: NativeTouch) {
        self.ctl = ctl; self.nc = nc; self.mvf = mvf; self.touch = touch
        QFont.register()
        let lj = (try? JSONSerialization.jsonObject(with: Data(RawCapture.lensJSON().utf8))) as? [String: Any] ?? [:]
        tele = FilmParams.num(lj["tele"]) ?? 0
        hasUltra = AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back) != nil
        if let s = store.get("scans") as? [[String: Any]] { FilmParams.addFilms(s) }
        loadState()
        rt.nat = true; rt.qraw = true; rt.qrawf = true; rt.qclip = true
        nc.native = { [weak self] op, a, b in self?.op(op, a, b) }
        nc.modeFilter = ["FOTO", "KLIP"]
        nc.menu = [NcMenuItem(k: "gallery", ic: "gallery", l: "Galerie"), NcMenuItem(k: "sun", ic: "sun", l: "Světlo dnes"), NcMenuItem(k: "about", ic: "info", l: "O appce")]
        store.onChange = { [weak nc] _ in nc?.sheetSwift() }
        NativeShot.shared.cap = { [weak self] op, d in self?.cap(op, d) }
        ctl.clipSink = { [weak self] e, id, d in self?.clipEv(e, id, d) }
        cam.onCtl = { [weak self] k, v in DispatchQueue.main.async { self?.ctlEv(k, v) } }
        CamBrain.shared.apply = { [weak mvf] U in mvf?.setUni(U) }
        CamBrain.shared.failed = { [weak self] f in self?.toast("Film \(f) hledáček v appce zatím neumí") }
        mvf.onState = { [weak self] ok, msg in if !ok { self?.toast("Hledáček: " + (msg ?? "chyba")) } }
        touch.onTap = { [weak self] p in self?.focus(p, lock: false) }
        touch.onHold = { [weak self] p in self?.focus(p, lock: true) }
        touch.onEv = { [weak self] dy, end in self?.evDrag(dy, end) }
        loadThumb()
    }

    // MARK: stav

    private func loadState() {
        func s(_ k: String) -> String? { store.get(k) as? String }
        func b(_ k: String, _ v: Bool) -> Bool { (store.get(k) as? Bool) ?? v }
        func i(_ k: String, _ v: Int) -> Int { FilmParams.num(store.get(k)).map { Int($0) } ?? v }
        let f = s("film") ?? "P400"
        st.film = CamSheet.info(f, sheetIn()) != nil ? f : "P400"
        st.iso = s("nc.iso") ?? "A"
        st.fmt = CamParams.format(s("nc.fmt") ?? "full") != nil && s("nc.fmt") != "half" ? (s("nc.fmt") ?? "full") : "full"
        st.nclip = b("nclip", false); st.nraw = true
        st.q = s("quality") ?? ((store.get("mp48") as? Bool) == true ? "p48" : "p12")
        st.clen = i("clen", 60)
        st.grid = b("nc.grid", false); st.timer = i("nc.timer", 0); st.zebra = i("nc.zebra", 0)
        ev = FilmParams.num(store.get("nc.ev")) ?? 0
    }
    private func saveState() {
        store.set("film", st.film); store.set("nc.iso", st.iso); store.set("nc.fmt", st.fmt); store.set("nclip", st.nclip)
        store.set("quality", st.q); store.set("clen", st.clen); store.set("nc.grid", st.grid); store.set("nc.timer", st.timer); store.set("nc.zebra", st.zebra)
        store.set("nc.ev", ev)
    }
    private func sheetIn() -> SheetIn { var i = SheetIn(); i.film = st.film; i.iso = st.iso; i.fmt = st.fmt; i.klip = mode == "KLIP"; return store.sheetIn(i) }
    private var mode: String { CamCore.mode(st, rt) }
    private func flag(_ k: String, _ v: Bool) -> Bool { (store.get(k) as? Bool) ?? v }
    private var ogWant: Bool { lens != "front" && !ogBad.contains(lens) && (mode == "KLIP" ? flag("og", false) : flag("ogf", true)) }
    private func camSet() -> [String: [String: Any]] { store.get("camSet") as? [String: [String: Any]] ?? [:] }

    // MARK: rozložení (jako webový foťák A)

    func layout() {
        guard let v = ctl?.view else { return }
        let W = v.bounds.width, H = v.bounds.height, sT = v.safeAreaInsets.top, sB = v.safeAreaInsets.bottom
        guard W > 10 else { return }
        var l = Lay()
        l.top = CGRect(x: 0, y: sT, width: W, height: 56)
        l.bot = CGRect(x: 0, y: H - max(sB, 8) - 92, width: W, height: 92)
        l.modes = CGRect(x: 0, y: l.bot.minY - 46, width: W, height: 46)
        l.strip = CGRect(x: 0, y: l.modes.minY - 54, width: W, height: 54)
        let y0 = l.top.maxY + 2, y1 = l.strip.minY - 2, aw = W - 24, ah = max(10, y1 - y0)
        let ar = vfAr()
        let vw = min(aw, ah * ar), vh = vw / ar
        l.vf = CGRect(x: ((W - vw) / 2).rounded(), y: (y0 + (ah - vh) / 2).rounded(), width: vw.rounded(), height: vh.rounded())
        let n = CGFloat(lenses().count)
        let zw = n * 44 + max(0, n - 1) * 2 + 6
        l.zr = CGRect(x: l.vf.midX - zw / 2, y: l.vf.maxY - 52, width: zw, height: 42)
        var ew: CGFloat = 82
        if l.vf.maxX - 10 - ew < l.zr.maxX + 8 { ew = 54; l.cmp = true }
        l.er = CGRect(x: l.vf.maxX - 10 - ew, y: l.zr.minY, width: ew, height: 42)
        L = l
        touch.vf = l.vf
        touch.grid = st.grid
        configureVf()
        push()
    }
    private func vfAr() -> CGFloat {
        if mode == "KLIP" {
            let fw = FilmParams.num(info["fw"]) ?? 0, fh = FilmParams.num(info["fh"]) ?? 0
            if fw > 0, fh > 0 { return CGFloat(min(fw, fh) / max(fw, fh)) }
            return 9.0 / 16
        }
        return CGFloat(CamParams.format(st.fmt)?.ar ?? 0.75)
    }
    private func pxSize() -> (Int, Int) {
        let sc = ctl?.view.traitCollection.displayScale ?? 3, r = L.vf
        let k = min(1, 1600 / max(r.width * sc, r.height * sc, 1))
        return (max(2, Int((r.width * sc * k).rounded())), max(2, Int((r.height * sc * k).rounded())))
    }
    private func configureVf() {
        let (pw, ph) = pxSize()
        mvf.configure(["on": screen == "camera" && rt.live && rt.nlog, "x": Double(L.vf.minX), "y": Double(L.vf.minY), "w": Double(L.vf.width), "h": Double(L.vf.height),
                       "pw": pw, "ph": ph, "r": 22, "mir": lens == "front", "zoom": st.vz, "blur": blur])
    }

    // MARK: objektivy

    private func lenses() -> [(z: Double, t: String)] {
        if lens == "front" { return [(0.5, "0,5×"), (1, "1×")] }
        var a: [(z: Double, t: String)] = []
        if hasUltra { a.append((0.5, "0,5×")) }
        a.append((1, "1×")); a.append((2, "2×"))
        if tele > 1.5 { a.append((tele, Self.zs(tele))); a.append((tele * 2, Self.zs(tele * 2))) }
        return a
    }
    static func zs(_ z: Double) -> String { (z == z.rounded() ? String(Int(z)) : String(z).replacingOccurrences(of: ".", with: ",")) + "×" }
    private func setLens(_ z: Double) {
        if lens == "front" {
            let full = z < 1
            if full != flag("ffull", false) { store.set("ffull", full); zsel = z; startCam() }
            return
        }
        let was = lens
        zsel = z
        if z < 1 { lens = "ultra"; st.vz = 1 }
        else if tele > 1.5 && z >= tele - 0.01 { lens = "tele"; st.vz = z / tele }
        else { lens = "wide"; st.vz = 1 }
        if lens != was { blurFor(0.5); startCam() }
        else { if lens == "wide" { cam.setZoom(z) }; configureVf(); brain() }
        layout(); ctlLists()
    }
    func flipCamera() {
        lens = lens == "front" ? "wide" : "front"; zsel = 1; st.vz = 1
        blurFor(0.5); startCam(); layout()
    }

    // MARK: kamera

    func start() {
        ctl?.volCam(true)
        layout()
        startCam()
        Ladeni.log("appka bez webu: foťák \(st.film) \(st.fmt) \(mode)")
    }
    private func startCam() {
        startGen += 1
        let g = startGen, og = ogWant, ln = lens
        let full = ln == "front" && flag("ffull", false)
        let z = ln == "wide" ? max(1, zsel) : 1
        cam.start(lens: ln, zoom: z, full: full, og: og) { [weak self] r in
            DispatchQueue.main.async {
                guard let self, g == self.startGen else { return }
                switch r {
                case .success(let o):
                    self.info = o; self.camFails = 0; self.camOg = og
                    self.rt.live = true; self.rt.nlog = (o["log"] as? Bool) ?? false; self.rt.front = ln == "front"
                    if ln == "wide", z > 1 { self.cam.setZoom(z) }
                    self.blur = false
                    self.syncAudio()
                    if self.screen != "camera" { self.cam.pause(true) }
                    self.brain(); self.ctlLists(); self.layout()
                    if !self.rt.nlog { self.toast("Tenhle objektiv neumí Apple Log – hledáček v appce potřebuje log") }
                case .failure(let e):
                    self.rt.live = false
                    if og { self.ogBad.insert(ln); self.toast("Open gate se nespustil, jede 16:9"); self.startCam(); return }
                    self.camFails += 1
                    Ladeni.log("appka bez webu: kamera CHYBA \(self.camFails)× \(e.localizedDescription)")
                    if self.camFails == 3 { self.toast("Kamera se nespustila: \(e.localizedDescription)") }
                    if self.camFails < 12 { DispatchQueue.main.asyncAfter(deadline: .now() + (self.camFails < 3 ? 1 : 5)) { [weak self] in if self?.screen == "camera" { self?.startCam() } } }
                    self.layout()
                }
            }
        }
    }
    private func restartIfOg() { if ogWant != camOg, rt.live { blurFor(0.4); startCam() } }
    private func blurFor(_ s: Double) { blur = true; configureVf() }
    private func syncAudio() {
        let want = mode == "KLIP" && flag("nmic", true) && rt.live
        guard want != audioOn else { return }
        audioOn = want
        let c = cam
        ctl?.volRecord(want) { c.setAudio(want) }
    }
    func foreground() {
        if screen == "camera" { ctl?.volCam(true); startCam() }
    }
    func background() {
        rt.live = false; recT0 = nil; tick?.invalidate(); countdown?.invalidate(); countdown = nil
        if rt.busy == "timer" { rt.busy = "" }
        touch.count(nil)
    }
    /// hodnoty hledáčku (CamBrain → MetalViewfinder)
    private func brain() {
        let (pw, ph) = pxSize()
        let cs = camSet()[st.film], md = (store.get("myDef") as? [String: [String: Any]])?[st.film]
        var s: [String: Any] = ["film": st.film, "ev": ev, "iso": st.iso, "fmt": st.fmt]
        if let cs { s["camSet"] = cs }
        if let md { s["myDef"] = md }
        CamBrain.shared.update(["st": s, "zeb": st.zebra, "zoom": st.vz, "w": pw, "h": ph])
        cam.setCtl(films: nil, film: nil, ev: ev)
    }
    /// boční tlačítko: seznam filmů, objektivy, síla filmu
    private func ctlLists() {
        let films = CamSheet.ordered(st.film, sheetIn()).compactMap { $0["code"] as? String }
        let ls = lenses()
        let str = (camSet()[st.film]?["str"]).flatMap { FilmParams.num($0) } ?? 1
        cam.setCtl(films: films, film: films.firstIndex(of: st.film) ?? 0, ev: ev, lenses: ls.map { $0.t }, lens: ls.firstIndex { abs($0.z - zsel) < 0.01 } ?? 0, str: str * 100)
    }
    private func ctlEv(_ k: String, _ v: Any) {
        switch k {
        case "bias": if let b = FilmParams.num(v) { CamBrain.shared.setBias(b) }
        case "awb":
            if let s = v as? String, let d = s.data(using: .utf8), let a = (try? JSONSerialization.jsonObject(with: d)) as? [Any] { CamBrain.shared.setAwb(a.compactMap { FilmParams.num($0) }) }
        case "film":
            let films = CamSheet.ordered(st.film, sheetIn()).compactMap { $0["code"] as? String }
            if let i = FilmParams.num(v).map({ Int($0) }), i >= 0, i < films.count, films[i] != st.film { setFilm(films[i]); toast(films[i]) }
        case "ev": if let e = FilmParams.num(v) { ev = e; saveState(); brain(); push() }
        case "lens": let ls = lenses(); if let i = FilmParams.num(v).map({ Int($0) }), i >= 0, i < ls.count { setLens(ls[i].z) }
        case "str": if let s = FilmParams.num(v) { tune("str", s / 100) }
        case "aflock": touch.lockText(Int(FilmParams.num(v) ?? 0))
        default: break
        }
    }

    // MARK: stav pro nativní ovládání (stejný tvar jako dřív webové ncState)

    private func r4(_ r: CGRect) -> [Double] { [Double(r.minX), Double(r.minY), Double(r.width), Double(r.height)] }
    private static func fmtEv(_ v: Double) -> String { abs(v) < 0.01 ? "±0" : (v > 0 ? "+" : "\u{2212}") + String(format: "%.1f", abs(v)).replacingOccurrences(of: ".", with: ",") }
    func push() {
        let rtd: [String: Any] = ["live": rt.live, "nat": true, "nlog": rt.nlog, "front": rt.front, "dispo": false, "busy": rt.busy, "half": false, "dbl1": false,
                                  "recT": rt.recT, "qraw": true, "qrawf": true, "qclip": true, "heic": false]
        var pinfo: [String: Any]? = nil
        if !info.isEmpty { pinfo = ["fw": info["fw"] ?? 0, "fh": info["fh"] ?? 0, "og": info["og"] ?? false, "ogAvail": (info["ogAvail"] as? Bool) == false ? 0 : 1, "photo": info["photo"] ?? []] }
        var px: [String: Any] = ["nmic": flag("nmic", true), "uhd": flag("uhd", false), "og": flag("og", false), "ogf": flag("ogf", true), "keep": flag("keepDng", false),
                                 "sun": "", "orient": CameraEngine.orient, "lens": Self.zs(zsel), "qog": true, "quhd": true]
        if let pinfo { px["info"] = pinfo }
        let o = CameraEngine.orient
        let rot = Double(o == 90 ? -90 : o == 270 ? 90 : o == 180 ? 180 : 0)
        var s: [String: Any] = ["v": screen == "camera", "vf": r4(L.vf), "top": r4(L.top), "sr": r4(L.strip), "mr": r4(L.modes), "bot": r4(L.bot),
                                "lens": lenses().map { l -> [String: Any] in ["z": l.z, "t": l.t, "on": abs(l.z - zsel) < 0.01] }, "narrow": false, "lh": false,
                                "zr": r4(L.zr), "er": r4(L.er), "bw": 44, "ev": (L.cmp ? "" : "EV ") + Self.fmtEv(ev), "evOn": abs(ev) > 0.01, "evCmp": L.cmp,
                                "cq": ["st": st.dict, "rt": rtd, "lit": 0] as [String: Any], "px": px, "rot": rot, "sh": sheet]
        if sheet == "film" { s["fq"] = ["film": st.film, "iso": st.iso, "fmt": st.fmt, "klip": mode == "KLIP"] as [String: Any] }
        nc.apply(["s": s])
    }
    func toast(_ t: String, _ a: String? = nil, _ act: (() -> Void)? = nil) {
        toastAct = act
        var d: [String: Any] = ["t": t]
        if let a { d["a"] = a }
        nc.apply(["toast": d])
    }

    // MARK: akce z nativního ovládání

    private func op(_ op: String, _ a: Any?, _ b: Any?) {
        switch op {
        case "shown", "pop", "fsWeb": break
        case "menu": sheet = "menu"; push()
        case "film": sheet = "film"; push()
        case "sheet": sheet = (a as? String) ?? ""; push()
        case "zoom": if let z = FilmParams.num(a) { setLens(z) }
        case "ev": if abs(ev) > 0.01 { ev = 0; saveState(); brain(); push(); UIImpactFeedbackGenerator(style: .light).impactOccurred() } else { flipHint() }
        case "mode", "step", "set", "setFilm": coreChanged(nc.core)
        case "shoot": shootFallback()
        case "gal": openGallery()
        case "click": click((a as? String) ?? "")
        case "toast": let f = toastAct; toastAct = nil; f?()
        case "sset": if let k = a as? String { store.set(k, b is NSNull ? nil : b) }
        case "say": toast((a as? String) ?? "")
        case "fav":
            var fav = store.get("fav") as? [String] ?? []
            if fav.contains(st.film) { fav.removeAll { $0 == st.film } } else { fav.insert(st.film, at: 0) }
            store.set("fav", fav); ctlLists(); push()
        case "pp":
            let k = FilmParams.num(a) ?? 0
            if k == 0 { st.iso = "A" } else {
                let want = log2(CamParams.filmIso(st.film) * pow(2, k))
                st.iso = Self.isoStops.min { abs(log2(Double($0)!) - want) < abs(log2(Double($1)!) - want) } ?? "A"
            }
            saveState(); brain(); push(); nc.sheetSwift()
        case "fmt": if let f = a as? String, CamParams.format(f) != nil { st.fmt = f; saveState(); brain(); layout(); nc.sheetSwift() }
        case "tune":
            if let k = a as? String, let r = CamParams.data.frows.first(where: { ($0.first as? String) == k }), r.count >= 5, let sc = FilmParams.num(r[4]), sc != 0 {
                tune(k, (FilmParams.num(b) ?? 0) / sc)
            }
        case "tuneSeg": if let k = a as? String { let v = (b as? String) ?? ""; tune(k, v.isEmpty ? nil : v); UISelectionFeedbackGenerator().selectionChanged() }
        case "tuneDef": var cs = camSet(); cs[st.film] = nil; store.set("camSet", cs); brain(); push(); nc.sheetSwift()
        case "newFilm": toast("Film scan je zatím jen ve webové verzi")
        case "fact": toast("Úpravy vlastních filmů jsou zatím jen ve webové verzi")
        case "menuK":
            switch (a as? String) ?? "" {
            case "gallery": openGallery()
            case "about": ctl?.presentAbout()
            default: break
            }
        default: Ladeni.log("appka bez webu: akce \(op) zatím neumí")
        }
    }
    private func flipHint() { UISelectionFeedbackGenerator().selectionChanged() }
    private func setFilm(_ f: String) { var c = st; c.film = f; coreChanged(c) }
    /// nový stav foťáku z ovládání (režim, pásek, film) → uložit, hledáček, kamera (open gate, mikrofon), rozložení
    private func coreChanged(_ n: CoreSt) {
        let old = st, oldMode = mode
        var c = n
        c.dbl = false; c.timeIdx = 0; if c.fmt == "half" { c.fmt = old.fmt == "half" ? "full" : old.fmt }
        st = c
        if st.film != old.film { UISelectionFeedbackGenerator().selectionChanged() }
        saveState()
        brain()
        if mode != oldMode { syncAudio(); restartIfOg() }
        layout(); ctlLists(); nc.sheetSwift()
    }
    private func tune(_ k: String, _ v: Any?) {
        var cs = camSet(), o = cs[st.film] ?? [:]
        let f = CamSheet.info(st.film, sheetIn()) ?? [:]
        var B = CamSheet.factBase(f)
        for (kk, vv) in (store.get("myDef") as? [String: [String: Any]])?[st.film] ?? [:] { B[kk] = vv }
        if let d = v as? Double, let bd = FilmParams.num(B[k]), abs(d - bd) < 0.005 { o[k] = nil }
        else if let v { o[k] = v } else { o[k] = nil }
        cs[st.film] = o.isEmpty ? nil : o
        store.set("camSet", cs)
        brain(); push()
    }
    private func click(_ id: String) {
        func toggle(_ k: String, _ v: Bool) { store.set(k, !flag(k, v)) }
        if id.hasPrefix("#popQ > :nth-child("), let n = Int(id.dropFirst(19).prefix { $0.isNumber }) {
            st.q = ["p12", "p48", "raw"][max(0, min(2, n - 1))]
        } else if id.hasPrefix("#popFmt > :nth-child("), let n = Int(id.dropFirst(21).prefix { $0.isNumber }) {
            let f = ["full", "tall", "35", "66", "67"][max(0, min(4, n - 1))]
            st.fmt = f
        } else {
            switch id {
            case "#tGrid": st.grid.toggle()
            case "#tTimer": st.timer = st.timer == 0 ? 3 : st.timer == 3 ? 10 : 0
            case "#tMeter": st.zebra = (st.zebra + 1) % 3
            case "#pSun": nc.popOpen = false; sheet = "sun"
            case "#tMic": toggle("nmic", true); audioOn = !audioOn; syncAudioForce()
            case "#t4k": toggle("uhd", false)
            case "#tKeepDng": toggle("keepDng", false)
            case "#tOgF": toggle("ogf", true); ogBad.remove(lens); restartIfOg()
            case "#tOg": toggle("og", false); ogBad.remove(lens); restartIfOg()
            default: break
            }
        }
        saveState(); brain(); layout()
    }
    private func syncAudioForce() { audioOn = !(mode == "KLIP" && flag("nmic", true) && rt.live); syncAudio() }

    // MARK: hledáček: ostření, EV

    private func focus(_ p: CGPoint, lock: Bool) {
        guard rt.live, rt.busy.isEmpty || rt.busy == "clip" else { return }
        let z = max(1, st.vz)
        let x = 0.5 + (Double(p.x) - 0.5) / z, y = 0.5 + (Double(p.y) - 0.5) / z
        cam.focus(x: x, y: y, lock: lock)
        UISelectionFeedbackGenerator().selectionChanged()
    }
    private func evDrag(_ dy: CGFloat, _ end: Bool) {
        if dy == 0 && !end { evT0 = ev; return }
        let steps = (-Double(dy) / 22).rounded()
        var v = max(-3, min(3, evT0 + steps / 3))
        if abs(v) < 0.01 { v = 0 }
        if abs(v - ev) > 0.001 { ev = v; UISelectionFeedbackGenerator().selectionChanged(); brain(); push() }
        if end { saveState() }
    }

    // MARK: spoušť

    func hwShutter() {
        guard screen == "camera", sheet.isEmpty, ctl?.topController() === ctl else { return }
        nc.shoot()
    }
    /// spoušť, kterou NativeShot nevzal: klip, samospoušť, nebo zrovna nejde
    private func shootFallback() {
        if mode == "KLIP" { shootClip(); return }
        if rt.busy == "timer" { countdown?.invalidate(); countdown = nil; rt.busy = ""; touch.count(nil); push(); return }
        guard rt.busy.isEmpty, !NativeShot.shared.busy else { return }
        guard rt.live, rt.nlog else { toast(rt.live ? "Bez Apple Logu appka zatím nefotí" : "Kamera ještě neběží"); return }
        if st.timer > 0 {
            var left = st.timer
            rt.busy = "timer"; touch.count(left); push()
            countdown = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] t in
                guard let self else { t.invalidate(); return }
                left -= 1
                if left > 0 { self.touch.count(left); UISelectionFeedbackGenerator().selectionChanged(); return }
                t.invalidate(); self.countdown = nil; self.touch.count(nil); self.rt.busy = ""; self.push()
                if !NativeShot.shared.shoot(self.st, self.rt, web: true) { self.toast("Teď to nevyfotí") }
            }
            return
        }
        if !NativeShot.shared.shoot(st, rt, web: true) { toast("Teď to nevyfotí") }
    }
    private func cap(_ op: String, _ d: Any?) {
        switch op {
        case "start":
            if (d as? String) == "raw" { rt.busy = "raw"; blur = true; configureVf() }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            flash()
        case "shot":
            rt.busy = ""; startCam()
        case "done":
            rt.busy = ""; blur = false; configureVf()
            if let o = d as? [String: Any], let rec = o["saved"] as? [String: Any] { thumbFrom(rec) }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            if !cam.isOn, screen == "camera" { startCam() }
        case "fail":
            rt.busy = ""; blur = false; configureVf()
            toast((d as? String) ?? "Fotka se nepovedla")
            if !cam.isOn, screen == "camera" { startCam() }
        default: break
        }
        push()
    }
    private func flash() {
        guard let v = ctl?.view else { return }
        let f = UIView(frame: L.vf); f.backgroundColor = .black; f.layer.cornerRadius = 22; f.isUserInteractionEnabled = false
        v.insertSubview(f, aboveSubview: mvf)
        UIView.animate(withDuration: 0.28, delay: 0.05, options: .curveEaseOut, animations: { f.alpha = 0 }) { _ in f.removeFromSuperview() }
    }

    // MARK: klip

    private func shootClip() {
        if rt.busy == "clip" { ctl?.handle(["kind": "clipStop"] as [String: Any]); return }
        if developing { toast("Ještě se vyvolává předchozí klip"); return }
        guard rt.live, rt.nlog, rt.busy.isEmpty else { toast("Kamera ještě neběží"); return }
        guard var P = CamBrain.shared.liveP(eb: Double(cam.ebNow)) else { return }
        P["apl"] = nil
        let iso = st.iso == "A" ? CamParams.filmIso(st.film) : (Double(st.iso) ?? 400)
        let rot = CameraEngine.orient, film = (P["film"] as? String) ?? st.film
        clipN += 1
        let rid = Int64(Date().timeIntervalSince1970 * 1000) * 10 + Int64(clipN % 10)
        var cp = P; cp["film"] = nil; cp["vflash"] = nil
        var N = FilmParams.db.def
        let over: [String: Any] = ["film": "NONE", "str": 0, "grain": 0, "hal": 0, "bloom": 0, "glow": 0, "vig": 0, "cf": film, "clog": false, "crot": rot, "ciso": iso, "cp": cp]
        for (k, v) in over { N[k] = v }
        let save: [String: Any] = ["rid": NSNumber(value: rid), "P": N, "tags": ["klip", "video"]]
        let m: [String: Any] = ["kind": "clip", "id": clipN, "sec": Double(st.clen), "zoom": cam.reqZoom, "ultra": lens == "ultra", "tele": lens == "tele", "same": true,
                                "uhd": flag("uhd", false), "rot": rot, "np": ["P": P, "iso": iso, "apl": 0, "uni": true] as [String: Any], "save": save]
        rt.busy = "clip"; rt.recT = 0; push()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        ctl?.handle(m)
    }
    private func clipEv(_ e: String, _ id: Int, _ d: Any?) {
        if let g = devIds[id] { devEv(e, id, d, g); return }
        switch e {
        case "rec":
            recT0 = Date()
            tick?.invalidate()
            tick = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                guard let self, let t0 = self.recT0, self.rt.busy == "clip" else { return }
                self.rt.recT = Date().timeIntervalSince(t0); self.push()
            }
        case "prog":
            if rt.busy == "clip" { endRec(); developing = true; toast("Vyvolávám klip…") }
            if let p = FilmParams.num(d), p >= 0.99 { developing = false }
        case "ok":
            endRec(); developing = false
            let o = d as? [String: Any] ?? [:]
            if let rec = o["saved"] as? [String: Any] {
                thumbFrom(rec)
                let f = ((rec["P"] as? [String: Any])?["cf"] as? String) ?? st.film
                toast((o["keepErr"] as? Bool) == true ? "Klip hotový, originál se neuložil – film nepůjde změnit" : "Klip hotový · " + f)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } else if let f = o["fail"] as? String {
                toast("Klip se nevyvolal: " + String(f.prefix(60)) + ((o["src"] as? String) != nil ? " – záběr zůstal uložený" : ""))
            } else { toast("Klip se nepodařilo uložit do galerie") }
        case "fail":
            endRec(); developing = false
            toast("Klip se nepovedl: " + ((d as? String) ?? ""))
        default: break
        }
        push()
    }
    /// importované video → klip s filmem z foťáku (vyvolá appka z originálu v ClipStore, uloží rovnou do galerie)
    private var devIds: [Int: GalleryModel] = [:]
    private func developImported(_ src: String, _ dur: Double, _ model: GalleryModel) {
        var P = FilmParams.db.def
        P["film"] = st.film
        for (k, v) in (store.get("myDef") as? [String: [String: Any]])?[st.film] ?? [:] { P[k] = v }
        let iso = CamParams.filmIso(st.film)
        clipN += 1
        let rid = Int64(Date().timeIntervalSince1970 * 1000) * 10 + Int64(clipN % 10)
        var cp = P; cp["film"] = nil
        var N = FilmParams.db.def
        let over: [String: Any] = ["film": "NONE", "str": 0, "grain": 0, "hal": 0, "bloom": 0, "glow": 0, "vig": 0, "cf": st.film, "clog": false, "crot": 0, "ciso": iso, "cp": cp]
        for (k, v) in over { N[k] = v }
        let save: [String: Any] = ["rid": NSNumber(value: rid), "P": N, "tags": ["klip", "video", "import"]]
        devIds[clipN] = model
        ctl?.handle(["kind": "clip", "id": clipN, "src": src, "log": false, "sec": dur, "rot": 0, "np": ["P": P, "iso": iso, "apl": 0.5, "uni": false] as [String: Any], "save": save] as [String: Any])
    }
    private func devEv(_ e: String, _ id: Int, _ d: Any?, _ g: GalleryModel) {
        switch e {
        case "prog": if let p = FilmParams.num(d) { g.say("Vyvolávám video \(Int(p * 100)) %", 30) }
        case "ok":
            devIds[id] = nil
            let o = d as? [String: Any] ?? [:]
            if o["saved"] != nil { g.say("Video hotové · \(st.film)", 2.5) } else {
                g.say("Video se nevyvolalo" + ((o["fail"] as? String).map { ": " + String($0.prefix(50)) } ?? ""), 3.5)
                if let s = o["src"] as? String { ClipStore.remove(s) }
            }
            g.reloadSoon(); loadThumb()
        case "fail": devIds[id] = nil; g.say("Video se nevyvolalo: " + ((d as? String) ?? ""), 3.5)
        default: break
        }
    }
    private func endRec() { tick?.invalidate(); tick = nil; recT0 = nil; rt.recT = 0; if rt.busy == "clip" { rt.busy = "" } }

    // MARK: galerie a editor

    private func thumbFrom(_ rec: [String: Any]) {
        let ref = (rec["blob"] as? [String: Any]) ?? (rec["cframe"] as? [String: Any])
        guard let n = ref?["__n"] as? String, let u = GalleryStore.file(n) else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let im = Self.thumbImage(u)
            DispatchQueue.main.async { self?.nc.thumb = im }
        }
    }
    static func thumbImage(_ u: URL) -> UIImage? {
        guard let s = CGImageSourceCreateWithURL(u as CFURL, nil) else { return nil }
        let o: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 168, kCGImageSourceCreateThumbnailWithTransform: true]
        return CGImageSourceCreateThumbnailAtIndex(s, 0, o as CFDictionary).map { UIImage(cgImage: $0) }
    }
    private func loadThumb() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let arr = (try? JSONSerialization.jsonObject(with: GalleryStore.list())) as? [[String: Any]] else { return }
            let recs = arr.filter { $0["roll"] == nil || $0["roll"] is NSNull }
            let top = recs.max { (FilmParams.num($0["date"]) ?? 0) < (FilmParams.num($1["date"]) ?? 0) }
            DispatchQueue.main.async { if let top { self?.thumbFrom(top) } else { self?.nc.thumb = nil } }
        }
    }
    private func filmsInfo() -> [[String: Any]] {
        CamSheet.films(sheetIn()).map { f -> [String: Any] in
            ["code": f["code"] ?? "", "sub": f["sub"] ?? "", "c": f["c"] ?? [], "v2": (f["v2"] as? Bool) ?? ((FilmParams.num(f["v2"]) ?? 0) != 0), "gl": FilmParams.num(f["gl"]) ?? 0]
        }
    }
    private func openGallery() {
        guard gal == nil, let ctl else { return }
        sheet = ""
        let model = GalleryModel(films: filmsInfo(), pending: Array(pendDel.keys))
        gal = model
        model.onEdit = { [weak self] id in self?.openEditor(id) }
        model.onWeb = { [weak self, weak model] s in if let model { self?.galJS(s, model) } }
        weak var wk: UIViewController?
        model.onClose = { [weak self, weak model] after in
            guard let self else { return }
            if let after, let model { self.galJS(after, model) }
            wk?.dismiss(animated: !(model?.noAnim ?? false))
            self.gal = nil
            self.camScreen(true)
            self.loadThumb()
        }
        let hc = UIHostingController(rootView: GalleryView(model: model))
        hc.view.backgroundColor = .clear
        wk = hc
        hc.modalPresentationStyle = .overFullScreen
        hc.modalTransitionStyle = .crossDissolve
        hc.overrideUserInterfaceStyle = .dark
        ctl.topController().present(hc, animated: true) { [weak self] in self?.camScreen(false) }
    }
    /// foťák na obrazovce (kamera, hledáček, tlačítka hlasitosti) / pod galerií stojí
    private func camScreen(_ on: Bool) {
        screen = on ? "camera" : "gallery"
        ctl?.volCam(on)
        if cam.isOn { cam.pause(!on) } else if on { startCam() }
        configureVf(); push()
    }
    static func rec(_ id: Int) -> [String: Any]? {
        guard let u = GalleryStore.file("\(id).json"), let d = try? Data(contentsOf: u) else { return nil }
        return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
    }
    @discardableResult static func putRec(_ id: Int, _ r: [String: Any]) -> Bool {
        guard let d = try? JSONSerialization.data(withJSONObject: r) else { return false }
        return GalleryStore.putRecord(String(id), data: d)
    }
    private func openEditor(_ id: Int) {
        guard let r = Self.rec(id), let n = ((r["blob"] as? [String: Any])?["__n"] as? String), let url = GalleryStore.file(n) else { gal?.say("Originál fotky chybí"); return }
        let P = (r["P"] as? [String: Any]) ?? [:]
        let ed = CamSheet.ordered((P["film"] as? String) ?? st.film, sheetIn()).map { f -> [String: Any] in
            ["code": f["code"] ?? "", "sub": f["sub"] ?? "", "c": f["c"] ?? [], "v2": (f["v2"] as? Bool) ?? ((FilmParams.num(f["v2"]) ?? 0) != 0), "gl": FilmParams.num(f["gl"]) ?? 0]
        }
        let model: DemoModel = MainActor.assumeIsolated { DemoModel(file: url, P: P, films: ed) }
        let onSave: (String) -> Void = { pj in
            guard let d = pj.data(using: .utf8), let nP = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], var rr = Self.rec(id) else { return }
            let before = (try? JSONSerialization.data(withJSONObject: rr["P"] ?? [:], options: [.sortedKeys])) ?? Data()
            let after = (try? JSONSerialization.data(withJSONObject: nP, options: [.sortedKeys])) ?? Data()
            guard before != after else { return }
            rr["P"] = nP; rr["dirty"] = true
            if !Self.putRec(id, rr) { Ladeni.log("editor bez webu: úpravy \(id) se nezapsaly") }
        }
        MainActor.assumeIsolated {
            model.uni = { _, _, _, done in done(nil) }   // bez webu: hodnoty jen ze Swiftu
            model.onSave = onSave
        }
        weak var wk: UIViewController?
        let hc = UIHostingController(rootView: DemoView(model: model) { [weak self] in wk?.dismiss(animated: true); self?.gal?.reloadSoon() })
        wk = hc
        hc.modalPresentationStyle = .fullScreen
        hc.overrideUserInterfaceStyle = .dark
        ctl?.topController().present(hc, animated: true)
    }
    /// galerie volala web (dřív JS) → vyřídit nativně
    private func galJS(_ s: String, _ model: GalleryModel) {
        func arg() -> String? {
            guard let a = s.range(of: "("), let b = s.range(of: ")", options: .backwards), a.upperBound <= b.lowerBound else { return nil }
            return String(s[a.upperBound..<b.lowerBound])
        }
        let id = arg().flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        if s.contains("__qGalDel"), let id { delLater(id) }
        else if s.contains("__qGalUndo"), let id { pendDel[id]?.cancel(); pendDel[id] = nil }
        else if s.contains("__qGalExported"), let id { if var r = Self.rec(id) { r["dirty"] = false; Self.putRec(id, r) } }
        else if s.contains("__qGalPeek") { camScreen(arg() == "1") }
        else if s.contains("__qGalExport"), let id { exportFile(id, model) }
        else if s.contains("__qGalOld") { model.say("Starý editor je jen ve webové verzi (O appce)") }
        else if s.contains("natPick") { importPhotos(model) }
        else if s.contains("__qGalAdd") { model.reloadSoon() }
        else if s.contains("__qDispoStart") || s.contains("__qDispoEnd") || s.contains("__qRollDone") { toast("Jednorázovka je zatím jen ve webové verzi") }
        else if !s.hasPrefix("0") { Ladeni.log("galerie bez webu: \(s.prefix(80)) neumí") }
    }
    private func delLater(_ id: Int) {
        pendDel[id]?.cancel()
        let w = DispatchWorkItem { [weak self] in
            self?.pendDel[id] = nil
            if let r = Self.rec(id), let c = r["csrc"] as? String { ClipStore.remove(c) }
            GalleryStore.remove(String(id))
            Ladeni.log("galerie bez webu: smazaná \(id)")
            self?.loadThumb()
        }
        pendDel[id] = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 7, execute: w)
    }
    /// export klipu nebo archu (fotky exportuje galerie sama přes FilmShader)
    private func exportFile(_ id: Int, _ model: GalleryModel) {
        guard let r = Self.rec(id) else { return }
        let clip = ((r["clip"] as? [String: Any])?["__n"] as? String).flatMap { GalleryStore.file($0) }
        let img = ((r["blob"] as? [String: Any])?["__n"] as? String).flatMap { GalleryStore.file($0) }
        guard let u = clip ?? img else { model.say("Soubor chybí"); return }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { s in
            guard s == .authorized || s == .limited else { DispatchQueue.main.async { model.say("Qamera nemá povolené ukládání do Fotek") }; return }
            PHPhotoLibrary.shared().performChanges({
                let rq = PHAssetCreationRequest.forAsset()
                rq.addResource(with: clip != nil ? .video : .photo, fileURL: u, options: nil)
            }) { ok, _ in DispatchQueue.main.async { model.say(ok ? "Uloženo do Fotek" : "Uložení do Fotek se nepovedlo"); if ok, var rr = Self.rec(id) { rr["dirty"] = false; Self.putRec(id, rr) } } }
        }
    }
    private var picker: ImportPicker?
    private func importPhotos(_ model: GalleryModel) {
        let ip = ImportPicker()
        picker = ip
        ip.native = true
        var total = 0, vids = 0
        ip.onStart = { n in DispatchQueue.main.async { total = n; model.say("Import 0 / \(n)…", 60) } }
        ip.onItem = { [weak self] it in
            guard (it["video"] as? Bool) == true, let src = it["src"] as? String else { return }
            let dur = FilmParams.num(it["dur"]) ?? 5
            DispatchQueue.main.async { vids += 1; self?.developImported(src, dur, model) }
        }
        ip.onPhase = { i, s, _ in DispatchQueue.main.async { model.say("Import \(i + 1) / \(max(total, i + 1)) · \(s.replacingOccurrences(of: "…", with: ""))…", 60) } }
        ip.onDone = { [weak self] ok, bad, e in
            DispatchQueue.main.async {
                self?.picker = nil
                var t = ok == 1 ? "1 fotka bez filmu" : "\(ok) fotek bez filmu"
                if bad > 0 { t += " · \(bad) se nepovedlo" }
                if vids > 0 { t = "\(ok) položek · videa se vyvolávají s filmem \(self?.st.film ?? "")" }
                if let e, !e.isEmpty, ok == 0 { t = e }
                model.say(t, 3.2); model.reloadSoon()
            }
        }
        ip.present(from: ctl?.topController() ?? UIViewController())
    }
}

/// dotyky v hledáčku (appka bez webu): ťuknutí = ostření, podržení = zámek, svislý tah = EV; kreslí mřížku, rámeček ostření a odpočet
final class NativeTouch: UIView {
    var vf = CGRect.zero { didSet { if vf != oldValue { setNeedsDisplay() } } }
    var grid = false { didSet { if grid != oldValue { setNeedsDisplay() } } }
    var onTap: ((CGPoint) -> Void)?
    var onHold: ((CGPoint) -> Void)?
    var onEv: ((CGFloat, Bool) -> Void)?
    private let box = UIView()
    private let lockL = UILabel()
    private let countL = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear; isOpaque = false; contentMode = .redraw
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(held(_:)))
        hold.minimumPressDuration = 0.55
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        tap.require(toFail: hold)
        addGestureRecognizer(tap); addGestureRecognizer(hold); addGestureRecognizer(pan)
        box.frame = CGRect(x: 0, y: 0, width: 70, height: 70)
        box.layer.borderColor = UIColor(red: 1, green: 0.78, blue: 0.2, alpha: 1).cgColor
        box.layer.borderWidth = 1.5; box.layer.cornerRadius = 4; box.alpha = 0; box.isUserInteractionEnabled = false
        lockL.font = UIFont(name: "Silkscreen-Regular", size: 9) ?? .systemFont(ofSize: 9, weight: .bold)
        lockL.textColor = UIColor(red: 1, green: 0.78, blue: 0.2, alpha: 1); lockL.textAlignment = .center
        lockL.frame = CGRect(x: -40, y: -16, width: 150, height: 12)
        box.addSubview(lockL)
        addSubview(box)
        countL.font = UIFont(name: "Doto-Black", size: 120) ?? .systemFont(ofSize: 110, weight: .heavy)
        countL.textColor = .white; countL.textAlignment = .center; countL.alpha = 0
        countL.layer.shadowColor = UIColor.black.cgColor; countL.layer.shadowOpacity = 0.6; countL.layer.shadowRadius = 10; countL.layer.shadowOffset = .zero
        addSubview(countL)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ p: CGPoint, with e: UIEvent?) -> UIView? { vf.contains(p) ? self : nil }
    override func layoutSubviews() { super.layoutSubviews(); countL.frame = vf }
    override func draw(_ r: CGRect) {
        guard grid, vf.width > 10, let g = UIGraphicsGetCurrentContext() else { return }
        g.setStrokeColor(UIColor.white.withAlphaComponent(0.32).cgColor); g.setLineWidth(1)
        for i in 1...2 {
            let x = vf.minX + vf.width * CGFloat(i) / 3, y = vf.minY + vf.height * CGFloat(i) / 3
            g.move(to: CGPoint(x: x, y: vf.minY)); g.addLine(to: CGPoint(x: x, y: vf.maxY))
            g.move(to: CGPoint(x: vf.minX, y: y)); g.addLine(to: CGPoint(x: vf.maxX, y: y))
        }
        g.strokePath()
    }
    private func rel(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - vf.minX) / max(1, vf.width), y: (p.y - vf.minY) / max(1, vf.height)) }
    private func showBox(_ p: CGPoint, lock: Bool) {
        box.center = p; box.alpha = 1; box.transform = CGAffineTransform(scaleX: 1.4, y: 1.4)
        if !lock { lockL.text = "" }
        UIView.animate(withDuration: 0.25, delay: 0, usingSpringWithDamping: 0.7, initialSpringVelocity: 0, options: [], animations: { self.box.transform = .identity })
        if !lock { UIView.animate(withDuration: 0.4, delay: 1.2, options: [], animations: { self.box.alpha = 0 }) }
    }
    func lockText(_ bits: Int) {
        if bits == 0 { lockL.text = ""; UIView.animate(withDuration: 0.3) { self.box.alpha = 0 }; return }
        var p: [String] = []
        if bits & 2 != 0 { p.append("AE") }
        if bits & 1 != 0 { p.append("AF") }
        if bits & 4 != 0 { p.append("WB") }
        lockL.text = p.joined(separator: " ") + " ZÁMEK"; box.alpha = 1
    }
    func count(_ n: Int?) {
        countL.frame = vf
        guard let n else { UIView.animate(withDuration: 0.2) { self.countL.alpha = 0 }; return }
        countL.text = String(n); countL.alpha = 1; countL.transform = CGAffineTransform(scaleX: 1.3, y: 1.3)
        UIView.animate(withDuration: 0.35) { self.countL.transform = .identity }
    }
    @objc private func tapped(_ g: UITapGestureRecognizer) { let p = g.location(in: self); showBox(p, lock: false); onTap?(rel(p)) }
    @objc private func held(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began else { return }
        let p = g.location(in: self); showBox(p, lock: true); lockL.text = "…"; onHold?(rel(p))
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }
    @objc private func panned(_ g: UIPanGestureRecognizer) {
        let t = g.translation(in: self)
        switch g.state {
        case .began: onEv?(0, false)
        case .changed: if abs(t.y) > abs(t.x) { onEv?(t.y, false) }
        case .ended, .cancelled: onEv?(abs(t.y) > abs(t.x) ? t.y : 0, true)
        default: break
        }
    }
}
