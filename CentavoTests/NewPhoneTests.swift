import CentavoCore
import os
import SwiftData
import XCTest
@testable import Centavo

/// Un iPhone nuevo con la misma cuenta de Apple (2026-12-26, CI-1): encuentra el respaldo, lo abre sin
/// contraseña, espera lo que haya que esperar y nunca pisa lo que ya trajo iCloud.
@MainActor
final class NewPhoneTests: XCTestCase {
    private var folder = URL.temporaryDirectory
    private var file: URL { folder.appending(path: BackupRetention.fileName(for: now)) }
    private let now = Date(timeIntervalSince1970: 1_798_300_000)
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var suite: UserDefaults!
    private var before: [String: Any] = [:]
    private let id = Bundle.main.bundleIdentifier!
    /// Lo que pasó afuera.
    private var restored: [Int] = [], filled = 0, adopted: [String] = []
    private var steps: [NewPhone.Step] = []
    private var listed = true, fails = false
    private var beforeReplacing: (() -> Void)?
    /// Lo que pasa en la pausa de antes de escribir, cuando la pantalla alcanza a decirlo.
    private var whileDrawing: (() -> Void)?
    /// iCloud Drive ya enseña el archivo.
    private let isThere = OSAllocatedUnfairLock(initialState: true)

    override func setUp() async throws {
        before = UserDefaults.standard.persistentDomain(forName: id) ?? [:]
        folder = URL.temporaryDirectory.appending(path: "nuevo-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        container = try ModelContainer(for: Expense.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        suite = UserDefaults(suiteName: "nuevo-\(UUID().uuidString)")
        suite.set(Date.now, forKey: NewPhone.pendingKey)
        (restored, filled, adopted, steps, beforeReplacing, whileDrawing) = ([], 0, [], [], nil, nil)
        isThere.withLock { $0 = true }
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
        UserDefaults.standard.setPersistentDomain(before, forName: id)
    }

    /// Las llaves del iCloud de la persona, en una carpeta; el llavero de este iPhone, vacío.
    private func keys() -> BackupKeys {
        let place = folder.appending(path: "Llaves"), suite = "nuevo-llaves-" + folder.lastPathComponent
        return BackupKeys(folder: { place }, ring: .init(read: { [] }, write: { _ in true }), defaults: { UserDefaults(suiteName: suite)! })
    }

    private func seal(_ secret: String, expenses: Int = 3) throws {
        let rows = (0..<expenses).map { BackupExpense(amount: Decimal($0 + 1), date: now.addingTimeInterval(Double($0)), merchant: "Del respaldo") }
        let payload = BackupPayload(createdAt: now, writtenBy: "prueba", expenses: rows, settings: [:], money: nil)
        try BackupSeal.seal(payload, password: secret, rounds: BackupKeyring.rounds(for: secret)).write(to: file)
    }

    /// `pauses`: lo que cambia afuera en cada espera; sin más que esperar, se cancela.
    private func phone(cloud: @escaping @MainActor () -> CloudArrival.State = { .done }, password: String? = nil, listed: @escaping @MainActor () -> Bool = { true },
                       pauses: [@MainActor () throws -> Void] = []) -> NewPhone {
        var left = pauses[...]
        let keys = keys(), file = file
        var world = NewPhone.World()
        let isThere = isThere
        world.newest = { _ in isThere.withLock { $0 } && FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) ? file : nil }
        world.hasListed = { listed() }
        world.usesOwnCloud = { true }
        world.open = { try DailyBackup.open($0, password: $1, keys: keys) }
        world.cloud = cloud
        world.password = { password }
        world.adopt = { self.adopted.append($0); return true }
        world.restore = { payload, _, _, isStill in
            self.beforeReplacing?()
            if self.fails { throw DailyBackup.Failure.copyNotSaved }
            guard isStill() else { throw DailyBackup.Failure.cloudMoved }
            self.restored.append(payload.expenses.count)
        }
        world.fill = { _ in self.filled += 1 }
        world.draw = { self.whileDrawing?() }
        world.defaults = suite
        weak var asked: NewPhone?
        world.pause = { _ in
            if let step = asked?.step { self.steps.append(step) }
            guard let next = left.popFirst() else { throw CancellationError() }
            try next()
        }
        let phone = NewPhone(world: world)
        asked = phone
        return phone
    }

    private func add(_ count: Int) throws {
        for index in 0..<count { context.insert(Expense(amount: 5, merchant: "De iCloud", date: now.addingTimeInterval(Double(-index)))) }
        try context.save()
    }

