import Foundation

/// A key the app made to lock the backups, so nobody has to remember a password (2026-12-26, CI-1).
///
/// Each one is a file of its own in Spendiem's iCloud, never written over and never deleted: two
/// iPhones that make theirs without a network both keep it, and every backup still opens.
public struct BackupKey: Codable, Hashable, Sendable {
    public let id: String
    /// What locks the file, in the place of the password: 256 random bits.
    public let secret: String
    public let madeAt: Date
    /// The person's own password, kept here because they said so: it opens their backups, and
    /// never locks one for someone who didn't write it. `nil` for one the app made.
    public let isOwn: Bool?

    public init(id: String, secret: String, madeAt: Date, isOwn: Bool? = nil) {
        self.id = id
        self.secret = secret
        self.madeAt = madeAt
        self.isOwn = isOwn
    }

    /// In front of every secret the app makes, so none is ever taken for a password.
    static let mark = "llave1."

    /// The person's password, to keep it with the keys.
    public static func own(_ password: String, now: Date) -> BackupKey {
        BackupKey(id: UUID().uuidString, secret: password,
                  madeAt: Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down)), isOwn: true)
    }

    /// Whether a secret is one the app made, not something a person wrote.
    public static func isMade(_ secret: String) -> Bool {
        secret.hasPrefix(mark) && Data(base64Encoded: String(secret.dropFirst(mark.count)))?.count == 32
    }

    public static func make(now: Date) -> BackupKey {
        var generator = SystemRandomNumberGenerator()
        let bytes = (0..<4).flatMap { _ in withUnsafeBytes(of: generator.next() as UInt64) { Array($0) } }
        // Whole seconds: it is compared after going through a file.
        return BackupKey(id: UUID().uuidString, secret: mark + Data(bytes).base64EncodedString(),
                         madeAt: Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down)))
    }

    public static let fileExtension = "llave"
    public var fileName: String { "\(id).\(Self.fileExtension)" }

    public func encoded() throws -> Data { try JSONEncoder().encode(self) }

    /// `nil` for a file cut halfway or that isn't a key: never a key that opens nothing.
    public init?(file: Data) {
        guard let key = try? JSONDecoder().decode(BackupKey.self, from: file), key.isWhole else { return nil }
        self = key
    }

    var isWhole: Bool { !id.isEmpty && (isOwn == true ? !secret.isEmpty : Self.isMade(secret)) }
}

/// Which key locks the next backup, and which ones may open an old one.
public enum BackupKeyring {
    /// What Spendiem's iCloud says of its keys right now.
    public enum Cloud: Equatable, Sendable {
        /// No iCloud on this phone: a backup needs the person's own password.
        case none
        /// Some are there and haven't come down yet: only these could be read.
        case arriving([BackupKey])
        case here([BackupKey])

        public var keys: [BackupKey] {
            switch self {
            case .none: return []
            case .arriving(let keys), .here(let keys): return keys
            }
        }
    }

    public enum Choice: Equatable, Sendable {
        /// `inCloud`: false when it has to be put there before anything is locked with it.
        case use(BackupKey, inCloud: Bool)
        case make
        /// One is on its way: making another now would only leave one more.
        case wait
        case needsPassword
    }

    /// A key that never comes down can't leave the phone without backups: after this, it makes its own.
    public static let patience: TimeInterval = 24 * 60 * 60

    /// All of them once, the oldest first: two iPhones end up locking with the same one.
    public static func joined(_ some: [BackupKey], _ others: [BackupKey]) -> [BackupKey] {
        Array(Set(some + others)).sorted { ($0.madeAt, $0.id, $0.secret) < ($1.madeAt, $1.id, $1.secret) }
    }

    /// `waitingSince`: when this phone first found keys on their way and none to use.
    public static func choose(onPhone: [BackupKey], cloud: Cloud, waitingSince: Date?, now: Date) -> Choice {
        if cloud == .none { return .needsPassword }
        func first(_ keys: [BackupKey]) -> BackupKey? { joined(keys, []).first { $0.isOwn != true } }
        if let key = first(cloud.keys) { return .use(key, inCloud: true) }
        // The iCloud account changed, or its files were deleted: the phone still has it.
        if let key = first(onPhone) { return .use(key, inCloud: false) }
        guard case .arriving = cloud else { return .make }
        // A clock set back doesn't make it wait forever.
        guard let waitingSince, waitingSince <= now else { return .wait }
        return now.timeIntervalSince(waitingSince) < patience ? .wait : .make
    }

    /// One more round than a password's: it changes nothing for whoever opens the file, older
    /// versions included, and says from outside that a key locked it, not a password.
    static let keyRounds = BackupSeal.rounds + 1

    /// The rounds a backup locked with `secret` is written with.
    public static func rounds(for secret: String) -> UInt32 {
        BackupKey.isMade(secret) ? keyRounds : BackupSeal.rounds
    }

    /// Whether the app's own key locked this file: then no password opens it, and none is asked for.
    public static func isLockedWithKey(_ file: Data) -> Bool { rounds(in: file) == keyRounds }

    /// Whether it is a backup a person's password locked.
    public static func isLockedWithPassword(_ file: Data) -> Bool { rounds(in: file).map { $0 != keyRounds } ?? false }

    /// What the file says from outside; `nil` when it isn't a backup.
    private static func rounds(in file: Data) -> UInt32? {
        let head = [UInt8](file.prefix(BackupSeal.magic.count + 5))
        guard head.count == BackupSeal.magic.count + 5, head.starts(with: BackupSeal.magic) else { return nil }
        return head.suffix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
    }

    /// Why a backup didn't open with anything this phone knows.
    public enum Closed: Error, Equatable, Sendable {
        /// Locked with a key this phone doesn't have yet: try again in a while, nothing is wrong.
        case keyOnItsWay
        /// Locked with a key, and there is no iCloud on this phone for it to come from.
        case needsICloud
        /// Locked with a password someone chose: ask for it.
        case needsPassword
    }

    /// Opens with whichever secret it was locked with. A damaged file says so, whatever the key.
    public static func open(_ file: Data, secrets: [String], cloud: Cloud) throws -> (payload: BackupPayload, secret: String) {
        let withKey = isLockedWithKey(file)
        // Each try takes half a second on the phone: only the ones that could be it.
        let able = (secrets + cloud.keys.map(\.secret)).filter { BackupKey.isMade($0) == withKey }
        var tried = Set<String>()
        for secret in able where tried.insert(secret).inserted {
            do { return (try BackupSeal.open(file, password: secret), secret) } catch BackupError.wrongPassword { continue }
        }
        // With nothing to try, a file that isn't a backup still says so.
        if tried.isEmpty {
            do { _ = try BackupSeal.open(file, password: "") } catch BackupError.wrongPassword {}
        }
        guard withKey else { throw Closed.needsPassword }
        throw cloud == .none ? Closed.needsICloud : Closed.keyOnItsWay
    }
}
