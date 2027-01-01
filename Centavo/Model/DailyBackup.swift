import CentavoCore
import Foundation
import LocalAuthentication
import os
import Security
import SwiftData

/// The daily backup (2026-10-31): one locked file a day, in Spendiem's own iCloud or in a folder the
/// person picked in Archivos. Spendiem writes it by itself (CI-1, 2026-12-26). With a free developer account the app has no iCloud
/// of its own and the data lives only on the phone, so this file is what survives a lost phone.
///
/// The app writes the file itself (Atajos only wakes it up), reads it back and opens it with
/// the password before it counts as done: «Último respaldo» never says yes to a file that
/// didn't make it.
enum DailyBackup {
    /// Kept out of the backup itself: they belong to this phone.
    static let folderKey = "respaldo.carpeta"
    static let lastKey = "respaldo.ultimo"
    static let folderNameKey = "respaldo.carpetaNombre"
    /// The last time a run failed, cleared by the next one that works: «Hoy» says so.
    static let failedKey = "respaldo.fallo"
    /// The failure in `failedKey` that kept the expenses alone, in a «solo-gastos» file
    /// (`BackupRetention.partialName`), because a part of the data didn't open: its date, the
    /// same as `failedKey`'s. Said apart, because that file is the one to restore (2026-11-19).
    static let failedPartialKey = "respaldo.fallo.soloGastos"
    /// Why it failed (`FailureReason`): only the date was kept, and a first backup that failed on a real
    /// iPhone couldn't be explained (2026-12-26). No folder, path or expense in it.
    static let failedReasonKey = "respaldo.fallo.motivo"
    /// The newest file's name, to ask iCloud whether it went up.
    static let fileKey = "respaldo.archivo"
    /// The key that file is locked with, by its name in iCloud: only that one has to be up for it to open elsewhere.
    static let lockedWithKey = "respaldo.archivo.llave"
    /// The last backup went apart, and why (`BackupAsideNote.stored`), until a daily one is
    /// written again (2026-11-11). Like the others, it belongs to this phone.
    static let asideKey = "respaldo.aparte"
    /// When a backup was last restored on this phone (2026-11-11): a restored phone with no
    /// daily backup set up is said in «Hoy». Like the others, it doesn't travel.
    static let restoredKey = "respaldo.restaurado"
    /// The last «Ahora no» to «Seguir respaldando aquí», or the last look at the backup's screen
    /// without it set up: «Hoy» stays quiet a week after it (`BackupSetupReminder`).
    static let laterKey = "respaldo.ahoraNo"

    enum Failure: Error, CustomLocalizedStringResourceConvertible, Equatable {
        case noPassword, passwordUnavailable, noFolder, folderGone, notWritten, moneyUnreadable, unreadable(BackupError)
        /// This phone has no expenses and the folder already has backups: restore first.
        case newPhone
        /// Restoring: «Mi dinero» was damaged, was set aside, and a new one didn't open either.
        case moneyNotReady
        /// Restoring: the expenses failed after «Mi dinero» changed, and it couldn't go back.
        case halfRestored
        /// «Este iPhone es el bueno»: the backup that had more couldn't be kept under another name.
        case oldNotKept
        /// «Este iPhone es el bueno»: the new file wasn't written, and the file of the day stayed
        /// under the name it was kept with (a half-written one was in the way of its own).
        case notWrittenOldKept(String)
        /// Another backup is being written right now: this one did nothing.
        case busy
        /// Restoring: there's something on this phone and no folder to copy it to first.
        case noPlaceForCopy
        /// Restoring: the copy of what there is couldn't be written where the person can see it.
        case copyNotSaved
        /// The key that locks the backups is in iCloud and hasn't come down yet (CI-1).
        case keyOnItsWay
        /// The key couldn't be put in iCloud: nothing is locked with one that lives here alone.
        case keyNotSaved
        /// The file is locked with a key, and there is no iCloud on this phone for it to come from.
        case keyNeedsICloud
        /// The backups there are open with a password this phone doesn't have: none is locked otherwise by itself.
        case passwordElsewhere
        /// Restoring: what it was about to do couldn't be noted down (`RestoreJournal`).
        case notStarted
        /// A restore was left halfway and couldn't be put in order yet: a backup now would keep the mix.
        case restoreUnfinished
        /// The file is in iCloud and couldn't be brought down: nothing is wrong with it.
        case notDownloaded
        /// Restoring: iCloud began to bring expenses while the copy was being made.
        case cloudMoved

        /// The ones a backup can end with, to know one again from what was kept (`FailureReason`).
        static let saidOfABackup: [Failure] = [
            .noPassword, .passwordUnavailable, .noFolder, .folderGone, .notWritten, .moneyUnreadable, .newPhone, .oldNotKept,
            .keyOnItsWay, .keyNotSaved, .passwordElsewhere, .restoreUnfinished, .notDownloaded
        ]

        var name: String {
            if case .notWrittenOldKept = self { return "notWrittenOldKept" }
            return String(describing: self)
        }

        /// What the person can do about it right there; `nil`, only try again.
        enum Fix: Equatable { case folder, ownPassword, theirPassword }

        var fix: Fix? {
            switch self {
            case .noFolder, .folderGone, .notWritten, .notWrittenOldKept, .oldNotKept: .folder
            case .noPassword, .keyNotSaved: .ownPassword
            case .passwordElsewhere: .theirPassword
            default: nil
            }
        }

        /// Solved by waiting: a backup nobody asked for says nothing about it.
        var passesByItself: Bool { self == .keyOnItsWay || self == .newPhone || self == .passwordUnavailable || self == .restoreUnfinished || self == .notDownloaded }

        /// The same, said in «Respaldo» itself: it doesn't send there whoever is already there.
        var onItsScreen: LocalizedStringResource {
            switch self {
            case .noPassword: "Falta crear la contraseña del respaldo."
            case .passwordElsewhere: "Tus respaldos se cierran con tu contraseña y este iPhone no la tiene. Escríbela para seguir."
            default: localizedStringResource
            }
        }

        var localizedStringResource: LocalizedStringResource {
            switch self {
            case .noPassword: "Primero crea la contraseña del respaldo en Ajustes de Spendiem."
            case .passwordUnavailable: "El iPhone no dejó leer la contraseña del respaldo (suele pasar si no se ha desbloqueado desde que se encendió). Desbloquéalo y respalda otra vez."
            case .keyOnItsWay: "Este iPhone aún no puede abrir el respaldo con iCloud. Revisa tu conexión e intenta de nuevo en un rato. No se cambió nada."
            case .keyNotSaved: "No se pudo hacer el respaldo con iCloud. Revisa el espacio disponible o usa tu propia contraseña."
            case .keyNeedsICloud: "Este iPhone necesita iCloud para intentar abrir la copia. Entra a tu cuenta en Ajustes. Activa iCloud Drive e intenta de nuevo."
            case .passwordElsewhere: "Tus respaldos se cierran con tu contraseña y este iPhone no la tiene. Escríbela en ··· › Ajustes › Respaldo diario para seguir respaldando."
            case .notStarted: "No hay espacio en el iPhone para restaurar con cuidado. No se cambió nada."
            case .restoreUnfinished: "Una restauración se quedó a la mitad. Cierra la app por completo y ábrela otra vez. Si sigue igual, restaura un respaldo."
            case .notDownloaded: "El respaldo todavía no baja de iCloud. Revisa tu conexión e intenta otra vez."
            case .cloudMoved: "iCloud empezó a bajar gastos mientras se guardaba la copia. No se cambió nada; intenta otra vez."
            case .newPhone: "Parece un iPhone nuevo: restaura tu respaldo antes de respaldar."
            // «Mi dinero» is out of the app (2026-12-22) and its data stays: said without its name.
            case .moneyNotReady: "No se pudo abrir una parte de tus datos para restaurarla. Tus gastos no cambiaron. Lo que no abría quedó guardado aparte en este iPhone, sin borrarse. Cierra Spendiem por completo, vuelve a abrirla e intenta otra vez."
            case .halfRestored: "No se pudieron restaurar tus gastos, pero una parte de tus datos ya quedó como en el respaldo. Para dejar todo como estaba, restaura la copia «antes de restaurar» que se guardó antes de empezar."
            // With «Mi dinero» hidden its screen, the one that says restoring fixes it, can't be
            // reached: said here (2026-11-18).
            // Which file to restore (2026-11-19): an older daily one took the expenses back to
            // its day, losing every one since the backups began to fail.
            case .moneyUnreadable: "Se guardaron tus gastos, pero no todos tus datos: una parte no se pudo abrir. Cierra Spendiem por completo, vuelve a abrirla y respalda otra vez. Si sigue igual, en ··· › Ajustes › Respaldo diario restaura el respaldo más reciente que dice «solo-gastos»: regresa tus gastos como estaban al guardarse, y lo que no abría queda guardado aparte en este iPhone, sin borrarse. Un respaldo diario anterior dejaría tus gastos como estaban cuando se hizo."
            case .noPlaceForCopy: "Antes de restaurar hay que guardar una copia de lo que hay en este iPhone, y no hay una carpeta donde ponerla. No se cambió nada."
            case .copyNotSaved: "No se pudo guardar la copia de lo que hay en este iPhone, así que no se restauró nada. Revisa que la carpeta siga ahí y que haya espacio, o elige otra."
            case .noFolder: "Primero elige la carpeta del respaldo en Ajustes de Spendiem."
            // It may still be there: the iPhone only says that its permission doesn't open it (2026-12-27).
            case .folderGone where !DailyBackup.hasCloud: "Spendiem no pudo abrir la carpeta de tus respaldos. Elígela otra vez o elige otra."
            case .folderGone: "Spendiem no pudo abrir la carpeta de tus respaldos. Elígela otra vez o usa la de Spendiem en iCloud."
            case .oldNotKept: "No se pudo conservar el respaldo que tenía más, así que no se cambió nada. Abre la carpeta en Archivos, espera a que ese archivo termine de bajar de iCloud e intenta otra vez."
            case .notWrittenOldKept(let name): "No se pudo guardar el respaldo en la carpeta. El respaldo de hoy que ya tenías no se perdió: quedó en tu carpeta como «\(name)». Revisa que haya espacio e intenta otra vez."
            case .busy: "Ya se está guardando un respaldo. Espera un momento."
            case .notWritten: "No se pudo guardar el respaldo en la carpeta. Revisa que siga ahí y que haya espacio, o elige otra."
            case .unreadable(.wrongPassword): "La contraseña no abre este respaldo."
            case .unreadable(.notABackup): "Ese archivo no es un respaldo de Spendiem."
            case .unreadable(.newerFormat): "Ese respaldo es de una versión más nueva de Spendiem. Actualiza la app."
            case .unreadable: "El respaldo está dañado y no se puede leer."
            }
        }
    }

    // MARK: By itself, once a day (2026-12-26, CI-1)

    /// How long the day's backup waits for iCloud to bring the expenses, and between looks.
    static let waitForCloud = 40, cloudPause = Duration.seconds(3)
    /// After one that didn't work, not again right away.
    private static let retryAfter: TimeInterval = 30 * 60
    @MainActor private static var lastTry: Date?

