import Foundation

/* Pomůcky foťáku bez webu (krok 5 k appce bez webu): přepis webových cPop / cInfo. Ze stavu foťáku (CoreSt, CoreRt) a pár údajů
   navíc (PopX: zvuk, rozlišení klipu, open gate, uložit DNG, světlo dnes, natočení, objektiv, formát kamery) spočítá řádky okna
   Pomůcky ve stejném tvaru jako dřív web z DOM. CI ověřuje shodu s webem (ios/Tests/popcases.json z tools/pw/tpop.js). */
struct PopX: Equatable {
    var nmic = true, uhd = false, og = false, ogf = true, keep = false
    var sun = "", orient = 0, lens = ""
    var qog = false, quhd = false
    struct Info: Equatable { var fw = 0.0, fh = 0.0, og = false, ogAvail = true, photo: [[Double]] = [] }
    var info: Info?

    init() {}
    init(_ d: [String: Any]) {
        func b(_ k: String, _ v: Bool = false) -> Bool { (d[k] as? Bool) ?? FilmParams.num(d[k]).map { $0 != 0 } ?? v }
        nmic = b("nmic", true); uhd = b("uhd"); og = b("og"); ogf = b("ogf", true); keep = b("keep")
        sun = d["sun"] as? String ?? ""; orient = Int(FilmParams.num(d["orient"]) ?? 0); lens = d["lens"] as? String ?? ""
        qog = b("qog"); quhd = b("quhd")
        if let i = d["info"] as? [String: Any] {
            info = Info(fw: FilmParams.num(i["fw"]) ?? 0, fh: FilmParams.num(i["fh"]) ?? 0, og: (i["og"] as? Bool) ?? false,
                        ogAvail: (FilmParams.num(i["ogAvail"]) ?? 1) != 0,
                        photo: ((i["photo"] as? [Any]) ?? []).compactMap { ($0 as? [Any])?.compactMap { FilmParams.num($0) } })
        }
    }
}

enum CamPop {
    private static func jsRound(_ v: Double) -> Int { Int((v + 0.5).rounded(.down)) } // Math.round

    /// řádek s formátem kamery a rozměry výsledku (jen kamera appky)
    static func info(_ st: CoreSt, _ rt: CoreRt, _ x: PopX) -> String {
        guard let i = x.info, rt.nat, rt.live else { return "" }
        let m = CamCore.mode(st, rt), fw = max(i.fw, i.fh), fh = min(i.fw, i.fh), L = x.orient == 90 || x.orient == 270
        if m == "KLIP" {
            guard fw > 0 else { return "" }
            var a = Int(fw), b = Int(fh)
            if !(x.uhd && x.quhd) { let k = min(1, 1080 / fh); a = jsRound(fw * k / 2) * 2; b = jsRound(fh * k / 2) * 2 }
            return "\(x.lens) · \(i.og ? "OPEN GATE 4:3" : "VIDEO 16:9") → KLIP \(L ? a : b)×\(L ? b : a)\(L ? " NA ŠÍŘKU" : "")"
        }
        guard CamCore.path(st, rt) == "raw" else { return "" }
        let ph = i.photo.filter { $0.count >= 2 }.map { [max($0[0], $0[1]), min($0[0], $0[1])] }.sorted { $0[0] * $0[1] < $1[0] * $1[1] }
        guard !ph.isEmpty else { return "" }
        let s = st.q == "p48" ? ph[ph.count - 1] : (ph.filter { $0[0] * $0[1] <= 13.5e6 }.last ?? ph[0])
        let F = CamParams.format(st.fmt) ?? CamParams.format("full")!
        let va = fw > 0 && fh > 0 ? fw / fh : 4.0 / 3, la = 1 / F.ar, z = max(1, st.vz)
        var rw = s[0], rh = s[1]
        if va > rw / rh { rh = rw / va } else { rw = rh * va }
        if rw / rh > la { rw = rh * la } else { rh = rw / la }
        let W = jsRound(min(rw, rh) / z), H = jsRound(max(rw, rh) / z)
        let name = st.q == "raw" ? "RAW" : "PRORAW " + (st.q == "p48" ? "48" : "12")
        return "\(x.lens) · \(name) → \(F.l) \(L ? H : W)×\(L ? W : H)\(L ? " NA ŠÍŘKU" : "")\(max(W, H) > 4096 ? " · galerie 4096, DNG plné" : "")"
    }

