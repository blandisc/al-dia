import CentavoCore
import SwiftUI
import XCTest
@testable import Centavo

@MainActor
final class PaymentPanelLayoutTests: XCTestCase {
    // Card width in the closed Duo's column, after the two screen margins.
    private let closed: CGFloat = 334
    private let inset: CGFloat = 16
    private let actionGap: CGFloat = 12
    private let actionHeight: CGFloat = 44
    private let rule: CGFloat = 1
    // The air outside the card is independent of its inner margins.
    private let outside: CGFloat = 2 * 8

    private func height(_ view: some View, width: CGFloat) -> CGFloat {
        let host = UIHostingController(rootView: view.environment(\.dynamicTypeSize, .large))
        return host.sizeThatFits(in: CGSize(width: width, height: 5_000)).height
    }

    private func panel(_ payments: [PendingPayment]) -> PendingPaymentsPanel {
        PendingPaymentsPanel(pending: payments, log: { _ in }, discard: { _ in }, discardAll: { _ in },
                             openGuide: {}, primary: "MXN", hasBudget: true)
    }

    private var taxi: PendingPayment {
        PendingPayment(kind: .unsaved, text: "Taxi", date: .now, amount: "MXN 120", merchant: "Taxi")
    }

    func testClosedDuoFitsOneLineAndKeepsTheSameInsetsAroundEachPayment() {
        // Measure the two lines independently, without the menu or a width constraint.
        let lines = VStack(spacing: 4) {
            Text("Taxi · $120").font(.ticket(.bodyMedium))
            Text("Pagaste y no quedó anotado").font(.ticket(.callout))
        }
        let block = height(lines, width: 600) + actionGap + actionHeight
        let single = inset + block + inset
        let unread = PendingPayment(kind: .unread, text: "Cafetería", date: .now.addingTimeInterval(-7200))
        let first = taxi
        for payment in [taxi, unread] {
            let card = panel([payment])
            XCTAssertEqual(height(card, width: closed), height(card, width: 600), accuracy: 1)
            XCTAssertEqual(height(card, width: closed) - outside, single, accuracy: 1)
            XCTAssertEqual(height(panel([first, payment]), width: closed) - outside,
                           single + rule + single, accuracy: 2)
        }
    }

    func testDuplicateAndMorePaymentsKeepTheirHeightWhenTheFirstRowGoesAway() {
        let coffee = PaymentCorrections.Target(Expense(amount: 65, currencyMarker: "MXN", merchant: "Café"))
        var both = panel([taxi])
        both.repeated = [coffee]
        var duplicate = panel([])
        duplicate.repeated = [coffee]
        let one = height(panel([taxi]), width: closed) - outside
        let repeatOnly = height(duplicate, width: closed) - outside
        // The 44 pt tap target of «No es repetido» includes the lower card inset.
        XCTAssertEqual(repeatOnly, one - inset + actionHeight, accuracy: 1)
        XCTAssertEqual(height(both, width: closed) - outside, one + rule + repeatOnly, accuracy: 1)

        let three = panel([taxi, taxi, taxi])
        XCTAssertEqual(height(three, width: closed) - outside,
                       one + rule + one + actionHeight + inset, accuracy: 2)
    }

    func testBeforeAndUndoKeepTheCardInsets() {
        var corrected = panel([])
        corrected.before = "$340"
        corrected.undoID = UUID()
        let previous = height(Text("Antes decía $340.").font(.ticket(.body)), width: closed)
        XCTAssertEqual(height(corrected, width: closed) - outside,
                       inset + previous + 8 + actionHeight + inset, accuracy: 1)
    }
}
