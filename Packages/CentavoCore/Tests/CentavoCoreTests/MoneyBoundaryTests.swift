import Foundation
import Testing
@testable import CentavoCore

@Suite struct MoneyBoundaryTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    @Test func aRefundFirstCoversWhatWasMissingForFixedCharges() throws {
        // Before today 950 was spent and 100 reserved. Of a refund of 80.75 only 30.75 is free.
        for mode in AllowanceMode.allCases {
            let pace = try #require(BudgetPace(budget: 1000, spent: 869.25, spentToday: -80.75,
                                               reserved: 100, mode: mode, startDay: 30, variableBeforeStart: 950,
                                               on: date(2026, 11, 30), calendar: calendar))
            #expect(pace.free == 30.75)
            #expect(pace.dailyAllowance == 30)
            if mode == .spread {
                #expect(pace.sum.forToday == 0)
                #expect(pace.sum.forToday - pace.sum.heldBack - pace.sum.variableToday == pace.dailyAllowance)
            }
        }
    }

    @Test func paymentAtExclusiveEndIsOutsideTheFetch() throws {
        let start = date(2028, 2, 1), end = date(2028, 3, 1), due = date(2028, 2, 29)
        let window = DateInterval(start: start, end: end)
        var one = Subscription(name: "", icon: "", color: 0, terms: .init(
            from: due, amount: 100, currency: "MXN", first: due, calendar: calendar))
        let payment = SubscriptionPayment(index: 0, date: end, amount: 100, currency: "MXN", merchant: "")
        one.join(payment, to: due, calendar: calendar)
        let charges = SubscriptionCharges.resolve([one], payments: [], covering: window, in: window, now: end, calendar: calendar)
        #expect(try #require(charges.first).isPaid)
        #expect(SubscriptionCharges.pending(charges, in: "MXN") == 0)
        one.deletePayment(payment, of: due, calendar: calendar)
        let deleted = SubscriptionCharges.resolve([one], payments: [], covering: window, in: window, now: end, calendar: calendar)
        #expect(SubscriptionCharges.pending(deleted, in: "MXN") == 100)
        one.putBack(payment, calendar: calendar)
        #expect(SubscriptionCharges.resolve([one], payments: [], covering: window, in: window, now: end, calendar: calendar) == charges)
    }

    @Test func markingAnOldExpenseDoesNotCreateYearsOfPastCharges() {
        let first = date(2020, 1, 6), now = date(2026, 12, 31)
        let last = RecurringSchedule.lastCharge(rule: .weeks(1), anchor: first, through: now, calendar: calendar)
        #expect(last == date(2026, 12, 28))
        #expect(RecurringSchedule.dates(rule: .weeks(1), anchor: first, after: last, through: now, calendar: calendar).isEmpty)
        #expect(RecurringSchedule.upcoming(1, rule: .weeks(1), anchor: first, now: now, calendar: calendar) == [date(2027, 1, 4)])
    }

    @Test func clearingAnAnswerStaysClearedAfterMergingTheOtherPhone() throws {
        let due = date(2028, 2, 29), end = date(2028, 3, 1)
        let window = DateInterval(start: due, end: end)
        var old = Subscription(name: "", icon: "", color: 0, terms: .init(
            from: due, amount: 100, currency: "MXN", first: due, calendar: calendar))
        old.skip(due, calendar: calendar)
        old.stamp(since: nil, now: due)
        var back = old
        back.clearMark(due, calendar: calendar)
        back.stamp(since: old, now: end)
        let merged = SubscriptionMerge.merge(Subscription.encode([old]), Subscription.encode([back]))
        let charges = SubscriptionCharges.resolve(Subscription.decode(merged), payments: [], covering: window,
                                                  in: window, now: end, calendar: calendar)
        #expect(SubscriptionCharges.pending(charges, in: "MXN") == 100)
    }

    @Test func oldWeeklySubscriptionStillShowsRecentPaymentsInLongHistory() {
        let first = date(2020, 1, 6), end = date(2027, 1, 1)
        let one = Subscription(name: "", icon: "", color: 0, terms: .init(
            from: first, amount: 100, currency: "MXN", rule: .weeks(1), first: first, calendar: calendar))
        let all = one.dues(in: DateInterval(start: first, end: end), calendar: calendar)
        let recent = one.dues(in: DateInterval(start: date(2026, 12, 1), end: end), calendar: calendar)
        #expect(all.suffix(4).map(\.date) == recent.map(\.date))
        #expect(Set(all.map(\.date)).count == all.count)
    }
}
