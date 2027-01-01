import SwiftUI
import SwiftData
import CentavoCore
import CoreLocation

// Adaptadores para las dependencias de iOS que no participan en los recorridos.
struct PlaceNote {
    enum Way { case hand, wallet, notice }
    enum Reason { case off, gone, notSaved }
    var expense: Date
    var reason: Reason?
    var way: Way
    func keep() {}
}
@MainActor enum PaymentPlace {
    enum Found { case place(CLLocationCoordinate2D), missing(PlaceNote.Reason) }
    static func find() async -> Found { .missing(.off) }
}
extension BudgetStore { static var savedHistory: String { "" } }
enum Store { static let syncsBudget = false }
enum BudgetSync {
    static func push(_ text: String, for key: String) {}
    static func rejoin(_ keys: Dictionary<String,String>.Keys) {}
}
enum WidgetBridge { static func refreshAfterIntent() {} }
enum ChargeNotices { static func refresh() {} }
enum GuideResume { static let shareKey="share"; static func clear(defaults: UserDefaults) {} }
struct CategoryCatalog { let colors = CatalogColors.empty; func icon(for name:String)->String { CategoryStyle.icon(for:name) } }
enum Theme { static let categories = Array(repeating: Color.blue, count:8) }
enum ThisPhone { enum Mark { static let keychain = Mark.available; case unavailable, available; func read() -> Mark { self } } }
enum AppClock { nonisolated(unsafe) static var now = Date(timeIntervalSinceReferenceDate: 0) }
enum AppVersion { static let line = "Azar" }
extension BudgetSync { static let keys: [String] = [] }
