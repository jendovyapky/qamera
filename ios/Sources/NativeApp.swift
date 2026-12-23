import AVFoundation
import ImageIO
import Photos
import SwiftUI
import UIKit

/* Appka bez webu (0.18.126): foťák, galerie a editor jedou jen nativně, WKWebView se vůbec nevytvoří.
   NativeApp drží stav foťáku (CoreSt – ukládá se do QStore), počítá rozložení obrazovky (stejné obdélníky jako dřív web),
   pouští kameru appky (CameraEngine) s hledáčkem v Metalu (MetalViewfinder + CamBrain), fotí přes NativeShot,
   natáčí klip stejnou cestou jako dřív most (AppController.handle s clipSink) a ukládá rovnou do galerie appky.
   Nativní ovládání (NcModel / NcView) dostává stav ve stejném tvaru jako dřív z webu (apply {s}), akce jdou sem (nc.native).
   Dlouhá expozice (FrameStack – snímky sečtené v Metalu na lineárním světle), Half a Double (dvě fotky z logu → Compose) taky v appce.
   Jednorázovka: snímky jdou do zamčené role (pole roll), po ukončení je role v galerii a vyvolá ji DispoArch.
   Zatím bez: recepty, Film scan (ve webové verzi – přepínač v O appce). */
final class NativeApp {
    private weak var ctl: AppController?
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
    private let ghost = UIImageView()          // Double: první snímek jako duch v hledáčku
    private var pair1: (jpg: URL, hl: URL?)?   // Half / Double: první snímek čeká na druhý
    private var stack: FrameStack?
    private var expTimer: Timer?
    private var expFlag = Flag()
    private var expK = 0.0
    private var steady: Steady?
    final class Flag { var v = false }
    static let slowMs: [Int: Double] = [1: 250, 2: 500, 3: 1000, 4: 2000, 5: 4000, 6: 8000, 7: 15000]
    static let slowNames = ["STOPY", "POHYB", "HEDVÁBÍ"]

    struct Lay { var top = CGRect.zero, strip = CGRect.zero, modes = CGRect.zero, bot = CGRect.zero, vf = CGRect.zero, zr = CGRect.zero }
    static let isoStops = ["100", "200", "400", "800", "1600", "3200"]

