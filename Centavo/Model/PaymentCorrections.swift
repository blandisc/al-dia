import CentavoCore
import Foundation
import SwiftData

/// A button carries the identity and contents it showed. A late tap must never act on a
/// different row, or on a row edited in the meantime on this or another phone.
struct PaymentCorrections {
    struct Target: Identifiable {
        let id: PersistentIdentifier
        let row: BackupExpense
        let amount: Decimal
        private let awaitsPlace: Bool

        init(_ expense: Expense, awaitsPlace: Bool = false) {
            self.awaitsPlace = awaitsPlace
            id = expense.persistentModelID
            row = expense.backedUp
            amount = expense.amount
        }

        func resolve(in context: ModelContext) throws -> Expense? {
            let key = id
            var query = FetchDescriptor<Expense>(predicate: #Predicate { $0.persistentModelID == key })
            query.fetchLimit = 1
            guard let expense = try context.fetch(query).first else { return nil }
            var current = expense.backedUp
            // The editor calls onSave before its asynchronous location fix.
            // Only undo of that insertion can accept a newly supplied place.
            if awaitsPlace, row.latitude == nil, row.longitude == nil, row.placeName == nil,
               current.latitude != nil, current.longitude != nil {
                current.latitude = nil
                current.longitude = nil
                current.placeName = nil
            }
            return current == row ? expense : nil
        }
    }

    enum Action {
        case log(PendingPayment)
        case remove(Target)
        case keep(Target)
        case undo(UUID)
    }

    private enum Change {
        case logged(PendingPayment, Target)
        case deleted(PersistentIdentifier, DeletedExpense)
    }

    private struct Step {
        let id = UUID()
        let before: String?
        let date: Date
        var change: Change
    }

    private var steps: [Step] = []
    var before: String? { steps.first?.before }
    func undoID(now: Date) -> UUID? {
        // The step belongs to the month of the correction, even for an older payment.
        guard let last = steps.last, MonthNavigator.isSameMonth(last.date, as: now) else { return nil }
        return last.id
    }

    /// The normal editor also resolves unread notices. Undo only a plain expense:
    /// creating a recurring plan in the editor is a separate decision.
    mutating func reviewed(_ payment: PendingPayment, expense: Expense, before: String?, now: Date) {
        guard !expense.isFixed else { return }
        if undoID(now: now) == nil { steps.removeAll() }
        let target = Target(expense, awaitsPlace: abs(expense.date.timeIntervalSince(now)) < 15 * 60)
        steps.append(Step(before: before, date: now, change: .logged(payment, target)))
    }

    private mutating func updateLogged(_ id: PersistentIdentifier, to expense: Expense) {
        for index in steps.indices {
            if case .logged(let payment, let target) = steps[index].change, target.id == id {
                steps[index].change = .logged(payment, Target(expense))
            }
        }
    }

    static func canRemove(_ expense: Expense, now: Date) -> Bool {
        expense.modelContext != nil && !expense.isDeleted && expense.maybeRepeated == true &&
            !expense.isFixed && expense.counted > 0 && MonthNavigator.isSameMonth(expense.date, as: now)
    }

    /// Runs synchronously on the same actor as Wallet. Consume the pending ID only after
    /// SwiftData succeeds. A second tap finds neither the ID nor a matching undo step.
    @MainActor
    mutating func apply(_ action: Action, before: String?, primary: String, in context: ModelContext,
                        now: Date = AppClock.now, defaults: UserDefaults = .standard) throws {
        if undoID(now: now) == nil { steps.removeAll() }
        do {
            switch action {
            case .log(let payment):
                guard UnreadNotice.pending(now: now, defaults: defaults).contains(payment),
                      let amount = payment.quickAmount(primary: primary) else { return }
                let expense = try Self.log(payment, amount: amount, primary: primary, in: context, defaults: defaults)
                steps.append(Step(before: before, date: now, change: .logged(payment, Target(expense))))
            case .remove(let target), .keep(let target):
                guard let expense = try target.resolve(in: context), Self.canRemove(expense, now: now) else { return }
                if case .keep = action {
                    // nil means never flagged. Remember «No es repetido» for the month's note.
                    expense.markNotRepeated()
                    try context.save()
                    // Confirming a just-logged payment does not invalidate its undo.
                    updateLogged(target.id, to: expense)
                } else {
                    let deleted = try DeletedExpense.take(expense, in: context)
                    steps.append(Step(before: before, date: now, change: .deleted(target.id, deleted)))
                }
            case .undo(let id):
                guard let step = steps.last, step.id == id else { return }
                switch step.change {
                case .logged(let payment, let target):
                    // Undoing an insertion must leave any pre-existing scheduled charge alone.
                    if let expense = try target.resolve(in: context) {
                        let gone = PairedSave.Row(expense)
                        context.delete(expense)
                        try PairedSave.save(context, gone: gone, notice: .restore(payment, now), noticeDefaults: defaults) {}
                    }
                case .deleted(let oldID, let deleted):
                    let restored = try deleted.putBack(in: context)
                    // The newly logged payment may itself have been marked by CaptureGuard.
                    updateLogged(oldID, to: restored)
                }
                steps.removeLast()
            }
        } catch {
            context.rollback()
            throw error
        }
    }

    private enum Failure: Error { case notSaved }

    @MainActor
    private static func log(_ payment: PendingPayment, amount: ParsedAmount, primary: String,
                            in context: ModelContext, defaults: UserDefaults) throws -> Expense {
        func persist(_ context: ModelContext, _ expense: Expense) throws {
            try PairedSave.save(context, after: expense, notice: .consume(payment.id), noticeDefaults: defaults) {}
        }
        if let row = payment.imported {
            let expense = try Expense(backup: row)
            context.insert(expense)
            try persist(context, expense)
            return expense
        }
        guard let text = payment.amount else { throw Failure.notSaved }
        var result: Expense?
        if payment.fromWallet == true {
            let unpinned = payment.capturedCurrency == "$" && CurrencyPreference.chosen == nil
            let read = unpinned ? ParsedAmount(value: amount.value, currencyMarker: "$") : amount
            _ = try ExpenseRecorder.record(amountText: text, merchant: payment.merchant, card: payment.card,
                                           amount: read, rawNotice: payment.rawNotice, persist: persist, in: context,
                                           primary: unpinned ? nil : primary, now: payment.paymentDate) { result = $0 }
        } else {
            let number = BackupNumber.text(amount.value)
            _ = try ExpenseRecorder.recordByHand(amountText: number, merchant: payment.merchant ?? "",
                                                 card: payment.card, category: payment.category, persist: persist, in: context,
                                                 primary: amount.currencyMarker ?? primary, now: payment.paymentDate) { result = $0 }
        }
        guard let result else { throw Failure.notSaved }
        return result
    }
}
