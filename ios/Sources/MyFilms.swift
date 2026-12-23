import SwiftUI
import PhotosUI
import CoreImage

/* Recepty a Moje filmy v appce bez webu (dřív jen ve webové verzi).
   Recept = uložený vzhled (QStore „recipes“ = [{name, P}], jako web recipeOf: bez ořezu, Double, rámu, přenosu barev
   a bez věcí vázaných na konkrétní fotku – masek, tahů štětce, hloubky). V editoru: použít na fotku / uložit / smazat,
   ve foťáku: fotit s receptem (QStore „nc.recipe“, ruční změna filmu ho vypne – jako web S.camRecipe).
   Moje filmy = všechny filmy na ukázkové fotce (nejnovější z galerie nebo vlastní z Fotek), srdíčko = oblíbený,
   oko = skrýt z výběru, podržení = bez filmu; vlastní filmy (Uložit jako film / Film scan) přejmenovat a smazat. */
enum Recipes {
    static var all: [[String: Any]] { (QStore.shared.get("recipes") as? [[String: Any]]) ?? [] }
    static func of(_ P: [String: Any]) -> [String: Any] {
        var r = P
        for k in ["crop", "dx", "tr", "frame", "mask", "mstroke", "depth"] { r[k] = nil }
        return Look.take(r)
    }
    static func save(_ name: String, _ P: [String: Any]) {
        var a = all
        a.insert(["name": name, "P": of(P)], at: 0)
        QStore.shared.set("recipes", a)
    }
    static func delete(_ i: Int) { var a = all; guard i >= 0, i < a.count else { return }; a.remove(at: i); QStore.shared.set("recipes", a) }
    static func sub(_ P: [String: Any]) -> String {
        let f = (P["film"] as? String) ?? "NONE"
        let g = Int(((FilmParams.num(P["grain"]) ?? 0.5) * 100).rounded())
        return "\(f == "NONE" ? "bez filmu" : f) · grain \(g)"
    }
    /// recept na fotku: výchozí úpravy + recept, vlastní ořez / Double / masky / hloubka fotky zůstanou
    static func applied(_ r: [String: Any], to P: [String: Any]) -> [String: Any] {
        var n = FilmParams.db.def
        for (k, v) in r { n[k] = v }
        for k in ["crop", "dx", "mask", "mstroke", "depth"] { n[k] = P[k] }
        return Look.put(n, on: P)
    }
}

/// seznam receptů: editor (použít na fotku, uložit aktuální) / foťák (fotit s receptem, bez receptu)
struct RecipeSheet: View {
    let camera: Bool
    var active: String? = nil
    var current: (() -> [String: Any])? = nil
    let apply: ([String: Any]?, String) -> Void
    @State private var list: [[String: Any]] = Recipes.all
    @State private var name = ""
    @FocusState private var typing: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                PixelIcon("recipe", px: 2, color: QC.amber).qGlow(true, 5)
                Text("RECEPTY").font(QFont.pixel(13)).foregroundStyle(QC.fg)
                Spacer()
            }.padding(.top, 22)
            ScrollView {
                VStack(spacing: 8) {
                    if camera {
                        row(name: "Bez receptu", sub: "jen film a tvoje nastavení", on: active == nil, del: nil) { apply(nil, "") }
                    }
                    ForEach(Array(list.enumerated()), id: \.offset) { i, r in
                        let n = (r["name"] as? String) ?? "Recept", P = (r["P"] as? [String: Any]) ?? [:]
                        row(name: n, sub: Recipes.sub(P), on: camera && active == n, del: { Recipes.delete(i); withAnimation { list = Recipes.all } }) { apply(P, n) }
                    }
                    if list.isEmpty {
                        Text(camera ? "Zatím žádný recept. Ulož si vzhled fotky v editoru (Filmy → Recepty)." : "Zatím žádný recept. Ulož si aktuální vzhled a použij ho na další fotky nebo rovnou ve foťáku.")
                            .font(QFont.text(13)).foregroundStyle(QC.mute).fixedSize(horizontal: false, vertical: true).padding(.vertical, 6)
                    }
                }
            }
            .scrollIndicators(.hidden)
            if let current {
                HStack(spacing: 8) {
                    TextField("Název receptu", text: $name).focused($typing)
                        .font(QFont.text(15)).foregroundStyle(QC.fg).padding(.horizontal, 14).frame(height: 44)
                        .qGlass(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .onChange(of: name) { _, v in if v.count > 24 { name = String(v.prefix(24)) } }
                    Button {
                        let n = name.trimmingCharacters(in: .whitespaces)
                        Recipes.save(n.isEmpty ? "Recept \(list.count + 1)" : n, current())
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        name = ""; typing = false
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { list = Recipes.all }
                    } label: {
                        Text("ULOŽIT").font(QFont.pixel(10)).foregroundStyle(.black).padding(.horizontal, 18).frame(height: 44).background(QC.amber, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }.buttonStyle(.plain)
                }.padding(.bottom, 10)
            }
        }
        .padding(.horizontal, 20)
        .preferredColorScheme(.dark)
    }
    private func row(name: String, sub: String, on: Bool, del: (() -> Void)?, tap: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Button { UISelectionFeedbackGenerator().selectionChanged(); tap() } label: {
                HStack(spacing: 12) {
                    PixelIcon("recipe", px: 2, color: on ? QC.amber : QC.fg.opacity(0.6))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).font(QFont.text(15, .medium)).foregroundStyle(on ? QC.amber : QC.fg).lineLimit(1)
                        Text(sub).font(QFont.mono(11)).foregroundStyle(QC.mute).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 14).frame(height: 54).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if let del {
                Button { UIImpactFeedbackGenerator(style: .light).impactOccurred(); del() } label: {
                    PixelIcon("trash", px: 2, color: QC.mute).frame(width: 46, height: 54).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
        .qGlass(RoundedRectangle(cornerRadius: 14, style: .continuous), interactive: true)
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(on ? QC.amber : .clear, lineWidth: 1.5))
    }
}

