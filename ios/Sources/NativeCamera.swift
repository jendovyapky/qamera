import CoreLocation
import SwiftUI
import UIKit

/* Nativní foťák (krok 4 k appce bez webu): ovládání foťáku A (horní lišta, objektivy + EV v hledáčku, žlutý pásek s výběrem,
   režimy, spoušť, Pomůcky, toasty) ve SwiftUI nad hledáčkem v Metalu. Rozhodování a focení zatím dělá web: posílá stav
   {kind:'ncui', s} i s obdélníky svého (schovaného) rozložení → nativní prvky leží přesně tam, kde byly webové, a hledáček
   se nehne. Kliknutí jdou zpět přes window.__qNc(op, a, b). Dotyky v hledáčku (ostření, podržení, tahy, EV pravítko, HUD)
   vrstva propustí na web – kromě vlastních prvků (objektivy, EV, toast). Okna webu (film, menu) = nativní vrstva se schová. */

struct NcLens: Equatable { let z: Double; let t: String; let on: Bool }
struct NcChip: Equatable {
    let k: String, kind: String, ic: String, t: String, k2: String
    let vals: [String], i: Int, wait: Bool
}
struct NcPopItem: Equatable {
    let t: String, s: String, id: String, ic: String, l: String, v: String
    let on: Bool, on2: Bool, dis: Bool
    let seg: [(q: String, s: String, on: Bool)]
    static func == (a: NcPopItem, b: NcPopItem) -> Bool {
        a.t == b.t && a.s == b.s && a.id == b.id && a.l == b.l && a.v == b.v && a.on == b.on && a.on2 == b.on2 && a.dis == b.dis
            && a.seg.map { $0.s + ($0.on ? "1" : "0") } == b.seg.map { $0.s + ($0.on ? "1" : "0") }
    }
}
struct NcShut: Equatable { var clip = false, rec = false, long = false, busy = false, hold = false, lit = 0.0 }
struct NcToast: Equatable { let id: Int; let t: String; let a: String? }
struct NcFilmItem: Equatable { let c: String; let fc: [String]; let v2: Bool; let fav: Bool; let own: Bool }
struct NcOpt: Equatable { let v: String; let t: String; let on: Bool }
struct NcTSeg: Equatable { let k: String; let l: String; let b: [NcOpt] }
struct NcTRow: Equatable { let k: String; let l: String; let a: Double; let b: Double; let v: Double; let d: Double; let n: Bool }
struct NcFilmSheet: Equatable {
    var films: [NcFilmItem] = []
    var code = "", sub = "", desc = "", iso = ""
    var fav = false, set = false
    var pp: [NcOpt] = []
    var fmt: [NcOpt] = []
    var segs: [NcTSeg] = []
    var rows: [NcTRow] = []
}
struct NcMenuItem: Equatable { let k: String; let ic: String; let l: String }

final class NcModel: ObservableObject {
    @Published var vis = false
    @Published var vf = CGRect.zero
    @Published var top = CGRect.zero
    @Published var strip = CGRect.zero
    @Published var modesR = CGRect.zero
    @Published var bot = CGRect.zero
    var galRect = CGRect.zero        // náhled galerie na obrazovce (galerie se z něj rozevře)
    @Published var film = ""
    @Published var filmC: [Color] = []
    @Published var push = ""
    @Published var dot = false
    @Published var lenses: [NcLens] = []
    @Published var narrow = false
    @Published var lensHide = false
    @Published var zr = CGRect.zero
    @Published var er = CGRect.zero
    @Published var bw: CGFloat = 44
    @Published var ev: String? = nil
    @Published var evOn = false
    @Published var evCmp = false
    @Published var modes: [String] = []
    @Published var mode = ""
    @Published var chips: [NcChip] = []
    @Published var shut = NcShut()
    @Published var pop: [NcPopItem] = []
    @Published var popOpen = false
    @Published var pk: String? = nil
    @Published var thumb: UIImage?
    @Published var toast: NcToast?
    @Published var rot: Double = 0
    @Published var sheet = ""                 // nativní okno: "film" | "menu" | ""
    @Published var fs = NcFilmSheet()
    @Published var menu: [NcMenuItem] = CamMenu.items
    @Published var acts: [NcAct] = []
    @Published var actsN = 0
    @Published var cadj: [String: Double] = [:]   // úpravy živého klipu (appka bez webu)
    var popExtra: (() -> [[String: Any]])?         // řádky Pomůcek navíc (bodové měření), za Zebrou
    private var shClosed = Date.distantPast
    private var fq: SheetIn?                  // stav výběru filmu z webu – data okna počítá CamSheet (QNATIVE.nsheet)
    /* jádro foťáku (QNATIVE.ncore): web posílá jen stav a co kamera umí (cq), režim, pásek a spoušť počítá CamCore;
       akce se v appce projeví hned (bez čekání na web) a web je dostane taky – jeho stav se 0,9 s nepřebírá */
    private(set) var core = CoreSt()
    private(set) var rt = CoreRt()
    private var lit = 0.0
    private var coreHold = Date.distantPast
    private(set) var hasCore = false
    private var px: PopX?   // údaje pro Pomůcky navíc ke stavu (QNATIVE.npop): řádky pak počítá CamPop
    var hot: [String: CGRect] = [:]           // vlastní prvky uvnitř hledáčku (zbytek hledáčku jde na web)
    var run: ((String) -> Void)?
    var native: ((String, Any?, Any?) -> Void)?   // appka bez webu: akce jdou rovnou do NativeApp
    var modeFilter: [String]?                      // režimy, které appka bez webu zatím umí
    var onVis: ((Bool) -> Void)?
    private var toastN = 0
    private var pkWork: DispatchWorkItem?

    func call(_ op: String, _ a: Any? = nil, _ b: Any? = nil) {
        if let native { native(op, a, b); return }
        let arr: [Any] = [op, a ?? NSNull(), b ?? NSNull()]
        guard let d = try? JSONSerialization.data(withJSONObject: arr), let s = String(data: d, encoding: .utf8) else { return }
        run?("window.__qNc && __qNc.apply(null, \(s))")
    }
    static func rect(_ v: Any?) -> CGRect {
        let a = ((v as? [Any]) ?? []).map { ($0 as? NSNumber)?.doubleValue ?? 0 }
        return a.count == 4 ? CGRect(x: a[0], y: a[1], width: a[2], height: a[3]) : .zero
    }
    static func num(_ v: Any?) -> Double { (v as? NSNumber)?.doubleValue ?? 0 }

