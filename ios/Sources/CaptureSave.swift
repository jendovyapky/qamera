import Foundation
import CoreGraphics
import CoreImage
import ImageIO
import UniformTypeIdentifiers

/* Fotka z nativní spouště (RAW / fotka z logu) rovnou do galerie appky – bez dekódování ve webu:
   výřez jako hledáček (formát, digitální a optický zoom, poměr videa), zrcadlo přední kamery, srovnání jasu a bílé
   na snímek hledáčku (RAW je z jiné session), natočení telefonu → originál (JPEG / HEIC), mapa světel, hloubka, DNG
   a záznam v GalleryStore ve stejném tvaru, jaký zapisuje web (dbPut). Web pak fotku jen načte v malé verzi (náhled -p.jpg).
   Stejná matematika jako webové cropLikeView / matchGains / applyGains / rotCanvas. */
enum CaptureSave {
    /// RGBA8 (nebo šedá) bitmapa, řádky shora
    struct Px { var w: Int; var h: Int; var d: [UInt8]; var p3 = false }

    /// jméno pole originálu: „blobp3“ = pixely v Display P3 (nové fotky), „blob“ = dosavadní soubory beze změny
    static func blobField(_ p3: Bool) -> String { p3 ? "blobp3" : "blob" }
    private static let p3cs = CGColorSpace(name: CGColorSpace.displayP3)!
    /// snímek hledáčku (kódy Rec.709) → stejné kódy v Display P3, ať se srovnává stejné se stejným
    static func toP3(_ p: Px) -> Px {
        func dec(_ v: UInt8) -> Float { let x = Float(v) / 255; return x <= 0.04045 ? x / 12.92 : powf((x + 0.055) / 1.055, 2.4) }
        func enc(_ v: Float) -> UInt8 { let e: Float = v <= 0.0031308 ? v * 12.92 : 1.055 * powf(v, 1 / 2.4) - 0.055; return UInt8(min(255, max(0, (e * 255).rounded()))) }
        var o = p; o.p3 = true
        for i in stride(from: 0, to: p.w * p.h * 4, by: 4) {
            var r = dec(p.d[i]), g = dec(p.d[i + 1]), b = dec(p.d[i + 2])
            RawDevelop.toP3(&r, &g, &b)
            o.d[i] = enc(r); o.d[i + 1] = enc(g); o.d[i + 2] = enc(b)
        }
        return o
    }

    struct Saved { var rec: [String: Any]; var pv: String }

    private static let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

    /// stejné jako web cropLikeView (va = poměr stran videa hledáčku, 0 = bez něj; s va 0 = cropAr)
    static func cropRect(_ W: Int, _ H: Int, ar: Double, z: Double, va: Double) -> CGRect {
        let Wd = Double(W), Hd = Double(H), sa = Wd / Hd
        var vw = Wd, vh = Hd
        if va > 0 {
            var v = va
            if (sa > 1) != (v > 1) { v = 1 / v }
            if v < sa { vw = Hd * v } else { vh = Wd / v }
        }
        var w = vw, h = vh
        if vw / vh > ar { w = vh * ar } else { h = vw / ar }
        w = max(1, min(Wd, (w / max(z, 1e-3)).rounded()))
        h = max(1, min(Hd, (h / max(z, 1e-3)).rounded()))
        return CGRect(x: ((Wd - w) / 2).rounded(.down), y: ((Hd - h) / 2).rounded(.down), width: w, height: h)
    }

    // kódování zdroje hledáčku (sRGB + rameno nad 0,55) ↔ světlo – jako webové shLin / shEnc
    static func shLin(_ i: Int) -> Float {
        var v = Float(i) / 255
        v = v <= 0.04045 ? v / 12.92 : powf((v + 0.055) / 1.055, 2.4)
        return v > 0.55 ? 0.55 - 0.45 * logf(max(1e-4, 1 - (v - 0.55) / 0.45)) : v
    }
    static func shEnc(_ v0: Float) -> Float {
        let v = v0 > 0.55 ? 0.55 + 0.45 * (1 - expf(-(v0 - 0.55) / 0.45)) : max(v0, 0)
        return 255 * (v <= 0.0031308 ? v * 12.92 : 1.055 * powf(v, 1 / 2.4) - 0.055)
    }
    private static let linTab: [Float] = (0..<256).map { log2f(max(1e-4, shLin($0))) }

