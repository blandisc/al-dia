import CentavoCore
import SwiftData
import XCTest
@testable import Centavo

/// La app se cierra a la mitad de restaurar (2026-12-26, CI-1): al abrir queda el respaldo entero, o
/// todo como estaba, y lo dice. Con almacenes en disco, abiertos otra vez como los abre la app.
@MainActor
final class RestoreJournalTests: XCTestCase {
    private var folder = URL.temporaryDirectory
    private var before: [String: Any] = [:]
    private let id = Bundle.main.bundleIdentifier!
    private var defaults: UserDefaults { .standard }

    override func setUp() async throws {
        before = defaults.persistentDomain(forName: id) ?? [:]
        folder = URL.temporaryDirectory.appending(path: "restauracion-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: RestoreJournal.url)
        for key in [AnsweredCharges.key, SetAside.key, RecurringExpenses.retiredKey, FixedPlan.key, FixedPlan.removedKey, Subscription.key] {
            defaults.removeObject(forKey: key)
        }
        try cleanMoney()
    }

    override func tearDown() async throws {
        RestoreJournal.closesAt = nil
        try? FileManager.default.removeItem(at: RestoreJournal.url)
        try? FileManager.default.removeItem(at: folder)
        try cleanMoney()
        defaults.setPersistentDomain(before, forName: id)
    }

    private func cleanMoney() throws {
        MoneyStore.forget()
        let place = MoneyStore.url.deletingLastPathComponent()
        for name in (try? FileManager.default.contentsOfDirectory(atPath: place.path(percentEncoded: false))) ?? []
        where name.hasPrefix(MoneyStore.url.lastPathComponent) {
            try FileManager.default.removeItem(at: place.appending(path: name))
        }
    }

    private func at(_ day: Int, _ hour: Int) -> Date {
        BackupRetention.calendar().date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour))!
    }

    /// El almacén, como lo abre la app cada vez que arranca.
    private func open() throws -> ModelContainer {
        try ModelContainer(for: Expense.self, configurations: ModelConfiguration(url: folder.appending(path: "gastos.store"), cloudKitDatabase: .none))
    }

    private func merchants(_ container: ModelContainer) throws -> [String] {
        try ModelContext(container).fetch(FetchDescriptor<Expense>(sortBy: [SortDescriptor(\.date)])).map(\.merchant)
    }

    private func accounts() throws -> [String] {
        try ModelContext(MoneyStore.opened.get()).fetch(FetchDescriptor<MoneyAccount>()).map(\.name).sorted()
    }

    private func money(_ name: String) throws -> BackupMoney {
        let box = try MoneyStore.inMemory()
        try MoneyStore.add(MoneyAccount(name: name, kind: .account, currency: "MXN"), balance: 500, rate: nil,
                           in: ModelContext(box), mainCurrency: "MXN")
        return try XCTUnwrap(DailyBackup.moneySnapshot(box))
    }

    private var outcome: RestoreJournal.Outcome? { defaults.string(forKey: RestoreJournal.outcomeKey).flatMap(RestoreJournal.Outcome.init) }

    private struct Seen: Equatable { var merchants: [String], accounts: [String], budget: String?, mode: String?, extra: String?, retired: Bool, mine: String? }

    private func seen(_ container: ModelContainer) throws -> Seen {
        Seen(merchants: try merchants(container), accounts: try accounts(), budget: defaults.string(forKey: BudgetStore.key),
             mode: defaults.string(forKey: AllowanceMode.key), extra: defaults.string(forKey: "soloDeEsteIPhone"),
             retired: defaults.object(forKey: RecurringExpenses.retiredKey) != nil, mine: defaults.string(forKey: "respaldo.deAqui"))
    }

    /// Un iPhone con sus gastos, su presupuesto y «Mi dinero», y un respaldo que trae otros.
    private func start() throws -> (container: ModelContainer, payload: BackupPayload) {
        let container = try open()
        let context = ModelContext(container)
        for (index, name) in ["Mío 1", "Mío 2"].enumerated() { context.insert(Expense(amount: 10, merchant: name, date: at(1, 9 + index))) }
        let rent = Expense(amount: 900, merchant: "Renta mía", date: at(2, 9))
        (rent.repeatsMonthly, rent.fixedID, rent.repeatsThrough) = (true, "renta", .distantFuture)
        context.insert(rent)
        try context.save()
        try DailyBackup.restoreMoney(money("Mi cuenta"), into: MoneyStore.opened.get())
        defaults.set("8000", forKey: BudgetStore.key)
        defaults.set("acumular", forKey: AllowanceMode.key)
        defaults.set("sí", forKey: "soloDeEsteIPhone")
        defaults.set("aquí", forKey: "respaldo.deAqui")
        let payload = BackupPayload(createdAt: at(10, 21), writtenBy: "prueba",
                                    expenses: [BackupExpense(amount: 99, date: at(9, 12), merchant: "Del respaldo 1"),
                                               BackupExpense(amount: 98, date: at(9, 13), merchant: "Del respaldo 2")],
                                    settings: [BudgetStore.key: .text("12345"), AllowanceMode.key: .text("repartir"), Subscription.key: .text("[]")],
                                    money: try money("Cuenta del respaldo"))
        return (container, payload)
    }

    private func close(_ container: ModelContainer, _ payload: BackupPayload, at step: RestoreJournal.Step) {
        RestoreJournal.closesAt = step
        XCTAssertThrowsError(try DailyBackup.restore(payload, into: container), "\(step)") { XCTAssertTrue(RestoreJournal.isClosed($0), "\(step): \($0)") }
        MoneyStore.forget()
    }

    /// En cada punto donde se puede cerrar: entero o como estaba, nunca una mezcla, y siempre lo dice.
    func testClosedAnywhereItIsAllOrNothingAndItSaysSo() throws {
        for step in RestoreJournal.Step.allCases where step != .moneyAside {
            try tearDownAndSetUpAgain()
            let (container, payload) = try start()
            let old = try seen(container)
            close(container, payload, at: step)

            let again = try open()
            RestoreJournal.recover(in: ModelContext(again))
            let now = try seen(again)
            if [.expensesSaved, .settingsHalf, .settingsSaved].contains(step) {
                XCTAssertEqual(outcome, .finished, "\(step)")
                XCTAssertEqual(now.merchants, ["Del respaldo 1", "Del respaldo 2"], "\(step)")
                XCTAssertEqual(now.accounts, ["Cuenta del respaldo"], "\(step)")
                XCTAssertEqual(now.budget, "12345", "\(step)")
                XCTAssertEqual(now.mode, "repartir", "\(step)")
                XCTAssertNil(now.extra, "\(step)")
                XCTAssertEqual(now.mine, "aquí", "\(step)")
                XCTAssertNotNil(defaults.object(forKey: DailyBackup.restoredKey), "\(step)")
            } else {
                XCTAssertEqual(outcome, .undone, "\(step)")
                XCTAssertEqual(now, old, "\(step)")
            }
            XCTAssertFalse(RestoreJournal.isPending, "\(step)")
            // Otra vez no cambia nada.
            RestoreJournal.recover(in: ModelContext(again))
            XCTAssertEqual(try seen(again), now, "\(step)")
        }
    }

    private func tearDownAndSetUpAgain() throws {
        defaults.setPersistentDomain(before, forName: id)
        try? FileManager.default.removeItem(at: RestoreJournal.url)
        try cleanMoney()
        folder = URL.temporaryDirectory.appending(path: "restauracion-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for key in [AnsweredCharges.key, SetAside.key, RecurringExpenses.retiredKey, FixedPlan.key, FixedPlan.removedKey, Subscription.key] {
            defaults.removeObject(forKey: key)
        }
    }

    /// Un pago de Wallet que llega antes de volver a abrir la app no se va con lo reemplazado.
    func testAPaymentThatCameMeanwhileStays() throws {
        for step in [RestoreJournal.Step.beforeSaving, .expensesSaved] {
            try tearDownAndSetUpAgain()
            let (container, payload) = try start()
            close(container, payload, at: step)
            let again = try open(), context = ModelContext(again)
            context.insert(Expense(amount: 55, merchant: "Wallet", date: at(20, 9)))
            try context.save()
            RestoreJournal.recover(in: ModelContext(again))
            XCTAssertTrue(try merchants(again).contains("Wallet"), "\(step)")
        }
    }

    /// «Mi dinero» dañado se aparta para restaurar: cerrada ahí, sus archivos regresan tal cual.
    func testDamagedMoneySetAsideComesBack() throws {
        for step in [RestoreJournal.Step.moneyAside, .moneySaved, .beforeSaving] {
            try tearDownAndSetUpAgain()
            let (container, payload) = try start()
            try cleanMoney()
            let damaged = Data(repeating: 7, count: 9_000)
            try damaged.write(to: MoneyStore.url)
            close(container, payload, at: step)
            RestoreJournal.recover(in: ModelContext(try open()))
            XCTAssertEqual(outcome, .undone, "\(step)")
            XCTAssertEqual(try Data(contentsOf: MoneyStore.url), damaged, "\(step)")
            XCTAssertEqual(DailyBackup.moneyFiles().aside, [], "\(step)")
        }
    }

    /// Cerrada al ir moviendo los archivos: el que no se había movido es el bueno.
    func testHalfMovedMoneyFilesComeBackTogether() throws {
        let store = folder.appending(path: "dinero.store")
        for part in ["", "-wal", "-shm"] { try Data("bueno\(part)".utf8).write(to: folder.appending(path: "dinero.store" + part)) }
        let before = DailyBackup.moneyFiles(at: store)
        try FileManager.default.moveItem(at: store, to: folder.appending(path: "dinero.store.danado-2026-11-10T210000"))
        DailyBackup.returnMoneyFiles(before, at: store)
        XCTAssertEqual(DailyBackup.moneyFiles(at: store), before)
        for part in ["", "-wal", "-shm"] {
            XCTAssertEqual(try Data(contentsOf: folder.appending(path: "dinero.store" + part)), Data("bueno\(part)".utf8))
        }
    }

    func testARestoreThatWorksLeavesNoNoteAndSaysNothing() throws {
        let (container, payload) = try start()
        try DailyBackup.restore(payload, into: container)
        XCTAssertFalse(RestoreJournal.isPending)
        XCTAssertNil(outcome)
        XCTAssertEqual(try seen(container).budget, "12345")
    }

    /// Con una a medias, la siguiente primero deja todo en orden.
    func testRestoringAgainAfterOneLeftHalfway() throws {
        let (container, payload) = try start()
        close(container, payload, at: .moneySaved)
        try DailyBackup.restore(payload, into: container)
        let now = try seen(container)
        XCTAssertEqual(now.merchants, ["Del respaldo 1", "Del respaldo 2"])
        XCTAssertEqual(now.accounts, ["Cuenta del respaldo"])
        XCTAssertFalse(RestoreJournal.isPending)
    }

    /// «Mi dinero» dejó de abrir con una a medias: abrir la app no lo aparta (puede ser el iPhone bloqueado),
    /// restaurar sí, y nada queda atorado.
    func testMoneyThatNoLongerOpensDoesNotBlockTheNextRestore() throws {
        let (container, payload) = try start()
        close(container, payload, at: .moneySaved)
        try cleanMoney()
        let damaged = Data(repeating: 7, count: 9_000)
        try damaged.write(to: MoneyStore.url)
        RestoreJournal.recover(in: ModelContext(container))
        XCTAssertEqual(outcome, .pending)
        XCTAssertEqual(try Data(contentsOf: MoneyStore.url), damaged)
        try DailyBackup.restore(payload, into: container)
        XCTAssertEqual(try seen(container).accounts, ["Cuenta del respaldo"])
        XCTAssertFalse(RestoreJournal.isPending)
        let place = MoneyStore.url.deletingLastPathComponent()
        let aside = try FileManager.default.contentsOfDirectory(atPath: place.path(percentEncoded: false)).filter { $0.hasPrefix(MoneyStore.url.lastPathComponent + ".danado-") }
        XCTAssertTrue(try aside.contains { try Data(contentsOf: place.appending(path: $0)) == damaged }, "se aparta, no se borra")
    }

    func testANoteThatDoesNotReadIsNotTakenForNothing() throws {
        try Data("otra cosa".utf8).write(to: RestoreJournal.url)
        let container = try open()
        RestoreJournal.recover(in: ModelContext(container))
        XCTAssertEqual(outcome, .pending)
        XCTAssertFalse(RestoreJournal.isPending)
        try? FileManager.default.removeItem(at: RestoreJournal.url.appendingPathExtension("danada"))
    }

    func testInterruptedRestoreWithIdenticalExpenses() throws {
        for step in [RestoreJournal.Step.beforeSaving, .expensesSaved, .settingsHalf, .settingsSaved] {
            try tearDownAndSetUpAgain()
            let (container, original) = try start()
            var payload = original
            payload.expenses = try DailyBackup.snapshot(in: ModelContext(container), moneyContainer: nil).expenses
            let old = try seen(container)
            close(container, payload, at: step)
            let again = try open()
            RestoreJournal.recover(in: ModelContext(again))
            let after = try seen(again)
            XCTAssertEqual(after.merchants, old.merchants)
            if step == .beforeSaving {
                XCTAssertEqual(after, old)
                XCTAssertEqual(outcome, .undone)
            } else {
                XCTAssertEqual(outcome, .finished, "\(step)")
                XCTAssertEqual(after.accounts, ["Cuenta del respaldo"], "\(step)")
                XCTAssertEqual(after.budget, "12345", "\(step)")
                XCTAssertEqual(after.mode, "repartir", "\(step)")
            }
            XCTAssertFalse(RestoreJournal.isPending)
        }
    }
}
