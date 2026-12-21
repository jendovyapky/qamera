import Foundation

/* Hodnoty filmového shaderu (FilmShader.metal) počítané ve Swiftu – přepis Engine.render + shaderUni z webu, ať appka nepotřebuje web.
   Stejná čísla jako web: data filmů jsou vygenerovaná z webu (FilmData.swift, tools/pw/genfilm.js) a CI porovná výsledek s webem
   na sadě úprav (ios/Tests/unicases.json, ios/Tests/main.swift). Vrací nil, když nastavení potřebuje něco, co shader v Metalu neumí
   (IR, Styl, vintage blesk, Fusion, stará záře, Film scan) – jako shaderUni ve webu. Jen Foundation (test běží i mimo appku). */
enum FilmParams {
    struct DB {
        var films: [String: [String: Any]]
        let grains: [String: [String: Any]]
        let ffmt: [String: [String: Any]]
        let lfs: [String: Any]
        let scanOk: Set<String>
        let labk: Double
        let slides: Set<String>
        let def: [String: Any]
    }
    static var db: DB = {
        let o = (try? JSONSerialization.jsonObject(with: Data(FilmData.json.utf8))) as? [String: Any] ?? [:]
        return DB(films: o["films"] as? [String: [String: Any]] ?? [:], grains: o["grains"] as? [String: [String: Any]] ?? [:],
                  ffmt: o["ffmt"] as? [String: [String: Any]] ?? [:], lfs: o["lfs"] as? [String: Any] ?? [:],
                  scanOk: Set(o["scanOk"] as? [String] ?? []), labk: num(o["labk"]) ?? 0.7, slides: Set(o["slides"] as? [String] ?? []),
                  def: o["def"] as? [String: Any] ?? [:])
    }()
    /// vlastní filmy uživatele (varianty „Uložit jako film“) – definice jako ve webu
    // vlastní filmy zvlášť pod zámkem: náhledy na pozadí čtou filmy, zatímco hlavní vlákno ukládá nový (db.films se po startu nemění)
    private static var extra: [String: [String: Any]] = [:]
    private static let extraLock = NSLock()
    static func addFilms(_ defs: [[String: Any]]) {
        extraLock.lock(); defer { extraLock.unlock() }
        for f in defs { if let c = f["code"] as? String, db.films[c] == nil, extra[c] == nil { extra[c] = f } }
    }
    /// existuje soubor LUT (cesta jako ve webu, např. luts/log/P400.png)? V appce z balíčku Web/, v testu z repozitáře.
    static var lutExists: (String) -> Bool = { p in
        guard let r = Bundle.main.resourceURL else { return false }
        return FileManager.default.fileExists(atPath: r.appendingPathComponent("Web/" + p).path)
    }
    private static var lutCache: [String: Bool] = [:]
    private static let lock = NSLock()
    static func has(_ p: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if let v = lutCache[p] { return v }
        let v = lutExists(p); lutCache[p] = v; return v
    }

    // MARK: pomocné (sémantika JS: `a || b` = b při 0 / null, `a ?? b` = b jen při null)
    static func num(_ v: Any?) -> Double? {
        if v == nil || v is NSNull { return nil }
        if let d = v as? Double { return d }
        if let n = v as? NSNumber { return n.doubleValue }
        if let i = v as? Int { return Double(i) }
        return nil
    }
    private static func or(_ v: Any?, _ d: Double) -> Double { let x = num(v) ?? 0; return x != 0 && !x.isNaN ? x : d }
    private static func nz(_ v: Any?, _ d: Double) -> Double { num(v) ?? d }
    private static func truthy(_ v: Any?) -> Bool {
        if v == nil || v is NSNull { return false }
        if let b = v as? Bool { return b }
        if let d = num(v) { return d != 0 && !d.isNaN }
        if let s = v as? String { return !s.isEmpty }
        return true
    }
    private static func v3(_ v: Any?, _ d: [Double]) -> [Double] {
        guard let a = v as? [Any], a.count >= 3 else { return d }
        return (0..<3).map { num(a[$0]) ?? 0 }
    }
    private static func clamp(_ x: Double, _ a: Double, _ b: Double) -> Double { min(b, max(a, x)) }
    private static func f32(_ x: Double) -> Double { Double(Float(x)) } // monoCurve ve webu vrací Float32Array
    private static func jsRound(_ x: Double) -> Double { (x + 0.5).rounded(.down) }
    static func film(_ c: String?) -> [String: Any]? {
        guard let c else { return nil }
        if let f = db.films[c] { return f }
        extraLock.lock(); defer { extraLock.unlock() }
        return extra[c]
    }

