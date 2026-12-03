import SwiftUI
import UIKit

/* Intro v appce (krok 6 k appce bez webu) = přepis webového playIntro do SwiftUI Canvas: objektiv s vroubkováním a rytinou,
   povlakované čočky, tečkové oči se probudí, rozhlédnou a mrknou, tečkový nápis QAMERA, zavře se 7lamelová clona (cvak),
   průlet čočkou a appka se vynoří otevřenou clonou (v ní je průhledno → pod introm je foťák). Virtuální čas jako web
   (zaseknutí jen pozdrží), u zavřené clony čeká, až je web připravený (ready), nejdéle 5 s. Ťuknutí = přeskočit k cvaknutí. */
enum Ease {
    static func clamp(_ v: Double, _ a: Double, _ b: Double) -> Double { min(b, max(a, v)) }
    static func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
    static func seg(_ t: Double, _ a: Double, _ b: Double) -> Double { clamp((t - a) / (b - a), 0, 1) }
    static func sstep(_ t: Double) -> Double { t * t * (3 - 2 * t) }
    static func inOut(_ t: Double) -> Double { t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2 }
    static func outC(_ t: Double) -> Double { 1 - pow(1 - t, 3) }
    static func outQ(_ t: Double) -> Double { 1 - pow(1 - t, 5) }
    static func outBack(_ t: Double) -> Double { let c = 1.9; return 1 + (c + 1) * pow(t - 1, 3) + c * pow(t - 1, 2) }
}

/// webové rng(seed) (mulberry32) – stejné rozsvěcení teček nápisu
struct Mulberry {
    var a: UInt32
    mutating func next() -> Double {
        a = a &+ 0x6D2B79F5
        var t = (a ^ (a >> 15)) &* (1 | a)
        t = (t &+ ((t ^ (t >> 7)) &* (61 | t))) ^ t
        return Double(t ^ (t >> 14)) / 4294967296
    }
}

final class IntroModel: ObservableObject {
    static let LEN = 2750.0, CLOSE0 = 1700.0, CLOSE1 = 1980.0, REV = 2060.0
    var vt = 0.0
    var last: Date?
    var ready = false
    var started = Date()
    var clicked = false, revealed = false, done = false
    var onReveal: (() -> Void)?
    var onProgress: ((Double) -> Void)?   // 0…1 vynoření appky (zvětšení a jas pod introm)
    var onDone: (() -> Void)?
    struct WDot { let x: Double; let y: Double; let on: Bool; let at: Double }
    let word: [WDot]
    let WW: Double
    static let GLYPH: [Character: [String]] = ["Q": [".###.", "#...#", "#...#", "#...#", "#.#.#", "#..#.", ".##.#"], "A": [".###.", "#...#", "#...#", "#####", "#...#", "#...#", "#...#"],
        "M": ["#...#", "##.##", "#.#.#", "#.#.#", "#...#", "#...#", "#...#"], "E": ["#####", "#....", "#....", "####.", "#....", "#....", "#####"], "R": ["####.", "#...#", "#...#", "####.", "#.#..", "#..#.", "#...#"]]
    let noise: Image
    init() {
        var w: [WDot] = [], lx = 0.0, r = Mulberry(a: 5)
        for ch in "QAMERA" {
            for (y, row) in (Self.GLYPH[ch] ?? []).enumerated() {
                for (x, c) in row.enumerated() { w.append(WDot(x: lx + Double(x), y: Double(y), on: c == "#", at: 1000 + r.next() * 520)) }
            }
            lx += 6.4
        }
        word = w; WW = lx - 1.4
        var px = [UInt8](repeating: 255, count: 128 * 128 * 4)
        for i in 0..<(128 * 128) { let v = UInt8.random(in: 0...255); px[i * 4] = v; px[i * 4 + 1] = v; px[i * 4 + 2] = v }
        let cs = CGColorSpaceCreateDeviceRGB()
        let cg = px.withUnsafeMutableBytes { b -> CGImage? in
            CGContext(data: b.baseAddress, width: 128, height: 128, bitsPerComponent: 8, bytesPerRow: 512, space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage()
        }
        noise = cg.map { Image(decorative: $0, scale: 1) } ?? Image(systemName: "circle")
    }
    /// posune virtuální čas (nejvýš 34 ms na snímek), u zavřené clony čeká na web
    func step(_ now: Date) -> Double {
        if let l = last { vt += min(34, now.timeIntervalSince(l) * 1000) }
        last = now
        if vt > Self.CLOSE1 && !ready && now.timeIntervalSince(started) < 5 { vt = Self.CLOSE1 }
        let t = vt
        if t >= Self.REV && !revealed { revealed = true; DispatchQueue.main.async { self.onReveal?() } }
        if t >= Self.CLOSE1 - 20 && !clicked { clicked = true; DispatchQueue.main.async { UIImpactFeedbackGenerator(style: .rigid).impactOccurred() } }
        if t >= Self.REV { let ak = Ease.outQ(Ease.seg(t, Self.REV, Self.LEN)); DispatchQueue.main.async { self.onProgress?(ak) } }
        if t >= Self.LEN && !done { done = true; DispatchQueue.main.async { self.onDone?() } }
        return t
    }
    func skip() { if vt < Self.CLOSE0 { vt = Self.CLOSE0 } }
}

struct IntroView: View {
    @ObservedObject var m: IntroModel
    var body: some View {
        TimelineView(.animation) { tl in
            Canvas { g, size in IntroDraw.frame(&g, size, m.step(tl.date), m) }
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture { m.skip() }
    }
}

enum IntroDraw {
    typealias E = Ease
    static let ring = Array("QAMERA · FILM LENS · 1:1.8 · f = 35 mm · ⌀52 · MADE FOR GRAIN · ")
    static func rgba(_ r: Double, _ g: Double, _ b: Double, _ a: Double) -> Color { Color(.sRGB, red: r / 255, green: g / 255, blue: b / 255, opacity: max(0, min(1, a))) }
    static func circle(_ x: Double, _ y: Double, _ r: Double) -> Path { Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)) }
    static func arc(_ cx: Double, _ cy: Double, _ r: Double, _ a0: Double, _ a1: Double) -> Path {
        var p = Path(); p.addArc(center: CGPoint(x: cx, y: cy), radius: r, startAngle: .radians(a0), endAngle: .radians(a1), clockwise: false); return p
    }