    /// The day's backup, the first time the app is open that day: no automation and nothing to set up.
    /// Never over half of what iCloud is bringing, nor before a new phone recovered its own.
    @MainActor
    static func runIfDue(in context: ModelContext, now: Date = AppClock.now, phone: NewPhone = .shared) async {
        guard phone.mayBackUp(now: now), Store.syncsBudget, !isRunning, !RestoreJournal.isPending, isDue(last: lastBackup, tried: lastTry, now: now),
              ((try? context.fetchCount(FetchDescriptor<Expense>())) ?? 0) > 0 else { return }
        await Task.detached(priority: .utility) { _ = resolveOwnCloud() }.value
        guard isSetUp else { return }
        // The first time it could have gone: from there on, silence is counted (`warning`).
        if lastBackup == nil, UserDefaults.standard.object(forKey: firstTryKey) == nil { UserDefaults.standard.set(now, forKey: firstTryKey) }
        for _ in 0..<waitForCloud where CloudImport.state == .coming { try? await Task.sleep(for: cloudPause) }
        // Asked again: meanwhile the backup it had may have shown up, or a restore begun.
        guard mayRun(CloudImport.state, hasBackedUp: lastBackup != nil), phone.mayBackUp(now: now), !RestoreJournal.isPending else { return }
        lastTry = now
        _ = try? await runNow(in: context, now: now, byItself: true)
    }

    static func isDue(last: Date?, tried: Date?, now: Date) -> Bool {
        if let last, Calendar.current.isDate(last, inSameDayAs: now) { return false }
        guard let tried else { return true }
        return abs(now.timeIntervalSince(tried)) >= retryAfter
    }

    /// Without a word from iCloud (no network), a phone that already had its backups goes on.
    static func mayRun(_ cloud: CloudArrival.State, hasBackedUp: Bool) -> Bool {
        switch cloud {
        case .done, .noCloud: true
        case .coming: false
        case .unknown: hasBackedUp
        }
    }

    // MARK: Status

    static var lastBackup: Date? { UserDefaults.standard.object(forKey: lastKey) as? Date }
    /// The picked folder's name, or Spendiem's own in iCloud Drive when none was picked (R1).
    static var folderName: String? {
        if let picked = UserDefaults.standard.string(forKey: folderNameKey) { return picked }
        return folderSource == .ownCloud ? String(localized: "iCloud Drive › Spendiem") : nil
    }
    /// Where the last one was left, as it is said. Kept with it: the folder may change after.
    static let placeKey = "respaldo.ultimoLugar"
    static var lastPlace: String? { UserDefaults.standard.string(forKey: placeKey) }
    static var placeInWords: String? {
        guard folderSource == .picked, let name = folderName else { return folderName }
        return String(localized: "la carpeta «\(name)»", comment: "Where the backup is, after «en»: a folder the person picked")
    }
    /// A password that can't be read right now (the phone locked since it was turned on) still
    /// counts as set up: the warning in «Hoy» should still show.
    /// Without one, Spendiem's key does, wherever there is iCloud to keep it in (CI-1).
    static var isSetUp: Bool {
        folderSource != .none && (BackupPassword.lookup() != .missing || ownCloudFolder != nil)
    }

    // MARK: Spendiem's own folder in iCloud (2026-12-01, R1)

    /// Where the backup goes: a picked folder, Spendiem's own in iCloud Drive, or nowhere yet.
    /// «Own iCloud» only once the folder really resolved for the iCloud account signed in now:
    /// a build without iCloud (the free one) or an account switched mid-session counts as none
    /// (independent review, 2026-12-01). Never waits on iCloud: it reads what `resolveOwnCloud`
    /// found, off the main thread.
    static var folderSource: BackupFolderSource {
        BackupFolderSource.decide(hasPickedFolder: UserDefaults.standard.data(forKey: folderKey) != nil,
                                  cloudAvailable: ownCloudFolder != nil)
    }

    /// The folder found, and for which iCloud account (its identity token, archived).
    private static let ownCloudCache = OSAllocatedUnfairLock<(account: Data, folder: URL)?>(initialState: nil)

    /// Spendiem can keep its key, so no password is needed. It never waits on iCloud.
    static var hasCloud: Bool {
        #if DEBUG
        if DemoData.backupSample { return !ProcessInfo.processInfo.arguments.contains("-centavo-sin-icloud") }
        #endif
        return ownCloudFolder != nil
    }

