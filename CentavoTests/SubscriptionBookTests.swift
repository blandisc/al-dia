import CentavoCore
import SwiftData
import XCTest
@testable import Centavo

/// The subscriptions next to the real expenses (SU2, 2026-12-24): nothing said of a subscription
/// changes an expense, nothing is counted twice, and they travel in the backup.
@MainActor
final class SubscriptionBookTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var savedList = ""
    private var savedDismissed = ""
    private let calendar = Calendar.current

    override func setUp() async throws {
        savedList = SubscriptionBook.stored
        savedDismissed = UserDefaults.standard.string(forKey: Subscription.dismissedKey) ?? ""
        UserDefaults.standard.set("", forKey: Subscription.key)
        UserDefaults.standard.set("", forKey: Subscription.dismissedKey)
        container = try ModelContainer(for: Expense.self,
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }

    override func tearDown() async throws {
        UserDefaults.standard.set(savedList, forKey: Subscription.key)
        UserDefaults.standard.set(savedDismissed, forKey: Subscription.dismissedKey)
        container = nil
    }

    private func at(_ month: Int, _ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    @discardableResult
    private func spend(_ amount: Decimal, _ merchant: String, _ date: Date, marker: String = "$") -> Expense {
        let expense = Expense(amount: amount, currencyMarker: marker, merchant: merchant, date: date, category: "Suscripciones")
        context.insert(expense)
        return expense
    }

    private func sub(_ name: String, _ amount: Decimal, day: Int, currency: String = "MXN") -> Subscription {
        Subscription(name: name, icon: "cloud", color: 1,
                     terms: .init(from: at(10, day), amount: amount, currency: currency, first: at(10, day)))
    }

    private func rows() throws -> [Expense] {
        try context.fetch(FetchDescriptor<Expense>(sortBy: [SortDescriptor(\.date)]))
    }

    private func snapshot(_ list: [Subscription], budget: Decimal = 8000, now: Date) throws -> WidgetSnapshot {
        TodayBudget.snapshot(budget: budget, rows: try rows(), originals: [], plans: [], primary: "MXN", month: now, now: now,
                             mode: .spread, history: "", subscriptions: list)
    }

    // MARK: Mes con mes

    private func reserved(_ list: [Subscription], now: Date) throws -> Decimal {
        let month = MonthNavigator.bounds(of: now)
        return SubscriptionBook.budgetPart(list, rows: try rows().filter { $0.date >= month.start && $0.date < month.end },
                                           primary: "MXN", month: now, now: now, in: context).reserved
    }

    /// Pagado el 31 un cobro del 1: el 1 no se vuelve a apartar, ni con el mes todavía vacío.
    func testPaidTheMonthBeforeIsNotSetApartAgain() throws {
        spend(300, "NUBE", at(11, 30))
        try context.save()
        XCTAssertEqual(try reserved([sub("Nube", 300, day: 1)], now: at(12, 1)), 0)
    }

    /// Un cobro de noviembre pagado el 1 de diciembre no paga también el que sigue.
    func testAPaymentOfLastMonthsChargeDoesNotHideTheNext() throws {
        var one = sub("Nube", 300, day: 1)
        one.terms = [.init(from: at(11, 25), amount: 300, currency: "MXN", rule: .weeks(2), first: at(11, 25))]
        let late = spend(300, "NUBE", at(12, 1))
        try context.save()
        one.join(SubscriptionPayment(index: 0, date: late.date, amount: 300, currency: "MXN", merchant: "NUBE"), to: at(11, 25))
        XCTAssertEqual(try reserved([one], now: at(12, 2)), 600, "Faltan el del 9 y el del 23")
    }

    func testAListThatDoesNotReadIsKeptBeforeWritingOverIt() {
        UserDefaults.standard.set("[{\"id\":", forKey: Subscription.key)
        defer { UserDefaults.standard.removeObject(forKey: SubscriptionBook.unreadableKey) }
        SubscriptionBook.add(sub("Nube", 300, day: 1))
        XCTAssertEqual(SubscriptionBook.saved.count, 1)
        XCTAssertEqual(UserDefaults.standard.string(forKey: SubscriptionBook.unreadableKey), "[{\"id\":")
    }

    // MARK: Los gastos no cambian

    func testNothingSaidOfASubscriptionChangesAnExpense() throws {
        for month in 10...12 { spend(79, "VOCES", at(month, 8)) }
        spend(499, "RED DEL VALLE", at(12, 17))
        try context.save()
        let before = try rows().map(\.backedUp)

        let payments = SubscriptionBook.payments(try rows(), primary: "MXN")
        let found = try XCTUnwrap(RepeatedPayment.find(in: payments, subscriptions: [], dismissed: [], now: at(12, 20)).first)
        let joined = found.subscription(icon: "mic", color: 2)
        SubscriptionBook.add(joined)
        SubscriptionBook.change(joined.id) { $0.rename(to: "Podcasts") }
        SubscriptionBook.change(joined.id) { $0.separate(payments[0], from: self.at(10, 8)) }
        SubscriptionBook.change(joined.id) { $0.cancel(now: self.at(12, 20)) }
        SubscriptionBook.change(joined.id) { $0.resume(now: self.at(12, 21)) }
        SubscriptionBook.remove(joined.id)
        SubscriptionBook.dismiss(found.id)

        XCTAssertFalse(context.hasChanges, "Una suscripción no toca el almacén de gastos")
        XCTAssertEqual(try rows().map(\.backedUp), before)
        XCTAssertTrue(SubscriptionBook.saved.isEmpty)
    }

    // MARK: El presupuesto

    func testAChargeToComeIsSetApartAndItsPaymentIsNotCountedTwice() throws {
        let list = [sub("Internet", 500, day: 15)]
        let waiting = try snapshot(list, now: at(12, 10))
        XCTAssertEqual(waiting.reserved, 500)
        XCTAssertEqual(waiting.fixedSpent, 0)

        spend(500, "Internet", at(12, 15))
        try context.save()
        let paid = try snapshot(list, now: at(12, 16))
        XCTAssertEqual(paid.reserved, 0)
        XCTAssertEqual(paid.fixedSpent, 500)
        XCTAssertEqual(paid.spent, 500, "El pago se cuenta una sola vez")
    }

    func testALikelyPaymentIsNotSetApartToo() throws {
        spend(500, "RED DEL VALLE", at(12, 17))
        try context.save()
        let shot = try snapshot([sub("Internet", 500, day: 15)], now: at(12, 20))
        XCTAssertEqual(shot.reserved, 0, "Ya salió: apartarlo lo contaría dos veces")
        XCTAssertEqual(shot.fixedSpent, 0, "Nadie ha dicho que sea ese")
    }

    func testAnotherCurrencyIsNeverSetApart() throws {
        XCTAssertEqual(try snapshot([sub("Nube", 3, day: 28, currency: "USD")], now: at(12, 10)).reserved, 0)
    }

    func testWithoutSubscriptionsTheBudgetIsTheSame() throws {
        spend(120, "Taxi", at(12, 3))
        try context.save()
        let shot = try snapshot([], now: at(12, 10))
        XCTAssertEqual(shot.reserved, 0)
        XCTAssertEqual(shot.fixedSpent, 0)
        XCTAssertEqual(shot.spent, 120)
    }

    // MARK: Dos aparatos

    /// Cambiadas sin red en los dos: cada uno escribe solo lo que le falta, y luego nadie contesta más.
    func testTwoPhonesEndWithTheSameList() throws {
        let internet = sub("Internet", 500, day: 15), cloud = sub("Nube", 300, day: 1)
        for (mine, remote) in [([internet], [cloud]), ([cloud], [internet])] {
            let here = Subscription.encode(mine), there = Subscription.encode(remote)
            let first = SubscriptionBook.join(mine: here, remote: there)
            let both = try XCTUnwrap(first.local)
            XCTAssertEqual(first.cloud, both)
            XCTAssertEqual(Set(Subscription.decode(both).map(\.name)), ["Internet", "Nube"])
            let other = SubscriptionBook.join(mine: there, remote: both)
            XCTAssertEqual(other.local, both)
            XCTAssertNil(other.cloud, "Ya no hay nada que contestar")
        }
        // Una lista que esta versión no entiende no se toca, ni se pierde la de aquí.
        let unknown = SubscriptionBook.join(mine: Subscription.encode([internet]), remote: "{\"version\":2}")
        XCTAssertTrue(unknown.local == nil && unknown.cloud == nil)
    }

    func testDeletedItIsHiddenButKeptForTheOtherPhone() {
        let one = sub("Internet", 500, day: 15)
        SubscriptionBook.add(one)
        let otherPhone = SubscriptionBook.stored
        SubscriptionBook.remove(one.id)
        XCTAssertTrue(SubscriptionBook.saved.isEmpty)
        SubscriptionBook.add(sub("Nube", 300, day: 1))
        XCTAssertEqual(Subscription.decode(SubscriptionMerge.merge(SubscriptionBook.stored, otherPhone)).map(\.name), ["Nube"])
    }

    // MARK: El respaldo

    func testTheyTravelInTheBackupAndComeBack() throws {
        let one = sub("Internet", 500, day: 15)
        SubscriptionBook.add(one)
        SubscriptionBook.dismiss("voces|MXN")
        let settings = DailyBackup.Settings.current()
        UserDefaults.standard.removeObject(forKey: Subscription.key)
        UserDefaults.standard.removeObject(forKey: Subscription.dismissedKey)
        DailyBackup.Settings.restore(settings)
        // As a new one: the one there was, deleted here, must not come back from another phone.
        XCTAssertEqual(SubscriptionBook.saved.map(\.name), [one.name])
        XCTAssertEqual(SubscriptionBook.saved.map(\.terms), [one.terms])
        XCTAssertEqual(SubscriptionBook.dismissed(UserDefaults.standard.string(forKey: Subscription.dismissedKey) ?? ""),
                       ["voces|MXN"])
        XCTAssertTrue(DailyBackup.personalKeys.contains(Subscription.key))
        XCTAssertTrue(BudgetSync.keys.contains(Subscription.key) && BudgetSync.keys.contains(Subscription.dismissedKey))
    }

    /// A backup made by 347, which didn't know them: it says nothing, so the ones here stay.
    func testABackupFromBeforeThemKeepsTheOnesHere() {
        var before = DailyBackup.Settings.current()
        before[Subscription.key] = nil
        before[Subscription.dismissedKey] = nil
        before[SubscriptionBook.unreadableKey] = nil
        var one = sub("Internet", 500, day: 15)
        one.marks["2026-11-15"] = .init(skipped: true)
        SubscriptionBook.add(one)
        SubscriptionBook.dismiss("voces|MXN")
        let list = SubscriptionBook.stored
        XCTAssertTrue(DailyBackup.Settings.isBeforeSubscriptions(before))
        DailyBackup.Settings.restore(before)
        XCTAssertEqual(SubscriptionBook.stored, list, "Ni cambia ni entra como nueva")
        XCTAssertEqual(SubscriptionBook.dismissed(UserDefaults.standard.string(forKey: Subscription.dismissedKey) ?? ""),
                       ["voces|MXN"])
        let question = BackupSettingsView.question("Respaldo.", plan: .copyToFolder, folder: "Spendiem", keepsSubscriptions: true)
        XCTAssertTrue(question.contains(String(localized: "Este respaldo es anterior a los cobros que esperan tu pago; se quedan los que tienes.")))
    }

    /// One made with them, with a list: it rules.
    func testABackupWithAListReplacesTheOnesHere() {
        SubscriptionBook.add(sub("Internet", 500, day: 15))
        let backup = DailyBackup.Settings.current()
        UserDefaults.standard.set("", forKey: Subscription.key)
        SubscriptionBook.add(sub("Nube", 300, day: 1))
        XCTAssertFalse(DailyBackup.Settings.isBeforeSubscriptions(backup))
        DailyBackup.Settings.restore(backup)
        XCTAssertEqual(SubscriptionBook.saved.map(\.name), ["Internet"])
    }

    /// One made with them, before adding any: it says there were none, and it rules too.
    func testABackupWithNoneTakesAwayTheOnesHere() {
        UserDefaults.standard.removeObject(forKey: Subscription.key)
        let backup = DailyBackup.Settings.current()
        XCTAssertFalse(DailyBackup.Settings.isBeforeSubscriptions(backup))
        XCTAssertFalse(BackupSafetyPlan.isConfigured(backup, keys: [Subscription.key]), "Sin ninguna, el iPhone sigue vacío")
        SubscriptionBook.add(sub("Nube", 300, day: 1))
        DailyBackup.Settings.restore(backup)
        XCTAssertTrue(SubscriptionBook.saved.isEmpty)
    }

    // MARK: Los ejemplos

    func testSampleBackupFailureEndsWithTheProcess() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let domain = UserDefaults.argumentDomain
        let initial = defaults.volatileDomain(forName: domain)
        defer {
            defaults.removePersistentDomain(forName: suite)
            defaults.removeVolatileDomain(forName: domain)
            defaults.setVolatileDomain(initial, forName: domain)
        }
        let now = Date(timeIntervalSinceReferenceDate: 820_000_000)
        defaults.removeVolatileDomain(forName: domain)
        defaults.setVolatileDomain(["other": "value"], forName: domain)
        DemoData.showBackupFailure(.notWritten, at: now, defaults: defaults)
        XCTAssertEqual(defaults.object(forKey: DailyBackup.failedKey) as? Date, now)
        XCTAssertEqual(DailyBackup.failureReason(defaults: defaults)?.failure, .notWritten)
        XCTAssertNotNil(DailyBackup.failureReason(defaults: defaults)?.cause)
        XCTAssertEqual(defaults.string(forKey: "other"), "value")
        let saved = defaults.persistentDomain(forName: suite)
        XCTAssertNil(saved?[DailyBackup.failedKey])
        XCTAssertNil(saved?[DailyBackup.failedPartialKey])
        XCTAssertNil(saved?[DailyBackup.failedReasonKey])

        // The next process has no launch arguments and may open the real store, without a demo reset.
        defaults.removeVolatileDomain(forName: domain)
        defaults.setVolatileDomain([:], forName: domain)
        XCTAssertNil(defaults.object(forKey: DailyBackup.failedKey))
        XCTAssertNil(defaults.object(forKey: DailyBackup.failedPartialKey))
        XCTAssertNil(defaults.object(forKey: DailyBackup.failedReasonKey))
    }

    func testDemoStartsWithoutThePreviousFailureAndCanChangeItsBudget() throws {
        let domain = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        let initial = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defer {
            defaults.removePersistentDomain(forName: domain)
            defaults.removeVolatileDomain(forName: UserDefaults.argumentDomain)
            defaults.setVolatileDomain(initial, forName: UserDefaults.argumentDomain)
        }
        defaults.set("8000", forKey: BudgetStore.key)
        defaults.removeVolatileDomain(forName: UserDefaults.argumentDomain)
        defaults.setVolatileDomain([BudgetStore.key: "", "other": "value"], forName: UserDefaults.argumentDomain)
        DailyBackup.noteFailure(DailyBackup.Failure.noPassword, at: .now, defaults: defaults)
        defaults.set(Date.now, forKey: DailyBackup.failedPartialKey)
        DemoData.resetDemoPreferences(["-monthlyBudget", ""], defaults: defaults)
        XCTAssertNil(BudgetStore.amount(from: defaults.string(forKey: BudgetStore.key) ?? ""))
        XCTAssertNil(defaults.object(forKey: DailyBackup.failedKey))
        XCTAssertNil(defaults.object(forKey: DailyBackup.failedPartialKey))
        XCTAssertNil(DailyBackup.failureReason(defaults: defaults))
        XCTAssertEqual(defaults.string(forKey: "other"), "value")
        defaults.set("5000", forKey: BudgetStore.key)
        XCTAssertEqual(defaults.string(forKey: BudgetStore.key), "5000")
        DemoData.resetDemoPreferences(["-monthlyBudget", "8000"], defaults: defaults)
        XCTAssertEqual(defaults.string(forKey: BudgetStore.key), "8000")
        DemoData.resetDemoPreferences(["-centavo-demo", "-centavo-portada"], defaults: defaults)
        XCTAssertEqual(defaults.string(forKey: BudgetStore.key), "")
    }

    /// Los datos de ejemplo usan su propio cajón: abrirlos no cambia las suscripciones de verdad.
    func testOpeningTheExamplesLeavesTheSavedListAsItWas() throws {
        SubscriptionBook.save([sub("Nube Clara", 300, day: 20)])
        SubscriptionBook.dismiss("ondas")
        let list = SubscriptionBook.stored, dismissed = UserDefaults.standard.string(forKey: Subscription.dismissedKey)
        for arguments in [["-centavo-demo", "-centavo-cobros", "-centavo-cobros-extremos"], ["-centavo-demo"], ["-centavo-empty"]] {
            _ = try DemoData.makeContainer(arguments: arguments)
            XCTAssertEqual(SubscriptionBook.stored, list, "Los ejemplos cambiaron la lista guardada: \(arguments)")
            XCTAssertEqual(UserDefaults.standard.string(forKey: Subscription.dismissedKey), dismissed)
        }
    }

    // MARK: Por qué bajó la cifra

    /// Lo que se anota solo y lo que espera el pago se llaman igual: «cobros» (NO2, 2026-12-24).
    func testWhatIsSetApartIsCalledCobros() throws {
        SubscriptionBook.save([sub("Nube Clara", 300, day: 20)])
        let now = at(12, 10)
        let line = try XCTUnwrap(MonthStatus.budgetSentence(in: context, budget: 9_300, now: now, primary: "MXN"))
        XCTAssertTrue(line.contains("apartados para cobros"), line)
        XCTAssertFalse(line.contains("fijos") || line.contains("suscripciones"), line)
        let siri = try MonthStatus.todaySentence(in: context, budget: 9_300, now: now, primary: "MXN", explains: true)
        XCTAssertTrue(siri.contains("300"), siri)
        XCTAssertTrue(siri.contains("para cobros"), siri)
    }

    /// Sin nada por venir, no se dice nada de más.
    func testWithoutSubscriptionsNothingIsAdded() throws {
        let now = at(12, 10)
        let siri = try MonthStatus.todaySentence(in: context, budget: 9_300, now: now, primary: "MXN", explains: true)
        XCTAssertFalse(siri.contains("cobros"), siri)
        let plain = try snapshot([], now: now)
        XCTAssertNil(plain.subscriptionsToCome)
        XCTAssertNil(plain.subscriptionsSpent)
    }

    /// Lo pagado y lo que viene, cada parte aparte y sin cambiar la suma.
    func testTheSumKnowsHowMuchIsSubscriptions() throws {
        spend(120, "Ondas", at(12, 3))
        let list = [sub("Ondas", 120, day: 3), sub("Nube Clara", 300, day: 20)]
        let now = at(12, 10)
        let pace = try XCTUnwrap(try snapshot(list, now: now).pace(at: now))
        XCTAssertEqual(pace.subscriptionsToCome, 300)
        XCTAssertEqual(pace.subscriptionsMonth, 420)
        XCTAssertEqual(pace.fixedMonth, 420)
    }

    // MARK: El calendario

    /// Con el 28 de diciembre abierto, al pasar a enero se encendía un momento el 28 de enero.
    func testADayPickedInOneMonthIsNotPickedInAnother() {
        let december = MonthNavigator.bounds(of: at(12, 1)).start
        let january = MonthNavigator.month(offsetBy: 1, from: december)
        XCTAssertEqual(MonthPick(month: december).holding(28, on: december), 28)
        XCTAssertNil(MonthPick(month: december).holding(28, on: january))
        XCTAssertNil(MonthPick().holding(28, on: december))
    }

    func testTheMonthShowsWhatWasPaidWhatComesAndWhatToCheck() throws {
        spend(129, "Ondas", at(12, 3))
        spend(500, "RED DEL VALLE", at(12, 17))
        try context.save()
        let list = [sub("Ondas", 129, day: 3), sub("Internet", 500, day: 15), sub("Nube", 3, day: 28, currency: "USD")]
        let month = MonthNavigator.bounds(of: at(12, 1))
        let charges = MonthCharges.make(viewed: at(12, 20), now: at(12, 20), subscriptions: list, dismissed: [], rows: try rows(),
                                        covering: month, originals: [], plans: [], primary: "MXN",
                                        catalog: .empty)
        XCTAssertEqual(charges.items.map(\.status), [.paid, .ask, .next])
        XCTAssertEqual(charges.items.map(\.day), [3, 15, 28])
        XCTAssertEqual(MonthCharges.totals(charges.items, main: "MXN").map(\.currency), ["MXN", "USD"])
    }

    // MARK: Un cobro que cambió de precio (FS-5A)

    func testAnOpenReviewCannotWriteOverAPaidDayOfTheSameSubscription() throws {
        let one = sub("A", 100, day: 20), other = sub("B", 100, day: 20)
        let now = at(12, 21)
        let missing = try XCTUnwrap(SubscriptionLedger.read([one], primary: "MXN", in: context, now: now).charges.last)
        spend(100, "A", at(12, 20))
        spend(100, "B", at(12, 20))
        try context.save()
        let paid = SubscriptionLedger.read([one, other], primary: "MXN", in: context, now: now)
        // Another phone computed noon an hour earlier on the same calendar day.
        var away = calendar
        away.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: calendar.timeZone.secondsFromGMT(for: missing.due) + 3600))
        let day = try XCTUnwrap(calendar.dateInterval(of: .day, for: missing.due))
        let same = try XCTUnwrap(SubscriptionCharges.resolve([one], payments: paid.payments, covering: day,
                                                             in: day, now: now, calendar: away).first)
        let different = try XCTUnwrap(paid.only(other.id).charges.last)
        XCTAssertNotEqual(same.due, missing.due)
        XCTAssertTrue(calendar.isDate(same.due, inSameDayAs: missing.due))
        XCTAssertTrue(same.isPaid && different.isPaid)
        // Even if the entry we saw is still first, the paid day must win.
        func canAnswer(with charge: SubscriptionCharge) -> Bool {
            SubscriptionLedger(rows: paid.rows, charges: [missing, charge], payments: paid.payments)
                .canAnswer(missing, in: one)
        }
        XCTAssertFalse(canAnswer(with: same))
        XCTAssertTrue(canAnswer(with: different))
    }

    func testAnOpenReviewRechecksLatePaymentsAndPriceChanges() throws {
        var one = sub("A", 100, day: 20)
        let now = at(12, 21)
        func ledger() -> SubscriptionLedger {
            SubscriptionLedger.read([one], primary: "MXN", in: context, now: now).only(one.id)
        }
        let missing = try XCTUnwrap(ledger().charges.last)
        spend(120, "A", at(12, 20))
        try context.save()
        XCTAssertFalse(ledger().canAnswer(missing, in: one))
        let shown = try XCTUnwrap(ledger().charges.last)
        let offer = try XCTUnwrap(ledger().priceChange(of: shown, in: one))
        spend(10, "B", at(12, 5))
        try context.save()
        XCTAssertTrue(ledger().canAnswer(shown, in: one, change: offer))
        one.terms[0].amount = "110"
        XCTAssertFalse(ledger().canAnswer(shown, in: one, change: offer))
        one.skip(shown.due)
        XCTAssertFalse(ledger().canAnswer(shown, in: one))
    }

    /// La lista dice cuánto más; juntarlo no cambia el precio, y pedirlo sí, solo para los que siguen.
    func testARiseIsSaidAndOnlyTheAnswerChangesThePrice() throws {
        spend(199, "Cine Luna", at(11, 20))
        spend(229, "CINE LUNA", at(12, 20))
        try context.save()
        let one = sub("Cine Luna", 199, day: 20)
        SubscriptionBook.add(one)
        func month() throws -> MonthCharges {
            MonthCharges.make(viewed: at(12, 21), now: at(12, 21), subscriptions: SubscriptionBook.saved, dismissed: [], rows: try rows(),
                              covering: DateInterval(start: at(10, 1), end: at(12, 31)), originals: [], plans: [], primary: "MXN", catalog: .empty)
        }
        let change = try XCTUnwrap(try month().items.first?.priceChange)
        XCTAssertEqual(SubscriptionWords.difference(change, main: "MXN"), "$30 más")
        XCTAssertEqual(SubscriptionWords.came(change, main: "MXN"), "Llegó de $229")
        XCTAssertEqual(SubscriptionWords.changed(change, rule: .monthly, now: at(12, 21)), "Subió este mes")
        XCTAssertEqual(SubscriptionWords.changed(change, rule: .monthly, now: calendar.date(byAdding: .month, value: 1, to: at(12, 21))!), "Subió esta vez")
        XCTAssertEqual(SubscriptionWords.changed(change, rule: .months(12), now: at(12, 21)), "Subió esta vez")

        let kept = try XCTUnwrap(SubscriptionBook.accept(change, isNewPrice: false))
        XCTAssertEqual(SubscriptionBook.saved.first?.current.value, 199)
        XCTAssertEqual(try month().items.map(\.status), [.paid])
        SubscriptionBook.takeBack(kept)
        XCTAssertEqual(try month().items.first?.priceChange, change)

        let raised = try XCTUnwrap(SubscriptionBook.accept(change, isNewPrice: true))
        XCTAssertEqual(SubscriptionBook.saved.first?.current.value, 229)
        XCTAssertEqual(SubscriptionBook.saved.first?.nextDue(from: at(12, 21))?.terms.value, 229)
        XCTAssertEqual(try month().items.map(\.amount), [229])
        XCTAssertEqual(try rows().count, 2, "Contestar no anota ni borra gastos")
        SubscriptionBook.takeBack(raised)
        XCTAssertEqual(SubscriptionBook.saved.first?.terms, one.terms)
        XCTAssertEqual(try month().items.first?.priceChange, change)
    }

    /// Lo que ya se gastó no se vuelve a apartar, y lo que falta del mes se aparta con el precio que se pidió.
    func testTheBudgetSetsApartTheNewPrice() throws {
        var weekly = sub("Clases", 100, day: 3)
        weekly.terms[0].rule = RepeatRule.weeks(1).stored
        (weekly.terms[0].firstDay, weekly.terms[0].fromDay) = (SavedDay(at(12, 7)), SavedDay(at(12, 7)))
        spend(130, "Clases", at(12, 7))
        try context.save()
        SubscriptionBook.add(weekly)
        let now = at(12, 8)
        let ledger = SubscriptionLedger.read(SubscriptionBook.saved, primary: "MXN", in: context, now: now)
        let asked = try XCTUnwrap(ledger.charges.first { $0.isAsk })
        let change = try XCTUnwrap(ledger.priceChange(of: asked, in: weekly))
        XCTAssertEqual(try reserved(SubscriptionBook.saved, now: now), 300)
        XCTAssertNotNil(SubscriptionBook.accept(change, isNewPrice: true))
        XCTAssertEqual(try reserved(SubscriptionBook.saved, now: now), 390)
    }

    /// Dos cobros del mismo comercio y el pago del primero un día tarde: ni «Hoy» ni la hoja, que solo tiene uno, lo dicen del otro.
    func testThePaymentOfAnotherChargeOfTheShopIsNotSaidAsAChange() throws {
        spend(140, "Tienda Sol", at(12, 6))
        try context.save()
        let small = sub("Tienda Sol", 140, day: 5), big = sub("Tienda Sol", 180, day: 8)
        let all = [small, big]
        let month = MonthCharges.make(viewed: at(12, 9), now: at(12, 9), subscriptions: all, dismissed: [], rows: try rows(),
                                      covering: DateInterval(start: at(10, 1), end: at(12, 31)), originals: [], plans: [], primary: "MXN", catalog: .empty)
        XCTAssertEqual(month.asks.count, 2)
        XCTAssertTrue(month.asks.allSatisfy { $0.priceChange == nil })
        let sheet = SubscriptionLedger.read(all, primary: "MXN", in: context, around: at(12, 8), now: at(12, 9)).only(big.id)
        let asked = try XCTUnwrap(sheet.charges.last { $0.isAsk })
        guard case .ask(let likely) = asked.state else { return XCTFail("No pregunta") }
        XCTAssertEqual(likely.map(\.amount), [140])
        XCTAssertNil(sheet.priceChange(of: asked, in: big))
        XCTAssertNil(sheet.priceChange(of: asked, paidBy: likely[0], in: big))
    }

    /// «Ya no falta ninguno» junto a un cobro que todavía pregunta se contradecía.
    func testNothingIsMissingOnlyOnceEverythingIsAnswered() {
        XCTAssertEqual(SubscriptionWords.nothingToCome(asks: 0), "Este mes ya no falta ninguno.")
        XCTAssertEqual(SubscriptionWords.nothingToCome(asks: 1), "Falta revisar 1.")
        XCTAssertEqual(SubscriptionWords.nothingToCome(asks: 3), "Falta revisar 3.")
    }

    func testAMonthAheadBecomesThisMonthAndNeverGoesPast() {
        XCTAssertEqual(ViewedMonth.offset(2, from: at(11, 30), to: at(12, 1), calendar: calendar), 1)
        XCTAssertEqual(ViewedMonth.offset(1, from: at(10, 30), to: at(12, 1), calendar: calendar), 0)
    }

    // MARK: Las fechas que siguen

    func testTheFollowingChargesAreTheTwoAfterTheOneShown() {
        let calendar = Calendar.current
        func day(_ month: Int, _ day: Int) -> Date { calendar.date(from: DateComponents(year: 2027, month: month, day: day, hour: 12))! }
        let monthly = SubscriptionWords.following(.monthly, anchor: day(1, 31), day: 31, after: day(1, 31))
        XCTAssertTrue(monthly.contains("28") && monthly.contains("31"), "El 31 no se queda en 28: \(monthly)")
        let yearly = SubscriptionWords.following(.months(12), anchor: day(5, 20), day: nil, after: day(5, 20))
        XCTAssertTrue(yearly.contains("2028") && yearly.contains("2029"), "La misma fecha dos veces: \(yearly)")
        XCTAssertTrue(yearly.contains("may\u{00A0}2028") || yearly.contains("May\u{00A0}20"), "Una fecha puede partirse en dos renglones: \(yearly)")
    }
}