    struct Eyes { let lx: Double; let ly: Double; let open: Double; let happy: Bool }
    static func eyeState(_ t: Double) -> Eyes {
        let L = E.inOut(E.seg(t, 760, 930)), Rr = E.inOut(E.seg(t, 1010, 1200)), C = E.inOut(E.seg(t, 1250, 1360))
        let lx = E.lerp(E.lerp(E.lerp(0, -1, L), 1, Rr), 0, C)
        let ly = E.lerp(0, 0.25, L) * (1 - Rr) - 0.2 * Rr * (1 - C)
        let bk = E.seg(t, 1300, 1430)
        var open = bk > 0 && bk < 1 ? abs(cos(bk * .pi)) : 1
        let happy = E.seg(t, 1460, 1500) > 0 && t < IntroModel.CLOSE0 + 60
        open *= 1 - E.sstep(E.seg(t, IntroModel.CLOSE0 + 40, IntroModel.CLOSE0 + 200))
        return Eyes(lx: lx, ly: ly, open: open, happy: happy)
    }

    static func eyes(_ g: inout GraphicsContext, _ cx: Double, _ cy: Double, _ R: Double, _ t: Double) {
        let P = R * 0.094, e = eyeState(t), dotR = P * 0.36
        for side in [-1.0, 1.0] {
            let ex0 = cx + side * 3.05 * P, ey0 = cy - 0.1 * P, ex = ex0 + e.lx * 1.1 * P, ey = ey0 + e.ly * 0.8 * P
            let w = 1.95 * P, hh = 2.35 * P * e.open, r = 0.95 * P
            let ga = 0.26 * E.seg(t, 320, 700) * max(0.15, e.open)
            var gl = g; gl.blendMode = .plusLighter
            gl.fill(Path(CGRect(x: ex - 4 * P, y: ey - 4 * P, width: 8 * P, height: 8 * P)),
                    with: .radialGradient(Gradient(colors: [rgba(255, 190, 60, ga), rgba(255, 150, 30, 0)]), center: CGPoint(x: ex, y: ey), startRadius: 0, endRadius: 3.6 * P))
            for gy in -3...3 { for gx in -3...3 {
                let x = ex0 + Double(gx) * P, y = ey0 + Double(gy) * P
                let dd = Double(abs(gx) + abs(gy)) * 32, jit = Double(((gx * 7 + gy * 13 + 50) % 5 + 5) % 5) * 14
                let boot = E.seg(t, 330 + dd + jit, 420 + dd + jit)
                if boot <= 0 { continue }
                var on: Bool
                if e.happy {
                    let ay = ey + 1.6 * P, ry = 3.4 * P, ww = w + 0.6 * P
                    let o1 = pow((x - ex) / ww, 2) + pow((y - ay) / ry, 2), i1 = pow((x - ex) / (ww - 1.05 * P), 2) + pow((y - ay) / (ry - 1.05 * P), 2)
                    on = y <= ay - 0.3 * P && o1 <= 1.05 && i1 > 1
                } else if hh > 0.5 * P {
                    let dx = max(0, abs(x - ex) - (w - r)), dy = max(0, abs(y - ey) - (hh - r))
                    on = hypot(dx, dy) <= r
                } else { on = abs(y - ey) < P * 0.5 && abs(x - ex) < w }
                let col = on ? rgba(255, 196 + boot * 10, 61 + (1 - boot) * 120, boot) : rgba(255, 196, 61, 0.05 * boot)
                g.fill(circle(x, y, dotR * (on ? 1 : 0.8)), with: .color(col))
            } }
        }
    }

