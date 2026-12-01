import SwiftUI
import UIKit
import Metal
import QuartzCore
import CoreImage
import CoreText
import ImageIO

/* Ukázka nativního editoru (krok k appce bez webu): fotka z galerie appky jde filmovým shaderem v Metalu (FilmShader – stejný jako
   hledáček a klip), ovládání je SwiftUI – Liquid Glass (iOS 26+) na tlačítkách, záložkách a listu. Dvě varianty posuvníků na
   porovnání: A = pravítko Qamery, B = systémový posuvník. Hodnoty shaderu zatím počítá web (__qDemoUni), Hotovo vrátí úpravy webu. */

// MARK: fonty a ikony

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
        Ladeni.log("fonty appky: \(n) (\(UIFont.familyNames.filter { $0.contains("Geist") || $0.contains("Silkscreen") }.joined(separator: ", ")))")
    }
    static func pixel(_ s: CGFloat) -> Font {
        UIFont.familyNames.contains("Silkscreen") ? .custom("Silkscreen", size: s) : .system(size: s, weight: .bold, design: .monospaced)
    }
    static func mono(_ s: CGFloat, _ w: Font.Weight = .medium) -> Font {
        UIFont.familyNames.contains("Geist Mono") ? .custom("Geist Mono", size: s).weight(w) : .system(size: s, weight: w, design: .monospaced)
    }
    static func text(_ s: CGFloat, _ w: Font.Weight = .regular) -> Font {
        UIFont.familyNames.contains("Geist") ? .custom("Geist", size: s).weight(w) : .system(size: s, weight: w)
    }
}

/// Pixelová ikona z webu (ICONS 12×12 nebo QSIS 7 bodů), opticky vycentrovaná v mřížce
struct PixelIcon: View {
    let rows: [String]
    let grid: Int
    var px: CGFloat
    var color: Color
    init(_ name: String, small: Bool = false, px: CGFloat? = nil, color: Color = .white) {
        rows = (small ? PixelIcons.small[name] : PixelIcons.big[name]) ?? []
        grid = small ? max(7, rows.map { $0.count }.max() ?? 7) : 12
        self.px = px ?? 2
        self.color = color
    }
    var body: some View {
        let cells: [(Int, Int)] = rows.enumerated().flatMap { y, r in r.enumerated().compactMap { x, c in c == "#" ? (x, y) : nil } }
        let x0 = cells.map { $0.0 }.min() ?? 0, x1 = cells.map { $0.0 }.max() ?? 0
        let y0 = cells.map { $0.1 }.min() ?? 0, y1 = cells.map { $0.1 }.max() ?? 0
        let gh = grid == 12 ? 12 : 7
        let ox = (CGFloat(grid) - CGFloat(x1 - x0 + 1)) / 2 - CGFloat(x0), oy = (CGFloat(gh) - CGFloat(y1 - y0 + 1)) / 2 - CGFloat(y0)
        let p = px
        return Canvas { ctx, _ in
            var path = Path()
            for (x, y) in cells { path.addRect(CGRect(x: (CGFloat(x) + ox.rounded(.down)) * p, y: (CGFloat(y) + oy.rounded(.down)) * p, width: p, height: p)) }
            ctx.fill(path, with: .color(color))
        }
        .frame(width: CGFloat(grid) * p, height: CGFloat(gh) * p)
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
}

// MARK: model

struct DemoParam: Identifiable {
    let id: String, label: String, icon: String, min: Double, max: Double, step: Double, def: Double
    func text(_ v: Double) -> String {
        if id == "exp" { let r = (v * 100).rounded() / 100; return (r > 0 ? "+" : r < 0 ? "−" : "±") + String(format: "%.2f", abs(r)).replacingOccurrences(of: ".", with: ",") }
        if min < 0 { let r = Int((v * 100).rounded()); return r == 0 ? "0" : (r > 0 ? "+\(r)" : "−\(-r)") }
        return "\(Int((v * 100).rounded()))"
    }
}

@MainActor
final class DemoModel: ObservableObject {
    struct FilmItem: Identifiable { let id: String; let sub: String; let colors: [Color]; let v2: Bool }
    static let adj: [DemoParam] = [
        DemoParam(id: "exp", label: "Expozice", icon: "sun", min: -3, max: 3, step: 0.05, def: 0),
        DemoParam(id: "temp", label: "Teplota", icon: "temp", min: -1, max: 1, step: 0.01, def: 0),
        DemoParam(id: "tint", label: "Odstín", icon: "magic", min: -1, max: 1, step: 0.01, def: 0),
        DemoParam(id: "con", label: "Kontrast", icon: "info", min: -1, max: 1, step: 0.01, def: 0),
        DemoParam(id: "hil", label: "Světla", icon: "hil", min: -1, max: 1, step: 0.01, def: 0),
        DemoParam(id: "shad", label: "Stíny", icon: "shad", min: -1, max: 1, step: 0.01, def: 0),
        DemoParam(id: "sat", label: "Saturace", icon: "blob", min: -1, max: 1, step: 0.01, def: 0),
        DemoParam(id: "fade", label: "Fade", icon: "depth", min: 0, max: 1, step: 0.01, def: 0),
        DemoParam(id: "vig", label: "Vignette", icon: "border", min: 0, max: 1, step: 0.01, def: 0.25),
    ]
    static let tune: [DemoParam] = [
        DemoParam(id: "str", label: "Síla", icon: "film", min: 0, max: 1, step: 0.01, def: 1),
        DemoParam(id: "grain", label: "Grain", icon: "grain", min: 0, max: 1.5, step: 0.01, def: 0.5),
        DemoParam(id: "hal", label: "Halation", icon: "halo", min: 0, max: 3, step: 0.02, def: 1),
        DemoParam(id: "bloom", label: "Bloom", icon: "bloom", min: 0, max: 1.5, step: 0.01, def: 0.15),
    ]

