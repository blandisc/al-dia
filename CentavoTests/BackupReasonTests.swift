import CentavoCore
import SwiftData
import XCTest
@testable import Centavo

/// El primer respaldo que la app hace sola, en quien viene de la 454 con una carpeta elegida (26 dic 2026): en un iPhone
/// de verdad quedó marcado como fallido y no se supo por qué. Cada fallo se provoca de verdad, con `runNow`.
@MainActor
final class BackupReasonTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 820_000_000)
    private var saved: [String: Any] = [:]
    private var place: URL!, downloads: URL!, cloud: URL!

    override func setUp() async throws {
        try XCTSkipUnless(BackupPassword.lookup() == .missing, "Este simulador ya tiene contraseña")
        saved = UserDefaults.standard.dictionaryRepresentation().filter { $0.key.hasPrefix("respaldo.") }
        clean()
        place = FileManager.default.temporaryDirectory.appending(path: "motivo-\(UUID().uuidString)")
        (downloads, cloud) = (place.appending(path: "Downloads"), place.appending(path: "Llaves"))
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        try DailyBackup.choose(folder: downloads)
    }

    override func tearDown() async throws {
        guard let place else { return }
        clean()
        for (key, value) in saved { UserDefaults.standard.set(value, forKey: key) }
        for url in [downloads, cloud, place] { if let url { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path()) } }
        try? FileManager.default.removeItem(at: place)
    }

    private func clean() {
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix("respaldo.") { UserDefaults.standard.removeObject(forKey: key) }
    }

    private func keys(in folder: URL?) -> BackupKeys {
        BackupKeys(folder: { folder }, ring: .init(read: { [] }, write: { _ in true }), defaults: { .standard })
    }

    /// Lo que hace `runIfDue`; regresa lo que quedó escrito además de la carpeta.
    @discardableResult
    private func run(keys folder: URL?) async throws -> Set<String> {
        let store = try ModelContainer(for: Expense.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        store.mainContext.insert(Expense(amount: 10, merchant: "Prueba", date: now))
        try store.mainContext.save()
        _ = try? await DailyBackup.runNow(in: store.mainContext, now: now, byItself: true, keys: keys(in: folder))
        return Set(UserDefaults.standard.dictionaryRepresentation().keys.filter { $0.hasPrefix("respaldo.") })
            .subtracting([DailyBackup.folderKey, DailyBackup.folderNameKey])
    }

    private func close(_ folder: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folder.path())
    }

    /// Las dos claves que dejan un fallo que hay que decir: cuándo y por qué.
    private let said: Set<String> = [DailyBackup.failedKey, DailyBackup.failedReasonKey]

    private func assertSays(_ failure: DailyBackup.Failure, _ left: Set<String>, line: UInt = #line) {
        XCTAssertEqual(left, said, line: line)
        XCTAssertEqual(DailyBackup.lastFailure, now, line: line)
        XCTAssertEqual(DailyBackup.lastFailureReason?.failure, failure, line: line)
        XCTAssertTrue(DailyBackup.lastFailureText().contains(String(localized: failure.onItsScreen)), line: line)
    }

    // MARK: Los que dejan la marca

    func testTheFolderIsGone() async throws {
        try FileManager.default.removeItem(at: downloads)
        assertSays(.folderGone, try await run(keys: cloud))
        XCTAssertNotNil(DailyBackup.lastFailureReason?.cause, "Por qué no abrió el permiso")
        // Sin iCloud no se ofrece una carpeta que no existe.
        XCTAssertFalse(DailyBackup.hasCloud)
        XCTAssertFalse(DailyBackup.lastFailureText().contains("iCloud"), DailyBackup.lastFailureText())
    }

    func testTheFolderNoLongerLetsWrite() async throws {
        try close(downloads)
        assertSays(.notWritten, try await run(keys: cloud))
        XCTAssertEqual(DailyBackup.lastFailureReason?.cause?.hasPrefix(NSCocoaErrorDomain), true, "Lo que dijo el sistema")
        XCTAssertFalse(DailyBackup.lastFailureText().contains("Cocoa"), "La persona no lee el código técnico")
        let number = try XCTUnwrap(DailyBackup.lastFailureReason?.cause?.split(separator: " ").last)
        XCTAssertEqual(DailyBackup.lastFailureCode(), String(localized: "Código \(String(number))"))
    }

    func testBackUpNowIsOffOnlyWhileItIsMadeOrGoingUp() {
        XCTAssertTrue(BackupStage.preparing.isBusy)
        XCTAssertTrue(BackupStage.uploading.isBusy)
        XCTAssertFalse(BackupStage.waiting.isBusy, "Sin internet se puede otra vez")
        XCTAssertFalse(BackupStage.done.isBusy)
    }

    func testTheKeyCannotBeKeptInICloud() async throws {
        try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: cloud.path())
        assertSays(.keyNotSaved, try await run(keys: cloud))
        XCTAssertEqual(DailyBackup.lastFailureReason?.cause?.hasPrefix(NSCocoaErrorDomain), true)
    }

    func testNoICloudForTheKey() async throws {
        assertSays(.noPassword, try await run(keys: nil))
    }

    func testABackupThereWithAnotherPassword() async throws {
        let old = BackupPayload(createdAt: now, writtenBy: "454", expenses: [], settings: [:], money: nil)
        try BackupSeal.seal(old, password: "otra-clave", rounds: BackupSeal.rounds)
            .write(to: downloads.appending(path: BackupRetention.fileName(for: now.addingTimeInterval(-86_400))))
        assertSays(.passwordElsewhere, try await run(keys: cloud))
        // La que escribe la persona se comprueba con ese respaldo antes de guardarla.
        XCTAssertFalse(try DailyBackup.isTheirs("otra-clav", now: now))
        XCTAssertTrue(try DailyBackup.isTheirs("otra-clave", now: now))
    }

    // MARK: Los que no la dejan

    func testAKeyOnItsWayOnlyWaits() async throws {
        try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
        try Data().write(to: cloud.appending(path: ".una.\(BackupKey.fileExtension).icloud"))
        let left = try await run(keys: cloud)
        XCTAssertEqual(left, [BackupKeys.waitingKey])
    }

    func testABackupNotDownloadedOnlyWaits() async throws {
        let name = BackupRetention.fileName(for: now.addingTimeInterval(-86_400))
        try Data().write(to: downloads.appending(path: ".\(name).icloud"))
        let left = try await run(keys: cloud)
        XCTAssertEqual(left, [])
    }

    func testAllWell() async throws {
        let left = try await run(keys: cloud)
        XCTAssertTrue(left.contains(DailyBackup.lastKey))
        XCTAssertTrue(left.isDisjoint(with: said))
    }

    // MARK: Lo que se guarda y se dice

    /// Uno que sale bien borra el motivo, y un fallo sin motivo no hereda el de antes.
    func testTheReasonGoesWithItsFailure() async throws {
        try FileManager.default.removeItem(at: downloads)
        try await run(keys: cloud)
        DailyBackup.noteFailure(nil, at: now.addingTimeInterval(60))
        XCTAssertNil(DailyBackup.lastFailureReason)
        XCTAssertEqual(DailyBackup.lastFailureText(), String(localized: "El último intento no se pudo hacer."))
        try await run(keys: cloud)
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        try DailyBackup.choose(folder: downloads)
        let left = try await run(keys: cloud)
        XCTAssertTrue(left.isDisjoint(with: said))
    }

    /// Ni la carpeta ni la ruta: solo el motivo y el número del sistema.
    func testItKeepsNothingPersonal() async throws {
        try close(downloads)
        try await run(keys: cloud)
        let stored = "\(UserDefaults.standard.object(forKey: DailyBackup.failedReasonKey) ?? "")"
        for word in ["Downloads", "/", "Prueba"] { XCTAssertFalse(stored.contains(word), word) }
    }

    func testEveryReasonComesBackAsItWas() {
        for failure in DailyBackup.Failure.saidOfABackup + [.notWrittenOldKept("spendiem-reemplazado.spendiem")] {
            DailyBackup.noteFailure(failure, at: now)
            XCTAssertEqual(DailyBackup.lastFailureReason?.failure, failure)
        }
    }

    /// Sin ninguno bueno todavía, la pantalla decía «El primero se hace solo al abrir la app» y callaba el fallo.
    func testTheScreenSaysTheFirstOneFailed() {
        DailyBackup.noteFailure(DailyBackup.Failure.folderGone, at: now)
        XCTAssertEqual(DailyBackup.firstText(isReady: true), DailyBackup.lastFailureText())
        DailyBackup.noteFailure(nil, at: now)
        UserDefaults.standard.removeObject(forKey: DailyBackup.failedKey)
        XCTAssertEqual(DailyBackup.firstText(isReady: true), String(localized: "El primero se hace solo al abrir la app."))
    }

    /// Dice dónde quedó el último, aunque la carpeta cambie después; y sin iCloud no se quita la elegida.
    func testItSaysWhereTheLastOneWasLeft() async throws {
        try await run(keys: cloud)
        XCTAssertEqual(DailyBackup.lastPlace, String(localized: "la carpeta «\("Downloads")»"))
        XCTAssertNil(DailyBackup.lastFailure)
        try XCTSkipIf(DailyBackup.ownCloudFolder != nil, "Este simulador tiene iCloud")
        XCTAssertFalse(DailyBackup.useOwnCloud())
        XCTAssertEqual(DailyBackup.folderName, "Downloads", "Sin iCloud se queda la que eligió")
    }

    /// Cambiar de carpeta no toca lo que había: ni en la que se deja ni en la que se elige.
    func testChangingFolderLeavesTheOldBackupsAlone() async throws {
        let other = place.appending(path: "Otra")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try await run(keys: cloud)
        let first = try XCTUnwrap(FileManager.default.contentsOfDirectory(atPath: downloads.path()).first { $0.hasSuffix(".spendiem") })
        for folder in [downloads, other] {
            try Data("de antes".utf8).write(to: XCTUnwrap(folder).appending(path: "al-dia-2026-12-01.aldia"))
            try Data("mío".utf8).write(to: XCTUnwrap(folder).appending(path: "notas.txt"))
        }
        func inside(_ folder: URL) throws -> [String: Data] {
            try Dictionary(uniqueKeysWithValues: FileManager.default.contentsOfDirectory(atPath: folder.path()).map { ($0, try Data(contentsOf: folder.appending(path: $0))) })
        }
        let before = try inside(downloads), already = try inside(other)
        try DailyBackup.choose(folder: other)
        try await run(keys: cloud)
        XCTAssertNil(DailyBackup.lastFailure)
        XCTAssertEqual(try inside(downloads), before, "La carpeta que se dejó")
        let after = try inside(other)
        for (name, data) in already { XCTAssertEqual(after[name], data, name) }
        XCTAssertNotNil(after[first], "El respaldo nuevo va a la que se eligió")
        XCTAssertEqual(DailyBackup.lastPlace, String(localized: "la carpeta «\("Otra")»"))
    }

    /// Los cinco que se pueden resolver ahí mismo traen su botón.
    func testEachReasonHasWhatSolvesIt() {
        let ways: [(DailyBackup.Failure, DailyBackup.Failure.Fix?)] = [
            (.folderGone, .folder), (.notWritten, .folder), (.keyNotSaved, .ownPassword), (.noPassword, .ownPassword),
            (.passwordElsewhere, .theirPassword), (.passwordUnavailable, nil)
        ]
        for (failure, fix) in ways { XCTAssertEqual(failure.fix, fix, failure.name) }
    }
}