// MARK: Moje filmy

struct MyFilm: Identifiable { let id: String; let sub: String; let colors: [Color]; let v2: Bool; let own: Bool }

final class MyFilmsModel: ObservableObject {
    @Published var films: [MyFilm] = []
    @Published var fav: [String] = []
    @Published var hidden: [String] = []
    @Published var thumbs: [String: UIImage] = [:]
    @Published var sample: UIImage?
    @Published var peek: String?
    @Published var toast: String?
    var cur = "P400"
    var onChange: (() -> Void)?
    private let q = DispatchQueue(label: "qamera.myfilms", qos: .userInitiated)
    private let off = OffRenderer()
    private var gen = 0
    static let sampleURL: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent("qsample.jpg")
    }()

    init(cur: String) {
        self.cur = cur
        reload()
        loadSample()
    }
    func reload() {
        let st = QStore.shared
        fav = (st.get("fav") as? [String]) ?? []
        hidden = (st.get("hiddenFilms") as? [String]) ?? []
        var i = st.sheetIn(SheetIn()); i.hidden = []
        films = CamSheet.ordered(cur, i).compactMap { f in
            guard let c = f["code"] as? String, c != "NONE" else { return nil }
            func t(_ v: Any?) -> Bool { if let b = v as? Bool { return b }; return (FilmParams.num(v) ?? 0) != 0 }
            return MyFilm(id: c, sub: (f["sub"] as? String) ?? "", colors: ((f["c"] as? [String]) ?? []).map { Color(hex: $0) }, v2: t(f["v2"]), own: t(f["own"]) || t(f["scan"]))
        }
    }
    private func loadSample() {
        q.async { [weak self] in
            var img = DemoModel.load(Self.sampleURL, 900)
            if img == nil, let arr = (try? JSONSerialization.jsonObject(with: GalleryStore.list())) as? [[String: Any]] {
                let recs = arr.filter { ($0["roll"] == nil || $0["roll"] is NSNull) && ($0["clip"] == nil || $0["clip"] is NSNull) && ($0["kind"] as? String) != "arch" }
                if let top = recs.max(by: { (FilmParams.num($0["date"]) ?? 0) < (FilmParams.num($1["date"]) ?? 0) }), let u = GalleryModel.ref(top["blob"]) { img = DemoModel.load(u, 900, srgb: true) }
            }
            DispatchQueue.main.async { self?.sample = img; self?.renderAll() }
        }
    }
    func setSample(_ data: Data) {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 900] as CFDictionary) else { say("Fotku se nepodařilo načíst"); return }
        let im = UIImage(cgImage: cg)
        try? im.jpegData(compressionQuality: 0.9)?.write(to: Self.sampleURL)
        sample = im; thumbs = [:]; renderAll()
    }
    func renderAll() {
        guard let s = sample, let cg = s.cgImage else { return }
        gen += 1; let g = gen
        let list = films
        let side = 420.0, ar = Double(cg.width) / Double(max(1, cg.height))
        let tw = ar >= 1 ? Int(side) : max(2, Int((side * ar).rounded())), th = ar >= 1 ? max(2, Int((side / ar).rounded())) : Int(side)
        q.async { [weak self] in
            guard let self else { return }
            let ci = CIImage(cgImage: cg)
            let src = CropMath.apply(ci, ["ar": 0, "s": 1, "x": 0, "y": 0, "rot": 0], Double(tw), Double(th))
            for f in list {
                guard g == self.gen else { return }
                var P = FilmParams.db.def; P["film"] = f.id
                let iso = FilmParams.num(FilmParams.film(f.id)?["iso"]) ?? 400
                guard let u = FilmParams.uniforms(P, w: tw, h: th, iso: iso > 0 ? iso : 400, seed: 7, hasE: false), let im = self.off.image(src, u, tw, th, still: true) else { continue }
                DispatchQueue.main.async { if g == self.gen { withAnimation(.easeOut(duration: 0.25)) { self.thumbs[f.id] = im } } }
            }
        }
    }
    func toggleFav(_ c: String) {
        if let i = fav.firstIndex(of: c) { fav.remove(at: i) } else { fav.append(c) }
        QStore.shared.set("fav", fav); UIImpactFeedbackGenerator(style: .light).impactOccurred(); onChange?()
    }
    func toggleHidden(_ c: String) {
        if let i = hidden.firstIndex(of: c) { hidden.remove(at: i) } else {
            if c == cur { say("Vybraný film nejde skrýt"); return }
            hidden.append(c)
        }
        QStore.shared.set("hiddenFilms", hidden); UISelectionFeedbackGenerator().selectionChanged(); onChange?()
    }
    /// vlastní film: nový kód (A–Z, 0–9, -), přepíše i fotky v galerii, oblíbené a skryté
    func rename(_ a: String, _ raw: String) {
        let b = String(raw.uppercased().filter { $0.isLetter || $0.isNumber || $0 == "-" }.prefix(8))
        guard !b.isEmpty, b != a else { return }
        guard FilmParams.film(b) == nil, CamSheet.meta[b] == nil else { say("Kód je prázdný nebo už existuje"); return }
        var scans = (QStore.shared.get("scans") as? [[String: Any]]) ?? []
        guard let i = scans.firstIndex(where: { ($0["code"] as? String) == a }) else { return }
        if Self.inDispo(a) { say("S filmem \(a) běží jednorázovka"); return }
        Self.keepOld(scans[i])
        var f = scans[i]; f["code"] = b
        if !((f["own"] as? Bool) ?? ((FilmParams.num(f["own"]) ?? 0) != 0)) { f["sub"] = "film scan · " + b.lowercased() }
        scans[i] = f
        FilmParams.addFilms([f])
        QStore.shared.set("scans", scans)
        QStore.shared.set("fav", fav.map { $0 == a ? b : $0 }); QStore.shared.set("hiddenFilms", hidden.map { $0 == a ? b : $0 })
        if (QStore.shared.get("film") as? String) == a { QStore.shared.set("film", b) }
        if cur == a { cur = b }
        // nastavení filmu, tvoje výchozí a recepty přejdou na nový kód
        for k in ["camSet", "myDef", "learn"] {
            if var d = QStore.shared.get(k) as? [String: Any], let v = d[a] { d[a] = nil; d[b] = v; QStore.shared.set(k, d) }
        }
        func recode(_ r: [String: Any]) -> [String: Any]? {
            guard var P = r["P"] as? [String: Any], (P["film"] as? String) == a else { return nil }
            var n = r; P["film"] = b; n["P"] = P; return n
        }
        QStore.shared.set("recipes", Recipes.all.map { recode($0) ?? $0 })
        if let r = QStore.shared.get("nc.recipe") as? [String: Any], let n = recode(r) { QStore.shared.set("nc.recipe", n) }
        DispatchQueue.global(qos: .utility).async {
            let arr = ((try? JSONSerialization.jsonObject(with: GalleryStore.list())) as? [[String: Any]]) ?? []
            var n = 0
            for var r in arr {
                guard let id = FilmParams.num(r["id"]), var P = r["P"] as? [String: Any] else { continue }
                var ch = false
                if (P["film"] as? String) == a { P["film"] = b; ch = true }
                if (P["cf"] as? String) == a { P["cf"] = b; ch = true }
                if ch { r["P"] = P; if NativeApp.putRec(Int(id), r) { n += 1 } }
            }
            Ladeni.log("vlastní film \(a) → \(b), fotek \(n)")
        }
        reload(); thumbs[b] = thumbs[a]; onChange?()
        say("Film přejmenovaný na \(b)")
    }
    /// definice smazaného / přejmenovaného filmu zůstane stranou (načte se při startu), ať fotky, recepty a klipy s ním vypadají pořád stejně
    private static func keepOld(_ f: [String: Any]) {
        var o = (QStore.shared.get("scansOld") as? [[String: Any]]) ?? []
        o.removeAll { ($0["code"] as? String) == (f["code"] as? String) }
        QStore.shared.set("scansOld", [f] + o)
    }
    private static func inDispo(_ c: String) -> Bool { ((QStore.shared.get("dispo") as? [String: Any])?["film"] as? String) == c }
    func delete(_ c: String) {
        if Self.inDispo(c) { say("S filmem \(c) běží jednorázovka"); return }
        var scans = (QStore.shared.get("scans") as? [[String: Any]]) ?? []
        if let f = scans.first(where: { ($0["code"] as? String) == c }) { Self.keepOld(f) }
        for k in ["camSet", "myDef", "learn"] { if var d = QStore.shared.get(k) as? [String: Any], d[c] != nil { d[c] = nil; QStore.shared.set(k, d) } }
        scans.removeAll { ($0["code"] as? String) == c }
        QStore.shared.set("scans", scans)
        fav.removeAll { $0 == c }; hidden.removeAll { $0 == c }
        QStore.shared.set("fav", fav); QStore.shared.set("hiddenFilms", hidden)
        if (QStore.shared.get("film") as? String) == c { QStore.shared.set("film", "P400") }
        if cur == c { cur = "P400" }
        reload(); onChange?()
        say("Film \(c) smazaný, fotky s ním zůstanou stejné")
        Ladeni.log("vlastní film smazaný \(c)")
    }
    private var tg = 0
    func say(_ t: String) {
        tg += 1; let g = tg
        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { toast = t }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) { [weak self] in if self?.tg == g { withAnimation(.easeOut(duration: 0.3)) { self?.toast = nil } } }
    }
}

