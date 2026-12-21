import SwiftUI
import UIKit
import CoreImage
import PhotosUI

// Blob karta (jako webová, docs/preview/index.html drawBlob / exportBlob): fotka s filmem přes celou kartu 4:5,
// nad ní barevná vrstva s maskou tvaru (NORMÁL / SCREEN / GLOW), Dissolve, Velikost, Obrátit, MIX, presety,
// kostka, kreslený tvar, tvar z fotky; export PNG 1080×1350 s průhlednými rohy do Fotek.
// Karta má souřadnice 100 × 125 jednotek (jako SVG webu).

struct BlobShape: Identifiable, Equatable {
    let id: String
    let k: String              // druh tvaru (splat, stars…), "draw" = kreslený, "img" = z fotky
    var pts: [CGPoint] = []    // kreslený: body v jednotkách karty
    var builtin: Bool { k != "draw" && k != "img" }
    static func == (a: BlobShape, b: BlobShape) -> Bool { a.id == b.id }
}

struct BlobPreset: Identifiable {
    let id = UUID()
    var name: String, sh: String, inv: Bool, blend: String, size: Double, dis: Double, color: String
    var dict: [String: Any] { ["name": name, "sh": sh, "inv": inv, "blend": blend, "size": size, "dis": dis, "color": color] }
    init(name: String, sh: String, inv: Bool, blend: String, size: Double, dis: Double, color: String) {
        self.name = name; self.sh = sh; self.inv = inv; self.blend = blend; self.size = size; self.dis = dis; self.color = color
    }
    init?(_ d: [String: Any]) {
        guard let sh = d["sh"] as? String else { return nil }
        name = d["name"] as? String ?? "Preset"; self.sh = sh; inv = d["inv"] as? Bool ?? false; blend = d["blend"] as? String ?? "normal"
        size = FilmParams.num(d["size"]) ?? 1; dis = FilmParams.num(d["dis"]) ?? 0; color = d["color"] as? String ?? "#e33a22"
    }
}

// MARK: vykreslení

enum BlobRender {
    static let maskCtx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
    static var customDir: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("blob")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static func maskURL(_ sh: BlobShape) -> URL? {
        if sh.k == "img" { return customDir.appendingPathComponent(sh.id + ".png") }
        return Bundle.main.resourceURL?.appendingPathComponent("Blob/\(sh.id).png")
    }
    private static var cache: [String: CGImage] = [:]
    private static let lock = NSLock()
    static func maskImage(_ sh: BlobShape) -> CGImage? {
        lock.lock(); defer { lock.unlock() }
        if let c = cache[sh.id] { return c }
        guard let u = maskURL(sh), let s = CGImageSourceCreateWithURL(u as CFURL, nil), let im = CGImageSourceCreateImageAtIndex(s, 0, nil) else { return nil }
        cache[sh.id] = im
        return im
    }
    static func forget(_ id: String) { lock.lock(); cache[id] = nil; lock.unlock() }

    /// šum jako web (noiseUrl): 400×500, každý bod = (2·a + soused vpravo + soused dole) / 4
    static let noise: [Float] = {
        let W = 400, H = 500
        var a = [Float](repeating: 0, count: W * H)
        for i in 0..<a.count { a[i] = Float.random(in: 0..<1) }
        var o = [Float](repeating: 0, count: W * H)
        for y in 0..<H { for x in 0..<W { o[y * W + x] = (a[y * W + x] * 2 + a[y * W + (x + 1) % W] + a[((y + 1) % H) * W + x]) / 4 } }
        return o
    }()

