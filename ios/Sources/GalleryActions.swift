import SwiftUI
import Photos

/* Akce nativní galerie v appce bez webu (dřív jen ve webové verzi): kopírovat / vložit úpravy (QStore „clip“, jako web
   lookOf: všechno kromě ořezu a druhé fotky z Double), DNG do Fotek / smazat DNG, výběr víc fotek (export, vložit úpravy,
   smazat) a Úložiště (velikosti, zahodit staré originály klipů a DNG). Změny, které mažou soubory, jdou s VRÁTIT – zápis
   záznamu (GalleryStore pak smaže soubory, na které už záznam neodkazuje) až po 8 s. */
/// Část úprav, která patří k záběru, ne ke vzhledu: teplota bílé při focení (awb), dorovnání expozice kamery (expc = P.exp hned po vyfocení)
/// a značka skutečných světel (_hl). Kopírování úprav a recepty je vynechají, cílové fotce zůstanou její.
enum Look {
    static func take(_ P0: [String: Any]) -> [String: Any] {
        var P = P0
        if let c = FilmParams.num(P["expc"]) { P["exp"] = (((FilmParams.num(P["exp"]) ?? 0) - c) * 1e4).rounded() / 1e4 } // jen to, co přidal uživatel
        for k in ["awb", "expc", "_hl"] { P[k] = nil }
        return P
    }
    static func put(_ look: [String: Any], on old: [String: Any]) -> [String: Any] {
        var P = look
        for k in ["awb", "expc", "_hl"] { P[k] = old[k] }
        if let c = FilmParams.num(old["expc"]) { P["exp"] = (FilmParams.num(look["exp"]) ?? 0) + c }
        return P
    }
}

extension GalleryModel {
    var hasLook: Bool { QStore.shared.get("clip") is [String: Any] }

    func copyLook(_ it: GalItem) {
        var P = it.P
        P["crop"] = nil; P["dx"] = nil
        P = Look.take(P)
        QStore.shared.set("clip", P)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        objectWillChange.send()
        say("Úpravy zkopírované, vlož je do jiné fotky")
    }

    func paste(_ ids: [Int]) {
        guard let look = QStore.shared.get("clip") as? [String: Any] else { say("Nejdřív zkopíruj úpravy z jiné fotky"); return }
        var n = 0
        for id in ids {
            guard var r = NativeApp.rec(id), r["clip"] == nil || r["clip"] is NSNull, (r["kind"] as? String) != "arch" else { continue }
            let old = (r["P"] as? [String: Any]) ?? [:]
            var P = FilmParams.db.def
            for (k, v) in look { P[k] = v }
            P["crop"] = old["crop"]; P["dx"] = old["dx"]
            P = Look.put(P, on: old)
            r["P"] = P; r["dirty"] = true
            if NativeApp.putRec(id, r) { n += 1 }
        }
        if sel != nil { withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { sel = nil } }
        withAnimation(.easeOut(duration: 0.25)) { load() }
        UINotificationFeedbackGenerator().notificationOccurred(n > 0 ? .success : .warning)
        say(n == 0 ? "Úpravy nejdou vložit (klip / arch)" : n == 1 ? "Úpravy vložené" : "Úpravy vložené: \(n)")
        Ladeni.log("galerie: vložené úpravy do \(n) fotek")
    }

    func saveDng(_ u: URL, _ date: Date) {
        say("Ukládám DNG…", 20)
        Task { @MainActor in
            let ok = await Self.photosAdd(nil, file: u, video: false, date: date)
            self.say(ok == nil ? "Qamera nemá povolené ukládání do Fotek (Nastavení → Qamera)" : ok == true ? "DNG uložené do Fotek" : "DNG se nepovedlo uložit", 3)
        }
    }

