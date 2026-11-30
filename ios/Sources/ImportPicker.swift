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

    func present(from vc: UIViewController) {
        var c = PHPickerConfiguration()
        c.filter = .images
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
            let t = rawT ?? types.first { UTType($0)?.conforms(to: .image) == true } ?? UTType.image.identifier
            let sem = DispatchSemaphore(value: 0)
            var item: [String: Any]?, err: String?
            let t0 = CACurrentMediaTime()
            // soubor platí jen uvnitř callbacku → převod tady
            p.loadFileRepresentation(forTypeIdentifier: t) { url, e in
                defer { sem.signal() }
                guard let url else { err = e?.localizedDescription ?? "soubor se nenačetl"; return }
                autoreleasepool {
                    do { item = try Self.convert(url, raw: rawT != nil) } catch { err = error.localizedDescription }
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

    static func convert(_ url: URL, raw: Bool) throws -> [String: Any] {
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
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            let out = try RawDevelop.develop(data, denoise: false)
            try out.jpg.write(to: jpg)
            if let hl = out.hl { try hl.write(to: RawCapture.dir.appendingPathComponent(id + "-hl.png")); o["hl"] = "/__cap/" + id + "-hl.png" }
            o["raw"] = "RAW"
        } else {
            guard let s = src else { throw QError(message: "obrázek nejde otevřít") }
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