    /// monotónní kubická interpolace → 256 hodnot (monoCurve ve webu)
    static func monoCurve(_ pts0: [[Double]]) -> [Double] {
        let p = pts0.filter { $0.count >= 2 }.sorted { $0[0] < $1[0] }, n = p.count
        var out = [Double](repeating: 0, count: 256)
        guard n >= 2 else { return (0..<256).map { Double($0) / 255 } }
        var dx = [Double](repeating: 0, count: n), dy = [Double](repeating: 0, count: n), m = [Double](repeating: 0, count: n)
        for i in 0..<(n - 1) { let d = p[i + 1][0] - p[i][0]; dx[i] = d != 0 ? d : 1e-6; dy[i] = (p[i + 1][1] - p[i][1]) / dx[i] }
        m[0] = dy[0]; m[n - 1] = dy[n - 2]
        if n > 2 { for i in 1..<(n - 1) { m[i] = dy[i - 1] * dy[i] <= 0 ? 0 : 3 * (dx[i - 1] + dx[i]) / ((2 * dx[i] + dx[i - 1]) / dy[i - 1] + (dx[i] + 2 * dx[i - 1]) / dy[i]) } }
        for k in 0..<256 {
            let x = Double(k) / 255; var i = 0
            while i < n - 2 && x > p[i + 1][0] { i += 1 }
            if x <= p[0][0] { out[k] = Double(Float(p[0][1])); continue }
            if x >= p[n - 1][0] { out[k] = Double(Float(p[n - 1][1])); continue }
            let h = dx[i], t = (x - p[i][0]) / h, t2 = t * t, t3 = t2 * t
            out[k] = f32(clamp((2 * t3 - 3 * t2 + 1) * p[i][1] + (t3 - 2 * t2 + t) * h * m[i] + (-2 * t3 + 3 * t2) * p[i + 1][1] + (t3 - t2) * h * m[i + 1], 0, 1))
        }
        return out
    }
    /// křivka jako textura 256×1 RGBA v base64 (stejné bajty jako web: Uint8Array ořízne desetinná místa)
    static func curveB64(_ cv: [String: Any]) -> String {
        func pts(_ k: String) -> [[Double]] { ((cv[k] as? [Any]) ?? []).compactMap { a in (a as? [Any]).map { $0.compactMap { num($0) } } } }
        let m = monoCurve(pts("rgb")), cr = monoCurve(pts("r")), cg = monoCurve(pts("g")), cb = monoCurve(pts("b"))
        func at(_ a: [Double], _ v: Double) -> Double { a[Int(clamp(jsRound(v * 255), 0, 255))] }
        var d = [UInt8](repeating: 255, count: 1024)
        for i in 0..<256 { let v = m[i]
            d[i * 4] = UInt8(clamping: Int(at(cr, v) * 255)); d[i * 4 + 1] = UInt8(clamping: Int(at(cg, v) * 255)); d[i * 4 + 2] = UInt8(clamping: Int(at(cb, v) * 255)) }
        return Data(d).base64EncodedString()
    }
    static func hue2rgb(_ g: [Double]) -> [Double] {
        let a = g.count > 0 ? g[0] : 0, amt = g.count > 1 ? g[1] : 0
        return [cos(a), cos(a - 2.094), cos(a + 2.094)].map { $0 * amt * 0.09 }
    }
    /// recept jako film: vzhled navíc k úpravám × síla filmu (applyLook)
    static func applyLook(_ P: [String: Any], _ f: [String: Any], _ k: Double) -> [String: Any] {
        guard let L = f["look"] as? [String: Any], k != 0 else { return P }
        var Q = P
        for n in ["exp", "temp", "tint", "con", "sat", "fade"] { if truthy(L[n]) { Q[n] = nz(P[n], 0) + (num(L[n]) ?? 0) * k } }
        if L["hsl"] != nil && !(L["hsl"] is NSNull), let ph = P["hsl"] as? [Any] {
            let lh = L["hsl"]
            Q["hsl"] = ph.enumerated().map { (i, v) -> [Double] in
                let row = ((v as? [Any]) ?? []).map { num($0) ?? 0 }, lr = (((lh as? [Any]).flatMap { i < $0.count ? $0[i] : nil } ?? (lh as? [String: Any])?[String(i)]) as? [Any])?.map { num($0) ?? 0 } ?? []
                return row.enumerated().map { (j, x) in x + (j < lr.count ? lr[j] : 0) * k }
            }
        }
        if let lg = L["grade"] as? [String: Any], let pg = P["grade"] as? [String: Any] {
            var G: [String: [Double]] = [:]
            for n in ["sh", "mid", "hi"] {
                let a = ((pg[n] as? [Any]) ?? []).map { num($0) ?? 0 }, b = ((lg[n] as? [Any]) ?? [0, 0]).map { num($0) ?? 0 }
                let a0 = a.count > 0 ? a[0] : 0, a1 = a.count > 1 ? a[1] : 0, b0 = b.count > 0 ? b[0] : 0, b1 = b.count > 1 ? b[1] : 0
                let x = cos(a0) * a1 + cos(b0) * b1 * k, y = sin(a0) * a1 + sin(b0) * b1 * k
                G[n] = [atan2(y, x), hypot(x, y)]
            }
            Q["grade"] = G
        }
        return Q
    }
    /// halation z podložky podle protihalační vrstvy (negHal)
    static func negHal(_ c: String) -> [Double] {
        let b = (film(c)?["base"] as? String) ?? c, k = (film(b)?["base"] as? String) ?? b
        if ["G200", "G200P", "UM400", "C200", "C200C", "SX400", "KC64"].contains(k) { return [0.08, 0.02, 0, 65] }
        if k.hasPrefix("V3-") || k.hasPrefix("VR200") { return [0.015, 0.005, 0, 50] }
        return [0.015, 0.005, 0, 65]
    }
    static func planckRgb(_ T0: Double) -> [Double] {
        let T = clamp(T0, 1700, 20000), t = 1e3 / T
        let x = T <= 4000 ? -0.2661239 * pow(t, 3) - 0.2343589 * t * t + 0.8776956 * t + 0.17991 : -3.0258469 * pow(t, 3) + 2.1070379 * t * t + 0.2226347 * t + 0.24039
        let y = T <= 2222 ? -1.1063814 * pow(x, 3) - 1.3481102 * x * x + 2.18555832 * x - 0.20219683
              : T <= 4000 ? -0.9549476 * pow(x, 3) - 1.37418593 * x * x + 2.09137015 * x - 0.16748867
              : 3.081758 * pow(x, 3) - 5.8733867 * x * x + 3.75112997 * x - 0.37001483
        let X = x / y, Z = (1 - x - y) / y
        return [3.2406 * X - 1.5372 - 0.4986 * Z, -0.9689 * X + 1.8758 + 0.0415 * Z, 0.0557 * X - 0.204 + 1.057 * Z]
    }
    static func filmWB(_ f0: [String: Any]) -> [Double]? {
        var f: [String: Any]? = f0
        for _ in 0..<3 { guard let ff = f, let b = ff["base"] as? String, let bf = film(b), (bf["code"] as? String) != (ff["code"] as? String) else { break }; f = bf }
        guard let ff = f, !truthy(ff["ir"]) else { return nil }
        let code = (ff["code"] as? String) ?? ""
        let tungsten = code.count >= 2 && code.last == "T" && code.dropLast().last?.isNumber == true
        return [tungsten ? 3200 : 5500, truthy(ff["bw"]) || db.slides.contains(code) ? 0 : db.labk]
    }
    static func wbGain(_ P: [String: Any]) -> [Double]? {
        guard let a = P["awb"] as? [Any], let a0 = num(a.first), a0 > 0, let fc = P["film"] as? String, fc != "NONE", let f = film(fc), let w = filmWB(f) else { return nil }
        let ma = 1e6 / a0, mf = 1e6 / w[0], p = planckRgb(a0), q = planckRgb(1e6 / (mf + w[1] * (ma - mf)))
        return (0..<3).map { clamp(p[$0] / q[$0], 0.3, 3) }
    }
    /// LUT je k dispozici jako ve webu (loadLuts: jen skutečné filmy, ne IR / Film scan / vlastní / recepty; ČB jen s log LUT)
    private static func lutOK(_ c: String) -> Bool {
        guard let f = film(c) else { return false }
        return !truthy(f["ir"]) && !truthy(f["scan"]) && (!truthy(f["bw"]) || truthy(f["lg"])) && !truthy(f["own"]) && !truthy(f["base"])
    }
    static func lutL(_ c: String) -> Bool { c == "C200O" ? has("luts/log/C200O.png") : lutOK(c) && has("luts/log/\(c).png") }
    static func lutD(_ c: String) -> Bool { guard lutOK(c), let f = film(c) else { return false }; return !(truthy(f["lg"]) || num(f["v2"]) == 4) && has("luts/\(c).png") }

