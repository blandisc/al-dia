import SwiftUI

/// How a restore that the app closed halfway ended, said once on the next opening: over «Hoy», or over
/// the welcome of a phone that still has nothing (2026-12-26, CI-1).
struct RestoreOutcomeAlert: ViewModifier {
    /// Something else is up: it waits.
    let isTaken: Bool

    @AppStorage(RestoreJournal.outcomeKey) private var outcome = ""

    private var restore: RestoreJournal.Outcome? { RestoreJournal.Outcome(rawValue: outcome) }

    private var isShown: Binding<Bool> {
        Binding { restore != nil && !isTaken } set: { if !$0 { outcome = "" } }
    }

    private var restoreTitle: LocalizedStringResource {
        switch restore {
        case .undone: "No se terminó de restaurar"
        case .pending: "Falta terminar de restaurar"
        case .finished, nil: "Ya se terminó de restaurar"
        }
    }

    private var restoreDetail: LocalizedStringResource {
        switch restore {
        case .undone: "La app se cerró a la mitad y todo quedó como estaba antes. Puedes intentarlo otra vez."
        case .pending: "La app se cerró a la mitad y todavía no se pudo dejar en orden. Ciérrala por completo y ábrela otra vez. Si sigue igual, restaura un respaldo."
        case .finished, nil: "La app se había cerrado a la mitad. Tus gastos y tus ajustes ya están como en el respaldo."
        }
    }

    func body(content: Content) -> some View {
        content
            .alert(Text(restoreTitle), isPresented: isShown) {
                Button("Entendido, cerrar", role: .cancel) { outcome = "" }
            } message: {
                Text(restoreDetail)
            }
    }
}
