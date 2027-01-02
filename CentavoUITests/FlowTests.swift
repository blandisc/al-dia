import CoreLocation
import XCTest

@MainActor
extension XCTestCase {
    /// The keyboard can already be gone while the page is still moving. Wait for three
    /// identical readings, independently of whether the layout passes the assertions.
    @discardableResult
    func settled<T: Equatable>(_ name: String, file: StaticString = #filePath, line: UInt = #line,
                               read: () -> T) -> T {
        let deadline = ContinuousClock.now + .seconds(6)
        var previous = read()
        var matches = 0
        var readings = 0
        // On a slow machine one reading takes over a second: six seconds alone gave too few to find three alike.
        while ContinuousClock.now < deadline || readings < 12 {
            readings += 1
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
            let current = read()
            matches = current == previous ? matches + 1 : 0
            if matches == 2 { return current }
            previous = current
        }
        XCTFail("No se estabilizó \(name). Última medida: \(previous)", file: file, line: line)
        return previous
    }

    fileprivate func addExpenseButton(in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == 'Anotar gasto' OR label == 'Add expense'")).firstMatch
    }

    fileprivate func homeLayout(of element: XCUIElement, in app: XCUIApplication) -> HomeLayout {
        let plus = addExpenseButton(in: app)
        let search = app.buttons.matching(NSPredicate(format: "label == 'Buscar' OR label == 'Search'")).firstMatch
        let nav = app.navigationBars.firstMatch
        let bars = [app.tabBars.firstMatch, app.toolbars.firstMatch]
        return HomeLayout(window: app.windows.firstMatch.frame, row: element.exists ? element.frame : .zero,
                          navigation: nav.exists ? nav.frame : nil, bars: bars.compactMap { $0.exists ? $0.frame : nil },
                          plus: plus.exists ? plus.frame : nil, search: search.exists ? search.frame : nil)
    }

    /// On «Hoy», XCTest still calls a button behind the glass hittable. Drag from the list
    /// and hold so a small correction doesn't fling the button behind the opposite bar.
    @discardableResult
    func revealOnHome(_ element: XCUIElement, in app: XCUIApplication, towardTop: Bool = false,
                      file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let window = app.windows.firstMatch
        let surface: XCUIElement = ProcessInfo.processInfo.environment["CENTAVO_ABIERTO"] != nil ? window : app
        // A tall notice (largest type) fits in a narrow range: each change of direction halves the drag,
        // or it would go past it both ways without ever stopping there.
        var reach = 0.28
        var wentBack: Bool?
        for attempt in 0...30 {
            let layout = settled("el renglón y las barras de Hoy", file: file, line: line) {
                homeLayout(of: element, in: app)
            }
            if layout.fits, element.isHittable { return element }
            guard attempt < 30 else {
                XCTFail("No quedó completo entre las barras: \(element), \(layout)", file: file, line: line)
                break
            }
            let back = layout.row.isEmpty ? towardTop : layout.row.minY < layout.top
            if let wentBack, wentBack != back { reach = max(reach / 2, 0.05) }
            wentBack = back
            let start = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: back ? 0.42 : 0.42 + reach))
            let end = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: back ? 0.42 + reach : 0.42))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        return element
    }

    /// On the closed Duo the system can move Back to a side toolbar.
    func backFromBackup(in app: XCUIApplication) {
        let back = app.navigationBars.buttons.firstMatch
        if back.exists && back.isHittable {
            back.tap()
        } else {
            // En el Duo cerrado «‹» va a la derecha, bajo la hora, fuera de la barra; XCTest la llama Other.
            let names = ["Atrás", "Back", "Ajustes", "Settings", "BackButton"]
            let side = app.descendants(matching: .any).matching(NSPredicate(format: "label IN %@ OR identifier IN %@", names, names)).firstMatch
            XCTAssertTrue(side.waitForExistence(timeout: 5), "Falta la flecha de regreso")
            side.tap()
        }
    }

    /// «Presupuesto» in «Más» (2026-11-11: it was «Presupuesto del mes»). The carousel's page dot
    /// is a button called «Presupuesto» too, 44 pt wide: the menu's is the wide one.
    func budgetMenuItem(_ app: XCUIApplication) -> XCUIElement {
        let named = app.buttons.matching(NSPredicate(format: "label == 'Presupuesto'"))
        _ = named.firstMatch.waitForExistence(timeout: 5)
        for index in 0..<named.count where named.element(boundBy: index).frame.width > 100 {
            return named.element(boundBy: index)
        }
        return named.element(boundBy: max(named.count - 1, 0))
    }
}

