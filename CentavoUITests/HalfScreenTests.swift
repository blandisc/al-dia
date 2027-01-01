import XCTest

/// Spendiem beside another app on the open iPhone Duo (2026-12-31): the window halves while the app runs and
/// the system stands the bars up on one side. Nothing may run off the window or under the buttons.
/// `TEST_RUNNER_CENTAVO_MITAD`: `izquierda` or `derecha`, on a Duo already open and lying down (`scripts/duopose`,
/// with Spendiem on the second page of its home screen); `entera`, however it is.
@MainActor
final class HalfScreenTests: XCTestCase {
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private let env = ProcessInfo.processInfo.environment
    private var evenSides = false
    private var side: String { env["CENTAVO_MITAD"] ?? "" }

    override func setUp() async throws {
        continueAfterFailure = true
        XCUIDevice.shared.appearance = .dark
        try XCTSkipIf(side.isEmpty, "Se pide con CENTAVO_MITAD")
    }

    func testCorregirAlPartirLaPantalla() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(es-MX)", "-AppleLocale", "es_MX",
                               "-centavo-sin-animaciones", "-centavo-demo", "-centavo-fs1"]
        app.launch()
        XCTAssertTrue(app.buttons["anotar-faltante"].waitForExistence(timeout: 20))
        whole(app)
        checkHome(app, "pagos-entera")
        app.buttons["anotar-faltante"].tap()
        if side != "entera" {
            halve()
            XCTAssertLessThan(app.windows.firstMatch.frame.width, 500)
        }
        checkHome(app, "pagos-mitad")
        XCTAssertTrue(app.buttons["deshacer-correccion"].exists)
        app.buttons["borrar-repetido"].tap()
        XCTAssertTrue(app.staticTexts["cifra-anterior"].waitForExistence(timeout: 10))
        app.buttons["deshacer-correccion"].tap()
        XCTAssertTrue(app.buttons["borrar-repetido"].waitForExistence(timeout: 10))
    }

    func testNadaSeCortaNiQuedaBajoLosBotones() throws {
        let app = open()
        // Left in half by the last run, on the side asked for: enough to look at the sheets again.
        let stays = env["CENTAVO_YA"] != nil && app.windows.firstMatch.frame.width < 500
        if !stays { whole(app) }
        if side != "entera" {
            if !stays {
                checkHome(app, "antes")
                halve()
            }
            let window = app.windows.firstMatch.frame
            XCTAssertLessThan(window.width, 500, "No quedó junto a otra app")
        }
        checkHome(app, "hoy")
        app.buttons["Calendario"].firstMatch.tap()
        checkHome(app, "calendario")
        app.buttons["Boleto"].firstMatch.tap()
        guard env["CENTAVO_SOLO_HOY"] == nil else { return }
        evenSides = side == "izquierda"
        let all = ["Presupuesto", "Cobros", "Categorías", "Conectar Wallet", "Ajustes"]
        for name in env["CENTAVO_SOLO_GASTO"] == nil ? env["CENTAVO_SOLO"].map({ [$0] }) ?? all : [] {
            app.buttons["Más"].firstMatch.tap()
            guard let item = option(app, name) else { XCTFail("Falta «\(name)»"); continue }
            item.tap()
            sleep(2)
            check(app, name)
            if name == "Presupuesto", env["CENTAVO_LETRA"] == nil {
                // Its words clear of the bar and of what fades over it.
                let words = app.buttons["quitar-presupuesto"].frame.midY + 8, save = app.buttons["hoja-guardar"].frame.minY
                XCTAssertLessThan(words, save - 24, "«Quitar presupuesto» queda a medias sobre «Guardar»")
            }
            if name == "Ajustes" {
                // As tall as the next one in its card: with two lines beside it, it was the only tight one.
                let wallet = app.cells.containing(.button, identifier: "ajustes-configurar-atajo").firstMatch.frame.height
                let next = app.cells.containing(.switch, identifier: "ajustes-avisar-wallet").firstMatch.frame.height
                XCTAssertGreaterThan(wallet, 40)
                XCTAssertGreaterThanOrEqual(wallet, next - 1, "«Conectar Wallet» es más bajo que su vecino")
                let backup = app.buttons["ajustes-respaldo"]
                for _ in 0..<8 where !(backup.exists && backup.isHittable) { app.windows.firstMatch.swipeUp() }
                check(app, "Ajustes abajo")
                backup.tap()
                sleep(2)
                check(app, "Respaldo")
                backFromBackup(in: app)
                sleep(1)
            }
            close(app)
        }
        guard env["CENTAVO_SOLO"] == nil else { return }
        app.buttons["Anotar gasto"].firstMatch.tap()
        sleep(2)
        check(app, "Nuevo gasto")
        close(app)
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Abarrotes'")).firstMatch
        for _ in 0..<3 where !(row.exists && row.isHittable) { app.windows.firstMatch.swipeUp() }
        row.tap()
        sleep(2)
        check(app, "Gasto")
        close(app)
        evenSides = false
        checkHome(app, "al final")
        // The system's column comes and goes with a sheet open: what the sheet took back, it returns.
        guard side == "izquierda" else { return }
        app.buttons["Más"].firstMatch.tap()
        option(app, "Ajustes")?.tap()
        sleep(2)
        grow(app, isLeft: true)
        check(app, "Ajustes al crecer")
        let cells = app.cells.allElementsBoundByIndex.map(\.frame).filter { $0.width > 200 }
        let sheet = app.navigationBars.firstMatch.frame
        XCTAssertGreaterThan((cells.map(\.minX).min() ?? 0) - sheet.minX, 12, "La hoja se quedó sin margen al crecer")
    }

    /// One of «Más»: with the largest letters the last ones are under the menu's edge.
    private func option(_ app: XCUIApplication, _ name: String) -> XCUIElement? {
        for _ in 0..<5 {
            sleep(1)
            if let item = app.buttons.matching(NSPredicate(format: "label == %@", name)).allElementsBoundByIndex.last, item.isHittable { return item }
            place(app, 0.45, 0.6).press(forDuration: 0.05, thenDragTo: place(app, 0.45, 0.35))
        }
        return nil
    }

    // MARK: Lo que se comprueba

    private func checkHome(_ app: XCUIApplication, _ name: String) {
        sleep(1)
        let names = ["Mes anterior", "Mes siguiente", "Más", "Buscar", "Anotar gasto"]
        check(app, name, bars: names.map { app.buttons[$0].firstMatch }.filter(\.exists).map(\.frame))
    }

    /// Every text whole inside the window's width, and clear of the buttons at its side.
    private func check(_ app: XCUIApplication, _ name: String, bars: [CGRect] = []) {
        photo(name)
        // On the right half, XCTest tells where the window is, but measures what is in it from its own corner.
        let window = CGRect(origin: .zero, size: app.windows.firstMatch.frame.size)
        // Only the ones at a side: under a bar at the bottom the list scrolls.
        let column = bars.filter { $0.minY > window.minY + 90 && $0.maxY < window.maxY - 100 }
        guard let screen = try? app.snapshot() else { return XCTFail("Sin pantalla: \(name)") }
        var wrong: [String] = [], seen = 0
        if evenSides { wrong += uneven(screen, window) }
        func look(_ one: XCUIElementSnapshot) {
            let frame = one.frame
            if one.elementType == .staticText, !frame.isEmpty, frame.midY > window.minY, frame.midY < window.maxY {
                seen += 1
                if frame.minX < window.minX - 1 || frame.maxX > window.maxX + 1 { wrong.append("se corta \(one.label) \(frame)") }
                if column.contains(where: { $0.minX < frame.maxX - 1 && frame.minX < $0.maxX - 1 }) { wrong.append("bajo los botones \(one.label) \(frame)") }
            }
            one.children.forEach(look)
        }
        look(screen)
        XCTAssertGreaterThan(seen, 0, "Sin textos: \(name)")
        XCTAssertTrue(wrong.isEmpty, "\(name), ventana \(window): \(wrong.count) — \(wrong.prefix(4).joined(separator: "; "))")
    }

    /// A sheet beside another app, on the left half: as far from both edges, and its title in the middle.
    /// (On the right half and on the closed Duo the clock takes a column of its own.)
    private func uneven(_ screen: XCUIElementSnapshot, _ window: CGRect) -> [String] {
        var all: [XCUIElementSnapshot] = []
        func gather(_ one: XCUIElementSnapshot) { all.append(one); one.children.forEach(gather) }
        gather(screen)
        guard let bar = all.last(where: { $0.elementType == .navigationBar }) else { return ["sin barra"] }
        func find(_ one: XCUIElementSnapshot) -> XCUIElementSnapshot? {
            if one.elementType == .button { return nil }
            if one.elementType == .staticText, !one.frame.isEmpty { return one }
            return one.children.lazy.compactMap(find).first
        }
        guard let title = find(bar) else { return ["sin título"] }
        var wrong: [String] = []
        // One too long for the middle, with the largest letters, stands where the bar puts it.
        if title.frame.width < 177, abs(title.frame.midX - window.midX) > 2 { wrong.append("título en \(title.frame.midX), no en \(window.midX)") }
        let below = all.filter { $0.frame.width > window.width / 2 && $0.frame.width < window.width && $0.frame.minY > bar.frame.minY }
        let cells = below.filter { $0.elementType == .cell }
        // «Conectar Wallet» has no rows: its widest buttons reach both edges.
        let wide = cells.isEmpty ? below.filter { $0.elementType == .button } : cells
        guard !wide.isEmpty else { return wrong + ["sin renglones"] }
        // Each one, and not the outermost: in «Editar gasto» one alone reached both edges.
        for frame in wide.map(\.frame) where abs(frame.minX - (window.maxX - frame.maxX)) > 2 {
            wrong.append("márgenes \(frame.minX) y \(window.maxX - frame.maxX)")
        }
        print("MARGEN \(Set(wide.map { "\($0.frame.minX) \(window.maxX - $0.frame.maxX)" }).sorted()), título \(title.frame.midX) de \(window.midX)")
        return wrong
    }

    private func close(_ app: XCUIApplication) {
        for name in ["Cancelar", "Cerrar", "Listo"] {
            let button = app.buttons[name].firstMatch
            if button.exists, button.isHittable { button.tap(); sleep(1); break }
        }
        for _ in 0..<3 where !app.buttons["codigo-del-mes"].firstMatch.isHittable && !app.buttons["Buscar"].firstMatch.isHittable {
            place(app, 0.6, 0.09).press(forDuration: 0.05, thenDragTo: place(app, 0.6, 0.98), withVelocity: .fast, thenHoldForDuration: 0)
            sleep(1)
        }
    }

    // MARK: Junto a otra app

    /// Left in half by the last run: the other app is dragged away, and Spendiem grows while it runs.
    private func whole(_ app: XCUIApplication) {
        let screen = springboard.windows.firstMatch.frame
        guard screen.width > 900, app.windows.firstMatch.frame.width < 500 else { return }
        checkHome(app, "mitad-al-abrir")
        grow(app, isLeft: env["CENTAVO_ESTABA"] != "derecha")
    }

    private func grow(_ app: XCUIApplication, isLeft: Bool) {
        point(475, 334).press(forDuration: 0.1, thenDragTo: point(isLeft ? 948 : 3, 334), withVelocity: 1200, thenHoldForDuration: 0)
        sleep(4)
        XCTAssertGreaterThan(app.windows.firstMatch.frame.width, 900, "No volvió a ocupar toda la pantalla")
    }

    /// From the home screen, as a person does: hold the icon, «Open in Split View», and then the other app.
    private func halve() {
        point(475, 667).press(forDuration: 0.05, thenDragTo: point(475, 250), withVelocity: 2500, thenHoldForDuration: 0)
        sleep(3)
        let spendiem = point(499, 279), files = point(762, 83)
        (side == "derecha" ? files : spendiem).press(forDuration: 0.9)
        let split = springboard.buttons["com.apple.springboardhome.application-shortcut-item.open-in-split"].firstMatch
        XCTAssertTrue(split.waitForExistence(timeout: 5), "Sin «Open in Split View»")
        point(split.frame.midX, split.frame.midY).tap()
        sleep(3)
        photo("mitad-elige")
        // What is left of the home screen shows its second page, on the other side.
        (side == "derecha" ? point(542, 279) : point(785, 83)).tap()
        sleep(4)
    }

    /// On the window, not on the app: with the Duo open on its side, XCTest measures the app turned.
    private func point(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        springboard.windows.firstMatch.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    private func place(_ app: XCUIApplication, _ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
    }

    private func open() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(es-MX)", "-AppleLocale", "es_MX", "-centavo-sin-animaciones", "-centavo-demo", "-centavo-cobros", "-monthlyBudget", "8000"]
            + (env["CENTAVO_LETRA"] == nil ? [] : ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        app.launch()
        XCTAssertTrue(app.buttons["Anotar gasto"].waitForExistence(timeout: 20), "La pantalla principal no abrió")
        return app
    }

    private func photo(_ name: String) {
        print("FOTO \(Int(Date().timeIntervalSince1970)) \(name.replacingOccurrences(of: " ", with: "-"))")
        sleep(2)
    }
}
