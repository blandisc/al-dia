import XCTest
@testable import Centavo

/// Tercera ronda (2026-11-18): la guía vuelve al paso en que ibas, solo dentro de la misma
/// configuración.
final class GuiaTutorialRondaTresTests: XCTestCase {
    func testSameSessionReopensOnTheSavedStep() {
        XCTAssertEqual(GuideResume.step(saved: 4, savedSession: 100, session: 100, count: 8), 4)
        XCTAssertEqual(GuideResume.step(saved: 0, savedSession: 100, session: 100, count: 8), 0)
    }

    func testANewSetupStartsOnStepOne() {
        // Another session, none, or nothing saved: from the beginning.
        XCTAssertNil(GuideResume.step(saved: 4, savedSession: 100, session: 200, count: 8))
        XCTAssertNil(GuideResume.step(saved: 4, savedSession: 0, session: 0, count: 8))
        XCTAssertNil(GuideResume.step(saved: nil, savedSession: 100, session: 100, count: 8))
    }

    func testAStepThatNoLongerExistsIsIgnored() {
        // Saved on iOS 26 (8 steps), reopened with 7.
        XCTAssertNil(GuideResume.step(saved: 7, savedSession: 100, session: 100, count: 7))
        XCTAssertNil(GuideResume.step(saved: -1, savedSession: 100, session: 100, count: 7))
    }

    func testSaveKeepsTheSessionAndStaysOutOfTheBackup() throws {
        let name = "GuiaTutorialRondaTresTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(123.0, forKey: CaptureArrival.sessionKey)
        GuideResume.save(3, defaults: defaults)
        let saved = defaults.object(forKey: GuideResume.stepKey) as? Int
        XCTAssertEqual(GuideResume.step(saved: saved,
                                        savedSession: defaults.double(forKey: GuideResume.sessionKey),
                                        session: defaults.double(forKey: CaptureArrival.sessionKey),
                                        count: 8), 3)
        XCTAssertEqual(defaults.object(forKey: GuideResume.versionKey) as? Bool, ShortcutsVersion.isIOS27)
        XCTAssertTrue(GuideResume.stepKey.hasPrefix("respaldo."))
        XCTAssertTrue(GuideResume.sessionKey.hasPrefix("respaldo."))
        GuideResume.clear(defaults: defaults)
        XCTAssertNil(defaults.object(forKey: GuideResume.stepKey))
        XCTAssertNil(defaults.object(forKey: GuideResume.sessionKey))
        XCTAssertEqual(defaults.double(forKey: CaptureArrival.sessionKey), 123.0)
    }

    func testSharingIsOnlyAHintInThisSessionAndCanBeCancelled() throws {
        let name = "share-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertTrue(GuideResume.shareKey.hasPrefix("respaldo.esteIPhone."))
        XCTAssertFalse(GuideResume.noteShare(true, defaults: defaults))
        defaults.set(123.0, forKey: CaptureArrival.sessionKey)
        XCTAssertTrue(GuideResume.noteShare(true, defaults: defaults))
        XCTAssertNil(defaults.object(forKey: CaptureArrival.dateKey))
        XCTAssertFalse(GuideResume.noteShare(false, defaults: defaults))
        GuideResume.noteShare(true, defaults: defaults)
        defaults.set(124.0, forKey: CaptureArrival.sessionKey)
        XCTAssertFalse(GuideResume.sharedThisSession(defaults: defaults))
    }

    /// A window that never came is remembered on this iPhone only; one that floats forgets it.
    func testAWindowThatNeverFloatedIsRememberedUntilItDoes() throws {
        let suite = "guia-no-flota-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertFalse(GuideFloating.failed(defaults: defaults))
        GuideFloating.remember(floated: false, defaults: defaults)
        XCTAssertTrue(GuideFloating.failed(defaults: defaults))
        GuideFloating.remember(floated: true, defaults: defaults)
        XCTAssertFalse(GuideFloating.failed(defaults: defaults))
        XCTAssertTrue(GuideFloating.failedKey.hasPrefix("respaldo.esteIPhone."))
    }
}
