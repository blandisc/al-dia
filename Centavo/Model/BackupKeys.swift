import CentavoCore
import Foundation
import Security

/// The keys Spendiem made for its backups (2026-12-26, CI-1): each in a file of its own in Spendiem's
/// iCloud, outside «Documents» (Archivos doesn't show it), and all of them in this phone's Keychain.
///
/// Nothing here deletes or writes over a key: a lost one is every backup it locked.
struct BackupKeys: Sendable {
    /// Where they are in iCloud; `nil` without iCloud. It can wait on iCloud: off the main thread.
    var folder: @Sendable () -> URL?
    var ring: Ring
    var defaults: @Sendable () -> UserDefaults

    static let live = BackupKeys(folder: {
        DailyBackup.resolveOwnCloud().map { $0.deletingLastPathComponent().appending(path: "Llaves", directoryHint: .isDirectory) }
    }, ring: .keychain, defaults: { .standard })

    /// When this phone first found keys on their way and none to use. It doesn't travel in the backup.
    static let waitingKey = "respaldo.llave.espera"

    enum Failure: Error, Equatable {
        /// The Keychain can't be read now (locked since the phone was turned on).
        case ringUnavailable
        /// The key couldn't be put in iCloud: nothing is locked with one that lives here alone.
        case notInCloud
        case onItsWay
        case needsPassword
    }

    /// What iCloud has. A key listed and not yet readable counts as on its way, never as missing.
    func cloud() -> BackupKeyring.Cloud {
        guard let folder = folder() else { return .none }
        let path = folder.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: path) else { return .here([]) }
        guard let listed = try? FileManager.default.contentsOfDirectory(atPath: path) else { return .arriving([]) }
        let names = Set(listed.map(DailyBackup.visibleName)).filter { $0.hasSuffix("." + BackupKey.fileExtension) }
        let keys = names.compactMap { Self.read(folder.appending(path: $0)) }
        return keys.count == names.count ? .here(keys) : .arriving(keys)
    }

    /// The secret that locks the next backup: already in iCloud, and kept on this phone too.
    func secretToLock(now: Date) throws -> String {
        guard let mine = ring.read() else { throw Failure.ringUnavailable }
        let there = cloud(), defaults = defaults()
        let waitingSince = defaults.object(forKey: Self.waitingKey) as? Date
        let key: BackupKey
        switch BackupKeyring.choose(onPhone: mine, cloud: there, waitingSince: waitingSince, now: now) {
        case .needsPassword: throw Failure.needsPassword
        case .wait:
            // A clock set back starts the wait again.
            if waitingSince.map({ $0 > now }) ?? true { defaults.set(now, forKey: Self.waitingKey) }
            throw Failure.onItsWay
        case .use(let one, let inCloud):
            if !inCloud { try put(one) }
            key = one
        case .make:
            key = .make(now: now)
            try put(key)
        }
        defaults.removeObject(forKey: Self.waitingKey)
        // The ones from iCloud too: without a network, this phone still opens its backups.
        let all = BackupKeyring.joined(mine, there.keys + [key])
        if all != BackupKeyring.joined(mine, []) { _ = ring.write(all) }
        return key.secret
    }

    /// Every secret this phone has, to open a backup: the person's password first.
    func secrets(password: String?) -> [String] {
        (password.map { [$0] } ?? []) + BackupKeyring.joined(ring.read() ?? [], []).map(\.secret)
    }

    /// The person's own password, in their iCloud because they said yes: their next iPhone opens the
    /// backups without asking for it. It opens, and never locks for someone who didn't write it.
    func keepInCloud(_ password: String, now: Date) throws {
        guard let mine = ring.read() else { throw Failure.ringUnavailable }
        guard !cloud().keys.contains(where: { $0.isOwn == true && $0.secret == password }) else { return }
        let own = BackupKey.own(password, now: now)
        try put(own)
        _ = ring.write(BackupKeyring.joined(mine, [own]))
    }

    /// The person stops using theirs: what it locked still opens on this phone. `false`, nothing was kept.
    func keepHere(_ password: String, now: Date) -> Bool {
        guard let mine = ring.read() else { return false }
        if mine.contains(where: { $0.secret == password }) { return true }
        return ring.write(BackupKeyring.joined(mine, [.own(password, now: now)]))
    }

    /// Whether the key of the last backup is up in iCloud, beside Spendiem's folder there, not only on its way:
    /// without it, a backup that did go up opens on no other phone.
    static func areUp(beside documents: URL, lockedWith name: String?,
                      state: (URL) -> DailyBackup.CloudState? = DailyBackup.cloudState(of:)) -> Bool {
        let needed = needed(beside: documents, lockedWith: name)
        return !needed.isEmpty && needed.allSatisfy { state($0) == .uploaded }
    }

    /// The key that locks the last backup; all of them when it isn't known (one made before 2026-12-31) or isn't
    /// there. An old one that never finishes going up said «Subiendo» forever of a backup that was already up.
    static func needed(beside documents: URL, lockedWith name: String?) -> [URL] {
        let all = files(beside: documents)
        let its = all.filter { $0.lastPathComponent == name }
        return its.isEmpty ? all : its
    }

    /// The file in iCloud of the key with this secret; `nil` if none is there.
    func fileName(of secret: String) -> String? { cloud().keys.first { $0.secret == secret }?.fileName }

    static func files(beside documents: URL) -> [URL] {
        let folder = documents.deletingLastPathComponent().appending(path: "Llaves", directoryHint: .isDirectory)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
        return names.filter { $0.hasSuffix("." + BackupKey.fileExtension) }.map { folder.appending(path: $0) }
    }

    /// Written whole, and read back. One already there with that name stays as it is.
    private func put(_ key: BackupKey) throws {
        guard let folder = folder(), let data = try? key.encoded() else { throw Failure.notInCloud }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: key.fileName)
        var coordination: NSError?
        var problem: (any Error)?
        NSFileCoordinator().coordinate(writingItemAt: file, options: [], error: &coordination) { url in
            guard !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return }
            do {
                try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            } catch { problem = error }
        }
        guard coordination == nil, Self.read(file) == key else {
            DailyBackup.noteCause(coordination ?? problem)
            throw Failure.notInCloud
        }
    }

    /// Reading it asks iCloud to bring it down.
    private static func read(_ url: URL) -> BackupKey? {
        var coordination: NSError?
        var data: Data?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordination) { data = try? Data(contentsOf: $0) }
        return coordination == nil ? data.flatMap(BackupKey.init(file:)) : nil
    }

    /// The copy on this phone.
    struct Ring: Sendable {
        /// `nil` when it can't be read now; empty when there are none.
        var read: @Sendable () -> [BackupKey]?
        var write: @Sendable ([BackupKey]) -> Bool

        static let keychain = Ring(read: {
            var item: CFTypeRef?
            var ask = query
            ask[kSecReturnData as String] = true
            ask[kSecMatchLimit as String] = kSecMatchLimitOne
            switch SecItemCopyMatching(ask as CFDictionary, &item) {
            case errSecItemNotFound: return []
            case errSecSuccess: return (item as? Data).flatMap { try? JSONDecoder().decode([BackupKey].self, from: $0) }
            default: return nil
            }
        }, write: { keys in
            guard let data = try? JSONEncoder().encode(keys) else { return false }
            let updated = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
            guard updated == errSecItemNotFound else { return updated == errSecSuccess }
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
        })

        private static var query: [String: Any] {
            [kSecClass as String: kSecClassGenericPassword,
             kSecAttrService as String: "centavo.respaldo",
             kSecAttrAccount as String: "llaves"]
        }
    }
}
