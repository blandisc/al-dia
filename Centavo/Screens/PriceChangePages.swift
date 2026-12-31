import CentavoCore
import SwiftUI

/// The payment came for another amount (FS-5A, 2026-12-31): how much more, and what to expect from now on. The price
/// never changes by itself.
struct PriceChangePage<Payment: View>: View {
    let change: PriceChange
    let subscription: Subscription
    let primary: String
    /// `true`: that amount is the one to expect.
    let answer: (Bool) -> Void
    let notThis: () -> Void
    @ViewBuilder let payment: Payment

    @Environment(\.dynamicTypeSize) private var typeSize

    private func price(_ amount: Decimal) -> String { SubscriptionWords.price(amount, currency: change.currency, main: primary) }

    var body: some View {
        Form {
            PriceHead(subscription: subscription)
            Section {
                VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                    Text(SubscriptionWords.changed(change, rule: subscription.current.repeatRule)).ticketCaption()
                    figure
                        // An amount is never cut: it shrinks, and with the largest type it would to nothing.
                        .dynamicTypeSize(...(typeSize.isAccessibilitySize ? DynamicTypeSize.accessibility1 : .xLarge))
                        .foregroundStyle(Theme.brass)
                    Text("De \(price(change.expected)) a \(price(change.paid))")
                        .font(.ticket(.callout))
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("cuanto-cambio")
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .plainRowInsets()
            }
            Section { payment.evenRow() } header: { Text("¿Fue este pago?").ticketCaption() }
                .listRowBackground(Theme.surface)
            if answersScroll {
                answers
                    // With the space between sections, the gap every other card has under it (`Theme.Space.xl`).
                    .padding(.top, Theme.Space.xl - Theme.Space.s)
                    .listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(EdgeInsets())
            }
        }
        .ticketForm()
        .staysUnderItsBar()
        .startsWithItsHead()
        // Closer: «No es este pago», the only no, was left under the edge of the closed iPhone Duo.
        .listSectionSpacing(answersScroll ? .custom(Theme.Space.s) : .default)
        .bottomBar(isShown: !answersScroll) { answers.cardMargins() }
    }

    /// With large type, a bar of three answers covered the payment they are about: they go after it.
    private var answersScroll: Bool { typeSize >= .xxLarge }

    /// A long one goes in the smaller figure and not shrunk: the big one is trimmed to its size, and shrunk it touched its words.
    private var figure: some View {
        let much = price(change.difference)
        return ViewThatFits(in: .horizontal) {
            Text(much).heroFigure().fixedSize()
            Text(much).font(.ticket(.display)).lineLimit(1).minimumScaleFactor(Theme.MinimumScale.figure)
        }
    }

    private var answers: some View {
        VStack(spacing: Theme.Space.none) {
            Button { answer(true) } label: {
                PrimaryButtonLabel(String(localized: "Sí, y esperar \(price(change.paid)) \(SubscriptionWords.ruleInSentence(subscription.current.repeatRule))"))
            }
            .ticketProminent()
            .accessibilityIdentifier("esperar-nuevo")
            SecondaryButton(String(localized: "Sí, pero seguir con \(price(change.expected))"), identifier: "seguir-igual") { answer(false) }
            Button(action: notThis) { LinkActionLabel("No es este pago") }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("no-es-este")
        }
    }
}

/// It wasn't that payment: what happened then with the charge. Nothing is said of it until it is answered.
struct OtherPaymentPage<Writing: View>: View {
    let change: PriceChange
    let subscription: Subscription
    let primary: String
    let notYet: () -> Void
    let skip: () -> Void
    /// «Anotar $199», once its day is here.
    @ViewBuilder let writing: Writing

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let paid = SubscriptionWords.price(change.paid, currency: change.currency, main: primary)
        Form {
            PriceHead(subscription: subscription)
            Section {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    Text("¿Qué pasó con el cobro?")
                        .font(.ticket(.pageTitle))
                        .foregroundStyle(Theme.ink)
                        .accessibilityAddTraits(.isHeader)
                    NoteText("Los \(paid) siguen en tus gastos, sin juntarse con \(subscription.name).")
                }
                .fixedSize(horizontal: false, vertical: true)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .plainRowInsets()
            }
            writing
            if typeSize.isAccessibilitySize { answers.listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(EdgeInsets()) }
        }
        .ticketForm()
        .staysUnderItsBar()
        .startsWithItsHead()
        .bottomBar(isShown: !typeSize.isAccessibilitySize) { answers.cardMargins() }
    }

    private var answers: some View {
        VStack(spacing: Theme.Space.none) {
            Button(action: notYet) { PrimaryButtonLabel("Todavía no llega") }
                .ticketProminent()
                .accessibilityIdentifier("todavia-no-llega")
            SecondaryButton("Esta vez no se cobró", identifier: "no-se-cobro", action: skip)
        }
    }
}