    /// zpráva z webu: {s: stav} | {thumb: dataURL} | {toast: {t, a}}
    func apply(_ m: [String: Any]) {
        if let th = m["thumb"] as? String {
            if let i = th.range(of: ","), let d = Data(base64Encoded: String(th[i.upperBound...])) { thumb = UIImage(data: d) } else { thumb = nil }
        }
        if let t = m["toast"] as? [String: Any] {
            toastN += 1
            let n = toastN, a = t["a"] as? String
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { toast = NcToast(id: n, t: (t["t"] as? String) ?? "", a: a) }
            DispatchQueue.main.asyncAfter(deadline: .now() + (a != nil ? 4.5 : 2.4)) { [weak self] in
                guard let self, self.toast?.id == n else { return }
                withAnimation(.easeOut(duration: 0.25)) { self.toast = nil }
            }
        }
        guard let s = m["s"] as? [String: Any] else { return }
        // přiřadit jen změněné hodnoty: každé přiřazení @Published překreslí celé ovládání
        func set<T: Equatable>(_ kp: ReferenceWritableKeyPath<NcModel, T>, _ v: T) { if self[keyPath: kp] != v { self[keyPath: kp] = v } }
        let v = (s["v"] as? Bool) ?? false
        if v != vis { vis = v; if !v { popOpen = false; pk = nil; toast = nil }; onVis?(v) }
        guard v else { return }
        set(\.vf, Self.rect(s["vf"])); set(\.top, Self.rect(s["top"])); set(\.strip, Self.rect(s["sr"])); set(\.modesR, Self.rect(s["mr"])); set(\.bot, Self.rect(s["bot"]))
        set(\.zr, Self.rect(s["zr"])); set(\.er, Self.rect(s["er"])); set(\.bw, CGFloat(max(30, Self.num(s["bw"]))))
        let cq = s["cq"] as? [String: Any]
        px = (s["px"] as? [String: Any]).map { PopX($0) }
        if cq == nil {
            set(\.film, (s["film"] as? String) ?? "")
            set(\.filmC, ((s["fc"] as? [String]) ?? []).map { Color(hex: $0) })
            set(\.push, (s["push"] as? String) ?? "")
            set(\.dot, (s["dot"] as? Bool) ?? false)
        }
        set(\.lenses, ((s["lens"] as? [[String: Any]]) ?? []).map { NcLens(z: Self.num($0["z"]), t: ($0["t"] as? String) ?? "", on: ($0["on"] as? Bool) ?? false) })
        set(\.narrow, (s["narrow"] as? Bool) ?? false)
        set(\.lensHide, (s["lh"] as? Bool) ?? false)
        set(\.ev, s["ev"] as? String)
        set(\.evOn, (s["evOn"] as? Bool) ?? false)
        set(\.evCmp, (s["evCmp"] as? Bool) ?? false)
        if let cq {
            rt = CoreRt(cq["rt"] as? [String: Any] ?? [:]); lit = Self.num(cq["lit"])
            if Date() > coreHold { core = CoreSt(cq["st"] as? [String: Any] ?? [:]) }
            hasCore = true; derive()
        } else {
            set(\.modes, (s["modes"] as? [String]) ?? [])
            set(\.mode, (s["mode"] as? String) ?? "")
            set(\.chips, Self.chipsOf((s["strip"] as? [[String: Any]]) ?? []))
            if let sh = s["shut"] as? [String: Any] {
                set(\.shut, NcShut(clip: (sh["clip"] as? Bool) ?? false, rec: (sh["rec"] as? Bool) ?? false, long: (sh["long"] as? Bool) ?? false,
                              busy: (sh["busy"] as? Bool) ?? false, hold: (sh["hold"] as? Bool) ?? false, lit: Self.num(sh["lit"])))
            }
        }
        if let p = pk, !chips.contains(where: { $0.k == p && $0.kind == "pk" }) { pk = nil }
        if px == nil || !hasCore { set(\.pop, Self.popItems((s["pop"] as? [[String: Any]]) ?? [])) }
        let r = Self.num(s["rot"])
        if r != rot { withAnimation(.spring(response: 0.6, dampingFraction: 0.62)) { rot = r } }
        if let f = s["fs"] as? [String: Any] { set(\.fs, Self.filmSheet(f)) }
        if let q = s["fq"] as? [String: Any] {
            var i = SheetIn()
            i.film = (q["film"] as? String) ?? "P400"; i.iso = (q["iso"] as? String) ?? "A"; i.fmt = (q["fmt"] as? String) ?? "full"; i.klip = (q["klip"] as? Bool) ?? false
            fq = i; sheetSwift()
        }
        if let mn = s["menu"] as? [[String: Any]] {
            set(\.menu, mn.map { NcMenuItem(k: ($0["k"] as? String) ?? "", ic: ($0["ic"] as? String) ?? "", l: ($0["l"] as? String) ?? "") })
        }
        var sh = (s["sh"] as? String) ?? ""
        if let ac = s["acts"] as? [String: Any], let n = (ac["n"] as? NSNumber)?.intValue, n != actsN {
            // nové okno z webu se ukáže vždy (i hned po zavření předchozího ťuknutím)
            actsN = n
            acts = ((ac["it"] as? [[String: Any]]) ?? []).map {
                NcAct(t: ($0["t"] as? String) ?? "", s: ($0["s"] as? String) ?? "", i: Int(Self.num($0["i"])), ic: ($0["ic"] as? String) ?? "",
                      l: ($0["l"] as? String) ?? "", d: ($0["d"] as? Bool) ?? false, v: ($0["v"] as? String) ?? "", max: Int(Self.num($0["max"])),
                      ph: ($0["ph"] as? String) ?? "", bl: ($0["bl"] as? String) ?? "")
            }
            shClosed = .distantPast; sh = "acts"
        }
        // po zavření v appce může ještě dorazit starší stav s otevřeným oknem
        if sh != sheet, sh.isEmpty || Date().timeIntervalSince(shClosed) > 0.5 {
            withAnimation(.spring(response: 0.36, dampingFraction: 0.88)) { sheet = sh; if !sh.isEmpty { popOpen = false; pk = nil } }
        }
    }
    static func popItems(_ a: [[String: Any]]) -> [NcPopItem] {
        a.map { p in
            NcPopItem(t: (p["t"] as? String) ?? "", s: (p["s"] as? String) ?? "", id: (p["id"] as? String) ?? "", ic: (p["ic"] as? String) ?? "",
                      l: (p["l"] as? String) ?? "", v: (p["v"] as? String) ?? "", on: (p["on"] as? Bool) ?? false, on2: (p["on2"] as? Bool) ?? false,
                      dis: (p["dis"] as? Bool) ?? false,
                      seg: ((p["b"] as? [[String: Any]]) ?? []).map { (q: ($0["q"] as? String) ?? "", s: ($0["s"] as? String) ?? "", on: ($0["on"] as? Bool) ?? false) })
        }
    }
    static func chipsOf(_ a: [[String: Any]]) -> [NcChip] {
        a.map {
            NcChip(k: ($0["k"] as? String) ?? "", kind: ($0["kind"] as? String) ?? "info", ic: ($0["ic"] as? String) ?? "", t: ($0["t"] as? String) ?? "",
                   k2: ($0["k2"] as? String) ?? "", vals: ($0["vals"] as? [String]) ?? [], i: Int(num($0["i"])), wait: ($0["wait"] as? Bool) ?? false)
        }
    }
    /// režim, pásek, spoušť a film ze stavu (CamCore)
    private func derive() {
        func set<T: Equatable>(_ kp: ReferenceWritableKeyPath<NcModel, T>, _ v: T) { if self[keyPath: kp] != v { self[keyPath: kp] = v } }
        set(\.modes, CamCore.modes(rt).filter { modeFilter?.contains($0) ?? true })
        set(\.mode, CamCore.mode(core, rt))
        var sa = CamCore.strip(core, rt)
        if native != nil { // KLIP: místo údaje 24 fps úpravy klipu
            for i in sa.indices where (sa[i]["k"] as? String) == "fps" {
                sa[i] = ["k": "cadj", "kind": "cadj", "ic": "adj", "t": cadj.isEmpty ? "ÚPRAVY" : "ÚPRAVY •"]
            }
        }
        set(\.chips, Self.chipsOf(sa))
        let sh = CamCore.shut(core, rt)
        set(\.shut, NcShut(clip: (sh["clip"] as? Bool) ?? false, rec: (sh["rec"] as? Bool) ?? false, long: (sh["long"] as? Bool) ?? false,
                          busy: (sh["busy"] as? Bool) ?? false, hold: (sh["hold"] as? Bool) ?? false, lit: lit))
        set(\.film, core.film)
        set(\.filmC, ((CamSheet.info(core.film, QStore.shared.sheetIn(SheetIn()))?["c"] as? [String]) ?? []).map { Color(hex: $0) })
        set(\.push, CamCore.push(core))
        let ex = popExtra?() ?? []
        set(\.dot, core.grid || core.timer != 0 || core.zebra != 0 || ex.contains { ($0["on"] as? Bool) == true })
        if let p = pk, !chips.contains(where: { $0.k == p && $0.kind == "pk" }) { pk = nil }
        if let px {
            var a = CamPop.pop(core, rt, px)
            if !ex.isEmpty, let i = a.firstIndex(where: { ($0["id"] as? String) == "#tMeter" }) { a.insert(contentsOf: ex, at: i + 1) }
            set(\.pop, Self.popItems(a))
        }
    }
    /// spoušť: RAW / fotku z logu udělá appka sama (NativeShot), zbytek web
    func shoot() { if !(hasCore && NativeShot.shared.shoot(core, rt)) { call("shoot") } }
    /// akce foťáku: s jádrem se stav změní v appce hned, web ji provede taky (focení dál dělá on)
    func act(_ op: String, _ a: Any, _ b: Any? = nil) {
        if hasCore {
            var n: CoreSt?
            switch op {
            case "mode": n = CamCore.modeApply(core, rt, a as? String ?? "")?.st
            case "step": n = CamCore.step(core, a as? String ?? "", b as? Int ?? 0)
            case "set": n = CamCore.set(core, a as? String ?? "", b as? Int ?? -1)
            case "setFilm": if let f = a as? String, f != core.film { var c = core; c.film = f; n = c }
            default: break
            }
            if let n { core = n; coreHold = Date().addingTimeInterval(0.9); derive() }
        }
        call(op, a, b)
    }
    /// data okna filmu ze Swiftu (stav z webu + zrcadlo nastavení); když film nezná, web je pošle sám
    func sheetSwift() {
        guard let q = fq else { return }
        guard let d = CamSheet.sheet(QStore.shared.sheetIn(q)) else { fq = nil; Ladeni.log("výběr filmu ve Swiftu: \(q.film) neumí → web"); call("fsWeb", q.film); return }
        let r = Self.filmSheet(d)
        if r != fs { fs = r }
    }
    static func filmSheet(_ f: [String: Any]) -> NcFilmSheet {
        func opts(_ v: Any?, _ key: String) -> [NcOpt] {
            ((v as? [[String: Any]]) ?? []).map { o in
                let val = o[key].map { "\($0)" } ?? ""
                return NcOpt(v: val, t: (o["t"] as? String) ?? "", on: (o["on"] as? Bool) ?? false)
            }
        }
        var r = NcFilmSheet()
        r.films = ((f["films"] as? [[String: Any]]) ?? []).map {
            NcFilmItem(c: ($0["c"] as? String) ?? "", fc: ($0["fc"] as? [String]) ?? [], v2: ($0["v2"] as? Bool) ?? false,
                       fav: ($0["fav"] as? Bool) ?? false, own: ($0["own"] as? Bool) ?? false)
        }
        r.code = (f["code"] as? String) ?? ""
        r.sub = (f["sub"] as? String) ?? ""
        r.desc = (f["desc"] as? String) ?? ""
        r.iso = (f["iso"] as? String) ?? ""
        r.fav = (f["fav"] as? Bool) ?? false
        r.set = (f["set"] as? Bool) ?? false
        r.pp = opts(f["pp"], "k")
        r.fmt = opts(f["fmt"], "f")
        r.segs = ((f["segs"] as? [[String: Any]]) ?? []).map { sg in
            let cur = (sg["cur"] as? String) ?? ""
            let b = ((sg["b"] as? [[String: Any]]) ?? []).map { o -> NcOpt in
                let v = (o["v"] as? String) ?? ""
                return NcOpt(v: v, t: (o["t"] as? String) ?? "", on: v == cur)
            }
            return NcTSeg(k: (sg["k"] as? String) ?? "", l: (sg["l"] as? String) ?? "", b: b)
        }
        r.rows = ((f["rows"] as? [[String: Any]]) ?? []).map {
            NcTRow(k: ($0["k"] as? String) ?? "", l: ($0["l"] as? String) ?? "", a: num($0["a"]), b: num($0["b"]), v: num($0["v"]), d: num($0["d"]), n: ($0["n"] as? Bool) ?? false)
        }
        return r
    }
    /// otevřít jiné okno rovnou v appce (web ho dostane taky, ať ho při dalším stavu nezavře)
    func openSheet(_ s: String) {
        withAnimation(.spring(response: 0.36, dampingFraction: 0.88)) { sheet = s; popOpen = false; pk = nil }
        call("sheet", s)
    }
    func closeSheet() {
        shClosed = Date()
        withAnimation(.spring(response: 0.34, dampingFraction: 0.9)) { sheet = "" }
        call("sheet", "")
    }

