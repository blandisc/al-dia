import CentavoCore
import SwiftData
import XCTest
@testable import Centavo

/// Nothing goes out without its news, half written, or leading nowhere (2026-12-25).
@MainActor
final class NewsTests: XCTestCase {
    /// iOS draws a sheet that doesn't fill the screen at 96 %: its buttons still measure 44 there.
    func testShortSheetButtonsStillMeasure44Drawn() {
        XCTAssertGreaterThanOrEqual(Theme.Size.sheetTapTarget * 0.96, Theme.Size.tapTarget)
    }

    private var defaults: UserDefaults!
    private let suite = "pruebas-de-novedades"
    private var place: () -> ModelContext? = { nil }

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        place = NewsCharges.place
        NewsCharges.place = { nil }
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        NewsCharges.place = place
    }

    private var everyItem: [NewsItem] { NewsBook.told }

    // MARK: What is written

    /// Si falla: escribe lo nuevo de esa versión en `NewsBook.releases` (o ponla sin novedades, si
    /// solo trae arreglos).
    func testThisVersionHasItsNews() {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        XCTAssertEqual(NewsBook.releases.first?.version, version, "La versión \(version ?? "?") no tiene sus novedades")
    }

    func testVersionsAndNamesAreNotRepeated() {
        let versions = NewsBook.releases.map(\.version)
        XCTAssertEqual(versions, versions.sorted { $0.compare($1, options: .numeric) == .orderedDescending }, "La más nueva va primero")
        XCTAssertEqual(Set(versions).count, versions.count)
        let ids = NewsBook.told.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "Una novedad se cuenta una vez")
        XCTAssertFalse(ids.contains { $0.contains(",") || $0.isEmpty })
        let listed = GuideGroup.allCases.flatMap(\.topics)
        XCTAssertEqual(Set(listed).count, listed.count)
    }

    /// The texts of each one in the English the app carries, and in Spanish the same as written.
    func testEveryTextIsInBothLanguages() throws {
        let english = try XCTUnwrap(Bundle.main.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:)))
        let texts = everyItem.flatMap { [$0.title, $0.gain] } + GuideGroup.allCases.map(\.title)
        for text in texts {
            let found = english.localizedString(forKey: text.key, value: "FALTA", table: nil)
            XCTAssertNotEqual(found, "FALTA", "Falta el inglés de «\(text.key)»")
            XCTAssertFalse(found.trimmingCharacters(in: .whitespaces).isEmpty, "Está vacío el inglés de «\(text.key)»")
        }
    }

    /// A symbol that isn't in iOS would leave a hole.
    func testEverySymbolExists() {
        for item in everyItem { XCTAssertNotNil(UIImage(systemName: item.icon), "No existe el símbolo de «\(item.id)»") }
    }

    /// The sheet is never empty for a version with news: at least one has its example.
    func testEveryVersionWithNewsHasSomethingToShow() {
        for release in NewsBook.releases where !release.items.isEmpty {
            XCTAssertTrue(release.items.contains { $0.demo != nil }, "Nada de la \(release.version) se puede enseñar")
        }
    }

    /// «La app ahora se llama Spendiem» se lee en «Novedades» y no le quita su lugar a nada en la hoja.
    func testTheNewNameIsTold() {
        XCTAssertEqual(NewsBook.releases.last?.items.first?.id, "ahora-se-llama-spendiem")
        NewsShelf.start(in: defaults, isNewPerson: false)
        XCTAssertFalse(NewsShelf.presented(in: defaults).contains { $0.id == "ahora-se-llama-spendiem" })
    }

    /// Lo más grande de la 0.2.0 va luego del nombre, y una versión no cuenta más de cinco cosas.
    func testANewPhoneComesRightAfterTheName() {
        let ids = NewsBook.releases.last?.items.map(\.id) ?? []
        XCTAssertEqual(ids.dropFirst().first, "cambiar-de-iphone")
        XCTAssertLessThanOrEqual(ids.count, 5)
        XCTAssertTrue(GuideTopic.donde.lesson.steps.contains { $0.key.contains("Privacidad") })
        XCTAssertEqual(GuideTopic.donde.lesson.destination, .settings)
    }

    // MARK: Who is told

    func testSomeoneNewIsToldNothing() {
        NewsShelf.start(in: defaults, isNewPerson: true)
        XCTAssertTrue(NewsShelf.presented(in: defaults).isEmpty)
    }

    /// Viene de la 417: ya había pasado la bienvenida y esa versión no sabía de novedades.
    func testSomeoneWhoUpdatesIsToldOnce() {
        defaults.set(true, forKey: "onboarded")
        NewsShelf.start(in: defaults)
        XCTAssertEqual(NewsShelf.presented(in: defaults).map(\.id), ["cambiar-de-iphone", "cobros", "avisarme-antes"])
        NewsShelf.markTold(in: defaults)
        XCTAssertTrue(NewsShelf.presented(in: defaults).isEmpty)
        NewsShelf.start(in: defaults)
        XCTAssertTrue(NewsShelf.presented(in: defaults).isEmpty, "Al abrirla otra vez no se repite")
    }

    func testTheWelcomeIsReadBeforeAnythingWritesIt() {
        NewsShelf.start(in: defaults)
        defaults.set(true, forKey: "onboarded")
        NewsShelf.start(in: defaults)
        XCTAssertTrue(NewsShelf.presented(in: defaults).isEmpty, "Terminar la bienvenida no es actualizar")
    }

    func testWhatIsAlreadyInUseIsNotNews() {
        let saved = Subscription(name: "Música", icon: "music.note", color: 1,
                                 terms: .init(from: .now, amount: 129, currency: "MXN", first: .now))
        SubscriptionBook.defaults.set(Subscription.encode([saved], keepingUnreadFrom: ""), forKey: Subscription.key)
        NewsShelf.start(in: defaults, isNewPerson: false)
        XCTAssertFalse(NewsShelf.presented(in: defaults).contains { $0.id == "cobros" })
    }

    /// Las que Spendiem anota solas también son «Cobros».
    func testAChargeTheAppWritesDownIsInUseToo() throws {
        let context = ModelContext(try ModelContainer(for: Expense.self, configurations: .init(isStoredInMemoryOnly: true, cloudKitDatabase: .none)))
        XCTAssertNil(NewsCharges.first(in: context))
        let rent = Expense(amount: 9_000, currencyMarker: "MXN", merchant: "Renta", card: nil, date: .now)
        rent.repeatsMonthly = true
        context.insert(rent)
        try context.save()
        XCTAssertEqual(NewsCharges.first(in: context), .expense(rent.persistentModelID))
    }

    func testThreeAtTheMost() {
        NewsShelf.start(in: defaults, isNewPerson: false)
        XCTAssertLessThanOrEqual(NewsShelf.presented(in: defaults).count, NewsShelf.most)
    }

    /// Restored in another iPhone, it would tell what is new to someone who just got there.
    func testItStaysOutOfTheBackup() { XCTAssertTrue(NewsShelf.key.contains(".")) }
}
