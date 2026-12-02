import Foundation

/* Jádro foťáku bez webu (krok 2 k appce bez webu): přepis webových cMode / cPath / cStrip / cShut / cModeApply / cStep / cSet.
   Ze stavu foťáku (CoreSt) a toho, co zařízení / kamera zrovna umí (CoreRt), spočítá režim, cestu spouště (klip / dlouhý čas /
   RAW / fotka z logu / ze streamu), položky žlutého pásku, stav spouště a přepnutí režimu. CI ověřuje shodu s webem
   (ios/Tests/corecases.json z tools/pw/genfilm.js). Bez UIKitu (překládá se i v testu). */
struct CoreSt: Equatable {
    var film = "P400", iso = "A", fmt = "full", fmt0 = ""
    var dbl = false, nclip = false, nraw = true
    var timeIdx = 0, time0 = 0, slow = 0
    var q = "p12", clen = 60
    var grid = false, timer = 0, zebra = 0
    var vz = 1.0, flash = 0          // digitální zoom hledáčku, blesk

    init() {}
    init(_ d: [String: Any]) {
        func s(_ k: String, _ v: String) -> String { d[k] as? String ?? v }
        func i(_ k: String, _ v: Int) -> Int { FilmParams.num(d[k]).map { Int($0) } ?? v }
        func b(_ k: String) -> Bool { (d[k] as? Bool) ?? ((FilmParams.num(d[k]) ?? 0) != 0) }
        film = s("film", "P400"); iso = s("iso", "A"); fmt = s("fmt", "full"); fmt0 = s("fmt0", "")
        dbl = b("dbl"); nclip = b("nclip"); nraw = b("nraw")
        timeIdx = i("timeIdx", 0); time0 = i("time0", 0); slow = i("slow", 0)
        q = s("q", "p12"); clen = i("clen", 60)
        grid = b("grid"); timer = i("timer", 0); zebra = i("zebra", 0)
        vz = FilmParams.num(d["vz"]) ?? 1; flash = i("flash", 0)
    }
    var dict: [String: Any] {
        ["film": film, "iso": iso, "fmt": fmt, "fmt0": fmt0, "dbl": dbl, "nclip": nclip, "nraw": nraw, "timeIdx": timeIdx, "time0": time0,
         "slow": slow, "q": q, "clen": clen, "grid": grid, "timer": timer, "zebra": zebra, "vz": vz, "flash": flash]
    }
}
struct CoreRt: Equatable {
    var live = false, nat = false, nlog = false, front = false, dispo = false
    var busy = "", half = false, dbl1 = false
    var recT = 0.0
    var qraw = false, qrawf = false, qclip = false
    var heic = false // WebKit umí HEIC → originál jako HEIC

    init() {}
    init(_ d: [String: Any]) {
        func b(_ k: String) -> Bool { (d[k] as? Bool) ?? ((FilmParams.num(d[k]) ?? 0) != 0) }
        live = b("live"); nat = b("nat"); nlog = b("nlog"); front = b("front"); dispo = b("dispo")
        busy = d["busy"] as? String ?? ""; half = b("half"); dbl1 = b("dbl1"); recT = FilmParams.num(d["recT"]) ?? 0
        qraw = b("qraw"); qrawf = b("qrawf"); qclip = b("qclip"); heic = b("heic")
    }
}

enum CamCore {
    static let modesAll = ["DOUBLE", "HALF", "FOTO", "KLIP", "DLOUHÁ"]
    static let timeStops = ["A", "1/4", "1/2", "1\"", "2\"", "4\"", "8\"", "15\""]
    static let slowModes = ["STOPY", "POHYB", "HEDVÁBÍ"]

    /// volba pásku (webové CTXO): hodnoty jako text + index aktuální
    struct Opt { let ic: String; let vals: [Any]; let txt: (Any) -> String }
    static func opt(_ k: String) -> Opt? {
        switch k {
        case "fmt":
            let f = CamParams.data.formats.filter { $0.key != "half" }
            return Opt(ic: "frame", vals: f.map { $0.key }, txt: { v in f.first { $0.key == v as? String }?.l ?? "" })
        case "time": return Opt(ic: "len", vals: Array(1..<timeStops.count), txt: { timeStops[$0 as? Int ?? 0] })
        case "slow": return Opt(ic: "", vals: [0, 1, 2], txt: { slowModes[$0 as? Int ?? 0] })
        case "q": return Opt(ic: "q", vals: ["p12", "p48", "raw"], txt: { ["p12": "P12", "p48": "P48", "raw": "RAW"][$0 as? String ?? ""] ?? "" })
        case "len": return Opt(ic: "len", vals: [5, 15, 30, 60], txt: { mmss(Double($0 as? Int ?? 0)) })
        default: return nil
        }
    }
    static func get(_ st: CoreSt, _ k: String) -> Any {
        switch k { case "fmt": return st.fmt; case "time": return st.timeIdx; case "slow": return st.slow; case "q": return st.q; default: return st.clen }
    }
    private static func eq(_ a: Any, _ b: Any) -> Bool {
        if let x = a as? String, let y = b as? String { return x == y }
        if let x = a as? Int, let y = b as? Int { return x == y }
        return false
    }
    static func mmss(_ s: Double) -> String { let n = Int(s.rounded(.down)); return "\(n / 60):" + String(format: "%02d", n % 60) }