    /// Caso 1: con la llave en su iCloud, nadie escribe nada.
    func testItOpensWithTheKeyInICloud() async throws {
        let secret = try keys().secretToLock(now: now)
        try seal(secret)
        let phone = phone()
        await phone.lookForBackup()
        XCTAssertNotNil(phone.found)
        await phone.recover(in: context)
        XCTAssertEqual(phone.step, .done)
        XCTAssertEqual(restored, [3])
        XCTAssertFalse(phone.isPending)
    }

    /// Lo que se dibuja mientras se recupera sale del respaldo: cuántos gastos y los días de este mes, los
    /// mismos que «Hoy» tendrá. Los de otros meses cuentan, pero no van en las barras.
    func testWhatIsDrawnComesFromTheBackup() throws {
        let calendar = Calendar.current, today = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 12)))
        func row(_ amount: Decimal, daysAgo: Int) -> BackupExpense {
            BackupExpense(amount: amount, date: calendar.date(byAdding: .day, value: -daysAgo, to: today)!, merchant: "Del respaldo")
        }
        let payload = BackupPayload(createdAt: today, writtenBy: "prueba", expenses: [row(50, daysAgo: 8), row(500, daysAgo: 1), row(70, daysAgo: 40)],
                                    settings: [BudgetStore.key: .text("3100")], money: nil)
        let brought = BroughtMonth(payload, now: today)
        XCTAssertEqual(brought.expenses, 3)
        XCTAssertEqual(brought.days.count, 31)
        XCTAssertEqual(brought.days[1], .init(kind: .past, spent: 0.5))
        XCTAssertEqual(brought.days[8].kind, .over)
        XCTAssertEqual(brought.days[9].kind, .today)
        XCTAssertEqual(brought.days[2].spent, 0)
        XCTAssertTrue(brought.days[10...].allSatisfy { $0 == .init(kind: .ahead, spent: 0) })
    }

    /// Los 31 días que se dibujan al recuperar son los de «Hoy» una vez recuperado, en altura y en color:
    /// con cobros reconocidos, un gasto fijo, otra moneda, uno que no cuenta y días en cero. Se comparan con
    /// lo que «Hoy» lee ya restaurado, no con la misma llamada. Un día rojo se volvía dorado al llegar (2026-12-26).
    func testItsDaysAreTheOnesOfHoy() throws {
        let calendar = Calendar.current, today = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 12)))
        func day(_ number: Int, month: Int = 12) -> Date { calendar.date(from: DateComponents(year: 2026, month: month, day: number, hour: 9))! }
        func charge(_ name: String, _ amount: Decimal, on number: Int, way: Subscription.Way?) -> Subscription {
            var one = Subscription(name: name, icon: "dumbbell", color: 1,
                                   terms: .init(from: day(number, month: 10), amount: amount, currency: "MXN", first: day(number, month: 10), day: number))
            one.way = way
            return one
        }
        let list = Subscription.encode([charge("Gimnasio", 650, on: 8, way: .payment), charge("Internet", 499, on: 15, way: nil), charge("Nube", 49, on: 1, way: .payment)])
        var rows = (1...26).filter { ![3, 12, 20].contains($0) }.map { BackupExpense(amount: Decimal(30 + $0 * 17 % 130), date: day($0), merchant: "Mercado \($0)") }
        rows += [BackupExpense(amount: 650, date: day(8), merchant: "Gimnasio"), BackupExpense(amount: 650, date: day(8, month: 11), merchant: "Gimnasio"),
                 BackupExpense(amount: 499, date: day(15), merchant: "Internet"), BackupExpense(amount: 49, date: day(30, month: 11), merchant: "Nube"),
                 BackupExpense(amount: 900, date: day(18), merchant: "Zapatos")]
        var rent = BackupExpense(amount: 7_000, date: day(5), merchant: "Renta")
        (rent.repeatsMonthly, rent.fixedID) = (true, UUID().uuidString)
        var abroad = BackupExpense(amount: 80, date: day(10), merchant: "Hotel")
        abroad.currencyMarker = "USD"
        var uncounted = BackupExpense(amount: 3_000, date: day(22), merchant: "Préstamo")
        (uncounted.countedAmount, uncounted.uncountedReason) = ("0", "prestamo")
        rows += [rent, abroad, uncounted]
        let settings: [String: BackupSetting] = [BudgetStore.key: .text("14000"), Subscription.key: .text(list)]
        let brought = BroughtMonth(BackupPayload(createdAt: today, writtenBy: "prueba", expenses: rows, settings: settings, money: nil), now: today)

        // Ya restaurado: los gastos en la base y la lista en los ajustes de este iPhone.
        for row in rows { context.insert(try Expense(backup: row)) }
        let before = SubscriptionBook.defaults.string(forKey: Subscription.key)
        SubscriptionBook.defaults.set(list, forKey: Subscription.key)
        defer { SubscriptionBook.defaults.set(before, forKey: Subscription.key) }
        let inputs = MonthInputs(viewed: today, now: today, isCurrent: true, budget: "14000", plans: "", subscriptions: SubscriptionBook.stored,
                                 currency: "MXN", mode: "", selectedDay: nil, selectedCategory: nil)
        let home = HomeModel().month(inputs, rows: try context.fetch(HomeModel.monthRows(of: today)), originals: try context.fetch(HomeModel.originals), in: context)
        let days = KeyMonth.Day.all(of: home.code)
        XCTAssertEqual(days.count, 31)
        for number in 1...31 { XCTAssertEqual(brought.days[number - 1], days[number - 1], "El día \(number) cambia al llegar a «Hoy»") }
        // Lo que se pagó de los cobros no pone el día en rojo; los zapatos sí; y el 3 no tuvo nada.
        XCTAssertEqual([8, 15, 18].map { brought.days[$0 - 1].kind }, [.past, .past, .over])
        XCTAssertEqual(brought.days[2], .init(kind: .past, spent: 0))
    }

    /// Un pago de Wallet que llega en la pausa de antes de escribir no se pisa: ya hay un gasto, y se pregunta.
    func testAPaymentInThePauseBeforeWritingIsKept() async throws {
        try seal(try keys().secretToLock(now: now))
        var asked = 0
        whileDrawing = { [self] in
            asked += 1
            guard asked == 1 else { return }
            // Como el atajo: en su propio contexto, sobre la misma base.
            let shortcut = ModelContext(container)
            shortcut.insert(Expense(amount: 47.5, merchant: "Tienda", card: "Banco azul", date: now, rawAmount: "$47.50"))
            do { try shortcut.save() } catch { XCTFail("\(error)") }
        }
        let phone = phone()
        await phone.lookForBackup()
        await phone.recover(in: context)
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(restored, [], "Escribió encima del pago que acababa de llegar")
        XCTAssertEqual(phone.step, .differs(here: 1, inBackup: 3))
        XCTAssertTrue(phone.isPending, "Dio por terminado sin recuperar")
        XCTAssertEqual(try context.fetch(FetchDescriptor<Expense>()).map(\.merchant), ["Tienda"])
    }

    /// Si la app se cierra en esa pausa, todavía no se ha tocado nada; al abrirla otra vez, se recupera.
    func testClosedInThePauseBeforeWritingNothingHasChanged() async throws {
        try seal(try keys().secretToLock(now: now))
        RestoreJournal.forget()
        let first = phone(), settings = UserDefaults.standard.persistentDomain(forName: id) as NSDictionary?
        var looked = false
        whileDrawing = { [self] in
            looked = true
            XCTAssertFalse(RestoreJournal.isPending, "Ya había empezado a escribir")
            let rows = try? context.fetchCount(FetchDescriptor<Expense>())
            XCTAssertEqual(rows, 0)
            XCTAssertFalse(context.hasChanges)
            XCTAssertEqual(UserDefaults.standard.persistentDomain(forName: id) as NSDictionary?, settings, "Cambió un ajuste")
            XCTAssertTrue(first.isPending)
            XCTAssertEqual(adopted, [])
            XCTAssertEqual(restored, [])
        }
        await first.lookForBackup()
        await first.recover(in: context)
        XCTAssertTrue(looked)
        // Abierta otra vez con lo que había entonces: lo encuentra y lo recupera una vez.
        (restored, adopted, whileDrawing) = ([], [], nil)
        suite.set(Date.now, forKey: NewPhone.pendingKey)
        let again = phone()
        await again.lookForBackup()
        await again.recover(in: context)
        XCTAssertEqual(again.step, .done)
        XCTAssertEqual(restored, [3])
    }

    /// Mientras no se abre el respaldo, no hay cifra que enseñar; al abrirlo, la suya.
    func testNoFigureUntilTheBackupOpens() async throws {
        try seal(BackupKey.make(now: now).secret)
        let late = phone(pauses: [{}])
        await late.lookForBackup()
        await late.recover(in: context)
        XCTAssertNil(late.brings)
        try seal(try keys().secretToLock(now: now), expenses: 4)
        let ready = phone()
        await ready.lookForBackup()
        await ready.recover(in: context)
        XCTAssertEqual(ready.brings?.expenses, 4)
    }

    /// Caso 1: la llave llega después. Mientras, lo dice y no cambia nada.
    func testItWaitsForAKeyThatIsLate() async throws {
        let secret = try keys().secretToLock(now: now), place = folder.appending(path: "Llaves"), away = folder.appending(path: "todavia-no")
        try seal(secret)
        try FileManager.default.moveItem(at: place, to: away)
        let phone = phone(pauses: [{}, { XCTAssertEqual(self.restored, []) }, { try FileManager.default.moveItem(at: away, to: place) }])
        await phone.lookForBackup()
        await phone.recover(in: context)
        XCTAssertEqual(steps, [.waitingForKey, .waitingForKey, .waitingForKey])
        XCTAssertEqual(phone.step, .done)
        XCTAssertEqual(restored, [3])
    }

    /// Si se va a la mitad de la espera, nada cambió y sigue pendiente.
    func testLeavingWhileItWaitsChangesNothing() async throws {
        try seal(BackupKey.make(now: now).secret)
        let phone = phone(pauses: [{}])
        await phone.lookForBackup()
        await phone.recover(in: context)
        XCTAssertEqual(phone.step, .idle)
        XCTAssertEqual(restored, [])
        XCTAssertTrue(phone.isPending)
    }

    /// Caso 2: espera a que iCloud termine, y lo que trajo se queda.
    func testItWaitsForICloudAndNeverGoesOverWhatItBrought() async throws {
        try seal(try keys().secretToLock(now: now))
        var state = CloudArrival.State.coming
        let phone = phone(cloud: { state }, pauses: [{ XCTAssertEqual(self.restored, []) }, { try self.add(3); state = .done }])
        await phone.lookForBackup()
        await phone.recover(in: context)
        XCTAssertEqual(steps, [.waitingForCloud, .waitingForCloud])
        XCTAssertEqual(phone.step, .done)
        XCTAssertEqual(restored, [])
        XCTAssertEqual(filled, 1)
    }

    /// Caso 2: si no se puede saber, pregunta; y solo con su sí sigue.
    func testWithoutAWordFromICloudItAsks() async throws {
        try seal(try keys().secretToLock(now: now))
        let phone = phone(cloud: { .unknown })
        await phone.lookForBackup()
        await phone.recover(in: context)
        XCTAssertEqual(phone.step, .asking)
        XCTAssertEqual(restored, [])
        await phone.recover(in: context, anyway: true)
        XCTAssertEqual(phone.step, .done)
        XCTAssertEqual(restored, [3])
    }

    /// Caso 4: uno de antes pide su contraseña, y este iPhone sigue con ella.
    func testAnOldOneAsksForItsPassword() async throws {
        try seal("la de siempre")
        let phone = phone()
        await phone.lookForBackup()
        await phone.recover(in: context)
        XCTAssertEqual(phone.step, .needsPassword(wrong: false))
        await phone.recover(in: context, password: "otra")
        XCTAssertEqual(phone.step, .needsPassword(wrong: true))
        XCTAssertEqual(restored, [])
        await phone.recover(in: context, password: "la de siempre")
        XCTAssertEqual(phone.step, .done)
        XCTAssertEqual(restored, [3])
        XCTAssertEqual(adopted, ["la de siempre"])
    }

    /// Un pago de Wallet que ya cayó aquí no se cambia por el respaldo, ni al revés, sin decirlo.
    func testFarFewerExpensesThanTheBackupAreCompared() async throws {
        try seal(try keys().secretToLock(now: now), expenses: 20)
        try add(1)
        let phone = phone()
        await phone.lookForBackup()
        await phone.recover(in: context)
        XCTAssertEqual(phone.step, .differs(here: 1, inBackup: 20))
        XCTAssertEqual(restored, [])
        XCTAssertEqual(filled, 0)
    }

    /// Entró directo a «Hoy» porque iCloud ya sabía de la persona: lo demás llega sin preguntar.
    func testUnderHoyTheRestComesByItself() async throws {
        try seal(try keys().secretToLock(now: now))
        var state = CloudArrival.State.coming
        let phone = phone(cloud: { state }, pauses: [{ try self.add(3); state = .done }])
        await phone.settle(in: context)
        XCTAssertEqual(filled, 1)
        XCTAssertEqual(restored, [])
        XCTAssertFalse(phone.isPending)
        XCTAssertFalse(phone.isArriving)
    }

    /// iCloud terminó sin ningún gasto y hay respaldo: se ofrece, no se deja «Hoy» vacío y ya.
    func testUnderHoyWithNothingItOffersTheBackup() async throws {
        try seal(try keys().secretToLock(now: now))
        let phone = phone()
        await phone.settle(in: context)
        XCTAssertTrue(phone.offersBackup)
        XCTAssertTrue(phone.isPending)
        XCTAssertEqual(restored, [])
    }

    // MARK: Lo que encontró la revisión independiente

    /// Contraseña escrita y nada que decir de iCloud: el sí de después no la vuelve a pedir.
    func testAPasswordAndNoWordFromICloudEndUpRestored() async throws {
        try seal("la de siempre")
        let phone = phone(cloud: { .unknown }, pauses: Array(repeating: {}, count: 40))
        await phone.lookForBackup()
        await phone.recover(in: context)
        await phone.recover(in: context, password: "la de siempre")
        XCTAssertEqual(phone.step, .asking)
        await phone.recover(in: context, waits: true)
        XCTAssertEqual(steps.count, 20, "«Seguir esperando» espera antes de preguntar otra vez")
        XCTAssertEqual(phone.step, .asking)
        await phone.recover(in: context, anyway: true)
        XCTAssertEqual(phone.step, .done)
        XCTAssertEqual(restored, [3])
    }

    /// iCloud empezó a bajar mientras se guardaba la copia: no se pisa lo que llegó.
    func testWhatArrivesDuringTheCopyIsNotReplaced() async throws {
        try seal(try keys().secretToLock(now: now))
        beforeReplacing = { try? self.add(3) }
        let phone = phone()
        await phone.lookForBackup()
        await phone.recover(in: context)
        XCTAssertEqual(phone.step, .done)
        XCTAssertEqual(restored, [])
        XCTAssertEqual(filled, 1)
    }

    /// Entró directo a «Hoy» y iCloud Drive tarda en enseñar el respaldo: espera, no da por hecho que no hay.
    func testUnderHoyItWaitsForICloudToListTheFiles() async throws {
        try seal(try keys().secretToLock(now: now))
        try add(3)
        isThere.withLock { $0 = false }
        listed = false
        let phone = phone(listed: { self.listed }, pauses: [{ XCTAssertFalse(self.listed) }, { self.isThere.withLock { $0 = true }; self.listed = true }])
        await phone.settle(in: context)
        XCTAssertEqual(filled, 1)
        XCTAssertFalse(phone.isPending)
    }

    /// El primer respaldo de un iPhone nuevo no se adelanta al que ya había, ni después se confunde con él.
    func testItsOwnBackupDoesNotPassForTheOneItHad() async throws {
        let start = try XCTUnwrap(suite.object(forKey: NewPhone.pendingKey) as? Date)
        isThere.withLock { $0 = false }
        listed = false
        let phone = phone(listed: { self.listed })
        XCTAssertFalse(phone.mayBackUp(now: start + 2 * 3600), "iCloud Drive aún no dice qué hay")
        listed = true
        XCTAssertFalse(phone.mayBackUp(now: start + 60))
        XCTAssertTrue(phone.mayBackUp(now: start + 3600))
        NewPhone.noteFirstBackup(at: now, defaults: suite)
        NewPhone.noteFirstBackup(at: now + 86_400, defaults: suite)
        XCTAssertEqual(suite.object(forKey: NewPhone.firstKey) as? Date, now)

        let old = BackupRetention.fileName(for: now - 86_400), mine = BackupRetention.fileName(for: now), next = BackupRetention.fileName(for: now + 86_400)
        XCTAssertEqual(DailyBackup.older([old, mine, next, ".\(old).icloud", "otro"], than: now), [old, ".\(old).icloud"])
        XCTAssertEqual(DailyBackup.older([old, mine], than: nil), [old, mine])

        isThere.withLock { $0 = true }
        try seal(try keys().secretToLock(now: now))
        await phone.lookForBackup()
        XCTAssertFalse(phone.mayBackUp(now: start + 3600), "hay uno y falta contestar")
        phone.finish()
        XCTAssertTrue(phone.mayBackUp(now: start + 60))
    }

    /// Sobre «Hoy» se ofrece, y «Ahora no» es una respuesta.
    func testNotNowOverHoyIsAnAnswer() async throws {
        try seal(try keys().secretToLock(now: now))
        let phone = phone()
        await phone.settle(in: context)
        XCTAssertTrue(phone.offersBackup)
        XCTAssertEqual(phone.step, .idle)
        phone.leave()
        XCTAssertFalse(phone.isPending)
        await phone.settle(in: context)
        XCTAssertFalse(phone.offersBackup)
    }

    /// Uno de antes, con contraseña, no se abandona callado; y uno que no baja se intenta en la próxima.
    func testUnderHoyAnOldOneIsOfferedAndOneNotHereYetIsTriedAgain() async throws {
        try seal("la de siempre")
        try add(3)
        let old = phone()
        await old.settle(in: context)
        XCTAssertTrue(old.offersBackup)
        XCTAssertTrue(old.isPending)

        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        XCTAssertThrowsError(try DailyBackup.open(file, password: nil, keys: keys())) { XCTAssertEqual($0 as? DailyBackup.Failure, .notDownloaded) }
        let away = phone()
        await away.settle(in: context)
        XCTAssertFalse(away.offersBackup)
        XCTAssertTrue(away.isPending)
        // Un día después puede no llegar nunca: decide la persona.
        await away.settle(in: context, now: .now + 2 * 86_400)
        XCTAssertTrue(away.offersBackup)
    }

    /// Sin saber todavía cuál es la carpeta de iCloud, el respaldo del día no se adelanta.
    func testTheDailyBackupWaitsWithoutTheFolder() {
        UserDefaults.standard.removeObject(forKey: DailyBackup.folderKey)
        XCTAssertTrue(NewPhone.World().usesOwnCloud())
        UserDefaults.standard.set(Data([1]), forKey: DailyBackup.folderKey)
        XCTAssertFalse(NewPhone.World().usesOwnCloud(), "la eligió la persona")
        XCTAssertFalse(DailyBackup.isLate(firstTry: nil, now: now))
        XCTAssertFalse(DailyBackup.isLate(firstTry: now, now: now + 86_400))
        XCTAssertTrue(DailyBackup.isLate(firstTry: now, now: now + 4 * 86_400))
    }

    /// Lo ya contestado no se arrastra después de «Ahora no».
    func testNotNowForgetsWhatWasAnswered() async throws {
        try seal(try keys().secretToLock(now: now))
        let phone = phone(cloud: { .unknown })
        await phone.lookForBackup()
        fails = true
        await phone.recover(in: context, anyway: true)
        guard case .failed = phone.step else { return XCTFail("\(phone.step)") }
        fails = false
        phone.leave()
        await phone.recover(in: context)
        XCTAssertEqual(phone.step, .asking, "«Recuperar ahora» era para esa vez")
        XCTAssertEqual(restored, [])
    }

    // MARK: Lo que iCloud no baja

    private func money(_ name: String) throws -> BackupMoney {
        let box = try MoneyStore.inMemory()
        try MoneyStore.add(MoneyAccount(name: name, kind: .account, currency: "MXN"), balance: 500, rate: nil, in: ModelContext(box), mainCurrency: "MXN")
        return try XCTUnwrap(DailyBackup.moneySnapshot(box))
    }

    private func names(_ container: ModelContainer) throws -> [String] {
        try ModelContext(container).fetch(FetchDescriptor<MoneyAccount>()).map(\.name)
    }

    func testTheRestGoesOnlyWhereThereIsNothing() throws {
        let defaults = UserDefaults.standard, mine = "soloDelRespaldo"
        for key in [BudgetStore.key, BudgetHistory.key, UserCatalog.categoriesKey, Subscription.key, AllowanceMode.key, mine] { defaults.removeObject(forKey: key) }
        defaults.set("repartir", forKey: AllowanceMode.key)
        let settings: [String: BackupSetting] = [BudgetStore.key: .text("9000"), AllowanceMode.key: .text("acumular"), UserCatalog.categoriesKey: .text("viejas"),
                                                 Subscription.key: .text("[1]"), mine: .flag(true), WalletWatch.oldArrivalKey: .number(5)]
        let payload = BackupPayload(createdAt: now, writtenBy: "prueba", expenses: [], settings: settings, money: try money("Del respaldo"))
        let empty = try MoneyStore.inMemory()
        try DailyBackup.fillTheRest(from: payload, money: empty) { $0 == UserCatalog.categoriesKey ? "de iCloud" : nil }
        XCTAssertEqual(try names(empty), ["Del respaldo"])
        XCTAssertEqual(defaults.string(forKey: BudgetStore.key), "9000")
        XCTAssertEqual(defaults.string(forKey: AllowanceMode.key), "repartir", "lo de aquí no se pisa")
        XCTAssertNil(defaults.string(forKey: UserCatalog.categoriesKey), "eso lo trae iCloud")
        XCTAssertNil(defaults.string(forKey: Subscription.key), "los cobros los junta iCloud")
        XCTAssertTrue(defaults.bool(forKey: mine))
        XCTAssertNil(defaults.object(forKey: WalletWatch.oldArrivalKey), "Wallet es de cada iPhone")

        let full = try MoneyStore.inMemory()
        try MoneyStore.add(MoneyAccount(name: "Mía", kind: .account, currency: "MXN"), balance: 1, rate: nil, in: ModelContext(full), mainCurrency: "MXN")
        defaults.set("100", forKey: BudgetStore.key)
        try DailyBackup.fillTheRest(from: payload, money: full) { _ in nil }
        XCTAssertEqual(try names(full), ["Mía"])
        XCTAssertEqual(defaults.string(forKey: BudgetStore.key), "100")
    }

    // MARK: El respaldo de cada día

    func testANewPhoneDoesNotChangeWhatLocksTheBackupsByItself() throws {
        try seal("la de siempre")
        let old = try Data(contentsOf: file)
        XCTAssertThrowsError(try DailyBackup.password(of: old, others: [])) { XCTAssertEqual($0 as? DailyBackup.Failure, .passwordElsewhere) }
        XCTAssertEqual(try DailyBackup.password(of: old, others: ["la de siempre"]), "la de siempre")
        try seal(BackupKey.make(now: now).secret)
        XCTAssertNil(try DailyBackup.password(of: try Data(contentsOf: file), others: []))
        XCTAssertNil(try DailyBackup.password(of: nil, others: []))
        XCTAssertNil(try DailyBackup.password(of: Data("no".utf8), others: []))
    }

    func testOnceADayAndNeverOverHalfOfICloud() {
        XCTAssertFalse(DailyBackup.isDue(last: now, tried: nil, now: now + 60))
        XCTAssertTrue(DailyBackup.isDue(last: now, tried: nil, now: now + 86_400))
        XCTAssertFalse(DailyBackup.isDue(last: nil, tried: now, now: now + 60))
        XCTAssertTrue(DailyBackup.isDue(last: nil, tried: now, now: now + 3600))
        for hasBackedUp in [true, false] {
            XCTAssertFalse(DailyBackup.mayRun(.coming, hasBackedUp: hasBackedUp))
            XCTAssertTrue(DailyBackup.mayRun(.done, hasBackedUp: hasBackedUp))
            XCTAssertEqual(DailyBackup.mayRun(.unknown, hasBackedUp: hasBackedUp), hasBackedUp)
        }
    }

    func testWithoutICloudItSaysItFromTheFirstDay() {
        XCTAssertTrue(DailyBackup.isOnlyHere(hasAccount: false, defaults: suite, now: now))
        XCTAssertFalse(DailyBackup.isOnlyHere(hasAccount: true, defaults: suite, now: now))
        DailyBackup.sayLater(now: now, defaults: suite)
        XCTAssertFalse(DailyBackup.isOnlyHere(hasAccount: false, defaults: suite, now: now + 86_400))
        XCTAssertTrue(DailyBackup.isOnlyHere(hasAccount: false, defaults: suite, now: now + 8 * 86_400))
    }

    // MARK: Los respaldos de antes y después del cambio de nombre (2026-12-26)

    private func put(_ name: String, expenses: Int) throws {
        let rows = (0..<expenses).map { BackupExpense(amount: Decimal($0 + 1), date: now.addingTimeInterval(Double($0)), merchant: "Del respaldo") }
        let payload = BackupPayload(createdAt: now, writtenBy: "prueba", expenses: rows, settings: [:], money: nil)
        try BackupSeal.seal(payload, password: "clave-prueba", rounds: 1_000).write(to: folder.appending(path: name))
    }

    /// Encuentra y abre el más reciente, se llame como se llame; de un mismo día, el del nombre de hoy.
    func testItFindsTheNewestWhateverItsName() throws {
        let cases: [(files: [String], newest: String)] = [
            (["al-dia-2026-12-24.aldia"], "al-dia-2026-12-24.aldia"),
            (["spendiem-2026-12-24.spendiem"], "spendiem-2026-12-24.spendiem"),
            (["al-dia-2026-12-24.aldia", "spendiem-2026-12-25.spendiem"], "spendiem-2026-12-25.spendiem"),
            (["al-dia-2026-12-25.aldia", "spendiem-2026-12-24.spendiem"], "al-dia-2026-12-25.aldia"),
            (["al-dia-2026-12-25.aldia", "spendiem-2026-12-25.spendiem"], "spendiem-2026-12-25.spendiem"),
        ]
        for (files, newest) in cases {
            for name in try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)) { try FileManager.default.removeItem(at: folder.appending(path: name)) }
            for (index, name) in files.enumerated() { try put(name, expenses: index + 2) }
            let found = try XCTUnwrap(DailyBackup.newest(in: folder, now: now), "\(files)")
            XCTAssertEqual(found.lastPathComponent, newest, "\(files)")
            let count = try XCTUnwrap(files.firstIndex(of: newest)) + 2
            XCTAssertEqual(try DailyBackup.open(found, password: "clave-prueba", keys: keys()).payload.expenses.count, count, "\(files)")
        }
    }

    /// Lo que falta bajar de iCloud también cuenta, con cualquiera de los dos nombres.
    func testItFindsOneStillInICloudWhateverItsName() throws {
        for (hidden, name) in [(".al-dia-2026-12-25.aldia.icloud", "al-dia-2026-12-25.aldia"), (".spendiem-2026-12-25.spendiem.icloud", "spendiem-2026-12-25.spendiem")] {
            let place = folder.appending(path: name + "-carpeta", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            try Data().write(to: place.appending(path: hidden))
            XCTAssertEqual(DailyBackup.newest(in: place, now: now)?.lastPathComponent, name)
        }
    }

    /// «Ver respaldos anteriores» enseña uno por día, también el día en que cambió el nombre.
    func testEachDayIsListedOnceWhateverItsName() throws {
        for name in ["al-dia-2026-12-24.aldia", "al-dia-2026-12-25.aldia", "spendiem-2026-12-25.spendiem", "spendiem-2026-12-26.spendiem"] { try put(name, expenses: 1) }
        XCTAssertEqual(DailyBackup.previous(in: folder).map(\.url.lastPathComponent),
                       ["spendiem-2026-12-26.spendiem", "spendiem-2026-12-25.spendiem", "al-dia-2026-12-24.aldia"])
    }
}

