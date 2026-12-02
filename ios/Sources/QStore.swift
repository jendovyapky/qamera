import Foundation

/* Zrcadlo nastavení foťáku z webu (store.set → {kind:'store', k, v}, při startu {all}) v UserDefaults – krok k foťáku bez webu:
   appka zná vybraný film, oblíbené, skryté, nastavení filmů, tvoje výchozí, vlastní filmy, recepty a přepínače foťáku.
   Zatím jen čte (web zůstává hlavní); až foťák poběží bez webu, bude QStore zdroj pravdy. Jen hlavní vlákno. */
final class QStore {
    static let shared = QStore()
    private let ud = UserDefaults.standard
    var onChange: ((String) -> Void)?

    func get(_ k: String) -> Any? {
        guard let d = ud.data(forKey: "qs." + k) else { return nil }
        return try? JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed])
    }
    func set(_ k: String, _ v: Any?) {
        if v == nil || v is NSNull { ud.removeObject(forKey: "qs." + k) }
        else if let d = try? JSONSerialization.data(withJSONObject: v!, options: [.fragmentsAllowed]) { ud.set(d, forKey: "qs." + k) }
        if k == "scans", let s = v as? [[String: Any]] { FilmParams.addFilms(s) }
        onChange?(k)
    }
    func setAll(_ all: [String: Any]) {
        for (k, v) in all {
            if let d = try? JSONSerialization.data(withJSONObject: v, options: [.fragmentsAllowed]) { ud.set(d, forKey: "qs." + k) }
            if k == "scans", let s = v as? [[String: Any]] { FilmParams.addFilms(s) }
        }
        onChange?("*")
    }
    /// stav výběru filmu doplněný o uložené nastavení
    func sheetIn(_ b: SheetIn) -> SheetIn {
        var i = b
        i.fav = get("fav") as? [String] ?? []
        i.hidden = get("hiddenFilms") as? [String] ?? []
        i.camSet = get("camSet") as? [String: [String: Any]] ?? [:]
        i.myDef = get("myDef") as? [String: [String: Any]] ?? [:]
        i.scans = get("scans") as? [[String: Any]] ?? []
        return i
    }
}