    let films: [FilmItem]
    let original: UIImage?
    let source: CIImage?
    let aspect: CGFloat
    private var base: [String: Any]
    @Published var film: String
    @Published var vals: [String: Double] = [:]
    @Published var tab = 0            // 0 filmy, 1 úpravy
    @Published var param = "exp"
    @Published var variant = 0        // 0 pravítko Qamery, 1 systémový posuvník
    @Published var before = false
    @Published var tuneOpen = false
    private var touched = Set<String>()
    weak var canvas: DemoCanvasView?
    var uni: ((String, Int, Int, @escaping (String?) -> Void) -> Void)?
    var onSave: ((String) -> Void)?
    private var busy = false, dirty = false

    init(file: URL, P: [String: Any], films: [[String: Any]]) {
        QFont.register()
        base = P
        film = (P["film"] as? String) ?? "P400"
        self.films = films.map { f in
            FilmItem(id: (f["code"] as? String) ?? "?", sub: (f["sub"] as? String) ?? "",
                     colors: ((f["c"] as? [String]) ?? []).map { Color(hex: $0) }, v2: (f["v2"] as? Bool) ?? false)
        }
        // originál z galerie appky zmenšený ImageIO (HEIC i JPEG, natočení podle EXIF), nejvýš 2048 px
        var img: UIImage?
        if let s = CGImageSourceCreateWithURL(file as CFURL, nil),
           let cg = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                kCGImageSourceThumbnailMaxPixelSize: 2048] as CFDictionary) { img = UIImage(cgImage: cg) }
        original = img
        source = img?.cgImage.map { CIImage(cgImage: $0) }
        aspect = img.map { $0.size.width / max(1, $0.size.height) } ?? 0.75
        for p in Self.adj + Self.tune { vals[p.id] = (P[p.id] as? Double) ?? (P[p.id] as? NSNumber)?.doubleValue ?? p.def }
        Ladeni.log("ukázka editoru: \(Int(img?.size.width ?? 0))x\(Int(img?.size.height ?? 0)) film \(film)")
    }

    func value(_ k: String) -> Double { vals[k] ?? 0 }
    func set(_ k: String, _ v: Double) { if vals[k] != v { vals[k] = v; touched.insert(k); render() } }
    func setFilm(_ c: String) { guard c != film else { tuneOpen = true; return }; film = c; render() }
    func resetAll() { for p in Self.adj + Self.tune { vals[p.id] = p.def; touched.insert(p.id) }; render() }

    var P: [String: Any] {
        var p = base
        for k in touched { p[k] = vals[k] }
        p["film"] = film
        return p
    }
    var json: String {
        guard let d = try? JSONSerialization.data(withJSONObject: P), let s = String(data: d, encoding: .utf8) else { return "{}" }
        return s
    }

    /// hodnoty shaderu z webu → Metal; když se mezitím něco změnilo, hned znovu (posuvník se tak nezahltí)
    func render() {
        guard let canvas, let uni else { return }
        if busy { dirty = true; return }
        busy = true
        let sz = canvas.pixelSize
        uni(json, Int(sz.width), Int(sz.height)) { [weak self] s in
            guard let self else { return }
            if let s, let d = s.data(using: .utf8), let m = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] { self.canvas?.draw(m) }
            else if s != nil { Ladeni.log("ukázka editoru: tohle nastavení Metal neumí (web vrátil null)") }
            self.busy = false
            if self.dirty { self.dirty = false; self.render() }
        }
    }
}

