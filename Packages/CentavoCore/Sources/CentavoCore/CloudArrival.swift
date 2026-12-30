import Foundation

/// Whether iCloud has finished bringing the expenses down (2026-12-26, CI-1). A restore made
/// before it ends replaces only what already arrived: the rest comes down later, next to the
/// restored ones, and every expense shows twice.
///
/// Fed with what iCloud says (`CloudImport`). When it says nothing, that is an answer of its own,
/// `unknown`: it used to count as finished, and the restore went ahead without a word.
public struct CloudArrival: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        /// There is no iCloud on this phone: nothing to wait for.
        case noCloud
        case coming
        case done
        /// iCloud is on and doesn't say (no network, full, a failure): whoever restores decides.
        case unknown
    }

    /// Between two of its rounds there is a moment with nothing running: a first download can come in several.
    public static let settle: TimeInterval = 5
    /// Without a word for this long, it can't be known.
    public static let silence: TimeInterval = 60
    /// A round under way takes as long as it takes; one that never ends doesn't hold a restore for good.
    public static let stuck: TimeInterval = 10 * 60

    private var lastWord: Date
    private var syncs = false
    private var imported = false
    private var running: Set<UUID> = []

    public init(since: Date) {
        lastWord = since
    }

    /// iCloud got ready on this phone, or couldn't.
    public mutating func setUp(succeeded: Bool, at now: Date) {
        if succeeded { syncs = true }
        lastWord = now
    }

    /// A round of bringing things down.
    public mutating func round(_ id: UUID, ended: Bool, succeeded: Bool, at now: Date) {
        syncs = true
        lastWord = now
        guard ended else { running.insert(id); return }
        running.remove(id)
        // One that failed after another that worked may have left some without coming down.
        imported = succeeded
    }

    /// `hasAccount`: someone is signed in to iCloud on this phone.
    public func state(hasAccount: Bool, now: Date) -> State {
        guard syncs || hasAccount else { return .noCloud }
        // A clock set back doesn't make it wait for the time it lost.
        let quiet = max(0, now.timeIntervalSince(lastWord))
        if !running.isEmpty { return quiet < Self.stuck ? .coming : .unknown }
        if imported { return quiet < Self.settle ? .coming : .done }
        return quiet < Self.silence ? .coming : .unknown
    }
}

/// What to do with a backup found on a phone that is just starting (2026-12-26, CI-1).
public enum NewPhoneRecovery: Equatable, Sendable {
    case wait
    /// It can't be known whether iCloud finished: say so, and let the person decide.
    case ask
    /// The expenses came down by themselves. They may be newer than the backup, so it never goes
    /// over them: only what iCloud doesn't bring, where there is nothing.
    case fillTheRest
    /// There is something here, and far less than in the backup: neither is dropped without a word.
    case compare
    case restore

    public static func decide(cloud: CloudArrival.State, expensesHere: Int, inBackup: Int = 0, anyway: Bool = false) -> NewPhoneRecovery {
        switch cloud {
        case .coming: return .wait
        case .unknown where !anyway: return .ask
        case .unknown, .done, .noCloud: 
            guard expensesHere > 0 else { return .restore }
            return expensesHere * 2 < inBackup ? .compare : .fillTheRest
        }
    }
}
