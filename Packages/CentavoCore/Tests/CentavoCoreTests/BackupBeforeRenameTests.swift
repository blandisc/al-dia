@testable import CentavoCore
import Foundation
import Testing

/// La app se llamó «Al día» hasta el 26 dic 2026. Lo que respaldó entonces se abre igual con su nombre nuevo.
@Suite("Los respaldos de cuando la app se llamaba Al día")
struct BackupBeforeRenameTests {
    /// Escrito por el código de antes del cambio (71f3a2e), con gastos inventados: no se vuelve a crear con el de hoy.
    static let file = Data(base64Encoded: """
    QUxESUECAAAD6MMy5dkEvFZrhc148iNnlDloT4VN6sxgOlYHh+IArCdde3DwnbRr8Ro3pL/49cC+MBaKVUuapd9+DE/gNfkCmBOgWitB\
    0oraQglm8kJxCwWgJqpv8awWzIb+57fRktDIRg44J7+msNsR5n656koyTw842bxt6iH6XC3o6BjJLSGd/60peW+wiI9YNqaE49Supb/g\
    S4hxF4gMkPUrS50Iv703oYHW3wkSgu9ioNLhuFb8osOlXu+ml6jEWSuP7XKUedIeXODpinf3gEzFD7dFrP1WygkLHS3tnzm9Trk3HltI\
    xbhdkH0ar0e9ijuPQWTkGKby46rYoiSINquzj5ovWVU9Yy4csqsIVb4q+G3I3Ip0UBpKgrp+K11dgjCwPKQ9feNVTGJWgUZVZ06Kl9AF\
    o+GDZ8nCrwxukj7XwmDofZIUXitgCDDRw+KyyTQjqfb4+GL4lHCc3GIU78GJrQ+pUXjkCrDQBzcPX1RPG5GELkDCINYqsro/f0m8XMVy\
    gxRMHOFsfvt6fY9ElWkY1CU=
    """)!

    @Test("Abre con su contraseña y trae lo mismo; con otra, lo dice")
    func opens() throws {
        let back = try BackupSeal.open(Self.file, password: "contraseña de prueba")
        #expect(back.writtenBy == "Al día 0.2.0 · compilación 583 · 71f3a2e")
        #expect(back.expenses.map(\.merchant) == ["Gasto inventado uno", "Gasto inventado dos"])
        #expect(back.expenses.map(\.amountValue) == [Decimal(string: "12500.50"), Decimal(string: "0.1")])
        #expect(back.settings["monthlyBudget"] == .text("40000"))
        #expect(throws: BackupError.wrongPassword) { try BackupSeal.open(Self.file, password: "otra") }
    }

    // MARK: Los nombres de los archivos, viejos y nuevos en la misma carpeta

    private func old(_ day: String) -> String { "al-dia-\(day).aldia" }
    private func new(_ day: String) -> String { "spendiem-\(day).spendiem" }
    private var now: Date {
        BackupRetention.calendar().date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 21))!
    }

    @Test("Los de antes se reconocen igual: diario, aparte, antes de restaurar, solo gastos y reemplazado")
    func theOldNamesAreStillBackups() {
        #expect(BackupRetention.day(of: old("2026-12-20")) == "2026-12-20")
        #expect(BackupRetention.day(of: new("2026-12-20")) == "2026-12-20")
        #expect(BackupRetention.asideStamp(of: old("aparte-2026-12-20T210000")) == "2026-12-20T210000")
        #expect(BackupRetention.asideStamp(of: new("aparte-2026-12-20T210000")) == "2026-12-20T210000")
        let copies = BackupSafetyCopy.list([old("antes-de-restaurar-2026-12-20T210000"), new("antes-de-restaurar-2026-12-27T210000")])
        #expect(copies.map(\.name) == [new("antes-de-restaurar-2026-12-27T210000"), old("antes-de-restaurar-2026-12-20T210000")])
        for name in ["2026-12-20", "solo-gastos-2026-12-20", "reemplazado-2026-12-20T210000", "antes-de-restaurar-2026-12-20T210000"] {
            #expect(BackupRetention.isBackupFile(old(name)) && BackupRetention.isBackupFile(new(name)))
        }
        // Mitad y mitad no lo escribió nadie.
        #expect(!BackupRetention.isBackupFile("al-dia-2026-12-20.spendiem"))
        #expect(!BackupRetention.isBackupFile("spendiem-2026-12-20.aldia"))
    }

    @Test("El más reciente se busca entre los dos; si un día tiene los dos, el del nombre nuevo")
    func theNewestOfBoth() {
        #expect(BackupRetention.newestDaily([old("2026-12-26"), new("2026-12-27")], now: now) == new("2026-12-27"))
        #expect(BackupRetention.newestDaily([new("2026-12-26"), old("2026-12-27")], now: now) == old("2026-12-27"))
        for names in [[old("2026-12-26"), new("2026-12-26")], [new("2026-12-26"), old("2026-12-26")]] {
            #expect(BackupRetention.newestDaily(names, now: now) == new("2026-12-26"))
        }
        #expect(BackupFolderSource.newestToRestore([".al-dia-2026-12-26.aldia.icloud", "notas.txt"], now: now) == old("2026-12-26"))
    }

    @Test("La limpieza cuenta días entre los dos nombres: quedan 30 y el último de cada mes")
    func trimsBothTheSame() {
        let october = (1...31).map { old(String(format: "2026-10-%02d", $0)) }
        let november = (1...30).map { old(String(format: "2026-11-%02d", $0)) }
        let december = (1...26).map { old(String(format: "2026-12-%02d", $0)) } + (26...31).map { new(String(format: "2026-12-%02d", $0)) }
        let deleted = Set(BackupRetention.toDelete((october + november + december).shuffled(), now: now))
        // Los 30 más nuevos son del 2 al 31 de diciembre, y el 26 tiene dos: se quedan los dos.
        #expect(deleted == Set(october.dropLast() + november.dropLast() + [old("2026-12-01")]))
    }

    @Test("Los cinco aparte más nuevos se cuentan entre los dos nombres")
    func asidesOfBoth() {
        let old = (20...23).map { self.old("aparte-2026-12-\($0)T210000") }, new = (27...29).map { self.new("aparte-2026-12-\($0)T210000") }
        #expect(Set(BackupRetention.asidesToDelete(old + new, now: now)) == Set(old.prefix(2)))
    }
}
