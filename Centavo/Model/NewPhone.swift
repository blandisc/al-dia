import CentavoCore
import Foundation
import Observation
import SwiftData

/// A phone that starts with nothing, and what the same iCloud account has for it (2026-12-26, CI-1).
/// The expenses come down by themselves; the backup is for what doesn't, or for when none do. It
/// opens with the key in iCloud: nobody types a password unless the backup is from before.
@MainActor @Observable
final class NewPhone {
    #if DEBUG
    static let shared = NewPhone(world: DemoData.newPhoneWalk ?? World())
    #else
    static let shared = NewPhone()
    #endif

    /// Since when this phone is waiting for what it had; gone once it has it, or started from zero.
    /// Of this phone alone, like everything under «respaldo.».
    nonisolated static let pendingKey = "respaldo.esteIPhone.pendiente"

    /// When this phone wrote its first backup while it was still waiting: from that day on, the files
    /// may be its own and say nothing of what it had.
    nonisolated static let firstKey = "respaldo.esteIPhone.primero"
    /// The last «Ahora no» to something that was on its way: not asked again that day.
    nonisolated static let laterKey = "respaldo.esteIPhone.despues"

    enum Step: Hashable {
        case idle, opening
        /// The backup is here and its key still comes from iCloud.
        case waitingForKey
        /// iCloud is still bringing the expenses: restoring now would write them twice.
        case waitingForCloud
        /// It can't be known whether iCloud finished: the person decides.
        case asking
        case needsPassword(wrong: Bool)
        /// What is here isn't what the backup has: the person looks at both in «Respaldo».
        case differs(here: Int, inBackup: Int)
        case failed(String)
        case done
    }

    /// What it asks outside, so the tests answer in its place.
    struct World {
        var newest: @Sendable (_ since: Date?) -> URL? = { DailyBackup.newestInOwnCloud(since: $0) }
        /// iCloud Drive already said which files there are: before that, none is not an answer.
        var hasListed: @MainActor () -> Bool = { CloudNudge.shared.hasListed }
        /// Whether the backups go to the folder that a new phone sees empty at first.
        var usesOwnCloud: @MainActor () -> Bool = { UserDefaults.standard.data(forKey: DailyBackup.folderKey) == nil }
        var open: @Sendable (URL, String?) throws -> (payload: BackupPayload, secret: String) = { try DailyBackup.open($0, password: $1) }
        var cloud: @MainActor () -> CloudArrival.State = { CloudImport.state }
        var password: () -> String? = { BackupPassword.read() }
        var adopt: (String) -> Bool = { DailyBackup.adopt($0) }
        var restore: @MainActor (BackupPayload, ModelContext, String, () -> Bool) async throws -> Void = { payload, context, secret, isStill in
            try await DailyBackup.restoreKeepingCopy(payload, in: context, password: secret, isStill: isStill)
        }
        var fill: @MainActor (BackupPayload) throws -> Void = { try DailyBackup.fillTheRest(from: $0) }
        var pause: @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
        /// Before the expenses are written: the screen gets to say it.
        var draw: @MainActor () async -> Void = { try? await Task.sleep(for: Theme.Motion.Restore.beforeWriting) }
        var defaults: UserDefaults = .standard
    }

    private(set) var step = Step.idle
    /// The newest backup in Spendiem's iCloud, and its day.
    private(set) var found: URL?
    /// It is being written: nobody leaves halfway.
    private(set) var isRestoring = false
    /// What the backup has, once it opened: its month and how many expenses.
    private(set) var brings: BroughtMonth?
    /// iCloud is bringing the expenses of a new phone: «Hoy» says so.
    private(set) var isArriving = false
    /// iCloud finished without any expense and there is a backup: «Hoy» offers it.
    var offersBackup = false
    /// «¿Guardar la contraseña de tu respaldo en tu iCloud?» is waiting or up (`RecoveryWatch`).
    var asksPassword = false

    @ObservationIgnored private let world: World
    /// What the person already answered, so no question comes twice.
    @ObservationIgnored private var typed: String?
    @ObservationIgnored private var saidAnyway = false
    @ObservationIgnored private var settling = false

    init(world: World = World()) { self.world = world }

    var foundDay: Date? { found.flatMap { BackupRetention.day(of: $0.lastPathComponent) }.flatMap(DailyBackup.date(ofDay:)) }
    /// «Tu respaldo de hoy está en tu iCloud.», over the button that brings it.
    var foundText: String? {
        guard let when = foundWhen else { return nil }
        return String(localized: "Tu respaldo \(when) está en tu iCloud.", comment: "«Tu respaldo de hoy está…» or «Tu respaldo del 24 de diciembre está…»")
    }

    /// Over the welcome's button, in one line.
    var foundLine: String? { foundWhen.map { String(localized: "Encontramos tu respaldo \($0)", comment: "«Encontramos tu respaldo de hoy» or «Encontramos tu respaldo del 24 de diciembre»") } }

