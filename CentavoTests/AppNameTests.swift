import XCTest

/// «Spendiem» en la app ya armada: el nombre corto sale del proyecto si nadie lo dice, y ese es el interno.
final class AppNameTests: XCTestCase {
    func testTheBuiltAppAndItsWidgetsAreCalledSpendiem() throws {
        for bundle in try appAndWidgets() {
            for key in ["CFBundleDisplayName", "CFBundleName"] {
                XCTAssertEqual(bundle.object(forInfoDictionaryKey: key) as? String, "Spendiem", "\(bundle.bundleURL.lastPathComponent) \(key)")
            }
        }
    }

    /// «Al día» fue su nombre hasta el 26 dic 2026. Ningún texto de la app ni de los widgets lo dice, en
    /// ningún idioma, tampoco dentro de una frase («puedes gastar al día»).
    func testNoTextSaysTheOldName() throws {
        var read = 0
        for bundle in try appAndWidgets() {
            let tables = try XCTUnwrap(FileManager.default.enumerator(at: bundle.bundleURL, includingPropertiesForKeys: nil))
                .compactMap { $0 as? URL }.filter { ["strings", "stringsdict"].contains($0.pathExtension) }
            for table in tables {
                let content = try PropertyListSerialization.propertyList(from: Data(contentsOf: table), format: nil)
                for text in texts(in: content) {
                    read += 1
                    let old = text.range(of: #"\bal[\s_-]*d[ií]a\b"#, options: [.regularExpression, .caseInsensitive])
                    XCTAssertNil(old, "\(table.lastPathComponent) todavía dice «\(text)»")
                }
            }
        }
        XCTAssertGreaterThan(read, 1_000, "No se leyeron los textos de la app")
    }

    private func appAndWidgets() throws -> [Bundle] {
        let plugIns = try XCTUnwrap(Bundle.main.builtInPlugInsURL)
        let widgets = try FileManager.default.contentsOfDirectory(at: plugIns, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("CentavoWidgets") }.compactMap(Bundle.init(url:))
        XCTAssertEqual(widgets.count, 1)
        return [Bundle.main] + widgets
    }

    /// Las claves (el español tal como se escribió) y los valores.
    private func texts(in node: Any) -> [String] {
        switch node {
        case let text as String: [text]
        case let list as [Any]: list.flatMap(texts)
        case let table as [String: Any]: table.flatMap { [$0.key] + texts(in: $0.value) }
        default: []
        }
    }
}
