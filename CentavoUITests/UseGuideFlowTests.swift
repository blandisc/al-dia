import XCTest

@MainActor
extension XCTestCase {
    /// The second column scrolls independently. Move in short increments even with AX5.
    func guideButton(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        let button = app.buttons[identifier].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10), identifier)
        let window = app.windows.firstMatch
        let wide = window.frame.width > 800
        let left = identifier == "guia-conectar" || identifier == "guia-trucos"
        let x: CGFloat = wide ? (left ? 0.25 : 0.7) : 0.5
        for _ in 0..<18 {
            let rect = button.frame
            let height = window.frame.height
            if button.isHittable && rect.minY > 45 && rect.maxY < height - 24 { break }
            // «Pruébalo» is pinned to the foot: once whole and touchable there is nothing to scroll.
            if identifier == "guia-pruebalo" && button.isHittable && window.frame.contains(rect) { break }
            let down = rect.midY < height / 2
            let from = window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: down ? 0.39 : 0.7))
            let to = window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: down ? 0.7 : 0.39))
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.25)
        }
        XCTAssertTrue(button.isHittable, identifier)
        XCTAssertGreaterThanOrEqual(button.frame.height, 44)
        XCTAssertGreaterThanOrEqual(button.frame.width, 44)
        XCTAssertTrue(window.frame.contains(button.frame), identifier)
        return button
    }
}