/// Uses the app the way a person does and checks what comes out. Each test starts from a
/// fresh in-memory store, so none depends on another.
@MainActor
final class FlowTests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.appearance = .dark
    }

    // MARK: Helpers

    /// Open on its side, the iPhone Duo makes XCUITest measure the app turned: gestures on it move
    /// nothing. On its window they do (2026-12-25, `scripts/duopose` of the house).
    private static let isOpen = ProcessInfo.processInfo.environment["CENTAVO_ABIERTO"] != nil
    private func surface(_ app: XCUIApplication) -> XCUIElement { Self.isOpen ? app.windows.firstMatch : app }

    /// The switch itself, by name when a point of its row lands elsewhere.
    private func press(_ toggle: XCUIElement) {
        let knob = toggle.switches.firstMatch
        if Self.isOpen, knob.exists { knob.tap() } else { toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap() }
    }

    private func launch(demo: Bool = false, budget: Bool = false,
                        extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        var arguments = ["-AppleLanguages", "(es-MX)", "-AppleLocale", "es_MX",
                         "-centavo-sin-animaciones"]
        arguments += [demo ? "-centavo-demo" : "-centavo-empty"]
        if !extra.contains("-monthlyBudget") { arguments += ["-monthlyBudget", budget ? "8000" : ""] }
        // A swipe inside «···» can pick «Ver como», and the simulator keeps it for every test after (2027-01-01).
        if !extra.contains("-whereItGoesStyle") { arguments += ["-whereItGoesStyle", "bar"] }
        if ProcessInfo.processInfo.environment["CENTAVO_ANIMA"] != nil { arguments.removeAll { $0 == "-centavo-sin-animaciones" } }
        app.launchArguments = arguments + extra
        // Another hour of the day, for what depends on it: `TEST_RUNNER_CENTAVO_ZONA=Asia/Tokyo`.
        if let zone = ProcessInfo.processInfo.environment["CENTAVO_ZONA"] { app.launchEnvironment["TZ"] = zone }
        app.launch()
        XCTAssertTrue(app.buttons["Anotar gasto"].waitForExistence(timeout: 20),
                      "La pantalla principal no abrió")
        return app
    }

    /// Waits for an element; if it never shows up, attaches the screen and its hierarchy so the
    /// failure can be diagnosed without guessing, then fails.
    @discardableResult
    private func require(_ element: XCUIElement, _ message: String,
                         timeout: TimeInterval = 10) -> XCUIElement {
        if !element.waitForExistence(timeout: timeout) {
            snap("fallo-\(message.prefix(40))")
            let tree = XCTAttachment(string: XCUIApplication().debugDescription)
            tree.name = "jerarquia"
            tree.lifetime = .keepAlways
            add(tree)
            XCTFail(message)
        }
        return element
    }

    private func snap(_ name: String) {
        // The open iPhone Duo's screen is another one: its picture is taken from outside, meanwhile.
        if Self.isOpen {
            print("FOTO \(Int(Date().timeIntervalSince1970)) \(name)")
            sleep(4)
        }
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Turns a switch on. Its knob sits at the right edge (the middle of the row is the label),
    /// and the keyboard may still be settling, so it retries and checks.
    private func turnOn(_ toggle: XCUIElement, _ name: String) {
        for _ in 0..<4 where (toggle.value as? String) != "1" {
            press(toggle)
            usleep(400_000)
        }
        XCTAssertEqual(toggle.value as? String, "1", "No se encendió «\(name)»")
    }

    /// Opens the new-expense sheet and fills it in. Leaves the sheet open.
    private func fillExpense(_ app: XCUIApplication, amount: String, merchant: String,
                             refund: Bool = false) {
        app.buttons["Anotar gasto"].tap()
        let amountField = require(app.textFields["monto"], "No abrió la hoja de gasto")
        amountField.tap()
        amountField.typeAmount(amount)
        let merchantField = require(app.textFields["comercio"], "No está el comercio")
        // With the largest type it starts under «Guardar»: the way there is the button over the keyboard.
        let next = app.buttons["Ir al comercio"].firstMatch, save = app.buttons["hoja-guardar"]
        if next.exists, save.exists, merchantField.frame.maxY > next.frame.minY { next.tap() } else { merchantField.tap() }
        merchantField.typeText(merchant)
        if refund {
            pickKind(app, "Devolución")
        }
    }

    /// «Más detalles» open: «Tipo» is under it.
    private func openDetails(_ app: XCUIApplication) {
        let details = app.buttons["mas-detalles"]
        for _ in 0..<6 where !isClear(details, app) { scrollForm(app) }
        require(details, "No está «Más detalles»")
        if !app.buttons["tipo"].exists { details.tap() }
        require(app.buttons["tipo"], "«Más detalles» no se abrió")
    }

    /// «Tipo» in the expense sheet: «Gasto», «Devolución» or «No cuenta».
    private func pickKind(_ app: XCUIApplication, _ kind: String) {
        openDetails(app)
        let picker = app.buttons["tipo"]
        // Held drags, not flings: with the rows of 16 (X3-B, 2026-11-20) a fling left «Tipo» under the save bar.
        bringClear(picker, app)
        for _ in 0..<4 where !isClear(picker, app) { scrollForm(app) }
        picker.tap()
        require(app.buttons[kind], "«Tipo» no ofrece «\(kind)»").tap()
    }

    /// The currency next to the amount, a menu since 2026-10-29.
    private func pickCurrency(_ app: XCUIApplication, _ code: String) {
        for _ in 0..<4 where !app.buttons["moneda"].isHittable { app.swipeDown() }
        require(app.buttons["moneda"], "No está la moneda junto al monto").tap()
        require(currencyOption(app, code), "La moneda no ofrece \(code)").tap()
    }

    /// A currency in a menu, written as «🇺🇸  Dólar de EE. UU.» (`CurrencyOption`).
    private func currencyOption(_ app: XCUIApplication, _ code: String) -> XCUIElement {
        let name = ["MXN": "Peso mexicano", "USD": "Dólar de EE. UU.", "EUR": "Euro"][code] ?? code
        return app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
    }

    /// The row for a payment. The list is lazy, so a row off screen is not in the hierarchy
    /// at all: scroll down, then back up, until it turns up.
    private func row(_ app: XCUIApplication, containing text: String) -> XCUIElement {
        let element = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", text)).firstMatch
        if element.exists { return element }
        for _ in 0..<4 where !element.exists { scrollForm(app) }
        for _ in 0..<8 where !element.exists { app.swipeDown() }
        return element
    }

    /// A row can exist behind the bottom toolbar, even when XCTest calls it hittable.
    private func tapRow(_ app: XCUIApplication, containing text: String, _ message: String) {
        let element = require(row(app, containing: text), message)
        revealOnHome(element, in: app).tap()
    }

    /// Whether a payment is in the list, without the long search `row` does when it is not:
    /// these months are short, so two swipes reach the bottom.
    private func hasRow(_ app: XCUIApplication, containing text: String) -> Bool {
        let element = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", text)).firstMatch
        for _ in 0..<2 where !element.exists { scrollForm(app) }
        return element.exists
    }

    /// «Borrar gasto» sits at the bottom of the sheet, under the categories: on a smaller
    /// phone it has to be scrolled to.
    private func deleteButton(_ app: XCUIApplication) -> XCUIElement {
        let button = app.buttons["borrar-gasto"]
        require(app.textFields["monto"], "No abrió el gasto")
        for _ in 0..<4 where !isClear(button, app) { scrollForm(app) }
        return require(button, "No hay botón de borrar")
    }

    // MARK: Anotar

    func testAnotarUnGastoLoSumaAlTotalYApareceEnLaLista() {
        let app = launch()
        fillExpense(app, amount: "123.45", merchant: "Taquería Prueba")
        app.buttons["hoja-guardar"].tap()

        require(row(app, containing: "Taquería Prueba"), "El gasto no apareció en la lista")
        expectTotal(app, "$123.45")
        snap("flujo-anotar")
    }

    /// Picking a category moves none of them (owner, 2026-12-09), and «Cuándo» puts the
    /// expense on yesterday in one tap, in the same card as «No cuenta».
    func testElegirCategoriaNoMueveNingunaYAyerEstaALaVista() {
        let app = launch(demo: true)
        app.buttons["Anotar gasto"].tap()
        let amountField = require(app.textFields["monto"], "No abrió la hoja de gasto")
        amountField.tap()
        amountField.typeAmount("84")
        let tiles = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'categoria-'"))
        require(tiles.firstMatch, "No están las categorías")
        showCategory(tiles.element(boundBy: 3), app)
        // Where each tile sits against the first one: the form may scroll, the grid must not change.
        func layout() -> [String] {
            let all = tiles.allElementsBoundByIndex
            guard let origin = all.first?.frame.origin else { return [] }
            // Rounded: a scroll that ends between pixels is not a tile moving.
            return all.map { "\($0.identifier)@\(Int(($0.frame.minX - origin.x).rounded())),\(Int(($0.frame.minY - origin.y).rounded()))" }
        }
        let before = layout()
        XCTAssertGreaterThan(before.count, 3, "Faltan categorías")
        tiles.element(boundBy: 3).tap()
        tiles.element(boundBy: 1).tap()
        let after = layout()
        XCTAssertEqual(before, after, "Al elegir una categoría se movieron las demás")
        XCTAssertTrue(tiles.element(boundBy: 1).isSelected, "No quedó elegida la que tocaste")
        // «Ver más»: the rest arrive together, and one of them takes a pick at once (2026-12-10:
        // a per-tile delay held every pick there).
        let shownCount = tiles.count
        app.buttons["ver-todas-categorias"].tap()
        let extra = tiles.element(boundBy: shownCount)
        require(extra, "«Ver más» no trajo más categorías")
        showCategory(extra, app)
        extra.tap()
        XCTAssertTrue(extra.isSelected, "La de «Ver más» no quedó elegida")
        snap("flujo-categorias-ver-mas")

        // Swiped on the form, not the keypad over its lower half.
        let yesterday = app.buttons["Ayer"]
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42))
        for _ in 0..<8 where !(yesterday.exists && yesterday.isHittable) {
            top.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)))
        }
        require(yesterday, "No está «Ayer» junto a «No cuenta»")
        yesterday.tap()
        XCTAssertTrue(app.buttons["Ayer"].isSelected, "«Ayer» no quedó marcado")
        snap("flujo-cuando-ayer")
        // Another day: the calendar beside «Ayer | Hoy» (2026-12-10).
        app.buttons["fecha-calendario"].tap()
        require(app.datePickers["fecha"], "El botón del calendario no abrió el calendario")
        snap("flujo-cuando-calendario")
    }

    /// Opens «Cine», of the 12th, in the demo month.
    private func openCine(_ extra: [String] = []) -> XCUIApplication {
        let app = launch(demo: true, budget: true, extra: extra)
        let paid = require(row(app, containing: "Cine"), "No está el gasto")
        revealOnHome(paid, in: app)
        paid.tap()
        require(app.buttons["hoja-guardar"], "No abrió «Editar gasto»")
        return app
    }

    /// The day the expense had is always one tap away (owner, 2026-12-24, FE1).
    func testElDiaDelGastoRegresaConUnToque() throws {
        let app = openCine()
        let own = app.buttons["fecha-propia"]
        try XCTSkipUnless(own.waitForExistence(timeout: 5), "Antes del día 14, el 12 es hoy, ayer o no existe")
        for _ in 0..<5 where !isClear(own, app) { scrollForm(app) }
        XCTAssertTrue(own.isSelected, "El día del gasto no está marcado al abrir")
        app.buttons["Hoy"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Hoy"].firstMatch.isSelected, "«Hoy» no quedó marcado")
        XCTAssertTrue(own.exists, "Al tocar «Hoy» se perdió el día del gasto")
        for _ in 0..<5 where !isClear(own, app) { scrollForm(app) }
        own.tap()
        XCTAssertTrue(own.isSelected, "El día del gasto no regresó")
    }

    /// One height for every one-line row, one edge for cards and tiles, one height for the bar
    /// (owner, 2026-12-24: «tiene algunas líneas que son muy anchas, otras no tanto»).
    func testLosRenglonesDeEditarGastoMidenLoMismo() {
        let app = openCine()
        let bar = app.buttons["hoja-guardar"].frame
        let screen = app.windows.firstMatch.frame
        XCTAssertLessThan(screen.maxY - bar.minY, 90, "La barra de abajo creció")
        let title = require(app.staticTexts.matching(NSPredicate(format: "label ==[c] 'Cuándo'")).firstMatch, "No está «Cuándo»")
        let summary = app.descendants(matching: .any)["resumen-guardar"].firstMatch
        XCTAssertEqual(summary.frame.minX, title.frame.minX, accuracy: 1, "El resumen no empieza donde los títulos")
        let tiles = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'categoria-'")).allElementsBoundByIndex.map(\.frame)
        let left = tiles.map(\.minX).min() ?? 0, right = tiles.map(\.maxX).max() ?? 0
        for id in ["con-que", "no-cuenta", "se-repite", "mas-detalles", "borrar-gasto"] {
            let one = app.descendants(matching: .any)[id].firstMatch
            for _ in 0..<5 where !one.isHittable { scrollForm(app) }
            // What is tapped may be the key inside the row; the row is its cell.
            let cell = app.cells.containing(NSPredicate(format: "identifier == %@", id)).firstMatch
            let row = cell.exists ? cell.frame : one.frame
            XCTAssertEqual(row.height, 52, accuracy: 1, "«\(id)» no mide como los demás")
            XCTAssertEqual(row.minX, left, accuracy: 1, "Las categorías no empiezan donde «\(id)»")
            XCTAssertEqual(row.maxX, right, accuracy: 1, "Las categorías no terminan donde «\(id)»")
        }
    }

    /// An expense left without its map says why (owner, 2026-12-24, LU1).
    func testUnGastoSinLugarDicePorQue() {
        let start = Date()
        let app = openCine(["-centavo-sin-lugar", "-guardarUbicacion", "YES"])
        // Asking for the location again and again kept the app busy for over a minute (2026-12-24).
        XCTAssertLessThan(Date().timeIntervalSince(start), 60, "La app se atoró al abrir")
        let why = app.staticTexts["sin-lugar"]
        for _ in 0..<6 where !why.isHittable { scrollForm(app) }
        XCTAssertTrue(why.label.contains("permiso"), "No dice por qué: \(why.label)")
    }

    /// «Mi dinero» out of the app (owner, 2026-12-22): no tabs, the «+» still at the bottom
    /// and opening the sheet, and the last row never stuck under it.
    func testSinMiDineroNoHayPestanas() {
        let app = launch(demo: true)
        XCTAssertFalse(app.tabBars.firstMatch.exists, "Hay barra de pestañas sin «Mi dinero»")
        XCTAssertFalse(app.buttons["Mi dinero"].exists, "Se ve «Mi dinero»")
        let add = require(app.buttons["Anotar gasto"], "No está el «+»")
        XCTAssertGreaterThan(add.frame.midY, app.windows.firstMatch.frame.midY, "El «+» no está abajo")
        snap("flujo-sin-mi-dinero")
        add.tap()
        require(app.textFields["monto"], "El «+» no abrió la hoja")
    }

    /// «Listo» is not a step: its bar says only «Listo», not «Paso 4 de 4» a second time
    /// (fourth QA round, 2026-11-19).
    func testListoNoRepiteElPaso() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(es-MX)", "-AppleLocale", "es_MX", "-centavo-empty", "-monthlyBudget", "",
                               "-centavo-onboarding", "-centavo-bienvenida-pagina", "4", "-centavo-dibujos-quietos"]
        app.launch()
        require(app.buttons["bienvenida-guia"], "No abrió «Listo»")
        let step = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Paso'")).firstMatch
        XCTAssertFalse(step.exists, "«Listo» dice: \(step.exists ? step.label : "")")
    }

    /// The search says what its results add up to, like a tapped day (fourth QA round, 2026-11-19).
    func testLaBusquedaDiceCuantoSuma() {
        let app = launch(demo: true)
        require(app.buttons["Buscar"], "No está la lupa").tap()
        let field = require(app.searchFields.firstMatch, "La lupa no abrió el campo")
        field.typeText("abarrotes")
        let header = app.descendants(matching: .any)["resultados-busqueda"]
        let sums = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS[c] %@ AND label CONTAINS %@", "3 gastos", "$234.50"),
            object: header)
        XCTAssertEqual(XCTWaiter().wait(for: [sums], timeout: 10), .completed,
                       "Dice: \(header.exists ? header.label : "nada")")
    }

    // MARK: Girar el teléfono

    /// The app stays upright (owner, 2026-11-11): on its side the tab bar floated over the
    /// mosaic and the list did not fit. Turning the phone leaves the screen as it was.
    func testLaAppSeQuedaEnVertical() {
        let app = launch(demo: true, budget: true)
        let budget = require(app.descendants(matching: .any)["en-que-se-va"], "No está el carrusel")
        let upright = app.windows.firstMatch.frame
        let page = budget.frame
        // The simulator stays turned for the tests that follow unless it is put back.
        defer { XCUIDevice.shared.orientation = .portrait }
        for side in [UIDeviceOrientation.landscapeLeft, .landscapeRight] {
            XCUIDevice.shared.orientation = side
            sleep(2)
            let window = app.windows.firstMatch.frame
            XCTAssertLessThan(window.width, window.height, "La app giró con el teléfono de lado: \(window)")
            XCTAssertEqual(window, upright, "La pantalla cambió de tamaño al girar")
            XCTAssertEqual(budget.frame, page, "La página se movió al girar")
        }
        snap("de-lado-sigue-en-vertical")
    }

    /// A new iPhone: «Guardar dónde pagas» came on with the settings and the permission didn't.
    /// Opening asks; allowed, the switch is on and the expense keeps its place (2026-12-24).
    func testElLugarSePideAlAbrirEnUnIPhoneNuevo() {
        // Its own position: a simulator without one has no place to save.
        XCUIDevice.shared.location = XCUILocation(location: CLLocation(latitude: 19.4326, longitude: -99.1332))
        XCUIApplication().resetAuthorizationStatus(for: .location)
        let app = launch(extra: ["-guardarUbicacion", "YES"])
        let question = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        require(question, "No pidió la ubicación al abrir")
        snap("lugar-pregunta")
        // «Permitir una vez», «Permitir al usar la app», «No permitir», in the phone's language.
        question.buttons.element(boundBy: 1).tap()
        XCTAssertFalse(app.buttons["aviso-lugar"].exists)
        fillExpense(app, amount: "50", merchant: "Tienda")
        app.buttons["hoja-guardar"].tap()
        expectTotal(app, "$50.00")
        // The position takes a moment, and the sheet reads it as it opens.
        sleep(7)
        tapRow(app, containing: "Tienda", "No hay fila de Tienda")
        require(app.textFields["monto"], "No abrió el gasto")
        let place = app.staticTexts.matching(NSPredicate(format: "label ==[c] 'Dónde'")).firstMatch
        for _ in 0..<5 where !place.exists { scrollForm(app) }
        if !place.exists, app.buttons["mas-detalles"].exists { app.buttons["mas-detalles"].tap() }
        for _ in 0..<5 where !place.exists { scrollForm(app) }
        require(place, "El gasto no guardó su lugar")
        snap("lugar-guardado")
    }

    /// Said no: «Hoy» doesn't insist, and Ajustes shows it off with the way to allow it.
    func testSinPermisoElLugarNoSeVeEncendido() {
        XCUIApplication().resetAuthorizationStatus(for: .location)
        // With expenses: the empty ticket has nothing to warn about yet.
        let app = launch(demo: true, budget: true, extra: ["-guardarUbicacion", "YES"])
        let question = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        require(question, "No pidió la ubicación al abrir")
        question.buttons.element(boundBy: 2).tap()
        // The launch argument keeps the switch on, as if it had been denied in the iPhone's Ajustes.
        require(app.buttons["aviso-lugar"], "Dejó de guardar el lugar y no lo dijo").tap()
        let place = require(app.switches["ajustes-ubicacion"], "No abrió Ajustes")
        XCTAssertEqual(place.value as? String, "0", "Se ve encendido y no guarda nada")
        require(app.buttons["ubicacion-permitir"], "No hay cómo permitirlo")
        snap("lugar-negado")
    }

    func testUnaDevolucionRestaDelTotal() {
        let app = launch()
        fillExpense(app, amount: "100", merchant: "Tienda")
        app.buttons["hoja-guardar"].tap()
        expectTotal(app, "$100.00")

        fillExpense(app, amount: "30", merchant: "Tienda", refund: true)
        app.buttons["hoja-guardar"].tap()
        expectTotal(app, "$70.00", "La devolución no restó")
        XCTAssertTrue(row(app, containing: "+$30.00").exists, "La devolución no sale como +$30.00")
        snap("flujo-devolucion")
    }

    func testUnGastoEnOtraMonedaNoSeMezclaConElTotal() {
        let app = launch()
        fillExpense(app, amount: "50", merchant: "Super")
        app.buttons["hoja-guardar"].tap()
        expectTotal(app, "$50.00")

        fillExpense(app, amount: "20", merchant: "Videojuegos")
        pickCurrency(app, "USD")
        app.buttons["hoja-guardar"].tap()
        let others = require(app.staticTexts["otras-monedas"], "El gasto en USD no salió aparte")
        XCTAssertTrue(others.label.contains("USD 20.00"), "Otras monedas dice: \(others.label)")
        expectTotal(app, "$50.00", "El total mezcló monedas")
        snap("flujo-otra-moneda")
    }

    /// The owner's case: the main currency ended up in dollars while the payments are pesos.
    /// The screen offers to add up in pesos, and one tap fixes it.
    func testSiLosPagosSonEnPesosOfreceSumarEnPesos() {
        let app = launch(budget: true)
        app.buttons["Más"].tap()
        require(app.buttons["Ajustes"], "No está «Ajustes» en «···»").tap()
        let currency = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Moneda principal'")).firstMatch
        require(currency, "No está la moneda en «Ajustes»").tap()
        require(currencyOption(app, "USD"), "No ofrece dólares").tap()
        // Asking about the budget closes «Ajustes» if it is still up.
        if app.buttons["ajustes-listo"].waitForExistence(timeout: 2) { app.buttons["ajustes-listo"].tap() }
        require(app.buttons["Así está bien"], "No preguntó por el presupuesto al cambiar de moneda").tap()

        for (amount, merchant) in [("100", "Abarrotes"), ("200", "Súper")] {
            fillExpense(app, amount: amount, merchant: merchant)
            pickCurrency(app, "MXN")
            app.buttons["hoja-guardar"].tap()
        }
        require(app.buttons["sumar-en-moneda"], "No ofreció sumar en pesos")
        snap("flujo-sumar-en-pesos")
        app.buttons["sumar-en-moneda"].tap()
        require(app.buttons["Así está bien"], "No preguntó por el presupuesto").tap()
        // Within the budget «Hoy» no longer shows «Llevas…» (2026-11-08): the ticket says the total.
        let ticket = app.otherElements.matching(NSPredicate(
            format: "identifier == 'presupuesto-ticket' AND label CONTAINS 'Has gastado $300.00'")).firstMatch
        require(ticket, "No quedó sumando en pesos")
        XCTAssertFalse(app.staticTexts["otras-monedas"].exists, "Los pesos siguen aparte")
        XCTAssertFalse(app.buttons["sumar-en-moneda"].exists, "La sugerencia no se fue")
    }

    /// A phone set to the US region still adds up in pesos unless told otherwise.
    func testConRegionDeEstadosUnidosSumaEnPesos() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(es-MX)", "-AppleLocale", "en_US",
                               "-centavo-sin-animaciones", "-centavo-demo", "-monthlyBudget", ""]
        app.launch()
        let total = require(app.staticTexts["total-mes"], "No abrió", timeout: 20)
        XCTAssertTrue(total.label.hasPrefix("$"), "El total dice \(total.label)")
        let others = require(app.staticTexts["otras-monedas"], "Los dólares no salieron aparte")
        XCTAssertTrue(others.label.contains("USD"), "Aparte dice \(others.label)")
    }

    func testEscribirPesosNoSacaElGastoDelTotal() {
        let app = launch()
        fillExpense(app, amount: "89 pesos", merchant: "Abarrotes")
        app.buttons["hoja-guardar"].tap()
        expectTotal(app, "$89.00", "«89 pesos» no contó en el total")
    }

    /// Owner's feedback: the thousands go in by themselves, a place already visited is one
    /// tap, and its category comes with it.
    func testComasSolasComercioSugeridoYCategoriaConUnToque() {
        let app = launch(demo: true)
        app.buttons["Anotar gasto"].tap()
        let amount = require(app.textFields["monto"], "No abrió la hoja de gasto")
        amount.tap()
        amount.typeAmount("12500")
        // They go in once the typing rests.
        let grouped = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "12,500"), object: amount)
        XCTAssertEqual(XCTWaiter().wait(for: [grouped], timeout: 5), .completed, "No puso la coma de los miles")
        // With the keypad up, the names of the first categories read whole over «Guardar».
        let pantry = require(app.buttons["categoria-Despensa"], "No hay categorías a la vista")
        let frames = settled("las categorías sobre el teclado") { [pantry.frame, app.buttons["hoja-guardar"].frame] }
        let tile = frames[0]
        // 24: what fades over «Guardar» took them on the 13 mini (2026-12-23).
        XCTAssertLessThan(tile.minY + tile.height * 0.85, frames[1].minY - 24,
                          "El teclado corta los nombres de las categorías")

        let merchant = app.textFields["comercio"]
        let before = merchant.frame.minY
        merchant.tap()
        let suggested = require(app.buttons["Abarrotes"], "No sugirió un comercio ya visitado")
        // The closed iPhone Duo hid the title and left half an amount in its place (2026-12-23).
        // The form goes up once the keyboard is in; a tall iPhone may not need to.
        let wentUp = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in merchant.frame.minY < before - 20 }, object: nil)
        _ = XCTWaiter().wait(for: [wentUp], timeout: 4)
        XCTAssertTrue(app.buttons["moneda"].isHittable, "La barra se fue al escribir el comercio")
        snap("comercio-escribiendo")
        suggested.tap()
        // A slow simulator can read the field before the pick lands.
        let picked = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Abarrotes"),
                                               object: app.textFields["comercio"])
        XCTAssertEqual(XCTWaiter().wait(for: [picked], timeout: 5), .completed,
                       "El comercio dice: \(app.textFields["comercio"].value as? String ?? "")")
        let despensa = require(app.buttons["categoria-Despensa"], "No hay categorías con un toque")
        XCTAssertTrue(despensa.isSelected, "No tomó la categoría de la última vez")
        // The amount comes back whole under the title: it was cut in half on the Pro (2026-12-23).
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 10), "El teclado siguió tapando las categorías")
        let whole = settled("el monto al elegir el comercio") { [amount.frame, app.navigationBars.firstMatch.frame] }
        XCTAssertGreaterThanOrEqual(whole[0].minY, whole[1].maxY - 8, "El título tapa el monto")
        snap("flujo-captura-rapida")

        // Picking a suggested merchant closes the keyboard, so the categories are in view.
        XCTAssertEqual(app.keyboards.count, 0, "El teclado siguió tapando las categorías")
        // The demo never used Comida: it waits behind «Ver todos».
        let food = app.buttons["categoria-Comida"]
        if !food.exists { require(app.buttons["ver-todas-categorias"], "No ofrece «Ver todos»").tap() }
        require(food, "No está Comida en «Ver todos»").tap()
        XCTAssertTrue(app.buttons["categoria-Comida"].isSelected, "No cambió de categoría con un toque")
        XCTAssertFalse(app.buttons["categoria-Despensa"].isSelected)
        app.buttons["hoja-guardar"].tap()
        require(row(app, containing: "12,500.00"), "El gasto no se guardó con su monto")
    }

    /// Owner's request: set up how you pay (one by default) and categories of your own, each
    /// with an icon, and find them ready when writing an expense down.
    func testTarjetasYCategoriasPropias() {
        let app = launch(demo: true)
        app.buttons["Más"].tap()
        require(app.buttons["Categorías"], "No está en «···»").tap()
        // The cards that came with payments show up without setting them up.
        require(app.buttons["fuente-Banco azul"], "No aparecen las tarjetas de los pagos")

        func create(_ add: String, _ name: String, icon: String) {
            let addButton = require(app.buttons[add], "No se puede agregar")
            bringClear(addButton, app)
            addButton.tap()
            let field = require(app.textFields["nombre-nuevo"], "No pide el nombre")
            field.tap()
            // «Listo» on the keyboard, as a person would, so the icons are not under it.
            field.typeText(name + "\n")
            // The icon grid scrolls; the bottom «Guardar» bar leaves less of it in view. On an
            // iPhone SE the icon sat under that bar, still «hittable», and the tap saved the
            // sheet instead (fourth QA round, 2026-11-19): brought clear of both bars first.
            let iconButton = app.buttons[icon]
            bringClear(iconButton, app)
            iconButton.tap()
            app.buttons["guardar-nuevo"].tap()
        }
        create("agregar-fuente", "Banco morado", icon: "creditcard.fill")
        create("agregar-fuente", "Efectivo", icon: "banknote")
        create("agregar-categoria", "Mascotas", icon: "pawprint")
        // Each card is a tile whose menu makes it the default (2026-10-29). On a small phone the
        // list is down at the categories: back up to the cards (a form builds only what shows).
        let cashTile = app.buttons["fuente-Efectivo"]
        for _ in 0..<6 where !cashTile.isHittable { scrollFormBack(app) }
        require(cashTile, "No aparece el efectivo").tap()
        require(app.buttons["Usar por defecto"], "No deja elegir la predeterminada").tap()
        require(app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS[c] %@",
                                                 "Efectivo", "por defecto")).firstMatch,
                "La estrella no pasó al efectivo")
        snap("flujo-tarjetas-y-categorias")
        app.buttons["Listo"].tap()

        app.buttons["Anotar gasto"].tap()
        let amount = require(app.textFields["monto"], "No abrió la hoja de gasto")
        amount.tap()
        amount.typeAmount("350")
        // «→» beside the amount, as a person does: on an iPhone SE the number pad and «Guardar»
        // cover «Comercio», and a tap there landed on the bar (fourth QA round, 2026-11-19).
        app.buttons["Ir al comercio"].firstMatch.tap()
        let merchant = app.textFields["comercio"]
        let focused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasKeyboardFocus == true"), object: merchant)
        XCTAssertEqual(XCTWaiter().wait(for: [focused], timeout: 5), .completed, "«→» no pasó al comercio")
        merchant.typeText("Veterinaria")
        // Out of the way: on a smaller phone the keyboard covers the tiles.
        if app.keyboards.count > 0 { app.keyboards.buttons.element(boundBy: app.keyboards.buttons.count - 1).tap() }
        if app.keyboards.count > 0 { app.swipeDown() }
        // A row of its own since 2026-12-22 (G1): «Con qué · Efectivo».
        let source = app.buttons["con-que"]
        scrollForm(app)
        for _ in 0..<3 where !isClear(source, app) { scrollForm(app) }
        XCTAssertEqual(require(source, "No ofrece la forma de pago").value as? String, "Efectivo",
                       "La predeterminada no vino elegida")
        let pets = app.buttons["categoria-Mascotas"]
        // Not used yet, so it may wait behind «Ver todos».
        // On a closed iPhone Duo it is above the fold by now: in view and still before the tap.
        let all = app.buttons["ver-todas-categorias"]
        if !pets.exists, all.exists {
            bringClear(all, app)
            all.tap()
        }
        for _ in 0..<4 where !pets.isSelected {
            if !pets.isHittable { bringClear(pets, app) }
            require(pets, "No ofrece la categoría propia").tap()
            usleep(400_000)
        }
        XCTAssertTrue(pets.isSelected, "No se eligió la categoría propia")
        snap("flujo-gasto-con-tarjeta-y-categoria")
        app.buttons["hoja-guardar"].tap()
        let saved = require(row(app, containing: "Veterinaria"), "No se guardó")
        XCTAssertTrue(saved.label.localizedCaseInsensitiveContains("Mascotas"), "Dice: \(saved.label)")
        XCTAssertTrue(saved.label.localizedCaseInsensitiveContains("Efectivo"), "Dice: \(saved.label)")
    }

    /// Owner's feedback: with no cards set up, the payment part was a lone tile that said
    /// nothing. Cash is always there, the button says what it adds, and scrolling closes
    /// the number pad that covered it.
    func testElMetodoDePagoSeEntiendeSinTarjetas() {
        let app = launch()
        app.buttons["Anotar gasto"].tap()
        require(app.textFields["monto"], "No abrió la hoja de gasto")
        XCTAssertTrue(app.keyboards.count > 0, "El monto no abrió el teclado")
        let source = app.buttons["con-que"]
        // Scrolled at least once: scrolling closes the number pad.
        scrollForm(app)
        for _ in 0..<3 where !isClear(source, app) { scrollForm(app) }
        XCTAssertEqual(app.keyboards.count, 0, "Al bajar no se cerró el teclado")
        require(source, "No ofrece la forma de pago").tap()
        require(app.buttons["Nueva forma de pago"], "El menú no dice cómo agregar una")
        snap("flujo-metodo-de-pago-sin-tarjetas")
        require(app.buttons["Efectivo"], "No ofrece efectivo sin configurar nada").tap()
        XCTAssertEqual(source.value as? String, "Efectivo", "No se eligió el efectivo")
    }

    func testNoSePuedeGuardarCeroNiUnMontoAbsurdo() {
        let app = launch()
        fillExpense(app, amount: "0", merchant: "Nada")
        XCTAssertFalse(app.buttons["hoja-guardar"].isEnabled, "Dejó guardar un gasto de $0")

        // Focusing «Comercio» brings it to the top of the sheet (cdfc05a): the amount scrolled
        // above it and the form no longer draws its row, so it is brought back first.
        let amount = app.textFields["monto"]
        for _ in 0..<4 where !isClear(amount, app) { scrollFormBack(app) }
        require(amount, "El monto no volvió a la vista").tap()
        amount.clearAndType("1234567890123")
        // The field stops at 12 digits, the most an amount can have: a 13th is not typed.
        let digits = (amount.value as? String ?? "").filter(\.isNumber)
        XCTAssertLessThanOrEqual(digits.count, 12, "Dejó escribir un monto de \(digits.count) dígitos")
        snap("flujo-monto-invalido")
    }

    func testSinMontoOSinComercioNoSePuedeGuardar() {
        let app = launch()
        app.buttons["Anotar gasto"].tap()
        require(app.textFields["monto"], "No abrió la hoja de gasto")
        XCTAssertFalse(app.buttons["hoja-guardar"].isEnabled)
        app.textFields["monto"].tap()
        app.textFields["monto"].typeAmount("10")
        XCTAssertFalse(app.buttons["hoja-guardar"].isEnabled, "Dejó guardar sin comercio")
    }

    /// 2026-10-29: amount and category are enough; the expense is named after the category.
    func testSinComercioPeroConCategoriaSeGuarda() {
        let app = launch()
        app.buttons["Anotar gasto"].tap()
        let amount = require(app.textFields["monto"], "No abrió la hoja de gasto")
        amount.tap()
        amount.typeAmount("75")
        // «Ir al comercio», over the number pad, goes on to the merchant.
        require(app.buttons["siguiente-teclado"], "No hay «Siguiente» sobre el teclado").tap()
        XCTAssertTrue(app.textFields["comercio"].value(forKey: "hasKeyboardFocus") as? Bool ?? false,
                      "«Siguiente» no pasó al comercio")
        let pantry = app.buttons["categoria-Despensa"]
        showCategory(pantry, app)
        require(pantry, "No hay categorías").tap()
        XCTAssertTrue(app.buttons["hoja-guardar"].isEnabled, "No dejó guardar con categoría y sin comercio")
        app.buttons["hoja-guardar"].tap()
        require(row(app, containing: "Despensa"), "No se guardó con el nombre de la categoría")
    }

    // MARK: Editar y borrar

    func testEditarUnGastoCambiaLaListaYElTotal() {
        let app = launch(demo: true)
        tapRow(app, containing: "Cine", "No hay fila de Cine")
        let amount = require(app.textFields["monto"], "No abrió la hoja de edición")
        amount.tap()
        amount.clearAndType("999")
        app.buttons["hoja-guardar"].tap()
        XCTAssertTrue(row(app, containing: "999.00").waitForExistence(timeout: 10),
                      "El monto editado no aparece")
        snap("flujo-editar")
    }

    /// Owner's request (2026-11-11): correct a payment's name once and find what Spendiem remembers
    /// about it in «Pagos y categorías › Lo que recuerdo», where it can be forgotten.
    func testCorregirUnGastoLoDejaEnLoQueRecuerdo() {
        let app = launch(demo: true)
        tapRow(app, containing: "Cine", "No hay fila de Cine")
        let merchant = require(app.textFields["comercio"], "No abrió la hoja de edición")
        merchant.tap()
        merchant.clearAndType("Cine del centro\n")
        app.buttons["hoja-guardar"].tap()
        require(row(app, containing: "Cine del centro"), "El nombre nuevo no aparece en la lista")

        app.buttons["Más"].tap()
        require(app.buttons["Categorías"], "No está en «···»").tap()
        // At the bottom of a lazy list: not in the hierarchy until it is scrolled to.
        let link = app.buttons["lo-que-recuerdo"]
        for _ in 0..<6 where !isClear(link, app) { scrollForm(app) }
        require(link, "No está «Lo que recuerdo» en «Pagos y categorías»").tap()
        let rule = require(app.buttons["recuerdo-cine"], "No recuerda el comercio corregido")
        XCTAssertTrue(rule.label.localizedCaseInsensitiveContains("Cine del centro"), "Dice: \(rule.label)")
        // The category it already had goes with the new name.
        XCTAssertTrue(rule.label.localizedCaseInsensitiveContains("Salidas"), "Dice: \(rule.label)")
        snap("flujo-lo-que-recuerdo")

        rule.tap()
        let name = require(app.textFields["recuerdo-nombre"], "No abrió el comercio recordado")
        XCTAssertEqual(name.value as? String, "Cine del centro")
        snap("flujo-comercio-recordado")
        let forget = app.buttons["recuerdo-olvidar"]
        for _ in 0..<4 where !isClear(forget, app) { scrollForm(app) }
        require(forget, "No deja olvidarlo").tap()
        // The question's own red button, not the row that asked.
        let confirm = app.buttons.matching(NSPredicate(format: "label ==[c] %@ AND identifier != %@",
                                                       "Olvidar", "recuerdo-olvidar")).firstMatch
        require(confirm, "No pregunta antes de olvidar").tap()
        require(app.descendants(matching: .any)["recuerdo-vacio"], "Al olvidarlo no quedó la lista vacía")
        snap("flujo-lo-que-recuerdo-vacio")
    }

    /// A correction offers to reach the other expenses from the same place, and only does when
    /// the switch is turned on.
    func testCorregirUnGastoOfreceCambiarLosOtrosDelMismoComercio() {
        let app = launch(demo: true)
        tapRow(app, containing: "Abarrotes", "No hay fila de Abarrotes")
        let merchant = require(app.textFields["comercio"], "No abrió la hoja de edición")
        XCTAssertFalse(app.switches["cambiar-los-otros"].exists, "Ofrece cambiar los otros sin haber cambiado nada")
        merchant.tap()
        merchant.clearAndType("Abarrotes esquina\n")
        let others = app.switches["cambiar-los-otros"]
        for _ in 0..<4 where !isClear(others, app) { scrollForm(app) }
        require(others, "No ofrece cambiar los otros gastos de Abarrotes")
        XCTAssertTrue(others.label.localizedCaseInsensitiveContains("los otros 2 gastos"), "Dice: \(others.label)")
        turnOn(others, "Cambiar también los otros")
        snap("flujo-cambiar-los-otros")
        app.buttons["hoja-guardar"].tap()
        let renamed = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Abarrotes esquina"))
        require(renamed.firstMatch, "El nombre nuevo no aparece en la lista")
        for _ in 0..<4 where renamed.count < 2 { scrollForm(app) }
        XCTAssertGreaterThanOrEqual(renamed.count, 2, "Los otros gastos de Abarrotes no tomaron el nombre")
    }

    /// «Ver cuenta» opens and closes, and what is under it ends where it was (CU2, 2026-12-24).
    func testVerCuentaAbreYCierraEnSuLugar() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(es-MX)", "-AppleLocale", "es_MX", "-centavo-demo", "-monthlyBudget", "8000", "-whereItGoesStyle", "bar"]
        app.launch()
        let button = require(app.buttons["ver-cuenta"], "No está «ver cuenta»", timeout: 20)
        sleep(3)
        let under = require(app.buttons["parte-Ropa"], "No está «En qué se va»")
        let place = under.frame.minY
        let spot = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: button.frame.midX, dy: button.frame.midY))
        spot.tap(); sleep(2)
        XCTAssertEqual(button.label, "Ocultar cuenta", "No abrió")
        XCTAssertFalse(under.exists && under.frame.minY < place + 100, "Lo de abajo no dejó lugar para la cuenta")
        spot.tap(); sleep(2)
        XCTAssertEqual(under.frame.minY, place, accuracy: 1, "Al cerrar, lo de abajo no regresó a su lugar")
    }

    /// A long category and card take one line, as the short ones do; with the largest type, a line
    /// per fact and nothing cut (Torre de control, 2026-12-24, IN1).
    func testUnGastoConCategoriaYTarjetaLargasMideLoMismo() {
        for (name, extra) in [("normal", []), ("enorme", ["-UIPreferredContentSizeCategoryName",
                                                           "UICTContentSizeCategoryAccessibilityXXXL"])] {
            let app = launch(demo: true, budget: true, extra: extra)
            var heights: [String: CGFloat] = [:]
            // «No cuenta · Transporte · Banco morado», «Elegir categoría · Banco azul», «Salidas · Banco morado».
            for merchant in ["Taxi", "Cine", "Videojuegos"] {
                let one = require(row(app, containing: merchant), "No está \(merchant) (\(name))")
                revealOnHome(one, in: app)
                heights[merchant] = one.frame.height
                let window = app.windows.firstMatch.frame
                XCTAssertGreaterThanOrEqual(one.frame.minX, window.minX - 0.5, "\(merchant) se sale (\(name))")
                XCTAssertLessThanOrEqual(one.frame.maxX, window.maxX + 0.5, "\(merchant) se sale (\(name))")
                snap("lista-\(name)-\(merchant)")
            }
            let long = heights["Taxi"] ?? 0, short = heights["Cine"] ?? 0
            if extra.isEmpty {
                XCTAssertEqual(long, short, accuracy: 1, "El texto largo se partió")
                XCTAssertEqual(heights["Videojuegos"] ?? 0, short, accuracy: 1, "El texto largo se partió")
            } else {
                XCTAssertGreaterThan(long, short + 20, "Con letra muy grande el texto largo no baja de línea: se corta")
            }
            app.terminate()
        }
    }

    /// «Lo que recuerdo» with the largest text: each rule stacks and nothing leaves the screen.
    /// The rule is seeded by the demo (`-centavo-recuerdos`), which cleans it on every launch.
    func testLoQueRecuerdoConLetraDeAccesibilidadCabeCompleto() {
        let app = launch(demo: true, extra: [
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
            "-centavo-recuerdos",
        ])
        app.buttons["Más"].tap()
        let catalog = app.buttons["Categorías"]
        for _ in 0..<6 where !catalog.isHittable { scrollForm(app) }
        require(catalog, "No está en «···»").tap()
        let link = app.buttons["lo-que-recuerdo"]
        // With accessibility sizes each category takes its own row (2026-11-18): a longer way down.
        for _ in 0..<25 where !isClear(link, app) { scrollForm(app) }
        require(link, "No está «Lo que recuerdo» en «Pagos y categorías»").tap()
        let rule = require(app.buttons["recuerdo-clip*mx taq guero 02 cdmx"], "No aparece la regla")
        XCTAssertTrue(rule.label.contains("CLIP*MX TAQ GUERO 02 CDMX"), "Dice: \(rule.label)")
        XCTAssertTrue(rule.label.contains("Taquería El Güero"), "Dice: \(rule.label)")
        XCTAssertTrue(rule.label.contains("Comida"), "Dice: \(rule.label)")
        let window = app.windows.firstMatch.frame
        XCTAssertGreaterThanOrEqual(rule.frame.minX, window.minX - 0.5, "La regla se sale de la pantalla")
        XCTAssertLessThanOrEqual(rule.frame.maxX, window.maxX + 0.5, "La regla se sale de la pantalla")
        XCTAssertTrue(meetsTapMinimum(rule.frame.height), "La regla es muy chica para tocarla")
        snap("flujo-lo-que-recuerdo-letra-de-accesibilidad")
    }

    /// «Lo que recuerdo» (owner, 2026-11-11): the merchants with a name of their own first, the
    /// ones with only a category folded behind «Ver todos», and a search that looks in both.
    func testLoQueRecuerdoSeparaLosQueTienenNombreYBusca() {
        let app = launch(demo: true, extra: ["-centavo-recuerdos"])
        // Only a category chosen for Cine: remembered without a name.
        tapRow(app, containing: "Cine", "No hay fila de Cine")
        require(app.textFields["comercio"], "No abrió la hoja de edición")
        let pantry = app.buttons["categoria-Despensa"]
        for _ in 0..<4 where !isClear(pantry, app) { scrollForm(app) }
        require(pantry, "No está Despensa en la hoja").tap()
        app.buttons["hoja-guardar"].tap()
        require(row(app, containing: "Cine"), "No volvió a la lista")

        app.buttons["Más"].tap()
        require(app.buttons["Categorías"], "No está en «···»").tap()
        let link = app.buttons["lo-que-recuerdo"]
        for _ in 0..<6 where !isClear(link, app) { scrollForm(app) }
        require(link, "No está «Lo que recuerdo» en «Pagos y categorías»")
        XCTAssertTrue(link.label.localizedCaseInsensitiveContains("1 con nombre"), "Dice: \(link.label)")
        link.tap()

        let named = require(app.buttons["recuerdo-clip*mx taq guero 02 cdmx"], "No está el comercio con nombre")
        let onlyCategory = app.buttons["recuerdo-cine"]
        // Fewer than five show as they are, without «Ver todos» (C3, 2026-12-22).
        require(onlyCategory, "No muestra el que solo tiene categoría")
        XCTAssertTrue(onlyCategory.label.localizedCaseInsensitiveContains("Despensa"), "Dice: \(onlyCategory.label)")
        XCTAssertFalse(app.buttons["recuerdo-ver-todos"].exists, "Ofrece «Ver todos» para uno solo")
        snap("flujo-lo-que-recuerdo")

        // Searching opens both groups and looks at the text, the name and the category.
        // On a closed iPhone Duo it is the glass's own button, at the side.
        // «Hoy», behind, has another: only this screen's can be touched.
        if !app.searchFields.firstMatch.waitForExistence(timeout: 2) {
            app.buttons.matching(NSPredicate(format: "label == 'Buscar'")).allElementsBoundByIndex
                .last { $0.isHittable }?.tap()
        }
        let search = require(app.searchFields.firstMatch, "No hay buscador")
        search.tap()
        search.typeText("despen")
        require(onlyCategory, "Buscar por categoría no encontró el comercio plegado")
        XCTAssertTrue(named.waitForNonExistence(timeout: 5), "La búsqueda no filtró los que tienen nombre")
        snap("flujo-lo-que-recuerdo-busqueda")
        search.typeText("zzz")
        require(app.staticTexts["recuerdo-sin-resultados"], "Sin resultados no lo dice")
        XCTAssertFalse(onlyCategory.exists, "Sin resultados sigue mostrando comercios")
    }

    func testBorrarPideConfirmacionYLuegoQuitaElGasto() {
        let app = launch(demo: true)
        tapRow(app, containing: "Cine", "No hay fila de Cine")
        deleteButton(app).tap()

        let confirm = require(app.buttons["Borrar"], "No pidió confirmación")
        snap("flujo-confirmar-borrado")
        confirm.tap()
        XCTAssertTrue(waitForDisappearance(row(app, containing: "Cine")),
                      "El gasto sigue en la lista")
    }

    func testDeshacerRegresaElGastoBorrado() {
        let app = launch(demo: true)
        tapRow(app, containing: "Cine", "No hay fila de Cine")
        deleteButton(app).tap()
        require(app.buttons["Borrar"], "No pidió confirmación").tap()
        let undo = require(app.buttons["deshacer-borrado"], "No ofreció deshacer", timeout: 4)
        snap("flujo-deshacer")
        undo.tap()
        require(row(app, containing: "Cine"), "Deshacer no regresó el gasto")
        expectTotal(app, "$2,366.00", "El total no volvió a ser el de antes")
    }

    func testTocarUnDiaMuestraSoloSusGastos() {
        let app = launch(demo: true)
        app.buttons["Calendario"].tap()
        let day12 = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Día 12'")).firstMatch
        require(day12, "No se puede tocar el día 12").tap()
        require(app.buttons["ver-todo-el-mes"], "No dice que está filtrado")
        require(row(app, containing: "Cine"), "No muestra el gasto del día 12")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Zapatería'")).firstMatch.exists,
                       "Muestra gastos de otros días")
        snap("flujo-dia-filtrado")
        app.buttons["ver-todo-el-mes"].tap()
        require(row(app, containing: "Zapatería"), "No regresó a todo el mes")
    }

    // MARK: Suscripciones (SU2, 2026-12-24)

    private func day(_ app: XCUIApplication, _ number: Int) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Día \(number):' OR label BEGINSWITH 'Día \(number),'")).firstMatch
    }

    func testTocarUnDiaPorVenirAbreSusCobrosYNoFiltraLaLista() {
        let app = launch(demo: true, budget: true, extra: ["-centavo-cobros", "-centavo-cobros-por-venir"])
        app.buttons["Calendario"].tap()
        require(day(app, 28), "No se puede tocar el día 28").tap()
        require(app.buttons["cobro-Lecturas"].firstMatch, "No abrió los cobros del día 28")
        XCTAssertFalse(app.buttons["ver-todo-el-mes"].exists, "Un día por venir no debe filtrar los gastos")
        snap("cobros-dia-abierto")
    }

    func testUnCobroDudosoSePreguntaYSeJunta() {
        let app = launch(demo: true, budget: true, extra: ["-centavo-cobros"])
        app.buttons["Calendario"].tap()
        require(app.buttons["revisar-Internet"], "No pregunta por el cobro de internet").tap()
        snap("cobros-revisar")
        require(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'candidato-'")).firstMatch,
                "No ofrece el pago parecido").tap()
        XCTAssertTrue(app.buttons["revisar-Internet"].waitForNonExistence(timeout: 5), "Sigue preguntando después de juntarlo")
    }

    // MARK: Un cobro que llegó con otro precio (FS-5A, 2026-12-31)

    /// El aviso de «Hoy» que pregunta por un cobro. Con el Duo abierto va arriba de su columna, ya a la vista.
    @discardableResult
    private func notice(of name: String, in app: XCUIApplication) -> XCUIElement {
        let button = app.buttons["revisar-\(name)"]
        return Self.isOpen ? require(button, "No pregunta por \(name)") : revealOnHome(button, in: app)
    }

    /// «Ver todos» del inicio: solo sale con el calendario, que hay que elegir antes. Con el Duo abierto está en la
    /// columna derecha, que se desliza aparte de la otra. A «Cobros» por «Más» se entra con `openCharges`.
    private func openChargesFromCalendar(_ app: XCUIApplication) {
        let button = app.buttons["ver-cobros"]
        guard Self.isOpen else { return revealOnHome(button, in: app).tap() }
        require(button, "Falta «Ver todos»")
        let window = app.windows.firstMatch, column = { window.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: $0)) }
        for _ in 0..<12 where !(button.isHittable && button.frame.maxY < window.frame.maxY - 40) {
            column(0.75).press(forDuration: 0.05, thenDragTo: column(0.35), withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        button.tap()
    }

    /// «Sí, y esperar», «Deshacer» y «Sí, pero seguir con»: cada una deja lo que dice, y nada cambia antes de contestar.
    func testUnCobroQueSubioSeConfirmaYSeDeshace() {
        let app = launch(demo: true, budget: true, extra: ["-centavo-cobros", "-centavo-cobros-sube"])
        revealOnHome(app.buttons["Calendario"], in: app).tap()
        let asked = notice(of: "Cine Norte", in: app)
        XCTAssertTrue(asked.label.contains("$30 más"), asked.label)
        snap("subio-hoy")
        openChargesFromCalendar(app)
        let row = require(app.buttons["renglon-Cine Norte"].firstMatch, "No está en «Cobros»")
        XCTAssertTrue(row.label.contains("$30 más") && row.label.contains("$279"), row.label)
        // Cine Norte y el internet preguntan: el resumen no puede decir que ya no falta ninguno.
        let summary = require(app.descendants(matching: .any)["cobros-resumen"].firstMatch, "Falta el resumen del mes")
        XCTAssertFalse(summary.label.contains("ya no falta ninguno"), summary.label)
        XCTAssertTrue(summary.label.contains("Falta revisar 2") || summary.label.contains("por venir"), summary.label)
        snap("subio-cobros")
        row.tap()
        let head = require(app.descendants(matching: .any)["cuanto-cambio"].firstMatch, "No dice cuánto subió")
        XCTAssertTrue(head.label.contains("$30") && head.label.contains("De $249 a $279"), head.label)
        let raise = require(app.buttons["esperar-nuevo"], "Falta «Sí, y esperar»")
        XCTAssertEqual(raise.label, "Sí, y esperar $279 cada mes")
        XCTAssertEqual(app.buttons["seguir-igual"].label, "Sí, pero seguir con $249")
        for button in [raise, app.buttons["seguir-igual"], app.buttons["no-es-este"]] {
            XCTAssertTrue(meetsTapMinimum(button.frame.height), "\(button.label) mide \(button.frame.height)")
        }
        snap("subio-revisar")
        raise.tap()
        let outcome = app.descendants(matching: .any)["lo-que-esperas"].firstMatch
        XCTAssertTrue(require(outcome, "No dice qué quedó").label.contains("Ahora esperas $279 cada mes"), outcome.label)
        snap("subio-listo")
        require(app.buttons["deshacer-precio"], "No se puede deshacer").tap()
        require(app.buttons["seguir-igual"], "«Deshacer» no regresó a la pregunta")
        XCTAssertTrue(outcome.waitForNonExistence(timeout: 5))
        app.buttons["seguir-igual"].tap()
        XCTAssertTrue(require(outcome, "No dice qué quedó").label.contains("Sigues esperando $249"), outcome.label)
        snap("subio-seguir")
        app.buttons["hoja-cancelar"].firstMatch.tap()
        // Ya contestado, espera su siguiente fecha: con los del mes que viene, abajo, y la lista solo arma los renglones que se ven.
        let after = app.buttons["renglon-Cine Norte"].firstMatch
        for _ in 0..<8 where !(after.waitForExistence(timeout: 1) && after.isHittable) { app.swipeUp(velocity: .slow) }
        require(after, "Se fue de «Cobros»")
        XCTAssertTrue(after.label.contains("$249") && !after.label.contains("más"), after.label)
        snap("subio-cobros-despues")
    }

    /// Con la hoja ya cerrada, el detalle deja regresar al precio de antes.
    func testElPrecioDeAntesRegresaDesdeElDetalle() {
        let app = launch(demo: true, budget: true, extra: ["-centavo-cobros", "-centavo-cobros-sube"])
        revealOnHome(app.buttons["Calendario"], in: app).tap()
        openChargesFromCalendar(app)
        let row = app.buttons["renglon-Cine Norte"].firstMatch
        require(row, "No está en «Cobros»").tap()
        require(app.buttons["esperar-nuevo"], "Falta «Sí, y esperar»").tap()
        require(app.buttons["deshacer-precio"], "No contestó")
        app.buttons["hoja-cancelar"].firstMatch.tap()
        XCTAssertTrue(app.buttons["deshacer-precio"].waitForNonExistence(timeout: 5))
        for _ in 0..<5 where !row.isHittable { surface(app).swipeUp(velocity: .slow) }
        XCTAssertTrue(row.label.contains("$279"), row.label)
        row.tap()
        let back = require(app.buttons["volver-al-precio"], "El detalle no deja regresar al precio de antes")
        XCTAssertEqual(back.label, "Volver a esperar $249")
        snap("subio-detalle")
        back.tap()
        XCTAssertTrue(back.waitForNonExistence(timeout: 5), "Lo sigue ofreciendo")
        snap("subio-detalle-regresado")
    }

    /// «No es este pago»: las tres salidas de siempre siguen ahí, y el precio no cambia.
    func testUnCobroQueNoFueEsePagoConservaSusSalidas() {
        for (answer, name) in [("todavia-no-llega", "todavia"), ("no-se-cobro", "no"), ("anotar-cobro", "anotar")] {
            let app = launch(demo: true, budget: true, extra: ["-centavo-cobros", "-centavo-cobros-sube"])
            revealOnHome(app.buttons["Calendario"], in: app).tap()
            notice(of: "Cine Norte", in: app).tap()
            require(app.buttons["no-es-este"], "Falta «No es este pago»").tap()
            require(app.staticTexts["¿Qué pasó con el cobro?"], "No pregunta qué pasó")
            XCTAssertEqual(require(app.buttons["anotar-cobro"], "Falta «Anotar $249»").label, "Anotar $249")
            require(app.buttons["todavia-no-llega"], "Falta «Todavía no llega»")
            require(app.buttons["no-se-cobro"], "Falta «Esta vez no se cobró»")
            if name == "todavia" { snap("subio-no-es-este") }
            app.buttons[answer].tap()
            XCTAssertTrue(app.buttons[answer].waitForNonExistence(timeout: 5), "No se cerró al contestar (\(name))")
            let notice = app.buttons["revisar-Cine Norte"]
            if name == "todavia" {
                XCTAssertFalse(require(notice, "Dejó de preguntar por un cobro que no ha llegado").label.contains("más"), notice.label)
            } else {
                XCTAssertTrue(notice.waitForNonExistence(timeout: 5), "Sigue preguntando (\(name))")
            }
            app.terminate()
        }
    }

    /// Con dos pagos primero se dice cuál, y «No es este pago» regresa a los dos.
    func testConDosPagosPrimeroSeEligeCual() {
        let app = launch(demo: true, budget: true, extra: ["-centavo-cobros", "-centavo-cobros-sube-dos"])
        revealOnHome(app.buttons["Calendario"], in: app).tap()
        let asked = notice(of: "Cine Norte", in: app)
        XCTAssertFalse(asked.label.contains("más"), "Dice cuánto subió sin saber cuál fue: \(asked.label)")
        asked.tap()
        let both = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'candidato-'"))
        require(both.firstMatch, "No ofrece los pagos")
        XCTAssertEqual(both.count, 2)
        XCTAssertTrue(both.element(boundBy: 0).label.contains("$30 más") && both.element(boundBy: 1).label.contains("$50 más"),
                      both.element(boundBy: 0).label)
        XCTAssertTrue(app.buttons["todavia-no-llega"].exists, "No deja decir que todavía no llega")
        snap("subio-dos")
        both.element(boundBy: 0).tap()
        require(app.buttons["no-es-este"], "No preguntó por el precio").tap()
        require(both.firstMatch, "«No es este pago» no regresó a los dos")
        both.element(boundBy: 1).tap()
        XCTAssertEqual(require(app.buttons["esperar-nuevo"], "No preguntó por el precio").label, "Sí, y esperar $299 cada mes")
        snap("subio-dos-elegido")
        app.buttons["esperar-nuevo"].tap()
        require(app.buttons["deshacer-precio"], "No contestó").tap()
        XCTAssertEqual(require(app.buttons["esperar-nuevo"], "«Deshacer» no regresó al que se eligió").label, "Sí, y esperar $299 cada mes")
    }

    /// Una compra más cara en el mismo comercio, días antes, no es un aumento: solo pregunta si se cobró, y juntarla no cambia el precio.
    func testUnaCompraEnElMismoComercioNoSeDiceComoAumento() {
        let app = launch(demo: true, budget: true, extra: ["-centavo-cobros", "-centavo-cobros-duda"])
        revealOnHome(app.buttons["Calendario"], in: app).tap()
        let asked = notice(of: "Cine Norte", in: app)
        XCTAssertTrue(asked.label.contains("¿Se cobró Cine Norte?") && asked.label.contains("$249"), asked.label)
        XCTAssertFalse(asked.label.contains("más") || asked.label.contains("Subió") || asked.label.contains("1,250"), asked.label)
        snap("duda-hoy")
        openChargesFromCalendar(app)
        let row = require(app.buttons["renglon-Cine Norte"].firstMatch, "No está en «Cobros»")
        XCTAssertTrue(row.label.contains("$249") && !row.label.contains("más"), row.label)
        snap("duda-cobros")
        row.tap()
        let bought = require(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'candidato-'")).firstMatch, "No pregunta por el pago")
        XCTAssertFalse(bought.label.contains("más"), bought.label)
        XCTAssertTrue(bought.label.contains("Sigues esperando $249"), bought.label)
        XCTAssertFalse(app.buttons["esperar-nuevo"].exists, "Propone esperar lo que costó una compra")
        require(app.buttons["anotar-cobro"], "Falta «Anotar $249»")
        snap("duda-revisar")
        require(app.buttons["todavia-no-llega"], "Falta «Todavía no llega»").tap()
        XCTAssertTrue(app.buttons["todavia-no-llega"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(require(row, "Se fue de «Cobros»").label.contains("$249"), row.label)
    }

    /// Para verlo: el que baja, una cantidad enorme y la letra más grande.
    func testCapturasDeUnCobroQueCambio() {
        for (extra, name) in [(["-centavo-cobros-baja"], "baja"), (["-centavo-cobros-sube-mucho"], "enorme"),
                              (["-centavo-cobros-sube", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"], "grande"),
                              (["-centavo-cobros-sube", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"], "maxima")] {
            let app = launch(demo: true, budget: true, extra: ["-centavo-cobros"] + extra)
            revealOnHome(app.buttons["Calendario"], in: app).tap()
            notice(of: "Cine Norte", in: app)
            snap("cambio-\(name)-hoy")
            openChargesFromCalendar(app)
            require(app.buttons["renglon-Cine Norte"].firstMatch, "No está en «Cobros» (\(name))")
            snap("cambio-\(name)-cobros")
            app.buttons["renglon-Cine Norte"].firstMatch.tap()
            require(app.descendants(matching: .any)["cuanto-cambio"].firstMatch, "No dice cuánto cambió (\(name))")
            snap("cambio-\(name)-revisar")
            func reach(_ id: String) -> XCUIElement {
                let button = app.buttons[id]
                for _ in 0..<8 where !button.isHittable { surface(app).swipeUp(velocity: .slow) }
                return require(button, "Falta \(id) (\(name))")
            }
            reach("no-es-este").tap()
            require(app.staticTexts["¿Qué pasó con el cobro?"], "No pregunta qué pasó (\(name))")
            snap("cambio-\(name)-otro")
            backFromBackup(in: app)
            let raise = reach("esperar-nuevo")
            snap("cambio-\(name)-botones")
            raise.tap()
            require(app.buttons["deshacer-precio"], "No se puede deshacer (\(name))")
            snap("cambio-\(name)-listo")
            app.terminate()
        }
    }

    /// Dos que cambian a la vez, uno de ellos anual y de nombre largo.
    func testVariosCobrosQueCambianALaVez() {
        let app = launch(demo: true, budget: true, extra: ["-centavo-cobros", "-centavo-cobros-cambian"])
        revealOnHome(app.buttons["Calendario"], in: app).tap()
        notice(of: "Gimnasio Roble", in: app)
        snap("varios-hoy")
        openChargesFromCalendar(app)
        let club = require(app.buttons["renglon-Club Deportivo y Cultural del Valle Norte"].firstMatch, "No está el anual")
        XCTAssertTrue(app.buttons["renglon-Gimnasio Roble"].firstMatch.label.contains("$50 menos"))
        snap("varios-cobros")
        club.tap()
        let raise = require(app.buttons["esperar-nuevo"], "No pregunta por el precio")
        XCTAssertEqual(raise.label, "Sí, y esperar $5,350.50 cada año")
        XCTAssertTrue(app.descendants(matching: .any)["cuanto-cambio"].firstMatch.label.contains("Subió esta vez"))
        snap("varios-revisar")
        raise.tap()
        require(app.buttons["deshacer-precio"], "No contestó")
        snap("varios-listo")
    }

    func testUnCobroQueSubioEnIngles() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-centavo-sin-animaciones", "-centavo-demo",
                               "-centavo-cobros", "-centavo-cobros-sube", "-monthlyBudget", "8000", "-primaryCurrency", "MXN"]
        app.launch()
        require(app.buttons["Calendar"], "No está el calendario en inglés", timeout: 20).tap()
        notice(of: "Cine Norte", in: app)
        snap("subio-en-hoy")
        openChargesFromCalendar(app)
        require(app.buttons["renglon-Cine Norte"].firstMatch, "No está en «Charges»")
        snap("subio-en-cobros")
        app.buttons["renglon-Cine Norte"].firstMatch.tap()
        let raise = require(app.buttons["esperar-nuevo"], "Falta el botón")
        XCTAssertTrue(raise.label.hasPrefix("Yes, and expect") && raise.label.hasSuffix("every month"), raise.label)
        snap("subio-en-revisar")
        app.buttons["no-es-este"].tap()
        require(app.staticTexts["What happened with the charge?"], "No pregunta qué pasó")
        snap("subio-en-otro")
        backFromBackup(in: app)
        require(raise, "No regresó").tap()
        require(app.buttons["deshacer-precio"], "No se puede deshacer")
        snap("subio-en-listo")
    }

    func testAgregarVerYCancelarUnaSuscripcion() {
        let app = launch(demo: true, budget: true)
        app.buttons["Calendario"].tap()
        require(app.buttons["agregar-cobro"], "No ofrece agregar").tap()
        require(app.textFields["fijo-monto"], "No abrió la hoja").typeText("149")
        let name = app.textFields["fijo-nombre"]
        name.tap()
        name.typeText("Dibujo")
        let save = app.buttons["Guardar"].firstMatch
        // Con el teclado todavía subiendo, el toque caía en la barra espaciadora.
        require(save, "No apareció «Guardar»")
        settled("«Guardar» al escribir el cobro") { save.frame }
        snap("cobros-nueva")
        save.tap()
        let row = require(app.buttons["cobro-Dibujo"].firstMatch, "No aparece entre los cobros que vienen")
        row.tap()
        require(app.buttons["cancelar-suscripcion"], "No abrió su detalle").tap()
        require(app.staticTexts["¿Dejar de repetir este cobro?"], "No preguntó antes de cancelar")
        let yes = require(app.buttons["pregunta-si"], "La pregunta no tiene cómo decir que sí")
        // La hoja no llena la pantalla y iOS la dibuja al 96 %.
        for answer in [yes, require(app.buttons["pregunta-no"], "La pregunta no se puede dejar")] {
            settled("la pregunta") { answer.frame }
            XCTAssertTrue(meetsTapMinimum(answer.frame.height), "Mide \(answer.frame.height)")
        }
        yes.tap()
        require(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Ya no se cobra desde'")).firstMatch,
                "No dice desde cuándo ya no se cobra")
        snap("cobros-cancelada")
    }

    /// Todas las pantallas de los cobros, para verlas: el día con gasto y dos cobros, la sección, las
    /// hojas y la letra más grande.
    func testCapturasDeCobros() {
        for (size, name) in [(nil, "normal"), ("UICTContentSizeCategoryAccessibilityXXXL", "grande")] as [(String?, String)] {
            let app = launch(demo: true, budget: true, extra: ["-centavo-cobros"]
                             + (size.map { ["-UIPreferredContentSizeCategoryName", $0] } ?? []))
            revealOnHome(app.buttons["Calendario"], in: app).tap()
            sleep(1)
            snap("cobros-\(name)-calendario")
            revealOnHome(day(app, 12), in: app).tap()
            sleep(1)
            snap("cobros-\(name)-dia-12")
            revealOnHome(app.buttons["ver-cobros"], in: app)
            snap("cobros-\(name)-seccion")
            revealOnHome(app.buttons["juntar-pagos"], in: app).tap()
            require(app.buttons["juntar"], "No abrió «Juntar pagos» (\(name))")
            snap("cobros-\(name)-juntar")
            app.buttons.matching(NSPredicate(format: "label IN %@", ["Cancelar", "Cerrar", "Cancel", "Close"])).firstMatch.tap()
            revealOnHome(app.buttons["ver-cobros"], in: app).tap()
            // La hoja, no un cobro: cuál sale arriba depende del día.
            require(app.buttons["agregar-cobro"].firstMatch, "No abrió la lista (\(name))")
            snap("cobros-\(name)-todas")
            let ondas = app.staticTexts["Ondas"].firstMatch
            for _ in 0..<12 where !isClear(ondas, app) { surface(app).swipeUp(velocity: .slow) }
            require(ondas, "No está «Ondas» (\(name))").tap()
            require(app.buttons["editar-suscripcion"], "No abrió el detalle (\(name))")
            snap("cobros-\(name)-detalle")
            app.terminate()
        }
    }

    /// Se anotó solo y además llegó de Wallet: pregunta, y al decir que es el mismo queda uno (RE1).
    func testUnCobroQueLlegaDosVecesSePregunta() {
        for (size, name) in [("UICTContentSizeCategoryAccessibilityXXXL", "grande"), (nil, "normal")] as [(String?, String)] {
            let app = launch(demo: true, budget: true, extra: ["-centavo-cobros", "-centavo-cobros-extremos"]
                             + (size.map { ["-UIPreferredContentSizeCategoryName", $0] } ?? []))
            revealOnHome(app.buttons["Calendario"], in: app).tap()
            let question = app.buttons["doble-Bodega"]
            revealOnHome(question, in: app)
            snap("doble-\(name)-aviso")
            question.tap()
            require(app.staticTexts["¿Se anotó dos veces?"], "No abrió la pregunta (\(name))")
            snap("doble-\(name)-hoja")
            // Con la letra más grande las respuestas van después de los dos pagos.
            let same = app.buttons["es-el-mismo"]
            for _ in 0..<8 where !same.isHittable { scrollForm(app) }
            require(same, "No ofrece contestar (\(name))")
            snap("doble-\(name)-respuestas")
            same.tap()
            XCTAssertTrue(question.waitForNonExistence(timeout: 10), "Sigue preguntando (\(name))")
            snap("doble-\(name)-junto")
            app.terminate()
        }
    }

    /// Si la cifra baja por una suscripción, la pantalla lo dice por su nombre (2026-12-24).
    func testLaPantallaDiceQueBajoLaCifra() {
        for (size, name) in [(nil, "normal"), ("UICTContentSizeCategoryAccessibilityXXXL", "grande")] as [(String?, String)] {
            let app = launch(demo: true, budget: true, extra: ["-centavo-cobros", "-centavo-cobros-por-venir"]
                             + (size.map { ["-UIPreferredContentSizeCategoryName", $0] } ?? []))
            revealOnHome(app.buttons["ver-cuenta"], in: app).tap()
            sleep(1)
            let sum = require(app.descendants(matching: .any)["la-cuenta"].firstMatch, "No abrió la cuenta (\(name))")
            XCTAssertTrue(sum.label.contains("Cobros"), "La cuenta no las nombra: \(sum.label)")
            snap("cuenta-\(name)")
            for _ in 0..<3 { surface(app).swipeUp(velocity: .slow) }
            snap("cuenta-\(name)-abajo")
            revealOnHome(app.buttons["Calendario"], in: app, towardTop: true).tap()
            sleep(1)
            revealOnHome(app.buttons["ver-cobros"], in: app)
            let note = require(app.staticTexts["ya-apartado"], "La sección no dice lo apartado (\(name))")
            // Lecturas (119) + Luz (640). Trazo Pro is in dollars.
            XCTAssertEqual(note.label.filter(\.isNumber), "759", "Importe apartado incorrecto: \(note.label)")
            snap("cuenta-\(name)-apartado")
            app.terminate()
        }
    }

    /// Lo que cabe no mueve la pantalla: abrir el 12 dejaba la cifra cortada arriba (2026-12-24).
    func testAbrirUnDiaQueCabeNoMueveLaPantalla() {
        let app = launch(demo: true, budget: true, extra: ["-centavo-cobros"])
        require(app.buttons["Calendario"], "No está el calendario").tap()
        let figure = app.staticTexts["hoy-puedes-gastar"]
        let target = require(day(app, 12), "No está el día 12")
        let before = settled("el calendario") { [figure.frame, target.frame] }
        target.tap()
        let charge = require(app.buttons["cobro-Nube Clara"].firstMatch, "No abrió el día 12")
        let after = settled("el detalle del día 12") { [figure.frame, charge.frame] }
        XCTAssertEqual(after[0].minY, before[0].minY, accuracy: 1, "La pantalla se movió sin necesidad")
        snap("cobros-dia-12-sin-mover")
    }

    /// The last week's day opens whole, over the bottom bar, also with four charges and long amounts.
    func testElUltimoDiaDelMesSeAbreALaVista() {
        for (size, name) in [(nil, "normal"), ("UICTContentSizeCategoryAccessibilityXXXL", "grande")] as [(String?, String)] {
            let app = launch(demo: true, budget: true, extra: ["-centavo-cobros", "-centavo-cobros-por-venir", "-centavo-cobros-extremos"]
                             + (size.map { ["-UIPreferredContentSizeCategoryName", $0] } ?? []))
            revealOnHome(app.buttons["Calendario"], in: app).tap()
            let target = revealOnHome(day(app, 28), in: app)
            target.tap()
            if size == nil {
                let last = require(app.buttons["cobro-Lecturas"].firstMatch, "Falta el último cobro del día 28")
                // It has to open in sight on its own, without a drag from the test.
                let layout = settled("el detalle del día 28") { homeLayout(of: last, in: app) }
                XCTAssertTrue(layout.fits, "El detalle del día 28 quedó tapado: \(layout)")
            } else {
                settled("la posición del día 28 con letra grande") { target.frame }
            }
            snap("extremos-\(name)-dia-28")
            let all = revealOnHome(app.buttons["ver-cobros"], in: app)
            snap("extremos-\(name)-seccion")
            all.tap()
            require(app.buttons["hoja-listo"], "No abrió la lista (\(name))")
            snap("extremos-\(name)-todas")
            // «Hoy», behind the list, names them too: the one that can be touched is the list's.
            // With the largest type each is further down, and is reached as a person does.
            func inList(_ label: String) -> XCUIElement? {
                let names = app.staticTexts.matching(NSPredicate(format: "label == %@", label))
                func touchable() -> XCUIElement? { names.allElementsBoundByIndex.first { $0.isHittable } }
                for _ in 0..<8 where touchable() == nil { surface(app).swipeUp(velocity: .slow) }
                guard let found = touchable() else { return nil }
                bringClear(found, app)
                // Found again: it goes by its place among them, and moving the list may change it.
                return touchable() ?? found
            }
            guard let asks = inList("Internet") else { return XCTFail("No está «Internet» en la lista (\(name))") }
            // One that asks opens its question; the others, their detail.
            asks.tap()
            require(app.staticTexts["Revisar cobro"].firstMatch, "No abrió la pregunta (\(name))")
            snap("extremos-\(name)-por-verificar")
            app.buttons["hoja-cancelar"].firstMatch.tap()
            sleep(1)
            guard let service = inList("Trazo Pro") else { return XCTFail("No está «Trazo Pro» en la lista (\(name))") }
            service.tap()
            require(app.staticTexts["estado-suscripcion"], "El detalle no dice su estado (\(name))")
            snap("extremos-\(name)-detalle")
            app.terminate()
        }
        let next = launch(demo: true, budget: true, extra: ["-centavo-cobros", "-centavo-cobros-extremos",
                          "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        next.buttons["Mes siguiente"].tap()
        require(next.staticTexts["total-por-venir"], "No enseña el mes que viene con letra grande")
        snap("extremos-grande-mes-siguiente")
        next.terminate()
        let past = launch(demo: true, budget: true, extra: ["-centavo-cobros"])
        past.buttons["Mes anterior"].tap()
        sleep(1)
        past.buttons["Calendario"].tap()
        sleep(1)
        for _ in 0..<3 { past.swipeDown(velocity: .fast) }
        sleep(1)
        snap("extremos-mes-pasado")
        past.terminate()
        let empty = launch(demo: true, budget: true)
        revealOnHome(empty.buttons["Calendario"], in: empty).tap()
        revealOnHome(empty.buttons["agregar-cobro"], in: empty)
        snap("extremos-sin-suscripciones")
        empty.buttons["agregar-cobro"].tap()
        require(empty.textFields["fijo-monto"], "No abrió la hoja").typeText("1299")
        empty.segmentedControls["frecuencia"].buttons["Año"].tap()
        sleep(1)
        snap("extremos-cada-ano")
    }

    func testCapturasDeCobrosEnIngles() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-centavo-sin-animaciones", "-centavo-demo",
                               "-centavo-cobros", "-monthlyBudget", "8000"]
        app.launch()
        require(app.buttons["Calendar"], "No está el calendario en inglés", timeout: 20).tap()
        sleep(1)
        snap("cobros-en-calendario")
        revealOnHome(app.buttons["ver-cobros"], in: app)
        snap("cobros-en-seccion")
        revealOnHome(app.buttons["revisar-Internet"], in: app).tap()
        sleep(1)
        snap("cobros-en-revisar")
        app.buttons["Cancel"].firstMatch.tap()
        revealOnHome(app.buttons["juntar-pagos"], in: app).tap()
        require(app.buttons["juntar"], "No abrió la hoja")
        snap("cobros-en-juntar")
        app.buttons["Cancel"].firstMatch.tap()
        revealOnHome(app.buttons["ver-cobros"], in: app).tap()
        require(app.buttons["agregar-cobro"].firstMatch, "No abrió la lista")
        snap("cobros-en-todas")
        for _ in 0..<6 where !app.staticTexts["Ondas"].firstMatch.isHittable { surface(app).swipeUp(velocity: .slow) }
        require(app.staticTexts["Ondas"].firstMatch, "No está «Ondas»").tap()
        require(app.buttons["editar-suscripcion"], "No abrió el detalle")
        snap("cobros-en-detalle")
    }

    func testLosMesesQueVienenEnsenanSusCobros() {
        let app = launch(demo: true, budget: true, extra: ["-centavo-cobros"])
        require(app.buttons["Mes siguiente"], "No está la flecha").tap()
        require(app.staticTexts["total-por-venir"], "No enseña lo que se cobra el mes que viene")
        snap("cobros-mes-siguiente")
        app.buttons["Mes anterior"].tap()
        require(app.buttons["Boleto"], "No regresó a este mes")
    }

    /// Arrastrar despacio, como un dedo (dueño, 2026-10-30: «se regresa» y «cambia de golpe»): unos
    /// puntos y soltar regresa a la misma página; 70 pt y soltar sin impulso cambia de página, en
    /// los dos sentidos, empezando sobre la cifra o sobre el calendario.
    func testArrastrarDespacioCambiaDePaginaYUnPocoRegresa() {
        let app = launch(demo: true, budget: true)
        let calendar = require(app.buttons["Calendario"], "No está la pestaña del calendario")
        let budget = require(app.buttons["Boleto"], "No está la pestaña del boleto")
        let figure = require(app.staticTexts["hoy-puedes-gastar"], "No está la cifra")
        func drag(from start: XCUICoordinate, by dx: CGFloat) {
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: dx, dy: 0)),
                        withVelocity: 60, thenHoldForDuration: 0.3)
            sleep(1)
        }
        // GitHub's machines take longer than a second to settle the page (failed there, 2026-12-25).
        func isChosen(_ tab: XCUIElement) -> Bool {
            let chosen = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: tab)
            return XCTWaiter().wait(for: [chosen], timeout: 10) == .completed
        }
        let onFigure = figure.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: 120, dy: 0))
        drag(from: onFigure, by: -20)
        XCTAssertTrue(budget.isSelected, "Unos puntos cambiaron de página")
        drag(from: onFigure, by: -70)
        XCTAssertTrue(isChosen(calendar), "Arrastrar 70 pt despacio no llevó al calendario")
        let day = require(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Día 12")).firstMatch,
                          "No se ve el calendario")
        // Day 12 moves across the week. In the last column the requested drag can end outside the window.
        let window = app.windows.firstMatch.frame
        let distance: CGFloat = 70
        var start = day
        for number in (6...11).reversed() {
            if window.contains(CGPoint(x: start.frame.midX + distance, y: start.frame.midY)) { break }
            start = require(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Día \(number)")).firstMatch,
                            "No hay día para arrastrar")
        }
        XCTAssertTrue(window.contains(CGPoint(x: start.frame.midX + distance, y: start.frame.midY)),
                      "El arrastre debe caber completo en la pantalla")
        drag(from: start.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)), by: distance)
        XCTAssertTrue(isChosen(budget), "Arrastrar 70 pt despacio sobre el calendario no regresó")
    }

    /// Al pasar al calendario, este se ve completo, con su último día arriba de las pestañas, y la
    /// cifra de arriba no se mueve.
    func testElCalendarioSeVeCompletoYLaCifraNoSeMueve() {
        for style in ["bar", "mosaic"] {
            let app = launch(demo: true, budget: true, extra: ["-whereItGoesStyle", style])
            let title = require(app.staticTexts["hoy-puedes-gastar"], "No está la cifra (\(style))")
            let dot = require(app.buttons["Calendario"], "No está la pestaña del calendario (\(style))")
            let titleY = settled("la cifra del boleto") { title.frame }.minY
            dot.tap()
            require(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Día 12'")).firstMatch,
                    "No abrió el calendario (\(style))")
            let days = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Día '"))
            let last = days.element(boundBy: days.count - 1)
            let frames = settled("el calendario y la cifra") { [last.frame, dot.frame, title.frame] }
            XCTAssertLessThanOrEqual(frames[0].maxY, frames[1].minY + 1, "El calendario quedó cortado (\(style))")
            XCTAssertEqual(frames[2].minY, titleY, accuracy: 1, "La cifra se movió (\(style))")
            app.terminate()
        }
    }

    /// Mantener presionado un bloque del mosaico abre su detalle completo (el bloque puede ser
    /// demasiado chico para su nombre y su monto) y ofrece ver sus gastos.
    func testMantenerPresionadoUnBloqueOfreceVerSusGastos() {
        let app = launch(demo: true, budget: true, extra: ["-whereItGoesStyle", "mosaic"])
        require(app.buttons["parte-Ropa"], "No hay bloque de Ropa").press(forDuration: 1.2)
        snap("flujo-mosaico-detalle")
        require(app.buttons["Ver sus gastos"], "No ofrece ver los gastos de la categoría").tap()
        require(app.buttons["ver-todo-el-mes"], "No filtró por la categoría")
        require(row(app, containing: "Zapatería"), "No muestra el gasto de Ropa")
    }

    func testTocarUnaCategoriaMuestraSoloSusGastos() {
        let app = launch(demo: true, budget: true, extra: ["-whereItGoesStyle", "mosaic"])
        require(app.buttons["parte-Ropa"], "No hay bloque de Ropa").tap()
        require(app.buttons["ver-todo-el-mes"], "No dice que está filtrado")
        require(row(app, containing: "Zapatería"), "No muestra el gasto de Ropa")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Cine'")).firstMatch.exists,
                       "Muestra gastos de otras categorías")
        snap("flujo-categoria-filtrada")
        app.buttons["ver-todo-el-mes"].tap()
        require(row(app, containing: "Cine"), "No regresó a todo el mes")
    }

    /// The lines of «En qué se va» are drawn at 29 pt and touched at 44 (owner, X4-B, 2026-11-20):
    /// a touch just over the first line, or just under the last, still picks it; one on the
    /// border between two lines goes to the line it is on, never to the other.
    func testLasFilasDeEnQueSeVaSeTocanEn44() {
        let app = launch(demo: true, budget: true, extra: ["-whereItGoesStyle", "bar"])
        require(app.descendants(matching: .any)["en-que-se-va"], "No dice en qué se va")
        let parts = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'parte-'"))
        XCTAssertTrue(parts.firstMatch.waitForExistence(timeout: 10), "No hay filas")
        let lines = parts.allElementsBoundByIndex.filter { $0.isHittable }.sorted { $0.frame.minY < $1.frame.minY }
        XCTAssertGreaterThanOrEqual(lines.count, 2, "Hacen falta dos filas")
        guard let first = lines.first, let last = lines.last else { return }
        XCTAssertFalse(meetsTapMinimum(first.frame.height), "La fila ya no se dibuja de 29")

        // 6 pt over the first line: outside what it draws, inside its 44.
        first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: -6)).tap()
        require(app.buttons["ver-todo-el-mes"], "Arriba de la primera fila no la eligió")
        XCTAssertTrue(first.isSelected, "Eligió otra fila, no la primera")
        first.tap()
        XCTAssertTrue(app.buttons["ver-todo-el-mes"].waitForNonExistence(timeout: 5), "No regresó a todo el mes")

        // 6 pt under the last line.
        last.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1)).withOffset(CGVector(dx: 0, dy: 6)).tap()
        require(app.buttons["ver-todo-el-mes"], "Abajo de la última fila no la eligió")
        XCTAssertTrue(last.isSelected, "Eligió otra fila, no la última")
        last.tap()
        XCTAssertTrue(app.buttons["ver-todo-el-mes"].waitForNonExistence(timeout: 5), "No regresó a todo el mes")

        // 2 pt inside the second line's top edge: the second, not the first.
        let second = lines[1]
        second.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: 2)).tap()
        require(app.buttons["ver-todo-el-mes"], "El borde de la segunda fila no eligió nada")
        XCTAssertTrue(second.isSelected, "Un toque en la segunda fila fue a otra")
        XCTAssertFalse(first.isSelected, "La primera fila invadió a la segunda")
        snap("flujo-en-que-se-va-toque-44")
    }

    func testDeslizarUnGastoPideBorrarlo() {
        let app = launch(demo: true)
        let cinepolis = require(row(app, containing: "Cine"), "No hay fila de Cine")
        revealOnHome(cinepolis, in: app)
        cinepolis.swipeLeft(velocity: .fast)
        let confirm = require(app.buttons["Borrar"], "Deslizar no pidió confirmación")
        confirm.tap()
        XCTAssertTrue(waitForDisappearance(row(app, containing: "Cine")), "El gasto sigue en la lista")
    }

    func testDeslizarPocoMuestraBorrarYTocarLoCierra() {
        let app = launch(demo: true)
        let cinepolis = require(row(app, containing: "Cine"), "No hay fila de Cine")
        revealOnHome(cinepolis, in: app)
        let start = cinepolis.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: cinepolis.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.5)),
                    withVelocity: .slow, thenHoldForDuration: 0.1)
        require(app.buttons["deslizar-borrar"], "Deslizar no mostró «Borrar»")
        snap("flujo-deslizar-borrar")
        cinepolis.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)).tap()
        XCTAssertTrue(waitForDisappearance(app.buttons["deslizar-borrar"]), "Tocar el gasto abierto no lo cerró")
        XCTAssertFalse(app.textFields["monto"].exists, "Tocar el gasto abierto lo abrió en vez de cerrarlo")
    }

    func testOcultarUnaCategoriaLaQuitaAlAnotar() {
        let app = launch()
        app.buttons["Más"].tap()
        require(app.buttons["Categorías"], "No está en «···»").tap()
        // A tile per category (2026-10-29); its menu hides it.
        let cafe = app.buttons["mostrar-Café"]
        for _ in 0..<4 where !cafe.isHittable { surface(app).swipeUp() }
        require(cafe, "No se pueden ocultar las categorías de siempre").tap()
        require(app.buttons["Ocultar al anotar"], "El menú no ofrece ocultarla").tap()
        snap("flujo-ocultar-categoria")
        app.buttons["Listo"].tap()
        app.buttons["Anotar gasto"].tap()
        require(app.textFields["monto"], "No abrió la hoja de gasto")
        require(app.buttons["categoria-Despensa"], "No hay categorías")
        XCTAssertFalse(app.buttons["categoria-Café"].exists, "Café sigue saliendo aunque se ocultó")
    }

    func testCancelarLaConfirmacionNoBorra() {
        let app = launch(demo: true)
        tapRow(app, containing: "Cine", "No hay fila de Cine")
        deleteButton(app).tap()
        require(app.buttons["Borrar"], "No pidió confirmación")
        app.buttons["Conservar"].tap()
        require(app.buttons["hoja-cancelar"], "La hoja de edición se cerró").tap()
        XCTAssertTrue(row(app, containing: "Cine").waitForExistence(timeout: 5),
                      "Se borró aunque se canceló")
    }

    // MARK: Presupuesto

    func testFijarYQuitarElPresupuesto() {
        let app = launch(demo: true)
        require(app.staticTexts["total-mes"], "La demo heredó un presupuesto")
        app.buttons["Boleto"].tap()
        require(app.buttons["fijar-presupuesto"], "No ofrece fijar el presupuesto").tap()
        let field = require(app.textFields["presupuesto-monto"], "No abrió la hoja del presupuesto")
        field.tap()
        field.typeAmount("5000")
        app.buttons["hoja-guardar"].tap()

        let ticket = require(app.otherElements["presupuesto-ticket"],
                             "No apareció el ticket del presupuesto")
        XCTAssertTrue(ticket.label.contains("$5,000.00"), "El ticket dice: \(ticket.label)")
        snap("flujo-presupuesto-fijado")

        app.buttons["Más"].tap()
        budgetMenuItem(app).tap()
        // «Quitar presupuesto» goes under the «Hoy puedes gastar» choice: scroll the sheet to it.
        let remove = app.buttons["quitar-presupuesto"]
        require(app.textFields["presupuesto-monto"], "No abrió la hoja del presupuesto")
        // With the keyboard up it sits under «Guardar» and still reads as hittable: scroll once,
        // like a person would, which puts the keyboard away (`scrollDismissesKeyboard`).
        surface(app).swipeUp()
        for _ in 0..<3 where !remove.isHittable {
            surface(app).swipeUp()
        }
        XCTAssertEqual(app.keyboards.count, 0, "Al deslizar no se escondió el teclado")
        require(remove, "No ofrece quitar el presupuesto").tap()
        require(app.buttons["Quitar"], "No pidió confirmación para quitar el presupuesto").tap()
        require(app.buttons["fijar-presupuesto"], "No quitó el presupuesto")
    }

    /// A budget first set halfway through the month counts from that day (2026-11-11): today gets
    /// one day's amount, not every day of the month so far, and the sum says since when. The demo
    /// never lives on the 1st (`AppClock`).
    func testUnPresupuestoFijadoAMitadDeMesCuentaDesdeEseDia() {
        let app = launch(demo: true)
        app.buttons["Boleto"].tap()
        require(app.buttons["fijar-presupuesto"], "No ofrece fijar el presupuesto").tap()
        let field = require(app.textFields["presupuesto-monto"], "No abrió la hoja del presupuesto")
        field.tap()
        field.typeAmount("30000")
        app.buttons["hoja-guardar"].tap()

        require(app.buttons["ver-cuenta"], "No ofrece ver la cuenta", timeout: 20).tap()
        let sum = require(app.descendants(matching: .any)["la-cuenta"], "No abrió la cuenta")
        XCTAssertTrue(sum.label.contains("Tu presupuesto cuenta desde el"), "La cuenta dice: \(sum.label)")
        XCTAssertFalse(sum.label.contains("Sobró"), "El primer día no hay nada que sobre: \(sum.label)")
        snap("flujo-presupuesto-a-mitad-de-mes")
    }

    /// What is spent today comes off today's figure peso for peso; it used to be spread over
    /// the days left and barely moved (audit 2026-10-22, #3).
    func testGastarHoyRestaDeLoQuePuedesGastarHoy() {
        let app = launch(budget: true)
        let figure = require(app.staticTexts["hoy-puedes-gastar"], "No dice cuánto puedes gastar hoy")
        let before = wholeAmount(figure.label)
        fillExpense(app, amount: "100", merchant: "Antojo")
        app.buttons["hoja-guardar"].tap()
        let expected = before - 100
        let updated = NSPredicate { _, _ in self.wholeAmount(figure.label) == expected }
        let waited = XCTWaiter().wait(for: [expectation(for: updated, evaluatedWith: nil)], timeout: 10)
        XCTAssertEqual(waited, .completed, "Pasó de \(before) a «\(figure.label)», no a \(expected)")
    }

    /// "$8,000" → 8000.
    private func wholeAmount(_ label: String) -> Int {
        Int(label.filter(\.isNumber)) ?? -1
    }

    func testPasarseDelPresupuestoLoDice() {
        let app = launch()
        app.buttons["Más"].tap()
        budgetMenuItem(app).tap()
        let field = require(app.textFields["presupuesto-monto"], "No abrió la hoja del presupuesto")
        field.tap()
        field.typeAmount("100")
        app.buttons["hoja-guardar"].tap()

        fillExpense(app, amount: "250", merchant: "Antojo")
        app.buttons["hoja-guardar"].tap()
        // The bar is always in view now, over the carousel: no page to go back to.
        let ticket = require(app.otherElements["presupuesto-ticket"], "No apareció el ticket")
        XCTAssertTrue(ticket.label.contains("Te pasaste"), "El ticket dice: \(ticket.label)")
        snap("flujo-pasado-de-presupuesto")
        expectFitsOnScreen(app, ticket)
    }

    /// Opening the app already over budget once locked the page wider than the screen:
    /// "Gastado" and the budget line were cut off and the brass spilled onto the calendar.
    func testAbrirYaPasadoDelPresupuestoCabeEnPantalla() {
        let app = launch(demo: true, extra: ["-monthlyBudget", "1000"])
        let ticket = require(app.otherElements["presupuesto-ticket"], "No apareció el ticket")
        XCTAssertTrue(ticket.label.contains("Te pasaste"), "El ticket dice: \(ticket.label)")
        // $2,366 spent of a $1,000 budget, the demo month.
        XCTAssertTrue(ticket.label.contains("el 237"), "No dice el porcentaje: \(ticket.label)")
        snap("flujo-abre-pasado-de-presupuesto")
        expectFitsOnScreen(app, ticket)
    }

    /// Accessibility frames are clipped to what is visible, so "inside the screen" proves
    /// nothing. The ticket has to keep the same margins as the total above it.
    private func expectFitsOnScreen(_ app: XCUIApplication, _ element: XCUIElement) {
        // Past the budget the hero is «te-pasaste» instead of the total; same margins.
        let hero = app.staticTexts["total-mes"].exists ? app.staticTexts["total-mes"] : app.staticTexts["te-pasaste"]
        let total = hero.frame
        let screen = app.windows.firstMatch.frame
        // «te-pasaste» is pulled 3 pt left on purpose (its «$» lines up with the caption).
        let margin = total.minX - screen.minX + (app.staticTexts["total-mes"].exists ? 0 : 3)
        XCTAssertEqual(element.frame.minX, screen.minX + margin, accuracy: 1,
                       "No respeta el margen izquierdo: \(element.frame), total en \(total)")
        // On a closed iPhone Duo the bar's buttons take a column at the right, and the page ends
        // before it: «Más», in the bar over the page on the others, is then beside it.
        let more = app.buttons["Más"].firstMatch.frame
        let hasColumn = more.minY > total.minY
        guard !hasColumn else {
            XCTAssertLessThan(element.frame.maxX, more.minX, "Se mete bajo los botones: \(element.frame), \(more)")
            return
        }
        XCTAssertEqual(element.frame.maxX, screen.maxX - margin, accuracy: 1,
                       "No respeta el margen derecho: \(element.frame) en \(screen)")
    }

    // MARK: Primera vez

    func testLaPrimeraVezDejaTodoListo() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(es-MX)", "-AppleLocale", "es_MX",
                               "-centavo-empty", "-monthlyBudget", "", "-centavo-onboarding", "-centavo-mediodia"]
        app.launch()
        let next = require(app.buttons["bienvenida-siguiente"], "No apareció la bienvenida", timeout: 20)
        snap("bienvenida-1")
        next.tap()
        let currency = require(app.buttons["bienvenida-moneda"], "No deja cambiar la moneda")
        let keyboard = require(app.keyboards.firstMatch, "El teclado no salió solo")
        let budget = require(app.textFields["bienvenida-presupuesto"], "No pide presupuesto")
        let amounts = ["$5,000", "$8,000", "$12,000", "$20,000"].map { app.buttons[$0] }
        struct BudgetLayout: Equatable {
            let currency, field, next: CGRect
            let choices: [CGRect?]
            var hasChoices: Bool { choices.contains { $0 != nil } }
        }
        func layout() -> BudgetLayout {
            settled("el presupuesto, las cantidades y el botón") {
                BudgetLayout(currency: currency.frame, field: budget.frame, next: next.frame,
                             choices: amounts.map { $0.exists ? $0.frame : nil })
            }
        }
        func checkAmounts(_ page: BudgetLayout) {
            XCTAssertFalse(page.field.isEmpty || page.next.isEmpty, "Falta el campo o el botón")
            for (amount, choice) in zip(amounts, page.choices) {
                guard let choice else { return XCTFail("Falta una de las cantidades: \(amount)") }
                XCTAssertTrue(meetsTapMinimum(choice.height))
                XCTAssertGreaterThanOrEqual(choice.minY, page.field.maxY)
                XCTAssertLessThanOrEqual(choice.maxY, page.next.minY)
                XCTAssertTrue(amount.isHittable)
            }
        }
        // The closed Duo can have room for the field alone. With the keypad down
        // all four must be reachable even there.
        var page = layout()
        XCTAssertTrue(meetsTapMinimum(page.currency.height))
        XCTAssertLessThanOrEqual(page.currency.maxY, page.field.minY, "La moneda se encima al campo")
        if !page.hasChoices {
            let start = next.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 80, dy: -48))
            start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
            XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
            require(amounts[0], "No volvieron las cantidades al bajar el teclado")
            page = layout()
        }
        checkAmounts(page)
        budget.tap(); budget.typeAmount("9000")
        require(app.staticTexts["bienvenida-por-dia"], "No dice cuánto puedes gastar cada día")
        page = layout()
        snap("bienvenida-2")
        // Whole or gone: on an iPhone SE they showed cut in half behind the button (2026-12-23).
        if page.hasChoices { checkAmounts(page) }
        // «Continuar» rides above the number pad: nothing covers it.
        XCTAssertTrue(next.isHittable, "El teclado tapa «Continuar»")
        next.tap()
        // The way out comes back with the page: on the closed iPhone Duo it was gone (2026-12-23).
        require(app.buttons["bienvenida-omitir"], "«Ahora no» no volvió al cerrar el teclado")
        // One at a time (O2): «Renta» opens its sheet with only the amount and the day.
        require(app.buttons["Renta"], "No ofrece la renta").tap()
        let amount = require(app.textFields["bienvenida-fijo-monto"], "No pide cuánto es la renta")
        XCTAssertFalse(app.textFields["bienvenida-fijo-nombre"].exists, "Pide el nombre de lo que ya se eligió")
        amount.tap(); amount.typeAmount("6500")
        // Two quick taps are one rent (independent review, 2026-12-23).
        app.buttons["bienvenida-fijo-agregar"].doubleTap()
        require(next, "No volvió a los gastos fijos")
        let rents = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Quitar Renta'"))
        XCTAssertTrue(rents.firstMatch.waitForExistence(timeout: 5), "No agregó la renta")
        XCTAssertEqual(rents.count, 1, "Dos toques agregaron dos rentas")
        snap("bienvenida-3")
        next.tap()
        snap("bienvenida-4")
        require(app.buttons["bienvenida-despues"], "No ofrece conectar después").tap()
        // The end says what each day gets, then «Ver mi día».
        require(app.descendants(matching: .any)["bienvenida-cada-dia"], "El final no dice cuánto tienes cada día")
        snap("bienvenida-final")
        require(app.buttons["bienvenida-siguiente"], "No ofrece «Ver mi día»").tap()

        require(app.staticTexts["hoy-puedes-gastar"], "No quedó el presupuesto", timeout: 10)
        require(row(app, containing: "Renta"), "No se anotó la renta")
        XCTAssertTrue(row(app, containing: "Se repite").exists, "La renta no dice que se repite")
        snap("bienvenida-listo")
    }

    func testQuitarUnCobroDeLaBienvenidaPermiteConservarlo() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(es-MX)", "-AppleLocale", "es_MX", "-centavo-empty", "-monthlyBudget", "",
                               "-centavo-onboarding", "-centavo-bienvenida-pagina", "2",
                               "-centavo-bienvenida-ejemplo", "-centavo-sin-animaciones"]
        app.launch()
        let rent = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Quitar Renta'")).firstMatch
        require(rent, "Falta la renta", timeout: 20)
        let next = app.buttons["bienvenida-siguiente"]
        for _ in 0..<4 where !rent.isHittable || rent.frame.maxY > next.frame.minY { app.swipeUp() }
        rent.tap()
        require(app.buttons["Conservar"], "No se puede conservar el cobro").tap()
        require(rent, "Quitó la renta al conservarla").tap()
        require(app.buttons["pregunta-si"], "Falta confirmar el cobro").tap()
        XCTAssertTrue(rent.waitForNonExistence(timeout: 5))
        require(app.buttons["Renta"], "No volvió a ofrecer la renta")
    }

    /// «Ahora no» (was «Omitir») also passes by «Listo», so nobody lands on «Hoy» without knowing what it says.
    func testOmitirPasaPorListo() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(es-MX)", "-AppleLocale", "es_MX", "-centavo-sin-animaciones",
                               "-centavo-empty", "-monthlyBudget", "", "-centavo-onboarding"]
        app.launch()
        require(app.buttons["bienvenida-omitir"], "No está «Ahora no»", timeout: 20).tap()
        require(app.buttons["bienvenida-guia"], "«Ahora no» no pasó por el final")
        require(app.buttons["bienvenida-siguiente"], "No ofrece «Ver mi día»").tap()
        require(app.buttons["Anotar gasto"], "No quedó «Hoy»")
    }

    func testSinBienvenidaSiYaHayGastos() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(es-MX)", "-AppleLocale", "es_MX",
                               "-centavo-demo", "-centavo-onboarding", "-monthlyBudget", ""]
        app.launch()
        require(app.buttons["Anotar gasto"], "La pantalla principal no abrió", timeout: 20)
        XCTAssertFalse(app.buttons["bienvenida-siguiente"].exists, "Mostró la bienvenida con gastos")
    }

    // MARK: Intentar romperla

    /// The worst a person can type, all in one month: nothing may leave the screen.
    func testDatosExtremosNoRompenLaPantalla() {
        let app = launch(budget: true)
        let longName = String(repeating: "Farmacia del Ahorro Sucursal ", count: 5)
        fillExpense(app, amount: "999999999999.99", merchant: longName)
        app.buttons["hoja-guardar"].tap()
        fillExpense(app, amount: "20", merchant: "Videojuegos")
        pickCurrency(app, "USD")
        app.buttons["hoja-guardar"].tap()
        fillExpense(app, amount: "30", merchant: "Devolución", refund: true)
        app.buttons["hoja-guardar"].tap()
        snap("extremos-principal")

        let screen = app.windows.firstMatch.frame
        // Past the budget the hero says by how much («te-pasaste») instead of the total.
        let hero = app.staticTexts["te-pasaste"].exists ? app.staticTexts["te-pasaste"] : app.staticTexts["total-mes"]
        for element in [hero, row(app, containing: "Farmacia")] {
            XCTAssertTrue(element.exists)
            XCTAssertGreaterThanOrEqual(element.frame.minX, screen.minX - 1, "Se sale: \(element.frame)")
            XCTAssertLessThanOrEqual(element.frame.maxX, screen.maxX + 1, "Se sale: \(element.frame)")
        }
        app.buttons["Calendario"].tap()
        snap("extremos-calendario")
        app.buttons["Mes anterior"].tap()
        snap("extremos-mes-anterior")
    }

    // MARK: Cobros

    /// «Se repite» in the expense sheet, in view without opening «Más detalles» (RE1, 2026-12-24).
    @discardableResult
    private func turnOnRepeat(_ app: XCUIApplication) -> XCUIElement {
        let toggle = app.switches["se-repite"]
        // It can start under «Guardar»: isHittable is true there, but the knob tap lands on it.
        for _ in 0..<8 where !isClear(toggle, app) { scrollForm(app) }
        require(toggle, "No ofrece «Se repite» a la vista")
        turnOn(toggle, "Se repite")
        return toggle
    }

    private func choose(_ app: XCUIApplication, _ how: String) {
        let option = app.buttons["como-se-anota-\(how)"]
        for _ in 0..<8 where !isClear(option, app) { scrollForm(app) }
        require(option, "No ofrece «\(how)»").tap()
    }

    func testUnGastoQueSeAnotaSolo() {
        let app = launch()
        fillExpense(app, amount: "8500", merchant: "Renta")
        turnOnRepeat(app)
        choose(app, "alone")
        require(app.descendants(matching: .any)["proximos-cobros-alone"].firstMatch, "No enseña los próximos cobros")
        snap("repite-solo")
        app.buttons["hoja-guardar"].tap()
        require(row(app, containing: "Se repite"), "La lista no dice que se repite")
        openCharges(app)
        XCTAssertEqual(require(app.staticTexts["como-Renta"].firstMatch, "No está en «Cobros»").label, "Se anota solo")
        snap("repite-solo-en-cobros")
    }

    /// The answer kept: saved as «Cuando llegue mi pago», the sheet says so when it opens again.
    /// «Se repite» en inglés y con la letra más grande: nada cortado y todo a la mano.
    func testCapturasDeSeRepite() {
        for (name, extra) in [("ingles", ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]),
                              ("grande", ["-AppleLanguages", "(es-MX)", "-AppleLocale", "es_MX",
                                          "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])] {
            let app = XCUIApplication()
            app.launchArguments = extra + ["-centavo-sin-animaciones", "-centavo-demo", "-centavo-cobros", "-monthlyBudget", "8000",
                                           "-centavo-abrir", "anotar"]
            app.launch()
            let toggle = app.switches["se-repite"]
            for _ in 0..<14 where !isClear(toggle, app) { scrollForm(app) }
            require(toggle, "No ofrece «Se repite» (\(name))")
            turnOn(toggle, "Se repite")
            for how in ["payment", "alone"] {
                let option = app.buttons["como-se-anota-\(how)"]
                for _ in 0..<14 where !isClear(option, app) { scrollForm(app) }
                require(option, "No ofrece «\(how)» (\(name))").tap()
                XCTAssertLessThanOrEqual(option.frame.maxX, app.windows.firstMatch.frame.maxX + 0.5, "Se sale de la pantalla (\(name))")
                snap("repite-\(name)-\(how)")
            }
            app.terminate()
        }
    }

    func testUnGastoQueEsperaElPago() {
        let app = launch()
        fillExpense(app, amount: "199", merchant: "Ondas")
        turnOnRepeat(app)
        choose(app, "payment")
        require(app.descendants(matching: .any)["proximos-cobros-payment"].firstMatch, "No enseña los próximos cobros")
        snap("repite-pago")
        app.buttons["hoja-guardar"].tap()
        tapRow(app, containing: "Ondas", "No se guardó el gasto")
        let toggle = app.switches["se-repite"]
        for _ in 0..<8 where !isClear(toggle, app) { scrollForm(app) }
        XCTAssertEqual(require(toggle, "No abrió el gasto").value as? String, "1", "El gasto no recuerda que se repite")
        let option = app.buttons["como-se-anota-payment"]
        for _ in 0..<8 where !isClear(option, app) { scrollForm(app) }
        XCTAssertTrue(option.isSelected, "No recuerda cómo se anota")
        snap("repite-pago-abierto-otra-vez")
    }

    /// Owner's request: «todos los lunes me cobran 500»: set up once in «··· › Cobros».
    func testDesdeCobrosUnoQueEsperaPasaAAnotarseSolo() {
        let app = launch(demo: true, budget: true, extra: ["-centavo-cobros"])
        openCharges(app)
        snap("cobros-arriba")
        let bar = require(app.navigationBars.containing(.button, identifier: "hoja-listo").firstMatch, "No está la barra de «Cobros»")
        let head = app.descendants(matching: .any).matching(NSPredicate(format: "label ==[c] 'Este mes'")).firstMatch
        require(head, "No está el inicio de «Cobros»")
        let frames = settled("la barra y el inicio de «Cobros»") { [head.frame, bar.frame] }
        let gap = frames[0].minY - frames[1].maxY
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Lo que pagas siempre'")).firstMatch.exists,
                       "Con cobros, la explicación ya no hace falta")
        XCTAssertTrue((0..<32).contains(gap), "Entre la barra y «Cobros» hay \(gap) puntos")
        let row = app.buttons["renglon-Ondas"].firstMatch
        for _ in 0..<8 where !row.isHittable { surface(app).swipeUp(velocity: .slow) }
        require(row, "No está «Ondas»").tap()
        require(app.buttons["editar-suscripcion"], "No abrió el cobro")
        snap("cobro-detalle-espera")
        surface(app).swipeUp()
        XCTAssertTrue(app.buttons["editar-suscripcion"].isHittable, "Al bajar se fue la barra del detalle")
        snap("cobro-detalle-abajo")
        app.buttons["editar-suscripcion"].tap()
        require(app.textFields["suscripcion-nombre"], "No abrió «Editar»")
        choose(app, "alone")
        snap("cobro-editar-solo")
        app.buttons["hoja-guardar"].tap()
        XCTAssertTrue(app.buttons["editar-suscripcion"].waitForNonExistence(timeout: 8), "El detalle de lo que ya no espera se quedó abierto")
        for _ in 0..<8 where !app.staticTexts["como-Ondas"].firstMatch.isHittable { surface(app).swipeUp(velocity: .slow) }
        XCTAssertEqual(require(app.staticTexts["como-Ondas"].firstMatch, "Se perdió el cobro").label, "Se anota solo")
        XCTAssertEqual(app.staticTexts.matching(identifier: "como-Ondas").count, 1, "Quedó dos veces")
        snap("cobros-ya-solo")
        XCTAssertTrue(app.buttons["hoja-listo"].isHittable, "Al bajar se fueron el título y «Listo»")
    }

    /// La hoja del gasto desde arriba, con categoría y con la letra más grande.
    func testCapturasDelGrafico() {
        for (name, extra) in [("normal", [String]()),
                              ("grande", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])] {
            let app = launch(demo: true, budget: true, extra: extra)
            fillExpense(app, amount: "350", merchant: "Gimnasio")
            snap("grafico-\(name)-arriba")
            if name == "normal" {
                let food = app.buttons["categoria-Comida"]
                for _ in 0..<6 where !isClear(food, app) { scrollForm(app) }
                food.tap()
            }
            let toggle = app.switches["se-repite"]
            for _ in 0..<14 where !isClear(toggle, app) { scrollForm(app) }
            snap("grafico-\(name)-apagado")
            turnOn(toggle, "Se repite")
            // Escrito a mano empieza en «Solo».
            choose(app, "payment")
            let line = app.descendants(matching: .any)["proximos-cobros-payment"].firstMatch
            // With the largest type it is a screen above the options, and out of the list until it shows.
            for _ in 0..<10 where !isClear(line, app) { scrollFormBack(app) }
            require(line, "No enseña los próximos cobros (\(name))")
            snap("grafico-\(name)")
            if name == "normal" {
                for each in ["Semana", "Quincena", "Año"] {
                    app.segmentedControls["frecuencia"].buttons[each].tap()
                    usleep(700_000)
                    snap("grafico-\(each)")
                }
            }
            app.terminate()
        }
    }

    /// El permiso del sistema, si sale: la primera vez en ese simulador.
    private func allowNotices() {
        let alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        guard alert.waitForExistence(timeout: 4) else { return }
        snap("aviso-permiso")
        alert.buttons.element(boundBy: alert.buttons.count - 1).tap()
    }

    private func openCharges(_ app: XCUIApplication, english: Bool = false, menuSnapshot: String? = nil) {
        app.buttons[english ? "More" : "Más"].tap()
        let charges = app.buttons[english ? "Charges" : "Cobros"]
        // With the largest text, the native menu can scroll before XCTest even sees «Cobros».
        _ = charges.waitForExistence(timeout: 3)
        let mosaic = app.buttons[english ? "Mosaic" : "Mosaico"].firstMatch
        for _ in 0..<5 {
            if charges.exists && charges.isHittable { break }
            let menu = mosaic.exists && mosaic.isHittable ? mosaic : surface(app)
            menu.swipeUp(velocity: .slow)
        }
        require(charges, "No está «Cobros» en «···»")
        guard charges.isHittable else {
            snap("fallo-menu-cobros")
            XCTFail("No se puede tocar «Cobros» tras desplazar «···»")
            return
        }
        if let menuSnapshot {
            // Open and upright it ran off the left with the largest type (2026-12-25).
            snap(menuSnapshot)
            let window = app.windows.firstMatch.frame
            XCTAssertGreaterThanOrEqual(charges.frame.minX, window.minX, "El menú se sale por la izquierda")
            XCTAssertLessThanOrEqual(charges.frame.maxX, window.maxX, "El menú se sale por la derecha")
        }
        charges.tap()
    }

    /// AV-A: se enciende en el cobro, dice qué día llega y se acuerda al volver.
    func testElAvisoDeUnCobroSeEnciendeYSeRecuerda() {
        let app = launch(demo: true, budget: true, extra: ["-centavo-cobros"])
        openCharges(app)
        let row = app.buttons["renglon-Ondas"].firstMatch
        for _ in 0..<8 where !row.isHittable { surface(app).swipeUp(velocity: .slow) }
        require(row, "No está «Ondas»").tap()
        let toggle = app.switches["avisarme-antes"]
        for _ in 0..<8 where !isClear(toggle, app) { scrollForm(app) }
        XCTAssertEqual(require(toggle, "No ofrece avisar").value as? String, "0", "Uno de cada mes viene encendido")
        snap("aviso-apagado")
        turnOn(toggle, "Avisarme antes")
        allowNotices()
        let hint = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@ AND label ENDSWITH %@", "Próximo aviso:", "un día antes.")).firstMatch
        require(hint, "No dice qué día avisa")
        snap("aviso-encendido")
        app.terminate()
    }

    /// The first letter used to grow the summary over the name. Check both paths into
    /// the field, including the switch from the number pad to the taller keyboard.
    func testGuardarNoTapaElNombreDeUnCobroNuevoAlEscribirlo() {
        let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        for (size, extra) in [("grande", largest), ("normal", [])] {
            for tapping in [false, true] {
                let way = "letra \(size), \(tapping ? "tocando el campo" : "con «Ir al nombre»")"
                let app = launch(extra: extra)
                openCharges(app)
                let add = app.buttons["agregar-cobro"]
                for _ in 0..<8 where !isClear(add, app) { scrollForm(app) }
                require(add, "No se puede agregar un cobro").tap()
                let amount = require(app.textFields["fijo-monto"], "No abrió la hoja del cobro")
                amount.tap()
                amount.typeAmount("960")
                let name = app.textFields["fijo-nombre"]
                if tapping {
                    for _ in 0..<6 where !isClear(name, app) { scrollForm(app) }
                    require(name, "No está el nombre (\(way))").tap()
                } else {
                    reachSaveAction(app.buttons["siguiente-teclado"], in: app, way: way).tap()
                }
                for letters in ["D", "ominio"] {
                    require(name, "No está el nombre (\(way))").typeText(letters)
                    checkNameVisible(name, in: app, large: size == "grande", way: "\(way), «\(letters)»")
                }
                XCTAssertEqual(name.value as? String, "Dominio", "No se escribió completo (\(way))")
                snap("nombre-del-cobro-\(size)-\(tapping ? "toque" : "paso")")
                let save = reachSaveAction(app.buttons["hoja-guardar"], in: app, way: way)
                XCTAssertTrue(save.isEnabled, "«Guardar» está desactivado (\(way))")
                save.tap()
                XCTAssertTrue(save.waitForNonExistence(timeout: 5), "No se pudo guardar el cobro (\(way))")
                app.terminate()
            }
        }
    }

    private func checkNameVisible(_ name: XCUIElement, in app: XCUIApplication, large: Bool, way: String) {
        let keyboard = app.keyboards.firstMatch
        let summary = app.staticTexts["resumen-guardar"]
        let save = app.buttons["hoja-guardar"]
        let frames = settled("el nombre, el teclado y las barras (\(way))") {
            [name.frame, app.navigationBars.firstMatch.frame,
             keyboard.exists ? keyboard.frame : .null,
             summary.exists ? summary.frame : .null, save.exists ? save.frame : .null]
        }
        let field = frames[0], header = frames[1], keys = frames[2]
        XCTAssertFalse(keys.isEmpty, "Se guardó el teclado a media palabra (\(way))")
        XCTAssertFalse(field.isEmpty, "No se ve el nombre (\(way))")
        XCTAssertGreaterThanOrEqual(field.minY, header.maxY - 1, "El encabezado tapa el nombre (\(way))")
        // The last section may be off screen or not even loaded yet.
        let below = frames[2...].filter { !$0.isEmpty }.map(\.minY).min() ?? 0
        XCTAssertLessThanOrEqual(field.maxY, below, "El teclado o «Guardar» tapa el nombre (\(way))")
        let line = frames[3], button = frames[4]
        if !large || (!button.isEmpty && button.minY < keys.minY) {
            XCTAssertFalse(line.isEmpty, "Falta el resumen junto a «Guardar» (\(way))")
            if large {
                XCTAssertEqual(button.height, 44, accuracy: 1, "Creció «Guardar» (\(way))")
                XCTAssertLessThanOrEqual(line.height, 45, "El resumen ocupa más de una línea (\(way))")
                XCTAssertTrue(button.contains(CGPoint(x: button.midX, y: line.midY)), "Se apiló el resumen (\(way))")
            }
        }
    }

    private func reachSaveAction(_ button: XCUIElement, in app: XCUIApplication, way: String) -> XCUIElement {
        let keyboard = app.keyboards.firstMatch
        for _ in 0..<12 {
            if button.exists && button.isHittable { return button }
            guard keyboard.exists else {
                scrollForm(app)
                continue
            }
            // The middle of the window may already be behind the keyboard.
            let top = app.navigationBars.firstMatch.frame.maxY, bottom = keyboard.frame.minY
            let origin = app.coordinate(withNormalizedOffset: .zero)
            let x = app.windows.firstMatch.frame.midX
            let start = origin.withOffset(CGVector(dx: x, dy: bottom - 12))
            start.press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: x, dy: top + 12)))
        }
        XCTAssertTrue(button.exists && button.isHittable, "No se alcanza el botón al deslizar (\(way))")
        return button
    }

    /// AV-A: uno nuevo de cada año ya viene encendido; al hacerlo mensual, no.
    func testUnCobroAnualNuevoYaVieneConAviso() {
        let app = launch()
        openCharges(app)
        require(app.buttons["agregar-cobro"], "No se puede agregar un cobro").tap()
        let amount = require(app.textFields["fijo-monto"], "No abrió la hoja del cobro")
        amount.tap()
        amount.typeAmount("960")
        app.textFields["fijo-nombre"].tap()
        app.textFields["fijo-nombre"].typeText("Dominio")
        snap("aviso-anual-teclado")
        let year = app.segmentedControls["frecuencia"].buttons["Año"]
        // With the keyboard up it is under «Guardar»: the tap saved, or the drag pulled the sheet down (2026-12-25).
        if app.keyboards.firstMatch.exists { scrollForm(app) }
        bringClear(year, app)
        require(year, "No ofrece «Año»").tap()
        let toggle = app.switches["avisarme-antes"]
        for _ in 0..<8 where !isClear(toggle, app) { scrollForm(app) }
        XCTAssertEqual(require(toggle, "No ofrece avisar").value as? String, "1", "Uno de cada año no viene encendido")
        // Its key sits inside the row: what is measured is the row (2026-12-25).
        let row = app.cells.containing(NSPredicate(format: "identifier == 'avisarme-antes'")).firstMatch
        XCTAssertEqual(require(row, "No está el renglón del aviso").frame.height, 52, accuracy: 1, "«Avisarme antes» no mide como los demás")
        snap("aviso-anual-nuevo")
        // Dated today, its morning is this one or next year's: either way the day is said.
        require(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Próximo aviso:")).firstMatch, "No dice qué día avisa")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '..'")).firstMatch.exists, "Una frase con dos puntos seguidos")
        scrollForm(app)
        snap("aviso-anual-nuevo-abajo")
        app.buttons["hoja-guardar"].tap()
        allowNotices()
        require(app.staticTexts["como-Dominio"].firstMatch, "No se guardó")
        XCTAssertFalse(app.buttons["avisos-anuales-si"].exists, "Sugiere el que ya avisa")
        snap("aviso-anual-lista")
    }

    /// AV-A: los de cada año que ya estaban se sugieren una vez.
    func testLosAnualesQueYaEstabanSeSugierenUnaVez() {
        let app = launch(demo: true, budget: true, extra: ["-centavo-cobros", "-centavo-cobros-anual"])
        openCharges(app)
        let yes = app.buttons["avisos-anuales-si"]
        for _ in 0..<8 where !yes.isHittable { surface(app).swipeUp(velocity: .slow) }
        require(yes, "No sugiere avisar de los de cada año")
        snap("aviso-sugerencia")
        yes.tap()
        allowNotices()
        XCTAssertTrue(yes.waitForNonExistence(timeout: 5), "La sugerencia se quedó")
        app.buttons["hoja-listo"].tap()
        openCharges(app)
        require(app.buttons["hoja-listo"], "No volvió a abrir «Cobros»")
        XCTAssertFalse(yes.waitForExistence(timeout: 2), "Volvió a sugerirlo")
        let yearly = app.buttons["renglon-Dominio web"].firstMatch
        for _ in 0..<8 where !yearly.isHittable { surface(app).swipeUp(velocity: .slow) }
        require(yearly, "No está el anual").tap()
        let toggle = app.switches["avisarme-antes"]
        for _ in 0..<8 where !isClear(toggle, app) { scrollForm(app) }
        XCTAssertEqual(require(toggle, "No ofrece avisar").value as? String, "1", "Dijo que sí y no quedó encendido")
        snap("aviso-anual-ficha")
    }

    /// La ficha de uno anual con la letra más grande: sus fechas, con su año, no se parten.
    func testLaFichaAnualConLaLetraMasGrande() {
        let app = launch(demo: true, budget: true, extra: ["-centavo-cobros", "-centavo-cobros-anual", "-centavo-abrir", "fijos",
                                                           "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        let yearly = app.buttons["renglon-Dominio web"].firstMatch
        for _ in 0..<14 where !yearly.isHittable { surface(app).swipeUp(velocity: .slow) }
        require(yearly, "No está el anual").tap()
        let next = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Siguen'")).firstMatch
        for _ in 0..<8 where !next.isHittable { scrollForm(app) }
        let years = require(next, "No dice las que siguen").label.components(separatedBy: "20").count
        XCTAssertGreaterThanOrEqual(years, 3, "Las que siguen no dicen su año: \(next.label)")
        snap("ficha-anual-grande")
    }

    /// Sin permiso, el interruptor no presume: se ve apagado, dice qué falta y «Cobros» también.
    func testSinPermisoElAvisoSeVeApagadoYLoDice() {
        let app = launch(demo: true, budget: true, extra: ["-centavo-cobros", "-centavo-cobros-anual", "-centavo-avisos-apagados"])
        openCharges(app)
        let yes = app.buttons["avisos-anuales-si"], out = app.buttons["avisos-ajustes"]
        for _ in 0..<8 where !yes.isHittable { surface(app).swipeUp(velocity: .slow) }
        require(yes, "No sugiere avisar de los de cada año").tap()
        require(out, "Dijo que sí y nada dice que no puede avisar")
        snap("aviso-sin-permiso-cobros")
        let yearly = app.buttons["renglon-Dominio web"].firstMatch
        for _ in 0..<8 where !yearly.isHittable { surface(app).swipeUp(velocity: .slow) }
        require(yearly, "No está el anual").tap()
        let toggle = app.switches["avisarme-antes"]
        for _ in 0..<8 where !isClear(toggle, app) { scrollForm(app) }
        XCTAssertEqual(require(toggle, "No ofrece avisar").value as? String, "0", "Encendido sin poder avisar")
        XCTAssertTrue(out.exists, "No dice qué falta")
        snap("aviso-sin-permiso-ficha")
        press(toggle)
        XCTAssertTrue(out.waitForNonExistence(timeout: 5), "Tocarlo otra vez no lo olvida")
        press(toggle)
        require(out, "Al tocarlo sin permiso no explica nada")
        XCTAssertEqual(toggle.value as? String, "0")
    }

    /// AV-A: tocar el aviso abre su cobro. El aviso lo manda desde fuera quien corre la prueba
    /// (`simctl push`), con `TEST_RUNNER_CENTAVO_AVISO=1`.
    func testTocarElAvisoAbreSuCobro() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CENTAVO_AVISO"] != nil, "Necesita un aviso mandado desde fuera")
        try waitForNotice(of: "Ondas", timeout: 90)
    }

    /// El aviso de verdad: lo programa la app y lo entrega el iPhone solo, sin que nadie lo mande.
    /// Pide que en el simulador falte poco para las 9 (`TEST_RUNNER_CENTAVO_NUEVE`, con el cobro que
    /// toca al día siguiente: «Trazo Pro» el 25, «Lecturas» el 27).
    func testElAvisoLlegaSoloALasNueve() throws {
        guard let name = ProcessInfo.processInfo.environment["CENTAVO_NUEVE"] else {
            throw XCTSkip("Necesita un simulador que vaya a dar las 9")
        }
        try waitForNotice(of: name, timeout: 45 * 60, reopens: false)
    }

    /// En el iPhone Duo abierto, del título a su texto hay lo mismo en los dos idiomas, con el respaldo
    /// encontrado y con letra grande: el inglés dejaba un hueco (2026-12-26).
    func testEnElDuoAbiertoElTextoQuedaALaMismaDistancia() throws {
        try XCTSkipUnless(Self.isOpen, "Pide el iPhone Duo abierto y acostado")
        var gaps: [String: CGFloat] = [:]
        for (language, title, line) in [("es-MX", "¿Cuánto puedes gastar hoy?", "Cada pago"), ("en-US", "How much can you spend today?", "Every ")] {
            for (state, extra) in [("normal", []), ("encontrado", ["-centavo-iphone-nuevo", "encontrado"]),
                                   ("grande", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"]),
                                   ("accesibilidad", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])] {
                let app = XCUIApplication()
                app.launchArguments = ["-AppleLanguages", "(\(language))", "-AppleLocale", language.replacingOccurrences(of: "-", with: "_"),
                                       "-centavo-empty", "-monthlyBudget", "", "-centavo-onboarding", "-centavo-dibujos-quietos"] + extra
                app.launch()
                let head = require(app.staticTexts[title].firstMatch, "No está el título (\(language), \(state))", timeout: 20)
                let text = require(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", line)).firstMatch,
                                   "No está el texto (\(language), \(state))")
                let frames = settled("el título y el texto de bienvenida") { [head.frame, text.frame] }
                gaps["\(language) \(state)"] = frames[1].minY - frames[0].maxY
                snap("bienvenida-\(language)-\(state)")
                app.terminate()
            }
        }
        let first = try XCTUnwrap(gaps["es-MX normal"])
        for (name, gap) in gaps { XCTAssertEqual(gap, first, accuracy: 1, "El espacio cambia: \(name) · \(gaps)") }
    }

    private func waitForNotice(of name: String, timeout: TimeInterval, reopens: Bool = true) throws {
        let app = launch(demo: true, budget: true, extra: ["-centavo-cobros"])
        openCharges(app)
        let row = app.buttons["renglon-\(name)"].firstMatch
        for _ in 0..<8 where !row.isHittable { surface(app).swipeUp(velocity: .slow) }
        require(row, "No está «\(name)»").tap()
        let toggle = app.switches["avisarme-antes"]
        for _ in 0..<8 where !isClear(toggle, app) { scrollForm(app) }
        turnOn(toggle, "Avisarme antes")
        allowNotices()
        // Nothing on top: a sheet left open stays, and has the same switch. The demo forgets what was
        // turned on when it opens again, and the iPhone would no longer have what to tell.
        let detail = app.navigationBars.buttons["Editar"]
        if reopens {
            app.terminate()
            app.launch()
        } else {
            app.buttons["hoja-cancelar"].firstMatch.tap()
            XCTAssertTrue(detail.waitForNonExistence(timeout: 10), "No cerró la ficha")
            require(app.buttons["hoja-listo"], "No está «Listo»").tap()
        }
        XCTAssertTrue(app.buttons["Anotar gasto"].waitForExistence(timeout: 20), "No volvió a abrir")
        XCTAssertFalse(detail.exists, "Ya estaba en un cobro")
        // Another app in front: the home button does nothing on the iPhone Duo's simulator.
        XCUIApplication(bundleIdentifier: "com.apple.Preferences").launch()
        // Asked right away it may still say it is in front, with the Mac busy.
        let left = XCTNSPredicateExpectation(predicate: NSPredicate { app, _ in
            (app as? XCUIApplication)?.state != .runningForeground
        }, object: app)
        XCTAssertEqual(XCTWaiter().wait(for: [left], timeout: 20), .completed, "La app no salió de la pantalla")
        let phone = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let banner = phone.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "Mañana se cobra \(name)")).firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: timeout), "No llegó el aviso")
        print("AVISO \(Int(Date().timeIntervalSince1970))")
        snap("aviso-llega")
        banner.tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "No abrió la app")
        require(detail, "No abrió la ficha del cobro")
        require(app.switches["avisarme-antes"], "No es la ficha del cobro")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", name)).firstMatch.exists, "Abrió otro cobro")
        snap("aviso-tocado")
    }

    func testCapturasDelAvisoGrandeYEnIngles() {
        for (name, extra) in [("ingles", ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]),
                              ("grande", ["-AppleLanguages", "(es-MX)", "-AppleLocale", "es_MX",
                                          "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])] {
            let app = XCUIApplication()
            app.launchArguments = extra + ["-centavo-sin-animaciones", "-centavo-demo", "-centavo-cobros", "-centavo-cobros-extremos",
                                           "-monthlyBudget", "8000", "-centavo-abrir", "anotar"]
            app.launch()
            let repeats = app.switches["se-repite"]
            for _ in 0..<14 where !isClear(repeats, app) { scrollForm(app) }
            turnOn(repeats, "Se repite")
            let toggle = app.switches["avisarme-antes"]
            for _ in 0..<20 where !isClear(toggle, app) { scrollForm(app) }
            turnOn(toggle, "Avisarme antes")
            allowNotices()
            snap("aviso-\(name)-renglon")
            scrollForm(app)
            snap("aviso-\(name)-hoja")
            app.terminate()
            app.launchArguments = extra + ["-centavo-sin-animaciones", "-centavo-demo", "-centavo-cobros", "-centavo-cobros-extremos",
                                           "-monthlyBudget", "8000"]
            app.launch()
            openCharges(app, english: name == "ingles", menuSnapshot: "menu-\(name)")
            let yes = app.buttons["avisos-anuales-si"]
            for _ in 0..<12 where !yes.isHittable { surface(app).swipeUp(velocity: .slow) }
            require(yes, "No sugiere avisar de los de cada año")
            snap("aviso-\(name)-sugerencia")
            app.terminate()
        }
    }

    func testUnCobroSemanalDesdeCobros() {
        let app = launch()
        openCharges(app)
        require(app.buttons["agregar-cobro"], "No se puede agregar un cobro").tap()
        let amount = require(app.textFields["fijo-monto"], "No abrió la hoja del cobro")
        amount.tap()
        amount.typeAmount("500")
        app.textFields["fijo-nombre"].tap()
        app.textFields["fijo-nombre"].typeText("Limpieza")
        let week = app.segmentedControls["frecuencia"].buttons["Semana"]
        // In short, held drags: a fling on the closed Duo went past it.
        // The keyboard first, as in the yearly one: under «Guardar» the drag pulled the sheet down.
        if app.keyboards.firstMatch.exists { scrollForm(app) }
        bringClear(week, app)
        week.tap()
        XCTAssertTrue(week.isSelected, "No quedó «Semana»")
        choose(app, "alone")
        snap("cobro-nuevo-semanal")
        // «Limpieza · Cada jueves»: por el día de la semana, no por el del mes.
        let summary = app.staticTexts["resumen-guardar"].label
        let days = ["lunes", "martes", "miércoles", "jueves", "viernes", "sábado", "domingo"]
        XCTAssertTrue(days.contains { summary.hasSuffix("Cada \($0)") }, "El resumen no dice que es semanal: \(summary)")
        app.buttons["hoja-guardar"].tap()
        XCTAssertEqual(require(app.staticTexts["como-Limpieza"].firstMatch, "No aparece en la lista").label, "Se anota solo")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "cada semana")).firstMatch.exists,
                      "No dice cada cuándo se repite")
        snap("cobros-lista")
    }

    // MARK: El código del mes

    /// A finger on the month's barcode reads a day, and letting go on it shows only that day,
    /// the same as tapping it in the calendar (owner, 2026-10-29).
    /// A swipe up that starts on the month's code scrolls the screen like anywhere else: the
    /// hold-and-slide over it used to take the touch (2026-11-02).
    func testDeslizarHaciaArribaSobreElCodigoMueveLaPantalla() {
        let app = launch(demo: true, budget: true)
        let code = require(app.descendants(matching: .any)["codigo-del-mes"].firstMatch, "No está el código del mes")
        let before = code.frame.minY
        code.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.01, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)))
        sleep(1)
        XCTAssertLessThan(code.frame.minY, before - 50, "Deslizar hacia arriba sobre el código no movió la pantalla")
    }

    func testElCodigoDelMesMuestraUnDia() {
        let app = launch(demo: true, budget: true)
        // The code heads the carousel's first page, in every view (2026-10-30).
        let code = require(app.descendants(matching: .any)["codigo-del-mes"], "No está el código del mes")
        XCTAssertTrue(app.staticTexts["folio"].exists || app.descendants(matching: .any)["folio"].exists,
                      "No está el folio")
        // A line's worth of air came in between them when the width was read as zero on opening (2026-12-31).
        XCTAssertLessThan(app.buttons["Boleto"].frame.minY - code.frame.maxY, 4, "Sobra espacio entre el boleto y sus pestañas")
        // Day 12, the demo's Cine: the middle of the 12th bar of the month's 31.
        // Measured on the bars: the element spans the content, the bars keep the list's margin. Not on
        // the window: on the closed Duo the content leaves room for the buttons at its side.
        let left = app.buttons["Boleto"].frame.minX
        let wide = code.frame.width - 2 * left
        let height = code.frame.minY + code.frame.height * 0.3
        func day(_ number: CGFloat) -> XCUICoordinate {
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: left + (number - 0.5) * wide / 31, dy: height))
        }
        let start = day(2), point = day(12)
        // Along the code with the finger down, reading days on the way, and let go on the 12th.
        start.press(forDuration: 0.6, thenDragTo: point, withVelocity: 60, thenHoldForDuration: 1.2)
        snap("flujo-codigo-del-mes")
        require(app.buttons["ver-todo-el-mes"], "Soltar en un día no lo filtró")
        require(row(app, containing: "Cine"), "No muestra el gasto de ese día")
        // A quick swipe on the boleto goes to the calendar (owner, 2026-10-30).
        code.swipeLeft()
        require(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Día ")).firstMatch,
                "Deslizar el boleto no llevó al calendario")
        app.buttons["Boleto"].tap()
        sleep(1)
        // A tap anywhere else lets the day go (owner, 2026-10-30).
        app.staticTexts["hoy-puedes-gastar"].tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                             object: app.buttons["ver-todo-el-mes"])
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 3), .completed, "Tocar fuera no quitó el filtro")
        // One tap on a day picks it.
        point.tap()
        require(app.buttons["ver-todo-el-mes"], "Un toque en un día no lo eligió")
        app.staticTexts["hoy-puedes-gastar"].tap()
        // A sideways swipe on the figure also goes to the calendar (owner, 2026-10-30).
        app.staticTexts["hoy-puedes-gastar"].swipeLeft()
        require(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Día ")).firstMatch,
                "Deslizar sobre la cifra no llevó al calendario")
    }

    // MARK: En qué se va

    func testElPresupuestoDiceEnQueSeVa() {
        let app = launch(demo: true, budget: true)
        let shares = require(app.descendants(matching: .any)["en-que-se-va"], "No dice en qué se va")
        XCTAssertTrue(app.staticTexts["Ropa: 42 % de lo gastado"].exists
                      || shares.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'Ropa'")).count > 0,
                      "No aparece la categoría más grande")
    }

    /// With the biggest accessibility text, «En qué se va» used to hide the category names and
    /// cut the amounts («$2,3…»). Each line has to carry its name and its whole amount, and fit.
    func testEnQueSeVaConLetraDeAccesibilidadMuestraNombresYMontosCompletos() {
        let app = launch(demo: true, budget: true, extra: [
            "-whereItGoesStyle", "bar",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ])
        let section = app.descendants(matching: .any)["en-que-se-va"]
        for _ in 0..<6 where !section.isHittable { surface(app).swipeUp() }
        require(section, "No aparece «En qué se va»")
        let lines = section.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'parte-'"))
        XCTAssertGreaterThanOrEqual(lines.count, 2, "«En qué se va» no tiene renglones de categoría")
        let window = app.windows.firstMatch.frame
        let whole = try! NSRegularExpression(pattern: #"^(.+): \$[\d,]+\.\d{2}, \d+\s?% de lo gastado$"#)
        for index in 0..<lines.count {
            let line = lines.element(boundBy: index)
            let name = String(line.identifier.dropFirst("parte-".count))
            let label = line.label
            let match = whole.firstMatch(in: label, range: NSRange(label.startIndex..., in: label))
            XCTAssertNotNil(match, "Renglón sin monto completo: «\(label)»")
            XCTAssertTrue(label.hasPrefix(name), "Renglón sin el nombre «\(name)»: «\(label)»")
            XCTAssertFalse(label.contains("…"), "Renglón cortado: «\(label)»")
            if line.isHittable {
                XCTAssertLessThanOrEqual(line.frame.maxX, window.maxX + 0.5, "«\(name)» se sale de la pantalla")
                XCTAssertGreaterThanOrEqual(line.frame.minX, window.minX - 0.5, "«\(name)» se sale de la pantalla")
            }
        }
        snap("flujo-en-que-se-va-letra-de-accesibilidad")
    }

    /// «Mosaico» with the largest text: blocks sized by their share had no room for a name or an
    /// amount. In accessibility sizes each category is a full-width block as tall as its text;
    /// each has to fit across the screen, be tappable (it filters the list) and say everything.
    func testMosaicoConLetraDeAccesibilidadMuestraCadaCategoriaCompleta() {
        let app = launch(demo: true, budget: true, extra: [
            "-whereItGoesStyle", "mosaic",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ])
        let section = app.descendants(matching: .any)["en-que-se-va"]
        for _ in 0..<6 where !section.isHittable { surface(app).swipeUp() }
        require(section, "No aparece «En qué se va»")
        let tiles = section.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'parte-'"))
        XCTAssertGreaterThanOrEqual(tiles.count, 2, "El mosaico no tiene bloques de categoría")
        let window = app.windows.firstMatch.frame
        for index in 0..<tiles.count {
            let tile = tiles.element(boundBy: index)
            let name = String(tile.identifier.dropFirst("parte-".count))
            XCTAssertTrue(tile.label.hasPrefix(name), "Bloque sin el nombre «\(name)»: «\(tile.label)»")
            XCTAssertTrue(tile.label.contains("$"), "Bloque sin monto: «\(tile.label)»")
            XCTAssertLessThanOrEqual(tile.frame.maxX, window.maxX + 0.5, "«\(name)» se sale de la pantalla")
            XCTAssertGreaterThanOrEqual(tile.frame.minX, window.minX - 0.5, "«\(name)» se sale de la pantalla")
            XCTAssertTrue(meetsTapMinimum(tile.frame.height), "«\(name)» es muy chico para tocarlo")
        }
        snap("flujo-mosaico-letra-de-accesibilidad")
    }

    /// With the largest text the day's divider in the list («HOY · 23 OCT  ——  $1,234») was cut
    /// to «HO…». In accessibility sizes the day gets its own lines and the total goes under it:
    /// every divider has to fit across the screen and carry the whole day and month.
    /// With accessibility type the date and the folio at the top stack, each whole on its own
    /// line (side by side they were cut to «VIE 2… N.º 0…»).
    func testLaFechaYElFolioConLetraDeAccesibilidadSeApilan() {
        let app = launch(demo: true, budget: true, extra: [
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ])
        let date = require(app.staticTexts["fecha-ticket"], "No está la fecha del ticket")
        let folio = require(app.staticTexts["folio"], "No está el folio")
        let window = app.windows.firstMatch.frame
        XCTAssertGreaterThanOrEqual(folio.frame.minY, date.frame.maxY - 1, "El folio no bajó de renglón")
        for element in [date, folio] {
            XCTAssertLessThanOrEqual(element.frame.maxX, window.maxX + 0.5, "«\(element.label)» se sale de la pantalla")
        }
        snap("flujo-fecha-y-folio-letra-de-accesibilidad")
    }

    func testElDivisorDelDiaConLetraDeAccesibilidadCabeCompleto() {
        let app = launch(demo: true, budget: true, extra: [
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ])
        let divider = app.descendants(matching: .any)["divisor-dia"].firstMatch
        for _ in 0..<12 where !divider.isHittable { surface(app).swipeUp() }
        require(divider, "No aparece el divisor del día con letra grande")
        let window = app.windows.firstMatch.frame
        let dividers = app.descendants(matching: .any).matching(identifier: "divisor-dia")
        let day = try! NSRegularExpression(pattern: #"\d{1,2} (de )?[a-záéíóú]{3}"#, options: .caseInsensitive)
        for index in 0..<dividers.count {
            let element = dividers.element(boundBy: index)
            guard element.isHittable else { continue }
            let label = element.label
            XCTAssertNotNil(day.firstMatch(in: label, range: NSRange(label.startIndex..., in: label)),
                            "Divisor sin día y mes: «\(label)»")
            XCTAssertLessThanOrEqual(element.frame.maxX, window.maxX + 0.5, "«\(label)» se sale de la pantalla")
            XCTAssertGreaterThanOrEqual(element.frame.minX, window.minX - 0.5, "«\(label)» se sale de la pantalla")
        }
        snap("flujo-divisor-del-dia-letra-de-accesibilidad")
    }

    // MARK: Salud de la captura

    /// Con Wallet funcionando, «Hoy» no gasta un renglón en decirlo (H8, 2026-12-22).
    func testConWalletFuncionandoHoyNoLoDice() {
        let app = launch(demo: true)
        require(app.staticTexts["total-mes"], "No abrió", timeout: 20)
        XCTAssertFalse(app.buttons["salud-captura"].exists, "«Hoy» sigue diciendo cómo va Wallet")
    }

    /// «En qué se va» abre con las tres categorías más grandes, cada una con su porcentaje, y «2
    /// más» trae el resto (H2 y H10, 2026-12-22).
    func testEnQueSeVaMuestraTresYElResto() {
        let app = launch(demo: true, budget: true, extra: ["-whereItGoesStyle", "bar"])
        let more = require(app.buttons["en-que-se-va-mas"], "No ofrece ver las demás")
        let parts = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'parte-'"))
        XCTAssertEqual(parts.count, 3, "No muestra tres categorías")
        XCTAssertTrue(parts.firstMatch.label.contains("%"), "No dice el porcentaje: \(parts.firstMatch.label)")
        revealOnHome(more, in: app).tap()
        XCTAssertTrue(parts.element(boundBy: 3).waitForExistence(timeout: 3), "No abrió las demás")
    }

    /// The budget sheet explains both rules with a drawing and switches it with the choice
    /// (2026-10-29). «Para cerrar el mes» is gone: the owner found it too much.
    func testElPlanDelMesYLaHojaDelPresupuesto() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(es-MX)", "-AppleLocale", "es_MX",
                               "-centavo-demo", "-monthlyBudget", "2000"]
        app.launch()
        require(app.buttons["Más"], "La pantalla principal no abrió", timeout: 20)
        XCTAssertFalse(app.buttons["para-cerrar-el-mes"].exists, "Sigue «Para cerrar el mes»")
        app.buttons["Más"].tap()
        budgetMenuItem(app).tap()
        require(app.textFields["presupuesto-monto"], "No abrió la hoja del presupuesto")
        sleep(3)
        snap("presupuesto-acumula")
        require(app.buttons["Se reparte"], "No ofrece repartir").tap()
        let example = require(app.descendants(matching: .any)["modo-ejemplo"], "No está el dibujo")
        // The day before the last one there is only tomorrow left to share it with.
        XCTAssertTrue(["cada uno de los", "mañana sube"].contains { example.label.contains($0) }, "No explica repartir: \(example.label)")
        sleep(3)
        snap("presupuesto-reparte")
    }

    /// Tapping the bar unfolds the sum in place and tapping again folds it (2026-10-29).
    func testLaCuentaSeAbreYSeCierraAlTocarLaBarra() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(es-MX)", "-AppleLocale", "es_MX",
                               "-centavo-demo", "-monthlyBudget", "2000", "-planCerradoMes", "2026-10"]
        app.launch()
        // «ver cuenta ⌄», beside the tabs, opens the sum (2026-12-22).
        let bar = require(app.buttons["ver-cuenta"], "No ofrece ver la cuenta", timeout: 20)
        sleep(2)
        bar.tap()
        require(app.descendants(matching: .any)["la-cuenta"], "La barra no abrió la cuenta")
        sleep(2)
        snap("cuenta-abierta")
        bar.tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                             object: app.descendants(matching: .any)["la-cuenta"])
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 3), .completed, "La cuenta no se cerró")
        sleep(1)
    }

    func testSinPagosDeWalletInvitaAConfigurarYAbreLaGuia() {
        let app = launch(budget: true, extra: ["-centavo-demo-large"])
        let health = require(app.buttons["salud-captura"], "No dice cómo va la captura")
        XCTAssertTrue(health.label.localizedCaseInsensitiveContains("no llegan pagos"), "Dice: \(health.label)")
        // Past the budget the plan sits above it: bring the line out from under the bottom bar,
        // without sending it under the top one, where a tap lands on the bar (CI, 29c487d).
        revealOnHome(health, in: app).tap()
        stepByStep(app)
        require(app.buttons["guia-siguiente"], "No abrió la guía")
    }

    /// iOS 27 opens on adding the ready-made automation; the step-by-step guide is behind
    /// «Prefiero hacerlo paso a paso».
    private func stepByStep(_ app: XCUIApplication) {
        let way = app.buttons["atajo-paso-a-paso"]
        if way.waitForExistence(timeout: 5) { way.tap() }
    }

    func testElAtajoArmadoSeAgregaConUnBoton() throws {
        let app = launch(demo: true)
        app.buttons["Más"].tap()
        app.buttons["Conectar Wallet"].firstMatch.tap()
        let add = app.buttons["atajo-agregar"]
        try XCTSkipUnless(add.waitForExistence(timeout: 5), "Solo en iOS 27: antes no hay atajo armado")
        require(app.descendants(matching: .any)["guia-comprobacion"], "No dice si ya llegó un pago")
        snap("flujo-atajo-armado")
        XCTAssertTrue(add.isHittable)
        require(app.buttons["atajo-paso-a-paso"], "Falta la guía manual").tap()
        require(app.buttons["guia-anterior"], "No se puede volver al atajo preparado").tap()
        require(add, "No regresó al atajo preparado").tap()
        // The share sheet offers Atajos, which imports the file.
        let shortcuts = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label IN %@", ["Atajos", "Shortcuts"])).firstMatch
        require(shortcuts, "La hoja no ofrece Atajos")
    }

    func testUnArchivoAusenteOfreceLaGuiaManual() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(es-MX)", "-AppleLocale", "es_MX", "-centavo-empty", "-monthlyBudget", "",
                               "-centavo-atajo", "-centavo-atajo-sin-archivo", "-centavo-sin-animaciones"]
        app.launch()
        require(app.buttons["guia-siguiente"], "Sin archivo debe abrir la guía de ocho pasos", timeout: 20)
        XCTAssertFalse(app.buttons["atajo-agregar"].exists)
        XCTAssertFalse(app.buttons["guia-anterior"].isEnabled)
    }

    // MARK: Guía del atajo

    /// Opens the guide from the menu, or from the empty screen on a first launch.
    private func walkGuideToTheEnd(_ app: XCUIApplication, fromMenu: Bool = true) -> XCUIElement {
        if fromMenu {
            app.buttons["Más"].tap()
            app.buttons["Conectar Wallet"].firstMatch.tap()
        } else {
            require(app.buttons["vacio-wallet"], "La pantalla vacía no ofrece conectar Wallet").tap()
        }
        stepByStep(app)
        let next = require(app.buttons["guia-siguiente"], "No abrió la guía paso a paso")
        // Walk until the last step on either version.
        for _ in 0..<10 where next.isEnabled { next.tap() }
        XCTAssertFalse(next.isEnabled, "La guía no tiene fin")
        return require(app.descendants(matching: .any)["guia-comprobacion"], "El último paso no comprueba la captura")
    }

    func testLaGuiaEsperaElPrimerPago() {
        let check = walkGuideToTheEnd(launch(), fromMenu: false)
        XCTAssertTrue(check.label.contains("Esperando"), "Dice: \(check.label)")
        snap("flujo-guia-esperando")
    }

    /// «Llegó tu pago» only once a payment arrives after the guide was opened (2026-11-11):
    /// `-centavo-guia-llega-pago` delivers one a moment after the check is on screen.
    func testLaGuiaConfirmaQueLaCapturaFunciona() {
        let check = walkGuideToTheEnd(launch(demo: true, extra: ["-centavo-guia-llega-pago"]))
        let works = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "Llegó tu pago"),
                                              object: check)
        XCTAssertEqual(XCTWaiter().wait(for: [works], timeout: 10), .completed, "Dice: \(check.label)")
        XCTAssertTrue(check.label.contains("Abarrotes"), "Dice: \(check.label)")
        snap("flujo-guia-funciona")
    }

    /// The demo has Wallet payments from before the guide was opened: they are said, and they
    /// are not taken as proof that the automation works (it said «Ya funciona» in false).
    func testLaGuiaNoDaPorBuenoUnPagoDeAntes() {
        let check = walkGuideToTheEnd(launch(demo: true))
        XCTAssertFalse(check.label.contains("Llegó tu pago"), "Dice: \(check.label)")
        XCTAssertTrue(check.label.contains("Esperando un pago nuevo"), "Dice: \(check.label)")
        XCTAssertTrue(check.label.contains("Último pago"), "Dice: \(check.label)")
        // «con Apple Pay» in iOS 27, «acercando el iPhone» in iOS 26 (`CaptureCopy.proveIt`).
        XCTAssertTrue(check.label.contains("Paga algo"), "Dice: \(check.label)")
        XCTAssertTrue(check.label.contains("para comprobar"), "Dice: \(check.label)")
        snap("flujo-guia-pago-de-antes")
    }

    /// Step 1 says what the floating window is before «Abrir Atajos» opens it (2026-12-27).
    /// `-centavo-guia-flota` stands in for Picture in Picture, which the simulator lacks.
    func testLaGuiaExplicaLaVentanitaAntesDeAbrirAtajos() {
        let languages = [("es-MX", "es_MX", "Atajos", "No usa el micrófono."),
                         ("en", "en_US", "Shortcuts", "It doesn’t use the mic.")]
        for (language, locale, name, promise) in languages {
            let app = guideOnStepOne(language, locale, ["-centavo-guia-flota"])
            let open = require(app.buttons["guia-abrir-atajos"], "No abrió la guía", timeout: 20)
            let note = require(app.descendants(matching: .any)["guia-ventanita"], "No explica la ventanita (\(language))")
            XCTAssertTrue(note.label.contains(name) && note.label.contains(promise), "Dice: \(note.label)")
            // Whole and in sight without scrolling, above the picture (so above the lead under it)
            // and above the button.
            let lead = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@", "Si ya ", "If your ")).firstMatch
            XCTAssertGreaterThanOrEqual(note.frame.minY, app.navigationBars.firstMatch.frame.maxY, "Arriba se corta")
            XCTAssertLessThanOrEqual(note.frame.maxY, open.frame.minY, "El botón la tapa")
            XCTAssertLessThanOrEqual(note.frame.maxY, require(lead, "No está el texto del paso").frame.minY,
                                     "No va antes del dibujo")
            snap("guia-ventanita-\(language)")
            // The argument only adds the sentence: the button still opens Atajos.
            open.tap()
            let shortcuts = XCUIApplication(bundleIdentifier: "com.apple.shortcuts")
            XCTAssertTrue(shortcuts.wait(for: .runningForeground, timeout: 15), "No abrió Atajos")
            shortcuts.terminate()
            app.terminate()
        }
    }

    /// Not where it can't float (the simulator), nor once it failed on this iPhone.
    func testLaGuiaNoPrometeUnaVentanitaQueNoSale() {
        for extra in [[], ["-centavo-guia-flota", "-respaldo.esteIPhone.guiaNoFlota", "YES"]] {
            let app = guideOnStepOne("es-MX", "es_MX", extra)
            require(app.buttons["guia-abrir-atajos"], "No abrió la guía", timeout: 20)
            XCTAssertFalse(app.descendants(matching: .any)["guia-ventanita"].exists, "Promete la ventanita: \(extra)")
            app.terminate()
        }
    }

    private func guideOnStepOne(_ language: String, _ locale: String, _ extra: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(\(language))", "-AppleLocale", locale, "-centavo-sin-animaciones",
                               "-centavo-empty", "-monthlyBudget", "", "-centavo-guia-paso", "0"] + extra
        app.launch()
        return app
    }

    // MARK: Pagos pendientes

    /// Brings the notice of pending payments out from under the bars.
    private func pendingNotice(_ app: XCUIApplication) -> XCUIElement {
        let notice = require(app.descendants(matching: .any)["pagos-pendientes"], "«Hoy» no dice que hay pagos sin anotar")
        // Short drags both ways: a full swipe could carry it past the middle and under the top
        // bar, where the tap lands on the bar (failed in CI on 2026-11-19: notice at y 48–126).
        let window = app.windows.firstMatch
        let middle = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        for _ in 0..<6 {
            let frame = notice.frame, height = window.frame.height
            let dy: CGFloat
            if frame.minY < height * 0.25 { dy = 220 } else if frame.maxY > height * 0.8 { dy = -220 } else { break }
            middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: dy)))
        }
        return notice
    }

    /// Two payments the capture couldn't write down (`-centavo-pendientes`): «Hoy» counts
    /// them, opens the list, and each one goes only when the person discards it.
    func testLosPagosPendientesSeVenYSeDescartanUnoPorUno() {
        let app = launch(demo: true, extra: ["-centavo-pendientes"])
        let notice = pendingNotice(app)
        XCTAssertTrue(notice.label.contains("2 pagos sin anotar"), "Dice: \(notice.label)")
        notice.tap()
        let discardAll = require(app.buttons["pendientes-descartar-todos"], "No ofrece descartar todos")
        XCTAssertGreaterThanOrEqual(discardAll.frame.height, 44)
        require(app.buttons["pendientes-revisar-atajo"], "No ofrece revisar el atajo")
        XCTAssertEqual(app.buttons.matching(identifier: "pendiente-anotar").count, 2, "No ofrece anotar cada pago")
        snap("flujo-pagos-pendientes")
        app.buttons.matching(identifier: "pendiente-descartar").firstMatch.tap()
        // «Conservar» changes nothing.
        require(app.buttons["Conservar"], "No preguntó antes de descartar").tap()
        XCTAssertEqual(app.buttons.matching(identifier: "pendiente-descartar").count, 2, "«Conservar» descartó el pago")
        app.buttons.matching(identifier: "pendiente-descartar").firstMatch.tap()
        require(app.buttons["Descartar"], "No preguntó antes de descartar").tap()
        let one = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "1 pago"),
                                            object: app.descendants(matching: .any)["pagos-pendientes"])
        XCTAssertEqual(XCTWaiter().wait(for: [one], timeout: 10), .completed, "Sigue diciendo dos pagos")
        app.buttons.matching(identifier: "pendiente-descartar").firstMatch.tap()
        require(app.buttons["Descartar"], "No preguntó antes de descartar").tap()
        XCTAssertTrue(waitForDisappearance(app.descendants(matching: .any)["pagos-pendientes"]),
                      "El aviso sigue sin pagos pendientes")
    }

    /// The first payment may be the one that didn't read: the empty screen says so too, above
    /// «Tu mes empieza aquí». «Anotar» opens the sheet already filled with what was read, and
    /// the payment goes only once that sheet saves; with «Cancelar» it is still pending.
    func testLaPantallaVaciaMuestraLosPagosPendientesYAnotarLosResuelve() {
        let app = launch(extra: ["-centavo-pendientes"])
        let notice = require(app.descendants(matching: .any)["pagos-pendientes"], "La pantalla vacía no dice que hay pagos sin anotar")
        let first = require(app.buttons["vacio-anotar"], "No está la pantalla vacía")
        XCTAssertLessThan(notice.frame.minY, first.frame.minY, "El aviso no va arriba del ticket vacío")
        snap("flujo-vacio-pagos-pendientes")
        notice.tap()
        // The newest one first: «$319.00 en Zapatería», which read and couldn't be saved.
        let log = app.buttons.matching(identifier: "pendiente-anotar").firstMatch
        require(log, "No ofrece anotar el pago").tap()
        let amount = require(app.textFields["monto"], "«Anotar» no abrió la hoja de gasto")
        XCTAssertEqual(amount.value as? String, "319.00", "La hoja no trae el monto del pago")
        XCTAssertEqual(app.textFields["comercio"].value as? String, "Zapatería", "La hoja no trae el comercio del pago")
        snap("flujo-pago-pendiente-hoja-llena")
        // Nothing touched: «Cancelar» closes without asking, and the payment is still pending.
        app.buttons["hoja-cancelar"].tap()
        XCTAssertTrue(waitForDisappearance(amount), "«Cancelar» preguntó por cambios que nadie hizo")
        XCTAssertTrue(pendingNotice(app).label.contains("2 pagos"), "«Cancelar» quitó el pago pendiente")
        app.buttons.matching(identifier: "pendiente-anotar").firstMatch.tap()
        require(app.textFields["monto"], "«Anotar» no abrió la hoja de gasto")
        app.buttons["hoja-guardar"].tap()
        let one = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "1 pago no se pudo leer"),
                                            object: app.descendants(matching: .any)["pagos-pendientes"])
        XCTAssertEqual(XCTWaiter().wait(for: [one], timeout: 10), .completed, "El pago anotado sigue pendiente")
        XCTAssertTrue(row(app, containing: "Zapatería").waitForExistence(timeout: 10), "El pago anotado no está en la lista")
        // The one left arrived with only a name: the sheet opens with it as the shop, no amount.
        app.buttons.matching(identifier: "pendiente-anotar").firstMatch.tap()
        let empty = require(app.textFields["monto"], "«Anotar» no abrió la hoja de gasto")
        XCTAssertEqual(app.textFields["comercio"].value as? String, "Cafetería", "La hoja no trae el nombre del aviso")
        XCTAssertNotEqual(empty.value as? String, "319.00", "El monto del pago anterior se quedó en la hoja")
    }

    // MARK: Meses

    func testNavegarAMesesAnterioresMuestraSusDatos() {
        let app = launch(demo: true, budget: true)
        XCTAssertFalse(app.buttons["Mes siguiente"].isEnabled, "No debería poder ir al futuro")
        require(row(app, containing: "Cine"), "El mes actual no muestra sus pagos")

        app.buttons["Mes anterior"].tap()
        // Last month in the demo data: 880 + 2,400 + 150 + 399.
        expectTotal(app, "$3,829.00", "El total del mes anterior no es el esperado")
        require(row(app, containing: "Renta"), "El mes anterior no muestra sus pagos")
        XCTAssertFalse(hasRow(app, containing: "Cine"),
                       "Los pagos de este mes aparecen en el mes anterior")
        // The earliest month: nothing behind it, so a tap opens the list of months instead.
        let back = app.buttons["Mes anterior"]
        XCTAssertTrue(back.isEnabled, "En el mes más viejo «‹» debe abrir la lista de meses")
        back.tap()
        let months = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "de 20"))
        XCTAssertTrue(months.firstMatch.waitForExistence(timeout: 4), "«‹» en el mes más viejo no abrió la lista de meses")
        XCTAssertEqual(months.count, 2, "La lista debe tener este mes y el anterior")
        // The oldest is listed last and is the one on screen: choosing it closes the list.
        months.element(boundBy: months.count - 1).tap()
        expectTotal(app, "$3,829.00", "Elegir el mes en pantalla no debe cambiar de mes")
        // The budget is what the screen opens on.
        let ticket = require(app.otherElements["presupuesto-ticket"], "No hay ticket del mes anterior")
        XCTAssertTrue(ticket.label.contains("Te quedaron"), "Dice: \(ticket.label)")
        XCTAssertFalse(ticket.label.contains("A hoy"), "Un mes cerrado no tiene «hoy»")
        snap("flujo-mes-anterior-presupuesto")

        app.buttons["Calendario"].tap()
        snap("flujo-mes-anterior-calendario")

        app.buttons["Mes siguiente"].tap()
        require(row(app, containing: "Cine"), "No regresó al mes actual")
    }

    func testAnotarMientrasSeVeUnMesAnteriorLoPoneEnESeMes() {
        let app = launch(demo: true)
        app.buttons["Mes anterior"].tap()
        expectTotal(app, "$3,829.00")

        fillExpense(app, amount: "100", merchant: "Retroactivo")
        app.buttons["hoja-guardar"].tap()
        expectTotal(app, "$3,929.00", "El gasto no cayó en el mes que se estaba viendo")
        require(row(app, containing: "Retroactivo"), "No aparece en el mes anterior")

        app.buttons["Mes siguiente"].tap()
        require(row(app, containing: "Cine"), "No regresó al mes actual")
        XCTAssertFalse(hasRow(app, containing: "Retroactivo"),
                       "El gasto del mes pasado aparece en este mes")
    }

    /// Closing a new expense gives the screen back where it was: the sheet's keyboard shrank the
    /// list behind it, which jumped to its first expense (2026-12-23).
    func testCerrarNuevoGastoDejaHoyDondeEstaba() {
        let app = launch(demo: true, budget: true)
        let figure = require(app.staticTexts["hoy-puedes-gastar"], "No está la cifra")
        let place = settled("la cifra de Hoy") { figure.frame }.minY
        app.buttons["Anotar gasto"].tap()
        let amount = require(app.textFields["monto"], "No abrió la hoja de gasto")
        require(app.keyboards.firstMatch, "El teclado no salió solo")
        app.buttons["hoja-cancelar"].tap()
        XCTAssertTrue(waitForDisappearance(amount), "La hoja no se cerró")
        XCTAssertEqual(settled("Hoy al cerrar la hoja") { figure.frame }.minY, place, accuracy: 1, "Al cerrar la hoja, Hoy se movió")
    }

    // MARK: Volumen

    func testConCincoMilGastosLaPantallaAbreYRespondeDeprisa() {
        let started = Date()
        let app = launch(budget: true, extra: ["-centavo-demo-large"])
        let opened = Date().timeIntervalSince(started)

        // Scroll the ledger a long way, then come back and use the app.
        let scrolled = Date()
        for _ in 0..<6 { surface(app).swipeUp(velocity: .fast) }
        let scrolling = Date().timeIntervalSince(scrolled)

        let editorStarted = Date()
        app.buttons["Anotar gasto"].tap()
        require(app.textFields["monto"], "No abrió la hoja de gasto con 5,000 gastos")
        let editorOpened = Date().timeIntervalSince(editorStarted)

        let report = XCTAttachment(string: String(format:
            "Abrir con 5,000 gastos: %.1f s\nDesplazar 6 veces: %.1f s\nAbrir la hoja de gasto: %.1f s",
            opened, scrolling, editorOpened))
        report.name = "tiempos-5000-gastos"
        report.lifetime = .keepAlways
        add(report)
        snap("flujo-5000-gastos")

        XCTAssertLessThan(opened, 25, "Abrir con 5,000 gastos tardó \(opened) s")
        XCTAssertLessThan(editorOpened, 10, "Abrir la hoja con 5,000 gastos tardó \(editorOpened) s")
    }

    // MARK: Base de datos

    /// The error screen with the store shut: `extra` picks how it fails (see `Store.open`).
    private func launchBroken(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(es-MX)", "-AppleLocale", "es_MX",
                               "-centavo-broken-store"] + extra
        app.launch()
        return app
    }

    func testSiLaBaseNoAbreSeExplicaEnVezDeCerrarse() {
        let app = launchBroken()
        require(app.staticTexts["Spendiem no pudo abrir tus gastos"],
                "No mostró la pantalla de error de la base")
        XCTAssertFalse(app.buttons["Anotar gasto"].exists)
        // Sin saber la causa no se promete que no se perdió nada, ni se culpa al espacio.
        let cause = require(app.staticTexts["error-base-causa"], "No explica qué pasó")
        XCTAssertTrue(cause.label.contains("deberían seguir en este iPhone"), cause.label)
        XCTAssertFalse(cause.label.contains("no se borró nada"), cause.label)
        XCTAssertFalse(cause.label.contains("espacio"), cause.label)
        // Dos salidas: reintentar sin cerrar la app y sacar una copia de los datos.
        let retry = require(app.buttons["error-base-reintentar"], "No hay «Intentar otra vez»")
        require(app.buttons["error-base-copia"], "No hay «Guardar una copia de mis datos»")
        XCTAssertFalse(app.buttons["Restaurar respaldo"].exists, "Sin almacén no hay dónde restaurar")
        snap("flujo-error-base")
        // La base sigue rota: lo dice y la pantalla se queda, sin cerrarse.
        retry.tap()
        require(app.staticTexts["error-base-sigue"], "No dijo que todavía no abre")
        XCTAssertTrue(app.staticTexts["Spendiem no pudo abrir tus gastos"].exists)
        snap("flujo-error-base-sigue")
    }

    func testSiLaBaseAbreAlReintentarSeEntraSinCerrarLaApp() {
        let app = launchBroken(["-centavo-broken-store-una-vez", "-centavo-demo", "-monthlyBudget", "8000"])
        require(app.staticTexts["Spendiem no pudo abrir tus gastos"],
                "No mostró la pantalla de error de la base")
        require(app.buttons["error-base-reintentar"], "No hay «Intentar otra vez»").tap()
        require(app.buttons["Anotar gasto"], "«Intentar otra vez» no abrió la app", timeout: 20)
        XCTAssertFalse(app.staticTexts["Spendiem no pudo abrir tus gastos"].exists)
    }

    func testSiElIPhoneNoTieneEspacioLaPantallaDeErrorLoDice() {
        let app = launchBroken(["-centavo-broken-store-sin-espacio"])
        let cause = require(app.staticTexts["error-base-causa"], "No explica qué pasó")
        XCTAssertTrue(cause.label.hasPrefix("El iPhone casi no tiene espacio libre"), cause.label)
        XCTAssertTrue(cause.label.contains("Almacenamiento del iPhone"), cause.label)
        snap("flujo-error-base-sin-espacio")
    }

    func testLaPantallaDeErrorConLetraDeAccesibilidadSeDesplazaHastaLaCopia() {
        let app = launchBroken(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        require(app.staticTexts["Spendiem no pudo abrir tus gastos"],
                "No mostró la pantalla de error de la base")
        let copy = app.buttons["error-base-copia"]
        for _ in 0..<12 where !copy.isHittable { surface(app).swipeUp() }
        XCTAssertTrue(copy.isHittable, "Con letra grande no se llega a «Guardar una copia de mis datos»")
        let window = app.windows.firstMatch.frame
        for element in [copy, app.buttons["error-base-reintentar"]] {
            XCTAssertLessThanOrEqual(element.frame.maxX, window.maxX + 0.5, "«\(element.label)» se sale de la pantalla")
        }
        snap("flujo-error-base-letra-grande")
    }

    // MARK: Utilidades

    /// Scrolls a sheet up by dragging its form, above the keyboard. `swipeUp()` starts at the
    /// middle of the screen, which on smaller iPhones is already the keyboard: nothing moved.
    /// Whether `element` can really be tapped in a sheet: on screen and above the «Guardar»
    /// bar. On an iPhone Pro Max the last rows rest under the bar, where XCUITest calls them
    /// hittable but a tap lands on the bar.
    private func isClear(_ element: XCUIElement, _ app: XCUIApplication) -> Bool {
        guard element.exists, element.isHittable else { return false }
        // Under the top bar it still calls itself hittable, and the tap lands on the bar.
        let frame = element.frame
        let bar = app.staticTexts["resumen-guardar"]
        // The bar can leave between asking if it is there and measuring it (after «Borrar»).
        let barFrame = bar.exists ? (try? bar.snapshot().frame) : nil
        if barFrame == nil {
            let plus = addExpenseButton(in: app)
            if plus.exists, plus.isHittable { return homeLayout(of: element, in: app).fits }
        }
        let top = app.navigationBars.firstMatch
        if top.exists, frame.midY <= top.frame.maxY { return false }
        return barFrame.map { frame.midY < $0.minY - 12 } ?? true
    }

    private func scrollForm(_ app: XCUIApplication) {
        // Over «Guardar»: with the largest type and the keyboard, its bar begins above the middle.
        let bar = app.staticTexts["resumen-guardar"], height = app.windows.firstMatch.frame.height
        let barTop = bar.exists ? (try? bar.snapshot().frame)?.minY : nil
        let low = barTop.map { height > 0 ? min(0.42, ($0 - 24) / height) : 0.42 } ?? 0.42
        let start = surface(app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: low))
        start.press(forDuration: 0.05, thenDragTo: surface(app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)))
    }

    /// The other way: the sheet's form back toward its top, slowly and held at the end so it
    /// does not coast, and from below the top bar so it does not pull the sheet down.
    private func scrollFormBack(_ app: XCUIApplication) {
        let start = surface(app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
        start.press(forDuration: 0.05, thenDragTo: surface(app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)),
                    withVelocity: .slow, thenHoldForDuration: 0.3)
    }

    /// Scrolls a screen in short, held drags until `element` sits between the top bar and the
    /// bottom one. `swipeUp()` flings: a row near the bottom ended under the top bar.
    private func bringClear(_ element: XCUIElement, _ app: XCUIApplication) {
        let window = app.windows.firstMatch.frame
        let nav = app.navigationBars.firstMatch
        let top = nav.exists ? nav.frame.maxY : window.minY + 120
        let bottom = window.maxY - 120
        for _ in 0..<8 {
            guard element.exists else { return }
            let frame = element.frame
            if element.isHittable, frame.minY >= top, frame.maxY <= bottom { return }
            let up = frame.maxY > bottom
            let from = surface(app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.6 : 0.4))
            from.press(forDuration: 0.05,
                       thenDragTo: surface(app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.42 : 0.58)),
                       withVelocity: .slow, thenHoldForDuration: 0.3)
        }
    }

    /// Puts the keyboard away and leaves the category between the top bar and «Guardar», as a
    /// person does before tapping it. XCUITest taps where the tile is even when the keypad or a
    /// bar is over it: the tap landed on the bar and the test blamed the app (2026-12-22).
    private func showCategory(_ tile: XCUIElement, _ app: XCUIApplication) {
        if app.keyboards.firstMatch.exists { scrollForm(app) }
        bringClear(tile, app)
        XCTAssertTrue(isClear(tile, app), "No se llega a la categoría para tocarla")
    }

    private func expectTotal(_ app: XCUIApplication, _ expected: String,
                             _ message: String = "El total del mes no es el esperado") {
        let total = require(app.staticTexts["total-mes"], "No hay total del mes")
        let predicate = NSPredicate(format: "label == %@", expected)
        let matched = XCTNSPredicateExpectation(predicate: predicate, object: total)
        if XCTWaiter().wait(for: [matched], timeout: 10) != .completed {
            XCTFail("\(message): esperaba \(expected) y dice \(total.label)")
        }
    }

    private func waitForDisappearance(_ element: XCUIElement, timeout: TimeInterval = 10) -> Bool {
        let gone = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: element)
        return XCTWaiter().wait(for: [gone], timeout: timeout) == .completed
    }

    /// «Conectar Wallet» opens the guide over the welcome (O6, 2026-12-23), and closing it, connected
    /// or not, lands on the welcome's end.
    func testLaBienvenidaLlevaALaGuia() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(es-MX)", "-AppleLocale", "es_MX", "-centavo-sin-animaciones",
                               "-centavo-empty", "-monthlyBudget", "", "-centavo-onboarding", "-centavo-bienvenida-pagina", "3"]
        app.launch()
        require(app.buttons["bienvenida-configurar"], "No está «Conectar Wallet» en la bienvenida", timeout: 20).tap()
        let guide = app.buttons.matching(NSPredicate(format: "identifier IN %@", ["guia-siguiente", "atajo-agregar"])).firstMatch
        require(guide, "No abrió la guía desde la bienvenida")
        require(app.buttons["hoja-listo"], "La guía no se puede cerrar").tap()
        require(app.buttons["bienvenida-guia"], "Al cerrar la guía no quedó el final de la bienvenida")
        snap("flujo-bienvenida-listo-guia")
        app.buttons["bienvenida-siguiente"].tap()
        require(app.buttons["Anotar gasto"], "«Ver mi día» no llevó a «Hoy»")
    }

    func testTutorialDesdeLaBienvenida() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(es-MX)", "-AppleLocale", "es_MX", "-centavo-sin-animaciones",
                               "-centavo-empty", "-monthlyBudget", "", "-centavo-onboarding", "-centavo-bienvenida-pagina", "4"]
        app.launch()
        let link = require(app.buttons["bienvenida-guia"], "No está la guía al final de la bienvenida", timeout: 20)
        XCTAssertEqual(link.label, "Cómo usar Spendiem")
        link.tap()
        require(app.staticTexts["guia-titulo"], "No abrió la guía desde la bienvenida")
        require(app.buttons["guia-conectar"], "Falta conectar Wallet")
        app.buttons["guia-cerrar"].tap()
        require(app.buttons["Anotar gasto"], "Al cerrar no quedó «Hoy»")
    }

    func testTutorialRespaldoConLetraMaximaEnIngles() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-centavo-empty", "-monthlyBudget", "",
                               "-centavo-abrir", "guia", "-centavo-tema", "respaldo", "-centavo-sin-animaciones",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        let title = require(app.staticTexts["guia-tema-titulo"], "No abrió el tema", timeout: 20)
        XCTAssertEqual(title.label, "Keep a copy every day")
        let action = guideButton("guia-pruebalo", in: app)
        let next = require(app.buttons["guia-sigue"], "Falta el tema siguiente")
        XCTAssertTrue(action.isHittable)
        XCTAssertLessThanOrEqual(action.frame.maxY, next.frame.minY)
        XCTAssertEqual(action.label, "Try it")
        action.tap()
        let backup = app.navigationBars.staticTexts.matching(NSPredicate(format: "label ==[c] 'Backup'")).firstMatch
        require(backup, "No abrió Respaldo directamente")
        backFromBackup(in: app)
        require(app.buttons["ajustes-listo"], "No volvió a Ajustes").tap()
        XCTAssertTrue(app.buttons["ajustes-listo"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(require(title, "No regresó al tema").label, "Keep a copy every day")
    }

    func testTutorial() {
        let app = launch()
        app.buttons["Más"].tap()
        require(app.buttons["Cómo usar Spendiem"], "Falta la guía en «···»").tap()
        XCTAssertEqual(require(app.staticTexts["guia-titulo"], "No abrió la guía").label, "Cómo usar Spendiem")
        let wallet = require(app.buttons["guia-conectar"], "Falta Wallet")
        let first = guideButton("guia-tema-hoy", in: app)
        XCTAssertLessThan(wallet.frame.minY, first.frame.minY)
        first.tap()
        let title = app.staticTexts["guia-tema-titulo"]
        let names = ["¿Cuánto puedo gastar hoy?", "Poner o cambiar mi presupuesto", "¿Y si hoy gasto menos?", "¿De dónde sale esa cifra?"]
        func check(_ index: Int) {
            let visible = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", names[index]), object: title)
            XCTAssertEqual(XCTWaiter().wait(for: [visible], timeout: 5), .completed)
            XCTAssertEqual(title.label, names[index])
            snap("guia-\(index)")
        }
        check(0)
        for index in 1...3 {
            let next = guideButton("guia-sigue", in: app)
            XCTAssertTrue(next.label.contains(names[index]))
            next.tap()
            check(index)
        }
        XCTAssertTrue(guideButton("guia-sigue", in: app).label.contains("Que mis pagos se anoten solos"))
        for index in [2, 1, 0] {
            backFromBackup(in: app)
            check(index)
        }
        guideButton("guia-pruebalo", in: app).tap()
        require(app.textFields["presupuesto-monto"], "Sin presupuesto debe abrir el presupuesto")
        require(app.buttons["hoja-cancelar"], "Falta cerrar el presupuesto").tap()
        check(0)
        backFromBackup(in: app)
        require(app.buttons["guia-cerrar"], "Falta la salida de la guía").tap()
        require(app.buttons["Anotar gasto"], "No regresó a Hoy")
    }

}

