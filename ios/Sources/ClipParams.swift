import Foundation

/* Parametry vyvolání klipu (krok 4 k appce bez webu): přepis webového clipParams – z úprav P a ISO natočení spočítá film (základ
   vlastního filmu), sílu, zrno (citlivost, velikost, ČB), počet zrn, EV, kontrast, sytost, bloom, glow, halation, vinětaci.
   Hodnoty filmového shaderu klipu = FilmParams.uniforms (stejné jako hledáček). CI: ios/Tests/clipcases.json. Bez UIKitu. */
enum ClipParams {
    private static func n(_ v: Any?) -> Double? { FilmParams.num(v) }
    /// JS `a || b`
    private static func or(_ v: Any?, _ d: Double) -> Double { let x = n(v) ?? 0; return x == 0 || x.isNaN ? d : x }
    private static func clamp(_ x: Double, _ a: Double, _ b: Double) -> Double { min(b, max(a, x)) }
    private static func truthy(_ v: Any?) -> Bool {
        if v == nil || v is NSNull { return false }
        if let b = v as? Bool { return b }
        if let d = n(v) { return d != 0 }
        if let s = v as? String { return !s.isEmpty }
        return true
    }

    static func params(_ P: [String: Any], iso: Double, apl: Double) -> [String: Any] {
        let code = P["film"] as? String ?? "NONE"
        let f = FilmParams.film(code) ?? [:]
        let film = (f["base"] as? String) ?? code
        let vm = f["vm"] as? [String: Any] ?? ["str": 1, "grain": 1]
        let str = n(P["str"]) ?? 1
        let k = clamp(str * or(vm["str"], 1), 0, 1)
        let cIso = sqrt((iso != 0 ? iso : or(f["iso"], 400)) / 400), cG = 0.84 + 0.16 * cIso
        let fb = FilmParams.film(film) ?? [:]
        let cBw = truthy(fb["bw"]) && truthy(fb["lg"]) ? 1.7 : 1
        let glow0 = n(P["glow"]) ?? n(f["gl"]) ?? 0.12
        return ["film": film, "str": k,
                "grain": clamp((n(P["grain"]) ?? 0) * or(vm["grain"], 1) * cG * cBw, 0, 4),
                "gn": 4250 / ((n(P["gsize"]) ?? 1) * or(vm["gsize"], 1)) / cG,
                "ev": or(P["exp"], 0), "con": or(P["con"], 0), "sat": or(P["sat"], 0),
                "bloom": clamp((n(P["bloom"]) ?? 0) * or(vm["bloom"], 1) * k, 0, 1),
                "glow": clamp(glow0 * k, 0, 1.5),
                "hal": clamp((n(P["hal"]) ?? 0) * (n(f["hal"]) ?? 0.5) * str, 0, 2),
                "apl": apl != 0 ? apl : 0,
                "vig": clamp((n(P["vig"]) ?? 0) * str, 0, 1)]
    }
    /// hodnoty filmového shaderu klipu v logu (jako webové clipUni bez přenosu barev); nil = Swift film neumí
    static func uni(_ P: [String: Any], iso: Double) -> [String: Any]? {
        FilmParams.uniforms(P, w: 1080, h: 1920, iso: iso, seed: 7, hasE: true, zoom: 1)
    }
}
