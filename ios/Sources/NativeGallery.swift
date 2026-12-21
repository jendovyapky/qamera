import SwiftUI
import AVKit
import ImageIO
import CoreImage
import Photos

/* Nativní galerie (krok 3 k appce bez webu): čte záznamy přímo z GalleryStore (Library/Application Support/Galerie),
   náhledy s filmem počítá FilmShader v Metalu (stejné hodnoty jako editor, FilmParams) a ukládá je do Caches/qthumb
   (klíč = úpravy + soubor originálu → po úpravě se náhled přepočítá sám). Ťuknutí = nativní editor (přes web kvůli uložení
   do paměti webu), klip = přehrávač, arch = celá obrazovka. Co ještě umí jen web (import, jednorázovka, arch, export, starý
   editor), jde přes most – galerie se zavře a web to udělá nad foťákem. Bez masek a hloubky v náhledech (počítají se v editoru). */
struct GalItem: Identifiable {
    let id: Int
    let file: URL
    let P: [String: Any]
    let film: String
    let date: Date
    let clip: URL?
    let arch: Bool
    let key: String
    var ar: CGFloat
    var dng: URL? = nil
    var csrc = false      // klip má uložený originál → jde změnit film
}

final class GalleryModel: ObservableObject {
    @Published var items: [GalItem] = []
    @Published var filter: String?
    @Published var thumbs: [Int: UIImage] = [:]
    private var tkey: [Int: String] = [:]       // pro jaké úpravy je náhled
    @Published var toast: String?
    @Published var undoAct: (() -> Void)?   // VRÁTIT v toastu (smazání, DNG, originály klipů)
    @Published var selMode = "arch"          // arch = výběr na arch, bulk = výběr víc fotek (export, vložit úpravy, smazat)
    @Published var storageOpen = false
    @Published var clipFilmFor: GalItem?
    var pickOnOpen = false                   // „Změnit film“ z nabídky → prohlížeč klipu rovnou s výběrem filmu
    var onClipFilm: ((Int, String, [String: Double]) -> Void)? // změna filmu u klipu (NativeApp vyvolá znovu z originálu)
    var pendList: (() -> [ClipPend.Item])?   // nevyvolané záběry (Úložiště)
    var onPend: ((String, String) -> Void)?
    var frameOnOpen = false                  // „Fotka z klipu“ z nabídky → prohlížeč rovnou s výběrem snímku
    var filmOrder: [String] = []
    var native = false                       // appka bez webu: akce galerie zapisuje sama (kopírovat / vložit, DNG, výběr, úložiště)
    @Published var playing: URL?
    @Published var blob: GalItem?      // otevřená Blob karta
    @Published var full: UIImage?
    // jednorázovka a arch (DispoArch.swift)
    @Published var rolls: [Roll] = []
    @Published var dispoFilm: String?
    @Published var sel: [Int]?
    @Published var devState: DevState?
    var busy = false
    // hledání podle barvy (ColorSearch): otisk z náhledu (s filmem, jako web z ph.thumb), klíč = úpravy
    @Published var color: QColor?
    @Published var colorOpen = false
    @Published var cidx: [Int: ColIdx] = [:]
    private var ckey: [Int: String] = [:]
    let films: [String: (sub: String, colors: [Color])]
    var onEdit: ((Int) -> Void)?
    var onWeb: ((String) -> Void)?      // JS pro web (starý editor, export, smazat, vrátit, přidat)
    var onClose: ((String?) -> Void)?
    var noAnim = false
    var from = CGRect.zero           // náhled galerie ve foťáku (globálně) – galerie se z něj rozevře a zpět do něj zavře
    var fromImg: UIImage?
    private var pending: Set<Int> = []
    private var queued: Set<Int> = []
    let q = DispatchQueue(label: "qamera.gallery.thumbs", qos: .utility)
    private let off = OffRenderer()
    static let cache: URL = {
        let u = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("qthumb", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true); return u
    }()

    init(films: [[String: Any]], pending: [Int] = []) {
        self.pending = Set(pending)
        var f: [String: (String, [Color])] = [:]
        for x in films { if let c = x["code"] as? String { f[c] = ((x["sub"] as? String) ?? "", ((x["c"] as? [String]) ?? []).map { Color(hex: $0) }) } }
        self.films = f.mapValues { (sub: $0.0, colors: $0.1) }
        filmOrder = films.compactMap { $0["code"] as? String }.filter { $0 != "NONE" }
        QFont.register()
        load(); loadRolls()
    }

    static func num(_ v: Any?) -> Double? { (v as? Double) ?? (v as? NSNumber)?.doubleValue }
    static func ref(_ v: Any?) -> URL? { ((v as? [String: Any])?["__n"] as? String).flatMap { GalleryStore.file($0) } }

    static func item(_ r: [String: Any]) -> GalItem? {
        guard let idn = Self.num(r["id"]) else { return nil }
        let clip = Self.ref(r["clip"]), arch = (r["kind"] as? String) == "arch"
        guard let file = Self.ref(r["blob"]) ?? Self.ref(r["cframe"]) else { return nil }
        var P = (r["P"] as? [String: Any]) ?? [:]
        if r["hl"] != nil { P["_hl"] = true } else { P.removeValue(forKey: "_hl") } // záře se skutečnými světly jako v hledáčku a editoru
        let pj = (try? JSONSerialization.data(withJSONObject: P, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) } ?? ""
        let film = arch ? "ARCH" : clip != nil ? (((P["cf"] as? String) ?? (P["film"] as? String)) ?? "") : ((P["film"] as? String) ?? "")
        var ar: CGFloat = 0.75
        let c = (P["crop"] as? [String: Any]) ?? [:]
        if clip == nil, !arch, let a = Self.num(c["ar"]), a > 0 { ar = CGFloat(a) }
        else if let s = CGImageSourceCreateWithURL(file as CFURL, nil), let pr = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
                let w = Self.num(pr[kCGImagePropertyPixelWidth]), let h = Self.num(pr[kCGImagePropertyPixelHeight]), h > 0 {
            let o = Int(Self.num(pr[kCGImagePropertyOrientation]) ?? 1)
            ar = CGFloat(o >= 5 ? h / w : w / h)
        }
        return GalItem(id: Int(idn), file: file, P: P, film: film, date: Date(timeIntervalSince1970: (Self.num(r["date"]) ?? 0) / 1000), clip: clip, arch: arch,
                       key: Self.hash(pj + file.lastPathComponent), ar: max(0.3, min(3, ar)), dng: Self.ref(r["dng"]), csrc: r["csrc"] is String)
    }

