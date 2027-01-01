import Foundation
import SwiftData
import CentavoCore

@main @MainActor
enum Bank {
    static func previous(_ version: String) throws {
        struct Inventory: Decodable {
            let gastos: [BackupExpense], ajustes: [String: String], dinero: [String]
        }
        let source = URL(fileURLWithPath: "CentavoTests/Vieja/vieja\(version)-lista.json")
        let original = try JSONDecoder().decode(Inventory.self, from: Data(contentsOf: source))
        let folder = RestoreJournal.url.deletingLastPathComponent().appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func copy(_ part: String) throws -> URL {
            let destination = folder.appending(path: part + ".store")
            let original = source.deletingLastPathComponent().appending(path: "vieja\(version)-\(part).store")
            try FileManager.default.copyItem(at: original, to: destination)
            return destination
        }
        let box = try ModelContainer(for: Expense.self, configurations: ModelConfiguration(url: copy("gastos"), cloudKitDatabase: .none))
        let rows = try box.mainContext.fetch(FetchDescriptor<Expense>()).map(\.backedUp)
        guard original.gastos.count > 80,
              inventory(rows) == inventory(original.gastos),
              BudgetStore.amount(from: original.ajustes[BudgetStore.key] ?? "") == 8000 else { throw Fault("vieja \(version)") }
        let schema = Schema(MoneyStore.models)
        let cash = try ModelContainer(for: schema, configurations: ModelConfiguration("dinero", schema: schema, url: copy("dinero"), cloudKitDatabase: .none))
        let entries = try cash.mainContext.fetch(FetchDescriptor<MoneyEntry>())
        let incomes = try cash.mainContext.fetch(FetchDescriptor<MoneyIncome>())
        let values = entries.map { "\($0.account?.name ?? "") \($0.balance) \($0.cut?.month ?? "")" } + incomes.map { "\($0.name) \($0.amount)" }
        guard values.sorted() == original.dinero.sorted() else { throw Fault("dinero \(version)") }
        print("v\(version) · \(rows.count) gastos, presupuesto y Mi dinero OK")
    }

    static func describe(_ steps: [Step]) -> String {
        steps.map { "\($0.op.rawValue)(\($0.n))" }.joined(separator: " ")
    }

    static func main() throws {
        let args = Array(CommandLine.arguments.dropFirst())
        if args.count == 2, ["--cortar", "--recuperar"].contains(args[0]) {
            try Restart.run(args[0], saved: args[1] == "despues")
            return
        }
        let only = args.dropFirst(2).first.flatMap(Int.init)
        guard args.count <= 3, let seed = UInt64(args.first ?? "20270101"),
              let count = Int(args.dropFirst().first ?? "2000"), count > 0,
              args.count < 3 || (0..<count).contains(only ?? -1) else {
            print("Uso: Tools/Azar/correr.sh [--antes] [semilla [cantidad [índice desde cero]]]")
            exit(2)
        }
        var random = RandomStream(state: seed)
        var seen = Set<[Step]>()
        var failures = [String: Int]()
        var coverage = [Op: Int]()
        var actions = 0
        var completed = 0
        let groups: [[Op]] = [
            [.wallet, .again, .keep], [.wallet, .reverse, .delete, .undo],
            [.pending, .wallet, .review], [.pending, .closedBefore, .closedAfter],
            [.fixed, .due, .reopen, .month, .due], [.manual, .split, .refund, .delete, .wallet, .undo],
            [.wallet, .late, .reverse], [.backup, .wallet, .budget, .restore],
            [.wallet, .shopOnly], [.manual, .editAmount, .currency, .day, .category],
            [.fixed, .backup, .due, .restore], [.wallet, .zone, .month], [.refundWallet]
        ]
        try previous("417")
        try previous("454")
        for index in 0..<count {
            let start = random.draw(5)
            let length = 10 + random.draw(31)
            var steps = [Step]()
            while steps.count < length {
                let block = random.draw(4) == 0 ? groups[random.draw(groups.count)] : [Op.allCases[random.draw(Op.allCases.count)]]
                for op in block where steps.count < length {
                    steps.append(Step(op: op, n: random.draw(1_000_000)))
                }
            }
            precondition(seen.insert(steps).inserted)
            if let only, only != index { continue }
            try autoreleasepool {
                let walk = try Walk(start: start)
                do {
                    for (number, step) in steps.enumerated() {
                        try walk.execute(step, number)
                        try walk.check()
                        coverage[walk.trace.last!.op, default: 0] += 1
                        actions += 1
                    }
                    if only != nil { print(describe(walk.trace)) }
                    completed += 1
                } catch {
                    let key = (error as? Fault)?.key ?? String(describing: error)
                    if failures[key, default: 0] < 2 || only != nil {
                        print("#\(index) inicio \(start) \(describe(walk.trace))\n\(error)")
                    }
                    failures[key, default: 0] += 1
                }
            }
            if (index + 1).isMultiple(of: 250) { print("Procesados \(index + 1)"); fflush(nil) }
        }
        let failed = failures.values.reduce(0, +)
        print("Semilla \(seed) · \(completed + failed) distintos · \(failed) fallan · \(actions) acciones verificadas")
        print(Op.allCases.map { "\($0.rawValue)=\(coverage[$0, default: 0])" }.joined(separator: " "))
        for key in failures.keys.sorted() { print(key, failures[key]!) }
        if failed > 0 || completed == 0 { exit(1) }
    }
}
