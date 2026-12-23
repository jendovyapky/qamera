import CoreImage
import SwiftUI
import UIKit

/* Společné prvky vzhledu (návrh 23. 12.): kreslená kazeta, skupiny filmů a vzorky barev skutečným filmovým shaderem.
   Pravidla: jedna žlutá (QC.amber) = zapnuté / vybrané / hlavní, pixelové písmo jen na kódy, čísla a režimy (nejmíň 11),
   slova v Geistu, zaoblení 14 ovládání / 20 fotka / 28 panel, tlačítka s ikonou kulatá 44. */

/// kazeta filmu: tělo, pruh a linka v barvách filmu, na pruhu kód (od 48 bodů), V2 = žlutý štítek
struct QCass: View {
    let colors: [Color]
    var code = ""
    var v2 = false
    var size: CGFloat = 64
    private static func light(_ c: Color) -> Bool {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.299 * r + 0.587 * g + 0.114 * b > 0.62
    }
    private func col(_ i: Int) -> Color { colors.isEmpty ? [QC.up, QC.dim, QC.mute][i] : colors[min(i, colors.count - 1)] }
    var body: some View {
        let c1 = col(0), c2 = col(1), c3 = col(2)
        Canvas { ctx, sz in
            let k = sz.width / 64
            func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ c: Color) {
                ctx.fill(Path(roundedRect: CGRect(x: x * k, y: y * k, width: w * k, height: h * k), cornerRadius: r * k), with: .color(c))
            }
            box(44, 24, 16, 22, 2, Color(hex: "#2a2420"))
            box(44, 27, 16, 2, 0, Color(hex: "#5a4c40")); box(44, 41, 16, 2, 0, Color(hex: "#5a4c40"))
            box(22, 6, 8, 6, 1.5, Color(hex: "#8b8682"))
            box(10, 10, 32, 5, 2, Color(hex: "#b5b0aa")); box(10, 51, 32, 5, 2, Color(hex: "#b5b0aa"))
            box(12, 14, 28, 38, 0, c1); box(12, 25, 28, 15, 0, c2); box(12, 40, 28, 3, 0, c3)
            if size >= 48, !code.isEmpty {
                let fs = min(7.4, 26 / (CGFloat(code.count) * 0.6))
                ctx.draw(Text(code).font(QFont.mono(fs * k, .bold)).foregroundColor(Self.light(c2) ? Color(hex: "#1a1a1a") : .white), at: CGPoint(x: 26 * k, y: 32.6 * k))
            }
            let shade = Gradient(stops: [.init(color: .black.opacity(0.35), location: 0), .init(color: .white.opacity(0.18), location: 0.35),
                                         .init(color: .black.opacity(0), location: 0.6), .init(color: .black.opacity(0.45), location: 1)])
            ctx.fill(Path(CGRect(x: 12 * k, y: 14 * k, width: 28 * k, height: 38 * k)),
                     with: .linearGradient(shade, startPoint: CGPoint(x: 12 * k, y: 0), endPoint: CGPoint(x: 40 * k, y: 0)))
            if v2, size >= 48 {
                box(43, 7, 18, 12, 3, QC.amber)
                ctx.draw(Text("V2").font(QFont.mono(8.4 * k, .bold)).foregroundColor(QC.ink), at: CGPoint(x: 52 * k, y: 13 * k))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// skupiny ve výběru filmu: 0 Barevné, 1 Kino (kinofilm nebo kinový tisk), 2 Černobílé, 3 Moje
enum FilmGroup {
    static let names = ["Barevné", "Kino", "Černobílé", "Moje"]
    private static let cine: Set<String> = ["P400C", "P160C", "E100C", "P800C", "G200P", "C200C", "VR200"]
    static func of(_ code: String, own: Bool) -> Int {
        if own { return 3 }
        let f = FilmParams.film(code) ?? [:]
        if f["bw"] != nil { return 2 }
        let b = (f["base"] as? String) ?? code
        return b.hasPrefix("V3-") || cine.contains(b) ? 1 : 0
    }
}

/// osm barev (pleť, nebe, zeleň…), jak je film opravdu nakreslí: malý obrázek projde stejným shaderem jako fotka, bez grainu a záře
final class FilmSwatches: ObservableObject {
    static let shared = FilmSwatches()
    static let names = ["pleť", "nebe", "zeleň", "červená", "žlutá", "stín", "šedá", "světlo"]
    private static let src: [(CGFloat, CGFloat, CGFloat)] = [(194, 150, 130), (98, 122, 157), (87, 108, 67), (175, 54, 60), (231, 199, 31), (52, 52, 52), (122, 122, 121), (243, 243, 242)]
    @Published private(set) var cols: [String: [Color]] = [:]
    private var asked: Set<String> = []
    private let q = DispatchQueue(label: "qamera.swatches", qos: .userInitiated)
    private lazy var off = OffRenderer()

    func want(_ code: String) {
        guard !code.isEmpty, !asked.contains(code) else { return }
        asked.insert(code)
        q.async { [weak self] in
            guard let self else { return }
            let r = self.render(code)
            DispatchQueue.main.async { if let r { self.cols[code] = r } else { self.asked.remove(code) } }
        }
    }
    private func render(_ code: String) -> [Color]? {
        let C = 32, n = Self.src.count, W = C * n, H = C, cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let info = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let c = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: info) else { return nil }
        for (i, s) in Self.src.enumerated() {
            c.setFillColor(CGColor(colorSpace: cs, components: [s.0 / 255, s.1 / 255, s.2 / 255, 1])!)
            c.fill(CGRect(x: i * C, y: 0, width: C, height: H))
        }
        guard let im = c.makeImage() else { return nil }
        var P = FilmParams.db.def
        P["film"] = code
        for k in ["grain", "hal", "bloom", "glow", "vig", "nv"] { P[k] = 0.0 }
        let iso = FilmParams.num(FilmParams.film(code)?["iso"]) ?? 400
        guard let u = FilmParams.uniforms(P, w: W, h: H, iso: iso > 0 ? iso : 400, seed: 7, hasE: false),
              let out = off.image(CIImage(cgImage: im), u, W, H, still: true)?.cgImage else { return nil }
        var px = [UInt8](repeating: 0, count: W * H * 4)
        let ok = px.withUnsafeMutableBytes { p -> Bool in
            guard let d = CGContext(data: p.baseAddress, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: cs, bitmapInfo: info) else { return false }
            d.draw(out, in: CGRect(x: 0, y: 0, width: W, height: H)); return true
        }
        guard ok else { return nil }
        return (0..<n).map { i in
            let o = (H / 2 * W + i * C + C / 2) * 4
            return Color(red: Double(px[o]) / 255, green: Double(px[o + 1]) / 255, blue: Double(px[o + 2]) / 255)
        }
    }
}

struct SwatchBar: View {
    let code: String
    @ObservedObject private var store = FilmSwatches.shared
    var body: some View {
        let c = store.cols[code]
        VStack(spacing: 5) {
            HStack(spacing: 0) { ForEach(0..<8, id: \.self) { i in (c?[i] ?? QC.up) } }
                .frame(height: 40).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .animation(.easeOut(duration: 0.2), value: c)
            HStack(spacing: 0) {
                ForEach(0..<8, id: \.self) { i in
                    Text(FilmSwatches.names[i]).font(QFont.text(12)).foregroundStyle(QC.mute).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
                }
            }
        }
        .onAppear { store.want(code) }
        .onChange(of: code) { _, v in store.want(v) }
    }
}
