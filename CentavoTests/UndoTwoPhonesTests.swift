import CentavoCore
import SwiftData
import XCTest
@testable import Centavo

/// «Deshacer» con dos iPhone en la misma cuenta (2026-12-27): un cobro borrado que se recupera no se va de los dos, y uno
/// borrado de verdad no se queda. Los gastos y las notas viajan por caminos distintos, y la nota puede llegar después.
/// También «Dejar de repetir» y borrar uno de los dos que cada iPhone anotó del mismo primer cobro.
@MainActor
final class UndoTwoPhonesTests: XCTestCase {
    /// Un iPhone: su almacén, sus notas y lo que apartó, sin compartir nada con el otro.
    @MainActor
    private final class Phone {
        static let keys = [AnsweredCharges.key, SetAside.key, RecurringExpenses.retiredKey, FixedPlan.key, FixedPlan.removedKey,
                           Subscription.key, Subscription.dismissedKey, ChargeWays.key]
        private static var lastRecord = 0
        let container: ModelContainer, context: ModelContext
        private var settings: [String: Any] = [:]
        /// Cada gasto por su renglón de iCloud, y los renglones que ya se borraron.
        private var records: [Int: Expense] = [:], gone = Set<Int>()

        init() throws {
            container = try ModelContainer(for: Expense.self, configurations: ModelConfiguration(UUID().uuidString, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
            context = ModelContext(container)
            context.autosaveEnabled = false
        }

        func use<T>(_ body: () throws -> T) throws -> T {
            for key in Self.keys { UserDefaults.standard.set(settings[key], forKey: key) }
            defer { for key in Self.keys { settings[key] = UserDefaults.standard.object(forKey: key) } }
            let result = try body()
            let here = try rows()
            for (id, one) in records where !here.contains(where: { $0 === one }) { records[id] = nil; gone.insert(id) }
            for one in here where !records.values.contains(where: { $0 === one }) {
                Self.lastRecord += 1
                records[Self.lastRecord] = one
            }
            return result
        }

        func rows() throws -> [Expense] { try context.fetch(FetchDescriptor<Expense>(sortBy: [SortDescriptor(\.date), SortDescriptor(\.fixedID)])) }
        func charges() throws -> [Expense] { try rows().filter { $0.isRepeat == true } }
        func charge(line: UInt = #line) throws -> Expense { try XCTUnwrap(charges().last, "Sin el cobro", line: line) }
        var answers: String { settings[AnsweredCharges.key] as? String ?? "" }

        func open(_ now: Date) throws { try use { _ = try RecurringExpenses.logDue(in: context, now: now) } }

        /// Como lo borra la lista. Lo que devuelve es lo que guarda «Deshacer».
        @discardableResult
        func delete(_ one: Expense) throws -> BackupExpense {
            try use {
                let taken = RecurringExpenses.Deletion(one, in: context), row = PairedSave.Row(taken.expense), was = taken.expense.backedUp
                context.delete(taken.expense)
                try PairedSave.save(context, gone: row) { taken.settle() }
                return was
            }
        }

        func undo(_ was: BackupExpense) throws {
            try use {
                let one = try Expense(backup: was)
                context.insert(one)
                try PairedSave.save(context, after: one) { RecurringExpenses.answer(putBack: one) }
            }
        }

        func correct(_ one: Expense, to amount: Decimal) throws {
            try use {
                let said = RecurringExpenses.words(one)
                one.amount = amount
                try PairedSave.save(context, after: one) {
                    RecurringExpenses.answer(original: one, gone: false, was: said)
                    RecurringExpenses.answer(corrected: one, was: said)
                }
                RecurringExpenses.keep(changed: one, from: one.date)
            }
        }

        func move(_ one: Expense, to date: Date) throws {
            try use {
                let from = one.date
                one.date = RecurringExpenses.freeDate(date, for: one, in: context)
                try PairedSave.save(context, after: one) { RecurringExpenses.answer(moved: one, from: from) }
                RecurringExpenses.keep(changed: one, from: from)
            }
        }

        /// «Dejar de repetir».
        func stop(_ one: Expense) throws { try use { try PairedSave.save(context, after: one, settle: RecurringExpenses.stop(one)) } }

        /// Lo elegido, con la fecha de la historia: la app lo fecha con el reloj. `way`: la elección, sin tocar ningún gasto.
        func say(_ way: Subscription.Way? = nil, on date: Date, changed: Date? = nil) throws {
            try use {
                SubscriptionBook.save(Subscription.everyone(SubscriptionBook.stored).map { one in
                    var said = one
                    (said.way, said.chosen) = (way ?? one.way, date)
                    // Las condiciones también llevan la fecha del ejemplo, no la del reloj de la prueba.
                    said.stamp(since: nil, now: changed ?? date)
                    return said
                })
            }
        }

        /// Los que se repiten, y el primero de ellos.
        func repeating() throws -> [Expense] { try rows().filter { $0.repeatsMonthly == true } }
        func first(line: UInt = #line) throws -> Expense { try XCTUnwrap(repeating().first, "Ninguno se repite", line: line) }

        /// La hoja del gasto, al cambiar cómo se anota.
        func choose(_ how: HowNoted, on one: Expense, _ now: Date) throws {
            try use {
                let state = RepeatSwitch.state(of: one, in: context, primary: "MXN", now: now), said = RecurringExpenses.words(one), from = one.date
                let settle = RepeatSwitch.apply(.init(how: how, rule: .monthly), to: one, from: state, dateUnchanged: true, in: context, primary: "MXN", now: now)
                try PairedSave.save(context, after: one) {
                    settle()
                    RecurringExpenses.answer(original: one, gone: false, was: said)
                    RecurringExpenses.answer(corrected: one, was: said)
                    RecurringExpenses.answer(stopped: one)
                    RecurringExpenses.answer(moved: one, from: from)
                }
            }
        }

        /// Los gastos llegan al otro, y la nota todavía no. `withDeleted`: también los que aquí se borraron.
        func sendRows(to other: Phone, withDeleted: Bool = true) throws {
            for id in gone where withDeleted { if let one = other.records.removeValue(forKey: id) { other.context.delete(one) }; other.gone.insert(id) }
            for (id, one) in records where !other.gone.contains(id) {
                if let its = other.records[id] {
                    its.say(as: one)
                    (its.fixedID, its.date) = (one.fixedID, one.date)
                } else {
                    let new = try Expense(backup: one.backedUp)
                    other.context.insert(new)
                    other.records[id] = new
                }
            }
            try other.context.save()
        }

        func sendNotes(to other: Phone) {
            other.settings[AnsweredCharges.key] = AnsweredCharges.join(other.answers, answers)
            guard let mine = settings[Subscription.key] as? String else { return }
            other.settings[Subscription.key] = SubscriptionMerge.merge(other.settings[Subscription.key] as? String ?? "", mine)
        }
    }

    private var saved: [String: Any] = [:]
    private let calendar = Calendar.current
    private var now: Date { at(9, 30) }

    override func setUp() async throws { for key in Phone.keys { saved[key] = UserDefaults.standard.object(forKey: key) } }
    override func tearDown() async throws { for key in Phone.keys { UserDefaults.standard.set(saved[key], forKey: key) } }

    private func at(_ month: Int, _ day: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: 9))! }
    private func hours(_ count: Double) -> Date { now.addingTimeInterval(count * 3_600) }

    /// La serie en los dos, con su cobro del 24 de septiembre. `ownOnB`: cada uno anotó el suyo sin ver el del otro, y el de B a
    /// tantas horas, como desde otra zona horaria.
    private func pair(ownOnB apart: Double? = nil) throws -> (a: Phone, b: Phone) {
        let a = try Phone(), b = try Phone()
        try a.use {
            let one = Expense(amount: 219, currencyMarker: "MXN", merchant: "Nube", date: at(8, 24), category: "Servicios")
            (one.repeatsMonthly, one.repeatsThrough, one.fixedID) = (true, one.date, UUID().uuidString)
            a.context.insert(one)
            try a.context.save()
        }
        guard let apart else {
            try a.open(now)
            try a.sendRows(to: b)
            try b.open(now)
            return (a, b)
        }
        try a.sendRows(to: b)
        try a.open(now)
        try b.open(now)
        try b.use {
            let its = try b.charge()
            its.date = its.date.addingTimeInterval(apart * 3_600)
            its.fixedID = ChargeName(due: its.date, own: UUID().uuidString, calendar: calendar).id
            try b.context.save()
        }
        return (a, b)
    }

    private func meet(_ a: Phone, _ b: Phone, _ now: Date) throws {
        try a.sendRows(to: b); a.sendNotes(to: b)
        try b.open(now)
        try b.sendRows(to: a); b.sendNotes(to: a)
        try a.open(now)
    }

    private func check(_ phones: (a: Phone, b: Phone), _ amounts: [Decimal], _ what: String = "", after wait: [Double] = [0, 25, 50], line: UInt = #line) throws {
        for hour in wait { try meet(phones.a, phones.b, hours(hour)) }
        try meet(phones.a, phones.b, hours(wait.last ?? 0))
        XCTAssertEqual(try phones.a.charges().map(\.amount), amounts, "En A. \(what)", line: line)
        XCTAssertEqual(try phones.b.charges().map(\.amount), amounts, "En B. \(what)", line: line)
    }

    /// El caso de QA: borrado, deshecho, y la nota le llega a B después que el gasto.
    func testUndoneAndItsNoteArrivesLate() throws {
        let (a, b) = try pair(), was = try a.delete(a.charge())
        try a.sendRows(to: b); a.sendNotes(to: b)
        try b.open(now)
        try a.undo(was)
        try a.sendRows(to: b)
        try b.open(now)
        XCTAssertEqual(try b.charges().count, 1, "Antes de la nota")
        try b.sendRows(to: a)
        try a.open(now)
        XCTAssertEqual(try a.charges().count, 1, "B no se lo quitó a A")
        try check((a, b), [219])
    }

    /// B borra el primero que él anotó, llega el de A, y en ése toca «Dejar de repetir»: cuenta lo último que hizo, y se queda,
    /// detenido, en los dos. Si después lo borra, se va y no regresa.
    func testStoppedAfterDeletingItsOwnStaysUntilDeletedAgain() throws {
        for (isLate, deletesAgain) in [(false, false), (true, false), (false, true), (true, true)] {
            let what = "A abre sin la nota: \(isLate), se borra otra vez: \(deletesAgain)", a = try Phone(), b = try Phone(), id = UUID().uuidString
            for (phone, fraction) in [(a, 0.000_1), (b, 0.000_3)] {
                try phone.use {
                    let one = Expense(amount: 219, currencyMarker: "MXN", merchant: "Nube", date: at(9, 24).addingTimeInterval(fraction), category: "Servicios")
                    (one.repeatsMonthly, one.repeatsThrough, one.fixedID) = (true, one.date, id)
                    phone.context.insert(one)
                    try phone.context.save()
                }
            }
            try b.delete(b.first())
            if !isLate { b.sendNotes(to: a) }
            try a.sendRows(to: b)
            try b.stop(b.first())
            if isLate { try b.sendRows(to: a); try a.open(now) }
            if deletesAgain { try b.delete(b.charge()) }
            try check((a, b), deletesAgain ? [] : [219], what, after: [0, 25, 50, 75])
            for phone in [a, b] { XCTAssertEqual(try phone.repeating().count, 0, what) }
        }
    }

    /// Se deshizo en A y luego B lo borró: a A le llega primero el renglón borrado. No regresa.
    func testDeletedByTheOtherAfterUndoingStaysDeleted() throws {
        for corrects in [true, false] {
            let (a, b) = try pair()
            try a.undo(a.delete(a.charge()))
            if corrects { try a.correct(a.charge(), to: 640) }
            try a.sendRows(to: b); a.sendNotes(to: b)
            try b.open(now)
            XCTAssertEqual(try b.charges().map(\.amount), [corrects ? 640 : 219])
            try b.delete(b.charge())
            try b.sendRows(to: a)
            try a.open(now)
            XCTAssertEqual(try a.charges().count, 0, "Corregido: \(corrects)")
            b.sendNotes(to: a)
            try check((a, b), [], "Corregido: \(corrects)")
        }
    }

    /// Los dos lo borran y lo deshacen, y la última nota es del que no se queda. El que se queda se corrige y pasa a llevar la
    /// serie: el otro no regresa junto a él.
    func testBothUndoItAndTheOneThatStaysGoesOnWithTheSeries() throws {
        let (a, b) = try pair()
        try a.undo(a.delete(a.charge()))
        try b.undo(b.delete(b.charge()))
        let mine = try XCTUnwrap(a.charge().fixedID), theirs = try XCTUnwrap(b.charge().fixedID), last = mine > theirs ? a : b
        try last.use {
            let one = try last.charge(), charge = RecurringExpenses.chargeID(one)
            for isGone in [true, false] { RecurringExpenses.answer(charge, row: one.fixedID, gone: isGone) }
        }
        for _ in 0..<2 { try meet(a, b, now) }
        for phone in [a, b] { XCTAssertEqual(try phone.charges().compactMap(\.fixedID), [min(mine, theirs)]) }
        try a.correct(a.charge(), to: 640)
        try a.choose(.payment, on: XCTUnwrap(a.rows().first { $0.repeatsMonthly == true }), now)
        try a.choose(.alone, on: XCTUnwrap(a.rows().last), now)
        func onItsDay(_ phone: Phone) throws -> [Decimal] { try phone.rows().filter { calendar.isDate($0.date, inSameDayAs: at(9, 24)) }.map(\.amount) }
        XCTAssertEqual(try a.rows().last?.repeatsMonthly, true)
        for hour in [0.0, 0, 25, 50] {
            try a.open(hours(hour))
            XCTAssertEqual(try onItsDay(a), [640], "\(hour) h")
        }
        for hour in [50.0, 75, 100] { try meet(a, b, hours(hour)) }
        for phone in [a, b] { XCTAssertEqual(try onItsDay(phone), [640]) }
    }

    /// Cada uno anotó y borró el suyo del mismo día, y A lo deshace: el que se borró es el otro. También desde otra zona horaria.
    func testEachDeletesItsOwnAndOnlyOneIsUndone() throws {
        for apart in [0.0, 3, -3] {
            for isLate in [false, true] {
                let what = "a \(apart) h, nota tarde: \(isLate)", (a, b) = try pair(ownOnB: apart)
                let was = try a.delete(a.charge())
                try b.delete(b.charge())
                for _ in 0..<2 { try meet(a, b, now) }
                XCTAssertEqual(try a.charges().count + b.charges().count, 0, what)
                try a.undo(was)
                try a.open(now)
                XCTAssertEqual(try a.charges().count, 1, "Recién deshecho en A, \(what)")
                try a.sendRows(to: b)
                if !isLate { a.sendNotes(to: b) }
                try b.open(now)
                // A la misma hora hay una sola nota, y mientras dice que se borró el de B no hay cómo saber que éste volvió.
                if !isLate || apart != 0 { XCTAssertEqual(try b.charges().count, 1, "Al llegar a B, \(what)") }
                try b.sendRows(to: a)
                try check((a, b), [219], what)
                try b.delete(b.charge())
                try check((a, b), [], "Borrado después de deshacerse, \(what)", after: [60, 85, 110])
            }
        }
    }

    /// Doce rondas de borrar y deshacer, siempre con la nota tarde: después de la novena ya no baja el turno.
    func testManyRoundsWithTheNoteLate() throws {
        let (a, b) = try pair()
        for round in 1...12 {
            let was = try a.delete(a.charge())
            try a.sendRows(to: b); a.sendNotes(to: b)
            try b.open(now)
            XCTAssertEqual(try b.charges().count, 0, "Ronda \(round)")
            try a.undo(was)
            try a.sendRows(to: b)
            try b.open(now)
            XCTAssertEqual(try b.charges().count, 1, "Ronda \(round), en B")
            try b.sendRows(to: a)
            try a.open(now)
            XCTAssertEqual(try a.charges().count, 1, "Ronda \(round), en A")
            try meet(a, b, now)
        }
        try check((a, b), [219])
    }

    /// Deshecho, borrado y deshecho otra vez, y B solo sabe del primer borrado. Si al final se borra, se va.
    func testUndoneTwiceWithOnlyTheFirstNoteThere() throws {
        for endsDeleted in [false, true] {
            let (a, b) = try pair(), was = try a.delete(a.charge())
            try a.sendRows(to: b); a.sendNotes(to: b)
            try b.open(now)
            try a.undo(was)
            try a.undo(a.delete(a.charge()))
            try a.sendRows(to: b)
            try b.open(now)
            XCTAssertEqual(try b.charges().count, 1)
            try b.sendRows(to: a)
            try a.open(now)
            XCTAssertEqual(try a.charges().count, 1)
            if endsDeleted {
                try a.delete(a.charge())
                try a.sendRows(to: b)
                try b.open(now)
            }
            try check((a, b), endsDeleted ? [] : [219], "Termina borrado: \(endsDeleted)")
        }
    }

    /// B restaura un respaldo que trae el cobro borrado, y a A le llega el gasto antes que la nota.
    func testRestoredThereAndItsNoteArrivesLate() throws {
        let (a, b) = try pair(), copy = try b.rows().map(\.backedUp), before = b.answers
        try a.delete(a.charge())
        try a.sendRows(to: b); a.sendNotes(to: b)
        try b.open(now)
        XCTAssertEqual(try b.charges().count, 0)
        try b.use {
            let old = try b.rows(), new = try copy.map { try Expense(backup: $0) }, kept = RecurringExpenses.unheard(old, by: new, answers: before)
            RecurringExpenses.noteRestored(old, by: new + kept)
            RecurringExpenses.replace(old, with: new, keeping: kept, in: b.context)
            try b.context.save()
            let said = UserDefaults.standard.string(forKey: AnsweredCharges.key) ?? ""
            UserDefaults.standard.set(AnsweredCharges.restoring(Set(new.flatMap(RecurringExpenses.charges)), over: said, with: before, now: .now), forKey: AnsweredCharges.key)
        }
        try b.open(now)
        XCTAssertEqual(try b.charges().count, 1)
        try b.sendRows(to: a)
        try a.open(now)
        try a.sendRows(to: b)
        try b.open(now)
        try check((a, b), [219])
    }

    // MARK: El primero de una serie

    /// Cada semana desde el lunes 24 de agosto, ya en los dos.
    private func weekly(_ now: Date) throws -> (a: Phone, b: Phone) {
        let a = try Phone(), b = try Phone()
        try a.use {
            let one = Expense(amount: 219, currencyMarker: "MXN", merchant: "Clase", date: at(8, 24), category: "Servicios")
            (one.repeatsMonthly, one.repeatRule, one.repeatsThrough, one.fixedID) = (true, RepeatRule.weeks(1).stored, one.date, UUID().uuidString)
            a.context.insert(one)
            try a.context.save()
        }
        try a.open(now)
        try a.sendRows(to: b)
        try b.open(now)
        return (a, b)
    }

    /// De qué día es cada cobro, aunque se haya movido.
    private func days(_ phone: Phone) throws -> [String] {
        try phone.rows().map { ChargeName.day(of: RecurringExpenses.named($0)?.due ?? $0.date, calendar: calendar) }.sorted()
    }

    /// Todos los lunes desde el 24 de agosto.
    private func mondays(through end: Date) -> [String] {
        (0..<60).map { at(8, 24 + 7 * $0) }.filter { $0 <= end }.map { ChargeName.day(of: $0, calendar: calendar) }
    }

    /// Se borra y se deshace el primero, y la nota llega tarde. El otro lo detenía, eso regresaba al que lo deshizo, y la serie
    /// quedaba parada en los dos. Con el siguiente movido, seguía desde el movido, y faltaba un cobro para siempre. Con A sin
    /// abrirse unos días, faltaban los de esos días.
    func testTheFirstUndoneWithItsNoteLateGoesOnRepeating() throws {
        let start = at(9, 2)
        for (moves, isShut) in [(false, false), (true, false), (false, true), (true, true)] {
            let what = "Con el siguiente movido: \(moves), A sin abrirse: \(isShut)", (a, b) = try weekly(start), was = try a.delete(a.first())
            try a.sendRows(to: b); a.sendNotes(to: b)
            try b.open(start)
            try a.undo(was)
            try a.sendRows(to: b)
            try b.open(start)
            XCTAssertEqual(try b.repeating().count, 1, "Antes de la nota, B no lo detiene. \(what)")
            if moves { try b.move(b.charge(), to: at(8, 28)) }
            try b.sendRows(to: a)
            if !isShut { try a.open(start) }
            XCTAssertEqual(try a.repeating().count, 1, "Ni se lo detiene a A. \(what)")
            // Mientras no llega no se anota nada; cuando llega, lo que faltaba, también días después.
            try b.open(at(9, 15))
            XCTAssertEqual(try days(b), mondays(through: start), what)
            for now in [at(9, 15), at(9, 16), at(10, 20)] {
                for _ in 0..<2 { try meet(a, b, now) }
                for phone in [a, b] { XCTAssertEqual(try days(phone), mondays(through: now), what) }
            }
        }
    }

    /// El gasto del respaldo vuelve mientras aquí solo se conoce la elección de detener.
    func testRestoredFirstWaitsForUndoBeforeStopping() throws {
        let start = at(8, 26), seen = at(9, 1), (a, b) = try weekly(start)
        let backup = try b.first().backedUp
        let was = try a.delete(a.first())
        try a.say(on: start)
        try a.sendRows(to: b)
        a.sendNotes(to: b)
        try a.undo(was)
        try a.say(on: seen)
        try b.use {
            let restored = try Expense(backup: backup)
            RecurringExpenses.noteRestored([], by: [restored])
            RecurringExpenses.replace([], with: [restored], keeping: [], in: b.context)
            try b.context.save()
            let present = Set(RecurringExpenses.charges(of: restored))
            let notes = AnsweredCharges.restoring(present, over: b.answers, with: "", now: seen)
            UserDefaults.standard.set(notes, forKey: AnsweredCharges.key)
            XCTAssertFalse(RecurringExpenses.isSaidDeleted(restored))
            XCTAssertEqual(ChargeWays.chosen[try XCTUnwrap(restored.fixedID)]?.way, Subscription.Way.none)
        }
        try b.open(seen)
        XCTAssertEqual(try b.repeating().count, 1)
        XCTAssertEqual(try days(b), mondays(through: start))
        a.sendNotes(to: b)
        for date in [seen.addingTimeInterval(60), at(9, 9)] {
            try b.open(date)
            XCTAssertEqual(try days(b), mondays(through: date))
        }
    }

    /// Una que ya quedó detenida (el otro iPhone con una versión anterior) sigue en sus días, no en el del movido.
    func testOneLeftStoppedGoesOnFromItsOwnDays() throws {
        let start = at(9, 2), (a, b) = try weekly(start)
        try a.undo(a.delete(a.first()))
        try a.use {
            try RecurringExpenses.stopRepeating(XCTUnwrap(a.rows().first))
            try a.context.save()
        }
        try a.move(a.charge(), to: at(8, 28))
        for now in [start, at(9, 4), at(10, 20)] {
            for _ in 0..<2 { try meet(a, b, now) }
        }
        for phone in [a, b] {
            XCTAssertEqual(try phone.repeating().count, 1)
            XCTAssertEqual(try days(phone), mondays(through: at(10, 20)))
        }
    }

    /// Borrado de verdad, y la nota llega antes que el gasto: no se anota nada más, y no vuelve.
    func testTheFirstReallyDeletedEndsTheSeries() throws {
        let start = at(9, 2), (a, b) = try weekly(start), left = Array(mondays(through: start).dropFirst())
        try a.delete(a.first())
        a.sendNotes(to: b)
        for now in [start, at(9, 15)] {
            try b.open(now)
            XCTAssertEqual(try days(b), mondays(through: start))
        }
        for now in [at(9, 15), at(9, 17), at(10, 20)] { for _ in 0..<2 { try meet(a, b, now) } }
        for phone in [a, b] {
            XCTAssertEqual(try phone.repeating().count, 0)
            XCTAssertEqual(try days(phone), left)
        }
    }

    /// Se borra y se deshace el primero en A, la nota tarda, y B lo corrige: con eso B ya no lo reconoce como el borrado y lo
    /// detiene. Lo que tocó antes de encontrarse no lo anotaba nadie, y faltaba para siempre (historias 9100571 y 9100226). También
    /// si es el único gasto de la serie, y si en B se borra ya detenido: ése no regresa, y los demás sí se anotan.
    func testStoppedWithNobodyAskingOwesWhatCameMeanwhile() throws {
        for (start, deletes) in [(at(9, 2), false), (at(8, 26), false), (at(8, 26), true), (at(8, 24), true)] {
            let what = "Desde \(ChargeName.day(of: start, calendar: calendar)), se borra detenido: \(deletes)", later = at(9, 16)
            let (a, b) = try weekly(start), was = try a.delete(a.first())
            try a.say(on: start)
            try a.sendRows(to: b); a.sendNotes(to: b)
            try b.open(start)
            try a.undo(was)
            try a.say(on: start.addingTimeInterval(60))
            try a.sendRows(to: b)
            try b.open(start)
            try b.correct(b.first(), to: 300)
            try b.open(start) // Primera lectura de la discrepancia.
            try b.open(later)
            XCTAssertEqual(try b.repeating().count, 0, "B lo detuvo. \(what)")
            if deletes { try b.delete(XCTUnwrap(b.rows().first)) }
            for now in [later, at(9, 18), at(10, 20)] { for _ in 0..<2 { try meet(b, a, now) } }
            for phone in [a, b] {
                XCTAssertEqual(try days(phone), Array(mondays(through: at(10, 20)).dropFirst(deletes ? 1 : 0)), what)
                XCTAssertEqual(try phone.repeating().count, 1, what)
            }
        }
    }

    func testRenamingDoesNotMoveTheDayAStoppedSeriesResumed() throws {
        let start = at(9, 2), (a, _) = try weekly(start)
        try a.stop(a.first())
        try a.say(.alone, on: start)
        try a.use {
            let old = try XCTUnwrap(Subscription.everyone(SubscriptionBook.stored).first)
            var renamed = old
            renamed.rename(to: "A")
            renamed.stamp(since: old, now: at(9, 22))
            SubscriptionBook.save([renamed])
        }
        for now in [at(9, 23), at(9, 25), at(10, 20)] { try a.open(now) }
        XCTAssertEqual(try days(a), mondays(through: at(10, 20)))
    }

    /// Lo de cuando la persona la tenía detenida no se anota, ni lo de antes de cambiar cada cuándo: cuenta de ese día en adelante.
    func testStoppedOwesNothingFromBeforeItWasAsked() throws {
        let start = at(9, 2), asked = at(9, 22)
        for isAnotherRule in [false, true] {
            let what = isAnotherRule ? "Cambió cada cuándo" : "Detenida a mano y prendida otra vez", (a, _) = try weekly(start)
            try a.stop(a.first())
            // Prendida el 22, o desde el 2 y con otro periodo el 22; el gasto llegó detenido.
            try a.say(.alone, on: isAnotherRule ? start : asked, changed: asked)
            for now in [at(9, 23), at(9, 25), at(10, 20)] { try a.open(now) }
            XCTAssertEqual(try days(a), mondays(through: at(10, 20)).filter { $0 <= "2026-08-31" || $0 >= "2026-09-22" }, what)
            XCTAssertEqual(try a.repeating().count, 1, what)
        }
    }

    /// «Dejar de repetir» después de «Deshacer», en cualquiera de los dos y con las notas en cualquier orden: se queda detenida.
    func testStoppedByHandStaysStopped() throws {
        for (isOther, notesFirst) in [(false, false), (false, true), (true, false), (true, true)] {
            let what = "En el otro: \(isOther), notas antes: \(notesFirst)", start = at(9, 2), (a, b) = try weekly(start)
            let was = try a.delete(a.first())
            try a.sendRows(to: b); a.sendNotes(to: b)
            try b.open(start)
            try a.undo(was)
            try a.sendRows(to: b)
            try b.open(start)
            let (one, other) = isOther ? (b, a) : (a, b)
            // Más de un segundo después: la última elección es la que cuenta, y se mide con el reloj.
            Thread.sleep(forTimeInterval: 1.2)
            try one.stop(one.first())
            if notesFirst { one.sendNotes(to: other) } else { try one.sendRows(to: other) }
            try other.open(start)
            for now in [at(9, 3), at(9, 5), at(10, 20)] { for _ in 0..<2 { try meet(a, b, now); try meet(b, a, now) } }
            for phone in [a, b] {
                XCTAssertEqual(try phone.repeating().count, 0, what)
                XCTAssertEqual(try days(phone), mondays(through: start), what)
            }
        }
    }

    // MARK: Dos primeros de la misma serie

    /// Los dos empezaron la misma serie sin ver el primero del otro, B ya recibió el de A y ve los dos: el de A y el suyo.
    private func pairOfFirsts() throws -> (a: Phone, b: Phone, inB: [Expense]) {
        let a = try Phone(), b = try Phone(), id = UUID().uuidString
        for (phone, fraction) in [(a, 0.000_1), (b, 0.000_3)] {
            try phone.use {
                let one = Expense(amount: 219, currencyMarker: "MXN", merchant: "Nube", date: at(9, 24).addingTimeInterval(fraction), category: "Servicios")
                (one.repeatsMonthly, one.repeatsThrough, one.fixedID) = (true, one.date, id)
                phone.context.insert(one)
                try phone.context.save()
            }
        }
        try a.sendRows(to: b)
        let both = try b.rows()
        XCTAssertEqual(both.count, 2)
        return (a, b, both)
    }

    /// B ve dos veces el primer cobro, detiene uno y borra ése. A quitó el otro por repetido, antes de saberlo (`isBefore`) o
    /// cuando le llegó el de B sin el borrado: el cobro se iba de los dos. Queda uno, y sigue detenido.
    func testStoppingOneOfTwoAndDeletingItKeepsTheOther() throws {
        for isBefore in [true, false] {
            for picked in [0, 1] {
                let what = "A lo quitó antes: \(isBefore), se borró el \(picked == 0 ? "de A" : "de B")", (a, b, both) = try pairOfFirsts()
                if isBefore {
                    try b.sendRows(to: a)
                    try a.open(now)
                    XCTAssertEqual(try a.rows().count, 1, what)
                }
                try b.stop(both[picked])
                try b.delete(both[picked])
                XCTAssertEqual(try b.rows().count, 1, what)
                if !isBefore {
                    try b.open(now)
                    try b.sendRows(to: a, withDeleted: false)
                    try a.open(now)
                }
                try check((a, b), [219], what)
                for phone in [a, b] {
                    try phone.open(at(12, 1))
                    XCTAssertEqual(try phone.rows().map(\.repeatsMonthly), [nil], "Sigue detenido. \(what)")
                }
            }
        }
    }

    /// Lo mismo, y además se borra el otro: enseguida, o cuando ya había quedado uno solo. Ninguno regresa.
    func testStoppingOneOfTwoAndDeletingBothRemovesThem() throws {
        for isLater in [false, true] {
            for picked in [0, 1] {
                let what = "el otro, después: \(isLater), primero el \(picked == 0 ? "de A" : "de B")", (a, b, both) = try pairOfFirsts()
                try b.sendRows(to: a)
                try a.open(now)
                try b.stop(both[picked])
                try b.delete(both[picked])
                if isLater {
                    try check((a, b), [219], what)
                    try a.delete(a.charge())
                } else {
                    try b.delete(both[1 - picked])
                }
                try check((a, b), [], what, after: isLater ? [50, 75, 100, 125] : [0, 25, 50, 75])
                XCTAssertEqual(try a.rows().count + b.rows().count, 0, what)
            }
        }
    }

    /// B detiene uno, lo borra y borra también el otro, que A ya había quitado por repetido sin que B lo supiera: no regresa.
    /// Si la nota del segundo tarda más de un día, A lo enseña mientras tanto y lo quita al llegar: antes de ella no hay cómo saberlo.
    /// `noteAfter`: a cuántas horas le llega a A la nota de B. `saysFirst`: la del primer borrado sí le llegó a tiempo.
    func testDeletingTheOneTheOtherAlreadyTookAwayStaysDeleted() throws {
        for picked in [0, 1] {
            for saysFirst in [false, true] {
                for noteAfter in [0.0, 12, 60] {
                    let what = "primero el \(picked == 0 ? "de A" : "de B"), nota del primero: \(saysFirst), la última a las \(noteAfter) h"
                    let (a, b, both) = try pairOfFirsts()
                    try b.sendRows(to: a)
                    try a.open(now)
                    XCTAssertEqual(try a.rows().count, 1, what)
                    try b.stop(both[picked])
                    try b.delete(both[picked])
                    if saysFirst { b.sendNotes(to: a) }
                    try b.delete(both[1 - picked])
                    XCTAssertEqual(try b.rows().count, 0, what)
                    try b.sendRows(to: a)
                    for hour in [0.0, 6, 12, 25, 50, 60] where hour <= noteAfter { try a.open(hours(hour)) }
                    try check((a, b), [], what, after: [noteAfter, noteAfter + 25, noteAfter + 50, noteAfter + 75])
                    XCTAssertEqual(try a.rows().count + b.rows().count, 0, what)
                }
            }
        }
    }

    // MARK: El primero, dos veces, y la serie en otro cobro

    /// Cada iPhone anotó el primero (24 de agosto) por su lado. En B la serie pasó al del 24 de septiembre, y su primero quedó como un
    /// cobro de su día; ahí llega el de A, que todavía la lleva: B ve dos del 24 de agosto. A tiene el de B como estaba antes de
    /// regresar a «Solo» (`stopped`), como quedó, o todavía no.
    private enum Seen: CaseIterable { case stopped, charge, no }
    private func firstTwice(_ seen: Seen) throws -> (a: Phone, b: Phone, own: Expense, theirs: Expense) {
        let a = try Phone(), b = try Phone(), id = UUID().uuidString
        for (phone, fraction) in [(a, 0.000_1), (b, 0.000_3)] {
            try phone.use {
                let one = Expense(amount: 219, currencyMarker: "MXN", merchant: "Nube", date: at(8, 24).addingTimeInterval(fraction), category: "Servicios")
                (one.repeatsMonthly, one.repeatsThrough, one.fixedID) = (true, one.date, id)
                phone.context.insert(one)
                try phone.context.save()
            }
            try phone.open(now)
        }
        let own = try b.first()
        try a.sendRows(to: b)
        let theirs = try XCTUnwrap(b.repeating().first { $0 !== own })
        try b.choose(.payment, on: own, now)
        if seen == .stopped { try b.sendRows(to: a) }
        try b.choose(.alone, on: own, now)
        if seen == .charge { try b.sendRows(to: a) }
        XCTAssertNil(own.repeatsMonthly, "La serie sigue en el del 24 de septiembre")
        return (a, b, own, theirs)
    }

    /// B borra el de A, que es el que aún se repite: queda el suyo. La nota decía que el cobro se borró, llegaba antes, A quitaba el
    /// de B, y el del 24 de agosto se iba de los dos. La serie sí se detiene.
    func testDeletingOneOfTwoFirstsKeepsTheOneThatIsACharge() throws {
        for seen in Seen.allCases {
            for isLate in [false, true] {
                let what = "A tiene el de B: \(seen), abre antes de recibir el borrado: \(!isLate)", (a, b, _, theirs) = try firstTwice(seen)
                try b.delete(theirs)
                if !isLate { b.sendNotes(to: a); try a.open(now) }
                for hour in [0.0, 0, 25, 50, 75, 75] { try meet(b, a, hours(hour)) }
                for phone in [a, b] {
                    XCTAssertEqual(try days(phone), ["2026-08-24", "2026-09-24"], what)
                    XCTAssertEqual(try phone.repeating().count, 0, "Se detuvo. \(what)")
                }
            }
        }
    }

    /// Lo mismo, y antes B borra los demás cobros de la serie: el que queda es el único. A lo había quitado por repetido, y con la
    /// serie borrada y ningún otro cobro no regresaba. Si después también se borra, no vuelve.
    func testDeletingOneOfTwoFirstsKeepsTheOnlyOneLeft() throws {
        for seen in Seen.allCases {
            for isLate in [false, true] {
                let what = "A tiene el de B: \(seen), abre antes de recibir el borrado: \(!isLate)", (a, b, own, theirs) = try firstTwice(seen)
                while let last = try b.rows().last(where: { $0 !== own && $0 !== theirs }) { try b.delete(last) }
                try b.delete(theirs)
                XCTAssertEqual(try days(b), ["2026-08-24"], what)
                if !isLate { b.sendNotes(to: a); try a.open(now) }
                for hour in [0.0, 0, 25, 50, 75, 75] { try meet(b, a, hours(hour)) }
                for phone in [a, b] {
                    XCTAssertEqual(try days(phone), ["2026-08-24"], what)
                    XCTAssertEqual(try phone.repeating().count, 0, what)
                }
                try b.delete(b.charge())
                for hour in [75.0, 100, 125, 150] { try meet(b, a, hours(hour)) }
                XCTAssertEqual(try a.rows().count + b.rows().count, 0, "Borrado también, no regresa. \(what)")
            }
        }
    }

    /// A ve los dos primeros, detiene uno, mueve el otro y lo borra. B ya había quitado el detenido por repetido: tiene que regresar.
    func testMovingAndDeletingOneOfTwoFirstsKeepsTheStoppedOne() throws {
        for isBefore in [true, false] {
            let what = "B lo quitó antes: \(isBefore)", a = try Phone(), b = try Phone(), id = UUID().uuidString
            for (phone, fraction) in [(a, 0.000_1), (b, 0.000_3)] {
                try phone.use {
                    let one = Expense(amount: 219, currencyMarker: "MXN", merchant: "Nube", date: at(9, 24).addingTimeInterval(fraction), category: "Servicios")
                    (one.repeatsMonthly, one.repeatsThrough, one.fixedID) = (true, one.date, id)
                    phone.context.insert(one)
                    try phone.context.save()
                }
            }
            let own = try a.first()
            try b.sendRows(to: a)
            try a.stop(XCTUnwrap(a.repeating().first { $0 !== own }))
            if isBefore { try a.sendRows(to: b); try b.open(now); XCTAssertEqual(try b.rows().count, 1, what) }
            try a.move(own, to: at(9, 20))
            try a.delete(own)
            for hour in [0.0, 0, 25, 50, 75] { try meet(a, b, hours(hour)) }
            for phone in [a, b] {
                XCTAssertEqual(try days(phone), ["2026-09-24"], what)
                XCTAssertEqual(try phone.repeating().count, 0, what)
            }
            try a.delete(a.charge())
            for hour in [75.0, 100, 125, 150] { try meet(a, b, hours(hour)) }
            XCTAssertEqual(try a.rows().count + b.rows().count, 0, "Borrado también, no regresa. \(what)")
        }
    }

    /// Y si B borra los dos, ninguno regresa.
    func testDeletingBothFirstsRemovesThem() throws {
        for seen in Seen.allCases {
            for ownFirst in [false, true] {
                let what = "A tiene el de B: \(seen), primero el suyo: \(ownFirst)", (a, b, own, theirs) = try firstTwice(seen)
                for one in ownFirst ? [own, theirs] : [theirs, own] { try b.delete(one) }
                b.sendNotes(to: a)
                try a.open(now)
                for hour in [0.0, 0, 25, 50, 75, 100] { try meet(b, a, hours(hour)) }
                for phone in [a, b] { XCTAssertEqual(try days(phone), ["2026-09-24"], what) }
            }
        }
    }

    /// Al revés: B borra el suyo, y queda el de A, que aún se repite.
    func testDeletingTheChargeKeepsTheFirst() throws {
        for seen in Seen.allCases {
            let what = "A tiene el de B: \(seen)", (a, b, own, _) = try firstTwice(seen)
            try b.delete(own)
            b.sendNotes(to: a)
            try a.open(now)
            for hour in [0.0, 0, 25, 50, 75, 100] { try meet(b, a, hours(hour)) }
            for phone in [a, b] { XCTAssertEqual(try days(phone), ["2026-08-24", "2026-09-24"], what) }
        }
    }

    /// B lo deshace enseguida, y la nota tarda: A no lo detiene, y B, sin abrirse un mes, anota después lo que faltaba.
    func testUndoingOneOfTwoFirstsGoesOnRepeating() throws {
        for seen in Seen.allCases {
            for (isLate, isShut) in [(false, false), (false, true), (true, false), (true, true)] {
                let what = "A tiene el de B: \(seen), nota tarde: \(isLate), B sin abrirse: \(isShut)", (a, b, _, theirs) = try firstTwice(seen)
                let was = try b.delete(theirs)
                try b.sendRows(to: a); b.sendNotes(to: a)
                try a.open(now)
                try b.undo(was)
                try b.sendRows(to: a)
                if !isLate { b.sendNotes(to: a) }
                try a.open(now)
                try a.sendRows(to: b)
                if !isShut { try b.open(now) }
                for now in [at(11, 1), at(11, 2), at(11, 5), at(12, 30), at(12, 31)] { for _ in 0..<2 { try meet(b, a, now) } }
                for phone in [a, b] {
                    XCTAssertEqual(try days(phone), (8...12).map { ChargeName.day(of: at($0, 24), calendar: calendar) }, what)
                    XCTAssertEqual(try phone.repeating().count, 1, what)
                }
            }
        }
    }

    private func entry(_ n: Int, byHand: Bool = false, missing: Bool = false) -> SetAside.Entry {
        let date = at(1, 1).addingTimeInterval(Double(n) * 86_400), its = ChargeName(due: date, own: "\(n)", calendar: calendar)
        var row = BackupExpense(amount: 100, date: date, merchant: "Nube")
        (row.isRepeat, row.fixedOf, row.fixedID) = (true, "serie", its.id)
        return SetAside.Entry(row: row, charge: "serie|\(its.second)", byHand: byHand, at: Date.now.addingTimeInterval(Double(n) - 1_000), missedSince: missing ? .now : nil)
    }

    /// Con los 200 lugares llenos, lo corregido a mano y lo que falta se quedan; sale primero lo que se borró a mano.
    func testTheFullListKeepsWhatMattersMost() throws {
        let phone = try Phone()
        try phone.use {
            // Los dos que importan van primero y son los más viejos, como quedan al revisar la lista.
            let full = [entry(0, byHand: true), entry(1, missing: true)] + (2..<200).map { self.entry($0) }
            SetAside.save(full)
            XCTAssertEqual(SetAside.entries.count, 200)
            let more = (200..<205).map { self.entry($0) }
            for one in more { RecurringExpenses.answer(one.charge, row: "otro", gone: true) }
            SetAside.add(more)
            XCTAssertEqual(SetAside.entries.map(\.charge), full.map(\.charge), "Salen los cinco borrados a mano, aunque sean los más nuevos")
            SetAside.add((300..<350).map { self.entry($0) })
            let left = SetAside.entries
            XCTAssertEqual(left.count, 200)
            XCTAssertTrue(left.contains { $0.byHand } && left.contains { $0.missedSince != nil })
            XCTAssertEqual(left.filter { !$0.byHand && $0.missedSince == nil }.first?.charge, full[52].charge, "De los demás, los más viejos")
        }
    }

    /// Un respaldo con un gasto recuperado se restaura igual, aquí y en un iPhone vacío.
    func testABackupWithAnUndoneChargeRestoresTheSame() throws {
        let before = DailyBackup.Settings.current()
        defer { DailyBackup.Settings.restore(before) }
        for isEmpty in [false, true] {
            let (a, _) = try pair()
            try a.undo(a.delete(a.charge()))
            try a.correct(a.charge(), to: 640)
            XCTAssertTrue(try XCTUnwrap(a.charge().fixedID).contains("^"))
            let target = isEmpty ? try Phone() : a, said = try a.rows().map { [$0.merchant, "\($0.amount)", "\($0.date.timeIntervalSinceReferenceDate.rounded(.down))"] }
            let file = try a.use {
                try BackupSeal.seal(DailyBackup.snapshot(in: a.context, moneyContainer: nil), password: "prueba-clave", rounds: 1_000)
            }
            if !isEmpty { try a.delete(a.charge()) }
            try target.use {
                try DailyBackup.restore(BackupSeal.open(file, password: "prueba-clave"), into: target.container, money: nil)
                for hour in [0.0, 25, 50] {
                    let fresh = ModelContext(target.container)
                    _ = try RecurringExpenses.logDue(in: fresh, now: hours(hour))
                    // Restaurar anota lo que ya tocaba hasta el día de hoy de verdad: se compara lo que traía el respaldo.
                    let all = try fresh.fetch(FetchDescriptor<Expense>(sortBy: [SortDescriptor(\.date)])), rows = all.filter { $0.date < now }
                    XCTAssertEqual(Set(all.map(\.date)).count, all.count, "Un cobro quedó dos veces")
                    XCTAssertEqual(rows.map { [$0.merchant, "\($0.amount)", "\($0.date.timeIntervalSinceReferenceDate.rounded(.down))"] }, said, "Vacío: \(isEmpty), \(hour) h")
                }
            }
        }
    }
}
