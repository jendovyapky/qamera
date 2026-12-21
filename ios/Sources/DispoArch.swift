import SwiftUI
import ImageIO
import UniformTypeIdentifiers

/* Jednorázovka a arch v nativní galerii (krok 6 k appce bez webu).
   Arch = stejné rozložení jako webový showArch (pruhy 35 mm s perforací, čísla políček, značky fixou), kreslený v Core Graphics
   ve dvojnásobném rozlišení (políčka z náhledů s filmem přes FilmShader), uloží se do GalleryStore jako záznam kind 'arch'.
   Role jednorázovky čte z QStore ('rolls' – zrcadlo webového ROLLS), snímky = záznamy s polem roll. Vyvolání přepíše záznamy
   (bez roll, štítky jednorázovka / název / film) a web jen přenese do své paměti (__qRollDone). Start jednorázovky dál nastaví web
   (foťák rozhoduje web): __qDispoStart. */
struct Roll: Identifiable, Equatable {
    let id: Int
    var name: String
    let meta: String
    let film: String
    let dev: String
    let glow: [String]
}

enum Arch {
    static let fw: CGFloat = 300, fh: CGFloat = 200, per = 6, sh: CGFloat = 290

    private static func font(_ s: CGFloat, _ bold: Bool) -> UIFont {
        let names = bold ? ["GeistMono-SemiBold", "GeistMono-Bold", "Geist Mono"] : ["GeistMono-Regular", "Geist Mono"]
        for n in names { if let f = UIFont(name: n, size: s) { return f } }
        return .monospacedSystemFont(ofSize: s, weight: bold ? .semibold : .regular)
    }