    func openPk(_ k: String) { withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) { pk = k }; pkIdle() }
    func closePk() { pkWork?.cancel(); withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) { pk = nil } }
    func pkIdle() {
        pkWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.closePk() }
        pkWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2, execute: w)
    }
    func togglePop() {
        let on = !popOpen
        if on { call("pop") }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) { popOpen = on }
        UISelectionFeedbackGenerator().selectionChanged()
    }
}

/// vrstva nad webem: v hledáčku propouští dotyky na web, kromě vlastních prvků
final class NcHost: UIView {
    weak var model: NcModel?
    override func hitTest(_ p: CGPoint, with e: UIEvent?) -> UIView? {
        guard let m = model, m.vis, !isHidden, alpha > 0.01 else { return nil }
        let hot = m.hot.filter { !(m.lensHide && ($0.key == "lens" || $0.key == "ev")) }   // otevřené EV pravítko webu
        if !m.popOpen, m.sheet.isEmpty, m.vf.contains(p), !hot.values.contains(where: { $0.insetBy(dx: -4, dy: -4).contains(p) }) { return nil }
        return super.hitTest(p, with: e)
    }
}

private enum NcC {
    static let lcd = Color(hex: "#efa73b"), lcdHi = Color(hex: "#f7c15a"), ink = Color(hex: "#2a1804"), red = Color(hex: "#e6493a")
    static let teal = Color(hex: "#5fd4e6"), icon = Color(hex: "#b4aca2"), panel = Color(hex: "#191715"), panel2 = Color(hex: "#221f1c")
    static let small: [String: [String]] = [
        "q": ["#####..", "#....#.", "#....#.", "#####..", "#..#...", "#...#..", "#....#."],
        "adj": ["..#....", "#######", "..#....", ".......", "....#..", "#######", "....#.."],
    ]
    static func smallRows(_ n: String) -> [String] { PixelIcons.small[n] ?? small[n] ?? [] }
    static let big: [String: [String]] = [
        "spot": ["....####....", "..##....##..", ".#........#.", ".#...##...#.", "#...####...#", "#...####...#", ".#...##...#.", ".#........#.", "..##....##..", "....####...."],
        "mic": ["....####....", "...######...", "...######...", "...######...", ".#.######.#.", ".#..####..#.", "..#......#..", "...######...", ".....##.....", "...######..."],
    ]
    static func bigRows(_ n: String) -> [String] { PixelIcons.big[n] ?? big[n] ?? [] }
}

private struct NcHotKey: ViewModifier {
    let key: String
    let m: NcModel
    var swap = false   // prvek otočený o 90° (na šířku): obdélník přehodit kolem středu
    private func put(_ f: CGRect) { m.hot[key] = swap ? CGRect(x: f.midX - f.height / 2, y: f.midY - f.width / 2, width: f.height, height: f.width) : f }
    func body(content: Content) -> some View {
        content.background(GeometryReader { g in
            Color.clear
                .onAppear { put(g.frame(in: .global)) }
                .onChange(of: g.frame(in: .global)) { _, f in put(f) }
                .onChange(of: swap) { _, _ in put(g.frame(in: .global)) }
                .onDisappear { m.hot[key] = nil }
        })
    }
}
private extension View {
    func ncHot(_ k: String, _ m: NcModel, swap: Bool = false) -> some View { modifier(NcHotKey(key: k, m: m, swap: swap)) }
    func at(_ r: CGRect) -> some View { frame(width: max(0, r.width), height: max(0, r.height)).position(x: r.midX, y: r.midY) }
}

private struct NcPress: ButtonStyle {
    var k: CGFloat = 0.92
    func makeBody(configuration c: Configuration) -> some View {
        c.label.scaleEffect(c.isPressed ? k : 1).animation(.spring(response: 0.22, dampingFraction: 0.6), value: c.isPressed)
    }
}

