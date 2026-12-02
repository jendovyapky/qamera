import Foundation

/* Světlo dnes bez webu (krok 5 k appce bez webu): přepis webových sunPos / sunAlt / sunDay. Stejná matematika jako web
   (CI porovnává ios/Tests/suncases.json z tools/pw/tsunc.js). Poloha = uložená z „Upřesnit polohou“ (zaokrouhlená, jen v zařízení,
   QStore 'geo'), jinak odhad podle časového pásma. */
struct SunDay {
    var t0: Double
    var alt: [Double]
    var blueAm: [Double?], goldAm: [Double?], goldPm: [Double?], bluePm: [Double?]
    var rise: Double?, set: Double?
}

enum SunCalc {
    struct Pos { var lat: Double, lng: Double, gps: Bool, name: String }
    static let tzpos: [String: (Double, Double, String)] = [
        "Europe/Prague": (50.08, 14.43, "Praha"), "Europe/Bratislava": (48.15, 17.11, "Bratislava"), "Europe/Vienna": (48.21, 16.37, "Vídeň"),
        "Europe/Berlin": (52.52, 13.4, "Berlín"), "Europe/Warsaw": (52.23, 21.01, "Varšava"), "Europe/Budapest": (47.5, 19.04, "Budapešť"),
        "Europe/London": (51.51, -0.13, "Londýn"), "Europe/Paris": (48.86, 2.35, "Paříž"), "Europe/Rome": (41.9, 12.5, "Řím"),
        "Europe/Madrid": (40.42, -3.7, "Madrid"), "America/New_York": (40.71, -74.01, "New York"), "America/Los_Angeles": (34.05, -118.24, "Los Angeles"),
    ]
    static func pos() -> Pos {
        if let g = QStore.shared.get("geo") as? [Any], g.count >= 2, let a = FilmParams.num(g[0]), let b = FilmParams.num(g[1]) {
            return Pos(lat: a, lng: b, gps: true, name: "")
        }
        if let t = tzpos[TimeZone.current.identifier] { return Pos(lat: t.0, lng: t.1, gps: false, name: t.2) }
        return Pos(lat: 48, lng: Double(TimeZone.current.secondsFromGMT()) / 60 / 4, gps: false, name: "časové pásmo")
    }
    /// výška Slunce nad obzorem ve stupních (ms od 1970)
    static func alt(_ ms: Double, _ lat: Double, _ lng: Double) -> Double {
        let R = Double.pi / 180, d = (ms - 946728000000) / 864e5, M = R * (357.5291 + 0.98560028 * d)
        let L = M + R * (1.9148 * sin(M) + 0.02 * sin(2 * M) + 0.0003 * sin(3 * M)) + R * 102.9372 + Double.pi, e = R * 23.4397
        let dec = asin(sin(L) * sin(e)), ra = atan2(sin(L) * cos(e), cos(L)), H = R * (280.16 + 360.9856235 * d) + R * lng - ra
        return asin(sin(R * lat) * sin(dec) + cos(R * lat) * cos(dec) * cos(H)) / R
    }
    /// den po minutách od t0 (místní půlnoc): průchody výškami → časy událostí (v polárním dni / noci událost chybí)
    static func day(t0: Double, lat: Double, lng: Double) -> SunDay {
        var a = [Double](); a.reserveCapacity(1441)
        for i in 0...1440 { a.append(alt(t0 + Double(i) * 6e4, lat, lng)) }
        func cross(_ h: Double, _ up: Bool) -> Double? {
            for i in 1...1440 where up ? (a[i - 1] < h && a[i] >= h) : (a[i - 1] > h && a[i] <= h) {
                return t0 + (Double(i - 1) + (h - a[i - 1]) / (a[i] - a[i - 1])) * 6e4
            }
            return nil
        }
        return SunDay(t0: t0, alt: a, blueAm: [cross(-6, true), cross(-4, true)], goldAm: [cross(-4, true), cross(6, true)],
                      goldPm: [cross(6, false), cross(-4, false)], bluePm: [cross(-4, false), cross(-6, false)],
                      rise: cross(-0.833, true), set: cross(-0.833, false))
    }
    static func day(_ date: Date, _ p: Pos) -> SunDay {
        day(t0: Calendar.current.startOfDay(for: date).timeIntervalSince1970 * 1000, lat: p.lat, lng: p.lng)
    }
    private static let fmt: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "cs_CZ"); f.dateFormat = "H:mm"; return f }()
    static func hm(_ ms: Double?) -> String { ms.map { fmt.string(from: Date(timeIntervalSince1970: $0 / 1000)) } ?? "–" }
    static func range(_ r: [Double?]) -> String {
        if let a = r[0], let b = r[1] { return "\(hm(a))–\(hm(b))" }
        return "–"
    }
}