    /// změna, která maže soubory: hned se projeví v galerii, zapíše se až po 8 s (do té doby VRÁTIT)
    func later(_ msg: String, _ commit: @escaping () -> Void) {
        let w = DispatchWorkItem {
            DispatchQueue.global(qos: .utility).async {
                commit()
                DispatchQueue.main.async { [weak self] in self?.load() }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: w)
        say(msg, 8)
        undoAct = { [weak self] in w.cancel(); withAnimation(.easeOut(duration: 0.25)) { self?.load() } }
    }

    func dropDng(_ ids: [Int]) {
        let set = Set(ids.filter { id in items.contains { $0.id == id && $0.dng != nil } })
        guard !set.isEmpty else { say("Žádné DNG"); return }
        for i in items.indices where set.contains(items[i].id) { items[i].dng = nil }
        later(set.count == 1 ? "DNG smazané, fotka zůstala" : "Smazáno DNG: \(set.count)") {
            for id in set {
                guard var r = NativeApp.rec(id) else { continue }
                r["dng"] = NSNull(); r["dngx"] = NSNull()
                r["tags"] = ((r["tags"] as? [String]) ?? []).filter { $0 != "dng" }
                NativeApp.putRec(id, r)
            }
            Ladeni.log("galerie: smazaná DNG \(set.count)")
        }
    }

    /// originály klipů (Documents/Klipy) pryč – klip zůstane, jen už nepůjde vyvolat znovu s jiným filmem
    func dropOriginals(_ map: [Int: String]) {
        guard !map.isEmpty else { return }
        later(map.count == 1 ? "Originál klipu zahozený" : "Zahozeno originálů: \(map.count)") {
            for (id, src) in map {
                ClipStore.remove(src)
                if var r = NativeApp.rec(id) { r["csrc"] = NSNull(); NativeApp.putRec(id, r) }
            }
            Ladeni.log("galerie: zahozené originály klipů \(map.count)")
        }
    }

    // MARK: výběr víc fotek

    func startBulk(_ first: Int?) {
        selMode = "bulk"
        withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { sel = first.map { [$0] } ?? [] }
        UISelectionFeedbackGenerator().selectionChanged()
    }
    func bulkDelete() {
        guard let s = sel, !s.isEmpty else { return }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { sel = nil }
        deleteMany(s)
    }
    func bulkExport() {
        guard let s = sel, !s.isEmpty, !exporting else { return }
        let list = s.compactMap { id in items.first { $0.id == id } }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { sel = nil }
        exporting = true
        Task { @MainActor in
            var ok = 0, bad = 0
            for (i, it) in list.enumerated() {
                self.say("Export \(i + 1) / \(list.count)…", 120)
                let r = await self.exportOne(it)
                if r == nil { break }
                if r == true { ok += 1 } else { bad += 1 }
            }
            self.exporting = false
            if ok + bad > 0 { self.say(bad == 0 ? "Uloženo do Fotek: \(ok)" : "Uloženo \(ok), nepovedlo se \(bad)", 3.5) }
            Ladeni.log("export víc fotek: \(ok) ok, \(bad) chyb")
        }
    }
}

/// Úložiště: co zabírá místo v appce a úklid (jako webové openStorage)
struct StorageView: View {
    @ObservedObject var model: GalleryModel
    @State private var info: Info?
    @State private var pendN = 0
    struct Info {
        var photos = 0, clips = 0, orig = 0, dng = 0, ladeni = 0, tmp = 0, free = 0
        var origOld: [Int: String] = [:], origOldN = 0
        var dngOld: [Int] = [], dngOldN = 0
        var dngAll: [Int] = []
        var origAll = 0
    }
    var body: some View { ScrollView(showsIndicators: false) { content } }
    private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("ÚLOŽIŠTĚ").font(QFont.pixel(12)).foregroundStyle(QC.fg).padding(.top, 22)
            PendRows(model: model) { pendN += 1; refresh(after: 0.3) }.id(pendN)
            if let i = info {
                VStack(spacing: 8) {
                    row("Fotky a mapy", i.photos)
                    row("Hotové klipy", i.clips)
                    row("Originály klipů", i.orig)
                    row("DNG", i.dng)
                    row("Ladění", i.ladeni)
                    if i.tmp > 0 { row("Dočasné", i.tmp) }
                    Divider().overlay(QC.line)
                    row("Volné místo v telefonu", i.free, mute: true)
                }
                VStack(spacing: 8) {
                    act("Zahodit originály klipů starších 14 dní", i.origOld.count, i.origOldN) { model.dropOriginals(i.origOld); refresh(after: 8.5) }
                    act("Smazat DNG starší 30 dní", i.dngOld.count, i.dngOldN) { model.dropDng(i.dngOld); refresh(after: 8.5) }
                    act("Smazat všechna DNG", i.dngAll.count, i.dng) { model.dropDng(i.dngAll); refresh(after: 8.5) }
                }.padding(.top, 6)
                Text("Originál klipu je potřeba jen ke změně filmu. DNG jde uložit do Fotek z nabídky fotky.")
                    .font(QFont.text(12)).foregroundStyle(QC.mute).fixedSize(horizontal: false, vertical: true)
            } else {
                ProgressView().tint(QC.amber).frame(maxWidth: .infinity).padding(.top, 30)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 22).padding(.bottom, 24)
        .onAppear { refresh(after: 0) }
    }
    static func sz(_ n: Int) -> String {
        n >= 1_000_000_000 ? String(format: "%.1f GB", Double(n) / 1e9).replacingOccurrences(of: ".", with: ",")
            : n >= 1_000_000 ? "\(Int((Double(n) / 1e6).rounded())) MB" : n > 0 ? "\(max(1, n / 1000)) kB" : "0 MB"
    }
    private func row(_ t: String, _ n: Int, mute: Bool = false) -> some View {
        HStack {
            Text(t).font(QFont.text(14)).foregroundStyle(mute ? QC.mute : QC.fg)
            Spacer()
            Text(Self.sz(n)).font(QFont.mono(13)).foregroundStyle(mute ? QC.mute : QC.fg.opacity(0.85))
        }
    }
    private func act(_ t: String, _ count: Int, _ bytes: Int, _ f: @escaping () -> Void) -> some View {
        Button { UIImpactFeedbackGenerator(style: .medium).impactOccurred(); f() } label: {
            HStack {
                Text(t).font(QFont.text(14)).foregroundStyle(count > 0 ? QC.fg : QC.mute).multilineTextAlignment(.leading)
                Spacer()
                Text(count > 0 ? "\(count) · \(Self.sz(bytes))" : "nic").font(QFont.mono(12)).foregroundStyle(count > 0 ? QC.amber : QC.mute)
            }
            .padding(.horizontal, 16).frame(minHeight: 46).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(count == 0)
        .qGlass(RoundedRectangle(cornerRadius: 14, style: .continuous), interactive: true)
    }
    private func refresh(after d: Double) {
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + d) {
            let u = GalleryStore.usage()
            let by = (u["by"] as? [String: Int]) ?? [:]
            let per = (u["per"] as? [String: [String: [Double]]]) ?? [:]
            let klipy = (u["klipy"] as? [[String: Any]]) ?? []
            var i = Info()
            i.clips = by["clip"] ?? 0; i.dng = by["dng"] ?? 0
            i.photos = by.filter { $0.key != "clip" && $0.key != "dng" && $0.key != "rec" }.values.reduce(0, +)
            i.ladeni = (u["ladeni"] as? Int) ?? 0; i.tmp = (u["tmp"] as? Int) ?? 0
            i.free = Int((u["free"] as? Int64) ?? Int64((u["free"] as? Int) ?? 0))
            var origT: [String: (Int, Double)] = [:]
            for k in klipy { if let id = k["id"] as? String { origT[id] = ((k["n"] as? Int) ?? 0, FilmParams.num(k["t"]) ?? 0) } }
            i.orig = origT.values.reduce(0) { $0 + $1.0 }
            let now = Date().timeIntervalSince1970 * 1000, day = 86_400_000.0
            let recs = ((try? JSONSerialization.jsonObject(with: GalleryStore.list())) as? [[String: Any]]) ?? []
            for r in recs {
                guard let idn = FilmParams.num(r["id"]) else { continue }
                let id = Int(idn)
                if let c = r["csrc"] as? String, let o = origT[c], now - o.1 > 14 * day { i.origOld[id] = c; i.origOldN += o.0 }
                if let p = per[String(id)]?["dng"], p.count >= 2 {
                    i.dngAll.append(id)
                    let t = FilmParams.num(r["date"]) ?? p[1]
                    if now - t > 30 * day { i.dngOld.append(id); i.dngOldN += Int(p[0]) }
                }
            }
            DispatchQueue.main.async { withAnimation(.easeOut(duration: 0.2)) { info = i } }
        }
    }
}