    /// řádky Pomůcek: {t: h|i|r|s, …} jako webové ncPop
    static func pop(_ st: CoreSt, _ rt: CoreRt, _ x: PopX) -> [[String: Any]] {
        let m = CamCore.mode(st, rt), path = CamCore.path(st, rt)
        let og = m == "FOTO" ? x.ogf : (m == "KLIP" && x.og)
        var out: [[String: Any]] = [["t": "h", "s": "POMŮCKY"]]
        func R(_ id: String, _ ic: String, _ l: String, _ v: String, _ on: Bool, _ on2: Bool = false, _ dis: Bool = false) {
            out.append(["t": "r", "id": "#" + id, "ic": ic, "l": l, "v": v, "on": on, "on2": on2, "dis": dis])
        }
        func G(_ id: String, _ b: [(String, Bool)]) {
            out.append(["t": "s", "b": b.enumerated().map { ["q": "#\(id) > :nth-child(\($0.offset + 1))", "s": $0.element.0, "on": $0.element.1] as [String: Any] }])
        }
        let inf = info(st, rt, x); if !inf.isEmpty { out.append(["t": "i", "s": inf]) }
        R("tGrid", "grid", "Mřížka", st.grid ? "ZAP" : "VYP", st.grid)
        R("tTimer", "timer", "Samospoušť", st.timer != 0 ? "\(st.timer) S" : "VYP", st.timer != 0, st.timer == 10)
        R("tMeter", "meter", "Zebra", st.zebra == 2 ? "FILM" : st.zebra != 0 ? "SENZOR" : "VYP", st.zebra != 0, st.zebra == 2)
        R("pSun", "sun", "Světlo dnes", x.sun, false)
        if rt.qclip && m == "KLIP" {
            out.append(["t": "h", "s": "KLIP"]); R("tMic", "mic", "Zvuk", x.nmic ? "ZAP" : "VYP", x.nmic)
            if x.quhd { R("t4k", "expand", "Rozlišení", x.uhd ? (og ? "1440P" : "4K") : "1080P", x.uhd) }
        }
        if rt.qraw && path == "raw" {
            out.append(["t": "h", "s": "KVALITA"])
            G("popQ", [("p12", "PRORAW 12"), ("p48", "PRORAW 48"), ("raw", "RAW")].map { ($0.1, $0.0 == (st.q.isEmpty ? "p12" : st.q)) })
            R("tKeepDng", "disk", "Uložit DNG", x.keep ? "ZAP" : "VYP", x.keep)
        }
        if x.qog && (m == "FOTO" || m == "KLIP") && !rt.front {
            let na = x.info.map { !$0.ogAvail } ?? false && rt.nat
            out.append(["t": "h", "s": "OPEN GATE · CELÝ SENZOR 4:3"])
            R("tOgF", "camera", "Fotky", na ? "NEUMÍ" : x.ogf ? "ZAP" : "VYP", !na && x.ogf, false, na)
            R("tOg", "camera", "Klip", na ? "NEUMÍ" : x.og ? "ZAP" : "VYP", !na && x.og, false, na)
        }
        if m != "KLIP" && m != "HALF" {
            out.append(["t": "h", "s": og && !rt.front ? "FORMÁT · Z OPEN GATE" : "FORMÁT"])
            G("popFmt", ["full", "tall", "35", "66", "67"].map { (CamParams.format($0)?.l ?? $0, $0 == st.fmt) })
        }
        return out
    }
}
