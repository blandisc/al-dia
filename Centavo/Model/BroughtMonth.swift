import CentavoCore
import Foundation
import SwiftData

/// What a backup brings, to draw it while it is put in place (2026-12-26): how many expenses, and this
/// month's days as «Hoy» will have them. Nothing here is a guess: both are in the file.
struct BroughtMonth: Equatable {
    let expenses: Int
    let days: [KeyMonth.Day]

    @MainActor
    init(_ payload: BackupPayload, now: Date = AppClock.now) {
        expenses = payload.expenses.count
        days = Self.code(of: payload, now: now).map(KeyMonth.Day.all) ?? KeyMonth.Day.unknown(now: now)
    }

    /// Worked out by «Hoy» itself, over the backup's expenses in a store of their own that is never
    /// written: with other sums a day was red here and brass a moment later, in «Hoy».
    @MainActor
    private static func code(of payload: BackupPayload, now: Date) -> MonthCode? {
        func text(_ key: String) -> String { if case .text(let text) = payload.settings[key] { text } else { "" } }
        let calendar = Calendar.current, month = MonthNavigator.bounds(of: now)
        guard let start = calendar.date(byAdding: .month, value: -1, to: month.start), let end = calendar.date(byAdding: .month, value: 1, to: month.end),
              let store = try? ModelContainer(for: Expense.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        else { return nil }
        let context = ModelContext(store)
        context.autosaveEnabled = false
        // A charge may have been paid the month before, or the one after.
        let near = payload.expenses.filter { ($0.date >= start && $0.date < end) || $0.repeatsMonthly == true }
            .compactMap { try? Expense(backup: $0) }.sorted { $0.date > $1.date }
        near.forEach(context.insert)
        // From before there were any: this phone's stay, as when it is put in place.
        let subscriptions = DailyBackup.Settings.isBeforeSubscriptions(payload.settings) ? SubscriptionBook.stored : text(Subscription.key)
        let inputs = MonthInputs(viewed: now, now: now, isCurrent: true, budget: text(BudgetStore.key), history: text(BudgetHistory.key),
                                 plans: text(FixedPlan.key), subscriptions: subscriptions,
                                 currency: CurrencyPreference.resolve(text(CurrencyPreference.key)), mode: text(AllowanceMode.key),
                                 selectedDay: nil, selectedCategory: nil)
        return SubscriptionBook.$brought.withValue(subscriptions) {
            HomeModel.makeNumbers(inputs, rows: near.filter { $0.date >= month.start && $0.date < month.end },
                                  originals: near.filter { $0.repeatsMonthly == true }, in: context).code
        }
    }
}
