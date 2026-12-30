import CentavoCore
import SwiftUI

/// «Ver mis respaldos» (CI-1): a day each, to go back to it. Which one it is and what it brings
/// is asked before anything changes, on the screen it goes back to.
struct PreviousBackupsView: View {
    let open: (URL) -> Void
    /// One kept somewhere else, in Archivos.
    let pickFile: () -> Void

    @State private var backups: [DailyBackup.Previous]?

    var body: some View {
        Form {
            if let backups, !backups.isEmpty {
                Section {
                    ForEach(backups) { backup in
                        Button { open(backup.url) } label: {
                            IconRow(Self.title(backup.day), systemImage: "lock.doc") { EmptyView() }
                        }
                        .accessibilityIdentifier("respaldo-dia")
                    }
                } footer: {
                    HintText("Se guardan los últimos 30 días y uno por mes.")
                }
                .listRowBackground(Theme.surface)
            } else if backups != nil {
                Section { NoteText("Todavía no hay respaldos aquí.", color: Theme.ink) }
                    .listRowBackground(Theme.surface)
            }
            Section {
                Button(action: pickFile) {
                    IconRow("Elegir un archivo", systemImage: "doc") { EmptyView() }
                }
                .accessibilityIdentifier("respaldo-elegir-otro")
            }
            .listRowBackground(Theme.surface)
        }
        .ticketForm()
        .foregroundStyle(Theme.ink)
        .navigationBarTitleDisplayMode(.inline)
        .ticketBarTitle("Tus respaldos")
        .task { backups = await Task.detached { DailyBackup.listed }.value }
    }

    static func title(_ day: Date) -> String {
        if AppClock.isToday(day) { return String(localized: "Hoy") }
        let text = day.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(.current).sayingYear(of: day))
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}
