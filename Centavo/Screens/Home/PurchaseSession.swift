import CentavoCore
import SwiftUI

/// Only the discovery flag lives beyond the screen. The ticket is always the
/// one drawn by HomeContent, including after a date change or a new payment.
@MainActor @Observable
final class PurchaseSession {
    var pace: BudgetPace?
    var figure = CGRect.zero
    var hero = CGRect.zero
    var grid = CGRect.zero
    /// «spendiem.» in the bar: with the iPhone Duo open upright the bar shares the row with the clock, above
    /// this layer. There «···» itself becomes «Cerrar» while the price is open.
    var name = CGRect.zero
    var closesInBar = false
    var scrolled = false
    var ledgerScrolled = false
    var hasWarning = false
    var hint = false
    var price = PurchasePrice()
    private(set) var open = false
    private(set) var presented = false
    @ObservationIgnored private var dismissal: Task<Void, Never>?
    private var demonstrated = false
    private let seenKey = "spendiem.compra.primera.v3"

    private var demo: [String] {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if DemoData.isRequested, args.contains("-centavo-demo") { return args }
        #endif
        return []
    }

    private var seen: Bool {
        get { demo.isEmpty ? UserDefaults.standard.bool(forKey: seenKey) : demonstrated }
        set {
            if demo.isEmpty { UserDefaults.standard.set(newValue, forKey: seenKey) }
            else { demonstrated = newValue }
        }
    }

    func start(_ initial: PurchasePrice = PurchasePrice()) {
        guard pace != nil, !open else { return }
        if !seen { seen = true }
        hint = false
        dismissal?.cancel()
        price = initial
        presented = true
        open = true
    }

    func close(animated: Bool = false, still: Bool = false) {
        dismissal?.cancel()
        open = false
        guard animated else {
            presented = false
            price = PurchasePrice()
            return
        }
        // Keep the same field and digit layers during the return flight.
        dismissal = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(still ? 120 : 400))
            guard !Task.isCancelled, let self else { return }
            presented = false
            price = PurchasePrice()
        }
    }

    var quote: PurchaseQuote? {
        guard open else { return nil }
        return PurchaseQuote(pace: pace, current: true, price: price.amount, typedCents: price.typedCents)
    }

    func teach(available: Bool, quiet: Bool) async {
        hint = false
        guard available, !open, !seen else { return }
        if let index = demo.firstIndex(of: "-centavo-compra"), demo.indices.contains(index + 1) {
            var initial = PurchasePrice()
            for key in demo[index + 1] { initial.enter(key) }
            start(initial)
            return
        }
        guard quiet, demo.isEmpty || demo.contains("-centavo-compra-aviso") else { return }
        do {
            try await Task.sleep(for: .seconds(1))
            guard !open, !seen, !scrolled, !ledgerScrolled, pace != nil else { return }
            seen = true
            hint = true
            try await Task.sleep(for: .seconds(3))
            hint = false
        } catch { /* The next eligibility check removes the hint. */ }
    }
}

/// Keep the original Text, including its identifier, layout and count-up.
struct PurchaseTap: ViewModifier {
    let session: PurchaseSession
    let enabled: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { session.figure = $0 }
            .gesture(TapGesture().onEnded { session.start() }, isEnabled: enabled)
            .accessibilityHint(enabled ? Text("Toca para probar una compra sin guardarla.") : Text(verbatim: ""))
            .overlay {
                if session.hint, !MotionPolicy.isStill(reduceMotion: reduceMotion) {
                    PurchaseShine().mask(content).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
    }
}

private struct PurchaseShine: View {
    @State private var passed = false

    var body: some View {
        GeometryReader { box in
            LinearGradient(colors: [.clear, Theme.Purchase.gleam, .clear], startPoint: .leading, endPoint: .trailing)
                .offset(x: passed ? box.size.width : -box.size.width)
                .onAppear { withAnimation(Theme.Purchase.shine) { passed = true } }
        }
    }
}

extension EnvironmentValues {
    @Entry var purchaseDay: PurchaseDay?
}

struct PurchaseDay: Equatable {
    let day: Int
    let last: Int
    let quote: PurchaseQuote?
}

/// Above the fill, below the day number and the charge marks. Keep the same
/// layers through dismissal so a reversed wave starts at its current level.
struct PurchaseFill: View {
    let number: Int
    @Environment(\.purchaseDay) private var month
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let month, number >= month.day {
            let still = MotionPolicy.isStill(reduceMotion: reduceMotion)
            if number == month.day {
                let level = month.quote?.emptied ?? 0
                Theme.background
                    .scaleEffect(y: still ? Theme.Opacity.visible : level, anchor: .top)
                    .opacity(still ? level : Theme.Opacity.visible)
                    .animation(still ? Theme.Purchase.cross : Theme.Purchase.roll, value: level)
            } else {
                let shade = month.quote?.spillFraction.map { 0.25 + 0.33 * $0 } ?? 0
                Theme.Purchase.shade.opacity(shade)
                    .animation(still ? Theme.Purchase.cross : Theme.Purchase.wave(
                        shade > 0 ? number - month.day - 1 : month.last - number), value: shade)
            }
        }
    }
}
