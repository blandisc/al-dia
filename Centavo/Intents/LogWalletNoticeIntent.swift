import AppIntents
import CentavoCore
import Foundation

/// «Registrar aviso de Wallet»: the action an iOS 27 «Notificación» automation runs for every
/// notification Wallet sends. This can include online purchases.
struct LogWalletNoticeIntent: AppIntent {
    static let title: LocalizedStringResource = "Registrar aviso de Wallet"
    static let description = IntentDescription(
        "Anota la compra de una notificación de Wallet: tarjeta, comercio y monto, en línea o sin contacto."
    )
    static let openAppWhenRun = false

    // Connects itself to the notification the trigger hands over where Atajos allows it.
    @Parameter(title: "Notificación",
               description: "La notificación de Wallet completa, p. ej. «Banco azul · Tienda · MXN 120.00»",
               inputConnectionBehavior: .connectToPreviousIntentResult)
    var notice: String

    /// Wallet puts the merchant in the notification's subtitle, and Atajos leaves the subtitle
    /// out when it hands the notification over as text (seen on the owner's iPhone: only
    /// the card and the amount arrived, without the shop). Connected to
    /// Notificación › Subtítulo, it brings the merchant.
    @Parameter(title: "Comercio",
               description: "El subtítulo de la notificación: en Atajos, toca la burbuja «Notificación» y elige «Subtítulo»")
    var subtitle: String?

    static var parameterSummary: some ParameterSummary {
        // Both on one line, so «Notificación» and «Subtítulo» read as two different things
        // (the owner kept setting the first one to «Subtítulo» too).
        Summary("Registrar \(\.$notice) con comercio \(\.$subtitle)")
    }

    @MainActor
    // Nothing to show: any dialog, even an empty one, made Atajos pop up a sheet with «Listo» after
    // every purchase (owner, 2026-10-22). The expense just appears in the list.
    func perform() async throws -> some IntentResult {
        let text = WalletNotice.joined(notice, subtitle: subtitle)
        guard !WalletNotice.isNonPayment(text) else { return .result() }
        // A store that failed to open earlier in this launch gets one more try before the
        // payment is left pending (`Store.forIntent`).
        let container = Store.forIntent
        // On the widgets before returning: Atajos may suspend the app right after the payment.
        defer { if container != nil { WidgetBridge.refreshAfterIntent() } }
        if let container { _ = try? RecurringExpenses.logDue(in: container.mainContext) }
        // The subtitle goes after the amount, where the reader expects the concept.
        let shop = subtitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let read = WalletNotice.parse(text, knownCards: UserCatalog.sourceNames, subtitle: shop)
        // Not every Wallet notification is a charge (passes, Apple Cash...): skip those quietly,
        // but keep one that looks like a wrong wiring (see `UnreadNotice`) so the app can say so.
        guard let parsed = read else {
            // A notice with a currency next to a figure that couldn't be read is a charge that
            // would vanish in silence (2026-11-02, second audit): always kept to say so.
            let review = WalletNotice.needsReview(text, subtitle: shop) || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            UnreadNotice.note(text, always: review, merchant: shop,
                              justSaved: container.map { UnreadNotice.justSavedShops(in: $0.mainContext) } ?? [])
            return .result()
        }
        // A payment that read stays written down outside the store when the store can't take
        // it (2026-11-11): the error goes to Atajos, where nobody sees it in the background.
        func keepUnsaved() {
            UnreadNotice.noteUnsaved(amount: parsed.amountText, merchant: parsed.merchant, card: parsed.card,
                                     walletAmount: parsed.amount, rawNotice: text)
        }
        guard let container else {
            keepUnsaved()
            throw CaptureError.storeUnavailable
        }
        let context = container.mainContext
        // Whether a payment had ever arrived here, asked before `record` marks this one as
        // arrived: otherwise «Llegó tu primer pago solo» never showed (2026-11-18).
        let arrivedBefore = CaptureArrival.walletKnown()
        // The amount the notice already read, not its text read again (`ExpenseRecorder.record`).
        var expense: Expense?
        let outcome: CaptureOutcome
        do {
            outcome = try ExpenseRecorder.record(amountText: parsed.amountText, merchant: parsed.merchant,
                                                     card: parsed.card, amount: parsed.amount, rawNotice: text,
                                                     in: context) { expense = $0 }
        } catch {
            keepUnsaved()
            throw CaptureError.saveFailed
        }
        // Only what was saved: the owner doesn't want the budget in the notice (2026-10-21).
        switch outcome {
        case .unreadable, .empty:
            UnreadNotice.note(text, always: true, merchant: parsed.merchant, card: parsed.card)
        case .saved(let merchant), .maybeRepeated(let merchant):
            // The notice that brought only this shop's name a moment ago was this payment.
            UnreadNotice.settle(savedIn: [merchant, parsed.merchant ?? ""])
            // The proof the setup guide waits for: it arrived on this iPhone (`CaptureArrival`).
            CaptureArrival.note(amount: parsed.amountText, merchant: merchant, arrivedBefore: arrivedBefore)
        }
        // Where the iPhone is right now, if «Guardar dónde pagas» is on: Wallet keeps its own.
        // After saving, so a slow location never costs a payment.
        if let expense { await ExpenseRecorder.addPlace(to: expense, by: .notice, in: context) }
        return .result()
    }
}