    /// webový showArch: frames = políčka s filmem (libovolný poměr), na šířku vyplní 300×200, na výšku se otočí o −90°
    static func draw(_ frames: [CGImage], title: String, film: String, marks: Bool) -> UIImage? {
        guard !frames.isEmpty else { return nil }
        let rows = Int(ceil(Double(frames.count) / Double(per)))
        let W = CGFloat(per) * (fw + 14) + 120, H = CGFloat(rows) * (sh + 18) + 190
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = min(2, 4096 / max(W, H)); fmt.opaque = true
        let date: String = { let f = DateFormatter(); f.locale = Locale(identifier: "cs_CZ"); f.dateFormat = "d. M. yyyy"; return f.string(from: Date()) }()
        var seed: UInt64 = 9
        func rnd() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 11) / Double(1 << 53) }
        return UIGraphicsImageRenderer(size: CGSize(width: W, height: H), format: fmt).image { rc in
            let g = rc.cgContext
            let paper = UIColor(red: 0.937, green: 0.918, blue: 0.878, alpha: 1)
            paper.setFill(); g.fill(CGRect(x: 0, y: 0, width: W, height: H))
            let t1: [NSAttributedString.Key: Any] = [.font: font(26, true), .foregroundColor: UIColor(red: 0.106, green: 0.102, blue: 0.094, alpha: 1)]
            let t2: [NSAttributedString.Key: Any] = [.font: font(18, false), .foregroundColor: UIColor(red: 0.42, green: 0.396, blue: 0.361, alpha: 1)]
            let am: [NSAttributedString.Key: Any] = [.font: font(15, true), .foregroundColor: UIColor(red: 0.91, green: 0.639, blue: 0.227, alpha: 1)]
            // web kreslí text od účaří (y = účaří) → UIKit od horního okraje: posun o ascender
            func text(_ s: String, _ a: [NSAttributedString.Key: Any], _ x: CGFloat, _ base: CGFloat) {
                let f = a[.font] as! UIFont
                (s as NSString).draw(at: CGPoint(x: x, y: base - f.ascender), withAttributes: a)
            }
            text("\(title) · \(film) · \(date)", t1, 60, 74)
            text("QAMERA · ARCH", t2, 60, 106)
            let sx: CGFloat = 60
            for (i, im) in frames.enumerated() {
                let row = i / per, col = i % per, sy = 140 + CGFloat(row) * (sh + 18)
                if col == 0 {
                    UIColor(red: 0.078, green: 0.063, blue: 0.047, alpha: 1).setFill()
                    g.fill(CGRect(x: sx - 10, y: sy, width: CGFloat(per) * (fw + 14) + 8, height: sh))
                    paper.setFill()
                    var x = sx
                    while x < sx + CGFloat(per) * (fw + 14) - 10 {
                        UIBezierPath(roundedRect: CGRect(x: x, y: sy + 12, width: 14, height: 20), cornerRadius: 3).fill()
                        UIBezierPath(roundedRect: CGRect(x: x, y: sy + sh - 32, width: 14, height: 20), cornerRadius: 3).fill()
                        x += 26
                    }
                }
                let x = sx + CGFloat(col) * (fw + 14), y = sy + 45
                g.saveGState()
                g.clip(to: CGRect(x: x, y: y, width: fw, height: fh))
                let iw = CGFloat(im.width), ih = CGFloat(im.height), ui = UIImage(cgImage: im)
                if iw < ih {
                    g.translateBy(x: x + fw / 2, y: y + fh / 2); g.rotate(by: -.pi / 2)
                    let s = max(fh / iw, fw / ih)
                    ui.draw(in: CGRect(x: -iw * s / 2, y: -ih * s / 2, width: iw * s, height: ih * s))
                } else {
                    let s = max(fw / iw, fh / ih)
                    ui.draw(in: CGRect(x: x + fw / 2 - iw * s / 2, y: y + fh / 2 - ih * s / 2, width: iw * s, height: ih * s))
                }
                g.restoreGState()
                text("▸\(i + 1)   \(i + 1)A", am, x + 6, sy + sh - 14)
                if col == 0 { text("QAMERA \(film)", am, x + 120, y - 10) }
            }
            if marks { // kroužek kolem „nejlepšího“ a fajfka fixou
                let best = Int(rnd() * Double(frames.count)) % frames.count
                let bx = 60 + CGFloat(best % per) * (fw + 14) + fw / 2, by = 140 + CGFloat(best / per) * (sh + 18) + 45 + fh / 2
                UIColor(red: 0.863, green: 0.157, blue: 0.118, alpha: 0.85).setStroke()
                let e = UIBezierPath()
                e.addArc(withCenter: .zero, radius: 1, startAngle: 0.3, endAngle: .pi * 2 + 0.1, clockwise: true)
                e.apply(CGAffineTransform(scaleX: fw * 0.62, y: fh * 0.72).concatenating(CGAffineTransform(rotationAngle: -0.06)).concatenating(CGAffineTransform(translationX: bx, y: by)))
                e.lineWidth = 7; e.lineCapStyle = .round; e.stroke()
                let c = UIBezierPath()
                c.move(to: CGPoint(x: bx + fw * 0.48, y: by - fh * 0.74)); c.addLine(to: CGPoint(x: bx + fw * 0.55, y: by - fh * 0.64)); c.addLine(to: CGPoint(x: bx + fw * 0.7, y: by - fh * 0.9))
                c.lineWidth = 7; c.lineCapStyle = .round; c.lineJoinStyle = .round; c.stroke()
            }
        }
    }

    private static var n: Int64 = 0
    static func uid() -> Int64 { n += 1; return Int64(Date().timeIntervalSince1970 * 1000) * 10 + (n % 10) }

    /// uloží arch do galerie appky (záznam jako webový dbPut: kind arch, úpravy bez filmu a efektů)
    static func save(_ img: UIImage, title: String) -> [String: Any]? {
        guard let d = img.jpegData(compressionQuality: 0.92) else { return nil }
        let rid = uid(), id = String(rid)
        let bn = "\(id)-blob-\(String(rid, radix: 36))\(String(Int.random(in: 0..<1_000_000), radix: 36)).jpg"
        guard let sz = GalleryStore.putData(bn, d) else { return nil }
        var P = FilmParams.db.def
        for k in ["str", "grain", "hal", "bloom", "glow", "vig"] { P[k] = 0 }
        let rec: [String: Any] = ["id": NSNumber(value: rid), "kind": "arch", "tags": ["arch", title.lowercased()],
                                  "date": NSNumber(value: Int64(Date().timeIntervalSince1970 * 1000)), "P": P,
                                  "blob": ["__n": bn, "t": "image/jpeg", "n": sz],
                                  "depth": NSNull(), "hl": NSNull(), "raw": NSNull(), "clip": NSNull(), "csrc": NSNull(), "cframe": NSNull(),
                                  "dng": NSNull(), "dngx": NSNull(), "dirty": false]
        guard let body = try? JSONSerialization.data(withJSONObject: rec), GalleryStore.putRecord(id, data: body) else {
            if let u = GalleryStore.file(bn) { try? FileManager.default.removeItem(at: u) }
            return nil
        }
        return rec
    }

    static func json(_ o: Any) -> String {
        (try? JSONSerialization.data(withJSONObject: o)).map { String(decoding: $0, as: UTF8.self) } ?? "null"
    }
}

