import SwiftUI
import UIKit
import Metal
import QuartzCore
import CoreImage
import CoreText
import ImageIO
import UniformTypeIdentifiers
import Vision

/* Ukázka nativního editoru v2 (krok k appce bez webu): rozložení jako webový editor (horní lišta, fotka, velké číslo + pravítko,
   pásek filmů s náhledy, spodní lišta Filmy / Úpravy / Ořez / Efekty), ovládání v Liquid Glass (iOS 26+). Advanced není přepínač:
   Křivka, HSL a Grading jsou v Úpravách za oddělovačem a otevřou se v panelu. Fotka jde filmovým shaderem v Metalu (FilmShader –
   stejný jako hledáček a klip), hodnoty shaderu zatím počítá web (__qDemoUni). ← uloží úpravy webu (__qDemoSave) a zavře. */

// MARK: fonty, barvy, ikony

enum QFont {
    private static var done = false
    static func register() {
        guard !done else { return }
        done = true
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("Fonts"),
              let fs = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { Ladeni.log("fonty appky chybí"); return }
        var n = 0
        for u in fs where ["ttf", "otf"].contains(u.pathExtension.lowercased()) {
            var err: Unmanaged<CFError>?
            if CTFontManagerRegisterFontsForURL(u as CFURL, .process, &err) { n += 1 }
        }
        Ladeni.log("fonty appky: \(n) (\(UIFont.familyNames.filter { $0.contains("Geist") || $0.contains("Silkscreen") || $0.contains("Qamera") || $0.contains("Doto") }.joined(separator: ", ")))")
    }
    private static func has(_ f: String) -> Bool { UIFont.familyNames.contains(f) }
    /// Qamera Pixel = Silkscreen doplněný o Č Ď Ě Ň Ř Ť Ů (ios/Fonts, OFL); nejmenší velikost 11
    static func pixel(_ s0: CGFloat) -> Font {
        let s = max(11, s0)
        return has("Qamera Pixel") ? .custom("Qamera Pixel", size: s) : has("Silkscreen") ? .custom("Silkscreen", size: s) : .system(size: s, weight: .bold, design: .monospaced)
    }
    static func mono(_ s: CGFloat, _ w: Font.Weight = .regular) -> Font { has("Geist Mono") ? .custom("Geist Mono", size: s).weight(w) : .system(size: s, weight: w, design: .monospaced) }
    static func text(_ s: CGFloat, _ w: Font.Weight = .regular) -> Font { has("Geist") ? .custom("Geist", size: s).weight(w) : .system(size: s, weight: w) }
    static func dot(_ s: CGFloat) -> Font { has("Doto") ? .custom("Doto", size: s).weight(.black) : .system(size: s, weight: .heavy, design: .monospaced) }
}

enum QC {
    static let bg = Color(hex: "#0c0b0a"), fg = Color(hex: "#f3eee6"), mute = Color(hex: "#a59c91"), dim = Color(hex: "#8a8178")
    static let line = Color(hex: "#34302b"), amber = Color(hex: "#ffc43d"), ink = Color(hex: "#2a1804")
    static let panel = Color(hex: "#1a1816"), up = Color(hex: "#26231f"), icon = Color(hex: "#cfc7bc")
}

/// Pixelová ikona z webu (ICONS 12×12 nebo QSIS 7 bodů), opticky vycentrovaná v mřížce
struct PixelIcon: View {
    let rows: [String]
    let grid: Int
    var px: CGFloat
    var color: Color
    init(_ name: String, small: Bool = false, px: CGFloat? = nil, color: Color = .white) {
        self.init(rows: (small ? PixelIcons.small[name] : PixelIcons.big[name]) ?? [], small: small, px: px, color: color)
    }
    init(rows: [String], small: Bool = false, px: CGFloat? = nil, color: Color = .white) {
        self.rows = rows
        grid = small ? max(7, rows.map { $0.count }.max() ?? 7) : 12
        self.px = px ?? 2
        self.color = color
    }
    var body: some View {
        let cells: [(Int, Int)] = rows.enumerated().flatMap { y, r in r.enumerated().compactMap { x, c in c == "#" ? (x, y) : nil } }
        let x0 = cells.map { $0.0 }.min() ?? 0, x1 = cells.map { $0.0 }.max() ?? 0
        let y0 = cells.map { $0.1 }.min() ?? 0, y1 = cells.map { $0.1 }.max() ?? 0
        let gh = grid == 12 ? 12 : 7
        let ox = (CGFloat(grid) - CGFloat(x1 - x0 + 1)) / 2 - CGFloat(x0), oy = ((CGFloat(gh) - CGFloat(y1 - y0 + 1)) / 2).rounded(.down) - CGFloat(y0)
        let p = px
        return Canvas { ctx, _ in
            var path = Path()
            for (x, y) in cells { path.addRect(CGRect(x: (CGFloat(x) + ox) * p, y: (CGFloat(y) + oy) * p, width: p, height: p)) }
            ctx.fill(path, with: .color(color))
        }
        .frame(width: CGFloat(grid) * p, height: CGFloat(gh) * p)
    }
}

/// vlastní pixelové ikony Advanced (12×12): křivka, HSL (barevné body), grading (kolečko)
enum AdvIcons {
    static let curve = ["", "..........#.", ".........#..", "........#...", ".......#....", "......#.....", ".....#......", "....#.......", "...#........", "..#.........", ".#..........", ""]
    static let mask = ["", "....####....", "...######...", "...######...", "....####....", ".....##.....", "..########..", ".##########.", ".##########.", ".##########.", ".##########.", ""]
    static let wheel = ["", "....####....", "..##....##..", ".#........#.", ".#...##...#.", "#...####...#", "#...####...#", ".#...##...#.", ".#........#.", "..##....##..", "....####....", ""]
}

/// HSL ikona: 2×4 barevné „pixely“
struct HslIcon: View {
    var on: Bool
    var body: some View {
        let cols = DemoModel.hslCols
        VStack(spacing: 2) {
            ForEach(0..<2, id: \.self) { r in
                HStack(spacing: 2) { ForEach(0..<4, id: \.self) { c in Rectangle().fill(cols[r * 4 + c].opacity(on ? 1 : 0.55)).frame(width: 4, height: 4) } }
            }
        }
        .frame(width: 24, height: 24)
    }
}

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces); if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt64(s, radix: 16) ?? 0x888888
        self.init(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
    }
}

extension View {
    /// Liquid Glass na iOS 26+, jinak materiál
    @ViewBuilder func qGlass<S: Shape>(_ shape: S, tint: Color? = nil, interactive: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(tint.map { Glass.regular.tint($0).interactive(interactive) } ?? Glass.regular.interactive(interactive), in: shape)
        } else {
            self.background(.ultraThinMaterial, in: shape)
        }
    }
    func qGlow(_ on: Bool, _ r: CGFloat = 4) -> some View { shadow(color: on ? QC.amber.opacity(0.75) : .clear, radius: r) }
}

// MARK: parametry

struct DemoParam: Identifiable {
    let id: String, label: String, icon: String, min: Double, max: Double, step: Double, def: Double
    var film = false   // výchozí hodnota podle filmu (glow)
    func text(_ v: Double) -> String {
        if id == "nexp" { let r = (v * 10 * 10).rounded() / 10; return (r > 0 ? "+" : r < 0 ? "−" : "") + String(format: "%.1f", abs(r)).replacingOccurrences(of: ".", with: ",") }
        if id == "rot" { let r = (v * 10).rounded() / 10; return (r > 0 ? "+" : r < 0 ? "−" : "") + String(format: "%.1f°", abs(r)).replacingOccurrences(of: ".", with: ",") }
        if id == "exp" { let r = (v * 100).rounded() / 100; return (r > 0 ? "+" : r < 0 ? "−" : "") + String(format: "%.2f", abs(r)).replacingOccurrences(of: ".", with: ",") }
        let r = Int((v * 100).rounded())
        if min < 0 { return r > 0 ? "+\(r)" : r < 0 ? "−\(-r)" : "0" }
        return "\(r)"
    }
}

// MARK: model

@MainActor
final class DemoModel: ObservableObject {
    struct FilmItem: Identifiable { let id: String; let sub: String; let colors: [Color]; let v2: Bool; let gl: Double }
    static let hslCols = ["#e8453c", "#f08a2c", "#efd23a", "#4fc25a", "#3cc6c9", "#3a6fe0", "#8a52e0", "#d64bb5"].map { Color(hex: $0) }
    static let hslNames = ["červená", "oranžová", "žlutá", "zelená", "azurová", "modrá", "fialová", "purpurová"]
    static let adj: [DemoParam] = [
        DemoParam(id: "exp", label: "Expozice", icon: "sun", min: -3, max: 3, step: 0.05, def: 0),
        DemoParam(id: "temp", label: "Teplota", icon: "temp", min: -1, max: 1, step: 0.01, def: 0),
        DemoParam(id: "tint", label: "Odstín", icon: "magic", min: -1, max: 1, step: 0.01, def: 0),
        DemoParam(id: "con", label: "Kontrast", icon: "info", min: -1, max: 1, step: 0.01, def: 0),
        DemoParam(id: "hil", label: "Světla", icon: "hil", min: -1, max: 1, step: 0.01, def: 0),
        DemoParam(id: "shad", label: "Stíny", icon: "shad", min: -1, max: 1, step: 0.01, def: 0),
        DemoParam(id: "tf", label: "Fusion", icon: "tfus", min: 0, max: 0.3, step: 0.01, def: 0),
        DemoParam(id: "sat", label: "Saturace", icon: "blob", min: -1, max: 1, step: 0.01, def: 0),
        DemoParam(id: "grain", label: "Grain", icon: "grain", min: 0, max: 1.5, step: 0.01, def: 0.5),
        DemoParam(id: "hal", label: "Halation", icon: "halo", min: 0, max: 3, step: 0.02, def: 1),
        DemoParam(id: "bloom", label: "Bloom", icon: "bloom", min: 0, max: 1.5, step: 0.01, def: 0.15),
        DemoParam(id: "glow", label: "Glow", icon: "mist", min: 0, max: 1.5, step: 0.01, def: 0, film: true),
        DemoParam(id: "vig", label: "Vignette", icon: "border", min: 0, max: 1, step: 0.01, def: 0.25),
        DemoParam(id: "fade", label: "Fade", icon: "depth", min: 0, max: 1, step: 0.01, def: 0),
        DemoParam(id: "sharp", label: "Ostrost", icon: "sharp", min: 0, max: 1.5, step: 0.01, def: 0),
    ]
    static let strP = DemoParam(id: "str", label: "Síla filmu", icon: "film", min: 0, max: 1, step: 0.01, def: 1)
    static let tune: [DemoParam] = [
        strP,
        DemoParam(id: "grain", label: "Grain", icon: "grain", min: 0, max: 1.5, step: 0.01, def: 0.5),
        DemoParam(id: "gsize", label: "Velikost grainu", icon: "grain", min: 0.5, max: 3, step: 0.01, def: 1),
        DemoParam(id: "hal", label: "Halation", icon: "halo", min: 0, max: 3, step: 0.02, def: 1),
        DemoParam(id: "bloom", label: "Bloom", icon: "bloom", min: 0, max: 1.5, step: 0.01, def: 0.15),
        DemoParam(id: "glow", label: "Glow", icon: "mist", min: 0, max: 1.5, step: 0.01, def: 0, film: true),
    ]

