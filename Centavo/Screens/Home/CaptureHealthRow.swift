import CentavoCore
import SwiftUI

/// Describe what can arrive on this iPhone. Opening a guide is not a connection.
enum CaptureCopy {
    static var waiting: String {
        if ShortcutsVersion.isIOS27 {
            return String(localized: "Abre la guía para terminar. Si ya pagaste, busca «No llega nada».")
        }
        return String(localized: "Abre la guía para terminar. Si ya pagaste acercando el iPhone, busca «No llega nada» en el último paso.")
    }

    static var quiet: String {
        if ShortcutsVersion.isIOS27 { return String(localized: "Si ya pagaste, revisa el atajo y los avisos de Wallet.") }
        return String(localized: "Si pagaste acercando el iPhone, revisa el atajo. Las compras en línea no se anotan solas.")
    }

    static var proveIt: String {
        if ShortcutsVersion.isIOS27 { return String(localized: "Paga algo con Apple Pay para comprobar.") }
        return String(localized: "Paga algo acercando el iPhone para comprobar.")
    }

    static var connectOnce: String {
        if ShortcutsVersion.isIOS27 { return String(localized: "Spendiem puede anotar los pagos que Wallet te notifica en este iPhone.") }
        return String(localized: "Conecta Wallet para anotar pagos al acercar el iPhone a la terminal.")
    }
}

/// The notice under the carousel when the capture needs a look, or once, when the first payment
/// came by itself; nothing while all is well (H8, 2026-12-22). The payments the capture couldn't
/// write down have their own notice above it (`PendingPaymentsPanel`).
struct CaptureHealthRow: View {
    let health: CaptureHealth
    let openGuide: () -> Void
    /// «No uso Wallet»: turns «Avisar si no llegan pagos» off (`WalletWatch.key`), as Ajustes does.
    var ignoreWallet: (() -> Void)?

    @State private var askingOptOut = false

    /// Whether it has anything to say.
    static func shows(_ health: CaptureHealth) -> Bool {
        if case .first = health { return true }
        return !health.isRecent
    }

    /// When it needs attention it is a short sentence and what to do, not a shouted caption.
    private var warning: (title: String, detail: String, icon: String) {
        switch health {
        case .quiet(let days):
            let title = String(localized: "Sin pagos de Wallet desde hace \(days) días")
            return (title, CaptureCopy.quiet, "exclamationmark.circle")
        case .waiting:
            return (String(localized: "Esperando tu primer pago"), CaptureCopy.waiting, "hourglass")
        case .silent:
            return (String(localized: "Aún no llegan pagos de Wallet"), CaptureCopy.quiet, "exclamationmark.circle")
        case .first:
            return (firstTitle, String(localized: "Se anotó en este iPhone."), "checkmark.circle")
        default:
            return (String(localized: "Aún no llegan pagos de Wallet"), CaptureCopy.connectOnce, "exclamationmark.circle")
        }
    }

    /// «Llegó tu primer pago solo: $47.50 en Oxxo», from what the automation saved with the
    /// first one, not the latest (a refund later that day read as the first payment). A first
    /// payment from before that was kept apart has no text: the title goes alone.
    private var firstTitle: String {
        // Put together in the iPhone's language now (`firstText`), not as it was kept.
        let text = CaptureArrival.firstText()
        if text.isEmpty { return String(localized: "Llegó tu primer pago solo") }
        return String(localized: "Llegó tu primer pago solo: \(text)")
    }

    /// «No uso Wallet» under the warnings that ask to connect or check it (2026-11-19): whoever
    /// pays only in cash or by card found the way to quiet them only in Ajustes. Not while
    /// waiting for the first payment, nor once one came.
    private var offersOptOut: Bool {
        guard ignoreWallet != nil else { return false }
        switch health {
        case .never, .silent, .quiet: return true
        case .waiting, .first, .recent: return false
        }
    }

