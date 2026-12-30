import CentavoCore
import SwiftData
import XCTest
@testable import Centavo

/// Tres causas que encontró el probador (2026-12-26): uno borrado volvía, uno cambiaba de día al ir de semana a mes y de
/// regreso, y la copia de otro iPhone se tomaba por otro pago. Con cobros de hoy y con los que escribió la 454, que no
/// dicen en su identificador de qué día eran.
@MainActor
final class ChargeCausesTests: XCTestCase {
    private let keys = [AnsweredCharges.key, SetAside.key, ChargeWays.key, RecurringExpenses.retiredKey, FixedPlan.key, FixedPlan.removedKey,
                        Subscription.key, Subscription.dismissedKey]
    private var saved: [String: Any] = [:]
    private var context: ModelContext!
    private var container: ModelContainer!
    private let calendar = Calendar.current

    override func setUp() async throws {
        for key in keys { saved[key] = UserDefaults.standard.object(forKey: key) }
        try clean()
    }

    override func tearDown() async throws {
        for key in keys {
            if let value = saved[key] { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        saved = [:]
    }

    private func clean() throws {
        for key in keys { UserDefaults.standard.removeObject(forKey: key) }
        container = try ModelContainer(for: Expense.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        context = ModelContext(container)
        context.autosaveEnabled = false
    }

    private func at(_ month: Int, _ day: Int, _ hour: Int = 9, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    private func rows() throws -> [Expense] {
        try context.fetch(FetchDescriptor<Expense>(sortBy: [SortDescriptor(\.date), SortDescriptor(\.fixedID)]))
    }

    private func on(_ date: Date) throws -> [Expense] { try rows().filter { calendar.isDate($0.date, inSameDayAs: date) } }

    /// Una serie y sus cobros hasta `now`. `old`: como los dejó la 454, con un identificador cualquiera.
    private func series(_ rule: RepeatRule, from first: Date, until now: Date, old: Bool) throws -> Expense {
        let one = Expense(amount: 100, currencyMarker: "MXN", merchant: "Gym", date: first.addingTimeInterval(0.000_2), category: "Servicios")
        (one.repeatsMonthly, one.repeatRule, one.repeatsThrough, one.fixedID) = (true, rule.stored, one.date, UUID().uuidString)
        if rule.kind == .months { one.repeatDay = calendar.component(.day, from: first) }
        context.insert(one)
        try context.save()
        _ = try RecurringExpenses.logDue(in: context, now: now)
        if old { for copy in try rows() where copy.isRepeat == true { copy.fixedID = UUID().uuidString } }
        try context.save()
        return one
    }

    /// Lo que hace la hoja del gasto al guardar (`ExpenseEditorView.save`).
    private func save(_ one: Expense, _ how: HowNoted?, _ rule: RepeatRule, amount: Decimal? = nil, _ now: Date) throws {
        let state = RepeatSwitch.state(of: one, in: context, primary: "MXN", now: now), said = RecurringExpenses.words(one), from = one.date
        if let amount { one.amount = amount }
        let settle = RepeatSwitch.apply(.init(how: how, rule: rule), to: one, from: state, dateUnchanged: true, in: context, primary: "MXN", now: now)
        try PairedSave.save(context, after: one) {
            settle()
            RecurringExpenses.answer(original: one, gone: false, was: said)
            RecurringExpenses.answer(corrected: one, was: said)
            RecurringExpenses.answer(stopped: one)
            RecurringExpenses.answer(moved: one, from: from)
        }
        if said != RecurringExpenses.words(one) { RecurringExpenses.keep(changed: one, from: from) }
    }

    /// Como lo borra la lista. Lo que devuelve lo deja como estaba, con «Deshacer».
    @discardableResult
    private func delete(_ one: Expense, _ now: Date = AppClock.now) throws -> BackupExpense {
        let taken = RecurringExpenses.Deletion(one, in: context, now: now), gone = PairedSave.Row(taken.expense), was = taken.expense.backedUp
        context.delete(taken.expense)
        try PairedSave.save(context, gone: gone) { taken.settle() }
        return was
    }

    private func open(_ days: [Date]) throws { for day in days { _ = try RecurringExpenses.logDue(in: context, now: day) } }

    // MARK: Uno borrado vuelve

    func testOneCorrectedAndThenDeletedNeverComesBack() throws {
        for old in [false, true] {
            for rule in [RepeatRule.weeks(1), .weeks(2), .monthly] {
                try clean()
                let now = at(3, 18), first = rule == .monthly ? at(2, 17) : rule == .weeks(1) ? at(3, 3) : at(3, 3)
                let gym = try series(rule, from: first, until: now, old: old), day = at(3, 17), says = "\(rule) \(old ? "454" : "hoy")"
                try save(gym, .payment, rule, now)
                let last = try XCTUnwrap(try on(day).first, says)
                try save(last, .payment, rule, amount: 640, now)
                try save(last, .alone, rule, now)
                XCTAssertEqual(last.repeatsMonthly, true, says)
                try delete(last)
                try open([at(3, 18, 12), at(3, 20), at(3, 22), at(3, 28)])
                XCTAssertTrue(try on(day).isEmpty, "\(says): volvió uno borrado")
            }
        }
    }

    /// Corregido, movido de día y borrado: tampoco vuelve en el día de antes.
    func testCorrectedMovedAndDeletedItNeverComesBack() throws {
        for old in [false, true] {
            try clean()
            let now = at(3, 18), gym = try series(.weeks(1), from: at(3, 3), until: now, old: old), day = at(3, 17), says = old ? "454" : "hoy"
            try save(gym, .payment, .weeks(1), now)
            let last = try XCTUnwrap(try on(day).first, says)
            try save(last, .payment, .weeks(1), amount: 640, now)
            try save(last, .alone, .weeks(1), now)
            let from = last.date
            last.date = at(3, 16).addingTimeInterval(0.000_2)
            try PairedSave.save(context, after: last) { RecurringExpenses.answer(moved: last, from: from) }
            RecurringExpenses.keep(changed: last, from: from)
            try delete(last)
            try open([at(3, 18, 12), at(3, 20), at(3, 22), at(3, 23, 12)])
            XCTAssertTrue(try rows().filter { $0.amount == 640 }.isEmpty, "\(says): volvió uno borrado")
        }
    }

    /// Se corrigió aquí, y en el otro iPhone pasó a «solo» y se borró: aquí tampoco vuelve.
    func testDeletedOnTheOtherIPhoneItNeverComesBackHere() throws {
        let now = at(3, 18), gym = try series(.weeks(1), from: at(3, 3), until: now, old: false), day = at(3, 17)
        try save(gym, .payment, .weeks(1), now)
        let last = try XCTUnwrap(try on(day).first)
        try save(last, .payment, .weeks(1), amount: 640, now)
        let kept = SetAside.entries
        XCTAssertFalse(kept.isEmpty)
        try save(last, .alone, .weeks(1), now)
        try delete(last)
        SetAside.save(kept)
        try open([at(3, 18, 12), at(3, 20), at(3, 22)])
        XCTAssertTrue(try on(day).isEmpty)
    }

    /// Borrado mientras se esperaba el pago: al pasar a «solo» no se anota otra vez (semilla 1501052).
    func testDeletedWhileItWaitedItIsNotWrittenAgain() throws {
        for old in [false, true] {
            try clean()
            let now = at(3, 27), gym = try series(.weeks(1), from: at(3, 10), until: now, old: old), says = old ? "454" : "hoy"
            try save(gym, .payment, .weeks(1), now)
            try delete(try XCTUnwrap(try on(at(3, 24)).first, says))
            try save(gym, .alone, .weeks(1), now)
            try open([now, at(4, 15)])
            XCTAssertTrue(try on(at(3, 24)).isEmpty, "\(says): se anotó otra vez")
            XCTAssertEqual(try rows().filter { $0.date > now }.count, 3, "\(says): los que siguen sí")
        }
    }

    /// Con «Deshacer» sí está, con su corrección y una sola vez.
    func testUndoneItIsThereOnce() throws {
        for old in [false, true] {
            try clean()
            let now = at(3, 18), gym = try series(.weeks(1), from: at(3, 3), until: now, old: old), day = at(3, 17)
            try save(gym, .payment, .weeks(1), now)
            let last = try XCTUnwrap(try on(day).first)
            try save(last, .payment, .weeks(1), amount: 640, now)
            try save(last, .alone, .weeks(1), now)
            let back = try Expense(backup: try delete(last))
            context.insert(back)
            try PairedSave.save(context, after: back) { RecurringExpenses.answer(putBack: back) }
            try open([at(3, 18, 12), at(3, 20), at(3, 22)])
            XCTAssertEqual(try on(day).map(\.amount), [640], old ? "454" : "hoy")
        }
    }

    /// El de antes se apartó aquí y el otro iPhone también quitó el suyo; borrar a mano el que lleva la serie no
    /// borra ese: regresa. El borrado, no (semilla 6050552).
    func testDeletingTheLastDoesNotLoseTheOneBefore() throws {
        for old in [false, true] {
            try clean()
            let now = at(3, 18), gym = try series(.weeks(1), from: at(3, 10), until: now, old: old), says = old ? "454" : "hoy"
            try save(gym, .payment, .weeks(1), now)
            try save(try XCTUnwrap(try on(at(3, 17)).first), .alone, .weeks(1), now)
            let before = try XCTUnwrap(try on(at(3, 10)).first)
            SetAside.add([SetAside.entry(before, charge: try XCTUnwrap(RecurringExpenses.chargeID(before)))])
            context.delete(before)
            try context.save()
            try delete(try XCTUnwrap(try on(at(3, 17)).first))
            try open([now, at(3, 20), at(3, 22), at(4, 15)])
            XCTAssertEqual(try rows().count, 1, "\(says): se perdió uno que nadie borró, o volvió el borrado")
            XCTAssertEqual(try on(at(3, 10)).count, 1, says)
        }
    }

    /// Una copia del mismo cobro que se borró no regresa, aunque se haya movido de día o venga de otra zona horaria, queden o
    /// no otros de la serie (QA, 2026-12-27).
    func testACopyOfTheOneDeletedNeverComesBack() throws {
        for old in [false, true] {
            for leaves in [false, true] {
                for (what, hour, goesTo) in [("movido de día", 10, at(3, 19)), ("otra zona", 9, nil), ("otra zona, tres horas", 13, nil), ("movido y de otra zona", 9, at(3, 19)),
                                             ("movido a un día antes", 10, at(3, 16))] as [(String, Int, Date?)] {
                    try clean()
                    let now = at(3, 20), says = "\(what), \(old ? "454" : "hoy"), \(leaves ? "quedan otros" : "no queda ninguno")"
                    let gym = try series(.weeks(1), from: at(3, leaves ? 3 : 10), until: now, old: old)
                    // Con su propio identificador, como lo anotó este iPhone.
                    let last = try XCTUnwrap(try on(at(3, 17)).first), of = try XCTUnwrap(last.fixedOf)
                    let mine = try Expense(backup: last.backedUp), due = at(3, 17, hour)
                    (mine.date, mine.fixedID) = (due, ChargeName(due: due, own: UUID().uuidString, calendar: calendar).id)
                    let kept = SetAside.entry(mine, charge: AnsweredCharges.id(of: of, date: due))
                    try save(gym, .payment, .weeks(1), now)
                    try save(last, .alone, .weeks(1), now)
                    if !leaves { try delete(try XCTUnwrap(try on(at(3, 10)).first), now) }
                    if let goesTo {
                        let from = last.date
                        last.date = goesTo
                        try PairedSave.save(context, after: last) {
                            RecurringExpenses.answer(original: last, gone: false)
                            RecurringExpenses.answer(moved: last, from: from)
                        }
                    }
                    let left = try rows().count - 1
                    try delete(last, now)
                    // Lo apartado es del otro iPhone: el que borra no lo ve.
                    SetAside.save([kept])
                    try open([now, at(3, 22), at(3, 24), at(4, 15)])
                    XCTAssertEqual(try rows().count, left, "\(says): volvió el que se borró")
                }
            }
        }
    }

    /// «Deshacer» de uno movido y borrado: sigue siendo el de su día, y no se anota otro.
    func testPutBackAfterMovingItIsStillItsCharge() throws {
        let now = at(3, 20), gym = try series(.weeks(1), from: at(3, 10), until: now, old: false), last = try XCTUnwrap(try on(at(3, 17)).first)
        try save(gym, .payment, .weeks(1), now)
        try save(last, .alone, .weeks(1), now)
        let from = last.date
        last.date = at(3, 19)
        try PairedSave.save(context, after: last) {
            RecurringExpenses.answer(original: last, gone: false)
            RecurringExpenses.answer(moved: last, from: from)
        }
        let before = AnsweredCharges.moved(PairedSave.read(AnsweredCharges.key, from: .standard)), back = try Expense(backup: try delete(last, now))
        XCTAssertFalse(before.isEmpty)
        XCTAssertTrue(AnsweredCharges.moved(PairedSave.read(AnsweredCharges.key, from: .standard)).isDisjoint(with: before), "Borrado, su día también")
        context.insert(back)
        try PairedSave.save(context, after: back) { RecurringExpenses.answer(putBack: back) }
        XCTAssertEqual(AnsweredCharges.moved(PairedSave.read(AnsweredCharges.key, from: .standard)), before)
        try open([now, at(3, 22)])
        XCTAssertEqual(try on(at(3, 17)).count, 0, "Se anotó otra vez el día del que se movió")
    }

    /// Lo corregido en otro cobro de la misma serie se queda guardado.
    func testDeletingOneKeepsWhatWasCorrectedOnAnother() throws {
        let now = at(3, 18), gym = try series(.weeks(1), from: at(3, 3), until: now, old: false)
        try save(gym, .payment, .weeks(1), now)
        let other = try XCTUnwrap(try on(at(3, 10)).first), last = try XCTUnwrap(try on(at(3, 17)).first)
        try save(other, .payment, .weeks(1), amount: 555, now)
        try save(last, .payment, .weeks(1), amount: 640, now)
        try save(last, .alone, .weeks(1), now)
        try delete(last)
        XCTAssertEqual(SetAside.entries.filter(\.byHand).compactMap { $0.row.amount }.map { "\($0)" }, ["555"])
    }

    // MARK: De semana a mes y de regreso

    func testBackToItsRuleItStaysOnItsDay() throws {
        for old in [false, true] {
            // Los viernes, por mes y de regreso.
            try clean()
            var now = at(4, 17, 12)
            var gym = try series(.weeks(1), from: at(3, 13), until: now, old: old)
            try save(gym, .payment, .weeks(1), now)
            var last = try XCTUnwrap(try on(at(4, 17)).first)
            try save(last, .payment, .monthly, now)
            try save(last, .payment, .weeks(1), now)
            try save(last, .alone, .weeks(1), now)
            try open([now, at(5, 20)])
            let says = old ? "454" : "hoy"
            XCTAssertEqual(try rows().filter { $0.date > now }.map { calendar.component(.weekday, from: $0.date) }, [6, 6, 6, 6], says)
            XCTAssertEqual(try on(at(4, 17)).count, 1, says)

            // El 10 de cada mes, por semana y de regreso.
            try clean()
            now = at(4, 18)
            gym = try series(.monthly, from: at(2, 10), until: now, old: old)
            try save(gym, .payment, .monthly, now)
            last = try XCTUnwrap(try on(at(4, 10)).first)
            try save(last, .payment, .weeks(1), now)
            try save(last, .payment, .monthly, now)
            try save(last, .alone, .monthly, now)
            try open([now, at(6, 20)])
            XCTAssertEqual(try rows().filter { $0.date > now }.map { calendar.component(.day, from: $0.date) }, [10, 10], says)
            XCTAssertEqual(try on(at(4, 10)).count, 1, says)
        }
    }

    /// De semana a mes en «solo», y luego de regreso mientras espera el pago (semilla 3822318).
    func testByMonthAndBackByWeekItStaysOnFridays() throws {
        for old in [false, true] {
            try clean()
            let now = at(4, 17, 12), gym = try series(.weeks(1), from: at(3, 13), until: now, old: old), says = old ? "454" : "hoy"
            try save(gym, .alone, .monthly, now)
            try save(gym, .payment, .monthly, now)
            let last = try XCTUnwrap(try on(at(4, 17)).first, says)
            try save(last, .payment, .weeks(1), now)
            try save(last, .alone, .weeks(1), now)
            try open([now, at(5, 20)])
            XCTAssertEqual(try rows().filter { $0.date > now }.map { calendar.component(.weekday, from: $0.date) }, [6, 6, 6, 6], says)
            XCTAssertEqual(try on(at(4, 17)).count, 1, says)
        }
    }

    /// Ya venía cambiado de semana a mes cuando se actualizó: al volver a semanas sigue en viernes.
    func testAlreadyByMonthBeforeUpdating() throws {
        let now = at(4, 17, 12), gym = try series(.weeks(1), from: at(3, 13), until: now, old: true)
        (gym.repeatRule, gym.repeatDay, gym.repeatsThrough) = (RepeatRule.monthly.stored, 13, now)
        try context.save()
        try save(gym, .payment, .monthly, now)
        let last = try XCTUnwrap(try on(at(4, 17)).first)
        try save(last, .payment, .weeks(1), now)
        try save(last, .alone, .weeks(1), now)
        try open([now, at(5, 20)])
        XCTAssertEqual(try rows().filter { $0.date > now }.map { calendar.component(.weekday, from: $0.date) }, [6, 6, 6, 6])
    }

    /// Dos cambios seguidos de «cada cuándo» mientras espera: el pago sigue siendo de su cobro (revisión independiente).
    func testTwoChangesInARowKeepWhatWasPaid() throws {
        let now = at(4, 17, 12), gym = try series(.weeks(1), from: at(3, 13), until: now, old: false)
        try save(gym, .alone, .monthly, now)
        try save(gym, .payment, .monthly, now)
        let last = try XCTUnwrap(try on(at(4, 17)).first)
        for rule in [RepeatRule.weeks(1), .weeks(2), .monthly, .weeks(1)] {
            try save(last, .payment, rule, now)
            XCTAssertEqual(RepeatSwitch.state(of: last, in: context, primary: "MXN", now: now).how, .payment, "\(rule): se soltó el pago")
        }
        XCTAssertEqual(SubscriptionBook.saved.count, 1)
    }

    /// Movido de día en la 454, que no lo dejaba dicho: la serie sigue en su día, no en el que se movió.
    func testOneMovedBeforeUpdatingDoesNotMoveTheSeries() throws {
        let now = at(4, 21), gym = try series(.weeks(1), from: at(3, 13), until: now, old: true)
        let last = try XCTUnwrap(try on(at(4, 17)).first)
        last.date = at(4, 20)
        try context.save()
        try save(gym, .payment, .weeks(1), now)
        try save(last, .payment, .weeks(2), now)
        try save(last, .alone, .weeks(2), now)
        try open([now, at(5, 25)])
        XCTAssertEqual(Set(try rows().filter { $0.date > now }.map { calendar.component(.weekday, from: $0.date) }), [6])
    }

    /// Pagado con Wallet días después, y pasó por «solo»: sigue contando desde el día del cobro.
    func testPaidLateAndOnceAloneItStaysOnItsDay() throws {
        let now = at(4, 18), pay = Expense(amount: 100, currencyMarker: "MXN", merchant: "Gym", date: at(3, 10), category: "Servicios")
        context.insert(pay)
        try save(pay, .payment, .monthly, at(3, 11))
        let late = Expense(amount: 100, currencyMarker: "MXN", merchant: "Gym", card: "Banco azul", date: at(4, 13), rawAmount: "$100.00")
        context.insert(late)
        try context.save()
        try save(late, .alone, .monthly, now)
        try save(late, .payment, .monthly, now)
        try save(late, .payment, .months(2), now)
        XCTAssertEqual(SubscriptionBook.saved.first?.current.day, 10)
    }

    /// Al volver a semanas antes de que llegara el cobro del mes, el de la semana que sigue no se salta.
    func testBackToWeeksTheNextOneIsNotSkipped() throws {
        let now = at(4, 4), gym = try series(.weeks(1), from: at(3, 13), until: now, old: false)
        try save(gym, .alone, .monthly, now)
        try save(gym, .payment, .monthly, now)
        let last = try XCTUnwrap(try on(at(4, 3)).first)
        try save(last, .payment, .weeks(1), now)
        XCTAssertEqual(RepeatSwitch.state(of: last, in: context, primary: "MXN", now: now).how, .payment)
        try save(last, .alone, .weeks(1), now)
        try open([now, at(4, 20)])
        XCTAssertEqual(try rows().filter { $0.date > now }.map { calendar.component(.day, from: $0.date) }, [10, 17])
    }

    /// Los viernes a las 20:00 en México; en Madrid ya es sábado. Cambiar la regla allá no mueve el día, y el borrado sigue borrado.
    func testAbroadItKeepsItsDay() throws {
        let home = NSTimeZone.default
        defer { NSTimeZone.default = home }
        NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "America/Mexico_City"))
        try XCTSkipUnless(Calendar.current.timeZone.identifier == "America/Mexico_City")
        func mexico(_ month: Int, _ day: Int, _ hour: Int) -> Date { Calendar.current.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))! }
        let now = mexico(4, 18, 12), gym = try series(.weeks(1), from: mexico(3, 13, 20), until: now, old: false)
        try save(gym, .alone, .monthly, now)
        try save(gym, .payment, .monthly, now)
        let last = try XCTUnwrap(try rows().last)
        NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "Europe/Madrid"))
        try save(last, .payment, .weeks(1), now)
        let first = try XCTUnwrap(SubscriptionBook.saved.first?.current.first)
        XCTAssertEqual(Subscription.dueKey(first), "2026-04-17")
        let id = try XCTUnwrap(last.fixedOf)
        try delete(last)
        XCTAssertEqual(RecurringExpenses.deletedDays(of: id), ["2026-04-17"])
    }

    /// Cambiar la regla el mismo día del último cobro no lo pide otra vez (revisión independiente).
    func testChangedOnTheVeryDayItIsNotAskedAgain() throws {
        let now = at(4, 17, 12), gym = try series(.weeks(1), from: at(3, 13), until: now, old: false)
        try save(gym, .alone, .monthly, now)
        try save(gym, .payment, .monthly, now)
        let last = try XCTUnwrap(try on(at(4, 17)).first)
        try save(last, .payment, .weeks(1), now)
        XCTAssertEqual(try asked(until: at(4, 30), now), ["2026-04-24"])
    }

    /// De cada tres meses de regreso a semanas: las semanas de en medio no se piden ni se anotan.
    func testBackToWeeksNothingIsInventedInBetween() throws {
        let now = at(5, 30), gym = try series(.weeks(1), from: at(3, 13), until: at(5, 15, 12), old: false)
        try save(gym, .alone, .months(3), at(5, 15, 12))
        try save(gym, .payment, .months(3), at(5, 15, 12))
        let last = try XCTUnwrap(try on(at(5, 15)).first)
        try save(last, .payment, .weeks(1), now)
        XCTAssertEqual(try asked(until: at(6, 13), now), ["2026-06-05", "2026-06-12"])
        try save(last, .alone, .weeks(1), now)
        try open([now, at(6, 13)])
        XCTAssertEqual(try rows().filter { $0.date > at(5, 16) }.map { Subscription.dueKey($0.date) }, ["2026-06-05", "2026-06-12"])
    }

    /// Los cobros del mes que seguían sin contestar no desaparecen al volver a semanas.
    func testBackToWeeksWhatWasStillAskedStays() throws {
        let then = at(4, 4), now = at(6, 20), gym = try series(.weeks(1), from: at(3, 13), until: then, old: false)
        try save(gym, .alone, .monthly, then)
        try save(gym, .payment, .monthly, then)
        let last = try XCTUnwrap(try on(at(4, 3)).first)
        XCTAssertEqual(try asked(until: at(6, 21), now), ["2026-05-13", "2026-06-13"])
        try save(last, .payment, .weeks(1), now)
        XCTAssertEqual(try asked(until: at(6, 20), now), ["2026-05-13", "2026-06-13"])
        XCTAssertEqual(RepeatSwitch.state(of: last, in: context, primary: "MXN", now: now).how, .payment)
    }

    /// De viaje, con cobros que no dicen su día: la serie sigue en viernes.
    func testAbroadTheOnesFromBeforeKeepTheirDay() throws {
        let home = NSTimeZone.default
        defer { NSTimeZone.default = home }
        NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "America/Mexico_City"))
        func mexico(_ month: Int, _ day: Int, _ hour: Int) -> Date { Calendar.current.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))! }
        let now = mexico(4, 18, 12), gym = try series(.weeks(1), from: mexico(3, 13, 20), until: now, old: true)
        try save(gym, .payment, .weeks(1), now)
        let last = try XCTUnwrap(try rows().last)
        NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "Europe/Madrid"))
        try save(last, .payment, .weeks(2), now)
        XCTAssertEqual(SubscriptionBook.saved.first.map { Subscription.dueKey($0.current.first) }, "2026-04-17")
    }

    /// Los cobros sin pago que la app espera o pregunta hasta un día.
    private func asked(until end: Date, _ now: Date) throws -> [String] {
        let window = DateInterval(start: at(3, 1), end: end)
        return SubscriptionCharges.resolve(SubscriptionBook.saved, payments: SubscriptionBook.payments(try rows(), primary: "MXN"), covering: window, in: window, now: now)
            .filter { !$0.isPaid }.map { Subscription.dueKey($0.due) }
    }

    /// «Es el mismo pago» y luego «No es de este cobro»: al pasar a «solo», el cobro se anota y no se pierde.
    func testSaidNotToBeItsPaymentTheChargeIsNoted() throws {
        let now = at(3, 18), gym = try series(.weeks(1), from: at(3, 3), until: now, old: false), day = at(3, 17)
        let copy = try XCTUnwrap(try on(day).first), id = try XCTUnwrap(gym.fixedID.flatMap(UUID.init(uuidString:)))
        let pay = Expense(amount: 130, currencyMarker: "MXN", merchant: "Otro", card: "Banco azul", date: at(3, 17, 18), rawAmount: "$130.00")
        context.insert(pay)
        try context.save()
        try RepeatSwitch.keepPayment(pay, insteadOf: copy, in: context, primary: "MXN", now: now)
        XCTAssertNil(try on(day).first { $0.merchant == "Gym" }, "La copia se fue por el pago")
        RepeatSwitch.separate(SubscriptionBook.payment(pay, primary: "MXN"), from: day, of: id)
        let left = try XCTUnwrap(try rows().last { $0.merchant == "Gym" })
        try save(left, .alone, .weeks(1), now)
        try open([now, at(3, 26)])
        XCTAssertEqual(try on(day).filter { $0.merchant == "Gym" }.count, 1, "Ese cobro se perdió")
        XCTAssertEqual(try on(at(3, 24)).count, 1)
        XCTAssertEqual(try on(day).filter { $0 === pay }.count, 1, "Y el pago sigue")
    }

    /// Borrado a mano; luego se le junta un pago a ese día y se dice «No es de este cobro»: al pasar a «solo», lo borrado no vuelve (QA).
    func testDeletedByHandAPaymentSaidNotToBeItDoesNotBringItBack() throws {
        for old in [false, true] {
            for isWaiting in [false, true] {
                try clean()
                let says = "\(old ? "454" : "hoy"), \(isWaiting ? "borrado al esperar" : "borrado en solo")"
                let now = at(3, 18), gym = try series(.weeks(1), from: at(3, 3), until: now, old: old), day = at(3, 17)
                let id = try XCTUnwrap(gym.fixedID.flatMap(UUID.init(uuidString:)), says)
                if isWaiting { try save(gym, .payment, .weeks(1), now) }
                try delete(XCTUnwrap(try on(day).first, says))
                if !isWaiting { try save(gym, .payment, .weeks(1), now) }
                let pay = Expense(amount: 130, currencyMarker: "MXN", merchant: "Otro", card: "Banco azul", date: at(3, 17, 18), rawAmount: "$130.00")
                context.insert(pay)
                try context.save()
                let paid = SubscriptionBook.payment(pay, primary: "MXN")
                SubscriptionBook.change(id) { $0.join(paid, to: day) }
                RepeatSwitch.separate(paid, from: day, of: id)
                try save(XCTUnwrap(try rows().last { $0.merchant == "Gym" }, says), .alone, .weeks(1), now)
                try open([now, at(3, 26)])
                XCTAssertTrue(try on(day).filter { $0.merchant == "Gym" }.isEmpty, "\(says): volvió el borrado")
                XCTAssertEqual(try on(at(3, 24)).count, 1, says)
            }
        }
    }

    /// El pago por el que se fue la copia se borra a mano, se elige otro y tampoco era: ese día sigue borrado.
    func testItsPaymentDeletedByHandAndAnotherRejectedStaysDeleted() throws {
        let now = at(3, 18), gym = try series(.weeks(1), from: at(3, 3), until: now, old: false), day = at(3, 17)
        let id = try XCTUnwrap(gym.fixedID.flatMap(UUID.init(uuidString:)))
        func pay(_ shop: String, _ amount: Decimal) throws -> Expense {
            let one = Expense(amount: amount, currencyMarker: "MXN", merchant: shop, card: "Banco azul", date: at(3, 17, 18), rawAmount: "$\(amount)")
            context.insert(one)
            try context.save()
            return one
        }
        let first = try pay("Otro", 130)
        try RepeatSwitch.keepPayment(first, insteadOf: XCTUnwrap(try on(day).first { $0.merchant == "Gym" }), in: context, primary: "MXN", now: now)
        try delete(first)
        let second = SubscriptionBook.payment(try pay("Tienda", 90), primary: "MXN")
        SubscriptionBook.change(id) { $0.join(second, to: day) }
        RepeatSwitch.separate(second, from: day, of: id)
        try save(XCTUnwrap(try rows().last { $0.merchant == "Gym" }), .alone, .weeks(1), now)
        try open([now, at(3, 26)])
        XCTAssertTrue(try on(day).filter { $0.merchant == "Gym" }.isEmpty)
    }

    /// De viaje, cuando solo el último cobro quedó unido a su pago: tampoco se mueve la serie.
    func testAbroadWithASinglePaymentItKeepsItsDay() throws {
        let home = NSTimeZone.default
        defer { NSTimeZone.default = home }
        NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "America/Mexico_City"))
        func mexico(_ month: Int, _ day: Int, _ hour: Int) -> Date { Calendar.current.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))! }
        let now = mexico(4, 11, 12), gym = try series(.weeks(1), from: mexico(3, 13, 20), until: now, old: true)
        try save(gym, .payment, .weeks(2), now)
        let last = try XCTUnwrap(try rows().last)
        NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "Europe/Madrid"))
        try save(last, .payment, .weeks(1), now)
        XCTAssertEqual(SubscriptionBook.saved.first.map { Subscription.dueKey($0.current.first) }, "2026-04-10")
    }

    /// Un pago que llegó días después no cambia el día del cobro.
    func testAPaymentThatCameLateDoesNotMoveIt() throws {
        let now = at(4, 18), pay = Expense(amount: 100, currencyMarker: "MXN", merchant: "Gym", date: at(3, 10), category: "Servicios")
        context.insert(pay)
        try save(pay, .payment, .monthly, at(3, 11))
        let late = Expense(amount: 100, currencyMarker: "MXN", merchant: "Gym", card: "Banco azul", date: at(4, 13), rawAmount: "$100.00")
        context.insert(late)
        try context.save()
        try save(late, .payment, .months(2), now)
        XCTAssertEqual(SubscriptionBook.saved.first?.current.day, 10)
    }

    // MARK: La copia del otro iPhone no es otro pago

    func testTheOtherIPhonesOwnIsNotAnotherPayment() throws {
        for old in [false, true] {
            try clean()
            let now = at(3, 15), gym = try series(.weeks(1), from: at(3, 5), until: now, old: old), id = try XCTUnwrap(gym.fixedID), says = old ? "454" : "hoy"
            try save(gym, .payment, .weeks(1), now)
            // Llega lo del otro: su primero, que ahí se sigue repitiendo, y su cobro del 12.
            let first = Expense(amount: 100, currencyMarker: "MXN", merchant: "Gym", date: at(3, 5).addingTimeInterval(0.000_4), category: "Servicios")
            (first.repeatsMonthly, first.repeatRule, first.repeatsThrough, first.fixedID) = (true, RepeatRule.weeks(1).stored, at(3, 12), id)
            let mine = try XCTUnwrap(try on(at(3, 12)).first)
            let theirs = Expense(amount: 100, currencyMarker: "MXN", merchant: "Gym", date: mine.date, category: "Servicios")
            (theirs.isRepeat, theirs.fixedOf) = (true, id)
            theirs.fixedID = old ? UUID().uuidString : ChargeName(due: at(3, 12), own: UUID().uuidString, calendar: calendar).id
            context.insert(first)
            context.insert(theirs)
            try context.save()
            // La hoja solo ofrece cambiar cómo se anota en el que la app tiene por el pago de ese día.
            let shown = try XCTUnwrap([theirs, mine].first { RepeatSwitch.state(of: $0, in: context, primary: "MXN", now: now).how == .payment }, says)
            try save(shown, .alone, .weeks(1), now)
            XCTAssertEqual(Set(try on(at(3, 12)).map { $0.date.timeIntervalSinceReferenceDate.rounded(.down) }).count, 1, "\(says): es el mismo cobro, no dos pagos")
            XCTAssertTrue(AnsweredCharges.moved(UserDefaults.standard.string(forKey: AnsweredCharges.key) ?? "").isEmpty, "\(says): nadie lo cambió de día")
            try open([now, at(3, 17), at(3, 18)])
            XCTAssertEqual(try on(at(3, 12)).count, 1, says)
            XCTAssertEqual(try rows().filter { $0.repeatsMonthly == true }.count, 1, says)
        }
    }

    /// Dos pagos iguales con la misma hora exacta, cada uno de su cobro: pasar uno a «solo» no se lleva al otro (semilla 3901317).
    func testMakingOneRepeatDoesNotTakeTheOther() throws {
        for turn in 0..<12 {
            try clean()
            let now = at(3, 2), two = (0..<2).map { _ in Expense(amount: 3_000, currencyMarker: "MXN", merchant: "Colegio", date: at(2, 10, 9, 30), category: "Servicios") }
            two.forEach(context.insert)
            try context.save()
            for one in two { try save(one, .payment, .monthly, now) }
            try save(two[turn % 2], .alone, .monthly, now)
            try open([now, at(3, 3, 12), at(3, 5)])
            XCTAssertEqual(try on(at(2, 10)).count, 2, "vuelta \(turn): se llevó el otro pago")
            try save(two[(turn + 1) % 2], .alone, .monthly, now)
            try open([now, at(3, 7), at(3, 9)])
            XCTAssertEqual(try on(at(2, 10)).count, 2, "vuelta \(turn): al cambiar los dos")
            XCTAssertEqual(try rows().filter { $0.repeatsMonthly == true }.count, 2, "vuelta \(turn)")
        }
    }

    /// Dos pagos iguales hasta en el instante, los dos esperando su siguiente: cada cobro tiene el suyo (semilla 3850418).
    func testTwoAlikeToTheInstantEachHasItsPayment() throws {
        // La base los entrega en cualquier orden: una vuelta sola pasaba la mitad de las veces.
        for apart in Array(repeating: 0, count: 20) + [0.000_1, 0.000_4] {
            try clean()
            let now = at(3, 2), two = [0, apart].map { Expense(amount: 3_000, currencyMarker: "MXN", merchant: "Colegio", date: at(2, 10, 9, 30).addingTimeInterval($0), category: "Servicios") }
            two.forEach(context.insert)
            try context.save()
            for one in two { try save(one, .payment, .monthly, now) }
            try open([now, at(4, 4)])
            XCTAssertEqual(try on(at(2, 10)).count, 2)
            let ids = SubscriptionBook.saved.map(\.id)
            XCTAssertEqual(ids.count, 2)
            let states = two.map { RepeatSwitch.state(of: $0, in: context, primary: "MXN", now: now) }
            XCTAssertTrue(states.allSatisfy { $0.how == .payment }, "\(apart)")
            // De cobros distintos: cada pago es de uno solo.
            let ofWhom = states.compactMap { state -> UUID? in if case .waiting(let id, _) = state { id } else { nil } }
            XCTAssertEqual(Set(ofWhom), Set(ids), "\(apart)")
        }
    }

    /// Dos pagos de verdad iguales, con la misma hora, en un solo iPhone: siguen siendo dos.
    func testTwoRealPaymentsAlikeStayTwo() throws {
        for wallet in [false, true] {
            try clean()
            let now = at(3, 18)
            let two = [at(3, 10), at(3, 10)].map { Expense(amount: 100, currencyMarker: "MXN", merchant: "Gym", card: wallet ? "Banco azul" : nil, date: $0, rawAmount: wallet ? "$100.00" : nil) }
            two.forEach(context.insert)
            try context.save()
            try save(two[0], .payment, .weeks(1), now)
            try save(two[0], .alone, .weeks(1), now)
            try save(two[0], .payment, .weeks(1), now)
            try save(two[0], .alone, .weeks(1), now)
            try open([now, at(3, 20), at(3, 22)])
            XCTAssertEqual(try on(at(3, 10)).count, 2, wallet ? "Wallet" : "a mano")
        }
    }

    // MARK: Borrar un pago de verdad (2026-12-26, QA)

    /// Tres pagos y el de ahora, de algo que espera su pago.
    private func paid(_ rule: RepeatRule, on days: [Date], joined: Bool = false) throws -> [Expense] {
        let all = days.enumerated().map { n, day in
            Expense(amount: 100, currencyMarker: "MXN", merchant: "Gym", date: day.addingTimeInterval(Double(n) * 60 + 0.123), category: "Servicios")
        }
        for (n, one) in all.enumerated() {
            context.insert(one)
            if n == 0 { try save(one, .payment, rule, days[0].addingTimeInterval(3_600)) } else { try context.save() }
            // Guardado otra vez en su hoja: queda dicho que es su pago.
            if joined, n > 0 { try save(one, .payment, rule, days[n].addingTimeInterval(3_600)) }
        }
        return all
    }

    private let payDays: [(rule: RepeatRule, months: [(Int, Int)], now: (Int, Int), later: (Int, Int), next: (Int, Int))] = [
        (.monthly, [(1, 20), (2, 20), (3, 20), (4, 20)], (4, 26), (6, 21), (5, 20)),
        (.weeks(1), [(4, 3), (4, 10), (4, 17), (4, 24)], (4, 26), (5, 9), (5, 1))]

    /// Se borra el pago y se pasa a «Solo», desde la hoja de otro o desde Cobros: ese día no se anota otra vez, y los que siguen sí.
    func testAPaymentDeletedIsNotWrittenDownOnceAlone() throws {
        for (rule, months, now, later, next) in payDays { for joined in [false, true] { for fromCharges in [false, true] {
            try clean()
            let days = months.map { at($0.0, $0.1, 10) }, now = at(now.0, now.1), says = "\(rule), \(joined ? "dicho" : "reconocido"), \(fromCharges ? "Cobros" : "hoja")"
            let all = try paid(rule, on: days, joined: joined)
            try delete(all[3])
            try open([now])
            if fromCharges {
                let its = try XCTUnwrap(SubscriptionBook.saved.first, says)
                try RepeatSwitch.turnAlone(its.id, from: at(next.0, next.1), in: context, primary: "MXN", now: now) { _ in }
            } else {
                try save(all[2], .alone, rule, now)
            }
            try open([now, now.addingTimeInterval(3 * 86_400), at(later.0, later.1)])
            XCTAssertTrue(try on(days[3]).isEmpty, "\(says): volvió el que se borró")
            XCTAssertEqual(try rows().filter { $0.date > now }.count, 2, "\(says): los que siguen sí")
            XCTAssertEqual(try rows().filter { $0.date < now }.count, 3, "\(says): los de antes se quedan")
        } } }
    }

    /// Con «Deshacer» sí está, una sola vez, y sigue siendo su pago.
    func testAPaymentPutBackIsThereOnceAndStillPays() throws {
        for (rule, months, now, later, _) in payDays { for joined in [false, true] {
            try clean()
            let days = months.map { at($0.0, $0.1, 10) }, now = at(now.0, now.1), says = "\(rule), \(joined ? "dicho" : "reconocido")"
            let back = try Expense(backup: try delete(try paid(rule, on: days, joined: joined)[3]))
            context.insert(back)
            try PairedSave.save(context, after: back) { RecurringExpenses.answer(putBack: back) }
            XCTAssertEqual(RepeatSwitch.state(of: back, in: context, primary: "MXN", now: now).how, .payment, says)
            XCTAssertTrue(SubscriptionBook.saved.allSatisfy { $0.marks.values.allSatisfy { $0.deleted == nil } }, "\(says): quedó dicho que se borró")
            try save(back, .alone, rule, now)
            try open([now, at(later.0, later.1)])
            XCTAssertEqual(try on(days[3]).count, 1, says)
            XCTAssertEqual(try rows().filter { $0.date > now }.count, 2, says)
        } }
    }

    /// Mientras espera, borrar un pago no dice que no se cobró: se sigue esperando, y otro pago lo cubre.
    func testDeletingAPaymentKeepsTheChargeWaiting() throws {
        let days = [at(1, 20, 10), at(2, 20, 10), at(3, 20, 10), at(4, 20, 10)], now = at(4, 26), all = try paid(.monthly, on: days)
        try delete(all[3])
        func charges() throws -> [SubscriptionCharge] {
            let whole = DateInterval(start: at(1, 1), end: at(4, 30))
            return SubscriptionCharges.resolve(SubscriptionBook.saved, payments: SubscriptionBook.payments(try rows(), primary: "MXN"), covering: whole, in: whole, now: now)
        }
        XCTAssertEqual(try charges().filter { calendar.isDate($0.due, inSameDayAs: days[3]) && !$0.isPaid }.count, 1)
        context.insert(Expense(amount: 100, currencyMarker: "MXN", merchant: "Gym", date: at(4, 20, 18), category: "Servicios"))
        try context.save()
        XCTAssertEqual(try charges().filter(\.isPaid).count, 4)
    }

    // MARK: Cambiar cada cuándo cuenta de hoy en adelante (2026-12-26)

    func testAnotherRuleWritesNothingOfDaysGone() throws {
        for old in [false, true] {
            // El 20 de cada mes, por semana y de regreso: ni el 25 de diciembre ni ningún otro de antes.
            try clean()
            var now = at(12, 26), says = old ? "454" : "hoy"
            var gym = try series(.monthly, from: at(11, 20), until: now, old: old)
            let before = try rows().map(\.date)
            try save(gym, .alone, .weeks(1), now)
            try open([now, at(12, 26, 20)])
            XCTAssertEqual(try rows().map(\.date), before, "\(says): anotó uno de un día pasado")
            try save(gym, .alone, .monthly, now)
            try open([now, at(12, 31)])
            XCTAssertEqual(try rows().map(\.date), before, says)
            let january = calendar.date(byAdding: .month, value: 1, to: at(12, 21))!
            try open([january])
            XCTAssertEqual(try rows().count, before.count + 1, "\(says): el que sigue sí")

            // El de hoy sí se anota, y el de la semana que sigue también.
            try clean()
            now = at(4, 24)
            gym = try series(.monthly, from: at(3, 20), until: now, old: old)
            says += ", hoy toca"
            try save(gym, .alone, .weeks(1), now)
            try open([now, at(5, 1, 12)])
            XCTAssertEqual(try rows().filter { $0.date > at(4, 21) }.map { calendar.component(.day, from: $0.date) }, [24, 1], says)

            // De semana a mes a medio mes: el del mes, que ya había pasado, no se anota.
            try clean()
            now = at(4, 24, 12)
            gym = try series(.weeks(1), from: at(3, 13), until: now, old: old)
            let weekly = try rows().count
            try save(gym, .alone, .monthly, now)
            try open([now, at(4, 30)])
            XCTAssertEqual(try rows().count, weekly, "\(says): de semana a mes")
            try open([at(5, 14)])
            XCTAssertEqual(try on(at(5, 13)).count, 1, says)
        }
    }

    /// Lo mismo en un cobro que espera el pago: no pide los de días que ya pasaron, y lo pagado sigue pagado.
    func testAnotherRuleWhileItWaitsAsksNothingOfDaysGone() throws {
        for joined in [false, true] {
            try clean()
            let days = [at(1, 20, 10), at(2, 20, 10), at(3, 20, 10)], now = at(4, 8), all = try paid(.monthly, on: days, joined: joined)
            try save(all[2], .payment, .weeks(1), now)
            let whole = DateInterval(start: at(1, 1), end: at(4, 30))
            let charges = SubscriptionCharges.resolve(SubscriptionBook.saved, payments: SubscriptionBook.payments(try rows(), primary: "MXN"), covering: whole, in: whole, now: now)
            XCTAssertEqual(charges.filter { !$0.isPaid && $0.due < calendar.startOfDay(for: now) }.map(\.due), [], joined ? "dicho" : "reconocido")
            XCTAssertEqual(charges.filter(\.isPaid).count, 3)
            try open([now])
            XCTAssertEqual(try rows().count, 3)
        }
    }

    /// La fracción propia no cambia el segundo, y lo dicho antes de ese gasto lo sigue reconociendo: que era o que no era su pago.
    func testItsOwnFractionKeepsItKnown() throws {
        for _ in 0..<20 {
            try clean()
            let now = at(3, 2), day = at(2, 10, 9, 30), two = [0, 0].map { _ in Expense(amount: 3_000, currencyMarker: "MXN", merchant: "Colegio", date: day) }
            two.forEach(context.insert)
            try context.save()
            let before = SubscriptionBook.payment(two[1], primary: "MXN")
            var other = Subscription(name: "Otro", icon: "book", color: 0, terms: .init(from: at(1, 10), amount: 3_000, currency: "MXN", estimated: false, rule: .monthly, first: day, day: 10))
            other.separate(before, from: day)
            try save(two[0], .payment, .monthly, now)
            try save(two[1], .payment, .monthly, now)
            for one in two {
                XCTAssertEqual(one.date.timeIntervalSince1970.rounded(.down), day.timeIntervalSince1970, "cambió de segundo: el mismo CSV entraría otra vez")
            }
            XCTAssertGreaterThan(abs(two[0].date.timeIntervalSince(two[1].date)), 0.001)
            let after = SubscriptionBook.payment(two[1], primary: "MXN"), whole = DateInterval(start: at(2, 1), end: at(2, 28))
            let charges = SubscriptionCharges.resolve([other], payments: [after], covering: whole, in: whole, now: now)
            XCTAssertEqual(charges.map(\.isPaid), [false], "se dijo que no era su pago")
            XCTAssertEqual(charges.map(\.isPending), [true], "se volvió a ofrecer")
            other.clearMark(day)
            other.join(before, to: day)
            XCTAssertEqual(SubscriptionCharges.resolve([other], payments: [after], covering: whole, in: whole, now: now).map(\.isPaid), [true], "se dijo que era su pago")
        }
    }

    /// El respaldo de verdad, cerrado con contraseña y abierto otra vez: los dos siguen siendo dos, cada uno con su pago.
    /// Hecho con los dos encendidos, con uno solo, y como los dejó una versión anterior, sin la fracción.
    func testTwoAlikeToTheInstantComeBackFromABackup() throws {
        let domain = try XCTUnwrap(Bundle.main.bundleIdentifier), before = UserDefaults.standard.persistentDomain(forName: domain) ?? [:]
        defer { UserDefaults.standard.setPersistentDomain(before, forName: domain) }
        for made in ["con los dos", "con uno", "de antes"] { for _ in 0..<10 {
            try clean()
            let now = at(3, 2), day = at(2, 10, 9, 30), whole = DateInterval(start: at(2, 1), end: at(2, 28))
            for _ in 0..<2 { context.insert(Expense(amount: 3_000, currencyMarker: "MXN", merchant: "Colegio", date: day)) }
            try context.save()
            func file() throws -> Data { try BackupSeal.seal(try DailyBackup.snapshot(in: context, moneyContainer: nil), password: "clave-prueba", rounds: 1_000) }
            func turnOn() throws { for one in try rows() where RepeatSwitch.state(of: one, in: context, primary: "MXN", now: now).how == nil { try save(one, .payment, .monthly, now) } }
            func paid() throws -> [Int] {
                let mine = SubscriptionBook.saved.filter { $0.name == "Colegio" }
                let charges = SubscriptionCharges.resolve(mine, payments: SubscriptionBook.payments(try rows(), primary: "MXN"), covering: whole, in: whole, now: now)
                return [mine.count, try rows().count, charges.filter(\.isPaid).count]
            }
            try save(try XCTUnwrap(try rows().first), .payment, .monthly, now)
            var data = try file()
            try turnOn()
            if made != "con uno" { data = try file() }
            if made == "de antes" {
                for one in try rows() { one.date = day }
                try context.save()
                for one in SubscriptionBook.saved { SubscriptionBook.change(one.id) { for key in $0.marks.keys where $0.marks[key]?.payment != nil { $0.marks[key]?.payment?.date = day } } }
                data = try file()
            }
            XCTAssertEqual(try paid(), [2, 2, 2], "\(made): antes de restaurar")
            try DailyBackup.restore(try BackupSeal.open(data, password: "clave-prueba"), into: container, money: nil)
            context = ModelContext(container)
            context.autosaveEnabled = false
            if made == "con uno" {
                XCTAssertEqual(try paid(), [1, 2, 1], "vuelve a lo que decía el respaldo")
                try turnOn()
            }
            XCTAssertEqual(try paid(), [2, 2, 2], "\(made): después de restaurar")
        } }
    }

    /// Pagado antes de su día y borrado: si ese día todavía no llegaba, el cobro viene y se anota; si ya había llegado, no vuelve.
    func testPaidAheadAndDeletedBeforeItsDayStillComes() throws {
        for (gone, comes) in [(18, 1), (20, 0), (23, 0)] { for fromCharges in [false, true] {
            try clean()
            let all = try paid(.monthly, on: [at(1, 20, 10), at(2, 20, 10), at(3, 20, 10), at(4, 17, 10)]), now = at(4, gone, 12)
            let id = try XCTUnwrap(SubscriptionBook.saved.first).id
            SubscriptionBook.change(id) { $0.join(SubscriptionBook.payment(all[3], primary: "MXN"), to: at(4, 20)) }
            try delete(all[3], now)
            if fromCharges {
                try RepeatSwitch.turnAlone(id, from: gone < 20 ? at(4, 20) : at(5, 20), in: context, primary: "MXN", now: now) { _ in }
            } else { try save(all[0], .alone, .monthly, now) }
            try open([now, at(4, 20, 12), at(4, 24, 12)].filter { $0 >= now })
            let says = "borrado el \(gone), \(fromCharges ? "Cobros" : "hoja")"
            XCTAssertEqual(try rows().filter { calendar.component(.month, from: $0.date) == 4 }.count, comes, says)
            try open([at(5, 21, 12)])
            XCTAssertEqual(try rows().filter { calendar.component(.month, from: $0.date) == 5 }.count, 1, says)
        } }
    }

    // MARK: Lo corregido a mano y guardado aparte no regresa si su gasto sigue ahí (2026-12-26)

    /// Lo que hace la hoja al corregir sin tocar «Se repite».
    private func change(_ one: Expense, amount: Decimal? = nil, to date: Date? = nil) throws {
        let said = RecurringExpenses.words(one), from = one.date
        if let amount { one.amount = amount }
        if let date {
            one.date = RecurringExpenses.freeDate(date, for: one, in: context)
            if one.repeatsMonthly == true, let last = one.repeatsThrough { one.repeatsThrough = max(last, one.date) }
        }
        try PairedSave.save(context, after: one) {
            RecurringExpenses.answer(original: one, gone: false, was: said)
            RecurringExpenses.answer(corrected: one, was: said)
            RecurringExpenses.answer(moved: one, from: from)
        }
        RecurringExpenses.keep(changed: one, from: from)
    }

    /// Corregir el último, el primero a «Cuando llegue mi pago», a «Solo», moverlo de día y corregirlo otra vez: seguía ahí
    /// con el identificador de la serie, y lo guardado con el suyo regresaba un día después.
    func testOneCorrectedMovedAndCorrectedAgainIsThereOnce() throws {
        for rule in [RepeatRule.monthly, .weeks(1)] { for old in [false, true] { for fromCharges in [false, true] { for movesFirst in [false, true] { for correctsFirst in [false, true] {
            try clean()
            let first = at(3, 2, 10, 12), due = rule == .monthly ? at(4, 2, 10, 12) : at(3, 9, 10, 12), now = due.addingTimeInterval(2 * 86_400)
            let gym = try series(rule, from: first, until: now, old: old), last = try XCTUnwrap(try rows().last)
            let says = "\(rule), \(old ? "454" : "hoy"), \(fromCharges ? "Cobros" : "hoja"), \(movesFirst ? "día y monto" : "monto y día"), \(correctsFirst ? "corregido antes" : "corregido después")"
            if correctsFirst { try change(last, amount: 150) }
            try save(gym, .payment, rule, now)
            if !correctsFirst { try change(last, amount: 150) }
            if fromCharges {
                let id = try XCTUnwrap(SubscriptionBook.saved.first).id
                let next = try XCTUnwrap(SubscriptionBook.saved.first?.nextDue(from: now)).date
                try RepeatSwitch.turnAlone(id, from: next, in: context, primary: "MXN", now: now) { _ in }
            } else { try save(last, .alone, rule, now) }
            let moved = due.addingTimeInterval(86_400)
            if movesFirst { try change(last, to: moved); try change(last, amount: 170) } else { try change(last, amount: 170); try change(last, to: moved) }
            try open([now, now.addingTimeInterval(25 * 3_600), now.addingTimeInterval(51 * 3_600)])
            XCTAssertEqual(try rows().map(\.amount), [100, 170], says)
        } } } } }
    }

    /// Cerrar y abrir la app no cambia de qué gasto era lo guardado aparte.
    func testWhatIsSetAsideKnowsItsExpenseAfterReopening() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func reopen() throws {
            container = try ModelContainer(for: Expense.self, configurations: ModelConfiguration(url: folder.appending(path: "prueba.store"), cloudKitDatabase: .none))
            context = ModelContext(container)
            context.autosaveEnabled = false
        }
        try reopen()
        let now = at(4, 4), gym = try series(.monthly, from: at(3, 2, 10, 12), until: now, old: false)
        try change(try XCTUnwrap(try rows().last), amount: 150)
        try save(gym, .payment, .monthly, now)
        try save(try XCTUnwrap(try rows().last), .alone, .monthly, now)
        try reopen()
        try change(try XCTUnwrap(try rows().last), to: at(4, 3, 10, 12))
        try change(try XCTUnwrap(try rows().last), amount: 170)
        try reopen()
        try open([now])
        try reopen()
        try open([at(4, 5, 12), at(4, 7)])
        XCTAssertEqual(try rows().map(\.amount), [100, 170])
        // Si de verdad falta, sí regresa: la corrección no se pierde.
        let gone = try XCTUnwrap(try rows().last)
        XCTAssertTrue(SetAside.entries.contains { $0.byHand && $0.row.amount == "170" })
        context.delete(gone)
        try context.save()
        try open([at(4, 8), at(4, 10)])
        XCTAssertEqual(try rows().filter { $0.amount == 170 }.count, 1, "lo quitó el otro iPhone y ya no regresa")
    }

    // MARK: Borrado aquí, y tocado después en el que llegó del otro (Torre, 2026-12-27: se perdía de los dos)

    /// El otro iPhone lee «borrado» antes que el toque: quita el suyo, pero lo aparta, y regresa al saber que se tocó.
    func testDeletedThenTouchedAfterComesBack() throws {
        let now = at(3, 12), gym = try series(.weeks(1), from: at(3, 10), until: now, old: false)
        let id = try XCTUnwrap(gym.fixedID), theirs = gym.date.addingTimeInterval(0.000_3), said = try Expense(backup: gym.backedUp)
        func say(gone: Bool, _ when: Date) {
            let note = AnsweredCharges.setting(AnsweredCharges.original(id), row: AnsweredCharges.stamp(theirs), gone: gone,
                                               in: UserDefaults.standard.string(forKey: AnsweredCharges.key) ?? "", now: when)
            UserDefaults.standard.set(note, forKey: AnsweredCharges.key)
        }
        say(gone: true, now)
        try open([now])
        XCTAssertEqual(try rows().count, 0, "lo borró el otro iPhone")
        // Mientras siga borrado, no regresa.
        try open([at(3, 14), at(3, 16)])
        XCTAssertEqual(try rows().count, 0, "volvió uno borrado")
        say(gone: false, now.addingTimeInterval(60))
        SubscriptionBook.choose(.none, for: id, like: said)
        try open([at(3, 17), at(3, 19)])
        XCTAssertEqual(try on(at(3, 10)).count, 1, "cuenta el toque de después")
    }

    /// «Dejar de repetir» en uno que aquí se había borrado: ya no cuenta como borrado. En otro, no dice nada de más.
    func testStoppingOneDeletedBeforeKeepsIt() throws {
        for wasDeleted in [true, false] {
            try clean()
            let now = at(3, 12), gym = try series(.weeks(1), from: at(3, 10), until: now, old: false), id = try XCTUnwrap(gym.fixedID)
            if wasDeleted {
                UserDefaults.standard.set(AnsweredCharges.setting(AnsweredCharges.original(id), row: AnsweredCharges.stamp(gym.date), gone: true, in: "", now: now), forKey: AnsweredCharges.key)
            }
            try PairedSave.save(context, after: gym, settle: RecurringExpenses.stop(gym))
            let note = AnsweredCharges.originals(UserDefaults.standard.string(forKey: AnsweredCharges.key) ?? "")[id]
            XCTAssertEqual(note?.isGone, wasDeleted ? false : nil)
            try open([now, at(3, 14)])
            XCTAssertEqual(try on(at(3, 10)).count, 1)
        }
    }

    /// Lo que falta espera a que se abra la app, aunque pase medio año; lo que no falta caduca.
    func testWhatIsMissedWaitsForTheAppToOpen() throws {
        let gym = try series(.weeks(1), from: at(3, 10), until: at(3, 10, 12), old: false), row = gym.backedUp, id = try XCTUnwrap(gym.fixedID)
        for (since, stays) in [(Date.now.addingTimeInterval(-180 * 86_400) as Date?, true), (nil, false)] {
            SetAside.save([SetAside.Entry(row: row, charge: AnsweredCharges.original(id), byHand: false, at: .now.addingTimeInterval(-180 * 86_400), missedSince: since, place: nil)])
            XCTAssertEqual(SetAside.entries.isEmpty, !stays)
        }
    }

    /// Borrado cuando ya otro llevaba la serie: solo lo dice su día, y basta para que no regrese (7011238).
    func testDeletedWhenItWasNoLongerTheFirstStaysDeleted() throws {
        for wasDeleted in [true, false] {
            try clean()
            let gym = try series(.weeks(1), from: at(3, 10), until: at(3, 10, 12), old: false), id = try XCTUnwrap(gym.fixedID)
            SetAside.save([SetAside.entry(gym, charge: AnsweredCharges.original(id))])
            if wasDeleted {
                UserDefaults.standard.set(AnsweredCharges.setting(AnsweredCharges.id(of: id, date: gym.date), row: RecurringExpenses.noLongerFirst(of: id),
                                                                  gone: true, in: "", now: at(3, 12)), forKey: AnsweredCharges.key)
            }
            context.delete(gym)
            try context.save()
            try open([at(3, 12), at(3, 14)])
            XCTAssertEqual(try on(at(3, 10)).count, wasDeleted ? 0 : 1)
        }
    }

    // MARK: Dos gastos del día en que ahora va la serie: ante la duda se quedan los dos (2026-12-27)

    /// El que lleva la serie el 10 de marzo y otro renglón de ese mismo cobro, como lo deja el otro iPhone.
    private func pair(named: Bool, amount: Decimal, on day: Date) throws -> (lead: Expense, other: Expense) {
        try clean()
        let lead = try series(.weeks(1), from: at(3, 10), until: at(3, 10, 12), old: false), id = try XCTUnwrap(lead.fixedID)
        let other = Expense(amount: amount, currencyMarker: "MXN", merchant: "Gym", date: day.addingTimeInterval(0.000_5), category: "Servicios")
        (other.isRepeat, other.fixedOf) = (true, id)
        other.fixedID = named ? ChargeName(due: day, own: UUID().uuidString, calendar: calendar).id : RecurringExpenses.noLongerFirst(of: id)
        context.insert(other)
        try context.save()
        return (lead, other)
    }

    /// Sin su día en el nombre pueden ser dos pagos de verdad.
    func testAnotherOfTheDayWithoutItsDayInItsNameStays() throws {
        _ = try pair(named: false, amount: 80, on: at(3, 10))
        try open([at(3, 12)])
        XCTAssertEqual(try rows().count, 2)
    }

    /// Con los dos corregidos a mano, y distinto, se quedan los dos.
    func testWhatWasCorrectedByHandIsNeverLost() throws {
        let two = try pair(named: true, amount: 80, on: at(3, 10))
        RecurringExpenses.noteCorrection(two.other)
        RecurringExpenses.answer(original: two.lead, gone: false, was: "otro")
        try open([at(3, 12)])
        XCTAssertEqual(try rows().map(\.amount).sorted(), [80, 100])
    }

    /// De otro día, de otra serie, de Wallet o anotado a mano: es otro gasto, aunque diga lo mismo.
    func testAnotherExpenseAlikeIsNeverTaken() throws {
        for kind in 0..<4 {
            let two = try pair(named: true, amount: 100, on: kind == 0 ? at(3, 9) : at(3, 10))
            if kind == 1 { two.other.fixedOf = UUID().uuidString }
            if kind == 2 { two.other.rawAmount = "100" }
            if kind == 3 { (two.other.isRepeat, two.other.fixedOf, two.other.fixedID) = (nil, nil, nil) }
            try context.save()
            try open([at(3, 12)])
            XCTAssertEqual(try rows().count, 2, "caso \(kind)")
        }
    }

    // MARK: Un monto ya anotado no cambia solo (2026-12-26)

    /// Vuelve a «Solo» desde la hoja del primero o desde Cobros, y se abre la app varios días.
    private func backAlone(_ first: Expense, _ rule: RepeatRule, fromCharges: Bool, _ now: Date) throws {
        if fromCharges {
            let id = try XCTUnwrap(SubscriptionBook.saved.first).id
            let next = try XCTUnwrap(SubscriptionBook.saved.first?.nextDue(from: now)).date
            try RepeatSwitch.turnAlone(id, from: next, in: context, primary: "MXN", now: now) { _ in }
        } else { try save(first, .alone, rule, now) }
        try open([now, now.addingTimeInterval(25 * 3_600), now.addingTimeInterval(51 * 3_600)])
    }

    /// Corregido el primero al pasarlo a «Cuando llegue mi pago», y de regreso a «Solo»: su monto acababa en el último.
    func testCorrectingTheFirstDoesNotChangeTheLast() throws {
        for rule in [RepeatRule.monthly, .weeks(1), .weeks(2)] { for old in [false, true] { for fromCharges in [false, true] { for together in [true, false] {
            try clean()
            let first = at(2, 17), now = rule == .monthly ? at(3, 18) : at(3, 4)
            let gym = try series(rule, from: first, until: now, old: old), count = try rows().count
            XCTAssertGreaterThan(count, 1)
            let says = "\(rule), \(old ? "454" : "hoy"), \(fromCharges ? "Cobros" : "hoja"), \(together ? "en un Guardar" : "en dos")"
            if together { try save(gym, .payment, rule, amount: 6_155, now) } else {
                try save(gym, .payment, rule, now)
                try save(gym, .payment, rule, amount: 6_155, now)
            }
            try backAlone(gym, rule, fromCharges: fromCharges, now)
            XCTAssertEqual(try rows().map(\.amount), [6_155] + Array(repeating: 100, count: count - 1), says)
        } } } }
    }

    /// Tampoco el último si lo que dice se escribió a mano, aunque el primero haya dicho antes lo mismo.
    func testCorrectingTheFirstDoesNotChangeOneCorrectedByHand() throws {
        for rule in [RepeatRule.monthly, .weeks(1), .weeks(2)] { for old in [false, true] { for fromCharges in [false, true] { for before in [false, true] {
            try clean()
            let first = at(2, 17), now = rule == .monthly ? at(3, 18) : at(3, 4)
            let gym = try series(rule, from: first, until: now, old: old), count = try rows().count, last = try XCTUnwrap(try rows().last)
            let says = "\(rule), \(old ? "454" : "hoy"), \(fromCharges ? "Cobros" : "hoja"), \(before ? "corregido antes" : "corregido después")"
            if before { try change(last, amount: 7_709) }
            try save(gym, .payment, rule, amount: 7_709, now)
            if !before { try change(last, amount: 7_709) }
            try save(gym, .payment, rule, amount: 2_299, now)
            try backAlone(gym, rule, fromCharges: fromCharges, now)
            XCTAssertEqual(try rows().map(\.amount), [2_299] + Array(repeating: 100, count: count - 2) + [7_709], says)
        } } } }
    }
}