    func load() {
        let t0 = Date()
        guard let arr = (try? JSONSerialization.jsonObject(with: GalleryStore.list())) as? [[String: Any]] else { items = []; return }
        var out: [GalItem] = []
        for r in arr {
            guard r["roll"] == nil || r["roll"] is NSNull else { continue } // snímky jednorázovky / role ne
            guard let it = Self.item(r), !pending.contains(it.id) else { continue }
            out.append(it)
        }
        let old = Dictionary(items.map { ($0.id, $0.key) }, uniquingKeysWith: { a, _ in a })
        for it in out where old[it.id] != nil && old[it.id] != it.key { want(it) } // po úpravě nový náhled (starý zůstává do té doby)
        items = out.sorted { $0.date > $1.date }
        Ladeni.log("nativní galerie: \(items.count) fotek, \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
    }

    /// co umí export v appce (Metal, jako nativní editor) – zbytek exportuje web (webové ndemoOk)
    static func nativeOk(_ P: [String: Any]) -> Bool {
        func t(_ v: Any?) -> Bool { if let b = v as? Bool { return b }; if let n = num(v) { return n != 0 }; if let s = v as? String { return !s.isEmpty }; return v != nil && !(v is NSNull) }
        let f = FilmParams.film(P["film"] as? String) ?? [:], dep = P["depth"] as? [String: Any]
        if t((P["dx"] as? [String: Any])?["other"]) || t(P["lidar"]) || t((P["style"] as? [String: Any])?["type"]) || t(P["frame"]) || t(P["tr"]) { return false }
        if t(f["scan"]) { return false }
        if let d = dep, !["bokeh", "fog", "hal", "map"].contains((d["mode"] as? String) ?? "") { return false }
        return true
    }
    @Published var exporting = false
    private var exportModel: DemoModel?
    /// Export fotky v appce: vyvolá ji FilmShader jako Export v editoru (masky, hloubka, ořez) a uloží rovnou do Fotek s klíčovými slovy
    @MainActor func export(_ it: GalItem) {
        let photoOk = it.clip == nil && !it.arch && Self.nativeOk(it.P)
        guard photoOk || (native && (it.clip != nil || it.arch)) else { onClose?("window.__qGalExport && __qGalExport(\(it.id))"); return }
        guard !exporting else { return }
        exporting = true; say("Exportuju…", 30)
        Task { @MainActor in
            let ok = await self.exportOne(it)
            self.exporting = false
            if let ok { self.say(ok ? "Uloženo do Fotek" : "Uložení do Fotek se nepovedlo") }
        }
    }
    /// jedna položka do Fotek: fotka přes FilmShader (jako Export v editoru), klip a arch jako soubor. nil = Fotky nepovolené
    @MainActor func exportOne(_ it: GalItem) async -> Bool? {
        var ok: Bool?
        if it.clip != nil || it.arch {
            ok = await Self.photosAdd(nil, file: it.clip ?? it.file, video: it.clip != nil, date: it.date)
        } else {
            guard Self.nativeOk(it.P) else { return false }
            let film = (it.P["film"] as? String) ?? "", sub = films[film]?.sub ?? ""
            var d: Data? = nil
            if native, it.dng != nil { d = await dngExport(it) }
            if d == nil {
                let m = DemoModel(file: it.file, P: it.P, films: []); exportModel = m
                d = await m.exportJPEG()
                exportModel = nil
            }
            guard let d else { return false }
            var kw = ["Qamera"]; if !film.isEmpty, film != "NONE" { kw.append(film); if !sub.isEmpty { kw.append(sub) } }
            let data = AppController.tagged(d, kw: kw, date: it.date)
            ok = await Self.photosAdd(data, file: nil, video: false, date: it.date)
            Ladeni.log("export z galerie \(it.id): \(ok == true ? "ok" : "chyba") \(data.count / 1000) kB")
        }
        if ok == nil { say("Qamera nemá povolené ukládání do Fotek (Nastavení → Qamera)", 3.5) }
        if ok == true { UINotificationFeedbackGenerator().notificationOccurred(.success); onWeb?("window.__qGalExported && __qGalExported(\(it.id))") }
        return ok
    }
    /// uložit do Fotek (data nebo soubor); nil = bez povolení
    static func photosAdd(_ data: Data?, file: URL?, video: Bool, date: Date? = nil) async -> Bool? {
        await withCheckedContinuation { (k: CheckedContinuation<Bool?, Never>) in
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { st in
                guard st == .authorized || st == .limited else { k.resume(returning: nil); return }
                PHPhotoLibrary.shared().performChanges({
                    let rq = PHAssetCreationRequest.forAsset()
                    if let date, date.timeIntervalSince1970 > 1 { rq.creationDate = date }   // datum focení, ne exportu
                    if let data { rq.addResource(with: .photo, data: data, options: nil) }
                    else if let file { rq.addResource(with: video ? .video : .photo, fileURL: file, options: nil) }
                }) { ok, _ in k.resume(returning: ok) }
            }
        }
    }

    static func hash(_ s: String) -> String { var h: UInt64 = 5381; for b in s.utf8 { h = (h &* 33) ^ UInt64(b) }; return String(h, radix: 36) }

    var shown: [GalItem] {
        let base = filter == nil ? items : items.filter { $0.film == filter }
        guard let C = color else { return base }
        return ColorSearch.matches(base.map { cidx[$0.id] }, C).map { base[$0] }
    }
    /// barva vybraná → otisky všech fotek (náhledy jsou většinou v cache na disku)
    func setColor(_ C: QColor?) {
        color = C
        if C != nil { for it in items where ckey[it.id] != it.key { want(it) } }
    }
    var filmCounts: [(String, Int)] {
        var d: [String: Int] = [:]; for i in items where !i.film.isEmpty && i.film != "NONE" && i.film != "ARCH" { d[i.film, default: 0] += 1 }
        return d.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
    }

    /// náhled: z cache, jinak vykreslit s filmem (na pozadí, jeden po druhém)
    func want(_ it: GalItem) {
        guard tkey[it.id] != it.key, !queued.contains(it.id) else { return }
        queued.insert(it.id)
        let cu = Self.cache.appendingPathComponent("\(it.id)-\(it.key).jpg")
        q.async { [weak self] in
            guard let self else { return }
            var img: UIImage? = (try? Data(contentsOf: cu)).flatMap { UIImage(data: $0) }
            if img == nil {
                img = self.renderItem(it)
                if let d = img?.jpegData(compressionQuality: 0.85) {
                    for n in ((try? FileManager.default.contentsOfDirectory(atPath: Self.cache.path)) ?? []) where n.hasPrefix("\(it.id)-") { try? FileManager.default.removeItem(at: Self.cache.appendingPathComponent(n)) }
                    try? d.write(to: cu)
                }
            }
            let ci = img?.cgImage.flatMap { ColorSearch.ci($0) }
            DispatchQueue.main.async {
                self.queued.remove(it.id)
                if let img { self.thumbs[it.id] = img; self.tkey[it.id] = it.key }
                if let ci { self.cidx[it.id] = ci; self.ckey[it.id] = it.key }
            }
        }
    }
    /// úpravy, které umí jen editor (masky, štětec, hloubka, Fusion) → Blob karta a arch je musí kreslit přes DemoModel
    static func needsFull(_ P: [String: Any]) -> Bool {
        if let m = P["mask"] as? [String: Any], !m.isEmpty { return true }
        if let s = P["mstroke"] as? [String: Any], !s.isEmpty { return true }
        if let d = P["depth"] as? [String: Any], (d["mode"] as? String).map({ !$0.isEmpty && $0 != "off" }) ?? false { return true }
        return (num(P["tf"]) ?? 0) > 0
    }
    func renderItem(_ it: GalItem, side: Int = 480, full: Bool = false) -> UIImage? {
        if full, it.clip == nil, !it.arch, Self.needsFull(it.P), !Thread.isMainThread {
            let sem = DispatchSemaphore(value: 0); var out: UIImage?
            Task { @MainActor in
                let m = DemoModel(file: it.file, P: it.P, films: [])
                out = await m.renderImage(side); sem.signal()
            }
            if sem.wait(timeout: .now() + 40) == .success, let out { return out }
        }
        guard let base = DemoModel.load(it.file, max(640, side)), let cg = base.cgImage else { return nil }
        if it.clip != nil || it.arch { return base }
        let c = (it.P["crop"] as? [String: Any]) ?? [:]
        let crop: [String: Double] = ["ar": Self.num(c["ar"]) ?? 0, "s": Self.num(c["s"]) ?? 1, "x": Self.num(c["x"]) ?? 0, "y": Self.num(c["y"]) ?? 0, "rot": Self.num(c["rot"]) ?? 0]
        let S = Double(side), tw = it.ar >= 1 ? side : max(2, Int((S * Double(it.ar)).rounded())), th = it.ar >= 1 ? max(2, Int((S / Double(it.ar)).rounded())) : side
        let src = CropMath.apply(CIImage(cgImage: cg), crop, Double(tw), Double(th))
        let iso = FilmParams.num(FilmParams.film(it.P["film"] as? String)?["iso"]) ?? 0
        guard var u = FilmParams.uniforms(it.P, w: tw, h: th, iso: iso > 0 ? iso : 400, seed: 7, hasE: false) else { return UIImage(cgImage: CIContext().createCGImage(src, from: CGRect(x: 0, y: 0, width: tw, height: th)) ?? cg) }
        u["wide"] = it.file.lastPathComponent.contains("-blobp3-")
        return off.image(src, u, tw, th, still: true)
    }

    /// první snímek klipu v daném filmu (výběr filmu v prohlížeči klipu) – stejný recept jako při vyvolání, jen jiný film
    func clipPreview(_ it: GalItem, _ film: String, side: Int, adj: [String: Double] = [:]) -> UIImage? {
        guard let r = NativeApp.rec(it.id), let cf = Self.ref(r["cframe"]),
              let s = CGImageSourceCreateWithURL(cf as CFURL, nil),
              let pr = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
              let w = (pr[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue, let h = (pr[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue, w > 0, h > 0 else { return nil }
        var P = FilmParams.db.def
        for (k, v) in ((it.P["cp"] as? [String: Any]) ?? [:]) { P[k] = v }
        P["film"] = film
        for (k, v) in adj { P[k] = v }
        P["crop"] = ["ar": 0, "s": 1, "x": 0, "y": 0, "rot": 0] as [String: Any]
        let fake = GalItem(id: it.id, file: cf, P: P, film: film, date: it.date, clip: nil, arch: false, key: "", ar: CGFloat(w / h))
        return renderItem(fake, side: side)
    }

    /// po zavření editoru: web zapisuje úpravy do úložiště asynchronně → načíst chvíli potom (a ještě jednou pro jistotu)
    func reloadSoon() {
        for d in [0.6, 1.8] { DispatchQueue.main.asyncAfter(deadline: .now() + d) { [weak self] in withAnimation(.easeOut(duration: 0.25)) { self?.load() } } }
    }

    func delete(_ it: GalItem) { deleteMany([it.id]) }
    func deleteMany(_ ids: [Int]) {
        guard !ids.isEmpty else { return }
        let set = Set(ids)
        pending.formUnion(set)
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { items.removeAll { set.contains($0.id) } }
        for id in ids { onWeb?("window.__qGalDel && __qGalDel(\(id))") }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        say(ids.count == 1 ? "Fotka smazaná" : "Smazáno: " + GalleryView.count(ids.count), 6.5)
        undoAct = { [weak self] in
            guard let self else { return }
            for id in ids { self.onWeb?("window.__qGalUndo && __qGalUndo(\(id))") }
            self.pending.subtract(set)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { self?.load() } }
        }
    }
    func undo() {
        guard let a = undoAct else { return }
        undoAct = nil; toast = nil
        a()
    }
    private var tg = 0
    func say(_ t: String, _ sec: Double = 2.2) {
        tg += 1; let g = tg
        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { toast = t }
        DispatchQueue.main.asyncAfter(deadline: .now() + sec) { [weak self] in
            guard let self, g == self.tg else { return }
            withAnimation(.easeOut(duration: 0.3)) { self.toast = nil; self.undoAct = nil }
        }
    }
    func open(_ it: GalItem) {
        if sel != nil { if selMode == "bulk" || (!it.arch && it.clip == nil) { toggleSel(it.id) }; return }
        UISelectionFeedbackGenerator().selectionChanged()
        if let c = it.clip { playing = c; return }
        if it.arch { Task { @MainActor in let im = DemoModel.load(it.file, 2048); withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { self.full = im } }; return }
        onEdit?(it.id)
    }
}

struct GalleryView: View {
    /// dojet doprava a zavřít až po doběhnutí animace (bez druhé animace zavření)
    private func finish(_ w: CGFloat) {
        closing = true
        if !peeking { peeking = true; model.onWeb?("window.__qGalPeek && __qGalPeek(1)") }
        withAnimation(.easeOut(duration: 0.22)) { dragX = w + 24 } completion: { model.noAnim = true; model.onClose?(nil) }
    }
    private func back() {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.9)) { dragX = 0 }
        if peeking { peeking = false; model.onWeb?("window.__qGalPeek && __qGalPeek(0)") }
    }
    @ObservedObject var model: GalleryModel
    @State private var dragX: CGFloat = 0
    @State private var peeking = false
    @State private var closing = false
    @State private var shown = false          // otevření: galerie se rozevře z náhledu ve foťáku (výřez roste, náhled se prolne do galerie)
    @State private var tilesIn = false        // dlaždice naskočí postupně
    @State private var gOrg = CGPoint.zero      // počátek galerie na obrazovce (pod výřezem) → globální souřadnice na místní
    private var revFull: CGRect { let b = UIScreen.main.bounds; return CGRect(x: -gOrg.x, y: -gOrg.y, width: b.width, height: b.height) }
    private var revFrom: CGRect {
        let f = model.from
        if f.width > 4 { return f.offsetBy(dx: -gOrg.x, dy: -gOrg.y) }
        let F = revFull; return CGRect(x: F.minX + F.width * 0.9 - 28, y: F.minY + F.height * 0.91 - 28, width: 56, height: 56)
    }
    private static let fromThumb = UnitPoint(x: 0.9, y: 0.91)
    @State private var fullW: CGFloat = 400   // šířka celé galerie (ne 22bodového pruhu u okraje)
    @State private var ended = false
    @GestureState private var dragging = false
    @State private var dispoOpen = false
    @State private var devRoll: Roll?
    @State private var devName = ""
    @State private var rollMenu: Roll?   // false i po zrušeném tahu (systém si dotyk vzal) → galerie se vrátí, nezasekne se
    var body: some View {
        ZStack(alignment: .bottom) {
            QC.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                header
                chips.padding(.top, 6)
                ScrollView {
                    masonry.padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 40)
                }
                .scrollIndicators(.hidden)
            }
            if let s = model.sel {
                HStack(spacing: 10) {
                    Button { withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { model.sel = nil } } label: {
                        Text("ZRUŠIT").font(QFont.pixel(10)).foregroundStyle(QC.fg).padding(.horizontal, 14).frame(height: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Text(Self.count(s.count)).font(QFont.mono(12)).foregroundStyle(QC.mute).contentTransition(.numericText()).frame(minWidth: 70)
                    if model.selMode == "bulk" {
                        Menu {
                            Button { model.bulkExport() } label: { Label("Export do Fotek", systemImage: "square.and.arrow.up") }
                            if model.hasLook { Button { model.paste(s) } label: { Label("Vložit úpravy", systemImage: "doc.on.clipboard") } }
                            Button(role: .destructive) { model.bulkDelete() } label: { Label("Smazat", systemImage: "trash") }
                        } label: {
                            Text("DALŠÍ").font(QFont.pixel(10)).foregroundStyle(.black).padding(.horizontal, 22).frame(height: 36)
                                .background(QC.amber.opacity(s.isEmpty ? 0.35 : 1), in: Capsule())
                        }.menuStyle(.button).buttonStyle(.plain).disabled(s.isEmpty)
                    } else {
                        Button { model.selGo() } label: {
                            Text("VYTVOŘIT ARCH").font(QFont.pixel(10)).foregroundStyle(.black).padding(.horizontal, 16).frame(height: 36)
                                .background(QC.amber.opacity(s.isEmpty ? 0.35 : 1), in: Capsule())
                        }.buttonStyle(.plain).disabled(s.isEmpty)
                    }
                }
                .padding(.horizontal, 6).frame(height: 48).qGlass(Capsule())
                .padding(.bottom, 24).transition(.move(edge: .bottom).combined(with: .opacity)).zIndex(2)
            }
            if let t = model.toast, model.sel == nil {
                HStack(spacing: 14) {
                    Text(t).font(QFont.text(14)).foregroundStyle(QC.fg)
                    if model.undoAct != nil {
                        Button { model.undo() } label: { Text("VRÁTIT").font(QFont.pixel(10)).foregroundStyle(QC.amber) }.buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 18).frame(height: 44).qGlass(Capsule())
                .padding(.bottom, 24).transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if model.colorOpen { // malý panel dole bez ztmavení – galerie nad ním se filtruje živě a je vidět
                VStack { Spacer(); ColorPanel(model: model).padding(.horizontal, 12).padding(.bottom, 14) }
                    .transition(.move(edge: .bottom).combined(with: .opacity)).zIndex(4)
            }
            if let im = model.full { FullView(image: im, before: nil) { withAnimation(.spring(response: 0.4, dampingFraction: 0.9)) { model.full = nil } }.transition(.opacity).zIndex(5) }
            if let d = model.devState { DevelopView(st: d).transition(.opacity).zIndex(6) }
        }
        .overlay(alignment: .leading) {
            Group {
                Color.clear.frame(width: 22).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .global)
                        .updating($dragging) { _, st, _ in st = true }
                        .onChanged { v in
                            guard !closing else { return }
                            ended = false
                            // foťák pod galerií se rozjede až po kousku tahu (ne při každém dotyku kraje)
                            if !peeking, v.translation.width > 24 { peeking = true; model.onWeb?("window.__qGalPeek && __qGalPeek(1)") }
                            dragX = max(0, v.translation.width)
                        }.onEnded { v in
                            guard !closing else { return }
                            ended = true
                            let w = fullW
                            if v.translation.width > w / 3 || v.predictedEndTranslation.width - v.translation.width > 220 { finish(w) } else { back() }
                        })
                    // zrušený tah (bez onEnded): až po onEnded, ať se s ním nepere
                    .onChange(of: dragging) { _, d in if !d { DispatchQueue.main.async { if !ended, !closing, dragX > 0 { back() } } } }
            }
            .frame(width: 22)
        }
        .background(GeometryReader { g in Color.clear.onAppear { fullW = g.size.width; gOrg = g.frame(in: .global).origin }.onChange(of: g.size.width) { _, v in fullW = v } })
        .scaleEffect(shown ? 1 : 0.94, anchor: Self.fromThumb)
        .overlay { RevealThumb(t: shown ? 1 : 0, from: revFrom, full: revFull, img: model.fromImg).allowsHitTesting(false) }
        .clipShape(RevealShape(t: shown ? 1 : 0, from: revFrom, full: revFull))
        .offset(x: dragX)
        .shadow(color: .black.opacity(dragX > 0 ? 0.5 : 0), radius: 18)
        .onAppear {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.88)) { shown = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { tilesIn = true }
        }
        .allowsHitTesting(!closing)
        .preferredColorScheme(.dark)
        .fullScreenCover(item: $model.blob) { it in BlobHost(item: it, gal: model) { model.blob = nil }.preferredColorScheme(.dark) }
        .fullScreenCover(item: Binding(get: { model.playing.map { PlayURL(url: $0) } }, set: { model.playing = $0?.url })) { p in
            if let it = model.items.first(where: { $0.clip == p.url }) {
                ClipViewer(model: model, item: it, pickAtStart: model.pickOnOpen) { model.playing = nil; model.pickOnOpen = false }
            } else { ClipPlayer(url: p.url) { model.playing = nil } }
        }
        .sheet(isPresented: $model.storageOpen) {
            StorageView(model: model)
                .presentationDetents([.medium, .large]).presentationBackground(.ultraThinMaterial).presentationCornerRadius(28)
        }
        .sheet(isPresented: $dispoOpen) {
            DispoSheet(model: model) { dispoOpen = false }
                .presentationDetents([.height(430)]).presentationBackground(.ultraThinMaterial).presentationCornerRadius(28)
        }
        .confirmationDialog(rollMenu?.name ?? "", isPresented: Binding(get: { rollMenu != nil }, set: { if !$0 { rollMenu = nil } }), titleVisibility: .visible) {
            if let r = rollMenu {
                Button("Vyvolat hned") { devName = r.name; devRoll = r }
            }
        } message: { Text(rollMenu.map { "\($0.meta) · vyvolá se v \($0.dev)" } ?? "") }
        .alert("Vyvolat roli", isPresented: Binding(get: { devRoll != nil }, set: { if !$0 { devRoll = nil } })) {
            TextField("Název role", text: $devName)
            Button("Zrušit", role: .cancel) { devRoll = nil }
            Button("Vyvolat") { if let r = devRoll { model.develop(r, name: devName) }; devRoll = nil }
        } message: { Text("Jak se má role jmenovat? Název bude na archu.") }
    }
    static func count(_ n: Int) -> String { n == 1 ? "1 fotka" : n > 1 && n < 5 ? "\(n) fotky" : "\(n) fotek" }

    private var header: some View {
        HStack(spacing: 10) {
            Button {
                UISelectionFeedbackGenerator().selectionChanged()
                closing = true
                if !peeking { peeking = true; model.onWeb?("window.__qGalPeek && __qGalPeek(1)") }
                withAnimation(.spring(response: 0.34, dampingFraction: 0.95)) { shown = false } completion: { model.noAnim = true; model.onClose?(nil) }
            } label: {
                PixelIcon("back", px: 2, color: QC.fg.opacity(0.85)).frame(width: 44, height: 44).contentShape(Circle())
            }
            .buttonStyle(.plain).qGlass(Circle(), interactive: true)
            Text("GALERIE").font(QFont.pixel(13)).foregroundStyle(QC.fg).padding(.leading, 4)
            Text("\(model.shown.count)").font(QFont.mono(12)).foregroundStyle(QC.mute).contentTransition(.numericText())
            Spacer(minLength: 0)
            if let C = model.color {
                HStack(spacing: 0) {
                    Button { UISelectionFeedbackGenerator().selectionChanged(); withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) { model.colorOpen = true } } label: {
                        HStack(spacing: 7) {
                            Circle().fill(Color(qc: C)).frame(width: 12, height: 12)
                            Text(ColorSearch.name(C).uppercased()).font(QFont.pixel(9)).foregroundStyle(QC.fg)
                        }
                        .padding(.leading, 12).padding(.trailing, 4).frame(height: 36).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Button { UISelectionFeedbackGenerator().selectionChanged(); withAnimation(.spring(response: 0.38, dampingFraction: 0.84)) { model.setColor(nil) } } label: {
                        PixelIcon("x", px: 1, color: QC.mute).frame(width: 26, height: 36).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                .padding(.trailing, 4).qGlass(Capsule(), interactive: true).transition(.scale(scale: 0.6).combined(with: .opacity))
            }
            Button { UISelectionFeedbackGenerator().selectionChanged(); withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) { model.colorOpen.toggle() } } label: {
                ColorDot(color: model.color).frame(width: 44, height: 44).contentShape(Circle())
            }
            .buttonStyle(.plain).qGlass(Circle(), interactive: true)
            Menu {
                // import, jednorázovka i arch bez zavření galerie (ukládá appka); start jednorázovky zavře galerii do foťáku
                Button { model.onWeb?("natPick(true)") } label: { Label("Importovat z Fotek", systemImage: "photo.on.rectangle") }
                if let f = model.dispoFilm {
                    Button(role: .destructive) { model.endDispo() } label: { Label("Ukončit jednorázovku \(f)", systemImage: "film") }
                } else {
                    Button { dispoOpen = true } label: { Label("Jednorázovka", systemImage: "film") }
                }
                Menu {
                    Button { model.archToday() } label: { Label("Dnešek · od půlnoci do teď", systemImage: "clock") }
                    Button { model.startSelect() } label: { Label("Vybrat fotky z galerie", systemImage: "checkmark.circle") }
                } label: { Label("Arch", systemImage: "square.grid.3x3") }
                if model.native {
                    Button { model.startBulk(nil) } label: { Label("Vybrat víc fotek", systemImage: "checkmark.circle.badge.plus") }
                    Button { model.storageOpen = true } label: { Label("Úložiště", systemImage: "internaldrive") }
                }
            } label: {
                PixelIcon("plus", px: 2, color: QC.fg.opacity(0.85)).frame(width: 44, height: 44).contentShape(Circle())
            }
            .menuStyle(.button).buttonStyle(.plain).qGlass(Circle(), interactive: true)
        }
        .padding(.horizontal, 16).padding(.top, 4)
    }

    private var chips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                chip(nil, "VŠE", model.items.count)
                ForEach(model.rolls) { r in rollChip(r) }
                Rectangle().fill(QC.line).frame(width: 1, height: 30)
                ForEach(model.filmCounts, id: \.0) { f in chip(f.0, f.0, f.1) }
            }
            .padding(.horizontal, 16).padding(.vertical, 4)
        }
        .scrollIndicators(.hidden)
    }
    /// zamčená role jednorázovky (jako webová karta role): ťuknutí = nabídka Vyvolat hned
    private func rollChip(_ r: Roll) -> some View {
        let cols = model.films[r.film]?.colors ?? []
        return Button { UISelectionFeedbackGenerator().selectionChanged(); rollMenu = r } label: {
            HStack(spacing: 8) {
                if !cols.isEmpty {
                    HStack(spacing: 0) { ForEach(0..<min(3, cols.count), id: \.self) { i in cols[i].frame(width: 5, height: 18) } }
                        .clipShape(RoundedRectangle(cornerRadius: 2))
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(r.name.uppercased()).font(QFont.pixel(9)).foregroundStyle(QC.fg.opacity(0.9)).lineLimit(1)
                    Text(r.meta).font(QFont.mono(9)).foregroundStyle(QC.amber).lineLimit(1)
                }
            }
            .padding(.horizontal, 14).frame(height: 40).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .qGlass(RoundedRectangle(cornerRadius: 14, style: .continuous), interactive: true)
    }
    private func chip(_ f: String?, _ t: String, _ n: Int) -> some View {
        let on = model.filter == f, cols = f.flatMap { model.films[$0]?.colors } ?? []
        return Button {
            withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) { model.filter = f }
            UISelectionFeedbackGenerator().selectionChanged()
        } label: {
            HStack(spacing: 8) {
                if !cols.isEmpty {
                    HStack(spacing: 0) { ForEach(0..<min(3, cols.count), id: \.self) { i in cols[i].frame(width: 5, height: 18) } }
                        .clipShape(RoundedRectangle(cornerRadius: 2))
                }
                Text(t).font(QFont.pixel(10)).foregroundStyle(on ? QC.amber : QC.fg.opacity(0.85))
                Text("\(n)").font(QFont.mono(11)).foregroundStyle(QC.mute)
            }
            .padding(.horizontal, 14).frame(height: 40).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .qGlass(RoundedRectangle(cornerRadius: 14, style: .continuous), interactive: true)
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(on ? QC.amber : .clear, lineWidth: 1.5))
    }

    /// dva sloupce, každá fotka do kratšího (horní hrany sedí jako ve webu)
    private var masonry: some View {
        let list = model.shown
        var cols: [[GalItem]] = [[], []], hg: [CGFloat] = [0, 0], order: [Int: Int] = [:]
        for (n, it) in list.enumerated() { let i = hg[0] <= hg[1] ? 0 : 1; cols[i].append(it); hg[i] += 1 / it.ar + 0.04; order[it.id] = n }
        return HStack(alignment: .top, spacing: 8) {
            ForEach(0..<2, id: \.self) { c in
                LazyVStack(spacing: 8) { ForEach(cols[c]) { it in
                    let n = order[it.id] ?? 0
                    cell(it)
                        .opacity(tilesIn || n > 11 ? 1 : 0)
                        .offset(y: tilesIn || n > 11 ? 0 : 26)
                        .scaleEffect(tilesIn || n > 11 ? 1 : 0.96)
                        .animation(.spring(response: 0.48, dampingFraction: 0.8).delay(Double(min(n, 11)) * 0.035), value: tilesIn)
                } }.frame(maxWidth: .infinity)
            }
        }
    }
    private func cell(_ it: GalItem) -> some View {
        ZStack(alignment: .bottomLeading) {
            Color(hex: "#1a1816")
            if let im = model.thumbs[it.id] { Image(uiImage: im).resizable().aspectRatio(contentMode: .fill).transition(.opacity) }
            if it.clip != nil {
                PixelIcon("clip", px: 1.5, color: QC.fg).padding(7).background(Circle().fill(Color.black.opacity(0.45))).padding(8)
            }
            if let s = model.sel {
                let i = s.firstIndex(of: it.id), ok = model.selMode == "bulk" || (!it.arch && it.clip == nil)
                Color.black.opacity(i != nil ? 0 : ok ? 0.25 : 0.6)
                VStack { HStack { Spacer()
                    ZStack {
                        Circle().fill(i != nil ? QC.amber : Color.black.opacity(0.35)).overlay(Circle().strokeBorder(QC.fg.opacity(0.8), lineWidth: i != nil ? 0 : 1.5))
                        if let i { Text("\(i + 1)").font(QFont.mono(11, .semibold)).foregroundStyle(.black) }
                    }.frame(width: 24, height: 24).padding(8).opacity(ok ? 1 : 0)
                }; Spacer() }
            }
        }
        .aspectRatio(it.ar, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .animation(.easeOut(duration: 0.25), value: model.thumbs[it.id] != nil)
        .onAppear { model.want(it) }
        .onTapGesture { model.open(it) }
        .contextMenu { if model.sel == nil {
            if it.clip == nil && !it.arch {
                Button { model.onEdit?(it.id) } label: { Label("Upravit", systemImage: "slider.horizontal.3") }
                Button { model.onClose?("window.__qGalOld && __qGalOld(\(it.id))") } label: { Label("Starý editor", systemImage: "rectangle.and.pencil.and.ellipsis") }
                Button { model.blob = it } label: { Label("Blob karta", systemImage: "seal") }
            } else if it.clip != nil {
                Button { model.playing = it.clip } label: { Label("Přehrát", systemImage: "play") }
            }
            Button { model.export(it) } label: { Label("Export", systemImage: "square.and.arrow.up") }
            if model.native, it.clip != nil, it.csrc {
                Button { model.pickOnOpen = true; model.playing = it.clip } label: { Label("Změnit film", systemImage: "film") }
                Button { model.frameOnOpen = true; model.playing = it.clip } label: { Label("Fotka z klipu", systemImage: "photo.on.rectangle") }
            }
            if model.native, it.dng != nil, it.clip == nil {
                Button { model.dngAbc(it) } label: { Label("Pokus A / B / C z DNG", systemImage: "flask") }
            }
            if model.native {
                if it.clip == nil && !it.arch {
                    Button { model.copyLook(it) } label: { Label("Kopírovat úpravy", systemImage: "doc.on.doc") }
                    if model.hasLook { Button { model.paste([it.id]) } label: { Label("Vložit úpravy", systemImage: "doc.on.clipboard") } }
                }
                if let d = it.dng {
                    Button { model.saveDng(d, it.date) } label: { Label("Uložit DNG do Fotek", systemImage: "camera.aperture") }
                    Button(role: .destructive) { model.dropDng([it.id]) } label: { Label("Smazat DNG (fotka zůstane)", systemImage: "trash.slash") }
                }
                Button { model.startBulk(it.id) } label: { Label("Vybrat víc fotek", systemImage: "checkmark.circle") }
            }
            Button(role: .destructive) { model.delete(it) } label: { Label("Smazat", systemImage: "trash") }
        } }
    }
}

