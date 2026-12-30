import UserNotifications
import XCTest
@testable import Centavo

/// Al tocar «Mañana se cobra…» la app se cerraba: le decía a iOS «ya terminé» fuera del hilo principal, y iOS lo exige ahí
/// (2026-12-26).
@MainActor
final class ChargeNoticeTapTests: XCTestCase {
    /// iOS es quien hace estos avisos; aquí se arman vacíos.
    private func blank() throws -> NSCoder {
        let empty = NSKeyedArchiver(requiringSecureCoding: false)
        empty.finishEncoding()
        let coder = try NSKeyedUnarchiver(forReadingFrom: empty.encodedData)
        coder.requiresSecureCoding = false
        return coder
    }

    private func notice() throws -> UNNotification {
        let one = try XCTUnwrap(UNNotification(coder: try blank()))
        one.setValue(UNNotificationRequest(identifier: "prueba", content: UNMutableNotificationContent(), trigger: nil), forKey: "request")
        return one
    }

    func testATapEndsOnTheMainThread() async throws {
        let center = UNUserNotificationCenter.current(), its = try XCTUnwrap(center.delegate), done = expectation(description: "terminó")
        let response = try XCTUnwrap(UNNotificationResponse(coder: try blank()))
        response.setValue(try notice(), forKey: "notification")
        response.setValue(UNNotificationDismissActionIdentifier, forKey: "actionIdentifier")
        its.userNotificationCenter?(center, didReceive: response) {
            XCTAssertTrue(Thread.isMainThread, "terminó fuera del hilo principal: iOS cierra la app")
            done.fulfill()
        }
        await fulfillment(of: [done], timeout: 5)
    }

    func testShowingOneEndsOnTheMainThread() async throws {
        let center = UNUserNotificationCenter.current(), its = try XCTUnwrap(center.delegate), done = expectation(description: "terminó")
        its.userNotificationCenter?(center, willPresent: try notice()) { options in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual(options, [.banner, .list, .sound])
            done.fulfill()
        }
        await fulfillment(of: [done], timeout: 5)
    }
}