struct NcView: View {
    @ObservedObject var m: NcModel
    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if m.popOpen {
                Color.black.opacity(0.001).contentShape(Rectangle())
                    .onTapGesture { withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) { m.popOpen = false } }
            }
            if m.top.width > 0 { topBar.at(m.top) }
            if m.vf.width > 0 { vfControls }
            if m.strip.width > 0 { NcStrip(m: m).at(m.strip) }
            if m.modesR.width > 0 { NcModes(m: m).at(m.modesR) }
            if m.bot.width > 0 { bottom.at(m.bot) }
            if m.popOpen { popView.transition(.scale(scale: 0.94, anchor: .topTrailing).combined(with: .opacity)) }
            if !m.sheet.isEmpty {
                Color.black.opacity(m.sheet == "film" || m.sheet == "cadj" ? 0.001 : 0.38).contentShape(Rectangle()).onTapGesture { m.closeSheet() }
                    .transition(.opacity)
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    if m.sheet == "film" { NcFilmPanel(m: m) } else if m.sheet == "cadj" { NcClipAdjPanel(m: m) } else if m.sheet == "sun" { NcSunPanel(m: m) } else if m.sheet == "acts" { NcActsPanel(m: m) } else { NcMenuPanel(m: m) }
                }
                .transition(.move(edge: .bottom))
            }
            toastView
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
    }

    // MARK: horní lišta: menu · film · pomůcky
    private var topBar: some View {
        ZStack {
            HStack {
                iconBtn("menu") { UISelectionFeedbackGenerator().selectionChanged(); m.call("menu") }
                Spacer(minLength: 0)
                iconBtn("sliders", on: m.popOpen, dot: m.dot) { m.togglePop() }
            }
            .padding(.horizontal, 14)
            Button { UISelectionFeedbackGenerator().selectionChanged(); m.call("film") } label: {
                HStack(spacing: 8) {
                    NcCass(colors: m.filmC, w: 22, h: 16)
                    Text(m.film).font(QFont.pixel(11)).foregroundStyle(QC.fg)
                    if !m.push.isEmpty { Text(m.push).font(QFont.pixel(11)).foregroundStyle(QC.amber) }
                    PixelIcon("down", px: 1.5, color: QC.mute)
                }
                .padding(.leading, 6).padding(.trailing, 12).frame(minWidth: 128).frame(height: 36).contentShape(Capsule())
            }
            .buttonStyle(NcPress(k: 0.95)).qGlass(Capsule(), interactive: true)
        }
    }
    private func iconBtn(_ ic: String, on: Bool = false, dot: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            PixelIcon(ic, px: 2, color: on ? QC.amber : NcC.icon)
                .frame(width: 40, height: 40).contentShape(Rectangle())
                .overlay(alignment: .topTrailing) {
                    if dot { Rectangle().fill(QC.amber).frame(width: 4, height: 4).shadow(color: QC.amber, radius: 3).padding(9) }
                }
        }
        .buttonStyle(NcPress()).qGlass(RoundedRectangle(cornerRadius: 13, style: .continuous), interactive: true)
    }

    // MARK: objektivy a EV dole v hledáčku
    private var vfControls: some View {
        let vf = m.vf, y = vf.maxY - 10 - 21
        return ZStack(alignment: .topLeading) {
            if !m.lenses.isEmpty {
                HStack(spacing: 2) {
                    ForEach(Array(m.lenses.enumerated()), id: \.offset) { _, l in
                        Button { UISelectionFeedbackGenerator().selectionChanged(); m.call("zoom", l.z) } label: {
                            NcLensLabel(t: l.t, on: l.on, rot: m.rot)
                                .frame(width: m.bw, height: 34)
                                .background(Capsule().fill(l.on ? QC.amber.opacity(0.18) : .clear))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3).qGlass(Capsule())
                .ncHot("lens", m)
                .opacity(m.lensHide ? 0 : 1).allowsHitTesting(!m.lensHide)
                .position(x: m.zr.width > 0 ? m.zr.midX : vf.midX, y: m.zr.height > 0 ? m.zr.midY : y)
            }
            if let ev = m.ev {
                let w: CGFloat = m.er.width > 0 ? m.er.width : (m.evCmp ? 54 : 82)
                Button { UISelectionFeedbackGenerator().selectionChanged(); m.call("ev") } label: {
                    Text(ev).font(QFont.pixel(11)).tracking(0.6).lineLimit(1).fixedSize().foregroundStyle(m.evOn ? QC.amber : QC.fg.opacity(0.9))
                        .frame(width: w, height: 42).contentShape(Capsule())
                }
                .buttonStyle(NcPress()).qGlass(Capsule(), interactive: true)
                .ncHot("ev", m)
                .opacity(m.lensHide ? 0 : 1).allowsHitTesting(!m.lensHide)
                .position(x: m.er.width > 0 ? m.er.midX : vf.maxX - 10 - w / 2, y: m.er.height > 0 ? m.er.midY : y)
            }
        }
        .animation(.easeOut(duration: 0.18), value: m.lensHide)
    }

    // MARK: spodní řada: film · spoušť · galerie
    private var bottom: some View {
        HStack {
            Button { UISelectionFeedbackGenerator().selectionChanged(); m.call("film") } label: {
                NcCass(colors: m.filmC, w: 34, h: 24).rotationEffect(.degrees(m.rot))
                    .frame(width: 60, height: 60).contentShape(Rectangle())
            }
            .buttonStyle(NcPress()).qGlass(RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: true)
            Spacer(minLength: 0)
            Button { m.shoot() } label: { NcShutter(s: m.shut).frame(width: 80, height: 80).contentShape(Circle()) }
                .buttonStyle(NcPress(k: 0.93))
            Spacer(minLength: 0)
            Button { UISelectionFeedbackGenerator().selectionChanged(); m.call("gal") } label: {
                ZStack {
                    NcC.panel2
                    if let t = m.thumb { Image(uiImage: t).resizable().aspectRatio(contentMode: .fill).rotationEffect(.degrees(m.rot)) }
                }
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color(hex: "#3b3631"), lineWidth: 2))
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .background(GeometryReader { g in Color.clear.onAppear { m.galRect = g.frame(in: .global) }.onChange(of: g.frame(in: .global)) { _, v in m.galRect = v } })
            }
            .buttonStyle(NcPress())
        }
        .padding(.horizontal, 12)
    }

    // MARK: Pomůcky
    /// telefon na šířku: kolik je natočený (−90 / 90), jinak 0
    private var land: Bool { let r = Int(m.rot.rounded()) % 180; return abs(r) == 90 }
    // na šířku zůstává panel na výšku (otočený byl nepraktický), otáčí se jen ikony
    private var popView: some View {
        popPanel(maxH: max(200, UIScreen.main.bounds.height - m.top.maxY - 2 - 40)).frame(width: 252)
            .padding(.top, m.top.maxY + 2).padding(.trailing, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }
    private func popPanel(maxH: CGFloat) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(m.pop.enumerated()), id: \.offset) { _, it in popItem(it) }
            }
            .padding(8)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: maxH).fixedSize(horizontal: false, vertical: true)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(NcC.panel.opacity(0.82)))
        .qGlass(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(QC.line, lineWidth: 1))
        .shadow(color: .black.opacity(0.5), radius: 25, y: 20)
    }
    @ViewBuilder private func popItem(_ it: NcPopItem) -> some View {
        switch it.t {
        case "h":
            Text(it.s).font(QFont.pixel(10)).tracking(1.4).foregroundStyle(QC.mute).padding(.horizontal, 8).padding(.vertical, 6)
        case "i":
            Text(it.s).font(QFont.mono(10, .semibold)).foregroundStyle(QC.amber).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 9).padding(.vertical, 7).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(QC.amber.opacity(0.08))).padding(.top, 2).padding(.bottom, 6)
        case "s":
            HStack(spacing: 4) {
                ForEach(Array(it.seg.enumerated()), id: \.offset) { _, b in
                    Button { UISelectionFeedbackGenerator().selectionChanged(); m.call("click", b.q) } label: {
                        Text(b.s).font(QFont.pixel(it.seg.count > 3 || b.s.count > 6 ? 9 : 11)).lineLimit(1).minimumScaleFactor(0.7)
                            .foregroundStyle(b.on ? NcC.ink : QC.mute)
                            .frame(maxWidth: .infinity).frame(height: 32)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(b.on ? NcC.lcd : .clear))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4).background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(NcC.panel2))
            .padding(.horizontal, 4).padding(.top, 2).padding(.bottom, 6)
        default:
            let col = it.on ? (it.on2 ? NcC.teal : QC.amber) : NcC.icon
            Button { UISelectionFeedbackGenerator().selectionChanged(); m.call("click", it.id) } label: {
                HStack(spacing: 10) {
                    PixelIcon(rows: NcC.bigRows(it.ic), px: 2, color: col).shadow(color: it.on ? col.opacity(0.6) : .clear, radius: 4)
                    Text(it.l).font(QFont.text(14)).foregroundStyle(QC.fg).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(it.v).font(QFont.pixel(11)).tracking(0.6).foregroundStyle(it.on ? col : QC.mute).lineLimit(1)
                }
                .padding(.horizontal, 8).frame(height: 46).contentShape(Rectangle())
            }
            .buttonStyle(.plain).opacity(it.dis ? 0.45 : 1)
        }
    }

    // MARK: toast
    @ViewBuilder private var toastView: some View {
        if let t = m.toast {
            let H = UIScreen.main.bounds.height
            HStack(spacing: 12) {
                Text(t.t).font(QFont.text(13.5)).foregroundStyle(QC.fg).lineLimit(3).multilineTextAlignment(.leading)
                if let a = t.a {
                    Button { withAnimation(.easeOut(duration: 0.2)) { m.toast = nil }; m.call("toast") } label: {
                        Text(a).font(QFont.text(12.5, .semibold)).foregroundStyle(NcC.ink)
                            .padding(.horizontal, 12).padding(.vertical, 6).background(RoundedRectangle(cornerRadius: 9).fill(NcC.lcd))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .qGlass(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .frame(maxWidth: UIScreen.main.bounds.width - 48)
            .ncHot("toast", m, swap: land)
            .rotationEffect(.degrees(land ? m.rot : 0))
            .id(t.id)
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: land ? .center : .bottom)
            .padding(.bottom, land ? 0 : 120)
            .frame(height: H)
        }
    }
}

/// kazeta filmu: tři barvy filmu ve skleněném rámečku
struct NcCass: View {
    let colors: [Color]
    var w: CGFloat, h: CGFloat
    var body: some View {
        let cs = colors.isEmpty ? [QC.dim] : Array(colors.prefix(3))
        HStack(spacing: 0) { ForEach(0..<cs.count, id: \.self) { i in cs[i] } }
            .frame(width: w, height: h)
            .clipShape(RoundedRectangle(cornerRadius: h * 0.22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: h * 0.22, style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
    }
}

/// žlutý pásek pod hledáčkem: položky podle režimu, ťuknutí = výběr, tah po položce = o krok
struct NcStrip: View {
    @ObservedObject var m: NcModel
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: "#f2ad44"), Color(hex: "#e99c33")], startPoint: .top, endPoint: .bottom))
            Canvas { ctx, size in
                var p = Path()
                var y: CGFloat = 1.5
                while y < size.height { var x: CGFloat = 1.5; while x < size.width { p.addEllipse(in: CGRect(x: x - 0.75, y: y - 0.75, width: 1.5, height: 1.5)); x += 3 }; y += 3 }
                ctx.fill(p, with: .color(NcC.ink.opacity(0.13)))
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)).allowsHitTesting(false)
            RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(NcC.ink.opacity(0.18), lineWidth: 1).allowsHitTesting(false)
            if let k = m.pk, let c = m.chips.first(where: { $0.k == k }) { picker(c).transition(.opacity) } else { items.transition(.opacity) }
        }
        .frame(height: 44)
        .padding(.horizontal, 12).padding(.top, 10)
        .frame(maxHeight: .infinity, alignment: .top)
        .foregroundStyle(NcC.ink)
    }

    private var items: some View {
        let c = m.chips
        return ZStack {
            if let f = c.first { HStack { chip(f); Spacer(minLength: 0) } }
            if c.count == 2 { HStack { Spacer(minLength: 0); chip(c[1]) } }
            if c.count >= 3 {
                chip(c[1])
                HStack { Spacer(minLength: 0); chip(c[2]) }
            }
        }
        .padding(.horizontal, 16)
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: c.map { $0.kind + $0.k })
    }

    @ViewBuilder private func chip(_ c: NcChip) -> some View {
        let body = HStack(spacing: 6) {
            if c.kind == "rec" {
                NcBlink().frame(width: 8, height: 8)
                Text(c.t).font(QFont.pixel(16)).foregroundStyle(Color(hex: "#a3180c"))
            } else if c.kind == "off" {
                Text(c.t).font(QFont.pixel(16)).opacity(0.38)
                    .overlay(Rectangle().fill(NcC.ink.opacity(0.6)).frame(height: 2).rotationEffect(.degrees(-14)))
            } else {
                if !c.ic.isEmpty { PixelIcon(rows: NcC.smallRows(c.ic), small: true, px: 2, color: NcC.ink) }
                if !c.t.isEmpty { Text(c.t).font(QFont.pixel(16)).lineLimit(1).fixedSize() }
                if !c.k2.isEmpty { Text(c.k2).font(QFont.pixel(16)).opacity(0.6).fixedSize() }
            }
        }
        .opacity(c.wait ? 0.55 : 1)
        .frame(height: 44).padding(.horizontal, 8).contentShape(Rectangle())
        switch c.kind {
        case "film":
            Button { UISelectionFeedbackGenerator().selectionChanged(); m.call("film") } label: { body }.buttonStyle(NcPress(k: 0.94))
        case "cadj":
            Button { UISelectionFeedbackGenerator().selectionChanged(); m.openSheet("cadj") } label: { body }.buttonStyle(NcPress(k: 0.94))
        case "pk":
            body.gesture(stepGesture(c))
        default:
            body
        }
    }

    private func stepGesture(_ c: NcChip) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in
                let st = Int((v.translation.width / 26).rounded(.towardZero))
                let done = NcStrip.steps[c.k] ?? 0
                if st != done {
                    let d = st - done
                    NcStrip.steps[c.k] = st
                    for _ in 0..<abs(d) { m.act("step", c.k, d < 0 ? 1 : -1) }
                    UISelectionFeedbackGenerator().selectionChanged()
                }
            }
            .onEnded { v in
                NcStrip.steps[c.k] = nil
                if abs(v.translation.width) < 10 && abs(v.translation.height) < 20 { UISelectionFeedbackGenerator().selectionChanged(); m.openPk(c.k) }
            }
    }
    static var steps: [String: Int] = [:]

    private func picker(_ c: NcChip) -> some View {
        HStack(spacing: 0) {
            Button { m.closePk() } label: {
                PixelIcon(rows: NcC.smallRows(c.ic), small: true, px: 2, color: NcC.ink).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).padding(.leading, 6)
            ScrollViewReader { sp in
                ScrollView(.horizontal) {
                    HStack(spacing: 2) {
                        ForEach(Array(c.vals.enumerated()), id: \.offset) { i, t in
                            Button {
                                m.pkIdle()
                                if i != c.i { UISelectionFeedbackGenerator().selectionChanged(); m.act("set", c.k, i) }
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) { sp.scrollTo(i, anchor: .center) }
                            } label: {
                                Text(t).font(QFont.pixel(16)).foregroundStyle(i == c.i ? NcC.lcdHi : NcC.ink).opacity(i == c.i ? 1 : 0.5)
                                    .padding(.horizontal, 10).frame(minWidth: 52).frame(height: 32)
                                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(i == c.i ? NcC.ink : .clear))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).id(i)
                        }
                    }
                    .padding(.horizontal, 60)
                }
                .scrollIndicators(.hidden)
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.24), .init(color: .black, location: 0.76), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing))
                .onAppear { sp.scrollTo(c.i, anchor: .center) }
                .simultaneousGesture(DragGesture().onChanged { _ in m.pkIdle() })
            }
            Button { m.closePk() } label: {
                PixelIcon(rows: NcC.smallRows("x"), small: true, px: 2, color: NcC.ink).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).padding(.trailing, 6)
        }
    }
}

