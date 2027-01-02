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

    // A button's outer frame can't tell whether its second line is centered.
    private func firstText(_ view: some View, width: CGFloat) throws -> [CGRect] {
        var lines: [CGRect] = []
        let renderer = ImageRenderer(content: view.frame(width: width, alignment: .leading)
            .overlayPreferenceValue(Text.LayoutKey.self) { layouts in
                GeometryReader { proxy in
                    lines = layouts.first.map { text in
                        let origin = proxy[text.origin]
                        return text.layout.map { $0.typographicBounds.rect.offsetBy(dx: origin.x, dy: origin.y) }
                    } ?? []
                    return Color.clear
                }
            })
        _ = try XCTUnwrap(renderer.cgImage)
        return lines
    }

    func testDiscardAllKeepsBothLinesLeadingAndItsTapTarget() throws {
        let button = panel([taxi, taxi]).discardAllButton
        XCTAssertGreaterThanOrEqual(height(button, width: closed), 44)
        let large = button.dynamicTypeSize(.accessibility5)
        let full = try XCTUnwrap(ImageRenderer(content: large.fixedSize()).cgImage)
        let width = CGFloat(full.width) * 0.75
        XCTAssertGreaterThanOrEqual(height(large, width: width), 44)
        let lines = try firstText(large, width: width)
        XCTAssertGreaterThan(lines.count, 1)
        for line in lines { XCTAssertEqual(line.minX, 0, accuracy: 0.5) }
    }

    func testWarningIconsLeaveSixteenPointsAndCenterOnFirstLine() throws {
        // A symbol taller than one line sets the top of the row, even when the title wraps.
        let font = Font.system(size: 24)
        func check(_ view: some View, icon: some View, left: CGFloat, top: CGFloat) throws {
            let symbol = try XCTUnwrap(ImageRenderer(content: icon.font(font)).cgImage)
            let lines = try firstText(view.font(font).dynamicTypeSize(.large), width: 172)
            XCTAssertGreaterThan(lines.count, 1)
            let first = try XCTUnwrap(lines.first)
            XCTAssertEqual(first.minX - left - CGFloat(symbol.width), 16, accuracy: 1)
            XCTAssertEqual(first.midY - top, CGFloat(symbol.height) / 2, accuracy: 1)
        }
        var card = panel([taxi, taxi])
        card.hasBudget = false
        let circle = Image(systemName: "exclamationmark.circle")
        try check(card, icon: circle, left: inset, top: outside / 2 + inset)
        try check(CaptureHealthRow(health: .never, openGuide: {}), icon: circle, left: inset, top: 24 + inset)
        let warning = BackupWarningRow(text: "Ya no se guarda dónde pagas. Revisa los ajustes de ubicación.", open: {})
        try check(warning, icon: Image(systemName: WarningText.symbol).imageScale(.small), left: 0, top: 0)
    }
}
