import Foundation

/// The payment of a charge came for another amount than the one expected (FS-5A, 2026-12-31): how much more or
/// less, to say it and ask what to expect from now on. The price never changes by itself.
public struct PriceChange: Hashable, Sendable {
    public let subscription: UUID
    /// The day of the charge it is about.
    public let due: Date
    public let payment: SubscriptionPayment
    /// What was expected.
    public let expected: Decimal

    public var paid: Decimal { payment.amount }
    public var currency: String { payment.currency }
    public var isRise: Bool { paid > expected }
    /// Without its sign.
    public var difference: Decimal { abs(paid - expected) }
}

/// What was answered to a `PriceChange`, enough to take it back and nothing else said since.
public struct PriceAnswer: Hashable, Sendable {
    public let change: PriceChange
    /// The new amount is the one expected from now on.
    public let isNewPrice: Bool
    fileprivate let before: [Subscription.Terms]
    fileprivate let after: [Subscription.Terms]
    fileprivate let mark: Subscription.Mark?
}

extension SubscriptionCharges {
    /// How far from its day a payment for another amount is still taken for that charge: what a weekend and a day off delay.
    /// Farther (up to `reach`), it is asked about without saying that it rose or fell.
    static let sure = 3
    /// How much a price may change, over what it cost: less is not noticed, and more looks like another purchase.
    public static let believable: ClosedRange<Decimal> = Decimal(1) / 100 ... Decimal(6) / 10

    /// How the price changed, if `charge` was `payment`. `charges`: the ones around it, also those of the others: a shop
    /// may charge several.
    ///
    /// Only when it really looks like that charge (2026-12-31): near its day, for a price it may have now, and with no
    /// other charge that explains the payment as well. In doubt, it is only asked whether it was charged.
    ///
    /// `nil` where there is no price to ask about: the same amount, one that changes every time, another currency (the
    /// app knows of no exchange rates), one that is no longer charged, one whose price was already changed since, or
    /// with a later charge paid, which says better than this one what it costs.
    public static func priceChange(of charge: SubscriptionCharge, paidBy payment: SubscriptionPayment, in subscription: Subscription,
                                   among charges: [SubscriptionCharge], calendar: Calendar = .current) -> PriceChange? {
        let terms = subscription.current
        guard case .ask(let likely) = charge.state, likely.contains(payment), charge.subscription == subscription.id,
              !terms.estimated, terms.currency == payment.currency, terms.value > 0, terms.value != payment.amount,
              subscription.untilDay == nil, SavedDay(charge.due, calendar: calendar) >= terms.fromDay,
              !charges.contains(where: { $0.subscription == subscription.id && $0.isPaid && $0.due > charge.due }),
              days(from: charge.due, to: payment.date, calendar: calendar) <= sure,
              believable.contains(abs(payment.amount - terms.value) / terms.value),
              !charges.contains(where: { isExplained(payment, by: $0, asWellAs: charge) })
        else { return nil }
        return PriceChange(subscription: subscription.id, due: charge.due, payment: payment, expected: terms.value)
    }

    /// Whether the payment may as well be of `other`: it asks about it too, and costs that or closer to it.
    private static func isExplained(_ payment: SubscriptionPayment, by other: SubscriptionCharge, asWellAs charge: SubscriptionCharge) -> Bool {
        guard other.subscription != charge.subscription || other.due != charge.due,
              case .ask(let likely) = other.state, likely.contains(payment), other.currency == payment.currency else { return false }
        return other.isEstimated || abs(payment.amount - other.amount) <= abs(payment.amount - charge.amount)
    }

    /// The same when only one payment may be it: with two, first it has to be said which.
    public static func priceChange(of charge: SubscriptionCharge, in subscription: Subscription, among charges: [SubscriptionCharge],
                                   calendar: Calendar = .current) -> PriceChange? {
        // With another payment still under review, keep both choices visible.
        guard charge.reviewFirst == nil, case .ask(let likely) = charge.state, likely.count == 1 else { return nil }
        return priceChange(of: charge, paidBy: likely[0], in: subscription, among: charges, calendar: calendar)
    }
}

extension Subscription {
    /// It was that payment. `isNewPrice`: its amount is the one to expect from the next charge on; otherwise the price
    /// stays as it was.
    public mutating func accept(_ change: PriceChange, isNewPrice: Bool, calendar: Calendar = .current) -> PriceAnswer {
        let before = terms, mark = marks[Self.dueKey(change.due, calendar: calendar)]
        join(change.payment, to: change.due, calendar: calendar)
        if isNewPrice, let next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: change.due)) {
            // From the day after that charge and not from today: answered late, the ones that came meanwhile cost that too.
            var new = current
            new.amount = "\(change.paid)"
            new.fromDay = SavedDay(next, calendar: calendar)
            terms.append(new)
        }
        return PriceAnswer(change: change, isNewPrice: isNewPrice, before: before, after: terms, mark: mark)
    }

    /// «Deshacer»: that charge is asked about again and the price is the one it had. What was said since stays.
    public mutating func takeBack(_ answer: PriceAnswer, calendar: Calendar = .current) {
        let key = Self.dueKey(answer.change.due, calendar: calendar)
        // A later deletion or a different payment supersedes this answer, including its price.
        guard marks[key]?.payment == PaymentMark(answer.change.payment), marks[key]?.deleted == nil else { return }
        if terms == answer.after { terms = answer.before }
        // An empty one and not none: the other iPhone still has the answer, and with nothing said here it came back.
        marks[key] = answer.mark ?? Mark(rejected: [])
    }

    /// Whether nothing was said of that charge.
    public func isUnsaid(_ due: Date, calendar: Calendar = .current) -> Bool {
        marks[Self.dueKey(due, calendar: calendar)]?.isEmpty ?? true
    }

    /// The price it had before the one taken from its last payment, to go back to it with the sheet already closed:
    /// while no other charge was paid since. `nil` if the price was written by hand.
    public func previousPrice(among charges: [SubscriptionCharge], calendar: Calendar = .current) -> Decimal? {
        guard untilDay == nil, terms.count > 1 else { return nil }
        let now = terms[terms.count - 1]
        var old = terms[terms.count - 2]
        let price = old.value
        old.amount = now.amount
        let start = now.fromDay.start(in: calendar)
        guard !now.estimated, price != now.value, old.isSame(as: now),
              let day = calendar.date(byAdding: .day, value: -1, to: start), let mark = marks[Self.dueKey(day, calendar: calendar)],
              ([mark.payment].compactMap { $0 } + (mark.rejected ?? [])).contains(where: { $0.amount == now.amount }),
              !charges.contains(where: { $0.subscription == id && $0.isPaid && $0.due >= start }) else { return nil }
        return price
    }

    /// Goes back to `previousPrice`. Its payment stays joined.
    public mutating func restorePrice(among charges: [SubscriptionCharge], calendar: Calendar = .current) {
        guard previousPrice(among: charges, calendar: calendar) != nil else { return }
        terms.removeLast()
    }
}
