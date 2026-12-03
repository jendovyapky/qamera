import SwiftUI
import AVFoundation

/* O appce a Novinky v appce (krok 6 k appce bez webu). O appce: maskot (tečkové oči jako webový mascot – rozhlíží se, mrká,
   usmívá se, po 25 s usíná), verze webu (Web/ver.txt) a appky, povinné poděkování spektrafilmu (klikací), co umí kamera telefonu
   (AVFoundation – objektivy, Apple Log, ISO, čas, fotka), licence, Úsporné animace a Přehrát intro. Novinky: položky posílá web
   (NEWS), appka je ukáže po intru. */
final class EyesModel: ObservableObject {
    var cur = (open: 1.0, lx: 0.0, ly: 0.0, happy: 0.0)
    var tgt = (open: 1.0, lx: 0.0, ly: 0.0, happy: 0.0)
    var blinkAt = Date().addingTimeInterval(2)
    var blinkT = Date.distantPast
    var lastAct = Date()
    func look(_ x: Double, _ y: Double) { tgt.lx = x; tgt.ly = y }
    func back(_ s: Double) { DispatchQueue.main.asyncAfter(deadline: .now() + s) { self.look(0, 0); self.tgt.happy = 0 } }
    func blink() { blinkT = Date() }
    func poke() { lastAct = Date(); tgt.happy = 1; back(0.9) }
    private func idle(_ now: Date) {
        if now.timeIntervalSince(lastAct) > 25 { if Double.random(in: 0..<1) < 0.3 { blink() }; return }
        let r = Double.random(in: 0..<1)
        if r < 0.32 { blink() }
        else if r < 0.55 { look(-0.9, 0.1); DispatchQueue.main.asyncAfter(deadline: .now() + 0.52) { self.look(0.9, 0.1) }; back(1.1) }
        else if r < 0.68 { blink(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.23) { self.blink() } }
        else if r < 0.8 { tgt.happy = 1; back(0.9) }
        else if r < 0.9 { look(0.6, -0.7); back(1.3) }
        else { look(Double.random(in: -0.8...0.8), Double.random(in: -0.4...0.4)); back(1) }
    }
    func tick(_ now: Date, low: Bool) {
        let k = low ? 1 : 0.18
        cur.open += (tgt.open - cur.open) * k; cur.lx += (tgt.lx - cur.lx) * k; cur.ly += (tgt.ly - cur.ly) * k; cur.happy += (tgt.happy - cur.happy) * k
        if now > blinkAt { idle(now); blinkAt = now.addingTimeInterval(1.8 + Double.random(in: 0..<2.6)) }
        let asleep = now.timeIntervalSince(lastAct) > 25
        tgt.open = asleep ? 0.38 : 1; if asleep { tgt.ly = 0.45 }
    }
    /// webové eyeDots (souřadnice SVG 14 24 92 72)
    static func dots(_ cx: Double, _ cy: Double, open o: Double, lx: Double, ly: Double, happy: Double) -> [CGPoint] {
        let PITCH = 5.4, x0 = cx + lx * 7, y0 = cy + ly * 5, w = 13.0, H = 16.0, open = min(1.1, max(0, o)), hh = max(0.1, H * open)
        var out: [CGPoint] = []
        if open < 0.16 { for k in -2...2 { out.append(CGPoint(x: x0 + Double(k) * PITCH, y: y0 + 2)) }; return out }
        let r = min(w, hh) * 0.45
        for j in -4...4 { for k in -3...2 {
            let x = x0 + (Double(k) + 0.5) * PITCH, y = y0 + Double(j) * PITCH, dx = abs(x - x0), dy = abs(y - y0)
            if dx > w || dy > hh { continue }
            if dx > w - r && dy > hh - r && pow(dx - (w - r), 2) + pow(dy - (hh - r), 2) > r * r { continue }
            if happy > 0.5 {
                let ay = y0 + hh * 0.45, ry = hh * 1.15, t = PITCH * 1.8
                if y > ay + 0.1 { continue }
                let oo = pow(dx / w, 2) + pow((y - ay) / ry, 2), ii = pow(dx / max(1, w - t), 2) + pow((y - ay) / max(1, ry - t), 2)
                if oo > 1.1 || ii < 1 { continue }
            }
            out.append(CGPoint(x: x, y: y))
        } }
        return out
    }
}

