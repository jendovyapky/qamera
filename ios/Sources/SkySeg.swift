import Foundation
import CoreML
import Vision

/* Obloha z AI modelu: Apple DETR-ResNet50 sémantická segmentace (apple/coreml-detr-semantic-segmentation, Apache-2.0,
   varianta F16P8 = 8bit paleta, ~43 MB; workflow ji stáhne do ios/Models/DetrSky.mlpackage, Xcode ji přeloží na DetrSky.mlmodelc).
   Vstup 448×448 RGB (Vision fotku roztáhne), výstup = číslo třídy COCO panoptic pro každý pixel; obloha = „sky (other)“.
   Výsledek: pole gw×gh (řádek 0 = horní okraj), 1 = obloha. Bez modelu nil → LocalMask použije odhad podle barvy. */
enum SkySeg {
    private static let lock = NSLock()
    private static var tried = false
    private static var vm: VNCoreMLModel?
    private static var skyIdx = 187

    private static func load() -> VNCoreMLModel? {
        lock.lock(); defer { lock.unlock() }
        if tried { return vm }
        tried = true
        guard let url = Bundle.main.url(forResource: "DetrSky", withExtension: "mlmodelc") else { Ladeni.log("obloha AI: model v balíčku není"); return nil }
        do {
            let cfg = MLModelConfiguration(); cfg.computeUnits = .all
            let m = try MLModel(contentsOf: url, configuration: cfg)
            // číslo třídy oblohy z popisků v modelu (záloha 187)
            if let md = m.modelDescription.metadata[.creatorDefinedKey] as? [String: String], let pj = md["com.apple.coreml.model.preview.params"],
               let d = pj.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let labels = o["labels"] as? [String],
               let i = labels.firstIndex(of: "sky (other)") { skyIdx = i }
            vm = try VNCoreMLModel(for: m)
            Ladeni.log("obloha AI: model načtený, třída oblohy \(skyIdx)")
        } catch { Ladeni.log("obloha AI: model nejde načíst \(error.localizedDescription)") }
        return vm
    }

    /// nil = model chybí / chyba; jinak pole gw×gh s 0 / 1 (může být celé 0 = obloha není)
    static func sky(_ cg: CGImage, _ gw: Int, _ gh: Int) -> [Float]? {
        guard let vm = load() else { return nil }
        let t0 = Date()
        let req = VNCoreMLRequest(model: vm)
        req.imageCropAndScaleOption = .scaleFill
        do { try VNImageRequestHandler(cgImage: cg, orientation: .up, options: [:]).perform([req]) }
        catch { Ladeni.log("obloha AI: chyba \(error.localizedDescription)"); return nil }
        guard let fv = req.results?.first as? VNCoreMLFeatureValueObservation, let a = fv.featureValue.multiArrayValue else {
            Ladeni.log("obloha AI: model nevrátil pole"); return nil }
        let sh = a.shape.map { $0.intValue }, st = a.strides.map { $0.intValue }
        guard sh.count >= 2 else { return nil }
        let H = sh[sh.count - 2], W = sh[sh.count - 1], sy = st[st.count - 2], sx = st[st.count - 1]
        guard W > 0, H > 0 else { return nil }
        func cls(_ x: Int, _ y: Int) -> Int {
            let o = y * sy + x * sx
            switch a.dataType {
            case .int32: return Int(a.dataPointer.assumingMemoryBound(to: Int32.self)[o])
            case .float32: return Int(a.dataPointer.assumingMemoryBound(to: Float.self)[o].rounded())
            case .double: return Int(a.dataPointer.assumingMemoryBound(to: Double.self)[o].rounded())
            case .float16: return Int(Float(a.dataPointer.assumingMemoryBound(to: Float16.self)[o]).rounded())
            default: return a[o].intValue
            }
        }
        var out = [Float](repeating: 0, count: gw * gh), cnt = 0
        for y in 0..<gh { let yy = min(H - 1, Int((Double(y) + 0.5) * Double(H) / Double(gh)))
            for x in 0..<gw { let xx = min(W - 1, Int((Double(x) + 0.5) * Double(W) / Double(gw)))
                if cls(xx, yy) == skyIdx { out[y * gw + x] = 1; cnt += 1 } } }
        Ladeni.log(String(format: "obloha AI: %d %% fotky, %.0f ms (%dx%d)", cnt * 100 / max(1, gw * gh), Date().timeIntervalSince(t0) * 1000, W, H))
        return out
    }
}
