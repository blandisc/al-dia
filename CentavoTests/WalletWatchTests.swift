import AppIntents
import CentavoCore
import XCTest
@testable import Centavo

final class WalletWatchTests: XCTestCase {
    func testOnlyLocalSavesCountEvenAfterDeletingThem() throws {
        let suite = "WalletWatchTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date(timeIntervalSinceReferenceDate: 783_000_000)
        func last() -> Date? { CaptureArrival.date(defaults.double(forKey: WalletWatch.lastArrivalKey)) }
        XCTAssertNil(last())
        WalletWatch.noteArrival(now, defaults: defaults)
        WalletWatch.noteArrival(now.addingTimeInterval(-3600), defaults: defaults)
        XCTAssertEqual(last(), now)
        XCTAssertEqual(CaptureArrival.health(lastCapture: last(), session: 0, first: 0, now: now), .recent(now))
        XCTAssertFalse(DailyBackup.Settings.isOurs(WalletWatch.lastArrivalKey))
    }

    // Installed automations refer to the app and these exact action parameters.
    func testInstalledWalletActionsStillAcceptTheirInputs() {
        XCTAssertEqual(Bundle.main.bundleIdentifier, "com.blandisc.centavo")
        // Se escribe directo: por «key path» Swift lee antes de escribir, y un dato obligatorio sin valor detiene la app.
        let expense = LogExpenseIntent()
        expense.amount = "125"
        for value in ["A", nil] as [String?] {
            expense.merchant = value
            expense.card = value
            XCTAssertEqual(expense.merchant, value)
            XCTAssertEqual(expense.card, value)
        }
        XCTAssertEqual(expense.amount, "125")
        let wallet = LogWalletNoticeIntent()
        wallet.notice = "125"
        for value in ["A", nil] as [String?] {
            wallet.subtitle = value
            XCTAssertEqual(wallet.subtitle, value)
        }
        XCTAssertEqual(wallet.notice, "125")
    }

    /// Review the workflow of a new signed iPhone export before changing ShortcutFile.digest.
    func testOnlyTheReviewedExportIsAvailable() throws {
        XCTAssertEqual(ShortcutFile.name, "Registrar aviso de Wallet")
        XCTAssertNil(ShortcutFile.checked(nil))
        // El atajo no viene en el repositorio público. Si viene pero no es el revisado, sí falla.
        try XCTSkipIf(Bundle.main.url(forResource: ShortcutFile.name, withExtension: "shortcut") == nil, "Esta copia no trae el atajo")
        let original = try XCTUnwrap(ShortcutFile.bundled)
        var data = try Data(contentsOf: original)
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        data.removeLast()
        try data.write(to: file)
        XCTAssertNil(ShortcutFile.checked(file))
    }

    func testEmptyTransactionDoesNotHideTheFirstPayment() throws {
        let suite = "EmptyTransaction-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        UnreadNotice.note("", always: true, defaults: defaults)
        let empty = try XCTUnwrap(UnreadNotice.pending(defaults: defaults).first)
        XCTAssertNil(empty.prefill(primary: "MXN").merchant)
        UnreadNotice.note("Banco azul\nMXN 1.2.3", always: true, defaults: defaults)
        UnreadNotice.remove(Set([empty.id]), defaults: defaults)
        XCTAssertEqual(UnreadNotice.pending(defaults: defaults).map(\.display), ["Banco azul MXN 1.2.3"])
        XCTAssertFalse(CaptureArrival.walletKnown(defaults: defaults))
    }
}