extension GalleryModel {
    /// role z QStore (jen skutečné role s id – ukázkové role webu se nezrcadlí)
    func loadRolls() {
        let arr = (QStore.shared.get("rolls") as? [[String: Any]]) ?? []
        rolls = arr.compactMap { (r: [String: Any]) -> Roll? in
            guard let id = Self.num(r["id"]) else { return nil }
            return Roll(id: Int(id), name: (r["name"] as? String) ?? "Role", meta: (r["meta"] as? String) ?? "", film: (r["film"] as? String) ?? "P400",
                        dev: (r["dev"] as? String) ?? "", glow: (r["glow"] as? [String]) ?? ["#e6493a", "#efa73b"])
        }
        let d = QStore.shared.get("dispo") as? [String: Any]
        dispoFilm = d.flatMap { ($0["rid"] == nil || $0["rid"] is NSNull) ? $0["film"] as? String : nil }
    }

    /// záznamy snímků jedné role (pole roll = id role)
    func rollRecords(_ id: Int) -> [[String: Any]] {
        guard let arr = (try? JSONSerialization.jsonObject(with: GalleryStore.list())) as? [[String: Any]] else { return [] }
        return arr.filter { (r: [String: Any]) -> Bool in
            if let v = Self.num(r["roll"]) { return Int(v) == id }
            return (r["roll"] as? String) == String(id)
        }
            .sorted { (Self.num($0["date"]) ?? 0) < (Self.num($1["date"]) ?? 0) }
    }

    /// políčko s filmem pro arch / vyvolání (600 px delší strana, ořez z úprav)
    func frameImage(_ it: GalItem, _ side: Int = 600) -> CGImage? { renderItem(it, side: side, full: true)?.cgImage }

    // MARK: arch
    func archToday() {
        let m = Calendar.current.startOfDay(for: Date())
        let list = items.filter { $0.date >= m && !$0.arch && $0.clip == nil }
        guard !list.isEmpty else { say("Dnes zatím žádné fotky"); return }
        makeArch(Array(list.prefix(36)), title: "DNEŠEK", film: list[0].film.isEmpty ? "NONE" : list[0].film, marks: true)
    }
    func startSelect() { selMode = "arch"; withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { sel = [] }; say("Ťukáním vyber fotky na arch") }
    func toggleSel(_ id: Int) {
        guard var s = sel else { return }
        if let i = s.firstIndex(of: id) { s.remove(at: i) } else if s.count < 36 || selMode == "bulk" { s.append(id) } else { say("Na arch se vejde 36 fotek"); return }
        UISelectionFeedbackGenerator().selectionChanged(); sel = s
    }
    func selGo() {
        guard let s = sel, !s.isEmpty else { return }
        let set = Set(s), list = items.filter { set.contains($0.id) }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { sel = nil }
        makeArch(list, title: "VÝBĚR", film: list[0].film.isEmpty ? "NONE" : list[0].film, marks: true)
    }

