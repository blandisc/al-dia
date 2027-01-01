import CentavoCore
import Foundation
import SwiftData

/// What a restore is about to do, noted down before it changes anything (2026-12-26, CI-1). It
/// touches three places that no single save holds (the expenses, «Mi dinero» and the settings):
/// an app closed in between left the backup's expenses with the budget of before, without a word.
///
/// Opening the store finishes it or undoes it (`recover`), and says which. It never replaces the
/// expenses again: a payment Wallet brought meanwhile would go with them.
enum RestoreJournal {
    struct Note: Codable {
        /// Signs the save of the expenses, so the store itself says whether it happened.
        let id: String
        /// What the backup brings that isn't an expense.
        let settings: [String: BackupSetting]
        /// The settings `RecurringExpenses.noteRestored` writes before the expenses are saved, as they were.
        let marks: Data
        /// «Mi dinero» as it was, when it is about to change.
        var moneyBefore: BackupMoney?
        /// Its files are about to be set aside: the ones there were, and the ones already aside.
        var moneyFiles: MoneyFiles?
        var saving: Saving?
        /// A restore of the same rows makes no history transaction. Absent in older notes.
        var expensesUnchanged: Bool?

        var author: String { "restaurar." + id }
    }

    struct MoneyFiles: Codable, Equatable {
        let here: [String]
        let aside: [String]
    }

    /// Known only once the expenses are in place, right before saving them.
    struct Saving: Codable {
        let fixed: Set<String>
        let charges: Set<String>
        /// This phone's settings: putting the backup's in is worked out from them.
        let settings: Data
    }

    /// What there is to tell the person when the app opens again.
    enum Outcome: String {
        case finished = "terminada", undone = "deshecha"
        /// It couldn't be put back yet: tried again every time the app opens.
        case pending = "pendiente"
    }

    /// Belongs to this phone, like everything under «respaldo.».
    static let outcomeKey = "respaldo.restauracion.aviso"

    static let url = URL.applicationSupportDirectory.appending(path: "restauracion.plist")

    static var isPending: Bool { FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) }

    // MARK: Writing it down

    /// Before anything changes. Throws when it can't be kept: then nothing is restored.
    static func begin(_ payload: BackupPayload, moneyFiles: MoneyFiles? = nil) throws -> Note {
        let note = Note(id: UUID().uuidString, settings: payload.settings, marks: try snapshot { marks.contains($0) },
                        moneyBefore: nil, moneyFiles: moneyFiles, saving: nil)
        try write(note)
        // What was left to say of an earlier one is no longer so.
        UserDefaults.standard.removeObject(forKey: outcomeKey)
        return note
    }

    static func write(_ note: Note) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(note).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            throw DailyBackup.Failure.notStarted
        }
    }

    /// Only once the settings are really written: they are kept by another process.
    static func forget() {
        UserDefaults.standard.synchronize()
        try? FileManager.default.removeItem(at: url)
    }

    // MARK: Opening again

    /// As the store opens and before anything reads it.
    /// `settingAside`: a person is restoring, so a «Mi dinero» that no longer opens makes way for what
    /// it had, kept in the note; at launch it may only be the phone still locked.
    static func recover(in context: ModelContext, settingAside: Bool = false) {
        guard let data = try? Data(contentsOf: url) else { return }
        guard let note = try? PropertyListDecoder().decode(Note.self, from: data) else {
            // Written whole or not at all: this is another version's, or damaged. Kept, out of the way.
            let aside = url.appendingPathExtension("danada")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: url, to: aside)
            return say(.pending)
        }
        do {
            if let saving = note.saving, try wasSaved(note, in: context) {
                put(saving.settings) { DailyBackup.Settings.isOurs($0) }
                DailyBackup.finishRestoring(note.settings, fixed: saving.fixed, charges: saving.charges)
                DailyBackup.noteRestored()
                say(.finished)
            } else {
                try undo(note, settingAside: settingAside)
                say(.undone)
            }
            forget()
        } catch {
            // The store or «Mi dinero» can't be read now: the note stays for the next time.
            say(.pending)
        }
    }

    /// As it was before: «Mi dinero» and what was noted down for the expenses that didn't go in.
    static func undo(_ note: Note, settingAside: Bool = false) throws {
        if let files = note.moneyFiles { DailyBackup.returnMoneyFiles(files) }
        if note.moneyBefore != nil, settingAside, case .failure = MoneyStore.opened {
            MoneyStore.forget()
            if case .failure = MoneyStore.opened {
                _ = try DailyBackup.setAsideMoneyFiles(at: MoneyStore.url)
                MoneyStore.forget()
            }
        }
        if let before = note.moneyBefore { try DailyBackup.restoreMoney(before, into: MoneyStore.opened.get()) }
        undoMarks(note)
    }

    static func undoMarks(_ note: Note) { put(note.marks) { marks.contains($0) } }

    /// The save of the expenses is one: its signature is in the store, or none of it is.
    private static func wasSaved(_ note: Note, in context: ModelContext) throws -> Bool {
        if note.expensesUnchanged == true { return true }
        let author = note.author
        var history = HistoryDescriptor<DefaultHistoryTransaction>()
        history.predicate = #Predicate { $0.author == author }
        return try !context.fetchHistory(history).isEmpty
    }

    static func say(_ outcome: Outcome?) { UserDefaults.standard.set(outcome?.rawValue, forKey: outcomeKey) }

    // MARK: The settings

    private static let marks: Set<String> = [RecurringExpenses.retiredKey, SetAside.key]

    /// This phone's settings, whatever their kind.
    static func snapshot(_ isIt: (String) -> Bool) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: domain.filter { isIt($0.key) }, format: .binary, options: 0)
    }

    private static func put(_ snapshot: Data, _ isIt: (String) -> Bool) {
        guard let kept = try? PropertyListSerialization.propertyList(from: snapshot, format: nil) as? [String: Any] else { return }
        for key in domain.keys where isIt(key) && kept[key] == nil { UserDefaults.standard.removeObject(forKey: key) }
        for (key, value) in kept { UserDefaults.standard.set(value, forKey: key) }
    }

    private static var domain: [String: Any] {
        Bundle.main.bundleIdentifier.flatMap { UserDefaults.standard.persistentDomain(forName: $0) } ?? [:]
    }

    // MARK: Closed halfway, on purpose

    /// Where an app can be closed while it restores, for the tests to close it there.
    enum Step: String, CaseIterable, Sendable { case noted, moneyAside, moneySaved, beforeSaving, expensesSaved, settingsHalf, settingsSaved }

    #if DEBUG
    struct Closed: Error {}
    nonisolated(unsafe) static var closesAt: Step?
    /// `-centavo-restaurar-cierra <paso>`: closes the app for real, with no goodbyes.
    static let closesForReal: Step? = {
        let arguments = ProcessInfo.processInfo.arguments
        guard let at = arguments.firstIndex(of: "-centavo-restaurar-cierra"), at + 1 < arguments.count else { return nil }
        return Step(rawValue: arguments[at + 1])
    }()
    #endif

    static func reached(_ step: Step) throws {
        #if DEBUG
        if closesForReal == step { kill(getpid(), SIGKILL) }
        if closesAt == step { closesAt = nil; throw Closed() }
        #endif
    }

    /// The app «closed» here (only in the tests): nothing is put back, as nothing would be.
    static func isClosed(_ error: any Error) -> Bool {
        #if DEBUG
        return error is Closed
        #else
        return false
        #endif
    }
}
