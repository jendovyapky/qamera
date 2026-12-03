import AppIntents
import Foundation

/* Zkratky / Akční tlačítko (App Intents přímo v appce – bez rozšíření, nezabírá další appku na free Apple ID):
   „Foťák Qamera“ otevře foťák, volitelně s filmem, režimem a rovnou spouští. Appka si požadavek vyzvedne
   (QIntent.pending + oznámení) a provede ho, až je foťák na obrazovce. */
enum QIntent {
    static var pending: (film: String?, mode: String?, shoot: Bool)?
    static let note = Notification.Name("qamera.intent")
}

struct QFilmEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Film"
    static var defaultQuery = QFilmQuery()
    var id: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(id)") }
}
struct QFilmQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [QFilmEntity] { identifiers.map { QFilmEntity(id: $0) } }
    func suggestedEntities() async throws -> [QFilmEntity] {
        CamSheet.ordered("P400", QStore.shared.sheetIn(SheetIn())).compactMap { $0["code"] as? String }.filter { $0 != "NONE" }.map { QFilmEntity(id: $0) }
    }
}
enum QModeE: String, AppEnum {
    case foto, klip, dlouha, half, double
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Režim"
    static var caseDisplayRepresentations: [QModeE: DisplayRepresentation] = [.foto: "Foto", .klip: "Klip", .dlouha: "Dlouhá expozice", .half: "Half", .double: "Double"]
    var core: String { ["foto": "FOTO", "klip": "KLIP", "dlouha": "DLOUHÁ", "half": "HALF", "double": "DOUBLE"][rawValue] ?? "FOTO" }
}

struct QCameraIntent: AppIntent {
    static var title: LocalizedStringResource = "Foťák Qamera"
    static var description = IntentDescription("Otevře foťák Qamery, volitelně s filmem a režimem, a může rovnou vyfotit.")
    static var openAppWhenRun = true
    @Parameter(title: "Film") var film: QFilmEntity?
    @Parameter(title: "Režim") var mode: QModeE?
    @Parameter(title: "Rovnou vyfotit", default: false) var shoot: Bool
    @MainActor func perform() async throws -> some IntentResult {
        QIntent.pending = (film?.id, mode?.core, shoot)
        NotificationCenter.default.post(name: QIntent.note, object: nil)
        return .result()
    }
}

struct QShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: QCameraIntent(), phrases: ["Foť s \(.applicationName)", "Otevři foťák \(.applicationName)"],
                    shortTitle: "Foťák", systemImageName: "camera")
    }
}