private struct NcBlink: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { tl in
            Rectangle().fill(Color(hex: "#c52414")).opacity(Int(tl.date.timeIntervalSinceReferenceDate * 2) % 2 == 0 ? 1 : 0)
        }
    }
}

/// režimy DOUBLE · HALF · FOTO · KLIP · DLOUHÁ: vybraný uprostřed, ťuknutí nebo tah do strany
struct NcModes: View {
    @ObservedObject var m: NcModel
    @State private var widths: [String: CGFloat] = [:]
    var body: some View {
        GeometryReader { g in
            let L = m.modes, i = L.firstIndex(of: m.mode) ?? 0
            let before = L.prefix(i).reduce(CGFloat(0)) { $0 + (widths[$1] ?? 50) + 22 }
            let off = g.size.width / 2 - before - (widths[m.mode] ?? 50) / 2
            HStack(spacing: 22) {
                ForEach(L, id: \.self) { md in
                    let on = md == m.mode
                    Button { if !on { m.act("mode", md) } } label: {
                        Text(md).font(QFont.pixel(12)).tracking(1.7)
                            .foregroundStyle(on ? QC.amber : QC.dim).shadow(color: on ? QC.amber.opacity(0.5) : .clear, radius: 5)
                            .fixedSize()
                            .frame(height: g.size.height)
                            .overlay(alignment: .bottom) { if on { Rectangle().fill(QC.amber).frame(width: 4, height: 4).shadow(color: QC.amber, radius: 3).padding(.bottom, 6) } }
                            .background(GeometryReader { q in Color.clear.onAppear { widths[md] = q.size.width }.onChange(of: q.size.width) { _, w in widths[md] = w } })
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .fixedSize()
            .offset(x: off)
            .animation(.spring(response: 0.3, dampingFraction: 0.85), value: m.mode)
            .frame(width: g.size.width, height: g.size.height, alignment: .leading)
            .contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance: 14).onEnded { v in
                guard abs(v.translation.width) > 30, abs(v.translation.width) > abs(v.translation.height) else { return }
                let j = min(max(i + (v.translation.width < 0 ? 1 : -1), 0), L.count - 1)
                if j != i { m.act("mode", L[j]) }
            })
        }
        .clipped()
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.18), .init(color: .black, location: 0.82), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing))
    }
}

/// spoušť „Tečky + kolečko“: bílé tečky, KLIP červené (při natáčení se slijí do čtverečku), DLOUHÁ jantarová, kolečko = průběh
struct NcShutter: View {
    let s: NcShut
    private struct Dot: Identifiable { let id: Int; let x: CGFloat; let y: CGFloat; let r: CGFloat; let d: CGFloat }
    private static let dots: [Dot] = {
        var out: [Dot] = []
        let R: CGFloat = 28, step: CGFloat = 3.9, rF: CGFloat = 19, big: CGFloat = 1.75, h = step * 0.866
        let jn = Int((R / h).rounded(.up)), inn = Int((R / step).rounded(.up)) + 1
        var n = 0
        for j in -jn...jn { for i in -inn...inn {
            let x = CGFloat(i) * step + (j & 1 != 0 ? step / 2 : 0), y = CGFloat(j) * h, rr = (x * x + y * y).squareRoot()
            if rr > R { continue }
            let rad = rr < rF ? big : big - (rr - rF) / (R - rF) * (big - 0.7)
            out.append(Dot(id: n, x: x, y: y, r: rad, d: rr)); n += 1
        } }
        return out
    }()
    var body: some View {
        let n = 48, lit = Int((s.lit * Double(n)).rounded())
        ZStack {
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2), k = size.width / 80
                for i in 0..<n {
                    let an = Double(i) / Double(n) * .pi * 2 - .pi / 2, bigT = i % 6 == 0
                    let r0 = (bigT ? 33.5 : 35) * k, r1 = 38.5 * k
                    var p = Path()
                    p.move(to: CGPoint(x: c.x + CGFloat(cos(an)) * r0, y: c.y + CGFloat(sin(an)) * r0))
                    p.addLine(to: CGPoint(x: c.x + CGFloat(cos(an)) * r1, y: c.y + CGFloat(sin(an)) * r1))
                    let col: Color = i < lit ? (s.rec ? NcC.red : QC.amber) : Color(hex: "#f3eee6").opacity(0.55)
                    ctx.stroke(p, with: .color(col), lineWidth: (bigT ? 2 : 1.4) * k)
                }
                ctx.fill(Path(CGRect(x: c.x - 1.5 * k, y: 0, width: 3 * k, height: 3 * k)), with: .color(QC.amber))
            }
            ForEach(Self.dots) { d in dot(d) }
        }
        .opacity(s.busy && !s.rec && !s.hold ? 0.6 : 1)
    }
    private func dot(_ d: Dot) -> some View {
        let sq: CGFloat = 13.5
        var f = s.clip ? Color(hex: "#ff6a58") : Color(hex: "#fbf6ee"), o = 1.0, sc: CGFloat = 1, dx: CGFloat = 0, dy: CGFloat = 0
        if s.rec {
            f = NcC.red
            let out = max(0, abs(d.x) - sq) > 0 || max(0, abs(d.y) - sq) > 0
                || (max(0, abs(d.x) - sq + 4) * max(0, abs(d.x) - sq + 4) + max(0, abs(d.y) - sq + 4) * max(0, abs(d.y) - sq + 4)).squareRoot() > 4.6
            if out {
                let tx = (d.x < 0 ? -1 : 1) * min(abs(d.x), sq - 2), ty = (d.y < 0 ? -1 : 1) * min(abs(d.y), sq - 2)
                dx = tx - d.x; dy = ty - d.y; sc = 0.01; o = 0
            } else { sc = 0.9 }
        } else if s.long { f = QC.amber; o = 0.92; sc = 0.86 }
        return Circle().fill(f).frame(width: d.r * 2, height: d.r * 2)
            .scaleEffect(sc).opacity(o)
            .offset(x: d.x + dx, y: d.y + dy)
            .animation(.spring(response: 0.5, dampingFraction: 0.62).delay(Double(d.d) * 0.005), value: s.rec)
            .animation(.easeOut(duration: 0.25), value: s.clip)
            .animation(.easeOut(duration: 0.25), value: s.long)
    }
}


