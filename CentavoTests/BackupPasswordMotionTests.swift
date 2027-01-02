@testable import Centavo
import XCTest
import SwiftUI

/// Render the actual clip at 60 Hz. Sampling the clock alone missed a panel
/// that grew above the button and left the space empty until the last frames.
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

    // One column through the card. Red is Where, green is the tapped row,
    // blue the fields and white the following section. Inspecting pixels also
    // catches a fade, a moving mask or a field painted outside its window.
    @MainActor private func checkFrame(_ frame: PasswordTravel.Frame, opening: Bool,
                                     changing: Bool, row: CGFloat, width: CGFloat, saving: Bool = false) throws {
        let actions: CGFloat = saving ? frame.actions : (changing ? 1 : 0)
        let panel = VStack(spacing: 0) {
            BackupPasswordPanel(room: frame.room, actions: actions, open: opening) {
                Color(.sRGB, red: 1, green: 0, blue: 0).frame(height: row)
                Color(.sRGB, red: 0, green: 1, blue: 0).frame(height: row)
            } saved: {
                Color(.sRGB, red: 1, green: 1, blue: 0).frame(height: row)
                Color(.sRGB, red: 0, green: 1, blue: 0).frame(height: row)
            } fields: {
                Color(.sRGB, red: 0, green: 0, blue: 1).frame(height: row * 4)
            }
            Color.clear.frame(height: row)
        }
        .background(Color.white)
        let image = try XCTUnwrap(ImageRenderer(content: panel.frame(width: width)).cgImage)
        let top = row * (2 + 2 * actions)
        let edge = top + frame.room * row * 4
        XCTAssertEqual(CGFloat(image.height), edge + row, accuracy: 1)
        let rgb = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let strip = try XCTUnwrap(CGContext(data: nil, width: 1, height: image.height, bitsPerComponent: 8,
                                            bytesPerRow: 4, space: rgb,
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        strip.draw(image, in: CGRect(x: -image.width / 2, y: 0, width: image.width, height: image.height))
        let bytes = try XCTUnwrap(strip.data).assumingMemoryBound(to: UInt8.self)
        for y in 0..<image.height where abs(CGFloat(y) + 0.5 - edge) > 1 && y < image.height - 1 {
            let offset = y * 4
            let pixel = Int(bytes[offset]) << 16 | Int(bytes[offset + 1]) << 8 | Int(bytes[offset + 2])
            let expected: Int
            if CGFloat(y) < top {
                expected = [0xff0000, 0x00ff00, 0xffff00, 0x00ff00][y / Int(row)]
            } else {
                expected = CGFloat(y) < edge ? 0x0000ff : 0xffffff
            }
            if pixel != expected {
                XCTFail("y=\(y), top=\(top), edge=\(edge), got \(String(pixel, radix: 16)), expected \(String(expected, radix: 16))")
                return
            }
        }
    }

    @MainActor func testRoundTripAtSixtyFramesPerSecond() throws {
        let opening = PasswordTravel(start: 0, origin: 0, opening: true)
        let closing = PasswordTravel(start: 0, origin: 1, opening: false)
        let last = Int(ceil(Theme.Motion.foldSeconds * 60))
        var previousOpen: CGFloat = 0
        var previousClose: CGFloat = 1
        for tick in 0...last {
            let time = Double(tick) / 60
            let up = opening.frame(at: time)
            let down = closing.frame(at: time)
            for (frame, opens) in [(up, true), (down, false)] {
                XCTAssertTrue((0...1).contains(frame.room))
                XCTAssertEqual(frame.actions, 1)
                for changing in [false, true] {
                    try checkFrame(frame, opening: opens, changing: changing, row: 74, width: 334)
                    try checkFrame(frame, opening: opens, changing: changing, row: 152, width: 620)
                }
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
        XCTAssertEqual(opening.frame(at: Theme.Motion.foldSeconds / 2).room, 0.5)
    }

    @MainActor func testFirstSaveClosesBeforeShowingActions() throws {
        let save = try XCTUnwrap(PasswordTravel.starting(at: 0, from: nil, opening: false, still: false, saved: true))
        var previous = save.frame(at: 0)
        XCTAssertEqual(previous.room, 1)
        XCTAssertEqual(previous.actions, 0)
        for tick in 1...Int(ceil(2 * Theme.Motion.foldSeconds * 60)) {
            let frame = save.frame(at: Double(tick) / 60)
            XCTAssertTrue((0...1).contains(frame.room))
            XCTAssertTrue((0...1).contains(frame.actions))
            XCTAssertEqual(frame.actions * frame.room, 0)
            XCTAssertLessThanOrEqual(frame.room, previous.room)
            XCTAssertGreaterThanOrEqual(frame.actions, previous.actions)
            try checkFrame(frame, opening: false, changing: false, row: 74, width: 334, saving: true)
            previous = frame
        }
        XCTAssertTrue(previous.finished)
        XCTAssertEqual(previous.actions, 1)
    }

    @MainActor func testReversingKeepsTheCurrentHeightAndOpacity() throws {
        var travel = PasswordTravel(start: 0, origin: 0, opening: true)
        for time in [0.22, 0.29, 0.49, 0.65] {
            let position = travel.position(at: time)
            XCTAssertGreaterThan(position, 0)
            XCTAssertLessThan(position, 1)
            let before = travel.frame(at: time)
            travel = try XCTUnwrap(PasswordTravel.starting(at: time, from: travel, opening: !travel.opening, still: false))
            let after = travel.frame(at: time)
            XCTAssertEqual(before.room, after.room)
            XCTAssertEqual(before.actions, after.actions)
            try checkFrame(before, opening: !travel.opening, changing: false, row: 74, width: 334)
            try checkFrame(after, opening: travel.opening, changing: false, row: 74, width: 334)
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
