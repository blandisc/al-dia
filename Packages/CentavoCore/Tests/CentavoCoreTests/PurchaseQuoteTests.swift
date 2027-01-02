import Foundation
import Testing
@testable import CentavoCore

@Suite struct PurchaseQuoteTests {
    private let calendar = Calendar(identifier: .gregorian)
    private func date(_ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day))!
    }

    @Test func prototype() throws {
        let pace = try #require(BudgetPace(budget: 10_000, spent: 5660, reserved: 1000, on: date(20)))
        #expect(pace.dailyAllowance == 340)
        #expect(pace.free == 3340)
        let small = try #require(PurchaseQuote(pace: pace, current: true, price: 180))
        #expect(small.today == 160 && small.daily == 316)
        #expect(small.spillFraction == nil)
        let large = try #require(PurchaseQuote(pace: pace, current: true, price: 450))
        #expect(large.today == -110 && large.daily == 289)
        #expect(large.emptied == 1 && large.spillFraction != nil)
        let tooMuch = try #require(PurchaseQuote(pace: pace, current: true, price: 3500))
        #expect(tooMuch.balance == -160 && tooMuch.daily == nil)
        #expect(PurchaseQuote(pace: pace, current: true, price: 3340)?.daily == 0)
        #expect(PurchaseQuote(pace: pace, current: true, price: 0)?.today == 340)
        #expect(PurchaseQuote(pace: pace, current: false, price: 180) == nil)
        #expect(PurchaseQuote(pace: nil, current: true, price: 180) == nil)
    }

    @Test func midnightAndShortfalls() throws {
        func quote(_ day: Int, spent: Decimal, reserved: Decimal = 0) throws -> PurchaseQuote {
            let pace = BudgetPace(budget: 3000, spent: spent, reserved: reserved, on: date(day))
            return try #require(PurchaseQuote(pace: pace, current: true, price: 50))
        }
        let before = try quote(29, spent: 2920)
        let after = try quote(30, spent: 2920)
        #expect(before.today == -70 && before.daily == 30)
        #expect(after.today == 30 && after.daily == nil)
        #expect(try quote(30, spent: 3020).balance == -70)
        #expect(try quote(30, spent: 2950, reserved: 80).balance == -80)
        #expect(try quote(20, spent: 0, reserved: 3100).balance == -150)
    }

    @Test func keypadAndCents() throws {
        var price = PurchasePrice()
        for key in ".093" { price.enter(key) }
        #expect(price.text == "0.09" && price.amount == Decimal(9) / 100)
        let pace = BudgetPace(budget: 3000, spent: 0, on: date(20))
        let quote = try #require(PurchaseQuote(pace: pace, current: true, price: price.amount))
        #expect(quote.today == Decimal(199991) / 100)
        #expect(quote.daily == Decimal(29999) / 100)
        for _ in 0..<5 { price.delete() }
        #expect(price.text.isEmpty)
        for key in "0099999998.990" { price.enter(key) }
        #expect(price.text == "9,999,999.99")
        price.delete()
        price.delete()
        #expect(price.amount == 9_999_999)
        let big = try #require(PurchaseQuote(pace: pace, current: true, price: price.amount))
        #expect(big.balance == -9_996_999)
        #expect(PurchaseQuote(pace: pace, current: true, price: 10, typedCents: true)?.cents == true)
    }

    @Test func twoThousandAgainstHoy() throws {
        var seed: UInt64 = 31012027
        func next(_ limit: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1
            return Int(seed >> 32) % limit
        }
        for i in 0..<2000 {
            let day = next(30) + 1, start = next(day) + 1
            let mode: AllowanceMode = i.isMultiple(of: 2) ? .carry : .spread
            let scale: Decimal = i.isMultiple(of: 3) ? 100 : 1
            func money(_ limit: Int) -> Decimal { Decimal(next(limit * Int(truncating: scale as NSNumber))) / scale }
            let fixed = money(2000), reserve = money(3000), today = money(500)
            let spent = fixed + money(6500) + today
            let price = money(2500)
            func make(_ extra: Decimal, _ unit: Decimal) throws -> BudgetPace {
                try #require(BudgetPace(budget: 9000 * unit, spent: (spent + extra) * unit,
                                        spentToday: (today + extra) * unit, fixedSpent: fixed * unit,
                                        reserved: reserve * unit, mode: mode, startDay: start,
                                        on: date(day), calendar: calendar))
            }
            let original = try make(0, 1)
            let quote = try #require(PurchaseQuote(pace: original, current: true, price: price, typedCents: scale > 1))
            let booked = try make(price, scale)
            #expect(quote.today == original.dailyAllowance - price)
            #expect(quote.balance * scale == booked.remaining - booked.reserved)
            #expect(max(0, quote.balance) * scale == booked.free)
            if day == 30 || quote.balance < 0 {
                #expect(quote.daily == nil)
            } else {
                #expect(quote.daily == (booked.perDayToClose ?? 0) / scale)
            }
        }
    }
}