// MARK: - okna: výběr filmu a menu (nativní náhrada webových #filmSheet / #menuSheet)

/// přepínač po tlačítkách (jako .seg na webu)
private struct NcSeg: View {
    let items: [NcOpt]
    var h: CGFloat = 32
    let tap: (Int) -> Void
    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, b in
                Button { UISelectionFeedbackGenerator().selectionChanged(); tap(i) } label: {
                    Text(b.t).font(QFont.pixel(items.count > 4 || b.t.count > 6 ? 9 : 11)).lineLimit(1).minimumScaleFactor(0.6)
                        .foregroundStyle(b.on ? NcC.ink : QC.mute)
                        .frame(maxWidth: .infinity).frame(height: h)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(b.on ? NcC.lcd : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4).background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(NcC.panel2))
    }
}

/// spodní skleněný panel s úchytem; stažení dolů = zavřít
private struct NcPanel<Content: View>: View {
    @ObservedObject var m: NcModel
    @ViewBuilder let content: () -> Content
    @State private var drag: CGFloat = 0
    var body: some View {
        let bottom = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow?.safeAreaInsets.bottom ?? 20
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                Capsule().fill(Color.white.opacity(0.28)).frame(width: 38, height: 5).padding(.top, 9).padding(.bottom, 10)
            }
            .frame(maxWidth: .infinity).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .global)
                .onChanged { v in drag = max(0, v.translation.height) }
                .onEnded { v in
                    if v.translation.height > 90 || v.predictedEndTranslation.height > 260 { m.closeSheet(); drag = 0 }
                    else { withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) { drag = 0 } }
                })
            content()
        }
        .padding(.horizontal, 16)
        .padding(.bottom, bottom + 14 + 30)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 30, style: .continuous).fill(NcC.panel.opacity(0.86)))
        .qGlass(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(QC.line, lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 30, y: -6)
        .offset(y: 30 + drag)
    }
}

struct NcFilmPanel: View {
    @ObservedObject var m: NcModel
    @State private var sel: String?
    @State private var tune = false
    @State private var userAt = Date.distantPast
    @State private var live: [String: Double] = [:]
    @AppStorage("nc.tuneK") private var tk = "str"
    private let iw: CGFloat = 66
    var body: some View {
        let fs = m.fs
        NcPanel(m: m) {
            VStack(spacing: 12) {
                header(fs)
                if tune { tunePanel(fs).transition(.opacity) }
                else {
                    carousel(fs)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(fs.desc).font(QFont.text(13.5)).foregroundStyle(QC.fg.opacity(0.88)).fixedSize(horizontal: false, vertical: true)
                        Text("Číslo v kódu je citlivost ISO: vyšší = víc grainu a lepší do tmy.").font(QFont.text(11.5)).foregroundStyle(QC.mute)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
                    .transition(.opacity)
                    if !fs.fmt.isEmpty { NcSeg(items: fs.fmt) { i in m.call("fmt", fs.fmt[i].v) } }
                    HStack(spacing: 10) {
                        Text("PUSH / PULL").font(QFont.pixel(9)).tracking(0.8).foregroundStyle(QC.mute).fixedSize()
                        NcSeg(items: fs.pp) { i in m.call("pp", Int(fs.pp[i].v) ?? 0) }
                        Text(fs.iso).font(QFont.pixel(10)).foregroundStyle(QC.amber).lineLimit(1).fixedSize().frame(width: 66, alignment: .trailing)
                    }
                }
            }
            .animation(.spring(response: 0.32, dampingFraction: 0.86), value: tune)
        }
    }

    private func header(_ fs: NcFilmSheet) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                Text(fs.code).font(QFont.pixel(20)).foregroundStyle(QC.fg).lineLimit(1)
                Spacer(minLength: 4)
                roundBtn(fs.fav ? "heart" : "heartO", on: fs.fav) { m.call("fav") }
                roundBtn("sliders", on: tune, dot: fs.set) { tune.toggle(); live = [:] }
                if m.native != nil { roundBtn("plus") { m.call("newFilm") } }
            }
            Text(fs.sub).font(QFont.text(12)).foregroundStyle(QC.mute).lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 4)
    }
    private func roundBtn(_ ic: String, on: Bool = false, dot: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button { UISelectionFeedbackGenerator().selectionChanged(); act() } label: {
            PixelIcon(ic, px: 2, color: on ? QC.amber : NcC.icon)
                .shadow(color: on ? QC.amber.opacity(0.6) : .clear, radius: 4)
                .frame(width: 40, height: 40).contentShape(Rectangle())
                .overlay(alignment: .topTrailing) {
                    if dot { Rectangle().fill(QC.amber).frame(width: 4, height: 4).shadow(color: QC.amber, radius: 3).padding(8) }
                }
        }
        .buttonStyle(NcPress()).qGlass(RoundedRectangle(cornerRadius: 13, style: .continuous), interactive: true)
    }

    private func carousel(_ fs: NcFilmSheet) -> some View {
        let W = UIScreen.main.bounds.width - 32
        let cur = sel ?? fs.code
        return ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 4) {
                ForEach(fs.films, id: \.c) { f in
                    let on = f.c == cur
                    VStack(spacing: 7) {
                        NcCass(colors: f.fc.map { Color(hex: $0) }, w: 42, h: 30)
                            .overlay(alignment: .topTrailing) {
                                if f.v2 {
                                    Text("V2").font(QFont.pixel(7)).foregroundStyle(NcC.ink).padding(.horizontal, 2)
                                        .background(Rectangle().fill(QC.amber)).offset(x: 5, y: -5)
                                }
                            }
                        HStack(spacing: 3) {
                            if f.fav { PixelIcon("heart", px: 1, color: QC.amber) }
                            Text(f.c).font(QFont.pixel(10)).foregroundStyle(on ? QC.amber : QC.mute).lineLimit(1).fixedSize()
                        }
                    }
                    .frame(width: iw, height: 84)
                    .scaleEffect(on ? 1.16 : 0.9)
                    .opacity(on ? 1 : 0.55)
                    .animation(.spring(response: 0.28, dampingFraction: 0.8), value: on)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if on { tune.toggle(); live = [:] }
                        else { userAt = Date(); withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { sel = f.c } }
                    }
                    .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in if f.own { m.call("fact", f.c) } })
                    .id(f.c)
                }
            }
            .scrollTargetLayout()
        }
        .contentMargins(.horizontal, max(0, (W - iw) / 2), for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $sel, anchor: .center)
        .frame(height: 96)
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.12),
                                     .init(color: .black, location: 0.88), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing))
        .onAppear { sel = fs.code }
        .onChange(of: sel) { _, v in
            guard let v, v != m.fs.code else { return }
            userAt = Date()
            UISelectionFeedbackGenerator().selectionChanged()
            m.act("setFilm", v)
        }
        .onChange(of: fs.code) { _, c in
            // film změněný jinde (boční tlačítko); během vlastního posouvání starší stav z webu ignorovat
            if sel != c, Date().timeIntervalSince(userAt) > 0.9 { withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { sel = c } }
            live = [:]
        }
    }

    private func rowText(_ r: NcTRow, _ v: Double) -> String {
        let i = Int(v.rounded())
        if r.n { return (i > 0 ? "+" : i < 0 ? "−" : "") + String(format: "%.1f", abs(Double(i)) / 10) }
        return "\(i)"
    }
    /// nastavení filmu jako v editoru: řada čipů (Filtr, Sken, Síla…) a pod ní pravítko / přepínač – panel nízký, hledáček zůstane vidět
    private func tunePanel(_ fs: NcFilmSheet) -> some View {
        let segK = fs.segs.map { $0.k }, rowK = fs.rows.map { $0.k }
        let k = (segK + rowK).contains(tk) ? tk : (rowK.first ?? segK.first ?? "")
        return VStack(spacing: 10) {
            ScrollViewReader { sp in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(fs.segs, id: \.k) { sg in
                            let cur = sg.b.first(where: { $0.on })
                            chip(sg.l, val: (cur?.v ?? "").isEmpty ? nil : cur?.t, on: k == sg.k, changed: !(cur?.v ?? "").isEmpty) { tk = sg.k }.id(sg.k)
                        }
                        ForEach(fs.rows, id: \.k) { r in
                            let v = live[r.k] ?? r.v
                            chip(r.l, val: nil, on: k == r.k, changed: abs(v - r.d) > 0.5) { tk = r.k }.id(r.k)
                        }
                        Button { UISelectionFeedbackGenerator().selectionChanged(); live = [:]; m.call("tuneDef") } label: {
                            Text("VÝCHOZÍ").font(QFont.pixel(9)).tracking(0.8).foregroundStyle(fs.set ? QC.fg : QC.dim)
                                .padding(.horizontal, 12).frame(height: 32).contentShape(Capsule())
                        }
                        .buttonStyle(NcPress()).disabled(!fs.set)
                    }
                    .padding(.horizontal, 4)
                }
                .onAppear { sp.scrollTo(k, anchor: .center) }
            }
            .frame(height: 34)
            if let sg = fs.segs.first(where: { $0.k == k }) {
                NcSeg(items: sg.b, h: 34) { i in m.call("tuneSeg", sg.k, sg.b[i].v) }.frame(height: 82)
            } else if let r = fs.rows.first(where: { $0.k == k }) {
                let p = DemoParam(id: r.n ? "nexp" : "nc." + r.k, label: r.l, icon: "", min: r.a / 100, max: r.b / 100, step: 0.01, def: r.d / 100)
                QRuler(value: (live[r.k] ?? r.v) / 100, p: p, def: r.d / 100, label: r.l.uppercased(),
                       set: { v in
                           let iv = Double(Int((v * 100).rounded()))
                           if live[r.k] != iv { live[r.k] = iv; m.call("tune", r.k, Int(iv)) }
                       },
                       end: { let kk = r.k; DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { live[kk] = nil } },
                       reset: { live[r.k] = r.d; m.call("tune", r.k, Int(r.d)); DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { live[r.k] = nil } })
                    .frame(height: 82)
            }
        }
    }
    private func chip(_ t: String, val: String?, on: Bool, changed: Bool, _ act: @escaping () -> Void) -> some View {
        Button { UISelectionFeedbackGenerator().selectionChanged(); withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) { act() } } label: {
            HStack(spacing: 5) {
                Text(t).font(QFont.text(12.5, on ? .semibold : .regular)).foregroundStyle(on ? QC.amber : QC.fg.opacity(0.8)).lineLimit(1).fixedSize()
                if let val { Text(val).font(QFont.pixel(8)).foregroundStyle(QC.amber).fixedSize() }
                else if changed { Rectangle().fill(QC.amber).frame(width: 4, height: 4).shadow(color: QC.amber, radius: 3) }
            }
            .padding(.horizontal, 12).frame(height: 32).contentShape(Capsule())
        }
        .buttonStyle(NcPress())
        .background(Capsule().fill(on ? QC.amber.opacity(0.14) : Color.white.opacity(0.05)))
        .overlay(Capsule().strokeBorder(on ? QC.amber.opacity(0.55) : Color.clear, lineWidth: 1))
    }
}