    @Published var films: [FilmItem]
    let file: URL
    let original: UIImage?
    let source: CIImage?
    /// 10bit originál v logu (jen shader editoru a export); masky, Vision, před = běžný originál
    let hdrSource: CIImage?
    let small: CIImage?
    let aspect: CGFloat
    @Published var P: [String: Any]
    private static let ud = UserDefaults.standard
    @Published var tab = DemoModel.ud.object(forKey: "demo.tab") as? Int ?? 0 { didSet { Self.ud.set(tab, forKey: "demo.tab"); if tab == 1, oldValue != 1, adv == "mask" { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.flashMask() } }
        if tab != 1, oldValue == 1 { hideMask() } } }   // 0 filmy, 1 úpravy, 2 ořez, 3 efekty
    @Published var param = DemoModel.ud.string(forKey: "demo.param") ?? "exp" { didSet { Self.ud.set(param, forKey: "demo.param"); lastChip = param } }
    @Published var adv: String? { didSet { if let a = adv { lastChip = a }; if adv != "mask", oldValue == "mask" { hideMask() } } }       // "curve" / "hsl" / "grade"
    @Published var curveCh = DemoModel.ud.string(forKey: "demo.curveCh") ?? "rgb" { didSet { Self.ud.set(curveCh, forKey: "demo.curveCh") } }
    @Published var hslSel = DemoModel.ud.object(forKey: "demo.hslSel") as? Int ?? 0 { didSet { Self.ud.set(hslSel, forKey: "demo.hslSel") } }
    /// naposledy použitý čip v Úpravách (parametr nebo křivka / hsl / grade) – po návratu z Advanced se na něj řada čipů posune
    var lastChip: String? = DemoModel.ud.string(forKey: "demo.lastChip") { didSet { Self.ud.set(lastChip, forKey: "demo.lastChip") } }
    @Published var before = false
    @Published var tuneOpen = false
    @Published var recipesOpen = false
    @Published var full: UIImage?
    @Published var thumbs: [String: UIImage] = [:]
    @Published var toast: String?
    @Published var toastUndo = false
    @Published var toastAct: (label: String, fn: () -> Void)?
    @Published var exporting = false
    @Published var peek: String? { didSet { if peek != oldValue { render() } } }
    /// masky lokálních úprav (Vision předmět + odhad oblohy), počítají se na pozadí po otevření editoru
    @Published var masks: LocalMask.Result?
    @Published var maskSel = DemoModel.ud.string(forKey: "demo.maskSel") ?? "subj" { didSet { Self.ud.set(maskSel, forKey: "demo.maskSel") } }
    @Published var maskOverlay: UIImage?
    private var overlayGen = 0
    private var hist: [[String: Any]] = [], fut: [[String: Any]] = []
    private var last: [String: Any]
    weak var canvas: DemoCanvasView?
    var uni: ((String, Int, Int, @escaping (String?) -> Void) -> Void)?
    var onSave: ((String) -> Void)?
    var dngData: (@MainActor () async -> Data?)?   // export z uloženého DNG (nil = fotka ho nemá / nejde)
    var onExported: (() -> Void)?                  // opravdu uloženo / sdíleno → pryč žlutý bod
    var onBlob: (() -> Void)?        // Blob karta z editoru (appka bez webu)
    private var busy = false, dirty = false
    private let off = OffRenderer()
    private var thumbGen = 0

    init(file: URL, P: [String: Any], films: [[String: Any]]) {
        QFont.register()
        self.file = file
        self.P = P
        last = P
        self.films = films.map { f in
            FilmItem(id: (f["code"] as? String) ?? "?", sub: (f["sub"] as? String) ?? "",
                     colors: ((f["c"] as? [String]) ?? []).map { Color(hex: $0) }, v2: (f["v2"] as? Bool) ?? false, gl: (f["gl"] as? Double) ?? 0)
        }
        let img = DemoModel.load(file, 2048)
        original = img
        source = img?.cgImage.map { CIImage(cgImage: $0) }
        hdrSource = DemoModel.loadLog(file, 2048)
        small = DemoModel.load(file, 320)?.cgImage.map { CIImage(cgImage: $0) }
        aspect = img.map { $0.size.width / max(1, $0.size.height) } ?? 0.75
        Ladeni.log("ukázka editoru v2: \(Int(img?.size.width ?? 0))x\(Int(img?.size.height ?? 0)) film \(film)")
        let f = file
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let t0 = Date()
            let cg = DemoModel.load(f, 1024)?.cgImage
            let r = cg.flatMap { LocalMask.build($0) }
            DispatchQueue.main.async {
                guard let self else { return }
                Ladeni.log("masky: \(r?.info ?? "nejdou") \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
                self.masks = r; self.masksDone = true
                self.syncStrokes()
                if self.maskOn { self.render(); self.scheduleThumbs() }
            }
            // hloubka (maska Hloubka) až po ostatních – předmět a obloha jsou hned
            guard let cg, let r else { DispatchQueue.main.async { self?.depthDone = true }; return }
            let d = DepthSeg.depth(cg, r.w, r.h)
            DispatchQueue.main.async {
                guard let self else { return }
                self.depthMap = d; self.depthDone = true
                self.chans = []; self.maskImage = nil   // kanály postavit znovu i s hloubkou
                self.syncStrokes()
                if var dd = self.dep, dd["focus"] == nil, d != nil { dd["focus"] = self.depthDefaultFocus(); self.P["depth"] = dd }
                if self.maskOn || self.dep != nil { self.render(); self.scheduleThumbs() }
                if self.maskSel == "depth", self.tab == 1, self.adv == "mask" { self.flashMask() }
            }
        }
    }

    /// 10bit originál v logu k fotce („<id>-bloblog-…heic“ vedle originálu) – jen pro filmový shader (světla nad bílou)
    nonisolated(unsafe) private static var logCache: [String: URL?] = [:] // chráněné logLock
    nonisolated private static let logLock = NSLock()
    nonisolated static func logURL(_ file: URL) -> URL? {
        let fn = file.lastPathComponent
        guard let dash = fn.firstIndex(of: "-") else { return nil }
        let id = String(fn[..<dash])
        logLock.lock(); defer { logLock.unlock() }
        if let c = logCache[fn] { return c }
        let dir = file.deletingLastPathComponent()
        let hit = (try? FileManager.default.contentsOfDirectory(atPath: dir.path))?.first { $0.hasPrefix(id + "-bloblog-") }.map { dir.appendingPathComponent($0) }
        logCache[fn] = hit
        return hit
    }
    /// zdroj pro shader z 10bit originálu (kódy logu bez převodu barev), zmenšený na nejvýš max px; nil = fotka ho nemá
    nonisolated static let useLog = false
    nonisolated static func loadLog(_ file: URL, _ max: Int) -> CIImage? {
        if !useLog { return nil } // 10bit zdroj zatím vypnutý (0.18.144 – v editoru jiný vzhled než hledáček, bokeh bílé fleky)
        guard let u = logURL(file), var im = CIImage(contentsOf: u, options: [.colorSpace: NSNull()]) else { return nil }
        let e = im.extent, k = min(1, CGFloat(max) / Swift.max(e.width, e.height, 1))
        im = im.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
        if k < 0.999 { im = im.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: k, kCIInputAspectRatioKey: 1]) }
        let w = (e.width * k).rounded(), h = (e.height * k).rounded()
        return im.clampedToExtent().cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
    }

    /// originál z galerie appky zmenšený ImageIO (HEIC i JPEG, natočení podle EXIF)
    /// „blobp3“ v názvu = pixely v Display P3 (shader dostane wide); starší soubory se berou číselně jako sRGB = vypadají jako dřív.
    /// srgb: true = převést do sRGB (ukázky filmů, Film scan)
    nonisolated static func load(_ url: URL, _ max: Int, srgb: Bool = false) -> UIImage? {
        guard let s = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                   kCGImageSourceThumbnailMaxPixelSize: max] as CFDictionary) else { return nil }
        let std = CGColorSpace(name: CGColorSpace.sRGB)!
        if url.lastPathComponent.contains("-blobp3-") {
            if srgb {
                guard let g = CGContext(data: nil, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: 0, space: std, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return UIImage(cgImage: cg) }
                g.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
                return g.makeImage().map { UIImage(cgImage: $0) }
            }
            return UIImage(cgImage: cg.copy(colorSpace: CGColorSpace(name: CGColorSpace.displayP3)!) ?? cg)
        }
        return UIImage(cgImage: FilmShader.isP3(cg.colorSpace) ? (cg.copy(colorSpace: std) ?? cg) : cg)
    }

    // MARK: hodnoty

    var film: String { (P["film"] as? String) ?? "P400" }
    var filmItem: FilmItem? { films.first { $0.id == film } }
    func def(_ p: DemoParam) -> Double { p.film ? (filmItem?.gl ?? 0) : p.id == "exp" ? (FilmParams.num(P["expc"]) ?? p.def) : p.def } // expozice: výchozí = jak se vyfotilo
    func value(_ p: DemoParam) -> Double { (P[p.id] as? Double) ?? def(p) }
    func set(_ p: DemoParam, _ v: Double) { P[p.id] = v; render() }
    func reset(_ p: DemoParam) { if p.film { P[p.id] = NSNull() } else { P[p.id] = def(p) }; render(); commit() }
    func changed(_ p: DemoParam) -> Bool { abs(value(p) - def(p)) > 1e-6 }
    /// Uložit jako vlastní film (jako web saveFilmVariant): varianta `own:1, base` s chr / gl / fsoft / hal a násobky vm,
    /// do QStore `scans` → ve výběru filmů i ve foťáku; fotka pak má nový film s výchozím nastavením
    @discardableResult func saveAsFilm(_ nm0: String) -> String? {
        let code0 = film
        guard code0 != "NONE", let b = FilmParams.film(code0) else { return nil }
        let t = nm0.trimmingCharacters(in: .whitespacesAndNewlines)
        let nm = t.isEmpty ? "vlastní" : String(t.prefix(14))
        func n(_ k: String, _ d: Double) -> Double { FilmParams.num(P[k]) ?? d }
        let vm0 = (b["vm"] as? [String: Any]) ?? [:]
        func v(_ k: String) -> Double { FilmParams.num(vm0[k]) ?? 1 }
        let ascii = nm.folding(options: .diacriticInsensitive, locale: nil).uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        let tag = ascii.isEmpty ? "V" : String(ascii.prefix(3))
        let root = String(((b["base"] as? String) ?? code0).prefix(5))
        var code = root + "-" + tag, i = 2
        while FilmParams.film(code) != nil { code = root + "-" + String(tag.prefix(2)) + String(i); i += 1 }
        let scans0 = (QStore.shared.get("scans") as? [[String: Any]]) ?? []
        let bm = CamSheet.meta[code0] ?? scans0.first { ($0["code"] as? String) == code0 } ?? [:]
        var nf = b
        for k in ["c", "chem"] { if let x = bm[k] { nf[k] = x } }
        nf["fav"] = nil
        nf["code"] = code; nf["own"] = 1
        if let bb = b["base"] { nf["base"] = bb } else if b["scan"] == nil { nf["base"] = code0 } else { nf["base"] = nil }
        let sub0 = ((bm["sub"] as? String) ?? (b["sub"] as? String) ?? "").components(separatedBy: " · ").first ?? ""
        nf["sub"] = sub0 + " · " + nm
        nf["desc"] = "Tvoje varianta filmu \(code0) (\(nm)). Podržením ji přejmenuješ nebo smažeš."
        nf["chr"] = FilmParams.num(P["chr"]) ?? FilmParams.num(b["chr"]) ?? 0.6
        nf["gl"] = FilmParams.num(P["glow"]) ?? FilmParams.num(b["gl"]) ?? 0.12
        nf["fsoft"] = FilmParams.num(P["fsoft"]) ?? FilmParams.num(b["fsoft"]) ?? 0
        nf["hal"] = n("hal", 1) * (FilmParams.num(b["hal"]) ?? 0.3)
        nf["g"] = (P["gtype"] as? String) ?? (b["g"] as? String) ?? "classic"
        nf["vm"] = ["str": Swift.min(1, Swift.max(0, n("str", 1))) * v("str"), "bloom": n("bloom", 0.15) / 0.15 * v("bloom"),
                    "grain": n("grain", 0.5) / 0.5 * v("grain"), "gsize": n("gsize", 1) * v("gsize")]
        FilmParams.addFilms([nf])
        QStore.shared.set("scans", [nf] + scans0)
        let cols = ((nf["c"] as? [String]) ?? []).map { Color(hex: $0) }
        let v2 = (FilmParams.num(b["v2"]) ?? 0) != 0
        films.insert(FilmItem(id: code, sub: (nf["sub"] as? String) ?? "", colors: cols, v2: v2, gl: (nf["gl"] as? Double) ?? 0.12), at: 0)
        for k in ["chr", "fsoft", "glow", "gtype"] { P.removeValue(forKey: k) }
        P["film"] = code; P["str"] = 1.0; P["hal"] = 1.0; P["bloom"] = 0.15; P["grain"] = 0.5; P["gsize"] = 1.0
        render(); commit(); scheduleThumbs()
        say("Film \(code) uložený – najdeš ho ve filmech i ve foťáku")
        Ladeni.log("vlastní film \(code) z \(code0)")
        return code
    }

    func setFilm(_ c: String) {
        guard c != film else { tuneOpen = true; return }
        swapFilm(c); render(); commit()
    }
    /// recept na fotku (MyFilms.swift Recipes): ořez, Double, masky a hloubka fotky zůstanou, vratné přes Zpět
    func applyRecipe(_ r: [String: Any], _ name: String) {
        P = Recipes.applied(r, to: P); render(); commit()
        say("Recept \(name) použitý", undo: true)
    }

    var hsl: [[Double]] { (P["hsl"] as? [[Double]]) ?? Array(repeating: [0, 0, 0], count: 8) }
    func setHsl(_ i: Int, _ j: Int, _ v: Double) { var h = hsl; while h.count < 8 { h.append([0, 0, 0]) }; h[i][j] = v; P["hsl"] = h; render() }
    var grade: [String: [Double]] { (P["grade"] as? [String: [Double]]) ?? ["sh": [0, 0], "mid": [0, 0], "hi": [0, 0]] }
    func setGrade(_ k: String, _ v: [Double]) { var g = grade; g[k] = v; P["grade"] = g; render() }
    var curve: [String: [[Double]]] { (P["curve"] as? [String: [[Double]]]) ?? ["rgb": [[0, 0], [1, 1]], "r": [[0, 0], [1, 1]], "g": [[0, 0], [1, 1]], "b": [[0, 0], [1, 1]]] }
    func setCurve(_ pts: [[Double]]) { var c = curve; c[curveCh] = pts; P["curve"] = c; render() }

    static let maskNames = ["subj": "Předmět", "sky": "Obloha", "bg": "Pozadí", "depth": "Hloubka"]
    var mask: [String: [String: Double]] { (P["mask"] as? [String: [String: Double]]) ?? [:] }
    func maskVal(_ m: String, _ k: String) -> Double { mask[m]?[k] ?? 0 }
    func setMask(_ m: String, _ k: String, _ v: Double) { var a = mask; var b = a[m] ?? [:]; b[k] = v; a[m] = b; P["mask"] = a
        if k == "edge" || k == "inv" || k == "cut" { syncStrokes() }; render() }
    /// maska Hloubka: hloubka 0 (dál) … 1 (blíž), hranice „cut“ −1…1 (+ = dál, maska zabere víc)
    var depthMap: [Float]? { didSet { depthSorted = depthMap?.sorted() ?? []; depthRaw = makeDepthRaw() } }
    /// hloubka jako šedý obrázek (blízko = bílá) pro Efekty → Hloubka
    var depthRaw: CIImage?
    private func makeDepthRaw() -> CIImage? {
        guard let d = depthMap, let r = masks, d.count == r.w * r.h else { return nil }
        var px = [UInt8](repeating: 0, count: d.count)
        for i in 0..<d.count { px[i] = UInt8(max(0, min(255, (d[i] * 255).rounded()))) }
        guard let pr = CGDataProvider(data: Data(px) as CFData),
              let cg = CGImage(width: r.w, height: r.h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: r.w, space: CGColorSpaceCreateDeviceGray(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: pr, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return CIImage(cgImage: cg, options: [.colorSpace: NSNull()])
    }

    // MARK: Efekty → Hloubka (P.depth = {mode: bokeh|fog|map, bv: 3, f, focus, lens: kruh|helios|ana, amt} – stejné klíče jako web)
    @Published var fxOpen: String?
    @Published var focusPt: CGPoint?
    static let fstops: [Double] = [1.4, 1.8, 2, 2.8, 4, 5.6, 8, 11]
    var dep: [String: Any]? { P["depth"] as? [String: Any] }
    func depNum(_ k: String, _ d: Double) -> Double { (dep?[k] as? Double) ?? (dep?[k] as? NSNumber)?.doubleValue ?? d }
    func depStr(_ k: String, _ d: String) -> String { (dep?[k] as? String) ?? d }
    /// výchozí rovina ostření: medián hloubky předmětu (Vision), jinak bližší část středu fotky
    func depthDefaultFocus() -> Double {
        guard let d = depthMap, let r = masks, d.count == r.w * r.h else { return 0.7 }
        var v: [Float] = []
        if r.subjA > 0.004, let c = CGContext(data: nil, width: r.w, height: r.h, bitsPerComponent: 8, bytesPerRow: r.w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) {
            c.draw(r.subj, in: CGRect(x: 0, y: 0, width: r.w, height: r.h))
            if let p = c.data?.assumingMemoryBound(to: UInt8.self) { for i in 0..<d.count where p[i] > 127 { v.append(d[i]) } }
        }
        if v.count < 20 { for y in Int(Double(r.h) * 0.35)..<Int(Double(r.h) * 0.65) { for x in Int(Double(r.w) * 0.35)..<Int(Double(r.w) * 0.65) { v.append(d[y * r.w + x]) } } }
        guard !v.isEmpty else { return 0.7 }
        v.sort(); return Double(v[v.count * (r.subjA > 0.004 ? 50 : 70) / 100])
    }
    func setDep(_ k: String, _ v: Any) {
        var d = dep ?? ["mode": "bokeh", "bv": 3, "f": 2.8, "lens": "kruh", "amt": 0.6]
        d[k] = v
        if d["focus"] == nil, depthMap != nil { d["focus"] = depthDefaultFocus() }
        P["depth"] = d; render()
    }
    func depthOn() {
        if dep == nil { setDep("mode", "bokeh"); commit() }
        if depthMap == nil { say("Počítám hloubku…") }
        withAnimation(.spring(response: 0.42, dampingFraction: 0.84)) { fxOpen = "depth" }
    }
    func depthOff() {
        P.removeValue(forKey: "depth"); render(); commit(); scheduleThumbs()
        withAnimation(.spring(response: 0.42, dampingFraction: 0.84)) { fxOpen = nil }
    }
    /// ťuknutí na fotku = zaostřit na to místo (hloubka v okolí bodu)
    func focusAt(_ u: Double, _ v: Double, _ pt: CGPoint) {
        guard let d = depthMap, let r = masks, d.count == r.w * r.h else { say("Počítám hloubku…"); return }
        let (x, y) = CropMath.toSource(u, v, crop, Double(aspect))
        let cx = Int(x * Double(r.w)), cy = Int(y * Double(r.h)); var s: [Float] = []
        for yy in max(0, cy - 3)...min(r.h - 1, cy + 3) { for xx in max(0, cx - 3)...min(r.w - 1, cx + 3) { s.append(d[yy * r.w + xx]) } }
        guard !s.isEmpty else { return }
        s.sort(); setDep("focus", Double(s[s.count / 2])); commit(); scheduleThumbs()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.easeOut(duration: 0.15)) { focusPt = pt }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in withAnimation(.easeOut(duration: 0.4)) { self?.focusPt = nil } }
    }
    /// hodnoty shaderu + hloubka (dfx, dimg) pro FilmShader
    func fx(_ m0: [String: Any]?, _ p: [String: Any]) -> [String: Any]? {
        guard var m = m0 else { return nil }
        m["wide"] = file.lastPathComponent.contains("-blobp3-")
        let ar0 = Double(cropAR)
        if ((p["tf"] as? NSNumber)?.doubleValue ?? 0) > 0 { // tone fusion: mapa zisku z originálu (jednou, na pozadí)
            if let t = tfImage { m["tfimg"] = CropMath.apply(t, crop, 640, (640 / max(ar0, 0.1)).rounded()) } else { startTF() }
        }
        guard let d = p["depth"] as? [String: Any], let di = depthRaw else { return m }
        func n(_ k: String, _ v: Double) -> Double { (d[k] as? Double) ?? (d[k] as? NSNumber)?.doubleValue ?? v }
        let mode = ["fog": 2.0, "hal": 3.0, "map": 4.0][(d["mode"] as? String) ?? "bokeh"] ?? 1.0
        let lens = ["helios": 1.0, "ana": 2.0][(d["lens"] as? String) ?? "kruh"] ?? 0.0
        // Halation: dfx[2] = síla (jako web uDAmt = amt), jinak clona
        m["dfx"] = [mode, n("focus", 0.7), mode == 3 ? n("amt", 0.6) : 1.25 * 1.4 / max(1, n("f", 2.8)), lens, n("amt", 0.6)]
        let ar = Double(cropAR); m["dimg"] = CropMath.apply(di, crop, 1024, (1024 / max(ar, 0.1)).rounded())
        return m
    }
    private var depthSorted: [Float] = []
    private func dq(_ p: Double) -> Float { let n = depthSorted.count; guard n > 0 else { return 0.5 }; return depthSorted[max(0, min(n - 1, Int(p * Double(n))))] }
    var depthImage: CIImage?   // šedá maska podle hloubky (vlastní textura v shaderu)
    private var lastCut: Double?
    private func depthBase(_ w: Int, _ h: Int) -> CGContext? {
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let p = c.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        guard let d = depthMap, d.count == w * h else { memset(p, 0, w * h); return c }
        // hranice = podíl fotky: cut −1 … +1 → maska zabere 3 … 97 % pixelů (nejbližších), přechod podle rozložení hloubky kolem hranice
        let pq = 1 - (0.5 + 0.47 * maskVal("depth", "cut")), t = dq(pq), s = max(0.012, min(0.08, (dq(pq + 0.04) - dq(pq - 0.04)) / 2))
        for y in 0..<h { for x in 0..<w {
            let v = max(0, min(1, (d[y * w + x] - (t - s)) / (2 * s))), e = v * v * (3 - 2 * v)  // blízko = 1
            p[y * w + x] = UInt8((e * 255).rounded())
        } }
        return c
    }
    /// tvar masky: okraj −1…1 (zúžit / rozšířit, max 4 % delší strany, měkký přechod) a obrácení
    private var shapeKey = ""
    private let mctx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
    private func shaped(_ i: Int, _ c: CGContext) -> CGContext {
        let m = Self.maskKeys[i], e = maskVal(m, "edge"), inv = maskVal(m, "inv") > 0.5
        guard e != 0 || inv, let cg = c.makeImage() else { return c }
        let w = c.width, h = c.height
        var img = CIImage(cgImage: cg, options: [.colorSpace: NSNull()])
        let ext = img.extent
        if e != 0 {
            let r = abs(e) * 0.04 * Double(max(w, h))
            img = img.clampedToExtent().applyingFilter(e > 0 ? "CIMorphologyMaximum" : "CIMorphologyMinimum", parameters: [kCIInputRadiusKey: r])
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: max(1, r * 0.35)]).cropped(to: ext)
        }
        if inv { img = img.applyingFilter("CIColorInvert") }
        guard let o = mctx.createCGImage(img, from: ext, format: .L8, colorSpace: CGColorSpaceCreateDeviceGray()),
              let d = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return c }
        d.draw(o, in: CGRect(x: 0, y: 0, width: w, height: h))
        return d
    }
    var maskOn: Bool { mask.values.contains { $0.values.contains { $0 != 0 } } }
    func maskChanged(_ m: String) -> Bool { (mask[m] ?? [:]).values.contains { $0 != 0 } || !(strokes[m] ?? []).isEmpty }
    func maskFound(_ m: String) -> Bool { guard let r = masks else { return false }; return m == "depth" ? depthMap != nil : m == "sky" ? r.skyA > 0 : r.subjA > 0.003 }
    func mask2For(_ w: Double, _ h: Double) -> CIImage? { depthImage.map { CropMath.apply($0, crop, w, h) } }
    /// maska v ořezu (jako zdroj) pro shader
    func maskFor(_ w: Double, _ h: Double) -> CIImage? { maskImage.map { CropMath.apply($0, crop, w, h) } }

    // MARK: štětec (tahy v P.mstroke = { subj|sky|bg: [[x, y, r, přidat]] }, x / y 0–1 na fotce shora, r = podíl delší strany)
    static let maskKeys = ["subj", "sky", "bg", "depth"]
    var maskImage: CIImage?   // R předmět, G obloha, B pozadí (jen pro kreslení, ne pro SwiftUI)
    @Published var brush: Int? { didSet { if brush == nil { bz = 1; bzA = .center } } }   // 1 přidat, 0 ubrat, nil = štětec vypnutý
    @Published var bz: CGFloat = 1             // přiblížení fotky při štětci (dva prsty)
    @Published var bzA: UnitPoint = .center
    var pinching = false
    @Published var brushSize = DemoModel.ud.object(forKey: "demo.brush") as? Double ?? 0.08 { didSet { Self.ud.set(brushSize, forKey: "demo.brush") } }   // podíl šířky fotky na obrazovce
    private var chans: [CGContext] = [], chanImg: [CIImage?] = [nil, nil, nil, nil], drawn: [String: [[Double]]] = [:]
    private var lastDab: (Double, Double)?, lastOverlay = Date.distantPast
    var strokes: [String: [[Double]]] { (P["mstroke"] as? [String: [[Double]]]) ?? [:] }
    func clearStrokes(_ m: String) { var a = strokes; a[m] = nil; P["mstroke"] = a; render() }
    private func chanBase(_ i: Int, _ r: LocalMask.Result) -> CGContext? {
        guard let c = CGContext(data: nil, width: r.w, height: r.h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        if i == 3 { return depthBase(r.w, r.h) }
        let rc = CGRect(x: 0, y: 0, width: r.w, height: r.h)
        c.draw(i == 1 ? r.sky : r.subj, in: rc)
        if i == 2 { c.setBlendMode(.difference); c.setFillColor(gray: 1, alpha: 1); c.fill(rc); c.setBlendMode(.normal) } // pozadí = 1 − předmět
        return c
    }
    private func dab(_ c: CGContext, _ d: [Double]) {
        guard d.count >= 4 else { return }
        let W = Double(c.width), H = Double(c.height), pt = CGPoint(x: d[0] * W, y: (1 - d[1]) * H), rp = CGFloat(d[2] * max(W, H)), v: CGFloat = d[3] > 0.5 ? 1 : 0
        guard let g = CGGradient(colorSpace: CGColorSpaceCreateDeviceGray(), colorComponents: [v, 1, v, 1, v, 0], locations: [0, 0.45, 1], count: 3) else { return }
        c.drawRadialGradient(g, startCenter: pt, startRadius: 0, endCenter: pt, endRadius: rp, options: [])
    }
    /// kanály masek podle tahů v P (přidané tahy se jen dokreslí, po Zpět / resetu se kanál postaví znovu)
    func syncStrokes() {
        guard let r = masks else { return }
        if chans.count != 4 { chans = (0..<4).compactMap { chanBase($0, r) }; drawn = [:]; chanImg = [nil, nil, nil, nil]; lastCut = maskVal("depth", "cut"); guard chans.count == 4 else { return } }
        let st = strokes
        var changed = maskImage == nil
        if lastCut != maskVal("depth", "cut") { // nová hranice hloubky → kanál znovu (tahy se dokreslí)
            lastCut = maskVal("depth", "cut")
            if let c = chanBase(3, r) { chans[3] = c; drawn["depth"] = []; chanImg[3] = nil }
        }
        for (i, m) in Self.maskKeys.enumerated() {
            let a = st[m] ?? [], d = drawn[m] ?? []
            if a.count >= d.count && Array(a.prefix(d.count)) == d {
                if a.count == d.count && chanImg[i] != nil { continue }
                for x in a[d.count...] { dab(chans[i], x) }
            } else {
                if let c = chanBase(i, r) { chans[i] = c }
                for x in a { dab(chans[i], x) }
            }
            drawn[m] = a; changed = true
            chanImg[i] = chans[i].makeImage().map { CIImage(cgImage: $0) }
        }
        let sk = Self.maskKeys.map { "\(maskVal($0, "edge"))/\(maskVal($0, "inv"))" }.joined(separator: ",") + "/\(maskVal("depth", "cut"))"
        if sk != shapeKey { shapeKey = sk; changed = true }
        guard changed else { return }
        // R předmět, G obloha, B pozadí, alfa 1 – skládá se po bajtech (Core Image by kanály s alfou 0 vynuloval)
        let w = r.w, h = r.h
        var buf = [UInt8](repeating: 255, count: w * h * 4)
        buf.withUnsafeMutableBufferPointer { o in
            for i in 0..<3 {
                let ch = shaped(i, chans[i])
                guard ch.width == w, ch.height == h, let d = ch.data else { continue }
                let bpr = ch.bytesPerRow, src = d.assumingMemoryBound(to: UInt8.self)
                for y in 0..<h { let ro = y * bpr, rd = y * w * 4; for x in 0..<w { o[rd + x * 4 + i] = src[ro + x] } }
            }
        }
        guard let pr = CGDataProvider(data: Data(buf) as CFData),
              let cg = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: pr, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return }
        maskImage = CIImage(cgImage: cg, options: [.colorSpace: NSNull()])
        depthImage = depthMap == nil ? nil : shaped(3, chans[3]).makeImage().map { CIImage(cgImage: $0, options: [.colorSpace: NSNull()]) }
    }
    /// tah štětcem: u, v = poloha na fotce v editoru (0–1, shora)
    func brushAt(_ u: Double, _ v: Double) {
        guard !pinching else { return }
        guard masks != nil, let b = brush else { if masks == nil { say("Hledám předmět a oblohu…") }; return }
        let c = crop, a = Double(aspect)
        let (x, y) = CropMath.toSource(u, v, c, a)
        let cv = cropCover(c["ar"] ?? 0), s = c["s"] ?? 1
        let r = brushSize * cv.0 / s * a / max(a, 1) / Double(max(1, bz))   // přiblížená fotka = jemnější štětec (na displeji stejně velký)
        var pts: [(Double, Double)] = []
        if let l = lastDab {
            let dx = (x - l.0) * a / max(a, 1), dy = (y - l.1) / max(a, 1), dist = hypot(dx, dy), n = Int((dist / (r * 0.3)).rounded(.up))
            if n < 1 { return }
            for k in 1...min(n, 200) { let t = Double(k) / Double(n); pts.append((l.0 + (x - l.0) * t, l.1 + (y - l.1) * t)) }
        } else { pts = [(x, y)]; UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        lastDab = (x, y)
        var st = strokes, arr = st[maskSel] ?? []
        for q in pts { arr.append([(q.0 * 1e4).rounded() / 1e4, (q.1 * 1e4).rounded() / 1e4, (r * 1e4).rounded() / 1e4, Double(b)]) }
        st[maskSel] = arr; P["mstroke"] = st
        render()
        if Date().timeIntervalSince(lastOverlay) > 0.09 { lastOverlay = Date(); flashMask(keep: true) }
    }
    func brushEnd() { lastDab = nil; commit(); flashMask() }
    /// náhled vybrané masky červeně přes fotku (na chvíli po výběru, při štětci stále)
    func flashMask(keep: Bool = false) {
        syncStrokes()
        let si = Self.maskKeys.firstIndex(of: maskSel) ?? 0
        guard let mi = si == 3 ? depthImage : maskImage, let src = source else { return }
        overlayGen += 1; let g = overlayGen
        let (w, h) = outSize(Int(src.extent.width), Int(src.extent.height), keep ? 600 : 900)
        let i = si == 3 ? 0 : si
        func row(_ k: CGFloat) -> CIVector { CIVector(x: i == 0 ? k : 0, y: i == 1 ? k : 0, z: i == 2 ? k : 0, w: 0) }
        let col = mi.applyingFilter("CIColorMatrix", parameters: ["inputRVector": row(0.55), "inputGVector": row(0.14), "inputBVector": row(0.11), "inputAVector": row(0.55),
                                                                 "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 0)])
        let im = CropMath.apply(col, crop, Double(w), Double(h))
        guard let cg = bctx.createCGImage(im, from: CGRect(x: 0, y: 0, width: w, height: h), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) else { return }
        if keep { maskOverlay = UIImage(cgImage: cg); return }
        withAnimation(.easeOut(duration: 0.15)) { maskOverlay = UIImage(cgImage: cg) }
        if tab == 1 && adv == "mask" { return }   // v maskách zůstane, schová ho až úprava (hideMask)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { [weak self] in
            guard let self, g == self.overlayGen else { return }
            withAnimation(.easeOut(duration: 0.5)) { self.maskOverlay = nil }
        }
    }

    func hideMask() {
        overlayGen += 1
        guard maskOverlay != nil else { return }
        withAnimation(.easeOut(duration: 0.35)) { maskOverlay = nil }
    }

    // MARK: před podle sekce (podržení fotky: jen to, co se v aktuální sekci upravuje, vrátí na výchozí)
    @Published var beforeP: [String: Any]? { didSet { render() } }
    @Published var beforeLabel = ""
    func sectionBefore() -> ([String: Any], String)? {
        var p = P
        switch tab {
        case 0: p["film"] = "NONE"; return (p, "BEZ FILMU")
        case 1:
            switch adv {
            case "curve": p["curve"] = ["rgb": [[0.0, 0], [1, 1]], "r": [[0.0, 0], [1, 1]], "g": [[0.0, 0], [1, 1]], "b": [[0.0, 0], [1, 1]]]; return (p, "BEZ KŘIVKY")
            case "hsl": p["hsl"] = Array(repeating: [0.0, 0, 0], count: 8); return (p, "BEZ HSL")
            case "grade": p["grade"] = ["sh": [0.0, 0], "mid": [0.0, 0], "hi": [0.0, 0]]; return (p, "BEZ GRADINGU")
            case "mask": p["mask"] = [String: [String: Double]](); return (p, "BEZ MASEK")
            default:
                let q = Self.adj.first { $0.id == param } ?? Self.adj[0]
                p[q.id] = q.film ? NSNull() : def(q)
                return (p, "BEZ: " + q.label.uppercased())
            }
        case 3: if p["depth"] != nil { p.removeValue(forKey: "depth"); return (p, "BEZ EFEKTŮ") }; return nil
        default: return nil
        }
    }

    // MARK: ořez (stejná čísla jako web: P.crop = { ar, s, x, y, rot })
    static let rotP = DemoParam(id: "rot", label: "Narovnání", icon: "level", min: -45, max: 45, step: 0.5, def: 0)
    static let ratios: [(String, Double)] = [("ORIG", 0), ("1:1", 1), ("4:5", 0.8), ("3:2", 1.5), ("16:9", 16.0 / 9), ("9:16", 9.0 / 16)]
    var crop: [String: Double] {
        let c = (P["crop"] as? [String: Any]) ?? [:]
        func n(_ k: String, _ d: Double) -> Double { (c[k] as? Double) ?? (c[k] as? NSNumber)?.doubleValue ?? d }
        return ["ar": n("ar", 0), "s": n("s", 1), "x": n("x", 0), "y": n("y", 0), "rot": n("rot", 0)]
    }
    /// poměr výsledné fotky
    var cropAR: CGFloat { let a = crop["ar"] ?? 0; return a > 0 ? CGFloat(a) : aspect }
    /// výřez v souřadnicích fotky (jako cropCover ve webu)
    func cropCover(_ ar: Double) -> (Double, Double) { let sAR = Double(aspect), dAR = ar > 0 ? ar : sAR; return dAR > sAR ? (1, sAR / dAR) : (dAR / sAR, 1) }
    /// natočený výřez nesmí vyjet z fotky (jako fitCrop ve webu)
    func fitCrop(_ c: inout [String: Double]) {
        let rot = abs(c["rot"] ?? 0) * .pi / 180, ar = c["ar"] ?? 0, dA = ar > 0 ? ar : Double(aspect)
        let need = cos(rot) + sin(rot) * max(dA, 1 / dA)
        c["s"] = max(c["s"] ?? 1, need)
        let cv = cropCover(ar), s = c["s"] ?? 1
        let lx = max(0, 0.5 - 0.5 * cv.0 * need / s), ly = max(0, 0.5 - 0.5 * cv.1 * need / s)
        c["x"] = min(lx, max(-lx, c["x"] ?? 0)); c["y"] = min(ly, max(-ly, c["y"] ?? 0))
    }
    func setCrop(_ c0: [String: Double], fit: Bool = true) { var c = c0; if fit { fitCrop(&c) }; P["crop"] = c; render(); scheduleThumbs() }
    func setRatio(_ ar: Double) {
        var c = crop; c["ar"] = ar; fitCrop(&c)
        withAnimation(.spring(response: 0.42, dampingFraction: 0.84)) { P["crop"] = c }
        render(); commit()
    }
    func resetCrop() { withAnimation(.spring(response: 0.42, dampingFraction: 0.84)) { P["crop"] = ["ar": 0.0, "s": 1, "x": 0, "y": 0, "rot": 0] }; render(); commit() }
    var cropChanged: Bool { let c = crop; return (c["ar"] ?? 0) != 0 || abs((c["s"] ?? 1) - 1) > 1e-4 || abs(c["x"] ?? 0) > 1e-4 || abs(c["y"] ?? 0) > 1e-4 || abs(c["rot"] ?? 0) > 1e-4 }

    /// narovnat horizont (tlačítko): Vision najde horizont; znaménko se ověří druhým měřením na natočené fotce
    @Published var leveling = false
    func level() {
        guard !leveling, let src = small else { return }
        leveling = true
        let rot0 = crop["rot"] ?? 0
        Task.detached(priority: .userInitiated) {
            func horizon(_ im: CIImage) -> Double? {
                let rq = VNDetectHorizonRequest(), h = VNImageRequestHandler(ciImage: im, options: [:])
                try? h.perform([rq])
                guard let o = rq.results?.first else { return nil }
                return Double(o.angle) * 180 / .pi
            }
            func rotated(_ deg: Double) -> CIImage { src.transformed(by: CGAffineTransform(rotationAngle: CGFloat(-deg * .pi / 180))) }
            var res: Double?
            if let a0 = horizon(rotated(rot0)) {
                var best = (rot0, abs(a0))
                for cand in [rot0 + a0, rot0 - a0] { if let r = horizon(rotated(cand)), abs(r) < best.1 { best = (cand, abs(r)) } }
                res = best.0
                Ladeni.log("narovnání: horizont \(String(format: "%.2f", a0))°, otočení \(String(format: "%.2f", rot0)) → \(String(format: "%.2f", best.0)) (zbytek \(String(format: "%.2f", best.1))°)")
            } else { Ladeni.log("narovnání: horizont nenalezen") }
            await MainActor.run { self.finishLevel(from: rot0, to: res) }
        }
    }
    private func finishLevel(from: Double, to: Double?) {
        guard let to0 = to else { leveling = false; say("Horizont jsem nenašel"); return }
        let to = min(45, max(-45, to0))
        if abs(to - from) < 0.15 { leveling = false; say("Fotka už je rovně"); return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let t0 = CACurrentMediaTime(), dur = 0.45
        Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { [weak self] tm in
            Task { @MainActor in
                guard let self else { tm.invalidate(); return }
                let t = min(1, (CACurrentMediaTime() - t0) / dur), e = 1 - pow(1 - t, 3)
                var c = self.crop; c["rot"] = from + (to - from) * e; self.setCrop(c)
                if t >= 1 { tm.invalidate(); self.leveling = false; self.commit(); self.say("Narovnáno o \(String(format: "%.1f", abs(to - from)).replacingOccurrences(of: ".", with: ","))°") }
            }
        }
    }

    // MARK: historie

    func commit() {
        hist.append(last); if hist.count > 60 { hist.removeFirst() }
        fut = []; last = P
        scheduleThumbs(); refreshBefore()
        learnFilm()
        saveSoon()
    }
    private var saveWork: DispatchWorkItem?
    /// úpravy se zapíšou 1,2 s po poslední změně (kdyby appka spadla, nic se neztratí)
    func saveSoon() {
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in guard let self else { return }; self.onSave?(self.json) }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: w)
    }

    // MARK: tvoje výchozí (jako web factBase / filmBase / learnFilm / swapFilm)

    static let frows: [(k: String, l: String, sc: Double)] = [("str", "Síla", 100), ("chr", "Charakter", 100), ("fsoft", "Měkkost", 100), ("nexp", "Exp. negativu", 10),
                                                                ("hal", "Halation", 100), ("bloom", "Bloom", 100), ("glow", "Glow", 100), ("grain", "Grain", 100), ("gsize", "Velikost grainu", 100)]
    static func factBase(_ code: String) -> [String: Double] {
        let f = FilmParams.film(code) ?? FilmParams.film("P400") ?? [:]
        return ["str": 1, "chr": FilmParams.num(f["chr"]) ?? 0.6, "fsoft": FilmParams.num(f["fsoft"]) ?? 0, "nexp": 0, "hal": 1, "bloom": 0.15,
                "glow": FilmParams.num(f["gl"]) ?? 0.12, "grain": 0.5, "gsize": 1]
    }
    static func myDef(_ code: String) -> [String: Any] { ((QStore.shared.get("myDef") as? [String: Any])?[code] as? [String: Any]) ?? [:] }
    static func filmBase(_ code: String) -> [String: Double] {
        var b = factBase(code)
        for (k, v) in myDef(code) { if let n = FilmParams.num(v) { b[k] = n } }
        return b
    }
    /// po každém commitu: nastavení filmu posledních 8 fotek; ≥ 3 stejným směrem mimo výchozí → nabídka „tvoje výchozí“
    private func learnFilm() {
        let code = film
        guard code != "NONE", !code.isEmpty else { return }
        let F = Self.factBase(code), B = Self.filmBase(code)
        var L = (QStore.shared.get("learn") as? [String: Any]) ?? [:]
        var Lc = (L[code] as? [String: Any]) ?? [:]
        var order = (Lc["_o"] as? [String]) ?? []
        let pid = file.lastPathComponent
        var row: [String: Double] = [:]
        for r in Self.frows { row[r.k] = FilmParams.num(P[r.k]) ?? F[r.k] ?? 0 }
        Lc[pid] = row
        order.removeAll { $0 == pid }; order.append(pid)
        while order.count > 8 { Lc[order.removeFirst()] = nil }
        Lc["_o"] = order
        L[code] = Lc
        QStore.shared.set("learn", L)
        let vals = order.compactMap { Lc[$0] as? [String: Any] }
        guard vals.count >= 3 else { return }
        var asked = (QStore.shared.get("learnAsked") as? [String: Any]) ?? [:]
        for r in Self.frows where r.k != "str" {
            let b = B[r.k] ?? 0
            let xs = vals.map { FilmParams.num($0[r.k]) ?? b }.sorted()
            let md = xs[xs.count / 2], th = r.k == "nexp" ? 0.3 : 0.12
            let sg: (Double) -> Int = { $0 > 0 ? 1 : $0 < 0 ? -1 : 0 }
            guard xs.allSatisfy({ sg($0 - b) == sg(md - b) && abs($0 - b) > th }), xs[xs.count - 1] - xs[0] <= abs(md - b) * 0.8 + th else { continue }
            let v = (md * r.sc / 5).rounded() * 5 / r.sc, key = code + ":" + r.k
            if let a = FilmParams.num(asked[key]), abs(a - v) < th { continue }
            asked[key] = v
            QStore.shared.set("learnAsked", asked)
            let out = Self.fOut(r.k, (v * r.sc).rounded())
            say("\(r.l) u \(code) pořád \(v < b ? "stahuješ" : "přidáváš") na \(out) – nastavit jako tvoje výchozí?", act: ("Nastavit", { [weak self] in
                var md = (QStore.shared.get("myDef") as? [String: Any]) ?? [:]
                var o = (md[code] as? [String: Any]) ?? [:]
                o[r.k] = v; md[code] = o
                QStore.shared.set("myDef", md)
                self?.say("\(code): \(r.l) \(out) je teď tvoje výchozí")
                Ladeni.log("tvoje výchozí \(code) \(r.k)=\(v)")
            }))
            return
        }
    }
    static func fOut(_ k: String, _ v: Double) -> String {
        if k == "nexp" { return (v > 0 ? "+" : v < 0 ? "−" : "") + String(format: "%.1f", abs(v / 10)) }
        return String(Int(v))
    }
    /// změna filmu: nastavení filmu, na které uživatel nesáhl, přejde na výchozí nového filmu (+ tvoje výchozí)
    private func swapFilm(_ code: String) {
        let o = film, Fo = Self.factBase(o), Bo = Self.filmBase(o)
        let lfB = Self.myDef(o)["lf"] as? String, lfP = P["lf"] as? String
        let untouched = Self.frows.allSatisfy { abs((FilmParams.num(P[$0.k]) ?? Fo[$0.k] ?? 0) - (Bo[$0.k] ?? 0)) < 0.005 } && lfB == lfP
        P["film"] = code
        guard untouched else { return }
        for k in ["chr", "fsoft", "glow", "nexp", "lf"] { P.removeValue(forKey: k) }
        P["str"] = 1.0; P["hal"] = 1.0; P["bloom"] = 0.15; P["grain"] = 0.5; P["gsize"] = 1.0
        for (k, v) in Self.myDef(code) { P[k] = v }
    }
    func undo() { guard let h = hist.popLast() else { say("Není co vracet"); return }; fut.append(P); P = h; last = h; render(); scheduleThumbs(); refreshBefore(); afterHist() }
    func redo() { guard let f = fut.popLast() else { return }; hist.append(P); P = f; last = f; render(); scheduleThumbs(); refreshBefore(); afterHist() }
    private func afterHist() { if tab == 1 && adv == "mask" { flashMask() } else { syncStrokes() } }
    /// reset jen aktuální sekce (jako web), vratné přes Zpět
    func resetSection() {
        let what: String
        if adv == "mask" { P["mask"] = [String: [String: Double]](); P["mstroke"] = [String: [[Double]]](); what = "Masky" }
        else if adv != nil { P["curve"] = ["rgb": [[0, 0], [1, 1]], "r": [[0, 0], [1, 1]], "g": [[0, 0], [1, 1]], "b": [[0, 0], [1, 1]]]; P["hsl"] = Array(repeating: [0.0, 0, 0], count: 8); P["grade"] = ["sh": [0.0, 0], "mid": [0.0, 0], "hi": [0.0, 0]]; what = "Advanced" }
        else if tab == 0 { P["film"] = "NONE"; P["str"] = 1.0; what = "Film" }
        else if tab == 1 { for p in Self.adj { if p.film { P[p.id] = NSNull() } else { P[p.id] = def(p) } }; what = "Úpravy" }
        else if tab == 2 { P["crop"] = ["ar": 0.0, "s": 1, "x": 0, "y": 0, "rot": 0]; what = "Ořez" }
        else if tab == 3, P["depth"] != nil { P.removeValue(forKey: "depth"); fxOpen = nil; what = "Efekty" }
        else { say("Tady zatím není co vracet"); return }
        render(); commit()
        say("\(what): vráceno na původní", undo: true)
    }
    private var toastGen = 0
    func say(_ t: String, undo: Bool = false, act: (label: String, fn: () -> Void)? = nil) {
        toastUndo = undo
        toastAct = act
        toastGen += 1; let g = toastGen
        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { toast = t }
        DispatchQueue.main.asyncAfter(deadline: .now() + (act != nil ? 5.5 : undo ? 3.2 : 2.2)) { [weak self] in
            guard let self, g == self.toastGen else { return }
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { self.toast = nil }
        }
    }

    var json: String { Self.json(P) }
    static func json(_ p: [String: Any]) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: p), let s = String(data: d, encoding: .utf8) else { return "{}" }
        return s
    }

    // MARK: kreslení

    /// hodnoty shaderu z webu → Metal; když se mezitím něco změnilo, hned znovu
    private var maskLogKey = ""
    /// deník: dostane se maska do shaderu? (jednou za změnu stavu)
    private func logMask(_ m: [String: Any]) {
        let u = (m["u"] as? [String: Any]) ?? [:], on = ((u["uMk"] as? Double) ?? 0) > 0.5
        let key = "\(on) \(maskImage != nil) \(masks != nil)"
        guard on, key != maskLogKey else { return }
        maskLogKey = key
        Ladeni.log("masky v shaderu: uMk \(on), textura \(maskImage != nil ? "ano" : "NE"), výpočet \(masks?.info ?? "ještě není"), obloha \(u["uMK"] ?? "-")")
    }
    func render() {
        guard let canvas else { return }
        if busy { dirty = true; return }
        busy = true
        let sz = canvas.pixelSize
        syncStrokes()
        var p = beforeP ?? P; if let f = peek { p["film"] = f }
        if let m = fx(Self.swiftUni(p, Int(sz.width), Int(sz.height)), p) { // hodnoty shaderu ve Swiftu (bez webu)
            logMask(m)
            canvas.draw(m, crop: crop, mask: maskImage, mask2: depthImage); busy = false
            checkWeb(p, m, Int(sz.width), Int(sz.height))
            if dirty { dirty = false; render() }
            return
        }
        if p["mask"] != nil { Ladeni.log("masky: Swift vrátil nil → web (bez masek)") }
        guard let uni else { busy = false; Ladeni.log("ukázka editoru: tohle nastavení Swift neumí a web není"); return }
        uni(Self.json(p), Int(sz.width), Int(sz.height)) { [weak self] s in
            guard let self else { return }
            if let m = self.fx(Self.parse(s), p) { self.canvas?.draw(m, crop: self.crop, mask: self.maskImage, mask2: self.depthImage) }
            else if s != nil { Ladeni.log("ukázka editoru: tohle nastavení Metal neumí (web vrátil null)") }
            self.busy = false
            if self.dirty { self.dirty = false; self.render() }
        }
    }
    static func parse(_ s: String?) -> [String: Any]? {
        guard let s, let d = s.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
    }
    static func swiftUni(_ p: [String: Any], _ w: Int, _ h: Int) -> [String: Any]? {
        let iso = FilmParams.num(FilmParams.film(p["film"] as? String)?["iso"]) ?? 0
        return FilmParams.uniforms(p, w: w, h: h, iso: iso > 0 ? iso : 400, seed: 7, hasE: false)
    }
    /// DEV: jednou za film porovná hodnoty ze Swiftu s webem a zapíše největší rozdíl do deníku
    private var checked: Set<String> = []
    private func checkWeb(_ p: [String: Any], _ m: [String: Any], _ w: Int, _ h: Int) {
        let key = (p["film"] as? String) ?? "?"
        guard let uni, !checked.contains(key) else { return }
        checked.insert(key)
        uni(Self.json(p), w, h) { s in
            guard let web = Self.parse(s) else { Ladeni.log("hodnoty shaderu \(key): web null, Swift počítá"); return }
            let a = web["u"] as? [String: Any] ?? [:], b = m["u"] as? [String: Any] ?? [:]
            func fl(_ v: Any?) -> [Double] { (v as? [Any])?.compactMap { FilmParams.num($0) } ?? FilmParams.num(v).map { [$0] } ?? [] }
            var worst = 0.0, wk = ""
            for (k, v) in a { let x = fl(v), y = fl(b[k]); if x.count != y.count { worst = .infinity; wk = k; break }
                for i in 0..<x.count { let d = abs(x[i] - y[i]) / max(1, abs(x[i])); if d > worst { worst = d; wk = k } } }
            let lut = (web["lut"] as? String) == (m["lut"] as? String), cv = (web["curve"] as? String) == (m["curve"] as? String)
            Ladeni.log("hodnoty shaderu \(key): Swift × web max \(String(format: "%.2g", worst)) \(wk) lut \(lut ? "ok" : "JINÁ") křivka \(cv ? "ok" : "JINÁ")")
        }
    }
    private func uniAsync(_ p: [String: Any], _ w: Int, _ h: Int) async -> [String: Any]? {
        if let m = fx(Self.swiftUni(p, w, h), p) { return m }
        guard let uni else { return nil }
        let m: [String: Any]? = await withCheckedContinuation { c in uni(Self.json(p), w, h) { c.resume(returning: Self.parse($0)) } }
        return fx(m, p)
    }

    /// náhledy filmů v pásku = aktuální úpravy s každým filmem (po změně s odstupem, starší výpočet se zahodí)
    func scheduleThumbs() {
        thumbGen += 1
        let g = thumbGen
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard g == self.thumbGen, let src = self.small else { return }
            let (tw, th) = self.outSize(4000, 4000, 240)
            let tsrc = CropMath.apply(src, self.crop, Double(tw), Double(th)), tmask = self.maskFor(Double(tw), Double(th)), tmask2 = self.mask2For(Double(tw), Double(th))
            for f in self.films {
                guard g == self.thumbGen else { return }
                var p = self.P; p["film"] = f.id
                guard let u = await self.uniAsync(p, tw, th), g == self.thumbGen else { continue }
                if let im = self.off.image(tsrc, u, tw, th, still: true, mask: tmask, mask2: tmask2) { self.thumbs[f.id] = im }
            }
        }
    }

    /// plné rozlišení (≤ 4096) přes stejný shader → JPEG do nabídky sdílení (Uložit obrázek = do Fotek)
    /// tone fusion: mapa zisku z originálu (ToneFusion = webová tfMap), počítá se jednou při prvním použití
    private(set) var tfImage: CIImage?
    private var tfBusy = false
    private(set) var tfDone = false
    func startTF() {
        guard !tfBusy, tfImage == nil, let cg = original?.cgImage else { return }
        tfBusy = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let t0 = Date(), m = ToneFusion.map(cg)
            DispatchQueue.main.async {
                guard let self else { return }
                self.tfImage = m; self.tfBusy = false; self.tfDone = true
                Ladeni.log("tone fusion: mapa \(m == nil ? "nejde" : "ok") \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
                self.render()
            }
        }
    }
    /// masky a hloubka doběhly (i neúspěšně) – export bez obrazovky na ně čeká
    private(set) var masksDone = false, depthDone = false
    /// počkat na masky, hloubku a Fusion, když je úpravy chtějí (nejvýš ~30 s); vrací počet kroků po 80 ms
    @discardableResult private func waitReady() async -> Int {
        let needD = dep != nil || mask["depth"] != nil, needM = maskOn || needD
        var t = 0
        while needM, !(masksDone && (!needD || depthDone)), t < 300 { try? await Task.sleep(nanoseconds: 80_000_000); t += 1 }
        if ((P["tf"] as? NSNumber)?.doubleValue ?? 0) > 0 { startTF(); while !tfDone, t < 400 { try? await Task.sleep(nanoseconds: 80_000_000); t += 1 } }
        return t
    }
    /// celá fotka se vším (masky, štětec, hloubka / Bokeh, Fusion) do mx px – Blob karta a arch
    func renderImage(_ mx: Int) async -> UIImage? {
        await waitReady()
        guard let big = Self.load(file, max(640, mx)), let cg = big.cgImage else { return nil }
        let (w, h) = outSize(cg.width, cg.height, mx)
        guard var u = await uniAsync(P, w, h) else { return nil }
        let hs = Self.loadLog(file, max(640, mx)); if hs != nil { u["hdr"] = true }
        return off.image(CropMath.apply(hs ?? CIImage(cgImage: cg), crop, Double(w), Double(h)), u, w, h, still: true, mask: maskFor(Double(w), Double(h)), mask2: mask2For(Double(w), Double(h)))
    }
    /// export bez obrazovky (nativní galerie): JPEG ≤ 4096 px stejně jako Export v editoru; počká na masky / hloubku, když je úpravy chtějí
    func exportJPEG() async -> Data? {
        let t = await waitReady()
        guard let big = Self.load(file, 4096), let cg = big.cgImage else { return nil }
        let (w, h) = outSize(cg.width, cg.height, 4096)
        let hs = Self.loadLog(file, 4096)
        guard var u = await uniAsync(P, w, h) else { return nil }
        if hs != nil { u["hdr"] = true }
        guard let im = off.image(CropMath.apply(hs ?? CIImage(cgImage: cg), crop, Double(w), Double(h)), u, w, h, still: true, mask: maskFor(Double(w), Double(h)), mask2: mask2For(Double(w), Double(h))) else { return nil }
        Ladeni.log("export z galerie: \(w)x\(h), čekání na masky \(t * 80) ms")
        return im.jpegData(compressionQuality: 0.95)
    }

    var shotDate: Date?     // datum focení do EXIF exportu
    func export() {
        guard !exporting else { return }
        exporting = true
        Task { @MainActor in
            defer { self.exporting = false }
            if (self.maskOn && !self.masksDone) || (self.dep != nil && !self.depthDone) { self.say("Dopočítávám masky a hloubku…") }
            self.onSave?(self.json)
            // stejně jako export z galerie: z uloženého DNG, jinak z originálu
            var out = await self.dngData?()
            if out == nil { out = await self.exportJPEG() }
            guard let jd = out else { self.say("Export se nepovedl"); return }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("Qamera-\(self.film)-\(Int(Date().timeIntervalSince1970)).jpg")
            let sub = self.films.first { $0.id == self.film }?.sub ?? ""
            let kw = ["Qamera"] + (self.film.isEmpty || self.film == "NONE" ? [] : [self.film] + (sub.isEmpty ? [] : [sub]))
            do { try AppController.tagged(jd, kw: kw, date: self.shotDate).write(to: url) } catch { self.say("Export se nepovedl"); return }
            Ladeni.log("editor: export \(jd.count / 1000) kB")
            let av = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            av.completionWithItemsHandler = { [weak self] _, done, _, _ in if done { self?.onExported?() } }
            Self.topVC()?.present(av, animated: true)
        }
    }

    /// celá obrazovka: vyrenderovaná fotka 2048 px (zoom prsty)
    func openFull() {
        Task { @MainActor in
            guard let src0 = self.source else { return }
            let src = self.hdrSource ?? src0
            let (w, h) = self.outSize(Int(src0.extent.width), Int(src0.extent.height), 2048)
            guard var u = await self.uniAsync(self.P, w, h) else { return }
            if self.hdrSource != nil { u["hdr"] = true }
            guard let im = self.off.image(CropMath.apply(src, self.crop, Double(w), Double(h)), u, w, h, still: true, mask: self.maskFor(Double(w), Double(h)), mask2: self.mask2For(Double(w), Double(h))) else { return }
            withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { self.full = im }
        }
    }

    /// velikost výstupu podle poměru ořezu (jako renderFull ve webu: šířka fotky, nejvýš max)
    func outSize(_ sw: Int, _ sh: Int, _ mx: Int) -> (Int, Int) {
        let ar = Double(cropAR); var ow = min(Double(sw), Double(mx)).rounded(), oh = (ow / ar).rounded()
        if oh > Double(mx) { oh = Double(mx); ow = (oh * ar).rounded() }
        return (max(1, Int(ow)), max(1, Int(oh)))
    }
    /// před = originál se stejným ořezem
    @Published var beforeImg: UIImage?
    private let bctx = CIContext(options: [.workingColorSpace: NSNull()])
    func refreshBefore() {
        guard let src = source else { return }
        let (w, h) = outSize(Int(src.extent.width), Int(src.extent.height), 1600)
        let im = CropMath.apply(src, crop, Double(w), Double(h))
        beforeImg = bctx.createCGImage(im, from: CGRect(x: 0, y: 0, width: w, height: h)).map { UIImage(cgImage: $0) }
    }

    static func topVC() -> UIViewController? {
        var v = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.rootViewController
        while let p = v?.presentedViewController { v = p }
        return v
    }
}

