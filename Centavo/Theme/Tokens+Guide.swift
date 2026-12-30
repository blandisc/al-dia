import SwiftUI

extension Theme.Motion {
    enum Story {
        /// The old story's words fade out fast…
        static let leave: Animation = .easeOut(duration: 0.12)
        /// …and the new ones fade in once they are gone, so the two never overlap.
        static let arrive: Animation = .easeOut(duration: 0.25).delay(0.12)
    }
}

extension AnyTransition {
    /// One story into the next (welcome and news): out first, then in; never both at once.
    static var storyChange: AnyTransition {
        .asymmetric(insertion: .opacity.animation(Theme.Motion.Story.arrive),
                    removal: .opacity.animation(Theme.Motion.Story.leave))
    }
}

extension Theme.Motion {
    /// GS-1 waits for most of a preview. Long cards can be taller than the viewport.
    enum Guide {
        static let previewVisibility = 0.7
        static let cardVisibility = 0.3
        static let previewDelay = Duration.milliseconds(850)
        static let cardDelay = Duration.milliseconds(360)
        static let tap = Duration.milliseconds(380)
    }
}

extension Theme.Size {
    /// Fit BackupArt's original canvas to the actual card width.
    static let guideBackupRatio: CGFloat = 342 / 206
}

extension Theme {
    /// Blue text on the guide panel and red on the raised day card, both ≥ 4.5:1.
    static let guideBank = Color(hex: 0x79AEF5)
    static let guideOver = Color(hex: 0xE57969)
}
