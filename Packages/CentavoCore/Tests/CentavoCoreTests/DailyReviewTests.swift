import Foundation
import Testing
@testable import CentavoCore

@Suite struct DailyReviewTests {
    @Test(arguments: ["$12,50 USD", "USD $12.50", "$12.50USD", "USD$12.50"])
    func explicitDollars(_ text: String) throws {
        let notice = try #require(WalletNotice.parse("Visa\nCafé\n" + text))
        #expect(notice.merchant == "Café")
        let saved = try #require(WalletNotice.transactionFigure(text))
        for amount in [notice.amount, saved.amount] {
            #expect(amount.value == 12.5)
            #expect(CurrencyResolver.isoCode(for: amount.currencyMarker, primary: "MXN") == "USD")
        }
        #expect(CaptureText.amount(in: notice.amountText) == notice.amount)
    }

    @Test func onlyBalance() {
        #expect(WalletNotice.parse("Visa\nSaldo disponible $900.00") == nil)
        #expect(WalletNotice.transactionFigure("Available balance USD 400") == nil)
    }

    @Test func impossibleDay() {
        #expect(SavedDay(text: "2027-02-29") == nil)
        #expect(SavedDay(text: "2028-02-29") != nil)
        #expect(SavedDay(text: "2027-04-31") == nil)
    }

    @Test func invalidBackupVersion() throws {
        var file = BackupPayload(createdAt: .now, writtenBy: "test", expenses: [], settings: [:])
        file.format = 0
        let bytes = try file.encoded()
        #expect(throws: BackupError.damaged) { try BackupPayload.decoded(from: bytes) }
    }
}

extension DailyReviewTests {
    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Mexico_City")!
        return cal
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    @Test func leapYearAndLongAbsence() {
        let leap = date(2024, 2, 29)
        #expect(RecurringSchedule.dates(rule: .months(12), anchor: leap, after: leap,
                                        through: date(2028, 3, 1), calendar: calendar) ==
                [date(2025, 2, 28), date(2026, 2, 28), date(2027, 2, 28), date(2028, 2, 29)])
        let anchor = date(2021, 1, 1)
        let now = date(2027, 1, 1, 8)
        let coming = RecurringSchedule.comingThisMonth(rule: .weeks(2), anchor: anchor, after: anchor,
                                                        now: now, calendar: calendar)
        #expect(coming == [date(2027, 1, 8), date(2027, 1, 22)])
        #expect(coming.first == RecurringSchedule.next(rule: .weeks(2), anchor: anchor, after: anchor,
                                                        now: now, calendar: calendar))
    }

    @Test func lastDayWithFractionsOfASecond() {
        let anchor = date(2027, 1, 17, 23).addingTimeInterval(3599.5)
        let due = date(2027, 1, 31, 23).addingTimeInterval(3599.5)
        let coming = RecurringSchedule.comingThisMonth(rule: .weeks(2), anchor: anchor, after: anchor,
                                                        now: date(2027, 1, 20), calendar: calendar)
        #expect(coming == [due])
    }

    @Test func restoreAfterClockChange() throws {
        let base = date(2027, 1, 1)
        var one = Subscription(name: "Cine", icon: "film", color: 2,
                               terms: .init(from: base, amount: 100, currency: "MXN", first: base))
        one.stamp(since: nil, now: base)
        var later = one
        later.skip(base)
        later.stamp(since: one, now: date(2027, 1, 3))
        let previous = Subscription.encode([later])
        let back = SubscriptionMerge.restoring(Subscription.encode([one]), over: previous, now: date(2027, 1, 2))
        let joined = SubscriptionMerge.merge(back, previous)
        #expect(joined == SubscriptionMerge.merge(previous, back))
        #expect(try #require(Subscription.decode(joined).first).isUnsaid(base))
    }

    @Test func balanceAndARealShop() {
        #expect(WalletNotice.parse("Visa\nNew Balance\n$129")?.amount.value == 129)
        #expect(WalletNotice.parse("Visa\nNew Balance $129")?.amount.value == 129)
        #expect(WalletNotice.parse("Visa\n$120\nSaldo $300") == nil)
        #expect(WalletNotice.needsReview("Visa\n$120\nSaldo $300"))
        #expect(WalletNotice.parse("Visa\nTienda\n-$89 MXN")?.amount.value == -89)
    }
}