// MARK: Metal

/// kreslení mimo obrazovku (náhledy filmů, export, celá obrazovka) – vlastní FilmShader, výsledek UIImage (BGRA → sRGB)
/// ořez z editoru jako qToUv ve webu (a DngExport): výstupní pixel → pixel zdroje, osa y nahoru; výsledek má rozměr ow × oh
enum CropMath {
    /// bod výřezu (u, v 0–1 shora) → bod fotky (x, y 0–1 shora); a = poměr stran fotky
    static func toSource(_ u: Double, _ v: Double, _ cr: [String: Double], _ a: Double) -> (Double, Double) {
        let ar = cr["ar"] ?? 0, ow = ar > 0 ? ar : a, oh = 1.0, W1 = a, H1 = 1.0
        let z = max(0.01, cr["s"] ?? 1), offX = cr["x"] ?? 0, offY = cr["y"] ?? 0, th = (cr["rot"] ?? 0) * .pi / 180, cs = cos(th), sn = sin(th)
        let sAR = W1 / H1, dAR = ow / oh, cov = dAR > sAR ? (1.0, sAR / dAR) : (dAR / sAR, 1.0)
        let sx = cov.0 * sAR / (z * ow), sy = cov.1 / (z * oh)
        let m00 = H1 * cs * sx, m01 = H1 * sn * sy, m10 = -H1 * sn * sx, m11 = H1 * cs * sy
        let tx = (0.5 + offX) * W1 - (m00 * ow / 2 + m01 * oh / 2), ty = (0.5 + offY) * H1 - (m10 * ow / 2 + m11 * oh / 2)
        let px = u * ow, py = (1 - v) * oh
        return ((m00 * px + m01 * py + tx) / W1, 1 - (m10 * px + m11 * py + ty) / H1)
    }
    static func apply(_ img0: CIImage, _ cr: [String: Double], _ ow: Double, _ oh: Double) -> CIImage {
        var img = img0.transformed(by: CGAffineTransform(translationX: -img0.extent.minX, y: -img0.extent.minY))
        var W1 = Double(img.extent.width), H1 = Double(img.extent.height)
        let z = max(0.01, cr["s"] ?? 1), offX = cr["x"] ?? 0, offY = cr["y"] ?? 0
        let th = (cr["rot"] ?? 0) * .pi / 180, cs = cos(th), sn = sin(th)
        do { // zmenšit předem Lanczosem, ať transformace nevzorkuje přes mnoho pixelů
            let sAR = W1 / H1, dAR = ow / oh, covY = dAR > sAR ? sAR / dAR : 1
            let k = z * oh / (H1 * covY)
            if k < 0.9 { img = img.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: k, kCIInputAspectRatioKey: 1])
                let r = img.extent; img = img.transformed(by: CGAffineTransform(translationX: -r.minX, y: -r.minY)); W1 = Double(r.width); H1 = Double(r.height) }
        }
        let sAR = W1 / H1, dAR = ow / oh
        let cov = dAR > sAR ? (1.0, sAR / dAR) : (dAR / sAR, 1.0)
        let sx = cov.0 * sAR / (z * ow), sy = cov.1 / (z * oh)
        let m00 = H1 * cs * sx, m01 = H1 * sn * sy, m10 = -H1 * sn * sx, m11 = H1 * cs * sy
        let tx = (0.5 + offX) * W1 - (m00 * ow / 2 + m01 * oh / 2), ty = (0.5 + offY) * H1 - (m10 * ow / 2 + m11 * oh / 2)
        let fwd = CGAffineTransform(a: m00, b: m10, c: m01, d: m11, tx: tx, ty: ty)
        return img.clampedToExtent().transformed(by: fwd.inverted()).cropped(to: CGRect(x: 0, y: 0, width: ow, height: oh))
    }
}

