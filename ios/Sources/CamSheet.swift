import Foundation

/* Data výběru filmu ve foťáku bez webu: přepis webového ncFilmOf / filmsOrd (seznam filmů v pořadí sady DEV a oblíbených,
   popis, push / pull, formáty, segmenty Sken / Filtr a řádky nastavení filmu). Vstup = stav foťáku (film, ISO, formát, KLIP)
   + uložené nastavení zrcadlené z webu (QStore: oblíbené, skryté, nastavení filmů, tvoje výchozí, vlastní filmy).
   CI ověřuje shodu s webem na ios/Tests/sheetcases.json. Bez UIKitu (překládá se i v testu). */
struct SheetIn {
    var film = "P400"
    var iso = "A"
    var fmt = "full"
    var klip = false
    var fav: [String] = []
    var hidden: [String] = []
    var camSet: [String: [String: Any]] = [:]
    var myDef: [String: [String: Any]] = [:]
    var scans: [[String: Any]] = [] // vlastní filmy (store 'scans', celé definice)
}

enum CamSheet {
    /// popisy filmů z webu (pořadí FILMS) + bez filmu
    static let meta: [String: [String: Any]] = {
        let o = (try? JSONSerialization.jsonObject(with: Data(FilmData.json.utf8))) as? [String: Any] ?? [:]
        var r: [String: [String: Any]] = [:]
        for m in (o["meta"] as? [[String: Any]] ?? []) + (o["metaX"] as? [[String: Any]] ?? []) { if let c = m["code"] as? String { r[c] = m } }
        return r
    }()
    static let order: [String] = CamParams.data.meta.map { $0.code }
    static let scans: [String: String] = ["frontier": "Frontier", "noritsu": "Noritsu"]
    static let scanOrder = ["frontier", "noritsu"]

    private static func n(_ v: Any?) -> Double? { FilmParams.num(v) }
    private static func isOwn(_ f: [String: Any]) -> Bool { truthy(f["scan"]) || truthy(f["own"]) }
    private static func truthy(_ v: Any?) -> Bool {
        if v == nil || v is NSNull { return false }
        if let b = v as? Bool { return b }
        if let d = n(v) { return d != 0 && !d.isNaN }
        if let s = v as? String { return !s.isEmpty }
        return true
    }

    /// FILMS jako ve webu: vlastní filmy (store 'scans' po addFilm = obráceně) + vestavěné
    static func films(_ i: SheetIn) -> [[String: Any]] {
        var seen = Set<String>(), own: [[String: Any]] = []
        for f in i.scans { guard let c = f["code"] as? String, !seen.contains(c), meta[c] == nil else { continue }; seen.insert(c); own.insert(f, at: 0) }
        return own + order.compactMap { info($0, i) }
    }
    /// celá definice filmu: data shaderu + popis (vestavěný) nebo uložená definice (vlastní)
    static func info(_ code: String, _ i: SheetIn) -> [String: Any]? {
        if meta[code] == nil, let o = i.scans.first(where: { ($0["code"] as? String) == code }) { return o }
        guard var f = FilmParams.film(code) else { return nil }
        if let m = meta[code] { for k in ["c", "sub", "desc", "chem"] { if let v = m[k] { f[k] = v } } }
        f["code"] = code
        return f
    }

    static func factBase(_ f: [String: Any]) -> [String: Any] {
        ["str": 1.0, "chr": n(f["chr"]) ?? 0.6, "fsoft": n(f["fsoft"]) ?? 0, "nexp": 0.0, "hal": 1.0, "bloom": 0.15, "glow": n(f["gl"]) ?? 0.12,
         "grain": 0.5, "gsize": 1.0, "lf": NSNull()]
    }

    static func ordered(_ cur: String, _ i: SheetIn, dev: Bool = true) -> [[String: Any]] {
        let all = films(i)
        func code(_ f: [String: Any]) -> String { f["code"] as? String ?? "" }
        func out(_ f: [String: Any]) -> Bool { dev && !truthy(f["own"]) && !truthy(f["scan"]) && code(f) != "NONE" && !CamParams.data.devset.contains(code(f)) }
        var vis = all.filter { (!i.hidden.contains(code($0)) && !out($0)) || code($0) == cur }
        if dev {
            func ix(_ f: [String: Any]) -> Int { if let k = CamParams.data.devset.firstIndex(of: code(f)) { return k }; return code(f) == "NONE" ? 999 : -1 }
            vis = vis.enumerated().sorted { let a = ix($0.element), b = ix($1.element); return a != b ? a < b : $0.offset < $1.offset }.map { $0.element }
            return vis.filter { i.fav.contains(code($0)) } + vis.filter { !i.fav.contains(code($0)) }
        }
        let fav = vis.filter { i.fav.contains(code($0)) }
        return fav + vis.filter { !i.fav.contains(code($0)) && truthy($0["v2"]) } + vis.filter { !i.fav.contains(code($0)) && !truthy($0["v2"]) }
    }

