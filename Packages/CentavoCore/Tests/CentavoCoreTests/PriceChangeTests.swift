import Foundation
import Testing
@testable import CentavoCore

/// A payment that came for another amount (FS-5A, 2026-12-31): it is said and asked, and the price never changes by itself.
@Suite struct PriceChangeTests {
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Mexico_City")!
        return calendar
    }()

    private func at(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
        Self.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func cinema(_ amount: Decimal = 199, currency: String = "MXN", estimated: Bool = false, rule: RepeatRule = .monthly,
                        first: Date? = nil) -> Subscription {
        let first = first ?? at(2026, 9, 20)
        return Subscription(name: "Cine Luna", icon: "film", color: 1,
                            terms: .init(from: first, amount: amount, currency: currency, estimated: estimated, rule: rule, first: first, calendar: Self.calendar))
    }

    private func pay(_ index: Int, _ date: Date, _ amount: Decimal, currency: String = "MXN", _ merchant: String = "CINE LUNA") -> SubscriptionPayment {
        SubscriptionPayment(index: index, date: date, amount: amount, currency: currency, merchant: merchant)
    }

    private var usual: [SubscriptionPayment] { [pay(0, at(2026, 9, 20), 199), pay(1, at(2026, 10, 20), 199)] }
    private var risen: SubscriptionPayment { pay(2, at(2026, 11, 20, hour: 9), 229) }

    private func charges(_ one: Subscription, _ payments: [SubscriptionPayment], now: Date? = nil) -> [SubscriptionCharge] {
        SubscriptionCharges.resolve([one], payments: payments, covering: DateInterval(start: at(2025, 1, 1), end: at(2028, 12, 31)),
                                    in: DateInterval(start: at(2026, 9, 1), end: at(2027, 12, 31)), now: now ?? at(2026, 11, 20, hour: 18), calendar: Self.calendar)
    }

    private func change(_ one: Subscription, _ payments: [SubscriptionPayment], due: Date? = nil, now: Date? = nil) -> PriceChange? {
        let all = charges(one, payments, now: now), due = due ?? at(2026, 11, 20)
        return all.first { $0.due == due }.flatMap { SubscriptionCharges.priceChange(of: $0, in: one, among: all, calendar: Self.calendar) }
    }

    // MARK: What is asked

    @Test func aRiseSaysHowMuchAndChangesNothing() throws {
        let one = cinema(), found = try #require(change(one, usual + [risen]))
        #expect(found.isRise && found.difference == 30 && found.expected == 199 && found.paid == 229)
        #expect(charges(one, usual + [risen]).first { $0.due == at(2026, 12, 20) }?.amount == 199)
    }

    @Test func aFallIsSaidToo() throws {
        let found = try #require(change(cinema(), usual + [pay(2, at(2026, 11, 20), 169.50)]))
        #expect(!found.isRise && found.difference == Decimal(string: "29.5"))
    }

    @Test func itsEarlyPaymentIsSaidBeforeItsDay() {
        #expect(change(cinema(), usual + [pay(2, at(2026, 11, 18), 229)], now: at(2026, 11, 18, hour: 20))?.difference == 30)
    }

    /// No exchange rates: 12 dollars are not «$187 less».
    @Test func inAnotherCurrencyThereIsNoDifferenceToSay() {
        #expect(change(cinema(), usual + [pay(2, at(2026, 11, 20), 12, currency: "USD")]) == nil)
        let dollars = cinema(12, currency: "USD")
        #expect(change(dollars, [pay(0, at(2026, 9, 20), 12, currency: "USD"), pay(1, at(2026, 10, 20), 12, currency: "USD"),
                                 pay(2, at(2026, 11, 20), 15, currency: "USD")])?.difference == 3)
    }

    @Test func withTwoPaymentsItIsOnlySaidOfTheOnePicked() throws {
        let one = cinema(), late = pay(3, at(2026, 11, 22), 249), payments = usual + [risen, late]
        #expect(change(one, payments) == nil)
        let all = charges(one, payments), asked = try #require(all.first { $0.due == at(2026, 11, 20) })
        #expect(asked.state == .ask([risen, late]))
        #expect(SubscriptionCharges.priceChange(of: asked, paidBy: late, in: one, among: all, calendar: Self.calendar)?.difference == 50)
    }

    @Test func theSameAmountAnEstimateAndACancelledOneHaveNoPriceToAskAbout() {
        #expect(change(cinema(), usual + [pay(2, at(2026, 11, 22), 199)]) == nil)
        #expect(change(cinema(estimated: true), usual + [pay(2, at(2026, 11, 22), 229)]) == nil)
        var over = cinema()
        over.cancel(now: at(2026, 11, 21), calendar: Self.calendar)
        #expect(change(over, usual + [risen], now: at(2026, 11, 25)) == nil)
    }

    /// The person already said another price after that charge: that is the last word.
    @Test func withThePriceChangedSinceItIsNotAskedAgain() {
        var one = cinema(), new = one.current
        new.amount = "229"
        one.change(to: new, lastPaid: at(2026, 10, 20), now: at(2026, 11, 25), calendar: Self.calendar)
        #expect(charges(one, usual + [risen], now: at(2026, 11, 25)).first { $0.due == at(2026, 11, 20) }?.isAsk == true)
        #expect(change(one, usual + [risen], now: at(2026, 11, 25)) == nil)
    }

    /// An old one left unanswered: what it costs is said by the one paid after it.
    @Test func withALaterChargePaidItIsNotSaid() {
        let payments = usual + [risen, pay(3, at(2026, 12, 20), 199)]
        #expect(change(cinema(), payments, now: at(2026, 12, 21)) == nil)
    }

    // MARK: Only when it really looks like that charge (2026-12-31)

    /// Everything the app asks about, with several charges at once.
    private func all(_ list: [Subscription], _ payments: [SubscriptionPayment], now: Date) -> [SubscriptionCharge] {
        SubscriptionCharges.resolve(list, payments: payments, covering: DateInterval(start: at(2025, 1, 1), end: at(2028, 12, 31)),
                                    in: DateInterval(start: at(2026, 11, 1), end: at(2026, 12, 31)), now: now, calendar: Self.calendar)
    }

    private func said(_ one: Subscription, in charges: [SubscriptionCharge]) -> [PriceChange] {
        charges.filter { $0.subscription == one.id }.compactMap { SubscriptionCharges.priceChange(of: $0, in: one, among: charges, calendar: Self.calendar) }
    }

    /// $99 on the 20th, and a purchase of $1,250 at that same shop on the 12th: it said «Subió, $1,151 más».
    @Test func aPurchaseAtTheSameShopIsNotARise() {
        let one = cinema(99, first: at(2026, 11, 20)), bought = pay(0, at(2026, 11, 12), 1_250)
        for now in [at(2026, 11, 13), at(2026, 11, 21)] {
            let charges = all([one], [bought], now: now)
            #expect(charges.first?.state == .ask([bought]), "It is still asked about")
            #expect(said(one, in: charges).isEmpty)
        }
    }

    /// Two charges of one shop, $17 on the 5th and $129 on the 8th. The first came a day late: the second said «Bajó, $112 menos».
    @Test func theLatePaymentOfAnotherChargeIsNotAFall() {
        let small = cinema(17, first: at(2026, 11, 5)), big = cinema(129, first: at(2026, 11, 8)), late = pay(0, at(2026, 11, 6), 17)
        for now in [at(2026, 11, 6, hour: 20), at(2026, 11, 9)] {
            let charges = all([small, big], [late], now: now)
            #expect(said(small, in: charges).isEmpty && said(big, in: charges).isEmpty)
        }
    }

    /// The same with alike prices: what one of them costs is not a rise of the other. Its real one still is.
    @Test func whatAnotherChargeOfTheShopCostsIsNotARise() {
        let one = cinema(129, first: at(2026, 11, 8)), other = cinema(149, first: at(2026, 11, 9))
        let charges = all([one, other], [pay(0, at(2026, 11, 10), 149)], now: at(2026, 11, 11))
        #expect(said(one, in: charges).isEmpty && said(other, in: charges).isEmpty)
        let risen = all([one, cinema(17, first: at(2026, 11, 7))], [pay(0, at(2026, 11, 8), 139)], now: at(2026, 11, 11))
        #expect(said(one, in: risen).map(\.difference) == [10])
    }

    @Test func itIsOnlySaidNearItsDay() {
        for (day, isSaid) in [(16, false), (17, true), (23, true), (24, false)] {
            #expect((change(cinema(), usual + [pay(2, at(2026, 11, day), 229)], now: at(2026, 11, 26)) != nil) == isSaid, "\(day)")
        }
    }

    /// Prices that do rise so ($99 to $149), said; another purchase and another charge of the shop, only asked about.
    @Test func aRiseOfHalfAndABitIsSaidAndAnotherPurchaseIsNot() {
        for (before, paid, isSaid) in [(99, 149, true), (199, 299, true), (139, 219, true), (99, 1_250, false), (129, 17, false)] as [(Decimal, Decimal, Bool)] {
            let one = cinema(before, first: at(2026, 11, 20)), payment = pay(0, at(2026, 11, 20), paid), charges = all([one], [payment], now: at(2026, 11, 21))
            #expect(charges.first?.state == .ask([payment]), "\(before) \(paid)")
            #expect(said(one, in: charges).map(\.difference) == (isSaid ? [paid - before] : []), "\(before) \(paid)")
        }
    }

    /// Up or down by more than 60 % of what it costs, it looks like something else.
    @Test func itIsOnlySaidForADifferenceThatAPriceMayHave() {
        for (amount, isSaid) in [("318.40", true), ("318.41", false), ("79.60", true), ("79.59", false)] {
            #expect((change(cinema(), usual + [pay(2, at(2026, 11, 20), Decimal(string: amount)!)]) != nil) == isSaid, "\(amount)")
        }
    }

    /// A cent is not a rise. From one of each hundred on, it is.
    @Test func aDifferenceNobodyWouldNoticeIsNotSaid() {
        for (amount, isSaid) in [("199.01", false), ("198.99", false), ("200", false), ("200.99", true), ("197.01", true)] {
            #expect((change(cinema(), usual + [pay(2, at(2026, 11, 20), Decimal(string: amount)!)]) != nil) == isSaid, "\(amount)")
        }
        #expect(charges(cinema(), usual + [pay(2, at(2026, 11, 20), Decimal(string: "199.01")!)]).first { $0.due == at(2026, 11, 20) }?.isAsk == true)
    }

    /// Every two weeks, with a payment right between two of them: both asked about it.
    @Test func aPaymentHalfwayIsAskedAboutOnce() {
        let one = cinema(rule: .weeks(2), first: at(2026, 11, 2)), between = pay(0, at(2026, 11, 9), 229)
        for now in [at(2026, 11, 9, hour: 20), at(2026, 11, 17)] {
            let charges = all([one], [between], now: now)
            #expect(charges.filter { $0.state == .ask([between]) }.map(\.due) == [at(2026, 11, 2)])
            #expect(said(one, in: charges).isEmpty)
            // One payment is the money of one charge: the other is still to leave.
            #expect(charges.prefix(2).map(\.isPending) == [false, true])
            #expect(charges[0].reviewFirst == nil)
            #expect(charges[1].reviewFirst == charges[0].due)
            #expect(charges[2].reviewFirst == nil)
        }
        // It wasn't that one: the next may still be it.
        var separated = one
        separated.separate(between, from: at(2026, 11, 2), calendar: Self.calendar)
        #expect(all([separated], [between], now: at(2026, 11, 17))[1].reviewFirst == nil)
        var joined = one
        joined.join(between, to: at(2026, 11, 2), calendar: Self.calendar)
        #expect(all([joined], [between], now: at(2026, 11, 17))[1].reviewFirst == nil)
        #expect(all([separated], [between], now: at(2026, 11, 9, hour: 20)).filter { $0.state == .ask([between]) }.map(\.due) == [at(2026, 11, 16)])
    }

    @Test func anotherCandidateDoesNotHideTheEarlierReview() throws {
        let one = cinema(rule: .weeks(2), first: at(2026, 11, 2))
        let between = pay(0, at(2026, 11, 9), 199), later = pay(1, at(2026, 11, 16), 229)
        let charges = all([one], [between, later], now: at(2026, 11, 17))
        let second = charges[1]
        #expect(second.reviewFirst == charges[0].due)
        #expect(SubscriptionCharges.priceChange(of: second, in: one, among: charges, calendar: Self.calendar) == nil)
        #expect(SubscriptionCharges.priceChange(of: second, paidBy: later, in: one, among: charges, calendar: Self.calendar)?.paid == 229)
    }

    @Test func undoDoesNotEraseALaterDeletionOfTheSamePayment() throws {
        var one = cinema()
        let found = try #require(change(one, usual + [risen]))
        let answer = one.accept(found, isNewPrice: false, calendar: Self.calendar)
        one.deletePayment(risen, of: found.due, calendar: Self.calendar)
        one.takeBack(answer, calendar: Self.calendar)
        #expect(one.marks["2026-11-20"]?.deleted == Subscription.PaymentMark(risen))
    }

    /// Money back and a free trial are no fall.
    @Test func aRefundAndAFreeTrialAreNotAFall() {
        #expect(change(cinema(), usual + [pay(2, at(2026, 11, 20), -199)]) == nil)
        #expect(change(cinema(), usual + [pay(2, at(2026, 11, 20), 0)]) == nil)
        #expect(change(cinema(0), [pay(0, at(2026, 11, 20), 199)]) == nil)
    }

    // MARK: What is answered

    @Test func theNewPriceIsForTheOnesToCome() throws {
        var one = cinema()
        let found = try #require(change(one, usual + [risen]))
        _ = one.accept(found, isNewPrice: true, calendar: Self.calendar)
        let all = charges(one, usual + [risen])
        #expect(all.prefix(5).map(\.amount) == [199, 199, 229, 229, 229])
        #expect(all.prefix(5).map(\.due) == [at(2026, 9, 20), at(2026, 10, 20), at(2026, 11, 20), at(2026, 12, 20), at(2027, 1, 20)])
        #expect(all.prefix(3).map(\.isPaid) == [true, true, true])
        // The next one, for that, is recognized by itself.
        #expect(charges(one, usual + [risen, pay(3, at(2026, 12, 20), 229)], now: at(2026, 12, 21))[3].isPaid)
    }

    @Test func keepingThePriceOnlyJoinsThePayment() throws {
        var one = cinema()
        let terms = one.terms, found = try #require(change(one, usual + [risen]))
        _ = one.accept(found, isNewPrice: false, calendar: Self.calendar)
        #expect(one.terms == terms)
        #expect(charges(one, usual + [risen]).prefix(4).map(\.amount) == [199, 199, 229, 199])
        // Next month it is said again: it was not told to expect it.
        #expect(change(one, usual + [risen, pay(3, at(2026, 12, 20), 229)], due: at(2026, 12, 20), now: at(2026, 12, 21))?.difference == 30)
    }

    /// Answered two months late, the ones that came meanwhile for that same amount need no answer of their own.
    @Test func answeredLateItAlsoRulesTheOnesThatCameMeanwhile() throws {
        var one = cinema()
        let payments = usual + [risen, pay(3, at(2026, 12, 20), 229)], now = at(2026, 12, 28)
        let found = try #require(change(one, payments, now: now))
        _ = one.accept(found, isNewPrice: true, calendar: Self.calendar)
        #expect(charges(one, payments, now: now).prefix(4).map(\.isPaid) == [true, true, true, true])
    }

    @Test(arguments: [RepeatRule.weeks(1), .semimonthly, .months(12), .months(3)]) func anyRuleKeepsItsDays(rule: RepeatRule) throws {
        let first = at(2026, 9, 15)
        var one = cinema(rule: rule, first: first)
        let before = charges(one, [], now: first).map(\.due)
        let paid = pay(0, at(2026, 9, 15, hour: 9), 229)
        let found = try #require(change(one, [paid], due: first, now: at(2026, 9, 15, hour: 18)))
        _ = one.accept(found, isNewPrice: true, calendar: Self.calendar)
        let after = charges(one, [paid], now: at(2026, 9, 15, hour: 18))
        #expect(after.map(\.due) == before)
        #expect(after.allSatisfy { $0.amount == 229 })
    }

    @Test func aSecondRiseGoesOverTheFirst() throws {
        var one = cinema()
        _ = one.accept(try #require(change(one, usual + [risen])), isNewPrice: true, calendar: Self.calendar)
        let more = pay(3, at(2026, 12, 20), 259), found = try #require(change(one, usual + [risen, more], due: at(2026, 12, 20), now: at(2026, 12, 21)))
        #expect(found.expected == 229 && found.difference == 30)
        _ = one.accept(found, isNewPrice: true, calendar: Self.calendar)
        #expect(charges(one, usual + [risen, more], now: at(2026, 12, 21)).prefix(5).map(\.amount) == [199, 199, 229, 259, 259])
    }

    // MARK: Taking it back

    @Test(arguments: [true, false]) func takenBackItIsAskedAgainWithItsPrice(isNewPrice: Bool) throws {
        var one = cinema()
        let terms = one.terms, found = try #require(change(one, usual + [risen]))
        let answer = one.accept(found, isNewPrice: isNewPrice, calendar: Self.calendar)
        one.takeBack(answer, calendar: Self.calendar)
        #expect(one.terms == terms)
        #expect(change(one, usual + [risen]) == found)
    }

    /// What was said of that charge before, and what was said of the rest since, stay.
    @Test func takenBackNothingElseIsLost() throws {
        var one = cinema()
        let odd = pay(9, at(2026, 11, 21), 500)
        one.separate(odd, from: at(2026, 11, 20), calendar: Self.calendar)
        let payments = usual + [risen, odd], found = try #require(change(one, payments))
        let answer = one.accept(found, isNewPrice: true, calendar: Self.calendar)
        one.rename(to: "Cine")
        one.skip(at(2026, 12, 20), calendar: Self.calendar)
        one.takeBack(answer, calendar: Self.calendar)
        #expect(one.name == "Cine" && one.marks["2026-12-20"]?.skipped == true && one.marks["2026-11-20"]?.rejected?.count == 1)
        #expect(change(one, payments)?.difference == 30)
    }

    @Test func takenBackAfterThePriceWasWrittenByHandThatOneStays() throws {
        var one = cinema()
        let answer = one.accept(try #require(change(one, usual + [risen])), isNewPrice: true, calendar: Self.calendar)
        var new = one.current
        new.amount = "240"
        one.change(to: new, lastPaid: at(2026, 11, 20), now: at(2026, 11, 20), calendar: Self.calendar)
        one.takeBack(answer, calendar: Self.calendar)
        #expect(one.current.value == 240)
    }

    @Test func anOfflineEditKeepsTheAnswerAndUndoEvenWithAnOldMark() throws {
        var old = cinema()
        old.marks[Subscription.dueKey(at(2026, 11, 20), calendar: Self.calendar)] = .init(rejected: [])
        old.stamp(since: nil, now: at(2026, 11, 19))
        var answered = old
        let answer = answered.accept(try #require(change(old, usual + [risen])), isNewPrice: true, calendar: Self.calendar)
        answered.stamp(since: old, now: at(2026, 11, 20))
        var recolored = old
        recolored.color = 4
        recolored.stamp(since: old, now: at(2026, 11, 21))

        func merge(_ a: Subscription, _ b: Subscription) throws -> Subscription {
            let left = Subscription.encode([a]), right = Subscription.encode([b])
            let result = SubscriptionMerge.merge(left, right)
            #expect(result == SubscriptionMerge.merge(right, left))
            #expect(result == SubscriptionMerge.merge(result, left))
            #expect(result == SubscriptionMerge.merge(result, right))
            return try #require(Subscription.decode(result).first)
        }
        let both = try merge(answered, recolored)
        #expect(both.color == 4)
        #expect(both.current.value == 229)
        #expect(change(both, usual + [risen]) == nil)
        var earlier = old
        earlier.color = 4
        earlier.counts = false
        earlier.stamp(since: old, now: at(2026, 11, 19, hour: 17))
        let laterAnswer = try merge(earlier, answered)
        #expect(laterAnswer.color == 4)
        #expect(laterAnswer.counts == false)
        #expect(laterAnswer.current.value == 229)
        var undone = answered
        undone.takeBack(answer, calendar: Self.calendar)
        undone.stamp(since: answered, now: at(2026, 11, 20, hour: 15))
        let final = try merge(undone, both)
        #expect(final.color == 4)
        #expect(final.current.value == 199)
        #expect(change(final, usual + [risen]) != nil)
    }

    /// The other iPhone already had the answer: taken back here, it doesn't come back from there.
    @Test func takenBackItStaysSoOnBothPhones() throws {
        let old = cinema()
        var answered = old
        let answer = answered.accept(try #require(change(old, usual + [risen])), isNewPrice: true, calendar: Self.calendar)
        answered.stamp(since: old, now: at(2026, 11, 20, hour: 13))
        var back = answered
        back.takeBack(answer, calendar: Self.calendar)
        back.stamp(since: answered, now: at(2026, 11, 20, hour: 14))
        for (one, other) in [(answered, back), (back, answered)] {
            let merged = Subscription.decode(SubscriptionMerge.merge(Subscription.encode([one]), Subscription.encode([other])))
            #expect(merged.first?.terms == old.terms)
            let kept = try #require(merged.first)
            #expect(change(kept, usual + [risen])?.difference == 30)
        }
    }

    // MARK: With its sheet closed

    @Test func thePriceBeforeCanStillBeAskedForUntilAnotherChargeIsPaid() throws {
        var one = cinema()
        #expect(one.previousPrice(among: charges(one, usual), calendar: Self.calendar) == nil)
        _ = one.accept(try #require(change(one, usual + [risen])), isNewPrice: true, calendar: Self.calendar)
        #expect(one.previousPrice(among: charges(one, usual + [risen]), calendar: Self.calendar) == 199)
        // Another one paid with it: it is what it costs.
        let more = usual + [risen, pay(3, at(2026, 12, 20), 229)]
        #expect(one.previousPrice(among: charges(one, more, now: at(2026, 12, 21)), calendar: Self.calendar) == nil)
        // It wasn't that payment after all: the price came from it.
        var separated = one
        separated.separate(risen, from: at(2026, 11, 20), calendar: Self.calendar)
        #expect(separated.previousPrice(among: charges(separated, usual + [risen]), calendar: Self.calendar) == 199)
        one.restorePrice(among: charges(one, usual + [risen]), calendar: Self.calendar)
        #expect(one.current.value == 199)
        let after = charges(one, usual + [risen])
        #expect(after.prefix(4).map(\.amount) == [199, 199, 229, 199] && after[2].isPaid)
    }

    @Test func aPriceWrittenByHandHasNoWayBackHere() {
        var one = cinema(), new = one.current
        new.amount = "260"
        one.change(to: new, lastPaid: at(2026, 10, 20), now: at(2026, 10, 25), calendar: Self.calendar)
        #expect(one.previousPrice(among: charges(one, usual), calendar: Self.calendar) == nil)
    }

    // MARK: What was saved

    /// Nothing new is written: a list from before opens the same, and one with a new price opens in a version from before.
    @Test func whatIsSavedKeepsItsShape() throws {
        let stored = #"[{"color":1,"icon":"film","id":"6E153D4E-C363-F0C0-0000-000000000000","marks":{},"merchants":[],"name":"Cine Luna","terms":[{"amount":"199","currency":"MXN","estimated":false,"firstDay":"2026-09-20","fromDay":"2026-09-20"}]}]"#
        var one = try #require(Subscription.decode(stored).first)
        #expect(one.current.value == 199)
        let answer = one.accept(try #require(change(one, usual + [risen])), isNewPrice: true, calendar: Self.calendar)
        func keys(_ one: Subscription) throws -> Set<String> {
            let item = try JSONSerialization.jsonObject(with: Data(Subscription.encode([one]).utf8)) as? [[String: Any]]
            return Set(item?.first?.keys.map { $0 } ?? [])
        }
        #expect(try keys(one) == ["color", "icon", "id", "marks", "merchants", "name", "terms"])
        #expect(Subscription.decode(Subscription.encode([one])) == [one])
        one.takeBack(answer, calendar: Self.calendar)
        #expect(Subscription.decode(Subscription.encode([one])) == [one])
    }
}
