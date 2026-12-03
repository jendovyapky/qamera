import UIKit
import UniformTypeIdentifiers

/* Sdílení vlastního filmu souborem: <KÓD>.qfilm = JSON {qamera: 1, film: definice} (základní film, look z Film scanu,
   násobky vm). Pošle se přes AirDrop / Zprávy / Soubory; otevření souboru v Qameře film přidá do vlastních filmů.
   Základ musí být vestavěný film (LUT je v appce), jinak se import odmítne. */
enum FilmShare {
    static let toast = Notification.Name("qamera.toast")
    static func say(_ t: String) { DispatchQueue.main.async { NotificationCenter.default.post(name: toast, object: t) } }

    static func share(_ code: String) {
        let scans = (QStore.shared.get("scans") as? [[String: Any]]) ?? []
        guard let f = scans.first(where: { ($0["code"] as? String) == code }) else { say("Film \(code) nejde sdílet"); return }
        var def = f; def["fav"] = nil
        guard let d = try? JSONSerialization.data(withJSONObject: ["qamera": 1, "film": def], options: [.prettyPrinted, .sortedKeys]) else { return }
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(code + ".qfilm")
        do { try d.write(to: u) } catch { say("Soubor se nepodařilo zapsat"); return }
        let av = UIActivityViewController(activityItems: [u], applicationActivities: nil)
        guard let root = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow?.rootViewController else { return }
        var top = root; while let p = top.presentedViewController, !p.isBeingDismissed { top = p }
        av.popoverPresentationController?.sourceView = top.view
        top.present(av, animated: true)
    }

    static func open(_ url: URL) {
        guard url.pathExtension.lowercased() == "qfilm" else { return }
        let sec = url.startAccessingSecurityScopedResource()
        defer { if sec { url.stopAccessingSecurityScopedResource() } }
        guard let d = try? Data(contentsOf: url), d.count < 200_000,
              let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], var f = o["film"] as? [String: Any],
              let code0 = f["code"] as? String, let base = f["base"] as? String,
              let bf = FilmParams.film(base), (FilmParams.num(bf["own"]) ?? 0) == 0 else { say("Tenhle soubor není film Qamery"); return }
        let scans0 = (QStore.shared.get("scans") as? [[String: Any]]) ?? []
        // stejný film už je → nic; jiný se stejným kódem → nový kód
        if let same = scans0.first(where: { ($0["code"] as? String) == code0 }),
           let a = try? JSONSerialization.data(withJSONObject: same, options: .sortedKeys), let b = try? JSONSerialization.data(withJSONObject: f, options: .sortedKeys), a == b {
            say("Film \(code0) už máš"); return
        }
        var code = String(code0.prefix(8)), i = 2
        while FilmParams.film(code) != nil { code = String(code0.prefix(5)) + String(i); i += 1 }
        f["code"] = code; f["own"] = 1; f["fav"] = nil
        FilmParams.addFilms([f])
        QStore.shared.set("scans", [f] + scans0)
        Ladeni.log("film ze souboru: \(code) (základ \(base))")
        say("Film \(code) přidaný do tvých filmů")
    }
}