private extension XCUIElement {
    /// Types an amount at a person's pace. The field puts the thousands' commas in as you
    /// type; a test typing every 10 ms can outrun that, a person (150 ms or more) cannot.
    func typeAmount(_ text: String) {
        for character in text {
            typeText(String(character))
            usleep(150_000)
        }
    }

    /// Replaces whatever is in the field.
    func clearAndType(_ text: String) {
        guard let current = value as? String, !current.isEmpty else {
            typeText(text)
            return
        }
        typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
        typeAmount(text)
    }
}

// MARK: - Auditoría de accesibilidad

/// Runs Apple's own accessibility audit on each screen and writes every finding to an
/// attachment. It reports rather than fails, so the findings can be read and fixed.
@MainActor
final class AccessibilityAuditTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = true
    }

    private func launch(demo: Bool = true, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(es-MX)", "-AppleLocale", "es_MX",
                               demo ? "-centavo-demo" : "-centavo-empty",
                               "-monthlyBudget", "8000"] + extra
        app.launch()
        XCTAssertTrue(app.buttons["Anotar gasto"].waitForExistence(timeout: 20))
        return app
    }

    private func audit(_ app: XCUIApplication, _ screen: String) throws {
        var findings: [String] = []
        do {
            try app.performAccessibilityAudit { issue in
                findings.append("[\(issue.auditType.rawValue)] \(issue.compactDescription) — "
                                + "\(issue.element?.debugDescription.prefix(160) ?? "sin elemento")")
                return true
            }
        } catch let error as NSError where error.code == -56 {
            // "Audit failed to complete in time": the CI runner is slow on busy screens. This
            // audit only reports, so a timeout is noted instead of failing the PR.
            findings.append("La auditoría no terminó a tiempo: \(error.localizedDescription)")
        }
        let report = XCTAttachment(string: findings.isEmpty
                                   ? "Sin hallazgos en \(screen)"
                                   : "\(findings.count) hallazgos en \(screen):\n" + findings.joined(separator: "\n"))
        report.name = "auditoria-\(screen)"
        report.lifetime = .keepAlways
        add(report)
    }

    /// The one audit that fails the build: a tap target under 44 points is a bug, not a taste.
    func testZonasTactilesDelMosaico() throws {
        var issues: [String] = []
        let app = launch(extra: ["-whereItGoesStyle", "mosaic"])
        try app.performAccessibilityAudit(for: .hitRegion) { issue in
            issues.append("\(issue.compactDescription) — \(issue.element?.debugDescription.prefix(220) ?? "sin elemento")")
            return true
        }
        XCTAssertTrue(issues.isEmpty, "Zonas táctiles menores de 44 pt:\n" + issues.joined(separator: "\n"))
    }

    func testZonasTactilesSonSuficientes() throws {
        var issues: [String] = []
        func check(_ app: XCUIApplication, _ screen: String) throws {
            try app.performAccessibilityAudit(for: .hitRegion) { issue in
                issues.append("\(screen): \(issue.compactDescription) — "
                              + "\(issue.element?.debugDescription.prefix(220) ?? "sin elemento")")
                return true
            }
        }
        let app = launch()
        try check(app, "principal")
        app.buttons["Calendario"].tap()
        try check(app, "calendario")
        app.buttons["Anotar gasto"].tap()
        XCTAssertTrue(app.textFields["monto"].waitForExistence(timeout: 10))
        try check(app, "hoja de gasto")
        XCTAssertTrue(issues.isEmpty, "Zonas táctiles menores de 44 pt:\n" + issues.joined(separator: "\n"))
    }

    /// `SecondaryButton` («Después», «Cómo usar Spendiem», «No uso Wallet») answered only on
    /// its 17 pt of text (fourth QA round, 2026-11-19): every quiet button reaches 44 pt.
    func testZonasTactilesDeLosBotonesCallados() throws {
        var issues: [String] = []
        func check(_ app: XCUIApplication, _ screen: String) throws {
            try app.performAccessibilityAudit(for: .hitRegion) { issue in
                // Only what is tapped: the welcome's progress bar is read, never touched.
                if issue.element?.elementType == .other { return true }
                issues.append("\(screen): \(issue.compactDescription) — "
                              + "\(issue.element?.debugDescription.prefix(220) ?? "sin elemento")")
                return true
            }
        }
        for (page, identifier) in [(3, "bienvenida-despues"), (4, "bienvenida-guia")] {
            let app = XCUIApplication()
            app.launchArguments = ["-AppleLanguages", "(es-MX)", "-AppleLocale", "es_MX", "-centavo-empty", "-monthlyBudget", "",
                                   "-centavo-onboarding", "-centavo-bienvenida-pagina", "\(page)",
                                   "-centavo-dibujos-quietos"]
            app.launch()
            XCTAssertTrue(app.buttons[identifier].waitForExistence(timeout: 20), "No está \(identifier)")
            try check(app, identifier)
            app.terminate()
        }
        let empty = launch(demo: false)
        XCTAssertTrue(empty.buttons["vacio-no-uso-wallet"].waitForExistence(timeout: 10), "No está «No uso Wallet»")
        try check(empty, "vacio")
        XCTAssertTrue(issues.isEmpty, "Zonas táctiles menores de 44 pt:\n" + issues.joined(separator: "\n"))
    }

    /// A symbol inside a sentence was read by its name («Tres ondas de señal hacia la derecha
    /// llegó en tus pagos…», fourth QA round, 2026-11-19): VoiceOver says what the mark means.
    func testVoiceOverDiceQueSignificanLasMarcas() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(es-MX)", "-AppleLocale", "es_MX", "-centavo-demo",
                               "-monthlyBudget", "8000", "-centavo-abrir", "catalogos"]
        app.launch()
        let hint = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'llegó de Wallet'")).firstMatch
        XCTAssertTrue(hint.waitForExistence(timeout: 20), "No está la nota de formas de pago")
        XCTAssertTrue(hint.label.contains("Con ondas"), "VoiceOver lee: \(hint.label)")
        XCTAssertFalse(hint.label.localizedCaseInsensitiveContains("señal"), "VoiceOver lee el símbolo: \(hint.label)")
    }

    func testAuditarPrincipal() throws { try audit(launch(), "principal-presupuesto") }

    func testAuditarCalendario() throws {
        let app = launch()
        app.buttons["Calendario"].tap()
        try audit(app, "principal-calendario")
    }

    func testAuditarPrimeraVez() throws { try audit(launch(demo: false), "primera-vez") }

    func testAuditarHojaDeGasto() throws {
        let app = launch()
        app.buttons["Anotar gasto"].tap()
        XCTAssertTrue(app.textFields["monto"].waitForExistence(timeout: 10))
        try audit(app, "hoja-de-gasto")
    }

    func testAuditarGuia() throws {
        let app = launch()
        app.buttons["Más"].tap()
        app.buttons["Conectar Wallet"].tap()
        XCTAssertTrue(app.buttons["hoja-listo"].waitForExistence(timeout: 10))
        try audit(app, "guia")
    }

    func testAuditarLetraGrande() throws {
        try audit(launch(extra: ["-UIPreferredContentSizeCategoryName",
                                 "UICTContentSizeCategoryAccessibilityXXXL"]), "letra-grande")
    }
}