// MARK: plátno (Metal)

final class DemoCanvasView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }
    private var ml: CAMetalLayer { layer as! CAMetalLayer }
    private let fs = FilmShader()
    var source: CIImage?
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
    }
    required init?(coder: NSCoder) { fatalError() }

    var pixelSize: CGSize { ml.drawableSize }

    override func layoutSubviews() {
        super.layoutSubviews()
        let sc = window?.screen.scale ?? 3, k = min(1, 1600 / max(bounds.width * sc, bounds.height * sc, 1))
        let p = CGSize(width: (bounds.width * sc * k).rounded(), height: (bounds.height * sc * k).rounded())
        if p.width > 2, p != lastSize { lastSize = p; ml.drawableSize = p; onLayout?() }
    }

    func draw(_ uni: [String: Any]) {
        guard let fs, let src = source, ml.drawableSize.width > 2 else { return }
        fs.configure(uni)
        guard fs.ready else { return }
        var fail: String?
        let exc = QCatch.run {
            guard let d = self.ml.nextDrawable(), let cb = fs.gpu.queue.makeCommandBuffer() else { fail = "není plocha"; return }
            do { try fs.encode(src, log: false, mirror: false, zoom: 1, time: 0, maxSide: 2048, out: d.texture, cb: cb) } catch { fail = error.localizedDescription; return }
            cb.present(d)
            cb.commit()
        }
        if let m = exc ?? fail { Ladeni.log("ukázka editoru CHYBA: \(m)") }
    }
}

struct DemoCanvas: UIViewRepresentable {
    @ObservedObject var model: DemoModel
    func makeUIView(context: Context) -> DemoCanvasView {
        let v = DemoCanvasView(frame: .zero)
        v.source = model.source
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
    private let tick = UISelectionFeedbackGenerator()

    var body: some View {
        ZStack {
            Color(red: 0.047, green: 0.043, blue: 0.039).ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                photo.padding(.horizontal, 12).padding(.top, 10)
                Spacer(minLength: 8)
                panel
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $model.tuneOpen) {
            FilmTuneSheet(model: model).presentationDetents([.height(330), .medium]).presentationDragIndicator(.visible)
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Button { close() } label: {
                PixelIcon("x", px: 2).frame(width: 44, height: 44).contentShape(Circle())
            }
            .qGlass(Circle(), interactive: true)
            Picker("Posuvník", selection: $model.variant.animation(.spring(response: 0.4, dampingFraction: 0.85))) {
                Text("Qamera").tag(0)
                Text("iOS").tag(1)
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 180)
            Spacer(minLength: 0)
            Menu {
                Button("Před / po") { model.before.toggle() }
                Button("Výchozí úpravy", role: .destructive) { model.resetAll() }
            } label: {
                PixelIcon("menu", px: 2).frame(width: 44, height: 44).contentShape(Circle())
            }
            .qGlass(Circle(), interactive: true)
            Button { model.onSave?(model.json); close() } label: {
                Text("HOTOVO").font(QFont.pixel(13)).foregroundStyle(Q.ink).padding(.horizontal, 16).frame(height: 44).contentShape(Capsule())
            }
            .qGlass(Capsule(), tint: Q.yellow, interactive: true)
        }
        .padding(.horizontal, 12).padding(.top, 6)
    }

    private var photo: some View {
        ZStack {
            DemoCanvas(model: model)
            if model.before, let o = model.original {
                Image(uiImage: o).resizable().aspectRatio(contentMode: .fill)
                    .overlay(alignment: .topLeading) {
                        Text("PŘED").font(QFont.pixel(11)).foregroundStyle(.white).padding(.horizontal, 10).frame(height: 26).qGlass(Capsule()).padding(10)
                    }
                    .transition(.opacity)
            }
        }
        .aspectRatio(model.aspect, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(Rectangle())
        .onLongPressGesture(minimumDuration: 0.25, maximumDistance: 12, pressing: { p in
            withAnimation(.easeOut(duration: 0.12)) { model.before = p }
        }, perform: {})
        .frame(maxHeight: .infinity)
    }

    private var panel: some View {
        VStack(spacing: 14) {
            tabs
            Group {
                if model.tab == 0 { filmRow.transition(.asymmetric(insertion: .move(edge: .leading).combined(with: .opacity), removal: .move(edge: .leading).combined(with: .opacity))) }
                else { adjPanel.transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .move(edge: .trailing).combined(with: .opacity))) }
            }
            .frame(height: 150, alignment: .top)
        }
        .padding(.bottom, 10)
    }

