import CentavoCore
import CryptoKit
import SwiftUI
import UIKit

/// Only the reviewed export can be offered. A truncated AEA1 file or a Mac
/// re-export missing its trigger must fall back to the manual guide.
enum ShortcutFile {
    static let name = "Registrar aviso de Wallet"
    static let digest = "48152b46065373709eaf945cc8f754288fdeb77a5142d2242f6078b5cf98dd67"

    static func checked(_ url: URL?) -> URL? {
        guard let url, let data = try? Data(contentsOf: url),
              SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == digest else { return nil }
        return url
    }

    static let bundled: URL? = {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-centavo-atajo-sin-archivo") { return nil }
        #endif
        return checked(Bundle.main.url(forResource: name, withExtension: "shortcut"))
    }()
}

/// The share sheet can report cancellation or a handoff to *any* destination.
/// Neither a handoff nor a return from Shortcuts proves that the shortcut ran.
private struct ShortcutShare: UIViewControllerRepresentable {
    let file: URL
    let finish: @MainActor (Bool, Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        sheet.completionWithItemsHandler = { _, completed, _, error in
            let failed = error != nil
            Task { @MainActor in finish(completed, failed) }
        }
        return sheet
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// The four steps also drive the live lesson. The file name stays Spanish in both languages.
struct ShortcutInstallView: View {
    let done: () -> Void
    let stepByStep: () -> Void
    @State private var working = false
    @State private var sharing = false
    @State private var failed = false
    @State private var cancelled = false
    @State private var returning = GuideResume.sharedThisSession()
    @AccessibilityFocusState private var focusesReturn: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    nonisolated static let removeOldAutomation = String(
        localized: "Deja un solo atajo activo. Si ya tenías otro que anotaba tus pagos, apágalo.")

    static var available: Bool { ShortcutsVersion.isIOS27 && ShortcutFile.bundled != nil }

    var body: some View {
        ScrollViewReader { proxy in
            page
                .onAppear { returning = GuideResume.sharedThisSession() }
                .onChange(of: working) { _, works in
                    if works { proxy.scrollTo("guia-comprobacion", anchor: .top) }
                }
                .sheet(isPresented: $sharing, onDismiss: {
                    if !working {
                        proxy.scrollTo("atajo-inicio", anchor: .top)
                        focusesReturn = true
                    }
                }) {
                    if let file = ShortcutFile.bundled {
                        ShortcutShare(file: file) { completed, error in
                            failed = error
                            cancelled = !completed && !error
                            returning = GuideResume.noteShare(completed && !error)
                            sharing = false
                        }
                    }
                }
        }
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    HStack(spacing: Theme.Space.m) {
                        if !typeSize.isAccessibilitySize { StepEmblem(systemImage: "wallet.pass").accessibilityHidden(true) }
                        Text("Conecta Wallet")
                            .font(.ticket(.pageTitle))
                            .foregroundStyle(Theme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                    }
                    Text(lead)
                        .font(.ticket(.body))
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityFocused($focusesReturn)
                        .accessibilityIdentifier("atajo-orientacion")
                }
                .id("atajo-inicio")

                VStack(alignment: .leading, spacing: Theme.Space.sm) {
                    ForEach(WalletSetup.steps.indices, id: \.self) { index in
                        instruction(String(index + 1), WalletSetup.steps[index])
                    }
                    WarningText(Self.removeOldAutomation, style: .callout)
                }
                .padding(Theme.Space.l)
                .frame(maxWidth: .infinity, alignment: .leading)
                .ticketPanel()

                CaptureCheck(done: done, statusChanged: { working = $0 })
                    .id("guia-comprobacion")
            }
            .padding(.horizontal, Theme.Space.screen)
            .padding(.vertical, Theme.Space.xxl)
        }
        .bottomBar {
            VStack(spacing: Theme.Space.xxs) {
                if !working {
                    Button {
                        // Remember the attempt before leaving, even if iOS ends the process.
                        GuideResume.noteShare(true)
                        sharing = true
                    } label: {
                        PrimaryButtonLabel("Agregar a Atajos", systemImage: "plus.square.on.square")
                    }
                    .ticketProminent()
                    .accessibilityHint("Abre la hoja de compartir. Elige Atajos en la fila de apps.")
                    .accessibilityIdentifier("atajo-agregar")
                }
                SecondaryButton("Ver los 8 pasos", identifier: "atajo-paso-a-paso", action: stepByStep)
                    .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, Theme.Space.screen)
        }
    }

    private var lead: String {
        if UIDevice.current.userInterfaceIdiom == .pad || ProcessInfo.processInfo.isiOSAppOnMac {
            return String(localized: "Abre Spendiem en el iPhone con el que pagas y elige «Conectar Wallet» ahí.")
        }
        if failed {
            return String(localized: "No se pudo compartir. Inténtalo de nuevo o sigue la guía paso a paso.")
        }
        if cancelled {
            return String(localized: "Vuelve a intentarlo si falta el atajo. Si borraste Atajos, reinstálala.")
        }
        if returning {
            return String(localized: "Si agregaste el atajo, sigue en el paso 3. Si no, repite el paso 1.")
        }
        return String(localized: "Si ya se anotan tus pagos, conserva tu atajo. Si no, agrega «Registrar aviso de Wallet».")
    }

    private func instruction(_ number: String, _ text: LocalizedStringResource) -> some View {
        AdaptiveStack(spacing: Theme.Space.sm, alignment: .firstTextBaseline) {
            Text(number)
                .foregroundStyle(Theme.muted)
                .monospacedDigit()
            Text(text)
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.ticket(.body))
        .lineSpacing(Theme.Space.guideLine)
        .accessibilityElement(children: .combine)
    }
}