    /// pokrytí tvarem 0–255 (řádek 0 = nahoře), tvar zvětšený o size kolem středu karty
    static func shapeMask(_ sh: BlobShape, size: Double, W: Int, H: Int) -> [UInt8] {
        var buf = [UInt8](repeating: 0, count: W * H)
        let cs = CGColorSpaceCreateDeviceGray()
        buf.withUnsafeMutableBytes { p in
            guard let g = CGContext(data: p.baseAddress, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W, space: cs, bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            g.interpolationQuality = .high
            g.setFillColor(gray: 0, alpha: 1); g.fill(CGRect(x: 0, y: 0, width: W, height: H))
            let s = CGFloat(size), w = CGFloat(W), h = CGFloat(H)
            if sh.k == "draw" {
                guard sh.pts.count > 2 else { return }
                g.translateBy(x: 0, y: h); g.scaleBy(x: 1, y: -1)
                let path = CGMutablePath()
                for (i, q) in sh.pts.enumerated() {
                    let x = w / 2 + (q.x / 100 * w - w / 2) * s, y = h / 2 + (q.y / 125 * h - h / 2) * s
                    if i == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
                }
                path.closeSubpath()
                g.setFillColor(gray: 1, alpha: 1); g.addPath(path); g.fillPath()
            } else if let im = maskImage(sh) {
                g.draw(im, in: CGRect(x: w / 2 - w * s / 2, y: h / 2 - h * s / 2, width: w * s, height: h * s))
            }
        }
        return buf
    }

    static func blur(_ m: [UInt8], W: Int, H: Int, sigma: CGFloat) -> [UInt8] {
        guard sigma > 0.3 else { return m }
        let d = Data(m)
        let ci = CIImage(bitmapData: d, bytesPerRow: W, size: CGSize(width: W, height: H), format: .L8, colorSpace: nil)
        let b = ci.clampedToExtent().applyingGaussianBlur(sigma: Double(sigma)).cropped(to: ci.extent)
        var o = [UInt8](repeating: 0, count: W * H)
        o.withUnsafeMutableBytes { p in maskCtx.render(b, toBitmap: p.baseAddress!, rowBytes: W, bounds: ci.extent, format: .L8, colorSpace: nil) }
        return o
    }

    struct Look { var shape: BlobShape; var inv: Bool; var size: Double; var dis: Double; var blend: String; var color: String; var mix: [String]; var mixSeed: Int; var op: Double = 1 }

    /// barevná vrstva (a u GLOW i záře pod ní) jako RGBA s průhledností
    static func layers(_ L: Look, W: Int, H: Int) -> (CGImage?, CGImage?) {
        let m = shapeMask(L.shape, size: L.size, W: W, H: H)
        var c = L.inv ? m : m.map { 255 - $0 }
        let u = CGFloat(W) / 100
        if L.dis > 0 {
            let b = blur(c, W: W, H: H, sigma: CGFloat(L.dis * 5) * u)
            let k3 = Float(0.5 + L.dis * 0.9)
            let nz = noise
            for y in 0..<H {
                let ny = min(499, y * 500 / H)
                for x in 0..<W {
                    let i = y * W + x, n = nz[ny * 400 + min(399, x * 400 / W)]
                    let v = Float(b[i]) / 255 + k3 * (n - 0.5)
                    c[i] = UInt8(max(0, min(1, 14 * v - 6.5)) * 255)
                }
            }
        }
        // MIX: každý souvislý kus tvaru dostane náhodně jednu z vybraných barev
        var cmap: [UInt8]? = nil
        let cols = (L.inv && L.mix.count > 1 ? L.mix : [L.color]).map(rgb)
        if cols.count > 1 { cmap = mixMap(m, W: W, H: H, n: cols.count, seed: L.mixSeed) }
        func rgba(_ a: [UInt8], _ op: Double) -> CGImage? {
            var px = [UInt8](repeating: 0, count: W * H * 4)
            let o = Float(op)
            for i in 0..<(W * H) {
                let al = Float(a[i]) * o
                if al < 0.5 { continue }
                let col = cols[cmap.map { Int($0[i]) } ?? 0]
                let k = al / 255
                px[i * 4] = UInt8(Float(col.0) * k); px[i * 4 + 1] = UInt8(Float(col.1) * k); px[i * 4 + 2] = UInt8(Float(col.2) * k); px[i * 4 + 3] = UInt8(al)
            }
            guard let prov = CGDataProvider(data: Data(px) as CFData) else { return nil }
            return CGImage(width: W, height: H, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: W * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: prov, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
        let main = rgba(c, L.op)
        var glow: CGImage? = nil
        if L.blend == "glow" { glow = rgba(blur(L.inv ? m : m.map { 255 - $0 }, W: W, H: H, sigma: 6 * u), L.op) }
        return (main, glow)
    }

    /// souvislé kusy tvaru v ≤ 200 px → index barvy pro každý pixel
    static func mixMap(_ m: [UInt8], W: Int, H: Int, n: Int, seed: Int) -> [UInt8] {
        let w = min(W, 200), h = max(1, w * H / W)
        var small = [Int32](repeating: 0, count: w * h)
        for y in 0..<h { for x in 0..<w { small[y * w + x] = m[min(H - 1, y * H / h) * W + min(W - 1, x * W / w)] > 100 ? -1 : 0 } }
        var lab: Int32 = 0, stack: [Int] = []
        for s in 0..<(w * h) where small[s] == -1 {
            lab += 1; small[s] = lab; stack.append(s)
            while let i = stack.popLast() {
                let x = i % w, y = i / w
                for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                    let xx = x + dx, yy = y + dy
                    guard xx >= 0, yy >= 0, xx < w, yy < h else { continue }
                    let j = yy * w + xx
                    if small[j] == -1 { small[j] = lab; stack.append(j) }
                }
            }
        }
        // okraje tvaru (měkké pixely pod prahem) dostanou barvu sousedního kusu
        for _ in 0..<3 {
            var nx = small
            for y in 0..<h { for x in 0..<w where small[y * w + x] == 0 {
                for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                    let xx = x + dx, yy = y + dy
                    if xx >= 0, yy >= 0, xx < w, yy < h, small[yy * w + xx] > 0 { nx[y * w + x] = small[yy * w + xx]; break }
                }
            } }
            small = nx
        }
        var r = UInt64(truncatingIfNeeded: seed &* 2654435761 &+ 12345)
        var pick: [Int32: UInt8] = [:]
        for l in 1...max(1, Int(lab)) { r = r &* 6364136223846793005 &+ 1442695040888963407; pick[Int32(l)] = UInt8(Int((r >> 33) % UInt64(n))) }
        var o = [UInt8](repeating: 0, count: W * H)
        for y in 0..<H { let sy = min(h - 1, y * h / H); for x in 0..<W { o[y * W + x] = pick[small[sy * w + min(w - 1, x * w / W)]] ?? 0 } }
        return o
    }

    static func rgb(_ hex: String) -> (UInt8, UInt8, UInt8) {
        var s = hex; if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt32(s, radix: 16) ?? 0xe33a22
        return (UInt8((v >> 16) & 255), UInt8((v >> 8) & 255), UInt8(v & 255))
    }
    static func lum(_ hex: String) -> Double { let c = rgb(hex); return (Double(c.0) * 0.299 + Double(c.1) * 0.587 + Double(c.2) * 0.114) / 255 }
    static func hex(_ c: (Double, Double, Double)) -> String { String(format: "#%02x%02x%02x", Int(c.0.rounded()), Int(c.1.rounded()), Int(c.2.rounded())) }
    static func hex(_ c: Color) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a)
        return hex((Double(max(0, min(1, r))) * 255, Double(max(0, min(1, g))) * 255, Double(max(0, min(1, b))) * 255))
    }

    /// paleta z fotky po filmu: k-means 5 barev na 60×75 px, seřazené podle počtu
    static func palette(_ im: UIImage) -> [String] {
        let W = 60, H = 75
        var px = [UInt8](repeating: 0, count: W * H * 4)
        px.withUnsafeMutableBytes { p in
            guard let g = CGContext(data: p.baseAddress, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue), let cg = im.cgImage else { return }
            g.interpolationQuality = .medium
            g.draw(cg, in: CGRect(x: 0, y: 0, width: W, height: H))
        }
        var pts: [(Double, Double, Double)] = []
        for i in 0..<(W * H) { pts.append((Double(px[i * 4]), Double(px[i * 4 + 1]), Double(px[i * 4 + 2]))) }
        let byL = pts.sorted { $0.0 + $0.1 + $0.2 < $1.0 + $1.1 + $1.2 }
        var cen: [(Double, Double, Double)] = []
        for j in 0..<5 { let ix: Int = min(byL.count - 1, (j * 2 + 1) * byL.count / 10); cen.append(byL[ix]) }
        var cnt = [Int](repeating: 0, count: 5)
        for _ in 0..<10 {
            var sum = [(Double, Double, Double)](repeating: (0, 0, 0), count: 5); cnt = [Int](repeating: 0, count: 5)
            for p in pts {
                var bi = 0, bd = Double.infinity
                for (j, c) in cen.enumerated() { let d = (p.0 - c.0) * (p.0 - c.0) + (p.1 - c.1) * (p.1 - c.1) + (p.2 - c.2) * (p.2 - c.2); if d < bd { bd = d; bi = j } }
                sum[bi].0 += p.0; sum[bi].1 += p.1; sum[bi].2 += p.2; cnt[bi] += 1
            }
            for j in 0..<5 where cnt[j] > 0 { cen[j] = (sum[j].0 / Double(cnt[j]), sum[j].1 / Double(cnt[j]), sum[j].2 / Double(cnt[j])) }
        }
        var out: [String] = []
        for j in (0..<5).sorted(by: { cnt[$0] > cnt[$1] }) { let h = hex(cen[j]); if !out.contains(h) { out.append(h) } }
        return out
    }
}

