import CentavoCore
import SwiftUI

/// No model context, live queries or intents. Every action here changes only a frame.
struct GuideStage: View {
    let topic: GuideTopic
    let frame: Int
    let mini: Bool
    var touch: Int?
    var playing = false
    var jump: (Int) -> Void = { _ in }

    @Environment(\.dynamicTypeSize) var typeSize

    @ScaledMetric(relativeTo: .footnote) var dial = Theme.Size.categoryTile

    // A manual choice stops the script. Replaying starts with a fresh sample.
    @State var paidByHand: Int?
    @State var categoryChoice = 0
    @State var showAllCategories = false
    @State var chosenShare: CategoryShare?
    @State var pickedDay: Int?
    @State var chosenCharges: Set<Int>?
    @State var hiddenNames: Set<String>?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            switch topic.demo(mini: mini).drawing {
            case .wallet: wallet
            case .spending: spending
            case .budget: budget
            case .leftover: leftover
            case .breakdown: breakdown
            case .editor: editor
            case .speech: speech
            case .refund: refund
            case .swipe: swipe
            case .menu: menu
            case .duplicate: duplicate
            case .report: report
            case .categories: categories
            case .calendar: calendar
            case .months: months
            case .search: search
            case .addCharge: addCharge
            case .ways: ways
            case .verify: verify
            case .reminder: reminder
            case .group: group
            case .cards: cards
            case .hide: hide
            case .currency: currency
            case .widget: widget
            case .lock: lock
            case .backup: backup
            case .cloud: cloud
            case .csv: csv
            case .scrub: scrub
            case .location: location
            case .actionButton: actionButton
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(.ticket(.body))
        .foregroundStyle(Theme.ink)
        .multilineTextAlignment(.leading)
        .environment(\.guideExample, true)
    }

    static let pesos = "MXN"
    static func whole(_ value: Decimal) -> String {
        value.formatted(currencyStyle(pesos).precision(.fractionLength(0)))
    }

    func figure(_ value: Int, _ label: LocalizedStringResource = "Hoy puedes gastar", currency: String = Self.pesos) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxs) {
            if value < 0 { Text("Te pasaste hoy").ticketCaption(strong: true) }
            else { Text(label).ticketCaption(strong: true) }
            Text(Decimal(abs(value)).formatted(currencyStyle(currency).precision(.fractionLength(0))))
                .font(.ticket(.display)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(Theme.MinimumScale.figure)
                .foregroundStyle(value < 0 ? Theme.danger : Theme.brass)
                .contentTransition(.identity)
        }
    }

    func payment(_ name: LocalizedStringResource, _ amount: Int, _ category: String? = nil, excluded: Bool = false) -> some View {
        let item = SamplePayment(merchant: String(localized: name), amount: Decimal(amount), category: category)
        return SampleRow(payment: item, currency: Self.pesos, isUncounted: excluded)

    }

    func row(_ name: LocalizedStringResource, _ detail: LocalizedStringResource, _ amount: String,
             icon: String, color: Color = Theme.brass) -> some View {
        ExpenseRowLayout(name: name, tile: CategoryIconTile(icon: icon, color: color)) {
            ExpenseMetaText(detail)
        } amount: {
            Text(amount).font(.ticket(.headline)).foregroundStyle(Theme.ink)
        }
        .frame(minHeight: Theme.Size.tallRow)
    }

    func action(_ title: LocalizedStringResource, _ target: Int, icon: String? = nil) -> some View {
        Button { jump(target) } label: { LinkActionLabel(String(localized: title), systemImage: icon) }
            .buttonStyle(.plain)
            .guideTouch(touch == target)
    }

    func options(_ titles: [LocalizedStringResource], selected: Int?, targets: [Int], choose: ((Int) -> Void)? = nil) -> some View {
        AdaptiveStack(spacing: Theme.Space.xxs) {
            ForEach(titles.indices, id: \.self) { index in
                Button {
                    if let choose { choose(index) } else { jump(targets[index]) }
                } label: {
                    Text(titles[index]).font(.ticket(.footnoteStrong))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(selected == index ? Theme.onBrass : Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, Theme.Space.s)
                        .padding(.vertical, Theme.Space.xxs)
                        .frame(maxWidth: .infinity, minHeight: Theme.Size.tapTarget)
                        .background(selected == index ? Theme.brass : Theme.raised,
                                    in: RoundedRectangle(cornerRadius: Theme.Radius.control))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .guideTouch(touch == targets[index])
            }
        }
    }

    func notice(_ name: LocalizedStringResource = "Cafetería", amount: Int = 65) -> some View {
        let value = Decimal(amount).formatted(currencyStyle(Self.pesos))
        return PhoneNoticeCard(title: "Wallet", words: String(localized: name) + " · " + value) { WalletGlyph() }
    }
}

extension EnvironmentValues {
    @Entry var guideExample = false
}

/// Only for the moving finger over a chart or below a swipe.
struct GuideFinger: View {
    var body: some View {
        Circle()
            .strokeBorder(Theme.ink, lineWidth: Theme.Stroke.strong)
            .background(Circle().strokeBorder(Theme.background, lineWidth: Theme.Stroke.strong + Theme.Stroke.hairline))
            .frame(width: Theme.Size.rowTile, height: Theme.Size.rowTile)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

extension View {
    /// Trace the outside of the whole control. A scaling transition would
    /// cross its title even if the final outline clears it.
    func guideTouch(_ visible: Bool) -> some View {
        overlay {
            if visible {
                RoundedRectangle(cornerRadius: Theme.Radius.control)
                    .strokeBorder(Theme.ink, lineWidth: Theme.Stroke.strong)
                    // 2 pt of air inside the line for words flush with the control; more would
                    // reach into the neighbouring option.
                    .padding(-Theme.Space.xxs)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transition(.opacity)
            }
        }
    }
}

/// Enter in the new row's own space. The preceding row has already gone.
struct GuideArrival: ViewModifier {
    let animate: Bool
    @State private var landed = false

    func body(content: Content) -> some View {
        content
            .offset(y: animate && !landed ? -Theme.Space.s : Theme.Space.none)
            .opacity(animate && !landed ? Theme.Opacity.hidden : Theme.Opacity.visible)
            .onAppear {
                if animate { withAnimation(Theme.Motion.quick) { landed = true } }
            }
    }
}
