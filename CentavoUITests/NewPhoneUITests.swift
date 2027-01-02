import XCTest

/// Cambiar de iPhone (2026-12-26, CI-1): sus pantallas, y el camino completo con una carpeta de la Mac
/// en lugar de iCloud. Se piden a mano:
/// - `TEST_RUNNER_CENTAVO_CI1=es` (o `en`): una captura de cada pantalla.
/// - `TEST_RUNNER_CENTAVO_NUBE=<carpeta>`, con la app recién instalada: `testTheOldIPhone` deja ahí un
///   respaldo; después, con la app y el llavero borrados, `testTheNewIPhone` lo recupera.
@MainActor
final class NewPhoneUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private var english: Bool { env["CENTAVO_CI1"] == "en" }

    override func setUp() async throws { continueAfterFailure = false }

    private func open(_ extra: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = extra + (english ? ["-AppleLanguages", "(en-US)", "-AppleLocale", "en_US"] : ["-AppleLanguages", "(es-MX)", "-AppleLocale", "es_MX"])
        if extra.contains("-centavo-demo") || extra.contains("-centavo-empty") {
            app.launchArguments += ["-monthlyBudget", ""]
        }
        app.launch()
        return app
    }

    private func snap(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "\(name)-\(english ? "en" : "es")"
        shot.lifetime = .keepAlways
        add(shot)
    }

    @discardableResult
    private func need(_ element: XCUIElement, _ message: String, timeout: TimeInterval = 20) -> XCUIElement {
        if !element.waitForExistence(timeout: timeout) { snap("fallo"); XCTFail(message) }
        return element
    }

    // MARK: Pantallas

    private func screens(prefix: String, extra: [String] = []) throws {
        try XCTSkipIf(env["CENTAVO_CI1"] == nil, "Se pide con CENTAVO_CI1")
        continueAfterFailure = true
        for (index, state) in ["encontrado", "abriendo", "llave", "icloud", "no-se-sabe", "contrasena", "otra-vez", "fallo", "distinto"].enumerated() {
            let app = open(["-centavo-empty", "-centavo-onboarding", "-centavo-dibujos-quietos", "-centavo-iphone-nuevo", state] + extra)
            let recover = need(app.buttons["bienvenida-siguiente"], "No abrió la bienvenida")
            need(app.staticTexts["bienvenida-respaldo"], "No dice que hay respaldo")
            sleep(2)
            if index == 0 { snap("\(prefix)1-bienvenida"); continue }
            recover.tap()
            need(app.staticTexts["recuperar-titulo"], "No abrió la hoja: \(state)")
            sleep(1)
            snap("\(prefix)2-recuperar-\(state)")
        }
        var app = open(["-centavo-demo", "-centavo-icloud", "bajando"] + extra)
        let coming = app.descendants(matching: .any)["aviso-bajando"].firstMatch
        need(coming, "«Hoy» no dice que siguen bajando")
        if prefix.isEmpty { XCTAssertLessThan(coming.frame.maxY, app.windows.firstMatch.frame.midY, "Se ve sin deslizar, junto a la cifra") }
        sleep(1)
        snap("\(prefix)3-hoy-bajando")
        app = open(["-centavo-empty", "-centavo-icloud", "bajando"] + extra)
        need(app.descendants(matching: .any)["aviso-bajando"].firstMatch, "Sin gastos todavía, no dice que siguen bajando")
        sleep(1)
        snap("\(prefix)3-hoy-bajando-vacio")
        app = open(["-centavo-demo", "-centavo-iphone-nuevo", "llave"] + extra)
        need(app.buttons["recuperar-otro"], "«Hoy» no deja elegir otro").tap()
        need(app.buttons["respaldo-elegir-otro"], "«Elegir otro respaldo» no abre la lista")
        app = open(["-centavo-demo", "-centavo-iphone-nuevo", "encontrado"] + extra)
        need(app.staticTexts["recuperar-titulo"], "«Hoy» no ofrece el respaldo")
        sleep(1)
        snap("\(prefix)3-hoy-ofrece")
        app = open(["-centavo-demo", "-centavo-pregunta-contrasena"] + extra)
        need(app.alerts.firstMatch, "No pregunta por la contraseña")
        sleep(1)
        snap("\(prefix)3-hoy-contrasena")
        app = openBackupSample(extra)
        sleep(1)
        snap("\(prefix)4-respaldo")
        app.swipeUp()
        sleep(1)
        snap("\(prefix)4-respaldo-abajo")
        // Con letra grande queda más abajo de lo que se deslizó; con la normal, a la vista.
        for _ in 0..<4 where !app.buttons["respaldo-anteriores"].isHittable { app.swipeUp() }
        app.buttons["respaldo-anteriores"].tap()
        need(app.buttons["respaldo-dia"].firstMatch, "No salió la lista de respaldos")
        sleep(1)
        snap("\(prefix)5-anteriores")
    }

    private func openBackupSample(_ extra: [String]) -> XCUIApplication {
        let app = open(["-centavo-demo", "-centavo-respaldo-ejemplo", "-centavo-automatizacion"] + extra)
        let surface = app.windows.firstMatch
        app.buttons[english ? "More" : "Más"].firstMatch.tap()
        // Con letra grande queda más abajo en el menú.
        let settings = app.buttons[english ? "Settings" : "Ajustes"]
        for _ in 0..<5 where !(settings.waitForExistence(timeout: 2) && settings.isHittable) { surface.swipeUp() }
        need(settings, "No abrió el menú").tap()
        let backup = app.buttons["ajustes-respaldo"]
        for _ in 0..<8 where !(backup.waitForExistence(timeout: 1) && backup.isHittable) { surface.swipeUp() }
        backup.tap()
        need(app.buttons["respaldo-propia"], "No abrió Respaldo")
        return app
    }

    private func assertStill(_ element: XCUIElement, at frame: CGRect,
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.exists, element.identifier, file: file, line: line)
        XCTAssertFalse(frame.isEmpty, element.identifier, file: file, line: line)
        XCTAssertEqual(element.frame.minX, frame.minX, file: file, line: line)
        XCTAssertEqual(element.frame.minY, frame.minY, file: file, line: line)
        XCTAssertEqual(element.frame.size, frame.size, file: file, line: line)
    }

    func testBackupPasswordRoundTrip() {
        let app = openBackupSample([])
        let own = app.buttons["respaldo-propia"]
        let first = app.secureTextFields["respaldo-contrasena"]
        let again = app.secureTextFields["respaldo-repite"]
        let cancel = app.buttons["respaldo-sin-contrasena"]
        let folder = app.buttons["respaldo-carpeta"]
        let above = app.buttons["respaldo-ahora"]
        let surface = app.windows.firstMatch
        for _ in 0..<4 where !own.isHittable { surface.swipeUp() }
        // Leave room to tap Cancel without XCTest scrolling the page to reach it.
        // From the margin: a slow drag that starts on the button can press it.
        let start = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: own.frame.midY / surface.frame.height))
        let target = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.4))
        if start.screenPoint.y > target.screenPoint.y {
            start.press(forDuration: 0.1, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        // It once filled half the screen with no words (2027-01-01): one line.
        XCTAssertLessThan(above.frame.height, 90)
        XCTAssertGreaterThan(above.frame.width, above.frame.height * 3)
        let top = above.frame.minY
        let closed = folder.frame
        let trigger = own.frame
        XCTAssertLessThanOrEqual(closed.maxY, trigger.minY)
        XCTAssertFalse(first.exists || again.exists)
        own.tap()
        need(cancel, "No ofreció seguir sin contraseña")
        XCTAssertTrue(first.exists && again.exists)
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        assertStill(own, at: trigger)
        assertStill(folder, at: closed)
        XCTAssertGreaterThan(first.frame.minY, own.frame.maxY)
        XCTAssertEqual(above.frame.minY, top, accuracy: 1)
        // The accessibility frames can cover just the text. Measure between centres
        // to include the 15 pt on both sides of the divider, even on the last action.
        let save = need(app.buttons["respaldo-guardar-contrasena"], "No apareció Guardar contraseña")
        let rows = [first, again, save, cancel]
        // The rows open with an animation: measure them once they have arrived.
        var arrived = CGRect.null
        for _ in 0..<20 where arrived != cancel.frame {
            arrived = cancel.frame
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.25))
        }
        for (upper, lower) in zip(rows, rows.dropFirst()) {
            XCTAssertGreaterThanOrEqual(lower.frame.midY - upper.frame.midY, 74, "\(lower.identifier) \(rows.map(\.frame))")
            XCTAssertLessThanOrEqual(upper.frame.maxY, lower.frame.minY)
        }
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5))
        assertStill(own, at: trigger)
        XCTAssertFalse(first.exists || again.exists || cancel.exists)
        XCTAssertEqual(above.frame.minY, top, accuracy: 1)
        assertStill(folder, at: closed)

        // The second field used to have no focus binding.
        own.tap()
        need(again, "No volvió a abrir los campos").tap()
        need(app.keyboards.firstMatch, "No abrió el teclado")
        for _ in 0..<4 where !cancel.isHittable { surface.swipeUp() }
        cancel.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        need(own, "No se cerró con el teclado abierto")
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5))
        XCTAssertFalse(first.exists || again.exists)
    }

    /// With the keyboard up, «Guardar contraseña» can sit behind it: Return goes to the second field and then saves.
    func testReturnKeySavesTheNewPassword() {
        let app = openBackupSample([])
        let own = app.buttons["respaldo-propia"]
        for _ in 0..<4 where !own.isHittable { app.windows.firstMatch.swipeUp() }
        own.tap()
        let first = need(app.secureTextFields["respaldo-contrasena"], "No abrió la contraseña")
        first.tap()
        need(app.keyboards.firstMatch, "No abrió el teclado")
        first.typeText("prueba-123\n")
        app.secureTextFields["respaldo-repite"].typeText("prueba-123\n")
        XCTAssertTrue(first.waitForNonExistence(timeout: 8), "Retorno no guardó")
        need(app.buttons["respaldo-cambiar-contrasena"], "No quedó guardada")
    }

    func testPasswordAnchorAtLargestText() {
        checkPasswordAnchor(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"],
                            changing: false)
    }

    func testChangePasswordAnchor() {
        checkPasswordAnchor(extra: ["-centavo-con-contrasena"], changing: true)
    }

    func testChangePasswordAnchorAtLargestText() {
        checkPasswordAnchor(extra: ["-centavo-con-contrasena", "-UIPreferredContentSizeCategoryName",
                                    "UICTContentSizeCategoryAccessibilityXXXL"], changing: true)
    }

    private func checkPasswordAnchor(extra: [String], changing: Bool) {
        let app = openBackupSample(extra)
        let button = app.buttons[changing ? "respaldo-cambiar-contrasena" : "respaldo-propia"]
        for _ in 0..<8 where !button.isHittable { app.windows.firstMatch.swipeUp(velocity: .slow) }
        XCTAssertTrue(button.isHittable)
        let folder = app.buttons["respaldo-carpeta"]
        let whereFrame = folder.frame
        let trigger = button.frame
        button.tap()
        let first = need(app.secureTextFields["respaldo-contrasena"], "No abrió la contraseña")
        assertStill(folder, at: whereFrame)
        assertStill(button, at: trigger)
        XCTAssertGreaterThan(first.frame.minY, trigger.maxY)
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        snap(changing ? "respaldo-cambiar" : "respaldo-propia-maxima")
        button.tap()
        XCTAssertTrue(first.waitForNonExistence(timeout: 5))
        assertStill(folder, at: whereFrame)
        assertStill(button, at: trigger)
    }

    func testBackupButtonWithLargestText() throws {
        let app = openBackupSample(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        let button = app.buttons["respaldo-ahora"]
        for _ in 0..<8 where !button.isHittable { app.swipeUp() }
        XCTAssertTrue(button.isHittable)
        try app.performAccessibilityAudit(for: .textClipped) { issue in
            issue.element?.identifier != "respaldo-ahora"
        }
        snap("respaldo-letra-maxima")
    }

    /// Cada motivo de un primer respaldo que falló, con el botón que lo resuelve.
    private func reasons(prefix: String, extra: [String] = []) throws {
        try XCTSkipIf(env["CENTAVO_CI1"] == nil, "Se pide con CENTAVO_CI1")
        for (name, opensPassword) in [("folderGone", false), ("notWritten", false), ("keyNotSaved", true),
                                      ("noPassword", true), ("passwordElsewhere", true)] {
            let app = open(["-centavo-demo", "-centavo-respaldo-ejemplo", "-centavo-respaldo-fallo", name] + extra)
            defer { app.terminate() }
            app.buttons[english ? "More" : "Más"].firstMatch.tap()
            let settings = app.buttons[english ? "Settings" : "Ajustes"]
            for _ in 0..<5 where !(settings.waitForExistence(timeout: 2) && settings.isHittable) { app.swipeUp() }
            need(settings, "No abrió el menú").tap()
            let backup = app.buttons["ajustes-respaldo"]
            for _ in 0..<8 where !(backup.waitForExistence(timeout: 1) && backup.isHittable) { app.swipeUp() }
            backup.tap()
            let solve = need(app.buttons["respaldo-resolver"], "Sin botón para \(name)")
            sleep(1)
            snap("\(prefix)motivo-\(name)")
            for _ in 0..<4 where !solve.isHittable { app.swipeUp() }
            let folder = app.buttons["respaldo-carpeta"]
            let distance = solve.frame.minY - folder.frame.minY
            solve.tap()
            sleep(3)
            snap("\(prefix)motivo-\(name)-resuelve")
            if opensPassword {
                XCTAssertTrue(app.secureTextFields["respaldo-contrasena"].exists, "No abrió la contraseña")
                XCTAssertGreaterThan(app.secureTextFields["respaldo-contrasena"].frame.minY, solve.frame.maxY)
                // The keyboard may scroll the entire card, never its individual rows.
                XCTAssertEqual(solve.frame.minY - folder.frame.minY, distance, accuracy: 1)
                XCTAssertTrue(app.keyboards.firstMatch.exists, "No quedó lista para escribir")
            } else {
                XCTAssertFalse(solve.isHittable, "No abrió las carpetas")
            }
        }
    }

    /// Quien eligió otra carpeta: dice cuál es, que no tiene que ser esa, y regresa a la de Spendiem.
    func testAnotherFolderSaysItNeedNotBeThatOne() throws {
        try XCTSkipIf(env["CENTAVO_NUBE"] == nil, "Se pide con CENTAVO_NUBE")
        let app = open(["-centavo-demo", "-centavo-carpeta-elegida", "-centavo-nube", try cloud().path(percentEncoded: false)]
            + (env["CENTAVO_LETRA"] == nil ? [] : large))
        app.buttons[english ? "More" : "Más"].firstMatch.tap()
        let settings = app.buttons[english ? "Settings" : "Ajustes"]
        for _ in 0..<5 where !(settings.waitForExistence(timeout: 2) && settings.isHittable) { app.swipeUp() }
        need(settings, "No abrió el menú").tap()
        let backup = app.buttons["ajustes-respaldo"]
        for _ in 0..<8 where !(backup.waitForExistence(timeout: 1) && backup.isHittable) { app.swipeUp() }
        backup.tap()
        let place = need(app.buttons["respaldo-carpeta"], "Sin «Dónde»")
        let says = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "Downloads", "Spendiem")).firstMatch
        for _ in 0..<4 where !(place.isHittable && says.exists) { app.swipeUp() }
        XCTAssertTrue(says.exists, "No dice que puede ser la de Spendiem")
        sleep(1)
        snap("carpeta-0-elegida")
        place.tap()
        sleep(1)
        snap("carpeta-1-menu")
        app.buttons[english ? "Spendiem’s folder in iCloud" : "La carpeta de Spendiem en iCloud"].firstMatch.tap()
        need(app.alerts.firstMatch, "No preguntó antes de cambiar")
        sleep(1)
        snap("carpeta-2-pregunta")
        app.alerts.buttons[english ? "Use Spendiem’s folder" : "Usar la de Spendiem"].tap()
        sleep(5)
        XCTAssertTrue(place.label.contains("iCloud › Spendiem"), "No regresó a la de Spendiem: \(place.label)")
        snap("carpeta-3-propia")
    }

    /// La carpeta elegida a mano ya no está: dice por qué, da las dos salidas y con la de Spendiem termina a salvo.
    func testAFolderThatIsGoneGoesBackToSpendiems() throws {
        try XCTSkipIf(env["CENTAVO_NUBE"] == nil, "Se pide con CENTAVO_NUBE")
        let app = open(["-centavo-demo", "-centavo-carpeta-elegida", "-centavo-nube", try cloud().path(percentEncoded: false)]
            + (env["CENTAVO_LETRA"] == nil ? [] : large))
        app.buttons[english ? "More" : "Más"].firstMatch.tap()
        let settings = app.buttons[english ? "Settings" : "Ajustes"]
        for _ in 0..<5 where !(settings.waitForExistence(timeout: 2) && settings.isHittable) { app.swipeUp() }
        need(settings, "No abrió el menú").tap()
        let backup = app.buttons["ajustes-respaldo"]
        for _ in 0..<8 where !(backup.waitForExistence(timeout: 1) && backup.isHittable) { app.swipeUp() }
        backup.tap()
        let now = need(app.buttons["respaldo-ahora"], "Sin «Respaldar ahora»")
        // La carpeta vive en la app: se borra desde afuera, como quien la borra en Archivos.
        let apps = URL(filePath: NSHomeDirectory(), directoryHint: .isDirectory).deletingLastPathComponent()
        let picked = try FileManager.default.contentsOfDirectory(at: apps, includingPropertiesForKeys: nil)
            .map { $0.appending(path: "tmp/Downloads", directoryHint: .isDirectory) }
            .filter { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }
        XCTAssertEqual(picked.count, 1, "No se halló la carpeta elegida")
        for folder in picked { try FileManager.default.removeItem(at: folder) }
        for _ in 0..<4 where !now.isHittable { app.swipeUp() }
        now.tap()
        let alert = need(app.alerts.firstMatch, "No avisó que falló")
        sleep(1)
        snap("perdida-0-aviso")
        alert.buttons[english ? "Got it, close" : "Entendido, cerrar"].tap()
        let own = need(app.buttons["respaldo-usar-propia"], "Sin el botón de la de Spendiem")
        XCTAssertEqual(own.label, english ? "Use Spendiem’s folder in iCloud" : "Usar la de Spendiem en iCloud")
        XCTAssertEqual(app.buttons["respaldo-resolver"].label, english ? "Choose another folder" : "Elegir otra carpeta")
        XCTAssertFalse(now.exists, "«Respaldar ahora» volvería a fallar")
        XCTAssertGreaterThan(own.frame.height, 40, "El que lo resuelve es el grande")
        XCTAssertLessThan(own.frame.maxY, app.buttons["respaldo-resolver"].frame.minY + 1, "Lo que resuelve va primero")
        let code = app.staticTexts["respaldo-codigo"]
        XCTAssertTrue(code.label.hasPrefix(english ? "Code " : "Código ") && !code.label.contains("Cocoa"), "Dice el código técnico: \(code.label)")
        sleep(1)
        snap("perdida-1-motivo")
        for _ in 0..<4 where !own.isHittable { app.swipeUp() }
        own.tap()
        let safe = NSPredicate(format: "label == %@", english ? "Your expenses are safe" : "Tus gastos están a salvo")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: safe, object: app.staticTexts["respaldo-estado"])], timeout: 60),
                       .completed, "No terminó a salvo")
        sleep(2)
        snap("perdida-2-a-salvo")
        XCTAssertTrue(app.buttons["respaldo-ahora"].exists, "No regresó «Respaldar ahora»")
        XCTAssertFalse(code.exists, "Se quedó el código")
        let place = app.buttons["respaldo-carpeta"]
        for _ in 0..<4 where !place.isHittable { app.swipeUp() }
        XCTAssertTrue(place.label.contains("iCloud › Spendiem"), "No quedó en la de Spendiem: \(place.label)")
        XCTAssertFalse(files(in: try cloud(), ".spendiem").isEmpty, "No hay respaldo en la de Spendiem")
        snap("perdida-3-donde")
    }

    func testBackupWithoutICloudOffersTheExistingPasswordField() {
        let app = open(["-centavo-demo", "-centavo-respaldo-ejemplo", "-centavo-sin-icloud"])
        app.buttons[english ? "More" : "Más"].firstMatch.tap()
        need(app.buttons[english ? "Settings" : "Ajustes"], "No abrió el menú").tap()
        let backup = app.buttons["ajustes-respaldo"]
        for _ in 0..<8 where !(backup.waitForExistence(timeout: 1) && backup.isHittable) { app.swipeUp() }
        backup.tap()
        let warning = need(app.staticTexts["respaldo-solo-aqui"], "Falta el aviso de la copia")
        XCTAssertEqual(warning.label, english ? "Without iCloud, this backup only opens on this iPhone."
                                              : "Sin iCloud, esta copia solo se abre en este iPhone.")
        snap("respaldo-solo-aqui")
        let put = need(app.buttons["respaldo-poner-contrasena"], "Falta poner contraseña")
        let field = need(app.secureTextFields["respaldo-contrasena"], "Sin iCloud debe abrir ya desplegado")
        XCTAssertGreaterThan(put.frame.minY, app.buttons["respaldo-carpeta"].frame.maxY)
        XCTAssertGreaterThan(field.frame.minY, put.frame.maxY)
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        put.tap()
        need(app.secureTextFields["respaldo-contrasena"], "No abrió la contraseña")
        need(app.keyboards.firstMatch, "No quedó lista para escribir")
    }

    /// Sin iCloud, lo que resuelve es elegir carpeta, y nada ofrece una que no existe.
    func testALostFolderWithoutICloud() throws {
        try XCTSkipIf(env["CENTAVO_CI1"] == nil, "Se pide con CENTAVO_CI1")
        let app = open(["-centavo-demo", "-centavo-carpeta-elegida", "-centavo-respaldo-ejemplo", "-centavo-sin-icloud",
                        "-centavo-con-contrasena", "-centavo-respaldo-fallo", "folderGone"])
        app.buttons[english ? "More" : "Más"].firstMatch.tap()
        let settings = app.buttons[english ? "Settings" : "Ajustes"]
        for _ in 0..<5 where !(settings.waitForExistence(timeout: 2) && settings.isHittable) { app.swipeUp() }
        need(settings, "No abrió el menú").tap()
        let backup = app.buttons["ajustes-respaldo"]
        for _ in 0..<8 where !(backup.waitForExistence(timeout: 1) && backup.isHittable) { app.swipeUp() }
        backup.tap()
        XCTAssertEqual(need(app.buttons["respaldo-resolver"], "Sin botón").label, english ? "Choose folder" : "Elegir carpeta")
        XCTAssertFalse(app.buttons["respaldo-poner-contrasena"].exists)
        XCTAssertFalse(app.buttons["respaldo-usar-propia"].exists || app.buttons["respaldo-ahora"].exists, "Ofrece algo que no sirve")
        XCTAssertFalse(app.staticTexts["respaldo-ultimo"].label.contains("iCloud"), app.staticTexts["respaldo-ultimo"].label)
        sleep(1)
        snap("sin-icloud")
    }

    func testWhyABackupFailed() throws { try reasons(prefix: "") }
    func testWhyABackupFailedWithLargeText() throws { try reasons(prefix: "letra-", extra: large) }

    private let large = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]

    func testScreens() throws { try screens(prefix: "") }
    func testScreensWithLargeText() throws {
        try screens(prefix: "letra-", extra: large)
    }

    /// Para grabarlo en video: el ejemplo de «Cambiar de iPhone» en la hoja de novedades.
    func testItsNews() throws {
        try XCTSkipIf(env["CENTAVO_CAMINO"] == nil, "Se pide con CENTAVO_CAMINO")
        let app = open(["-centavo-demo", "-centavo-novedades"])
        need(app.staticTexts["novedades-titulo"], "No salió la hoja de novedades")
        need(app.buttons["novedad-cambiar-de-iphone"], "No está entre las tres")
        sleep(2)
        snap("novedad-llave")
        sleep(5)
        snap("novedad-mes")
    }

    /// Para grabarlo en video: la llave viene en camino, llega, y sus dientes son el mes de «Hoy».
    /// `CENTAVO_LLAVE_TARDA`: cuántas veces la busca antes (cada 3 s); 0, ya estaba.
    func testTheKeyBecomesTheMonth() throws {
        try XCTSkipIf(env["CENTAVO_CAMINO"] == nil, "Se pide con CENTAVO_CAMINO")
        let app = open(["-centavo-empty", "-centavo-onboarding", "-centavo-iphone-nuevo", "camino", "-centavo-llave-tarda", env["CENTAVO_LLAVE_TARDA"] ?? "2"]
            + (env["CENTAVO_CAMINO"] == "quieto" ? ["-centavo-dibujos-quietos"] : [])
            + (env["CENTAVO_CAMINO"] == "pocos" ? ["-centavo-pocos-gastos"] : [])
            + (env["CENTAVO_LETRA"] == nil ? [] : large))
        need(app.staticTexts["bienvenida-respaldo"], "No encontró el respaldo")
        sleep(3)
        app.buttons["bienvenida-siguiente"].tap()
        need(app.descendants(matching: .any)["codigo-del-mes"].firstMatch, "No llegó a «Hoy»", timeout: 60)
        XCTAssertTrue(app.staticTexts["recuperar-titulo"].waitForNonExistence(timeout: 20), "Se quedó la hoja")
        sleep(3)
        snap("camino-hoy")
        XCTAssertTrue(app.descendants(matching: .any)["codigo-del-mes"].firstMatch.isHittable, "El mes no quedó en su lugar")
    }

    /// Para grabarlo en video: un respaldo se prepara, sube y llega. `CENTAVO_SUBE`: segundos que tarda en subir;
    /// con «-espera», iCloud no lo manda; con «-quieto», sin movimiento.
    func testABackupGoesUp() throws {
        try XCTSkipIf(env["CENTAVO_SUBE"] == nil || env["CENTAVO_NUBE"] == nil, "Se pide con CENTAVO_SUBE y CENTAVO_NUBE")
        let asked = env["CENTAVO_SUBE"] ?? "", waits = asked.contains("espera")
        let app = open(["-centavo-demo", "-centavo-nube", try cloud().path(percentEncoded: false), "-centavo-sube", asked.components(separatedBy: "-")[0]]
            + (waits ? ["-centavo-sube-espera"] : []) + (asked.contains("falla") ? ["-centavo-sube-falla"] : []) + (asked.contains("quieto") ? ["-centavo-dibujos-quietos"] : [])
            + (env["CENTAVO_LETRA"] == nil ? [] : large))
        // Con el Duo abierto, los gestos solo mueven algo sobre la ventana (`FlowTests.surface`).
        let surface = env["CENTAVO_ABIERTO"] == nil ? app : app.windows.firstMatch
        app.buttons[english ? "More" : "Más"].firstMatch.tap()
        let settings = app.buttons[english ? "Settings" : "Ajustes"]
        for _ in 0..<5 where !(settings.waitForExistence(timeout: 2) && settings.isHittable) { surface.swipeUp() }
        need(settings, "No abrió el menú").tap()
        let backup = app.buttons["ajustes-respaldo"]
        for _ in 0..<8 where !(backup.waitForExistence(timeout: 1) && backup.isHittable) { surface.swipeUp() }
        backup.tap()
        let now = need(app.buttons["respaldo-ahora"], "Sin «Respaldar ahora»")
        sleep(2)
        snap("sube-0-antes")
        for _ in 0..<4 where !now.isHittable { surface.swipeUp() }
        let before = now.frame
        let below = app.buttons["respaldo-carpeta"]
        let whereBefore = below.frame
        now.tap()
        usleep(900_000)
        assertStill(now, at: before)
        assertStill(below, at: whereBefore)
        snap("sube-1-preparando")
        sleep(3)
        snap("sube-2-subiendo")
        assertStill(now, at: before)
        assertStill(below, at: whereBefore)
        let title = app.staticTexts["respaldo-estado"]
        // Apagado mientras sube; encendido si falló, si espera internet y al terminar.
        XCTAssertEqual(now.isEnabled, waits || asked.contains("falla"), "«Respaldar ahora» a media subida: \(title.label)")
        if asked.contains("falla") {
            XCTAssertNotEqual(title.label, english ? "Your expenses are safe" : "Tus gastos están a salvo", "Dijo a salvo sin estar arriba")
            XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", english ? "couldn" : "no pudo subir")).firstMatch.exists, "No dice que falló")
        }
        if waits {
            XCTAssertEqual(title.label, english ? "Not in iCloud yet" : "Falta subirlo a iCloud")
        } else {
            let done = NSPredicate(format: "label == %@", english ? "Your expenses are safe" : "Tus gastos están a salvo")
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: done, object: title)], timeout: 60), .completed, "No dijo que llegó")
            sleep(2)
            XCTAssertTrue(now.isEnabled, "No se volvió a encender")
            assertStill(now, at: before)
            assertStill(below, at: whereBefore)
            snap("sube-3-listo")
        }
        surface.swipeUp()
        sleep(1)
        snap("sube-4-abajo")
        let place = app.buttons["respaldo-carpeta"]
        for _ in 0..<4 where !place.isHittable { surface.swipeDown(velocity: .slow) }
        XCTAssertTrue(place.isHittable, "No se alcanza «Dónde»")
        place.tap()
        sleep(1)
        snap("sube-5-donde")
    }

    /// iCloud dice que lo está mandando y nunca acaba (dueño, 2026-12-31): la pantalla lo dice y deja volver a intentarlo.
    /// Se pide con `CENTAVO_NUBE`; tarda un poco más de un minuto.
    func testABackupThatNeverFinishesGoingUpCanBeTriedAgain() throws {
        let app = open(["-centavo-demo", "-centavo-nube", try cloud().path(percentEncoded: false), "-centavo-sube", "900"])
        let surface = app.windows.firstMatch
        if !app.buttons["respaldo-ahora"].waitForExistence(timeout: 5) {
            app.buttons["Más"].firstMatch.tap()
            let settings = app.buttons["Ajustes"]
            for _ in 0..<5 where !(settings.waitForExistence(timeout: 2) && settings.isHittable) { surface.swipeUp() }
            settings.tap()
            let backup = app.buttons["ajustes-respaldo"]
            for _ in 0..<8 where !(backup.waitForExistence(timeout: 1) && backup.isHittable) { surface.swipeUp() }
            backup.tap()
        }
        let now = need(app.buttons["respaldo-ahora"], "Sin «Respaldar ahora»")
        now.tap()
        sleep(6)
        XCTAssertFalse(now.isEnabled)
        let lit = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: now)
        XCTAssertEqual(XCTWaiter.wait(for: [lit], timeout: 80), .completed, "«Respaldar ahora» se quedó apagado")
        sleep(2)
        snap("sube-tarda")
        XCTAssertEqual(app.staticTexts["respaldo-estado"].label, "Falta subirlo a iCloud")
        now.tap()
        sleep(6)
        XCTAssertEqual(app.staticTexts["respaldo-estado"].label, "Subiendo a iCloud", "No volvió a intentarlo")
    }

    // MARK: De un iPhone a otro

    private func cloud() throws -> URL {
        try XCTSkipIf(env["CENTAVO_NUBE"] == nil, "Se pide con CENTAVO_NUBE")
        return URL(filePath: env["CENTAVO_NUBE"] ?? "", directoryHint: .isDirectory)
    }

    private func files(in folder: URL, _ ending: String) -> [String] {
        (FileManager.default.enumerator(atPath: folder.path(percentEncoded: false))?.allObjects as? [String] ?? []).filter { $0.hasSuffix(ending) }
    }

    private func rows(_ app: XCUIApplication, _ name: String) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", name))
    }

    func testTheOldIPhone() throws {
        let cloud = try cloud(), arguments = ["-centavo-nube", cloud.path(percentEncoded: false)]
        let app = open(arguments)
        let next = need(app.buttons["bienvenida-siguiente"], "No abrió la bienvenida: la app no está recién instalada")
        XCTAssertFalse(app.staticTexts["bienvenida-respaldo"].waitForExistence(timeout: 5), "Sin respaldo no ofrece uno")
        let budget = app.textFields["bienvenida-presupuesto"]
        for _ in 0..<4 where !budget.exists { next.tap(); _ = budget.waitForExistence(timeout: 4) }
        need(budget, "No llegó al presupuesto").tap()
        budget.typeText("9000")
        let later = app.buttons["bienvenida-despues"]
        for _ in 0..<4 where !later.exists { next.tap(); _ = later.waitForExistence(timeout: 4) }
        need(later, "No llegó a Wallet").tap()
        need(app.buttons["bienvenida-guia"], "No llegó al final")
        next.tap()
        XCTAssertTrue(next.waitForNonExistence(timeout: 10), "No se fue la bienvenida")
        sleep(3)   // «Hoy» termina de aparecer: antes, «+» existe pero todavía no se ve
        for (name, amount) in [("Panadería", "120"), ("Farmacia", "340")] {
            need(app.buttons["Anotar gasto"].firstMatch, "No abrió «Hoy»").tap()
            need(app.textFields["monto"], "No abrió la hoja del gasto").tap()
            app.textFields["monto"].typeText(amount)
            app.textFields["comercio"].tap()
            app.textFields["comercio"].typeText(name)
            app.buttons["hoja-guardar"].tap()
            need(rows(app, name).firstMatch, "No quedó \(name)")
        }
        XCUIDevice.shared.press(.home)
        sleep(2)
        app.terminate()
        // El respaldo del día se hace solo al abrir, sin configurar nada.
        let again = open(arguments)
        need(rows(again, "Panadería").firstMatch, "No está el gasto")
        for _ in 0..<40 where files(in: cloud, ".spendiem").isEmpty { sleep(1) }
        snap("viejo-hoy")
        XCTAssertEqual(files(in: cloud, ".spendiem").count, 1, "No se hizo solo el respaldo del día")
    }

    func testTheNewIPhone() throws {
        let cloud = try cloud(), arguments = ["-centavo-nube", cloud.path(percentEncoded: false)]
        // La llave todavía no llega, si así se pidió.
        let late = env["CENTAVO_LLAVE"] == "tarde"
        let keys = files(in: cloud, ".llave").map { cloud.appending(path: $0) }
        XCTAssertFalse(keys.isEmpty, "No hay llave en la nube")
        let away = URL.temporaryDirectory.appending(path: "llaves-\(UUID().uuidString)")
        if late {
            try FileManager.default.createDirectory(at: away, withIntermediateDirectories: true)
            for key in keys { try FileManager.default.moveItem(at: key, to: away.appending(path: key.lastPathComponent)) }
        }
        let app = open(arguments + (env["CENTAVO_CIERRA"].map { ["-centavo-restaurar-cierra", $0] } ?? []))
        need(app.staticTexts["bienvenida-respaldo"], "No encontró el respaldo")
        snap("nuevo-1-bienvenida")
        app.buttons["bienvenida-siguiente"].tap()
        if late {
            need(app.staticTexts["Esperando a iCloud"], "No dice que espera a iCloud")
            sleep(4)
            snap("nuevo-2-falta-la-llave")
            for key in keys { try FileManager.default.moveItem(at: away.appending(path: key.lastPathComponent), to: key) }
        }
        var home = app
        if env["CENTAVO_CIERRA"] != nil {
            XCTAssertTrue(app.wait(for: .notRunning, timeout: 30), "No se cerró a la mitad")
            home = open(arguments)
            sleep(3)
            snap("nuevo-3-al-abrir-otra-vez")
            let understood = need(home.buttons["Entendido, cerrar"], "No avisa lo que pasó con la restauración")
            let undone = home.alerts["No se terminó de restaurar"].exists
            understood.tap()
            if undone {
                snap("nuevo-4-como-estaba")
                XCTAssertFalse(rows(home, "Panadería").firstMatch.exists, "Quedó una mezcla")
                need(home.buttons["bienvenida-siguiente"], "No regresó a la bienvenida").tap()
            }
        }
        for name in ["Panadería", "Farmacia"] {
            need(rows(home, name).firstMatch, "No regresó \(name)", timeout: 40)
            XCTAssertEqual(rows(home, name).count, 1, "\(name) salió repetido")
        }
        XCTAssertFalse(home.buttons["bienvenida-siguiente"].exists, "Se quedó la bienvenida")
        sleep(2)
        snap("nuevo-5-hoy")
    }
}