    /// The words of the way to the guide (E5, 2026-12-22): it was only a chevron.
    private var actionTitle: String {
        switch health {
        case .never: String(localized: "Conectar")
        case .waiting: String(localized: "Abrir la guía")
        case .first: String(localized: "Ver la guía")
        default: String(localized: "Revisar")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxs) {
            HStack(alignment: .firstLineCenter, spacing: Theme.Space.m) {
                Image(systemName: warning.icon)
                    .foregroundStyle(Theme.brass)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                    Text(warning.title)
                        .font(.ticket(.bodyStrong))
                        .foregroundStyle(Theme.ink)
                        .alignFirstLineCenter()
                    Text(warning.detail)
                        .font(.ticket(.footnote))
                        .foregroundStyle(Theme.muted)
                    actions
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.Space.m)
        .padding(.top, Theme.Space.m)
        // The actions' 44 pt already bring their own air.
        .padding(.bottom, Theme.Space.xxs)
        .ticketPanel()
        .padding(.top, Theme.Space.xxl)
        .walletOptOut(isAsking: $askingOptOut) { ignoreWallet?() }
    }

    /// Side by side; one under the other with the largest text.
    private var actions: some View {
        AdaptiveStack(spacing: Theme.Space.xxl, stackedSpacing: Theme.Space.none) {
            Button(action: openGuide) {
                Text(actionTitle)
                    .font(.ticket(.footnoteStrong))
                    .foregroundStyle(Theme.brass)
                    .frame(minHeight: Theme.Size.tapTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(warning.title + ". " + actionTitle)
            .accessibilityHint("Abre la guía del atajo")
            .accessibilityIdentifier("salud-captura")
            if offersOptOut {
                Button { askingOptOut = true } label: {
                    Text("No uso Wallet")
                        .font(.ticket(.footnote))
                        .foregroundStyle(Theme.muted)
                        .frame(minHeight: Theme.Size.tapTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Deja de pedirte que conectes Wallet")
                .accessibilityIdentifier("salud-no-uso-wallet")
            }
        }
    }
}

/// «No uso Wallet», asked once before it is done, saying where to turn it back on: the same
/// switch as Ajustes' «Avisar si no llegan pagos» (2026-11-19). On «Hoy»'s warning and on the
/// empty screen's Wallet card.
private struct WalletOptOut: ViewModifier {
    @Binding var isAsking: Bool
    let confirm: () -> Void

    func body(content: Content) -> some View {
        content.alert("¿No usas Wallet?", isPresented: $isAsking) {
            Button("No uso Wallet", action: confirm)
            Button("Seguir con el aviso", role: .cancel) {}
        } message: {
            // «Más › Ajustes» with VoiceOver (`MenuPath`): an alert can't show one and say another.
            Text(MenuPath.forAlert(String(localized: "«Hoy» dejará de pedirte que lo conectes. Para volver a verlo, enciende «Avisar si no llegan pagos» en «··· › Ajustes».")))
        }
    }
}

extension View {
    /// Asks «¿No usas Wallet?» while `isAsking`, and calls `confirm` on «No uso Wallet».
    func walletOptOut(isAsking: Binding<Bool>, confirm: @escaping () -> Void) -> some View {
        modifier(WalletOptOut(isAsking: isAsking, confirm: confirm))
    }
}

/// The payments the capture received and couldn't write down (`UnreadNotice`): how many, and
/// each one with «Anotar» and «Descartar». It stays until the person deals with them; a payment
/// that comes in right after does not take it away (2026-11-11). On «Hoy», with or without
/// expenses. One is shown as it is; several fold under their count and open with a tap.
struct PendingPaymentsPanel: View {
    let pending: [PendingPayment]
    /// «Anotar»: opens the sheet of a new expense for this payment.
    let log: (PendingPayment) -> Void
    let discard: (PendingPayment) -> Void
    let discardAll: (Set<UUID>) -> Void
    let openGuide: () -> Void

    var repeated: [PaymentCorrections.Target] = []
    var primary = CurrencyPreference.current
    var catalog: CategoryCatalog = .empty
    var hasBudget = false
    var correct: (PaymentCorrections.Action) -> Void = { _ in }
    var undoID: UUID?
    var before: String?

    private enum Focus { case first, second, undo }
    @AccessibilityFocusState private var focus: Focus?
    @Environment(\.tapRoom) private var tapRoom
    @State private var offset = 0
    @State private var expanded = false
    @State private var asking: Discard?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    /// In several lines, one action ran into the next.
    private var actionAir: CGFloat { typeSize.isAccessibilitySize ? Theme.Space.m : Theme.Space.none }
    @ScaledMetric(relativeTo: .body) private var glyphWidth: CGFloat = Theme.Size.glyph
    /// One column for the icons of its actions: the envelope is wider and pushed its words out of line.
    @ScaledMetric(relativeTo: .footnote) private var actionIcon: CGFloat = Theme.Size.iconColumnNarrow

    /// What «Descartar» is asked about: one payment, or all of them.
    private enum Discard: Identifiable {
        case one(PendingPayment)
        case all(Set<UUID>)

        var id: String {
            switch self {
            case .one(let payment): payment.id.uuidString
            case .all: "todos"
            }
        }
    }

    private var folds: Bool { pending.count > 1 }
    private var showsList: Bool { !hasBudget && (!folds || expanded || !repeated.isEmpty) }
    /// A notice that didn't read usually means the automation is wired wrong.
    private var hasUnread: Bool { pending.contains { $0.kind == .unread && $0.importReview != true } }

    private var page: PaymentPage {
        PaymentPage(pending: pending.count, repeated: repeated.count, offset: offset)
    }

    var body: some View {
        VStack(spacing: Theme.Space.none) {
            if page.total > 0 {
                panel
            }
            if undoID != nil || (page.total == 0 && before != nil) {
                correctionSummary
            }
        }
        .padding(.vertical, Theme.Space.s)
        .animation(Theme.Motion.animation(Theme.Motion.fold, reduceMotion: reduceMotion), value: page.total)
        .onChange(of: page.total) { _, count in
            offset = 0
            focus = count == 0 ? .undo : .first
        }
        .confirmsRemoval(of: $asking, question: question) { asked in
            switch asked {
            case .one(let payment): discard(payment)
            case .all(let ids): discardAll(ids)
            }
        }
    }

    private var correctionSummary: some View {
        VStack(spacing: Theme.Space.s) {
            if page.total == 0, let before {
                Text("Antes decía \(before).")
                    .font(.ticket(.body))
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .accessibilityIdentifier("cifra-anterior")
            }
            if let undoID {
                Button("Deshacer") { correct(.undo(undoID)) }
                    .font(.ticket(.bodyMedium))
                    .foregroundStyle(Theme.brass)
                    .buttonStyle(.tapTarget)
                    .accessibilityIdentifier("deshacer-correccion")
                    .accessibilityFocused($focus, equals: .undo)
            }
        }
        .padding(Theme.Space.l)
        .movesAsOne()
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: Theme.Space.none) {
            if !hasBudget, !pending.isEmpty, repeated.isEmpty { pendingHeader }
            if hasBudget || showsList {
                ForEach(pending[page.pending]) { payment in
                    row(payment)
                        .movesAsOne()
                }
            }
            ForEach(repeated[page.repeated]) { expense in
                duplicate(expense)
                    .movesAsOne()
            }
            if page.remaining > 0, hasBudget || showsList {
                let title = page.remaining == 1 ? String(localized: "Ver el otro") : String(localized: "Ver los otros \(page.remaining)")
                SecondaryButton(title, identifier: "ver-otros-pagos", alignment: .leading) {
                    offset = page.next
                    focus = .first
                }
                .padding(.bottom, Theme.Space.l)
            }
            if page.start > 0 {
                SecondaryButton("Volver a los primeros", identifier: "volver-primeros-pagos", alignment: .leading) {
                    offset = 0
                    focus = .first
                }
                .padding(.bottom, Theme.Space.l)
            }
            if showsList, !pending.isEmpty {
                if hasUnread || folds { footer.movesAsOne().transition(.unfold) }
                report.movesAsOne().transition(.unfold)
            }
        }
        .labelReservedIconWidth(actionIcon)
        .padding(.horizontal, Theme.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Opening it uncovers the rows as the panel grows: they never run over the chart below.
        .clipped()
        .ticketPanel()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tarjeta-pagos")
    }

    @ViewBuilder private var pendingHeader: some View {
        if folds {
            Button {
                withAnimation(Theme.Motion.animation(expanded ? Theme.Motion.foldAway : Theme.Motion.fold, reduceMotion: reduceMotion)) {
                    expanded.toggle()
                }
            } label: {
                header
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("pagos-pendientes")
            .accessibilityValue(listState)
            .accessibilityHint(listHint)
        } else {
            header
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("pagos-pendientes")
        }
    }

    private var header: some View {
        HStack(alignment: .firstLineCenter, spacing: Theme.Space.m) {
            Image(systemName: "exclamationmark.circle")
                .foregroundStyle(Theme.brass)
                .frame(minWidth: glyphWidth, alignment: .leading)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.Space.xxxs) {
                Text(PendingPayments.title(for: pending))
                    .font(.ticket(.footnoteStrong))
                    .foregroundStyle(Theme.ink)
                    .alignFirstLineCenter()
                Text(lead)
                    .font(.ticket(.detail))
                    .foregroundStyle(Theme.muted)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Theme.Space.s)
            if folds {
                RowChevron(.folds(expanded))
            }
        }
        .padding(.vertical, Theme.Space.m)
        .frame(maxWidth: .infinity, minHeight: Theme.Size.tapTarget, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// Under the count: what to do about them.
    private var lead: String {
        if !folds { return String(localized: "No está en tus gastos. Anótalo o descártalo.") }
        if expanded { return String(localized: "No están en tus gastos. Anótalos o descártalos.") }
        return String(localized: "No están en tus gastos. Toca para verlos.")
    }

    /// Whether the folded list is open, for VoiceOver.
    private var listState: String {
        if expanded { return String(localized: "Lista abierta") }
        return String(localized: "Lista cerrada")
    }

    /// What a tap on the folded header does, for VoiceOver.
    private var listHint: String {
        if expanded { return String(localized: "Oculta los pagos") }
        return String(localized: "Muestra los pagos para anotarlos o descartarlos")
    }

    private func money(_ value: Decimal, _ currency: String?) -> String {
        let iso = CurrencyResolver.isoCode(for: currency, primary: primary)
        if let iso, value == Decimal(NSDecimalNumber(decimal: value).int64Value) {
            return value.formatted(currencyStyle(iso, main: primary).precision(.fractionLength(0)))
        }
        return formatMoney(value, isoCode: iso, label: currency ?? "", main: primary)
    }

    private func detail(name: String, message: String, category: String?, menu: PendingPayment? = nil) -> some View {
        let tile = CategoryIconTile(icon: category.map(catalog.icon(for:)) ?? "tag",
                                    color: category.map(catalog.colors.category), background: Theme.raised)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        let title = Text(name)
            .font(.ticket(.bodyMedium))
            .foregroundStyle(Theme.ink)
            .padding(.trailing, menu == nil ? Theme.Space.none : tapRoom + Theme.Space.s)
        let explanation = paymentMessage(message).foregroundStyle(Theme.muted)

        return Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                    HStack(alignment: .top, spacing: Theme.Space.s) { tile; title }
                    explanation
                }
            } else {
                HStack(spacing: Theme.Space.s) {
                    tile
                    VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                        title
                        explanation
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("detalle-pago")
        // Only the title leaves room for this control. Keep it out of the combined
        // VoiceOver description, and let the second line use the full text column.
        .overlay(alignment: Alignment(horizontal: .trailing, vertical: .firstTextBaseline)) {
            if let menu { options(menu) }
        }
    }

    @ViewBuilder private func paymentMessage(_ message: String) -> some View {
        let text = Text(message).font(.ticket(.callout))
        if typeSize <= .large {
            // At 14 pt the English line needs 269 pt. The closed Duo leaves 262.
            ViewThatFits(in: .horizontal) {
                text.fixedSize()
                Text(message).font(.ticket(.footnote))
            }
        } else {
            text
        }
    }

    private func paymentButton(_ title: LocalizedStringResource, action: @escaping () -> Void) -> some View {
        Button(action: action) { PrimaryButtonLabel(title).fillingControl }
            .ticketProminent()
            // Propose the whole control's minimum to the flexible label. A multiline
            // title can still ask for more, independent of the system's glass insets.
            .frame(minHeight: tapRoom)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ payment: PendingPayment) -> some View {
        let amount = payment.quickAmount(primary: primary)
        let merchant = Expense.shownMerchant(payment.merchant ?? Expense.noMerchant)
        let category = payment.category ?? CategoryMemory.suggestion(for: merchant, rules: UserCatalog.categoryRules,
                                                                     history: [], hidden: catalog.hidden)
        let first = payment.id == pending[page.pending].first?.id
        return VStack(alignment: .leading, spacing: Theme.Space.none) {
            if !first { Perforation() }
            let menu = hasBudget ? payment : nil
            VStack(spacing: Theme.Space.paymentActionGap) {
                if let amount {
                    let price = money(amount.value, amount.currencyMarker)
                    let said = spokenMoney(amount.value, isoCode: amount.currencyMarker, label: price, main: primary)
                    detail(name: "\(merchant) · \(price)", message: Self.detail(payment, quick: true),
                           category: category, menu: menu)
                    paymentButton("Anotar los \(price)") { correct(.log(payment)) }
                        .accessibilityLabel("Anotar \(said) en \(merchant)")
                        .accessibilityIdentifier("anotar-faltante")
                        .accessibilityFocused($focus, equals: first ? .first : .second)
                } else {
                    detail(name: Self.name(payment), message: Self.detail(payment), category: category, menu: menu)
                    paymentButton("Revisar pago") { log(payment) }
                        .accessibilityLabel("Revisar pago de \(Self.name(payment))")
                        .accessibilityHint("Abre la hoja de gasto nuevo")
                        .accessibilityIdentifier("pendiente-anotar")
                        .accessibilityFocused($focus, equals: first ? .first : .second)
                }
            }
            .padding(.top, Theme.Space.l)
            if showsList {
                AdaptiveStack(spacing: Theme.Space.xl) {
                    if amount != nil {
                        SecondaryButton("Revisar pago", identifier: "pendiente-anotar", alignment: .leading) { log(payment) }
                            .accessibilityHint("Abre la hoja de gasto nuevo")
                    }
                    SecondaryButton("Descartar", identifier: "pendiente-descartar", alignment: .leading) { asking = .one(payment) }
                        .accessibilityLabel("Descartar \(Self.name(payment))")
                }
                .padding(.top, Theme.Space.s)
            }
        }
        .padding(.bottom, Theme.Space.l)
    }

    private func options(_ payment: PendingPayment) -> some View {
        Menu {
            Button("Revisar pago") { log(payment) }
            Button("Descartar") { asking = .one(payment) }
            if hasUnread { Button("Revisar el atajo", action: openGuide) }
            if folds {
                Button("Descartar todos") { asking = .all(Set(pending.map(\.id))) }
            }
            ReportButton(identifier: "pendientes-reportar") { Text("Algo no se anotó bien") }
        } label: {
            Image(systemName: "ellipsis")
                .font(.ticket(.bodyMedium))
                .foregroundStyle(Theme.brass)
                .frame(minWidth: Theme.Size.tapTarget, minHeight: Theme.Size.tapTarget, alignment: .trailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("opciones-pago")
        .accessibilityLabel("Opciones de \(Self.name(payment))")
    }

    private func duplicate(_ target: PaymentCorrections.Target) -> some View {
        let expense = target.row
        let name = expense.displayName ?? Expense.shownMerchant(expense.merchant)
        let value = target.amount
        let price = money(value, expense.currencyMarker)
        let iso = CurrencyResolver.isoCode(for: expense.currencyMarker, primary: primary)
        let said = spokenMoney(value, isoCode: iso, label: price, main: primary)
        let first = page.pending.isEmpty && target.id == repeated[page.repeated].first?.id
        return VStack(spacing: Theme.Space.none) {
            if !first { Perforation() }
            VStack(spacing: Theme.Space.paymentActionGap) {
                detail(name: "\(name) · \(price)", message: String(localized: "Se anotó dos veces"), category: expense.category)
                paymentButton("Borrar el repetido") { correct(.remove(target)) }
                    .accessibilityIdentifier("borrar-repetido")
                    .accessibilityLabel("Borrar el repetido de \(said) en \(name)")
                    .accessibilityFocused($focus, equals: first ? .first : .second)
            }
            .padding(.top, Theme.Space.l)
            // The space above and below the words belongs to the tap target.
            Button { correct(.keep(target)) } label: {
                Text("No es repetido")
                    .font(.ticket(.footnoteStrong))
                    .foregroundStyle(Theme.brass)
                    .multilineTextAlignment(.center)
                    .frame(minHeight: tapRoom - Theme.Space.s - Theme.Space.l, alignment: .top)
                    .padding(.top, Theme.Space.s)
                    .padding(.bottom, Theme.Space.l)
            }
            .buttonStyle(.tapTarget)
            .accessibilityIdentifier("no-es-repetido")
        }
    }

    /// What goes for all of them: the way to the guide when a notice didn't read, and
    /// «Descartar todos» when there are several.
    private var footer: some View {
        AdaptiveStack(spacing: Theme.Space.xl) {
            if hasUnread {
                Button(action: openGuide) {
                    LinkActionLabel("Revisar el atajo", systemImage: "wallet.pass", alignment: .leading, fillsWidth: false)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("pendientes-revisar-atajo")
                .accessibilityHint("Abre la guía del atajo")
            }
            if folds { discardAllButton }
        }
        .padding(.vertical, actionAir)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Perforation() }
    }

    var discardAllButton: some View {
        SecondaryButton("Descartar todos", identifier: "pendientes-descartar-todos", alignment: .leading) {
            asking = .all(Set(pending.map(\.id)))
        }
    }

    private var report: some View {
        ReportButton(identifier: "pendientes-reportar") {
            LinkActionLabel("Algo no se anotó bien", systemImage: "envelope", alignment: .leading, fillsWidth: false)
        }
        .buttonStyle(.plain)
        .padding(.vertical, actionAir)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Perforation() }
    }

    private func question(_ asked: Discard) -> TicketQuestion {
        switch asked {
        case .one(let payment):
            TicketQuestion(title: String(localized: "¿Descartar este pago?"), name: Self.name(payment),
                           detail: Self.detail(payment),
                           note: String(localized: "No se anotará en tus gastos. No se puede deshacer."),
                           verb: String(localized: "Descartar"))
        case .all(let ids):
            TicketQuestion(title: String(localized: "¿Descartar los \(ids.count) pagos?"),
                           note: String(localized: "Ninguno se anotará en tus gastos. No se puede deshacer."),
                           verb: String(localized: "Descartar todos"))
        }
    }

    /// A notice that didn't read is quoted, as it arrived; a payment that did is said plainly.
    static func name(_ payment: PendingPayment) -> String {
        let text = payment.display
        if text.isEmpty { return String(localized: "Wallet no envió datos del pago") }
        if payment.kind == .unread { return String(localized: "«\(text)»", comment: "A Wallet notice quoted as it arrived") }
        return text
    }

    /// «Revisa el aviso · hace 2 h», «No se pudo guardar · hace 10 min».
    static func detail(_ payment: PendingPayment, quick: Bool = false, now: Date = AppClock.now,
                       locale: Locale = .current) -> String {
        let date = payment.paymentDate
        let day = MonthNavigator.isSameMonth(date, as: now) ? nil : date.formatted(.dateTime.day().month(.abbreviated).locale(locale))
        if quick || payment.importReview == true {
            let message = quick ? String(localized: "Pagaste y no quedó anotado") : String(localized: "Revisa el pago del CSV")
            return day.map { "\(message) · \($0)" } ?? message
        }
        let when = day ?? AppClock.relative(payment.date, abbreviated: true)
        if payment.kind == .unread { return String(localized: "Revisa el aviso · \(when)") }
        return String(localized: "No se pudo guardar · \(when)")
    }

    /// The whole row in one sentence, for VoiceOver.
    static func spoken(_ payment: PendingPayment) -> String {
        let when = AppClock.relative(payment.date)
        let text = payment.display.isEmpty ? name(payment) : payment.display
        if payment.kind == .unread { return String(localized: "Aviso de Wallet por revisar. \(text), \(when).") }
        return String(localized: "Pago que no se pudo guardar: \(text), \(when).")
    }
}

#Preview("Pagos pendientes") {
    let now = AppClock.now
    return VStack(spacing: Theme.Space.xl) {
        PendingPaymentsPanel(
            pending: [PendingPayment(kind: .unsaved, text: "$120 en Cafetería", date: now.addingTimeInterval(-600))],
            log: { _ in }, discard: { _ in }, discardAll: { _ in }, openGuide: {})
        PendingPaymentsPanel(
            pending: [PendingPayment(kind: .unread, text: "Cafetería", date: now.addingTimeInterval(-7200)),
                      PendingPayment(kind: .unread, text: "Tienda", date: now.addingTimeInterval(-86_400))],
            log: { _ in }, discard: { _ in }, discardAll: { _ in }, openGuide: {})
    }
    .padding(Theme.Space.screen)
    .ticketPreview()
}
