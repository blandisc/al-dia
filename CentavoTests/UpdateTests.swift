import CentavoCore
import SwiftData
import XCTest
@testable import Centavo

/// Actualizar: lo que guardaron la 454 y la 417 (inventado, escrito por ellas mismas: `Tools/datos-viejos`) lo abre
/// esta versión, y siguen todos los gastos, los cobros, el presupuesto y «Mi dinero».
@MainActor
final class UpdateTests: XCTestCase {
    private struct Vieja: Decodable { let gastos: [BackupExpense], ajustes: [String: String], dinero: [String] }
    private var cal: Calendar { var one = Calendar(identifier: .gregorian); one.timeZone = TimeZone(identifier: "America/Mexico_City")!; return one }
    private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 11) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }
    private var zone: TimeZone!, folder: URL!, saved: [String: Any] = [:], keys: [String] = []

    override func setUp() async throws {
        zone = NSTimeZone.default
        NSTimeZone.default = TimeZone(identifier: "America/Mexico_City")!
        folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        NSTimeZone.default = zone
        for key in keys { UserDefaults.standard.set(saved[key], forKey: key) }
        try? FileManager.default.removeItem(at: folder)
    }

    func testFrom454() throws { try update(from: "454") }
    func testFrom417() throws { try update(from: "417") }

    private func update(from old: String) throws {
        func file(_ name: String, _ ext: String) throws -> URL { try XCTUnwrap(Bundle(for: Self.self).url(forResource: "vieja\(old)-\(name)", withExtension: ext)) }
        let was = try JSONDecoder().decode(Vieja.self, from: Data(contentsOf: file("lista", "json")))
        XCTAssertGreaterThan(was.gastos.count, 80)
        keys = Array(was.ajustes.keys)
        for (key, value) in was.ajustes { saved[key] = UserDefaults.standard.object(forKey: key); UserDefaults.standard.set(value, forKey: key) }
        for name in ["gastos", "dinero"] { try FileManager.default.copyItem(at: file(name, "store"), to: folder.appending(path: name + ".store")) }

        // Gasto por gasto, antes de que la app haga nada.
        let box = try ModelContainer(for: Expense.self, configurations: ModelConfiguration(url: folder.appending(path: "gastos.store"), cloudKitDatabase: .none))
        let context = box.mainContext
        func all() throws -> [Expense] { try context.fetch(FetchDescriptor<Expense>(sortBy: [SortDescriptor(\.date), SortDescriptor(\.merchant), SortDescriptor(\.fixedID)])) }
        func text(_ one: BackupExpense) throws -> String { let to = JSONEncoder(); to.outputFormatting = .sortedKeys; return try String(decoding: to.encode(one), as: UTF8.self) }
        XCTAssertEqual(try all().map { try text($0.backedUp) }.sorted(), try was.gastos.map(text).sorted())
        XCTAssertEqual(BudgetStore.amount(from: UserDefaults.standard.string(forKey: BudgetStore.key) ?? ""), 8_000)

        // «Mi dinero».
        let cash = try ModelContainer(for: Schema(MoneyStore.models), configurations: ModelConfiguration("dinero", schema: Schema(MoneyStore.models), url: folder.appending(path: "dinero.store"), cloudKitDatabase: .none))
        let entries = try cash.mainContext.fetch(FetchDescriptor<MoneyEntry>()), incomes = try cash.mainContext.fetch(FetchDescriptor<MoneyIncome>())
        XCTAssertEqual(entries.map { "\($0.account?.name ?? "") \($0.balance) \($0.cut?.month ?? "")" } + incomes.map { "\($0.name) \($0.amount)" }, was.dinero)

        // Se abre dos veces el mismo día: nada se escribe, se quita ni se mueve, y cada cobro sigue como estaba.
        let today = at(2026, 12, 20), waiting = SubscriptionBook.saved, plans = FixedPlan.saved
        func shape(_ one: BackupExpense) -> String { "\(one.merchant) \(one.amount) \(one.date.timeIntervalSinceReferenceDate) \(one.repeatsMonthly == true) \(one.isRepeat == true)" }
        for _ in 0..<2 {
            PairedSave.recover(in: ModelContext(box))
            try RecurringExpenses.logDue(in: context, now: today)
            XCTAssertEqual(try all().map { shape($0.backedUp) }.sorted(), was.gastos.map(shape).sorted())
        }
        XCTAssertEqual(SubscriptionBook.saved.map(\.name).sorted(), waiting.map(\.name).sorted())
        XCTAssertEqual(FixedPlan.saved.map(\.id), plans.map(\.id))
        func hows() throws -> [String: [String]] {
            try all().reduce(into: [:]) { all, one in
                guard let how = RepeatSwitch.state(of: one, in: context, primary: "MXN", now: today).how else { return }
                all[one.merchant, default: []].append("\(how)")
            }
        }
        let how = try hows()
        for shop in ["Colegio", "Taller", "Renta", "Gimnasio"] { XCTAssertEqual(Set(how[shop] ?? []), ["alone"], shop) }
        for shop in ["Música", "Clases"] { XCTAssertEqual(Set(how[shop] ?? []), ["payment"], shop) }
        XCTAssertNil(how["Revista"], "el detenido sigue detenido")

        // Dos meses abriéndola cada día: cada cobro se anota las veces que toca, ni una más.
        var now = today
        while now < at(2027, 2, 20) {
            now = cal.date(byAdding: .day, value: 1, to: now)!
            try RecurringExpenses.logDue(in: context, now: now)
        }
        let after = try all()
        let missing = was.gastos.map(shape).filter { one in one.contains(" true ") == false && !after.contains { shape($0.backedUp) == one } }
        XCTAssertEqual(missing, [], "gastos que ya no están")
        let written = after.filter { $0.date > today }.reduce(into: [String: Int]()) { $0["\($1.merchant) \(cal.component(.month, from: $1.date))/\(cal.component(.day, from: $1.date))", default: 0] += 1 }
        XCTAssertEqual(written, ["Colegio 1/3": 2, "Colegio 2/3": 2, "Taller 1/5": 2, "Taller 2/5": 2, "Renta 12/31": 1, "Renta 1/31": 1, "Curso 1/12": 1, "Curso 2/12": 1,
                                 "Gimnasio 12/25": 1, "Gimnasio 1/1": 1, "Gimnasio 1/8": 1, "Gimnasio 1/15": 1, "Gimnasio 1/22": 1, "Gimnasio 1/29": 1,
                                 "Gimnasio 2/5": 1, "Gimnasio 2/12": 1, "Gimnasio 2/19": 1])
        XCTAssertEqual(after.count, was.gastos.count + written.values.reduce(0, +))
        XCTAssertEqual(SubscriptionBook.saved.filter { !$0.isCancelled(now: now) }.map(\.name).sorted(), ["Clases", "Clases", "Música"])
    }
}
