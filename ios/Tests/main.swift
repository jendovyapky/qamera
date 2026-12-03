import Foundation

// Porovná FilmParams.uniforms (Swift) s hodnotami z webu (unicases.json, tools/pw/genfilm.js).
//   swiftc ios/Sources/FilmParams.swift ios/Sources/FilmData.swift ios/Sources/CamParams.swift ios/Tests/main.swift -o unitest && ./unitest ios/Tests/unicases.json . ios/Tests/camcases.json
let args = CommandLine.arguments
let casesPath = args.count > 1 ? args[1] : "ios/Tests/unicases.json"
let repo = args.count > 2 ? args[2] : "."
FilmParams.lutExists = { FileManager.default.fileExists(atPath: repo + "/" + $0) }
guard let data = FileManager.default.contents(atPath: casesPath),
      let cases = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { print("nejde načíst \(casesPath)"); exit(2) }

func flat(_ v: Any?) -> [Double]? {
    if let a = v as? [Any] { return a.compactMap { FilmParams.num($0) } }
    if let d = FilmParams.num(v) { return [d] }
    if let b = v as? Bool { return [b ? 1 : 0] }
    return nil
}
var bad = 0, worst = 0.0
for (i, c) in cases.enumerated() {
    let P = c["P"] as? [String: Any] ?? [:], w = Int(FilmParams.num(c["w"]) ?? 1200), h = Int(FilmParams.num(c["h"]) ?? 1600)
    let film = P["film"] as? String ?? "?"
    let iso = FilmParams.num(FilmParams.film(film)?["iso"]) ?? 400
    let got = FilmParams.uniforms(P, w: w, h: h, iso: FilmParams.num(c["iso"]) ?? (iso == 0 ? 400 : iso), seed: 7, hasE: (c["hasE"] as? Bool) ?? false, zoom: FilmParams.num(c["zoom"]) ?? 1)
    let exp = c["out"] as? [String: Any]
    var msgs: [String] = []
    if (exp == nil) != (got == nil) { msgs.append("null: web \(exp == nil) swift \(got == nil)") }
    if let exp, let got {
        if (exp["lut"] as? String) != (got["lut"] as? String) { msgs.append("lut web \(exp["lut"] ?? "nil") swift \(got["lut"] ?? "nil")") }
        if (exp["curve"] as? String) != (got["curve"] as? String) { msgs.append("křivka se liší") }
        let eu = exp["u"] as? [String: Any] ?? [:], gu = got["u"] as? [String: Any] ?? [:]
        for (k, v) in eu.sorted(by: { $0.key < $1.key }) {
            guard let a = flat(v) else { continue }
            guard let b = flat(gu[k]) else { msgs.append("\(k) chybí"); continue }
            if a.count != b.count { msgs.append("\(k) délka \(a.count)×\(b.count)"); continue }
            for j in 0..<a.count {
                let d = abs(a[j] - b[j]), tol = 1e-5 * max(1, abs(a[j]))
                worst = max(worst, d / max(1, abs(a[j])))
                if d > tol || a[j].isNaN != b[j].isNaN { msgs.append("\(k)[\(j)] web \(a[j]) swift \(b[j])"); break }
            }
        }
    }
    if !msgs.isEmpty { bad += 1; print("✗ #\(i) \(film) \(w)×\(h): " + msgs.prefix(8).joined(separator: "; ")) }
}
print("případy \(cases.count), chybné \(bad), největší relativní rozdíl \(worst)")