    init(ctl: AppController, nc: NcModel, mvf: MetalViewfinder, touch: NativeTouch) {
        self.ctl = ctl; self.nc = nc; self.mvf = mvf; self.touch = touch
        QFont.register()
        let lj = (try? JSONSerialization.jsonObject(with: Data(RawCapture.lensJSON().utf8))) as? [String: Any] ?? [:]
        tele = FilmParams.num(lj["tele"]) ?? 0
        hasUltra = AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back) != nil
        if let s = store.get("scans") as? [[String: Any]] { FilmParams.addFilms(s) }
        if let s = store.get("scansOld") as? [[String: Any]] { FilmParams.addFilms(s) } // smazané / přejmenované filmy kvůli starým fotkám
        loadState()
        rt.nat = true; rt.qraw = true; rt.qrawf = true; rt.qclip = true
        nc.native = { [weak self] op, a, b in self?.op(op, a, b) }
        nc.modeFilter = nil
        ghost.isUserInteractionEnabled = false; ghost.contentMode = .scaleAspectFill; ghost.clipsToBounds = true
        ghost.layer.cornerRadius = 20; ghost.alpha = 0; ghost.isHidden = true
        ctl.view.insertSubview(ghost, aboveSubview: mvf)
        nc.menu = [NcMenuItem(k: "gallery", ic: "gallery", l: "Galerie"), NcMenuItem(k: "films", ic: "film", l: "Moje filmy"), NcMenuItem(k: "scan", ic: "ref", l: "Film scan"), NcMenuItem(k: "recipes", ic: "recipe", l: "Recepty"),
                   NcMenuItem(k: "sun", ic: "sun", l: "Světlo dnes"), NcMenuItem(k: "about", ic: "info", l: "O appce")]
        camRecipe = store.get("nc.recipe") as? [String: Any]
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
        touch.onTime = { [weak self] dx, end in self?.timeDrag(dx, end) }
        nc.popExtra = { [weak self] in
            guard let self else { return [] }
            let on = self.flag("nc.spot", false)
            let mi = self.mistIdx()
            let fr = self.lens == "front", tc = self.torchOn
            return [["t": "r", "id": "#tFlip", "ic": "flip", "l": "Kamera", "v": fr ? "PŘEDNÍ" : "ZADNÍ", "on": fr],
                    ["t": "r", "id": "#tTorch", "ic": "flash", "l": "Světlo", "v": tc ? "ZAP" : "VYP", "on": tc],
                    ["t": "r", "id": "#tSpot", "ic": "spot", "l": "Bodové měření", "v": on ? "ZAP" : "VYP", "on": on],
                    ["t": "r", "id": "#tMist", "ic": "mist", "l": "Filtr před objektivem", "v": NativeApp.mists[mi].0, "on": mi > 0]]
        }
        touch.spotMode = flag("nc.spot", false)
        NotificationCenter.default.addObserver(forName: QIntent.note, object: nil, queue: .main) { [weak self] _ in self?.runIntent() }
        NotificationCenter.default.addObserver(forName: FilmShare.toast, object: nil, queue: .main) { [weak self] n in
            guard let self, let t = n.object as? String else { return }
            if let g = self.gal { g.say(t, 3) } else { self.toast(t) }
            self.ctlLists(); self.nc.sheetSwift()
        }
        loadThumb()
        ClipPend.mark(); findOrphans()
        PhoneState.refresh(); PhoneState.readHeat()
        NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in self?.heatChanged() }
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in PhoneState.refresh() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in self?.runPend() }
        // návrat po pádu: appka spadla na popředí (nc.alive zůstal true) → otevřít, kde uživatel byl
        let crashed = (store.get("nc.alive") as? Bool) ?? false
        store.set("nc.alive", true)
        // podruhé za sebou už ne stejná fotka (mohla pád způsobit), potřetí nic
        let tries = crashed ? Int(FilmParams.num(store.get("nc.resumeN")) ?? 0) : 0
        let rs0 = store.get("nc.resume") as? [String: Any]
        store.set("nc.resume", nil); store.set("nc.resumeN", tries + (crashed ? 1 : 0))
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in self?.store.set("nc.resumeN", 0) }
        if crashed, SimShots.name == nil, let rs = rs0, tries < 2 {
            Ladeni.log("návrat po pádu \(tries + 1): \(rs)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.resume(tries == 0 ? rs : ["gal": 1]) }
        } else if crashed { Ladeni.log("návrat po pádu: \(tries + 1). pád za sebou, nic se neotvírá") }
    }
    private func heatChanged() {
        let was = PhoneState.heat
        PhoneState.readHeat()
        guard PhoneState.heat != was else { return }
        Ladeni.log("teplota telefonu: stupeň \(was) → \(PhoneState.heat)")
        if PhoneState.heat == 2, screen == "camera" { toast("Telefon je hodně horký, hledáček zpomalím") }
    }
    /// záběry z minula, ze kterých není klip (appka spadla při vyvolání) → do fronty; bez receptu čekají v Úložišti
    private func findOrphans() {
        let queued = Set(((store.get("nc.clipPend") as? [[String: Any]]) ?? []).compactMap { $0["src"] as? String })
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var add: [[String: Any]] = []
            for s in ClipPend.orphans(queued: queued) {
                if var e = ClipPend.readNote(s), e["np"] != nil, var sv = e["save"] as? [String: Any] {
                    if sv["date"] == nil, let d = (try? FileManager.default.attributesOfItem(atPath: ClipStore.url(s).path))?[.creationDate] as? Date { sv["date"] = NSNumber(value: Int64(d.timeIntervalSince1970 * 1000)) }
                    e["save"] = sv; e["src"] = s; e["n"] = 0; add.append(e)
                }
                else { add.append(["src": s, "log": ClipPend.isLog(s), "n": ClipPend.maxTries]) }
            }
            guard !add.isEmpty else { return }
            DispatchQueue.main.async {
                guard let self else { return }
                let a = (self.store.get("nc.clipPend") as? [[String: Any]]) ?? []
                self.store.set("nc.clipPend", a + add)
                Ladeni.log("nevyvolané záběry z minula: \(add.count)")
                if add.contains(where: { (FilmParams.num($0["n"]) ?? 0) >= Double(ClipPend.maxTries) }) { self.tell("Našel jsem natočený záběr bez klipu – je v galerii: + → Úložiště", 4) }
            }
        }
    }
    private func tell(_ t: String, _ s: Double = 3) { if let g = gal { g.say(t, s) } else { toast(t) } }
    /// Úložiště → nevyvolaný záběr: vyvolat znovu / originál do Fotek / smazat
    private func pendAct(_ src: String, _ op: String) {
        if pendIds.values.contains(src) { tell("Tenhle záběr se právě vyvolává"); return }
        switch op {
        case "dev":
            if pendBusy || developing || !reIds.isEmpty { tell("Ještě se vyvolává jiný klip"); return }
            var a = (store.get("nc.clipPend") as? [[String: Any]]) ?? []
            guard let i = a.firstIndex(where: { ($0["src"] as? String) == src }) else { return }
            var e = a.remove(at: i)
            e["n"] = 0
            if e["np"] == nil || e["save"] == nil { for (k, v) in defaultRecipe(src, log: (e["log"] as? Bool) ?? true) { e[k] = v } }
            a.insert(e, at: 0)
            store.set("nc.clipPend", a)
            tell("Vyvolávám záběr…", 60)
            runPend()
        case "save":
            tell("Ukládám záběr do Fotek…", 60)
            Task { @MainActor in
                let u = ClipStore.url(src)
                let d = (try? FileManager.default.attributesOfItem(atPath: u.path))?[.creationDate] as? Date
                let ok = await GalleryModel.photosAdd(nil, file: u, video: true, date: d)
                self.tell(ok == nil ? "Qamera nemá povolené ukládání do Fotek (Nastavení → Qamera)" : ok == true ? "Záběr je ve Fotkách" : "Uložení do Fotek se nepovedlo")
            }
        case "del":
            dropPend(src); ClipStore.remove(src); PhoneState.refresh()
            Ladeni.log("nevyvolaný záběr \(src.prefix(8)) smazaný")
            tell("Záběr smazaný")
        default: break
        }
    }
    /// záběr bez receptu → film vybraný ve foťáku
    private func defaultRecipe(_ src: String, log: Bool) -> [String: Any] {
        var P = FilmParams.db.def
        for (k, v) in (store.get("myDef") as? [String: [String: Any]])?[st.film] ?? [:] { P[k] = v }
        P["film"] = st.film
        let iso = CamParams.filmIso(st.film)
        var cp = P; cp["film"] = nil
        var N = FilmParams.db.def
        let over: [String: Any] = ["film": "NONE", "str": 0, "grain": 0, "hal": 0, "bloom": 0, "glow": 0, "vig": 0, "cf": st.film, "clog": log, "crot": 0, "ciso": iso, "cp": cp]
        for (k, v) in over { N[k] = v }
        clipN += 1
        var save: [String: Any] = ["rid": NSNumber(value: Int64(Date().timeIntervalSince1970 * 1000) * 10 + Int64(clipN % 10)), "P": N, "tags": log ? ["klip", "video"] : ["klip", "video", "import"]]
        if let d = (try? FileManager.default.attributesOfItem(atPath: ClipStore.url(src).path))?[.creationDate] as? Date { save["date"] = NSNumber(value: Int64(d.timeIntervalSince1970 * 1000)) }
        return ["sec": 60.0, "rot": 0, "np": ["P": P, "iso": iso, "apl": log ? 0.0 : 0.5, "uni": log] as [String: Any], "save": save]
    }
    private func resume(_ rs: [String: Any]) {
        guard gal == nil else { return }
        openGallery()
        gal?.say("Appka minule spadla – vráceno, kde jsi byl", 3)
        if let id = FilmParams.num(rs["ed"]).map({ Int($0) }) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in self?.openEditor(id) }
        }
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
        st.time0 = i("nc.time0", 0); st.slow = i("nc.slow", 0); st.fmt0 = s("nc.fmt0") ?? ""
        if var d = store.get("dispo") as? [String: Any], let f = d["film"] as? String, d["rid"] == nil || d["rid"] is NSNull {
            if FilmParams.num(d["roll"]) == nil { d["roll"] = NSNumber(value: Self.newId(7)); d["n"] = 0; store.set("dispo", d) } // jednorázovka z webové verze: snímky webu v ní nejsou
            rt.dispo = true; st.film = CamSheet.info(f, sheetIn()) != nil ? f : st.film
        }
        ev = FilmParams.num(store.get("nc.ev")) ?? 0
    }
    private func saveState() {
        store.set("film", st.film); store.set("nc.iso", st.iso); store.set("nc.fmt", st.fmt); store.set("nclip", st.nclip)
        store.set("quality", st.q); store.set("clen", st.clen); store.set("nc.grid", st.grid); store.set("nc.timer", st.timer); store.set("nc.zebra", st.zebra)
        store.set("nc.ev", ev)
        store.set("nc.time0", st.timeIdx > 0 ? st.timeIdx : st.time0); store.set("nc.slow", st.slow); store.set("nc.fmt0", st.fmt0)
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
        // odspodu: spoušť 88, režimy 36, žlutý displej 46; na vysokých telefonech je spoušť výš, ať je u palce
        l.top = CGRect(x: 0, y: sT, width: W, height: 44)
        l.bot = CGRect(x: 0, y: H - max(sB, 8) - (H > 840 ? 28 : 6) - 88, width: W, height: 88)
        l.modes = CGRect(x: 0, y: l.bot.minY - 42, width: W, height: 36)
        l.strip = CGRect(x: 0, y: l.modes.minY - 54, width: W, height: 46)
        let y0 = l.top.maxY + 8, y1 = l.strip.minY - 8, aw = W - 24, ah = max(10, y1 - y0)
        let ar = vfAr()
        let vw = min(aw, ah * ar), vh = vw / ar
        l.vf = CGRect(x: ((W - vw) / 2).rounded(), y: (y0 + (ah - vh) / 2).rounded(), width: vw.rounded(), height: vh.rounded())
        let n = CGFloat(lenses().count)
        let zw = n * 44 + max(0, n - 1) * 2 + 6
        l.zr = CGRect(x: l.vf.midX - zw / 2, y: l.vf.maxY - 56, width: zw, height: 44)
        L = l
        touch.vf = l.vf
        touch.grid = st.grid
        ghost.frame = l.vf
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
                       "pw": pw, "ph": ph, "r": 20, "mir": lens == "front", "zoom": st.vz, "blur": blur])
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
    /// během natáčení / dlouhé expozice / RAW se kamera nesmí restartovat (zahodilo by to záběr)
    private func camBusy(_ what: String) -> Bool {
        guard rt.busy == "clip" || rt.busy == "exp" || rt.busy == "raw" || NativeShot.shared.busy else { return false }
        toast(rt.busy == "clip" ? "Během natáčení nejde \(what)" : "Počkej, až se dofotí"); return true
    }
    private func setLens(_ z: Double) {
        if lens == "front" {
            if flag("ffull", false) != (z < 1), camBusy("přepnout objektiv") { return }
            let full = z < 1
            if full != flag("ffull", false) { store.set("ffull", full); zsel = z; startCam() }
            return
        }
        let was = lens
        let nl = z < 1 ? "ultra" : (tele > 1.5 && z >= tele - 0.01 ? "tele" : "wide")
        if nl != was, camBusy("přepnout objektiv") { layout(); return }
        zsel = z
        if z < 1 { lens = "ultra"; st.vz = 1 }
        else if tele > 1.5 && z >= tele - 0.01 { lens = "tele"; st.vz = z / tele }
        else { lens = "wide"; st.vz = 1 }
        if lens != was { blurFor(0.5); startCam() }
        else { if lens == "wide" { cam.setZoom(z) }; configureVf(); brain() }
        layout(); ctlLists()
    }
    func flipCamera() {
        if camBusy("přepnout kameru") { return }
        lens = lens == "front" ? "wide" : "front"; zsel = 1; st.vz = 1
        blurFor(0.5); startCam(); layout()
    }

    // MARK: kamera

    /// screenshoty ze simulátoru (SimShots): otevřít danou obrazovku
    func simShot(_ n: String) {
        SimShots.seed()
        Ladeni.log("simulátor: obrazovka \(n)")
        switch n {
        case "film": op("film", nil, nil)
        case "pop": nc.togglePop()
        case "popklip": nc.act("mode", "KLIP"); DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.nc.togglePop() }
        case "search": openGallery(); DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { if let g = self.gal { g.searchOpen = true; g.query = "gold"; g.colorOpen = true } }
        case "menu": op("menu", nil, nil)
        case "sun": op("sheet", "sun", nil)
        case "klip": nc.act("mode", "KLIP")
        case "cadj": nc.act("mode", "KLIP"); DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.nc.openSheet("cadj") }
        case "long": nc.act("mode", "DLOUHÁ")
        case "gallery": openGallery()
        case "editor", "editfilm", "editadj":
            openGallery()
            let ids = ((try? JSONSerialization.jsonObject(with: GalleryStore.list())) as? [[String: Any]] ?? []).compactMap { FilmParams.num($0["id"]).map { Int($0) } }.sorted()
            UserDefaults.standard.set(n == "editadj" ? 1 : 0, forKey: "demo.tab")
            if let id = ids.first { DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { self.openEditor(id) } }
        case "clipview", "clipframe":
            SimShots.seedClip(); openGallery()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { if let g = self.gal { g.frameOnOpen = n == "clipframe"; g.playing = g.items.first { $0.clip != nil }?.clip } }
        case "clipphoto":
            SimShots.seedClip(); openGallery()
            let cid = gal?.items.first { $0.clip != nil }?.id ?? 0
            DispatchQueue.global(qos: .userInitiated).async {
                do { try ClipFrame.photo(clip: cid, at: 30.5 / 24) } catch { Ladeni.log("fotka z klipu CHYBA: \(error.localizedDescription)") }
                DispatchQueue.main.async { self.gal?.load() }
            }
        case "storage":
            SimShots.seedClip(orphan: true); findOrphans(); openGallery()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.gal?.storageOpen = true }
        case "blob":
            openGallery()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { if let g = self.gal { g.blob = g.items.first { $0.clip == nil && !$0.arch } } }
        case "scan": openFilmScan(ref: SimShots.sampleJPEG())
        case "myfilms": openMyFilms()
        case "about": ctl?.presentAbout()
        case "recipes": openRecipes()
        case "news": ctl?.showNews(force: true)
        default: break
        }
    }
    func start() {
        ctl?.volCam(true)
        layout()
        startCam()
        Ladeni.log("appka bez webu: foťák \(st.film) \(st.fmt) \(mode)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.runIntent() }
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
    private func restartIfOg() { if ogWant != camOg, rt.live, !camBusy("změnit open gate") { blurFor(0.4); startCam() } }
    private func blurFor(_ s: Double) { blur = true; configureVf() }
    private func syncAudio() {
        let want = mode == "KLIP" && flag("nmic", true) && rt.live
        guard want != audioOn else { return }
        audioOn = want
        let c = cam
        ctl?.volRecord(want) { c.setAudio(want) }
    }
    func foreground() {
        store.set("nc.alive", true)
        if screen == "camera" { ctl?.volCam(true); startCam() }
    }
    func background() {
        store.set("nc.alive", false)
        if rt.busy == "exp" { cancelLong() }
        rt.live = false; recT0 = nil; tick?.invalidate(); countdown?.invalidate(); countdown = nil
        if rt.busy == "timer" { rt.busy = "" }
        touch.count(nil)
    }
    /// hodnoty hledáčku (CamBrain → MetalViewfinder)
    /// mist filtry (spektrafilm): název v Pomůckách, P.mist, vysvětlení
    static let mists: [(String, [String: Any]?, String)] = [
        ("VYP", nil, ""),
        ("GLIMMER", ["f": "glim", "s": 0.5], "Glimmerglass ½ – jemná záře kolem světel, ostrost zůstane"),
        ("BPM ½", ["f": "bpm", "s": 0.5], "Black Pro-Mist ½ – filmová záře, černá zůstane černá"),
        ("BPM 1", ["f": "bpm", "s": 1.0], "Black Pro-Mist 1 – silnější záře kolem světel"),
        ("CINE ½", ["f": "cine", "s": 0.5], "CineBloom ½ – široký teplý bloom"),
        ("CINE 1", ["f": "cine", "s": 1.0], "CineBloom 1 – silný snový bloom")]
    func mistIdx() -> Int { min(max(Int(FilmParams.num(store.get("nc.mist")) ?? 0), 0), NativeApp.mists.count - 1) }
    private func brain() {
        CamBrain.shared.setMist(NativeApp.mists[mistIdx()].1)
        var ad: [String: Double] = [:]
        for (k, v) in (store.get("nc.cadj") as? [String: Any]) ?? [:] { if let d = FilmParams.num(v) { ad[k] = d } }
        if nc.cadj != ad { nc.cadj = ad }
        CamBrain.shared.setAdj(mode == "KLIP" ? ad : [:])
        let (pw, ph) = pxSize()
        let cs = camSet()[st.film], md = (store.get("myDef") as? [String: [String: Any]])?[st.film]
        var s: [String: Any] = ["film": st.film, "ev": ev, "iso": st.iso, "fmt": st.fmt]
        if let cs { s["camSet"] = cs }
        if let r = camRecipe?["P"] as? [String: Any] { s["recipe"] = r } else if let md { s["myDef"] = md }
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
            if let i = FilmParams.num(v).map({ Int($0) }), i >= 0, i < films.count, films[i] != st.film { setFilm(films[i]) } // název ukazuje systém u tlačítka, vlastní bublina byla navíc
        case "ev": if let e = FilmParams.num(v) { ev = e; saveState(); brain(); push() }
        case "lens": let ls = lenses(); if let i = FilmParams.num(v).map({ Int($0) }), i >= 0, i < ls.count { setLens(ls[i].z) }
        case "str": if let s = FilmParams.num(v) { tune("str", s / 100) }
        case "aflock": touch.lockText(Int(FilmParams.num(v) ?? 0))
        case "spot": if flag("nc.spot", false), screen == "camera", let e = FilmParams.num(v) { touch.spotValue(e + ev) }
        case "focused": if screen == "camera" { UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.7); touch.focusPulse() }
        default: break
        }
    }

    // MARK: stav pro nativní ovládání (stejný tvar jako dřív webové ncState)

    private func r4(_ r: CGRect) -> [Double] { [Double(r.minX), Double(r.minY), Double(r.width), Double(r.height)] }
    private static func fmtEv(_ v: Double) -> String { abs(v) < 0.01 ? "±0" : (v > 0 ? "+" : "\u{2212}") + String(format: "%.1f", abs(v)).replacingOccurrences(of: ".", with: ",") }
    func push() {
        let rtd: [String: Any] = ["live": rt.live, "nat": true, "nlog": rt.nlog, "front": rt.front, "dispo": rt.dispo, "busy": rt.busy,
                                  "half": pair1 != nil && st.fmt == "half", "dbl1": pair1 != nil && st.dbl,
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
                                "zr": r4(L.zr), "bw": 44, "ev": Self.fmtEv(ev), "evN": ev, "evOn": abs(ev) > 0.01, "tc": torchOn, "fr": lens == "front",
                                "cq": ["st": st.dict, "rt": rtd, "lit": rt.busy == "exp" ? expK : 0] as [String: Any], "px": px, "rot": rot, "sh": sheet]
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
        case "step" where (a as? String) == "ev": setEv(ev + Double((b as? Int) ?? 0) / 3)
        case "set" where (a as? String) == "ev": setEv(Double(((b as? Int) ?? 9) - 9) / 3)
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
        case "cadj":
            store.set("nc.cadj", (a as? [String: Double]) ?? [:])
            brain(); push()
        case "fmt": if let f = a as? String, CamParams.format(f) != nil { st.fmt = f; saveState(); brain(); layout(); nc.sheetSwift() }
        case "tune":
            if let k = a as? String, let r = CamParams.data.frows.first(where: { ($0.first as? String) == k }), r.count >= 5, let sc = FilmParams.num(r[4]), sc != 0 {
                tune(k, (FilmParams.num(b) ?? 0) / sc)
            }
        case "tuneSeg": if let k = a as? String { let v = (b as? String) ?? ""; tune(k, v.isEmpty ? nil : v); UISelectionFeedbackGenerator().selectionChanged() }
        case "tuneDef": var cs = camSet(); cs[st.film] = nil; store.set("camSet", cs); brain(); push(); nc.sheetSwift()
        case "newFilm": sheet = ""; nc.closeSheet(); openFilmScan()
        case "fact": sheet = ""; nc.closeSheet(); openMyFilms()
        case "menuK":
            switch (a as? String) ?? "" {
            case "gallery": openGallery()
            case "about": ctl?.presentAbout()
            case "films": openMyFilms()
            case "scan": openFilmScan()
            case "recipes": openRecipes()
            default: break
            }
        default: Ladeni.log("appka bez webu: akce \(op) zatím neumí")
        }
    }
    private func flipHint() { UISelectionFeedbackGenerator().selectionChanged() }

    // MARK: recepty a Moje filmy (MyFilms.swift)

    /// recept ve foťáku {name, P}; ruční změna filmu ho vypne (jako web S.camRecipe)
    private var camRecipe: [String: Any]?
    private var recipeHold = false
    private func openRecipes() {
        guard let ctl else { return }
        weak var wk: UIViewController?
        let v = RecipeSheet(camera: true, active: camRecipe?["name"] as? String) { [weak self] r, n in
            wk?.dismiss(animated: true)
            self?.useRecipe(r, n)
        }
        let hc = UIHostingController(rootView: v)
        wk = hc
        hc.view.backgroundColor = .clear
        hc.overrideUserInterfaceStyle = .dark
        if let sp = hc.sheetPresentationController { sp.detents = [.medium(), .large()]; sp.prefersGrabberVisible = true; sp.preferredCornerRadius = 28 }
        ctl.topController().present(hc, animated: true)
    }
    private func useRecipe(_ r: [String: Any]?, _ n: String) {
        if rt.dispo { toast("V jednorázovce je film zamčený"); return }
        if let f = r?["film"] as? String, f != "NONE", CamSheet.info(f, sheetIn()) == nil { toast("Film \(f) z receptu už není ve výběru"); return }
        guard let r else {
            camRecipe = nil; store.set("nc.recipe", nil); brain(); push(); toast("Foťák fotí bez receptu"); return
        }
        camRecipe = ["name": n, "P": r]
        store.set("nc.recipe", camRecipe)
        if let f = r["film"] as? String, f != st.film, CamSheet.info(f, sheetIn()) != nil {
            var c = st; c.film = f
            recipeHold = true; coreChanged(c); recipeHold = false
        } else { brain(); push() }
        toast("Foťák fotí s receptem \(n)")
        Ladeni.log("recept ve foťáku: \(n)")
    }
    private func openMyFilms() {
        guard let ctl else { return }
        let m = MyFilmsModel(cur: st.film)
        m.onChange = { [weak self] in
            guard let self else { return }
            self.camRecipe = self.store.get("nc.recipe") as? [String: Any]
            if let f = self.store.get("film") as? String, f != self.st.film, CamSheet.info(f, self.sheetIn()) != nil {
                var c = self.st; c.film = f
                self.recipeHold = ((self.camRecipe?["P"] as? [String: Any])?["film"] as? String) == f // film receptu jen dostal nový kód
                self.coreChanged(c); self.recipeHold = false
            }
            self.ctlLists(); self.push(); self.nc.sheetSwift()
        }
        weak var wk: UIViewController?
        let hc = UIHostingController(rootView: MyFilmsView(model: m) { wk?.dismiss(animated: true) })
        wk = hc
        hc.modalPresentationStyle = .fullScreen
        hc.overrideUserInterfaceStyle = .dark
        ctl.topController().present(hc, animated: true)
    }
    private func openFilmScan(ref: Data? = nil) {
        guard let ctl else { return }
        let m = FilmScanModel()
        if let ref { DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { m.setRef(ref) } }
        m.onSaved = { [weak self] code in
            guard let self else { return }
            self.setFilm(code); self.ctlLists(); self.push(); self.nc.sheetSwift()
            self.toast("Film \(code) uložený a vybraný")
        }
        weak var wk: UIViewController?
        let hc = UIHostingController(rootView: FilmScanView(model: m) { wk?.dismiss(animated: true) })
        wk = hc
        hc.modalPresentationStyle = .fullScreen
        hc.overrideUserInterfaceStyle = .dark
        ctl.topController().present(hc, animated: true)
    }
    private func setFilm(_ f: String) { var c = st; c.film = f; coreChanged(c) }
    /// nový stav foťáku z ovládání (režim, pásek, film) → uložit, hledáček, kamera (open gate, mikrofon), rozložení
    private func coreChanged(_ n: CoreSt) {
        let old = st, oldMode = mode
        st = n
        if rt.dispo, st.film != old.film { st.film = old.film; toast("Film je zamčený v jednorázovce") }
        if pair1 != nil, mode != oldMode {
            dropPair()
            toast(oldMode == "HALF" ? "Rozpracovaná půlka zahozena" : "První snímek Double zahozen")
        }
        if st.film != old.film { UISelectionFeedbackGenerator().selectionChanged() }
        if st.film != old.film, !recipeHold, camRecipe != nil { camRecipe = nil; store.set("nc.recipe", nil); toast("Recept vypnutý") }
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
            if st.fmt != "half" { st.fmt = f } else { st.fmt0 = f }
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
            case "#tFlip": torchOn = false; cam.torch(false); flipCamera()
            case "#tTorch":
                if lens == "front" { toast("Přední kamera světlo nemá") } else { torchOn.toggle(); cam.torch(torchOn) }
            case "#tMist":
                let i = (mistIdx() + 1) % NativeApp.mists.count; store.set("nc.mist", i)
                if i > 0 { toast(NativeApp.mists[i].2) }
            case "#tSpot":
                toggle("nc.spot", false)
                let on = flag("nc.spot", false)
                touch.spotMode = on
                if !on { cam.spotPt = nil; touch.spotAt(nil) } else { toast("Ťukni = změř bod · podrž = zámek expozice podle bodu") }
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
        var x = 0.5 + (Double(p.x) - 0.5) / z; let y = 0.5 + (Double(p.y) - 0.5) / z
        if lens == "front" { x = 1 - x } // hledáček přední kamery je zrcadlený
        let spot = flag("nc.spot", false)
        cam.focus(x: x, y: y, lock: lock, expo: !spot)
        if spot { cam.spotPt = CGPoint(x: x, y: y); touch.spotAt(p) }
        UISelectionFeedbackGenerator().selectionChanged()
    }
    /// EV ze žlutého displeje (po třetinách)
    private func setEv(_ v: Double) {
        let e = max(-3, min(3, (v * 3).rounded() / 3))
        guard abs(e - ev) > 0.001 else { return }
        ev = abs(e) < 0.01 ? 0 : e
        saveState(); brain(); push()
    }
    private func evDrag(_ dy: CGFloat, _ end: Bool) {
        if dy == 0 && !end { evT0 = ev; return }
        let steps = (-Double(dy) / 22).rounded()
        var v = max(-3, min(3, evT0 + steps / 3))
        if abs(v) < 0.01 { v = 0 }
        if abs(v - ev) > 0.001 {
            if v == 0 { UIImpactFeedbackGenerator(style: .medium).impactOccurred() } else { UISelectionFeedbackGenerator().selectionChanged() }
            ev = v; brain(); push()
        }
        touch.showHud("EXPOZICE", Self.fmtEv(ev), pos: Int((ev * 3).rounded()) / 3 + 3, n: 7)
        if end { saveState() }
    }
    /// vodorovný tah v hledáčku: v režimu DLOUHÁ čas expozice (doprava = delší), jinak nic
    private var timeT0 = 1
    private func timeDrag(_ dx: CGFloat, _ end: Bool) {
        guard mode == "DLOUHÁ" else { return }
        let n = CamCore.timeStops.count
        if dx == 0 && !end { timeT0 = max(1, st.timeIdx); return }
        let v = max(1, min(n - 1, timeT0 + Int((Double(dx) / 34).rounded())))
        if v != st.timeIdx { var c = st; c.timeIdx = v; c.time0 = v; coreChanged(c) }
        touch.showHud("ČAS EXPOZICE", CamCore.timeStops[v], pos: v - 1, n: n - 1)
    }

    // MARK: spoušť

    /// Zkratky / Akční tlačítko (QIntents): film, režim, rovnou vyfotit – až je foťák na obrazovce
    func runIntent(_ tries: Int = 0) {
        guard let p = QIntent.pending else { return }
        guard screen == "camera", ctl?.topController() === ctl else { return } // provede se po návratu do foťáku
        QIntent.pending = nil
        if let f = p.film, f != st.film, CamSheet.info(f, sheetIn()) != nil { if !rt.dispo { setFilm(f) } }
        if let m = p.mode, m != mode { nc.act("mode", m) }
        Ladeni.log("zkratka: film \(p.film ?? "-") režim \(p.mode ?? "-") spoušť \(p.shoot)")
        guard p.shoot else { return }
        fireShot(0)
    }
    private func fireShot(_ n: Int) {
        if rt.live, rt.busy.isEmpty { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.hwShutter() }; return }
        if n < 40 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.fireShot(n + 1) } }
    }
    func hwShutter() {
        guard screen == "camera", sheet.isEmpty, ctl?.topController() === ctl else { return }
        nc.shoot()
    }
    /// spoušť, kterou NativeShot nevzal: klip, samospoušť, nebo zrovna nejde
    private func shootFallback() {
        if mode == "KLIP" && !rt.dispo { shootClip(); return }
        if rt.busy == "exp" { cancelLong(); return }
        if rt.busy == "timer" { countdown?.invalidate(); countdown = nil; rt.busy = ""; touch.count(nil); push(); return }
        if NativeShot.shared.busy { if rt.busy != "raw" { toast("Ještě se vyvolává předchozí fotka") }; return }
        guard rt.busy.isEmpty else { return }
        guard rt.live, rt.nlog else { toast(rt.live ? "Bez Apple Logu appka zatím nefotí" : "Kamera ještě neběží"); return }
        if st.timer > 0 {
            var left = st.timer
            rt.busy = "timer"; touch.count(left); push()
            countdown = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] t in
                guard let self else { t.invalidate(); return }
                left -= 1
                if left > 0 { self.touch.count(left); UISelectionFeedbackGenerator().selectionChanged(); return }
                t.invalidate(); self.countdown = nil; self.touch.count(nil); self.rt.busy = ""; self.push()
                if self.screen == "camera", self.gal == nil { self.fire() }
            }
            return
        }
        fire()
    }
    /// skutečná spoušť podle režimu: dlouhá expozice, Half / Double, jinak RAW / fotka z logu
    private func fire() {
        PhoneState.refresh()
        guard PhoneState.photoFits else { toast("V telefonu došlo místo, fotka by se neuložila"); return }
        if rt.dispo { shootDispo(); return }
        if CamCore.path(st, rt) == "long" { shootLong(); return }
        if st.fmt == "half" || st.dbl { shootPair(); return }
        if !NativeShot.shared.shoot(st, rt, web: true) { toast("Teď to nevyfotí") }
    }
    private func cap(_ op: String, _ d: Any?) {
        switch op {
        case "start":
            if (d as? String) == "raw" { rt.busy = "raw"; blur = true; configureVf() }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            flash()
        case "shot":
            rt.busy = ""
            if screen == "camera" { startCam() } // pod galerií kamera stojí, rozjede ji návrat
        case "done":
            rt.busy = ""; blur = false; configureVf()
            if let o = d as? [String: Any], let rec = o["saved"] as? [String: Any] { thumbFrom(rec); Self.dropPv(o["pv"]) }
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
    static func dropPv(_ v: Any?) {
        guard let s = v as? String else { return }
        let n = s.hasPrefix("/__cap/") ? String(s.dropFirst(7)) : s
        try? FileManager.default.removeItem(at: RawCapture.dir.appendingPathComponent(n))
    }

    // MARK: dlouhá expozice (snímky z běžící kamery sečtené v Metalu)

    private func shootLong() {
        guard rt.busy.isEmpty, !developing else { return }
        guard rt.live, rt.nlog else { toast("Kamera ještě neběží"); return }
        let dur = (Self.slowMs[st.timeIdx] ?? 1000) / 1000
        guard let sk = FrameStack.make(size: cam.frameSize, mode: st.slow) else { toast("Dlouhá expozice teď nejde"); return }
        guard var P = CamBrain.shared.liveP(eb: Double(cam.ebNow)) else { return }
        P["apl"] = nil
        let fl = Flag()
        stack = sk; expFlag = fl; expK = 0
        rt.busy = "exp"; push()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if dur >= 4 { toast("Dlouhá expozice: drž telefon v klidu. Spoušť ji zruší.") }
        let t0 = CACurrentMediaTime(), mode = st.slow
        let sd = rt.front ? nil : Steady(), fk = cam.focalK()
        steady = sd
        let sv: [String: Any] = ["ar": CamParams.format(st.fmt)?.ar ?? 0.75, "vz": st.vz, "va": 0, "mir": false, "rot": CameraEngine.orient, "P": P,
                                 "kind": "live", "tags": ["kamera", "dlouha"], "heic": false]
        cam.grab { img in
            if fl.v || CACurrentMediaTime() - t0 > dur + 0.05 { return false }
            let e = img.extent
            let w = fk.flatMap { k in sd?.transform(for: e, f: k * max(e.width, e.height)) }
            sk.add(img, warp: w); return true
        }
        expTimer?.invalidate()
        expTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 20, repeats: true) { [weak self] t in
            guard let self, !fl.v else { t.invalidate(); return }
            let k = min(1, (CACurrentMediaTime() - t0) / dur)
            self.expK = k; self.push()
            guard k >= 1 else { return }
            t.invalidate(); self.expTimer = nil; fl.v = true
            self.cam.grabStop()
            if let s = self.steady { s.stop(); Ladeni.log("dlouhá expozice: gyroskop \(s.frames) snímků, největší posun \(Int(s.maxShift)) px"); self.steady = nil }
            self.finishLong(sk, sv, dur: dur, mode: mode)
        }
    }
    private func cancelLong() {
        expFlag.v = true; expTimer?.invalidate(); expTimer = nil
        cam.grabStop(); stack = nil; expK = 0
        steady?.stop(); steady = nil
        rt.busy = ""; push()
        toast("Expozice zrušená")
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
    private func finishLong(_ sk: FrameStack, _ sv0: [String: Any], dur: Double, mode: Int) {
        rt.busy = "dev"; expK = 1; push()
        clipN += 1
        let rid = Int64(Date().timeIntervalSince1970 * 1000) * 10 + Int64(clipN % 10)
        var sv = sv0; sv["rid"] = NSNumber(value: rid)
        sk.finish { [weak self] lin, n, drop in
            var saved: CaptureSave.Saved?
            var err = "žádný snímek"
            if let lin {
                do {
                    let o = try RawDevelop.develop(image: lin, fixedEV: 0, logOut: true)
                    try? FileManager.default.createDirectory(at: RawCapture.dir, withIntermediateDirectories: true)
                    let id = UUID().uuidString
                    var r = RawCapture.Result(label: "DLOUHÁ", lensZoom: 1, ev: Double(o.ev))
                    try o.jpg.write(to: RawCapture.dir.appendingPathComponent(id + ".jpg")); r.files["jpg"] = id + ".jpg"
                    if let hl = o.hl { try hl.write(to: RawCapture.dir.appendingPathComponent(id + "-hl.png")); r.files["hl"] = id + "-hl.png" }
                    if let lg = o.log { try lg.write(to: RawCapture.dir.appendingPathComponent(id + "-l.heic")); r.files["log"] = id + "-l.heic" }
                    saved = try CaptureSave.save(r, sv, ref: nil, zoom: 1, ultra: false, still: true)
                } catch { err = error.localizedDescription }
            }
            Ladeni.log("dlouhá expozice \(Self.slowNames[max(0, min(2, mode))]) \(dur) s: \(n) snímků, vypadlo \(drop), \(sk.w)x\(sk.h)\(saved == nil ? " CHYBA " + err : "")")
            DispatchQueue.main.async {
                guard let self else { return }
                self.stack = nil; self.expK = 0; self.rt.busy = ""
                if let saved {
                    self.thumbFrom(saved.rec); Self.dropPv(saved.pv)
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                } else { self.toast("Dlouhá expozice se nepovedla: " + String(err.prefix(60))) }
                self.push()
            }
        }
    }

    // MARK: jednorázovka

    static func newId(_ k: Int) -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) * 10 + Int64(k % 10) }
    private func dispoStart(_ film: String, _ dev: String) {
        let f = CamSheet.info(film, sheetIn()) != nil ? film : "P400"
        store.set("dispo", ["film": f, "dev": dev, "rid": NSNull(), "roll": NSNumber(value: Self.newId(7)), "n": 0] as [String: Any])
        dropPair()
        rt.dispo = true
        var c = st
        c.film = f; c.dbl = false; c.nclip = false; c.timeIdx = 0
        if c.fmt == "half" { c.fmt = !c.fmt0.isEmpty && c.fmt0 != "half" ? c.fmt0 : "full" }
        st = c
        saveState(); brain(); syncAudio(); layout(); ctlLists()
        Ladeni.log("jednorázovka v appce: start \(f), vyvolat \(dev)")
        toast("Jednorázovka \(f): fotky se vyvolají druhý den v \(dev)")
    }
    private func dispoEnd() {
        guard let d = store.get("dispo") as? [String: Any] else { return }
        store.set("dispo", nil)
        rt.dispo = false
        let n = Int(FilmParams.num(d["n"]) ?? 0), dev = (d["dev"] as? String) ?? "", film = (d["film"] as? String) ?? st.film
        if n > 0, let roll = FilmParams.num(d["roll"]) {
            var arr = (store.get("rolls") as? [[String: Any]]) ?? []
            let meta = "\(n) \(n < 5 ? "snímky" : "snímků") · \(dev)"
            arr.insert(["id": NSNumber(value: Int64(roll)), "name": "Jednorázovka " + film, "meta": meta, "film": film, "glow": ["#e6493a", "#efa73b"], "lock": true, "dev": dev] as [String: Any], at: 0)
            store.set("rolls", arr)
            toast("Role je zamčená, vyvolá se v \(dev)")
        } else { toast("Jednorázovka ukončená") }
        Ladeni.log("jednorázovka v appce: konec, \(n) snímků")
        loadThumb(); push()
    }
    private func shootDispo() {
        guard rt.busy.isEmpty else { return }
        guard rt.live, rt.nlog else { toast("Kamera ještě neběží"); return }
        guard var d = store.get("dispo") as? [String: Any], let roll = FilmParams.num(d["roll"]) else { rt.dispo = false; push(); return }
        guard var P = CamBrain.shared.liveP(eb: Double(cam.ebNow)) else { return }
        P["apl"] = nil
        clipN += 1
        let rid = Self.newId(clipN)
        let sv: [String: Any] = ["rid": NSNumber(value: rid), "ar": CamParams.format(st.fmt)?.ar ?? 0.75, "vz": st.vz, "va": 0, "mir": false, "rot": 0,
                                 "P": P, "kind": "dispo", "tags": [String](), "heic": false]
        rt.busy = "dispo"; push()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        flash()
        let film = st.film
        cam.still { [weak self] r in
            DispatchQueue.global(qos: .userInitiated).async {
                var ok = false, err = "snímek se nepovedl"
                if case .success(let res) = r {
                    do {
                        let s = try CaptureSave.save(res, sv, ref: nil, zoom: 1, ultra: false, still: true)
                        Self.dropPv(s.pv)
                        var rec = s.rec
                        rec["roll"] = NSNumber(value: Int64(roll))
                        ok = Self.putRec(Int(rid), rec)
                        if !ok { err = "snímek se nezapsal" }
                    } catch { err = error.localizedDescription }
                } else if case .failure(let e) = r { err = e.localizedDescription }
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.rt.busy = ""
                    if ok {
                        let n = Int(FilmParams.num(d["n"]) ?? 0) + 1
                        d["n"] = n
                        if self.store.get("dispo") != nil { self.store.set("dispo", d) }
                        self.toast("Jednorázovka \(film) · \(n)")
                    } else { self.toast("Snímek se nepovedl: " + String(err.prefix(60))) }
                    self.push()
                }
            }
        }
    }

    // MARK: Half a Double (dvě fotky z logu)

    private func shootPair() {
        guard rt.busy.isEmpty else { return }
        guard rt.live, rt.nlog else { toast("Kamera ještě neběží"); return }
        let half = st.fmt == "half", ar = CamParams.format(st.fmt)?.ar ?? 0.75, z = st.vz
        rt.busy = "pair"; push()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        flash()
        cam.still { [weak self] r in DispatchQueue.main.async { self?.pairShot(r, half: half, ar: ar, z: z) } }
    }
    private func pairShot(_ r: Swift.Result<RawCapture.Result, Error>, half: Bool, ar: Double, z: Double) {
        rt.busy = ""
        guard case .success(let res) = r, let jn = res.files["jpg"] else {
            if case .failure(let e) = r { toast("Snímek se nepovedl: " + e.localizedDescription) } else { toast("Snímek se nepovedl") }
            push(); return
        }
        let dir = RawCapture.dir
        let cur: (jpg: URL, hl: URL?) = (dir.appendingPathComponent(jn), res.files["hl"].map { dir.appendingPathComponent($0) })
        guard let first = pair1 else {
            pair1 = cur
            toast(half ? "Půlka políčka hotová, vyfoť druhou" : "První expozice hotová, vyfoť druhou přes ni")
            if !half { showGhost(cur.jpg, ar: ar, z: z) }
            push(); return
        }
        pair1 = nil; showGhost(nil, ar: ar, z: z)
        guard var P = CamBrain.shared.liveP(eb: Double(cam.ebNow)) else { push(); return }
        P["apl"] = nil
        rt.busy = "dev"; push()
        clipN += 1
        let rid = Int64(Date().timeIntervalSince1970 * 1000) * 10 + Int64(clipN % 10)
        let ev = res.ev
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var saved: CaptureSave.Saved?
            var err = "snímek chybí"
            var tmp: [URL] = [first.jpg, cur.jpg]
            if let h = first.hl { tmp.append(h) }
            if let h = cur.hl { tmp.append(h) }
            if let a0 = Compose.load(first.jpg), let b0 = Compose.load(cur.jpg), let a = Compose.crop(a0, ar: ar, z: z), let b = Compose.crop(b0, ar: ar, z: z),
               let c = half ? Compose.half(a, b) : Compose.screen(a, b) {
                let id = UUID().uuidString
                var rr = RawCapture.Result(label: "LOG", lensZoom: 1, ev: ev)
                let ju = dir.appendingPathComponent(id + ".jpg")
                if Compose.write(c, ju, png: false) { rr.files["jpg"] = id + ".jpg"; tmp.append(ju) }
                if let ha = first.hl.flatMap({ Compose.load($0) }), let hb = cur.hl.flatMap({ Compose.load($0) }),
                   let ca = Compose.crop(ha, ar: ar, z: z), let cb = Compose.crop(hb, ar: ar, z: z),
                   let hc = half ? Compose.half(ca, cb, gray: true) : Compose.screen(ca, cb, gray: true) {
                    let hu = dir.appendingPathComponent(id + "-hl.png")
                    if Compose.write(hc, hu, png: true) { rr.files["hl"] = id + "-hl.png"; tmp.append(hu) }
                }
                let sv: [String: Any] = ["rid": NSNumber(value: rid), "ar": Double(c.width) / Double(max(1, c.height)), "vz": 1.0, "va": 0, "mir": false, "rot": 0,
                                         "P": P, "kind": "live", "tags": ["kamera", half ? "half" : "double"], "heic": false]
                if rr.files["jpg"] != nil {
                    do { saved = try CaptureSave.save(rr, sv, ref: nil, zoom: 1, ultra: false, still: true) } catch { err = error.localizedDescription }
                } else { err = "obrázek se nezapsal" }
            }
            for u in tmp { try? FileManager.default.removeItem(at: u) }
            Ladeni.log("\(half ? "half" : "double") v appce\(saved == nil ? " CHYBA " + err : " uloženo")")
            DispatchQueue.main.async {
                guard let self else { return }
                self.rt.busy = ""
                if let saved {
                    self.thumbFrom(saved.rec); Self.dropPv(saved.pv)
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                } else { self.toast((half ? "Half" : "Double") + " se nepovedl: " + String(err.prefix(60))) }
                self.push()
            }
        }
    }
    private func dropPair() {
        if let p = pair1 { try? FileManager.default.removeItem(at: p.jpg); if let h = p.hl { try? FileManager.default.removeItem(at: h) } }
        pair1 = nil; showGhost(nil, ar: 1, z: 1)
    }
    private func showGhost(_ u: URL?, ar: Double, z: Double) {
        guard let u else {
            UIView.animate(withDuration: 0.25, animations: { self.ghost.alpha = 0 }) { _ in if self.pair1 == nil { self.ghost.isHidden = true; self.ghost.image = nil } }
            return
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let im = Compose.load(u).flatMap { Compose.crop($0, ar: ar, z: z) }
            DispatchQueue.main.async {
                guard let self, let im else { return }
                self.ghost.image = UIImage(cgImage: im); self.ghost.isHidden = false
                UIView.animate(withDuration: 0.3) { self.ghost.alpha = 0.38 }
            }
        }
    }

    private func flash() {
        guard let v = ctl?.view else { return }
        let f = UIView(frame: L.vf); f.backgroundColor = .black; f.layer.cornerRadius = 20; f.isUserInteractionEnabled = false
        v.insertSubview(f, aboveSubview: mvf)
        UIView.animate(withDuration: 0.28, delay: 0.05, options: .curveEaseOut, animations: { f.alpha = 0 }) { _ in f.removeFromSuperview() }
    }

    // MARK: klip

    private func shootClip() {
        if rt.busy == "clip" { ctl?.handle(["kind": "clipStop"] as [String: Any]); return }
        if developing { toast("Ještě se vyvolává předchozí klip"); return }
        guard rt.live, rt.nlog, rt.busy.isEmpty else { toast("Kamera ještě neběží"); return }
        let fs = cam.frameSize, uhd = flag("uhd", false)
        let ks = uhd ? 1 : min(1, 1080 / max(1, min(fs.width, fs.height)))
        let fits = PhoneState.clipSeconds(pixels: Double(fs.width * ks * fs.height * ks))
        PhoneState.refresh()
        guard fits >= 3 else { toast("V telefonu není místo na klip"); return }
        let sec = min(Double(st.clen), fits.rounded(.down))
        if sec < Double(st.clen) { toast("Málo místa: klip skončí po \(Int(sec)) s") }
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
        let m: [String: Any] = ["kind": "clip", "id": clipN, "sec": sec, "zoom": cam.reqZoom, "ultra": lens == "ultra", "tele": lens == "tele", "same": true,
                                "uhd": uhd, "rot": rot, "np": ["P": P, "iso": iso, "apl": 0, "uni": true] as [String: Any], "save": save]
        rt.busy = "clip"; rt.recT = 0; push()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        clipReqs[clipN] = m
        ctl?.handle(m)
    }

    // MARK: nevyvolané klipy (originál uložený, vyvolání selhalo) – fronta jako webová clipPend, vyvolá se znovu z originálu

    private var clipReqs: [Int: [String: Any]] = [:]
    private var pendIds: [Int: String] = [:]
    private var pendBusy = false
    private func addPend(_ m: [String: Any], src: String, log: Bool) {
        var e: [String: Any] = ["src": src, "log": log, "n": 0]
        for k in ["sec", "rot", "np", "save"] { if let v = m[k] { e[k] = v } }
        var a = (store.get("nc.clipPend") as? [[String: Any]]) ?? []
        a.removeAll { ($0["src"] as? String) == src }
        a.append(e)
        store.set("nc.clipPend", a)
        Ladeni.log("klip do fronty nevyvolaných \(src.prefix(8)), ve frontě \(a.count)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.runPend() }
    }
    private func runPend() {
        guard !pendBusy, !developing, rt.busy.isEmpty else { return }
        let a = (store.get("nc.clipPend") as? [[String: Any]]) ?? []
        guard let i = a.firstIndex(where: { (FilmParams.num($0["n"]) ?? 0) < Double(ClipPend.maxTries) }), let src = a[i]["src"] as? String else { return }
        guard FileManager.default.fileExists(atPath: ClipStore.url(src).path) else { dropPend(src); return }
        // pokus se počítá předem: když appka při vyvolání spadne, po pár startech se přestane točit dokola
        var b = a, e = a[i]
        let n = Int(FilmParams.num(e["n"]) ?? 0) + 1
        e["n"] = n; b[i] = e
        store.set("nc.clipPend", b)
        pendBusy = true
        clipN += 1
        pendIds[clipN] = src
        var m: [String: Any] = ["kind": "clip", "id": clipN, "src": src, "log": (e["log"] as? Bool) ?? true]
        for k in ["sec", "rot", "np", "save"] { if let v = e[k] { m[k] = v } }
        Ladeni.log("nevyvolaný klip znovu z originálu \(src.prefix(8)), pokus \(n)")
        ctl?.handle(m)
    }
    private func dropPend(_ src: String) {
        var a = (store.get("nc.clipPend") as? [[String: Any]]) ?? []
        a.removeAll { ($0["src"] as? String) == src }
        store.set("nc.clipPend", a.isEmpty ? nil : a)
    }
    private func pendEv(_ e: String, _ id: Int, _ d: Any?, _ src: String) {
        guard e == "ok" || e == "fail" else { return }
        pendIds[id] = nil; pendBusy = false
        if e == "ok", let o = d as? [String: Any], let rec = o["saved"] as? [String: Any] {
            dropPend(src); thumbFrom(rec); gal?.reloadSoon()
            tell("Nevyvolaný klip je hotový"); PhoneState.refresh()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.runPend() }
            return
        }
        let a = (store.get("nc.clipPend") as? [[String: Any]]) ?? []
        let n = a.first { ($0["src"] as? String) == src }.map { Int(FilmParams.num($0["n"]) ?? 0) } ?? 0
        if gal != nil || n >= ClipPend.maxTries { tell("Klip se nedaří vyvolat – záběr je v galerii: + → Úložiště", 4) }
        if n >= ClipPend.maxTries { Ladeni.log("nevyvolaný klip \(src.prefix(8)): \(n) pokusů, automatika stojí") }
    }
    /// změna filmu u hotového klipu: vyvolat znovu z uloženého originálu, záznam (datum, první snímek) zůstane
    private var reIds: Set<Int> = []
    private func redevelopClip(_ id: Int, _ film: String, _ adj: [String: Double], _ model: GalleryModel) {
        if developing || pendBusy || !reIds.isEmpty { model.say("Ještě se vyvolává jiný klip"); return }
        guard let r = Self.rec(id), let src = r["csrc"] as? String, var N = r["P"] as? [String: Any] else { model.say("Klip nemá uložený originál"); return }
        guard FileManager.default.fileExists(atPath: ClipStore.url(src).path) else { model.say("Originál klipu už v telefonu není"); return }
        var cp = (N["cp"] as? [String: Any]) ?? [:]
        for (k, v) in adj { cp[k] = v }       // úpravy klipu (expozice, teplota, kontrast…) = součást receptu
        N["cp"] = cp
        var P = FilmParams.db.def
        for (k, v) in cp { P[k] = v }
        P["film"] = film
        let same = (N["cf"] as? String) == film
        let iso = same ? (FilmParams.num(N["ciso"]) ?? CamParams.filmIso(film)) : CamParams.filmIso(film)
        let tags = (r["tags"] as? [String]) ?? ["klip", "video"]
        let imp = tags.contains("import"), apl = imp ? 0.5 : 0.0
        N["cf"] = film; N["ciso"] = iso
        var save: [String: Any] = ["rid": NSNumber(value: Int64(id)), "P": N, "tags": tags, "re": true]
        if let dt = r["date"] { save["date"] = dt }
        if let c = r["cframe"] as? [String: Any] { save["cframe"] = c }
        clipN += 1
        devIds[clipN] = model; reIds.insert(clipN)
        model.say(adj.isEmpty ? "Vyvolávám klip s \(film)…" : "Vyvolávám klip s úpravami…", 60)
        Ladeni.log("klip \(id) nový film \(film)")
        ctl?.handle(["kind": "clip", "id": clipN, "src": src, "log": (N["clog"] as? Bool) ?? !imp, "sec": 60.0, "rot": Int(FilmParams.num(N["crot"]) ?? 0),
                     "np": ["P": P, "iso": iso, "apl": apl, "uni": apl == 0] as [String: Any], "save": save] as [String: Any])
    }
    private func clipEv(_ e: String, _ id: Int, _ d: Any?) {
        BgDev.shared.event(e, id, d)
        if let g = devIds[id] { devEv(e, id, d, g); return }
        if let s = pendIds[id] { pendEv(e, id, d, s); return }
        if e == "ok" || e == "fail" {
            let m = clipReqs.removeValue(forKey: id)
            // vyvolání selhalo, ale originál je uložený → do fronty, vyvolá se znovu (dřív to dělal web)
            if e == "ok", let o = d as? [String: Any], o["saved"] == nil, let s = o["src"] as? String, let m { addPend(m, src: s, log: (o["log"] as? Bool) ?? true) }
            if e == "ok", (d as? [String: Any])?["saved"] != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.runPend() } }
        }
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
    private func developImported(_ src: String, _ dur: Double, _ model: GalleryModel, _ taken: String?) {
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
        var save: [String: Any] = ["rid": NSNumber(value: rid), "P": N, "tags": ["klip", "video", "import"]]
        let df = DateFormatter(); df.locale = Locale(identifier: "en_US_POSIX"); df.dateFormat = "yyyy:MM:dd HH:mm:ss"
        if let d = taken.flatMap({ df.date(from: $0) }) { save["date"] = NSNumber(value: Int64(d.timeIntervalSince1970 * 1000)) }
        devIds[clipN] = model
        ctl?.handle(["kind": "clip", "id": clipN, "src": src, "log": false, "sec": dur, "rot": 0, "np": ["P": P, "iso": iso, "apl": 0.5, "uni": false] as [String: Any], "save": save] as [String: Any])
    }
    private func devEv(_ e: String, _ id: Int, _ d: Any?, _ g: GalleryModel) {
        switch e {
        case "prog": if let p = FilmParams.num(d) { g.say("Vyvolávám video \(Int(p * 100)) %", 30) }
        case "ok":
            devIds[id] = nil
            let re = reIds.remove(id) != nil
            let o = d as? [String: Any] ?? [:]
            if let rec = o["saved"] as? [String: Any] {
                let f = ((rec["P"] as? [String: Any])?["cf"] as? String) ?? st.film
                g.say(re ? "Klip vyvolaný s \(f)" : "Video hotové · \(f)", 2.5)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } else {
                g.say((re ? "Klip se nevyvolal" : "Video se nevyvolalo") + ((o["fail"] as? String).map { ": " + String($0.prefix(50)) } ?? ""), 3.5)
                if !re, let s = o["src"] as? String { ClipStore.remove(s) } // nový import: originál pryč; u změny filmu originál zůstává
            }
            g.reloadSoon(); loadThumb()
        case "fail": devIds[id] = nil; reIds.remove(id); g.say("Video se nevyvolalo: " + ((d as? String) ?? ""), 3.5)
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
    var torchOn = false
    private func openGallery() {
        guard gal == nil, let ctl else { return }
        if rt.busy == "clip" || rt.busy == "exp" { _ = camBusy("otevřít galerii"); return } // galerie zastaví kameru = zkrátila by záběr
        if rt.busy == "timer" { countdown?.invalidate(); countdown = nil; rt.busy = ""; touch.count(nil); push() } // samospoušť nesmí vyfotit pod galerií
        if torchOn { torchOn = false; cam.torch(false) }
        sheet = ""
        let model = GalleryModel(films: filmsInfo(), pending: Array(pendDel.keys))
        model.native = true
        model.from = nc.galRect; model.fromImg = nc.thumb
        store.set("nc.resume", ["gal": 1])
        model.onClipFilm = { [weak self, weak model] id, f, a in if let model { self?.redevelopClip(id, f, a, model) } }
        model.pendList = { [weak self] in ClipPend.items((self?.store.get("nc.clipPend") as? [[String: Any]]) ?? []) }
        model.onPend = { [weak self] s, op in self?.pendAct(s, op) }
        gal = model
        model.onEdit = { [weak self] id in self?.openEditor(id) }
        model.onWeb = { [weak self, weak model] s in if let model { self?.galJS(s, model) } }
        weak var wk: UIViewController?
        model.onClose = { [weak self, weak model] after in
            guard let self else { return }
            if let after, let model { self.galJS(after, model) }
            wk?.dismiss(animated: !(model?.noAnim ?? false))
            self.gal = nil
            self.store.set("nc.resume", nil)
            self.camScreen(true)
            self.loadThumb()
        }
        let hc = UIHostingController(rootView: GalleryView(model: model))
        hc.view.backgroundColor = .clear
        wk = hc
        hc.modalPresentationStyle = .overFullScreen
        hc.overrideUserInterfaceStyle = .dark
        // bez systémové animace: galerie sama vyroste z náhledu (GalleryView.shown); kamera se zastaví až po doběhnutí
        ctl.topController().present(hc, animated: false) { [weak self] in DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { self?.camScreen(false) } }
    }
    /// foťák na obrazovce (kamera, hledáček, tlačítka hlasitosti) / pod galerií stojí
    private func camScreen(_ on: Bool) {
        screen = on ? "camera" : "gallery"
        ctl?.volCam(on)
        if cam.isOn { cam.pause(!on) } else if on { startCam() }
        configureVf(); push()
        if on { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.runIntent() } }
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
        var P = (r["P"] as? [String: Any]) ?? [:]
        if r["hl"] is [String: Any] { P["_hl"] = true } else { P.removeValue(forKey: "_hl") }
        let ed = CamSheet.ordered((P["film"] as? String) ?? st.film, sheetIn()).map { f -> [String: Any] in
            ["code": f["code"] ?? "", "sub": f["sub"] ?? "", "c": f["c"] ?? [], "v2": (f["v2"] as? Bool) ?? ((FilmParams.num(f["v2"]) ?? 0) != 0), "gl": FilmParams.num(f["gl"]) ?? 0]
        }
        let model: DemoModel = MainActor.assumeIsolated { DemoModel(file: url, P: P, films: ed) }
        let onSave: (String) -> Void = { pj in
            guard let d = pj.data(using: .utf8), var nP = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], var rr = Self.rec(id) else { return }
            nP["_hl"] = nil // jen pomocná značka při kreslení, ne úprava (jinak by žlutý bod dostala i jen otevřená fotka)
            var oP = (rr["P"] as? [String: Any]) ?? [:]; oP["_hl"] = nil
            let before = (try? JSONSerialization.data(withJSONObject: oP, options: [.sortedKeys])) ?? Data()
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
        let fileURL = url, date = Date(timeIntervalSince1970: (FilmParams.num(r["date"]) ?? Date().timeIntervalSince1970 * 1000) / 1000)
        MainActor.assumeIsolated {
            model.shotDate = date
            model.onExported = { if var rr = Self.rec(id) { rr["dirty"] = false; Self.putRec(id, rr) } }
            if let du = GalleryModel.ref(r["dng"]) {
                model.dngData = { [weak self, weak model] in
                    guard let model, let g = self?.gal else { return nil }
                    return await g.dngExport(GalItem(id: id, file: fileURL, P: model.P, film: (model.P["film"] as? String) ?? "NONE", date: date, clip: nil, arch: false, key: "ex\(id)", ar: model.cropAR, dng: du))
                }
            }
            model.onBlob = { [weak self, weak model] in   // Blob karta s aktuálními úpravami editoru
                guard let model, let top = wk else { return }
                let it = GalItem(id: id, file: fileURL, P: model.P, film: (model.P["film"] as? String) ?? "NONE", date: date, clip: nil, arch: false, key: "ed\(id)", ar: model.cropAR)
                weak var bk: UIViewController?
                let bh = UIHostingController(rootView: BlobHost(item: it, gal: self?.gal) { bk?.dismiss(animated: true) }.preferredColorScheme(.dark))
                bk = bh
                bh.modalPresentationStyle = .fullScreen
                bh.overrideUserInterfaceStyle = .dark
                top.present(bh, animated: true)
            }
        }
        store.set("nc.resume", ["ed": id])
        let hc = UIHostingController(rootView: DemoView(model: model) { [weak self] in
            wk?.dismiss(animated: true); self?.gal?.reloadSoon()
            if self?.gal != nil { self?.store.set("nc.resume", ["gal": 1]) } else { self?.store.set("nc.resume", nil) }
        })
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
        else if s.contains("natPick") { importPhotos(model) }
        else if s.contains("__qGalAdd") { model.reloadSoon() }
        else if let r = s.range(of: "__qDispoStart(", options: .backwards) {
            let tail = s[r.upperBound...]
            if let e = tail.firstIndex(of: ")"), let d = ("[" + String(tail[..<e]) + "]").data(using: .utf8), let a = (try? JSONSerialization.jsonObject(with: d)) as? [String], a.count >= 2 {
                dispoStart(a[0], a[1])
            }
        }
        else if s.contains("__qDispoEnd") { dispoEnd() }
        else if s.contains("__qRollDone") { loadThumb() }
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
                if let t = FilmParams.num(r["date"]), t > 1000 { rq.creationDate = Date(timeIntervalSince1970: t / 1000) }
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
            DispatchQueue.main.async { vids += 1; self?.developImported(src, dur, model, it["date"] as? String) }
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
    var vf = CGRect.zero { didSet { if vf != oldValue { setNeedsDisplay(); placeSpot() } } }
    var spotMode = false   // bodové měření: ťuknutí ukáže kroužek s EV místo rámečku ostření
    private let spot = UIView(), spotL = UILabel()
    private var spotRel: CGPoint?
    var grid = false { didSet { if grid != oldValue { setNeedsDisplay() } } }
    var onTap: ((CGPoint) -> Void)?
    var onHold: ((CGPoint) -> Void)?
    var onEv: ((CGFloat, Bool) -> Void)?
    var onTime: ((CGFloat, Bool) -> Void)?   // vodorovný tah (DLOUHÁ = čas); nil = vodorovně nic
    private let box = UIView()
    private let hud = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    private let hudT = UILabel(), hudV = UILabel(), hudS = UILabel()
    private var axis = 0                     // 1 = svisle (EV), 2 = vodorovně (čas)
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
        lockL.font = UIFont(name: "QameraPixel", size: 11) ?? .systemFont(ofSize: 9, weight: .bold)
        lockL.textColor = UIColor(red: 1, green: 0.78, blue: 0.2, alpha: 1); lockL.textAlignment = .center
        lockL.frame = CGRect(x: -40, y: -16, width: 150, height: 12)
        box.addSubview(lockL)
        addSubview(box)
        spot.frame = CGRect(x: 0, y: 0, width: 46, height: 46); spot.isUserInteractionEnabled = false; spot.alpha = 0
        spot.layer.cornerRadius = 23; spot.layer.borderWidth = 1.5; spot.layer.borderColor = UIColor.white.withAlphaComponent(0.9).cgColor
        let dot = UIView(frame: CGRect(x: 21, y: 21, width: 4, height: 4)); dot.backgroundColor = .white; dot.layer.cornerRadius = 2; spot.addSubview(dot)
        spotL.font = UIFont(name: "GeistMono-SemiBold", size: 11) ?? .monospacedSystemFont(ofSize: 11, weight: .semibold)
        spotL.textColor = .white; spotL.textAlignment = .center; spotL.frame = CGRect(x: -57, y: 52, width: 160, height: 14)
        spotL.layer.shadowColor = UIColor.black.cgColor; spotL.layer.shadowOpacity = 0.8; spotL.layer.shadowRadius = 3; spotL.layer.shadowOffset = .zero
        spot.addSubview(spotL)
        addSubview(spot)
        countL.font = UIFont(name: "Doto-Black", size: 120) ?? .systemFont(ofSize: 110, weight: .heavy)
        countL.textColor = .white; countL.textAlignment = .center; countL.alpha = 0
        countL.layer.shadowColor = UIColor.black.cgColor; countL.layer.shadowOpacity = 0.6; countL.layer.shadowRadius = 10; countL.layer.shadowOffset = .zero
        addSubview(countL)
        // ukazatel při tahu: co se mění, velká hodnota a stupnice (bez okna přes hledáček – malý a jen během tahu)
        hud.layer.cornerRadius = 18; hud.clipsToBounds = true; hud.alpha = 0; hud.isUserInteractionEnabled = false
        hudT.font = UIFont(name: "QameraPixel", size: 11) ?? .systemFont(ofSize: 9, weight: .bold)
        hudT.textColor = UIColor.white.withAlphaComponent(0.6); hudT.textAlignment = .center
        hudV.font = UIFont(name: "Doto-Black", size: 40) ?? .systemFont(ofSize: 36, weight: .heavy)
        hudV.textColor = UIColor(red: 1, green: 0.78, blue: 0.2, alpha: 1); hudV.textAlignment = .center
        hudS.font = UIFont(name: "GeistMono-Regular", size: 11) ?? .monospacedSystemFont(ofSize: 11, weight: .regular)
        hudS.textAlignment = .center
        for l in [hudT, hudV, hudS] { hud.contentView.addSubview(l) }
        addSubview(hud)
    }
    required init?(coder: NSCoder) { fatalError() }
    /// t = co se mění, v = hodnota, pos / n = poloha na stupnici (tečky)
    func showHud(_ t: String, _ v: String, pos: Int, n: Int) {
        let w: CGFloat = 176, h: CGFloat = 104
        hud.frame = CGRect(x: vf.midX - w / 2, y: vf.minY + 18, width: w, height: h)
        hudT.frame = CGRect(x: 0, y: 12, width: w, height: 12)
        hudV.frame = CGRect(x: 0, y: 26, width: w, height: 48)
        hudS.frame = CGRect(x: 0, y: 76, width: w, height: 16)
        hudT.text = t; hudV.text = v
        let s = NSMutableAttributedString()
        for i in 0..<n {
            let on = i == pos, mid = i == n / 2 && n % 2 == 1
            s.append(NSAttributedString(string: on ? "●" : mid ? "|" : "·", attributes: [.foregroundColor: on ? UIColor(red: 1, green: 0.78, blue: 0.2, alpha: 1) : UIColor.white.withAlphaComponent(0.45)]))
            if i < n - 1 { s.append(NSAttributedString(string: " ")) }
        }
        hudS.attributedText = s
        hud.layer.removeAllAnimations()
        if hud.alpha < 1 {
            hud.transform = CGAffineTransform(scaleX: 0.9, y: 0.9)
            UIView.animate(withDuration: 0.22, delay: 0, usingSpringWithDamping: 0.75, initialSpringVelocity: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: { self.hud.alpha = 1; self.hud.transform = .identity })
        }
    }
    /// kroužek bodového měření (bod v hledáčku 0…1, nil = schovat)
    func spotAt(_ r: CGPoint?) {
        spotRel = r
        guard r != nil else { UIView.animate(withDuration: 0.25) { self.spot.alpha = 0 }; return }
        placeSpot(); spotL.text = "…"; spot.alpha = 1
        spot.transform = CGAffineTransform(scaleX: 1.35, y: 1.35)
        UIView.animate(withDuration: 0.3, delay: 0, usingSpringWithDamping: 0.7, initialSpringVelocity: 0, options: [.allowUserInteraction], animations: { self.spot.transform = .identity })
    }
    private func placeSpot() {
        guard let r = spotRel else { return }
        spot.center = CGPoint(x: vf.minX + r.x * vf.width, y: vf.minY + r.y * vf.height)
    }
    /// EV bodu ve výsledné fotce proti střední šedé
    func spotValue(_ v: Double) {
        guard spotRel != nil else { return }
        let w = v >= 3 ? "BÍLÁ" : v >= 1.7 ? "SVĚTLA" : v > -1.7 ? "STŘED" : v > -3.5 ? "STÍNY" : "ČERNÁ"
        let n = (abs(v) < 0.05 ? "±0,0" : (v > 0 ? "+" : "\u{2212}") + String(format: "%.1f", abs(v)).replacingOccurrences(of: ".", with: ","))
        spotL.text = n + " EV · " + w
    }
    /// doostřeno: rámeček (nebo kroužek bodu) krátce cukne
    func focusPulse() {
        let v = spotMode && spotRel != nil ? spot : box
        guard v.alpha > 0.05 else { return }
        v.transform = CGAffineTransform(scaleX: 0.86, y: 0.86)
        UIView.animate(withDuration: 0.35, delay: 0, usingSpringWithDamping: 0.5, initialSpringVelocity: 0, options: [.allowUserInteraction], animations: { v.transform = .identity })
    }
    func hideHud() {
        UIView.animate(withDuration: 0.35, delay: 0.7, options: [.beginFromCurrentState, .allowUserInteraction], animations: { self.hud.alpha = 0 })
    }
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
    @objc private func tapped(_ g: UITapGestureRecognizer) { let p = g.location(in: self); if !spotMode { showBox(p, lock: false) }; onTap?(rel(p)) }
    @objc private func held(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began else { return }
        let p = g.location(in: self); showBox(p, lock: true); lockL.text = "…"; onHold?(rel(p))
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }
    @objc private func panned(_ g: UIPanGestureRecognizer) {
        let t = g.translation(in: self)
        switch g.state {
        case .began: axis = 0; onEv?(0, false); onTime?(0, false)
        case .changed:
            if axis == 0, max(abs(t.x), abs(t.y)) > 8 { axis = abs(t.y) >= abs(t.x) || onTime == nil ? 1 : 2 }
            if axis == 1 { onEv?(t.y, false) } else if axis == 2 { onTime?(t.x, false) }
        case .ended, .cancelled:
            if axis == 1 { onEv?(t.y, true) } else if axis == 2 { onTime?(t.x, true) }
            axis = 0; hideHud()
        default: break
        }
    }
}
