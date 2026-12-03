import SwiftUI
import ImageIO
import UniformTypeIdentifiers
import AVFoundation

/* Nativní galerie bez webu: export fotky z uloženého DNG ve float (DngExport, mode "film"), pokusy A / B / C ze stejného DNG
   (DngExport, mode "src" + výřez hledáčku, zrcadlo, natočení a srovnání na hledáček jako při focení) a výběr filmu u klipu. */
extension GalleryModel {
    /// export z DNG ve float; nil = jde jen postaru (masky, hloubka, Fusion, chybí dngx…)
    @MainActor func dngExport(_ it: GalItem) async -> Data? {
        guard let r = NativeApp.rec(it.id), let x = r["dngx"] as? [String: Any],
              let dn = (r["dng"] as? [String: Any])?["__n"] as? String else { return nil }
        let P = it.P
        func used(_ k: String) -> Bool { if let d = P[k] as? [String: Any] { return !d.isEmpty }; return false }
        if used("mask") || used("mstroke") { return nil }
        if let m = (P["depth"] as? [String: Any])?["mode"] as? String, !m.isEmpty { return nil }
        if (Self.num(P["tf"]) ?? 0) > 0 { return nil }
        guard let src = CGImageSourceCreateWithURL(it.file as CFURL, nil),
              let pr = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let W = (pr[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let H = (pr[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue, W > 0, H > 0 else { return nil }
        let crop = (P["crop"] as? [String: Any]) ?? [:]
        let car = Self.num(crop["ar"]) ?? 0
        let ar = car > 0 ? car : W / H
        var ow = min(W, 4096).rounded(), oh = (ow / ar).rounded()
        if oh > 4096 { oh = 4096; ow = (oh * ar).rounded() }
        guard let uni = FilmParams.uniforms(P, w: Int(ow), h: Int(oh)) else { return nil }
        let m: [String: Any] = ["mode": "film", "file": dn, "x": x, "crop": crop, "max": 4096, "uni": uni, "id": it.id % 100000]
        let d: Data? = await withCheckedContinuation { (k: CheckedContinuation<Data?, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let f = try DngExport.run(m)
                    guard let j = f["jpg"] else { k.resume(returning: nil); return }
                    let u = RawCapture.dir.appendingPathComponent(j)
                    let data = try? Data(contentsOf: u)
                    try? FileManager.default.removeItem(at: u)
                    k.resume(returning: data)
                } catch {
                    Ladeni.log("export z DNG nešel (\(error.localizedDescription)) → z JPEGu")
                    k.resume(returning: nil)
                }
            }
        }
        return d
    }

    /// Pokus A / B / C z DNG: A = běžné vyvolání, B = čistý RAW filtr, C = čistý filtr bez EV a bez srovnání; všechny P400
    func dngAbc(_ it: GalItem) {
        guard let r = NativeApp.rec(it.id), let x = r["dngx"] as? [String: Any],
              let dn = (r["dng"] as? [String: Any])?["__n"] as? String else { say("Fotka nemá uložené DNG"); return }
        say("Vyvolávám pokusy A / B / C…", 40)
        let base = Int(Date().timeIntervalSince1970 * 1000) * 10
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var n = 0
            for (i, v) in [("A", false, false), ("B", true, false), ("C", true, true)].enumerated() {
                if Self.abcOne(r, x, dn, v.0, v.1, v.2, base + i + 1, i) { n += 1 }
            }
            Ladeni.log("DNG pokusy A / B / C z \(it.id): \(n) ze 3")
            DispatchQueue.main.async {
                self?.say(n == 3 ? "Pokusy A / B / C hotové (P400)" : "Pokusy: hotové \(n) ze 3", 3)
                self?.load()
            }
        }
    }

    private static func abcOne(_ r: [String: Any], _ x: [String: Any], _ dn: String, _ v: String, _ clean: Bool, _ noev: Bool, _ nid: Int, _ k: Int) -> Bool {
        let files: [String: String]
        do { files = try DngExport.run(["mode": "src", "file": dn, "x": x, "clean": clean, "noev": noev, "id": nid % 100000]) }
        catch { Ladeni.log("DNG pokus \(v): \(error.localizedDescription)"); return false }
        let dir = RawCapture.dir
        defer { for f in files.values { try? FileManager.default.removeItem(at: dir.appendingPathComponent(f)) } }
        guard let jf = files["jpg"], let cg = CaptureSave.load(dir.appendingPathComponent(jf)) else { return false }
        let cw = max(0.05, min(1, num(x["cw"]) ?? 1)), ch = max(0.05, min(1, num(x["ch"]) ?? 1))
        let mir = (x["mir"] as? Bool) ?? false
        let rot = ((Int(num(x["rot"]) ?? 0) % 360) + 360) % 360
        func rect(_ W: Int, _ H: Int) -> CGRect {
            let w = max(1, (Double(W) * cw).rounded()), h = max(1, (Double(H) * ch).rounded())
            return CGRect(x: ((Double(W) - w) / 2).rounded(.down), y: ((Double(H) - h) / 2).rounded(.down), width: w, height: h)
        }
        guard var px = CaptureSave.render(cg, crop: rect(cg.width, cg.height), mir: mir, rot: rot, gray: false) else { return false }
        if !noev {
            let g = ((x["gains"] as? [Any]) ?? []).compactMap { num($0) }.map { Float($0) }
            if g.count == 3 { CaptureSave.applyGains(&px, g) }
        }
        guard let main = CaptureSave.encode(&px, gray: false, type: UTType.jpeg, quality: 0.95) else { return false }
        let id = String(nid)
        var written: [String] = []
        func put(_ f: String, _ ext: String, _ d: Data) -> String? {
            let n = CaptureSave.name(id, f, ext)
            guard GalleryStore.putData(n, d) != nil else { return nil }
            written.append(n); return n
        }
        guard let bn = put("blob", "jpg", main) else { return false }
        var rec = r
        rec["id"] = NSNumber(value: nid)
        rec["blob"] = ["__n": bn, "t": "image/jpeg", "n": main.count] as [String: Any]
        rec["hl"] = NSNull(); rec["depth"] = NSNull(); rec["dng"] = NSNull(); rec["dngx"] = NSNull(); rec["dirty"] = true
        if let hf = files["hl"], let m = CaptureSave.load(dir.appendingPathComponent(hf)),
           var mp = CaptureSave.render(m, crop: rect(m.width, m.height), mir: mir, rot: rot, gray: true),
           let png = CaptureSave.encode(&mp, gray: true, type: UTType.png, quality: 1), let n = put("hl", "png", png) {
            rec["hl"] = ["__n": n, "t": "image/png", "n": png.count] as [String: Any]
        }
        // hloubka má stejný výřez jako originál → kopie pod novým jménem (při smazání originálu by zmizela)
        if let du = ref(r["depth"]), let d = try? Data(contentsOf: du), let n = put("depth", "png", d) {
            rec["depth"] = ["__n": n, "t": "image/png", "n": d.count] as [String: Any]
        }
        var tags = ((r["tags"] as? [String]) ?? []).filter { $0 != "dng" && !$0.hasPrefix("pokus") }
        tags += ["pokus", "pokus \(v)"]
        rec["tags"] = tags
        var P = (r["P"] as? [String: Any]) ?? [:]
        P["film"] = "P400"
        rec["P"] = P
        let d0 = num(r["date"]) ?? Date().timeIntervalSince1970 * 1000
        rec["date"] = NSNumber(value: Int64(d0) + Int64(k + 1))
        guard let jd = try? JSONSerialization.data(withJSONObject: rec), GalleryStore.putRecord(id, data: jd) else {
            GalleryStore.remove(id); return false
        }
        return true
    }
}

/// prohlížeč klipu (místo systémového přehrávače): video bez ovládacích prvků, ťuknutí = pauza, stažení dolů = zavřít;
/// FILM = řada filmů s náhledem prvního snímku klipu v každém filmu (po skupinách), velký náhled vybraného, VYVOLAT = znovu z originálu
struct ClipViewer: View {
    @ObservedObject var model: GalleryModel
    let item: GalItem
    var pickAtStart = false
    let close: () -> Void
    @State private var player: AVQueuePlayer?
    @State private var looper: AVPlayerLooper?
    @State private var paused = false
    @State private var picking = false
    @State private var pick = ""
    @State private var thumbs: [String: UIImage] = [:]
    @State private var big: UIImage?
    @State private var drag: CGFloat = 0
    private static let q = DispatchQueue(label: "qclipfilm", qos: .userInitiated)
    private var cur: String { (item.P["cf"] as? String) ?? item.film }
    private static let names = ["V2", "BAREVNÉ", "ČERNOBÍLÉ", "RECEPTY", "INFRA"]
    static func group(_ c: String) -> Int {
        let f = FilmParams.film(c) ?? [:]
        if f["rc"] != nil { return 3 }
        if f["ir"] != nil { return 4 }
        if f["bw"] != nil { return 2 }
        if (FilmParams.num(f["v2"]) ?? 0) != 0 { return 0 }
        return 1
    }
    private var groups: [(Int, [String])] {
        (0..<5).compactMap { g in
            let a = model.filmOrder.filter { Self.group($0) == g }
            return a.isEmpty ? nil : (g, a)
        }
    }
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            ZStack {
                PlayerLayerView(player: player).opacity(picking ? 0 : 1)
                if picking {
                    if let b = big { Image(uiImage: b).resizable().aspectRatio(contentMode: .fit).transition(.opacity) }
                    else { ProgressView().tint(QC.amber) }
                }
                if paused && !picking {
                    Image(systemName: "play.fill").font(.system(size: 30)).foregroundStyle(QC.fg).frame(width: 76, height: 76).qGlass(Circle())
                }
            }
            .padding(.top, picking ? 70 : 0).padding(.bottom, picking ? 230 : 0)
            .offset(y: drag).scaleEffect(1 - Swift.min(0.18, drag / 1600))
            .contentShape(Rectangle())
            .onTapGesture { togglePlay() }
            .gesture(DragGesture(minimumDistance: 14)
                .onChanged { v in if !picking { drag = Swift.max(0, v.translation.height) } }
                .onEnded { v in
                    if !picking, v.translation.height > 110 || v.predictedEndTranslation.height > 400 { player?.pause(); close() }
                    else { withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { drag = 0 } }
                })
            VStack(spacing: 0) {
                HStack {
                    Button { player?.pause(); close() } label: { PixelIcon("x", px: 2, color: QC.fg).frame(width: 44, height: 44).contentShape(Circle()) }
                        .buttonStyle(.plain).qGlass(Circle(), interactive: true)
                    Spacer()
                    filmChip(picking ? pick : cur)
                }
                .padding(.horizontal, 16).padding(.top, 8)
                Spacer()
                if picking { pickBar.transition(.move(edge: .bottom).combined(with: .opacity)) } else { bottomBar }
            }
            .opacity(1 - Double(Swift.min(1, drag / 160)))
        }
        .animation(.spring(response: 0.38, dampingFraction: 0.86), value: picking)
        .onAppear {
            let p = AVQueuePlayer()
            if let u = item.clip { looper = AVPlayerLooper(player: p, templateItem: AVPlayerItem(url: u)) }
            player = p
            if pickAtStart { startPick() } else { p.play() }
        }
        .onDisappear { player?.pause() }
    }
    private func togglePlay() {
        guard !picking, let p = player else { return }
        if paused { p.play() } else { p.pause() }
        paused.toggle()
    }
    private func filmChip(_ f: String) -> some View {
        let c = model.films[f]?.colors ?? []
        return HStack(spacing: 8) {
            HStack(spacing: 0) { ForEach(0..<Swift.min(3, c.count), id: \.self) { i in c[i].frame(width: 5, height: 18) } }
                .clipShape(RoundedRectangle(cornerRadius: 2))
            Text(f).font(QFont.pixel(11)).foregroundStyle(QC.fg)
        }
        .padding(.horizontal, 14).frame(height: 44).qGlass(Capsule())
    }
    private var bottomBar: some View {
        HStack(spacing: 10) {
            if model.native, item.csrc { barBtn("film", "FILM") { startPick() } }
            barBtn("share", "EXPORT") { model.export(item) }
        }
        .padding(.bottom, 24)
    }
    private func barBtn(_ ic: String, _ t: String, _ go: @escaping () -> Void) -> some View {
        Button { UISelectionFeedbackGenerator().selectionChanged(); go() } label: {
            HStack(spacing: 8) { PixelIcon(ic, px: 2, color: QC.fg); Text(t).font(QFont.pixel(10)).foregroundStyle(QC.fg) }
                .padding(.horizontal, 18).frame(height: 46).contentShape(Capsule())
        }
        .buttonStyle(.plain).qGlass(Capsule(), interactive: true)
    }
    private var pickBar: some View {
        VStack(spacing: 12) {
            ScrollViewReader { sr in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 18) {
                        ForEach(groups, id: \.0) { g in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(Self.names[g.0]).font(QFont.pixel(9)).foregroundStyle(QC.mute).padding(.leading, 2)
                                HStack(spacing: 8) { ForEach(g.1, id: \.self) { f in tile(f).id(f) } }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .onAppear { sr.scrollTo(cur, anchor: .center) }
            }
            HStack(spacing: 10) {
                Button { picking = false; big = nil; player?.play(); paused = false } label: {
                    Text("ZRUŠIT").font(QFont.pixel(10)).foregroundStyle(QC.fg).padding(.horizontal, 22).frame(height: 44).contentShape(Capsule())
                }
                .buttonStyle(.plain).qGlass(Capsule(), interactive: true)
                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    model.onClipFilm?(item.id, pick); player?.pause(); close()
                } label: {
                    Text(pick == cur ? "STEJNÝ FILM" : "VYVOLAT S \(pick)").font(QFont.pixel(10)).foregroundStyle(pick == cur ? QC.mute : Color.black)
                        .padding(.horizontal, 22).frame(height: 44)
                        .background(Capsule().fill(pick == cur ? Color.white.opacity(0.08) : QC.amber))
                }
                .buttonStyle(.plain).disabled(pick == cur)
            }
        }
        .padding(.top, 14).padding(.bottom, 22)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
    }
    private func tile(_ f: String) -> some View {
        let on = f == pick
        return Button { choose(f) } label: {
            VStack(spacing: 5) {
                ZStack {
                    Color.white.opacity(0.06)
                    if let t = thumbs[f] { Image(uiImage: t).resizable().aspectRatio(contentMode: .fill) }
                }
                .frame(width: 62, height: 78).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(on ? QC.amber : Color.clear, lineWidth: 2))
                Text(f).font(QFont.pixel(8)).foregroundStyle(on ? QC.amber : QC.fg.opacity(0.75)).lineLimit(1).fixedSize()
            }
        }
        .buttonStyle(.plain)
    }
    private func startPick() {
        player?.pause(); paused = true
        pick = cur; picking = true; big = nil
        renderBig(cur)
        let films = groups.flatMap { $0.1 }, it = item, m = model
        Self.q.async {
            for f in films {
                let im = m.clipPreview(it, f, side: 200)
                DispatchQueue.main.async { thumbs[f] = im }
            }
        }
    }
    private func choose(_ f: String) {
        guard f != pick else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        pick = f; renderBig(f)
    }
    private func renderBig(_ f: String) {
        let it = item, m = model
        Self.q.async {
            let im = m.clipPreview(it, f, side: 1000)
            DispatchQueue.main.async { if pick == f { withAnimation(.easeOut(duration: 0.18)) { big = im } } }
        }
    }
}

struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer?
    final class V: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var pl: AVPlayerLayer { layer as! AVPlayerLayer }
    }
    func makeUIView(context: Context) -> V { let v = V(); v.pl.videoGravity = .resizeAspect; v.backgroundColor = .clear; return v }
    func updateUIView(_ v: V, context: Context) { if v.pl.player !== player { v.pl.player = player } }
}