    static func aperture(_ cx: Double, _ cy: Double, _ R: Double, _ a: Double, _ rot: Double) -> [CGPoint] {
        (0..<7).map { i in let th = Double(i) / 7 * .pi * 2 + rot; return CGPoint(x: cx + cos(th) * a * R, y: cy + sin(th) * a * R) }
    }
    static func blades(_ g: inout GraphicsContext, _ cx: Double, _ cy: Double, _ R: Double, _ a: Double, _ rot: Double) {
        let N = 7, v = aperture(cx, cy, R, a, rot), L = R * 3
        var c = g; c.clip(to: circle(cx, cy, R * 0.885))
        for i in 0..<N {
            let p0 = v[(i - 1 + N) % N], p1 = v[i], p2 = v[(i + 1) % N]
            let e0 = CGPoint(x: p1.x - p0.x, y: p1.y - p0.y), l0 = max(1e-6, hypot(e0.x, e0.y)), e1 = CGPoint(x: p2.x - p1.x, y: p2.y - p1.y), l1 = max(1e-6, hypot(e1.x, e1.y))
            let q1 = CGPoint(x: p1.x + e0.x / l0 * L, y: p1.y + e0.y / l0 * L), q2 = CGPoint(x: p2.x + e1.x / l1 * L, y: p2.y + e1.y / l1 * L)
            let s = Double(22 + (i * 5) % 14)
            let gr = Gradient(stops: [.init(color: rgba(s + 14, s + 12, s + 12, 1), location: 0), .init(color: rgba(s, s - 1, s, 1), location: 0.35), .init(color: rgba(s - 10, s - 11, s - 9, 1), location: 1)])
            var p = Path(); p.move(to: p1); p.addLine(to: q1); p.addLine(to: q2); p.addLine(to: p2); p.closeSubpath()
            c.fill(p, with: .linearGradient(gr, startPoint: p1, endPoint: q1))
            var l = Path(); l.move(to: p1); l.addLine(to: q1)
            c.stroke(l, with: .color(rgba(0, 0, 0, 0.65)), lineWidth: 1.4)
            var h = Path(); h.move(to: CGPoint(x: p1.x + 1.2, y: p1.y + 1.2)); h.addLine(to: CGPoint(x: q1.x + 1.2, y: q1.y + 1.2))
            c.stroke(h, with: .color(rgba(255, 240, 220, 0.07)), lineWidth: 1)
        }
    }

