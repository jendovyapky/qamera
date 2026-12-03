import UIKit
import BackgroundTasks

/* Vyvolání klipu dál běží, když uživatel appku opustí: UIApplication.beginBackgroundTask (~30 s) a na iOS 26
   BGContinuedProcessingTask (systém ukáže průběh „Vyvolávám klip“ a nechá práci doběhnout). Bez rozšíření appky
   (nezabírá další appku na free Apple ID). Identifikátor z Info.plist (BGTaskSchedulerPermittedIdentifiers); když
   ho systém odmítne (jiné ID balíčku po podpisu), zůstane jen beginBackgroundTask. Jen hlavní vlákno. */
final class BgDev {
    static let shared = BgDev()
    private var bg: UIBackgroundTaskIdentifier = .invalid
    private var active = Set<Int>()
    private var cont: AnyObject?
    private var registered = false, submitted = false
    private var lastP = 0.0
    static var taskId: String? { (Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String])?.first }

    func event(_ e: String, _ id: Int, _ d: Any?) {
        switch e {
        case "prog":
            if !active.contains(id) { begin(id) }
            if let p = FilmParams.num(d) { progress(p) }
        case "ok", "fail": end(id)
        default: break
        }
    }
    private func begin(_ id: Int) {
        active.insert(id)
        if bg == .invalid { bg = UIApplication.shared.beginBackgroundTask(withName: "klip") { [weak self] in self?.endBg() } }
        if #available(iOS 26.0, *) { submit() }
    }
    private func progress(_ p: Double) {
        lastP = p
        if #available(iOS 26.0, *), let t = cont as? BGContinuedProcessingTask { t.progress.completedUnitCount = Int64(max(0, min(1, p)) * 100) }
    }
    private func end(_ id: Int) {
        guard active.remove(id) != nil, active.isEmpty else { return }
        if #available(iOS 26.0, *), let t = cont as? BGContinuedProcessingTask { t.progress.completedUnitCount = 100; t.setTaskCompleted(success: true) }
        cont = nil; submitted = false; lastP = 0
        endBg()
    }
    private func endBg() { if bg != .invalid { UIApplication.shared.endBackgroundTask(bg); bg = .invalid } }

    @available(iOS 26.0, *)
    private func submit() {
        guard !submitted, cont == nil, let id = Self.taskId else { return }
        if !registered {
            var ok = false
            let err = QCatch.run {
                ok = BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: DispatchQueue.main) { [weak self] task in
                    guard let self, let t = task as? BGContinuedProcessingTask else { task.setTaskCompleted(success: false); return }
                    if self.active.isEmpty { t.setTaskCompleted(success: true); return }
                    self.cont = t
                    t.progress.totalUnitCount = 100
                    t.progress.completedUnitCount = Int64(self.lastP * 100)
                    t.expirationHandler = { [weak self] in self?.cont = nil; Ladeni.log("klip na pozadí: systém úlohu ukončil") }
                }
            }
            registered = true
            if let err { Ladeni.log("klip na pozadí: registrace selhala \(err)"); return }
            if !ok { Ladeni.log("klip na pozadí: registrace odmítnutá (\(id))"); return }
        }
        let r = BGContinuedProcessingTaskRequest(identifier: id, title: "Vyvolávám klip", subtitle: "Qamera")
        r.strategy = .fail
        var e2: Error?
        let err = QCatch.run { do { try BGTaskScheduler.shared.submit(r) } catch { e2 = error } }
        if let err { Ladeni.log("klip na pozadí: \(err)"); return }
        if let e2 { Ladeni.log("klip na pozadí: \(e2.localizedDescription)"); return }
        submitted = true
        Ladeni.log("klip na pozadí: úloha zadaná")
    }
}