struct PlayURL: Identifiable { let url: URL; var id: String { url.path } }

/// klip: přehrávání ve smyčce se zvukem, zavřít křížkem
struct ClipPlayer: View {
    let url: URL
    let close: () -> Void
    @State private var player: AVQueuePlayer?
    @State private var looper: AVPlayerLooper?
    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if let p = player { VideoPlayer(player: p).ignoresSafeArea() }
            Button { player?.pause(); close() } label: {
                PixelIcon("x", px: 2, color: QC.fg).frame(width: 44, height: 44).contentShape(Circle())
            }
            .buttonStyle(.plain).qGlass(Circle(), interactive: true).padding(16)
        }
        .onAppear {
            let p = AVQueuePlayer(), item = AVPlayerItem(url: url)
            looper = AVPlayerLooper(player: p, templateItem: item); player = p; p.play()
        }
        .onDisappear { player?.pause() }
    }
}

extension Color {
    init(qc C: QColor) { let c = ColorSearch.rgb(C); self.init(.sRGB, red: c.0, green: c.1, blue: c.2) }
}

/// tečka hledání podle barvy: bez barvy duha (jako web), s barvou vybraná barva
struct ColorDot: View {
    let color: QColor?
    var body: some View {
        ZStack {
            if let C = color { Circle().fill(Color(qc: C)).frame(width: 18, height: 18) }
            else { Circle().fill(AngularGradient(colors: [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .pink, .red], center: .center)).frame(width: 18, height: 18) }
            Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 1).frame(width: 18, height: 18)
        }
    }
}