extension DailyReviewTests {
    @Test func monthBoundaryAfterTravelWithoutBudget() throws {
        // Build on the writer's local calendar, then read in a zone where the
        // same instant is already in the next month (or still in the last).
        var writer = Calendar(identifier: .gregorian)
        writer.timeZone = .current
        let east = writer.timeZone.secondsFromGMT() < 12 * 3600
        let parts = east ? DateComponents(year: 2026, month: 12, day: 31, hour: 23, minute: 55)
                         : DateComponents(year: 2027, month: 1, day: 1, hour: 0, minute: 5)
        let moment = try #require(writer.date(from: parts))
        var destination = writer
        destination.timeZone = try #require(TimeZone(secondsFromGMT: (east ? 14 : -10) * 3600))
        let widget = WidgetSnapshot(budget: nil, isoCode: "MXN", label: "$", takenAt: moment,
                                    spent: 300, spentToday: 40, slices: [.init(name: "Taxi", amount: 300)],
                                    writtenIn: writer.timeZone)
        let restored = try #require(WidgetSnapshot.decode(widget.encoded()))
        #expect(restored.month(at: moment, calendar: writer).spent == 300)
        let now = moment.addingTimeInterval(60)
        let month = restored.month(at: now, calendar: destination)
        #expect(month.spent == 0)
        #expect(month.spentToday == 0)
        #expect(month.slices.isEmpty)
        #expect(restored.pace(at: now, calendar: destination) == nil)
    }

    @Test func chargeAndBalanceOnDifferentLinesCannotBecomeTheBalance() {
        let text = "Visa\nPago $80 · $90\nSaldo $300"
        #expect(WalletNotice.parse(text) == nil)
        #expect(WalletNotice.needsReview(text))
    }
}

extension DailyReviewTests {
    @Test(arguments: [("-USD $12.50", "USD"), ("-MXN$12,50", "MXN"), ("−$12,50 CAD", "CAD")])
    func refundWithTwoMarkers(_ raw: String, _ currency: String) throws {
        let figure = try #require(WalletNotice.transactionFigure(raw))
        #expect(figure.amount.value == -12.5)
        #expect(CurrencyResolver.isoCode(for: figure.amount.currencyMarker, primary: "EUR") == currency)
        let shop = try #require(WalletNotice.parse("Visa\nCafé " + raw))
        #expect(shop.merchant == "Café")
        #expect(shop.amount.value == -12.5)
        #expect(CurrencyResolver.isoCode(for: shop.amount.currencyMarker, primary: "EUR") == currency)
        #expect(CaptureText.amount(in: shop.amountText) == shop.amount)
    }

    @Test func centsAndSharesSurviveAFile() throws {
        let first = date(2027, 1, 1)
        var row = BackupExpense(amount: 100, date: first, merchant: "Cena")
        row.currencyMarker = "USD"
        row.countedAmount = BackupNumber.text(MoneyMath.cents(Decimal(100) / 3))
        let file = BackupPayload(createdAt: first, writtenBy: "test", expenses: [row, row], settings: [:])
        let read = try BackupPayload.decoded(from: file.encoded())
        #expect(read.expenses == [row, row])
        let rows = try read.expenses.map { item in
            let amount = try #require(item.amountValue)
            let share = try #require(item.countedValue)
            return ExpenseAmount(value: CountedAmount.effective(amount: amount, counted: share),
                                 currencyMarker: item.currencyMarker, date: item.date,
                                 excluded: CountedAmount.excluded(amount: amount, counted: share))
        }
        let usd = MonthSummarizer.summarize(rows, inMonthOf: first, primary: "USD", calendar: calendar)
        #expect(usd.primary.amount == Decimal(6666) / 100)
        #expect(usd.outside == Decimal(13334) / 100)
        #expect(MonthSummarizer.summarize(rows, inMonthOf: first, primary: "MXN", calendar: calendar).primary.amount == 0)
    }
}

extension DailyReviewTests {
    @Test func staleAtMidnightAndNextMonth() {
        let snapshot = WidgetSnapshot(budget: nil, isoCode: "MXN", label: "$", takenAt: date(2026, 12, 30, 23),
                                      spent: 500, spentToday: 300, days: [200, 300], writtenIn: calendar.timeZone)
        let midnight = date(2026, 12, 31, 0)
        #expect(snapshot.daysOld(at: midnight) == nil)
        #expect(snapshot.month(at: midnight, calendar: calendar).spent == 500)
        #expect(snapshot.month(at: midnight, calendar: calendar).spentToday == 0)
        let january = date(2027, 1, 1, 0)
        #expect(snapshot.daysOld(at: january) == 1)
        #expect(snapshot.month(at: january, calendar: calendar).spent == 0)
        #expect(snapshot.month(at: january, calendar: calendar).days == [])
        #expect(snapshot.pace(at: january, calendar: calendar) == nil)
        #expect(snapshot.daysOld(at: date(2027, 1, 2, 0)) == 2)
    }

    @Test func balanceLabelOnItsOwnLine() {
        for label in ["Saldo disponible", "Available balance"] {
            let notice = "Visa\n" + label + "\n$900"
            #expect(WalletNotice.parse(notice) == nil)
            #expect(WalletNotice.transactionFigure(notice) == nil)
            #expect(WalletNotice.needsReview(notice))
        }
    }

    @Test func duplicateMarkersMustNotOverrideAnExplicitCurrency() {
        #expect(WalletNotice.transactionFigure("MX$12.50 USD") == nil)
        #expect(WalletNotice.parse("Visa\nTienda\nUSD $12.50 MXN") == nil)
        #expect(WalletNotice.parse("Visa\nTienda\nUS$12.50 USD")?.merchant == "Tienda")
    }
}
