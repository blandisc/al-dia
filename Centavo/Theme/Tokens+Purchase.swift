import SwiftUI

extension Theme {
    /// Motion and keypad breakpoints in aprobado/compra.html.
    enum Purchase {
        /// «Cerrar» centered on «spendiem.» when the bar is on the side (iPhone Duo).
        static let closeBeside: CGFloat = 27
        /// The answer shrinks this much before it takes a second line.
        static let tightest: CGFloat = 0.82
        /// How much the side buttons dim while trying a price.
        static let aside = 0.72
        /// The line under the price leaves this share of a figure open on each side of a comma.
        static let commaAir: CGFloat = 0.32
        static let shine = Animation.easeInOut(duration: 1.15)
        /// The two lines take turns: one leaves before the other arrives, so their letters never overlap.
        static let leave = Animation.easeOut(duration: 0.11)
        static let arrive = Animation.easeInOut(duration: 0.19).delay(0.11)
        static let cross = Animation.linear(duration: 0.12)
        static let move = Animation.easeInOut(duration: 0.4)
        static let flight = Animation.easeInOut(duration: 0.188)
        static let phase = Animation.linear(duration: 0.4)
        static let roll = brake(0.32)
        static let type = Animation.timingCurve(0.33, 1, 0.67, 1, duration: 0.235)
        static func brake(_ duration: Double) -> Animation {
            .timingCurve(1 / 3, 1, 2 / 3, 1, duration: duration)
        }
        static func wave(_ index: Int) -> Animation { brake(0.195).delay(Double(index) * 0.018) }
        static let shade = Color(hex: 0x000000)
        static let gleam = Color(hex: 0xFFE4A2)
        static let short: CGFloat = 744
        static let medium: CGFloat = 815
        static let pad: CGFloat = 302
        static let mediumPad: CGFloat = 205
        static let shortPad: CGFloat = 158
        static let widePad: CGFloat = 420
        static let swipe: CGFloat = 60
    }
}
