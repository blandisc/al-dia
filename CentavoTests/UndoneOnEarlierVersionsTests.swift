import CentavoCore
import SwiftData
import XCTest
@testable import Centavo

/// Un gasto recuperado con «Deshacer» lleva un identificador nuevo, `nuevo^raíz` (2026-12-27). Puede llegar por iCloud a un
/// iPhone con una versión anterior: ahí se abre, se ve, se corrige, se mueve, se borra y se deshace sin perderse ni repetirse.
///
/// Usa solo lo que ya había en 0b8c8ca (661) y 566c886 (671): `Tools/dos-iphone/versiones.sh` la corre con el código de cada una.
@MainActor
final class UndoneOnEarlierVersionsTests: XCTestCase {
    private let keys = [AnsweredCharges.key, SetAside.key, RecurringExpenses.retiredKey, FixedPlan.key, FixedPlan.removedKey, Subscription.key]
    private var saved: [String: Any] = [:]
    private var folder: URL!
    private var container: ModelContainer!, context: ModelContext!
    private let calendar = Calendar.current

    override func setUp() async throws {
        for key in keys { saved[key] = UserDefaults.standard.object(forKey: key) }
        folder = FileManager.default.temporaryDirectory.appending(path: "deshecho-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        for key in keys { UserDefaults.standard.set(saved[key], forKey: key) }
        (context, container) = (nil, nil)
        try? FileManager.default.removeItem(at: folder)
    }

    private func at(_ month: Int, _ day: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: 9))! }
    private func rows() throws -> [Expense] { try context.fetch(FetchDescriptor<Expense>(sortBy: [SortDescriptor(\.date)])) }
    private func undone() throws -> Expense { try XCTUnwrap(rows().first { $0.fixedID?.contains("^") == true }, "No está el recuperado") }
    /// Varias veces, y días después.
    private func open() throws { for day in [27, 27, 28, 30] { _ = try RecurringExpenses.logDue(in: context, now: at(10, day)) } }

    /// Un almacén en disco, como lo dejaría iCloud: la serie, el cobro recuperado de septiembre y el de octubre. Se cierra y se abre.
    private func store(turn: Int) throws {
        for key in keys { UserDefaults.standard.removeObject(forKey: key) }
        let place = ModelConfiguration(UUID().uuidString, url: folder.appending(path: "\(UUID().uuidString).store"), cloudKitDatabase: .none)
        func opened() throws {
            container = try ModelContainer(for: Expense.self, configurations: place)
            context = ModelContext(container)
            context.autosaveEnabled = false
        }
        try opened()
        let first = Expense(amount: 219, currencyMarker: "MXN", merchant: "Nube", date: at(8, 24), category: "Servicios")
        (first.repeatsMonthly, first.repeatsThrough, first.fixedID) = (true, at(10, 24), "serie")
        context.insert(first)
        for month in [9, 10] {
            let one = Expense(amount: 219, currencyMarker: "MXN", merchant: "Nube", date: at(month, 24), category: "Servicios")
            let second = Int(one.date.timeIntervalSinceReferenceDate)
            (one.isRepeat, one.fixedOf) = (true, "serie")
            one.fixedID = month == 9 ? "#\(turn)|2026-09-24@\(second)|\(UUID().uuidString)^\(UUID().uuidString)" : "#9|2026-10-24@\(second)|\(UUID().uuidString)"
            context.insert(one)
        }
        try context.save()
        // La nota de que se deshizo, como la escribe la versión nueva.
        let one = try undone(), charge = RecurringExpenses.chargeID(one)
        XCTAssertEqual(charge, "serie|\(Int(at(9, 24).timeIntervalSinceReferenceDate))", "El día en que tocaba se lee igual")
        RecurringExpenses.answer(charge, row: "antes", gone: true)
        RecurringExpenses.answer(charge, row: one.fixedID, gone: false)
        try opened()
    }

    private func check(_ amounts: [Decimal], _ what: String, line: UInt = #line) throws {
        try open()
        XCTAssertEqual(try rows().map(\.amount), amounts, what, line: line)
    }

    private func delete(_ one: Expense) throws -> BackupExpense {
        let taken = RecurringExpenses.Deletion(one, in: context), row = PairedSave.Row(taken.expense), was = taken.expense.backedUp
        context.delete(taken.expense)
        try PairedSave.save(context, gone: row) { taken.settle() }
        return was
    }

    func testAnUndoneChargeIsOneMoreCharge() throws {
        for turn in [8, 5, 0] {
            try store(turn: turn)
            let id = try undone().fixedID, said = "turno \(turn)"
            try check([219, 219, 219], "Al abrir, \(said)")
            XCTAssertEqual(try undone().fixedID, id, said)
            XCTAssertEqual(try undone().shownName, "Nube", said)

            // Corregir el monto, como la hoja del gasto.
            let one = try undone(), words = RecurringExpenses.words(one)
            one.amount = 640
            try PairedSave.save(context, after: one) {
                RecurringExpenses.answer(original: one, gone: false, was: words)
                RecurringExpenses.answer(corrected: one, was: words)
            }
            RecurringExpenses.keep(changed: one, from: one.date)
            try check([219, 640, 219], "Corregido, \(said)")

            // Cambiarlo de día.
            let from = one.date
            one.date = RecurringExpenses.freeDate(at(9, 20), for: one, in: context)
            try PairedSave.save(context, after: one) { RecurringExpenses.answer(moved: one, from: from) }
            RecurringExpenses.keep(changed: one, from: from)
            try check([219, 640, 219], "Movido, \(said)")
            XCTAssertEqual(try calendar.component(.day, from: undone().date), 20, said)

            // Borrarlo, deshacer, y borrarlo de verdad.
            let was = try delete(undone())
            try check([219, 219], "Borrado, \(said)")
            let back = try Expense(backup: was)
            context.insert(back)
            try PairedSave.save(context, after: back) { RecurringExpenses.answer(putBack: back) }
            try check([219, 640, 219], "Deshecho, \(said)")
            _ = try delete(back)
            try check([219, 219], "Borrado otra vez, \(said)")
        }
    }

    /// Al lado del suyo, que todavía no se va: queda el recuperado, sin repetirse.
    func testItWinsOverTheOneItWas() throws {
        try store(turn: 8)
        let back = try undone(), old = try Expense(backup: back.backedUp)
        let parts = try XCTUnwrap(back.fixedID).split(separator: "|"), root = try XCTUnwrap(parts[2].split(separator: "^").last)
        old.fixedID = "#9|\(parts[1])|\(root)"
        context.insert(old)
        try context.save()
        let id = back.fixedID
        try check([219, 219, 219], "Con los dos a la vista")
        XCTAssertEqual(try undone().fixedID, id)
    }
}