    static func lens(_ g: inout GraphicsContext, _ cx: Double, _ cy: Double, _ R: Double, _ t: Double, _ focusRot: Double, _ look: (Double, Double)) {
        let C = CGPoint(x: cx, y: cy)
        g.fill(Path(CGRect(x: cx - R * 2.4, y: cy - R * 2.4, width: R * 4.8, height: R * 4.8)),
               with: .radialGradient(Gradient(colors: [rgba(255, 170, 60, 0.06), rgba(0, 0, 0, 0)]), center: C, startRadius: R * 0.9, endRadius: R * 2.4))
        // vnější tubus s vroubkováním
        g.fill(circle(cx, cy, R * 1.24), with: .radialGradient(Gradient(stops: [.init(color: Color(hex: "#2a2723"), location: 0), .init(color: Color(hex: "#151311"), location: 0.7), .init(color: Color(hex: "#0a0908"), location: 1)]),
                                                                center: CGPoint(x: cx - R * 0.3, y: cy - R * 0.4), startRadius: R * 0.2, endRadius: R * 1.24))
        let lw = max(1, R * 0.012)
        for i in 0..<132 {
            let a = Double(i) / 132 * .pi * 2 + focusRot, ca = cos(a), sa = sin(a), lit = 0.5 + 0.5 * cos(a + 2.3)
            var p = Path(); p.move(to: CGPoint(x: cx + ca * R * 1.14, y: cy + sa * R * 1.14)); p.addLine(to: CGPoint(x: cx + ca * R * 1.225, y: cy + sa * R * 1.225))
            g.stroke(p, with: .color(rgba(255, 245, 230, 0.03 + lit * 0.09)), lineWidth: lw)
        }
        g.stroke(circle(cx, cy, R * 1.135), with: .color(rgba(255, 255, 255, 0.07)), lineWidth: 1)
        // rytina po obvodu
        var rt = g
        rt.translateBy(x: cx, y: cy); rt.rotate(by: .radians(focusRot * 0.35 - 0.9))
        let step = .pi * 2 / Double(ring.count), fs = max(6, R * 0.066)
        let font = Font.custom("Geist Mono", size: fs).weight(.medium)
        for (i, ch) in ring.enumerated() {
            var c = rt; c.rotate(by: .radians(Double(i) * step)); c.translateBy(x: 0, y: -R * 1.065)
            let col = ch == "Q" && i == 0 ? rgba(255, 196, 61, 0.85) : rgba(236, 226, 212, 0.5)
            c.draw(Text(String(ch)).font(font).foregroundColor(col), at: .zero, anchor: .center)
        }
        g.fill(circle(cx, cy - R * 1.185, R * 0.018), with: .color(Color(hex: "#ffc43d")))
        // přední kroužek a sklo
        g.fill(circle(cx, cy, R), with: .radialGradient(Gradient(colors: [Color(hex: "#050505"), Color(hex: "#141210")]), center: C, startRadius: R * 0.86, endRadius: R))
        g.fill(circle(cx, cy, R * 0.885), with: .radialGradient(Gradient(stops: [.init(color: Color(hex: "#0b0f16"), location: 0), .init(color: Color(hex: "#05070b"), location: 0.6), .init(color: Color(hex: "#010102"), location: 1)]),
                                                                  center: CGPoint(x: cx + look.0 * R * 0.05, y: cy + look.1 * R * 0.05), startRadius: 0, endRadius: R * 0.885))
        for (rr, a, d) in [(0.66, 0.06, 0.6), (0.46, 0.045, 1.1), (0.3, 0.035, 1.6)] {
            g.stroke(circle(cx - look.0 * R * 0.03 * d, cy - look.1 * R * 0.03 * d, R * rr), with: .color(rgba(200, 210, 255, a)), lineWidth: R * 0.012)
        }
        // reflexy antireflexních vrstev
        var lt = g; lt.blendMode = .plusLighter
        let sw = sin(t / 900)
        let refl: [(Double, Double, Double, (Double, Double, Double), Double)] = [(0.74, 3.55 + sw * 0.25, 1.05, (170, 90, 255), 0.2), (0.56, 0.35 - sw * 0.3, 0.75, (80, 255, 170), 0.14),
                                                                                 (0.82, 5.3 + sw * 0.2, 0.45, (255, 190, 90), 0.18), (0.4, 2.2 + sw * 0.4, 0.5, (90, 150, 255), 0.12)]
        for (i, f) in refl.enumerated() {
            let ox = -look.0 * R * 0.03 * Double(i + 1), oy = -look.1 * R * 0.03 * Double(i + 1)
            for (w, aa) in [(R * 0.11, f.4 * 0.35), (R * 0.045, f.4)] {
                lt.stroke(arc(cx + ox, cy + oy, R * f.0, f.1, f.1 + f.2), with: .color(rgba(f.3.0, f.3.1, f.3.2, aa)), style: StrokeStyle(lineWidth: w, lineCap: .round))
            }
        }
    }

    static func specular(_ g: inout GraphicsContext, _ cx: Double, _ cy: Double, _ R: Double) {
        var lt = g; lt.blendMode = .plusLighter
        let sx = cx - R * 0.38, sy = cy - R * 0.42
        let tr = CGAffineTransform(translationX: sx, y: sy).rotated(by: -0.7)
        lt.fill(Path(ellipseIn: CGRect(x: -R * 0.34, y: -R * 0.22, width: R * 0.68, height: R * 0.44)).applying(tr),
                with: .radialGradient(Gradient(colors: [rgba(255, 255, 255, 0.16), rgba(255, 255, 255, 0)]), center: CGPoint(x: sx, y: sy), startRadius: 0, endRadius: R * 0.34))
        let t2 = CGAffineTransform(translationX: cx - R * 0.47, y: cy - R * 0.5).rotated(by: -0.7)
        lt.fill(Path(ellipseIn: CGRect(x: -R * 0.03, y: -R * 0.018, width: R * 0.06, height: R * 0.036)).applying(t2), with: .color(rgba(255, 255, 255, 0.55)))
    }

