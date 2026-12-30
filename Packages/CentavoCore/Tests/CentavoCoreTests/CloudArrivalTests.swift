import Foundation
import XCTest
@testable import CentavoCore

/// Restaurar espera a que iCloud termine; si no se sabe, se dice (2026-12-26, CI-1).
final class CloudArrivalTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_798_300_000)
    private func at(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }

    func testWithoutICloudThereIsNothingToWaitFor() {
        let arrival = CloudArrival(since: start)
        XCTAssertEqual(arrival.state(hasAccount: false, now: at(0)), .noCloud)
    }

    /// Antes de la primera noticia de iCloud, antes se restauraba sin esperar ni avisar.
    func testBeforeTheFirstWordItWaitsAndThenItSaysItDoesNotKnow() {
        let arrival = CloudArrival(since: start)
        XCTAssertEqual(arrival.state(hasAccount: true, now: at(1)), .coming)
        XCTAssertEqual(arrival.state(hasAccount: true, now: at(CloudArrival.silence)), .unknown)
        XCTAssertEqual(arrival.state(hasAccount: true, now: at(-500)), .coming, "un reloj atrasado")
    }

    func testItIsDoneOnlyWhenTheLastRoundEndedAWhileAgo() {
        var arrival = CloudArrival(since: start)
        let a = UUID(), b = UUID()
        arrival.setUp(succeeded: true, at: at(1))
        arrival.round(a, ended: false, succeeded: false, at: at(2))
        XCTAssertEqual(arrival.state(hasAccount: true, now: at(300)), .coming)
        arrival.round(a, ended: true, succeeded: true, at: at(301))
        XCTAssertEqual(arrival.state(hasAccount: true, now: at(302)), .coming, "puede venir otra tanda")
        arrival.round(b, ended: false, succeeded: false, at: at(303))
        XCTAssertEqual(arrival.state(hasAccount: true, now: at(320)), .coming)
        arrival.round(b, ended: true, succeeded: true, at: at(321))
        XCTAssertEqual(arrival.state(hasAccount: true, now: at(330)), .done)
    }

    func testARoundThatFailedOrNeverEndsIsNotDone() {
        var failed = CloudArrival(since: start)
        let a = UUID()
        failed.round(a, ended: false, succeeded: false, at: at(1))
        failed.round(a, ended: true, succeeded: false, at: at(2))
        XCTAssertEqual(failed.state(hasAccount: true, now: at(10)), .coming)
        XCTAssertEqual(failed.state(hasAccount: true, now: at(90)), .unknown)
        var stuck = CloudArrival(since: start)
        stuck.round(a, ended: false, succeeded: false, at: at(1))
        XCTAssertEqual(stuck.state(hasAccount: true, now: at(2 + CloudArrival.stuck)), .unknown)
    }

    /// La primera tanda bajó y la segunda se cayó: falta algo, no «terminó» (revisión independiente).
    func testARoundThatFailsAfterAnotherThatWorkedIsNotDone() {
        let start = Date(timeIntervalSince1970: 1_000), one = UUID(), two = UUID()
        var arrival = CloudArrival(since: start)
        arrival.round(one, ended: true, succeeded: true, at: start + 1)
        arrival.round(two, ended: false, succeeded: false, at: start + 2)
        arrival.round(two, ended: true, succeeded: false, at: start + 3)
        XCTAssertEqual(arrival.state(hasAccount: true, now: start + 20), .coming)
        XCTAssertEqual(arrival.state(hasAccount: true, now: start + 100), .unknown)
        arrival.round(two, ended: true, succeeded: true, at: start + 110)
        XCTAssertEqual(arrival.state(hasAccount: true, now: start + 120), .done)
    }

    func testAPhoneThatCouldNotGetReadyIsNotTakenForDone() {
        var arrival = CloudArrival(since: start)
        arrival.setUp(succeeded: false, at: at(1))
        XCTAssertEqual(arrival.state(hasAccount: false, now: at(90)), .noCloud)
        XCTAssertEqual(arrival.state(hasAccount: true, now: at(90)), .unknown)
    }

    /// El respaldo puede ser más viejo que lo que trajo iCloud: nunca se pone encima.
    func testABackupNeverGoesOverWhatICloudBrought() {
        for state in [CloudArrival.State.done, .noCloud] {
            XCTAssertEqual(NewPhoneRecovery.decide(cloud: state, expensesHere: 0), .restore)
            XCTAssertEqual(NewPhoneRecovery.decide(cloud: state, expensesHere: 3), .fillTheRest)
            XCTAssertEqual(NewPhoneRecovery.decide(cloud: state, expensesHere: 780, inBackup: 800), .fillTheRest)
            // Un pago de Wallet recién llegado no se queda con el lugar de 800 gastos, ni ellos con el suyo.
            XCTAssertEqual(NewPhoneRecovery.decide(cloud: state, expensesHere: 1, inBackup: 800), .compare)
        }
        XCTAssertEqual(NewPhoneRecovery.decide(cloud: .coming, expensesHere: 0, anyway: true), .wait)
        XCTAssertEqual(NewPhoneRecovery.decide(cloud: .unknown, expensesHere: 0), .ask)
        XCTAssertEqual(NewPhoneRecovery.decide(cloud: .unknown, expensesHere: 0, anyway: true), .restore)
        XCTAssertEqual(NewPhoneRecovery.decide(cloud: .unknown, expensesHere: 2, anyway: true), .fillTheRest)
    }
}
