import Foundation
import CoreGraphics

/* Spoušť v appce (krok 3 k appce bez webu): RAW a fotku z logu spustí appka sama – parametry (výřez podle formátu a zoomu,
   poměr videa, natočení, zrcadlo, úpravy fotky z CamBrain / CamParams, kvalita, DNG) si spočítá ze stavu foťáku (CoreSt / CoreRt)
   a z kamery, fotku vyvolá a uloží do galerie (CaptureSave). Web jen ukáže stav (__qNcCap start / shot / done / fail) a hotovou
   fotku načte. Co appka sama neumí (samospoušť, blesk, dlouhý čas, half, double, jednorázovka, stream, film mimo Swift), dělá web. */
final class NativeShot {
    static let shared = NativeShot()
    var js: ((String) -> Void)?
    var cap: ((String, Any?) -> Void)?   // appka bez webu: stav spouště rovnou nativnímu foťáku (start / shot / done / fail)
    private func out(_ op: String, _ d: Any?, _ s: String) { if let cap { cap(op, d) } else { js?(s) } }
    private let raw = RawCapture()
    private(set) var busy = false
    private var last = Date.distantPast
    private var uidN = 0

    /// "raw" | "still", když spoušť zvládne appka; nil = web
    /// web = žádost z webové spouště (samospoušť doběhla, hlasitost): odpočet i blesk už vyřídil web
    func path(_ st: CoreSt, _ rt: CoreRt, web: Bool = false) -> String? {
        guard !busy, web || (rt.busy.isEmpty && st.timer == 0 && st.flash == 0), rt.nat, rt.nlog, rt.live, !rt.dispo, CamBrain.shared.on else { return nil }
        let p = CamCore.path(st, rt)
        return p == "raw" || p == "still" ? p : nil
    }

    /// true = vyřízeno v appce (i spolknuté dvojí cvaknutí); false = ať fotí web
    func shoot(_ st: CoreSt, _ rt: CoreRt, web: Bool = false) -> Bool {
        guard let kind = path(st, rt, web: web) else { return false }
        if !web && Date().timeIntervalSince(last) < 0.4 { return true }
        let cam = CameraEngine.shared
        guard var P = CamBrain.shared.liveP(eb: Double(cam.ebNow)) else { return false }
        last = Date(); busy = true
        let still = kind == "still"
        let front = cam.lens == "front", ultra = cam.lens == "ultra", tele = cam.lens == "tele"
        let zoom = cam.reqZoom
        let ar = CamParams.data.formats.first { $0.key == st.fmt }?.ar ?? 0.75
        let fs = cam.frameSize, va = still ? 0 : Double(min(fs.width, fs.height) / max(1, max(fs.width, fs.height)))
        let rot = st.fmt != "half" && !st.dbl && !rt.dispo ? CameraEngine.orient : 0
        P.removeValue(forKey: "apl") // kamera appky v logu = světlo scény (bez převodu Applu)
        uidN += 1
        let rid = Int64(Date().timeIntervalSince1970 * 1000) * 10 + Int64(uidN % 10)
        let sv: [String: Any] = ["rid": NSNumber(value: rid), "ar": ar, "vz": st.vz, "va": va, "mir": !still && front, "rot": rot, "P": P,
                                 "kind": "live", "tags": ["kamera", "raw"], "heic": rt.heic]
        Ladeni.log("spoušť appky: \(kind) \(st.film) \(st.fmt) zoom \(zoom)×\(st.vz) rot \(rot) \(st.q)")
        out("start", kind, "window.__qNcCap && __qNcCap('start', '\(kind)')")
        let t0 = Date()
        if still {
            cam.still { [weak self] result in DispatchQueue.main.async { self?.finish(result, sv, ref: nil, zoom: 1, ultra: false, still: true, t0: t0) } }
            return true
        }
        let isoNow = cam.currentISO, manual = cam.manualNow, hints = cam.rawHints, wbg = cam.wbLockNow
        let ref = cam.viewRef(ar: ar, z: st.vz)
        cam.stop() // RAW je jen ve fotoformátu senzoru → kamera hledáčku na chvíli stojí, web ji po snímku znovu rozjede
        let bayer = st.q == "raw" && !(isoNow > 400)
        let keep = (QStore.shared.get("keepDng") as? Bool) ?? false
        raw.capture(zoom: zoom, ultra: ultra, flash: false, tele: tele, front: front, bayer: bayer, mean: cam.viewMean, manual: manual, bias: hints.0,
                    lens: front ? nil : hints.1, wb: front ? nil : wbg, mp48: st.q == "p48", keep: keep, meter: (ar: ar, vz: st.vz, va: va, zoom: zoom),
                    shot: { [weak self] in DispatchQueue.main.async { self?.out("shot", nil, "window.__qNcCap && __qNcCap('shot')") } }) { [weak self] result in
            DispatchQueue.main.async { self?.finish(result, sv, ref: ref, zoom: zoom, ultra: ultra, still: false, t0: t0) }
        }
        return true
    }

    private func finish(_ result: Swift.Result<RawCapture.Result, Error>, _ sv: [String: Any], ref: CaptureSave.Px?, zoom: Double, ultra: Bool, still: Bool, t0: Date) {
        switch result {
        case .failure(let e):
            busy = false
            Ladeni.log("spoušť appky CHYBA: \(e.localizedDescription)")
            out("fail", e.localizedDescription, "window.__qNcCap && __qNcCap('fail', \(Self.jsStr(e.localizedDescription)))")
        case .success(let r):
            guard r.files["jpg"] != nil else {
                busy = false
                for (_, f) in r.files { try? FileManager.default.removeItem(at: RawCapture.dir.appendingPathComponent(f)) }
                Ladeni.log("spoušť appky: vyvolání v appce selhalo")
                out("fail", "RAW se nepodařilo vyvolat", "window.__qNcCap && __qNcCap('fail', 'RAW se nepodařilo vyvolat')")
                return
            }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                var o: [String: Any] = ["label": r.label, "still": still]
                var err: String?
                do {
                    let s = try CaptureSave.save(r, sv, ref: ref, zoom: zoom, ultra: ultra, still: still)
                    o["saved"] = s.rec; o["pv"] = "/__cap/" + s.pv
                } catch { err = error.localizedDescription }
                let json = (try? JSONSerialization.data(withJSONObject: o)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.busy = false
                    if let err {
                        Ladeni.log("spoušť appky: uložení CHYBA \(err)")
                        for (_, f) in r.files { try? FileManager.default.removeItem(at: RawCapture.dir.appendingPathComponent(f)) }
                        self.out("fail", "fotka se neuložila: " + err, "window.__qNcCap && __qNcCap('fail', \(Self.jsStr("fotka se neuložila: " + err)))")
                    } else {
                        Ladeni.log("spoušť appky: hotovo \(r.label) \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
                        self.out("done", o, "window.__qNcCap && __qNcCap('done', \(json))")
                    }
                }
            }
        }
    }
    static func jsStr(_ s: String) -> String {
        let d = (try? JSONSerialization.data(withJSONObject: [s])).flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
        return String(d.dropFirst().dropLast())
    }
}