/// okno barvy: kolečko (odstín = úhel, sytost = poloměr), černá / šedá / bílá, galerie se filtruje živě
struct ColorPanel: View {
    @ObservedObject var model: GalleryModel
    @State private var appear = false
    private static let wheelImg: UIImage? = ColorSearch.wheel(480).map { UIImage(cgImage: $0) }
    private let D: CGFloat = 150
    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            ZStack {
                if let w = Self.wheelImg { Image(uiImage: w).resizable().frame(width: D, height: D) }
                if let C = model.color, C.n == nil {
                    let a = (C.h - 90) * .pi / 180, rr = (0.3 + 0.7 * C.s) * Double(D) / 2
                    Circle().fill(Color(qc: C)).frame(width: 22, height: 22)
                        .overlay(Circle().strokeBorder(.white, lineWidth: 2.5)).shadow(color: .black.opacity(0.45), radius: 4)
                        .offset(x: cos(a) * rr, y: sin(a) * rr)
                }
            }
            .frame(width: D, height: D).contentShape(Circle())
            .rotationEffect(.degrees(appear ? 0 : -70)).scaleEffect(appear ? 1 : 0.82)
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in pick(v.location) })
            VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(model.color.map { ColorSearch.name($0).uppercased() } ?? "VYBER BARVU").font(QFont.pixel(10)).foregroundStyle(model.color == nil ? QC.mute : QC.fg).lineLimit(1)
                Spacer(minLength: 2)
                Text(count).font(QFont.mono(11)).foregroundStyle(QC.mute).contentTransition(.numericText()).lineLimit(1)
            }
            HStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { n in
                    let on = model.color?.n == n
                    Button { UISelectionFeedbackGenerator().selectionChanged(); withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { model.setColor(QColor(n: n)) } } label: {
                        Circle().fill(Color(qc: QColor(n: n))).frame(width: 16, height: 16).overlay(Circle().strokeBorder(Color.white.opacity(0.3), lineWidth: 1))
                        .frame(maxWidth: .infinity).frame(height: 36).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).qGlass(RoundedRectangle(cornerRadius: 12, style: .continuous), interactive: true)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(on ? QC.amber : .clear, lineWidth: 1.5))
                }
            }
            HStack(spacing: 8) {
                Button { close(nil) } label: { Text("VYMAZAT").font(QFont.pixel(9)).foregroundStyle(QC.fg.opacity(0.85)).frame(maxWidth: .infinity).frame(height: 40).contentShape(Rectangle()) }
                    .buttonStyle(.plain).qGlass(Capsule(), interactive: true)
                Button { close(model.color) } label: { Text("HOTOVO").font(QFont.pixel(9)).foregroundStyle(.black).frame(maxWidth: .infinity).frame(height: 40).background(Capsule().fill(QC.amber)).contentShape(Capsule()) }
                    .buttonStyle(.plain)
            }
            }
        }
        .padding(14)
        .qGlass(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .onAppear {
            withAnimation(.spring(response: 0.55, dampingFraction: 0.78).delay(0.05)) { appear = true }
        }
    }
    private var count: String { let n = model.shown.count; return "\(n) " + (n == 1 ? "fotka" : n > 1 && n < 5 ? "fotky" : "fotek") }
    private func close(_ C: QColor?) {
        UISelectionFeedbackGenerator().selectionChanged()
        withAnimation(.spring(response: 0.36, dampingFraction: 0.9)) { if C == nil { model.setColor(nil) }; model.colorOpen = false }
    }
    private func pick(_ p: CGPoint) {
        let R = Double(D) / 2, dx = Double(p.x) - R, dy = Double(p.y) - R, d = min(1, (dx * dx + dy * dy).squareRoot() / R)
        var C = QColor(h: (atan2(dy, dx) * 180 / .pi + 450).truncatingRemainder(dividingBy: 360), s: max(0, (d - 0.3) / 0.7))
        if d < 0.3 { C.s = 0.15 }
        if model.color?.n != nil || model.color == nil { UISelectionFeedbackGenerator().selectionChanged() }
        model.setColor(C)
    }
}