    private var tabs: some View {
        HStack(spacing: 4) {
            ForEach(0..<2, id: \.self) { i in
                let on = model.tab == i, t = i == 0 ? "FILMY" : "ÚPRAVY", ic = i == 0 ? "film" : "sliders"
                Button {
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) { model.tab = i }
                    tick.selectionChanged()
                } label: {
                    HStack(spacing: 8) {
                        PixelIcon(ic, px: 1.5, color: on ? Q.yellow : .white.opacity(0.55))
                            .shadow(color: on ? Q.yellow.opacity(0.7) : .clear, radius: 4)
                        Text(t).font(QFont.pixel(11)).foregroundStyle(on ? Q.yellow : .white.opacity(0.55))
                    }
                    .frame(maxWidth: .infinity).frame(height: 38)
                    .background {
                        if on { Capsule().fill(Color.white.opacity(0.10)).matchedGeometryEffect(id: "tab", in: ns) }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .qGlass(Capsule())
        .padding(.horizontal, 16)
    }

    private var filmRow: some View {
        ScrollViewReader { sp in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(model.films) { f in
                        FilmChip(f: f, on: f.id == model.film)
                            .id(f.id)
                            .onTapGesture {
                                withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) { model.setFilm(f.id) }
                                tick.selectionChanged()
                            }
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
            }
            .onAppear { sp.scrollTo(model.film, anchor: .center) }
        }
    }

    private var adjPanel: some View {
        let p = DemoModel.adj.first { $0.id == model.param } ?? DemoModel.adj[0]
        return VStack(spacing: 14) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(DemoModel.adj) { a in
                        let on = a.id == model.param, changed = abs(model.value(a.id) - a.def) > 1e-6
                        Button {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { model.param = a.id }
                            tick.selectionChanged()
                        } label: {
                            VStack(spacing: 6) {
                                PixelIcon(a.icon, px: 2, color: on ? Q.yellow : .white.opacity(0.6))
                                    .shadow(color: on ? Q.yellow.opacity(0.7) : .clear, radius: 5)
                                Text(a.label).font(QFont.text(10, .medium)).foregroundStyle(on ? Q.yellow : .white.opacity(0.55)).lineLimit(1)
                                Circle().fill(changed ? Q.yellow : .clear).frame(width: 4, height: 4)
                            }
                            .frame(width: 62)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
            ParamControl(model: model, p: p).padding(.horizontal, 16)
        }
    }
}

struct FilmChip: View {
    let f: DemoModel.FilmItem
    let on: Bool
    var body: some View {
        VStack(spacing: 7) {
            ZStack(alignment: .topTrailing) {
                Cassette(colors: f.colors).frame(width: 46, height: 34)
                if f.v2 { Text("V2").font(QFont.pixel(7)).foregroundStyle(Q.ink).padding(.horizontal, 3).background(Q.yellow, in: RoundedRectangle(cornerRadius: 2)).offset(x: 6, y: -5) }
            }
            Text(f.id).font(QFont.pixel(10)).foregroundStyle(on ? Q.yellow : .white.opacity(0.85)).lineLimit(1)
            Text(f.sub).font(QFont.text(9)).foregroundStyle(.white.opacity(0.4)).lineLimit(1)
        }
        .frame(width: 78, height: 104)
        .qGlass(RoundedRectangle(cornerRadius: 18, style: .continuous), tint: on ? Q.yellow.opacity(0.18) : nil, interactive: true)
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(on ? Q.yellow : .clear, lineWidth: 1.5))
        .shadow(color: on ? Q.yellow.opacity(0.35) : .clear, radius: 8)
        .scaleEffect(on ? 1.04 : 1)
    }
}

/// kazeta filmu ze 3 barev z webu (tělo, pruh, štítek)
struct Cassette: View {
    let colors: [Color]
    var body: some View {
        let c0 = colors.first ?? .gray, c1 = colors.count > 1 ? colors[1] : .red, c2 = colors.count > 2 ? colors[2] : .yellow
        return HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 2).fill(Color.white.opacity(0.75)).frame(width: 6, height: 26)
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous).fill(c0)
                VStack(spacing: 0) { Spacer(); Rectangle().fill(c1).frame(height: 9); Rectangle().fill(c2).frame(height: 4); Spacer().frame(height: 6) }
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
            .frame(width: 34, height: 34)
            RoundedRectangle(cornerRadius: 1).fill(Color.black.opacity(0.7)).frame(width: 6, height: 18)
        }
    }
}