// MARK: model

final class BlobModel: ObservableObject {
    let item: GalItem
    weak var gal: GalleryModel?
    @Published var photo: UIImage?
    @Published var layer: UIImage?
    @Published var lver = 0          // nová verze vrstvy → prolnutí ve view
    @Published var pulse = false     // karta se při změně tvaru nadechne
    @Published var glow: UIImage?
    @Published var pal: [String] = []
    @Published var custom: [String] = []
    @Published var color = "#e33a22"
    @Published var mixMode = false
    @Published var mix: [String] = []
    @Published var mixSeed = 5
    @Published var shapes: [BlobShape] = []        // vestavěné + moje
    @Published var shape: BlobShape
    @Published var inv = false
    @Published var blend = "normal"
    @Published var size = 1.0
    @Published var dis = 0.0
    @Published var cat: String = (QStore.shared.get("nc.blobCat") as? String) ?? "vse"
    @Published var presets: [BlobPreset] = []
    @Published var text = true
    @Published var lblL = ""
    @Published var lblR = ""
    @Published var ox: CGFloat = 0
    @Published var oy: CGFloat = 0
    @Published var sc: CGFloat = 1
    @Published var toast: String?
    @Published var busy = false
    var undoAct: (() -> Void)?
    private var gen = 0
    private let q = DispatchQueue(label: "qblob", qos: .userInitiated)
    static let prevW = 600, prevH = 750
    static let cats: [(String, String)] = [("vse", "VŠE"), ("zaklad", "ZÁKLAD"), ("hvezdy", "HVĚZDY"), ("kytky", "KYTKY"), ("ptaci", "PTÁCI"), ("vzory", "VZORY"), ("ikony", "IKONY"), ("moje", "MOJE")]

    init(item: GalItem, gal: GalleryModel?) {
        self.item = item; self.gal = gal
        let b = BlobData.shapes.map { BlobShape(id: $0.id, k: $0.k) }
        shape = b.first ?? BlobShape(id: "soft", k: "soft")
        shapes = b + Self.loadCustom()
        presets = ((QStore.shared.get("nc.blobPresets") as? [[String: Any]]) ?? []).compactMap { BlobPreset($0) }
        custom = (QStore.shared.get("nc.blobColors") as? [String]) ?? []
        let tf = DateFormatter(); tf.locale = Locale(identifier: "cs_CZ"); tf.dateFormat = "HH:mm"
        let df = DateFormatter(); df.locale = Locale(identifier: "cs_CZ"); df.dateFormat = "d. M. yyyy"
        lblL = tf.string(from: item.date); lblR = df.string(from: item.date)
        loadPhoto()
    }

    static func loadCustom() -> [BlobShape] {
        ((QStore.shared.get("nc.blobShapes") as? [[String: Any]]) ?? []).compactMap { d in
            guard let id = d["id"] as? String, let k = d["k"] as? String else { return nil }
            let a = (d["pts"] as? [Any])?.compactMap { FilmParams.num($0) } ?? []
            var pts: [CGPoint] = []; var i = 0
            while i + 1 < a.count { pts.append(CGPoint(x: a[i], y: a[i + 1])); i += 2 }
            return BlobShape(id: id, k: k, pts: pts)
        }
    }
    private func saveCustom() {
        QStore.shared.set("nc.blobShapes", shapes.filter { !$0.builtin }.map { s -> [String: Any] in
            var d: [String: Any] = ["id": s.id, "k": s.k]
            if s.k == "draw" { d["pts"] = s.pts.flatMap { [Double($0.x), Double($0.y)] } }
            return d
        })
    }

    var allColors: [String] { pal + custom }
    var shown: [BlobShape] {
        switch cat {
        case "vse": return shapes
        case "moje": return shapes.filter { !$0.builtin }
        default: let ks = Set(BlobData.cats[cat] ?? []); return shapes.filter { $0.builtin && ks.contains($0.k) }
        }
    }
    var labelColor: Color { BlobRender.lum(color) > 0.55 && !inv ? Color(red: 20 / 255, green: 18 / 255, blue: 16 / 255).opacity(0.75) : Color(red: 1, green: 250 / 255, blue: 240 / 255).opacity(0.88) }
    var photoAr: CGFloat { guard let p = photo, p.size.height > 0 else { return item.ar }; return p.size.width / p.size.height }

