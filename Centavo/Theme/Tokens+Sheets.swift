import SwiftUI

extension Theme.Space {
    /// 3 pt. Extra gap between the lines of a paragraph in the Wallet guide (`lineSpacing`).
    static let guideLine: CGFloat = 3
}

extension Theme.Size {
    /// Scaled. The height of every tile of «Pagos y categorías» (as wide as the expense sheet's,
    /// `categoryGridMinimum`: three across): a symbol and two lines of name.
    static let catalogTileHeight: CGFloat = 84
    /// The width of «Cuándo»'s calendar card on wide screens (open Duo, iPad): a month, no more.
    static let calendarCard: CGFloat = 380
    /// Its height: the title and six weeks of the month, none cut (a popover sizes to the
    /// picker's smaller ideal and dropped the last week).
    static let calendarCardHeight: CGFloat = 440
    /// «Recuperar mis gastos» before it is measured: its words, the key and a button.
    static let recoverSheet: CGFloat = 440
}

extension Theme.Size {
    /// The key whose teeth are the month's bars (`KeyMonth`): how long it is at most, its ring, the
    /// hole in it, its shaft and how tall its tallest tooth is.
    static let keyLength: CGFloat = 380
    static let keyRing: CGFloat = 104
    /// Room for it in «Respaldo», while a backup is made.
    static let backupKey: CGFloat = 132
    static let keyRingShare: CGFloat = 0.6
    static let keyHoleShare: CGFloat = 0.3
    static let keyShaft: CGFloat = 17
    static let keyTeeth: CGFloat = 44
    /// Between the ring and the first tooth, and what the shaft goes past the last one.
    static let keyNeck: CGFloat = 18
    static let keyTip: CGFloat = 8
    /// How far under the middle: its teeth are only on top.
    static let keyDrop: CGFloat = 12
    /// Degrees it leans while it is on its way.
    static let keyTilt: CGFloat = 9
    /// The line of brass left on the ground when the teeth lie down.
    static let keyLine: CGFloat = 3
    /// How much wider the month may get on its way to «Hoy» with its numbers in sight.
    static let axisStretch: CGFloat = 0.06
    /// The least a piece is drawn at, so none disappears halfway.
    static let keyLeast: CGFloat = 0.01
    /// How much of its ring goes as it becomes the month.
    static let keyRingGives: CGFloat = 0.7
    /// How late the last tooth lies down, and the last day grows, against the first.
    static let keyLag: CGFloat = 0.35
    static let keyDayLag: CGFloat = 2.2
}

extension Theme.Motion {
    /// The key that comes, opens and becomes the month (`KeyMonth`, 2026-12-26).
    enum Key {
        /// Seconds of its own clock: when it is full of brass, when it turns and is level, when its
        /// teeth lie down and are the month's cells, when its days begin and how long they take.
        static let filled: CGFloat = 0.45
        static let turns: CGFloat = 0.25
        static let turned: CGFloat = 0.75
        static let lies: CGFloat = 0.95
        static let laid: CGFloat = 1.75
        /// Its ring and its shaft are gone by then, before the teeth get to where they were.
        static let ironGone: CGFloat = 1.2
        static let grows: CGFloat = 1.4
        static let growing: CGFloat = 1.2
        /// How much faster it closes, from the month to the key (`KeyMonth.closes`).
        static let closes: CGFloat = 1.6
        /// The month is seen before it closes, however little a backup takes.
        static let beforeClosing: Double = 1.4
        /// How often iCloud is asked whether the backup is up: at first, and once it is taking long.
        static let asks: Double = 1
        static let laterAsks: Double = 5
        static let firstAsks = 60
        /// «Subiendo» for longer than this is said to be taking long, and it can be tried again.
        static let slowAfter: Double = 60
        /// Drawings worked out for each second of it; what is between two is filled in.
        static let steps: Double = 30
        /// What it says comes in once the teeth are down, and its expenses are counted with the days.
        static let says: Double = 1.4
        static let saying: Double = 0.4
        static let counting: Double = 1.2
        static let countSteps = 24
        /// In «Novedades», seconds for one light before it opens.
        static let newsBeat: Double = 2.2
        /// Light over it while it comes.
        static let shine: Double = 2.2
        /// Seconds from one light to the next: close together at first, then now and then, so a wait of
        /// minutes costs next to nothing. And how many of the first ones there are.
        static let shines: Double = 3.6
        static let laterShines: Double = 14
        /// Over the days while they are put in place.
        static let gleams: Double = 2.8
        /// Its sheet is up by then.
        static let sheetUp: Double = 0.4
        /// What was on screen fading out, and then «Hoy» coming in.
        static let hushes: Double = 0.15
        static let clears: Double = 0.25
        /// Before the month gets to its place, when what is under it begins to come in: it has gone by.
        static let passes: Double = 0.15
        static let firstShines = 6
        /// Before the first one: the sheet is still going up.
        static let beforeShine: Double = 0.6
        /// The month going from the sheet to its place in «Hoy», and how long it waits for that place.
        static let landing: Double = 0.55
        /// How much of what is left of the key it still takes: it is already in «Hoy».
        static let hurry: Double = 0.5
        static let landingWait: Double = 0.8
        static let landingLook: Double = 0.03
        static let letGo: Double = 0.2
    }
}

extension Theme.Size {
    /// The budget sheet's drawing of «Se acumula» / «Se reparte» (`AllowanceExplainer`): its whole
    /// height, a day's column, and the least a share is drawn at.
    static let explainerHeight: CGFloat = 132
    static let explainerBars: CGFloat = 70
    static let explainerSliver: CGFloat = 3
}

extension Theme.Motion {
    /// The budget sheet's example: today spends, then what was left over goes on. Once.
    enum Explainer {
        /// Seconds before each step: time to read the one before.
        static let beat: Double = 0.7
        /// A column filling or growing: smooth, no bounce.
        static let fill: Animation = .smooth(duration: 0.8)
    }
}

extension Theme.Motion {
    /// «Restaurar un respaldo» asked by the welcome (Ajustes › Respaldo diario opened by itself).
    enum Restore {
        /// Seconds after «Respaldo diario» appears before the file picker is asked for: the
        /// Ajustes sheet rising and the push into it are done by then. Asked during them, UIKit
        /// dropped the picker (2026-11-19).
        static let afterArrival: Double = 0.7
        /// Seconds between turning a stuck picker flag off and on again, so SwiftUI sees both.
        static let pickerReset: Double = 0.1
        /// «Hoy» is left alone this long before the one question about the backup's password.
        static let beforeAsking = Duration.seconds(6)
        /// «Seguir esperando» waits at least this many looks before asking again.
        static let leastLooks = 15
        /// Between looks for expenses that iCloud brings under the welcome.
        static let expensesLook = Duration.seconds(2)
        /// For the sheet to say it before the expenses are written, which takes the main thread.
        static let beforeWriting = Duration.milliseconds(50)
    }
}