// nastavení foťáku (CamParams.camParams / liveP) × web camParams / liveP (camcases.json)
func same(_ a: Any?, _ b: Any?) -> Bool {
    let na = a == nil || a is NSNull, nb = b == nil || b is NSNull
    if na || nb { return na && nb }
    if let x = a as? String { return x == (b as? String) }
    if let x = a as? [String: Any] { guard let y = b as? [String: Any] else { return false }; return Set(x.keys).union(y.keys).allSatisfy { same(x[$0], y[$0]) } }
    if let x = a as? [Any] { guard let y = b as? [Any], x.count == y.count else { return false }; return zip(x, y).allSatisfy { same($0, $1) } }
    if let x = FilmParams.num(a), let y = FilmParams.num(b) { return abs(x - y) <= 1e-9 * max(1, abs(x)) }
    if let x = a as? Bool { return x == (b as? Bool) }
    return false
}
var camBad = 0, camN = 0
if args.count > 3, let cd = FileManager.default.contents(atPath: args[3]), let cc = (try? JSONSerialization.jsonObject(with: cd)) as? [[String: Any]] {
    for (i, c) in cc.enumerated() {
        let st = c["st"] as? [String: Any] ?? [:]
        var s = CamState()
        s.film = st["film"] as? String ?? "P400"; s.ev = FilmParams.num(st["ev"]) ?? 0; s.bias = FilmParams.num(st["bias"]) ?? 0; s.eb = FilmParams.num(st["eb"])
        s.iso = st["iso"] as? String ?? "A"; s.fmt = st["fmt"] as? String ?? "full"
        s.live = st["live"] as? Bool ?? true; s.nat = st["nat"] as? Bool ?? true; s.nlog = st["nlog"] as? Bool ?? true; s.aplcam = st["aplcam"] as? Bool ?? true
        s.awb = (st["awb"] as? [Any])?.compactMap { FilmParams.num($0) }; s.recipe = st["recipe"] as? [String: Any]
        if let x = st["camSet"] as? [String: Any] { s.camSet[s.film] = x }
        if let x = st["myDef"] as? [String: Any] { s.myDef[s.film] = x }
        camN += 1
        let a = CamParams.camParams(s), l = CamParams.liveP(s)
        var msg: [String] = []
        for (name, got, exp) in [("cam", a, c["cam"] as? [String: Any] ?? [:]), ("live", l, c["live"] as? [String: Any] ?? [:])] {
            for k in Set(got.keys).union(exp.keys).sorted() where !same(got[k], exp[k]) { msg.append("\(name).\(k) web \(exp[k] ?? "–") swift \(got[k] ?? "–")") }
        }
        if !msg.isEmpty { camBad += 1; print("✗ foťák #\(i) \(s.film): " + msg.prefix(6).joined(separator: "; ")) }
    }
    print("foťák případy \(camN), chybné \(camBad), formáty \(CamParams.data.formats.count), filmy \(CamParams.data.meta.count)")
}
// výběr filmu ve foťáku (CamSheet.sheet) × web ncFilmOf (sheetcases.json)
var shBad = 0, shN = 0
if args.count > 4, let sd = FileManager.default.contents(atPath: args[4]), let sc = (try? JSONSerialization.jsonObject(with: sd)) as? [[String: Any]] {
    for (i, c) in sc.enumerated() {
        let inp = c["in"] as? [String: Any] ?? [:]
        var s = SheetIn()
        s.film = inp["film"] as? String ?? "P400"; s.iso = inp["iso"] as? String ?? "A"; s.fmt = inp["fmt"] as? String ?? "full"; s.klip = inp["klip"] as? Bool ?? false
        s.fav = inp["fav"] as? [String] ?? []; s.hidden = inp["hidden"] as? [String] ?? []
        s.camSet = inp["camSet"] as? [String: [String: Any]] ?? [:]; s.myDef = inp["myDef"] as? [String: [String: Any]] ?? [:]
        s.scans = inp["scans"] as? [[String: Any]] ?? []
        FilmParams.addFilms(s.scans)
        shN += 1
        let got = CamSheet.sheet(s) ?? [:], exp = c["out"] as? [String: Any] ?? [:]
        var msg: [String] = []
        for k in Set(got.keys).union(exp.keys).sorted() where !same(got[k], exp[k]) {
            if let a = got[k] as? [Any], let b = exp[k] as? [Any] {
                if a.count != b.count { msg.append("\(k) délka swift \(a.count) web \(b.count)"); continue }
                for j in 0..<a.count where !same(a[j], b[j]) { msg.append("\(k)[\(j)] web \(b[j]) swift \(a[j])"); break }
            } else { msg.append("\(k) web \(exp[k] ?? "–") swift \(got[k] ?? "–")") }
        }
        if !msg.isEmpty { shBad += 1; print("✗ výběr filmu #\(i) \(s.film): " + msg.prefix(6).joined(separator: "; ")) }
    }
    print("výběr filmu případy \(shN), chybné \(shBad)")
}
// jádro foťáku (CamCore) × web cMode / cPath / cStrip / cShut / cModeApply / cStep (corecases.json)
var coBad = 0, coN = 0
if args.count > 5, let cd = FileManager.default.contents(atPath: args[5]), let cc = (try? JSONSerialization.jsonObject(with: cd)) as? [[String: Any]] {
    for (i, c) in cc.enumerated() {
        let st = CoreSt(c["st"] as? [String: Any] ?? [:]), rt = CoreRt(c["rt"] as? [String: Any] ?? [:]), exp = c["out"] as? [String: Any] ?? [:]
        coN += 1
        var ap: [String: Any] = [:]
        for m in CamCore.modesAll { if let r = CamCore.modeApply(st, rt, m) { ap[m] = ["st": r.st.dict, "lost": r.lost] } else { ap[m] = NSNull() } }
        var sp: [String: Any] = [:]
        for k in ["fmt", "time", "slow", "q", "len"] {
            sp[k + "+"] = CamCore.step(st, k, 1)?.dict ?? NSNull(); sp[k + "-"] = CamCore.step(st, k, -1)?.dict ?? NSNull(); sp[k + "0"] = CamCore.set(st, k, 0)?.dict ?? NSNull()
        }
        let got: [String: Any] = ["mode": CamCore.mode(st, rt), "modes": CamCore.modes(rt), "path": CamCore.path(st, rt), "strip": CamCore.strip(st, rt),
                                  "shut": CamCore.shut(st, rt), "push": CamCore.push(st), "apply": ap, "step": sp]
        var msg: [String] = []
        for k in Set(got.keys).union(exp.keys).sorted() where !same(got[k], exp[k]) {
            if let a = got[k] as? [String: Any], let b = exp[k] as? [String: Any] {
                for kk in Set(a.keys).union(b.keys).sorted() where !same(a[kk], b[kk]) { msg.append("\(k).\(kk) web \(b[kk] ?? "–") swift \(a[kk] ?? "–")"); break }
            } else { msg.append("\(k) web \(exp[k] ?? "–") swift \(got[k] ?? "–")") }
        }
        if !msg.isEmpty { coBad += 1; print("✗ jádro foťáku #\(i): " + msg.prefix(4).joined(separator: "; ")) }
    }
    print("jádro foťáku případy \(coN), chybné \(coBad)")
}
// parametry klipu (ClipParams) × web clipParams (clipcases.json)
var clBad = 0, clN = 0
if args.count > 6, let cd = FileManager.default.contents(atPath: args[6]), let co = (try? JSONSerialization.jsonObject(with: cd)) as? [String: Any] {
    if let own = co["own"] as? [String: Any] { FilmParams.addFilms([own]) }
    for (i, c) in ((co["cases"] as? [[String: Any]]) ?? []).enumerated() {
        let P = c["P"] as? [String: Any] ?? [:], exp = c["out"] as? [String: Any] ?? [:]
        let got = ClipParams.params(P, iso: FilmParams.num(c["iso"]) ?? 0, apl: FilmParams.num(c["apl"]) ?? 0)
        clN += 1
        let msg = Set(got.keys).union(exp.keys).sorted().filter { !same(got[$0], exp[$0]) }.map { "\($0) web \(exp[$0] ?? "–") swift \(got[$0] ?? "–")" }
        if !msg.isEmpty { clBad += 1; print("✗ klip #\(i) \(P["film"] ?? "?"): " + msg.prefix(4).joined(separator: "; ")) }
    }
    print("klip případy \(clN), chybné \(clBad)")
}
// Pomůcky (CamPop) × web cPop (popcases.json z tools/pw/tpop.js)
var poBad = 0, poN = 0
if args.count > 7, let cd = FileManager.default.contents(atPath: args[7]), let pc = (try? JSONSerialization.jsonObject(with: cd)) as? [[String: Any]] {
    for (i, c) in pc.enumerated() {
        let st = CoreSt(c["st"] as? [String: Any] ?? [:]), rt = CoreRt(c["rt"] as? [String: Any] ?? [:]), x = PopX(c["x"] as? [String: Any] ?? [:])
        let got = CamPop.pop(st, rt, x), exp = c["pop"] as? [Any] ?? []
        poN += 1
        if !same(got, exp) {
            poBad += 1
            let d = zip(got, exp).enumerated().first { !same($0.element.0, $0.element.1) }
            print("✗ Pomůcky #\(i): řádků swift \(got.count) web \(exp.count)" + (d.map { "; řádek \($0.offset) swift \($0.element.0) web \($0.element.1)" } ?? ""))
        }
    }
    print("Pomůcky případy \(poN), chybné \(poBad)")
}
// Světlo dnes (SunCalc) × web sunDay (suncases.json z tools/pw/tsunc.js); časy v ms, tolerance 1 ms
var suBad = 0, suN = 0
if args.count > 8, let sd = FileManager.default.contents(atPath: args[8]), let sc = (try? JSONSerialization.jsonObject(with: sd)) as? [[String: Any]] {
    func t(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue }
    func eq(_ a: Double?, _ b: Any?) -> Bool { let e = t(b); return a == nil ? e == nil : (e != nil && abs(a! - e!) <= 1) }
    for (i, c) in sc.enumerated() {
        let D = SunCalc.day(t0: t(c["t0"]) ?? 0, lat: t(c["lat"]) ?? 0, lng: t(c["lng"]) ?? 0)
        var ok = eq(D.rise, c["rise"]) && eq(D.set, c["set"])
        for (k, r) in [("blueAm", D.blueAm), ("goldAm", D.goldAm), ("goldPm", D.goldPm), ("bluePm", D.bluePm)] {
            let e = c[k] as? [Any] ?? []; ok = ok && e.count == 2 && eq(r[0], e[0]) && eq(r[1], e[1])
        }
        for p in c["alt"] as? [[Any]] ?? [] { if let j = t(p[0]), let v = t(p[1]), abs(D.alt[Int(j)] - v) > 1e-9 { ok = false } }
        suN += 1
        if !ok { suBad += 1; print("✗ Slunce #\(i) lat \(c["lat"] ?? "") východ swift \(D.rise ?? -1) web \(c["rise"] ?? "nil")") }
    }
    print("Slunce případy \(suN), chybné \(suBad)")
}
// Hledání podle barvy (ColorSearch) × web ciOf / autoTol / colMatches / colName (colcases.json z tools/pw/tcol.js)
var coLBad = 0, coLN = 0
if args.count > 9, let cd = FileManager.default.contents(atPath: args[9]), let cc = (try? JSONSerialization.jsonObject(with: cd)) as? [String: Any] {
    func cn(_ v: Any?) -> Double { (v as? NSNumber)?.doubleValue ?? 0 }
    let imgs: [[Any]] = (cc["imgs"] as? [[Any]]) ?? [], cis: [[String: Any]] = (cc["cis"] as? [[String: Any]]) ?? []
    var got: [ColIdx] = []
    for (i, d) in imgs.enumerated() {
        let g = ColorSearch.ci(d.map { UInt8(cn($0)) }); got.append(g); coLN += 1
        let e = cis[i]
        let hbA: [Any] = (e["hb"] as? [Any]) ?? [], sbA: [Any] = (e["sb"] as? [Any]) ?? [], nbA: [Any] = (e["nb"] as? [Any]) ?? []
        let eh: [Double] = hbA.map { cn($0) }, es: [Double] = sbA.map { cn($0) }, en: [Double] = nbA.map { cn($0) }
        var ok = eh.count == 36 && es.count == 36 && en.count == 3
        if ok { for k in 0..<36 { let a1: Double = abs(Double(g.hb[k]) - eh[k]), a2: Double = abs(Double(g.sb[k]) - es[k]); if a1 > 1e-9 || a2 > 1e-9 { ok = false } } }
        if ok { for k in 0..<3 { let a3: Double = abs(g.nb[k] - en[k]); if a3 > 1e-9 { ok = false } } }
        if !ok { coLBad += 1; print("✗ Barva otisk #\(i)") }
    }
    for (i, m) in (cc["mt"] as? [[String: Any]] ?? []).enumerated() {
        let c = m["C"] as? [String: Any] ?? [:]
        let C = c["n"] != nil ? QColor(n: Int(cn(c["n"]))) : QColor(h: cn(c["h"]), s: cn(c["s"]))
        let o = ColorSearch.matches(got.map { Optional($0) }, C), s4 = ColorSearch.matches(got.prefix(4).map { Optional($0) }, C)
        let oA: [Any] = (m["order"] as? [Any]) ?? [], sA: [Any] = (m["sub"] as? [Any]) ?? []
        let eo: [Int] = oA.map { Int(cn($0)) }, es: [Int] = sA.map { Int(cn($0)) }
        var ok = o == eo && s4 == es && ColorSearch.name(C) == (m["name"] as? String ?? "")
        if C.n == nil { ok = ok && abs(ColorSearch.autoTol(C) - cn(m["tol"])) < 1e-9 }
        coLN += 1
        if !ok { coLBad += 1; print("✗ Barva hledání #\(i) \(ColorSearch.name(C)): swift \(o) web \(eo)") }
    }
    print("Barva případy \(coLN), chybné \(coLBad)")
}
exit(bad == 0 && camBad == 0 && shBad == 0 && coBad == 0 && clBad == 0 && poBad == 0 && suBad == 0 && coLBad == 0 ? 0 : 1)