@MainActor
final class UseGuideFlowTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch(_ topic: String? = nil, english: Bool = false, size: String? = nil, animated: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        var arguments = ["-AppleLanguages", english ? "(en)" : "(es-MX)", "-AppleLocale", english ? "en_US" : "es_MX",
                         "-centavo-demo", "-monthlyBudget", "8000", "-centavo-abrir", "guia"]
        if !animated { arguments.append("-centavo-sin-animaciones") }
        if let topic { arguments += ["-centavo-tema", topic] }
        if let size { arguments += ["-UIPreferredContentSizeCategoryName", size] }
        app.launchArguments = arguments
        app.launch()
        XCTAssertTrue(app.staticTexts[topic == nil ? "guia-titulo" : "guia-tema-titulo"].waitForExistence(timeout: 20))
        return app
    }

    func testIndexTipsAndSearchInBothLanguages() {
        for english in [false, true] {
            let app = launch(english: english)
            XCTAssertEqual(app.staticTexts["guia-titulo"].label, english ? "How to use Spendiem" : "Cómo usar Spendiem")
            guideButton("guia-trucos", in: app).tap()
            XCTAssertTrue(app.buttons["guia-tema-dedo"].exists)
            XCTAssertFalse(app.buttons["guia-tema-hoy"].exists)
            let field = app.descendants(matching: .any)["guia-buscar"].firstMatch
            field.tap()
            field.typeText(english ? "automatizacion" : "connect wallet")
            guideButton("guia-tema-wallet", in: app).tap()
            XCTAssertTrue(app.staticTexts["guia-tema-titulo"].waitForExistence(timeout: 5))
            XCTAssertEqual(app.staticTexts["guia-tema-titulo"].label,
                           english ? "Have my payments log themselves" : "Que mis pagos se anoten solos")
            backFromBackup(in: app)
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            app.buttons[english ? "Clear search" : "Borrar búsqueda"].tap()
            field.tap()
            field.typeText("zzxxyy")
            XCTAssertTrue(app.staticTexts["guia-sin-resultados"].waitForExistence(timeout: 5))
            for id in ["hoy", "wallet", "mano", "cobro"] { XCTAssertTrue(app.buttons["guia-tema-\(id)"].exists) }
            app.terminate()
        }
    }

    func testDirectWalletLaunchShowsTheExample() {
        for english in [true, false] {
            let size = english ? nil : "UICTContentSizeCategoryAccessibilityXXXL"
            let app = launch("wallet", english: english, size: size, animated: true)
            let example = app.descendants(matching: .any)["guia-ejemplo"].firstMatch
            XCTAssertTrue(example.waitForExistence(timeout: 10))
            XCTAssertFalse(example.frame.isEmpty)
            XCTAssertTrue(example.frame.intersects(app.windows.firstMatch.frame))
            XCTAssertFalse(example.label.isEmpty)
            app.terminate()
        }
    }

    func testWalletAtLargeSizes() {
        for size in ["UICTContentSizeCategoryXXXL", "UICTContentSizeCategoryAccessibilityXXXL"] {
            let app = launch(size: size)
            guideButton("guia-conectar", in: app).tap()
            XCTAssertTrue(app.staticTexts["guia-tema-titulo"].waitForExistence(timeout: 5))
            guideButton("guia-paso-2", in: app).tap()
            guideButton("guia-pruebalo", in: app).tap()
            XCTAssertTrue(app.buttons["hoja-listo"].waitForExistence(timeout: 10))
            app.buttons["hoja-listo"].tap()
            XCTAssertTrue(app.staticTexts["guia-tema-titulo"].waitForExistence(timeout: 10))
            app.terminate()
        }
    }

    func testRealHomeAndSearch() {
        for topic in ["hoy", "cuenta", "editar", "borrar", "nocuenta", "repetida", "categorias", "meses", "dedo", "menu", "vercomo", "calendario", "juntar", "buscar", "nocuentan"] {
            visit(topic) { app in
                if topic == "buscar" || topic == "nocuentan" {
                    XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 10))
                    XCTAssertTrue(app.buttons["buscar-no-cuentan"].exists)
                    if topic == "nocuentan" { app.buttons["buscar-no-cuentan"].tap() }
                    let back = app.buttons["guia-cerrar-busqueda"]
                    XCTAssertTrue(back.waitForExistence(timeout: 5))
                    XCTAssertTrue(back.isHittable)
                    XCTAssertTrue(app.windows.firstMatch.frame.contains(back.frame))
                    back.tap()
                } else {
                    XCTAssertTrue(app.buttons["guia-volver"].waitForExistence(timeout: 10))
                    XCTAssertTrue(app.buttons["Anotar gasto"].exists)
                    if topic == "calendario" || topic == "juntar" { XCTAssertTrue(app.buttons["Calendario"].firstMatch.isSelected) }
                    app.buttons["guia-volver"].tap()
                }
            }
        }
    }

    func testRealSheets() {
        for (topics, content, close) in [
            (["wallet"], "hoja-listo", "hoja-listo"),
            (["presupuesto", "sobra"], "presupuesto-monto", "hoja-cancelar"),
            (["mano", "devolucion"], "monto", "hoja-cancelar"),
            (["cobro", "formas", "verificar", "aviso", "dejar"], "agregar-cobro", "hoja-listo"),
            (["tarjetas", "ocultar"], "agregar-categoria", "Listo"),
            (["moneda", "csv", "donde", "reportar", "lugar"], "ajustes-guia", "ajustes-listo")
        ] {
            for topic in topics {
                visit(topic) { app in
                    XCTAssertTrue(app.descendants(matching: .any)[content].firstMatch.waitForExistence(timeout: 10), topic)
                    app.buttons[close].firstMatch.tap()
                }
            }
        }
    }

    func testSystemSurfacesGiveDirectionsAndLastTipEnds() {
        for topic in ["siri", "widget", "bloqueo", "frase", "accion"] {
            let app = launch(topic)
            XCTAssertTrue(app.descendants(matching: .any)["guia-fuera-\(topic)"].firstMatch.exists)
            XCTAssertFalse(app.buttons["guia-pruebalo"].exists)
            XCTAssertEqual(app.buttons["guia-sigue"].exists, topic != "accion")
            app.terminate()
        }
    }

    private func visit(_ topic: String, close: (XCUIApplication) -> Void) {
        let app = launch(topic)
        let title = app.staticTexts["guia-tema-titulo"]
        let before = title.label
        XCTAssertFalse(before.isEmpty)
        guideButton("guia-pruebalo", in: app).tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 10))
        close(app)
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertEqual(title.label, before, topic)
        app.terminate()
    }
}
