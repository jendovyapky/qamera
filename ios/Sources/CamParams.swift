import Foundation

/* Nastavení foťáku → úpravy fotky (P) bez webu: přepis webového camParams / liveP (stejné pořadí kroků).
   Stav foťáku drží CamState; filmy, formáty a tovární hodnoty z FilmData (vygenerováno z webu, tools/pw/genfilm.js).
   CI ověřuje shodu s webem na ios/Tests/camcases.json (ios/Tests/main.swift). Bez UIKitu, ať jde přeložit i v testu. */
struct CamState {
    var film = "P400"
    var ev = 0.0               // korekce expozice z foťáku
    var bias = 0.0             // kolik z EV už udělala kamera appky (NCAM.bias)
    var eb: Double? = nil      // skutečný jas snímku proti neutrální expozici (NCAM.eb, dojíždění kamery)
    var iso = "A"              // push / pull: ISO_STOPS
    var fmt = "full"           // FORMATS
    var live = true            // běží kamera
    var nat = true             // kamera appky (ne WebKit)
    var nlog = true            // v Apple Logu
    var awb: [Double]? = nil   // bílá kamery appky [K, tint]
    var recipe: [String: Any]? = nil
    var camSet: [String: [String: Any]] = [:] // nastavení filmu ve foťáku (CAMSET), jen hodnoty mimo výchozí
    var myDef: [String: [String: Any]] = [:]  // tvoje výchozí (MYDEF)
    var aplcam = true          // obraz z kamery iPhonu (mimo log) = zpracovaný Applem
}

enum CamParams {
    struct Meta { let code: String; let c: [String]; let sub: String; let desc: String; let chem: String }
    struct Format { let key: String; let l: String; let n: String; let ar: Double }
    struct Data0 {
        let meta: [Meta]
        let formats: [Format]
        let devset: [String]
        let isoStops: [String]
        let frows: [[Any]]
        let aplk: Double
    }
    static let data: Data0 = {
        let o = (try? JSONSerialization.jsonObject(with: Data(FilmData.json.utf8))) as? [String: Any] ?? [:]
        let meta = (o["meta"] as? [[String: Any]] ?? []).map { m in
            Meta(code: m["code"] as? String ?? "", c: m["c"] as? [String] ?? [], sub: m["sub"] as? String ?? "", desc: m["desc"] as? String ?? "", chem: m["chem"] as? String ?? "")
        }
        let fd = o["formats"] as? [String: [String: Any]] ?? [:]
        let formats = (o["fmtOrder"] as? [String] ?? []).compactMap { k -> Format? in
            guard let f = fd[k] else { return nil }
            return Format(key: k, l: f["l"] as? String ?? k, n: f["n"] as? String ?? "", ar: FilmParams.num(f["ar"]) ?? 0.75)
        }
        return Data0(meta: meta, formats: formats, devset: o["devset"] as? [String] ?? [], isoStops: o["isoStops"] as? [String] ?? ["A"],
                     frows: o["frows"] as? [[Any]] ?? [], aplk: FilmParams.num(o["aplk"]) ?? 0.5)
    }()

    static func format(_ k: String) -> Format? { data.formats.first { $0.key == k } }
    static func filmIso(_ code: String) -> Double { FilmParams.num(FilmParams.film(code)?["iso"]) ?? 400 }

    /// push / pull v EV: ISO nad citlivostí filmu = tlačený (víc kontrastu a zrna), pod ní pull
    static func pushK(_ s: CamState) -> Double {
        guard s.iso != "A", let v = Double(s.iso), v > 0 else { return 0 }
        return min(3, max(-3, log2(v / filmIso(s.film))))
    }

    private static func n(_ P: [String: Any], _ k: String) -> Double { FilmParams.num(P[k]) ?? 0 }

    static func camParams(_ s: CamState) -> [String: Any] {
        var P = FilmParams.db.def
        if let r = s.recipe { for (k, v) in r { P[k] = v } }
        P["film"] = s.film
        P["exp"] = s.ev - (s.nat ? s.bias : 0) // kamera appky: EV dělá kamera, v obraze jen zbytek
        let k = pushK(s)
        if s.recipe == nil, let md = s.myDef[s.film] { for (kk, v) in md { P[kk] = v } }
        if let cs = s.camSet[s.film], !cs.isEmpty { for (kk, v) in cs { P[kk] = v } }
        P["ffmt"] = s.fmt == "half" ? "half" : s.fmt == "66" ? "66" : s.fmt == "67" ? "67" : "35" // formát foťáku = velikost políčka
        if s.live && s.nat && s.nlog, let a = s.awb, a.count >= 2 { P["awb"] = Array(a.prefix(2)) }
        if s.live && s.nat && s.nlog { P.removeValue(forKey: "apl") } // světlo scény → rovnou film
        else if s.live && s.aplcam { P["apl"] = data.aplk }
        if k != 0 {
            P["con"] = n(P, "con") + 0.16 * k
            P["grain"] = n(P, "grain") * (1 + 0.5 * max(k, 0) - 0.22 * max(-k, 0))
            P["gsize"] = n(P, "gsize") * (1 + 0.15 * max(k, 0))
            P["sat"] = n(P, "sat") + 0.05 * k
            P["fade"] = n(P, "fade") + 0.07 * max(-k, 0)
            P["hal"] = n(P, "hal") * (1 + 0.18 * max(k, 0))
        }
        return P
    }

    /// hledáček a fotka z kamery appky: kamera ještě dojíždí na novou expozici → jas dorovnat v obraze
    static func liveP(_ s: CamState) -> [String: Any] {
        var P = camParams(s)
        if s.nat, let eb = s.eb { P["exp"] = n(P, "exp") + max(-6, min(6, s.bias - eb)) }
        return P
    }
}