    /// The iCloud account signed in now, archived so it can be compared and kept; `nil` signed out.
    private static var account: Data? {
        #if DEBUG
        if DemoData.cloudFolder != nil { return Data("prueba".utf8) }
        #endif
        guard let token = FileManager.default.ubiquityIdentityToken else { return nil }
        return try? NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: true)
    }

    /// «Documents» in Spendiem's iCloud container (Archivos: iCloud Drive › Spendiem), as last found
    /// for the account signed in now. Never looks it up itself: `nil` until `resolveOwnCloud` ran.
    static var ownCloudFolder: URL? {
        guard let account else { return nil }
        return ownCloudCache.withLock { $0?.account == account ? $0?.folder : nil }
    }

    /// Looks the folder up for the account signed in now. It can wait on iCloud: never on the
    /// main thread (`warmOwnCloud`, `runNow`, restoring).
    @discardableResult
    nonisolated static func resolveOwnCloud() -> URL? {
        guard let account, let container = cloudContainer() else {
            ownCloudCache.withLock { $0 = nil }
            return nil
        }
        let documents = container.appending(path: "Documents", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
        ownCloudCache.withLock { $0 = (account, documents) }
        return documents
    }

    private nonisolated static func cloudContainer() -> URL? {
        #if DEBUG
        if let folder = DemoData.cloudFolder { return folder }
        #endif
        return FileManager.default.url(forUbiquityContainerIdentifier: nil)
    }

    /// At launch, and whenever the iCloud account changes, off the main thread.
    static func warmOwnCloud() {
        Task.detached(priority: .utility) {
            resolveOwnCloud()
            for await _ in NotificationCenter.default.notifications(named: .NSUbiquityIdentityDidChange) {
                resolveOwnCloud()
            }
        }
    }

    /// The newest daily backup in Spendiem's own iCloud folder, to offer a phone that restores
    /// (a new iPhone, a reinstall): `nil` when there's none and the person picks a file.
    /// Looks the folder up, so off the main thread.
    /// `since`: only from the days before it, when this phone wrote its first one.
    nonisolated static func newestInOwnCloud(now: Date = AppClock.now, since: Date? = nil) -> URL? {
        resolveOwnCloud().flatMap { newest(in: $0, now: now, since: since) }
    }

    nonisolated static func newest(in folder: URL, now: Date, since: Date? = nil) -> URL? {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)),
              let newest = BackupFolderSource.newestToRestore(older(names, than: since), now: now) else { return nil }
        return folder.appending(path: newest)
    }

    nonisolated static func older(_ names: [String], than first: Date?) -> [String] {
        guard let first else { return names }
        let day = BackupRetention.stamp(first)
        return names.filter { BackupRetention.day(of: visibleName($0)).map { $0 < day } ?? false }
    }

    static var lastFailure: Date? { UserDefaults.standard.object(forKey: failedKey) as? Date }

    /// The failure, and what the system said when it was about a file: its domain and number, nothing else.
    struct FailureReason: Equatable {
        var failure: Failure
        var cause: String?
    }

    static var lastFailureReason: FailureReason? { failureReason() }

    static func failureReason(defaults: UserDefaults = .standard) -> FailureReason? {
        guard let stored = defaults.dictionary(forKey: failedReasonKey) as? [String: String], let name = stored["motivo"] else { return nil }
        if let file = stored["archivo"] { return FailureReason(failure: .notWrittenOldKept(file), cause: stored["causa"]) }
        return Failure.saidOfABackup.first { $0.name == name }.map { FailureReason(failure: $0, cause: stored["causa"]) }
    }

    /// When and why. `nil`: it isn't known, and the reason of the one before isn't this one's.
    static func noteFailure(_ error: (any Error)?, at now: Date, defaults: UserDefaults = .standard) {
        defaults.set(now, forKey: failedKey)
        defaults.removeObject(forKey: failedReasonKey)
        guard let failure = error as? Failure else { return }
        var stored = ["motivo": failure.name]
        if case .notWrittenOldKept(let file) = failure { stored["archivo"] = file }
        stored["causa"] = systemCause.withLock { $0 }
        defaults.set(stored, forKey: failedReasonKey)
    }

    /// What the system said of the last file that couldn't be written in this run.
    private static let systemCause = OSAllocatedUnfairLock<String?>(initialState: nil)

    static func noteCause(_ error: (any Error)?) {
        let said = error.map { $0 as NSError }.map { "\($0.domain) \($0.code)" }
        systemCause.withLock { $0 = said }
    }

    /// Under the title while there is no backup yet: the first one is on its way, or why it didn't work.
    static func firstText(isReady: Bool) -> String {
        guard isReady else { return String(localized: "Configura el respaldo diario en este iPhone.") }
        return lastFailure == nil ? String(localized: "El primero se hace solo al abrir la app.") : lastFailureText()
    }

    /// The last failure kept the expenses alone in a «solo-gastos» file (`failedPartialKey`).
    static func lastFailureKeptExpensesOnly(defaults: UserDefaults = .standard) -> Bool {
        guard let failed = defaults.object(forKey: failedKey) as? Date,
              let partial = defaults.object(forKey: failedPartialKey) as? Date else { return false }
        return partial == failed
    }

    /// What the backup's screen says under «Respaldar ahora» when the last try failed.
    static func lastFailureText(defaults: UserDefaults = .standard) -> String {
        guard lastFailureKeptExpensesOnly(defaults: defaults) else {
            guard let reason = failureReason(defaults: defaults) else { return String(localized: "El último intento no se pudo hacer.") }
            return String(localized: reason.failure.onItsScreen)
        }
        return String(localized: "El último intento guardó solo tus gastos, en un respaldo que dice «solo-gastos»: una parte de tus datos no se pudo abrir. Si al volver a abrir Spendiem sigue igual, restaura el «solo-gastos» más reciente.")
    }

    /// «Código 4»: the number alone, for whoever helps. Its domain stays in the note (Torre, 2026-12-27).
    static func lastFailureCode(defaults: UserDefaults = .standard) -> String? {
        guard !lastFailureKeptExpensesOnly(defaults: defaults), let cause = failureReason(defaults: defaults)?.cause,
              let number = cause.split(separator: " ").last.flatMap({ Int($0) }) else { return nil }
        return String(localized: "Código \(String(number))")
    }

    /// The last backup was written apart instead of taking the day's name, and why; `nil` while
    /// the last one is a daily file.
    static var aside: BackupAsideNote? {
        BackupAsideNote(stored: UserDefaults.standard.string(forKey: asideKey))
    }

    static var asideWarning: String {
        String(localized: "Tu último respaldo se guardó aparte. Revísalo en ··· › Ajustes › Respaldo diario.")
    }

    /// Three days without a backup (or none yet, once it's set up) is worth a line.
    static func isOverdue(now: Date = AppClock.now) -> Bool {
        guard let lastBackup else { return true }
        return now.timeIntervalSince(lastBackup) > 3 * 24 * 60 * 60
    }

    /// What «Hoy» says, quietly: nothing while the backup is fine, and nothing on a phone that
    /// never had one, unless it was restored and still has none (`setUpNotice`).
    static func warning(now: Date = AppClock.now, hasExpenses: Bool = false) -> String? {
        guard isSetUp else { return setUpNotice(now: now) ?? (hasExpenses && isOnlyHere(now: now) ? onlyHereNotice : nil) }
        // Spendiem backs up by itself from the first day (CI-1): the first one isn't late.
        if lastBackup == nil, lastFailure == nil {
            guard isLate(firstTry: UserDefaults.standard.object(forKey: firstTryKey) as? Date, now: now) else { return nil }
        }
        return notice(now: now)
    }

    static let firstTryKey = "respaldo.primerIntento"

    /// Days trying and still none: something never came down from iCloud, and it was never said.
    static func isLate(firstTry: Date?, now: Date) -> Bool {
        firstTry.map { now.timeIntervalSince($0) > 3 * 24 * 60 * 60 } ?? false
    }

    /// A restored phone with no daily backup: its settings don't travel in the file, so the new
    /// phone had none and nothing said so (2026-11-11). At most once a week after «Ahora no».
    /// Apart from `warning` so it can be tried without the Keychain.
    static func setUpNotice(now: Date = AppClock.now, defaults: UserDefaults = .standard) -> String? {
        BackupSetupReminder.isDue(restoredAt: defaults.object(forKey: restoredKey) as? Date,
                                  saidLaterAt: defaults.object(forKey: laterKey) as? Date, now: now)
            ? BackupSetupReminder.warning : nil
    }

    /// No iCloud and no folder: the expenses are only here, said from the first one (CI-1).
    static func isOnlyHere(hasAccount: Bool = FileManager.default.ubiquityIdentityToken != nil, defaults: UserDefaults = .standard,
                           now: Date = AppClock.now) -> Bool {
        guard !hasAccount else { return false }
        guard let said = defaults.object(forKey: laterKey) as? Date else { return true }
        return abs(now.timeIntervalSince(said)) >= BackupSetupReminder.quiet
    }

    static var onlyHereNotice: String {
        String(localized: "iCloud no está disponible. Configura tu respaldo en ··· › Ajustes › Respaldo diario.")
    }

    /// This phone was restored and the daily backup isn't set up on it.
    static var needsSetUpAfterRestore: Bool {
        !isSetUp && UserDefaults.standard.object(forKey: restoredKey) != nil
    }

    /// A restore just worked: from now on a phone without a daily backup is worth a line.
    static func noteRestored(now: Date = AppClock.now, defaults: UserDefaults = .standard) {
        defaults.set(now, forKey: restoredKey)
        defaults.removeObject(forKey: laterKey)
        // What was said of one left halfway is of before this one.
        defaults.removeObject(forKey: RestoreJournal.outcomeKey)
    }

    /// «Ahora no», or the person saw the line on the backup's screen: «Hoy» waits a week.
    static func sayLater(now: Date = AppClock.now, defaults: UserDefaults = .standard) {
        defaults.set(now, forKey: laterKey)
    }

    /// What there is to say once it's set up, in order of urgency. Apart from `warning` so it
    /// can be tried without a password in the Keychain.
    static func notice(now: Date = AppClock.now) -> String? {
        if let failed = lastFailure, failed > (lastBackup ?? .distantPast) {
            if lastFailureKeptExpensesOnly() {
                return String(localized: "Tu último respaldo guardó solo tus gastos: una parte de tus datos no se pudo abrir. Revísalo en ··· › Ajustes › Respaldo diario.")
            }
            return String(localized: "El último respaldo no se pudo hacer. Revísalo en ··· › Ajustes › Respaldo diario.")
        }
        if isOverdue(now: now) {
            return String(localized: "Llevas más de 3 días sin respaldo. Revísalo en ··· › Ajustes › Respaldo diario.")
        }
        // Written on the phone but not up in iCloud (full, or no network for a day): the date in
        // «Último respaldo» alone would say it's fine (2026-11-02, second audit).
        if BackupCloud.isStuck(cloudState(), writtenAt: lastBackup, now: now) {
            return String(localized: "El último respaldo no ha subido a iCloud; puede que no haya espacio. Revísalo en ··· › Ajustes › Respaldo diario.")
        }
        // Saved, but not as the file of the day: it stays said until the person looks at it or
        // a daily file is written again. Last, so it never hides the three above.
        if aside != nil { return asideWarning }
        return nil
    }

    /// Where the newest file is: only on this phone, still going up to iCloud, or up.
    typealias CloudState = BackupCloudState

    /// Asked of the newest file each time: iCloud uploads after the app wrote it.
    static func cloudState() -> CloudState? {
        guard let name = UserDefaults.standard.string(forKey: fileKey), let folder = try? folder() else { return nil }
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }
        let state = cloudState(of: folder.appending(path: name))
        // Up without its key, it opens on no other phone: «a salvo» would be a lie (CI-1).
        guard state == .uploaded, case .missing = BackupPassword.lookup(), let own = ownCloudFolder else { return state }
        return BackupKeys.areUp(beside: own, lockedWith: UserDefaults.standard.string(forKey: lockedWithKey)) ? state : .uploading
    }

    /// Whether iCloud is sending the last backup, or a key it opens with, right now. Not up yet and not moving,
    /// it waits (no network, or low power): saying «Subiendo» then would be a lie (2026-12-27).
    static func isGoingUp() -> Bool {
        #if DEBUG
        if DemoData.uploadLeft > 0 { return !DemoData.uploadWaits }
        #endif
        guard let name = UserDefaults.standard.string(forKey: fileKey), let folder = try? folder() else { return false }
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }
        return isMoving(folder.appending(path: name)) || ownCloudFolder.map {
            BackupKeys.needed(beside: $0, lockedWith: UserDefaults.standard.string(forKey: lockedWithKey)).contains(where: isMoving)
        } == true
    }

    private static func isMoving(_ url: URL) -> Bool {
        var file = url
        file.removeAllCachedResourceValues()
        return (try? file.resourceValues(forKeys: [.ubiquitousItemIsUploadingKey]))?.ubiquitousItemIsUploading == true
    }

    /// Whether one file in the folder is only here, going up, up, or failed to go up.
    static func cloudState(of url: URL) -> CloudState? {
        #if DEBUG
        if let folder = DemoData.cloudFolder, url.path().hasPrefix(folder.path()) {
            return DemoData.uploadLeft <= 0 ? .uploaded : DemoData.uploadFails ? .failed : .uploading
        }
        #endif
        var file = url
        file.removeAllCachedResourceValues()
        guard let values = try? file.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemIsUploadedKey,
                                                             .ubiquitousItemUploadingErrorKey]) else { return nil }
        guard values.isUbiquitousItem == true else { return .local }
        if values.ubiquitousItemUploadingError != nil { return .failed }
        return values.ubiquitousItemIsUploaded == true ? .uploaded : .uploading
    }

    /// Whether a folder lives in iCloud Drive (and so outside this phone).
    static func isInCloud(_ url: URL) -> Bool {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        return (try? url.resourceValues(forKeys: [.isUbiquitousItemKey]))?.isUbiquitousItem == true
            || FileManager.default.isUbiquitousItem(at: url)
    }

    // MARK: Folder

    /// Remembers a folder the person picked, so the app can write there tomorrow without asking.
    static func choose(folder url: URL) throws {
        try remember(folder: url)
        // «Aparte» was said about the other folder's backups (2026-11-11).
        UserDefaults.standard.removeObject(forKey: asideKey)
    }

    /// Back to Spendiem's own folder in iCloud. What is in the other one stays there. `false`, there is no iCloud.
    static func useOwnCloud(defaults: UserDefaults = .standard) -> Bool {
        guard ownCloudFolder != nil else { return false }
        for key in [folderKey, folderNameKey, asideKey] { defaults.removeObject(forKey: key) }
        return true
    }

    /// The bookmark alone: also to refresh one that went stale, which is the same folder.
    private static func remember(folder url: URL) throws {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let bookmark = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        UserDefaults.standard.set(bookmark, forKey: folderKey)
        UserDefaults.standard.set(url.lastPathComponent, forKey: folderNameKey)
    }

    private static func folder() throws -> URL {
        guard let bookmark = UserDefaults.standard.data(forKey: folderKey) else {
            // None picked: Spendiem's own folder in iCloud Drive (R1).
            guard folderSource == .ownCloud, let own = ownCloudFolder else { throw Failure.noFolder }
            return own
        }
        var stale = false
        let url: URL
        do {
            url = try URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
        } catch {
            noteCause(error)
            throw Failure.folderGone
        }
        // A folder sent to the trash still resolves: writing there would look fine and be lost.
        if isTrashed(url) { throw Failure.folderGone }
        if stale { try? remember(folder: url) }
        return url
    }

    /// Whether the chosen folder is there to write to: picked, still resolving, not in the trash.
    static var folderIsUsable: Bool {
        guard let url = try? folder() else { return false }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path(percentEncoded: false), isDirectory: &isFolder)
            && isFolder.boolValue
    }

    /// «Seguir respaldando aquí» (2026-11-11): tries the folder the restored file came from as
    /// this phone's backup folder. Only when it can really be written to (Archivos usually hands
    /// over the file alone, not its folder); otherwise nothing changes and the person picks it.
    static func adoptFolder(of file: URL) -> Bool {
        let parent = file.deletingLastPathComponent()
        // Never a folder inside the app itself (a copy listed from Documents): nobody sees it.
        let home = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().path(percentEncoded: false)
        guard !parent.resolvingSymlinksInPath().path(percentEncoded: false).hasPrefix(home), !isTrashed(parent) else { return false }
        let defaults = UserDefaults.standard
        let before = (defaults.data(forKey: folderKey), defaults.string(forKey: folderNameKey))
        func undo() {
            defaults.set(before.0, forKey: folderKey)
            defaults.set(before.1, forKey: folderNameKey)
        }
        let fileAccess = file.startAccessingSecurityScopedResource()
        defer { if fileAccess { file.stopAccessingSecurityScopedResource() } }
        guard (try? remember(folder: parent)) != nil else { undo(); return false }
        // Through the bookmark, as tomorrow's backup will: a small file written and removed.
        let probe = ".spendiem-prueba-\(UUID().uuidString)"
        let wrote = (try? inFolder { folder -> Bool in
            let url = folder.appending(path: probe)
            try Data("Spendiem".utf8).write(to: url, options: .atomic)
            try FileManager.default.removeItem(at: url)
            return true
        }) ?? false
        guard wrote else { undo(); return false }
        defaults.removeObject(forKey: asideKey)
        return true
    }

    /// A folder in the trash (Archivos keeps it in «.Trash» until it's emptied).
    static func isTrashed(_ url: URL) -> Bool {
        url.standardizedFileURL.pathComponents.contains(".Trash")
    }

    // MARK: Writing

    /// Writes today's file, checks it opens, and trims old ones. Returns when it was written.
    ///
    /// The expenses and «Mi dinero» are read here, on the main actor; locking the file (600,000
    /// rounds of PBKDF2), writing it and reading it back run apart, so «Respaldar ahora» doesn't
    /// freeze the screen (2026-11-02, second audit).
    ///
    /// A file written apart still counts as the day's backup (it's whole, and checked), and is
    /// noted in `asideKey` so the screen and «Hoy» say it. `trustingThisPhone`: «Este iPhone es
    /// el bueno», asked by the person, writes the daily file even with less.
    @MainActor @discardableResult
    static func runNow(in context: ModelContext, now: Date = AppClock.now,
                       trustingThisPhone: Bool = false, byItself: Bool = false,
                       keys: BackupKeys = .live, reading: (BackupPayload) -> Void = { _ in }) async throws -> Date {
        // One at a time (the 21:00 automation while «Respaldar ahora» is tapped, or two taps):
        // the second one writes nothing and isn't a failed night.
        guard !isRunning else { throw Failure.busy }
        guard !RestoreJournal.isPending else { throw Failure.restoreUnfinished }
        isRunning = true
        defer { isRunning = false }
        noteCause(nil)
        // A cold launch from Atajos may run before the launch's lookup ends: looked up here too,
        // off the main thread, so the night's backup finds Spendiem's iCloud folder.
        if UserDefaults.standard.data(forKey: folderKey) == nil {
            _ = await Task.detached(priority: .userInitiated) { resolveOwnCloud() }.value
        }
        do {
            let others = await Task.detached { keys.secrets(password: nil) + keys.cloud().keys.map(\.secret) }.value
            let inUse = try await apart { try passwordInUse(others: others, now: now) }
            let password: String
            if let inUse { password = inUse } else { password = try await secretToLock(now: now, keys: keys) }
            let payload: BackupPayload
            do {
                payload = try snapshot(in: context, now: now)
            } catch Failure.moneyUnreadable {
                // The expenses are still kept, in a file of their own that the cleanup never
                // touches; the day doesn't count as backed up and the good files stay.
                let partial = try snapshot(in: context, now: now, moneyContainer: nil)
                try await apart {
                    try inFolder { folder in
                        try writeChecked(partial, password: password, named: BackupRetention.partialName(for: now), in: folder)
                    }
                }
                throw Failure.moneyUnreadable
            }
            reading(payload)
            let place = placeInWords
            let written = try await apart {
                try writeToday(payload, password: password, others: others, now: now, trustingThisPhone: trustingThisPhone)
            }
            record(written, at: now)
            let lockedWith = await Task.detached { keys.fileName(of: password) }.value
            UserDefaults.standard.set(lockedWith, forKey: lockedWithKey)
            UserDefaults.standard.set(place, forKey: placeKey)
            NewPhone.noteFirstBackup(at: now)
            return now
        } catch let error as Failure where byItself && error.passesByItself {
            // Nobody asked for this one, and tomorrow's may find it solved: nothing to say today.
            throw error
        } catch {
            noteFailure(error, at: now)
            if case .moneyUnreadable? = error as? Failure {
                UserDefaults.standard.set(now, forKey: failedPartialKey)
            } else {
                UserDefaults.standard.removeObject(forKey: failedPartialKey)
            }
            throw error
        }
    }

    /// The person chose Spendiem's key over the password they had. It stays on this phone.
    static let usesKeyKey = "respaldo.conLlave"
    /// Whether the person's password goes in their iCloud too: «si», «no», or not asked yet.
    static let passwordInCloudKey = "respaldo.contrasenaEnICloud"

    /// The person has backups with a password, and an iCloud where it could be kept.
    static var canKeepPasswordInCloud: Bool {
        guard lastBackup != nil, case .found = BackupPassword.lookup() else { return false }
        return resolveOwnCloud() != nil
    }

    /// The password the backups in the folder are locked with, when this phone has none and never
    /// chose the key: a new iPhone goes on with the one the person uses, never changing by itself
    /// what opens their backups. `nil` when no password is in use there.
    private static func passwordInUse(others: [String], now: Date) throws -> String? {
        guard case .missing = BackupPassword.lookup(), !UserDefaults.standard.bool(forKey: usesKeyKey) else { return nil }
        return try password(of: try newestInFolder(now: now), others: others)
    }

    private static func newestInFolder(now: Date) throws -> Data? {
        try inFolder { folder -> Data? in
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
            guard let name = BackupRetention.newestDaily(names.map(Self.visibleName), now: now) else { return nil }
            // There is one and it can't be read yet: how it is locked isn't known, so nothing is decided.
            guard let data = coordinatedRead(folder.appending(path: name)) else { throw Failure.notDownloaded }
            return data
        }
    }

    /// Whether what the person wrote as «mi contraseña» is the one their backups are locked with: one remembered
    /// wrong would lock the next ones with another (2026-12-27). Throws when the newest can't be read yet.
    static func isTheirs(_ secret: String, now: Date = AppClock.now) throws -> Bool {
        do { _ = try password(of: try newestInFolder(now: now), others: [secret]); return true } catch Failure.passwordElsewhere { return false }
    }

    /// Apart, to try it without the folder.
    static func password(of newest: Data?, others: [String]) throws -> String? {
        guard let newest, BackupKeyring.isLockedWithPassword(newest) else { return nil }
        do { return try BackupKeyring.open(newest, secrets: others, cloud: .none).secret } catch is BackupKeyring.Closed {
            throw Failure.passwordElsewhere
        } catch { return nil }
    }

    /// A password that just opened a backup on a phone with none of its own: the backups go on with it.
    /// Not over the key, once this phone backs up with it.
    static func adopt(_ secret: String) -> Bool {
        guard !BackupKey.isMade(secret), !UserDefaults.standard.bool(forKey: usesKeyKey),
              case .missing = BackupPassword.lookup() else { return false }
        // This phone keeps it, as it was told; what locks the next ones stays (`passwordInUse`).
        guard lastBackup == nil else { _ = BackupKeys.live.keepHere(secret, now: AppClock.now); return false }
        return BackupPassword.save(secret)
    }

    /// What locks the next backup: the person's password, or without one the key Spendiem keeps in
    /// iCloud (CI-1). Off the main thread: iCloud may have to bring the key down.
    static func secretToLock(now: Date, keys: BackupKeys = .live,
                             password: BackupPassword.Lookup = BackupPassword.lookup()) async throws -> String {
        switch password {
        case .found(let own): return own
        case .unavailable: throw Failure.passwordUnavailable
        case .missing: break
        }
        do {
            return try await apart { try keys.secretToLock(now: now) }
        } catch let error as BackupKeys.Failure {
            switch error {
            case .needsPassword: throw Failure.noPassword
            case .ringUnavailable: throw Failure.passwordUnavailable
            case .onItsWay: throw Failure.keyOnItsWay
            case .notInCloud: throw Failure.keyNotSaved
            }
        }
    }

    /// A run is writing right now (`runNow`).
    @MainActor static var isRunning = false

    /// What a run that worked leaves on this phone: when, which file, and whether it went apart.
    /// A daily file clears the note of the one before.
    static func record(_ written: Written, at now: Date, defaults: UserDefaults = .standard) {
        defaults.set(now, forKey: lastKey)
        defaults.set(written.name, forKey: fileKey)
        defaults.removeObject(forKey: failedKey)
        defaults.removeObject(forKey: failedReasonKey)
        defaults.removeObject(forKey: failedPartialKey)
        if let stored = written.aside?.stored {
            defaults.set(stored, forKey: asideKey)
        } else {
            defaults.removeObject(forKey: asideKey)
        }
    }

    /// The file a run wrote, and why it went apart when it did.
    struct Written: Equatable, Sendable {
        var name: String
        var aside: BackupAsideNote?
    }

    /// Heavy work off the main thread.
    private static func apart<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await Task.detached(priority: .userInitiated, operation: work).value
    }

    /// The chosen folder, opened for the length of `work`.
    private static func inFolder<T>(_ work: (URL) throws -> T) throws -> T {
        try within(try folder(), work)
    }

    /// A folder the person picked (now or before), opened for the length of `work`.
    private static func within<T>(_ folder: URL, _ work: (URL) throws -> T) throws -> T {
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }
        return try work(folder)
    }

    /// Today's file, unless that would put less over what today's file, or the newest backup in
    /// the folder, already has (`BackupPlan`). Returns the name written and, apart, why.
    ///
    /// `trustingThisPhone` («Este iPhone es el bueno», 2026-11-11): what would go apart takes
    /// today's name. The backup that had more is first kept as «spendiem-reemplazado-…», a name no
    /// cleanup touches (an apart name would be trimmed with the other apart files, and it may be
    /// the only copy of what this phone no longer has): the file of the day renamed, the newest
    /// daily file of another day copied. If it can't be kept nothing is written, and if the
    /// write fails everything goes back. Nothing is trimmed that night.
    ///
    /// `others`: what else may open the files already there, to compare with them.
    static func writeToday(_ payload: BackupPayload, password: String, others: [String] = [], now: Date,
                           trustingThisPhone: Bool = false) throws -> Written {
        try inFolder { folder in
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
            // A file only in iCloud, not on this phone yet, shows as «.name.icloud».
            let present = Array(Set(names.map(Self.visibleName)))
            func state(of name: String?) -> BackupPlan.Today {
                guard let name else { return .none }
                if names.contains(name) { return holds(folder.appending(path: name), secrets: [password] + others) }
                return present.contains(name) ? .unreadable : .none
            }
            let daily = BackupRetention.fileName(for: now)
            let today = state(of: daily)
            let newestName = BackupRetention.newestDaily(present, now: now)
            let newest = newestName == daily ? today : state(of: newestName)
            let hasMoney = payload.money?.hasContent ?? false
            let reason = BackupPlan.aside(expenses: payload.expenses.count, hasMoney: hasMoney, today: today, newest: newest)
            let plan = BackupPlan.decide(expenses: payload.expenses.count, hasMoney: hasMoney,
                                         today: today, newest: newest,
                                         folderHasBackups: present.contains(where: BackupRetention.isBackupFile),
                                         trustingThisPhone: trustingThisPhone)
            // In iCloud, nothing is trimmed until the last file made it up (iCloud full).
            let previous = UserDefaults.standard.string(forKey: fileKey)
                .flatMap { cloudState(of: folder.appending(path: $0)) }
            let mayTrim = !payload.expenses.isEmpty
                && BackupCloud.mayTrim(folderInCloud: isInCloud(folder), previous: previous)
            switch plan {
            case .newPhone:
                throw Failure.newPhone
            case .aside:
                // The day's file, or the newest, had much more: this one goes apart, and no daily
                // file is trimmed. Of the apart ones only the newest few stay.
                let name = BackupRetention.asideName(for: now)
                try writeChecked(payload, password: password, named: name, in: folder)
                if mayTrim {
                    remove(BackupRetention.asidesToDelete(names, keeping: name, now: now), from: folder)
                }
                // `reason` is never `nil` when the plan is `.aside` (the same function decides both).
                let compared = (reason?.source ?? .today) == .today ? daily : newestName
                return Written(name: name, aside: BackupAsideNote(reason ?? .unreadable, comparedWith: compared, file: name))
            case .daily, .dailyKeepingOld:
                // «Este iPhone es el bueno»: the backup that had more is kept for good as
                // «reemplazado». The file of the day is renamed (its name is about to be written
                // over); the newest daily file, of another day, is copied (it stays where it is,
                // but the daily cleanup would drop it some thirty backups later).
                var moved: String?, copied: String?
                if trustingThisPhone, let reason {
                    let kept = BackupRetention.replacedName(for: now)
                    if reason.source == .today, present.contains(daily) {
                        guard move(daily, to: kept, in: folder) else { throw Failure.oldNotKept }
                        moved = kept
                    } else if reason.source == .newest, let newestName, newestName != daily {
                        guard copyChecked(newestName, to: kept, in: folder) else { throw Failure.oldNotKept }
                        copied = kept
                    }
                }
                do {
                    try writeChecked(payload, password: password, named: daily, in: folder)
                } catch {
                    // Nothing changed: the copy goes (its original is where it was) and the file
                    // of the day gets its name back. If a half-written one is in the way, it
                    // stays as «reemplazado», never lost, and the message says where.
                    if let copied { remove([copied], from: folder) }
                    if let moved, !move(moved, to: daily, in: folder) { throw Failure.notWrittenOldKept(moved) }
                    throw error
                }
                if plan == .daily && mayTrim {
                    remove(BackupRetention.toDelete(Array(Set(names).union([daily])), now: now), from: folder)
                }
                return Written(name: daily, aside: nil)
            }
        }
    }

    /// Copies a file under another name and reads the copy back: only one that comes back byte
    /// for byte counts. Never over a file that's already there.
    private static func copyChecked(_ name: String, to other: String, in folder: URL) -> Bool {
        let target = folder.appending(path: other)
        guard !FileManager.default.fileExists(atPath: target.path(percentEncoded: false)),
              let data = coordinatedRead(folder.appending(path: name)) else { return false }
        var coordination: NSError?
        var wrote = false
        NSFileCoordinator().coordinate(writingItemAt: target, options: .forReplacing, error: &coordination) { url in
            wrote = (try? data.write(to: url, options: .atomic)) != nil
        }
        guard coordination == nil, wrote, coordinatedRead(target) == data else {
            remove([other], from: folder)
            return false
        }
        return true
    }

    /// Never over a file that's already there.
    private static func move(_ name: String, to other: String, in folder: URL) -> Bool {
        let from = folder.appending(path: name), to = folder.appending(path: other)
        var coordination: NSError?
        var moved = false
        NSFileCoordinator().coordinate(writingItemAt: from, options: .forMoving, writingItemAt: to,
                                       options: .forReplacing, error: &coordination) { source, target in
            guard !FileManager.default.fileExists(atPath: target.path(percentEncoded: false)) else { return }
            moved = (try? FileManager.default.moveItem(at: source, to: target)) != nil
        }
        return coordination == nil && moved
    }

    /// «.spendiem-2026-11-01.spendiem.icloud» (in iCloud, not downloaded) is «spendiem-2026-11-01.spendiem».
    static func visibleName(_ name: String) -> String {
        guard name.hasPrefix("."), name.hasSuffix(".icloud") else { return name }
        return String(name.dropFirst().dropLast(".icloud".count))
    }

    /// What today's file holds, or that it can't be read (another password, damaged).
    private static func holds(_ url: URL, secrets: [String]) -> BackupPlan.Today {
        guard let data = coordinatedRead(url), let back = try? BackupKeyring.open(data, secrets: secrets, cloud: .none).payload else {
            return .unreadable
        }
        return .holds(expenses: back.expenses.count, money: back.money?.hasContent ?? false)
    }

    /// Before a restore replaces everything, what there was goes to a folder the person can
    /// open in Archivos (never trimmed: the name isn't a daily one): the backup's folder, or
    /// `chosen`, picked for this copy when there's none. Never to the app's own Documents alone,
    /// which nobody can see (2026-11-11): without a visible copy this throws and the restore
    /// doesn't happen. A cut left half-done goes too (2026-11-02, second audit): restoring
    /// replaces it, and this copy is where it's kept.
    ///
    /// Locking the copy takes a moment off the main thread, and a Wallet payment can be saved in
    /// it: the restore would delete it with no copy (independent review). So once written, the
    /// expenses are counted again and, if any came, the copy is taken again, over the same file.
    @MainActor @discardableResult
    static func safetyCopy(in context: ModelContext, password: String, into chosen: URL? = nil,
                           now: Date = AppClock.now) async throws -> SafetyCopy {
        let target: URL
        if let chosen {
            target = chosen
        } else {
            do { target = try folder() } catch { throw Failure.noPlaceForCopy }
        }
        let name = BackupRetention.safetyName(for: now)
        for attempt in 0..<safetyAttempts {
            let payload = try await writeSafetyCopy(in: context, password: password, named: name,
                                                    into: target, now: now, retry: attempt > 0)
            if try expensesMark(in: context) == mark(of: payload) {
                return SafetyCopy(name: name, folderName: target.lastPathComponent)
            }
        }
        // Payments keep arriving: better not to restore now than to lose one.
        throw Failure.copyNotSaved
    }

    /// The copy taken before a restore: its file and the folder it's in, as the screen says them.
    struct SafetyCopy: Equatable, Sendable {
        var name: String
        var folderName: String
    }

    static let safetyAttempts = 3

    /// How many expenses and the newest date: what a payment arriving changes.
    struct ExpensesMark: Equatable {
        // Edits and replacements can leave both unchanged. Count each complete row,
        // including identical purchases, independently of the fetch order.
        let rows: [BackupExpense: Int]

        init(_ expenses: [BackupExpense]) {
            rows = expenses.reduce(into: [:]) { $0[$1, default: 0] += 1 }
        }
    }

    static func mark(of payload: BackupPayload) -> ExpensesMark {
        ExpensesMark(payload.expenses)
    }

    @MainActor
    static func expensesMark(in context: ModelContext) throws -> ExpensesMark {
        // A different context may have committed while the file was being written.
        let fresh = ModelContext(context.container)
        return try ExpensesMark(fresh.fetch(FetchDescriptor<Expense>()).map(\.backedUp))
    }

    @MainActor
    private static func writeSafetyCopy(in context: ModelContext, password: String, named name: String,
                                        into target: URL, now: Date, retry: Bool) async throws -> BackupPayload {
        // A «Mi dinero» that doesn't open can't be copied, but the expenses still can (and its
        // file is set aside, never deleted, if the restore needs a new one).
        let payload = try (try? snapshot(in: context, now: now, drafts: true))
            ?? snapshot(in: context, now: now, moneyContainer: nil)
        try await apart {
            do {
                // Read back and opened with the password, like every backup: only then it counts.
                try within(target) { folder in
                    try writeChecked(payload, password: password, named: name, in: folder, replacing: retry)
                }
            } catch {
                throw Failure.copyNotSaved
            }
        }
        return payload
    }

    /// What the person sets up by hand and a restore replaces: the budget, the fixed expenses
    /// to come, their own categories and payment methods (with colors, hidden and deleted ones
    /// and the default) and the rules and renames. A phone with any of them isn't empty, even
    /// with no expenses. The main currency isn't here: the welcome picks it on every phone.
    static let personalKeys = [BudgetStore.key, FixedPlan.key, UserCatalog.categoriesKey, UserCatalog.sourcesKey,
                               UserCatalog.defaultSourceKey, UserCatalog.hiddenCategoriesKey,
                               UserCatalog.categoryRulesKey, UserCatalog.deletedCategoriesKey,
                               UserCatalog.merchantRenamesKey, UserCatalog.cardRenamesKey,
                               UserCatalog.categoryColorsKey, UserCatalog.sourceColorsKey,
                               Subscription.key]

    /// What a restore has to do first with what's on this phone (`BackupSafetyPlan`). A «Mi
    /// dinero» that's there and doesn't open has nothing that can be copied: restoring sets its
    /// files aside, never deleted. `settings`: what would travel in a backup right now.
    @MainActor
    static func safetyPlan(in context: ModelContext,
                           money: @autoclosure () -> ModelContainer? = try? DailyBackup.moneyContainer(),
                           settings: [String: BackupSetting] = Settings.current()) -> BackupSafetyPlan {
        // If the expenses can't be counted, there may be some: never «nothing to copy».
        let expenses = (try? context.fetchCount(FetchDescriptor<Expense>())) ?? 1
        var hasMoney = false
        if expenses == 0, let container = money() {
            hasMoney = (try? moneySnapshot(container, drafts: true))?.hasContent ?? true
        }
        return BackupSafetyPlan.decide(expenses: expenses, hasMoney: hasMoney,
                                       configured: BackupSafetyPlan.isConfigured(settings, keys: personalKeys),
                                       folderUsable: folderIsUsable)
    }

    /// The only way the screen restores (2026-11-11): what's on this phone is first copied where
    /// the person can see it, and only then replaced. With something to keep and nowhere to put
    /// it (`chosen` is the folder picked for the copy when the backup has none) it throws before
    /// anything changes. An empty phone has nothing to copy: it returns `nil` for the copy.
    ///
    /// `isStill`: asked once more after the copy, which takes seconds: iCloud may have begun to bring
    /// expenses meanwhile.
    @MainActor @discardableResult
    static func restoreKeepingCopy(_ payload: BackupPayload, in context: ModelContext, password: String,
                                   copyInto chosen: URL? = nil, now: Date = AppClock.now, isStill: () -> Bool = { true },
                                   money: @autoclosure () -> ModelContainer? = try? DailyBackup.moneyContainer(),
                                   settings: [String: BackupSetting] = Settings.current()) async throws -> SafetyCopy? {
        var copy: SafetyCopy?
        if chosen != nil || safetyPlan(in: context, money: money(), settings: settings) != .nothingToCopy {
            copy = try await safetyCopy(in: context, password: password, into: chosen, now: now)
        }
        guard isStill() else { throw Failure.cloudMoved }
        // No suspension between the copy's last count (or the plan) and the restore: both run
        // here, on the main actor, so no payment lands in between.
        try restore(payload, into: context.container, now: now)
        return copy
    }

    // MARK: Copies left inside the app

    /// The app's own Documents, where copies «antes de restaurar» were also written until
    /// 2026-11-11. Archivos doesn't show it.
    static var ownDocuments: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
    }

    /// The copies «antes de restaurar» that earlier restores left inside the app, newest first:
    /// the screen lists them so they can be restored or taken out to Archivos.
    static func strandedCopies(in documents: URL? = ownDocuments) -> [BackupSafetyCopy] {
        guard let documents,
              let names = try? FileManager.default.contentsOfDirectory(atPath: documents.path(percentEncoded: false))
        else { return [] }
        return BackupSafetyCopy.list(names)
    }

    /// Deletes one, because the person asked. Never any other file.
    @discardableResult
    static func removeStranded(_ copy: BackupSafetyCopy, in documents: URL? = ownDocuments) -> Bool {
        guard let documents, BackupRetention.safetyDate(of: copy.name) != nil else { return false }
        return (try? FileManager.default.removeItem(at: documents.appending(path: copy.name))) != nil
    }

    /// Drops the copies inside the app that are also in the backup's folder, byte for byte (until
    /// 2026-11-11 each was written to both): those are already where the person can see them.
    /// Any other stays until it's taken out to Archivos or deleted by hand.
    @discardableResult
    static func tidyStrandedCopies(in documents: URL? = ownDocuments) -> [String] {
        guard let documents else { return [] }
        let copies = strandedCopies(in: documents)
        guard !copies.isEmpty else { return [] }
        return (try? inFolder { folder in
            copies.map(\.name).filter { name in
                let inside = documents.appending(path: name)
                guard let mine = try? Data(contentsOf: inside), !mine.isEmpty,
                      FileManager.default.fileExists(atPath: folder.appending(path: name).path(percentEncoded: false)),
                      coordinatedRead(folder.appending(path: name)) == mine else { return false }
                return (try? FileManager.default.removeItem(at: inside)) != nil
            }
        }) ?? []
    }

    /// Writes a file and reads it back: only a file that comes back byte for byte, and opens with
    /// the password holding the same counts, counts as written. Every coordination error is
    /// checked (a `nil` error pointer let a write that never ran pass, 2026-11-02).
    private static func writeChecked(_ payload: BackupPayload, password: String, named name: String,
                                     in folder: URL, sealed: Data? = nil, replacing: Bool = true) throws {
        let sealed = try sealed ?? BackupSeal.seal(payload, password: password, rounds: BackupKeyring.rounds(for: password))
        let target = folder.appending(path: name)

        var coordination: NSError?
        var problem: Error?
        var wrote = false
        NSFileCoordinator().coordinate(writingItemAt: target, options: .forReplacing, error: &coordination) { url in
            do {
                // Two restores can get the same second, even on different phones.
                // Only a retry of this copy may replace the file we just wrote.
                if !replacing {
                    let names = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path(percentEncoded: false))
                    guard !names.contains(where: { visibleName($0) == name }) else { throw Failure.copyNotSaved }
                }
                try sealed.write(to: url, options: .atomic)
                wrote = true
            } catch {
                problem = error
            }
        }
        guard coordination == nil, problem == nil, wrote else {
            noteCause(coordination ?? problem)
            throw Failure.notWritten
        }

        // Read it back and open it: only a file that opens counts as a backup.
        // «Mi dinero» is compared too: a file without it, when there was some, isn't a backup.
        guard let reread = coordinatedRead(target), reread == sealed,
              let back = try? BackupSeal.open(reread, password: password),
              back.expenses.count == payload.expenses.count,
              back.money?.accounts.count == payload.money?.accounts.count,
              back.money?.cuts.count == payload.money?.cuts.count,
              back.money?.incomes?.count == payload.money?.incomes?.count,
              back.money?.drafts?.count == payload.money?.drafts?.count else { throw Failure.notWritten }
    }

    /// A file's bytes through the coordinator (iCloud may still be bringing it), or `nil`.
    private static func coordinatedRead(_ url: URL) -> Data? {
        var coordination: NSError?
        var data: Data?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordination) { data = try? Data(contentsOf: $0) }
        return coordination == nil ? data : nil
    }

    /// Deletes files the cleanup picked (`BackupRetention.toDelete`, `asidesToDelete`), through
    /// the coordinator.
    private static func remove(_ names: [String], from folder: URL) {
        for old in names {
            var coordination: NSError?
            NSFileCoordinator().coordinate(writingItemAt: folder.appending(path: old), options: .forDeleting,
                                           error: &coordination) { url in
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    // MARK: What goes in

    /// `drafts`: a cut left half-done goes too (only the copy before a restore).
    @MainActor
    static func snapshot(in context: ModelContext, now: Date = AppClock.now, drafts: Bool = false) throws -> BackupPayload {
        try snapshot(in: context, now: now, moneyContainer: moneyContainer(), drafts: drafts)
    }

    @MainActor
    static func snapshot(in context: ModelContext, now: Date = AppClock.now,
                         moneyContainer: ModelContainer?, drafts: Bool = false) throws -> BackupPayload {
        let expenses = try context.fetch(FetchDescriptor<Expense>(sortBy: [SortDescriptor(\.date)]))
        return BackupPayload(createdAt: now, writtenBy: AppVersion.line,
                             expenses: expenses.map(\.backedUp), settings: Settings.current(),
                             money: try moneySnapshot(moneyContainer, drafts: drafts))
    }

    /// «Mi dinero», read without Face ID: the backup is written in the background and the file
    /// is locked with the password anyway. `nil` only when it was never written on this phone; a
    /// store that's there and doesn't open stops the backup, so a file without it never
    /// counts as done (and never makes the cleanup drop the good ones).
    ///
    /// With «Mi dinero» off (2026-11-18), a phone that never had it isn't given an empty
    /// `dinero.store` by a backup or a safety plan: opening it creates the file, and a file
    /// that later didn't open would stop every backup for something the person never saw. One
    /// that's already there is read as before. `evenIfNew`: a restore that brings «Mi dinero»
    /// needs a store to put it in, and still makes one.
    static func moneyContainer(evenIfNew: Bool = false) throws -> ModelContainer? {
        if !evenIfNew, !MoneyStore.hasFile { return nil }
        switch MoneyStore.opened {
        case .success(let container): return container
        case .failure: if MoneyStore.hasFile { throw Failure.moneyUnreadable } else { return nil }
        }
    }

    static func moneySnapshot(_ container: ModelContainer?, drafts: Bool = false) throws -> BackupMoney? {
        guard let container else { return nil }
        let context = ModelContext(container)
        let accounts = try context.fetch(FetchDescriptor<MoneyAccount>(sortBy: [SortDescriptor(\.createdAt)]))
        let cuts = try context.fetch(MoneyCut.finished)
        let incomes = try context.fetch(FetchDescriptor<MoneyIncome>(sortBy: [SortDescriptor(\.createdAt)]))
        let halfDone = drafts ? try MoneyStore.drafts(in: context) : []
        func row(_ cut: MoneyCut) -> BackupMoney.Cut {
            .init(id: cut.id.uuidString, month: cut.month, date: cut.date, mainCurrency: cut.mainCurrency,
                  rates: cut.rates, entries: (cut.entries ?? []).compactMap { entry in
                      guard let account = entry.account else { return nil }
                      return .init(account: account.id.uuidString, balance: BackupNumber.text(entry.balance),
                                   yieldOverride: entry.yieldOverride.map(BackupNumber.text),
                                   movement: entry.movement.map(BackupNumber.text), reviewed: entry.reviewed)
                  },
                  reviewedRates: cut.isDraft ? cut.reviewedRates : nil)
        }
        return BackupMoney(
            accounts: accounts.map { account in
                .init(id: account.id.uuidString, name: account.name, kind: account.kindRaw, currency: account.currency,
                      yearlyRate: account.yearlyRate.map(BackupNumber.text), order: account.order,
                      archived: account.archived, createdAt: account.createdAt,
                      subtype: account.subtype, institution: account.institution)
            },
            cuts: cuts.map(row),
            incomes: incomes.map { income in
                .init(id: income.id.uuidString, name: income.name, institution: income.institution,
                      amount: BackupNumber.text(income.amount), currency: income.currency,
                      since: income.since, archived: income.archived, createdAt: income.createdAt,
                      until: income.until)
            },
            drafts: drafts ? halfDone.map(row) : nil)
    }

    /// Replaces «Mi dinero» with the backup's, in one save. A damaged figure stops it whole.
    static func restoreMoney(_ money: BackupMoney, into container: ModelContainer) throws {
        func number(_ text: String) throws -> Decimal {
            guard let value = BackupNumber.value(text) else { throw Failure.unreadable(.damaged) }
            return value
        }
        func optional(_ text: String?) throws -> Decimal? { try text.map(number) }

        let context = ModelContext(container)
        context.autosaveEnabled = false
        do {
            for cut in try context.fetch(FetchDescriptor<MoneyCut>()) { context.delete(cut) }
            for entry in try context.fetch(FetchDescriptor<MoneyEntry>()) { context.delete(entry) }
            for account in try context.fetch(FetchDescriptor<MoneyAccount>()) { context.delete(account) }
            // An older file has no incomes: the ones here stay.
            if money.incomes != nil {
                for income in try context.fetch(FetchDescriptor<MoneyIncome>()) { context.delete(income) }
            }
            for row in money.incomes ?? [] {
                let income = MoneyIncome(name: row.name, institution: row.institution, amount: try number(row.amount),
                                         currency: row.currency, since: row.since)
                income.id = UUID(uuidString: row.id) ?? UUID()
                income.archived = row.archived
                if let createdAt = row.createdAt { income.createdAt = createdAt }
                income.until = row.until
                context.insert(income)
            }
            var byID: [String: MoneyAccount] = [:]
            for row in money.accounts {
                let account = MoneyAccount(name: row.name, kind: MoneyKind(rawValue: row.kind) ?? .account,
                                           currency: row.currency, yearlyRate: try optional(row.yearlyRate), order: row.order)
                account.id = UUID(uuidString: row.id) ?? UUID()
                account.archived = row.archived
                account.createdAt = row.createdAt
                account.subtype = row.subtype
                account.institution = row.institution
                context.insert(account)
                byID[row.id] = account
            }
            // The copy taken before a restore also brings the cuts that were half-done.
            let rows = money.cuts.map { ($0, false) } + (money.drafts ?? []).map { ($0, true) }
            for (row, isDraft) in rows {
                let cut = MoneyCut(month: row.month, date: row.date, mainCurrency: row.mainCurrency, isDraft: isDraft)
                cut.id = UUID(uuidString: row.id) ?? UUID()
                cut.rates = row.rates
                if isDraft { cut.reviewedRates = row.reviewedRates ?? "" }
                context.insert(cut)
                for line in row.entries {
                    guard let account = byID[line.account] else { throw Failure.unreadable(.damaged) }
                    // A file from before kept no «reviewed»: a finished cut's lines were all looked at.
                    let entry = MoneyEntry(balance: try number(line.balance), account: account,
                                           reviewed: line.reviewed ?? !isDraft)
                    entry.yieldOverride = try optional(line.yieldOverride)
                    entry.movement = try optional(line.movement)
                    context.insert(entry)
                    entry.cut = cut
                }
            }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    /// Every setting the app keeps in `UserDefaults`, read from the app's own domain rather than
    /// from a list of keys, so a setting added later is backed up without anyone remembering to.
    enum Settings {
        static func isOurs(_ key: String) -> Bool {
            let system = ["Apple", "NS", "AK", "PK", "com.apple.", "INNext", "MSV", "WebKit"]
            // What Wallet delivered is of each iPhone: carried to another, it said Wallet was connected there (CI-1).
            return !key.hasPrefix("respaldo.") && key != WalletWatch.oldArrivalKey && !system.contains { key.hasPrefix($0) }
        }

        static func current() -> [String: BackupSetting] {
            guard let id = Bundle.main.bundleIdentifier,
                  let domain = UserDefaults.standard.persistentDomain(forName: id) else { return [:] }
            var settings: [String: BackupSetting] = [:]
            for (key, value) in domain where isOurs(key) {
                if let setting = setting(value) { settings[key] = setting }
            }
            // Always said, even with none: silence means a backup from before there were any.
            if settings[Subscription.key] == nil { settings[Subscription.key] = .text("[]") }
            return settings
        }

        /// The backup is from before the subscriptions (2026-12-24): it can't say there were none,
        /// so the ones on this phone stay.
        static func isBeforeSubscriptions(_ settings: [String: BackupSetting]) -> Bool {
            settings[Subscription.key] == nil
        }

        /// Everything about the charges, which iCloud joins from both phones.
        static let charges: Set<String> = [Subscription.key, Subscription.dismissedKey, SubscriptionBook.unreadableKey, ReminderChoice.key,
                                           FixedPlan.key, FixedPlan.removedKey, AnsweredCharges.key]

        static func put(_ value: BackupSetting, for key: String) {
            let defaults = UserDefaults.standard
            switch value {
            case .text(let text): defaults.set(text, forKey: key)
            case .flag(let flag): defaults.set(flag, forKey: key)
            case .whole(let whole): defaults.set(whole, forKey: key)
            case .number(let number): defaults.set(number, forKey: key)
            case .date(let date): defaults.set(date, forKey: key)
            }
        }

        /// What stays when it is.
        private static let subscriptionKeys = [Subscription.key, Subscription.dismissedKey, SubscriptionBook.unreadableKey, ReminderChoice.key]

        static func setting(_ value: Any) -> BackupSetting? {
            switch value {
            case let text as String: return .text(text)
            case let date as Date: return .date(date)
            case let number as NSNumber:
                if CFGetTypeID(number) == CFBooleanGetTypeID() { return .flag(number.boolValue) }
                if CFNumberIsFloatType(number) { return .number(number.doubleValue) }
                return .whole(number.intValue)
            default: return nil
            }
        }

        /// Replaces this phone's settings with the backup's: what the backup doesn't have goes,
        /// except the subscriptions when it is from before them. `fixed`: the ids of the fixed
        /// expenses that came back with it.
        static func restore(_ settings: [String: BackupSetting], fixed: Set<String> = [], charges: Set<String> = []) {
            let defaults = UserDefaults.standard
            let answered = defaults.string(forKey: AnsweredCharges.key) ?? ""
            let keepsSubscriptions = isBeforeSubscriptions(settings)
            let staying = keepsSubscriptions ? subscriptionKeys : []
            let subscriptions = SubscriptionBook.stored
            let plans = FixedPlan.saved, removed = defaults.string(forKey: FixedPlan.removedKey) ?? ""
            if let id = Bundle.main.bundleIdentifier, let domain = defaults.persistentDomain(forName: id) {
                for key in domain.keys where isOurs(key) && settings[key] == nil && !staying.contains(key) {
                    defaults.removeObject(forKey: key)
                }
            }
            for (key, value) in settings where isOurs(key) {
                put(value, for: key)
            }
            // What the backup brings written down by the app: chosen again, or another iPhone's last choice would undo it.
            let alone = fixed.union(FixedPlan.saved.map(\.id.uuidString))
            if !keepsSubscriptions {
                // The ones there were go everywhere, not only here (`SubscriptionMerge`).
                if !LenientList.isList(subscriptions) { defaults.set(subscriptions, forKey: SubscriptionBook.unreadableKey) }
                if LenientList.isList(SubscriptionBook.stored), !(subscriptions + SubscriptionBook.stored).isEmpty {
                    defaults.set(SubscriptionMerge.restoring(SubscriptionBook.stored, over: subscriptions, alone: alone), forKey: Subscription.key)
                }
            }
            // The same with the ones about to start: one the backup doesn't have came back from the
            // other phone, next to the charge that waited for its payment.
            let list = defaults.string(forKey: FixedPlan.key) ?? ""
            let known = FixedPlan.removed(FixedPlan.joinRemoved(removed, defaults.string(forKey: FixedPlan.removedKey) ?? ""))
            let new = FixedPlan.replacing(plans, with: FixedPlan.decode(list), removed: known, anew: true)
            if !new.list.isEmpty { defaults.set(FixedPlan.encode(new.list, keepingUnreadFrom: list), forKey: FixedPlan.key) }
            if !new.removed.isEmpty { defaults.set(FixedPlan.encode(removed: new.removed), forKey: FixedPlan.removedKey) }
            if keepsSubscriptions {
                // It brings back as fixed one that now waits for its payment (it kept the id): the
                // two would be set apart. As it was in the backup, it stays.
                for one in SubscriptionBook.saved where alone.contains(one.id.uuidString) && one.way == nil { SubscriptionBook.remove(one.id) }
                if LenientList.isList(subscriptions), Subscription.everyone(subscriptions).contains(where: { alone.contains($0.id.uuidString) || $0.way == .alone }) {
                    defaults.set(SubscriptionMerge.restoring("", over: SubscriptionBook.stored, alone: alone, staying: true), forKey: Subscription.key)
                }
            }
            // A charge the backup brings, deleted since: without this, the other iPhone took it away again.
            // The ones about to start too: with their first one deleted since, the whole series was lost.
            let present = charges.union(FixedPlan.saved.map { AnsweredCharges.original($0.id.uuidString) })
            let taken = AnsweredCharges.restoring(present, over: answered, with: defaults.string(forKey: AnsweredCharges.key) ?? "", now: .now)
            if taken != "[]" { defaults.set(taken, forKey: AnsweredCharges.key) }
            // With iCloud, the budget and catalog would otherwise come back from there at launch.
            for key in BudgetSync.keys { BudgetSync.push(defaults.string(forKey: key) ?? "", for: key) }
        }
    }

    // MARK: Restoring

    /// Reads a file the person picked (it may be only in iCloud, not yet on the phone).
    static func read(_ url: URL, password: String) throws -> BackupPayload {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let data = coordinatedRead(url) else { throw Failure.unreadable(.damaged) }
        do { return try BackupSeal.open(data, password: password) } catch let error as BackupError {
            throw Failure.unreadable(error)
        }
    }

    /// Reads a file with whatever this phone has: `password`, the person's or the one just typed, and
    /// Spendiem's keys. A key still on its way says so instead of blaming the password (CI-1).
    static func open(_ url: URL, password: String?, keys: BackupKeys = .live) throws -> (payload: BackupPayload, secret: String) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        // One listed from the backup's folder opens with that folder's permission, not its own.
        let place = try? folder(), folderAccess = place?.startAccessingSecurityScopedResource() ?? false
        defer { if folderAccess { place?.stopAccessingSecurityScopedResource() } }
        guard let data = coordinatedRead(url) else { throw Failure.notDownloaded }
        do {
            return try BackupKeyring.open(data, secrets: keys.secrets(password: password), cloud: keys.cloud())
        } catch BackupKeyring.Closed.keyOnItsWay {
            throw Failure.keyOnItsWay
        } catch BackupKeyring.Closed.needsICloud {
            throw Failure.keyNeedsICloud
        } catch BackupKeyring.Closed.needsPassword {
            throw Failure.unreadable(.wrongPassword)
        } catch let error as BackupError {
            throw Failure.unreadable(error)
        }
    }

    /// The backups there are, newest first: to go back to a day.
    nonisolated static func previous(now: Date = AppClock.now) -> [Previous] {
        if UserDefaults.standard.data(forKey: folderKey) == nil { resolveOwnCloud() }
        return (try? inFolder { previous(in: $0) }) ?? []
    }

    /// One a day: the day the app changed its name has two, and the one with today's name is the last (`BackupRetention.newestDaily`).
    nonisolated static func previous(in folder: URL) -> [Previous] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
        let days = Dictionary(grouping: Set(names.map(visibleName))) { BackupRetention.day(of: $0) }
        return days.compactMap { day, names in
            guard let day = day.flatMap(date(ofDay:)), let name = BackupRetention.newestDaily(Array(names), now: day) else { return nil }
            return Previous(url: folder.appending(path: name), day: day)
        }.sorted { $0.day > $1.day }
    }

    /// `previous`, or an example of it for the screenshots.
    nonisolated static var listed: [Previous] {
        #if DEBUG
        if DemoData.backupSample {
            return (0..<4).compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: AppClock.now) }
                .map { Previous(url: .temporaryDirectory.appending(path: BackupRetention.fileName(for: $0)), day: $0) }
        }
        #endif
        return previous()
    }

    struct Previous: Identifiable, Equatable, Sendable {
        let url: URL
        let day: Date
        var id: URL { url }
    }

    /// «2026-12-24», at noon: no time zone turns it into the day before.
    static func date(ofDay day: String) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return BackupRetention.calendar().date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }

    /// What iCloud doesn't bring to a new phone whose expenses came down by themselves: «Mi dinero», the
    /// budget and the settings, each only where there is nothing. The charges are left to iCloud, which
    /// brings them: an old list would write down again one already paid.
    static func fillTheRest(from payload: BackupPayload, money container: @autoclosure () throws -> ModelContainer? = try moneyContainer(evenIfNew: true),
                            synced: (String) -> String? = BudgetSync.value) throws {
        if let money = payload.money, money.hasContent, let container = try container(),
           try moneySnapshot(container, drafts: true)?.hasContent != true {
            try restoreMoney(money, into: container)
        }
        let defaults = UserDefaults.standard
        func isEmpty(_ key: String) -> Bool {
            if let here = defaults.object(forKey: key) { guard let text = here as? String, text.isEmpty else { return false } }
            return !BudgetSync.keys.contains(key) || (synced(key) ?? "").isEmpty
        }
        // The budget and its days go together, or not at all.
        let budget = [BudgetStore.key, BudgetHistory.key], bringsBudget = budget.allSatisfy(isEmpty)
        for (key, value) in payload.settings where Settings.isOurs(key) && !Settings.charges.contains(key) {
            guard budget.contains(key) ? bringsBudget : isEmpty(key) else { continue }
            Settings.put(value, for: key)
        }
        defaults.synchronize()
    }

    /// Replaces every expense and setting with the backup's, all at once: one save, so it's
    /// either the old data or the new, never a mix. Settings change only after the save.
    /// «Mi dinero» first (a format-1 file has none and leaves it as it is), then the expenses.
    /// Two stores can't be saved as one: if the expenses fail after «Mi dinero» changed, «Mi
    /// dinero» goes back to what it was, so «nothing changed» stays true. The safety copy taken
    /// before covers both anyway.
    @MainActor
    static func restore(_ payload: BackupPayload, into container: ModelContainer, now: Date = AppClock.now) throws {
        // One left halfway goes first: this one would take the place of its note.
        if RestoreJournal.isPending { RestoreJournal.recover(in: ModelContext(container), settingAside: true) }
        guard !RestoreJournal.isPending else { throw Failure.restoreUnfinished }
        // A file without «Mi dinero» never needs it open, except for the one case below.
        guard payload.money != nil else {
            guard MoneyStore.hasFile, case .failure = MoneyStore.opened else {
                return try restore(payload, into: container, money: nil)
            }
            return try restoreSettingAsideHiddenMoney(payload, into: container, now: now)
        }
        // Before anything changes: a backup that can't be turned into expenses, or whose «Mi
        // dinero» wouldn't restore whole, stops here, and a damaged «Mi dinero» is never set
        // aside for nothing (independent review).
        _ = try payload.expenses.map { try Expense(backup: $0) }
        guard payload.money?.isWhole ?? true else { throw Failure.unreadable(.damaged) }
        do {
            try restore(payload, into: container, money: moneyContainer(evenIfNew: true))
        } catch Failure.moneyUnreadable {
            // Once more first: a store busy a moment ago may open now.
            MoneyStore.forget()
            if case .success(let again) = MoneyStore.opened {
                return try restore(payload, into: container, money: again)
            }
            // «Mi dinero» is there and doesn't open: restoring is what fixes it (2026-11-02, second
            // audit). Its files go aside, never deleted, and a new one takes the backup's.
            let note = try RestoreJournal.begin(payload, moneyFiles: moneyFiles())
            let moved: [(from: URL, to: URL)]
            do { moved = try setAsideMoneyFiles(at: MoneyStore.url, now: now) } catch {
                RestoreJournal.forget()
                throw error
            }
            try RestoreJournal.reached(.moneyAside)
            MoneyStore.forget()
            guard case .success(let fresh) = MoneyStore.opened else {
                undoSetAside(moved, at: MoneyStore.url)
                RestoreJournal.forget()
                throw Failure.moneyNotReady
            }
            do {
                try restore(payload, into: container, money: fresh, wasDamaged: true, noted: note)
            } catch where RestoreJournal.isClosed(error) {
                throw error
            } catch Failure.halfRestored {
                // «Mi dinero» is the backup's already: that stays, the damaged one aside.
                RestoreJournal.forget()
                throw Failure.halfRestored
            } catch {
                // Nothing went in: the new store goes and the old files come back as they were,
                // never an empty «Mi dinero» with the good one hidden.
                undoSetAside(moved, at: MoneyStore.url)
                RestoreJournal.forget()
                throw error
            }
        }
    }

    /// «Mi dinero» off, its store there and not opening, and a backup without it (2026-11-18):
    /// `moneyUnreadable` says restoring a backup sets what doesn't open aside, and with a backup
    /// without «Mi dinero» it used to leave it where it was, so every night failed the same. Its
    /// files go aside, never deleted, and no new store is made: with none there, the backups go
    /// on without it (`moneyContainer`). If the expenses don't go in, the files come back as
    /// they were. Checked before anything moves, like the other restore.
    @MainActor
    private static func restoreSettingAsideHiddenMoney(_ payload: BackupPayload, into container: ModelContainer,
                                                       now: Date) throws {
        _ = try payload.expenses.map { try Expense(backup: $0) }
        // Once more first, like the other restore: a store busy a moment ago may open now, and
        // set aside it would be left out of every backup after (independent review, 2026-11-19).
        // `opened` keeps no failure, so this is a second try.
        if case .success = MoneyStore.opened { return try restore(payload, into: container, money: nil) }
        let note = try RestoreJournal.begin(payload, moneyFiles: moneyFiles())
        let moved: [(from: URL, to: URL)]
        do { moved = try setAsideMoneyFiles(at: MoneyStore.url, now: now) } catch {
            RestoreJournal.forget()
            throw error
        }
        try RestoreJournal.reached(.moneyAside)
        MoneyStore.forget()
        do {
            try restore(payload, into: container, money: nil, noted: note)
        } catch where RestoreJournal.isClosed(error) {
            throw error
        } catch {
            undoSetAside(moved, at: MoneyStore.url)
            RestoreJournal.forget()
            throw error
        }
    }

    /// Puts set-aside files back where they were, after removing the new store made in their place.
    static func undoSetAside(_ moved: [(from: URL, to: URL)], at url: URL) {
        MoneyStore.forget()
        let manager = FileManager.default
        let folder = url.deletingLastPathComponent()
        for suffix in ["", "-wal", "-shm"] {
            try? manager.removeItem(at: folder.appending(path: url.lastPathComponent + suffix))
        }
        for file in moved { try? manager.moveItem(at: file.to, to: file.from) }
    }

    private static let storeParts = ["", "-wal", "-shm"]

    /// The files of «Mi dinero» right now, and the ones earlier restores set aside.
    static func moneyFiles(at url: URL = MoneyStore.url) -> RestoreJournal.MoneyFiles {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path(percentEncoded: false))) ?? []
        let store = url.lastPathComponent
        return .init(here: storeParts.filter { names.contains(store + $0) }, aside: names.filter { $0.hasPrefix(store + ".danado-") })
    }

    /// Puts back the files a restore set aside before the app closed. Closed while moving them, the
    /// ones that hadn't moved are the good ones: only with all of them aside is what's in their place new.
    static func returnMoneyFiles(_ before: RestoreJournal.MoneyFiles, at url: URL = MoneyStore.url) {
        let folder = url.deletingLastPathComponent(), known = Set(before.aside)
        let new = moneyFiles(at: url).aside.filter { !known.contains($0) }
        // The longest ending first: every name ends in the empty one.
        let moved = new.map { name -> (from: URL, to: URL, part: String) in
            let part = storeParts.first { !$0.isEmpty && name.hasSuffix($0) } ?? ""
            return (folder.appending(path: url.lastPathComponent + part), folder.appending(path: name), part)
        }
        guard !moved.isEmpty else { return }
        if Set(moved.map(\.part)) == Set(before.here) {
            undoSetAside(moved.map { ($0.from, $0.to) }, at: url)
        } else {
            MoneyStore.forget()
            for file in moved { try? FileManager.default.moveItem(at: file.to, to: file.from) }
        }
    }

    /// `wasDamaged`: «Mi dinero» was set aside for this restore, so there's nothing to put back
    /// if the expenses fail. `noted`: what was already written down before setting it aside.
    @MainActor
    static func restore(_ payload: BackupPayload, into container: ModelContainer,
                        money moneyContainer: ModelContainer?, wasDamaged: Bool = false,
                        noted: RestoreJournal.Note? = nil) throws {
        // One left halfway goes first: this one would take the place of its note.
        if noted == nil, RestoreJournal.isPending { RestoreJournal.recover(in: ModelContext(container), settingAside: true) }
        guard noted != nil || !RestoreJournal.isPending else { throw Failure.restoreUnfinished }
        let expenses = try payload.expenses.map { try Expense(backup: $0) }
        var note = try noted ?? RestoreJournal.begin(payload)
        var changedMoney = false
        do {
            try RestoreJournal.reached(.noted)
            if let money = payload.money {
                // The file brings «Mi dinero» and there's none to put it in: nothing changes.
                guard let moneyContainer else { throw Failure.moneyNotReady }
                // Drafts included: if the expenses fail, «Mi dinero» comes back whole.
                if !wasDamaged {
                    note.moneyBefore = try moneySnapshot(moneyContainer, drafts: true)
                    try RestoreJournal.write(note)
                }
                try restoreMoney(money, into: moneyContainer)
                changedMoney = true
                try RestoreJournal.reached(.moneySaved)
            }
        } catch where RestoreJournal.isClosed(error) {
            throw error
        } catch {
            if noted == nil { RestoreJournal.forget() }
            throw error
        }
        let context = ModelContext(container)
        context.autosaveEnabled = false
        context.author = note.author
        let saving: RestoreJournal.Saving
        do {
            let old = try context.fetch(FetchDescriptor<Expense>())
            var answers = ""
            if case .text(let text) = payload.settings[AnsweredCharges.key] { answers = text }
            let kept = RecurringExpenses.unheard(old, by: expenses, answers: answers)
            RecurringExpenses.noteRestored(old, by: expenses + kept)
            RecurringExpenses.replace(old, with: expenses, keeping: kept, in: context)
            saving = .init(fixed: Set(expenses.filter { $0.repeatsMonthly == true }.compactMap(\.fixedID)),
                           charges: Set(expenses.flatMap(RecurringExpenses.charges)),
                           settings: try RestoreJournal.snapshot(Settings.isOurs))
            note.saving = saving
            try RestoreJournal.write(note)
            try RestoreJournal.reached(.beforeSaving)
            if context.hasChanges {
                try context.save()
            } else {
                // No save transaction to look up after a crash. Commit the decision
                // atomically in the journal before any settings are replaced.
                note.expensesUnchanged = true
                try RestoreJournal.write(note)
            }
        } catch where RestoreJournal.isClosed(error) {
            throw error
        } catch {
            context.rollback()
            RestoreJournal.undoMarks(note)
            if changedMoney, let moneyContainer {
                // «Mi dinero» already changed. Only «nothing changed» if it really went back; if
                // not, the note stays, to try again when the app opens.
                guard let before = note.moneyBefore else { throw Failure.halfRestored }
                do { try restoreMoney(before, into: moneyContainer) } catch { throw Failure.halfRestored }
            }
            if noted == nil { RestoreJournal.forget() }
            throw error
        }
        try RestoreJournal.reached(.expensesSaved)
        #if DEBUG
        if [RestoreJournal.closesAt, RestoreJournal.closesForReal].contains(.settingsHalf) { try halfTheSettings(payload.settings) }
        #endif
        finishRestoring(payload.settings, fixed: saving.fixed, charges: saving.charges)
        try RestoreJournal.reached(.settingsSaved)
        RestoreJournal.forget()
        // At once, not when the app is next opened: meanwhile the other iPhone took for written down the
        // charges it still saw from before (2026-12-25, independent review).
        _ = try? RecurringExpenses.logDue(in: ModelContext(container))
        WidgetBridge.refreshAfterIntent()
    }

    /// The settings, once the expenses are in.
    static func finishRestoring(_ settings: [String: BackupSetting], fixed: Set<String>, charges: Set<String>) {
        Settings.restore(settings, fixed: fixed, charges: charges)
        // «Aparte» compared the data that was just replaced (2026-11-11): the next backup says.
        UserDefaults.standard.removeObject(forKey: asideKey)
    }

    #if DEBUG
    /// The settings as an app closed in the middle of them leaves them, for the tests.
    private static func halfTheSettings(_ settings: [String: BackupSetting]) throws {
        for (key, value) in settings.sorted(by: { $0.key < $1.key }).prefix(settings.count / 2) {
            if case .text(let text) = value { UserDefaults.standard.set(text, forKey: key) }
        }
        try RestoreJournal.reached(.settingsHalf)
    }
    #endif

    /// Moves a store that doesn't open, with its `-wal` and `-shm`, to «dinero.store.danado-<fecha>»
    /// next to it: never deleted, and a new store can be made in its place. All or nothing: a
    /// journal left behind would be read into the new store.
    @discardableResult
    static func setAsideMoneyFiles(at url: URL, now: Date = AppClock.now) throws -> [(from: URL, to: URL)] {
        let manager = FileManager.default
        let folder = url.deletingLastPathComponent()
        var base = url.lastPathComponent + ".danado-" + BackupRetention.stamp(now, withTime: true)
        var extra = 1
        while manager.fileExists(atPath: folder.appending(path: base).path(percentEncoded: false)) {
            extra += 1
            base = url.lastPathComponent + ".danado-" + BackupRetention.stamp(now, withTime: true) + "-\(extra)"
        }
        var moved: [(from: URL, to: URL)] = []
        for suffix in ["", "-wal", "-shm"] {
            let from = folder.appending(path: url.lastPathComponent + suffix)
            guard manager.fileExists(atPath: from.path(percentEncoded: false)) else { continue }
            let to = folder.appending(path: base + suffix)
            do {
                try manager.moveItem(at: from, to: to)
                moved.append((from, to))
            } catch {
                for file in moved { try? manager.moveItem(at: file.to, to: file.from) }
                throw Failure.moneyNotReady
            }
        }
        return moved
    }
}

