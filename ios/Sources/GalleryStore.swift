import Foundation
import ImageIO
import UniformTypeIdentifiers

/* Galerie appky jako soubory v Library/Application Support/Galerie – v Souborech NENÍ vidět (nejde omylem smazat), zálohuje se se zařízením:
   <id>.json = záznam (úpravy, štítky, datum…, místo dat odkazy {__n: jméno souboru}), <id>-<pole>-<náhoda>.<přípona> = data
   (originál, mapa světel, hloubka, hotový klip, první snímek klipu). Web je nahrává přes LocalServer (/__st/…), hotový klip
   z vyvolání se jen přesune (adopt) – nic velkého neputuje přes most ani do paměti webu.
   Úklid: při zápisu záznamu se smažou soubory dané fotky, na které záznam neodkazuje (stará verze klipu po novém vyvolání …). */
enum GalleryStore {
    static let dir: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Galerie", isDirectory: true)

    /// jen bezpečná jména (bez lomítek a „..“)
    static func safe(_ s: String) -> String? {
        let ok = !s.isEmpty && s.count < 200 && !s.hasPrefix(".") && !s.contains("..")
            && s.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" || $0 == "." }
        return ok ? s : nil
    }
    static func file(_ name: String) -> URL? { safe(name).map { dir.appendingPathComponent($0) } }
    private static func ensureDir() { try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
    private static func size(_ u: URL) -> Int { ((try? FileManager.default.attributesOfItem(atPath: u.path))?[.size] as? NSNumber)?.intValue ?? 0 }

    /// všechny záznamy jako JSON pole
    static func list() -> Data {
        let fm = FileManager.default
        let names = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".json") }.sorted()
        var out = Data("[".utf8), first = true
        for n in names {
            guard let d = try? Data(contentsOf: dir.appendingPathComponent(n)), (try? JSONSerialization.jsonObject(with: d)) != nil else { continue }
            if !first { out.append(Data(",".utf8)) }
            out.append(d); first = false
        }
        out.append(Data("]".utf8))
        return out
    }

    /// zápis záznamu (tělo požadavku v dočasném souboru) + úklid souborů, na které už neodkazuje
    static func putRecord(_ id: String, body: URL) -> Bool {
        guard let d = try? Data(contentsOf: body) else { return false }
        return putRecord(id, data: d)
    }
    static func putRecord(_ id: String, data d: Data) -> Bool {
        guard let id = safe(id), (try? JSONSerialization.jsonObject(with: d)) is [String: Any] else { return false }
        ensureDir()
        let dst = dir.appendingPathComponent(id + ".json")
        do { try d.write(to: dst, options: .atomic) } catch { Ladeni.log("galerie: záznam \(id) se nezapsal: \(error.localizedDescription)"); return false }
        let text = String(decoding: d, as: UTF8.self)
        for n in ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []) where n.hasPrefix(id + "-") && !text.contains("\"" + n + "\"") {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(n))
        }
        return true
    }

    /// data (tělo požadavku) → soubor; vrací velikost
    static func putFile(_ name: String, body: URL, heic: Bool = false) -> Int? {
        guard let dst = file(name) else { return nil }
        ensureDir()
        try? FileManager.default.removeItem(at: dst)
        // originál fotky jako HEIC (zhruba poloviční velikost); když převod nejde, web dostane chybu a nahraje JPEG
        if heic {
            guard let src = CGImageSourceCreateWithURL(body as CFURL, nil), let d = CGImageDestinationCreateWithURL(dst as CFURL, UTType.heic.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImageFromSource(d, src, 0, [kCGImageDestinationLossyCompressionQuality: 0.86] as CFDictionary)
            guard CGImageDestinationFinalize(d) else { try? FileManager.default.removeItem(at: dst); Ladeni.log("galerie: HEIC \(name) se nepovedl"); return nil }
            return size(dst)
        }
        do { try FileManager.default.moveItem(at: body, to: dst) } catch { Ladeni.log("galerie: soubor \(name) se nezapsal: \(error.localizedDescription)"); return nil }
        return size(dst)
    }

    /// data z appky (nativní spoušť, CaptureSave) rovnou do souboru galerie; vrací velikost
    static func putData(_ name: String, _ d: Data) -> Int? {
        guard let dst = file(name) else { return nil }
        ensureDir()
        do { try d.write(to: dst, options: .atomic) } catch { Ladeni.log("galerie: soubor \(name) se nezapsal: \(error.localizedDescription)"); return nil }
        return d.count
    }

    /// čerstvý soubor z nativní spouště / vyvolání (tmp/qcap) se jen přesune do galerie
    static func adopt(from: String, to: String) -> Int? {
        guard let f = safe(from), let dst = file(to) else { return nil }
        let src = RawCapture.dir.appendingPathComponent(f)
        // opakovaný pokus po ztracené odpovědi: první přesun už proběhl (cíl má jedinečné jméno) → potvrdit výsledek
        guard FileManager.default.fileExists(atPath: src.path) else {
            if FileManager.default.fileExists(atPath: dst.path) { Ladeni.log("galerie: přesun \(f) už hotový (opakování)"); return size(dst) }
            return nil
        }
        ensureDir()
        try? FileManager.default.removeItem(at: dst)
        do { try FileManager.default.moveItem(at: src, to: dst) } catch { Ladeni.log("galerie: přesun \(f) se nepovedl: \(error.localizedDescription)"); return nil }
        return size(dst)
    }

    /// smaže záznam i všechna data fotky
    static func remove(_ id: String) {
        guard let id = safe(id) else { return }
        for n in ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []) where n == id + ".json" || n.hasPrefix(id + "-") {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(n))
        }
    }

    /// přehled místa: velikost podle druhu dat, originály klipů, DNG, ladění, volno v telefonu
    static func usage() -> [String: Any] {
        let fm = FileManager.default
        var by: [String: Int] = [:], per: [String: [String: [Double]]] = [:]
        for n in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] {
            let u = dir.appendingPathComponent(n), a = try? fm.attributesOfItem(atPath: u.path)
            let sz = (a?[.size] as? NSNumber)?.intValue ?? 0, mt = (a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            if n.hasSuffix(".json") { by["rec", default: 0] += sz; continue }
            let p = n.split(separator: "-"); let f = p.count > 1 ? String(p[1]) : "jine"
            by[f, default: 0] += sz
            if p.count > 1, f == "clip" || f == "dng" { per[String(p[0]), default: [:]][f] = [Double(sz), mt * 1000] }
        }
        let klipy: [[String: Any]] = ((try? fm.contentsOfDirectory(atPath: ClipStore.dir.path)) ?? []).compactMap { n in
            guard n.hasSuffix(".mov") else { return nil }
            let a = try? fm.attributesOfItem(atPath: ClipStore.dir.appendingPathComponent(n).path)
            return ["id": String(n.dropLast(4)), "n": (a?[.size] as? NSNumber)?.intValue ?? 0, "t": ((a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0) * 1000]
        }
        let dsz = { (d: URL) -> Int in ((try? fm.contentsOfDirectory(atPath: d.path)) ?? []).reduce(0) { $0 + size(d.appendingPathComponent($1)) } }
        let free = (try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? 0
        return ["by": by, "per": per, "klipy": klipy, "ladeni": dsz(Ladeni.dir), "tmp": dsz(RawCapture.dir), "free": free]
    }

    /// počet záznamů a velikost (deník, O appce)
    static func summary() -> (n: Int, bytes: Int) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return (names.filter { $0.hasSuffix(".json") }.count, names.reduce(0) { $0 + size(dir.appendingPathComponent($1)) })
    }
}