struct MyFilmsView: View {
    @ObservedObject var model: MyFilmsModel
    let close: () -> Void
    @State private var pick: PhotosPickerItem?
    @State private var acts: MyFilm?
    @State private var renaming: MyFilm?
    @State private var newName = ""
    var body: some View {
        ZStack(alignment: .bottom) {
            QC.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Button { UISelectionFeedbackGenerator().selectionChanged(); close() } label: {
                        PixelIcon("back", px: 2, color: QC.fg.opacity(0.85)).frame(width: 44, height: 44).contentShape(Circle())
                    }.buttonStyle(.plain).qGlass(Circle(), interactive: true)
                    Text("MOJE FILMY").font(QFont.pixel(13)).foregroundStyle(QC.fg).padding(.leading, 4)
                    Text("\(model.films.count)").font(QFont.mono(12)).foregroundStyle(QC.mute)
                    Spacer()
                    PhotosPicker(selection: $pick, matching: .images) {
                        HStack(spacing: 7) {
                            PixelIcon("gallery", px: 1.5, color: QC.fg.opacity(0.85))
                            Text("FOTKA").font(QFont.pixel(9)).foregroundStyle(QC.fg)
                        }.padding(.horizontal, 14).frame(height: 40).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).qGlass(Capsule(), interactive: true)
                }
                .padding(.horizontal, 16).padding(.top, 4)
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(model.films) { f in card(f) }
                    }
                    .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 40)
                }
                .scrollIndicators(.hidden)
            }
            if let t = model.toast {
                Text(t).font(QFont.text(14)).foregroundStyle(QC.fg).padding(.horizontal, 18).frame(height: 44).qGlass(Capsule())
                    .padding(.bottom, 24).transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .preferredColorScheme(.dark)
        .onChange(of: pick) { _, it in
            guard let it else { return }
            Task { if let d = try? await it.loadTransferable(type: Data.self) { await MainActor.run { model.setSample(d) } }; await MainActor.run { pick = nil } }
        }
        .confirmationDialog(acts.map { "Vlastní film \($0.id)" } ?? "", isPresented: Binding(get: { acts != nil }, set: { if !$0 { acts = nil } }), titleVisibility: .visible) {
            if let f = acts {
                Button("Přejmenovat") { newName = f.id; renaming = f }
                Button("Sdílet film") { FilmShare.share(f.id) }
                Button("Smazat film", role: .destructive) { model.delete(f.id) }
            }
        }
        .alert("Přejmenovat film", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Kód filmu", text: $newName).textInputAutocapitalization(.characters)
            Button("Zrušit", role: .cancel) { renaming = nil }
            Button("Přejmenovat") { if let f = renaming { model.rename(f.id, newName) }; renaming = nil }
        } message: { Text("Krátký kód, nejvýš 8 znaků (A–Z, 0–9, -).") }
    }
    private func card(_ f: MyFilm) -> some View {
        let hid = model.hidden.contains(f.id), fv = model.fav.contains(f.id), ar = model.sample.map { $0.size.width / max(1, $0.size.height) } ?? 0.75
        return VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if model.peek == f.id, let s = model.sample { Image(uiImage: s).resizable().aspectRatio(contentMode: .fill) }
                    else if let t = model.thumbs[f.id] { Image(uiImage: t).resizable().aspectRatio(contentMode: .fill) }
                    else { Color(hex: "#1a1816") }
                }
                .frame(maxWidth: .infinity).aspectRatio(ar, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .onLongPressGesture(minimumDuration: 0.12, maximumDistance: 14, pressing: { p in if !p, model.peek != nil { model.peek = nil } },
                                    perform: { model.peek = f.id; UIImpactFeedbackGenerator(style: .light).impactOccurred() })
                HStack(spacing: 4) {
                    iconBtn(fv ? "heart" : "heartO", on: fv) { model.toggleFav(f.id) }
                    iconBtn("eye", on: !hid) { model.toggleHidden(f.id) }
                }.padding(6)
                if model.peek == f.id {
                    Text("BEZ FILMU").font(QFont.pixel(8)).foregroundStyle(QC.fg).padding(.horizontal, 7).padding(.vertical, 4)
                        .background(Color.black.opacity(0.55), in: Capsule()).padding(8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                }
            }
            HStack(spacing: 7) {
                if !f.colors.isEmpty {
                    QCass(colors: f.colors, size: 24)
                }
                Text(f.id).font(QFont.pixel(10)).foregroundStyle(QC.fg)
                if f.v2 { Text("V2").font(QFont.pixel(7)).foregroundStyle(.black).padding(.horizontal, 3).padding(.vertical, 1).background(QC.amber, in: RoundedRectangle(cornerRadius: 2)) }
                Spacer(minLength: 0)
                if f.own {
                    Button { acts = f } label: { Text("•••").font(QFont.mono(12)).foregroundStyle(QC.mute).frame(width: 34, height: 24).contentShape(Rectangle()) }.buttonStyle(.plain)
                }
            }
            Text(f.sub).font(QFont.text(11)).foregroundStyle(QC.mute).lineLimit(1)
        }
        .opacity(hid ? 0.4 : 1)
        .animation(.easeOut(duration: 0.2), value: hid)
    }
    private func iconBtn(_ ic: String, on: Bool, _ f: @escaping () -> Void) -> some View {
        Button(action: f) {
            PixelIcon(ic, px: 1.5, color: on ? QC.amber : QC.fg.opacity(0.7)).frame(width: 32, height: 32)
                .background(Circle().fill(Color.black.opacity(0.45))).contentShape(Circle())
        }.buttonStyle(.plain)
    }
}