/// posuvník podle zvolené varianty, nad ním popisek a hodnota (dvojťuk na hodnotu = výchozí)
struct ParamControl: View {
    @ObservedObject var model: DemoModel
    let p: DemoParam
    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text(p.label.uppercased()).font(QFont.pixel(10)).foregroundStyle(.white.opacity(0.55))
                Spacer()
                Text(p.text(model.value(p.id))).font(QFont.mono(13, .semibold)).monospacedDigit().foregroundStyle(Q.yellow)
                    .onTapGesture(count: 2) { withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) { model.set(p.id, p.def) } }
            }
            if model.variant == 0 {
                QRuler(value: Binding(get: { model.value(p.id) }, set: { model.set(p.id, $0) }), p: p)
                    .id(p.id)
                    .transition(.opacity)
            } else {
                Slider(value: Binding(get: { model.value(p.id) }, set: { model.set(p.id, ($0 / p.step).rounded() * p.step) }), in: p.min...p.max)
                    .tint(Q.yellow)
                    .frame(height: 44)
                    .transition(.opacity)
            }
        }
    }
}

/// pravítko Qamery: tah prstem posouvá stupnici pod žlutou ryskou (relativně, jako ve webu), cvaká po hlavních dílcích
struct QRuler: View {
    @Binding var value: Double
    let p: DemoParam
    @State private var start: Double?
    private let gap: CGFloat = 7
    private let tick = UISelectionFeedbackGenerator()
    var body: some View {
        GeometryReader { g in
            let n = Int(((p.max - p.min) / p.step).rounded())
            let major = n <= 130 ? 5 : 10, di = Int(((p.def - p.min) / p.step).rounded())
            let cur = (value - p.min) / p.step
            Canvas { ctx, size in
                let mid = size.width / 2
                let i0 = max(0, Int(cur - Double(mid / gap)) - 1), i1 = min(n, Int(cur + Double(mid / gap)) + 1)
                if i0 <= i1 {
                    for i in i0...i1 {
                        let x = mid + CGFloat(Double(i) - cur) * gap
                        let edge = 1 - min(1, abs(x - mid) / mid)
                        let big = i % major == 0, h: CGFloat = i == di ? 18 : big ? 14 : 7
                        ctx.fill(Path(CGRect(x: x.rounded() - 1, y: (size.height - h) / 2, width: 2, height: h)),
                                 with: .color(.white.opacity((i == di ? 0.9 : big ? 0.55 : 0.28) * (0.25 + 0.75 * edge))))
                    }
                }
                ctx.fill(Path(roundedRect: CGRect(x: mid - 1.5, y: 7, width: 3, height: size.height - 14), cornerRadius: 1.5), with: .color(Q.yellow))
            }
            .frame(width: g.size.width, height: g.size.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2).onChanged { v in
                if start == nil { start = value; tick.prepare() }
                let raw = (start ?? value) - Double(v.translation.width / gap) * p.step
                let nv = min(p.max, max(p.min, (raw / p.step).rounded() * p.step))
                if nv != value {
                    let a = Int(((value - p.min) / p.step).rounded()), b = Int(((nv - p.min) / p.step).rounded())
                    if a / major != b / major || b == di { tick.selectionChanged() }
                    value = nv
                }
            }.onEnded { _ in start = nil })
            .onTapGesture(count: 2) { value = p.def }
        }
        .frame(height: 50)
        .qGlass(Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.06)))
    }
}

/// nastavení filmu jako systémový list (na iOS 26 skleněný), stejné dvě varianty posuvníků
struct FilmTuneSheet: View {
    @ObservedObject var model: DemoModel
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                PixelIcon("film", px: 2, color: Q.yellow).shadow(color: Q.yellow.opacity(0.7), radius: 5)
                Text(model.film).font(QFont.pixel(16)).foregroundStyle(.white)
                Text(model.films.first { $0.id == model.film }?.sub ?? "").font(QFont.text(12)).foregroundStyle(.white.opacity(0.45))
                Spacer()
            }
            ForEach(DemoModel.tune) { p in ParamControl(model: model, p: p) }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20).padding(.top, 22)
        .preferredColorScheme(.dark)
    }
}