/// Wallet y la automatización son de cada iPhone, aunque los datos vengan de otro.
final class ThisPhoneTests: XCTestCase {
    private var defaults: UserDefaults!
    private let kept = OSAllocatedUnfairLock<ThisPhone.Mark.Found>(initialState: .missing)

    override func setUp() { defaults = UserDefaults(suiteName: "este-\(UUID().uuidString)"); kept.withLock { $0 = .missing } }

    private func start(passwordMissing: Bool = false) {
        let kept = kept
        ThisPhone.start(defaults: defaults, mark: .init(read: { kept.withLock { $0 } }, write: { mark in
            kept.withLock { found in
                if found == .unavailable { return false }
                found = .mark(mark)
                return true
            }
        }),
                        isMissingItsPassword: passwordMissing)
    }

    func testAnEmptyOneIsNewAndWaitsForWhatItHad() {
        start()
        XCTAssertTrue(defaults.bool(forKey: ThisPhone.isNewKey))
        XCTAssertNotNil(defaults.object(forKey: NewPhone.pendingKey))
    }

    /// Atajos la abrió antes de desbloquear el iPhone: los ajustes se leen vacíos y no es uno nuevo.
    func testBeforeTheFirstUnlockNothingIsDecided() {
        kept.withLock { $0 = .unavailable }
        start()
        XCTAssertFalse(defaults.bool(forKey: ThisPhone.isNewKey))
        XCTAssertNil(defaults.object(forKey: ThisPhone.markKey))
        XCTAssertNil(defaults.object(forKey: NewPhone.pendingKey))
    }

