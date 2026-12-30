import Foundation
import XCTest
@testable import CentavoCore

final class BackupKeyringTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_300_000)
    private func key(_ name: String, _ seconds: Double = 0) -> BackupKey {
        BackupKey(id: name, secret: BackupKey.mark + Data(repeating: UInt8(name.utf8.first ?? 0), count: 32).base64EncodedString(), madeAt: now.addingTimeInterval(seconds))
    }
    private func file(_ secret: String) throws -> Data {
        try BackupSeal.seal(BackupPayload(createdAt: now, writtenBy: "prueba", expenses: [], settings: [:], money: nil), password: secret,
                            rounds: BackupKeyring.rounds(for: secret))
    }

    func testAKeyComesBackWholeFromItsFile() throws {
        let made = BackupKey.make(now: now.addingTimeInterval(0.7))
        XCTAssertEqual(BackupKey(file: try made.encoded()), made)
        XCTAssertNotEqual(made.secret, BackupKey.make(now: now).secret)
        XCTAssertNil(BackupKey(file: try made.encoded().dropLast(4)))
        XCTAssertNil(BackupKey(file: try BackupKey(id: "a", secret: "corta", madeAt: now).encoded()))
    }

    /// Sin red, cada iPhone crea la suya: no se pierde ninguna y los dos acaban usando la misma.
    func testTwoPhonesThatMadeTheirsEndUpWithTheSame() {
        let a = key("a", 5), b = key("b", 2)
        for (mine, order) in [(a, [a, b]), (b, [b, a])] {
            XCTAssertEqual(BackupKeyring.choose(onPhone: [mine], cloud: .here(order), waitingSince: nil, now: now), .use(b, inCloud: true))
        }
        XCTAssertEqual(BackupKeyring.joined([a], [b, a]), [b, a])
    }

    func testAPhoneWithNoKeyWaitsForTheOneOnItsWayButNotForever() {
        func choice(_ since: Double?) -> BackupKeyring.Choice {
            BackupKeyring.choose(onPhone: [], cloud: .arriving([]), waitingSince: since.map { now.addingTimeInterval($0) }, now: now)
        }
        XCTAssertEqual(choice(nil), .wait)
        XCTAssertEqual(choice(-3600), .wait)
        XCTAssertEqual(choice(-BackupKeyring.patience), .make)
        XCTAssertEqual(choice(3600), .wait, "un reloj atrasado vuelve a contar")
        XCTAssertEqual(BackupKeyring.choose(onPhone: [], cloud: .here([]), waitingSince: nil, now: now), .make)
    }

    /// Otra cuenta de iCloud, o borrada desde Ajustes: la que tiene el iPhone sube antes de usarse.
    func testTheKeyOnThePhoneGoesUpBeforeItIsUsed() {
        for cloud in [BackupKeyring.Cloud.here([]), .arriving([])] {
            XCTAssertEqual(BackupKeyring.choose(onPhone: [key("a")], cloud: cloud, waitingSince: nil, now: now), .use(key("a"), inCloud: false))
        }
        XCTAssertEqual(BackupKeyring.choose(onPhone: [key("a")], cloud: .none, waitingSince: nil, now: now), .needsPassword)
    }

    func testItOpensWithWhicheverKeyItHas() throws {
        let sealed = try file(key("b").secret)
        XCTAssertEqual(try BackupKeyring.open(sealed, secrets: ["la mía", key("a").secret], cloud: .here([key("a"), key("b")])).secret, key("b").secret)
        XCTAssertEqual(try BackupKeyring.open(try file("la mía"), secrets: ["la mía"], cloud: .none).secret, "la mía")
    }

    func testLosingDriveDoesNotChangeTheExistingBackup() throws {
        let original = key("a")
        let backup = try file(original.secret)
        XCTAssertEqual(try BackupKeyring.open(backup, secrets: [original.secret], cloud: .none).secret, original.secret)
        // A new password on the other phone cannot open the old file.
        XCTAssertThrowsError(try BackupKeyring.open(backup, secrets: ["nueva de prueba"], cloud: .none)) {
            XCTAssertEqual($0 as? BackupKeyring.Closed, .needsICloud)
        }
        XCTAssertEqual(try BackupKeyring.open(backup, secrets: [], cloud: .here([original])).secret, original.secret)
    }

    /// «Contraseña equivocada» por una llave que viene en camino haría creer que se perdió.
    func testAKeyOnItsWayIsNotAWrongPassword() throws {
        let sealed = try file(key("b").secret)
        // iCloud ya enseña otra, o todavía ninguna: la que falta viene en camino.
        for cloud in [BackupKeyring.Cloud.arriving([key("a")]), .here([key("a")]), .here([])] {
            XCTAssertThrowsError(try BackupKeyring.open(sealed, secrets: ["otra"], cloud: cloud)) { XCTAssertEqual($0 as? BackupKeyring.Closed, .keyOnItsWay) }
        }
        XCTAssertThrowsError(try BackupKeyring.open(sealed, secrets: [], cloud: .none)) { XCTAssertEqual($0 as? BackupKeyring.Closed, .needsICloud) }
        XCTAssertThrowsError(try BackupKeyring.open(Data("no".utf8), secrets: [], cloud: .arriving([]))) { XCTAssertEqual($0 as? BackupError, .notABackup) }
        XCTAssertThrowsError(try BackupKeyring.open(sealed.dropLast(3), secrets: [], cloud: .here([key("b")]))) { XCTAssertEqual($0 as? BackupError, .damaged) }
    }

    /// Uno viejo se cierra con contraseña: se pide, aunque haya llaves en camino.
    func testAnOldBackupStillAsksForItsPassword() throws {
        let old = try file("la mía")
        XCTAssertFalse(BackupKeyring.isLockedWithKey(old))
        XCTAssertTrue(BackupKeyring.isLockedWithKey(try file(key("a").secret)))
        for cloud in [BackupKeyring.Cloud.none, .arriving([]), .here([key("a")])] {
            XCTAssertThrowsError(try BackupKeyring.open(old, secrets: [], cloud: cloud)) { XCTAssertEqual($0 as? BackupKeyring.Closed, .needsPassword) }
            XCTAssertEqual(try BackupKeyring.open(old, secrets: ["la mía"], cloud: cloud).secret, "la mía")
        }
    }

    /// Lo que se cierra con llave lo abre cualquier versión que sepa la clave: el formato es el mismo.
    func testABackupLockedWithAKeyIsAnOrdinaryBackup() throws {
        XCTAssertNoThrow(try BackupSeal.open(try file(key("a").secret), password: key("a").secret))
    }

    /// La contraseña guardada en iCloud abre lo suyo, y nunca cierra uno nuevo.
    func testAPasswordKeptInICloudOpensButNeverLocks() throws {
        let own = BackupKey.own("la mía", now: now.addingTimeInterval(-60))
        XCTAssertEqual(BackupKey(file: try own.encoded()), own)
        XCTAssertEqual(try BackupKeyring.open(try file("la mía"), secrets: [], cloud: .here([own])).secret, "la mía")
        XCTAssertEqual(BackupKeyring.choose(onPhone: [], cloud: .here([own]), waitingSince: nil, now: now), .make)
        XCTAssertEqual(BackupKeyring.choose(onPhone: [], cloud: .here([own, key("a")]), waitingSince: nil, now: now), .use(key("a"), inCloud: true))
        XCTAssertFalse(BackupKey.isMade("la mía"))
    }

    /// Dos iPhone nuevos crean la suya a la vez, y una tercera llega tarde: abre todo lo de todos.
    func testEveryBackupOpensWhateverOrderTheKeysArriveIn() throws {
        let keys = [key("a", 3), key("b", 1), key("c", 2)], files = try keys.map { try file($0.secret) }
        for first in keys {
            // Mientras faltan las otras, lo suyo abre y lo demás espera.
            for (one, sealed) in zip(keys, files) {
                if one == first { XCTAssertNoThrow(try BackupKeyring.open(sealed, secrets: [first.secret], cloud: .here([first]))); continue }
                XCTAssertThrowsError(try BackupKeyring.open(sealed, secrets: [first.secret], cloud: .here([first]))) { XCTAssertEqual($0 as? BackupKeyring.Closed, .keyOnItsWay) }
            }
        }
        for sealed in files { XCTAssertNoThrow(try BackupKeyring.open(sealed, secrets: [], cloud: .here(keys.reversed()))) }
    }
}
