import CentavoCore
import SwiftData
import XCTest
@testable import Centavo

/// Restaurar con cobros que se repiten y otro iPhone en la misma cuenta (2026-12-26): lo que trae el respaldo queda, lo de
/// después se va, y ningún cobro se queda sin nadie que lo anote.
@MainActor
final class RestoreChargesTests: XCTestCase {
    private let keys = [AnsweredCharges.key, SetAside.key, RecurringExpenses.retiredKey, FixedPlan.key, FixedPlan.removedKey, Subscription.key]
    private var saved: [String: Any] = [:]
    private var context: ModelContext!
    private var container: ModelContainer!
    private let calendar = Calendar.current

    override func setUp() async throws {
        for key in keys { saved[key] = UserDefaults.standard.object(forKey: key); UserDefaults.standard.removeObject(forKey: key) }
        container = try ModelContainer(for: Expense.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        context = ModelContext(container)
        context.autosaveEnabled = false
    }

    override func tearDown() async throws {
        for key in keys {
            if let value = saved[key] { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        saved = [:]
    }

    private func at(_ month: Int, _ day: Int, hour: Int = 9) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    private func rows() throws -> [Expense] { try context.fetch(FetchDescriptor<Expense>(sortBy: [SortDescriptor(\.date), SortDescriptor(\.fixedID)])) }

    /// Cada semana desde el 1 de marzo, anotado hasta `now`.
    private func weekly(through now: Date, id: String = "gym") throws -> Expense {
        let first = Expense(amount: 100, currencyMarker: "MXN", merchant: "Gym", date: at(3, 1), category: "Servicios")
        (first.repeatsMonthly, first.repeatRule, first.repeatsThrough, first.fixedID) = (true, RepeatRule.weeks(1).stored, first.date, id)
        context.insert(first)
        try context.save()
        _ = try RecurringExpenses.logDue(in: context, now: now)
        return first
    }

    private func copies(_ rows: [Expense]) throws -> [Expense] { try rows.map { try Expense(backup: $0.backedUp) } }

    private func restore(_ new: [Expense], answers: String = "") throws {
        let old = try rows(), kept = RecurringExpenses.unheard(old, by: new, answers: answers)
        RecurringExpenses.noteRestored(old, by: new + kept)
        RecurringExpenses.replace(old, with: new, keeping: kept, in: context)
        try context.save()
    }

    private func days(_ rows: [Expense]) -> [Int] { rows.map { calendar.component(.day, from: $0.date) } }

    /// Dos o tres copias de un cobro, y el respaldo trae cualquiera: se queda la que se queda en todos los iPhone.
    func testOfSeveralAlikeTheOneEveryIPhoneKeepsStays() throws {
        for (count, brought) in [(2, 0), (2, 1), (3, 0), (3, 1), (3, 2)] {
            try rows().forEach(context.delete)
            _ = try weekly(through: at(3, 9))
            let mine = try XCTUnwrap(try rows().last)
            for own in ["B", "C"].prefix(count - 1) {
                let other = try Expense(backup: mine.backedUp)
                other.fixedID = ChargeName(due: mine.date, own: "\(own)\(UUID().uuidString)", calendar: calendar).id
                context.insert(other)
            }
            try context.save()
            let alike = try rows().filter { $0.isRepeat == true }, lowest = try XCTUnwrap(alike.compactMap(\.fixedID).min())
            try restore(try copies([try XCTUnwrap(try rows().first), alike[brought]]))
            XCTAssertEqual(try rows().filter { $0.isRepeat == true }.compactMap(\.fixedID), [lowest], "\(count) copias, el respaldo trae la \(brought)")
        }
    }

    /// El respaldo se hizo donde la serie ya iba en el 22 y su gasto venía en camino: se queda. Lo del 29 es de después.
    func testAChargeTheBackupHadYetToReceiveStays() throws {
        let first = try weekly(through: at(3, 23)), all = try rows()
        XCTAssertEqual(days(all), [1, 8, 15, 22])
        let new = try copies(all.filter { days([$0]) != [22] })
        _ = try RecurringExpenses.logDue(in: context, now: at(3, 30))
        XCTAssertEqual(days(try rows()), [1, 8, 15, 22, 29])
        XCTAssertNotNil(first.repeatsThrough)
        // Dos veces seguidas da lo mismo.
        for _ in 0..<2 {
            try restore(try copies(new))
            XCTAssertEqual(days(try rows()), [1, 8, 15, 22])
        }
        _ = try RecurringExpenses.logDue(in: context, now: at(3, 30))
        XCTAssertEqual(days(try rows()), [1, 8, 15, 22, 29])
    }

    /// Movido o corregido aquí, sigue siendo el cobro del día en que tocaba.
    func testTheMissingChargeIsKnownByTheDayItWasDue() throws {
        _ = try weekly(through: at(3, 23))
        let new = try copies(try rows().filter { days([$0]) != [22] })
        let last = try XCTUnwrap(try rows().last)
        (last.date, last.amount) = (at(3, 25), 140)
        try context.save()
        try restore(new)
        XCTAssertEqual(try rows().map(\.amount), [100, 100, 100, 140])
        XCTAssertEqual(days(try rows()), [1, 8, 15, 25])
    }

    /// El respaldo dice que ese se borró: no se queda.
    func testAChargeTheBackupSaysWasDeletedGoes() throws {
        _ = try weekly(through: at(3, 23))
        let last = try XCTUnwrap(try rows().last), new = try copies(try rows().dropLast())
        let gone = AnsweredCharges.setting(try XCTUnwrap(RecurringExpenses.chargeID(last)), row: last.fixedID, gone: true, in: "", now: at(3, 23))
        try restore(new, answers: gone)
        XCTAssertEqual(days(try rows()), [1, 8, 15])
    }

    /// Lo que no es un cobro que el respaldo dé por anotado se va: la compra corregida, la de después y los días de otra regla.
    func testWhatCameAfterTheBackupGoes() throws {
        _ = try weekly(through: at(3, 16))
        let lunch = Expense(amount: 100, currencyMarker: "MXN", merchant: "Comida", date: at(3, 5, hour: 14))
        context.insert(lunch)
        try context.save()
        let new = try copies(try rows())
        lunch.amount = 120
        let extra = try Expense(backup: try XCTUnwrap(try rows().last).backedUp)
        (extra.date, extra.fixedID) = (at(3, 11), ChargeName(due: at(3, 11), own: UUID().uuidString, calendar: calendar).id)
        [Expense(amount: 9, currencyMarker: "MXN", merchant: "Taxi", date: at(3, 16)), extra].forEach(context.insert)
        try context.save()
        try restore(new)
        XCTAssertEqual(try rows().map(\.amount), [100, 100, 100, 100])
        XCTAssertEqual(days(try rows()), [1, 5, 8, 15])
    }

    /// La app se cierra con los gastos ya puestos y los ajustes todavía no: restaurar otra vez lo deja completo.
    func testClosedHalfwayRestoringAgainBringsEverything() throws {
        _ = try weekly(through: at(3, 16))
        let payload = BackupPayload(createdAt: at(3, 16), writtenBy: "prueba", expenses: try rows().map(\.backedUp), settings: DailyBackup.Settings.current(), money: nil)
        let taken = RecurringExpenses.Deletion(try XCTUnwrap(try rows().last), in: context)
        context.delete(taken.expense)
        try PairedSave.save(context) { taken.settle() }
        XCTAssertEqual(days(try rows()), [1, 8])
        // Hasta aquí llegó: los ajustes siguen diciendo que el del 15 se borró.
        try restore(try payload.expenses.map { try Expense(backup: $0) })
        _ = try RecurringExpenses.logDue(in: context, now: at(3, 16))
        try DailyBackup.restore(payload, into: container, money: nil)
        let back = try ModelContext(container).fetch(FetchDescriptor<Expense>()).filter { $0.date < at(3, 17) }
        XCTAssertEqual(back.count, 3)
    }
}
