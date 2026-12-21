import SwiftUI
import PhotosUI
import CoreImage

/* Film scan: z reference (fotka, která se ti líbí) vznikne vlastní film = nejbližší film ze sady + jen posun barev.
   Křivka, grain, halation i barvy filmu zůstávají ze spektrafilmu (Honza: „nejbližší náš film a jen posun barev“).
   1) podpis barev: nádech skoro neutrálních ploch ve stínech / středu / světlech (Lab a, b) + střední sytost,
   2) náš záběr přes každý barevný film sady (bez grainu a vinětace) → nejmenší vzdálenost podpisů = základ,
   3) doladění jen barev: sytost + tónování stínů / středu / světel (look jako recepty) Gauss–Newtonem na stejném podpisu.
   Černobílá reference → nejbližší ČB film podle rozložení jasu, bez posunu. Výsledek = film {own, base, look} v 'scans'. */

struct ScanSig {
    var band: [(a: Double, b: Double, w: Double)] = []
    var chroma = 0.0
    var lq: [Double] = []
}

final class FilmScanModel: ObservableObject {
    @Published var ref: UIImage?
    @Published var target: UIImage?
    @Published var before: UIImage?
    @Published var result: UIImage?
    @Published var base: String?
    @Published var ranks: [(c: String, d: Double)] = []
    @Published var look: [String: Any]?
    @Published var amount = 1.0
    @Published var status = ""
    @Published var busy = false
    @Published var mono = false
    var onSaved: ((String) -> Void)?
    private let q = DispatchQueue(label: "qamera.filmscan", qos: .userInitiated)
    private let off = OffRenderer()
    private var gen = 0
    private var refSig: ScanSig?
    private var palette: [String] = []
    private var tSrc: CIImage?, tw = 0, th = 0         // náš záběr pro měření (malý)
    private var pSrc: CIImage?, pw = 0, ph = 0         // náš záběr pro náhled
    private var fitP = [Double](repeating: 0, count: 7)

    init() {
        q.async { [weak self] in
            var img = DemoModel.load(MyFilmsModel.sampleURL, 1000)
            if img == nil, let arr = (try? JSONSerialization.jsonObject(with: GalleryStore.list())) as? [[String: Any]] {
                let recs = arr.filter { ($0["roll"] == nil || $0["roll"] is NSNull) && ($0["clip"] == nil || $0["clip"] is NSNull) && ($0["kind"] as? String) != "arch" }
                if let top = recs.max(by: { (FilmParams.num($0["date"]) ?? 0) < (FilmParams.num($1["date"]) ?? 0) }), let u = GalleryModel.ref(top["blob"]) { img = DemoModel.load(u, 1000, srgb: true) }
            }
            DispatchQueue.main.async { if let img { self?.setTarget(img) } }
        }
    }

    // MARK: vstupy

    static func image(_ data: Data, _ side: Int) -> UIImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                   kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
    func setRef(_ data: Data) {
        guard let im = Self.image(data, 1000), let cg = im.cgImage else { status = "Referenci se nepodařilo načíst"; return }
        ref = im
        let (px, w, h) = Self.rgba(cg, side: 200)
        refSig = Self.sig(px, w * h)
        palette = Self.palette(px, w * h)
        mono = (refSig?.chroma ?? 10) < 3.5
        run(nil)
    }
    func setTarget(_ im: UIImage) {
        guard let cg = im.cgImage else { return }
        target = im
        let ci = CIImage(cgImage: cg)
        func size(_ side: Double) -> (Int, Int) {
            let ar = Double(cg.width) / Double(max(1, cg.height))
            return ar >= 1 ? (Int(side), max(2, Int((side / ar).rounded()))) : (max(2, Int((side * ar).rounded())), Int(side))
        }
        (tw, th) = size(160); (pw, ph) = size(900)
        let crop: [String: Double] = ["ar": 0, "s": 1, "x": 0, "y": 0, "rot": 0]
        tSrc = CropMath.apply(ci, crop, Double(tw), Double(th))
        pSrc = CropMath.apply(ci, crop, Double(pw), Double(ph))
        if refSig != nil { run(base) } else { before = nil; result = nil }
    }
    func setTargetData(_ data: Data) { if let im = Self.image(data, 1000) { setTarget(im) } }

