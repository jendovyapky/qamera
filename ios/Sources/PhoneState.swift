import Foundation

/* Místo v telefonu a teplota. Místo se měří na pozadí (při startu, po návratu a po každém focení), spoušť čte poslední hodnotu.
   heat: 0 v pohodě, 1 = serious (hledáček v nižším rozlišení), 2 = critical (navíc každý druhý snímek hledáčku). Fotky a klipy
   se tím nemění – ubírá se jen náhled. */
enum PhoneState {
    /// volné bajty; 0 = neznámé (nic neblokovat)
    private(set) static var free: Int64 = 0
    private(set) static var heat = 0
    private static let q = DispatchQueue(label: "qamera.phonestate", qos: .utility)

    static func refresh() {
        q.async {
            let v = (try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? 0
            DispatchQueue.main.async { free = v }
        }
    }
    static func readHeat() {
        switch ProcessInfo.processInfo.thermalState {
        case .critical: heat = 2
        case .serious: heat = 1
        default: heat = 0
        }
    }
    /// na fotku (originál, mapy, případně DNG) nechat aspoň 200 MB
    static var photoFits: Bool { free <= 0 || free > 200_000_000 }

    /// kolik sekund klipu se vejde: originál + hotový klip (toky jako CameraEngine.record a ClipDevelop), 500 MB rezerva
    static func clipSeconds(pixels: Double) -> Double {
        guard free > 0 else { return .infinity }
        let k = pow(max(1, pixels / (1920 * 1080)), 0.8)
        let rate = (min(80e6, 24e6 * k) + min(50e6, 16e6 * k)) / 8 * 1.2
        return max(0, Double(free) - 500_000_000) / rate
    }
}
