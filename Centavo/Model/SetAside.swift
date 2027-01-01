import CentavoCore
import Foundation
import SwiftData

/// What this iPhone took away as a repeat, and what was changed on it by hand, whole (2026-12-25).
///
/// Two iPhones on one account each write the same charge down, and one of the two goes. Which one
/// is agreed; but the one that stays may go too, on the other iPhone, before the news arrives:
/// deleted as well, moved, or replaced by a backup. Then nobody had it. So nothing the app takes
/// away by itself is ever really gone: if its charge is left with none, and no one deleted it by
/// hand, it comes back. Only on this iPhone: each one keeps what it took away.
///
/// Deleting by hand leaves word of it (`AnsweredCharges`), saved with the deletion, but it travels by
/// another road and may arrive later. So it isn't brought back at once: it has to be missed for a whole
/// day. And if the word comes even later, the one that came back goes again.
enum SetAside {
    /// With the backup's own («respaldo.»): it belongs to this iPhone, and doesn't travel.
    static let key = "respaldo.cobrosApartados"
    /// Two iPhones may go more than a month without hearing of each other (2026-12-27).
    private static let keepsFor: TimeInterval = 120 * 86_400
    static let most = 200
    /// How long it has to be missed before it comes back.
    static let patience: TimeInterval = 86_400

    struct Entry: Codable {
        let row: BackupExpense
        /// The charge it was, by its first day (`AnsweredCharges.id`).
        let charge: String
        /// Changed by hand here: it comes back also with another of its charge there, to hand the change over.
        let byHand: Bool
        let at: Date
        /// Since when its charge has none here.
        var missedSince: Date?
        /// The very row that was changed by hand. Its id changes when a series goes on from it, here or on the other
        /// iPhone; the row stays, and while it does nothing is missed (2026-12-26).
        var place: PersistentIdentifier?
    }

    static var entries: [Entry] {
        guard let data = UserDefaults.standard.data(forKey: key), let all = try? JSONDecoder().decode([Entry].self, from: data) else { return [] }
        // One that is being missed waits for the next time the app is open, however late (2026-12-27).
        return all.filter { $0.missedSince != nil || abs($0.at.timeIntervalSinceNow) < keepsFor }
    }