    static func word(_ g: inout GraphicsContext, _ m: IntroModel, _ cx: Double, _ y: Double, _ R: Double, _ t: Double, _ alpha: Double) {
        let p = R * 0.066, x0 = cx - m.WW * p / 2
        for d in m.word {
            let x = x0 + d.x * p, yy = y + d.y * p
            if !d.on { g.fill(circle(x, yy, p * 0.3), with: .color(rgba(255, 255, 255, 0.045 * alpha * E.seg(t, 700, 1100)))); continue }
            let k = E.seg(t, d.at, d.at + 260)
            if k <= 0 { g.fill(circle(x, yy, p * 0.3), with: .color(rgba(255, 255, 255, 0.045 * alpha))); continue }
            let s = E.outBack(k), warm = 1 - E.seg(t, d.at + 120, d.at + 520)
            g.fill(circle(x, yy, p * 0.38 * s), with: .color(rgba(E.lerp(243, 255, warm), E.lerp(238, 196, warm), E.lerp(230, 61, warm), alpha * min(1, k * 1.6))))
        }
    }

    static func frame(_ g: inout GraphicsContext, _ size: CGSize, _ t: Double, _ m: IntroModel) {
        let W = Double(size.width), H = Double(size.height)
        let REV = IntroModel.REV, LEN = IntroModel.LEN, C0 = IntroModel.CLOSE0, C1 = IntroModel.CLOSE1
        g.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
        let dk = E.seg(t, REV - 40, LEN - 140), dive = pow(dk, 2.15)
        let push = 1 + E.outC(E.seg(t, 0, REV)) * 0.07, k = push * (1 + dive * 18)
        let cx = W / 2, cy = E.lerp(H * 0.42, H * 0.5, E.sstep(dk)), R = min(W, H * 0.6) * 0.29 * k
        let fin = 1 - E.outC(E.seg(t, 0, 380))
        let focusRot = E.inOut(E.seg(t, 380, 1500)) * 0.55 - 0.2 + dive * 0.8
        let e = eyeState(t)
        lens(&g, cx, cy, R, t, focusRot, (e.lx, e.ly))
        if t < REV { eyes(&g, cx, cy, R, t) }
        var a = 0.885
        if t >= C0 && t < REV { a = E.lerp(0.885, 0, E.inOut(E.seg(t, C0, C1))) }
        if t >= REV { a = E.lerp(0, 0.885, E.outC(E.seg(t, REV, REV + 520))) }
        if a < 0.884 { blades(&g, cx, cy, R, max(a, 0.001), (1 - a / 0.885) * 1.05) }
        specular(&g, cx, cy, R)
        let wa = 1 - E.sstep(E.seg(t, C0 - 40, C0 + 260))
        if wa > 0 { word(&g, m, cx, cy + R * 1.62, R / k * (1 + (push - 1) * 0.5), t, wa) }
        let ck = E.seg(t, C1 - 20, C1 + 260)
        if ck > 0 && ck < 1 {
            g.stroke(circle(cx, cy, R * (0.9 + ck * 0.5)), with: .color(rgba(255, 236, 200, (1 - ck) * 0.5)), lineWidth: 2)
            g.fill(Path(CGRect(origin: .zero, size: size)), with: .color(rgba(255, 240, 220, (1 - ck) * 0.05)))
        }
        // zrno
        var gz = g; gz.opacity = 0.07
        gz.fill(Path(CGRect(origin: .zero, size: size)), with: .tiledImage(m.noise, origin: CGPoint(x: -Double.random(in: 0..<128), y: -Double.random(in: 0..<128)), sourceRect: CGRect(x: 0, y: 0, width: 1, height: 1), scale: 0.5))
        if fin > 0 { g.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color.black.opacity(fin))) }
        // otvor clonou = appka (průhledno), pod ním ztmavení podle vynoření
        if t >= REV {
            let v = aperture(cx, cy, R, a, (1 - a / 0.885) * 1.05)
            var p = Path(); p.addLines(v); p.closeSubpath()
            var cut = g; cut.blendMode = .destinationOut
            cut.fill(p, with: .color(.black))
            let ak = E.outQ(E.seg(t, REV, LEN))
            g.fill(p, with: .color(Color.black.opacity(0.45 * (1 - ak))))
        }
        // konec: celé intro zmizí
        let fo = E.sstep(E.seg(t, LEN - 160, LEN))
        if fo > 0 { var c = g; c.blendMode = .destinationOut; c.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color.black.opacity(fo))) }
    }
}
