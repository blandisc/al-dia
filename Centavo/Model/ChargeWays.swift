import CentavoCore
import Foundation
import SwiftData

/// What the person chose for each charge (`Subscription.way`), carried out on the expenses (2026-12-25,
/// `docs/una-decision-por-cobro.md`). The expense that repeats and the plan are only a copy of the choice: iCloud
/// brings them by another road and settles them field by field, and left to themselves a charge ended with no way
/// of being noted, or with two.
enum ChargeWays {
    /// Since when this iPhone misses something the choice says there is. It belongs to this iPhone, and doesn't travel.
    static let key = "respaldo.cobrosPorLlegar"
    /// What is missing may be on its way.
    static let patience: TimeInterval = 86_400

    private static var missing: [String: Date] {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([String: Date].self, from: $0) } ?? [:]
    }

    private static func note(_ all: [String: Date]) {
        guard all != missing else { return }
        guard !all.isEmpty else { return UserDefaults.standard.removeObject(forKey: key) }
        guard let data = try? JSONEncoder().encode(all) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    /// Start waiting immediately. Only retire a clock once its expense is safe.
    final class Waits {
        var finished = Set<String>()

        func confirm() {
            guard !finished.isEmpty else { return }
            note(missing.filter { !finished.contains($0.key) })
        }
    }

    /// Makes the expenses and plans say what was chosen. It never deletes an expense, and twice is as once.
    /// Whether it changed any, for the caller to save.
    static func carryOut(in context: ModelContext, now: Date, calendar: Calendar = .current, pending: Waits = Waits()) throws -> Bool {
        let chosen = Subscription.everyone(SubscriptionBook.stored).filter { $0.way != nil }
        guard !chosen.isEmpty else { pending.finished.formUnion(missing.keys); return false }
        var originals = try context.fetch(FetchDescriptor<Expense>(predicate: #Predicate { $0.repeatsMonthly == true }))
        let ways = chosen.reduce(into: [String: Subscription.Way]()) { $0[$1.id.uuidString] = $1.way }
        let previous = missing
        var waits = previous.filter { $0.key.contains("|") }
        var changed = false
        for one in originals where one.fixedID.flatMap({ ways[$0] }).map({ $0 != .alone }) == true {
            if let id = one.fixedID, ways[id] == Subscription.Way.none {
                if RecurringExpenses.isSaidDeleted(one) { continue }
                // A restored row may arrive before the undo. logDue skips it while the choice is .none.
                // Keep this clock separate from a missing plan and from payments (id|day).
                let stop = "stop:" + id
                let since = min(previous[stop] ?? now, now)
                if now.timeIntervalSince(since) < patience { waits[stop] = since; continue }
            }
            RecurringExpenses.stopRepeating(one)
            changed = true
        }
        originals.removeAll { $0.repeatsMonthly != true }
        let repeating = Set(originals.compactMap(\.fixedID))
        // A plan of one that already repeats, or that no longer does, is a second way.
        let plans = FixedPlan.saved
        let left = plans.filter { plan in
            let id = plan.id.uuidString
            return ways[id].map { $0 == .alone && !repeating.contains(id) } ?? true
        }
        let planned = Set(left.map(\.id.uuidString))
        var new: [FixedPlan] = []
        for one in chosen where one.way == .alone {
            let id = one.id.uuidString
            guard !repeating.contains(id), !planned.contains(id) else { continue }
            let since = previous[id] ?? now
            guard now.timeIntervalSince(since) >= patience else { waits[id] = min(since, now); continue }
            let asked = min(since, whenAsked(one, calendar: calendar) ?? since)
            let result = try takeUp(one, since: since, asked: asked, in: context, calendar: calendar)
            if result == .resumed { changed = true; continue }
            // Turned into a charge on both iPhones, after correcting it on one: it goes on as the other's.
            if result == .missing, isAnother(one, originals: originals, plans: left) { continue }
            var covered = Set(RecurringExpenses.deletedDays(of: id))
            if case .onlyMoved(let days) = result { covered.formUnion(days) }
            if let plan = plan(for: one, after: RecurringExpenses.isFirstDeleted(of: id) ? asked : since,
                               besides: covered, calendar: calendar) { new.append(plan) }
        }
        pending.finished.formUnion(previous.keys.filter { waits[$0] == nil })
        note(previous.merging(waits) { _, new in new })
        if left.count != plans.count || !new.isEmpty { FixedPlan.save(left + new) }
        return changed
    }

    /// The end of the day before the person last said that the app writes it down, or changed its price or how often: from
    /// there on each of its days is owed, and none from before.
    private static func whenAsked(_ one: Subscription, calendar: Calendar) -> Date? {
        guard let chosen = one.chosen else { return nil }
        // A later rename must not skip charges since resuming. Older cards only dated the whole edit.
        return calendar.startOfDay(for: max(chosen, one.termsChanged ?? one.changed ?? chosen)).addingTimeInterval(-1)
    }

    private enum Recovery: Equatable { case resumed, onlyMoved(Set<String>), missing }

    /// The last charge written down of one that no longer has any repeating is the one it goes on from: what came
    /// since it was missed is still to be noted, and nothing before that is noted again.
    ///
    /// `asked`: with the one it went on from here and stopped, nobody asked for it since (the other iPhone hadn't heard of
    /// «Deshacer»), and what came meanwhile was never written down: it is owed too (2026-12-28).
    private static func takeUp(_ one: Subscription, since: Date, asked: Date, in context: ModelContext, calendar: Calendar) throws -> Recovery {
        let id: String? = one.id.uuidString
        let rows = try context.fetch(FetchDescriptor<Expense>(predicate: #Predicate { $0.fixedOf == id }))
        // Never one moved to another day, with others there: the ones to come would fall on that day, and not on their own.
        guard !rows.isEmpty else { return .missing }
        let due = rows.filter { !RecurringExpenses.isMoved($0) }
        // A moved expense covers its original due day, even when the first was deleted.
        guard let last = due.max(by: { ($0.date, $0.fixedID ?? "") < ($1.date, $1.fixedID ?? "") }) else {
            return .onlyMoved(Set(rows.compactMap { RecurringExpenses.named($0)?.day }))
        }
        let through = rows.contains(where: RecurringExpenses.isStopped) ? asked : since
        for row in rows where row !== last && row.fixedID == id { row.fixedID = RecurringExpenses.asCharge(row, of: one.id.uuidString) }
        let rule = one.current.repeatRule
        let day = rule.kind == .months ? one.current.day ?? calendar.component(.day, from: last.date) : nil
        RecurringExpenses.noteTakenUp(last, as: one.id.uuidString)
        // As in `RepeatSwitch.writeAlone`: each iPhone's own, at the same second, is told apart by its hair.
        if !last.cameFromWallet, last.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1) == 0 {
            last.date.addTimeInterval(Double.random(in: RecurringExpenses.tieBreakRange))
        }
        (last.isRepeat, last.fixedOf, last.fixedID) = (nil, nil, id)
        (last.repeatsMonthly, last.repeatRule, last.repeatDay) = (true, rule.stored, day)
        last.repeatsThrough = max(last.date, RecurringSchedule.lastCharge(rule: rule, anchor: last.date, day: day, through: through, calendar: calendar))
        return .resumed
    }

    /// Turned on with one price here and another there, one expense left two choices, and it repeats by one of them:
    /// the other is no charge. Only when it began on that very expense, which its id tells: two of one shop and day
    /// with a price each are two charges, and one was never shown nor noted (2026-12-26, independent review).
    private static func isAnother(_ one: Subscription, originals: [Expense], plans: [FixedPlan]) -> Bool {
        let terms = one.current
        if originals.contains(where: { $0.amount != terms.value && stableID($0.date, $0.merchant, terms.value) == one.id.uuidString }) { return true }
        return plans.contains {
            $0.value != terms.value && Calendar.current.isDate($0.firstDate, inSameDayAs: terms.first) && one.recognizes($0.merchant)
        }
    }

    /// With no expense of it left, from its next day on. `besides`: the days whose charge was deleted by hand.
    private static func plan(for one: Subscription, after since: Date, besides gone: Set<String> = [], calendar: Calendar) -> FixedPlan? {
        let terms = one.current, rule = terms.repeatRule
        let day = rule.kind == .months ? terms.day ?? calendar.component(.day, from: terms.first) : nil
        let coming = (terms.first > since ? [terms.first] : [])
            + RecurringSchedule.upcoming(1 + gone.count, rule: rule, anchor: terms.first, day: day, now: since)
        let next = coming.first { !gone.contains(ChargeName.day(of: $0, calendar: calendar)) }
        guard let next, let first = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: next) else { return nil }
        return FixedPlan(id: one.id, merchant: String(one.name.prefix(ExpenseRecorder.maxMerchantLength)), amount: terms.amount,
                         currency: terms.currency, category: SubscriptionBook.category, rule: rule.stored, firstDate: first,
                         day: day, counts: one.counts)
    }

    /// The ones the app is to write down whose expense hasn't got here: they are shown all the same.
    static func onTheirWay(originals: [Expense], plans: [FixedPlan], now: Date) -> [FixedPlan] {
        let here = Set(originals.compactMap(\.fixedID) + plans.map(\.id.uuidString))
        return Subscription.everyone(SubscriptionBook.stored)
            .filter { $0.way == .alone && !here.contains($0.id.uuidString) && !isAnother($0, originals: originals, plans: plans) }
            .compactMap { plan(for: $0, after: now, calendar: .current) }
    }

    /// The ones still to start as every screen shows and sets them apart: the saved ones and those on their way.
    static func plans(besides originals: [Expense], now: Date) -> [FixedPlan] {
        let saved = FixedPlan.saved
        return saved + onTheirWay(originals: originals, plans: saved, now: now)
    }

    @MainActor static func plan(_ id: UUID, in context: ModelContext) -> FixedPlan? {
        plans(besides: (try? context.fetch(HomeModel.originals)) ?? [], now: AppClock.now).first { $0.id == id }
    }

    /// What was chosen, by the id of the charge.
    static var chosen: [String: Subscription] {
        Subscription.everyone(SubscriptionBook.stored).reduce(into: [:]) { if $1.way != nil { $0[$1.id.uuidString] = $1 } }
    }

    enum Paid { case no, here, onItsWay }

    /// Whether the charge of a day was already paid, as was said while it waited for its payment. With the payment
    /// not here, it is waited for a day, and then the charge is noted: better twice than lost.
    static func paid(_ one: Subscription?, on day: Date, in context: ModelContext, now: Date, calendar: Calendar, pending: Waits = Waits()) -> Paid {
        guard let one, let mark = one.marks[Subscription.dueKey(day, calendar: calendar)] else { return .no }
        // Its payment deleted by hand: what is deleted doesn't come back (2026-12-26, QA).
        if mark.skipped == true || mark.deleted != nil { return .here }
        guard let payment = mark.payment else { return .no }
        let from = payment.date.addingTimeInterval(-1), to = payment.date.addingTimeInterval(1), name = "\(one.id.uuidString)|\(Subscription.dueKey(day, calendar: calendar))"
        let near = (try? context.fetch(FetchDescriptor<Expense>(predicate: #Predicate { $0.date > from && $0.date < to }))) ?? []
        // Another expense of that same second is not the payment: it kept this one from ever being noted (2026-12-26).
        // The payment mark has no currency. Use the terms in force on the due day.
        let due = SavedDay(day, calendar: calendar)
        let currency = one.terms.last { $0.fromDay <= due }?.currency
        let isHere = near.contains {
            if $0.merchant == payment.merchant { return true }
            guard "\($0.amount)" == payment.amount, let currency else { return false }
            return CurrencyResolver.isoCode(for: $0.currencyMarker, primary: CurrencyPreference.current) == currency
        }
        var all = missing
        if isHere { pending.finished.insert(name); return .here }
        let since = all[name] ?? now
        all[name] = since
        note(all)
        guard now.timeIntervalSince(since) >= patience else { return .onItsWay }
        // logDue confirms this only after saving the replacement or its already covered day.
        pending.finished.insert(name)
        return .no
    }

    /// The id of a series that begins on an expense: the same on two iPhones that turn it on without a network.
    ///
    /// Two expenses alike in everything (two children, the same school) are two charges: with one id for both, only one
    /// was noted each month and stopping one stopped both (2026-12-26, independent review). One being written now is
    /// nobody else's, and of two of the same thousandth nothing says which one the other iPhone turned on: each takes its own.
    static func id(from expense: Expense, in context: ModelContext) -> String {
        if expense.persistentModelID.storeIdentifier == nil { return UUID().uuidString }
        // Of one that stopped, it goes on being that one.
        if let own = expense.fixedID, RecurringExpenses.isStopped(expense) || expense.fixedOf == nil, let id = UUID(uuidString: own),
           !SubscriptionBook.saved.contains(where: { $0.id == id }) { return own }
        let second = expense.date.timeIntervalSinceReferenceDate.rounded(.down)
        let amount = PairedSave.Row.text(expense.amount)
        let from = Date(timeIntervalSinceReferenceDate: second - 1), to = Date(timeIntervalSinceReferenceDate: second + 2)
        let near = (try? context.fetch(FetchDescriptor<Expense>(predicate: #Predicate { $0.date > from && $0.date < to }))) ?? []
        let isAlone = !near.contains {
            $0 !== expense && $0.merchant == expense.merchant && PairedSave.Row.text($0.amount) == amount
                && thousandth($0.date) == thousandth(expense.date)
        }
        let id = stableID(expense.date, expense.merchant, expense.amount)
        let same: String? = id
        let holders = (try? context.fetch(FetchDescriptor<Expense>(predicate: #Predicate { $0.fixedID == same || $0.fixedOf == same }))) ?? []
        return isAlone && !holders.contains { $0 !== expense } ? id : UUID().uuidString
    }

    /// Two expenses alike to the instant (from before `moment`, or imported): nothing said which one a charge was paid
    /// with, and half the times the other one showed as already repeating and never got its own (2026-12-26). The one
    /// turned on takes a fraction of its own, in the same second.
    static func tellApart(_ expense: Expense, in context: ModelContext) {
        let date = expense.date, from = date.addingTimeInterval(-0.001), to = date.addingTimeInterval(0.001)
        let near = (try? context.fetch(FetchDescriptor<Expense>(predicate: #Predicate { $0.date > from && $0.date < to }))) ?? []
        guard near.contains(where: { $0 !== expense && $0.merchant == expense.merchant && $0.amount == expense.amount }) else { return }
        let taken = Set(near.map { thousandth($0.date) }), second = Int(date.timeIntervalSinceReferenceDate.rounded(.down)) * 1_000
        let free = (1..<999).filter { one in !taken.contains { abs($0 - second - one) < 2 } }
        guard let own = free.randomElement() else { return }
        expense.date = Date(timeIntervalSinceReferenceDate: (Double(second + own) + 0.5) / 1_000)
    }

    private static func thousandth(_ date: Date) -> Int { Int((date.timeIntervalSinceReferenceDate * 1_000).rounded(.down)) }

    private static func stableID(_ date: Date, _ merchant: String, _ amount: Decimal) -> String {
        StableID.uuid(of: "\(thousandth(date))|\(merchant)|\(PairedSave.Row.text(amount))").uuidString
    }

    /// The moment of an expense written by hand. One picked in the calendar is on the exact minute: written on each
    /// iPhone, two alike were told apart by nothing. In the middle of a thousandth, which iCloud's rounding never crosses.
    static func moment(_ date: Date) -> Date {
        let second = date.timeIntervalSinceReferenceDate.rounded(.down)
        guard date.timeIntervalSinceReferenceDate - second < 0.000_001 else { return date }
        return Date(timeIntervalSinceReferenceDate: second + (Double(Int.random(in: 0..<1_000)) + 0.5) / 1_000)
    }
}
