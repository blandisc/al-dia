import CentavoCore
import Foundation
import SwiftData

/// Everything needed to bring a deleted expense back exactly as it was («Deshacer»). Kept as
/// the backup's row, so a field added to `Expense` later comes back too without anyone
/// remembering it here (the place, the Wallet notice and the mark of a repeat once didn't).
struct DeletedExpense: Identifiable {
    let id = UUID()
    let row: BackupExpense
    /// The charge that waits for its payment and only this expense had paid: it went along, and comes back too.
    let charge: Subscription?

    init(_ expense: Expense, charge: Subscription? = nil) {
        row = expense.backedUp
        self.charge = charge
    }

    var merchant: String { row.merchant }
    /// The name «Deshacer» says: the one shown, never the stored «Sin comercio» (2026-11-18:
    /// stored in Spanish, shown translated), which read «You deleted Sin comercio» in English.
    var displayName: String? { row.displayName ?? Expense.shownMerchant(row.merchant) }

    func make() -> Expense? { try? Expense(backup: row) }
}

/// The ledger and the correction under today's figure must undo the very same deletion.
@MainActor
extension DeletedExpense {
    static func take(_ picked: Expense, in context: ModelContext) throws -> DeletedExpense {
        let taken = RecurringExpenses.Deletion(picked, in: context), expense = taken.expense
        let snapshot = DeletedExpense(expense, charge: RepeatSwitch.onlyPaid(by: expense, in: context))
        let gone = PairedSave.Row(expense)
        context.delete(expense)
        try PairedSave.save(context, gone: gone) {
            if let charge = snapshot.charge { SubscriptionBook.remove(charge.id) }
            taken.settle()
        }
        return snapshot
    }

    @discardableResult
    func putBack(in context: ModelContext) throws -> Expense {
        let expense = try Expense(backup: row)
        context.insert(expense)
        try PairedSave.save(context, after: expense) {
            if let charge { SubscriptionBook.restore(charge) }
            RecurringExpenses.answer(putBack: expense)
        }
        return expense
    }
}