    // MARK: výpočet

    /// forced = základ zvolený ručně (jinak nejbližší)
    func run(_ forced: String?) {
        guard let rs = refSig, let src = tSrc else { return }
        gen += 1; let g = gen
        busy = true; status = "Hledám nejbližší film…"
        let mono = self.mono, w = tw, h = th
        q.async { [weak self] in
            guard let self else { return }
            let all = CamParams.data.devset.filter { c in
                guard let f = FilmParams.film(c), f["look"] == nil, f["ir"] == nil else { return false }
                return mono == (f["bw"] != nil)
            }
            var ranks: [(String, Double)] = []
            for c in all {
                guard g == self.gen else { return }
                guard let px = self.render(c, nil, src, w, h) else { continue }
                ranks.append((c, Self.dist(rs, Self.sig(px, w * h), mono: mono)))
            }
            ranks.sort { $0.1 < $1.1 }
            guard let best = forced ?? ranks.first?.0 else { DispatchQueue.main.async { self.busy = false; self.status = "Žádný film nejde vykreslit" }; return }
            DispatchQueue.main.async { if g == self.gen { self.ranks = ranks.map { (c: $0.0, d: $0.1) }; self.base = best; self.status = mono ? "Černobílá reference – jen nejbližší ČB film" : "Ladím posun barev…" } }
            var p = [Double](repeating: 0, count: 7)
            if !mono { p = self.fit(best, rs, src, w, h, g) }
            guard g == self.gen else { return }
            DispatchQueue.main.async {
                guard g == self.gen else { return }
                self.fitP = p
                self.look = mono ? nil : Self.look(p, 1)
                self.status = mono ? "Nejbližší: \(best)" : "Nejbližší: \(best) · posun barev navíc"
                self.preview()
            }
        }
    }
    /// náhled v naší fotce: základ bez posunu (před) a s posunem × síla
    func preview() {
        guard let b = base, let src = pSrc else { busy = false; return }
        let w = pw, h = ph, L = mono ? nil : Self.look(fitP, amount), g = gen
        busy = true
        q.async { [weak self] in
            guard let self else { return }
            let bi = self.renderImg(b, nil, src, w, h), ri = L == nil ? bi : self.renderImg(b, L, src, w, h)
            DispatchQueue.main.async {
                guard g == self.gen else { return }
                withAnimation(.easeOut(duration: 0.25)) { self.before = bi; self.result = ri }
                self.busy = false
            }
        }
    }
    private func renderImg(_ film: String, _ L: [String: Any]?, _ src: CIImage, _ w: Int, _ h: Int, vig: Bool = true) -> UIImage? {
        var P = FilmParams.db.def; P["film"] = film
        if !vig { P["grain"] = 0; P["vig"] = 0 }
        if let L { P = FilmParams.applyLook(P, ["look": L], 1) }
        let iso = FilmParams.num(FilmParams.film(film)?["iso"]) ?? 400
        guard let u = FilmParams.uniforms(P, w: w, h: h, iso: iso > 0 ? iso : 400, seed: 7, hasE: false) else { return nil }
        return off.image(src, u, w, h, still: true)
    }
    private func render(_ film: String, _ L: [String: Any]?, _ src: CIImage, _ w: Int, _ h: Int) -> [UInt8]? {
        guard let cg = renderImg(film, L, src, w, h, vig: false)?.cgImage else { return nil }
        return Self.rgba(cg, side: max(w, h)).px
    }
    /// sytost + tónování (x, y) stínů / středu / světel tak, aby podpis našeho záběru seděl na referenci
    private func fit(_ film: String, _ rs: ScanSig, _ src: CIImage, _ w: Int, _ h: Int, _ g: Int) -> [Double] {
        func res(_ p: [Double]) -> [Double]? {
            guard let px = render(film, Self.look(p, 1), src, w, h) else { return nil }
            let s = Self.sig(px, w * h)
            var r = [0.6 * (rs.chroma - s.chroma)]
            for i in 0..<3 {
                let ok = i < rs.band.count && i < s.band.count && rs.band[i].w > 0 && s.band[i].w > 0
                r.append(ok ? rs.band[i].a - s.band[i].a : 0); r.append(ok ? rs.band[i].b - s.band[i].b : 0)
            }
            return r
        }
        var p = [Double](repeating: 0, count: 7)
        guard var r = res(p) else { return p }
        var best = p, bestN = r.reduce(0) { $0 + $1 * $1 }
        for _ in 0..<4 {
            guard g == gen else { return best }
            var J = [[Double]](repeating: [Double](repeating: 0, count: 7), count: 7)   // J[i][j] = ∂r_i/∂p_j
            for j in 0..<7 {
                var pj = p; pj[j] += 0.1
                guard let rj = res(pj) else { return best }
                for i in 0..<7 { J[i][j] = (r[i] - rj[i]) / 0.1 } // r = ref − render → −∂render
            }
            // (JᵀJ + λI) δ = Jᵀ r
            var A = [[Double]](repeating: [Double](repeating: 0, count: 7), count: 7), bv = [Double](repeating: 0, count: 7)
            for a in 0..<7 { for b in 0..<7 { var s = 0.0; for i in 0..<7 { s += J[i][a] * J[i][b] }; A[a][b] = s }; var s = 0.0; for i in 0..<7 { s += J[i][a] * r[i] }; bv[a] = s }
            let tr = (0..<7).reduce(0.0) { $0 + A[$1][$1] } / 7
            for a in 0..<7 { A[a][a] += 0.15 * tr + 1e-6 }
            guard let d = Self.solve(A, bv) else { break }
            for j in 0..<7 { p[j] += d[j] }
            p[0] = max(-0.5, min(0.5, p[0]))
            for k in [1, 3, 5] { let m = hypot(p[k], p[k + 1]); if m > 0.7 { p[k] *= 0.7 / m; p[k + 1] *= 0.7 / m } }
            guard let r2 = res(p) else { break }
            r = r2
            let n = r.reduce(0) { $0 + $1 * $1 }
            if n < bestN { bestN = n; best = p }
        }
        return best
    }
    static func look(_ p: [Double], _ k: Double) -> [String: Any] {
        func gr(_ i: Int) -> [Double] { [atan2(p[i + 1], p[i]), hypot(p[i], p[i + 1]) * k] }
        return ["sat": p[0] * k, "grade": ["sh": gr(1), "mid": gr(3), "hi": gr(5)]]
    }

