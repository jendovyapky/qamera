import Foundation
import AVFoundation
import SwiftUI

/* Nevyvolané záběry. K originálu klipu (ClipStore) se hned po natočení zapíše <id>.json s receptem; když appka spadne dřív,
   než se klip uloží do galerie, po startu se záběr najde (osiřelý = není v žádném záznamu galerie ani ve frontě) a vyvolá znovu.
   Nic se nemaže samo – originál může být jediná kopie. Co se nedaří vyvolat, ukáže Úložiště: znovu / do Fotek / smazat. */
enum ClipPend {
    struct Item: Identifiable { let src: String; let date: Date; let bytes: Int; let stuck: Bool; var id: String { src } }
    static let maxTries = 5
    private static var started = Date()
    static func mark() { started = Date() }

    private static func noteURL(_ src: String) -> URL { ClipStore.url(src).deletingPathExtension().appendingPathExtension("json") }

    /// recept k čerstvému originálu (np, save, rot, sec)
    static func note(_ src: String, _ m: [String: Any], log: Bool) {
        var e: [String: Any] = ["log": log]
        for k in ["sec", "rot", "np", "save"] { if let v = m[k] { e[k] = v } }
        guard JSONSerialization.isValidJSONObject(e), let d = try? JSONSerialization.data(withJSONObject: e) else { return }
        try? d.write(to: noteURL(src), options: .atomic)
    }
    static func readNote(_ src: String) -> [String: Any]? {
        guard let d = try? Data(contentsOf: noteURL(src)) else { return nil }
        return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
    }
    static func clear(_ src: String) { try? FileManager.default.removeItem(at: noteURL(src)) }

    /// originály z minulých spuštění, které nezná galerie ani fronta; když některý záznam nejde přečíst, radši nic
    static func orphans(queued: Set<String>) -> [String] {
        let fm = FileManager.default
        let files = ((try? fm.contentsOfDirectory(at: ClipStore.dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []).filter { $0.pathExtension == "mov" }
        guard !files.isEmpty else { return [] }
        var known = queued
        if fm.fileExists(atPath: GalleryStore.dir.path) {
            guard let names = try? fm.contentsOfDirectory(atPath: GalleryStore.dir.path) else { return [] }
            for n in names where n.hasSuffix(".json") {
                guard let d = try? Data(contentsOf: GalleryStore.dir.appendingPathComponent(n)), let r = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else {
                    Ladeni.log("nevyvolané záběry: záznam \(n) nejde přečíst, hledání přeskočeno"); return []
                }
                if let c = r["csrc"] as? String { known.insert(c) }
            }
        }
        let out = files.filter { u in
            let id = u.deletingPathExtension().lastPathComponent
            guard !known.contains(id), let t = try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { return false }
            return t < started
        }.map { $0.deletingPathExtension().lastPathComponent }
        Ladeni.log("klipy: \(files.count) originálů, bez klipu v galerii \(out.count)")
        return out
    }

    /// originál bez receptu: Apple Log pozná značka ve videu, jinak HEVC = natočeno appkou v logu (import je H.264)
    static func isLog(_ src: String) -> Bool {
        guard let t = AVURLAsset(url: ClipStore.url(src)).tracks(withMediaType: .video).first, let f = t.formatDescriptions.first else { return true }
        let fd = f as! CMFormatDescription
        if let x = CMFormatDescriptionGetExtensions(fd) as? [String: Any], String(describing: x).contains("AppleLog") { return true }
        return CMFormatDescriptionGetMediaSubType(fd) == kCMVideoCodecType_HEVC
    }

    static func items(_ queue: [[String: Any]]) -> [Item] {
        queue.compactMap { e in
            guard let s = e["src"] as? String, let a = try? FileManager.default.attributesOfItem(atPath: ClipStore.url(s).path) else { return nil }
            return Item(src: s, date: (a[.creationDate] as? Date) ?? (a[.modificationDate] as? Date) ?? Date(), bytes: (a[.size] as? NSNumber)?.intValue ?? 0,
                        stuck: Int(FilmParams.num(e["n"]) ?? 0) >= maxTries)
        }
    }
}

/// řádky v Úložišti: záběr + co s ním
struct PendRows: View {
    @ObservedObject var model: GalleryModel
    let changed: () -> Void
    @State private var ask: ClipPend.Item?
    private static let f: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "cs_CZ"); f.dateFormat = "d. M. HH:mm"; return f }()
    var body: some View {
        let items = model.pendList?() ?? []
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("NEVYVOLANÉ ZÁBĚRY").font(QFont.pixel(10)).foregroundStyle(QC.amber)
                ForEach(items) { it in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Klip \(Self.f.string(from: it.date))").font(QFont.text(14)).foregroundStyle(QC.fg)
                            Spacer()
                            Text(it.stuck ? StorageView.sz(it.bytes) : "čeká · " + StorageView.sz(it.bytes)).font(QFont.mono(12)).foregroundStyle(QC.mute)
                        }
                        HStack(spacing: 8) {
                            btn("VYVOLAT", QC.fg) { model.onPend?(it.src, "dev"); changed() }
                            btn("DO FOTEK", QC.fg) { model.onPend?(it.src, "save") }
                            btn("SMAZAT", Color(hex: "#ff6b5e")) { ask = it }
                        }
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.06)))
                }
                Text("Natočeno, ale klip v galerii z toho není. Do Fotek se uloží původní záběr bez filmu.")
                    .font(QFont.text(12)).foregroundStyle(QC.mute).fixedSize(horizontal: false, vertical: true)
            }
            .alert("Smazat záběr?", isPresented: Binding(get: { ask != nil }, set: { if !$0 { ask = nil } }), presenting: ask) { it in
                Button("Smazat", role: .destructive) { model.onPend?(it.src, "del"); changed() }
                Button("Zrušit", role: .cancel) {}
            } message: { _ in Text("Je to jediná kopie, nepůjde vrátit.") }
        }
    }
    private func btn(_ t: String, _ c: Color, _ go: @escaping () -> Void) -> some View {
        Button { UIImpactFeedbackGenerator(style: .light).impactOccurred(); go() } label: {
            Text(t).font(QFont.pixel(9)).foregroundStyle(c).frame(maxWidth: .infinity).frame(height: 38).contentShape(Capsule())
        }
        .buttonStyle(.plain).background(Capsule().fill(Color.white.opacity(0.08)))
    }
}