    static func modes(_ rt: CoreRt) -> [String] { modesAll.filter { $0 != "KLIP" || rt.qclip } }
    static func mode(_ st: CoreSt, _ rt: CoreRt) -> String {
        st.dbl ? "DOUBLE" : st.fmt == "half" ? "HALF" : st.nclip && rt.qclip ? "KLIP" : st.timeIdx > 0 ? "DLOUHÁ" : "FOTO"
    }
    static func path(_ st: CoreSt, _ rt: CoreRt) -> String {
        let sh = st.fmt != "half" && !st.dbl && !rt.dispo
        if rt.qclip && st.nclip && rt.live && !rt.front && !st.dbl && !rt.dispo { return "clip" }
        if st.timeIdx > 0 { return "long" }
        if rt.qraw && st.nraw && rt.live && (!rt.front || (rt.qrawf && rt.nat)) && sh { return "raw" }
        if rt.nat && rt.nlog && rt.live && !rt.front && sh { return "still" }
        return "stream"
    }
    /// ISO push / pull jako text u filmu (+1, −0,7 …)
    static func push(_ st: CoreSt) -> String {
        guard st.iso != "A", let v = Double(st.iso) else { return "" }
        let fi = CamParams.filmIso(st.film), pk = min(3, max(-3, log2(v / (fi > 0 ? fi : 400))))
        guard abs(pk) > 0.05 else { return "" }
        var t = String(format: "%.1f", abs((pk * 3 + 0.5).rounded(.down) / 3)).replacingOccurrences(of: ".", with: ",")
        if let r = t.range(of: ",0") { t.replaceSubrange(r, with: "") }
        return (pk > 0 ? "+" : "\u{2212}") + t
    }
    static func strip(_ st: CoreSt, _ rt: CoreRt) -> [[String: Any]] {
        let m = mode(st, rt)
        func chip(_ k: String, _ wait: Bool = false) -> [String: Any] {
            guard let o = opt(k) else { return [:] }
            let cur = get(st, k)
            return ["k": k, "kind": "pk", "ic": k == "slow" ? slowModes[min(2, max(0, st.slow))] : o.ic, "t": k == "slow" ? "" : o.txt(cur),
                    "vals": o.vals.map { o.txt($0) }, "i": o.vals.firstIndex { eq($0, cur) } ?? -1, "wait": wait]
        }
        var it: [[String: Any]] = [["k": "film", "kind": "film", "ic": "film", "t": st.film, "k2": push(st)]]
        switch m {
        case "KLIP":
            it.append(rt.busy == "clip" ? ["k": "rec", "kind": "rec", "t": mmss(rt.recT)] : chip("len"))
            it.append(["k": "fps", "kind": "info", "ic": "fps", "t": "24"])
        case "FOTO":
            if rt.qraw { it.append(chip("q", path(st, rt) != "raw")) }
            it.append(chip("fmt"))
        case "DLOUHÁ": it.append(chip("time")); it.append(chip("slow"))
        case "HALF":
            it.append(["k": "half", "kind": "info", "ic": "half", "t": rt.half ? "2/2" : "1/2"])
            if rt.qraw { it.append(["k": "raw", "kind": "off", "t": "RAW"]) }
        default:
            it.append(["k": "dbl", "kind": "info", "ic": "double", "t": rt.dbl1 ? "2/2" : "1/2"])
            if rt.qraw { it.append(["k": "raw", "kind": "off", "t": "RAW"]) }
        }
        return it
    }
    static func shut(_ st: CoreSt, _ rt: CoreRt) -> [String: Any] {
        let clip = path(st, rt) == "clip"
        return ["clip": clip, "rec": rt.busy == "clip", "long": st.timeIdx > 0 && !clip, "busy": !rt.busy.isEmpty, "hold": rt.busy == "timer" || rt.busy == "raw"]
    }
    /// přepnutí režimu (režimy se vylučují); nil = beze změny (focení běží / už je)
    static func modeApply(_ st: CoreSt, _ rt: CoreRt, _ m: String) -> (st: CoreSt, lost: String)? {
        if !rt.busy.isEmpty || m == mode(st, rt) { return nil }
        var n = st, lost = ""
        if n.dbl && m != "DOUBLE" { if rt.dbl1 { lost = "první snímek Double zahozen" }; n.dbl = false }
        if n.fmt == "half" && m != "HALF" { if rt.half { lost = "rozpracovaná půlka zahozena" }; n.fmt = !n.fmt0.isEmpty && n.fmt0 != "half" ? n.fmt0 : "full" }
        if n.nclip && m != "KLIP" { n.nclip = false }
        if n.timeIdx > 0 && m != "DLOUHÁ" { n.time0 = n.timeIdx; n.timeIdx = 0 }
        if m == "DOUBLE" { n.dbl = true }
        if m == "HALF" { n.fmt0 = n.fmt; n.fmt = "half" }
        if m == "KLIP" { n.nclip = true }
        if m == "DLOUHÁ" { n.timeIdx = n.time0 != 0 ? n.time0 : 4 }
        return (n, lost)
    }
    static func step(_ st: CoreSt, _ k: String, _ d: Int) -> CoreSt? {
        guard let o = opt(k), let i = o.vals.firstIndex(where: { eq($0, get(st, k)) }) else { return nil }
        let j = min(o.vals.count - 1, max(0, i + d))
        return j == i ? nil : set(st, k, j)
    }
    static func set(_ st: CoreSt, _ k: String, _ j: Int) -> CoreSt? {
        guard let o = opt(k), j >= 0, j < o.vals.count else { return nil }
        var n = st
        let v = o.vals[j]
        switch k {
        case "fmt": n.fmt = v as? String ?? n.fmt
        case "time": n.timeIdx = v as? Int ?? 0; n.time0 = n.timeIdx
        case "slow": n.slow = v as? Int ?? 0
        case "q": n.q = v as? String ?? n.q
        default: n.clen = v as? Int ?? n.clen
        }
        return n
    }
}
