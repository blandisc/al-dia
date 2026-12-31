import Foundation
import Testing
@testable import CentavoCore

@Suite struct WalletConnectionTests {
    let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    @Test(arguments: ["Banco azul\nCompra rechazada\nMXN 65.00", "Payment declined at Corner Kiosk $65",
                      "Transaction denied\nUSD 45", "Tarjeta azul\nPago no autorizado $67",
                      "Payment failed. $45", "Te enviaron $99", "You received $16"])
    func neitherExpenseNorPending(_ text: String) {
        #expect(WalletNotice.isNonPayment(text))
        #expect(WalletNotice.parse(text) == nil)
        #expect(!WalletNotice.needsReview(text))
    }

    @Test(arguments: ["Banco azul\nMXN 3I9.00", "Card Blue\n1O0 USD", "USD 45\nBalance USD 500",
                      "Pago de $80.00. Saldo $300", "Compra por 55.00", "Card Green\n12.34567 USD"])
    func noInventedAmounts(_ text: String) throws {
        let joined = WalletNotice.joined(text, subtitle: "Cafetería")
        #expect(WalletNotice.parse(joined) == nil)
        #expect(WalletNotice.needsReview(joined))
        let payment = try #require(PendingPayment.unreadCharge(joined, merchant: "Cafetería", card: nil, date: now))
        #expect(payment.display.contains("Cafetería"))
        #expect(payment.text.contains(text))
        #expect(payment.prefill(primary: "MXN").amountText == nil)
        #expect(payment.prefill(primary: "MXN").merchant == "Cafetería")
        #expect(PendingPayments.settling([payment], savedIn: ["Banco azul"], at: now) == [payment])
        #expect(PendingPayments.current([payment], now: now.addingTimeInterval(40 * 86400)) == [payment])
    }

    @Test(arguments: ["Pass valid all 3 days", "Offer: try 2 flavors", "Boarding pass\ntop 5",
                      "Free cup 1 of 2", "Oferta: top 5 del día", "Pase para el festival\ngel 2 por 1"])
    func wordsAreNotPayments(_ text: String) {
        #expect(!WalletNotice.mentionsMoney(text))
        #expect(!WalletNotice.needsReview(text))
        #expect(WalletNotice.parse(text) == nil)
        #expect(PendingPayment.unread(text, date: now) == nil)
    }

    @Test func onlyAmbiguousCodesNeedCapitals() {
        for code in CaptureText.codesThatAreWords {
            #expect(!WalletNotice.mentionsMoney("\(code.lowercased()) 3"))
            #expect(WalletNotice.mentionsMoney("\(code) 3"))
        }
        #expect(WalletNotice.mentionsMoney("42 mxn"))
        #expect(WalletNotice.needsReview("42 mxn"))
    }

    @Test(arguments: ["Todo a $20", "5 USD Store"])
    func subtitleWithPriceIsTheWholeShop(_ shop: String) throws {
        for text in ["BBVA\n\(shop)\nMXN 79.50", WalletNotice.joined("BBVA\nPaid MXN 79.50", subtitle: shop)] {
            let result = try #require(WalletNotice.parse(text, subtitle: shop))
            #expect(result.merchant == shop)
            #expect(result.card == "BBVA")
            #expect(result.amount == ParsedAmount(value: 79.5, currencyMarker: "MXN"))
            #expect(result.amountText == "MXN 79.50")
            #expect(WalletNotice.parse(text) == nil)
            #expect(WalletNotice.parse(text, subtitle: String(shop.dropLast())) == nil)
            #expect(WalletNotice.parse(text + "\nSaldo $300", subtitle: shop) == nil)
        }
        #expect(WalletNotice.parse(shop, subtitle: shop) == nil)
        #expect(WalletNotice.parse("BBVA\n\(shop)\nRefund USD 72", subtitle: shop)?.amount.value == -72)
    }

    @Test func aBalanceAloneIsNotTheChargeOfAPricedShop() {
        #expect(WalletNotice.parse("BBVA\nTodo a $20\nSaldo $300", subtitle: "Todo a $20") == nil)
        #expect(WalletNotice.parse("BBVA\nTodo a $20\nDisponible $300", subtitle: "Todo a $20") == nil)
    }

