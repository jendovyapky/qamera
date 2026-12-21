import SwiftUI
import AVFoundation
import CoreImage

/* Fotka z klipu: snímek se bere z originálu (Apple Log, 10 bitů), ne z hotového videa, a vyvolá se stejně jako fotka z logu
   (RawDevelop: světlo ve float, mapa světel) → normální upravitelná fotka v galerii s filmem a úpravami klipu.
   Rozlišení = rozlišení klipu (1080p ≈ 2 Mpx, 4K ≈ 8 Mpx). */
enum ClipFrame {
    /// snímek, který je v čase t (od začátku klipu) vidět: poslední s časem ≤ t
    static func grab(_ url: URL, at t: Double) throws -> (img: CIImage, turn: Int, pts: Double) {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .video).first else { throw QError(message: "originál klipu nejde přečíst") }
        let r0 = track.timeRange.start.seconds, r1 = track.timeRange.end.seconds
        let target = min(max(r0 + t, r0), r1)
        let from = max(r0, target - 0.5)
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 90000), end: CMTime(seconds: min(r1, target + 0.5), preferredTimescale: 90000))
        let ro = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange])
        reader.add(ro)
        guard reader.startReading() else { throw reader.error ?? QError(message: "originál klipu nejde přečíst") }
        var best: CVPixelBuffer?, bt = 0.0
        while let sb = ro.copyNextSampleBuffer() {
            guard let pb = CMSampleBufferGetImageBuffer(sb) else { continue }
            let p = CMSampleBufferGetPresentationTimeStamp(sb).seconds
            if best != nil, p > target + 0.002 { break }
            best = pb; bt = p
        }
        reader.cancelReading()
        guard let pb = best else { throw QError(message: "snímek se nenašel") }
        let size = track.naturalSize, m = track.preferredTransform
        let img = CIImage(cvPixelBuffer: pb, options: [.colorSpace: NSNull()]).cropped(to: CGRect(origin: .zero, size: size))
        return (img, Int((atan2(Double(m.b), Double(m.a)) * 180 / .pi).rounded()), bt - r0)
    }

    static func photo(clip id: Int, at t: Double) throws {
        let t0 = Date()
        guard let r = NativeApp.rec(id), let src = r["csrc"] as? String, let N = r["P"] as? [String: Any] else { throw QError(message: "klip nemá uložený originál") }
        guard FileManager.default.fileExists(atPath: ClipStore.url(src).path) else { throw QError(message: "originál klipu už v telefonu není") }
        let imp = ((r["tags"] as? [String]) ?? []).contains("import")
        let log = (N["clog"] as? Bool) ?? !imp
        let g = try grab(ClipStore.url(src), at: t)
        let o = log ? try RawDevelop.develop(image: g.img, fixedEV: 0, logInput: true)
                    : try RawDevelop.develop(image: g.img.applyingFilter("CISRGBToneCurveToLinear"), fixedEV: 0)
        let fid = UUID().uuidString
        try? FileManager.default.createDirectory(at: RawCapture.dir, withIntermediateDirectories: true)
        var res = RawCapture.Result(label: log ? "LOG" : "VIDEO", lensZoom: 1, ev: o.ev)
        defer { for f in res.files.values { try? FileManager.default.removeItem(at: RawCapture.dir.appendingPathComponent(f)) } }
        try o.jpg.write(to: RawCapture.dir.appendingPathComponent(fid + ".jpg")); res.files["jpg"] = fid + ".jpg"
        if let hl = o.hl { try hl.write(to: RawCapture.dir.appendingPathComponent(fid + "-hl.png")); res.files["hl"] = fid + "-hl.png" }
        // vzhled klipu: recept + film; ořez a Double klip nemá
        var P = FilmParams.db.def
        for (k, v) in (N["cp"] as? [String: Any]) ?? [:] { P[k] = v }
        P["film"] = (N["cf"] as? String) ?? "NONE"
        P["crop"] = nil; P["dx"] = nil; P["apl"] = nil
        if !log { P["apl"] = 0.5 }   // video z iPhonu je už zpracované Applem – stejný převod jako u klipu
        let date = Int64(FilmParams.num(r["date"]) ?? t0.timeIntervalSince1970 * 1000) + Int64(max(0, t) * 1000) + 1   // v galerii vedle klipu
        let rid = Int64(t0.timeIntervalSince1970 * 1000) * 10 + Int64.random(in: 0..<10)
        let sv: [String: Any] = ["rid": NSNumber(value: rid), "ar": Double(g.img.extent.width / max(1, g.img.extent.height)), "vz": 1.0, "va": 0, "mir": false,
                                 "rot": g.turn + Int(FilmParams.num(N["crot"]) ?? 0), "P": P, "kind": "live", "tags": ["z klipu"], "heic": false, "date": NSNumber(value: date)]
        let s = try CaptureSave.save(res, sv, ref: nil, zoom: 1, ultra: false, still: true)
        NativeApp.dropPv(s.pv)
        Ladeni.log("fotka z klipu \(id): čas \(String(format: "%.3f", t)) → snímek \(String(format: "%.3f", g.pts)) s, \(Int(g.img.extent.width))x\(Int(g.img.extent.height)) \(log ? "log" : "video") · \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
    }
}

