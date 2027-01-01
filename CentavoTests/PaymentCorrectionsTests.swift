import CentavoCore
import SwiftData
import XCTest
@testable import Centavo

@MainActor
final class PaymentCorrectionsTests: XCTestCase {
    private var context: ModelContext!
    private var defaults: UserDefaults!
    private var changes = PaymentCorrections()
    private let suite = "PaymentCorrectionsTests"
    private let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 12))!
    private let paid = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 23, minute: 50))!
    private let january = Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 0, minute: 10))!
    private let noon = Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 12))!
    private var arrival: Any?

    override func setUp() async throws {
        arrival = UserDefaults.standard.object(forKey: WalletWatch.lastArrivalKey)
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        context = ModelContext(try ModelContainer(for: Expense.self, configurations: config))
    }

    override func tearDown() async throws {
        UserDefaults.standard.set(arrival, forKey: WalletWatch.lastArrivalKey)
        defaults.removePersistentDomain(forName: suite)
    }

    private func rows() throws -> [Expense] {
        try context.fetch(HomeModel.monthRows(of: now))
    }

    private var waiting: [PendingPayment] { UnreadNotice.pending(now: now, defaults: defaults) }

    private func apply(_ action: PaymentCorrections.Action, before: String = "$340") throws {
        try changes.apply(action, before: before, primary: "MXN", in: context, now: now, defaults: defaults)
    }

    private func checkFigures(_ expected: Decimal) throws {
        let expenses = try rows()
        let home = TodayBudget.pace(budget: 470, rows: expenses, originals: [], plans: [], primary: "MXN",
                                    month: now, now: now, mode: .carry, history: "", subscriptions: [])
        let snapshot = TodayBudget.snapshot(budget: 470, rows: expenses, originals: [], plans: [], primary: "MXN",
                                            month: now, now: now, mode: .carry, history: "", subscriptions: [])
        let widget = try XCTUnwrap(WidgetSnapshot.decode(snapshot.encoded()))
        XCTAssertEqual(home?.dailyAllowance, expected)
        XCTAssertEqual(widget.pace(at: now)?.dailyAllowance, expected)
    }

    private func coffees() throws -> PaymentCorrections.Target {
        for seconds in [-60.0, -30.0] {
            _ = try ExpenseRecorder.record(amountText: "MXN 65", merchant: "Café FS1", card: "Azul",
                                           in: context, primary: "MXN", now: now.addingTimeInterval(seconds))
        }
        let marked = try rows().filter { PaymentCorrections.canRemove($0, now: now) }
        XCTAssertEqual(marked.count, 1)
        return PaymentCorrections.Target(try XCTUnwrap(marked.first))
    }

    func testMonthNoteLeavesThePairToThePaymentPanel() throws {
        _ = try coffees()
        XCTAssertTrue(MonthNote.facts(try rows(), now: now, primary: "MXN", budget: nil).isEmpty)
    }

    func testMonthNoteHandlesSimultaneousWalletSourcesInEitherOrder() throws {
        _ = try ExpenseRecorder.record(amountText: "MXN 65", merchant: "Café FS1", card: "Azul",
                                       in: context, primary: "MXN", now: now)
        _ = try ExpenseRecorder.record(amountText: "MXN 65", merchant: "Café FS1", card: "Banco Azul",
                                       rawNotice: "Café FS1 MXN 65", in: context, primary: "MXN", now: now)
        let saved = try rows()
        XCTAssertEqual(saved.count, 2)
        XCTAssertEqual(saved.filter { PaymentCorrections.canRemove($0, now: now) }.count, 1)
        XCTAssertTrue(MonthNote.facts(saved, now: now, primary: "MXN", budget: nil).isEmpty)
        XCTAssertTrue(MonthNote.facts(saved.reversed(), now: now, primary: "MXN", budget: nil).isEmpty)
    }

    func testMonthNoteRemembersKeepAfterReopening() throws {
        let target = try coffees()
        try apply(.keep(target))
        let reopened = ModelContext(context.container)
        let saved = try reopened.fetch(HomeModel.monthRows(of: now))
        XCTAssertEqual(saved.count, 2)
        XCTAssertFalse(saved.contains { PaymentCorrections.canRemove($0, now: now) })
        XCTAssertTrue(MonthNote.facts(saved, now: now, primary: "MXN", budget: nil).isEmpty)
    }

    func testMonthNoteStillReportsAnotherPairAtTheSameShopAndPrice() throws {
        let target = try coffees()
        let later = now.addingTimeInterval(3600)
        for seconds in [0.0, 600.0] {
            _ = try ExpenseRecorder.record(amountText: "MXN 65", merchant: "Café FS1", card: "Azul",
                                           in: context, primary: "MXN", now: later.addingTimeInterval(seconds))
        }
        let end = later.addingTimeInterval(600)
        let saved = try rows()
        // The note key is identical for both pairs. The readable name tells us which one won.
        for expense in saved where expense.date >= later { expense.displayName = "Café de la tarde" }
        XCTAssertEqual(saved.filter { PaymentCorrections.canRemove($0, now: end) }.map(\.persistentModelID), [target.id])
        let facts = MonthNote.facts(saved, now: end, primary: "MXN", budget: nil)
        XCTAssertEqual(facts.map(\.kind), [.doubleCharge])
        XCTAssertTrue(try XCTUnwrap(facts.first).line.contains("Café de la tarde"))
        try apply(.keep(target))
        XCTAssertEqual(MonthNote.facts(try rows(), now: end, primary: "MXN", budget: nil), facts)
    }

    func testMonthNoteDoesNotExtendKeepToAnotherCard() throws {
        let target = try coffees()
        try apply(.keep(target))
        let original = try XCTUnwrap(try rows().last)
        context.delete(original)
        try context.save()
        _ = try ExpenseRecorder.record(amountText: "MXN 65", merchant: "Café FS1", card: "Verde",
                                       in: context, primary: "MXN", now: now.addingTimeInterval(-60))
        let facts = MonthNote.facts(try rows(), now: now, primary: "MXN", budget: nil)
        XCTAssertEqual(facts.map(\.kind), [.doubleCharge])
    }

    func testMonthNoteStillReportsMarkedPaymentOutsideThePanel() throws {
        let target = try coffees()
        let expense = try XCTUnwrap(target.resolve(in: context))
        expense.markUncounted(.reimbursed)
        try context.save()
        XCTAssertFalse(PaymentCorrections.canRemove(expense, now: now))
        let facts = MonthNote.facts(try rows(), now: now, primary: "MXN", budget: nil)
        XCTAssertEqual(facts.map(\.kind), [.doubleCharge])
    }

    func testMonthNoteWithoutPanelStillReportsTheDoubleCharge() throws {
        for seconds in [-600.0, 0.0] {
            _ = try ExpenseRecorder.record(amountText: "MXN 65", merchant: "Café FS1", card: "Azul",
                                           in: context, primary: "MXN", now: now.addingTimeInterval(seconds))
        }
        let saved = try rows()
        XCTAssertFalse(saved.contains { PaymentCorrections.canRemove($0, now: now) })
        let facts = MonthNote.facts(saved, now: now, primary: "MXN", budget: nil)
        XCTAssertEqual(facts.map(\.kind), [.doubleCharge])
    }

    func testMonthNoteFallsThroughToSubscriptionWhenPanelHasThePair() throws {
        _ = try coffees()
        let previous = try XCTUnwrap(Calendar.current.date(byAdding: .month, value: -1, to: now))
        for date in [previous, now] {
            context.insert(Expense(amount: 129, currencyMarker: "MXN", merchant: "Club", date: date))
        }
        try context.save()
        let saved = try context.fetch(HomeModel.recentRows(now: now, isCurrent: true))
        XCTAssertEqual(MonthNote.facts(saved, now: now, primary: "MXN", budget: nil).map(\.kind), [.subscription])
    }

    func testMonthNoteProjectionStillCountsBothPayments() throws {
        let midMonth = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -16, to: now))
        for seconds in [-60.0, -30.0] {
            _ = try ExpenseRecorder.record(amountText: "MXN 65", merchant: "Café FS1", card: "Azul",
                                           in: context, primary: "MXN", now: midMonth.addingTimeInterval(seconds))
        }
        // On December 15, $130 projects to $269. One coffee alone would stay under $200.
        let facts = MonthNote.facts(try rows(), now: midMonth, primary: "MXN", budget: 200)
        XCTAssertEqual(facts.map(\.kind), [.projection])
    }

    func testDecemberPaymentLoggedInJanuaryLeavesTodayUnchangedAndCanBeUndoneAndDiscarded() throws {
        UnreadNotice.noteUnsaved(amount: "MXN 120", merchant: "Taxi", card: "Azul",
                                  walletAmount: ParsedAmount(value: 120, currencyMarker: "MXN"),
                                  now: paid, defaults: defaults)
        let payment = try XCTUnwrap(UnreadNotice.pending(now: january, defaults: defaults).first)
        try changes.apply(.log(payment), before: "$100", primary: "MXN", in: context, now: january, defaults: defaults)
        XCTAssertTrue(UnreadNotice.pending(now: january, defaults: defaults).isEmpty)
        let saved = try context.fetch(FetchDescriptor<Expense>())
        XCTAssertEqual(saved.map(\.date), [paid])
        XCTAssertEqual(saved.map(\.amount), [120])
        XCTAssertTrue(try context.fetch(HomeModel.monthRows(of: january)).isEmpty)
        let pace = TodayBudget.pace(budget: 3100, rows: saved, originals: [], plans: [], primary: "MXN",
                                    month: january, now: january, mode: .carry, history: "", subscriptions: [])
        XCTAssertEqual(pace?.dailyAllowance, 100)

        let undo = try XCTUnwrap(changes.undoID(now: noon))
        try changes.apply(.undo(undo), before: nil, primary: "MXN", in: context, now: noon, defaults: defaults)
        XCTAssertTrue(try context.fetch(FetchDescriptor<Expense>()).isEmpty)
        XCTAssertEqual(UnreadNotice.pending(now: noon, defaults: defaults), [payment])
        UnreadNotice.remove(payment.id, defaults: defaults)
        XCTAssertTrue(UnreadNotice.pending(now: noon, defaults: defaults).isEmpty)
        XCTAssertNil(changes.undoID(now: noon))
    }

    func testReviewingDecemberNoticeInJanuaryCanBeUndoneButDecemberDuplicatesStayOut() throws {
        let duplicate = try coffees()
        try changes.apply(.remove(duplicate), before: nil, primary: "MXN", in: context, now: january, defaults: defaults)
        XCTAssertEqual(try rows().count, 2)
        XCTAssertNil(changes.undoID(now: january))

        UnreadNotice.note("Taxi", always: true, now: paid, defaults: defaults)
        let payment = try XCTUnwrap(UnreadNotice.pending(now: january, defaults: defaults).first)
        let date = try XCTUnwrap(payment.prefill(primary: "MXN").date)
        XCTAssertEqual(date, paid)
        let reviewed = Expense(amount: 120, currencyMarker: "MXN", merchant: "Taxi", date: date)
        context.insert(reviewed)
        try context.save()
        changes.reviewed(payment, expense: reviewed, before: nil, now: january)
        UnreadNotice.remove(payment.id, defaults: defaults)
        XCTAssertEqual(try rows().count, 3)
        let undo = try XCTUnwrap(changes.undoID(now: noon))
        try changes.apply(.undo(undo), before: nil, primary: "MXN", in: context, now: noon, defaults: defaults)
        XCTAssertEqual(try rows().count, 2)
        XCTAssertEqual(UnreadNotice.pending(now: noon, defaults: defaults), [payment])
    }

    func testPreviousMonthDetailUsesPaymentDayInBothLanguages() throws {
        let taxi = try XCTUnwrap(PendingPayment.unsaved(amount: "MXN 120", merchant: "Taxi", card: nil,
                                                        date: january, spentOn: paid))
        let unread = try XCTUnwrap(PendingPayment.unread("Taxi", date: paid))
        for (language, day) in [("es_MX", "31 dic"), ("en_US", "Dec 31")] {
            let locale = Locale(identifier: language)
            XCTAssertTrue(PendingPaymentsPanel.detail(taxi, quick: true, now: noon, locale: locale).hasSuffix(day))
            XCTAssertTrue(PendingPaymentsPanel.detail(unread, now: noon, locale: locale).hasSuffix(day))
            XCTAssertFalse(PendingPaymentsPanel.detail(taxi, quick: true, now: paid, locale: locale).contains(day))
        }
    }

    func testTwoCorrectionsAndBothUndosMatchWidgetsAndLockScreen() throws {
        let repeated = try coffees()
        try checkFigures(340)
        UnreadNotice.noteUnsaved(amount: "$120", merchant: "Taxi", card: "Azul",
                                  walletAmount: ParsedAmount(value: 120, currencyMarker: "MXN"),
                                  now: now, defaults: defaults)
        let payment = try XCTUnwrap(waiting.first)
        try apply(.log(payment))
        try apply(.log(payment))
        XCTAssertTrue(waiting.isEmpty)
        try checkFigures(220)
        try apply(.remove(repeated), before: "$220")
        try apply(.remove(repeated))
        try checkFigures(285)
        XCTAssertEqual(changes.before, "$340")
        let undo = try XCTUnwrap(changes.undoID(now: now))
        try apply(.undo(undo))
        try apply(.undo(undo))
        try checkFigures(220)
        XCTAssertTrue(try rows().contains { $0.backedUp == repeated.row })
        try apply(.undo(XCTUnwrap(changes.undoID(now: now))))
        try checkFigures(340)
        XCTAssertEqual(waiting, [payment])
        XCTAssertNil(changes.before)
    }

    func testTwoRealCoffeesStayAndAreNotAskedAboutAgain() throws {
        let target = try coffees()
        try apply(.keep(target))
        try apply(.remove(target))
        let reopened = ModelContext(context.container)
        let saved = try reopened.fetch(FetchDescriptor<Expense>())
        XCTAssertEqual(saved.count, 2)
        XCTAssertTrue(saved.allSatisfy { $0.maybeRepeated != true })
        XCTAssertNil(changes.undoID(now: now))
    }

    func testStaleControlsCannotRemoveAnEditedExpenseOrGuessAnAmount() throws {
        let target = try coffees()
        let row = try XCTUnwrap(target.resolve(in: context))
        row.amount = 77
        try context.save()
        try apply(.remove(target))
        XCTAssertEqual(try rows().count, 2)
        XCTAssertFalse(PaymentCorrections.canRemove(row, now: MonthNavigator.month(offsetBy: 1, from: now)))
        row.markUncounted(.reimbursed)
        XCTAssertFalse(PaymentCorrections.canRemove(row, now: now))
        UnreadNotice.note("Tienda 24", always: true, now: now, defaults: defaults)
        try apply(.log(XCTUnwrap(waiting.first)))
        XCTAssertEqual(waiting.count, 1)
        XCTAssertEqual(try rows().count, 2)
    }

    func testWalletKeepsItsEvidenceCurrencyDateAndRememberedCategory() throws {
        let then = now.addingTimeInterval(-600)
        context.insert(Expense(amount: 13, merchant: "Tienda FS1", date: then, category: "Recados"))
        try context.save()
        UnreadNotice.noteUnsaved(amount: "USD 6.50", merchant: "Tienda FS1", card: "Azul",
                                  walletAmount: ParsedAmount(value: 6.5, currencyMarker: "USD"),
                                  rawNotice: "Azul\nTienda FS1\nUSD 6.50", now: now, defaults: defaults)
        try apply(.log(XCTUnwrap(waiting.first)))
        let added = try XCTUnwrap(rows().first)
        XCTAssertEqual(added.category, "Recados")
        XCTAssertEqual(added.currencyMarker, "USD")
        XCTAssertEqual(added.amount, 6.5)
        XCTAssertEqual(added.card, "Azul")
        XCTAssertEqual(added.date, now)
        XCTAssertEqual(added.rawNotice, "Azul\nTienda FS1\nUSD 6.50")
    }

    func testReviewKeepsTheOriginalNoticeForUndoAndDoesNotTouchOtherArrivals() throws {
        UnreadNotice.note("Tienda 24", always: true, now: now, defaults: defaults)
        let pending = try XCTUnwrap(waiting.first)
        let reviewed = Expense(amount: 35, currencyMarker: "MXN", merchant: "Tienda 24", date: now)
        context.insert(reviewed)
        try context.save()
        changes.reviewed(pending, expense: reviewed, before: "$470", now: now)
        UnreadNotice.remove(pending.id, defaults: defaults)
        UnreadNotice.note("Zapatería", now: now, defaults: defaults)
        try apply(.undo(XCTUnwrap(changes.undoID(now: now))))
        XCTAssertTrue(try rows().isEmpty)
        XCTAssertEqual(waiting.count, 2)
        XCTAssertTrue(waiting.contains(pending))
    }

    func testManualPaymentKeepsItsCategoryAndDayWithoutBecomingAWalletCapture() throws {
        let date = now.addingTimeInterval(-86400)
        UnreadNotice.noteUnsaved(amount: "USD 19.95", merchant: "Taxi", card: "Efectivo", spentOn: date,
                                  category: "Transporte", now: now, defaults: defaults)
        try apply(.log(XCTUnwrap(waiting.first)))
        let added = try XCTUnwrap(rows().first)
        XCTAssertEqual(added.currencyMarker, "USD")
        XCTAssertEqual(added.amount, 19.95)
        XCTAssertEqual(added.date, date)
        XCTAssertEqual(added.category, "Transporte")
        XCTAssertFalse(added.cameFromWallet)
        XCTAssertNil(changes.undoID(now: MonthNavigator.month(offsetBy: 1, from: now)))
    }

    func testTwoEqualRowsOfAFailedImportAreTwoNoticesEvenAfterRetry() throws {
        let row = Expense(amount: 30, currencyMarker: "MXN", merchant: "Café", date: now)
        for _ in 0..<2 {
            UnreadNotice.imported(reviews: [], failed: [row.backedUp, row.backedUp], saved: [], defaults: defaults, now: now)
        }
        let both = waiting
        XCTAssertEqual(both.count, 2)
        for payment in both { try apply(.log(payment)) }
        XCTAssertEqual(try rows().count, 2)
        XCTAssertTrue(waiting.isEmpty)
    }

    func testFailedAndUnreadCSVRowsSurviveRetriesButNotASuccessfulImport() throws {
        let csv = "Fecha,Comercio,Monto,Moneda,Tarjeta,Categoría,Cuenta\n2026-12-12T12:00:00Z,Taxi,?,MXN,Azul,Transporte,Sí"
        for _ in 0..<2 {
            _ = try ExpenseImporter.importCSV(csv, into: context, pendingIn: defaults)
        }
        XCTAssertEqual(waiting.count, 1)
        XCTAssertNil(waiting.first?.quickAmount(primary: "MXN"))
        XCTAssertEqual(waiting.first?.prefill(primary: "MXN").category, "Transporte")
        let fixed = csv.replacingOccurrences(of: "?,", with: "120,")
        _ = try ExpenseImporter.importCSV(fixed, into: context, pendingIn: defaults)
        XCTAssertTrue(waiting.isEmpty)
        let half = Expense(amount: 120, currencyMarker: "MXN", merchant: "Cena", card: "Verde", date: now, category: "Comida")
        half.countedAmount = 60
        for _ in 0..<2 {
            UnreadNotice.imported(reviews: [], failed: [half.backedUp], saved: [], defaults: defaults, now: now)
        }
        XCTAssertEqual(waiting.count, 1)
        try apply(.log(XCTUnwrap(waiting.first)))
        XCTAssertTrue(waiting.isEmpty)
        XCTAssertEqual(try rows().first?.backedUp, half.backedUp)
    }

    func testLateAutomaticPlaceDoesNotBreakReviewUndo() throws {
        UnreadNotice.note("Taxi", always: true, now: now, defaults: defaults)
        let payment = try XCTUnwrap(waiting.first)
        let reviewed = Expense(amount: 35, currencyMarker: "MXN", merchant: "Taxi", date: now)
        context.insert(reviewed)
        try context.save()
        changes.reviewed(payment, expense: reviewed, before: nil, now: now)
        UnreadNotice.remove(payment.id, defaults: defaults)
        // addPlace finishes after the editor calls onSave.
        reviewed.latitude = 20
        reviewed.longitude = -100
        try context.save()
        try apply(.undo(XCTUnwrap(changes.undoID(now: now))))
        XCTAssertTrue(try rows().isEmpty)
        XCTAssertEqual(waiting, [payment])
    }

    func testUndoProtectsAnEditEvenWhenPlaceAlsoArrived() throws {
        UnreadNotice.noteUnsaved(amount: "USD 35", merchant: "Taxi", card: nil, now: now, defaults: defaults)
        try apply(.log(XCTUnwrap(waiting.first)))
        let saved = try XCTUnwrap(rows().first)
        saved.latitude = 20
        saved.longitude = -100
        saved.amount = 42
        try context.save()
        try apply(.undo(XCTUnwrap(changes.undoID(now: now))))
        XCTAssertEqual(try rows().map(\.amount), [42])
        XCTAssertTrue(waiting.isEmpty)
    }

    func testCSVSuccessInPesosDoesNotConsumeDollarReview() throws {
        let csv = "Fecha,Comercio,Monto,Moneda,Tarjeta\n2026-12-12T12:00:00Z,Taxi,?,USD,Azul"
        _ = try ExpenseImporter.importCSV(csv, into: context, pendingIn: defaults)
        let dollar = try XCTUnwrap(waiting.first)
        let other = csv.replacingOccurrences(of: "?,USD", with: "120,MXN")
        _ = try ExpenseImporter.importCSV(other, into: context, pendingIn: defaults)
        XCTAssertEqual(waiting, [dollar])
        _ = try ExpenseImporter.importCSV(csv.replacingOccurrences(of: "?", with: "5"), into: context, pendingIn: defaults)
        XCTAssertTrue(waiting.isEmpty)
    }

    func testRetryWithChangedCategoryDoesNotOfferToLogTheSameCSVRowAgain() throws {
        let csv = "Fecha,Comercio,Monto,Moneda,Categoría\n2026-12-12T12:00:00Z,Taxi,120,MXN,Transporte"
        let date = try XCTUnwrap(CSVImporter.records(from: csv).records.first?.date)
        let failed = Expense(amount: 120, currencyMarker: "MXN", merchant: "Taxi", date: date, category: "Viajes")
        UnreadNotice.imported(reviews: [], failed: [failed.backedUp], saved: [], defaults: defaults, now: now)
        let stale = try XCTUnwrap(waiting.first)
        _ = try ExpenseImporter.importCSV(csv, into: context, pendingIn: defaults)
        try apply(.log(stale))
        XCTAssertTrue(waiting.isEmpty)
        XCTAssertEqual(try rows().map(\.amount), [120])
    }

    // Snapshot preferences at SwiftData's commit, before the caller can finish the other write.
    private func interrupted(_ action: () throws -> Void) throws {
        var committed = false
        var list: String?
        var data: Data?
        let observer = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: context, queue: nil) { _ in
            MainActor.assumeIsolated {
                committed = true
                list = UserDefaults.standard.string(forKey: UnreadNotice.listKey)
                data = SubscriptionBook.defaults.data(forKey: PairedSave.journalKey)
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        try action()
        XCTAssertTrue(committed)
        UserDefaults.standard.set(list, forKey: UnreadNotice.listKey)
        SubscriptionBook.defaults.set(data, forKey: PairedSave.journalKey)
        UnreadNotice.note("Otro", always: true, now: now)
        for _ in 0..<2 { PairedSave.recover(in: ModelContext(context.container)) }
    }

    func testInterruptedLogAndUndoReconcileOnlyTheirOwnNotice() throws {
        let store = UserDefaults.standard
        let original = store.object(forKey: UnreadNotice.listKey)
        let journal = SubscriptionBook.defaults.data(forKey: PairedSave.journalKey)
        defer {
            store.set(original, forKey: UnreadNotice.listKey)
            SubscriptionBook.defaults.set(journal, forKey: PairedSave.journalKey)
        }
        UnreadNotice.clear()
        SubscriptionBook.defaults.removeObject(forKey: PairedSave.journalKey)
        UnreadNotice.noteUnsaved(amount: "USD 19.95", merchant: "Taxi", card: "Azul",
                                 walletAmount: ParsedAmount(value: 19.95, currencyMarker: "USD"), now: now)
        let payment = try XCTUnwrap(UnreadNotice.pending(now: now).first)
        try interrupted {
            try changes.apply(.log(payment), before: nil, primary: "MXN", in: context, now: now)
        }
        XCTAssertEqual(try rows().map(\.amount), [19.95])
        XCTAssertEqual(UnreadNotice.pending(now: now).map(\.text), ["Otro"])
        UnreadNotice.remove(payment.id)
        try interrupted {
            try changes.apply(.undo(XCTUnwrap(changes.undoID(now: now))), before: nil, primary: "MXN", in: context, now: now)
        }
        XCTAssertTrue(try rows().isEmpty)
        let after = UnreadNotice.pending(now: now)
        XCTAssertEqual(after.filter { $0.id == payment.id }, [payment])
        XCTAssertEqual(after.filter { $0.text == "Otro" }.count, 2)
    }

    func testReviewSheetDistinguishesFullPartialAndExcludedCSVExpenses() throws {
        let row = Expense(amount: 120, currencyMarker: "USD", merchant: "Taxi", date: now)
        let full = row.backedUp
        row.countedAmount = 60
        let half = row.backedUp
        row.markUncounted(.betweenAccounts)
        UnreadNotice.imported(reviews: [], failed: [full, half, row.backedUp], saved: [], defaults: defaults, now: now)
        let sheets = waiting.map { $0.prefill(primary: "MXN") }
        XCTAssertEqual(sheets.count, 3)
        XCTAssertNotEqual(sheets[0], sheets[1])
        XCTAssertNotEqual(sheets[0], sheets[2])
        XCTAssertNotEqual(sheets[1], sheets[2])
        XCTAssertEqual(sheets.map(\.countedAmount), [nil, 60, 0])
        XCTAssertEqual(sheets[2].uncountedReason, UncountedReason.betweenAccounts.rawValue)
    }

    func testCorrectedCSVThatFailsToSaveDoesNotKeepBothWaysToLogIt() throws {
        let csv = "Fecha,Comercio,Monto,Moneda\n2026-12-12T12:00:00Z,Taxi,?,USD"
        _ = try ExpenseImporter.importCSV(csv, into: context, pendingIn: defaults)
        let date = try XCTUnwrap(waiting.first?.paymentDate)
        let row = Expense(amount: 120, currencyMarker: "USD", merchant: "Taxi", date: date)
        UnreadNotice.imported(reviews: [], failed: [row.backedUp], saved: [], defaults: defaults, now: now)
        XCTAssertEqual(waiting.count, 1)
        XCTAssertEqual(waiting.first?.imported, row.backedUp)
    }

    func testRetryOfTwoReviewsKeepsTheUnchangedOneByID() throws {
        let csv = "Fecha,Comercio,Monto,Moneda\n2026-12-12T12:00:00Z,Taxi,?,USD\n2026-12-12T12:00:00Z,Taxi,XX,USD"
        _ = try ExpenseImporter.importCSV(csv, into: context, pendingIn: defaults)
        let unchanged = try XCTUnwrap(waiting.first { $0.text.contains("?") })
        _ = try ExpenseImporter.importCSV(csv.replacingOccurrences(of: "XX", with: "10"), into: context, pendingIn: defaults)
        XCTAssertEqual(waiting, [unchanged])
    }

    func testLateRetryOfEarlierWalletPaymentLeavesOnlyOneQuestion() throws {
        let earlier = now.addingTimeInterval(-30)
        UnreadNotice.noteUnsaved(amount: "MXN 65", merchant: "Café FS1", card: "Azul",
                                 walletAmount: ParsedAmount(value: 65, currencyMarker: "MXN"),
                                 now: earlier, defaults: defaults)
        let shown = try XCTUnwrap(waiting.first)
        _ = try ExpenseRecorder.record(amountText: "MXN 65", merchant: "Café FS1", card: "Azul",
                                       in: context, primary: "MXN", now: now)
        try apply(.log(shown))
        let marked = try XCTUnwrap(rows().first { PaymentCorrections.canRemove($0, now: now) })
        XCTAssertEqual(marked.date, earlier)
        XCTAssertTrue(MonthNote.facts(try rows(), now: now, primary: "MXN", budget: nil).isEmpty)
        try apply(.keep(.init(marked)))
        XCTAssertTrue(MonthNote.facts(try rows(), now: now, primary: "MXN", budget: nil).isEmpty)
        try checkFigures(340)
    }

    func testKeepFromLedgerAlsoSurvivesReopening() throws {
        let target = try coffees()
        let expense = try XCTUnwrap(target.resolve(in: context))
        expense.markNotRepeated()
        try context.save()
        let reopened = ModelContext(context.container)
        let saved = try reopened.fetch(HomeModel.monthRows(of: now))
        XCTAssertEqual(saved.count, 2)
        XCTAssertTrue(MonthNote.facts(saved, now: now, primary: "MXN", budget: nil).isEmpty)
    }

    func testInterruptedCSVRetryDoesNotOfferSavedRowsOrLoseNewReviews() throws {
        let store = UserDefaults.standard
        let original = store.object(forKey: UnreadNotice.listKey)
        let journal = SubscriptionBook.defaults.data(forKey: PairedSave.journalKey)
        defer {
            store.set(original, forKey: UnreadNotice.listKey)
            SubscriptionBook.defaults.set(journal, forKey: PairedSave.journalKey)
        }
        UnreadNotice.clear()
        SubscriptionBook.defaults.removeObject(forKey: PairedSave.journalKey)
        let csv = "Fecha,Comercio,Monto,Moneda\n2026-12-12T12:00:00Z,Taxi,?,USD"
        _ = try ExpenseImporter.importCSV(csv, into: context, pendingIn: store)
        let fixed = csv.replacingOccurrences(of: "?", with: "25") + "\n2026-12-13T12:00:00Z,Café,?,MXN"
        try interrupted {
            _ = try ExpenseImporter.importCSV(fixed, into: context, pendingIn: store)
        }
        XCTAssertEqual(try rows().map(\.amount), [25])
        let pending = UnreadNotice.pending(now: now)
        XCTAssertEqual(pending.filter { $0.importReview == true }.map(\.merchant), ["Café"])
        XCTAssertEqual(pending.filter { $0.text == "Otro" }.count, 1)
    }

    func testUndoUsesTheCorrectionClockForNameOnlyNotices() throws {
        let old = Calendar.current.date(byAdding: .year, value: -1, to: now)!
        UnreadNotice.note("Tienda", now: old, defaults: defaults)
        let payment = try XCTUnwrap(UnreadNotice.pending(now: old, defaults: defaults).first)
        let expense = Expense(amount: 35, merchant: "Tienda", date: old)
        context.insert(expense)
        try context.save()
        changes.reviewed(payment, expense: expense, before: nil, now: old)
        UnreadNotice.remove(payment.id, defaults: defaults)
        try changes.apply(.undo(XCTUnwrap(changes.undoID(now: old))), before: nil,
                          primary: "MXN", in: context, now: old, defaults: defaults)
        XCTAssertEqual(UnreadNotice.pending(now: old, defaults: defaults), [payment])
    }

    func testPendingWalletDollarWaitsForFirstChoiceAndThenKeepsItsCurrency() throws {
        let store = UserDefaults.standard
        let before = store.object(forKey: CurrencyPreference.key)
        defer { store.set(before, forKey: CurrencyPreference.key) }
        store.set("", forKey: CurrencyPreference.key)
        let figure = ParsedAmount(value: 19.95, currencyMarker: "$")
        UnreadNotice.noteUnsaved(amount: "$19.95", merchant: "Taxi", card: nil, walletAmount: figure,
                                 now: now, defaults: defaults)
        let unpinned = try XCTUnwrap(waiting.first)
        store.set("USD", forKey: CurrencyPreference.key)
        XCTAssertEqual(unpinned.prefill(primary: "USD").currency, "USD")
        try changes.apply(.log(unpinned), before: nil, primary: "USD", in: context, now: now, defaults: defaults)
        UnreadNotice.noteUnsaved(amount: "$19.95", merchant: "Café", card: nil, walletAmount: figure,
                                 now: now, defaults: defaults)
        store.set("MXN", forKey: CurrencyPreference.key)
        try apply(.log(XCTUnwrap(waiting.first)))
        XCTAssertEqual(try rows().map(\.currencyMarker), ["USD", "USD"])
        try checkFigures(470)
    }

    func testFailedCSVDollarKeepsTheCurrencyChosenAtImport() throws {
        let store = UserDefaults.standard
        let before = store.object(forKey: CurrencyPreference.key)
        defer { store.set(before, forKey: CurrencyPreference.key) }
        store.set("USD", forKey: CurrencyPreference.key)
        let row = Expense(amount: 120, currencyMarker: "$", merchant: "Taxi", date: now)
        UnreadNotice.imported(reviews: [], failed: [row.backedUp], saved: [], defaults: defaults, now: now)
        store.set("MXN", forKey: CurrencyPreference.key)
        let payment = try XCTUnwrap(waiting.first)
        XCTAssertEqual(payment.quickAmount(primary: "MXN")?.currencyMarker, "USD")
        XCTAssertEqual(payment.prefill(primary: "MXN").currency, "USD")
        try apply(.log(payment))
        XCTAssertEqual(try rows().first?.currencyMarker, "USD")
        try checkFigures(470)
    }

    func testJournalBeforeCommitDoesNotConsumeAnIdenticalSecondPayment() throws {
        let row = Expense(amount: 120, currencyMarker: "MXN", merchant: "Taxi", date: now)
        context.insert(row)
        try context.save()
        UnreadNotice.imported(reviews: [], failed: [row.backedUp], saved: [], defaults: defaults, now: now)
        let payment = try XCTUnwrap(waiting.first)
        let second = try Expense(backup: row.backedUp)
        context.insert(second)
        _ = try PairedSave.prepare(context, after: second, notice: .consume(payment.id)) {}
        context.rollback()
        PairedSave.recover(in: ModelContext(context.container), noticeDefaults: defaults)
        XCTAssertEqual(waiting, [payment])
        XCTAssertEqual(try rows().count, 1)
        XCTAssertFalse(PairedSave.isPending)
    }

    func testWalletSettledTheOpenReviewBeforeTheEditorSaved() throws {
        UnreadNotice.note("Taxi", always: true, now: now, defaults: defaults)
        let opened = try XCTUnwrap(waiting.first)
        _ = try ExpenseRecorder.record(amountText: "MXN 120", merchant: "Taxi", card: "Azul",
                                       in: context, primary: "MXN", now: now)
        UnreadNotice.settle(savedIn: ["Taxi"], now: now, defaults: defaults)
        XCTAssertTrue(waiting.isEmpty)
        UnreadNotice.note("Otro", always: true, now: now, defaults: defaults)
        let fromSheet = Expense(amount: 120, currencyMarker: "MXN", merchant: "Taxi", date: now)
        context.insert(fromSheet)
        XCTAssertThrowsError(try PairedSave.save(context, after: fromSheet, notice: .consume(opened.id),
                                                 noticeDefaults: defaults) {})
        context.rollback()
        XCTAssertEqual(try rows().map(\.amount), [120])
        XCTAssertEqual(waiting.map(\.text), ["Otro"])
        try checkFigures(350)
    }

    func testWalletDollarLoggedBeforeFirstChoiceCanStillBePinned() throws {
        let store = UserDefaults.standard
        let before = store.object(forKey: CurrencyPreference.key)
        defer { store.set(before, forKey: CurrencyPreference.key) }
        store.set("", forKey: CurrencyPreference.key)
        UnreadNotice.noteUnsaved(amount: "$19.95", merchant: "Taxi", card: nil,
                                 walletAmount: ParsedAmount(value: 19.95, currencyMarker: "$"), now: now, defaults: defaults)
        try apply(.log(XCTUnwrap(waiting.first)))
        XCTAssertEqual(try ExpenseRecorder.pinBareDollars(in: context, primary: "USD"), 1)
        XCTAssertEqual(try rows().first?.currencyMarker, "USD")
    }

    func testQuickLogDoesNotRequestALocationSoNewCoordinatesAreAnEdit() throws {
        UnreadNotice.noteUnsaved(amount: "MXN 35", merchant: "Taxi", card: nil, now: now, defaults: defaults)
        try apply(.log(XCTUnwrap(waiting.first)))
        let saved = try XCTUnwrap(rows().first)
        saved.latitude = 20
        saved.longitude = -100
        try context.save()
        try apply(.undo(XCTUnwrap(changes.undoID(now: now))))
        XCTAssertEqual(try rows().map(\.amount), [35])
        XCTAssertTrue(waiting.isEmpty)
    }
}
