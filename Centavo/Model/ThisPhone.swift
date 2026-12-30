import Foundation
import Security

/// What belongs to this iPhone and to no other, though its data comes from one (2026-12-26, CI-1):
/// whether Wallet delivers here, whether the old automation ran here. The iPhone is known by a mark in
/// its Keychain that Apple never takes to another one; its copy in the settings does travel.
enum ThisPhone {
    static let markKey = "respaldo.esteIPhone.marca"
    /// It started with nothing, or it is another iPhone's data: the payments in the store don't say
    /// that Wallet works here.
    static let isNewKey = "respaldo.esteIPhone.nuevo"
    /// The nightly automation in Atajos ran here (`BackupIntent`).
    static let automationKey = "respaldo.esteIPhone.automatizacion"

    static var isNew: Bool { UserDefaults.standard.bool(forKey: isNewKey) }
    static var hadAutomation: Bool { UserDefaults.standard.object(forKey: automationKey) != nil }

    /// The mark in the Keychain.
    struct Mark: Sendable {
        enum Found: Equatable { case mark(String), missing, unavailable }
        var read: @Sendable () -> Found
        /// Whether it stayed: before the first unlock it can't.
        var write: @Sendable (String) -> Bool
    }

    /// At launch, before anything asks about Wallet.
    static func start(defaults: UserDefaults = .standard, mark: Mark = .keychain, now: Date = AppClock.now,
                      isMissingItsPassword: @autoclosure () -> Bool = BackupPassword.lookup() == .missing) {
        if let known = defaults.string(forKey: markKey) {
            // The settings came whole from another iPhone, Wallet's connection didn't.
            guard mark.read() == .missing else { return }
            if mark.write(known) { moved(defaults) }
            return
        }
        // Opened by Atajos before the first unlock, the settings read as empty, like a new phone's: the
        // mark can't be written then either, and the next launch asks again.
        let new = UUID().uuidString
        guard mark.write(new) else { return }
        // The first time with this version. Someone who was already here keeps what was known.
        let arrived = defaults.double(forKey: WalletWatch.oldArrivalKey)
        if defaults.bool(forKey: "onboarded") || arrived > 0 {
            if arrived > 0, defaults.double(forKey: WalletWatch.lastArrivalKey) <= 0 { defaults.set(arrived, forKey: WalletWatch.lastArrivalKey) }
            // Backed up with a password that isn't in this Keychain: moved from another iPhone.
            if defaults.object(forKey: DailyBackup.lastKey) != nil, isMissingItsPassword() { moved(defaults) }
        } else {
            defaults.set(true, forKey: isNewKey)
            defaults.set(now, forKey: NewPhone.pendingKey)
        }
        defaults.removeObject(forKey: WalletWatch.oldArrivalKey)
        defaults.set(new, forKey: markKey)
    }

    private static func moved(_ defaults: UserDefaults) {
        defaults.set(true, forKey: isNewKey)
        defaults.removeObject(forKey: automationKey)
        defaults.removeObject(forKey: WalletWatch.lastArrivalKey)
        CaptureArrival.forget(defaults: defaults)
    }
}

extension ThisPhone.Mark {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "centavo.respaldo", kSecAttrAccount as String: "marca"]
    }

    static let keychain = ThisPhone.Mark(read: {
        var ask = query, item: CFTypeRef?
        ask[kSecReturnData as String] = true
        switch SecItemCopyMatching(ask as CFDictionary, &item) {
        case errSecSuccess: return (item as? Data).map { .mark(String(decoding: $0, as: UTF8.self)) } ?? .unavailable
        case errSecItemNotFound: return .missing
        default: return .unavailable
        }
    }, write: { mark in
        let value: [String: Any] = [kSecValueData as String: Data(mark.utf8),
                                    kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let status = SecItemUpdate(query as CFDictionary, value as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        return SecItemAdd(query.merging(value) { $1 } as CFDictionary, nil) == errSecSuccess
    })
}
