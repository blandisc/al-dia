import Foundation
import SwiftData
@testable import CentavoCore

struct RandomStream {
    var state: UInt64
    mutating func draw(_ limit: Int) -> Int {
        state &+= 0x9e3779b97f4a7c15
        var n = state
        n = (n ^ (n >> 30)) &* 0xbf58476d1ce4e5b9
        n = (n ^ (n >> 27)) &* 0x94d049bb133111eb
        return Int((n ^ (n >> 31)) % UInt64(limit))
    }
}

enum Op: String, CaseIterable {
    case wallet, manual, again, late, reverse, keep, delete, undo, editAmount, currency, day, category
    case split, exclude, refund, refundWallet, fixed, due, month, zone, budget, backup, restore
    case pending, review, closedBefore, closedAfter, reopen, shopOnly
}

struct Step: Hashable {
    let op: Op
    let n: Int
}

struct Fault: Error, CustomStringConvertible {
    var key: String
    var description: String
    init(_ key: String, _ detail: String = "") { self.key = key; description = key + " " + detail }
}

func money(_ cents: Int) -> Decimal { Decimal(cents) / 100 }

func inventory(_ rows: [BackupExpense]) -> [BackupExpense: Int] {
    Dictionary(grouping: rows, by: { $0 }).mapValues(\.count)
}

@MainActor
final class Walk {
    let box: ModelContainer
    var db: ModelContext
    var expected = Oracle()
    var calendar = Calendar(identifier: .gregorian)
    var now: Date { AppClock.now }
    var waiting = [Line]()
    var openReviews = [String: PendingPayment]()
    var notices = [String]()
    var deleted: (DeletedExpense, Line)?
    var archive: (Data, Oracle)?
    var corrections = PaymentCorrections()
    let defaults = UserDefaults.standard
    var trace = [Step]()