/// výběr snímku: pruh s náhledy (tah = posun), krok po snímku
struct FrameBar: View {
    let url: URL
    let dur: Double
    let fps: Double
    @Binding var k: Int
    let cancel: () -> Void
    let save: () -> Void
    let state: Int                    // 0 nic, 1 ukládá, 2 uloženo
    @State private var strip: [UIImage] = []
    private var last: Int { max(0, Int((dur * fps).rounded(.down)) - 1) }
    private func step(_ d: Int) {
        let n = min(last, max(0, k + d))
        if n != k { k = n; UISelectionFeedbackGenerator().selectionChanged() }
    }
    private var label: String {
        let t = Double(k) / max(1, fps)
        return String(format: "%d:%02d", Int(t) / 60, Int(t) % 60) + " · " + String(k % max(1, Int(fps.rounded())) + 1)
    }
    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                stepBtn("chevron.left", -1)
                Text(label).font(QFont.mono(14)).foregroundStyle(QC.fg).frame(minWidth: 110)
                stepBtn("chevron.right", 1)
            }
            GeometryReader { g in
                let W = g.size.width, x = last > 0 ? CGFloat(k) / CGFloat(last) * (W - 4) : 0
                ZStack(alignment: .leading) {
                    HStack(spacing: 0) {
                        ForEach(strip.indices, id: \.self) { i in
                            Image(uiImage: strip[i]).resizable().aspectRatio(contentMode: .fill).frame(width: W / CGFloat(max(1, strip.count)), height: 52).clipped()
                        }
                    }
                    .frame(width: W, height: 52, alignment: .leading).background(Color.white.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous)).opacity(0.75)
                    RoundedRectangle(cornerRadius: 2).fill(QC.amber).frame(width: 4, height: 62).offset(x: x)
                }
                .frame(height: 62)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    let n = min(last, max(0, Int((v.location.x / max(1, W) * CGFloat(last)).rounded())))
                    if n != k { k = n }
                })
            }
            .frame(height: 62).padding(.horizontal, 20)
            HStack(spacing: 10) {
                Button(action: cancel) {
                    Text(state == 2 ? "HOTOVO" : "ZRUŠIT").font(QFont.pixel(10)).foregroundStyle(QC.fg).padding(.horizontal, 22).frame(height: 44).contentShape(Capsule())
                }
                .buttonStyle(.plain).qGlass(Capsule(), interactive: true)
                Button(action: save) {
                    Text(["ULOŽIT FOTKU", "UKLÁDÁM", "ULOŽENO"][state]).font(QFont.pixel(10)).foregroundStyle(state == 1 ? QC.mute : Color.black)
                        .frame(width: 160, height: 44).background(Capsule().fill(state == 1 ? Color.white.opacity(0.08) : QC.amber)).contentShape(Capsule())
                }
                .buttonStyle(.plain).disabled(state != 0)
            }
        }
        .padding(.top, 14).padding(.bottom, 22)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.9)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        .onAppear(perform: load)
    }
    private func stepBtn(_ s: String, _ d: Int) -> some View {
        Button { step(d) } label: { Image(systemName: s).font(.system(size: 15, weight: .semibold)).foregroundStyle(QC.fg).frame(width: 44, height: 44).contentShape(Circle()) }
            .buttonStyle(.plain).qGlass(Circle(), interactive: true)
    }
    private func load() {
        guard strip.isEmpty else { return }
        let u = url, d = dur
        DispatchQueue.global(qos: .userInitiated).async {
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: u))
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 160, height: 160)
            let tol = CMTime(seconds: d / 30, preferredTimescale: 600)   // jinak se vrací jen klíčové snímky a náhledy se opakují
            gen.requestedTimeToleranceBefore = tol; gen.requestedTimeToleranceAfter = tol
            var out: [UIImage] = []
            for i in 0..<9 {
                if let c = try? gen.copyCGImage(at: CMTime(seconds: d * (Double(i) + 0.5) / 9, preferredTimescale: 600), actualTime: nil) { out.append(UIImage(cgImage: c)) }
            }
            DispatchQueue.main.async { strip = out }
        }
    }
}

/// přesné převíjení bez hromadění: další skok až po doběhnutí předchozího
final class Seeker {
    private var busy = false, want: Double?
    func go(_ p: AVPlayer?, _ t: Double) {
        want = t
        guard !busy, let p, let w = want else { return }
        want = nil; busy = true
        p.seek(to: CMTime(seconds: w, preferredTimescale: 90000), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                if let n = self.want { self.go(p, n) }
            }
        }
    }
}