    /// kvantily 40 / 50 / 60 / 75 % po kanálech v log2 světla (střední tóny)
    static func chanQ(_ p: Px) -> [[Float]] {
        let n = p.w * p.h
        return (0..<3).map { k in
            var a = [Float](repeating: 0, count: n)
            for i in 0..<n { a[i] = linTab[Int(p.d[i * 4 + k])] }
            a.sort()
            return [0.4, 0.5, 0.6, 0.75].map { q in a[min(n - 1, Int((q * Double(n - 1)).rounded()))] }
        }
    }

    /// zisk po kanálech: celkem max ±2 EV, barva max ±0,6 EV (jako web matchGains)
    static func gains(ref: Px, shot: Px) -> [Float] {
        let a = chanQ(ref), b = chanQ(shot)
        let e: [Float] = (0..<3).map { k in (0..<4).reduce(Float(0)) { $0 + a[k][$1] - b[k][$1] } / 4 }
        let eg = min(2, max(-2, e[1]))
        return (0..<3).map { k in powf(2, eg + min(0.6, max(-0.6, e[k] - e[1]))) }
    }

    static func applyGains(_ p: inout Px, _ g: [Float]) {
        if g.allSatisfy({ abs($0 - 1) < 0.03 }) { return }
        let lut: [[UInt8]] = g.map { k in (0..<256).map { i in UInt8(min(255, max(0, shEnc(shLin(i) * k).rounded()))) } }
        let l0 = lut[0], l1 = lut[1], l2 = lut[2]
        p.d.withUnsafeMutableBufferPointer { d in
            var i = 0
            let n = p.w * p.h * 4
            while i < n { d[i] = l0[Int(d[i])]; d[i + 1] = l1[Int(d[i + 1])]; d[i + 2] = l2[Int(d[i + 2])]; i += 4 }
        }
    }

