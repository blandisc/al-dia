import SwiftUI

/// Opens the real thing a row is about, once the sheet it is in is gone. The list of the month sets it.
struct OpenNews {
    let action: (NewsPlace) -> Void
    func callAsFunction(_ place: NewsPlace) { action(place) }
}

extension EnvironmentValues {
    @Entry var openNews: OpenNews?
    /// A new charge opens with «Avisarme antes» in view, and no keyboard over it.
    @Entry var opensAtNotice = false
}

/// The two rows of Settings. They need nothing from there: only their section in the list.
struct NewsSettingsRow: View {
    var body: some View {
        NavigationLink { NewsView() } label: { IconRow("Novedades", systemImage: "newspaper") }
            .evenRow()
            .accessibilityIdentifier("ajustes-novedades")
        UseGuideLink(identifier: "ajustes-guia")
    }
}

private struct UseGuideLink: View {
    let identifier: String
    @Environment(\.openNews) private var open

    var body: some View {
        Button { open?(.guide) } label: {
            HStack(spacing: Theme.Space.s) {
                IconRow("Cómo usar Spendiem", systemImage: "book")
                Spacer(minLength: Theme.Space.none)
                RowChevron()
            }
            .frame(minHeight: Theme.Size.tapTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .evenRow()
        .accessibilityIdentifier(identifier)
    }
}

/// Settings › Novedades: what each version brought, and the way to everything the app does.
struct NewsView: View {
    var body: some View {
        Form {
            Section {
                UseGuideLink(identifier: "novedades-guia")
            }
            .listRowBackground(Theme.surface)
            ForEach(NewsBook.releases) { release in
                Section {
                    ForEach(release.items) { NewsLine(item: $0) }
                    if release.items.isEmpty {
                        Text("Arreglos para que todo se anote bien.")
                            .font(.ticket(.footnote))
                            .foregroundStyle(Theme.muted)
                    }
                } header: {
                    DottedLine([Text(verbatim: release.date), Text(verbatim: release.version)]).ticketCaption()
                }
                .listRowBackground(Theme.surface)
            }
        }
        .ticketForm()
        .staysUnderItsBar()
        .navigationBarTitleDisplayMode(.inline)
        .ticketBarTitle("Novedades")
    }
}

private struct NewsLine: View {
    let item: NewsItem
    @Environment(\.openNews) private var open

    var body: some View {
        NewsLink(item: item, pushes: true) { open?($0) } label: { NewsRow(item: item) }
            .buttonStyle(.plain)
            .listRowInsets(.vertical, Theme.Space.none)
            .accessibilityIdentifier("funcion-\(item.id)")
    }
}

/// What a tap on something new does: the mail and the page open right there, and the backup too where
/// there is a way back (`pushes`); the rest, over «Hoy», with `open`. It opens the real thing, ready to start, and writes nothing down.
struct NewsLink<Label: View>: View {
    let item: NewsItem
    /// It is in a `NavigationStack`: without one, a link that pushes is off (2026-12-26).
    var pushes = false
    let open: (NewsPlace) -> Void
    @ViewBuilder let label: Label

    var body: some View {
        switch item.place {
        case .report: ReportButton(identifier: "novedad-\(item.id)") { label }
        case .backup where pushes:
            // Its own arrow: the system's would be a second one.
            NavigationLink { Deferred { BackupSettingsView() } } label: { label }
                .navigationLinkIndicatorVisibility(.hidden)
        case .charges, .notice, .guide, .wallet, .backup:
            Button { if let place = item.place { open(place) } } label: { label }
        case nil: label
        }
    }
}