    func makeArch(_ list: [GalItem], title: String, film: String, marks: Bool) {
        guard !busy else { return }
        busy = true; say("Skládám arch…", 30)
        q.async { [weak self] in
            guard let self else { return }
            let t0 = Date()
            let frames = list.compactMap { self.frameImage($0) }
            let img = Arch.draw(frames, title: title, film: film, marks: marks)
            let rec = img.flatMap { Arch.save($0, title: title) }
            DispatchQueue.main.async {
                self.busy = false
                guard let img, let rec else { self.say("Arch se nepodařilo uložit"); Ladeni.log("arch: CHYBA uložení"); return }
                Ladeni.log("arch v appce: \(frames.count) políček, \(Int(img.size.width * img.scale))×\(Int(img.size.height * img.scale)), \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
                self.onWeb?("window.__qGalAdd && __qGalAdd(\(Arch.json(rec)))")
                withAnimation(.easeOut(duration: 0.25)) { self.load() }
                self.toast = nil
                withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { self.full = img }
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
        }
    }

    // MARK: jednorázovka
    func startDispo(film: String, from: String, to: String, dev: String) {
        func s(_ v: String) -> String { Arch.json(v) }
        onClose?("window.NGALO = false; natCam(); setTimeout(() => window.__qDispoStart && __qDispoStart(\(s(film)), \(s(from)), \(s(to)), \(s(dev))), 260)")
    }
    func endDispo() {
        onWeb?("window.__qDispoEnd && __qDispoEnd()")
        dispoFilm = nil
        for d in [0.6, 1.6] { DispatchQueue.main.asyncAfter(deadline: .now() + d) { [weak self] in withAnimation(.easeOut(duration: 0.25)) { self?.loadRolls() } } }
    }

    /// vyvolání role: snímky s filmem se postupně „vyvolají“, záznamy se přepíšou na fotky galerie, z nich arch bez značek
    func develop(_ ro: Roll, name: String) {
        guard !busy else { return }
        let recs = rollRecords(ro.id)
        guard !recs.isEmpty else { say("Role je prázdná"); return }
        busy = true
        let nm = name.trimmingCharacters(in: .whitespaces).isEmpty ? ro.name : String(name.prefix(28))
        let its = recs.compactMap { Self.item($0) }
        devState = DevState(name: nm, film: ro.film, frames: [], done: 0)
        q.async { [weak self] in
            guard let self else { return }
            let frames = its.compactMap { self.frameImage($0, 360) }.map { UIImage(cgImage: $0) }
            DispatchQueue.main.async {
                self.devState?.frames = frames
                for i in 0..<frames.count {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5 + Double(i) * 0.42) { [weak self] in
                        withAnimation(.easeOut(duration: 1.2)) { self?.devState?.done = i + 1 }
                        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                    }
                }
                let wait = 1.3 + Double(frames.count) * 0.42 + 1.4
                DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.finishDevelop(ro, nm, recs, its) }
            }
        }
    }
    private func finishDevelop(_ ro: Roll, _ nm: String, _ recs: [[String: Any]], _ its: [GalItem]) {
        var out: [[String: Any]] = []
        for r in recs {
            var n = r
            n["roll"] = NSNull(); n["kind"] = "dispo"
            let film = ((r["P"] as? [String: Any])?["film"] as? String) ?? ro.film
            n["tags"] = ["jednorázovka", nm.lowercased(), film]
            guard let idn = Self.num(r["id"]), let body = try? JSONSerialization.data(withJSONObject: n), GalleryStore.putRecord(String(Int64(idn)), data: body) else { continue }
            out.append(n)
        }
        Ladeni.log("vyvolání role \(ro.id) v appce: \(out.count)/\(recs.count) snímků")
        onWeb?("window.__qRollDone && __qRollDone(\(ro.id), \(Arch.json(out)))")
        var arr = (QStore.shared.get("rolls") as? [[String: Any]]) ?? []
        arr.removeAll { (x: [String: Any]) -> Bool in
            guard let v = Self.num(x["id"]) else { return false }
            return Int(v) == ro.id
        }
        QStore.shared.set("rolls", arr)
        loadRolls(); load()
        withAnimation(.easeOut(duration: 0.4)) { devState = nil }
        busy = false
        var done = Set<Int>()
        for x in out { if let v = Self.num(x["id"]) { done.insert(Int(v)) } }
        let list = its.filter { done.contains($0.id) }
        if !list.isEmpty { makeArch(list, title: nm.uppercased(), film: ro.film, marks: false) }
        else { say("Roli se nepodařilo vyvolat") }
    }
}

struct DevState {
    var name: String
    var film: String
    var frames: [UIImage]
    var done: Int
}

