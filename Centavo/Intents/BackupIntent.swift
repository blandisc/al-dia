import AppIntents
import Foundation

/// «Respaldar Spendiem»: what the nightly automation in Atajos runs. The app writes the file to
/// the folder chosen in Ajustes; Atajos only wakes it up, so nothing is passed around.
struct BackupIntent: AppIntent {
    static let title: LocalizedStringResource = "Respaldar Spendiem"
    static let description = IntentDescription("Guarda un respaldo de todos tus datos en tu iCloud, o en la carpeta que elegiste.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        // Spendiem backs up by itself since CI-1: whoever still has the automation is told it can go.
        UserDefaults.standard.set(AppClock.now, forKey: ThisPhone.automationKey)
        // One more try at a store that failed earlier in this launch (`Store.forIntent`).
        guard let container = Store.forIntent else {
            // A night without a backup is said in «Hoy», whatever the reason.
            DailyBackup.noteFailure(nil, at: AppClock.now)
            throw CaptureError.storeUnavailable
        }
        do {
            try await DailyBackup.runNow(in: container.mainContext)
        } catch DailyBackup.Failure.busy {
            // «Respaldar ahora» is writing it this very moment: nothing to do, nothing failed.
            return .result(dialog: "Ya se está guardando un respaldo.")
        }
        // Written apart (this phone has less than the backup in the folder): said here too.
        if DailyBackup.aside == nil {
            return .result(dialog: "Respaldo guardado. La app ya lo hace sola cada día que la abres: puedes borrar esta automatización.")
        }
        return .result(dialog: "Respaldo guardado aparte. Revísalo en Ajustes de Spendiem.")
    }
}
