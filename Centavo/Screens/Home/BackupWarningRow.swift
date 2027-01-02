import SwiftUI

/// A quiet line under the Wallet one when the daily backup failed or is days late (2026-11-02).
/// Only once the backup is set up; it goes away by itself with the next backup that works.
/// Also «Ya no se guarda dónde pagas» (`PaymentPlace.warning`).
struct BackupWarningRow: View {
    let text: String
    var identifier = "aviso-respaldo"
    let open: () -> Void

    @ScaledMetric(relativeTo: .body) private var glyphWidth: CGFloat = Theme.Size.glyph

    var body: some View {
        Button(action: open) {
            HStack(alignment: .firstLineCenter, spacing: Theme.Space.m) {
                // The mark in brass, the words in ink (owner, 2026-11-11): as every warning.
                Image(systemName: WarningText.symbol)
                    .imageScale(.small)
                    .foregroundStyle(Theme.brass)
                    .frame(minWidth: glyphWidth, alignment: .leading)
                Text(text)
                    .font(.ticket(.detail))
                    .alignFirstLineCenter()
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: Theme.Space.none)
            }
            .frame(maxWidth: .infinity, minHeight: Theme.Size.tapTarget, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        // «··· › Ajustes › …» said with the button's spoken name, «Más» (`MenuPath`, 2026-11-19).
        .spokenMenuPath(text)
        .accessibilityHint("Abre Ajustes")
    }
}

extension VerticalAlignment {
    private enum FirstLineCenter: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat { context[VerticalAlignment.center] }
    }

    static let firstLineCenter = VerticalAlignment(FirstLineCenter.self)
}

extension View {
    /// On the title alone, subtract the distance between baselines to exclude all later lines.
    func alignFirstLineCenter() -> some View {
        alignmentGuide(.firstLineCenter) { size in
            (size.height - (size[.lastTextBaseline] - size[.firstTextBaseline])) / 2
        }
    }
}