    // MARK: uložení

    func save(_ name0: String) -> String? {
        guard let b = base, var nf = FilmParams.film(b) else { return nil }
        let nm = name0.trimmingCharacters(in: .whitespaces).isEmpty ? "scan" : String(name0.trimmingCharacters(in: .whitespaces).prefix(14))
        let ascii = nm.folding(options: .diacriticInsensitive, locale: nil).uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        let tag = ascii.isEmpty ? "SCAN" : String(ascii.prefix(6))
        var code = tag, i = 2
        while FilmParams.film(code) != nil { code = String(tag.prefix(4)) + String(i); i += 1 }
        let scans0 = (QStore.shared.get("scans") as? [[String: Any]]) ?? []
        let bm = CamSheet.meta[b] ?? [:]
        nf["code"] = code; nf["own"] = 1; nf["base"] = b; nf["fav"] = nil
        if !mono { nf["look"] = Self.look(fitP, amount) }
        if palette.count == 3 { nf["c"] = palette } else if let c = bm["c"] { nf["c"] = c }
        if let ch = bm["chem"] { nf["chem"] = ch }
        nf["sub"] = "scan · " + nm
        nf["desc"] = "Tvůj film z reference: základ \(b) (\((bm["sub"] as? String) ?? "")), navíc jen posun barev. Křivka a grain ze spektrafilmu."
        FilmParams.addFilms([nf])
        QStore.shared.set("scans", [nf] + scans0)
        Ladeni.log("film scan: \(code) základ \(b) posun \(fitP.map { String(format: "%.2f", $0) }.joined(separator: " ")) síla \(String(format: "%.2f", amount))")
        return code
    }

