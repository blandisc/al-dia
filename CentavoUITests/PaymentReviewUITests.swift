import XCTest

/// Run the same flow folded, open and in a half window. The figure and its actions must
/// stay in one column. The demo has no other data in the ledger or budget.
@MainActor
final class PaymentReviewUITests: XCTestCase {
    private func launch(english: Bool = false, large: Bool = false, morePayments: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-centavo-demo", "-centavo-fs1", "-centavo-sin-animaciones",
                               "-AppleLanguages", english ? "(en)" : "(es-MX)",
                               "-AppleLocale", english ? "en_US" : "es_MX",
                               "-AppleInterfaceStyle", english ? "Light" : "Dark",
                               "-UIAccessibilityReduceMotionEnabled", "YES"]
        if morePayments { app.launchArguments.append("-centavo-pendientes") }
        if large { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch()
        return app
    }

    private func assertAmount(_ amount: String, in app: XCUIApplication) {
        let figure = app.staticTexts["hoy-puedes-gastar"]
        let matches = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", amount), object: figure)
        XCTAssertEqual(XCTWaiter().wait(for: [matches], timeout: 15), .completed)
    }

    private func button(_ id: String, in app: XCUIApplication) -> XCUIElement {
        let action = app.buttons[id]
        XCTAssertTrue(action.waitForExistence(timeout: 15))
        XCTAssertTrue(meetsTapMinimum(action.frame.height))
        XCTAssertTrue(meetsTapMinimum(action.frame.width))
        return action
    }

    func testPaymentFramesInBothLanguages() throws {
        let inset: CGFloat = 16
        let gap: CGFloat = 12
        let target: CGFloat = 44
        let rule: CGFloat = 1
        for english in [false, true] {
            let app = launch(english: english)
            let add = button("anotar-faltante", in: app).frame
            let delete = button("borrar-repetido", in: app).frame
            let menu = button("opciones-pago", in: app).frame
            let card = app.descendants(matching: .any)["tarjeta-pagos"].frame
            let details = app.descendants(matching: .any).matching(identifier: "detalle-pago")
                .allElementsBoundByIndex.sorted { $0.frame.minY < $1.frame.minY }
            XCTAssertEqual(details.count, 2)
            let taxi = try XCTUnwrap(details.first)
            let coffee = try XCTUnwrap(details.last)
            XCTAssertTrue(taxi.label.contains(english ? "You paid, but it wasn’t recorded" : "Pagaste y no quedó anotado"))
            XCTAssertLessThanOrEqual(taxi.frame.height, target, "El aviso debe ocupar dos líneas en total")
            XCTAssertEqual(menu.midY, taxi.frame.minY + 10, accuracy: 3)
            XCTAssertEqual(menu.maxX, add.maxX, accuracy: 1)
            for (detail, action) in [(taxi.frame, add), (coffee.frame, delete)] {
                XCTAssertEqual(action.height, target, accuracy: 0.5)
                XCTAssertEqual(action.minX - card.minX, inset, accuracy: 1)
                XCTAssertEqual(card.maxX - action.maxX, inset, accuracy: 1)
                XCTAssertEqual(action.minY - detail.maxY, gap, accuracy: 1)
            }
            XCTAssertEqual(taxi.frame.minY - card.minY, inset, accuracy: 1)
            XCTAssertEqual(coffee.frame.minY - add.maxY, inset + rule + inset, accuracy: 1)
            let keep = button("no-es-repetido", in: app).frame
            XCTAssertEqual(keep.minY, delete.maxY, accuracy: 1)
            XCTAssertEqual(keep.maxY, card.maxY, accuracy: 1)
            app.terminate()
        }
    }

    func testMorePaymentsAndReturnKeepTheTopInset() {
        let app = launch(morePayments: true)
        let next = button("ver-otros-pagos", in: app)
        let card = app.descendants(matching: .any)["tarjeta-pagos"]
        let top = card.frame.minY
        next.tap()
        let back = button("volver-primeros-pagos", in: app)
        XCTAssertEqual(card.frame.minY, top, accuracy: 1)
        XCTAssertEqual(button("pendiente-anotar", in: app).frame.height, 44, accuracy: 0.5)
        XCTAssertEqual(button("borrar-repetido", in: app).frame.height, 44, accuracy: 0.5)
        back.tap()
        XCTAssertTrue(next.waitForExistence(timeout: 10))
        XCTAssertEqual(card.frame.minY, top, accuracy: 1)
    }