struct MascotEyes: View {
    @StateObject private var m = EyesModel()
    var color: Color = QC.amber
    var body: some View {
        TimelineView(.animation) { tl in
            Canvas { g, size in
                let low = (QStore.shared.get("lowmo") as? Bool) ?? false
                m.tick(tl.date, low: low)
                var open = m.cur.open
                let bt = tl.date.timeIntervalSince(m.blinkT)
                if bt < 0.18 { open *= abs(cos(bt / 0.18 * .pi)) }
                let s = min(size.width / 92, size.height / 72)
                let ox = (size.width - 92 * s) / 2 - 14 * s, oy = (size.height - 72 * s) / 2 - 24 * s
                let pts = EyesModel.dots(42, 60, open: open, lx: m.cur.lx, ly: m.cur.ly, happy: m.cur.happy) + EyesModel.dots(78, 60, open: open, lx: m.cur.lx, ly: m.cur.ly, happy: m.cur.happy)
                var p = Path()
                for q in pts { p.addEllipse(in: CGRect(x: ox + (q.x - 2.2) * s, y: oy + (q.y - 2.2) * s, width: 4.4 * s, height: 4.4 * s)) }
                g.fill(p, with: .color(color))
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { m.poke(); UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    }
}

struct AboutView: View {
    let close: () -> Void
    let replay: () -> Void
    let setLow: (Bool) -> Void
    @State private var low = (QStore.shared.get("lowmo") as? Bool) ?? false
    @State private var webMode = UserDefaults.standard.string(forKey: "appMode") == "web"
    @State private var modeSaid = false
    static var version: String {
        var w = ""
        if let u = Bundle.main.resourceURL?.appendingPathComponent("Web/ver.txt"), let t = try? String(contentsOf: u, encoding: .utf8),
           let r = t.range(of: "qamera-[0-9][^'\\s]*", options: .regularExpression) { w = String(t[r]).replacingOccurrences(of: "qamera-", with: "") }
        let dev = (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "").contains("DEV")
        return [w.isEmpty ? nil : "WEB " + w, "APPKA " + WebAppController.iosVer, dev ? "DEV" : nil].compactMap { $0 }.joined(separator: " · ")
    }
    var body: some View {
        ZStack(alignment: .top) {
            QC.bg.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 14) {
                    VStack(spacing: 10) {
                        ZStack {
                            Circle().fill(RadialGradient(colors: [Color(hex: "#0b0f16"), Color(hex: "#010102")], center: .center, startRadius: 0, endRadius: 70))
                                .overlay(Circle().strokeBorder(Color(hex: "#2a2723"), lineWidth: 10))
                            MascotEyes().padding(30)
                        }
                        .frame(width: 150, height: 150)
                        Text("QAMERA").font(QFont.dot(34)).foregroundStyle(QC.fg)
                        Text(Self.version).font(QFont.mono(11)).foregroundStyle(QC.mute)
                    }
                    .padding(.top, 70).padding(.bottom, 6)
                    card("PODĚKOVÁNÍ") {
                        Text(LocalizedStringKey("[Spektrafilm for Android](https://github.com/thetechgeekko/Spektrafilm-android) by **Akshay Sharma**"))
                        Text(LocalizedStringKey("Film modeling powered by [spektrafilm](https://github.com/andreavolpato/spektrafilm) (Andrea Volpato)"))
                    }
                    card("TVOJE KAMERA") { CamInfo() }
                    card("LICENCE") {
                        Text(LocalizedStringKey("Qamera je svobodný software pod licencí [GPL-3.0](https://www.gnu.org/licenses/gpl-3.0.html). Zdrojový kód: [jendovyapky/qamera](https://github.com/jendovyapky/qamera)."))
                        Text(LocalizedStringKey("Filmové LUT upečené ze spektrafilmu jsou pod [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). Derived from spektrafilm by Andrea Volpato, upravené (viz [CHANGELOG](https://github.com/jendovyapky/qamera/blob/main/luts/CHANGELOG.txt)). Exporty, které film obsahují (.cube, recepty), nesou stejnou licenci."))
                        Text(LocalizedStringKey("Hloubka: [Depth Anything V2 Small](https://huggingface.co/apple/coreml-depth-anything-v2-small) (Apache-2.0, Core ML od Applu; ve webové části přes [transformers.js](https://github.com/huggingface/transformers.js), Apache-2.0). Obloha: [DETR ResNet-50](https://huggingface.co/apple/coreml-detr-semantic-segmentation) (Apache-2.0, Core ML od Applu). Přenos barev podle python-color-transfer (MIT)."))
                        Text(LocalizedStringKey("RAW ve webové části: [LibRaw](https://www.libraw.org) (LGPL-2.1 / CDDL-1.0) přes [libraw-wasm](https://github.com/ybouane/LibRaw-Wasm) (ISC), JPEG XL přes [jxl-oxide](https://github.com/tirr-c/jxl-oxide) (MIT / Apache-2.0). Písma Geist, Geist Mono, Doto a Silkscreen (SIL OFL 1.1)."))
                        Text("Názvy filmů jsou vlastní kódy. Kodak a Fujifilm jsou ochranné známky svých vlastníků; vzhledy jsou jen „ve stylu“.")
                    }
                    card("NASTAVENÍ") {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Úsporné animace").foregroundStyle(QC.fg)
                                Text("Vypne pružiny, intro a živý grain").font(QFont.text(11)).foregroundStyle(QC.mute)
                            }
                            Spacer()
                            Toggle("", isOn: $low).labelsHidden().tint(QC.amber)
                                .onChange(of: low) { _, v in QStore.shared.set("lowmo", v); setLow(v) }
                        }
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Webová verze").foregroundStyle(QC.fg)
                                Text(modeSaid ? "Projeví se po novém spuštění appky" : "Stará appka přes web (Double, Dlouhá, recepty…)").font(QFont.text(11)).foregroundStyle(modeSaid ? QC.amber : QC.mute)
                            }
                            Spacer()
                            Toggle("", isOn: $webMode).labelsHidden().tint(QC.amber)
                                .onChange(of: webMode) { _, v in UserDefaults.standard.set(v ? "web" : "native", forKey: "appMode"); modeSaid = true; Ladeni.log("režim appky: \(v ? "web" : "bez webu") (po restartu)") }
                        }
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Intro při spuštění").foregroundStyle(QC.fg)
                                Text("Objektiv, maskot a závěrka").font(QFont.text(11)).foregroundStyle(QC.mute)
                            }
                            Spacer()
                            Button { replay() } label: {
                                Text("PŘEHRÁT").font(QFont.pixel(10)).foregroundStyle(.black).padding(.horizontal, 14).frame(height: 32).background(QC.amber, in: Capsule())
                            }.buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
            HStack {
                Button { UISelectionFeedbackGenerator().selectionChanged(); close() } label: {
                    PixelIcon("back", px: 2, color: QC.fg.opacity(0.85)).frame(width: 44, height: 44).contentShape(Circle())
                }
                .buttonStyle(.plain).qGlass(Circle(), interactive: true)
                Spacer()
                Text("O APPCE").font(QFont.pixel(13)).foregroundStyle(QC.fg)
                Spacer()
                Color.clear.frame(width: 44, height: 44)
            }
            .padding(.horizontal, 16).padding(.top, 4)
        }
        .tint(QC.amber)
        .preferredColorScheme(.dark)
    }
    private func card<C: View>(_ t: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(t).font(QFont.pixel(10)).foregroundStyle(QC.amber)
            c()
        }
        .font(QFont.text(13)).foregroundStyle(QC.fg.opacity(0.85))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .qGlass(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// co umí kamera telefonu (AVFoundation)
struct CamInfo: View {
    struct Row: Identifiable { let id = UUID(); let k: String; let v: String }
    @State private var rows: [Row] = []
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(rows) { r in
                HStack(alignment: .firstTextBaseline) {
                    Text(r.k).font(QFont.mono(11)).foregroundStyle(QC.mute).frame(width: 104, alignment: .leading)
                    Text(r.v).font(QFont.text(12)).foregroundStyle(QC.fg.opacity(0.9)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .onAppear { if rows.isEmpty { rows = Self.read() } }
    }
    static func read() -> [Row] {
        let types: [AVCaptureDevice.DeviceType] = [.builtInUltraWideCamera, .builtInWideAngleCamera, .builtInTelephotoCamera]
        let back = AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: .back).devices
        let front = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInUltraWideCamera, .builtInWideAngleCamera, .builtInTrueDepthCamera], mediaType: .video, position: .front).devices
        var out: [Row] = []
        let names = back.map { $0.localizedName } + front.map { "přední: " + $0.localizedName }
        out.append(Row(k: "Objektivy", v: names.isEmpty ? "—" : names.joined(separator: " · ")))
        guard let d = back.first(where: { $0.deviceType == .builtInWideAngleCamera }) ?? back.first else { return out }
        let log = d.formats.contains { $0.supportedColorSpaces.contains(.appleLog) }
        out.append(Row(k: "Apple Log", v: log ? "ano (hledáček, fotka z logu, klip)" : "ne (běžné video)"))
        var maxPx = 0, maxS = "—"
        for f in d.formats { for m in f.supportedMaxPhotoDimensions { let p = Int(m.width) * Int(m.height); if p > maxPx { maxPx = p; maxS = "\(m.width)×\(m.height)" } } }
        out.append(Row(k: "Největší fotka", v: maxS + (maxPx > 0 ? String(format: " (%.0f Mpx)", Double(maxPx) / 1e6) : "")))
        let f = d.activeFormat
        out.append(Row(k: "ISO", v: "\(Int(f.minISO))–\(Int(f.maxISO)) (ručně z bočního tlačítka)"))
        let mn = CMTimeGetSeconds(f.minExposureDuration), mx = CMTimeGetSeconds(f.maxExposureDuration)
        out.append(Row(k: "Čas", v: "1/\(Int((1 / max(mn, 1e-6)).rounded())) – \(mx >= 1 ? String(format: "%.1f s", mx) : "1/\(Int((1 / max(mx, 1e-6)).rounded()))")"))
        out.append(Row(k: "Zoom", v: String(format: "%.1f× – %.0f×", d.minAvailableVideoZoomFactor, min(d.maxAvailableVideoZoomFactor, 100))))
        out.append(Row(k: "Ostření", v: d.isLockingFocusWithCustomLensPositionSupported ? "AF, ruční (boční tlačítko), zámek" : "AF"))
        out.append(Row(k: "Blesk / svítilna", v: d.hasTorch ? "ano" : "ne"))
        return out
    }
}