    // MARK: podpis barev

    static func rgba(_ cg: CGImage, side: Int) -> (px: [UInt8], w: Int, h: Int) {
        let k = min(1, Double(side) / Double(max(cg.width, cg.height)))
        let w = max(1, Int((Double(cg.width) * k).rounded())), h = max(1, Int((Double(cg.height) * k).rounded()))
        var px = [UInt8](repeating: 0, count: w * h * 4)
        px.withUnsafeMutableBytes { p in
            let c = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            c?.interpolationQuality = .medium
            c?.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return (px, w, h)
    }
    private static let lin: [Double] = (0..<256).map { i in let x = Double(i) / 255; return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
    static func lab(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> (Double, Double, Double) {
        let R = lin[Int(r)], G = lin[Int(g)], B = lin[Int(b)]
        let X = (0.4124 * R + 0.3576 * G + 0.1805 * B) / 0.95047, Y = 0.2126 * R + 0.7152 * G + 0.0722 * B, Z = (0.0193 * R + 0.1192 * G + 0.9505 * B) / 1.08883
        func f(_ t: Double) -> Double { t > 0.008856 ? cbrt(t) : 7.787 * t + 16 / 116 }
        let fx = f(X), fy = f(Y), fz = f(Z)
        return (116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz))
    }
    static func sig(_ px: [UInt8], _ n: Int) -> ScanSig {
        var L = [Double](repeating: 0, count: n), A = L, B = L, C = L
        for i in 0..<n { let o = i * 4; let (l, a, b) = lab(px[o], px[o + 1], px[o + 2]); L[i] = l; A[i] = a; B[i] = b; C[i] = hypot(a, b) }
        var s = ScanSig()
        for (lo, hi) in [(0.0, 30.0), (30.0, 65.0), (65.0, 101.0)] {
            let idx = (0..<n).filter { L[$0] >= lo && L[$0] < hi }
            guard idx.count >= max(8, n * 3 / 100) else { s.band.append((0, 0, 0)); continue }
            let cs = idx.map { C[$0] }.sorted(), thr = cs[Int(Double(cs.count - 1) * 0.4)]
            var sa = 0.0, sb = 0.0, m = 0.0
            for i in idx where C[i] <= thr { sa += A[i]; sb += B[i]; m += 1 }
            s.band.append(m > 0 ? (sa / m, sb / m, 1) : (0, 0, 0))
        }
        let mid = (0..<n).filter { L[$0] > 15 && L[$0] < 90 }.map { C[$0] }.sorted()
        s.chroma = mid.isEmpty ? 0 : mid[mid.count / 2]
        let ls = L.sorted()
        s.lq = [0.1, 0.5, 0.9].map { ls[Int(Double(n - 1) * $0)] }
        return s
    }
    static func dist(_ r: ScanSig, _ s: ScanSig, mono: Bool) -> Double {
        var d = 0.0
        for i in 0..<min(r.lq.count, s.lq.count) { d += (mono ? 1 : 0.05) * pow(r.lq[i] - s.lq[i], 2) }
        if mono { return d }
        for i in 0..<min(r.band.count, s.band.count) where r.band[i].w > 0 && s.band[i].w > 0 {
            d += pow(r.band[i].a - s.band[i].a, 2) + pow(r.band[i].b - s.band[i].b, 2)
        }
        return d + pow(0.6 * (r.chroma - s.chroma), 2)
    }
    /// barvy na kazetu z reference: tmavá, nejsytější střední, světlá
    static func palette(_ px: [UInt8], _ n: Int) -> [String] {
        var dk = [0.0, 0, 0, 0], lt = [0.0, 0, 0, 0], sat: (Double, Int) = (-1, 0)
        for i in 0..<n {
            let o = i * 4
            let (l, a, b) = lab(px[o], px[o + 1], px[o + 2])
            if l < 28 { dk[0] += Double(px[o]); dk[1] += Double(px[o + 1]); dk[2] += Double(px[o + 2]); dk[3] += 1 }
            else if l > 78 { lt[0] += Double(px[o]); lt[1] += Double(px[o + 1]); lt[2] += Double(px[o + 2]); lt[3] += 1 }
            else { let c = hypot(a, b); if c > sat.0 { sat = (c, o) } }
        }
        func hex(_ r: Double, _ g: Double, _ b: Double) -> String { String(format: "#%02x%02x%02x", Int(max(0, min(255, r))), Int(max(0, min(255, g))), Int(max(0, min(255, b)))) }
        guard dk[3] > 0, lt[3] > 0, sat.0 >= 0 else { return [] }
        return [hex(lt[0] / lt[3], lt[1] / lt[3], lt[2] / lt[3]), hex(Double(px[sat.1]), Double(px[sat.1 + 1]), Double(px[sat.1 + 2])), hex(dk[0] / dk[3], dk[1] / dk[3], dk[2] / dk[3])]
    }
    static func solve(_ A0: [[Double]], _ b0: [Double]) -> [Double]? {
        var A = A0, b = b0
        let n = b.count
        for c in 0..<n {
            guard let p = (c..<n).max(by: { abs(A[$0][c]) < abs(A[$1][c]) }), abs(A[p][c]) > 1e-12 else { return nil }
            A.swapAt(c, p); b.swapAt(c, p)
            for r in (c + 1)..<n { let f = A[r][c] / A[c][c]; for k in c..<n { A[r][k] -= f * A[c][k] }; b[r] -= f * b[c] }
        }
        var x = [Double](repeating: 0, count: n)
        for r in stride(from: n - 1, through: 0, by: -1) { var s = b[r]; for k in (r + 1)..<n { s -= A[r][k] * x[k] }; x[r] = s / A[r][r] }
        return x
    }
}

struct FilmScanView: View {
    @ObservedObject var model: FilmScanModel
    let close: () -> Void
    @State private var pickRef: PhotosPickerItem?
    @State private var pickT: PhotosPickerItem?
    @State private var naming = false
    @State private var name = ""
    @State private var showBefore = false
    var body: some View {
        ZStack {
            QC.bg.ignoresSafeArea()
            VStack(spacing: 12) {
                HStack(spacing: 10) {
                    Button { UISelectionFeedbackGenerator().selectionChanged(); close() } label: {
                        PixelIcon("back", px: 2, color: QC.fg.opacity(0.85)).frame(width: 44, height: 44).contentShape(Circle())
                    }.buttonStyle(.plain).qGlass(Circle(), interactive: true)
                    Text("FILM SCAN").font(QFont.pixel(13)).foregroundStyle(QC.fg).padding(.leading, 4)
                    Spacer()
                }
                .padding(.horizontal, 16).padding(.top, 4)
                HStack(spacing: 10) {
                    tile("REFERENCE", model.ref, $pickRef, hint: "Vyber fotku, která se ti líbí")
                    tile("TVŮJ ZÁBĚR", model.target, $pickT, hint: "Fotka na zkoušku")
                }
                .padding(.horizontal, 16)
                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white.opacity(0.04))
                    if let r = (showBefore ? model.before : model.result) {
                        Image(uiImage: r).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(alignment: .topLeading) {
                                if showBefore, let b = model.base { Text(b + " BEZ POSUNU").font(QFont.pixel(9)).foregroundStyle(QC.fg).padding(8).qGlass(Capsule()).padding(10) }
                            }
                    } else {
                        Text(model.ref == nil ? "Reference = fotka (třeba skutečný sken), jejíž barvy chceš. Najdu nejbližší film a přidám jen posun barev." : "")
                            .font(QFont.text(13)).foregroundStyle(QC.mute).multilineTextAlignment(.center).padding(30)
                    }
                    if model.busy { ProgressView().tint(QC.amber) }
                }
                .frame(maxHeight: .infinity)
                .padding(.horizontal, 16)
                .onLongPressGesture(minimumDuration: 0.08, maximumDistance: 40, perform: {}, onPressingChanged: { p in
                    if p != showBefore { showBefore = p; UISelectionFeedbackGenerator().selectionChanged() }
                })
                if !model.status.isEmpty { Text(model.status).font(QFont.mono(11)).foregroundStyle(QC.amber).padding(.horizontal, 16) }
                if !model.ranks.isEmpty {
                    ScrollView(.horizontal) {
                        HStack(spacing: 6) {
                            ForEach(Array(model.ranks.prefix(5).enumerated()), id: \.offset) { _, r in
                                Button { UISelectionFeedbackGenerator().selectionChanged(); model.run(r.c) } label: {
                                    Text(r.c).font(QFont.pixel(10)).foregroundStyle(model.base == r.c ? Color.black : QC.fg)
                                        .padding(.horizontal, 12).frame(height: 32)
                                        .background(Capsule().fill(model.base == r.c ? QC.amber : Color.white.opacity(0.07)))
                                }.buttonStyle(.plain)
                            }
                        }.padding(.horizontal, 16)
                    }
                    .scrollIndicators(.hidden)
                }
                if model.look != nil {
                    QRangeRow(label: "Posun barev", value: model.amount, min: 0, max: 1.5, def: 1, text: { "\(Int(($0 * 100).rounded())) %" },
                              set: { model.amount = $0 }, end: { model.preview() })
                        .padding(.horizontal, 16)
                }
                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred(); name = ""; naming = true
                } label: {
                    Text("ULOŽIT JAKO FILM").font(QFont.pixel(12)).foregroundStyle(model.base == nil ? QC.dim : Color.black)
                        .frame(maxWidth: .infinity).frame(height: 50)
                        .background(Capsule().fill(model.base == nil ? Color.white.opacity(0.06) : QC.amber))
                }
                .buttonStyle(.plain).disabled(model.base == nil || model.busy)
                .padding(.horizontal, 16).padding(.bottom, 8)
            }
        }
        .preferredColorScheme(.dark)
        .onChange(of: pickRef) { _, it in load(it) { model.setRef($0) }; pickRef = nil }
        .onChange(of: pickT) { _, it in load(it) { model.setTargetData($0) }; pickT = nil }
        .alert("Název filmu", isPresented: $naming) {
            TextField("třeba Léto", text: $name)
            Button("Uložit") { if let c = model.save(name) { model.onSaved?(c); close() } }
            Button("Zrušit", role: .cancel) {}
        } message: { Text("Film najdeš ve výběru filmů (foťák i editor).") }
    }
    private func load(_ it: PhotosPickerItem?, _ f: @escaping (Data) -> Void) {
        guard let it else { return }
        Task { if let d = try? await it.loadTransferable(type: Data.self) { await MainActor.run { f(d) } } }
    }
    private func tile(_ t: String, _ im: UIImage?, _ sel: Binding<PhotosPickerItem?>, hint: String) -> some View {
        PhotosPicker(selection: sel, matching: .images) {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.06))
                if let im { Image(uiImage: im).resizable().scaledToFill().frame(maxWidth: .infinity, maxHeight: .infinity).clipped() }
                else { Text(hint).font(QFont.text(11.5)).foregroundStyle(QC.mute).multilineTextAlignment(.center).padding(10).frame(maxWidth: .infinity, maxHeight: .infinity) }
                Text(t).font(QFont.pixel(9)).foregroundStyle(QC.fg).padding(.horizontal, 8).padding(.vertical, 5).qGlass(Capsule()).padding(7)
            }
            .frame(height: 118).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(QC.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}
