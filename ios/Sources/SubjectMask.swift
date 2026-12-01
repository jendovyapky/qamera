import Foundation
import Vision
import CoreImage
import UIKit

/// Maska hlavního předmětu fotky pro Bokeh (obrys postavy, zvířete, věci) – web ji pošle přes LocalServer `POST /__seg`.
/// iOS 17+: VNGenerateForegroundInstanceMaskRequest (jakýkoli předmět, jako „vyjmout předmět“ ve Fotkách),
/// jinak / když nic nenajde: VNGeneratePersonSegmentationRequest (jen lidé).
enum SubjectMask {
    static let ctx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])

    /// PNG šedotón (bílá = předmět, měkký okraj) ≤ maxSide, nebo nil + důvod do deníku
    static func png(from url: URL, maxSide: CGFloat = 1024) -> (Data?, String) {
        var res: (Data?, String) = (nil, "")
        let err = QCatch.run { res = make(url, maxSide) }
        if let err { return (nil, "výjimka " + err) }
        return res
    }

    private static func make(_ url: URL, _ maxSide: CGFloat) -> (Data?, String) {
        guard let data = try? Data(contentsOf: url), let src = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return (nil, "nečitelný obrázek") }
        let handler = VNImageRequestHandler(ciImage: src, options: [:])
        var mask: CIImage?
        var how = ""
        if #available(iOS 17.0, *) {
            let r = VNGenerateForegroundInstanceMaskRequest()
            do {
                try handler.perform([r])
                if let o = r.results?.first, !o.allInstances.isEmpty {
                    let pb = try o.generateScaledMaskForImage(forInstances: o.allInstances, from: handler)
                    mask = CIImage(cvPixelBuffer: pb); how = "předmět ×\(o.allInstances.count)"
                } else { how = "předmět nic" }
            } catch { how = "předmět chyba \(error.localizedDescription)" }
        }
        if mask == nil {
            let r = VNGeneratePersonSegmentationRequest()
            r.qualityLevel = .accurate
            r.outputPixelFormat = kCVPixelFormatType_OneComponent8
            do {
                try handler.perform([r])
                if let pb = r.results?.first?.pixelBuffer { mask = CIImage(cvPixelBuffer: pb); how += ", osoba" }
            } catch { how += ", osoba chyba \(error.localizedDescription)" }
        }
        guard var m = mask, m.extent.width > 0 else { return (nil, how) }
        let ext = src.extent
        m = m.transformed(by: CGAffineTransform(translationX: -m.extent.minX, y: -m.extent.minY))
        m = m.transformed(by: CGAffineTransform(scaleX: ext.width / m.extent.width, y: ext.height / m.extent.height))
        let k = min(1, maxSide / max(ext.width, ext.height))
        m = m.transformed(by: CGAffineTransform(scaleX: k, y: k))
        let r = CGRect(x: 0, y: 0, width: (ext.width * k).rounded(), height: (ext.height * k).rounded())
        guard let cg = ctx.createCGImage(m.cropped(to: r), from: r, format: .L8, colorSpace: CGColorSpaceCreateDeviceGray()) else { return (nil, how + ", render selhal") }
        return (UIImage(cgImage: cg).pngData(), how + " \(Int(r.width))×\(Int(r.height))")
    }
}
