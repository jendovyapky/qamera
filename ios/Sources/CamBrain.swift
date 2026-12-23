import Foundation

/* Hledáček v Metalu bez webového enginu: web pošle jen stav foťáku ({op:'cst'} – film, EV, push/pull, formát, recept,
   nastavení filmu, tvoje výchozí), appka z něj sama spočítá úpravy (CamParams) a hodnoty filmového shaderu (FilmParams)
   a předá je hledáčku. EV kamery (bias) a bílou (awb) zná appka z CameraEngine. Dřív web při každé změně kreslil
   „naprázdno“ celý engine, aby hodnoty zaznamenal. Jen hlavní vlákno. */
final class CamBrain {
    static let shared = CamBrain()
    private(set) var on = false
    private var st = CamState()
    private var w = 1080, h = 1920, zoom = 1.0, zeb = 0.0
    private var lastKey = ""
    var apply: (([String: Any]) -> Void)?   // → MetalViewfinder.setUni
    var failed: ((String) -> Void)?         // Swift hodnoty neumí (web pak kreslí sám)

    func update(_ m: [String: Any]) {
        guard let s = m["st"] as? [String: Any] else { return }
        on = true
        st.film = s["film"] as? String ?? "P400"
        st.ev = FilmParams.num(s["ev"]) ?? 0
        st.iso = s["iso"] as? String ?? "A"
        st.fmt = s["fmt"] as? String ?? "full"
        st.recipe = s["recipe"] as? [String: Any]
        st.camSet = [:]; st.myDef = [:]
        if let x = s["camSet"] as? [String: Any] { st.camSet[st.film] = x }
        if let x = s["myDef"] as? [String: Any] { st.myDef[st.film] = x }
        st.live = true; st.nat = true; st.nlog = true // hledáček v Metalu jede jen z kamery appky v logu
        if let d = m["def"] as? [String: Any] { FilmParams.addFilms([d]) } // vlastní film (varianta „Uložit jako film“)
        w = Int(FilmParams.num(m["w"]) ?? 1080); h = Int(FilmParams.num(m["h"]) ?? 1920)
        zoom = FilmParams.num(m["zoom"]) ?? 1; zeb = FilmParams.num(m["zeb"]) ?? 0
        push()
    }
    func setBias(_ b: Double) { guard st.bias != b else { return }; st.bias = b; if on { push() } }
    func setAwb(_ a: [Double]) { guard a.count >= 2, st.awb != a else { return }; st.awb = Array(a.prefix(2)); if on { push() } }
    func stop() { on = false; lastKey = "" }
    /// úpravy klipu (teplota, kontrast, sytost přičtené; grain, halation násobek) – hledáček i natočený klip
    private var adj: [String: Double] = [:]
    func setAdj(_ a: [String: Double]) { guard a != adj else { return }; adj = a; if on { push() } }
    /// mist filtr před objektivem (Pomůcky) – hledáček, fotka i klip
    private var mist: [String: Any]?
    func setMist(_ m: [String: Any]?) { let a = m.map { "\($0["f"] ?? "")\($0["s"] ?? "")" }, b = mist.map { "\($0["f"] ?? "")\($0["s"] ?? "")" }; guard a != b else { return }; mist = m; if on { push() } }
    private func adjusted(_ P0: [String: Any]) -> [String: Any] {
        var P = P0
        if let mist { P["mist"] = mist }
        guard !adj.isEmpty else { return P }
        for (k, v) in adj {
            switch k {
            case "temp", "con", "sat", "exp": P[k] = (FilmParams.num(P[k]) ?? 0) + v
            case "grain": P[k] = (FilmParams.num(P[k]) ?? 0.5) * v
            case "hal": P[k] = (FilmParams.num(P[k]) ?? 1) * v
            default: break
            }
        }
        return P
    }
    /// úpravy fotky pro spoušť v appce (jako webové liveP); nil = stav z webu ještě nepřišel
    func liveP(eb: Double) -> [String: Any]? { guard on else { return nil }; var s = st; s.eb = eb; var P = adjusted(CamParams.liveP(s)); P["expc"] = FilmParams.num(P["exp"]) ?? 0; return P } // expc = expozice hned po vyfocení (Look)

    private func push() {
        let P = adjusted(CamParams.camParams(st))
        let isoN = st.iso == "A" ? CamParams.filmIso(st.film) : (Double(st.iso) ?? 400)
        guard var U = FilmParams.uniforms(P, w: w, h: h, iso: isoN, seed: 7, hasE: true, zoom: zoom) else {
            on = false; lastKey = ""; Ladeni.log("hodnoty hledáčku ve Swiftu: film \(st.film) neumí → web"); failed?(st.film); return
        }
        var u = U["u"] as? [String: Any] ?? [:]
        u["uZeb"] = zeb
        U["u"] = u
        U["bw"] = st.bias
        guard let d = try? JSONSerialization.data(withJSONObject: U, options: [.sortedKeys]) else { return }
        let key = String(decoding: d, as: UTF8.self)
        if key == lastKey { return }
        lastKey = key
        apply?(U)
    }
}