final class OffRenderer {
    private let fs = FilmShader()
    private let lock = NSLock() // hodnoty shaderu jsou společné: náhledy z víc vláken by si je přepsaly
    func image(_ src: CIImage, _ uni: [String: Any], _ w: Int, _ h: Int, still: Bool = false, mask: CIImage? = nil, mask2: CIImage? = nil) -> UIImage? {
        guard let fs else { return nil }
        lock.lock(); defer { lock.unlock() }
        fs.configure(uni)
        guard fs.ready else { return nil }
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        td.usage = [.renderTarget, .shaderRead]; td.storageMode = .shared
        guard let out = fs.gpu.dev.makeTexture(descriptor: td), let cb = fs.gpu.queue.makeCommandBuffer() else { return nil }
        var fail: String?
        let exc = QCatch.run {
            do { try fs.encode(src, log: false, mirror: false, zoom: 1, time: 0, maxSide: CGFloat(max(w, h)) + 1, out: out, cb: cb, still: still, mask: mask, mask2: mask2) }
            catch { fail = error.localizedDescription }
        }
        if let m = exc ?? fail { Ladeni.log("ukázka editoru CHYBA kreslení: \(m)"); return nil }
        cb.commit(); cb.waitUntilCompleted()
        guard cb.status != .error else { return nil }
        var px = [UInt8](repeating: 0, count: w * h * 4)
        px.withUnsafeMutableBytes { out.getBytes($0.baseAddress!, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0) }
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        let cg: CGImage? = px.withUnsafeMutableBytes { p in
            CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info)?.makeImage()
        }
        return cg.map { UIImage(cgImage: $0) }
    }
}

