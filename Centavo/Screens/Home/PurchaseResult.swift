import CentavoCore
import SwiftUI

struct PurchaseResult: View {
    let quote: PurchaseQuote
    let currency: String
    let price: Decimal
    let width: CGFloat
    let height: CGFloat
    let still: Bool
    let announce: Bool
    /// How tall the answer really is: the screen makes room when the keypad would cover it.
    let measured: (CGFloat) -> Void
    @ScaledMetric(relativeTo: .callout) private var size = TicketStyle.callout.size

    private func money(_ value: Decimal, spoken: Bool) -> String {
        let style = spoken && !saysMoneyAsWritten ? spokenStyle(currency) : currencyStyle(currency)
        return value.magnitude.formatted(style.precision(.fractionLength(quote.cents ? 2 : 0)))
    }

    private func sentence(spoken: Bool) -> AttributedString {
        if quote.balance < 0 {
            let missing = money(quote.balance, spoken: spoken)
            return AttributedString(localized: "Te faltan **\(missing)** este mes")
        }
        let left = money(quote.today, spoken: spoken)
        if let daily = quote.daily {
            let each = money(daily, spoken: spoken)
            if quote.today < 0 {
                return AttributedString(localized: "Te pasas **\(left)** hoy · luego **\(each)** por día")
            }
            return AttributedString(localized: "Te quedan **\(left)** hoy · luego **\(each)** por día")
        }
        if quote.today < 0 { return AttributedString(localized: "Te pasas **\(left)** hoy") }
        return AttributedString(localized: "Te quedan **\(left)** hoy")
    }

    /// Only what is over turns red; what follows each day stays in ink.
    private func tinted(_ answer: AttributedString, warning: Bool) -> AttributedString {
        var answer = answer
        if warning, let over = answer.range(of: money(quote.balance < 0 ? quote.balance : quote.today, spoken: false)) {
            answer[over].foregroundColor = Theme.danger
        }
        return answer
    }

    var body: some View {
        let text = sentence(spoken: false)
        let spoken = String(sentence(spoken: true).characters).replacingOccurrences(of: " · ", with: ", ")
        let lines = String(text.characters).components(separatedBy: " · ")
        let wrap = lines.count > 1 && CGFloat(text.characters.count) * size * Theme.Purchase.tightest * TicketFont.advance > width
        let longest = wrap ? lines.map(\.count).max() ?? 1 : text.characters.count
        let lineHeight = height / (wrap ? 2 : 1)
        let fitted = min(size, width / (CGFloat(longest) * TicketFont.advance), lineHeight / 1.35)
        let answer = wrap ? text.brokenAtDot() : text
        let warning = quote.balance < 0 || quote.today < 0
        let value = NSDecimalNumber(decimal: price).doubleValue
        Text(tinted(answer.strongParts(), warning: warning))
            .font(TicketFont.fixed(size: fitted, weight: .medium))
            .monospacedDigit()
            .lineLimit(2)
            .minimumScaleFactor(Theme.MinimumScale.figure)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measured($0) }
            .frame(width: width, height: height, alignment: .topLeading)
            .contentTransition(still ? .opacity : .numericText(value: value))
            .animation(still ? Theme.Purchase.cross : Theme.Purchase.roll, value: price)
            .accessibilityLabel(spoken)
            .accessibilityIdentifier("compra-resultado")
            .task(id: announce ? spoken : "") {
                guard announce else { return }
                do {
                    try await Task.sleep(for: .milliseconds(600))
                    AccessibilityNotification.Announcement(spoken).post()
                } catch { /* Another key, dismissal or a sheet cancelled this sentence. */ }
            }
    }
}

struct PurchasePad: View {
    let session: PurchaseSession
    let split: Bool
    let room: CGFloat
    let height: CGFloat
    let record: () -> Void

    private let keys = ["1", "2", "3", "4", "5", "6", "7", "8", "9", ".", "0", "delete"]

    private var columns: Int {
        if split { return 3 }
        let row = Theme.Size.tapTarget + Theme.Space.xxs
        if height <= Theme.Purchase.short || room < row * 4 { return 6 }
        if height <= Theme.Purchase.medium || room < row * 5 { return 4 }
        return 3
    }

    /// With fewer rows the pad is shorter: otherwise the button grows as tall as the keys.
    private var tallest: CGFloat {
        switch columns { case 6: Theme.Purchase.shortPad; case 4: Theme.Purchase.mediumPad; default: Theme.Purchase.pad }
    }

    var body: some View {
        let rows = keys.count / columns
        let sideMargin = columns == 6 ? Theme.Space.m : Theme.Space.screen
        let minimum = CGFloat(rows + 1) * (Theme.Size.tapTarget + Theme.Space.xxs) + Theme.Space.m
        let padHeight = split ? Theme.Purchase.widePad : max(minimum, min(tallest, room))
        VStack(spacing: Theme.Space.xxs) {
            ForEach(0..<rows, id: \.self) { row in
                HStack(spacing: Theme.Space.xxs) {
                    ForEach(0..<columns, id: \.self) { col in
                        key(keys[row * columns + col])
                    }
                }
            }
            if split {
                Text("Es una prueba. No se guarda.")
                    .font(.ticket(.hint))
                    .foregroundStyle(Theme.muted)
            }
            Button(action: record) { PrimaryButtonLabel("Anotar este gasto").fillingControl }
                .ticketProminent()
                .disabled(session.price.amount <= 0)
                .accessibilityIdentifier("compra-anotar")
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, sideMargin)
        .padding(.vertical, Theme.Space.xs)
        .frame(height: padHeight)
        .background(Theme.background.ignoresSafeArea(edges: .bottom))
    }

    private func key(_ key: String) -> some View {
        let erase = key == "delete"
        let symbol = erase || key == "."
        return Button {
            if erase { session.price.delete() }
            else if let digit = key.first { session.price.enter(digit) }
        } label: {
            Group {
                if erase { Image(systemName: "delete.left") }
                else { Text(verbatim: key) }
            }
            .font(.ticket(.heading))
            .foregroundStyle(symbol ? Theme.brass : Theme.ink)
            .frame(maxWidth: .infinity, minHeight: Theme.Size.tapTarget, maxHeight: .infinity)
            .background(symbol ? Theme.surface : Theme.raised, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(erase ? Text("Borrar dígito") : key == "." ? Text("Punto decimal") : Text(verbatim: key))
        .accessibilityIdentifier(erase ? "compra-borrar" : "compra-tecla-\(key)")
    }
}