/// vyvolávání: snímky z hnědé mlhy do barev jeden po druhém (jako web .dev)
struct DevelopView: View {
    let st: DevState
    var body: some View {
        ZStack {
            Color.black.opacity(0.92).ignoresSafeArea()
            VStack(spacing: 14) {
                Text("VYVOLÁVÁM").font(QFont.pixel(16)).foregroundStyle(QC.amber)
                Text("\(st.name.uppercased()) · \(st.frames.count) SNÍMKŮ").font(QFont.mono(11)).foregroundStyle(QC.mute)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(Array(st.frames.enumerated()), id: \.offset) { i, im in
                        let on = i < st.done
                        Image(uiImage: im).resizable().aspectRatio(contentMode: .fill)
                            .frame(height: 92).clipped()
                            .saturation(on ? 1 : 0).brightness(on ? 0 : -0.25).blur(radius: on ? 0 : 6)
                            .overlay(Color(red: 0.36, green: 0.24, blue: 0.14).opacity(on ? 0 : 0.75))
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                }
                .padding(.horizontal, 22)
                if st.frames.isEmpty { ProgressView().tint(QC.amber).padding(.top, 20) }
            }
        }
    }
}

/// start jednorázovky: film, okno od–do a čas vyvolání (jako webový dispoPick)
struct DispoSheet: View {
    @ObservedObject var model: GalleryModel
    let close: () -> Void
    static let films = ["P400", "G200", "UM400", "P800", "SX400", "C200", "V3-500T", "KC64"]
    @State private var film = "P400"
    @State private var from = DispoSheet.time(6, 0)
    @State private var to = DispoSheet.time(23, 59)
    @State private var dev = DispoSheet.time(8, 0)
    static func time(_ h: Int, _ m: Int) -> Date { Calendar.current.date(bySettingHour: h, minute: m, second: 0, of: Date()) ?? Date() }
    static func hm(_ d: Date) -> String { let c = Calendar.current.dateComponents([.hour, .minute], from: d); return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0) }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("JEDNORÁZOVKA").font(QFont.pixel(13)).foregroundStyle(QC.fg)
            Text("Celý den fotíš s jedním filmem a fotky neuvidíš. Druhý den ráno se vyvolají a vznikne z nich arch.")
                .font(QFont.text(13)).foregroundStyle(QC.mute).fixedSize(horizontal: false, vertical: true)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(Self.films, id: \.self) { c in
                    let on = c == film, cols = model.films[c]?.colors ?? []
                    Button { film = c; UISelectionFeedbackGenerator().selectionChanged() } label: {
                        VStack(spacing: 6) {
                            HStack(spacing: 0) { ForEach(0..<min(3, cols.count), id: \.self) { i in cols[i].frame(width: 7, height: 22) } }
                                .clipShape(RoundedRectangle(cornerRadius: 3))
                            Text(c).font(QFont.pixel(9)).foregroundStyle(on ? QC.amber : QC.fg.opacity(0.85)).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity).frame(height: 58).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .qGlass(RoundedRectangle(cornerRadius: 12, style: .continuous), interactive: true)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(on ? QC.amber : .clear, lineWidth: 1.5))
                }
            }
            HStack(spacing: 8) {
                tpick("FOTKY OD", $from); tpick("DO", $to); tpick("VYVOLAT", $dev)
            }
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                model.startDispo(film: film, from: Self.hm(from), to: Self.hm(to), dev: Self.hm(dev)); close()
            } label: {
                Text("SPUSTIT JEDNORÁZOVKU").font(QFont.pixel(11)).foregroundStyle(.black)
                    .frame(maxWidth: .infinity).frame(height: 48).background(QC.amber, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(20)
        .preferredColorScheme(.dark)
    }
    private func tpick(_ t: String, _ b: Binding<Date>) -> some View {
        VStack(spacing: 4) {
            Text(t).font(QFont.pixel(8)).foregroundStyle(QC.mute)
            DatePicker("", selection: b, displayedComponents: .hourAndMinute).labelsHidden().environment(\.locale, Locale(identifier: "cs_CZ"))
        }
        .frame(maxWidth: .infinity)
    }
}