/// The backup's password, in this phone's Keychain so the nightly run locks the file without
/// asking. Only this device, readable after the first unlock (the run happens at night).
enum BackupPassword {
    private static let service = "centavo.respaldo"
    private static let account = "contrasena"

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    /// What the Keychain says: the password, that there is none, or that it can't be read right
    /// now (locked since the phone was turned on, or another error). Only `missing` means
    /// «create one» (2026-11-02, second audit: a locked Keychain at night said so, wrongly).
    enum Lookup: Equatable {
        case found(String)
        case missing
        case unavailable(OSStatus)
    }

    static func lookup() -> Lookup {
        var item: CFTypeRef?
        var ask = query
        ask[kSecReturnData as String] = true
        ask[kSecMatchLimit as String] = kSecMatchLimitOne
        let status = SecItemCopyMatching(ask as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data, let password = String(data: data, encoding: .utf8) else {
                return .unavailable(errSecDecode)
            }
            return .found(password)
        case errSecItemNotFound:
            return .missing
        default:
            return .unavailable(status)
        }
    }

    /// The password, or only when there is none, «create one».
    static func current() throws -> String {
        switch lookup() {
        case .found(let password): return password
        case .missing: throw DailyBackup.Failure.noPassword
        case .unavailable: throw DailyBackup.Failure.passwordUnavailable
        }
    }

    static func read() -> String? {
        if case .found(let password) = lookup() { return password }
        return nil
    }

    /// The person goes on with Spendiem's key. Only once what it locked still opens (`BackupKeys.keepHere`).
    static func forget() -> Bool {
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    /// Changes the one there is, or adds it if there's none. Never deletes first: a failed add
    /// after a delete left the phone with no password at all.
    @discardableResult
    static func save(_ password: String) -> Bool {
        let data = Data(password.utf8)
        let updated = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if updated == errSecSuccess { return true }
        guard updated == errSecItemNotFound else { return false }
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    /// Face ID (or the phone's passcode) before showing it.
    static func unlock(reason: String) async -> Bool {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return false }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}