    /// Shapes that were logged on their own before the shortcut review (2026-12-30).
    @Test(arguments: ["$120.00MN", "$120.00mn", "$120.00M.N.", "$120.00 M.N.", "$120.00mxn",
                      "Banco azul\nCompra de $120.00MN en Tienda", "Visa •••• 4321\nTienda 24\n$120.00"])
    func oneChargeIsStillRead(_ text: String) {
        #expect(WalletNotice.transactionFigure(text)?.amount.value == 120, "\(text)")
        if text != "$120.00 M.N." { #expect(WalletNotice.parse(text)?.amount.value == 120, "\(text)") }
    }

    @Test(arguments: ["2x1 en ron", "Si ves 2 películas", "Pass: rub 3 times"])
    func moreWordsThatAreAlsoCodes(_ text: String) {
        #expect(!WalletNotice.mentionsMoney(text))
    }

    @Test(arguments: ["$20", "20 USD", "Saldo $20", "Balance USD 20", "Paid $20"])
    func subtitleCannotHideAnotherAmount(_ line: String) {
        #expect(WalletNotice.parse("BBVA\n$79\n\(line)", subtitle: line) == nil)
    }

    @Test(arguments: ["Oxxo $89 MXN", "Tienda $89.00 USD", "Cafe $89.00USD", "Oxxo MXN $89"])
    func twoMarkersCanDescribeOneNumber(_ text: String) {
        #expect(WalletNotice.parse(text)?.amount.value == 89)
        #expect(WalletNotice.transactionFigure(text)?.amount.value == 89)
        #expect(WalletNotice.parse(text + " · $89") == nil)
        #expect(WalletNotice.transactionFigure(text + " · $89") == nil)
    }

    @Test func shortcutSubtitleAndCurrency() throws {
        let joined = WalletNotice.joined("Banco azul\nMX$1,234.50", subtitle: "Azul")
        #expect(WalletNotice.joined(joined, subtitle: " azul ") == joined)
        let read = try #require(WalletNotice.parse(joined))
        #expect(read.merchant == "Azul")
        #expect(read.card == "Banco azul")
        #expect(read.amount == ParsedAmount(value: Decimal(string: "1234.5")!, currencyMarker: "MX$"))
        let refund = try #require(WalletNotice.parse("Green Card\nRefunded at Corner Kiosk\n12,50 €"))
        #expect(refund.merchant == "Corner Kiosk")
        #expect(refund.amount.value == Decimal(string: "-12.5"))
        #expect(WalletNotice.parse("Café Reversol\n$12")?.amount.value == 12)
        #expect(!WalletNotice.needsReview("Boarding pass\nFlight 102"))
    }

    @Test func aSecondNoticeSurvivesTheFirstConfirmation() throws {
        let first = try #require(PendingPayment.unreadCharge("MXN 1.2.3", merchant: nil, card: nil, date: now))
        let second = try #require(PendingPayment.unreadCharge("", merchant: nil, card: "Card Blue", date: now))
        #expect(second.prefill(primary: "USD").merchant == nil)
        #expect(second.prefill(primary: "USD").card == "Card Blue")
        let stored = PendingPayments.encode(PendingPayments.adding(second, to: [first], now: now))
        #expect(PendingPayments.removing([first.id], from: PendingPayments.decode(stored)) == [second])
    }

    @Test func duplicateNeedsTheSameCurrency() {
        let recent = RecentCapture(amount: 65, merchant: "Cafetería", card: nil, date: now, currency: "MXN")
        for notice in [false, true] {
            for marker in ["MX$", "USD"] {
                let verdict = CaptureGuard.check(amount: 65, merchant: recent.merchant, card: nil, at: now,
                                                 recent: [recent], currency: marker, fromNotice: notice)
                #expect(verdict == (marker == "USD" ? .save : .duplicate))
            }
        }
    }

    @Test func transactionsAndMissingAmounts() {
        #expect(WalletNotice.transactionFigure("Refund USD 42")?.amount.value == -42)
        #expect(WalletNotice.transactionFigure("Reembolso -$35")?.amount.value == -35)
        #expect(WalletNotice.transactionFigure("Compra no autorizada $79") == nil)
        #expect(WalletNotice.transactionFigure("47,50")?.amount.value == Decimal(string: "47.50"))
        #expect(WalletNotice.needsReview("Banco azul\nCafetería"))
        #expect(WalletNotice.needsReview("Tienda 24", subtitle: "Tienda 24"))
        #expect(WalletNotice.needsReview("47.50\nCafetería"))
    }

    @Test func subtitleBeatsAPaymentVerbAndRefundBeatsIncoming() {
        let paid = WalletNotice.parse("Blue Card\nPaid $42\nCorner Kiosk", subtitle: "Corner Kiosk")
        #expect(paid?.merchant == "Corner Kiosk")
        #expect(paid?.card == "Blue Card")
        #expect(WalletNotice.parse("You received a refund of USD 31")?.amount.value == -31)
        #expect(WalletNotice.parse("Recibiste un reembolso de $24")?.amount.value == -24)
        #expect(WalletNotice.parse("Recibiste un reembolso de $24")?.merchant == nil)
        #expect(WalletNotice.needsReview("47\nCafetería"))
    }

    @Test func aFutureDateIsNotEvidence() {
        let later = now.addingTimeInterval(1800)
        #expect(CaptureHealth(lastCapture: later, now: now, guideOpened: now) == .waiting)
        #expect(CaptureProof(sessionStart: now, arrivedHere: later, lastKnown: nil, now: now) == .waiting(last: nil))
    }
}