    init(start: Int) throws {
        let domain = Bundle.main.bundleIdentifier!
        precondition(domain.hasPrefix("local.spendiem.azar."))
        defaults.removePersistentDomain(forName: domain)
        defaults.set("MXN", forKey: CurrencyPreference.key)
        defaults.set("1000", forKey: BudgetStore.key)
        RestoreJournal.forget()
        box = try ModelContainer(for: Expense.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        db = ModelContext(box)
        db.autosaveEnabled = false
        zone(0)
        let (year, month, day) = [(2027,12,31), (2028,2,29), (2028,1,30), (2027,12,14), (2028,2,27)][start]
        AppClock.now = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 23, minute: 52))!
    }

    func zone(_ hours: Int) {
        calendar.timeZone = TimeZone(secondsFromGMT: hours * 3600)!
        NSTimeZone.default = calendar.timeZone
        precondition(Calendar.current.timeZone.secondsFromGMT() == hours * 3600)
    }

    func rows() throws -> [Expense] { try db.fetch(FetchDescriptor<Expense>()) }

    func matches(_ row: Expense, _ line: Line) -> Bool {
        row.merchant == line.shop && row.amount == money(line.cents) && row.currencyMarker == line.currency
        && row.category == line.category && row.cameFromWallet == line.wallet && row.maybeRepeated == line.mark
        && row.isFixed == line.fixed && row.countedAmount == line.part.map(money) && row.counted == money(line.counted)
        && (line.fixed ? abs(row.date.timeIntervalSince(line.date)) < 0.001 : row.date == line.date)
    }

    func check() throws {
        let all = try rows()
        var rest = all
        for line in expected.lines {
            guard let index = rest.firstIndex(where: { matches($0, line) }) else {
                let seen = rest.filter { $0.merchant == line.shop }.map(\.backedUp)
                throw Fault(trace.last?.op == .refundWallet ? "signo" : "fila", "\(line) vs \(seen)")
            }
            rest.remove(at: index)
        }
        guard rest.isEmpty else { throw Fault("extra", "\(rest.map(\.backedUp))") }
        let pending = UnreadNotice.pending(now: now)
        guard pending.filter({ $0.kind == .unread }).map(\.text).sorted() == notices.sorted() else {
            throw Fault("aviso", "\(notices) vs \(pending.map(\.text))")
        }
        let unsaved = pending.filter { $0.kind == .unsaved }
        guard unsaved.count == waiting.count, waiting.allSatisfy({ line in
            unsaved.contains { $0.merchant == line.shop && $0.paymentDate == line.date &&
                $0.capturedValue == money(line.cents) && $0.capturedCurrency == line.currency }
        }) else { throw Fault("pendientes", "\(waiting) vs \(unsaved)") }

        let model = expected.month(now, calendar)
        let summary = MonthSummarizer.summarize(all.map(\.asAmount), inMonthOf: now, primary: "MXN")
        let sums = Dictionary(uniqueKeysWithValues: ([summary.primary] + summary.others).map { ($0.label, $0.amount) })
        let categories = Dictionary(uniqueKeysWithValues: summary.categories.map { ($0.category, $0.amount) })
        guard sums == model.sums.mapValues(money), categories == model.categories.mapValues(money),
              summary.outside == money(model.outside) else { throw Fault("suma", "\(model) vs \(summary)") }
        let budget = BudgetStore.amount(from: defaults.string(forKey: BudgetStore.key) ?? "")
        guard budget == money(expected.budget) else { throw Fault("presupuesto", "\(String(describing: budget))") }
        let plans = FixedPlan.saved
        let future = expected.plans.filter { $0.first.date > now }
        guard future.count == plans.count, future.allSatisfy({ series in
            plans.contains { $0.merchant == series.first.shop && $0.firstDate == series.first.date &&
                $0.value == money(series.first.cents) && $0.currency == series.first.currency &&
                $0.category == series.first.category && $0.repeatRule == (series.weekly ? .weeks(1) : .monthly) }
        }) else { throw Fault("planes", "\(future) vs \(plans)") }
        let snapshot = TodayBudget.snapshot(budget: budget, rows: all, originals: all.filter { $0.repeatsMonthly == true },
                                            plans: plans, primary: "MXN", month: now, now: now, mode: .carry,
                                            history: "", subscriptions: [])
        let spent = model.sums["MXN"]!
        let left = expected.budget - spent
        guard snapshot.spent == money(spent), snapshot.spentToday == money(model.today),
              snapshot.reserved == money(model.reserved), let pace = snapshot.pace(at: now),
              pace.remaining == money(left), pace.setAside == money(min(max(0, left), model.reserved)),
              pace.free == money(max(0, left - model.reserved)) else {
            throw Fault("saldo", "\(now) \(model) vs \(snapshot)")
        }
    }

    func reopen() {
        db = ModelContext(box)
        db.autosaveEnabled = false
        openReviews.removeAll()
        deleted = nil
        corrections = PaymentCorrections()
        PairedSave.recover(in: db)
    }

    func settle() throws {
        try RecurringExpenses.logDue(in: db, now: now)
        expected.settle(now, calendar)
    }

    func execute(_ step: Step, _ number: Int) throws {
        let n = step.n, cents = n % 150_000 + 1
        let name = "Nube" + String(UnicodeScalar(65 + number % 26)!) + String(UnicodeScalar(65 + number / 26)!)
        let at = now.addingTimeInterval(Double(number - 45))
        let lines = expected.lines
        let ordinary = lines.indices.filter { !lines[$0].fixed }
        let wallet = ordinary.last { lines[$0].wallet && lines[$0].cents > 0 }
        let marked = ordinary.last { lines[$0].mark == true }
        var op = step.op
        switch op {
        case .keep where marked == nil: op = wallet == nil ? .wallet : .again
        case .again, .late, .reverse, .shopOnly: if wallet == nil { op = .wallet }
        case .editAmount, .currency, .day, .category, .split, .exclude, .refund, .delete:
            if ordinary.isEmpty { op = .manual }
        case .undo where deleted == nil: op = ordinary.isEmpty ? .manual : .delete
        case .review, .closedBefore, .closedAfter: if waiting.isEmpty { op = .pending }
        case .restore where archive == nil: op = .backup
        default: break
        }
        trace.append(Step(op: op, n: n))
        switch op {
        case .wallet, .again, .late, .reverse, .refundWallet:
            var line = Line(shop: name, cents: cents, date: at, currency: n % 3 == 0 ? "USD" : "MXN", category: "Café", wallet: true)
            if [.again, .late, .reverse].contains(op) {
                let previous = lines[wallet!]
                line.shop = previous.shop
                line.cents = previous.cents
                line.currency = previous.currency
                line.date = previous.date.addingTimeInterval(op == .late ? 301 : (op == .reverse ? -30 : 1))
            }
            var rules = CategoryRules()
            rules.learn("Café", for: line.shop)
            let text = "$\(money(line.cents)) \(line.currency)"
            if op == .refundWallet { line.cents *= -1 }
            let raw = op == .refundWallet ? "(\(text))" : text
            _ = try ExpenseRecorder.record(amountText: raw, merchant: line.shop, card: nil, in: db, rules: rules, now: line.date)
            expected.receive(line)
        case .shopOnly:
            let shop = lines[wallet!].shop
            // El aviso retrasado trae su hora original, diez minutos antes de cualquier captura del comercio.
            let date = lines.filter { $0.shop == shop }.map(\.date).min()!.addingTimeInterval(-600)
            UnreadNotice.note(shop, always: true, justSaved: UnreadNotice.justSavedShops(in: db, now: date), now: date)
            notices.append(shop)
        case .manual:
            _ = try ExpenseRecorder.recordByHand(amountText: "\(money(cents))", merchant: name, category: "Casa", in: db, now: at)
            expected.receive(Line(shop: name, cents: cents, date: at))
        case .pending:
            let currency = n.isMultiple(of: 2) ? "USD" : "MXN"
            let amount = ParsedAmount(value: money(cents), currencyMarker: currency)
            UnreadNotice.noteUnsaved(amount: "\(currency) \(money(cents))", merchant: name, card: nil, walletAmount: amount, now: at)
            openReviews[name] = UnreadNotice.pending(now: now).first { $0.merchant == name }
            waiting.append(Line(shop: name, cents: cents, date: at, currency: currency, category: nil, wallet: true))
        case .review, .closedBefore, .closedAfter:
            let line = waiting[n % waiting.count]
            guard let payment = openReviews[line.shop] ?? UnreadNotice.pending(now: now).first(where: { $0.merchant == line.shop }) else { throw Fault("revisión") }
            if op == .review {
                try corrections.apply(.log(payment), before: nil, primary: "MXN", in: db, now: now)
                // Un segundo toque en la misma revisión no puede repetir el alta.
                try corrections.apply(.log(payment), before: nil, primary: "MXN", in: db, now: now)
            } else {
                let row = Expense(amount: money(line.cents), currencyMarker: line.currency, merchant: line.shop, date: line.date, rawAmount: payment.amount)
                db.insert(row)
                _ = try PairedSave.prepare(db, after: row, notice: .consume(payment.id)) {}
                if op == .closedAfter { try db.save() }
                reopen()
            }
            if op != .closedBefore {
                waiting.remove(at: n % waiting.count)
                expected.receive(line)
            }
        case .reopen:
            reopen()
            try settle()
        case .backup:
            let payload = try DailyBackup.snapshot(in: db, now: now, moneyContainer: nil)
            let data = try payload.encoded()
            guard try BackupPayload.decoded(from: data) == payload else { throw Fault("codificación") }
            archive = (data, expected)
        case .restore:
            let (data, model) = archive!
            let payload = try BackupPayload.decoded(from: data)
            try DailyBackup.restore(payload, into: box, money: nil)
            reopen()
            // Las series pueden ganar vencimientos al reabrir. Las demás filas
            // vuelven completas, incluido el texto original y el motivo de exclusión.
            let archived = payload.expenses.filter { $0.repeatsMonthly != true && $0.isRepeat != true }
            let restored = try rows().filter { !$0.isFixed }.map(\.backedUp)
            guard inventory(archived) == inventory(restored) else { throw Fault("restauración") }
            expected = model
            expected.settle(now, calendar)
        case .undo:
            let (taken, line) = deleted!
            let restored = try taken.putBack(in: db)
            guard restored.backedUp == taken.row else { throw Fault("deshacer") }
            expected.lines.append(line)
            deleted = nil
        case .fixed:
            let weekly = n.isMultiple(of: 2)
            var next = calendar.date(byAdding: .day, value: 1, to: now)!
            if !weekly && calendar.component(.day, from: next) < 25 {
                next = calendar.dateInterval(of: .month, for: next)!.end.addingTimeInterval(-1)
            }
            var utc = calendar
            utc.timeZone = TimeZone(secondsFromGMT: 0)!
            next = utc.date(bySettingHour: 12, minute: 0, second: 0, of: next)!
            if next <= now { next.addTimeInterval(86400) }
            let day = calendar.component(.day, from: next)
            let rule = weekly ? RepeatRule.weeks(1) : .monthly
            let plan = FixedPlan(merchant: name, amount: "\(money(cents))", currency: "MXN", category: "Casa",
                                 rule: rule.stored, firstDate: next, day: weekly ? nil : day)
            FixedPlan.save(FixedPlan.saved + [plan])
            let line = Line(shop: name, cents: cents, date: next, fixed: true)
            expected.plans.append(Series(first: line, weekly: weekly, day: day, next: next))
        case .due, .month, .zone:
            if op == .zone { zone(calendar.timeZone.secondsFromGMT() > 0 ? -6 : 9) }
            if op == .month { AppClock.now = calendar.dateInterval(of: .month, for: now)!.end.addingTimeInterval(60) }
            if op == .due { AppClock.now = (expected.plans.map(\.next).min() ?? now.addingTimeInterval(86400)).addingTimeInterval(60) }
            try settle()
        case .budget:
            defaults.set(BudgetStore.stored(money(cents)), forKey: BudgetStore.key)
            expected.budget = cents
        default:
            let i = (op == .keep || op == .delete) ? (marked ?? ordinary.last!) : ordinary[n % ordinary.count]
            guard let row = try rows().first(where: { matches($0, lines[i]) }) else { throw Fault("selección") }
            var line = lines[i]
            switch op {
            case .delete:
                let before = row.backedUp
                let taken = try DeletedExpense.take(row, in: db)
                guard taken.row == before else { throw Fault("borrado") }
                deleted = (taken, expected.lines.remove(at: i))
                return
            case .keep:
                row.markNotRepeated()
                line.mark = false
            case .editAmount:
                guard let read = AmountParser.parseTyped("\(money(cents))") else { throw Fault("edición") }
                row.amount = read.value
                line.cents = cents
            case .currency:
                line.currency = line.currency == "USD" ? "MXN" : "USD"
                row.currencyMarker = line.currency
            case .category:
                row.category = "Viajes"
                line.category = "Viajes"
            case .day:
                row.date = calendar.date(byAdding: .day, value: -1, to: row.date)!
                line.date.addTimeInterval(-86400)
            case .exclude:
                row.markUncounted(.reimbursed)
                line.part = 0
            case .split:
                let share = abs(line.cents) / 2
                row.countedAmount = money(share)
                line.part = share
            case .refund:
                row.amount = -row.amount
                line.cents *= -1
            default: preconditionFailure()
            }
            try db.save()
            expected.lines[i] = line
        }
    }
}