final class DemoCanvasView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }
    private var ml: CAMetalLayer { layer as! CAMetalLayer }
    private let fs = FilmShader()
    var source: CIImage?
    var hdr = false       // source je 10bit originál v logu
    var onLayout: (() -> Void)?
    private var lastSize = CGSize.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .black
        ml.device = fs?.gpu.dev
        ml.pixelFormat = .bgra8Unorm
        ml.framebufferOnly = true
        ml.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        ml.isOpaque = true
        ml.contentsGravity = .resizeAspectFill
        layer.masksToBounds = true
    }
    private var pend: DispatchWorkItem?
    required init?(coder: NSCoder) { fatalError() }

    var pixelSize: CGSize { ml.drawableSize }

    override func layoutSubviews() {
        super.layoutSubviews()
        let sc = window?.screen.scale ?? 3, k = min(1, 1600 / max(bounds.width * sc, bounds.height * sc, 1))
        let p = CGSize(width: (bounds.width * sc * k).rounded(), height: (bounds.height * sc * k).rounded())
        guard p.width > 2, p != lastSize else { return }
        pend?.cancel()
        if lastSize == .zero { lastSize = p; ml.drawableSize = p; onLayout?(); return }
        let w = DispatchWorkItem { [weak self] in guard let self else { return }; self.lastSize = p; self.ml.drawableSize = p; self.onLayout?() }
        pend = w; DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: w) // během animace rámu se nekreslí do měnících se velikostí
    }

    func draw(_ uni: [String: Any], crop: [String: Double], mask: CIImage? = nil, mask2: CIImage? = nil) {
        guard let fs, let src0 = source, ml.drawableSize.width > 2 else { return }
        let src = CropMath.apply(src0, crop, Double(ml.drawableSize.width), Double(ml.drawableSize.height))
        let mk = mask.map { CropMath.apply($0, crop, Double(ml.drawableSize.width), Double(ml.drawableSize.height)) }
        let mk2 = mask2.map { CropMath.apply($0, crop, Double(ml.drawableSize.width), Double(ml.drawableSize.height)) }
        var uni = uni
        if hdr { uni["hdr"] = true }
        fs.configure(uni)
        guard fs.ready else { return }
        var fail: String?
        let exc = QCatch.run {
            guard let d = self.ml.nextDrawable(), let cb = fs.gpu.queue.makeCommandBuffer() else { fail = "není plocha"; return }
            do { try fs.encode(src, log: false, mirror: false, zoom: 1, time: 0, maxSide: max(self.ml.drawableSize.width, self.ml.drawableSize.height) + 1, out: d.texture, cb: cb, still: true, mask: mk, mask2: mk2) } catch { fail = error.localizedDescription; return }
            cb.present(d)
            cb.commit()
        }
        if let m = exc ?? fail { Ladeni.log("ukázka editoru CHYBA: \(m)") }
    }
}

struct DemoCanvas: UIViewRepresentable {
    let model: DemoModel
    func makeUIView(context: Context) -> DemoCanvasView {
        let v = DemoCanvasView(frame: .zero)
        v.source = model.hdrSource ?? model.source
        v.hdr = model.hdrSource != nil
        model.canvas = v
        v.onLayout = { [weak model] in model?.render() }
        return v
    }
    func updateUIView(_ v: DemoCanvasView, context: Context) {}
}

// MARK: obrazovka

struct DemoView: View {
    @ObservedObject var model: DemoModel
    var close: () -> Void
    @Namespace private var ns
    @State private var bzBase: CGFloat = 1
    @State private var pressW: DispatchWorkItem?   // „před“ se ukáže až po chvilce držení, krátké ťuknutí = celá obrazovka
    @State private var wasHeld = false
    private let tick = UISelectionFeedbackGenerator()

