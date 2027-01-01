import CentavoCore
import Foundation
import SwiftData

/// Además del cambio de contexto aleatorio, dos cortes entre procesos con SQLite.
/// El segundo proceso sólo puede leer el almacén y las preferencias ya persistidas.
@MainActor
enum Restart {
    static func run(_ mode: String, saved: Bool) throws {
        let folder = RestoreJournal.url.deletingLastPathComponent()
        let url = folder.appending(path: saved ? "despues.store" : "antes.store")
        let preferences = url.appendingPathExtension("plist")
        let config = ModelConfiguration(url: url, cloudKitDatabase: .none)
        let container = try ModelContainer(for: Expense.self, configurations: config)
        let db = ModelContext(container)
        db.autosaveEnabled = false
        let defaults = UserDefaults.standard
        let domain = Bundle.main.bundleIdentifier!
        precondition(domain.hasPrefix("local.spendiem.azar."))
        let date = Date(timeIntervalSinceReferenceDate: 850_000_000)
        let at = date.addingTimeInterval(30)
        if mode == "--cortar" {
            defaults.removePersistentDomain(forName: domain)
            defaults.set("MXN", forKey: CurrencyPreference.key)
            UnreadNotice.noteUnsaved(amount: "USD 14.25", merchant: "Luna", card: nil,
                                     walletAmount: ParsedAmount(value: 14.25, currencyMarker: "USD"), now: date)
            guard let payment = UnreadNotice.pending(now: at).first else { throw Fault("aviso inicial") }
            // Otro pago entra mientras está abierta la revisión.
            _ = try ExpenseRecorder.record(amountText: "$41.50", merchant: "Sol", card: nil, in: db, now: at)
            let row = Expense(amount: 14.25, currencyMarker: "USD", merchant: "Luna", date: date, rawAmount: payment.amount)
            db.insert(row)
            _ = try PairedSave.prepare(db, after: row, notice: .consume(payment.id)) {}
            guard PairedSave.isPending else { throw Fault("diario sin preparar") }
            // Sin cfprefsd en la caja de pruebas. Guardamos todo el dominio, sin
            // interpretar el diario ni deducir qué parte de la operación se guardó.
            guard let domainValues = defaults.persistentDomain(forName: domain) else { throw Fault("sin dominio") }
            let data = try PropertyListSerialization.data(fromPropertyList: domainValues, format: .binary, options: 0)
            try data.write(to: preferences, options: .atomic)
            guard try Data(contentsOf: preferences) == data else { throw Fault("diario sin guardar") }
            if saved { try db.save() }
            _exit(0)
        }

        let data = try Data(contentsOf: preferences)
        guard let values = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { throw Fault("preferencias ilegibles") }
        defaults.setPersistentDomain(values, forName: domain)
        guard PairedSave.isPending else { throw Fault("falta diario al reabrir") }
        PairedSave.recover(in: db)
        PairedSave.recover(in: db)
        let rows = try db.fetch(FetchDescriptor<Expense>())
        let pending = UnreadNotice.pending(now: at)
        guard !PairedSave.isPending, rows.count == (saved ? 2 : 1),
              rows.contains(where: { $0.merchant == "Sol" && $0.amount == 41.50 && $0.date == at && $0.currencyMarker == "MXN" }),
              rows.filter({ $0.merchant == "Luna" && $0.amount == 14.25 && $0.currencyMarker == "USD" && $0.date == date }).count == (saved ? 1 : 0),
              pending.count == (saved ? 0 : 1),
              pending.allSatisfy({ $0.merchant == "Luna" && $0.capturedValue == 14.25 && $0.capturedCurrency == "USD" && $0.paymentDate == date })
        else { throw Fault("reapertura", "\(rows.map(\.backedUp)) / \(pending)") }
        print("Corte \(saved ? "después" : "antes") de guardar · reapertura en otro proceso OK")
        defaults.removePersistentDomain(forName: domain)
    }
}
