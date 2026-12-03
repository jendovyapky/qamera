import SwiftUI
import ImageIO
import UniformTypeIdentifiers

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

/// výběr filmu u klipu → vyvolá se znovu z uloženého originálu
struct ClipFilmSheet: View {
    @ObservedObject var model: GalleryModel
    let item: GalItem
    private let cols = [GridItem(.adaptive(minimum: 92), spacing: 10)]
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("FILM KLIPU").font(QFont.pixel(11)).foregroundStyle(QC.fg)
                Spacer()
                Text("vyvolá se znovu z originálu").font(QFont.mono(10)).foregroundStyle(QC.mute)
            }
            ScrollView {
                LazyVGrid(columns: cols, spacing: 10) {
                    ForEach(model.filmOrder, id: \.self) { f in
                        let on = f == ((item.P["cf"] as? String) ?? item.film), c = model.films[f]?.colors ?? []
                        Button {
                            UISelectionFeedbackGenerator().selectionChanged()
                            model.clipFilmFor = nil
                            if !on { model.onClipFilm?(item.id, f) }
                        } label: {
                            HStack(spacing: 7) {
                                HStack(spacing: 0) { ForEach(0..<min(3, c.count), id: \.self) { i in c[i].frame(width: 5, height: 18) } }
                                    .clipShape(RoundedRectangle(cornerRadius: 2))
                                Text(f).font(QFont.pixel(10)).foregroundStyle(on ? QC.amber : QC.fg.opacity(0.85)).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10).frame(height: 40)
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(on ? QC.amber : .clear, lineWidth: 1.5))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .qGlass(RoundedRectangle(cornerRadius: 12, style: .continuous), interactive: true)
                    }
                }
            }
        }
        .padding(20)
    }
}