    /// fotka s filmem bez ořezu (jako web: crop = výchozí), pro náhled 1200 px
    private func render(_ side: Int) -> UIImage? {
        guard let g = gal else { return DemoModel.load(item.file, side) }
        var P = item.P; P["crop"] = ["ar": 0, "s": 1, "x": 0, "y": 0, "rot": 0] as [String: Any]
        let ar: CGFloat = {
            guard let s = CGImageSourceCreateWithURL(item.file as CFURL, nil), let pr = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
                  let w = (pr[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue, let h = (pr[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue, w > 0, h > 0 else { return item.ar }
            let o = (pr[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
            return CGFloat(o >= 5 ? h / w : w / h)
        }()
        let fake = GalItem(id: item.id, file: item.file, P: P, film: item.film, date: item.date, clip: nil, arch: false, key: "", ar: ar)
        return g.renderItem(fake, side: side, full: true)
    }
    private func loadPhoto() {
        busy = true
        q.async { [weak self] in
            guard let self else { return }
            let im = self.render(1200)
            let pal = im.map { BlobRender.palette($0) } ?? ["#e33a22", "#1d1b19", "#f3eee6", "#3a6ea5", "#ffc43d"]
            DispatchQueue.main.async {
                self.photo = im; self.pal = pal; self.color = pal.first ?? "#e33a22"; self.busy = false
                self.redraw()
            }
        }
    }

    func redraw(anim: Bool = false) {
        gen += 1; let g = gen
        if anim { withAnimation(.spring(response: 0.2, dampingFraction: 0.9)) { pulse = true } }
        let L = BlobRender.Look(shape: shape, inv: inv, size: size, dis: dis, blend: blend, color: color, mix: mixMode ? mix : [], mixSeed: mixSeed)
        q.async { [weak self] in
            let (a, b) = BlobRender.layers(L, W: Self.prevW, H: Self.prevH)
            DispatchQueue.main.async {
                guard let self, g == self.gen else { return }
                let set = { self.layer = a.map { UIImage(cgImage: $0) }; self.glow = b.map { UIImage(cgImage: $0) }; self.lver += 1 }
                if anim {
                    withAnimation(.easeInOut(duration: 0.34)) { set() }
                    withAnimation(.spring(response: 0.5, dampingFraction: 0.55)) { self.pulse = false }
                } else { set() }
            }
        }
    }

    // MARK: akce
    func pick(_ s: BlobShape) { shape = s; UISelectionFeedbackGenerator().selectionChanged(); redraw(anim: true) }
    func pickColor(_ c: String) {
        if mixMode {
            if mix.contains(c) { mix.removeAll { $0 == c } } else { mix.append(c) }
            if mix.count > 1 && !inv { inv = true }
            if let f = mix.first { color = f }
        } else { color = c }
        UISelectionFeedbackGenerator().selectionChanged(); redraw()
    }
    func toggleMix() {
        mixMode.toggle()
        if mixMode { mix = [color]; say("Vyber víc barev, tvary se náhodně obarví") } else { mix = [] }
        redraw()
    }
    func addColor(_ c: String) {
        if !custom.contains(c) { custom.append(c); QStore.shared.set("nc.blobColors", Array(custom.suffix(12))) }
        color = c; redraw()
    }
    func setCat(_ c: String) { cat = c; QStore.shared.set("nc.blobCat", c); UISelectionFeedbackGenerator().selectionChanged() }

    func dice() {
        let base = shown.filter { $0.builtin }, list = base.isEmpty ? shapes.filter { $0.builtin } : base
        if let s = list.randomElement() { shape = s }
        inv = Double.random(in: 0..<1) < 0.3
        dis = Double.random(in: 0..<1) < 0.35 ? ((0.15 + Double.random(in: 0..<0.45)) * 100).rounded() / 100 : 0
        blend = ["normal", "normal", "screen", "glow"].randomElement()!
        size = ((0.75 + Double.random(in: 0..<0.3)) * 100).rounded() / 100
        if !allColors.isEmpty { color = allColors[Int.random(in: 0..<min(5, allColors.count))] }
        mixSeed = Int.random(in: 1..<99999)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        redraw(anim: true)
    }

    func savePreset() {
        presets.insert(BlobPreset(name: "Preset \(presets.count + 1)", sh: shape.id, inv: inv, blend: blend, size: size, dis: dis, color: color), at: 0)
        QStore.shared.set("nc.blobPresets", presets.map { $0.dict })
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        say("Preset uložený, podržením ho smažeš")
    }
    func apply(_ p: BlobPreset) {
        guard let s = shapes.first(where: { $0.id == p.sh }) else { say("Tvar presetu už není"); return }
        shape = s; inv = p.inv; blend = p.blend; size = p.size; dis = p.dis
        if !allColors.contains(p.color) { custom.append(p.color) }
        color = p.color
        UISelectionFeedbackGenerator().selectionChanged(); say(p.name); redraw(anim: true)
    }
    func deletePreset(_ p: BlobPreset) {
        guard let i = presets.firstIndex(where: { $0.id == p.id }) else { return }
        presets.remove(at: i); QStore.shared.set("nc.blobPresets", presets.map { $0.dict })
        say("Preset smazaný", undo: { [weak self] in
            guard let self else { return }
            self.presets.insert(p, at: min(i, self.presets.count)); QStore.shared.set("nc.blobPresets", self.presets.map { $0.dict })
        })
    }

    /// kreslený tvar: tah prstem → uzavřít, převzorkovat na 40 bodů, 3× vyhladit
    func addDrawn(_ raw: [CGPoint]) {
        guard raw.count > 6 else { return }
        var pts = raw + [raw[0]], len: [CGFloat] = [0]
        for i in 1..<pts.count { len.append(len[i - 1] + hypot(pts[i].x - pts[i - 1].x, pts[i].y - pts[i - 1].y)) }
        guard let tot = len.last, tot > 20 else { return }
        var out: [CGPoint] = [], j = 1
        for k in 0..<40 {
            let t = tot * CGFloat(k) / 40
            while j < pts.count - 1 && len[j] < t { j += 1 }
            let a = pts[j - 1], b = pts[j], seg = max(0.0001, len[j] - len[j - 1]), f = (t - len[j - 1]) / seg
            out.append(CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f))
        }
        for _ in 0..<3 {
            let n = out.count
            out = (0..<n).map { i in let a = out[(i + n - 1) % n], b = out[i], c = out[(i + 1) % n]; return CGPoint(x: (a.x + 2 * b.x + c.x) / 4, y: (a.y + 2 * b.y + c.y) / 4) }
        }
        pts = out
        let s = BlobShape(id: "d" + String(Int(Date().timeIntervalSince1970 * 1000), radix: 36), k: "draw", pts: pts)
        shapes.append(s); saveCustom()
        shape = s; size = 1; cat = "moje"; QStore.shared.set("nc.blobCat", "moje")
        UIImpactFeedbackGenerator(style: .medium).impactOccurred(); redraw(anim: true)
    }
    func addImageShape(_ mask: CGImage) {
        let id = "i" + String(Int(Date().timeIntervalSince1970 * 1000), radix: 36)
        guard let d = UIImage(cgImage: mask).pngData() else { return }
        try? d.write(to: BlobRender.customDir.appendingPathComponent(id + ".png"))
        let s = BlobShape(id: id, k: "img")
        shapes.append(s); saveCustom()
        shape = s; size = 1; cat = "moje"; QStore.shared.set("nc.blobCat", "moje")
        UIImpactFeedbackGenerator(style: .medium).impactOccurred(); redraw(anim: true)
    }
    func deleteShape(_ s: BlobShape) {
        guard !s.builtin, let i = shapes.firstIndex(of: s) else { return }
        shapes.remove(at: i); saveCustom()
        if shape == s, let f = shapes.first { shape = f; redraw() }
        say("Tvar smazaný", undo: { [weak self] in
            guard let self else { return }
            self.shapes.insert(s, at: min(i, self.shapes.count)); self.saveCustom()
        }, commit: { if s.k == "img" { BlobRender.forget(s.id); try? FileManager.default.removeItem(at: BlobRender.customDir.appendingPathComponent(s.id + ".png")) } })
    }

    // MARK: export
    func export() {
        say("Připravuju kartu…", 6)
        let L = BlobRender.Look(shape: shape, inv: inv, size: size, dis: dis, blend: blend, color: color, mix: mixMode ? mix : [], mixSeed: mixSeed)
        let geo = (ox, oy, sc), txt = text ? (lblL, lblR) : nil, lc = UIColor(labelColor), card = color
        q.async { [weak self] in
            guard let self else { return }
            let hi = self.render(1600) ?? self.photo
            let W = 1080, H = 1350
            let (a, b) = BlobRender.layers(L, W: W, H: H)
            let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = false
            let img = UIGraphicsImageRenderer(size: CGSize(width: W, height: H), format: fmt).image { _ in
                let full = CGRect(x: 0, y: 0, width: W, height: H)
                UIBezierPath(roundedRect: full, cornerRadius: 48).addClip()
                UIColor(Color(hex: card)).setFill(); UIRectFill(full)
                if let p = hi { p.draw(in: Self.photoRect(ar: p.size.width / max(1, p.size.height), ox: geo.0, oy: geo.1, sc: geo.2, u: CGFloat(W) / 100)) }
                let mode: CGBlendMode = L.blend == "normal" ? .normal : .screen
                if let b { UIImage(cgImage: b).draw(in: full, blendMode: .screen, alpha: 1) }
                if let a { UIImage(cgImage: a).draw(in: full, blendMode: mode, alpha: 1) }
                if let t = txt {
                    let f = UIFont(name: "GeistMono-Medium", size: 30) ?? UIFont(name: "Geist Mono", size: 30) ?? .monospacedSystemFont(ofSize: 30, weight: .medium)
                    let at: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: lc]
                    let base = CGFloat(H) - 40 - f.ascender
                    (t.0 as NSString).draw(at: CGPoint(x: 44, y: base), withAttributes: at)
                    let rw = (t.1 as NSString).size(withAttributes: at).width
                    (t.1 as NSString).draw(at: CGPoint(x: CGFloat(W) - 44 - rw, y: base), withAttributes: at)
                }
            }
            let data = img.pngData()
            Task { @MainActor in
                let ok = await GalleryModel.photosAdd(data, file: nil, video: false)
                self.say(ok == true ? "Karta uložená do Fotek" : ok == nil ? "Qamera nemá přístup k Fotkám" : "Export se nepovedl")
                if ok == true { UINotificationFeedbackGenerator().notificationOccurred(.success) }
            }
        }
    }

    /// poloha fotky v kartě (jako web placeImg): šířka max(100, 125·ar)·sc jednotek, střed + posun
    static func photoRect(ar: CGFloat, ox: CGFloat, oy: CGFloat, sc: CGFloat, u: CGFloat) -> CGRect {
        let w = max(100, 125 * ar) * sc, h = w / max(0.01, ar)
        return CGRect(x: (50 + ox - w / 2) * u, y: (62.5 + oy - h / 2) * u, width: w * u, height: h * u)
    }

    private var tg = 0
    private var commitAct: (() -> Void)?
    func say(_ t: String, _ sec: Double = 2.4, undo: (() -> Void)? = nil, commit: (() -> Void)? = nil) {
        commitAct?(); commitAct = commit
        tg += 1; let g = tg
        undoAct = undo
        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { toast = t }
        DispatchQueue.main.asyncAfter(deadline: .now() + (undo != nil ? 6 : sec)) { [weak self] in
            guard let self, g == self.tg else { return }
            self.commitAct?(); self.commitAct = nil
            withAnimation(.easeOut(duration: 0.3)) { self.toast = nil; self.undoAct = nil }
        }
    }
    func undo() { let a = undoAct; undoAct = nil; commitAct = nil; toast = nil; a?() }
    func close() { commitAct?(); commitAct = nil }
}

// MARK: obrazovka

/// drží model po dobu otevření (fullScreenCover z galerie)
struct BlobHost: View {
    @StateObject private var m: BlobModel
    let close: () -> Void
    init(item: GalItem, gal: GalleryModel?, close: @escaping () -> Void) { _m = StateObject(wrappedValue: BlobModel(item: item, gal: gal)); self.close = close }
    var body: some View { BlobView(model: m, close: close) }
}

struct BlobView: View {
    @ObservedObject var model: BlobModel
    let close: () -> Void
    @State private var drawing = false
    @State private var stroke: [CGPoint] = []
    @State private var dragStart: CGPoint?
    @State private var pinchStart: CGFloat?
    @State private var editL = false
    @State private var editR = false
    @State private var editText = ""
    @State private var fromPhoto = false
    @State private var pickColor: Color = Color(hex: "#e33a22")

    var body: some View {
        GeometryReader { geo in
            let cw = min(geo.size.width - 64, max(200, (geo.size.height - 440) * 0.8))
            ZStack(alignment: .bottom) {
                QC.bg.ignoresSafeArea()
                dots.ignoresSafeArea()
                VStack(spacing: 10) {
                    header
                    card(cw)
                    ScrollView {
                        VStack(spacing: 12) {
                            palette
                            HStack(spacing: 8) {
                                chip("OBRÁTIT", on: model.inv) { model.inv.toggle(); model.redraw() }
                                HStack(spacing: 0) {
                                    ForEach([("normal", "NORMÁL"), ("screen", "SCREEN"), ("glow", "GLOW")], id: \.0) { b in
                                        Button { model.blend = b.0; UISelectionFeedbackGenerator().selectionChanged(); model.redraw() } label: {
                                            Text(b.1).font(QFont.pixel(10)).foregroundStyle(model.blend == b.0 ? Color.black : QC.fg.opacity(0.8))
                                                .frame(maxWidth: .infinity).frame(height: 34)
                                                .background(model.blend == b.0 ? QC.amber : .clear, in: Capsule())
                                        }.buttonStyle(.plain)
                                    }
                                }.padding(3).qGlass(Capsule())
                            }.padding(.horizontal, 16)
                            QRangeRow(label: "Dissolve", value: model.dis, min: 0, max: 1, def: 0, text: { "\(Int(($0 * 100).rounded())) %" },
                                      set: { model.dis = $0; model.redraw() }, end: {}).padding(.horizontal, 16)
                            QRangeRow(label: "Velikost", value: model.size, min: 0.4, max: 1.6, def: 1, text: { "\(Int(($0 * 100).rounded())) %" },
                                      set: { model.size = $0; model.redraw() }, end: {}).padding(.horizontal, 16)
                            cats
                            shapesRow
                            if !model.presets.isEmpty { presetsRow }
                        }.padding(.bottom, 90)
                    }.scrollIndicators(.hidden)
                }
                bottomBar
                if let t = model.toast {
                    HStack(spacing: 12) {
                        Text(t).font(QFont.text(13, .medium)).foregroundStyle(QC.fg)
                        if model.undoAct != nil {
                            Button("VRÁTIT") { model.undo() }.font(QFont.pixel(10)).foregroundStyle(QC.amber)
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 11).qGlass(Capsule())
                    .padding(.bottom, 80).transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .sheet(isPresented: $fromPhoto) {
            BlobFromPhoto(cur: model.photo) { m in fromPhoto = false; if let m { model.addImageShape(m) } }
                .presentationDetents([.large]).presentationBackground(.ultraThinMaterial)
        }
        .alert("Popisek", isPresented: Binding(get: { editL || editR }, set: { if !$0 { editL = false; editR = false } })) {
            TextField("", text: $editText)
            Button("Hotovo") { if editL { model.lblL = editText } else { model.lblR = editText }; editL = false; editR = false }
            Button("Zrušit", role: .cancel) { editL = false; editR = false }
        }
    }

    private var dots: some View {
        Canvas { g, s in
            let c = Color(hex: "#26282D")
            var y: CGFloat = 12
            while y < s.height { var x: CGFloat = 12; while x < s.width { g.fill(Path(ellipseIn: CGRect(x: x - 1, y: y - 1, width: 2, height: 2)), with: .color(c)); x += 24 }; y += 24 }
        }.allowsHitTesting(false)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button { UISelectionFeedbackGenerator().selectionChanged(); model.close(); close() } label: {
                PixelIcon("back", px: 2, color: QC.fg.opacity(0.85)).frame(width: 44, height: 44).contentShape(Circle())
            }.buttonStyle(.plain).qGlass(Circle(), interactive: true)
            Text("BLOB KARTA").font(QFont.pixel(13)).foregroundStyle(QC.fg).padding(.leading, 4)
            Spacer()
            Button { model.dice() } label: {
                PixelIcon("dice", px: 2, color: QC.fg.opacity(0.85)).frame(width: 44, height: 44).contentShape(Circle())
            }.buttonStyle(.plain).qGlass(Circle(), interactive: true)
        }.padding(.horizontal, 16).padding(.top, 4)
    }

    private func card(_ cw: CGFloat) -> some View {
        let ch = cw * 1.25, u = cw / 100
        let r = BlobModel.photoRect(ar: model.photoAr, ox: model.ox, oy: model.oy, sc: model.sc, u: u)
        return ZStack(alignment: .topLeading) {
            Color(hex: model.color)
            if let p = model.photo {
                Image(uiImage: p).resizable().frame(width: r.width, height: r.height).position(x: r.midX, y: r.midY)
            }
            if let g = model.glow { Image(uiImage: g).resizable().frame(width: cw, height: ch).blendMode(.screen).id("g\(model.lver)").transition(.opacity) }
            if let l = model.layer { Image(uiImage: l).resizable().frame(width: cw, height: ch).blendMode(model.blend == "normal" ? .normal : .screen).id("l\(model.lver)").transition(.opacity) }
            if drawing, stroke.count > 1 {
                Path { p in p.addLines(stroke.map { CGPoint(x: $0.x * u, y: $0.y * u) }) }
                    .stroke(QC.amber, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            }
            if model.text && !drawing {
                HStack {
                    Text(model.lblL).onTapGesture { editText = model.lblL; editL = true }
                    Spacer()
                    Text(model.lblR).onTapGesture { editText = model.lblR; editR = true }
                }
                .font(QFont.mono(cw * 30 / 1080, .medium)).foregroundStyle(model.labelColor)
                .padding(.horizontal, cw * 44 / 1080)
                .padding(.bottom, cw * 30 / 1080).frame(width: cw, height: ch, alignment: .bottom)
            }
            if model.busy { ProgressView().tint(QC.fg).frame(width: cw, height: ch) }
        }
        .frame(width: cw, height: ch)
        .clipShape(RoundedRectangle(cornerRadius: cw * 26 / 300, style: .continuous))
        .scaleEffect(model.pulse ? 0.965 : 1)
        .contentShape(Rectangle())
        .gesture(drawing ? nil : SimultaneousGesture(
            DragGesture(minimumDistance: 2).onChanged { v in
                if dragStart == nil { dragStart = CGPoint(x: model.ox, y: model.oy) }
                model.ox = dragStart!.x + v.translation.width / u; model.oy = dragStart!.y + v.translation.height / u
            }.onEnded { _ in dragStart = nil },
            MagnifyGesture().onChanged { v in
                if pinchStart == nil { pinchStart = model.sc }
                model.sc = min(4, max(0.5, pinchStart! * v.magnification))
            }.onEnded { _ in pinchStart = nil }))
        .simultaneousGesture(drawing ? DragGesture(minimumDistance: 0).onChanged { v in
            stroke.append(CGPoint(x: v.location.x / u, y: v.location.y / u))
        }.onEnded { _ in
            model.addDrawn(stroke); stroke = []; drawing = false
        } : nil)
        .onTapGesture(count: 2) {
            guard !drawing else { return }
            withAnimation(.spring(response: 0.45, dampingFraction: 0.75)) { model.ox = 0; model.oy = 0; model.sc = 1 }
        }
        .overlay(alignment: .top) {
            if drawing { Text("NAKRESLI TVAR").font(QFont.pixel(10)).foregroundStyle(QC.fg).padding(.horizontal, 12).padding(.vertical, 8).qGlass(Capsule()).padding(.top, 10) }
        }
    }

    private var palette: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 9) {
                ForEach(Array(model.allColors.enumerated()), id: \.offset) { _, c in
                    let on = model.mixMode ? model.mix.contains(c) : c == model.color
                    Button { model.pickColor(c) } label: {
                        Circle().fill(Color(hex: c)).frame(width: 30, height: 30)
                            .overlay(Circle().stroke(on ? QC.amber : QC.fg.opacity(0.18), lineWidth: on ? 2.5 : 1).padding(on ? -3 : 0))
                    }.buttonStyle(.plain)
                }
                ColorPicker("", selection: $pickColor, supportsOpacity: false).labelsHidden().frame(width: 30, height: 30)
                    .onChange(of: pickColor) { _, c in model.addColor(BlobRender.hex(c)) }
                Button { model.toggleMix() } label: {
                    Text("MIX").font(QFont.pixel(10)).foregroundStyle(model.mixMode ? Color.black : QC.fg.opacity(0.85))
                        .padding(.horizontal, 12).frame(height: 30).background(model.mixMode ? QC.amber : .clear, in: Capsule())
                }.buttonStyle(.plain).qGlass(Capsule())
            }.padding(.horizontal, 16).padding(.vertical, 4)
        }.scrollIndicators(.hidden)
    }

    private func chip(_ t: String, on: Bool, _ a: @escaping () -> Void) -> some View {
        Button { UISelectionFeedbackGenerator().selectionChanged(); a() } label: {
            Text(t).font(QFont.pixel(10)).foregroundStyle(on ? Color.black : QC.fg.opacity(0.85))
                .padding(.horizontal, 14).frame(height: 40).background(on ? QC.amber : .clear, in: Capsule())
        }.buttonStyle(.plain).qGlass(Capsule())
    }

    private var cats: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(BlobModel.cats, id: \.0) { c in
                    Button { model.setCat(c.0) } label: {
                        Text(c.1).font(QFont.pixel(9)).foregroundStyle(model.cat == c.0 ? QC.amber : QC.mute)
                            .padding(.horizontal, 10).frame(height: 28)
                            .overlay(Capsule().stroke(model.cat == c.0 ? QC.amber.opacity(0.7) : .clear, lineWidth: 1))
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal, 16)
        }.scrollIndicators(.hidden)
    }

    private var shapesRow: some View {
        ScrollViewReader { sr in
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    tileBtn("plus") { stroke = []; withAnimation(.easeOut(duration: 0.2)) { drawing.toggle() } }
                    tileBtn("camera") { fromPhoto = true }
                    ForEach(model.shown) { s in
                        let on = s == model.shape
                        ShapeThumb(shape: s).frame(width: 52, height: 52)
                            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(on ? QC.amber : QC.line, lineWidth: on ? 2 : 1))
                            .contentShape(Rectangle())
                            .onTapGesture { model.pick(s) }
                            .onLongPressGesture { if !s.builtin { UIImpactFeedbackGenerator(style: .medium).impactOccurred(); model.deleteShape(s) } }
                            .id(s.id)
                    }
                }.padding(.horizontal, 16).padding(.vertical, 2)
            }.scrollIndicators(.hidden)
            .onChange(of: model.shape) { _, s in withAnimation(.easeOut(duration: 0.3)) { sr.scrollTo(s.id, anchor: .center) } }
        }
    }
    private func tileBtn(_ ic: String, _ a: @escaping () -> Void) -> some View {
        Button { UISelectionFeedbackGenerator().selectionChanged(); a() } label: {
            PixelIcon(ic, px: 2, color: (ic == "plus" && drawing) ? QC.amber : QC.fg.opacity(0.85)).frame(width: 52, height: 52)
        }.buttonStyle(.plain).qGlass(RoundedRectangle(cornerRadius: 12, style: .continuous), interactive: true)
    }

    private var presetsRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("PRESETY").font(QFont.pixel(9)).foregroundStyle(QC.mute).padding(.horizontal, 16)
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(model.presets) { p in
                        HStack(spacing: 6) {
                            Circle().fill(Color(hex: p.color)).frame(width: 12, height: 12)
                            Text(p.name.uppercased()).font(QFont.pixel(9)).foregroundStyle(QC.fg.opacity(0.85))
                        }
                        .padding(.horizontal, 12).frame(height: 34).qGlass(Capsule())
                        .contentShape(Capsule())
                        .onTapGesture { model.apply(p) }
                        .onLongPressGesture { UIImpactFeedbackGenerator(style: .medium).impactOccurred(); model.deletePreset(p) }
                    }
                }.padding(.horizontal, 16)
            }.scrollIndicators(.hidden)
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 8) {
            barBtn(model.text ? "TEXT ZAP" : "TEXT VYP", amber: false) { model.text.toggle() }
            barBtn("ULOŽIT BLOB", amber: false) { model.savePreset() }
            barBtn("EXPORT", amber: true) { model.export() }
        }.padding(.horizontal, 16).padding(.bottom, 8).padding(.top, 18)
        .background(LinearGradient(colors: [QC.bg.opacity(0), QC.bg.opacity(0.95)], startPoint: .top, endPoint: .center).ignoresSafeArea())
    }
    private func barBtn(_ t: String, amber: Bool, _ a: @escaping () -> Void) -> some View {
        Button { UISelectionFeedbackGenerator().selectionChanged(); a() } label: {
            Text(t).font(QFont.pixel(11)).foregroundStyle(amber ? Color.black : QC.fg)
                .frame(maxWidth: .infinity).frame(height: 46).contentShape(Capsule())
        }.buttonStyle(.plain).qGlass(Capsule(), tint: amber ? QC.amber : nil, interactive: true)
    }
}