/// Co je nového (položky z webového NEWS, <b>…</b> = tučně)
struct NewsView: View {
    let version: String
    let items: [String]
    let close: () -> Void
    @State private var shown = false
    static func attr(_ s: String) -> AttributedString {
        let md = s.replacingOccurrences(of: "<b>", with: "**").replacingOccurrences(of: "</b>", with: "**").replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        return (try? AttributedString(markdown: md)) ?? AttributedString(md)
    }
    var body: some View {
        ZStack {
            Color.black.opacity(shown ? 0.5 : 0).ignoresSafeArea().onTapGesture { dismiss() }
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    MascotEyes().frame(width: 54, height: 42)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Co je nového").font(QFont.text(17, .semibold)).foregroundStyle(QC.fg)
                        Text("Qamera \(version)").font(QFont.mono(11)).foregroundStyle(QC.mute)
                    }
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(items.enumerated()), id: \.offset) { i, t in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Circle().fill(QC.amber).frame(width: 5, height: 5).offset(y: -2)
                                Text(Self.attr(t)).font(QFont.text(13)).foregroundStyle(QC.fg.opacity(0.88)).fixedSize(horizontal: false, vertical: true)
                            }
                            .opacity(shown ? 1 : 0).offset(y: shown ? 0 : 10)
                            .animation(.spring(response: 0.45, dampingFraction: 0.85).delay(0.16 + Double(i) * 0.07), value: shown)
                        }
                    }
                }
                .frame(maxHeight: 380)
                Button { dismiss() } label: {
                    Text("SUPER").font(QFont.pixel(11)).foregroundStyle(.black).frame(maxWidth: .infinity).frame(height: 46).background(QC.amber, in: Capsule())
                }.buttonStyle(.plain)
            }
            .padding(20)
            .qGlass(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .padding(.horizontal, 18)
            .scaleEffect(shown ? 1 : 0.92).opacity(shown ? 1 : 0)
        }
        .preferredColorScheme(.dark)
        .onAppear { withAnimation(.spring(response: 0.42, dampingFraction: 0.84)) { shown = true }; UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    }
    private func dismiss() { withAnimation(.easeOut(duration: 0.22)) { shown = false } completion: { close() } }
}
