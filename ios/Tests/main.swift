import Foundation

// Porovná FilmParams.uniforms (Swift) s hodnotami z webu (unicases.json, tools/pw/genfilm.js).
//   swiftc ios/Sources/FilmParams.swift ios/Sources/FilmData.swift ios/Tests/main.swift -o unitest && ./unitest ios/Tests/unicases.json .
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
    let got = FilmParams.uniforms(P, w: w, h: h, iso: iso == 0 ? 400 : iso, seed: 7, hasE: false)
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
exit(bad == 0 ? 0 : 1)