    /// Quien ya la usaba no ve «Wallet sin conectar» al actualizar.
    func testWhoeverWasAlreadyHereKeepsWallet() {
        defaults.set(true, forKey: "onboarded")
        defaults.set(700.0, forKey: WalletWatch.oldArrivalKey)
        start(); start()
        XCTAssertFalse(defaults.bool(forKey: ThisPhone.isNewKey))
        XCTAssertNil(defaults.object(forKey: NewPhone.pendingKey))
        XCTAssertEqual(defaults.double(forKey: WalletWatch.lastArrivalKey), 700)
    }

    /// Los datos pasados de un iPhone a otro traen todo menos la marca del llavero.
    func testDataMovedToAnotherIPhoneForgetsWalletAndTheAutomation() {
        defaults.set(true, forKey: "onboarded")
        start()
        defaults.set(700.0, forKey: WalletWatch.lastArrivalKey)
        defaults.set(Date.now, forKey: ThisPhone.automationKey)
        kept.withLock { $0 = .unavailable }
        start()
        XCTAssertEqual(defaults.double(forKey: WalletWatch.lastArrivalKey), 700, "un llavero que no se puede leer no es otro iPhone")
        kept.withLock { $0 = .missing }
        start()
        XCTAssertEqual(defaults.double(forKey: WalletWatch.lastArrivalKey), 0)
        XCTAssertNil(defaults.object(forKey: ThisPhone.automationKey))
        XCTAssertTrue(defaults.bool(forKey: ThisPhone.isNewKey))
        XCTAssertNil(defaults.object(forKey: NewPhone.pendingKey), "sus gastos ya están")
    }

    func testMovedBeforeThisVersionIsNoticedByItsPassword() {
        defaults.set(true, forKey: "onboarded")
        defaults.set(700.0, forKey: WalletWatch.oldArrivalKey)
        defaults.set(Date.now, forKey: DailyBackup.lastKey)
        start(passwordMissing: true)
        XCTAssertEqual(defaults.double(forKey: WalletWatch.lastArrivalKey), 0)
    }

    func testTheBackupDoesNotCarryItToAnotherIPhone() {
        for key in [WalletWatch.lastArrivalKey, WalletWatch.oldArrivalKey, ThisPhone.markKey, ThisPhone.isNewKey, ThisPhone.automationKey, NewPhone.pendingKey,
                    CaptureArrival.dateKey, RestoreJournal.outcomeKey] {
            XCTAssertFalse(DailyBackup.Settings.isOurs(key), key)
        }
    }
}