    private var foundWhen: String? {
        guard let day = foundDay else { return nil }
        if AppClock.isToday(day) { return String(localized: "de hoy") }
        let date = day.formatted(.dateTime.day().month(.wide).locale(.current).sayingYear(of: day))
        return String(localized: "del \(date)")
    }
    var isPending: Bool { world.defaults.object(forKey: Self.pendingKey) != nil }
    /// Something is being put in place: nothing else closes the screen that shows it.
    var isBusy: Bool { step != .idle && step != .done }

    private static let look = Duration.seconds(3), blink = Duration.seconds(1)
    /// «Seguir esperando» waits this many blinks before asking again.
    private static let patience = 20
    /// How many looks at a folder that iCloud may not have listed yet.
    private static let listing = 20

    /// While the welcome is up: iCloud may take a while to show what it has.
    func lookForBackup() async {
        #if DEBUG
        if let sample = DemoData.newPhone { (found, step) = sample; return }
        #endif
        guard Store.syncsBudget else { return }
        CloudNudge.shared.start()
        while found == nil, !Task.isCancelled {
            await find()
            if found == nil { try? await world.pause(Self.look) }
        }
    }

    private func find() async {
        let newest = world.newest, since = world.defaults.object(forKey: Self.firstKey) as? Date
        found = await Task.detached(priority: .userInitiated) { newest(since) }.value
    }

    /// «Recuperar mis gastos». Waits by itself for the key and for iCloud, and stops at what only the
    /// person can answer. Nothing changes until everything is here.
    /// `waits`: «Seguir esperando», so not knowing isn't asked again at once.
    func recover(in context: ModelContext, password new: String? = nil, anyway: Bool = false, waits: Bool = false) async {
        guard let found else { return }
        if let new { typed = new }
        if anyway { saidAnyway = true }
        if waits { saidAnyway = false }
        step = .opening
        brings = nil
        do {
            let (payload, secret) = try await open(found, password: typed ?? world.password())
            brings = BroughtMonth(payload)
            var goesAhead = saidAnyway, blinks = waits ? Self.patience : 0
            while true {
                try Task.checkCancellation()
                let here = try context.fetchCount(FetchDescriptor<Expense>())
                switch NewPhoneRecovery.decide(cloud: world.cloud(), expensesHere: here, inBackup: payload.expenses.count, anyway: goesAhead) {
                case .wait:
                    // What iCloud says from now on counts again.
                    goesAhead = false
                    step = .waitingForCloud
                    try await world.pause(Self.blink)
                    continue
                case .ask:
                    guard blinks <= 0 else {
                        blinks -= 1
                        step = .waitingForCloud
                        try await world.pause(Self.blink)
                        continue
                    }
                    step = .asking
                    return
                case .fillTheRest: try world.fill(payload)
                case .compare:
                    step = .differs(here: here, inBackup: payload.expenses.count)
                    return
                case .restore:
                    step = .opening
                    isRestoring = true
                    defer { isRestoring = false }
                    await world.draw()
                    let cloud = world.cloud
                    do {
                        try await world.restore(payload, context, secret) {
                            cloud() != .coming && (try? context.fetchCount(FetchDescriptor<Expense>())) == here
                        }
                    } catch DailyBackup.Failure.cloudMoved { continue }
                    DailyBackup.noteRestored(defaults: world.defaults)
                }
                break
            }
            _ = world.adopt(secret)
            finish()
            step = .done
        } catch is CancellationError {
            step = .idle
        } catch DailyBackup.Failure.unreadable(.wrongPassword) {
            step = .needsPassword(wrong: new != nil)
            typed = nil
        } catch {
            step = .failed((error as? DailyBackup.Failure).map { String(localized: $0.localizedStringResource) }
                           ?? String(localized: "Algo falló al guardar. No se cambió nada."))
        }
    }

    /// The key may take minutes to come down: asked again until it is here.
    private func open(_ url: URL, password: String?) async throws -> (payload: BackupPayload, secret: String) {
        let open = world.open
        while true {
            try Task.checkCancellation()
            do { return try await Task.detached(priority: .userInitiated) { try open(url, password) }.value } catch DailyBackup.Failure.keyOnItsWay {
                step = .waitingForKey
                try await world.pause(Self.look)
            }
        }
    }

    /// Left without recovering: nothing was changed. Over «Hoy», «Ahora no» to the offer itself is an
    /// answer (the backup stays in «Respaldo»); to something on its way, it is for today.
    func leave(now: Date = AppClock.now) {
        if offersBackup {
            if step == .idle { finish() } else { world.defaults.set(now, forKey: Self.laterKey) }
            offersBackup = false
        }
        (typed, saidAnyway) = (nil, false)
        step = .idle
    }

    /// «Empezar de cero», or it already has what it had.
    func finish() {
        world.defaults.removeObject(forKey: Self.pendingKey)
        typed = nil
        isArriving = false
        offersBackup = false
    }

    // MARK: The backup of a phone that is still waiting

    /// How long a new phone waits before writing its first backup: iCloud may still have to show the
    /// ones there are, and one of its own on top would pass for them (independent review, 2026-12-26).
    static let firstWait: TimeInterval = 60 * 60

