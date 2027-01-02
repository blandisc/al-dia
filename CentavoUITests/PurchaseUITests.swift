import XCTest

@MainActor
final class PurchaseUITests: XCTestCase {
    private func launch(_ args: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(es-MX)", "-AppleLocale", "es_MX", "-centavo-demo"] + args
        app.launch()
        return app
    }

    private func photograph(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func enter(_ amount: String, in app: XCUIApplication) {
        for digit in amount { app.buttons["compra-tecla-\(digit)"].tap() }
    }

    private func expect(_ label: String, in app: XCUIApplication, line: UInt = #line) {
        let result = app.staticTexts["compra-resultado"]
        XCTAssertTrue(result.wait(for: \.label, toEqual: label, timeout: 4), line: line)
    }

    /// A tenth of a point: the frames come back from a scaled layer with rounding in the last decimals.
    private func assertStill(_ days: XCUIElementQuery, _ before: [CGRect], line: UInt = #line) {
        let now = days.allElementsBoundByIndex.map(\.frame)
        XCTAssertEqual(now.count, before.count, line: line)
        for (day, old) in zip(now, before) {
            for (a, b) in [(day.minX, old.minX), (day.minY, old.minY), (day.width, old.width), (day.height, old.height)] {
                XCTAssertEqual(a, b, accuracy: 0.1, line: line)
            }
        }
    }

    func testCalendarDoesNotMoveAndPricesAreReversible() {
        let app = launch(["-centavo-compra-aviso"])
        let figure = app.staticTexts["hoy-puedes-gastar"]
        XCTAssertTrue(figure.waitForExistence(timeout: 20))
        app.buttons["Calendario"].tap()
        let days = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Día "))
        XCTAssertTrue(days.firstMatch.waitForExistence(timeout: 5))
        let before = settled("calendario") { days.allElementsBoundByIndex.map(\.frame) }
        XCTAssertEqual(before.count, 30)
        figure.tap()
        XCTAssertTrue(app.buttons["compra-cerrar"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["compra-anotar"].isEnabled)
        for (price, label) in [("180", "Te quedan $160 hoy, luego $316 por día"),
                               ("450", "Te pasas $110 hoy, luego $289 por día"),
                               ("3500", "Te faltan $160 este mes")] {
            enter(price, in: app)
            expect(label, in: app)
            assertStill(days, before)
            photograph("compra-" + price)
            for _ in price { app.buttons["compra-borrar"].tap() }
            XCTAssertFalse(app.buttons["compra-anotar"].isEnabled)
            XCTAssertTrue(app.staticTexts["compra-resultado"].waitForNonExistence(timeout: 3))
        }
        app.buttons["compra-cerrar"].tap()
        XCTAssertTrue(figure.waitForExistence(timeout: 4))
        assertStill(days, before)
        XCTAssertEqual(figure.label, "Hoy puedes gastar $340")
    }

    func testOnlyTheExistingSheetCanRecordAndOnlyOnce() {
        let app = launch(["-centavo-compra", "180"])
        let log = app.buttons["compra-anotar"]
        XCTAssertTrue(log.waitForExistence(timeout: 20))
        log.doubleTap()
        let amount = app.textFields["monto"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        XCTAssertEqual(amount.value as? String, "180")
        app.buttons["hoja-cancelar"].tap()
        XCTAssertTrue(log.waitForExistence(timeout: 5))
        expect("Te quedan $160 hoy, luego $316 por día", in: app)
        log.tap()
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        let shop = app.textFields["comercio"]
        shop.tap()
        shop.typeText("Librería")
        app.buttons["hoja-guardar"].tap()
        XCTAssertTrue(log.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["hoy-puedes-gastar"].wait(for: \.label, toEqual: "Hoy puedes gastar $160", timeout: 10))
    }

    func testHintOnlyOnceAndBackSwipe() {
        let app = launch(["-centavo-compra-aviso"])
        let hint = app.staticTexts["compra-aviso"]
        XCTAssertTrue(hint.waitForExistence(timeout: 20))
        photograph("compra-aviso")
        XCTAssertTrue(hint.waitForNonExistence(timeout: 5))
        app.staticTexts["hoy-puedes-gastar"].tap()
        XCTAssertTrue(app.buttons["compra-cerrar"].waitForExistence(timeout: 5))
        app.swipeRight()
        XCTAssertTrue(app.staticTexts["hoy-puedes-gastar"].waitForExistence(timeout: 5))
        XCTAssertFalse(hint.waitForExistence(timeout: 5))
    }

    /// «Cerrar» sits level with «spendiem.»: on the iPhone Duo, with the bar on the side, it was against the top edge.
    func testCloseIsLevelWithTheName() {
        let app = launch(["-centavo-compra-aviso"])
        let figure = app.staticTexts["hoy-puedes-gastar"]
        XCTAssertTrue(figure.waitForExistence(timeout: 20))
        let name = app.staticTexts["Spendiem"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        let level = settled("nombre") { [name.frame] }[0].midY
        figure.tap()
        let close = app.buttons["compra-cerrar"]
        XCTAssertTrue(close.waitForExistence(timeout: 4))
        let frame = settled("cerrar") { [close.frame] }[0]
        XCTAssertEqual(frame.midY, level, accuracy: 4)
        XCTAssertGreaterThanOrEqual(frame.minY, 12)
        photograph("compra-cerrar")
    }

    func testLargeType() {
        let app = launch(["-centavo-compra", "450", "-UIPreferredContentSizeCategoryName",
                          "UICTContentSizeCategoryAccessibilityXXXL"])
        let result = app.staticTexts["compra-resultado"]
        XCTAssertTrue(result.waitForExistence(timeout: 20))
        expect("Te pasas $110 hoy, luego $289 por día", in: app)
        let key = app.buttons["compra-tecla-1"]
        XCTAssertTrue(key.isHittable)
        // En el Duo abierto el teclado va en la otra mitad: ahí no lo tapa por el lado.
        XCTAssertTrue(result.frame.maxY <= key.frame.minY || result.frame.maxX <= key.frame.minX, "\(result.frame) \(key.frame)")
        XCTAssertTrue(app.buttons["compra-anotar"].isHittable)
        photograph("compra-AX5")
        app.buttons["compra-cerrar"].tap()
    }

    func testNoBudgetAndPastMonthDoNotOfferPurchase() {
        let app = launch(["-monthlyBudget", ""])
        let total = app.staticTexts["total-mes"]
        XCTAssertTrue(total.waitForExistence(timeout: 20))
        total.tap()
        XCTAssertFalse(app.buttons["compra-cerrar"].waitForExistence(timeout: 2))
        app.terminate()
        let budgeted = launch(["-monthlyBudget", "8000"])
        XCTAssertTrue(budgeted.staticTexts["hoy-puedes-gastar"].waitForExistence(timeout: 20))
        budgeted.buttons["Mes anterior"].tap()
        let previous = budgeted.staticTexts["total-mes"]
        XCTAssertTrue(previous.waitForExistence(timeout: 5))
        previous.tap()
        XCTAssertFalse(budgeted.buttons["compra-cerrar"].waitForExistence(timeout: 2))
    }

    func testRestingTicketRestoredAfterTryingCents() {
        let app = launch(["-monthlyBudget", "8000", "-UIAccessibilityReduceMotionEnabled", "YES",
                          "-AppleInterfaceStyle", "Light"])
        let figure = app.staticTexts["hoy-puedes-gastar"]
        XCTAssertTrue(figure.waitForExistence(timeout: 20))
        let ticket = [figure, app.staticTexts["fecha-ticket"], app.staticTexts["folio"],
                      app.descendants(matching: .any)["codigo-del-mes"], app.buttons["Calendario"]]
        XCTAssertTrue(ticket.allSatisfy { $0.exists })
        let labels = ticket.map(\.label)
        let frames = settled("boleto antes de probar") { ticket.map(\.frame) }
        figure.tap()
        XCTAssertTrue(app.buttons["compra-cerrar"].waitForExistence(timeout: 5))
        enter("0", in: app)
        XCTAssertFalse(app.buttons["compra-anotar"].isEnabled)
        enter(".09", in: app)
        XCTAssertTrue(app.buttons["compra-anotar"].isEnabled)
        app.buttons["compra-cerrar"].tap()
        XCTAssertTrue(figure.waitForExistence(timeout: 5))
        XCTAssertEqual(ticket.map(\.label), labels)
        XCTAssertEqual(ticket.map(\.frame), frames)
        XCTAssertFalse(app.buttons["compra-anotar"].exists)
    }
}