/// náhled tvaru v pásku: maska jako bílý tvar na průhledném
struct ShapeThumb: View {
    let shape: BlobShape
    @State private var img: UIImage?
    var body: some View {
        Group {
            if shape.k == "draw" {
                Canvas { g, s in
                    guard shape.pts.count > 2 else { return }
                    let k = min(s.width / 100, s.height / 125) * 0.9, dx = (s.width - 100 * k) / 2, dy = (s.height - 125 * k) / 2
                    var p = Path(); p.addLines(shape.pts.map { CGPoint(x: dx + $0.x * k, y: dy + $0.y * k) }); p.closeSubpath()
                    g.fill(p, with: .color(QC.fg.opacity(0.85)))
                }
            } else if let img {
                QC.fg.opacity(0.85).mask(Image(uiImage: img).resizable().luminanceToAlpha()).padding(4)
            } else { Color.clear }
        }
        .task(id: shape.id) {
            guard shape.k != "draw", img == nil else { return }
            let s = shape
            img = await Task.detached { () -> UIImage? in
                guard let m = BlobRender.maskImage(s) else { return nil }
                let r = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 80))
                return r.image { _ in UIImage(cgImage: m).draw(in: CGRect(x: 0, y: 0, width: 64, height: 80)) }
            }.value
        }
    }
}

