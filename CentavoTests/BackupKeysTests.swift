import CentavoCore
import os
import XCTest
@testable import Centavo

/// Dos carpetas hacen de iCloud y del iPhone: lo que pasa si la llave llega tarde, a medias o nunca.
final class BackupKeysTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_300_000)
    private var cloud = URL.temporaryDirectory
    private var suites: [String] = []

    override func setUpWithError() throws {
        cloud = URL.temporaryDirectory.appending(path: "llaves-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: cloud)
        suites.forEach { UserDefaults().removePersistentDomain(forName: $0) }
    }

    private func phone(in folder: URL?, locked: Bool = false) -> BackupKeys {
        let suite = "llaves-\(UUID().uuidString)"
        suites.append(suite)
        let kept = OSAllocatedUnfairLock<[BackupKey]>(initialState: [])
        return BackupKeys(folder: { folder },
                          ring: .init(read: { locked ? nil : kept.withLock { $0 } }, write: { keys in kept.withLock { $0 = keys }; return true }),
                          defaults: { UserDefaults(suiteName: suite)! })
    }

    private var files: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: cloud.path(percentEncoded: false))) ?? []).sorted() }

    func testANewPhoneLocksWithTheKeyTheOtherOneMade() throws {
        let first = phone(in: cloud), second = phone(in: cloud)
        let secret = try first.secretToLock(now: now)
        XCTAssertEqual(try first.secretToLock(now: now + 60), secret)
        XCTAssertEqual(try second.secretToLock(now: now + 120), secret)
        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(second.secrets(password: "la mía"), ["la mía", secret])
    }

    func testWhileTheKeyIsComingDownItWaitsAndMakesNone() throws {
        let secret = try phone(in: cloud).secretToLock(now: now)
        let name = try XCTUnwrap(files.first), whole = cloud.appending(path: name), waiting = cloud.appending(path: ".\(name).icloud")
        try FileManager.default.moveItem(at: whole, to: waiting)
        let new = phone(in: cloud)
        XCTAssertEqual(new.cloud(), .arriving([]))
        for later in [0, 3600] { XCTAssertThrowsError(try new.secretToLock(now: now + Double(later))) { XCTAssertEqual($0 as? BackupKeys.Failure, .onItsWay) } }
        XCTAssertEqual(files, [".\(name).icloud"])
        try FileManager.default.moveItem(at: waiting, to: whole)
        XCTAssertEqual(try new.secretToLock(now: now + 7200), secret)
    }

    /// Una que nunca baja no deja al iPhone sin respaldos, y la que no bajó sigue ahí.
    func testAfterADayItMakesItsOwnAndLeavesTheOther() throws {
        try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
        let broken = cloud.appending(path: "vieja.llave")
        try Data("a medias".utf8).write(to: broken)
        let new = phone(in: cloud)
        XCTAssertThrowsError(try new.secretToLock(now: now))
        let secret = try new.secretToLock(now: now + BackupKeyring.patience)
        XCTAssertEqual(try new.secretToLock(now: now + BackupKeyring.patience + 60), secret)
        XCTAssertEqual(try Data(contentsOf: broken), Data("a medias".utf8))
        XCTAssertEqual(files.count, 2)
    }

    /// Cada uno sin red: al juntarse, los dos abren lo de los dos.
    func testTwoMadeApartBothStay() throws {
        let other = cloud.appending(path: "otro", directoryHint: .isDirectory)
        let a = phone(in: cloud), b = phone(in: other)
        let one = try a.secretToLock(now: now), two = try b.secretToLock(now: now + 5)
        XCTAssertNotEqual(one, two)
        for name in try FileManager.default.contentsOfDirectory(atPath: other.path(percentEncoded: false)) {
            try FileManager.default.copyItem(at: other.appending(path: name), to: cloud.appending(path: name))
        }
        XCTAssertEqual(try a.secretToLock(now: now + 60), one)
        XCTAssertEqual(Set(a.secrets(password: nil)), [one, two])
    }

    /// Una llave vieja que nunca acaba de subir no detiene al respaldo que cierra otra; la suya, sí.
    func testOnlyTheKeyOfTheBackupHasToBeUp() throws {
        let documents = cloud.appending(path: "Documents"), folder = cloud.appending(path: "Llaves")
        let mine = phone(in: folder), secret = try mine.secretToLock(now: now)
        let name = try XCTUnwrap(mine.fileName(of: secret))
        try Data("a medias".utf8).write(to: folder.appending(path: "vieja.llave"))
        func up(_ lockedWith: String?, stuck: String) -> Bool {
            BackupKeys.areUp(beside: documents, lockedWith: lockedWith) { $0.lastPathComponent == stuck ? .uploading : .uploaded }
        }
        XCTAssertTrue(up(name, stuck: "vieja.llave"))
        XCTAssertFalse(up(name, stuck: name), "Dijo a salvo sin su llave arriba")
        XCTAssertFalse(up(nil, stuck: "vieja.llave"), "Sin saber cuál es, todas")
        XCTAssertFalse(up("borrada.llave", stuck: "vieja.llave"))
        XCTAssertNil(mine.fileName(of: "otra"))
    }

    func testAnotherICloudAccountGetsTheKeyBeforeItIsUsed() throws {
        let a = phone(in: cloud), secret = try a.secretToLock(now: now)
        try FileManager.default.removeItem(at: cloud)
        XCTAssertEqual(try a.secretToLock(now: now + 60), secret)
        XCTAssertEqual(files.count, 1)
    }

    func testNothingIsLockedWithAKeyThatIsOnlyHere() throws {
        // Donde iría la carpeta hay un archivo: no se puede guardar.
        try Data().write(to: cloud)
        XCTAssertThrowsError(try phone(in: cloud.appending(path: "Llaves")).secretToLock(now: now)) { XCTAssertEqual($0 as? BackupKeys.Failure, .notInCloud) }
        XCTAssertThrowsError(try phone(in: nil).secretToLock(now: now)) { XCTAssertEqual($0 as? BackupKeys.Failure, .needsPassword) }
        XCTAssertThrowsError(try phone(in: cloud, locked: true).secretToLock(now: now)) { XCTAssertEqual($0 as? BackupKeys.Failure, .ringUnavailable) }
    }
}