    static func save(_ entries: [Entry]) {
        guard !entries.isEmpty else { return UserDefaults.standard.removeObject(forKey: key) }
        guard let data = try? JSONEncoder().encode(fitting(entries)) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    /// With no room for all, the first to go are the ones whose charge was deleted by hand, and of the same kind the
    /// oldest. The last, what was changed by hand and what is being missed: nobody else may have it (2026-12-27).
    private static func fitting(_ entries: [Entry]) -> [Entry] {
        fittingIndices(entries, limit: most).map { entries[$0] }
    }

    private static func fittingIndices(_ entries: [Entry], limit: Int) -> [Int] {
        guard entries.count > limit else { return Array(entries.indices) }
        let stored = PairedSave.read(AnsweredCharges.key, from: .standard)
        let gone = AnsweredCharges.gone(stored), moved = AnsweredCharges.moved(stored)
        func worth(_ one: Entry) -> Int { one.missedSince != nil ? 3 : one.byHand ? 2 : isDeleted(one, gone: gone, moved: moved) ? 0 : 1 }
        let all = entries.enumerated().map { (index: $0.offset, worth: worth($0.element), at: $0.element.at) }
        let out = Set(all.sorted { ($0.worth, $0.at, $0.index) < ($1.worth, $1.at, $1.index) }.prefix(entries.count - limit).map(\.index))
        return entries.indices.filter { !out.contains($0) }
    }

    /// Its charge was deleted by hand, also said from another time zone.
    static func isDeleted(_ entry: Entry, gone: [String: String?], moved: Set<String>) -> Bool {
        if gone[entry.charge] != nil { return !moved.contains(entry.charge) }
        guard let of = entry.row.fixedOf, let mine = ChargeName(entry.row.fixedID) else { return false }
        return gone.contains { charge, row in
            guard !moved.contains(charge), let its = ChargeName.parts(of: charge), its.of == of else { return false }
            return mine.isSame(day: ChargeName(row)?.day, second: its.second)
        }
    }

    static func entry(_ one: Expense, charge: String, byHand: Bool = false) -> Entry {
        Entry(row: one.backedUp, charge: charge, byHand: byHand, at: .now, place: byHand ? one.persistentModelID : nil)
    }

    /// Deleted by hand. With another one alike left (`charge` is `nil`), only what is of that very row.
    /// `days`: every day it was on. The one a series goes on from takes the id of the series, and what was kept of
    /// it under its own came back a day after it was deleted (2026-12-26).
    static func forget(charge: String?, row: String?, days: Set<String>) {
        if let draft = PairedSave.draft {
            draft.removals.append(.init(charge: charge, row: row, days: days))
            return
        }
        let all = entries, left = all.filter {
            $0.charge != charge && !isSame($0, charge, row) && ($0.row.isRepeat != true || $0.row.fixedID != row) && !isOn(days, $0)
        }
        if left.count != all.count { save(left) }
    }

    private static func isOn(_ days: Set<String>, _ entry: Entry) -> Bool {
        guard !days.isEmpty else { return false }
        return days.contains(entry.charge) || entry.row.fixedOf.map { days.contains(AnsweredCharges.id(of: $0, date: entry.row.date)) } == true
    }

    /// Said from another time zone.
    private static func isSame(_ entry: Entry, _ charge: String?, _ row: String?) -> Bool {
        guard let mine = ChargeName(entry.row.fixedID), let its = charge.flatMap(ChargeName.parts), its.of == entry.row.fixedOf else { return false }
        return mine.isSame(day: ChargeName(row)?.day, second: its.second)
    }

    /// The newest of each row takes the place of the one before; its charge stays the first one it had.
    static func add(_ new: [Entry]) {
        guard !new.isEmpty else { return }
        var all = entries
        for one in new {
            let before = all.firstIndex { $0.row.fixedID == one.row.fixedID && $0.byHand == one.byHand && ((one.row.isRepeat == true && one.row.fixedOf != one.row.fixedID) || $0.row.date == one.row.date) }
            let charge = before.map { all.remove(at: $0).charge }
            all.append(Entry(row: one.row, charge: one.byHand ? charge ?? one.charge : one.charge, byHand: one.byHand, at: one.at, place: one.place))
        }
        save(all)
    }

    /// An automatic deletion needs its own slot. Never evict an earlier deletion to
    /// make room for the next one, even on a second pass before an undo arrives.
    struct Deletions {
        private var pending: [(expense: Expense, copy: Entry)] = []

        mutating func append(_ expense: Expense, charge: String) {
            pending.append((expense, entry(expense, charge: charge)))
        }

        func apply(in context: ModelContext) throws {
            guard !pending.isEmpty else { return }
            let previous = entries
            let room = most - previous.count
            guard room > 0 else { return }
            let selected = fittingIndices(pending.map(\.copy), limit: room)
            let data = try JSONEncoder().encode(previous + selected.map { pending[$0].copy })
            UserDefaults.standard.set(data, forKey: key)
            guard UserDefaults.standard.data(forKey: key) == data else { return }
            for index in selected {
                context.delete(pending[index].expense)
            }
        }
    }
}

extension RecurringExpenses {
    private static func isStillHere(_ place: PersistentIdentifier?, in context: ModelContext) -> Bool {
        guard let place else { return false }
        return (try? context.fetch(FetchDescriptor<Expense>(predicate: #Predicate { $0.persistentModelID == place })))?.isEmpty == false
    }

    /// The due day travels with a named charge, even after a move. Older rows
    /// only have a second. Keep both lookups and let isOne decide near matches.
    private struct RecoveryIndex {
        var byID: [String: [Expense]] = [:]
        var series = Set<String>()
        var present = Set<String>()
        var charges = Set<String>()
        private var days: [String: [String: [Expense]]] = [:]
        private var times: [String: [Int: [Expense]]] = [:]

        init(_ all: [Expense]) {
            for row in all {
                let due = named(row)
                if let id = row.fixedID {
                    byID[id, default: []].append(row)
                    if row.repeatsMonthly == true || row.fixedOf == id { series.insert(id) }
                    present.insert(AnsweredCharges.id(of: id, date: row.date))
                    if let due { present.insert(AnsweredCharges.id(of: id, date: due.due)) }
                }
                guard let of = row.fixedOf else { continue }
                series.insert(of)
                present.insert(AnsweredCharges.id(of: of, date: row.date))
                // Same identity as chargeID: only copies, by the original due second even after a move.
                guard row.isRepeat == true else { continue }
                let charge = AnsweredCharges.id(of: of, date: due?.due ?? row.date)
                charges.insert(charge)
                present.insert(charge)
                if let due { days[of, default: [:]][due.day, default: []].append(row) }
                let slot = Self.slot(due?.due ?? row.date)
                times[of, default: [:]][slot, default: []].append(row)
            }
        }

        private static func slot(_ date: Date) -> Int {
            Int((date.timeIntervalSinceReferenceDate / RecurringSchedule.sameChargeWindow).rounded(.down))
        }

        /// Exact matches need no temporary SwiftData model. Older rows and
        /// nearby times still go through the full comparison below.
        func covers(_ charge: String, of series: String, id: String) -> Bool {
            if charges.contains(charge) { return true }
            guard let due = ChargeName(id) else { return false }
            return days[series]?[due.day] != nil
        }

        func contains(_ one: Expense, of series: String, matching: (Expense) -> Bool = { _ in true }) -> Bool {
            let due = named(one)
            func matches(_ row: Expense) -> Bool { isOne(row, one, loosely: true) && matching(row) }
            if let due, days[series]?[due.day]?.contains(where: matches) == true { return true }
            let slot = Self.slot(due?.due ?? one.date)
            return (slot - 1...slot + 1).contains { times[series]?[$0]?.contains(where: matches) == true }
        }
    }

    /// Before anything else is looked at: what was set aside and is missed (`SetAside`). Each comes back
    /// once; the ones that come back and are not needed go again as any other repeat, and are set aside again.
    static func bringBack(in context: ModelContext, answers: String, now: Date) throws -> Bool {
        let entries = SetAside.entries
        guard !entries.isEmpty else { return false }
        let all = try context.fetch(FetchDescriptor<Expense>(predicate: #Predicate { $0.repeatsMonthly == true || $0.isRepeat == true }))
        let index = RecoveryIndex(all)
        let rows = index.byID.keys
        let plans = Set(FixedPlan.saved.map(\.id.uuidString))
        let gone = AnsweredCharges.gone(answers), moved = AnsweredCharges.moved(answers), originals = AnsweredCharges.originals(answers)
        let said = AnsweredCharges.days(answers)
        // One of two was deleted, but the day still has a charge.
        func isLeft(_ date: Date, of id: String) -> Bool {
            let day = AnsweredCharges.id(of: id, date: date)
            return said[day] != nil && gone[day] == nil
        }
        // Deleted by hand, whatever day it was on.
        let deleted = Set(gone.filter { !moved.contains($0.key) }.compactMap(\.value))
        // Series whose last one, deleted, had been moved from another day.
        let wasMoved = Set(gone.compactMap { charge, row -> String? in
            guard let of = ChargeName.parts(of: charge)?.of, !moved.contains(charge), isWhole(row, of) else { return nil }
            return of
        })
        var handed = false
        var left: [SetAside.Entry] = [], back: [Expense] = [], covered = Set<String>()
        for entry in entries.sorted(by: { ($0.byHand ? 0 : 1, $0.row.fixedID ?? "") < ($1.byHand ? 0 : 1, $1.row.fixedID ?? "") }) {
            guard let id = entry.row.fixedID else { continue }
            if !entry.byHand, entry.row.isRepeat == true, entry.row.repeatsMonthly != true,
               let of = entry.row.fixedOf, of != id, !deleted.contains(id), originals[of]?.isGone != true,
               index.covers(entry.charge, of: of, id: id) {
                // Keep both checks from Expense(backup:) even when we can skip creating the model.
                guard entry.row.amountValue != nil, entry.row.countedValue != nil else { continue }
                var kept = entry
                kept.missedSince = nil
                left.append(kept)
                continue
            }
            guard let one = try? Expense(backup: entry.row) else { continue }
            let isMissed: Bool
            if one.repeatsMonthly == true || isStopped(one) {
                // Deleted by hand: not missed. Kept all the same, as the one who deleted it may have touched it again
                // since, and word of that comes later (Torre, 2026-12-27).
                if let note = originals[id], note.isGone, FixedTwins.isSame(note.date, one.date) || !isLeft(one.date, of: id) {
                    if !entry.byHand { var entry = entry; entry.missedSince = nil; left.append(entry) }
                    continue
                }
                // Corrected on both, the last one said rules (`resolveTwins`).
                if entry.byHand, let note = originals[id], !FixedTwins.isSame(note.date, one.date) { continue }
                let there = (index.byID[id] ?? []).filter { $0.repeatsMonthly == true || $0.fixedOf == id }
                let says = there.contains { words($0) == words(one) } || there.contains { FixedTwins.isSame($0.date, one.date) }
                // The other iPhone's own is the one that stays: it says what was written by hand, and goes on or
                // stays stopped as it is (2026-12-25, one that was stopped came back repeating).
                if entry.byHand, !says, let stays = there.first(where: { FixedTwins.areTwins($0.date, one.date) }) {
                    if !stays.cameFromWallet { handOver(one, to: stays) }
                    handed = true
                    continue
                }
                if there.isEmpty {
                    // Deleted by hand once another was the one its series went on from: only its day says so (2026-12-27, it came back).
                    let day = AnsweredCharges.id(of: id, date: one.date)
                    isMissed = !plans.contains(id) && (gone[day] == nil || moved.contains(day))
                } else {
                    // The series goes on from another of its charges (`RepeatSwitch`), and the one of this day is
                    // nowhere: it comes back as that charge, never as a second start (2026-12-25).
                    let day = AnsweredCharges.id(of: id, date: one.date)
                    // Started by itself, it is the first of the series on that day, whatever its hour (2026-12-26).
                    let itself = ChargeName(asCharge(one))?.day
                    isMissed = !entry.byHand && gone[day] == nil
                        && !there.contains { itself == ChargeName.day(of: $0.date, calendar: .current) }
                        && !index.present.contains(day)
                    if isMissed {
                        stopRepeating(one)
                        one.fixedID = ChargeName(due: one.date, own: UUID().uuidString, calendar: .current).id
                    }
                }
            } else {
                guard let of = one.fixedOf else { continue }
                if deleted.contains(id) { continue }
                // Its charge was deleted by hand: not missed. Kept all the same: «Deshacer» puts it back, and word of that
                // comes later. Put back itself, what is deleted is the other iPhone's own, from another time zone.
                if SetAside.isDeleted(entry, gone: gone, moved: moved), !isPutBack(one, gone: gone, said: said) {
                    if !entry.byHand { var entry = entry; entry.missedSince = nil; left.append(entry) }
                    continue
                }
                // Deleted on the other iPhone when it was the one the series went on from.
                // Moved before, the days it was due on say it (`SetAside.isDeleted`). If not, the day it had, also from another time zone.
                if let note = originals[of], note.isGone, !wasMoved.contains(of), !isLeft(note.date, of: of) {
                    if [entry.charge, AnsweredCharges.id(of: of, date: one.date)].contains(AnsweredCharges.id(of: of, date: note.date)) { continue }
                    let day = ChargeName.day(of: note.date, calendar: .current), second = Int(note.date.timeIntervalSinceReferenceDate.rounded(.down))
                    if ChargeName(id)?.isSame(day: day, second: second) == true { continue }
                }
                let mover = moved.contains(entry.charge) ? gone[entry.charge] ?? nil : nil
                let coveredHere: Bool
                if entry.byHand {
                    coveredHere = index.contains(one, of: of) {
                        words($0) == words(one) && (named(one) == nil || abs($0.date.timeIntervalSince(one.date)) < 2)
                    }
                } else {
                    coveredHere = index.charges.contains(entry.charge) || mover.map(rows.contains) == true || index.contains(one, of: of)
                }
                // Its own row is now the one the series goes on from (`RepeatSwitch`), with an id that isn't its own.
                // One started by itself went for the first of its series on that day, whatever its hour (2026-12-26).
                let startedOn = seriesOnceIts(id) == of ? ChargeName(id)?.day : nil
                let isFirst = (index.byID[of] ?? []).contains {
                    abs($0.date.timeIntervalSince(one.date)) < 1 || startedOn == ChargeName.day(of: $0.date, calendar: .current)
                }
                // Corrected again since, once it was known by another id: that is what it says now (2026-12-26).
                let isOld = entry.byHand && entries.contains {
                    $0.byHand && $0.at > entry.at && $0.row.fixedOf == of && abs($0.row.date.timeIntervalSince(one.date)) < 1
                        && $0.row.fixedID.map(rows.contains) == true
                }
                // Deleting the one a series goes on from ends the series, not what was already noted before it: nobody
                // deleted that one, and it was lost for good (2026-12-27).
                let isBefore = originals[of].map { one.date < $0.date } == true
                // Nor the other one of its same day, that stays (`isLeft`), with nothing else of its series here (2026-12-28).
                let isOfTwo = originals[of].map { entry.charge == AnsweredCharges.id(of: of, date: $0.date) && isLeft($0.date, of: of) } == true
                let goesOn = originals[of]?.isGone != true || index.series.contains(of) || plans.contains(of)
                isMissed = !rows.contains(id) && !isFirst && !isOld && (goesOn || isBefore || isOfTwo) && !coveredHere
            }
            var entry = entry
            guard isMissed, !isStillHere(entry.place, in: context) else { entry.missedSince = nil; left.append(entry); continue }
            let since = min(entry.missedSince ?? now, now)
            entry.missedSince = since
            guard now.timeIntervalSince(since) >= SetAside.patience, covered.insert(entry.charge).inserted else { left.append(entry); continue }
            back.append(one)
        }
        guard !back.isEmpty || handed else {
            if left.count != entries.count || left.map(\.missedSince) != entries.map(\.missedSince) { SetAside.save(left) }
            return false
        }
        // Two iPhones may each bring back the same one: with ids of their own, one stays.
        let corrected = AnsweredCharges.corrected(answers)
        let noted = back.filter { one in named(one) != nil && one.fixedID.map(corrected.contains) == true }
        back.forEach(rename)
        // The first of a series too, with its own hair of a second: at the same exact moment nobody can tell which
        // of the two stays, and both did (2026-12-25).
        let firsts = back.filter { !$0.cameFromWallet && ($0.repeatsMonthly == true || isStopped($0)) }
        for one in firsts {
            one.date.addTimeInterval(Double.random(in: tieBreakRange))
            if let through = one.repeatsThrough { one.repeatsThrough = max(through, one.date) }
        }
        back.forEach(context.insert)
        do { try context.save() } catch { context.rollback(); throw error }
        // Once they are in: closed in between, they would come back twice, and one would go.
        SetAside.save(left)
        noted.forEach(noteCorrection)
        let changedHere = Set(entries.filter(\.byHand).compactMap(\.row.fixedID))
        for one in firsts where one.fixedID.map(changedHere.contains) == true { noteCorrected(original: one) }
        return true
    }
}