/// tvar z fotky: jas → práh (Otsu), rozmazání, obrátit; náhled černě na bílém
struct BlobFromPhoto: View {
    let cur: UIImage?
    let done: (CGImage?) -> Void
    @State private var item: PhotosPickerItem?
    @State private var gray: [UInt8] = []
    @State private var thr: Double = 128
    @State private var soft: Double = 2
    @State private var inv = false
    @State private var prev: UIImage?
    static let W = 240, H = 300

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Button("Zrušit") { done(nil) }.foregroundStyle(QC.fg)
                Spacer()
                Text("TVAR Z FOTKY").font(QFont.pixel(12)).foregroundStyle(QC.fg)
                Spacer()
                Button("Uložit") { done(mask()) }.foregroundStyle(gray.isEmpty ? QC.dim : QC.amber).disabled(gray.isEmpty)
            }.padding(.horizontal, 18).padding(.top, 16)
            ZStack {
                Color.white
                if let prev { Image(uiImage: prev).resizable().scaledToFit() } else { Text("Vyber fotku").font(QFont.text(14)).foregroundStyle(.black.opacity(0.5)) }
            }
            .frame(width: 216, height: 270).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            HStack(spacing: 8) {
                PhotosPicker(selection: $item, matching: .images) {
                    Text("Z FOTEK").font(QFont.pixel(10)).foregroundStyle(QC.fg).frame(maxWidth: .infinity).frame(height: 40)
                }.qGlass(Capsule(), interactive: true)
                if cur != nil {
                    Button { if let c = cur { load(c) } } label: {
                        Text("TAHLE FOTKA").font(QFont.pixel(10)).foregroundStyle(QC.fg).frame(maxWidth: .infinity).frame(height: 40)
                    }.buttonStyle(.plain).qGlass(Capsule(), interactive: true)
                }
                Button { inv.toggle(); update() } label: {
                    Text("OBRÁTIT").font(QFont.pixel(10)).foregroundStyle(inv ? Color.black : QC.fg).frame(maxWidth: .infinity).frame(height: 40)
                        .background(inv ? QC.amber : .clear, in: Capsule())
                }.buttonStyle(.plain).qGlass(Capsule())
            }.padding(.horizontal, 16)
            if !gray.isEmpty {
                QRangeRow(label: "Práh", value: thr, min: 0, max: 255, def: thr, text: { "\(Int($0))" }, set: { thr = $0; update() }, end: {}).padding(.horizontal, 16)
                QRangeRow(label: "Rozmazání", value: soft, min: 0, max: 10, def: 2, text: { "\(Int($0.rounded()))" }, set: { soft = $0; update() }, end: {}).padding(.horizontal, 16)
            }
            Spacer()
        }
        .onChange(of: item) { _, it in
            guard let it else { return }
            Task { if let d = try? await it.loadTransferable(type: Data.self), let im = UIImage(data: d) { load(im) } }
        }
    }

    /// fotka → šedá 240×300 (vyplnit), práh podle Otsu
    private func load(_ im: UIImage) {
        let W = Self.W, H = Self.H
        let r = UIGraphicsImageRenderer(size: CGSize(width: W, height: H), format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }())
        let fill = r.image { _ in
            let a = im.size.width / max(1, im.size.height), ta = CGFloat(W) / CGFloat(H)
            let sz = a > ta ? CGSize(width: CGFloat(H) * a, height: CGFloat(H)) : CGSize(width: CGFloat(W), height: CGFloat(W) / a)
            im.draw(in: CGRect(x: (CGFloat(W) - sz.width) / 2, y: (CGFloat(H) - sz.height) / 2, width: sz.width, height: sz.height))
        }
        var g = [UInt8](repeating: 0, count: W * H)
        g.withUnsafeMutableBytes { p in
            guard let c = CGContext(data: p.baseAddress, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue), let cg = fill.cgImage else { return }
            c.draw(cg, in: CGRect(x: 0, y: 0, width: W, height: H))
        }
        gray = g
        // Otsu
        var hist = [Double](repeating: 0, count: 256); for v in g { hist[Int(v)] += 1 }
        let tot = Double(g.count), sumAll = (0..<256).reduce(0.0) { $0 + Double($1) * hist[$1] }
        var wB = 0.0, sumB = 0.0, best = 0.0, t = 128
        for i in 0..<256 {
            wB += hist[i]; if wB == 0 { continue }
            let wF = tot - wB; if wF == 0 { break }
            sumB += Double(i) * hist[i]
            let mB = sumB / wB, mF = (sumAll - sumB) / wF, v = wB * wF * (mB - mF) * (mB - mF)
            if v > best { best = v; t = i }
        }
        thr = Double(t)
        update()
    }
    /// maska: tmavší než práh = tvar (bílá); měkký přechod ±6 úrovní
    private func buf() -> [UInt8] {
        guard !gray.isEmpty else { return [] }
        let b = BlobRender.blur(gray, W: Self.W, H: Self.H, sigma: CGFloat(soft))
        return b.map { v in var a = max(0, min(1, (thr - Double(v)) / 12 + 0.5)); if inv { a = 1 - a }; return UInt8(a * 255) }
    }
    private static func img(_ m: [UInt8]) -> CGImage? {
        guard m.count == W * H, let prov = CGDataProvider(data: Data(m) as CFData) else { return nil }
        return CGImage(width: W, height: H, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: W, space: CGColorSpaceCreateDeviceGray(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: prov, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
    private func mask() -> CGImage? { Self.img(buf()) }
    /// náhled: tvar černě na bílém
    private func update() { prev = Self.img(buf().map { 255 - $0 }).map { UIImage(cgImage: $0) } }
}
