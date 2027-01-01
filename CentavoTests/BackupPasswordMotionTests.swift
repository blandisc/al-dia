@testable import Centavo
import XCTest
import SwiftUI

/// Samples the same clock as the row. The recording still has to check how Form
/// lays out the rows below it and how the keyboard changes the visible region.
final class BackupPasswordMotionTests: XCTestCase {
    @MainActor func testPasswordRowsMatchFormInsetsAndGrowWithContent() {
        // Compare against the 44 pt controls and 15 pt insets in the adjacent Form.
        for heights: [CGFloat] in [[44, 44], [44, 44, 44, 44], [68, 72, 90]] {
            let card = BackupPasswordRows {
                ForEach(heights.indices, id: \.self) { index in
                    if index > 0 { Divider() }
                    Color.clear.frame(height: heights[index])
                }
            }
            let host = UIHostingController(rootView: card)
            let size = host.sizeThatFits(in: CGSize(width: 334, height: 2_000))
            let expected = heights.reduce(0, +) + CGFloat(heights.count) * 30
            // Each real divider occupies up to one point.
            XCTAssertGreaterThanOrEqual(size.height, expected)
            XCTAssertLessThanOrEqual(size.height, expected + CGFloat(heights.count - 1))
        }
    }

    func testRoundTripAtSixtyFramesPerSecond() {
        let opening = PasswordTravel(start: 0, origin: 0, opening: true)
        let closing = PasswordTravel(start: 0, origin: 1, opening: false)
        let last = Int(ceil(Theme.Motion.foldSeconds * 60))
        var previousOpen = 0.0
        var previousClose = 1.0
        for tick in 0...last {
            let time = Double(tick) / 60
            let up = PasswordTravel.Frame(position: opening.position(at: time))
            let down = PasswordTravel.Frame(position: closing.position(at: time))
            for frame in [up, down] {
                XCTAssertTrue((0...1).contains(frame.room))
                XCTAssertTrue((0...1).contains(frame.fields))
                XCTAssertTrue((0...1).contains(frame.options))
                XCTAssertEqual(frame.fields * frame.options, 0, "Two labels at frame \(tick)")
            }
            XCTAssertGreaterThanOrEqual(up.room, previousOpen)
            XCTAssertLessThanOrEqual(down.room, previousClose)
            previousOpen = up.room
            previousClose = down.room
        }
        XCTAssertEqual(previousOpen, 1)
        XCTAssertEqual(previousClose, 0)
        XCTAssertEqual(closing.position(at: Double(last - 1) / 60), 0)
        XCTAssertLessThan(opening.position(at: Double(last - 1) / 60), 1)
        let half = PasswordTravel.Frame(position: 0.5)
        XCTAssertGreaterThan(half.fields, 0)
        XCTAssertLessThan(half.fields, half.room)
    }

    func testReversingKeepsTheCurrentHeightAndOpacity() throws {
        var travel = PasswordTravel(start: 0, origin: 0, opening: true)
        for time in [0.22, 0.29, 0.49, 0.65] {
            let position = travel.position(at: time)
            XCTAssertGreaterThan(position, 0)
            XCTAssertLessThan(position, 1)
            let before = PasswordTravel.Frame(position: position)
            travel = try XCTUnwrap(PasswordTravel.starting(at: time, from: travel, opening: !travel.opening, still: false))
            let after = PasswordTravel.Frame(position: travel.position(at: time))
            XCTAssertEqual(before.room, after.room)
            XCTAssertEqual(before.options, after.options)
            XCTAssertEqual(before.fields, after.fields)
            let next = travel.position(at: time + 1.0 / 60)
            if travel.opening { XCTAssertGreaterThan(next, position) }
            else { XCTAssertLessThan(next, position) }
        }
    }

    func testReducedMotionAlsoStopsAnInterruptedTrip() {
        let opening = PasswordTravel(start: 0, origin: 0, opening: true)
        XCTAssertNil(PasswordTravel.starting(at: 0, from: nil, opening: true, still: true))
        XCTAssertNil(PasswordTravel.starting(at: 0.2, from: opening, opening: false, still: true))
    }
}