    private static func jsRound(_ x: Double) -> Double { (x + 0.5).rounded(.down) }
    private static func numStr(_ d: Double) -> String { d == d.rounded() && abs(d) < 1e15 ? String(Int(d)) : String(d) }
    private static func str(_ v: Any?) -> String {
        if v == nil || v is NSNull { return "" }
        if let s = v as? String { return s }
        if let b = v as? Bool { return b ? "true" : "" }
        if let d = n(v) { return d == 0 ? "" : numStr(d) }
        return ""
    }

    /// stejný tvar jako webové ncFilmOf (NativeCamera.filmSheet ho přečte); nil = film appka nezná (web pošle data sám)
    static func sheet(_ i: SheetIn, dev: Bool = true) -> [String: Any]? {
        let code = i.film
        guard let f = info(code, i) else { return nil }
        let F = factBase(f)
        var B = F; for (k, v) in i.myDef[code] ?? [:] { B[k] = v }
        let cs0 = i.camSet[code] ?? [:], cs = cs0.isEmpty ? [:] : cs0
        var P = B; for (k, v) in cs { P[k] = v }
        func pick(_ k: String) -> Any? { let c = cs[k]; return (c == nil || c is NSNull) ? B[k] : c }
        let chem = f["chem"] as? String ?? ""
        let kind = chem.range(of: "E-6|K-14", options: .regularExpression) != nil ? "diapozitiv" : chem.contains("ECN") ? "kinofilm" : "barevný negativ"
        var segs: [[String: Any]] = []
        let base = (f["base"] as? String) ?? code
        let fv = n(P["fv"]).flatMap { $0 == 0 ? nil : $0 } ?? 2
        if FilmParams.db.scanOk.contains(base) && fv > 1 {
            segs.append(["k": "scan", "l": "Sken", "cur": str(pick("scan")), "b": [["v": "", "t": "TISK"]] + scanOrder.map { ["v": $0, "t": (scans[$0] ?? $0).uppercased()] }])
        }
        if !truthy(f["ir"]) {
            let lf = truthy(f["bw"]) ? ["Y", "O", "R", "G", "POL"] : ["81A", "82A", "85", "80", "POL"]
            segs.append(["k": "lf", "l": "Filtr", "cur": str(pick("lf")), "b": [["v": "", "t": "BEZ"]] + lf.map { ["v": $0, "t": $0] }])
        }
        let fiso = n(f["iso"]) ?? 400
        let pk = i.iso == "A" ? 0 : min(3, max(-3, log2((Double(i.iso) ?? 0) / fiso)))
        let rk = jsRound(pk)
        let pp: [[String: Any]] = [-1, 0, 1, 2, 3].map { k -> [String: Any] in
            ["k": k, "t": k < 0 ? "\u{2212}\(-k)" : k > 0 ? "+\(k)" : "0", "on": rk == Double(k) && abs(pk - rk) < 0.2]
        }
        let fmt: [[String: Any]] = i.klip ? [] : CamParams.data.formats.map { ["f": $0.key, "t": $0.l, "on": $0.key == i.fmt] }
        let rows: [[String: Any]] = CamParams.data.frows.compactMap { r -> [String: Any]? in
            guard r.count >= 5, let k = r[0] as? String, let a = n(r[2]), let b = n(r[3]), let sc = n(r[4]) else { return nil }
            let x = n(P[k]) ?? n(F[k]) ?? 0
            let v = min(b, max(a, jsRound(x * sc))), d = jsRound((n(B[k]) ?? 0) * sc)
            return ["k": k, "l": r[1] as? String ?? k, "a": a, "b": b, "v": v, "d": d, "n": k == "nexp"]
        }
        let own = isOwn(f)
        let sub = "\(f["sub"] as? String ?? "undefined") · \(own ? "vlastní film" : truthy(f["ir"]) ? "infračervený" : kind) · ISO \(numStr(fiso))"
        return [
            "films": ordered(code, i, dev: dev).map { x -> [String: Any] in
                let c = x["code"] as? String ?? ""
                return ["c": c, "fc": x["c"] as? [String] ?? [], "v2": truthy(x["v2"]), "fav": i.fav.contains(c), "own": isOwn(x)]
            },
            "code": code, "sub": sub, "desc": f["desc"] as? String ?? "", "fav": i.fav.contains(code), "set": !cs.isEmpty,
            "pp": pp, "iso": "ISO " + (i.iso == "A" ? numStr(fiso) : i.iso), "fmt": fmt, "segs": segs, "rows": rows,
        ]
    }
}
