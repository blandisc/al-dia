import Foundation

/// Two phones' lists of subscriptions made one (2026-12-24): changed with no network, the last list
/// to arrive replaced the other whole, and what was said on that phone was gone without a word.
///
/// Subscription by subscription, over the saved text and not what this version reads of it, so what
/// a newer one wrote travels too. The result is the same whichever phone does it.
public enum SubscriptionMerge {
    private typealias Item = [String: Any]
    /// Whether it is still charged has its own date (`settled`): a new price on one phone never
    /// brings back what the other cancelled.
    private static let state = ["untilDay", "settled", "deleted", "way", "chosen"]

    /// Both must be lists (`LenientList.isList`). Plain items (the payments that are not a
    /// subscription) are all kept, once.
    public static func merge(_ one: String, _ other: String) -> String {
        var items: [String: Any] = [:]
        for element in elements(one) + elements(other) {
            guard let item = element as? Item, let id = item["id"] as? String else {
                items["~" + text(element)] = element
                continue
            }
            items[id] = (items[id] as? Item).map { merge($0, item) } ?? item
        }
        return text(items.keys.sorted().compactMap { items[$0] })
    }

    /// The same list written one single way, to tell whether two say the same.
    public static func canonical(_ stored: String) -> String { merge(stored, "") }

    /// What a restored backup leaves: its subscriptions, and the ones there were as no longer repeating, or the
    /// other phone would bring them back. Restoring chooses the way of each one again, last of all: every one keeps
    /// its id, which is what its expenses are known by, and nothing said before wins over it (2026-12-25).
    /// Those the backup had as deleted stay so: one that is now noted by itself keeps there its symbol and color
    /// (`Subscription.looks`), and a new phone has them nowhere else. `alone`: the ones the backup brings back
    /// written down by the app, by id. `staying`: they aren't the backup's, from before there were any.
    public static func restoring(_ backup: String, over previous: String, alone: Set<String> = [], staying: Bool = false, now: Date = .now) -> String {
        let before = Dictionary(elements(previous).compactMap { one in (one as? Item).flatMap { item in (item["id"] as? String).map { ($0, item) } } },
                                uniquingKeysWith: { $1 })
        func isWaiting(_ item: Item) -> Bool { (item["way"] as? String).map { $0 == "payment" } ?? (item["deleted"] as? Bool != true) }
        func chosen(_ item: Item, id: String, in backup: Bool) -> Item {
            var item = checked(item)
            let known = [item, before[id] ?? [:]]
            func later(_ key: String) -> Double {
                max(now.timeIntervalSinceReferenceDate, known.compactMap { ($0[key] as? NSNumber)?.doubleValue }.max().map { $0 + 1 } ?? 0)
            }
            // On its way when the backup was made, its expense isn't in it: it goes on being on its way.
            let wasAlone = backup && item["way"] as? String == "alone"
            let way = alone.contains(id) || wasAlone ? "alone" : backup && isWaiting(item) ? "payment" : "none"
            (item["way"], item["chosen"]) = (way, later("chosen"))
            if way != "payment" || known.contains(where: { $0["deleted"] as? Bool == true }) { item["deleted"] = true }
            if backup {
                let restored = later("changed")
                (item["changed"], item["settled"]) = (restored, later("settled"))
                if item["terms"] != nil {
                    item["termsChanged"] = restored
                    item["datedAt"] = restored
                }
                if item["name"] != nil { item["detailsChanged"] = restored }
                if var marks = item["marks"] as? Item {
                    // The backup predates an answer still on the other phone.
                    for key in (before[id]?["marks"] as? Item ?? [:]).keys where marks[key] == nil {
                        marks[key] = ["rejected": []]
                    }
                    item["marks"] = marks.mapValues { value -> Any in
                        guard var mark = value as? Item else { return value }
                        mark["changed"] = restored
                        return mark
                    }
                }
            }
            return item
        }
        let back = elements(backup).compactMap { element -> Any? in
            guard let item = element as? Item, let id = item["id"] as? String else { return element }
            return chosen(item, id: id, in: true)
        }
        let kept = Set(back.compactMap { ($0 as? Item)?["id"] as? String })
        let gone = elements(previous).compactMap { element -> Any? in
            guard let item = element as? Item, let id = item["id"] as? String, !kept.contains(id) else { return nil }
            // Written down by the app and not in the backup, it went with its expense.
            let stays = staying && !alone.contains(id) && item["way"] as? String != "alone"
            return stays ? item : chosen(item, id: id, in: staying && alone.contains(id))
        }
        return text(back + gone)
    }

    /// A phone that dates only the card may have copied stale field dates.
    /// Read just those cards through the same check as the app, keeping unknown keys.
    private static func checked(_ item: Item) -> Item {
        guard let stamp = item["datedAt"] as? NSNumber, stamp != item["changed"] as? NSNumber,
              let data = try? JSONSerialization.data(withJSONObject: item),
              let card = try? JSONDecoder().decode(Subscription.self, from: data) else { return item }
        var result = item
        result["termsChanged"] = card.termsChanged?.timeIntervalSinceReferenceDate
        result["detailsChanged"] = card.detailsChanged?.timeIntervalSinceReferenceDate
        result["datedAt"] = item["changed"]
        result["datedTerms"] = card.datedTerms
        result["datedDetails"] = card.datedDetails
        return result
    }

