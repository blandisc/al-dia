import CentavoCore
import CoreData
import Foundation

/// What iCloud says of the expenses it brings, for whoever is about to replace them or compare with
/// them: `CloudArrival` tells what it means (2026-12-23; with an answer for «it can't be known»
/// since 2026-12-26).
enum CloudImport {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var observer: (any NSObjectProtocol)?
    nonisolated(unsafe) private static var arrival: CloudArrival?

    /// Before the store opens, so its first events are heard (`Store.open`).
    static func watch() {
        lock.lock()
        defer { lock.unlock() }
        guard observer == nil else { return }
        arrival = CloudArrival(since: .now)
        observer = NotificationCenter.default.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification, object: nil, queue: nil
        ) { note in
            let key = NSPersistentCloudKitContainer.eventNotificationUserInfoKey
            guard let event = note.userInfo?[key] as? NSPersistentCloudKitContainer.Event else { return }
            hear(event.type, event.identifier, ended: event.endDate != nil, succeeded: event.succeeded)
        }
    }

    private static func hear(_ type: NSPersistentCloudKitContainer.EventType, _ id: UUID, ended: Bool, succeeded: Bool) {
        lock.lock()
        defer { lock.unlock() }
        switch type {
        case .setup: if ended { arrival?.setUp(succeeded: succeeded, at: .now) }
        case .import: arrival?.round(id, ended: ended, succeeded: succeeded, at: .now)
        case .export: break
        @unknown default: break
        }
    }

    static var state: CloudArrival.State {
        #if DEBUG
        if let asked = DemoData.cloudArrival { return asked }
        #endif
        lock.lock()
        defer { lock.unlock() }
        return arrival?.state(hasAccount: FileManager.default.ubiquityIdentityToken != nil, now: .now) ?? .noCloud
    }

    /// Something may still come down.
    static var isPending: Bool { state == .coming || state == .unknown }
}
