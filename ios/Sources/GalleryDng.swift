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
        // DNG větší než fotka v galerii (48 Mpx) → export v rozlišení DNG po výřezu a ořezu (max 8192 px)
        var mx = 4096.0
        if let du = GalleryStore.file(dn), let ds = CGImageSourceCreateWithURL(du as CFURL, nil),
           let dp = CGImageSourceCopyPropertiesAtIndex(ds, 0, nil) as? [CFString: Any],
           let dw = (dp[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue, let dh = (dp[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue {
            let cw = Self.num(x["cw"]) ?? 1, ch = Self.num(x["ch"]) ?? 1, z = max(1, Self.num(crop["s"]) ?? 1)
            let long = max(dw, dh) * max(cw, ch) / z
            if long > 4400 { mx = min(8192, long.rounded()) }
        }
        var ow = (mx > 4096 ? (ar >= 1 ? mx : mx * ar) : min(W, 4096)).rounded(), oh = (ow / ar).rounded()
        if oh > mx { oh = mx; ow = (oh * ar).rounded() }
        guard var uni = FilmParams.uniforms(P, w: Int(ow), h: Int(oh)) else { return nil }
        uni["wide"] = (x["p3"] as? Bool) ?? false
        let m: [String: Any] = ["mode": "film", "file": dn, "x": x, "crop": crop, "max": Int(mx), "uni": uni, "id": it.id % 100000]
        if mx > 4096 { Ladeni.log("export z DNG ve velkém: \(Int(ow))×\(Int(oh))") }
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
        guard let bn = put(CaptureSave.blobField(px.p3), "jpg", main) else { return false }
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

/// prohlížeč klipu (místo systémového přehrávače): video bez ovládacích prvků, ťuknutí = pauza, stažení dolů = zavřít,
/// telefon na šířku = video a náhledy se otočí. UPRAVIT = záložky FILM (náhled prvního snímku klipu v každém filmu, po skupinách)
/// a ÚPRAVY (expozice, teplota, kontrast, sytost, grain, halation); velký náhled = první snímek s vybraným nastavením,
/// VYVOLAT = znovu z uloženého originálu
struct ClipViewer: View {
    @ObservedObject var model: GalleryModel
    let item: GalItem
    var pickAtStart = false
    let close: () -> Void
    @State private var player: AVQueuePlayer?
    @State private var looper: AVPlayerLooper?
    @State private var paused = false
    @State private var picking = false
    @State private var tab = 0                     // 0 film, 1 úpravy
    @State private var framing = false             // výběr snímku na fotku
    @State private var fk = 0
    @State private var fstate = 0
    @State private var dur = 0.0
    @State private var fps = 24.0
    @State private var seeker = Seeker()
    @State private var ferr: String?
    @State private var pick = ""
    @State private var adj: [String: Double] = [:]
    @State private var thumbs: [String: UIImage] = [:]
    @State private var big: UIImage?
    @State private var bigGen = 0
    @State private var drag: CGFloat = 0
    @State private var rot: Double = 0             // natočení telefonu (appka je jen na výšku)
    private static let qt = DispatchQueue(label: "qclipthumbs", qos: .utility)
    private static let qb = DispatchQueue(label: "qclipbig", qos: .userInitiated)
    private static let names = ["V2", "BAREVNÉ", "ČERNOBÍLÉ", "RECEPTY", "INFRA"]
    struct AdjP { let k: String; let l: String; let lo: Double; let hi: Double; let d: Double }
    private static let adjs = [AdjP(k: "exp", l: "Expozice", lo: -2, hi: 2, d: 0), AdjP(k: "temp", l: "Teplota", lo: -1, hi: 1, d: 0),
                               AdjP(k: "con", l: "Kontrast", lo: -1, hi: 1, d: 0), AdjP(k: "sat", l: "Saturace", lo: -1, hi: 1, d: 0),
                               AdjP(k: "grain", l: "Grain", lo: 0, hi: 1.5, d: 0.5), AdjP(k: "hal", l: "Halation", lo: 0, hi: 3, d: 1)]
    private var cur: String { (item.P["cf"] as? String) ?? item.film }
    private var cp: [String: Any] { (item.P["cp"] as? [String: Any]) ?? [:] }
    private func base(_ a: AdjP) -> Double { FilmParams.num(cp[a.k]) ?? a.d }
    private func val(_ a: AdjP) -> Double { adj[a.k] ?? base(a) }
    private var changed: Bool { pick != cur || Self.adjs.contains { abs(val($0) - base($0)) > 0.004 } }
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
    private var land: Bool { abs(rot) == 90 }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()
                media(geo.size)
                VStack(spacing: 0) {
                    HStack {
                        Button { player?.pause(); close() } label: { PixelIcon("x", px: 2, color: QC.fg).frame(width: 44, height: 44).contentShape(Circle()) }
                            .buttonStyle(.plain).qGlass(Circle(), interactive: true)
                        Spacer()
                        filmChip(picking ? pick : cur)
                    }
                    .padding(.horizontal, 16).padding(.top, 8)
                    Spacer()
                    if picking { editBar.transition(.move(edge: .bottom).combined(with: .opacity)) }
                    else if framing, let u = item.clip {
                        if let e = ferr { Text(e).font(QFont.text(13)).foregroundStyle(QC.fg).padding(.horizontal, 16).frame(minHeight: 38).qGlass(Capsule()).padding(.bottom, 8) }
                        FrameBar(url: u, dur: dur, fps: fps, k: $fk, cancel: endFrame, save: saveFrame, state: fstate).transition(.move(edge: .bottom).combined(with: .opacity))
                    } else { bottomBar }
                }
                .opacity(1 - Double(Swift.min(1, drag / 160)))
            }
        }
        .animation(.spring(response: 0.38, dampingFraction: 0.86), value: picking)
        .animation(.spring(response: 0.38, dampingFraction: 0.86), value: framing)
        .animation(.spring(response: 0.5, dampingFraction: 0.82), value: rot)
        .onChange(of: fk) { _, k in if framing { fstate = 0; ferr = nil; seeker.go(player, (Double(k) + 0.5) / fps) } }
        .onAppear {
            let p = AVQueuePlayer()
            if let u = item.clip { looper = AVPlayerLooper(player: p, templateItem: AVPlayerItem(url: u)) }
            player = p
            UIDevice.current.beginGeneratingDeviceOrientationNotifications()
            orient()
            if pickAtStart { startPick() } else if model.frameOnOpen { model.frameOnOpen = false; startFrame() } else { p.play() }
        }
        .onDisappear { player?.pause(); UIDevice.current.endGeneratingDeviceOrientationNotifications() }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in orient() }
    }
    private func orient() {
        switch UIDevice.current.orientation {
        case .landscapeLeft: rot = 90
        case .landscapeRight: rot = -90
        case .portrait: rot = 0
        default: break
        }
    }
    /// video / velký náhled; na šířku otočené a zvětšené přes celou plochu
    private func media(_ S: CGSize) -> some View {
        let bottom: CGFloat = picking ? (tab == 0 ? 236 : 330) : framing ? 222 : 0, top: CGFloat = picking || framing ? 64 : 0
        let W = S.width, H = Swift.max(100, S.height - top - bottom)
        return ZStack {
            PlayerLayerView(player: player).opacity(picking ? 0 : 1)
            if picking {
                if let b = big { Image(uiImage: b).resizable().aspectRatio(contentMode: .fit) }
                else { ProgressView().tint(QC.amber) }
            }
            if paused && !picking && !framing {
                Image(systemName: "play.fill").font(.system(size: 30)).foregroundStyle(QC.fg).frame(width: 76, height: 76).qGlass(Circle())
            }
        }
        .frame(width: land ? H : W, height: land ? W : H)
        .rotationEffect(.degrees(rot))
        .frame(width: W, height: H)
        .padding(.top, top).padding(.bottom, bottom)
        .offset(y: drag).scaleEffect(1 - Swift.min(0.18, drag / 1600))
        .contentShape(Rectangle())
        .onTapGesture { togglePlay() }
        .gesture(DragGesture(minimumDistance: 14)
            .onChanged { v in if !picking, !framing { drag = Swift.max(0, v.translation.height) } }
            .onEnded { v in
                if !picking, !framing, v.translation.height > 110 || v.predictedEndTranslation.height > 400 { player?.pause(); close() }
                else { withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { drag = 0 } }
            })
    }
    private func togglePlay() {
        guard !picking, !framing, let p = player else { return }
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
            if model.native, item.csrc { barBtn("sliders", "UPRAVIT") { startPick() } }
            if model.native, item.csrc { barBtn("camera", "FOTKA") { startFrame() } }
            barBtn("share", "EXPORT") { model.export(item) }
        }
        .padding(.bottom, 24)
    }
    /// výběr snímku začne tam, kde je video zastavené
    private func startFrame() {
        guard let u = item.clip else { return }
        let a = AVURLAsset(url: u), tr = a.tracks(withMediaType: .video).first
        dur = tr?.timeRange.duration.seconds ?? a.duration.seconds
        let r = Double(tr?.nominalFrameRate ?? 0); fps = r > 1 ? r : 24
        let t = player?.currentTime().seconds ?? 0
        player?.pause(); paused = true
        fk = Swift.min(Swift.max(0, Int((dur * fps).rounded(.down)) - 1), Swift.max(0, Int(((t.isFinite ? t : 0) * fps + 0.001).rounded(.down))))
        fstate = 0; ferr = nil; framing = true
        seeker.go(player, (Double(fk) + 0.5) / fps)
    }
    private func endFrame() {
        framing = false; ferr = nil
        paused = false; player?.play()
        model.load()
    }
    private func saveFrame() {
        guard fstate == 0 else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        fstate = 1; ferr = nil
        let id = item.id, k = fk, t = (Double(fk) + 0.5) / fps
        DispatchQueue.global(qos: .userInitiated).async {
            var err: String?
            do { try ClipFrame.photo(clip: id, at: t) } catch { err = error.localizedDescription; Ladeni.log("fotka z klipu CHYBA: \(error.localizedDescription)") }
            DispatchQueue.main.async {
                if let err { fstate = 0; ferr = "Fotka se neuložila: " + String(err.prefix(60)); return }
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                fstate = fk == k ? 2 : 0
            }
        }
    }
    private func barBtn(_ ic: String, _ t: String, _ go: @escaping () -> Void) -> some View {
        Button { UISelectionFeedbackGenerator().selectionChanged(); go() } label: {
            HStack(spacing: 8) { PixelIcon(ic, px: 2, color: QC.fg); Text(t).font(QFont.pixel(10)).foregroundStyle(QC.fg) }
                .padding(.horizontal, 14).frame(height: 46).contentShape(Capsule())
        }
        .buttonStyle(.plain).qGlass(Capsule(), interactive: true)
    }
    private var editBar: some View {
        VStack(spacing: 12) {
            HStack(spacing: 0) {
                ForEach(0..<2, id: \.self) { i in
                    Button { UISelectionFeedbackGenerator().selectionChanged(); tab = i } label: {
                        Text(["FILM", "ÚPRAVY"][i]).font(QFont.pixel(10)).foregroundStyle(tab == i ? Color.black : QC.fg.opacity(0.8))
                            .frame(width: 104, height: 34).background(Capsule().fill(tab == i ? QC.amber : Color.clear)).contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3).qGlass(Capsule())
            if tab == 0 { filmStrip } else { adjRows }
            HStack(spacing: 10) {
                Button { picking = false; big = nil; adj = [:]; player?.play(); paused = false } label: {
                    Text("ZRUŠIT").font(QFont.pixel(10)).foregroundStyle(QC.fg).padding(.horizontal, 22).frame(height: 44).contentShape(Capsule())
                }
                .buttonStyle(.plain).qGlass(Capsule(), interactive: true)
                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    var a: [String: Double] = [:]
                    for p in Self.adjs where abs(val(p) - base(p)) > 0.004 { a[p.k] = val(p) }
                    model.onClipFilm?(item.id, pick, a); player?.pause(); close()
                } label: {
                    Text(changed ? "VYVOLAT" : "BEZ ZMĚNY").font(QFont.pixel(10)).foregroundStyle(changed ? Color.black : QC.mute)
                        .padding(.horizontal, 26).frame(height: 44)
                        .background(Capsule().fill(changed ? QC.amber : Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain).disabled(!changed)
            }
        }
        .padding(.top, 14).padding(.bottom, 22)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.9)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
    }
    private var filmStrip: some View {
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
            .onAppear { sr.scrollTo(pick, anchor: .center) }
        }
    }
    private var adjRows: some View {
        VStack(spacing: 2) {
            ForEach(Self.adjs, id: \.k) { p in
                QRangeRow(label: p.l, value: val(p), min: p.lo, max: p.hi, def: p.d,
                          text: { v in p.k == "exp" ? String(format: "%+.1f", v).replacingOccurrences(of: ".", with: ",") : String(Int((v * 100).rounded())) },
                          set: { adj[p.k] = $0 }, end: { renderBig() })
            }
        }
        .padding(.horizontal, 20)
    }
    private func tile(_ f: String) -> some View {
        let on = f == pick
        return VStack(spacing: 5) {
            ZStack {
                Color.white.opacity(0.06)
                if let t = thumbs[f] { Image(uiImage: t).resizable().aspectRatio(contentMode: .fill).rotationEffect(.degrees(rot)) }
            }
            .frame(width: 62, height: 78).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(on ? QC.amber : Color.clear, lineWidth: 2))
            Text(f).font(QFont.pixel(8)).foregroundStyle(on ? QC.amber : QC.fg.opacity(0.75)).lineLimit(1).fixedSize()
        }
        .contentShape(Rectangle())
        .onTapGesture { choose(f) }
    }
    private func startPick() {
        player?.pause(); paused = true
        pick = cur; adj = [:]; tab = 0; picking = true; big = nil
        renderBig()
        let films = groups.flatMap { $0.1 }, it = item, m = model
        Self.qt.async {
            for f in films {
                let im = m.clipPreview(it, f, side: 200)
                DispatchQueue.main.async { thumbs[f] = im }
            }
        }
    }
    private func choose(_ f: String) {
        UISelectionFeedbackGenerator().selectionChanged()
        guard f != pick else { return }
        pick = f; renderBig()
    }
    /// velký náhled vlastní frontou (náhledy filmů ho nezdrží); starší výsledek se zahodí
    private func renderBig() {
        bigGen += 1
        let g = bigGen, it = item, m = model, f = pick, a = adj
        Self.qb.async {
            let im = m.clipPreview(it, f, side: 1000, adj: a)
            DispatchQueue.main.async { if g == bigGen { withAnimation(.easeOut(duration: 0.15)) { big = im } } }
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