    private static func merge(_ one: Item, _ other: Item) -> Item {
        // Alike in everything else, by its marks too: each phone took its own for the newer, and they answered
        // each other forever (2026-12-25).
        func said(_ item: Item) -> String {
            text(item.filter { !state.contains($0.key) && $0.key != "marks" }) + text(item["marks"] as? Item ?? [:])
        }
        let left = said(one), right = said(other)
        let isOnesContent = rank(one, "changed", then: left) >= rank(other, "changed", then: right)
        let latest = isOnesContent ? one : other
        let newer = checked(latest), older = checked(isOnesContent ? other : one)
        var merged = newer.filter { !state.contains($0.key) }
        // A price and each answer can change independently of the rest of the card.
        // Older lists only dated the card. Break ties by the field itself on both phones.
        func date(_ value: Any?, in item: Item) -> Double {
            (value as? NSNumber)?.doubleValue ?? rank(item, "changed", then: "").0
        }
        // Answering a charge does not edit its name, appearance or inclusion in the budget.
        if date(older["detailsChanged"], in: older) > date(newer["detailsChanged"], in: newer) {
            for key in ["name", "color", "icon", "counts"] { merged[key] = older[key] }
            merged["datedDetails"] = older["datedDetails"]
            merged["detailsChanged"] = date(older["detailsChanged"], in: older)
            if older["name"] as? String != newer["name"] as? String { merged["merchants"] = older["merchants"] }
        }
        // Noted by itself, it says no symbol: the one it has waiting for its payment stays.
        if merged["icon"] as? String == "", let source = [newer, older].first(where: { !($0["icon"] as? String ?? "").isEmpty }) {
            (merged["icon"], merged["color"]) = (source["icon"], source["color"])
        }
        let first = date(older["termsChanged"], in: older), second = date(newer["termsChanged"], in: newer)
        if let terms = older["terms"], first > second || (first == second && text(terms) > text(newer["terms"] ?? [])) {
            merged["terms"] = terms
            merged["termsChanged"] = first
            merged["datedTerms"] = older["datedTerms"]
        }
        // What was said of each charge, from both phones. For the same charge the newer
        // answer wins, even if the other phone edited the card later (2026-12-31).
        var marks = newer["marks"] as? Item ?? [:]
        for (key, value) in older["marks"] as? Item ?? [:] {
            guard var mark = value as? Item else {
                if marks[key] == nil { marks[key] = value }
                continue
            }
            let prior = date(mark["changed"], in: older)
            if let current = marks[key] as? Item {
                let latest = date(current["changed"], in: newer)
                // Equal dates: adding the missing date to a legacy answer
                // must not reverse the tie the next time the phones meet.
                func answer(_ value: Item) -> String { text(value.filter { $0.key != "changed" }) }
                guard prior > latest || (prior == latest && answer(mark) > answer(current)) else { continue }
            }
            // A legacy answer carried into a newer card still has its original date.
            mark["changed"] = prior
            marks[key] = mark
        }
        merged["marks"] = marks
        // A confirmed payment teaches its merchant even when the other phone
        // renamed the subscription. Only retain names learned by a surviving answer.
        if var names = merged["merchants"] as? [String] {
            let known = Set((newer["merchants"] as? [String] ?? []) + (older["merchants"] as? [String] ?? []))
            let paid = marks.values.compactMap { (($0 as? Item)?["payment"] as? Item)?["merchant"] as? String }
            names += known.intersection(paid).subtracting(names).sorted()
            merged["merchants"] = names
        }
        // With the same date (or none, a list from before this), the one that stopped.
        let isOnesState = rank(one, "settled", then: one["untilDay"] as? String ?? "")
            >= rank(other, "settled", then: other["untilDay"] as? String ?? "")
        for (key, value) in isOnesState ? one : other where state.contains(key) { merged[key] = value }
        if [one, other].contains(where: { $0["deleted"] as? Bool == true }) { merged["deleted"] = true }
        // The last way chosen, whatever else was changed where. A phone from before this drops it: never the winner.
        let isOnesWay = wayRank(one) >= wayRank(other)
        for key in ["way", "chosen"] { merged[key] = (isOnesWay ? one : other)[key] }
        // The other one is as new or newer, and may have lost the way in a version that knows of none: newer than it,
        // that version keeps both, instead of the two writing over each other forever (2026-12-25).
        let without = isOnesWay ? other : one, with = isOnesWay ? one : other
        let theirs = rank(without, "changed", then: "").0
        if merged["way"] != nil, wayRank(without) != wayRank(with), theirs >= rank(with, "changed", then: "").0 {
            merged["changed"] = theirs + Subscription.hair
        }
        // At equal dates the previous app chooses the lexicographically larger
        // card. Don't let it send the unmerged price or answers back forever.
        if said(merged) < (isOnesContent ? left : right), merged["changed"] as? NSNumber == newer["changed"] as? NSNumber {
            merged["changed"] = date(nil, in: newer) + Subscription.hair
        }
        if merged["datedAt"] != nil {
            merged["datedAt"] = merged["changed"]
        }
        return merged
    }

    private static func wayRank(_ item: Item) -> (Double, Int) {
        guard let way = item["way"] as? String else { return (-.greatestFiniteMagnitude, 0) }
        return ((item["chosen"] as? NSNumber)?.doubleValue ?? 0, way == "payment" ? 3 : way == "alone" ? 2 : 1)
    }

    private static func rank(_ item: Item, _ date: String, then tie: String) -> (Double, String) {
        ((item[date] as? NSNumber)?.doubleValue ?? 0, tie)
    }

    private static func elements(_ stored: String) -> [Any] {
        (try? JSONSerialization.jsonObject(with: Data(stored.utf8), options: [.fragmentsAllowed])) as? [Any] ?? []
    }

    private static func text(_ value: Any) -> String {
        let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed, .withoutEscapingSlashes])
        return data.map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }
}
