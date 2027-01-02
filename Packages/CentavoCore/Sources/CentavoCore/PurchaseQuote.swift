import Foundation

extension BudgetPace {
    /// The figure printed by Hoy is already rounded. The editor and the preview
    /// subtract from that same figure, even when a purchase has cents.
    public func todayAfterSpending(_ amount: Decimal, replacing: Decimal = 0) -> Decimal {
        dailyAllowance + replacing - amount
    }
}

/// A read-only projection of the current ticket. No synthetic expense or new clock.
public struct PurchaseQuote: Equatable, Sendable {
    public let today: Decimal
    public let balance: Decimal
    public let daily: Decimal?
    public let cents: Bool
    public let emptied: Double
    public let spillFraction: Double?

    public init?(pace: BudgetPace?, current: Bool, price: Decimal, typedCents: Bool = false) {
        guard current, let pace, price >= 0 else { return nil }
        today = pace.todayAfterSpending(price)
        balance = pace.unreserved - price
        cents = typedCents || price != BudgetPace.whole(price) || pace.unreserved != BudgetPace.whole(pace.unreserved)
        daily = balance < 0 ? nil : pace.dailyToClose(after: price, cents: cents)

        let available = max(0, min(pace.dailyAllowance, pace.free))
        func fraction(_ amount: Decimal, of total: Decimal) -> Double {
            NSDecimalNumber(decimal: min(1, amount / total)).doubleValue
        }
        emptied = available > 0 ? fraction(price, of: available) : 0
        spillFraction = price > available ? fraction(price - available, of: max(1, pace.free - pace.dailyAllowance)) : nil
    }
}


/// The keypad retains a trailing decimal point and distinguishes an empty field from zero.
public struct PurchasePrice: Equatable, Sendable {
    public private(set) var text = ""
    public var amount: Decimal { AmountParser.parseTyped(text)?.value ?? 0 }
    public var typedCents: Bool { text.contains(".") && !text.hasSuffix(".") }

    public init() {}

    public mutating func enter(_ key: Character) {
        guard key == "." || (key.isASCII && key.isNumber) else { return }
        let next = AmountTyping.grouped(text + String(key))
        guard next.prefix(while: { $0 != "." }).filter(\.isNumber).count <= 7 else { return }
        text = next
    }

    public mutating func delete() { text = AmountTyping.grouped(String(text.dropLast())) }
}
