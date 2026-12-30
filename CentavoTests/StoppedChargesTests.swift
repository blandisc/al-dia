import CentavoCore
import SwiftData
import XCTest
@testable import Centavo

/// «Dejar de repetir» (2026-12-26): el cobro guarda cada cuándo era, y de dos copias del mismo primer cobro, una ya
/// detenida, borrar una deja la otra.
@MainActor
final class StoppedChargesTests: XCTestCase {
    private let keys = [AnsweredCharges.key, SetAside.key, RecurringExpenses.retiredKey, FixedPlan.key, FixedPlan.removedKey, Subscription.key]
    private var saved: [String: Any] = [:]
    private var context: ModelContext!
    private var container: ModelContainer!
    private let calendar = Calendar.current

    override func setUp() async throws {
        for key in keys { saved[key] = UserDefaults.standard.object(forKey: key) }
        try clean()
    }

    override func tearDown() async throws {
        for key in keys {
            if let value = saved[key] { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        saved = [:]
    }

    private func clean() throws {
        for key in keys { UserDefaults.standard.removeObject(forKey: key) }
        container = try ModelContainer(for: Expense.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        context = ModelContext(container)
        context.autosaveEnabled = false
    }

    private func at(_ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: 9))!
    }

    private func rows() throws -> [Expense] {
        try context.fetch(FetchDescriptor<Expense>(sortBy: [SortDescriptor(\.date), SortDescriptor(\.fixedID)]))
    }

    private func repeating(_ rule: RepeatRule = .monthly, _ id: String = UUID().uuidString, plus fraction: Double = 0) throws -> Expense {
        let one = Expense(amount: 100, currencyMarker: "MXN", merchant: "Gym", date: at(3, 15).addingTimeInterval(fraction), category: "Servicios")
        (one.repeatsMonthly, one.repeatRule, one.repeatsThrough, one.fixedID) = (true, rule.stored, one.date, id)
        if rule.kind == .months { one.repeatDay = 15 }
        context.insert(one)
        try context.save()
        return one
    }

    /// Como lo borra la lista.
    private func delete(_ one: Expense) throws {
        let taken = RecurringExpenses.Deletion(one, in: context), gone = PairedSave.Row(taken.expense)
        context.delete(taken.expense)
        try PairedSave.save(context, gone: gone) { taken.settle() }
    }

    private func isSaidGone(_ id: String) -> Bool {
        AnsweredCharges.originals(UserDefaults.standard.string(forKey: AnsweredCharges.key) ?? "")[id]?.isGone == true
    }

    private let rules: [RepeatRule] = [.weeks(1), .weeks(2), .weeks(3), .semimonthly, .monthly, .months(2), .months(3), .months(6), .months(12)]

    /// Desde Cobros, desde la hoja del gasto con «Dejar de repetir», y apagando ahí «Se repite».
    func testStoppedItStillSaysHowOftenItWas() throws {
        for rule in rules {
            for isFromSheet in [false, true] {
                try clean()
                let one = try repeating(rule), id = try XCTUnwrap(one.fixedID.flatMap(UUID.init(uuidString:)))
                if isFromSheet {
                    let state = RepeatSwitch.state(of: one, in: context, primary: "MXN", now: at(3, 16))
                    let settle = RepeatSwitch.apply(.init(how: nil, rule: rule), to: one, from: state, dateUnchanged: true, in: context, primary: "MXN", now: at(3, 16))
                    try PairedSave.save(context, after: one, settle: settle)
                } else {
                    try PairedSave.save(context, after: one, settle: RecurringExpenses.stop(one))
                }
                XCTAssertNotEqual(one.repeatsMonthly, true)
                let said = Subscription.everyone(SubscriptionBook.stored).first { $0.id == id }
                XCTAssertEqual(said?.current.repeatRule, rule, "apagando «Se repite»: \(isFromSheet)")
            }
        }
    }

    /// Con un solo iPhone: se detiene, se restaura un respaldo de antes y sigue en sus días.
    func testWithABackupFromBeforeItGoesOnOnItsDays() throws {
        for rule in rules {
            try clean()
            _ = try repeating(rule)
            let payload = BackupPayload(createdAt: at(3, 16), writtenBy: "prueba", expenses: try rows().map(\.backedUp), settings: DailyBackup.Settings.current(), money: nil)
            let one = try XCTUnwrap(try rows().first)
            try PairedSave.save(context, after: one, settle: RecurringExpenses.stop(one))
            try DailyBackup.restore(payload, into: container, money: nil)
            context = ModelContext(container)
            _ = try RecurringExpenses.logDue(in: context, now: at(7, 1))
            let due = RecurringSchedule.dates(rule: rule, anchor: at(3, 15), day: rule.kind == .months ? 15 : nil, after: at(3, 15), through: at(7, 1), calendar: calendar)
            // Restaurar ya anota hasta el día de hoy, que cambia: se comparan los de antes de julio.
            XCTAssertEqual(try rows().map { calendar.startOfDay(for: $0.date) }.filter { $0 <= at(7, 1) }, ([at(3, 15)] + due).map(calendar.startOfDay(for:)), "\(rule)")
        }
    }

    /// Los dos iPhone anotaron el mismo primer cobro, se ven dos y uno ya se detuvo: se borre cual se borre, queda el otro.
    func testOfTwoCopiesOneStoppedDeletingOneLeavesTheOther() throws {
        for stopsFirst in [true, false] {
            for deletesStopped in [true, false] {
                try clean()
                let id = UUID().uuidString, first = try repeating(.weeks(1), id, plus: 0.000_1), second = try repeating(.weeks(1), id, plus: 0.000_3)
                let (stopped, going) = stopsFirst ? (first, second) : (second, first)
                try PairedSave.save(context, after: stopped, settle: RecurringExpenses.stop(stopped))
                XCTAssertEqual(try rows().count, 2)
                try delete(deletesStopped ? stopped : going)
                let said = "se detuvo el \(stopsFirst ? "primero" : "segundo"), se borró el \(deletesStopped ? "detenido" : "que seguía")"
                XCTAssertFalse(isSaidGone(id), said)
                for _ in 0..<2 { _ = try RecurringExpenses.logDue(in: context, now: at(3, 16)) }
                XCTAssertEqual(try rows().count, 1, said)
            }
        }
    }

    /// Dos cobros iguales de verdad, cada uno creado aparte: no son copias. Se queda el otro, y el borrado sí queda dicho.
    func testTwoAlikeMadeApartAreNotCopies() throws {
        for deletesStopped in [true, false] {
            try clean()
            let one = try repeating(.weeks(1)), other = try repeating(.weeks(1)), ids = try (XCTUnwrap(one.fixedID), XCTUnwrap(other.fixedID))
            try PairedSave.save(context, after: one, settle: RecurringExpenses.stop(one))
            try delete(deletesStopped ? one : other)
            XCTAssertTrue(isSaidGone(deletesStopped ? ids.0 : ids.1))
            XCTAssertFalse(isSaidGone(deletesStopped ? ids.1 : ids.0))
            _ = try RecurringExpenses.logDue(in: context, now: at(3, 30))
            let left = try rows()
            XCTAssertTrue(left.allSatisfy { ($0.fixedOf ?? $0.fixedID) == (deletesStopped ? ids.1 : ids.0) })
            // El que seguía anota su semana del 22 y del 29; el detenido se queda solo.
            XCTAssertEqual(left.count, deletesStopped ? 3 : 1)
        }
    }

    /// El único que hay, ya detenido: al borrarlo se va, y no vuelve del otro iPhone.
    func testTheOnlyOneIsStillDeleted() throws {
        let one = try repeating(.weeks(1)), id = try XCTUnwrap(one.fixedID)
        try PairedSave.save(context, after: one, settle: RecurringExpenses.stop(one))
        try delete(one)
        XCTAssertTrue(isSaidGone(id))
        XCTAssertEqual(try rows().count, 0)
    }
}
