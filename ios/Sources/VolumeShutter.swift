import AVFoundation
import MediaPlayer
import UIKit

// Tlačítka hlasitosti = spoušť, i když kameru drží WebKit (AVCaptureEventInteraction chodí jen appce s vlastní kamerou).
// Hlídá se změna hlasitosti (KVO outputVolume), hlasitost se hned vrátí zpátky a schovaný MPVolumeView potlačí systémový ukazatel.
// Zapnuté jen na obrazovce foťáku (web pošle {kind:'cam', on}), jinak hlasitost funguje normálně.
// 0.8.24: přepnutí audio session (ambient ↔ nahrávání s mikrofonem) mění hlasitost samo (jiná trasa = jiná úroveň) → iOS 27
// to hlásil jako stisk a klip se začal natáčet sám. Po každém přepnutí / přerušení / změně trasy se 1,5 s nic nebere jako stisk.
// Nastavení audio session běží mimo hlavní vlákno (setActive umí trvat i několik sekund a zamrazilo by UI).
final class VolumeShutter: NSObject {
    private let volumeView = MPVolumeView(frame: CGRect(x: -2000, y: -2000, width: 10, height: 10))
    private var obs: NSKeyValueObservation?
    private var base: Float = 0.5
    private var restoring = false
    private var lastFire = Date.distantPast
    private var quietUntil = Date.distantPast
    private let fire: () -> Void
    private let aq = DispatchQueue(label: "qamera.audio")
    private(set) var on = false
    private var rec = false
    private var gen = 0

    init(host: UIView, fire: @escaping () -> Void) {
        self.fire = fire
        super.init()
        volumeView.alpha = 0.01
        volumeView.isUserInteractionEnabled = false
        host.addSubview(volumeView)
        let nc = NotificationCenter.default
        for n in [AVAudioSession.routeChangeNotification, AVAudioSession.interruptionNotification, AVAudioSession.mediaServicesWereResetNotification] {
            nc.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in self?.quiet(1.5) }
        }
    }

    private func quiet(_ s: TimeInterval) { quietUntil = max(quietUntil, Date().addingTimeInterval(s)) }

    func set(_ want: Bool) {
        guard want != on else { return }
        on = want
        if want { start() } else { stop() }
    }

    /// režim KLIP: audio session s mikrofonem; done až je nastavená (pak se teprve přidá mikrofon do kamery)
    func setRecord(_ r: Bool, done: (() -> Void)? = nil) {
        rec = r
        quiet(1.5)
        let on = self.on
        aq.async {
            let s = AVAudioSession.sharedInstance()
            if r { try? s.setCategory(.playAndRecord, mode: .videoRecording, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP]) }
            else { try? s.setCategory(.ambient, options: [.mixWithOthers]) }
            if r || on { try? s.setActive(true) }
            let v = s.outputVolume
            DispatchQueue.main.async {
                self.quiet(1.0)
                self.base = v
                done?()
            }
        }
    }

    private var slider: UISlider? { volumeView.subviews.compactMap { $0 as? UISlider }.first }

    private func start() {
        quiet(1.5)
        gen += 1
        let g = gen, r = rec
        aq.async {
            let s = AVAudioSession.sharedInstance()
            // ambient + mix = nezastaví hudbu, kterou si člověk pouští
            if r { try? s.setCategory(.playAndRecord, mode: .videoRecording, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP]) }
            else { try? s.setCategory(.ambient, options: [.mixWithOthers]) }
            try? s.setActive(true)
            let v = s.outputVolume
            DispatchQueue.main.async {
                guard g == self.gen, self.on else { return }
                self.quiet(1.0)
                self.base = v
                self.obs?.invalidate()
                // na kraji rozsahu by stisk nic nezměnil → kousek od kraje
                if v >= 0.999 { self.setVolume(0.9375) } else if v <= 0.001 { self.setVolume(0.0625) }
                self.obs = s.observe(\.outputVolume, options: [.new]) { [weak self] _, ch in
                    guard let self, let v = ch.newValue else { return }
                    DispatchQueue.main.async { self.changed(v) }
                }
            }
        }
    }

    private func stop() {
        gen += 1
        obs?.invalidate(); obs = nil
        let r = rec
        aq.async { if !r { try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation]) } }
    }

    private func changed(_ v: Float) {
        if restoring { if abs(v - base) < 0.001 { restoring = false }; return }
        guard abs(v - base) > 0.001 else { return }
        // změna sama od sebe (přepnutí audio session, sluchátka, přerušení) = nová výchozí hlasitost, ne stisk
        if Date() < quietUntil || UIApplication.shared.applicationState != .active { base = v; return }
        if Date().timeIntervalSince(lastFire) > 0.35 { lastFire = Date(); fire() }
        restoring = true
        setVolume(base)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.restoring = false }
    }

    private func setVolume(_ v: Float) {
        base = v
        DispatchQueue.main.async { self.slider?.setValue(v, animated: false); self.slider?.sendActions(for: .valueChanged) }
    }

    // appka šla do pozadí / zpět
    func pause() { if on { stop() } }
    func resume() { if on { start() } }
}
