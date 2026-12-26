import CentavoCore
import SwiftData
import XCTest
@testable import Centavo

/// Corre dentro de una versión vieja (454, 417) y guarda lo que ella escribe: gastos, cobros, ajustes y «Mi dinero»,
/// todo inventado. Lo abre `UpdateTests`. Cómo se hace, en el README.
@MainActor
final class SiembraVieja: XCTestCase {
    private struct Vieja: Encodable { let gastos: [BackupExpense], ajustes: [String: String], dinero: [String] }
    private var cal: Calendar { var one = Calendar(identifier: .gregorian); one.timeZone = TimeZone(identifier: "America/Mexico_City")!; return one }
    private func at(_ m: Int, _ d: Int, _ h: Int = 10, _ s: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: m, day: d, hour: h, second: s))! }

    func testSiembra() throws {
        guard let to = ProcessInfo.processInfo.environment["A_DONDE"] else { throw XCTSkip("Se pide con A_DONDE") }
        let zone = NSTimeZone.default
        NSTimeZone.default = cal.timeZone
        defer { NSTimeZone.default = zone }
        let folder = URL(filePath: to)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let keys = [Subscription.key, Subscription.dismissedKey, FixedPlan.key, FixedPlan.removedKey, PairedSave.journalKey, "monthlyBudget", "budgetHistory",
                    "customCategories", "paymentSources", "avisosDeCobro", "allowanceMode"]
        for key in keys { UserDefaults.standard.removeObject(forKey: key) }
        UserDefaults.standard.set("8000", forKey: "monthlyBudget")
        let box = try ModelContainer(for: Expense.self, configurations: ModelConfiguration(url: folder.appending(path: "gastos.store"), cloudKitDatabase: .none))
        let ctx = box.mainContext
        var now = at(9, 1, 9)
        func state(_ one: Expense) -> RepeatSwitch.State { RepeatSwitch.state(of: one, in: ctx, primary: "MXN", now: now) }
        /// Lo que hace «Guardar» en la hoja del gasto.
        func say(_ one: Expense, _ how: HowNoted?, _ rule: RepeatRule, isNew: Bool = false) throws {
            let settle = RepeatSwitch.apply(.init(how: how, rule: rule), to: one, from: isNew ? .off : state(one), dateUnchanged: !isNew, in: ctx, primary: "MXN", now: now)
            try PairedSave.save(ctx, after: one, settle: { settle() })
        }
        func add(_ shop: String, _ amount: Decimal, _ day: Date, wallet: Bool = false) -> Expense {
            let one = Expense(amount: amount, currencyMarker: "MXN", merchant: shop, card: wallet ? "Banco azul" : nil, date: day, category: "Servicios",
                              rawAmount: wallet ? "$\(amount)" : nil)
            ctx.insert(one)
            return one
        }
        // Gastos sueltos, de todo tipo.
        for n in 0..<40 {
            let one = Expense(amount: [48.5, 310, 1234.56, -230, 0.99][n % 5], currencyMarker: ["$", "MXN", "USD"][n % 3], merchant: ["Tienda", "Café", "Cine", "Farmacia"][n % 4] + " inventada",
                              card: [nil, "Banco azul", "Banco morado"][n % 3], date: at(9, 1, 8).addingTimeInterval(Double(n) * 190_000.25),
                              category: ["Despensa", "Ropa", nil][n % 3], rawAmount: n % 4 == 0 ? "$48.50" : nil)
            if n % 3 == 0 { (one.latitude, one.longitude, one.placeName) = (19.4 + Double(n) / 1_000, -99.1, "Lugar inventado") }
            if n % 5 == 0 { one.displayName = "Nombre puesto a mano" }
            if n % 10 == 3 { (one.countedAmount, one.uncountedReason) = (0, "Trabajo") }
            ctx.insert(one)
        }
        // «Solo»: dos iguales hasta en el segundo, dos iguales con 20 segundos de diferencia, uno de fin de mes y uno semanal.
        for (shop, amount, day, rule) in [("Colegio", 5_000, at(9, 3), .monthly), ("Colegio", 5_000, at(9, 3), .monthly),
                                          ("Taller", 700, at(9, 5), .monthly), ("Taller", 700, at(9, 5, 10, 20), .monthly),
                                          ("Renta", 8_000, at(8, 31), .monthly), ("Gimnasio", 300, at(9, 4), .weeks(1)),
                                          ("Revista", 99, at(9, 8), .monthly)] as [(String, Decimal, Date, RepeatRule)] {
            try say(add(shop, amount, day), .alone, rule, isNew: true)
        }
        // «Cuando llegue mi pago»: uno, dos iguales y uno que después se cancela.
        for (shop, amount, day) in [("Música", 129, at(9, 6)), ("Clases", 450, at(9, 7)), ("Clases", 450, at(9, 7, 10, 20)), ("Película", 219, at(9, 9))] as [(String, Decimal, Date)] {
            let one = add(shop, amount, day, wallet: true)
            try ctx.save()
            try say(one, .payment, .monthly)
        }
        // Se abre la app cada día hasta el 20 de diciembre, y llegan los pagos.
        while now < at(12, 20, 11) {
            now = cal.date(bySettingHour: 11, minute: 0, second: 0, of: now.addingTimeInterval(86_400))!
            let day = cal.component(.day, from: now), month = cal.component(.month, from: now)
            if month > 9 {
                if day == 6 { _ = add("Música", 129, at(month, 6, 9), wallet: true) }
                if day == 7 { _ = add("Clases", 450, at(month, 7, 9), wallet: true); _ = add("Clases", 450, at(month, 7, 9, 20), wallet: true) }
                if day == 9, month < 12 { _ = add("Película", 219, at(month, 9, 9), wallet: true) }
            }
            try ctx.save()
            try RecurringExpenses.logDue(in: ctx, now: now)
            let all = try ctx.fetch(FetchDescriptor<Expense>())
            if month == 11, day == 20 {
                // Se detiene uno que se anotaba solo y se cancela uno que esperaba su pago; se corrige un cobro ya anotado.
                try say(XCTUnwrap(all.first { $0.merchant == "Revista" && $0.repeatsMonthly == true }), nil, .monthly)
                try say(XCTUnwrap(all.first { $0.merchant == "Película" && state($0).how == .payment }), nil, .monthly)
                try XCTUnwrap(all.first { $0.merchant == "Renta" && $0.isRepeat == true }).amount = 8_250
                try ctx.save()
            }
        }
        // Uno que empieza en enero.
        FixedPlan.save(FixedPlan.saved + [FixedPlan(merchant: "Curso", amount: "1500", currency: "MXN", category: "Servicios", rule: RepeatRule.monthly.stored,
                                                    firstDate: cal.date(from: DateComponents(year: 2027, month: 1, day: 12, hour: 10))!, made: now)])
        let cash = try ModelContainer(for: Schema(MoneyStore.models), configurations: ModelConfiguration("dinero", schema: Schema(MoneyStore.models), url: folder.appending(path: "dinero.store"), cloudKitDatabase: .none))
        let account = MoneyAccount(name: "Cuenta inventada", kind: .account, currency: "MXN", yearlyRate: 10.5), cut = MoneyCut(month: "2026-11", date: at(11, 30), mainCurrency: "MXN", isDraft: false)
        let entry = MoneyEntry(balance: 45_321.07, account: account, reviewed: true)
        for one in [account, cut, entry, MoneyIncome(name: "Sueldo inventado", institution: nil, amount: 30_000.5, currency: "MXN", since: at(9, 1))] as [any PersistentModel] { cash.mainContext.insert(one) }
        entry.cut = cut
        try cash.mainContext.save()
        let rows = try ctx.fetch(FetchDescriptor<Expense>(sortBy: [SortDescriptor(\.date), SortDescriptor(\.merchant), SortDescriptor(\.fixedID)]))
        let said = keys.reduce(into: [String: String]()) { all, key in all[key] = UserDefaults.standard.string(forKey: key) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        try encoder.encode(Vieja(gastos: rows.map(\.backedUp), ajustes: said, dinero: ["Cuenta inventada 45321.07 2026-11", "Sueldo inventado 30000.5"]))
            .write(to: folder.appending(path: "vieja.json"))
        print("SIEMBRA|\(rows.count) gastos|\(SubscriptionBook.saved.count) esperan|\(rows.filter { $0.repeatsMonthly == true }.count) solos|\(FixedPlan.saved.count) por empezar")
    }
}
