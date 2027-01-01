import Foundation

// Sólo enteros en centavos y calendario gregoriano. Sin CentavoCore ni SwiftData.
struct Line: Equatable {
    var shop: String
    var cents: Int
    var date: Date
    var currency = "MXN"
    var category: String? = "Casa"
    var wallet = false
    var mark: Bool?
    var part: Int?
    var fixed = false

    var counted: Int {
        let included = min(part ?? abs(cents), abs(cents))
        return cents < 0 ? -included : included
    }
}

struct Series {
    var first: Line
    var weekly: Bool
    var day: Int
    var next: Date

    mutating func advance(_ calendar: Calendar) {
        if weekly {
            next = calendar.date(byAdding: .day, value: 7, to: next)!
        } else {
            // El 31 cae el último día de febrero, y vuelve al 31 en marzo.
            let month = calendar.date(byAdding: .month, value: 1, to: next)!
            var parts = calendar.dateComponents([.year, .month, .hour, .minute], from: month)
            parts.day = min(day, calendar.range(of: .day, in: .month, for: month)!.count)
            next = calendar.date(from: parts)!
        }
    }
}

struct Oracle {
    var lines = [Line]()
    var budget = 100_000
    var plans = [Series]()

    mutating func receive(_ line: Line) {
        var entry = line
        if line.wallet && lines.contains(where: {
            $0.wallet && $0.shop == line.shop && $0.cents == line.cents && $0.currency == line.currency
                && abs($0.date.timeIntervalSince(line.date)) <= 300
        }) { entry.mark = true }
        lines.append(entry)
    }

    mutating func settle(_ now: Date, _ calendar: Calendar) {
        for i in plans.indices {
            while plans[i].next <= now {
                var copy = plans[i].first
                copy.date = plans[i].next
                lines.append(copy)
                plans[i].advance(calendar)
            }
        }
    }

    func month(_ now: Date, _ calendar: Calendar) -> Totals {
        var result = Totals()
        let bounds = calendar.dateInterval(of: .month, for: now)!
        for line in lines where line.date >= bounds.start && line.date < bounds.end {
            result.sums[line.currency, default: 0] += line.counted
            guard line.currency == "MXN" else { continue }
            if line.counted != 0 { result.categories[line.category, default: 0] += line.counted }
            result.outside += line.cents - line.counted
            if calendar.isDate(line.date, inSameDayAs: now) { result.today += line.counted }
        }
        for var plan in plans where plan.first.currency == "MXN" {
            while plan.next < bounds.end {
                if plan.next > now { result.reserved += plan.first.counted }
                plan.advance(calendar)
            }
        }
        return result
    }

    struct Totals {
        var sums = ["MXN": 0]
        var categories = [String?: Int]()
        var outside = 0, today = 0, reserved = 0
    }
}
