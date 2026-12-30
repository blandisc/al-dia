#if os(macOS)
import CryptoKit
import Foundation
import Testing
@testable import CentavoCore

/// This repo ships a signed iPhone export. A new export needs a deliberate
/// review of its payload before changing the fingerprint in the app.
struct ShortcutContractTests {
    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ path: String) throws -> String {
        try String(contentsOf: root.appending(path: path), encoding: .utf8)
    }

    @Test func installedActionsStillResolve() throws {
        #expect(try source("project.yml").contains("PRODUCT_BUNDLE_IDENTIFIER: com.blandisc.centavo\n"))
        for (name, fields) in [("LogExpenseIntent", ["amount: String", "merchant: String?", "card: String?"]),
                               ("LogWalletNoticeIntent", ["notice: String", "subtitle: String?"])] {
            let swift = try source("Centavo/Intents/\(name).swift")
            #expect(swift.contains("struct \(name): AppIntent"))
            for field in fields {
                #expect(swift.contains("var \(field)\n"))
            }
        }
    }

    @Test func exportAndActionHaveTheReviewedWiring() throws {
        let name = "Registrar aviso de Wallet"
        let file = try Data(contentsOf: root.appending(path: "Centavo/Resources/\(name).shortcut"))
        let hash = SHA256.hash(data: file).map { String(format: "%02x", $0) }.joined()
        let installer = try source("Centavo/Screens/ShortcutInstallView.swift")
        #expect(installer.contains("static let digest = \"\(hash)\""))
        #expect(installer.contains("static let name = \"\(name)\""))
        let plist = try Data(contentsOf: root.appending(path: "Tools/atajo/registrar-aviso-de-wallet.plist"))
        let value = try PropertyListSerialization.propertyList(from: plist, format: nil)
        let workflow = try #require(value as? [String: Any])
        let triggers = try #require(workflow["WFWorkflowTriggers"] as? [[String: Any]])
        #expect(triggers.count == 1)
        let trigger = try #require(triggers.first)
        #expect(trigger["WFTriggerIdentifier"] as? String == "WFNotificationTrigger")
        let params = try #require(trigger["WFTriggerSerializedParameters"] as? [String: Any])
        let app = try #require(params["SelectedApps"] as? [String: String])
        #expect(app["BundleIdentifier"] == "com.apple.Passbook")
        let actions = try #require(workflow["WFWorkflowActions"] as? [[String: Any]])
        #expect(actions.count == 1)
        let action = try #require(actions.first)
        #expect(action["WFWorkflowActionIdentifier"] as? String == "com.blandisc.centavo.LogWalletNoticeIntent")
        let inputs = try #require(action["WFWorkflowActionParameters"] as? [String: Any])
        let descriptor = try #require(inputs["AppIntentDescriptor"] as? [String: String])
        #expect(descriptor["AppIntentIdentifier"] == "LogWalletNoticeIntent")
        #expect(descriptor["BundleIdentifier"] == "com.blandisc.centavo")
        #expect(inputs["ShowWhenRun"] as? Bool == false)
        for key in ["notice", "subtitle"] {
            let parameter = try #require(inputs[key] as? [String: Any])
            let token = try #require(parameter["Value"] as? [String: Any])
            let attachments = try #require(token["attachmentsByRange"] as? [String: [String: Any]])
            let output = try #require(attachments.values.first)
            #expect(output["TriggerIdentifier"] as? String == "WFNotificationTrigger")
            #expect(output["Type"] as? String == "TriggerOutput")
            let properties = output["Aggrandizements"] as? [[String: String]]
            #expect(properties?.first?["PropertyName"] == (key == "subtitle" ? "Subtitle" : nil))
        }
    }
}
#endif