    var body: some View {
        ZStack(alignment: .bottom) {
            QC.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                photo.padding(.top, 8)
                pages.frame(height: panelH).padding(.top, 6)
                    .animation(.spring(response: 0.42, dampingFraction: 0.86), value: panelH)
                Color.clear.frame(height: brushing ? 4 : 70)
            }
            .animation(.spring(response: 0.42, dampingFraction: 0.86), value: brushing)
            if !brushing { tabBar.padding(.horizontal, 36).padding(.bottom, 0).transition(.move(edge: .bottom).combined(with: .opacity)) }
            if let t = model.toast { toastView(t) }
            if let im = model.full { FullView(image: im, before: model.beforeImg ?? model.original) { withAnimation(.spring(response: 0.4, dampingFraction: 0.9)) { model.full = nil } }.transition(.opacity).zIndex(5) }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $model.recipesOpen) {
            RecipeSheet(camera: false, current: { model.P }) { r, n in
                if let r { model.applyRecipe(r, n) }
                model.recipesOpen = false
            }
            .presentationDetents([.medium, .large]).presentationDragIndicator(.visible).presentationBackground(.ultraThinMaterial)
        }
        .sheet(isPresented: $model.tuneOpen) {
            FilmTuneSheet(model: model).presentationDetents([.height(404)]).presentationDragIndicator(.visible)
                .presentationBackgroundInteraction(.enabled(upThrough: .height(312)))
        }
        .onAppear { tick.prepare(); model.scheduleThumbs(); model.refreshBefore() }
    }

    // ← (uloží a zavře) · ↶ ↷ výchozí · Export
    private var topBar: some View {
        ZStack {
            HStack {
                glassIcon("back") { model.onSave?(model.json); close() }
                Spacer(minLength: 0)
                Button { tick.selectionChanged(); model.export() } label: {
                    ZStack {
                        Text("Export").font(QFont.text(15, .semibold)).foregroundStyle(QC.ink).opacity(model.exporting ? 0 : 1)
                        if model.exporting { ProgressView().tint(QC.ink) }
                    }
                    .padding(.horizontal, 18).frame(height: 44).background(Capsule().fill(QC.amber)).contentShape(Capsule())
                }
                .buttonStyle(.plain).disabled(model.exporting)
            }
            HStack(spacing: 0) {
                iconBtn("undo") { model.undo() }
                iconBtn("redo") { model.redo() }
                iconBtn("reset") { model.resetSection() }
            }
            .qGlass(Capsule(), interactive: true)
        }
        .padding(.horizontal, 12).padding(.top, 4)
    }
    private func iconBtn(_ ic: String, _ a: @escaping () -> Void) -> some View {
        Button { tick.selectionChanged(); a() } label: { PixelIcon(ic, px: 2, color: QC.fg.opacity(0.85)).frame(width: 46, height: 44).contentShape(Rectangle()) }.buttonStyle(.plain)
    }
    private func glassIcon(_ ic: String, _ a: @escaping () -> Void) -> some View {
        Button { tick.selectionChanged(); a() } label: { PixelIcon(ic, px: 2, color: QC.fg.opacity(0.85)).frame(width: 44, height: 44).contentShape(Circle()) }
            .buttonStyle(.plain).qGlass(Circle(), interactive: true)
    }

    private var photo: some View {
        ZStack(alignment: .topTrailing) {
            DemoCanvas(model: model)
            if model.before, let o = model.beforeImg ?? model.original {
                Image(uiImage: o).resizable().aspectRatio(contentMode: .fill).transition(.opacity)
            }
            if model.beforeP != nil {
                Text(model.beforeLabel).font(QFont.pixel(10)).foregroundStyle(QC.fg).padding(.horizontal, 12).frame(height: 28).qGlass(Capsule())
                    .padding(10).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).allowsHitTesting(false).transition(.opacity)
            }
            if model.tab == 2 { CropGrid().allowsHitTesting(false).transition(.opacity) }
            if let mo = model.maskOverlay { Image(uiImage: mo).resizable().aspectRatio(contentMode: .fill).allowsHitTesting(false).transition(.opacity) }
            if let f = model.peek {
                Text(f).font(QFont.pixel(11)).foregroundStyle(QC.amber).padding(.horizontal, 12).frame(height: 28).qGlass(Capsule())
                    .padding(10).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .aspectRatio(model.cropAR, contentMode: .fit)
        .clipped()
        .contentShape(Rectangle())
        .onTapGesture { photoTap() }
        .overlay { if model.tab == 2 { CropGestureLayer(model: model) } }
        .overlay { if model.tab == 1 && model.adv == "mask" && model.brush != nil { BrushLayer(model: model) } }
        .overlay { if model.tab == 3 && model.fxOpen == "depth" && model.depStr("mode", "bokeh") != "map" { FocusLayer(model: model) } }
        .onLongPressGesture(minimumDuration: 0.2, maximumDistance: 12, pressing: { p in
            if p, model.tab == 1 && model.adv == "mask" && model.brush != nil { return }   // při štětci žádné před
            pressW?.cancel()
            if p {
                wasHeld = false
                let w = DispatchWorkItem { wasHeld = true; showBefore(true) }
                pressW = w
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.16, execute: w)
            } else { showBefore(false) }
        }, perform: {})
        .scaleEffect(brushing ? model.bz : 1, anchor: model.bzA)
        .simultaneousGesture(MagnifyGesture()
            .onChanged { v in
                guard brushing else { return }
                if !model.pinching { model.pinching = true; bzBase = model.bz; if model.bz <= 1.01 { model.bzA = v.startAnchor } }
                model.bz = min(6, max(1, bzBase * v.magnification))
            }
            .onEnded { _ in model.pinching = false; if model.bz < 1.08 { withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { model.bz = 1 } } },
            including: brushing ? .all : .subviews)
        .clipped()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// ťuknutí na fotku = celá obrazovka (v Ořezu, Hloubce a se štětcem má dotyk jiný význam)
    private func photoTap() {
        if wasHeld { wasHeld = false; return }
        guard !brushing, model.tab != 2, !(model.tab == 3 && model.fxOpen != nil) else { return }
        tick.selectionChanged(); model.openFull()
    }
    private func showBefore(_ p: Bool) {
        let on = model.before || model.beforeP != nil
        if p != on { UIImpactFeedbackGenerator(style: p ? .light : .soft).impactOccurred() }
        if p, let sb = model.sectionBefore() { model.beforeLabel = sb.1; withAnimation(.easeOut(duration: 0.1)) { model.beforeP = sb.0 }; return }
        if !p, model.beforeP != nil { withAnimation(.easeOut(duration: 0.1)) { model.beforeP = nil }; return }
        withAnimation(.easeOut(duration: 0.1)) { model.before = p }
    }

    private var brushing: Bool { model.tab == 1 && model.adv == "mask" && model.brush != nil }
    /// výška panelu podle obsahu (zbytek dostane fotka)
    private var panelH: CGFloat {
        if brushing { return 84 }
        switch model.tab {
        case 0: return model.film == "NONE" ? 118 : 196
        case 2: return 132
        case 1: return model.adv == "grade" ? 176 : model.adv == "mask" ? (model.maskSel == "depth" ? 422 : 388) : model.adv != nil ? 214 : 172
        default: return model.fxOpen == "depth" ? (model.depStr("mode", "bokeh") == "bokeh" ? 196 : ["fog", "hal"].contains(model.depStr("mode", "bokeh")) ? 150 : 104) : 100
        }
    }
    /// Filmy · Úpravy · Ořez · Efekty jako stránky vedle sebe: přepnutí posune panel tím směrem, kde záložka leží
    private var pages: some View {
        GeometryReader { g in
            HStack(alignment: .top, spacing: 0) {
                filmsPage.frame(width: g.size.width)
                adjPage.frame(width: g.size.width)
                cropPage.frame(width: g.size.width)
                fxPage.frame(width: g.size.width)
            }
            .offset(x: -CGFloat(model.tab) * g.size.width)
            .animation(.spring(response: 0.46, dampingFraction: 0.88), value: model.tab)
        }
        .clipped()
    }
    private var filmsPage: some View {
        VStack(spacing: 8) {
            filmStrip
            if model.film != "NONE" { rulerFor(DemoModel.strP, label: "Síla filmu").transition(.opacity) }   // bez filmu není co nastavit
        }
    }
    private var adjPage: some View {
        ZStack(alignment: .top) {
            if let a = model.adv { AdvPanel(model: model, kind: a).transition(.move(edge: .trailing).combined(with: .opacity)) }
            else {
                let p = DemoModel.adj.first { $0.id == model.param } ?? DemoModel.adj[0]
                VStack(spacing: 6) {
                    adjChips
                    rulerFor(p, label: p.label)
                }
                .transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
    }
    /// Ořez: pravítko narovnání, tlačítko narovnat horizont, poměry stran, reset; prsty na fotce = posun a zoom
    private var cropPage: some View {
        VStack(spacing: 6) {
            QRuler(value: model.crop["rot"] ?? 0, p: DemoModel.rotP, def: 0, label: "Narovnání",
                   set: { v in var c = model.crop; c["rot"] = v; model.setCrop(c) }, end: { model.commit() },
                   reset: { var c = model.crop; c["rot"] = 0; model.setCrop(c); model.commit() })
            HStack(spacing: 5) {
                    Button { model.level() } label: {
                        PixelIcon("level", px: 1.5, color: model.leveling ? QC.amber : QC.fg.opacity(0.85)).qGlow(model.leveling, 4)
                            .frame(width: 42, height: 34).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).qGlass(Capsule(), interactive: true)
                    ForEach(DemoModel.ratios, id: \.0) { r in
                        let on = abs((model.crop["ar"] ?? 0) - r.1) < 1e-4
                        Button { model.setRatio(r.1); tick.selectionChanged() } label: {
                            Text(r.0).font(QFont.pixel(9)).foregroundStyle(on ? QC.amber : QC.fg.opacity(0.7)).lineLimit(1).fixedSize()
                                .frame(maxWidth: .infinity).frame(height: 34).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .background(Capsule().strokeBorder(on ? QC.amber : QC.line, lineWidth: on ? 1.5 : 1))
                    }
                    Button { model.resetCrop(); tick.selectionChanged() } label: {
                        PixelIcon("reset", px: 1.5, color: model.cropChanged ? QC.fg : QC.dim).frame(width: 42, height: 34).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).qGlass(Capsule(), interactive: true)
            }
            .padding(.horizontal, 12).padding(.vertical, 2)
        }
    }

    /// Efekty: dlaždice (zatím Hloubka), ťuknutí = nastavení, křížek = vypnout
    private var fxPage: some View {
        ZStack(alignment: .top) {
            if model.fxOpen == "depth" { DepthPanel(model: model).transition(.move(edge: .trailing).combined(with: .opacity)) }
            else {
                HStack(spacing: 10) {
                    fxTile("depth", "HLOUBKA", on: model.dep != nil, open: { model.depthOn() }, off: { model.depthOff() })
                    if model.onBlob != nil {
                        fxTile("blob", "BLOB", on: false, open: { model.onSave?(model.json); model.onBlob?() }, off: {})
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16).padding(.top, 8)
                .transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
    }
    private func fxTile(_ ic: String, _ t: String, on: Bool, open: @escaping () -> Void, off: @escaping () -> Void) -> some View {
        Button { tick.selectionChanged(); open() } label: {
            VStack(spacing: 7) {
                PixelIcon(ic, px: 2, color: on ? QC.amber : QC.fg.opacity(0.85)).qGlow(on, 5)
                Text(t).font(QFont.pixel(9)).foregroundStyle(on ? QC.amber : QC.fg.opacity(0.8))
            }
            .frame(width: 86, height: 70).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .qGlass(RoundedRectangle(cornerRadius: 16, style: .continuous), interactive: true)
        .overlay(alignment: .topTrailing) {
            if on {
                Button { tick.selectionChanged(); off() } label: {
                    PixelIcon("x", px: 1, color: QC.fg).frame(width: 22, height: 22).background(Circle().fill(Color.black.opacity(0.55))).padding(6).contentShape(Rectangle())
                }
                .buttonStyle(.plain).offset(x: 8, y: -8)
            }
        }
    }

    private func emptyPage(_ ic: String, _ t: String) -> some View {
        HStack(spacing: 10) {
            PixelIcon(ic, px: 1.5, color: QC.dim)
            Text(t).font(QFont.pixel(9)).foregroundStyle(QC.dim)
        }
        .frame(maxWidth: .infinity).frame(height: 60)
    }

    private func rulerFor(_ p: DemoParam, label: String) -> some View {
        QRuler(value: model.value(p), p: p, def: model.def(p), label: label,
               set: { model.set(p, $0) }, end: { model.commit() }, reset: { model.reset(p) })
            .id(p.id)
    }

    private var filmStrip: some View {
        ScrollViewReader { sp in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach([model.films.first { $0.id == "NONE" } ?? DemoModel.FilmItem(id: "NONE", sub: "", colors: [], v2: false, gl: 0)] + [DemoModel.FilmItem(id: "+rec", sub: "", colors: [], v2: false, gl: 0)] + model.films.filter { $0.id != "NONE" }) { f in
                        if f.id == "+rec" { recipeTile } else { filmTile(f) }
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 4)
            }
            .onAppear { sp.scrollTo(model.film, anchor: .center) }
        }
        .frame(height: 110)
    }
    private var recipeTile: some View {
        VStack(spacing: 7) {
            PixelIcon("recipe", px: 2, color: QC.icon).frame(width: 80, height: 80)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(QC.panel))
            Text("Recepty").font(QFont.text(12)).foregroundStyle(QC.mute).lineLimit(1).frame(height: 14)
        }
        .contentShape(Rectangle())
        .onTapGesture { tick.selectionChanged(); model.recipesOpen = true }
    }
    private func filmTile(_ f: DemoModel.FilmItem) -> some View {
        let on = f.id == model.film, none = f.id == "NONE"
        return VStack(spacing: 7) {
            ZStack(alignment: .bottom) {
                Group {
                    if let t = model.thumbs[f.id] { Image(uiImage: t).resizable().aspectRatio(contentMode: .fill) }
                    else if let o = model.original { Image(uiImage: o).resizable().aspectRatio(contentMode: .fill).opacity(none ? 1 : 0.35) }
                    else { QC.up }
                }
                .frame(width: 80, height: 80).clipped()
                if !none, !f.colors.isEmpty {   // proužek = barvy kazety
                    HStack(spacing: 0) { ForEach(0..<min(3, f.colors.count), id: \.self) { i in f.colors[i] } }.frame(width: 80, height: 6)
                }
            }
            .frame(width: 80, height: 80)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(3).overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(on ? QC.amber : .clear, lineWidth: 2)).padding(-3)
            Text(none ? "Bez filmu" : f.id).font(none ? QFont.text(12) : QFont.pixel(12)).foregroundStyle(on ? QC.amber : QC.mute)
                .lineLimit(1).minimumScaleFactor(0.8).frame(width: 80, height: 14)
        }
        .contentShape(Rectangle())
        .id(f.id)
        .scaleEffect(model.peek == f.id ? 1.05 : 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: model.peek)
        .onTapGesture {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { if !(none && on) { model.setFilm(f.id) } }
            tick.selectionChanged()
        }
        .onLongPressGesture(minimumDuration: 0.035, maximumDistance: 12, pressing: { p in if !p, model.peek != nil { model.peek = nil; UIImpactFeedbackGenerator(style: .soft).impactOccurred() } },
                            perform: { model.peek = f.id; UIImpactFeedbackGenerator(style: .light).impactOccurred() })
        .accessibilityLabel(none ? "Bez filmu" : "Film \(f.id)").accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    private var adjChips: some View {
        ScrollViewReader { sp in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(DemoModel.adj) { a in
                        chip(on: a.id == model.param, dotOn: model.changed(a), label: a.label, val: a.text(model.value(a))) {
                            PixelIcon(a.icon, px: 2, color: a.id == model.param ? QC.amber : QC.icon)
                        } tap: { withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { model.param = a.id } }
                        .id(a.id)
                    }
                    Rectangle().fill(QC.line).frame(width: 1, height: 44).padding(.horizontal, 8)
                    chip(on: false, dotOn: curveChanged, label: "Křivka") { PixelIcon(rows: AdvIcons.curve, px: 2, color: QC.fg.opacity(0.6)) } tap: { openAdv("curve") }.id("curve")
                    chip(on: false, dotOn: model.hsl.contains { $0.contains { abs($0) > 1e-6 } }, label: "HSL") { HslIcon(on: false) } tap: { openAdv("hsl") }.id("hsl")
                    chip(on: false, dotOn: model.grade.values.contains { ($0.count > 1 ? $0[1] : 0) > 1e-6 }, label: "Grading") { PixelIcon(rows: AdvIcons.wheel, px: 2, color: QC.fg.opacity(0.6)) } tap: { openAdv("grade") }.id("grade")
                    chip(on: false, dotOn: model.maskOn, label: "Masky") { PixelIcon(rows: AdvIcons.mask, px: 2, color: QC.fg.opacity(0.6)) } tap: { openAdv("mask"); model.flashMask() }.id("mask")
                }
                .padding(.horizontal, 12)
            }
            .onAppear { sp.scrollTo(model.lastChip ?? model.param, anchor: .center) }
        }
    }
    private var curveChanged: Bool { model.curve.values.contains { $0.count != 2 || abs($0[0][1]) > 1e-6 || abs($0[1][1] - 1) > 1e-6 } }
    private func openAdv(_ k: String) { withAnimation(.spring(response: 0.42, dampingFraction: 0.84)) { model.adv = k }; tick.selectionChanged() }
    /// pod ikonou je hodnota, když je změněná (u Křivky, HSL… jen bod); místo pro ni je vždycky
    private func chip<I: View>(on: Bool, dotOn: Bool, label: String, val: String? = nil, @ViewBuilder icon: () -> I, tap: @escaping () -> Void) -> some View {
        Button { tap(); tick.selectionChanged() } label: {
            VStack(spacing: 5) {
                icon().frame(height: 24)
                Text(label).font(QFont.text(12)).foregroundStyle(on ? QC.fg : QC.mute).lineLimit(1).minimumScaleFactor(0.85)
                ZStack {
                    if dotOn { if let val { Text(val).font(QFont.mono(12)).foregroundStyle(QC.amber).lineLimit(1) } else { Rectangle().fill(QC.amber).frame(width: 5, height: 5) } }
                }
                .frame(height: 14)
            }
            .frame(width: 72, height: 80)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(on ? QC.up : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(0..<4, id: \.self) { i in
                let on = model.tab == i
                let ic = ["film", "sliders", "crop", "magic"][i], t = ["Filmy", "Úpravy", "Ořez", "Efekty"][i]
                Button {
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) { model.tab = i }; if i != 1 { model.adv = nil }
                    tick.selectionChanged()
                } label: {
                    VStack(spacing: 2) {
                        PixelIcon(ic, px: 1.5, color: on ? QC.amber : QC.icon)
                        Text(t).font(QFont.text(12, .medium)).foregroundStyle(on ? QC.amber : QC.mute)
                    }
                    .frame(maxWidth: .infinity).frame(height: 52)
                    .background { if on { Capsule().fill(Color.white.opacity(0.09)).matchedGeometryEffect(id: "tab", in: ns) } }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .qGlass(Capsule())
    }

    private func toastView(_ t: String) -> some View {
        HStack(spacing: 14) {
            Text(t).font(QFont.text(13, .medium)).foregroundStyle(QC.fg).lineLimit(3).multilineTextAlignment(.leading)
            if model.toastUndo {
                Button("Zpět") { model.undo(); withAnimation { model.toast = nil } }.font(QFont.text(13, .semibold)).foregroundStyle(QC.amber)
            }
            if let a = model.toastAct {
                Button(a.label) { withAnimation { model.toast = nil }; model.toastAct = nil; a.fn() }.font(QFont.text(13, .semibold)).foregroundStyle(QC.amber)
            }
        }
        .padding(.horizontal, 18).frame(height: 44)
        .qGlass(Capsule())
        .frame(maxHeight: .infinity, alignment: .top).padding(.top, 60)
        .transition(.move(edge: .top).combined(with: .opacity))
        .zIndex(6)
    }
}

/// pravítko jako ve webu: velké číslo (Doto), popisek, dílky po 7 bodech, žlutě vyplněný rozsah od výchozí hodnoty, čísla pod dílky,
/// tah prstem relativně se setrvačností, cvaknutí na hlavních dílcích od výchozí, dvojťuk = výchozí
struct QRuler: View {
    let value: Double
    let p: DemoParam
    let def: Double
    let label: String
    let set: (Double) -> Void
    let end: () -> Void
    let reset: () -> Void
    @State private var start: Double?
    @State private var cur: Double?          // hodnota během tahu / setrvačnosti (plynule mezi kroky)
    @State private var coast: Timer?
    @State private var vel = 0.0           // setrvačnost: hodnota za snímek
    private let gap: CGFloat = 7
    private let tick = UISelectionFeedbackGenerator()
    private let thump = UIImpactFeedbackGenerator(style: .medium)
    @State private var holdX: CGFloat?       // magnet: kde prst „chytil“ výchozí hodnotu
    @State private var anchorX: CGFloat = 0

    private var n: Int { Int(((p.max - p.min) / p.step).rounded()) }
    private var major: Int { n <= 130 ? 5 : 10 }
    private var nums: Int { n <= 130 ? 20 : 50 }
    private var di: Int { Int(((def - p.min) / p.step).rounded()) }
    private func fmtNum(_ v: Double) -> String {
        if p.id == "exp" { let r = (v * 10).rounded() / 10; return (r > 0 ? "+" : r < 0 ? "−" : "") + String(format: r == r.rounded() ? "%.0f" : "%.1f", abs(r)).replacingOccurrences(of: ".", with: ",") }
        return p.text(v)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).font(QFont.text(14)).foregroundStyle(QC.mute).lineLimit(1)
                Spacer(minLength: 8)
                Text(p.text(cur.map { snap($0) } ?? value)).font(QFont.dot(24)).foregroundStyle(QC.fg).monospacedDigit()
            }
            .padding(.horizontal, 20).frame(height: 28).contentShape(Rectangle())
            .onTapGesture(count: 2) { reset() }
            GeometryReader { g in
                let vi = ((cur ?? value) - p.min) / p.step
                Canvas { ctx, size in
                    let mid = size.width / 2
                    let i0 = max(0, Int(vi - Double(mid / gap)) - 2), i1 = min(n, Int(vi + Double(mid / gap)) + 2)
                    let a = min(Int(vi.rounded()), di), b = max(Int(vi.rounded()), di)
                    guard i0 <= i1 else { return }
                    for i in i0...i1 {
                        let x = (mid + CGFloat(Double(i) - vi) * gap).rounded()
                        let big = (i - di) % major == 0, fill = i >= a && i <= b
                        let h: CGFloat = big ? 16 : 8, w: CGFloat = big ? 1.5 : 1
                        let col: Color = fill ? (big ? QC.amber : Color(red: 1, green: 196 / 255, blue: 61 / 255).opacity(0.75)) : (big ? QC.mute : Color(hex: "#5e574e"))
                        ctx.fill(Path(CGRect(x: x, y: 20 - h, width: w, height: h)), with: .color(col))
                        if (i - di) % nums == 0 {
                            ctx.draw(Text(fmtNum(p.min + Double(i) * p.step)).font(QFont.mono(10)).foregroundColor(i == di ? QC.fg : QC.mute),
                                     at: CGPoint(x: x + 0.5, y: 30))
                        }
                    }
                    // ryska s trojúhelníčkem
                    var m = Path(); m.addRoundedRect(in: CGRect(x: mid - 1, y: 0, width: 2, height: 22), cornerSize: CGSize(width: 1, height: 1))
                    m.move(to: CGPoint(x: mid - 5, y: -1)); m.addLine(to: CGPoint(x: mid + 5, y: -1)); m.addLine(to: CGPoint(x: mid, y: 4)); m.closeSubpath()
                    ctx.drawLayer { l in l.addFilter(.shadow(color: QC.amber.opacity(0.75), radius: 4)); l.fill(m, with: .color(QC.amber)) }
                }
                .frame(width: g.size.width, height: 40)
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.16), .init(color: .black, location: 0.84), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 1).onChanged { v in
                    coast?.invalidate(); coast = nil
                    let t = v.translation.width
                    if start == nil { start = cur ?? value; anchorX = 0; holdX = nil; tick.prepare(); thump.prepare() }
                    var raw = (start ?? value) - Double((t - anchorX) / gap) * p.step
                    if let h = holdX {
                        if abs(t - h) < 12 { raw = def }
                        else { start = def; anchorX = h + (t > h ? 12 : -12); holdX = nil; raw = def - Double((t - anchorX) / gap) * p.step }
                    } else {
                        let prev = cur ?? value
                        if (prev - def) * (raw - def) < 0 { holdX = anchorX + CGFloat(((start ?? value) - def) / p.step) * gap; raw = def; thump.impactOccurred() }
                    }
                    move(to: raw)
                }.onEnded { v in
                    start = nil; holdX = nil
                    vel = -Double(v.velocity.width / gap) * p.step / 60
                    guard abs(vel) > p.step * 0.4 else { finish(); return }
                    coast = Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { _ in
                        DispatchQueue.main.async { step() }
                    }
                })
                .simultaneousGesture(TapGesture(count: 2).onEnded { coast?.invalidate(); coast = nil; cur = nil; reset(); thump.impactOccurred() })
            }
            .frame(height: 40).padding(.top, 6)
        }
        .frame(height: 78)
    }
    private func step() {
        guard coast != nil else { return }
        let prev = cur ?? value, nx = prev + vel
        if (prev - def) * (nx - def) < 0 { move(to: def); thump.impactOccurred(); coast?.invalidate(); coast = nil; finish(); return } // setrvačnost se zastaví na výchozí
        move(to: nx); vel *= 0.92
        let c = cur ?? value
        if abs(vel) < p.step * 0.15 || c <= p.min || c >= p.max { coast?.invalidate(); coast = nil; finish() }
    }
    private func snap(_ v: Double) -> Double { min(p.max, max(p.min, p.min + ((v - p.min) / p.step).rounded() * p.step)) }
    private func move(to raw: Double) {
        let c = min(p.max, max(p.min, raw))
        let old = Int((((cur ?? value) - p.min) / p.step).rounded()), ni = Int(((c - p.min) / p.step).rounded())
        cur = c
        if ni != old {
            if ni != di, (ni - di) % major == 0 { tick.selectionChanged() }
            set(snap(c))
        }
    }
    private func finish() { if let c = cur { set(snap(c)) }; cur = nil; end() }
}