/// výřez galerie: zaoblený obdélník z náhledu ve foťáku na celou obrazovku (t 0 → 1)
struct RevealShape: Shape {
    var t: CGFloat
    let from: CGRect, full: CGRect
    var animatableData: CGFloat { get { t } set { t = newValue } }
    static func lerp(_ a: CGRect, _ b: CGRect, _ t: CGFloat) -> CGRect {
        CGRect(x: a.minX + (b.minX - a.minX) * t, y: a.minY + (b.minY - a.minY) * t,
               width: a.width + (b.width - a.width) * t, height: a.height + (b.height - a.height) * t)
    }
    func path(in rect: CGRect) -> Path {
        if t >= 0.999 { return Path(rect.insetBy(dx: -400, dy: -400)) }
        let r = Self.lerp(from, full, max(0, t)), k = max(0, 1 - t)
        return Path(roundedRect: r, cornerRadius: 16 * k + 6 * (1 - k), style: .continuous)
    }
}

/// náhled z foťáku v rozevírajícím se výřezu – na začátku přesně jako tlačítko galerie, pak se prolne do galerie
struct RevealThumb: View, Animatable {
    var t: CGFloat
    let from: CGRect, full: CGRect
    let img: UIImage?
    var animatableData: CGFloat { get { t } set { t = newValue } }
    var body: some View {
        GeometryReader { _ in
            let r = RevealShape.lerp(from, full, max(0, t))
            ZStack {
                Color(hex: "#1a1816")
                if let img { Image(uiImage: img).resizable().aspectRatio(contentMode: .fill) }
            }
            .frame(width: r.width, height: r.height).clipped()
            .position(x: r.midX, y: r.midY)
            .opacity(Double(max(0, 1 - t * 2.4)))
        }
    }
}