    func testTaxiAndBothCoffees() {
        let app = launch()
        assertAmount("$340", in: app)
        let figure = app.staticTexts["hoy-puedes-gastar"]
        let add = button("anotar-faltante", in: app)
        XCTAssertTrue(add.label.contains("Taxi"))
        XCTAssertGreaterThan(add.frame.minY, figure.frame.maxY)
        XCTAssertTrue(add.frame.minX <= figure.frame.midX && figure.frame.midX <= add.frame.maxX)
        XCTAssertEqual(app.buttons.matching(identifier: "borrar-repetido").count, 1)
        XCTAssertFalse(app.descendants(matching: .any)["pagos-pendientes"].exists)
        let card = app.descendants(matching: .any)["tarjeta-pagos"]
        let top = card.frame.minY
        add.tap()
        assertAmount("$220", in: app)
        XCTAssertEqual(card.frame.minY, top, accuracy: 1)
        XCTAssertFalse(app.textFields["monto"].exists)
        XCTAssertFalse(app.staticTexts["cifra-anterior"].exists)
        button("borrar-repetido", in: app).tap()
        assertAmount("$285", in: app)
        XCTAssertEqual(app.staticTexts["cifra-anterior"].label, "Antes decía $340.")
        XCTAssertFalse(app.buttons["borrar-repetido"].exists)
        XCTAssertEqual(app.staticTexts["cifra-anterior"].frame.minY, top + 16, accuracy: 1)
        button("deshacer-correccion", in: app).tap()
        assertAmount("$220", in: app)
        button("deshacer-correccion", in: app).tap()
        assertAmount("$340", in: app)
        XCTAssertFalse(app.buttons["deshacer-correccion"].exists)
        button("no-es-repetido", in: app).tap()
        XCTAssertTrue(app.buttons["borrar-repetido"].waitForNonExistence(timeout: 10))
        assertAmount("$340", in: app)
        XCTAssertEqual(card.frame.minY, top, accuracy: 1)
        XCTAssertEqual(card.frame.maxY - button("anotar-faltante", in: app).frame.maxY, 16, accuracy: 1)
    }

    func testCleanHomeAndUnreadNotice() {
        let app = XCUIApplication()
        app.launchArguments = ["-centavo-demo", "-centavo-sin-animaciones", "-monthlyBudget", "8000",
                               "-AppleLanguages", "(es-MX)", "-AppleLocale", "es_MX"]
        app.launch()
        XCTAssertTrue(app.staticTexts["hoy-puedes-gastar"].waitForExistence(timeout: 15))
        for id in ["anotar-faltante", "borrar-repetido", "pendiente-anotar", "deshacer-correccion"] {
            XCTAssertFalse(app.buttons[id].exists)
        }
        XCTAssertFalse(app.staticTexts["cifra-anterior"].exists)
        app.launchArguments.append("-centavo-pendientes")
        app.launch()
        button("pendiente-anotar", in: app).tap()
        let amount = app.textFields["monto"]
        XCTAssertTrue(amount.waitForExistence(timeout: 10))
        XCTAssertEqual(app.textFields["comercio"].value as? String, "Cafetería")
        app.buttons["hoja-cancelar"].tap()
        XCTAssertTrue(app.buttons["pendiente-anotar"].waitForExistence(timeout: 10))
    }

    func testEnglishLargestTypeHasDistinctVoiceOverLabels() {
        let app = launch(english: true, large: true)
        let add = button("anotar-faltante", in: app)
        let delete = button("borrar-repetido", in: app)
        let card = app.descendants(matching: .any)["tarjeta-pagos"]
        // With the panel just entering the viewport, the action should start within
        // a little over half a screen, even at AX5 on the closed Duo.
        let window = app.windows.firstMatch.frame
        XCTAssertLessThanOrEqual(add.frame.minY - card.frame.minY, window.height * 0.55)
        XCTAssertTrue(add.label.contains("Taxi") && add.label.contains("120"))
        XCTAssertTrue(delete.label.contains("Café") && delete.label.contains("65"))
        XCTAssertTrue(delete.label.contains("Delete"))
        XCTAssertLessThanOrEqual(add.frame.maxY, delete.frame.minY)
        XCTAssertLessThanOrEqual(delete.frame.maxX, app.windows.firstMatch.frame.width)
        XCTAssertGreaterThanOrEqual(delete.frame.minX, 0)
    }
}