/// řádek s posuvníkem jako web .srow: žlutý úsek od výchozí hodnoty, jezdec ze skla, tah relativně, dvojťuk = výchozí
struct QRangeRow: View {
    let label: String
    let value: Double, min: Double, max: Double, def: Double
    let text: (Double) -> String
    var tintEnd: Color = QC.amber
    let set: (Double) -> Void
    let end: () -> Void
    @State private var start: Double?
    @State private var holdX: CGFloat?
    @State private var anchorX: CGFloat = 0
    private let thump = UIImpactFeedbackGenerator(style: .medium)
    var body: some View {
        HStack(spacing: 12) {
            Text(label).font(QFont.text(13)).foregroundStyle(QC.mute).frame(width: 96, alignment: .leading).lineLimit(1)
            GeometryReader { g in
                let W = g.size.width - 26, f = { (v: Double) in 13 + CGFloat((v - min) / (max - min)) * W } // jezdec nepřesahuje začátek / konec dráhy
                let x = f(value), d = f(def)
                ZStack(alignment: .leading) {
                    Capsule().fill(QC.line).frame(width: W, height: 4).offset(x: 13)
                    Capsule().fill(tintEnd).frame(width: Swift.max(2, abs(x - d)), height: 4).offset(x: Swift.min(x, d)).shadow(color: tintEnd.opacity(0.5), radius: 3)
                    Capsule().fill(Color.white).frame(width: 26, height: 18).shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                        .qGlass(Capsule(), interactive: true)
                        .offset(x: x - 13)
                }
                .frame(width: g.size.width, height: g.size.height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 1).onChanged { v in
                    let t = v.translation.width, r = max - min
                    if start == nil { start = value; anchorX = 0; holdX = nil; thump.prepare() }
                    var nv = (start ?? value) + Double((t - anchorX) / W) * r
                    if let h = holdX { // magnet: výchozí drží 10 bodů tahu, pak jede dál od ní (jdou i malé hodnoty)
                        if abs(t - h) < 10 { nv = def }
                        else { start = def; anchorX = h + (t > h ? 10 : -10); holdX = nil; nv = def + Double((t - anchorX) / W) * r }
                    } else if (value - def) * (nv - def) < 0 {
                        holdX = anchorX + CGFloat((def - (start ?? value)) / r) * W; nv = def; thump.impactOccurred()
                    }
                    set((Swift.min(max, Swift.max(min, nv)) * 100).rounded() / 100)
                }.onEnded { _ in start = nil; holdX = nil; end() })
                .simultaneousGesture(TapGesture(count: 2).onEnded { set(def); end(); thump.impactOccurred() })
            }
            .frame(height: 30)
            Text(text(value)).font(QFont.mono(12, .medium)).monospacedDigit().foregroundStyle(QC.fg.opacity(0.85)).frame(width: 40, alignment: .trailing)
        }
    }
}

/// Advanced v Úpravách: Křivka / HSL / Grading v panelu (šipka zpět vlevo)
struct AdvPanel: View {
    @ObservedObject var model: DemoModel
    private var brushing: Bool { model.adv == "mask" && model.brush != nil }
    let kind: String
    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button { withAnimation(.spring(response: 0.42, dampingFraction: 0.84)) { model.adv = nil } } label: {
                    PixelIcon("back", px: 1.5, color: QC.fg.opacity(0.8)).frame(width: 36, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain).qGlass(Capsule(), interactive: true)
                Text(kind == "curve" ? "KŘIVKA" : kind == "hsl" ? "HSL · \(DemoModel.hslNames[model.hslSel].uppercased())" : kind == "mask" ? "MASKY · \((DemoModel.maskNames[model.maskSel] ?? "").uppercased())" : "GRADING")
                    .font(QFont.pixel(11)).foregroundStyle(QC.fg)
                Spacer()
                if kind == "mask" {
                    let inv = model.maskVal(model.maskSel, "inv") > 0.5
                    Button {
                        model.setMask(model.maskSel, "inv", inv ? 0 : 1); model.commit(); model.flashMask()
                        UISelectionFeedbackGenerator().selectionChanged()
                    } label: {
                        Text("OBRÁTIT").font(QFont.pixel(9)).foregroundStyle(inv ? QC.amber : QC.fg.opacity(0.8))
                            .padding(.horizontal, 12).frame(height: 32).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).qGlass(Capsule(), interactive: true)
                }
                if kind == "curve" {
                    Picker("Kanál", selection: $model.curveCh) { ForEach(["rgb", "r", "g", "b"], id: \.self) { Text($0.uppercased()).tag($0) } }
                        .pickerStyle(.segmented).frame(width: 150)
                }
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                        if kind == "curve" { model.setCurve([[0, 0], [1, 1]]) }
                        else if kind == "hsl" { for j in 0..<3 { model.setHsl(model.hslSel, j, 0) } }
                        else if kind == "mask" { for k in ["exp", "hil", "shad", "temp", "sat", "con", "edge", "inv", "cut"] { model.setMask(model.maskSel, k, 0) }; model.clearStrokes(model.maskSel); model.flashMask() }
                        else { for k in ["sh", "mid", "hi"] { model.setGrade(k, [0, 0]) } }
                    }
                    model.commit()
                    UISelectionFeedbackGenerator().selectionChanged()
                } label: {
                    PixelIcon("reset", px: 1.5, color: QC.fg.opacity(0.8)).frame(width: 36, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain).qGlass(Capsule(), interactive: true)
            }
            .padding(.horizontal, 16)
            switch kind {
            case "curve": CurveEditor(model: model).padding(.horizontal, 16)
            case "hsl": hsl
            case "mask": maskPanel
            default: GradeWheels(model: model).padding(.horizontal, 16)
            }
            Spacer(minLength: 0)
        }
    }
    static let maskRows: [(String, String, Double)] = [("exp", "Expozice", 2), ("hil", "Světla", 1), ("shad", "Stíny", 1), ("temp", "Teplota", 1), ("sat", "Sytost", 1), ("con", "Kontrast", 1)]
    static func maskText(_ k: String, _ v: Double) -> String {
        if k == "exp" { return (v > 0.004 ? "+" : v < -0.004 ? "−" : "") + String(format: "%.2f", abs(v)).replacingOccurrences(of: ".", with: ",") }
        let i = Int((v * 100).rounded()); return i > 0 ? "+\(i)" : i < 0 ? "−\(-i)" : "0"
    }
    /// Masky: Předmět / Obloha / Pozadí, pod tím lokální Expozice / Teplota / Sytost / Kontrast
    private var maskPanel: some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                ForEach(["subj", "sky", "bg", "depth"], id: \.self) { m in maskBtn(m) }
            }
            .padding(.horizontal, 16)
            HStack(spacing: 8) {
                brushBtn(1, "PŘIDAT"); brushBtn(0, "UBRAT")
                QMiniSlider(value: model.brushSize, min: 0.02, max: 0.3) { model.brushSize = $0 }
                if brushing {
                    Button { withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) { model.brush = nil }; UISelectionFeedbackGenerator().selectionChanged() } label: {
                        Text("HOTOVO").font(QFont.pixel(9)).foregroundStyle(QC.bg).padding(.horizontal, 12).frame(height: 32).background(Capsule().fill(QC.amber))
                    }.buttonStyle(.plain).transition(.opacity)
                } else {
                    Circle().stroke(QC.fg.opacity(0.7), lineWidth: 1).frame(width: 6 + model.brushSize * 60, height: 6 + model.brushSize * 60).frame(width: 26)
                }
            }
            .frame(height: 34)
            .padding(.horizontal, 16)
            if !brushing {
            if model.maskSel == "depth" {
                QRangeRow(label: "Hranice", value: model.maskVal("depth", "cut"), min: -1, max: 1, def: 0,
                          text: { let i = Int(($0 * 100).rounded()); return i > 0 ? "+\(i)" : i < 0 ? "−\(-i)" : "0" },
                          set: { model.setMask("depth", "cut", $0); model.flashMask(keep: true) }, end: { model.commit(); model.flashMask() })
                    .padding(.horizontal, 16)
            }
            QRangeRow(label: "Okraj", value: model.maskVal(model.maskSel, "edge"), min: -1, max: 1, def: 0,
                      text: { let i = Int(($0 * 100).rounded()); return i > 0 ? "+\(i)" : i < 0 ? "−\(-i)" : "0" },
                      set: { model.setMask(model.maskSel, "edge", $0); model.flashMask(keep: true) }, end: { model.commit(); model.flashMask() })
                .padding(.horizontal, 16)
            ForEach(Self.maskRows, id: \.0) { row in
                let k = row.0
                QRangeRow(label: row.1, value: model.maskVal(model.maskSel, k), min: -row.2, max: row.2, def: 0,
                          text: { Self.maskText(k, $0) },
                          set: { model.setMask(model.maskSel, k, $0); model.hideMask() }, end: { model.commit() })
            }
            .padding(.horizontal, 16)
            }
        }
    }
    private func brushBtn(_ b: Int, _ t: String) -> some View {
        let on = model.brush == b
        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { model.brush = on ? nil : b }
            UISelectionFeedbackGenerator().selectionChanged()
            if !on { model.flashMask() }
        } label: {
            HStack(spacing: 6) {
                PixelIcon(b == 1 ? "plus" : "minus", px: 1.5, color: on ? QC.amber : QC.fg.opacity(0.8)).qGlow(on, 4)
                Text(t).font(QFont.pixel(9)).foregroundStyle(on ? QC.amber : QC.fg.opacity(0.8))
            }
            .padding(.horizontal, 12).frame(height: 32).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(Capsule().strokeBorder(on ? QC.amber : QC.line, lineWidth: on ? 1.5 : 1))
    }
    private func maskBtn(_ m: String) -> some View {
        let on = m == model.maskSel, ok = model.masks == nil || model.maskFound(m)
        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { model.maskSel = m }
            UISelectionFeedbackGenerator().selectionChanged()
            if model.masks == nil { model.say("Hledám předmět a oblohu…") }
            else if !model.maskFound(m) { model.say(m == "depth" ? (model.depthMap == nil ? "Počítám hloubku…" : "Hloubka nejde") : m == "sky" ? "Obloha na fotce nenalezena" : "Předmět na fotce nenalezen") }
            model.flashMask()
        } label: {
            VStack(spacing: 3) {
                Text((DemoModel.maskNames[m] ?? m).uppercased()).font(QFont.pixel(10))
                    .foregroundStyle(on ? QC.amber : ok ? QC.fg.opacity(0.85) : QC.mute)
                    .frame(maxWidth: .infinity).frame(height: 30)
                    .qGlass(Capsule(), interactive: true)
                Circle().fill(model.maskChanged(m) ? QC.amber : .clear).frame(width: 4, height: 4)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
    private var hsl: some View {
        VStack(spacing: 6) {
            HStack(spacing: 0) {
                ForEach(0..<8, id: \.self) { i in
                    let on = i == model.hslSel
                    let ch = model.hsl.indices.contains(i) && model.hsl[i].contains { abs($0) > 1e-6 }
                    Button { withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) { model.hslSel = i }; UISelectionFeedbackGenerator().selectionChanged() } label: {
                        VStack(spacing: 3) {
                            Circle().fill(DemoModel.hslCols[i]).frame(width: on ? 30 : 24, height: on ? 30 : 24)
                                .overlay(Circle().stroke(Color.white, lineWidth: on ? 2 : 0))
                                .shadow(color: on ? DemoModel.hslCols[i].opacity(0.7) : .clear, radius: 6)
                            Circle().fill(ch ? QC.amber : .clear).frame(width: 4, height: 4)
                        }
                        .frame(maxWidth: .infinity).frame(height: 42).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            ForEach(0..<3, id: \.self) { j in
                let v = model.hsl.indices.contains(model.hslSel) && model.hsl[model.hslSel].count > j ? model.hsl[model.hslSel][j] : 0
                QRangeRow(label: ["Odstín", "Sytost", "Jas"][j], value: v, min: -1, max: 1, def: 0, text: { "\(Int(($0 * 100).rounded()))" },
                          tintEnd: DemoModel.hslCols[model.hslSel], set: { model.setHsl(model.hslSel, j, $0) }, end: { model.commit() })
            }
            .padding(.horizontal, 16)
        }
    }
}

/// tónová křivka: ťuknutí přidá bod, tah posouvá (body se nepředbíhají), dvojťuk = rovná; monotónní kubika jako ve webu
struct CurveEditor: View {
    @ObservedObject var model: DemoModel
    @State private var drag = -1
    @State private var p0: [Double]?
    private var col: Color { ["rgb": QC.fg, "r": Color(hex: "#ff6b5e"), "g": Color(hex: "#5fe08a"), "b": Color(hex: "#5fa8ff")][model.curveCh] ?? QC.fg }
    var body: some View {
        GeometryReader { g in
            let W = g.size.width, H = g.size.height, pts = model.curve[model.curveCh] ?? [[0, 0], [1, 1]]
            Canvas { ctx, _ in
                var grid = Path()
                for i in 1..<4 { let x = W * CGFloat(i) / 4, y = H * CGFloat(i) / 4; grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: H)); grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: W, y: y)) }
                ctx.stroke(grid, with: .color(Color(hex: "#26231f")), lineWidth: 1)
                var dg = Path(); dg.move(to: CGPoint(x: 0, y: H)); dg.addLine(to: CGPoint(x: W, y: 0)); ctx.stroke(dg, with: .color(Color(hex: "#3a3530")), lineWidth: 1)
                let lut = CurveEditor.mono(pts)
                var c = Path()
                for i in 0..<256 { let pt = CGPoint(x: CGFloat(i) / 255 * W, y: H - CGFloat(lut[i]) * H); i == 0 ? c.move(to: pt) : c.addLine(to: pt) }
                ctx.stroke(c, with: .color(col), lineWidth: 2.5)
                for p in pts {
                    let r = CGRect(x: CGFloat(p[0]) * W - 7, y: H - CGFloat(p[1]) * H - 7, width: 14, height: 14)
                    ctx.fill(Path(ellipseIn: r), with: .color(QC.bg)); ctx.stroke(Path(ellipseIn: r), with: .color(col), lineWidth: 2.5)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                var ps = pts
                if drag < 0 {
                    let x = Double(Swift.min(1, Swift.max(0, v.startLocation.x / W))), y = Double(Swift.min(1, Swift.max(0, 1 - v.startLocation.y / H)))
                    let near = ps.indices.min { hypot(ps[$0][0] - x, (ps[$0][1] - y) * 0.62) < hypot(ps[$1][0] - x, (ps[$1][1] - y) * 0.62) }
                    if let i = near, hypot(ps[i][0] - x, (ps[i][1] - y) * 0.62) < 0.12 { drag = i }
                    else { ps.append([x, y]); ps.sort { $0[0] < $1[0] }; drag = ps.firstIndex { $0[0] == x } ?? -1 }
                    p0 = drag >= 0 ? ps[drag] : nil
                    UISelectionFeedbackGenerator().selectionChanged()
                }
                guard drag >= 0, drag < ps.count, let s0 = p0 else { return }
                let x = s0[0] + Double(v.translation.width / W) * 0.6, y = Swift.min(1, Swift.max(0, s0[1] - Double(v.translation.height / H) * 0.6))
                let lastI = ps.count - 1
                var nx = Swift.min(1, Swift.max(0, x))
                if ps.count > 1 {
                    if drag == 0 { nx = Swift.min(nx, ps[1][0] - 0.02) }
                    else if drag == lastI { nx = Swift.max(nx, ps[lastI - 1][0] + 0.02) }
                    else { nx = Swift.min(Swift.max(nx, ps[drag - 1][0] + 0.02), ps[drag + 1][0] - 0.02) }
                }
                ps[drag] = [nx, y]
                model.setCurve(ps)
            }.onEnded { _ in drag = -1; p0 = nil; model.commit() })
        }
        .frame(height: 150)
        .background(Color.white.opacity(0.02), in: RoundedRectangle(cornerRadius: 10))
    }
    static func mono(_ pts0: [[Double]]) -> [Double] {
        let p = pts0.sorted { $0[0] < $1[0] }, n = p.count
        var out = [Double](repeating: 0, count: 256)
        guard n >= 2 else { return (0..<256).map { Double($0) / 255 } }
        var dx = [Double](repeating: 0, count: n - 1), dy = dx, m = [Double](repeating: 0, count: n)
        for i in 0..<(n - 1) { dx[i] = p[i + 1][0] - p[i][0]; if dx[i] == 0 { dx[i] = 1e-6 }; dy[i] = (p[i + 1][1] - p[i][1]) / dx[i] }
        m[0] = dy[0]; m[n - 1] = dy[n - 2]
        if n > 2 { for i in 1..<(n - 1) { m[i] = dy[i - 1] * dy[i] <= 0 ? 0 : 3 * (dx[i - 1] + dx[i]) / ((2 * dx[i] + dx[i - 1]) / dy[i - 1] + (dx[i] + 2 * dx[i - 1]) / dy[i]) } }
        for k in 0..<256 {
            let x = Double(k) / 255
            var i = 0; while i < n - 2 && x > p[i + 1][0] { i += 1 }
            if x <= p[0][0] { out[k] = p[0][1]; continue }
            if x >= p[n - 1][0] { out[k] = p[n - 1][1]; continue }
            let h = dx[i], t = (x - p[i][0]) / h, t2 = t * t, t3 = t2 * t
            out[k] = Swift.min(1, Swift.max(0, (2 * t3 - 3 * t2 + 1) * p[i][1] + (t3 - 2 * t2 + t) * h * m[i] + (-2 * t3 + 3 * t2) * p[i + 1][1] + (t3 - t2) * h * m[i + 1]))
        }
        return out
    }
}