    static func load(_ url: URL) -> CGImage? {
        guard let s = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(s, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    /// výřez → (zrcadlo) → natočení o rot° po směru hodin, do bitmapy (RGBA8 nebo šedá)
    static func render(_ cg: CGImage, crop: CGRect, mir: Bool, rot: Int, gray: Bool, maxSide: Int = 0) -> Px? {
        guard let c = cg.cropping(to: crop) else { return nil }
        var w = c.width, h = c.height
        if maxSide > 0, max(w, h) > maxSide { let k = Double(maxSide) / Double(max(w, h)); w = max(1, Int((Double(w) * k).rounded())); h = max(1, Int((Double(h) * k).rounded())) }
        let sw = rot % 180 != 0, ow = sw ? h : w, oh = sw ? w : h
        let bpr = gray ? ow : ow * 4
        var d = [UInt8](repeating: gray ? 0 : 255, count: bpr * oh)
        let cs = gray ? CGColorSpaceCreateDeviceGray() : (c.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? srgb)
        let info = gray ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue
        let ok: Bool = d.withUnsafeMutableBytes { p in
            guard let g = CGContext(data: p.baseAddress, width: ow, height: oh, bitsPerComponent: 8, bytesPerRow: bpr, space: cs, bitmapInfo: info) else { return false }
            g.interpolationQuality = .high
            g.translateBy(x: CGFloat(ow) / 2, y: CGFloat(oh) / 2)
            if rot != 0 { g.rotate(by: -CGFloat(rot) * .pi / 180) } // CG má osu y nahoru: záporný úhel = po směru hodin
            if mir { g.scaleBy(x: -1, y: 1) }
            g.draw(c, in: CGRect(x: -CGFloat(w) / 2, y: -CGFloat(h) / 2, width: CGFloat(w), height: CGFloat(h)))
            return true
        }
        return ok ? Px(w: ow, h: oh, d: d, p3: !gray && FilmShader.isP3(cs)) : nil
    }

    /// malá verze na kvantily (64 px na šířku, jako web chanQ)
    static func small(_ cg: CGImage, crop: CGRect) -> Px? {
        guard let c = cg.cropping(to: crop) else { return nil }
        let w = 64, h = max(8, Int((64 * Double(c.height) / Double(c.width)).rounded()))
        var d = [UInt8](repeating: 255, count: w * h * 4)
        let ok: Bool = d.withUnsafeMutableBytes { p in
            guard let g = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: c.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? srgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            g.interpolationQuality = .high
            g.draw(c, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? Px(w: w, h: h, d: d, p3: FilmShader.isP3(c.colorSpace)) : nil
    }

    static func cgImage(_ p: inout Px, gray: Bool = false) -> CGImage? {
        let cs = gray ? CGColorSpaceCreateDeviceGray() : (p.p3 ? p3cs : srgb)
        let info = gray ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue
        let w = p.w, h = p.h
        return p.d.withUnsafeMutableBytes { b in
            CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: gray ? w : w * 4, space: cs, bitmapInfo: info)?.makeImage()
        }
    }

    static func encode(_ p: inout Px, gray: Bool, type: UTType, quality: Double) -> Data? {
        guard let cg = cgImage(&p, gray: gray) else { return nil }
        let out = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dst, cg, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(dst) ? out as Data : nil
    }

    static func name(_ id: String, _ f: String, _ ext: String) -> String {
        let ms = Int64(Date().timeIntervalSince1970 * 1000)
        return "\(id)-\(f)-\(String(ms, radix: 36))\(String(Int.random(in: 0..<1_000_000), radix: 36)).\(ext)"
    }

    /// hotový klip (tmp/qcap: mp4, náhled jpg, první snímek originálu) se přesune do galerie a zapíše se záznam ve tvaru webového dbPut;
    /// sv = {rid, P (recept klipu bez filmu, cf, crot, ciso, cp), tags}. Při chybě se soubory vrátí do tmp (web je uloží postaru)
    static func saveClip(_ r: ClipCapture.Result, _ sv: [String: Any]) throws -> [String: Any] {
        guard let rid = (sv["rid"] as? NSNumber)?.int64Value, rid > 0 else { throw QError(message: "chybí id klipu") }
        let id = String(rid)
        // nové vyvolání klipu, který uživatel mezitím smazal: nevracet ho do galerie
        if (sv["re"] as? Bool) == true, !(GalleryStore.file(id + ".json").map { FileManager.default.fileExists(atPath: $0.path) } ?? false) { throw QError(message: "klip byl mezitím smazaný") }
        var moved: [(String, String)] = []
        func take(_ f: String, _ file: String, _ ext: String, _ t: String) -> [String: Any]? {
            if file.isEmpty { return nil }
            let n = name(id, f, ext)
            guard let sz = GalleryStore.adopt(from: file, to: n) else { return nil }
            moved.append((n, file))
            return ["__n": n, "t": t, "n": sz]
        }
        func undo() {
            for (n, file) in moved {
                if let u = GalleryStore.file(n) { try? FileManager.default.moveItem(at: u, to: RawCapture.dir.appendingPathComponent(file)) }
            }
        }
        guard let clip = take("clip", r.mp4, "mp4", "video/mp4") else { throw QError(message: "video se nepřesunulo") }
        guard let blob = take("blob", r.jpg, "jpg", "image/jpeg") else { undo(); throw QError(message: "náhled klipu se nepřesunul") }
        let cframe: Any = take("cframe", r.sjpg, "jpg", "image/jpeg") ?? (sv["cframe"] as? [String: Any]) ?? NSNull() // nové vyvolání: první snímek originálu zůstává
        var P = (sv["P"] as? [String: Any]) ?? [:]
        P["clog"] = r.log
        var tags = (sv["tags"] as? [String]) ?? ["klip", "video"]
        if r.log && !tags.contains("log") { tags.append("log") }
        let csrc: Any = r.src.isEmpty ? NSNull() : r.src
        let date = (sv["date"] as? NSNumber) ?? NSNumber(value: Int64(Date().timeIntervalSince1970 * 1000)) // nové vyvolání: klip zůstane na svém místě v galerii
        let rec: [String: Any] = ["id": NSNumber(value: rid), "kind": "klip", "tags": tags, "date": date,
                                  "P": P, "blob": blob, "depth": NSNull(), "hl": NSNull(), "raw": NSNull(), "clip": clip,
                                  "csrc": csrc, "cframe": cframe, "dng": NSNull(), "dngx": NSNull(), "dirty": false]
        guard let body = try? JSONSerialization.data(withJSONObject: rec), GalleryStore.putRecord(id, data: body) else { undo(); throw QError(message: "záznam klipu se nezapsal") }
        let kb = ((clip["n"] as? Int) ?? 0) / 1024
        Ladeni.log("klip do galerie appky \(id) \(r.log ? "log" : "video") \(kb) kB")
        return rec
    }

    /// r = výsledek spouště (soubory v tmp/qcap), sv = parametry z webu (rid, ar, vz, va, mir, rot, P, kind, tags, heic),
    /// zoom / ultra = optický zoom hledáčku (RAW: co objektiv appky nepokryl, se dořízne), still = fotka z logu
    static func save(_ r: RawCapture.Result, _ sv: [String: Any], ref: Px?, zoom: Double, ultra: Bool, still: Bool) throws -> Saved {
        let t0 = Date()
        guard let rid = (sv["rid"] as? NSNumber)?.int64Value, rid > 0 else { throw QError(message: "chybí id fotky") }
        guard let jn = r.files["jpg"], let cg = load(RawCapture.dir.appendingPathComponent(jn)) else { throw QError(message: "chybí vyvolaný snímek") }
        let id = String(rid)
        let ar = (sv["ar"] as? Double) ?? 0.75, vz = (sv["vz"] as? Double) ?? 1
        let va = still ? 0 : ((sv["va"] as? Double) ?? 0)
        let mir = !still && ((sv["mir"] as? Bool) ?? false)
        let rot = (((sv["rot"] as? Int) ?? 0) % 360 + 360) % 360
        let z = vz * (still || ultra ? 1 : max(1, zoom / max(r.lensZoom, 1e-3)))
        let heic = (sv["heic"] as? Bool) ?? false
        var written: [String] = []
        func put(_ f: String, _ ext: String, _ d: Data) throws -> String {
            let n = name(id, f, ext)
            guard GalleryStore.putData(n, d) != nil else { throw QError(message: "soubor se nezapsal") }
            written.append(n); return n
        }
        do {
            let dW = cg.width, dH = cg.height
            let cr = cropRect(dW, dH, ar: ar, z: z, va: va)
            // srovnání na hledáček (jen RAW s kamerou appky v logu – ref je snímek hledáčku)
            var gn: [Float] = [1, 1, 1]
            if let ref, let sm = small(cg, crop: cr) { gn = gains(ref: sm.p3 ? toP3(ref) : ref, shot: sm) }
            guard var px = render(cg, crop: cr, mir: mir, rot: rot, gray: false) else { throw QError(message: "došla paměť na výřez") }
            applyGains(&px, gn)
            guard let main = encode(&px, gray: false, type: heic ? UTType.heic : UTType.jpeg, quality: heic ? 0.86 : 0.95) else { throw QError(message: "originál se nepodařilo uložit") }
            let bn = try put(blobField(px.p3), heic ? "heic" : "jpg", main)
            // malá verze pro web (v paměti webu je jen 640 px; plnou si načte až při otevření)
            var pvData: Data?
            if max(px.w, px.h) > 640, let im = cgImage(&px), var s = render(im, crop: CGRect(x: 0, y: 0, width: px.w, height: px.h), mir: false, rot: 0, gray: false, maxSide: 640) {
                pvData = encode(&s, gray: false, type: UTType.jpeg, quality: 0.9)
            } else { pvData = encode(&px, gray: false, type: UTType.jpeg, quality: 0.9) }
            guard let pvData else { throw QError(message: "náhled se nepodařilo uložit") }
            let pvName = UUID().uuidString + "-p.jpg"
            try pvData.write(to: RawCapture.dir.appendingPathComponent(pvName))
            var rec: [String: Any] = ["id": NSNumber(value: rid), "kind": (sv["kind"] as? String) ?? "live", "tags": (sv["tags"] as? [String]) ?? ["kamera", "raw"],
                                      "date": (sv["date"] as? NSNumber) ?? NSNumber(value: Int64(Date().timeIntervalSince1970 * 1000)), "P": (sv["P"] as? [String: Any]) ?? [:],
                                      "blob": ["__n": bn, "t": heic ? "image/heic" : "image/jpeg", "n": main.count],
                                      "depth": NSNull(), "hl": NSNull(), "raw": r.label, "clip": NSNull(), "csrc": NSNull(), "cframe": NSNull(),
                                      "dng": NSNull(), "dngx": NSNull(), "dirty": false]
            // mapa světel a hloubka: stejný výřez (podle vlastních rozměrů), zrcadlo a natočení
            for (f, key) in [("hl", "hl"), ("depth", "depth")] {
                guard let fn = r.files[key], let m = load(RawCapture.dir.appendingPathComponent(fn)) else { continue }
                guard var mp = render(m, crop: cropRect(m.width, m.height, ar: ar, z: z, va: va), mir: mir, rot: rot, gray: true),
                      let png = encode(&mp, gray: true, type: UTType.png, quality: 1) else { continue }
                let n = try put(f, "png", png)
                rec[f] = ["__n": n, "t": "image/png", "n": png.count]
            }
            // 10bit originál v logu: stejný výřez, zrcadlo, natočení a srovnání na hledáček (zisk = posun kódu o log2(g)/14)
            if let ln = r.files["log"], let li = CIImage(contentsOf: RawCapture.dir.appendingPathComponent(ln), options: [.colorSpace: NSNull()]) {
                let e = li.extent, sx = e.width / CGFloat(dW), sy = e.height / CGFloat(dH)
                var im = li.cropped(to: CGRect(x: e.minX + cr.minX * sx, y: e.minY + (CGFloat(dH) - cr.maxY) * sy, width: cr.width * sx, height: cr.height * sy))
                im = im.transformed(by: CGAffineTransform(translationX: -im.extent.minX, y: -im.extent.minY))
                if mir { im = im.transformed(by: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: im.extent.width, ty: 0)) }
                if rot != 0 {
                    im = im.transformed(by: CGAffineTransform(rotationAngle: -CGFloat(rot) * .pi / 180)) // osa y nahoru: záporný úhel = po směru hodin
                    im = im.transformed(by: CGAffineTransform(translationX: -im.extent.minX, y: -im.extent.minY))
                }
                if !gn.allSatisfy({ abs($0 - 1) < 0.03 }) {
                    let bv = gn.map { CGFloat(log2(max($0, 1e-3)) / 14) }
                    im = im.applyingFilter("CIColorMatrix", parameters: ["inputBiasVector": CIVector(x: bv[0], y: bv[1], z: bv[2], w: 0)])
                }
                if let d = RawDevelop.heif10(im.cropped(to: CGRect(x: 0, y: 0, width: im.extent.width.rounded(), height: im.extent.height.rounded()))) {
                    let n = try put("bloblog", "heic", d)
                    rec["bloblog"] = ["__n": n, "t": "image/heic", "n": d.count]
                }
            }
            // Uložit DNG: originál k fotce + jak z něj fotka vznikla (export z DNG v appce)
            if let kn = r.files["keep"] {
                let n = name(id, "dng", "dng")
                if let sz = GalleryStore.adopt(from: kn, to: n) {
                    written.append(n)
                    rec["dng"] = ["__n": n, "t": "", "n": sz]
                    rec["dngx"] = ["ev": r.ev, "cw": Double(cr.width) / Double(dW), "ch": Double(cr.height) / Double(dH), "dev": max(dW, dH), "mir": mir, "rot": rot, "p3": px.p3,
                                   "gains": gn.map { (Double($0) * 10000).rounded() / 10000 }]
                    var tags = (rec["tags"] as? [String]) ?? []
                    if !tags.contains("dng") { tags.append("dng") }
                    rec["tags"] = tags
                } else { Ladeni.log("fotka do galerie: DNG se nepřesunulo") }
            }
            guard let body = try? JSONSerialization.data(withJSONObject: rec), GalleryStore.putRecord(id, data: body) else { throw QError(message: "záznam se nezapsal") }
            for k in ["jpg", "hl", "depth", "log"] { if let f = r.files[k] { try? FileManager.default.removeItem(at: RawCapture.dir.appendingPathComponent(f)) } }
            Ladeni.log("fotka do galerie appky \(r.label) \(px.w)x\(px.h) \(heic ? "HEIC" : "JPEG")\(rec["bloblog"] != nil ? " + 10bit log" : "") \(main.count / 1024) kB zisky \(gn.map { String(format: "%.3f", Double($0)) }.joined(separator: "/")) zoom \(String(format: "%.2f", z)) · \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
            return Saved(rec: rec, pv: pvName)
        } catch {
            // nic napůl: soubory bez záznamu pryč (DNG zpátky do tmp, ať ho web může přesunout postaru)
            for n in written {
                if n.hasSuffix(".dng"), let kn = r.files["keep"], let src = GalleryStore.file(n) { try? FileManager.default.moveItem(at: src, to: RawCapture.dir.appendingPathComponent(kn)) }
                else if let u = GalleryStore.file(n) { try? FileManager.default.removeItem(at: u) }
            }
            throw error
        }
    }
}