    /// `-centavo-nube`: a folder is all there from the start.
    fileprivate static var isCloudAFolder: Bool {
        #if DEBUG
        DemoData.cloudFolder != nil
        #else
        false
        #endif
    }

    /// Whether the day's backup may be made by itself.
    func mayBackUp(now: Date) -> Bool {
        guard let since = world.defaults.object(forKey: Self.pendingKey) as? Date, world.usesOwnCloud() else { return true }
        // There is one, and the person hasn't said what to do with it.
        if world.defaults.object(forKey: Self.laterKey) != nil { return true }
        guard found == nil, world.hasListed() else { return false }
        return Self.isCloudAFolder || abs(now.timeIntervalSince(since)) >= Self.firstWait
    }

    nonisolated static func noteFirstBackup(at now: Date, defaults: UserDefaults = .standard) {
        guard defaults.object(forKey: pendingKey) != nil, defaults.object(forKey: firstKey) == nil else { return }
        defaults.set(now, forKey: firstKey)
    }

    // MARK: Under «Hoy»

    /// How long it tries without a word.
    private static let quietly: TimeInterval = 24 * 60 * 60
    /// How long one launch follows iCloud, and how long a phone counts as new.
    private static let looks = 200, lasts: TimeInterval = 14 * 24 * 60 * 60

    /// The welcome didn't show, or was filled in, because iCloud had the person's things. Once it
    /// finishes, what it doesn't bring comes from the backup, without asking anything.
    func settle(in context: ModelContext, now: Date = AppClock.now) async {
        #if DEBUG
        if DemoData.cloudArrival == .coming { isArriving = true; return }
        if DemoData.isRequested, let sample = DemoData.newPhone { (found, step) = sample; offersBackup = true; return }
        #endif
        guard !settling, !isBusy, !offersBackup, let since = world.defaults.object(forKey: Self.pendingKey) as? Date else { return }
        guard abs(now.timeIntervalSince(since)) < Self.lasts else { return finish() }
        settling = true
        defer { settling = false; isArriving = false }
        CloudNudge.shared.start()
        for _ in 0..<Self.looks {
            guard isPending, !Task.isCancelled else { return }
            let state = world.cloud()
            isArriving = state == .coming
            guard state == .done else {
                // Not known: the next launch asks again.
                if state == .noCloud || state == .unknown { return }
                do { try await world.pause(Self.look) } catch { return }
                continue
            }
            for look in 0..<Self.listing {
                if found == nil { await find() }
                // None, and iCloud Drive said so: the next opening looks again.
                if found != nil || (look > 0 && world.hasListed()) { break }
                do { try await world.pause(Self.look) } catch { return }
            }
            guard let found, isPending else { return }
            guard let here = try? context.fetchCount(FetchDescriptor<Expense>()) else { return }
            guard here > 0 else { return offer(now: now) }
            await fillQuietly(from: found, here: here, now: now)
            return
        }
    }

    private func fillQuietly(from url: URL, here: Int, now: Date) async {
        let open = world.open, password = world.password()
        do {
            let (payload, secret) = try await Task.detached(priority: .utility) { try open(url, password) }.value
            guard isPending else { return }
            guard NewPhoneRecovery.decide(cloud: .done, expensesHere: here, inBackup: payload.expenses.count) == .fillTheRest else {
                return offer(now: now)
            }
            try world.fill(payload)
            _ = world.adopt(secret)
            finish()
        } catch DailyBackup.Failure.unreadable {
            // One from before asks for its password, and a damaged one says so: only the person can answer.
            offer(now: now)
        } catch {
            // The file or its key is on its way, or «Mi dinero» couldn't be written: the next opening. After
            // a day it may never come (the other iPhone was erased first), and the person decides.
            guard let since = world.defaults.object(forKey: Self.pendingKey) as? Date else { return }
            if abs(now.timeIntervalSince(since)) >= Self.quietly { offer(now: now) }
        }
    }

    private func offer(now: Date) {
        if let said = world.defaults.object(forKey: Self.laterKey) as? Date, Calendar.current.isDate(said, inSameDayAs: now) { return }
        step = .idle
        offersBackup = true
    }
}

/// iCloud lists what is in Spendiem's folders only to whoever asks for them: a new phone sees them empty
/// until then.
@MainActor
private final class CloudNudge {
    static let shared = CloudNudge()

    private let query = NSMetadataQuery()
    private var listened: (any NSObjectProtocol)?
    /// It finished its first list.
    private(set) var listed = false

    var hasListed: Bool { listed || NewPhone.isCloudAFolder }

    func start() {
        guard listened == nil else { return }
        listened = NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: query, queue: .main) { _ in
            MainActor.assumeIsolated { CloudNudge.shared.listed = true }
        }
        query.searchScopes = [NSMetadataQueryUbiquitousDocumentsScope, NSMetadataQueryUbiquitousDataScope]
        query.predicate = NSPredicate(format: "%K LIKE '*'", NSMetadataItemFSNameKey)
        query.start()
    }
}