/// color grading: tři kolečka (stíny / střed / světla), bod = [úhel, síla] jako web, dvojťuk = střed
struct GradeWheels: View {
    @ObservedObject var model: DemoModel
    @State private var gs: [String: CGPoint] = [:]   // poloha bodu na začátku tahu
    var body: some View {
        HStack(spacing: 14) {
            ForEach(["sh", "mid", "hi"], id: \.self) { k in
                VStack(spacing: 6) {
                    wheel(k)
                    Text(["sh": "Stíny", "mid": "Střed", "hi": "Světla"][k] ?? "").font(QFont.text(10.5)).foregroundStyle(QC.mute)
                }
            }
        }
    }
    private func wheel(_ k: String) -> some View {
        let v = model.grade[k] ?? [0, 0], a = v.first ?? 0, m = v.count > 1 ? v[1] : 0
        return GeometryReader { g in
            let R = g.size.width / 2, cx = CGFloat(cos(a) * m), cy = CGFloat(sin(a) * m)
            ZStack {
                Circle().fill(AngularGradient(colors: ["#e04848", "#e0c048", "#58d058", "#48c8e0", "#5058e0", "#d048d0", "#e04848"].map { Color(hex: $0) }, center: .center))
                Circle().fill(RadialGradient(colors: [Color(hex: "#191715").opacity(0.15), Color(hex: "#191715").opacity(0.85)], center: .center, startRadius: 0, endRadius: R * 0.75))
                Circle().stroke(Color.white, lineWidth: 2).frame(width: 13, height: 13).shadow(color: .black.opacity(0.6), radius: 3)
                    .offset(x: CGFloat(cos(a) * m) * R, y: -CGFloat(sin(a) * m) * R)
            }
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 2).onChanged { d in
                if gs[k] == nil { gs[k] = CGPoint(x: cx, y: cy) }
                let s0 = gs[k] ?? .zero
                var x = Double(s0.x + d.translation.width / R * 0.6), y = Double(s0.y - d.translation.height / R * 0.6)
                let r = hypot(x, y); if r > 1 { x /= r; y /= r }
                model.setGrade(k, [atan2(y, x), Swift.min(1, hypot(x, y))])
            }.onEnded { _ in gs[k] = nil; model.commit() })
            .onTapGesture(count: 2) { withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) { model.setGrade(k, [0, 0]) }; model.commit() }
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxHeight: 112)
    }
}

/// nastavení filmu (ťuknutí na vybraný film) – systémový list, na iOS 26 skleněný
struct FilmTuneSheet: View {
    @ObservedObject var model: DemoModel
    @State private var naming = false
    @State private var name = "vlastní"
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                PixelIcon("film", px: 2, color: QC.amber).qGlow(true, 5)
                Text(model.film).font(QFont.pixel(16)).foregroundStyle(QC.fg)
                Text(model.filmItem?.sub ?? "").font(QFont.text(12)).foregroundStyle(QC.fg.opacity(0.45))
                Spacer()
                if model.film != "NONE" {
                    Button { name = "vlastní"; naming = true } label: { PixelIcon("plus", px: 2, color: QC.fg.opacity(0.85)).frame(width: 32, height: 32) }
                        .buttonStyle(.plain).qGlass(Circle(), interactive: true)
                        .accessibilityLabel("Uložit jako vlastní film")
                }
                Button("Výchozí") {
                    let code = model.film, B = DemoModel.filmBase(code), F = DemoModel.factBase(code), md = DemoModel.myDef(code)
                    let atMine = !md.isEmpty && DemoModel.frows.allSatisfy { abs((FilmParams.num(model.P[$0.k]) ?? F[$0.k] ?? 0) - (B[$0.k] ?? 0)) < 0.005 }
                    for k in ["chr", "fsoft", "glow", "nexp", "lf"] { model.P.removeValue(forKey: k) }
                    model.P["str"] = 1.0; model.P["hal"] = 1.0; model.P["bloom"] = 0.15; model.P["grain"] = 0.5; model.P["gsize"] = 1.0
                    if !atMine { for (k, v) in md { model.P[k] = v } }
                    model.render(); model.commit()
                    if atMine {
                        model.say("\(code): tovární nastavení", act: ("Zapomenout moje", {
                            var all = (QStore.shared.get("myDef") as? [String: Any]) ?? [:]; all[code] = nil; QStore.shared.set("myDef", all)
                            var L = (QStore.shared.get("learn") as? [String: Any]) ?? [:]; L[code] = nil; QStore.shared.set("learn", L)
                        }))
                    }
                }
                    .font(QFont.text(13, .medium)).foregroundStyle(QC.amber).buttonStyle(.plain)
                    .padding(.horizontal, 14).frame(height: 32).qGlass(Capsule(), interactive: true)
            }.padding(.bottom, 4)
            ForEach(DemoModel.tune) { p in
                QRangeRow(label: p.label, value: model.value(p), min: p.min, max: p.max, def: model.def(p), text: p.text,
                          set: { model.set(p, $0) }, end: { model.commit() })
            }
            MistRow(model: model)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20).padding(.top, 20)
        .preferredColorScheme(.dark)
        .alert("Uložit jako vlastní film · \(model.film)", isPresented: $naming) {
            TextField("název, třeba jemná", text: $name)
            Button("Uložit") { model.saveAsFilm(name) }
            Button("Zrušit", role: .cancel) {}
        }
    }
}

/// celá obrazovka: zoom dvěma prsty, dvojťuk = 1× / 2,5×, podržení = před, tah kterýmkoli směrem (bez zoomu) = zavřít
struct FullView: View {
    let image: UIImage
    let before: UIImage?
    let close: () -> Void
    @State private var scale: CGFloat = 1
    @State private var base: CGFloat = 1
    @State private var off: CGSize = .zero
    @State private var offBase: CGSize = .zero
    @State private var showBefore = false
    @State private var gone = false
    var body: some View {
        let d = hypot(off.width, off.height), zoomed = scale > 1.01
        return ZStack {
            Color.black.opacity(gone ? 0 : zoomed ? 1 : Double(Swift.max(0.25, 1 - d / 420))).ignoresSafeArea()
            ZStack { // před leží pod / nad po ve stejném rámu → přepnutí jen průhledností, nic neposkočí
                Image(uiImage: image).resizable().aspectRatio(contentMode: .fit)
                if let b = before { Image(uiImage: b).resizable().aspectRatio(contentMode: .fit).opacity(showBefore ? 1 : 0) }
            }
                .compositingGroup()
                .opacity(gone ? 0 : 1)
                .scaleEffect(scale * (zoomed ? 1 : Swift.max(0.82, 1 - d / 1600))).offset(off)
                .gesture(MagnificationGesture().onChanged { scale = Swift.max(1, base * $0) }.onEnded { _ in base = scale; if scale <= 1.01 { withAnimation(.spring()) { off = .zero; offBase = .zero } } })
                .simultaneousGesture(DragGesture(minimumDistance: 6, coordinateSpace: .global).onChanged { g in
                    guard !gone else { return }
                    off = CGSize(width: offBase.width + g.translation.width, height: offBase.height + g.translation.height)
                }.onEnded { g in
                    if scale > 1.01 { offBase = off; return }
                    let far = hypot(g.translation.width, g.translation.height), fling = hypot(g.predictedEndTranslation.width, g.predictedEndTranslation.height)
                    if far > 90 || fling > 260 {
                        let k = 1.6 / Swift.max(1, far) * Swift.max(far, 260) // dojet ve směru tahu a zmizet
                        withAnimation(.easeOut(duration: 0.22)) { off = CGSize(width: g.translation.width * k, height: g.translation.height * k); gone = true }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { close() }
                    } else { withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { off = .zero; offBase = .zero } }
                })
                .onTapGesture(count: 2) { withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { if scale > 1.01 { scale = 1; base = 1; off = .zero; offBase = .zero } else { scale = 2.5; base = 2.5 } } }
                .onLongPressGesture(minimumDuration: 0.2, maximumDistance: 10, pressing: { p in
                    if p != showBefore { UIImpactFeedbackGenerator(style: p ? .light : .soft).impactOccurred() }
                    withAnimation(.easeOut(duration: 0.1)) { showBefore = p } }, perform: {})
            if showBefore {
                Text("PŘED").font(QFont.pixel(11)).foregroundStyle(QC.fg).padding(.horizontal, 12).frame(height: 28).qGlass(Capsule())
                    .frame(maxHeight: .infinity, alignment: .top).padding(.top, 60).allowsHitTesting(false)
            }
        }
    }
}


/// štětec masky: tah po fotce přidá / ubere (měkký okraj), kroužek ukazuje velikost
struct BrushLayer: View {
    static let lift: CGFloat = 64
    @ObservedObject var model: DemoModel
    @State private var pt: CGPoint?
    var body: some View {
        GeometryReader { g in
            let z = max(1, model.bz), rv = model.brushSize * g.size.width / z, lift = Self.lift / z
            ZStack {
                Color.clear.contentShape(Rectangle())
                if let f = pt {
                    // kreslí se kousek nad prstem (prst nezakryje, kam se kreslí); od prstu vede čárka ke kroužku
                    let p = CGPoint(x: f.x, y: f.y - lift)
                    Path { q in q.move(to: CGPoint(x: f.x, y: f.y - 6 / z)); q.addLine(to: CGPoint(x: p.x, y: p.y + rv)) }
                        .stroke(Color.white.opacity(0.85), style: StrokeStyle(lineWidth: 1.2 / z, lineCap: .round)).allowsHitTesting(false)
                    Circle().fill(Color.white.opacity(0.85)).frame(width: 5 / z, height: 5 / z).position(x: f.x, y: f.y - 6 / z).allowsHitTesting(false)
                    Circle().strokeBorder(Color.white.opacity(0.9), lineWidth: 1.2 / z).background(Circle().fill(Color.white.opacity(model.brush == 1 ? 0.1 : 0.02)))
                        .frame(width: rv * 2, height: rv * 2).position(p).allowsHitTesting(false)
                }
            }
            .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                if model.pinching { pt = nil; return }
                pt = d.location
                model.brushAt(Double(d.location.x / max(1, g.size.width)), Double((d.location.y - lift) / max(1, g.size.height)))
            }.onEnded { _ in pt = nil; model.brushEnd() })
        }
    }
}

/// malý posuvník (velikost štětce)
struct QMiniSlider: View {
    let value: Double, min: Double, max: Double
    let set: (Double) -> Void
    @State private var start: Double?
    var body: some View {
        GeometryReader { g in
            let W = g.size.width, x = CGFloat((value - min) / (max - min)) * W
            ZStack(alignment: .leading) {
                Capsule().fill(QC.line).frame(height: 4)
                Capsule().fill(QC.fg.opacity(0.5)).frame(width: Swift.max(2, x), height: 4)
                Capsule().fill(Color.white).frame(width: 22, height: 16).qGlass(Capsule(), interactive: true).offset(x: x - 11)
            }
            .frame(width: W, height: g.size.height).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1).onChanged { v in
                if start == nil { start = value }
                set(Swift.min(max, Swift.max(min, (start ?? value) + Double(v.translation.width / W) * (max - min))))
            }.onEnded { _ in start = nil })
        }
        .frame(height: 30)
    }
}

/// mřížka třetin přes fotku při ořezu
struct CropGrid: View {
    var body: some View {
        GeometryReader { g in
            Path { p in
                for i in 1...2 {
                    let x = g.size.width * CGFloat(i) / 3, y = g.size.height * CGFloat(i) / 3
                    p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: g.size.height))
                    p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: g.size.width, y: y))
                }
            }
            .stroke(Color.white.opacity(0.35), lineWidth: 0.6)
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Color.white.opacity(0.6), lineWidth: 1))
        }
    }
}

/// gesta ořezu: tah = posun výřezu, dva prsty = zoom (jako cropGestures ve webu)
struct CropGestureLayer: View {
    @ObservedObject var model: DemoModel
    @State private var base: [String: Double]?
    var body: some View {
        GeometryReader { g in
            Color.clear.contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 1).onChanged { d in
                    if base == nil { base = model.crop }
                    guard let b = base else { return }
                    var c = model.crop
                    let s = c["s"] ?? 1, cv = model.cropCover(c["ar"] ?? 0)
                    c["x"] = (b["x"] ?? 0) - Double(d.translation.width / max(1, g.size.width)) * cv.0 / s
                    c["y"] = (b["y"] ?? 0) + Double(d.translation.height / max(1, g.size.height)) * cv.1 / s
                    model.setCrop(c)
                }.onEnded { _ in base = nil; model.commit() })
                .simultaneousGesture(MagnificationGesture().onChanged { m in
                    if base == nil { base = model.crop }
                    guard let b = base else { return }
                    var c = model.crop; c["s"] = min(5, max(1, (b["s"] ?? 1) * Double(m))); model.setCrop(c)
                }.onEnded { _ in base = nil; model.commit() })
                .onTapGesture(count: 2) { var c = model.crop; c["s"] = 1; c["x"] = 0; c["y"] = 0; model.setCrop(c); model.commit() }
        }
    }
}


/// Efekty → Hloubka: Bokeh (sklo, clona) / Mlha (síla) / Mapa; ťuknutí na fotku = rovina ostření
struct DepthPanel: View {
    @ObservedObject var model: DemoModel
    var body: some View {
        let mode = model.depStr("mode", "bokeh")
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button { withAnimation(.spring(response: 0.42, dampingFraction: 0.84)) { model.fxOpen = nil } } label: {
                    PixelIcon("back", px: 1.5, color: QC.fg.opacity(0.8)).frame(width: 36, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain).qGlass(Capsule(), interactive: true)
                Text("HLOUBKA").font(QFont.pixel(11)).foregroundStyle(QC.fg)
                Spacer()
                Button { model.depthOff(); UISelectionFeedbackGenerator().selectionChanged() } label: {
                    Text("VYPNOUT").font(QFont.pixel(9)).foregroundStyle(QC.fg.opacity(0.8)).padding(.horizontal, 12).frame(height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain).qGlass(Capsule(), interactive: true)
            }
            .padding(.horizontal, 16)
            seg([("bokeh", "BOKEH"), ("fog", "MLHA"), ("hal", "HALATION"), ("map", "MAPA")], mode) { model.setDep("mode", $0); model.commit(); model.scheduleThumbs() }
            if mode == "bokeh" {
                seg([("kruh", "KRUH"), ("helios", "HELIOS"), ("ana", "ANAMORF")], model.depStr("lens", "kruh")) { model.setDep("lens", $0); model.commit(); model.scheduleThumbs() }
                let fi = Double(DemoModel.fstops.enumerated().min { abs($0.element - model.depNum("f", 2.8)) < abs($1.element - model.depNum("f", 2.8)) }?.offset ?? 3)
                QRangeRow(label: "Clona", value: fi, min: 0, max: Double(DemoModel.fstops.count - 1), def: 3,
                          text: { "f/" + String(format: DemoModel.fstops[Int($0.rounded())] < 10 ? "%.1f" : "%.0f", DemoModel.fstops[Int($0.rounded())]).replacingOccurrences(of: ".", with: ",") },
                          set: { let i = Int($0.rounded()); if abs(DemoModel.fstops[i] - model.depNum("f", 2.8)) > 0.01 { model.setDep("f", DemoModel.fstops[i]); UISelectionFeedbackGenerator().selectionChanged() } },
                          end: { model.commit(); model.scheduleThumbs() })
                    .padding(.horizontal, 16)
            } else if mode == "fog" || mode == "hal" {
                QRangeRow(label: "Síla", value: model.depNum("amt", 0.6), min: 0, max: 1, def: 0.6,
                          text: { "\(Int(($0 * 100).rounded()))" },
                          set: { model.setDep("amt", $0) }, end: { model.commit(); model.scheduleThumbs() })
                    .padding(.horizontal, 16)
            }
            Spacer(minLength: 0)
        }
    }
    private func seg(_ items: [(String, String)], _ cur: String, _ pick: @escaping (String) -> Void) -> some View {
        HStack(spacing: 6) {
            ForEach(items, id: \.0) { it in
                let on = it.0 == cur
                Button { withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { pick(it.0) }; UISelectionFeedbackGenerator().selectionChanged() } label: {
                    Text(it.1).font(QFont.pixel(9)).foregroundStyle(on ? QC.amber : QC.fg.opacity(0.75)).lineLimit(1).fixedSize()
                        .frame(maxWidth: .infinity).frame(height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .background(Capsule().strokeBorder(on ? QC.amber : QC.line, lineWidth: on ? 1.5 : 1))
            }
        }
        .padding(.horizontal, 16)
    }
}

/// ťuknutí na fotku = zaostřit (kroužek na chvíli ukáže místo)
struct FocusLayer: View {
    @ObservedObject var model: DemoModel
    var body: some View {
        GeometryReader { g in
            ZStack {
                Color.clear.contentShape(Rectangle())
                if let p = model.focusPt {
                    Circle().strokeBorder(QC.amber, lineWidth: 1.5).frame(width: 46, height: 46).position(p).allowsHitTesting(false).transition(.opacity)
                }
            }
            .gesture(SpatialTapGesture().onEnded { e in
                model.focusAt(Double(e.location.x / max(1, g.size.width)), Double(e.location.y / max(1, g.size.height)), e.location)
            })
        }
    }
}

/// mist filtr před objektivem (model spektrafilmu): VYP / GLIMMER / BPM / CINE + síla v obchodních stupních 1/8…2
struct MistRow: View {
    @ObservedObject var model: DemoModel
    static let fams: [(String, String?)] = [("VYP", nil), ("GLIMMER", "glim"), ("BPM", "bpm"), ("CINE", "cine")]
    var body: some View {
        let m = model.P["mist"] as? [String: Any], f = m?["f"] as? String, s = FilmParams.num(m?["s"]) ?? 0.5
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Text("Filtr").font(QFont.text(13)).foregroundStyle(QC.fg.opacity(0.7)).frame(width: 64, alignment: .leading)
                ForEach(MistRow.fams, id: \.0) { it in
                    let sel = it.1 == f
                    Button {
                        if let k = it.1 { model.P["mist"] = ["f": k, "s": s] } else { model.P.removeValue(forKey: "mist") }
                        model.render(); model.commit(); UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    } label: {
                        Text(it.0).font(QFont.pixel(10)).foregroundStyle(sel ? QC.amber : QC.fg.opacity(0.75)).frame(maxWidth: .infinity).frame(height: 30)
                    }.buttonStyle(.plain).qGlass(Capsule(), interactive: true)
                }
            }
            if let f {
                QRangeRow(label: "Síla filtru", value: log2(s), min: -3, max: 1, def: -1,
                          text: { v in let x = pow(2, v); return x >= 1 ? String(format: "%.1f", x).replacingOccurrences(of: ".0", with: "") : "1/\(Int((1 / x).rounded()))" },
                          set: { v in model.P["mist"] = ["f": f, "s": pow(2, (v * 3).rounded() / 3)]; model.render() }, end: { model.commit() })
            }
        }
    }
}