struct NcMenuPanel: View {
    @ObservedObject var m: NcModel
    var body: some View {
        NcPanel(m: m) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(m.menu, id: \.k) { it in
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        if it.k == "sun" { m.openSheet("sun") } else { m.call("menuK", it.k); m.closeSheet() }
                    } label: {
                        VStack(spacing: 9) {
                            PixelIcon(it.ic, px: 2, color: NcC.icon)
                            Text(it.l).font(QFont.text(12)).foregroundStyle(QC.fg).lineLimit(2).multilineTextAlignment(.center)
                                .minimumScaleFactor(0.85)
                        }
                        .frame(maxWidth: .infinity).frame(height: 84).contentShape(Rectangle())
                    }
                    .buttonStyle(NcPress()).qGlass(RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: true)
                }
            }
            .padding(.top, 4)
        }
    }
}

/// Světlo dnes (krok 5): graf dráhy Slunce s pásy zlaté a modré hodiny, časy, poloha z iOS – jako webové openSun
/// úpravy živého klipu: hledáček je ukazuje hned a natočený klip je dostane v receptu
struct NcClipAdjPanel: View {
    @ObservedObject var m: NcModel
    private struct R { let k: String; let l: String; let a: Double; let b: Double; let d: Double; let mul: Bool }
    private let rows = [R(k: "temp", l: "Teplota", a: -1, b: 1, d: 0, mul: false), R(k: "con", l: "Kontrast", a: -1, b: 1, d: 0, mul: false),
                        R(k: "sat", l: "Saturace", a: -1, b: 1, d: 0, mul: false), R(k: "grain", l: "Grain", a: 0, b: 2, d: 1, mul: true),
                        R(k: "hal", l: "Halation", a: 0, b: 3, d: 1, mul: true)]
    var body: some View {
        NcPanel(m: m) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Úpravy klipu").font(QFont.text(17, .semibold)).foregroundStyle(QC.fg)
                    Spacer()
                    Button { UIImpactFeedbackGenerator(style: .light).impactOccurred(); m.cadj = [:]; m.call("cadj", [String: Double]()) } label: {
                        Text("VÝCHOZÍ").font(QFont.pixel(10)).foregroundStyle(m.cadj.isEmpty ? QC.dim : QC.amber)
                            .padding(.horizontal, 12).frame(height: 30).background(Capsule().fill(Color.white.opacity(0.08)))
                    }
                    .buttonStyle(.plain).disabled(m.cadj.isEmpty)
                }
                ForEach(rows, id: \.k) { r in
                    QRangeRow(label: r.l, value: m.cadj[r.k] ?? r.d, min: r.a, max: r.b, def: r.d,
                              text: { v in r.mul ? "\(Int((v * 100).rounded())) %" : (v > 0.005 ? "+" : "") + "\(Int((v * 100).rounded()))" },
                              set: { v in
                                  if abs(v - r.d) < 0.005 { m.cadj[r.k] = nil } else { m.cadj[r.k] = v }
                                  m.call("cadj", m.cadj)
                              }, end: {})
                }
                Text("Platí pro hledáček i natočený klip. Film, jeho barvy a křivka zůstávají ze spektrafilmu.")
                    .font(QFont.text(11.5)).foregroundStyle(QC.mute).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 4).padding(.bottom, 4)
        }
    }
}

struct NcSunPanel: View {
    @ObservedObject var m: NcModel
    @State private var pos = SunCalc.pos()
    @State private var busy = false
    var body: some View {
        NcPanel(m: m) {
            TimelineView(.periodic(from: .now, by: 30)) { tl in
                let D = SunCalc.day(tl.date, pos)
                VStack(alignment: .leading, spacing: 14) {
                    Text("Světlo dnes").font(QFont.text(17, .semibold)).foregroundStyle(QC.fg)
                    graph(D, now: tl.date.timeIntervalSince1970 * 1000).aspectRatio(340 / 150, contentMode: .fit)
                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 7) {
                        row("Modrá hodina ráno", SunCalc.range(D.blueAm), NcSun.blue)
                        row("Zlatá hodina ráno", SunCalc.range(D.goldAm), QC.amber)
                        row("Východ · západ", "\(SunCalc.hm(D.rise)) · \(SunCalc.hm(D.set))", QC.mute)
                        row("Zlatá hodina večer", SunCalc.range(D.goldPm), QC.amber)
                        row("Modrá hodina večer", SunCalc.range(D.bluePm), NcSun.blue)
                    }
                    Text(pos.gps ? "Podle tvé polohy" : "Odhad podle časového pásma: \(pos.name)").font(QFont.text(12)).foregroundStyle(QC.dim)
                    HStack(spacing: 10) {
                        btn(busy ? "Zjišťuju polohu…" : pos.gps ? "Zapomenout polohu" : "Upřesnit polohou") { geo() }
                        btn((QStore.shared.get("sunOn") as? Bool) ?? true ? "Skrýt ve foťáku" : "Ukázat ve foťáku") {
                            let on = !((QStore.shared.get("sunOn") as? Bool) ?? true)
                            QStore.shared.set("sunOn", on); m.call("sset", "sunOn", on); m.closeSheet()
                        }
                    }
                }
                .padding(.horizontal, 4).padding(.bottom, 4)
            }
        }
    }
    private func row(_ l: String, _ v: String, _ c: Color) -> some View {
        GridRow {
            Text(l).font(QFont.text(13)).foregroundStyle(c)
            Text(v).font(QFont.mono(13, .medium)).foregroundStyle(QC.fg).monospacedDigit()
        }
    }
    private func btn(_ t: String, _ f: @escaping () -> Void) -> some View {
        Button { UISelectionFeedbackGenerator().selectionChanged(); f() } label: {
            Text(t).font(QFont.text(13, .medium)).foregroundStyle(QC.fg).lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity).frame(height: 40).contentShape(Rectangle())
        }
        .buttonStyle(NcPress()).qGlass(Capsule(), interactive: true)
    }
    private func geo() {
        if pos.gps { QStore.shared.set("geo", nil); m.call("sset", "geo", NSNull()); pos = SunCalc.pos(); return }
        guard !busy else { return }
        busy = true
        SunLocator.shared.locate { l in
            busy = false
            guard let l else { m.call("say", "Poloha nepovolená, zůstává odhad podle časového pásma"); return }
            let g = [(l.coordinate.latitude * 100).rounded() / 100, (l.coordinate.longitude * 100).rounded() / 100]
            QStore.shared.set("geo", g); m.call("sset", "geo", g); pos = SunCalc.pos()
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }
    /// stejný graf jako webové sunSvg (souřadnice 340 × 150, noc stlačená)
    private func graph(_ D: SunDay, now: Double) -> some View {
        Canvas { ctx, size in
            let W = 340.0, H = 150.0, sx = size.width / W, sy = size.height / H, y0 = 92.0, k = 1.15
            func X(_ i: Double) -> Double { i / 1440 * W * sx }
            func Y(_ a: Double) -> Double { (y0 - (a > 0 ? a * k : 32 * tanh(a / 30))) * sy }
            func band(_ r: [Double?], _ c: Color) {
                guard let a = r[0], let b = r[1] else { return }
                ctx.fill(Path(CGRect(x: X((a - D.t0) / 6e4), y: 0, width: max(1, X((b - a) / 6e4)), height: (H - 18) * sy)), with: .color(c))
            }
            band(D.blueAm, NcSun.blue.opacity(0.24)); band(D.goldAm, QC.amber.opacity(0.16))
            band(D.goldPm, QC.amber.opacity(0.16)); band(D.bluePm, NcSun.blue.opacity(0.24))
            var hz = Path(); hz.move(to: CGPoint(x: 0, y: y0 * sy)); hz.addLine(to: CGPoint(x: W * sx, y: y0 * sy))
            ctx.stroke(hz, with: .color(Color(hex: "#3d3731")), style: StrokeStyle(lineWidth: 1, dash: [2, 4]))
            for i in stride(from: 0, through: 1440, by: 12) {
                let a = D.alt[i], r = (a > 0 ? 1.7 : 1.1) * sx
                let c = a > 6 ? QC.fg : a > -4 ? QC.amber : a > -6 ? NcSun.blue : Color(hex: "#4a443d")
                ctx.fill(Path(ellipseIn: CGRect(x: X(Double(i)) - r, y: Y(a) - r, width: 2 * r, height: 2 * r)), with: .color(c))
            }
            let n = (now - D.t0) / 6e4, na = D.alt[Int(min(1440, max(0, n)).rounded())], nc = na > -4 ? QC.amber : NcSun.blue
            var nl = Path(); nl.move(to: CGPoint(x: X(n), y: 4 * sy)); nl.addLine(to: CGPoint(x: X(n), y: (H - 18) * sy))
            ctx.stroke(nl, with: .color(QC.fg.opacity(0.25)), lineWidth: 1)
            for (r, o) in [(9.0, 0.25), (4.5, 1.0)] {
                let rr = r * sx
                ctx.fill(Path(ellipseIn: CGRect(x: X(n) - rr, y: Y(na) - rr, width: 2 * rr, height: 2 * rr)), with: .color(nc.opacity(o)))
            }
            for h in [0, 6, 12, 18, 24] {
                let x = min(W - 10, max(8, Double(h) * 60 / 1440 * W)) * sx
                ctx.draw(Text("\(h)").font(QFont.mono(10)).foregroundColor(Color(hex: "#7d756b")), at: CGPoint(x: x, y: (H - 8) * sy))
            }
        }
    }
}
private enum NcSun { static let blue = Color(hex: "#7fb2ff") }