/// What was left: what is expected now, when it comes next and what was paid. «Deshacer» asks again.
struct PriceAnswerPage: View {
    let answer: PriceAnswer
    let subscription: Subscription
    let ledger: SubscriptionLedger
    let primary: String
    let undo: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    private func price(_ amount: Decimal, _ currency: String) -> String { SubscriptionWords.price(amount, currency: currency, main: primary) }

    private var outcome: String {
        let terms = subscription.current
        guard answer.isNewPrice else { return String(localized: "Sigues esperando \(price(answer.change.expected, answer.change.currency))") }
        return String(localized: "Ahora esperas \(price(answer.change.paid, answer.change.currency)) \(SubscriptionWords.ruleInSentence(terms.repeatRule))")
    }

    var body: some View {
        let paid = ledger.charges.filter(\.isPaid).suffix(Theme.Size.pricePayments).reversed()
        Form {
            PriceHead(subscription: subscription)
            Section {
                Label(outcome, systemImage: "checkmark")
                    .font(.ticket(.body))
                    .foregroundStyle(Theme.good)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("lo-que-esperas")
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .plainRowInsets()
            }
            // With the largest type, right under what it undoes: at the end it was three screens down.
            if typeSize.isAccessibilitySize { takeBack.listRowBackground(Color.clear).listRowSeparator(.hidden).plainRowInsets() }
            if let next = ledger.next(of: subscription) {
                Section {
                    FactRow(title: SubscriptionWords.shortDay(next.date), value: price(next.terms.value, next.terms.currency),
                            figure: answer.isNewPrice ? Theme.brass : Theme.ink)
                } header: {
                    Text("Próximo cobro").ticketCaption()
                }
                .listRowBackground(Theme.surface)
            }
            Section {
                ForEach(Array(paid), id: \.due) { charge in
                    FactRow(title: SubscriptionWords.shortDay(charge.date), value: price(charge.amount, charge.currency), figure: Theme.ink)
                }
            } header: {
                Text("Pagos").ticketCaption()
            }
            .listRowBackground(Theme.surface)
        }
        .ticketForm()
        .staysUnderItsBar()
        .startsWithItsHead()
        .bottomBar(isShown: !typeSize.isAccessibilitySize) { takeBack.cardMargins() }
    }

    /// The whole width: what scrolls under a bar as narrow as its word showed at its sides.
    private var takeBack: some View {
        SecondaryButton("Deshacer", identifier: "deshacer-precio", action: undo).frame(maxWidth: .infinity)
    }
}

/// The charge every page of these is about, without its price: that is what is being asked.
private struct PriceHead: View {
    let subscription: Subscription

    var body: some View {
        let terms = subscription.current
        let when = terms.repeatRule.describe(anchor: terms.first, day: terms.day)
        Section {
            SubscriptionHead(name: subscription.name, icon: subscription.icon,
                             color: Theme.categories[min(max(subscription.color, 0), Theme.categories.count - 1)],
                             detail: when.prefix(1).uppercased() + when.dropFirst())
        }
        // What is asked is right under it, and its payment has to fit over the answers.
        .listSectionSpacing(Theme.Space.s)
    }
}

extension SubscriptionPayment {
    /// Whether `row` is that expense: its place in the list changes with every one that comes.
    @MainActor func isOf(_ row: Expense) -> Bool { row.date == date && row.amount == amount && row.merchant == merchant }
}
