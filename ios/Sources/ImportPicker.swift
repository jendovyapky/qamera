import AVFoundation
import ImageIO
import PhotosUI
import UIKit
import UniformTypeIdentifiers

/* Import fotek v appce: systémový výběr (PHPicker, bez přístupu ke knihovně) místo <input type=file> ve WebKitu.
   Obrázek (HEIC, JPEG, PNG…) se zmenší na ≤ 4096 px přes ImageIO (bez dekódování celé fotky) a uloží jako JPEG,
   RAW / ProRAW se vyvolá v Core Image (RawDevelop, jako fotka z appky) → JPEG + mapa světel. Po jedné fotce, ať nedojde paměť.
   Hotové soubory leží v tmp/qcap a web si je stáhne přes /__cap/… (pak rawDone). Dřív webový obsah na velkých
   HEIC / 48 Mpx ProRAW padal na paměť. */
final class ImportPicker: NSObject, PHPickerViewControllerDelegate {
    var onStart: ((Int) -> Void)?
    var onItem: (([String: Any]) -> Void)?
    var onDone: ((Int, Int, String?) -> Void)?
    var onPhase: ((Int, String, Double) -> Void)?   // průběh jedné položky (index, text, 0–1) – jinak by import jedné RAW fotky stál na 0 %

    func present(from vc: UIViewController) {
        var c = PHPickerConfiguration()
        c.filter = .any(of: [.images, .videos])
        c.selectionLimit = 0
        c.preferredAssetRepresentationMode = .current // RAW a HEIC beze změny (ne převod na JPEG)
        let p = PHPickerViewController(configuration: c)
        p.delegate = self
        vc.present(p, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard !results.isEmpty else { onDone?(0, 0, nil); return }
        Ladeni.log("import: vybráno \(results.count)")
        onStart?(results.count)
        DispatchQueue.global(qos: .userInitiated).async { self.run(results) }
    }

    private func run(_ rs: [PHPickerResult]) {
        var ok = 0, bad = 0, last: String?
        for (i, r) in rs.enumerated() {
            let p = r.itemProvider, types = p.registeredTypeIdentifiers
            let rawT = types.first { UTType($0)?.conforms(to: .rawImage) == true }
            let movT = types.first { UTType($0)?.conforms(to: .movie) == true }
            let t = movT ?? rawT ?? types.first { UTType($0)?.conforms(to: .image) == true } ?? UTType.image.identifier
            let sem = DispatchSemaphore(value: 0)
            var item: [String: Any]?, err: String?
            let t0 = CACurrentMediaTime()
            let ph: (String, Double) -> Void = { [weak self] st, f in self?.onPhase?(i, st, f) }
            ph(movT != nil ? "Načítám video…" : "Načítám z Fotek…", 0.03)
            if movT != nil {
                // video: soubor platí jen v callbacku → zkopírovat, převod až potom (trvá)
                var copy: URL?
                p.loadFileRepresentation(forTypeIdentifier: t) { url, e in
                    defer { sem.signal() }
                    guard let url else { err = e?.localizedDescription ?? "video se nenačetlo"; return }
                    try? FileManager.default.createDirectory(at: RawCapture.dir, withIntermediateDirectories: true)
                    let c = RawCapture.dir.appendingPathComponent("imp-in-" + UUID().uuidString + "." + (url.pathExtension.isEmpty ? "mov" : url.pathExtension))
                    do { try FileManager.default.copyItem(at: url, to: c); copy = c } catch { err = error.localizedDescription }
                }
                if sem.wait(timeout: .now() + 300) == .timedOut { err = "video se nenačetlo (iCloud?)" }
                if let c = copy {
                    ph("Převádím video…", 0.3)
                    do { item = try Self.convertVideo(c) } catch { err = error.localizedDescription }
                    try? FileManager.default.removeItem(at: c)
                }
                if var it = item { it["i"] = i; ok += 1; Ladeni.log("import \(i + 1)/\(rs.count) video \(String(format: "%.1f", CACurrentMediaTime() - t0)) s \(it["dur"] ?? "")"); onItem?(it) }
                else { bad += 1; last = err; Ladeni.log("import \(i + 1)/\(rs.count) video CHYBA \(err ?? "?")") }
                continue
            }
            // soubor platí jen uvnitř callbacku → převod tady
            p.loadFileRepresentation(forTypeIdentifier: t) { url, e in
                defer { sem.signal() }
                guard let url else { err = e?.localizedDescription ?? "soubor se nenačetl"; return }
                autoreleasepool {
                    do { item = try Self.convert(url, raw: rawT != nil, phase: ph) } catch { err = error.localizedDescription }
                }
            }
            if sem.wait(timeout: .now() + 120) == .timedOut { err = "fotka se nenačetla (iCloud?)" }
            if var it = item {
                it["i"] = i
                ok += 1
                Ladeni.log("import \(i + 1)/\(rs.count) \(t) \(String(format: "%.1f", CACurrentMediaTime() - t0)) s")
                onItem?(it)
            } else {
                bad += 1; last = err
                Ladeni.log("import \(i + 1)/\(rs.count) \(t) CHYBA \(err ?? "?")")
            }
        }
        onDone?(ok, bad, last)
    }

    /* Video z Fotek → originál klipu (ClipStore) jako u natočeného klipu: H.264 1080p (Apple při tom HDR / Dolby Vision převede na SDR),
       nejvýš 60 s, zvuk zůstane. Film a efekty pak dá web stejně jako změna filmu u klipu (nové vyvolání z originálu). */
    static func convertVideo(_ inURL: URL) throws -> [String: Any] {
        let id = "imp-" + UUID().uuidString
        let asset = AVURLAsset(url: inURL)
        let dur = asset.duration.seconds
        guard dur.isFinite, dur > 0 else { throw QError(message: "video nejde otevřít") }
        guard let ex = AVAssetExportSession(asset: asset, presetName: AVAssetExportPreset1920x1080) else { throw QError(message: "video nejde převést") }
        let out = RawCapture.dir.appendingPathComponent(id + "-v.mov")
        ex.outputURL = out
        ex.outputFileType = .mov
        if dur > 60.5 { ex.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: 60, preferredTimescale: 600)) }
        let sem = DispatchSemaphore(value: 0)
        ex.exportAsynchronously { sem.signal() }
        sem.wait()
        guard ex.status == .completed else { try? FileManager.default.removeItem(at: out); throw QError(message: ex.error?.localizedDescription ?? "video se nepřevedlo") }
        var o: [String: Any] = ["video": true, "dur": min(dur, 60), "cut": dur > 60.5]
        if let d = asset.creationDate?.dateValue {
            let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy:MM:dd HH:mm:ss"; o["date"] = f.string(from: d)
        }
        // první snímek (natočený jako video) = náhled pro výběr filmu
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: out))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 1280, height: 1280)
        if let cg = try? gen.copyCGImage(at: .zero, actualTime: nil) {
            let sj = RawCapture.dir.appendingPathComponent(id + "-s.jpg")
            if let d = CGImageDestinationCreateWithURL(sj as CFURL, UTType.jpeg.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(d, cg, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
                if CGImageDestinationFinalize(d) { o["sjpg"] = "/__cap/" + id + "-s.jpg" }
            }
        }
        guard let kid = ClipStore.keep(out) else { throw QError(message: "video se neuložilo") }
        o["src"] = kid
        return o
    }

    static func convert(_ url: URL, raw: Bool, phase: (String, Double) -> Void = { _, _ in }) throws -> [String: Any] {
        try? FileManager.default.createDirectory(at: RawCapture.dir, withIntermediateDirectories: true)
        let id = "imp-" + UUID().uuidString
        var o: [String: Any] = [:]
        let src = CGImageSourceCreateWithURL(url as CFURL, nil)
        if let s = src, let pr = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
           let ex = pr[kCGImagePropertyExifDictionary] as? [CFString: Any], let d = ex[kCGImagePropertyExifDateTimeOriginal] as? String {
            o["date"] = d
        }
        let jpg = RawCapture.dir.appendingPathComponent(id + ".jpg")
        if raw {
            phase("Měřím jas…", 0.12)
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            // jas jako ve Fotkách (dřív strop +1 EV z kamery → import o 1–3 EV tmavší než originál ve Fotkách)
            let am = RawDevelop.appleMean(data)
            Ladeni.log("import RAW: jas podle Fotek \(am.map { String(format: "%.3f", $0) } ?? "nevyšel")")
            phase("Vyvolávám RAW…", 0.3)
            let out = try RawDevelop.develop(data, targetMean: am, denoise: false)
            phase("Ukládám…", 0.92)
            try out.jpg.write(to: jpg)
            if let hl = out.hl { try hl.write(to: RawCapture.dir.appendingPathComponent(id + "-hl.png")); o["hl"] = "/__cap/" + id + "-hl.png" }
            o["raw"] = "RAW"
        } else {
            guard let s = src else { throw QError(message: "obrázek nejde otevřít") }
            phase("Zmenšuji…", 0.4)
            let opt: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 4096, kCGImageSourceShouldCacheImmediately: true]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(s, 0, opt as CFDictionary) else { throw QError(message: "obrázek nejde přečíst") }
            guard let d = CGImageDestinationCreateWithURL(jpg as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { throw QError(message: "nejde zapsat") }
            CGImageDestinationAddImage(d, cg, [kCGImageDestinationLossyCompressionQuality: 0.93] as CFDictionary)
            guard CGImageDestinationFinalize(d) else { throw QError(message: "JPEG se nezapsal") }
        }
        o["jpg"] = "/__cap/" + id + ".jpg"
        return o
    }
}