/// menu foťáku (dřív z DOM #menuGrid) – ťuknutí = stejné tlačítko webu, Světlo dnes nativně
enum CamMenu {
    static let items: [NcMenuItem] = [("gallery", "Galerie", "gallery"), ("films", "Moje filmy", "film"), ("scan", "Film scan", "ref"),
        ("dbl", "Double ve foťáku", "double"), ("dispo", "Jednorázovka", "clock"), ("sun", "Světlo dnes", "sun"),
        ("demo", "DEMO scéna", "camera"), ("store", "Úložiště", "disk"), ("about", "O appce", "info")].map { NcMenuItem(k: $0.0, ic: $0.2, l: $0.1) }
}

/// jednorázové zjištění polohy pro Světlo dnes (zaokrouhlené na 0,01°, nic se neodesílá)
final class SunLocator: NSObject, CLLocationManagerDelegate {
    static let shared = SunLocator()
    private let lm = CLLocationManager()
    private var done: ((CLLocation?) -> Void)?
    func locate(_ cb: @escaping (CLLocation?) -> Void) {
        done = cb
        lm.delegate = self
        lm.desiredAccuracy = kCLLocationAccuracyKilometer
        switch lm.authorizationStatus {
        case .notDetermined: lm.requestWhenInUseAuthorization()
        case .denied, .restricted: finish(nil)
        default: lm.requestLocation()
        }
    }
    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        guard done != nil else { return }
        switch m.authorizationStatus {
        case .notDetermined: break
        case .denied, .restricted: finish(nil)
        default: m.requestLocation()
        }
    }
    func locationManager(_ m: CLLocationManager, didUpdateLocations l: [CLLocation]) { finish(l.last) }
    func locationManager(_ m: CLLocationManager, didFailWithError e: Error) { Ladeni.log("poloha: \(e.localizedDescription)"); finish(nil) }
    private func finish(_ l: CLLocation?) {
        let cb = done; done = nil
        DispatchQueue.main.async { cb?(l) }
    }
}

/// řádek dialogu z webu (nadpis, text, tlačítko, pole + tlačítko)
struct NcAct: Equatable { var t = "", s = "", i = 0, ic = "", l = "", d = false, v = "", max = 0, ph = "", bl = "" }

/// dialog (openActs z webu): nativní skleněný panel, ťuknutí = klik na stejný prvek ve webu
struct NcActsPanel: View {
    @ObservedObject var m: NcModel
    @State private var text: [Int: String] = [:]
    @State private var kb: CGFloat = 0
    var body: some View {
        NcPanel(m: m) {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(m.acts.enumerated()), id: \.offset) { _, a in row(a) }
                }
                .padding(.horizontal, 4).padding(.bottom, 4)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: UIScreen.main.bounds.height * 0.62)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, kb)
        .onChange(of: m.actsN) { _, _ in text = [:] }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { n in
            // panel nad klávesnici (vrstva foťáku ignoruje bezpečné okraje i klávesnici)
            guard let f = (n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue else { return }
            withAnimation(.spring(response: 0.32, dampingFraction: 0.9)) { kb = max(0, UIScreen.main.bounds.height - f.minY - 30) }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            withAnimation(.spring(response: 0.32, dampingFraction: 0.9)) { kb = 0 }
        }
    }
    @ViewBuilder private func row(_ a: NcAct) -> some View {
        switch a.t {
        case "h": Text(a.s).font(QFont.text(17, .semibold)).foregroundStyle(QC.fg).padding(.bottom, 4)
        case "p": Text(a.s).font(QFont.text(13)).foregroundStyle(QC.mute).fixedSize(horizontal: false, vertical: true).padding(.vertical, 2)
        case "in":
            HStack(spacing: 8) {
                TextField(a.ph, text: Binding(get: { text[a.i] ?? a.v }, set: { v in text[a.i] = a.max > 0 ? String(v.prefix(a.max)) : v }))
                    .font(QFont.mono(15, .medium)).foregroundStyle(QC.fg).textInputAutocapitalization(.characters).autocorrectionDisabled()
                    .padding(.horizontal, 14).frame(height: 44)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.06)))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(QC.line, lineWidth: 1))
                Button { tap { m.call("actIn", a.i, text[a.i] ?? a.v) } } label: {
                    Text(a.bl).font(QFont.text(14, .semibold)).foregroundStyle(NcC.ink).padding(.horizontal, 16).frame(height: 44)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(QC.amber))
                }
                .buttonStyle(NcPress())
            }
            .padding(.bottom, 4)
        default:
            Button { tap { m.call("actB", a.i) } } label: {
                HStack(spacing: 12) {
                    PixelIcon(a.ic, px: 1.75, color: a.d ? NcC.red : NcC.icon).frame(width: 24, height: 24)
                    Text(a.l).font(QFont.text(15, .medium)).foregroundStyle(a.d ? NcC.red : QC.fg).lineLimit(2).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14).frame(minHeight: 50).contentShape(Rectangle())
            }
            .buttonStyle(NcPress()).qGlass(RoundedRectangle(cornerRadius: 16, style: .continuous), interactive: true)
        }
    }
    /// zavřít v appce a provést akci ve webu (ten si okno zavře sám, případné další okno pošle s novým číslem)
    private func tap(_ f: () -> Void) {
        UISelectionFeedbackGenerator().selectionChanged()
        withAnimation(.spring(response: 0.34, dampingFraction: 0.9)) { m.sheet = "" }
        f()
    }
}

/// popisek objektivu jako samostatný pohled (hodnota rot) – v řádku tlačítka se po návratu na výšku občas neotočil zpět
struct NcLensLabel: View {
    let t: String
    let on: Bool
    let rot: Double
    var body: some View {
        Text(t).font(QFont.pixel(12)).lineLimit(1).fixedSize().minimumScaleFactor(0.6)
            .foregroundStyle(on ? QC.amber : Color(hex: "#cfc7bc"))
            .rotationEffect(.degrees(rot))
            .animation(.spring(response: 0.6, dampingFraction: 0.62), value: rot)
    }
}
