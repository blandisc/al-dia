import Foundation
import Testing
@testable import CentavoCore

@Suite struct PaymentReviewTests {
    let now = Date(timeIntervalSince1970: 1_789_000_000)

    @Test func onlyKnownExpensesCanBeLoggedDirectly() throws {
        for text in ["Tienda 24", "•••• 1234", "BBVA 1234", "$0", "-$12", "MXN 1.2.3", "$120 y $70"] {
            let notice = PendingPayment(kind: .unread, text: text, date: now, amount: "$120")
            #expect(notice.quickAmount(primary: "MXN") == nil)
            let failed = PendingPayment(kind: .unsaved, text: text, date: now, amount: text)
            #expect(failed.quickAmount(primary: "MXN") == nil)
        }
        let taxi = try #require(PendingPayment.unsaved(amount: "$120", merchant: "Taxi", card: "Azul", date: now))
        #expect(taxi.quickAmount(primary: "MXN") == ParsedAmount(value: 120, currencyMarker: "MXN"))
        let cafe = try #require(PendingPayment.unsaved(amount: "USD 6.50", merchant: "Café", card: nil, date: now))
        #expect(cafe.quickAmount(primary: "MXN") == ParsedAmount(value: 6.5, currencyMarker: "USD"))
    }

    @Test func capturedCentsAndOriginalCurrencySurviveThePendingList() throws {
        var payment = try #require(PendingPayment.unsaved(amount: "$19.95", merchant: "Taxi", card: nil, date: now))
        payment.capturedCurrency = "USD"
        payment.capturedValue = 19.95
        let back = try #require(PendingPayments.decode(PendingPayments.encode([payment])).first)
        #expect(back.quickAmount(primary: "MXN") == ParsedAmount(value: 19.95, currencyMarker: "USD"))
        #expect(back.prefill(primary: "MXN").currency == "USD")
        #expect(back.prefill(primary: "MXN").amountText == "19.95")
    }

    @Test func homeUsesThePaymentMonthWithoutDeletingAnything() {
        let bounds = MonthNavigator.bounds(of: now)
        let dates = [bounds.start.addingTimeInterval(-1), bounds.start, bounds.end.addingTimeInterval(-1), bounds.end]
        let list = dates.map { PendingPayment(kind: .unsaved, text: "$5", date: now, amount: "$5", spentOn: $0) }
        let stored = PendingPayments.encode(list)
        let home = PendingPayments.forHome(PendingPayments.decode(stored), now: now)
        #expect(home == list)
        #expect(home.map(\.paymentDate) == dates)
        #expect(PendingPayments.decode(stored) == list)
        #expect(PendingPayments.forHome([], now: now).isEmpty)
    }

    @Test func newYearsEvePaymentStaysOnHomeUntilResolved() throws {
        let calendar = Calendar.current
        let paid = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 23, minute: 50)))
        let morning = try #require(calendar.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 0, minute: 10)))
        let noon = try #require(calendar.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 12)))
        let payment = try #require(PendingPayment.unsaved(amount: "MXN 120", merchant: "Taxi", card: nil, date: paid))
        let stored = PendingPayments.encode([payment])
        for time in [morning, noon] {
            let home = PendingPayments.forHome(PendingPayments.decode(stored), now: time)
            #expect(home == [payment])
            let taxi = try #require(home.first)
            #expect(taxi.prefill(primary: "MXN").date == paid)
            let amount = try #require(taxi.quickAmount(primary: "MXN"))
            let expense = ExpenseAmount(value: amount.value, currencyMarker: amount.currencyMarker, date: taxi.paymentDate)
            #expect(MonthSummarizer.summarize([expense], inMonthOf: paid, primary: "MXN").primary.amount == 120)
            let january = MonthSummarizer.summarize([expense], inMonthOf: time, primary: "MXN")
            #expect(january.primary.amount == 0)
            #expect(BudgetPace(budget: 3100, spent: january.primary.amount, on: time)?.dailyAllowance == 100)

            let logged = PendingPayments.removing(taxi.id, from: home)
            #expect(PendingPayments.forHome(logged, now: time).isEmpty)
            let undone = PendingPayments.adding(taxi, to: logged, now: time)
            #expect(PendingPayments.forHome(undone, now: time) == [payment])
            let discarded = PendingPayments.removing(taxi.id, from: undone)
            #expect(PendingPayments.forHome(discarded, now: noon).isEmpty)
        }
    }

    @Test func homeExpiresNameOnlyNoticesButKeepsCharges() throws {
        let cutoff = now.addingTimeInterval(-30 * 86400)
        let expired = try #require(PendingPayment.unread("Café", date: cutoff.addingTimeInterval(-1)))
        let fresh = try #require(PendingPayment.unread("Taxi", date: cutoff))
        let charge = try #require(PendingPayment.unread("Tienda", always: true, date: expired.date))
        #expect(PendingPayments.forHome([expired, charge, fresh], now: now) == [fresh, charge])
    }

    @Test func atMostTwoAcrossBothSourcesWithoutSkippingAny() {
        for payments in 0...5 {
            let pages = [0, 2, 4].map { PaymentPage(pending: payments, repeated: 5 - payments, offset: $0) }
            #expect(pages.map(\.remaining) == [3, 1, 0])
            #expect(pages.flatMap(\.pending) == Array(0..<payments))
            #expect(pages.flatMap(\.repeated) == Array(0..<(5 - payments)))
            #expect(pages.allSatisfy { $0.pending.count + $0.repeated.count <= 2 })
        }
        #expect(PaymentPage(pending: 1, repeated: 0, offset: 4).start == 0)
        #expect(PaymentPage(pending: 0, repeated: 0, offset: 0).total == 0)
    }

    @Test func csvReviewRequiresEvidenceAndNeverGuessesAMonth() throws {
        let result = try CSVImporter.records(from: """
        Fecha,Comercio,Monto,Moneda,Tarjeta,Categoría
        2026-12-01T13:00:00Z,Taxi,ilegible,MXN,Azul,Transporte
        ?,Fonda,70,MXN,Azul,Comida
        2026-12-01T13:00:00Z,Café,65,MXN,Azul,Café
        """)
        #expect(result.skipped == 2)
        #expect(result.records.map(\.merchant) == ["Café"])
        #expect(result.reviews.map(\.merchant) == ["Taxi"])
        #expect(result.reviews.first?.category == "Transporte")
    }
}