    /// hodnoty shaderu jako shaderUni ve webu: { u: [název: hodnota], lut: cesta, curve: base64 } nebo nil
    /// mist filtr před objektivem: P.mist = {f: "glim" | "bpm" | "cine", s: síla v obchodních stupních 1/8…2} → (rodina, podíl rozptýleného světla) jako spektrafilm
    static let mistFams = ["glim", "bpm", "cine"]
    static func mistOf(_ P: [String: Any]) -> (Double, Double) {
        guard let m = P["mist"] as? [String: Any], let f = m["f"] as? String, let i = mistFams.firstIndex(of: f), let s = num(m["s"]), s > 0 else { return (0, 0) }
        let br = [0.125, 0.25, 0.5, 1, 2].map { log2($0) }, tf = [0.10, 0.20, 0.35, 0.55, 0.75], x = min(max(log2(s), br[0]), br[4])
        var t = tf[0]; for j in 0..<4 where x >= br[j] && x <= br[j + 1] { t = tf[j] + (tf[j + 1] - tf[j]) * (x - br[j]) / (br[j + 1] - br[j]) }
        return (Double(i + 1), min(0.99, t * [0.65, 0.75, 1.0][i]))
    }
    static func uniforms(_ P0: [String: Any], w: Int, h: Int, iso isoIn: Double? = nil, seed: Double = 7, hasE hasE0: Bool = false, zoom: Double = 1) -> [String: Any]? {
        var P = db.def; for (k, v) in P0 { P[k] = v }
        let hasE = hasE0 || (P0["_hl"] as? Bool ?? false) // fotka z foťáku / RAW: skutečná světla (mapa z inverze ramene) → záře jako v hledáčku
        let fcode = P["film"] as? String
        let f = film(fcode) ?? film("P400") ?? [:]
        let gtype = (P["gtype"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (film(fcode)?["g"] as? String) ?? "classic"
        guard let G = db.grains[gtype] else { return nil }
        if truthy(f["scan"]) { return nil } // Film scan (statistiky snímku) se nepřevádí
        let vm0 = f["vm"] as? [String: Any]
        if f["look"] != nil { P = applyLook(P, f, clamp(nz(P["str"], 1) * (vm0.map { or($0["str"], 1) } ?? 1), 0, 1)) }
        var u: [String: Any] = [:]
        let tf = or(P["tf"], 0)
        let curve = curveB64((P["curve"] as? [String: Any]) ?? [:])
        let fb = (f["base"] as? String) ?? (fcode ?? ""), fbF = film(fb) ?? [:]
        let fvP = or(P["fv"], 1), grv = or(P["grv"], 1)
        let bwL = truthy(fbF["bw"]) && truthy(fbF["lg"]) && grv >= 3 && lutL(fb)
        let fv: Double = (truthy(fbF["bw"]) ? bwL : ((fvP > 1 || truthy(fbF["v2"])) && lutL(fb))) ? 2 : 1
        let scP = (P["scan"] as? String) ?? ""
        let sc: String? = fv > 1 && (scP == "frontier" || scP == "noritsu") ? scP : nil
        let scL = sc != nil && db.scanOk.contains(fb) && has("luts/scan/\(sc!)/\(fb).png")
        let fbl = fv > 1 && fb == "C200" && fvP >= 4 && lutL("C200O") ? "C200O" : fb
        let L = scL || (fv > 1 ? lutL(fbl) : lutD(fbl))
        let lutPath: String? = L ? (scL ? "luts/scan/\(sc!)/\(fb).png" : fv > 1 ? "luts/log/\(fbl).png" : "luts/\(fbl).png") : nil
        u["uLut"] = L ? 1.0 : 0; u["uFV"] = fv
        let v2 = num(fbF["v2"]) ?? 0
        u["uNeg"] = fv > 1 && v2 != 0 && v2 != 4 && (v2 != 3 || fvP >= 3) ? 1.0 : 0
        u["uBWL"] = bwL ? 1.0 : 0
        let vflash = or(P["vflash"], 0)
        let iso = isoIn ?? nz(f["iso"], 400), isoK = (iso / 400).squareRoot()
        u["uExp"] = nz(P["exp"], 0); u["uTemp"] = nz(P["temp"], 0); u["uTint"] = nz(P["tint"], 0); u["uCon"] = nz(P["con"], 0); u["uSat"] = nz(P["sat"], 0)
        let vmStr = vm0.map { nz($0["str"], 1) } ?? 1, vmBloom = vm0.map { nz($0["bloom"], 1) } ?? 1, vmGrain = vm0.map { nz($0["grain"], 1) } ?? 1, vmGsize = vm0.map { nz($0["gsize"], 1) } ?? 1
        let k = fcode == "NONE" ? 0 : clamp(nz(P["str"], 1) * vmStr, 0, 1)
        u["uStr"] = k
        u["uFSoft"] = (num(P["fsoft"]) ?? num(f["fsoft"]) ?? 0) * k
        let pHal = nz(P["hal"], 1), fHal = nz(f["hal"], 0)
        u["uHal"] = pHal * fHal * k
        u["uBloom"] = nz(P["bloom"], 0) * vmBloom * k
        let fk = num((db.ffmt[(P["ffmt"] as? String) ?? ""] ?? db.ffmt["35"])?["k"]) ?? 1
        let nx = or(P["nexp"], 0), latG = 1 + 0.3 * max(-nx, 0) - 0.1 * max(nx, 0)
        let g2 = grv >= 2, gNeg = fv > 1 && v2 != 0 && (v2 != 3 || fvP >= 3)
        let fbw = truthy(f["bw"])
        let g3 = grv >= 3 && fv > 1 && L && (!fbw || bwL), gW = Double(w), gH = Double(h)
        let pGrain = nz(P["grain"], 0), pGsize = nz(P["gsize"], 1)
        let bq = bwL && truthy(P["bwg"]), gIs = bq ? isoK.squareRoot() : 0.84 + 0.16 * isoK, gIa = bq ? pow(isoK, 0.8) : 0.84 + 0.16 * isoK // ČB zrno podle citlivosti (bwg 1)
        let gNf = 4250 * gH / max(gW, gH) * fk / (pGsize * vmGsize) / gIs / max(zoom, 1e-3) // digitální zoom hledáčku: zrno zůstane stejně velké vůči obrazu
        let gNe = min(gNf, gH)
        let gA = g3 ? pGrain / 0.5 * vmGrain * gIa * k * latG * gNe / gNf * (bwL ? 1.7 : 1) : 0
        u["uGE"] = [0.232 * gA, 0.152 * gA, 0.208 * gA]; u["uGN"] = gNe; u["uGP"] = grv >= 4 ? 1.0 : 0
        let nv = or(P["nv"], 0) >= 1 && fv > 1 && L && (!fbw || bwL), nh = negHal(fb)
        u["uNV"] = nv ? 1.0 : 0; u["uUmF"] = 36000 * fk * gH / max(gW, gH); u["uNH"] = nh
        u["uHE"] = hasE ? 4.0 : 2; u["uDirA"] = nv ? k : 0; if nv { u["uHal"] = pHal * k }
        let Ga = nz(G["a"], 1), Gf = nz(G["f"], 1)
        u["uGrain"] = g3 ? 0 : pGrain * vmGrain * Ga * (g2 ? (0.74 + 0.16 * isoK) * (gNeg ? 0.7 : 0.85) : 0.6 + 0.4 * isoK) * k * latG / fk.squareRoot()
        u["uGFreq"] = 560 / (pGsize * vmGsize) * Gf / (g2 ? 0.86 + 0.24 * isoK : 0.72 + 0.38 * isoK) * fk
        let lf = (P["lf"] as? String) ?? ""
        let lt: [Double]? = (db.lfs[lf] as? [Any]).map { $0.map { num($0) ?? 1 } }
        let lw = v3(f["bw"], [0.2126, 0.7152, 0.0722]), wg = wbGain(P)
        let lv = (lt ?? [1, 1, 1]).enumerated().map { $0.element * (wg?[$0.offset] ?? 1) }, ln = lv[0] * lw[0] + lv[1] * lw[1] + lv[2] * lw[2]
        u["uLF"] = lt != nil || wg != nil ? lv.map { $0 / ln } : [1.0, 1, 1]
        u["uPol"] = lf == "POL" ? 1.0 : 0; u["uLat"] = nx; u["uHR"] = 1 / fk
        let gv = or(P["gv"], 2), hv = or(P["hv"], 1)
        u["uGV"] = gv; u["uEst"] = !hasE && hv >= 2 ? 1.0 : 0
        u["uApl"] = clamp(num(P["apl"]) ?? 0, -1, 1); u["uHV"] = hv; u["uFBlur"] = (P["ffmt"] as? String) == "half" ? 0.55 : 0
        u["uSeed"] = seed; u["uGSharp"] = nz(G["sh"], 1); u["uGChroma"] = nz(G["ch"], 0); u["uGClump"] = nz(G["cl"], 0); u["uGMot"] = nz(G["mot"], 0)
        u["uVig"] = nz(P["vig"], 0) * k; u["uFade"] = nz(P["fade"], 0); u["uSharp"] = nz(P["sharp"], 0); u["uShad"] = or(P["shad"], 0); u["uHil"] = or(P["hil"], 0)
        u["uChar"] = num(P["chr"]) ?? num(f["chr"]) ?? 0.6
        u["uBW"] = v3(f["bw"], [0, 0, 0]); u["uBTone"] = v3(f["tone"], [1, 1, 1]); u["uBToe"] = or(f["toe"], 0)
        u["uSh"] = v3(f["sh"], [0, 0, 0]); u["uHi"] = v3(f["hi"], [1, 1, 1]); u["uFCon"] = nz(f["con"], 1); u["uFSat"] = nz(f["sat"], 1); u["uFFade"] = nz(f["fade"], 0)
        u["uHsl"] = ((P["hsl"] as? [Any]) ?? []).flatMap { (($0 as? [Any]) ?? []).map { num($0) ?? 0 } }
        let g = (P["grade"] as? [String: Any]) ?? [:]
        func gr(_ n: String) -> [Double] { ((g[n] as? [Any]) ?? []).map { num($0) ?? 0 } }
        u["uGSh"] = hue2rgb(gr("sh")); u["uGMid"] = hue2rgb(gr("mid")); u["uGHi"] = hue2rgb(gr("hi"))
        u["uGlow"] = (num(P["glow"]) ?? num(f["gl"]) ?? 0.12) * k
        let ir = or(f["ir"], 0)
        let st = (P["style"] as? [String: Any])?["type"] as? String, sty = st == "dither" || st == "pixel"
        u["uTr"] = 0.0; u["uTrMs"] = [0.0, 0, 0]; u["uTrSs"] = [1.0, 1, 1]; u["uTrMr"] = [0.0, 0, 0]; u["uTrSr"] = [1.0, 1, 1]
        // masky lokálních úprav (jen nativní appka): P.mask = { subj | sky | bg: { exp, temp, sat, con } }
        let mk = (P["mask"] as? [String: Any]) ?? [:]
        func mv(_ n: String) -> [Double] { let m = (mk[n] as? [String: Any]) ?? [:]; return ["exp", "temp", "sat", "con"].map { nz(m[$0], 0) } }
        let ms = mv("subj"), mkv = mv("sky"), mb = mv("bg"), md = mv("depth")
        // světla / stíny v maskách: uMH = světla (předmět, obloha, pozadí, hloubka), uMW = stíny
        func mv2(_ k: String) -> [Double] { ["subj", "sky", "bg", "depth"].map { nz(((mk[$0] as? [String: Any]) ?? [:])[k], 0) } }
        let mh = mv2("hil"), mw = mv2("shad")
        u["uMk"] = (ms + mkv + mb + md + mh + mw).contains { $0 != 0 } ? 1.0 : 0; u["uMS"] = ms; u["uMK"] = mkv; u["uMB"] = mb; u["uMD"] = md
        u["uMH"] = mh; u["uMW"] = mw
        // co Metal neumí → nil (jako shaderUni)
        // infra, vintage blesk, tone fusion (mapa tfimg z appky) a stará záře gv 1 umí Metal taky; Styl (dither / pixel art) ne
        u["uIR"] = ir; u["uIRHue"] = or(f["irh"], 0); u["uVFlash"] = vflash; u["uTF"] = tf
        let (mf, mp) = mistOf(P); u["uMist"] = mf; u["uMistP"] = mp
        if sty { return nil }
        var r: [String: Any] = ["u": u, "curve": curve]
        if let lutPath { r["lut"] = lutPath }
        return r
    }
}
