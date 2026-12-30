import SwiftUI

/// Where a backup being made is, as the screen tells it (2026-12-27). Each one is what iCloud says, never a guess.
enum BackupStage: Equatable {
    /// The expenses are being put together and locked.
    case preparing
    /// Written on this iPhone and iCloud is sending it.
    case uploading
    /// Written on this iPhone; iCloud isn't sending it yet.
    case waiting
    /// Up in iCloud, with the key that opens it.
    case done

    /// Another one can't begin yet: this one is still being made or going up.
    var isBusy: Bool { self == .preparing || self == .uploading }

    var title: LocalizedStringResource {
        switch self {
        case .preparing: "Preparando tu respaldo"
        case .uploading: "Subiendo a iCloud"
        case .waiting: "Falta subirlo a iCloud"
        case .done: "Tus gastos están a salvo"
        }
    }

    /// `nil`: when it was made and where it is.
    var detail: LocalizedStringResource? {
        switch self {
        case .preparing: "Junta tus gastos y los cierra con llave."
        case .uploading: "Ya está guardado en el iPhone. Si sales de aquí, sigue subiendo."
        case .waiting: "Ya está guardado en el iPhone. Sube solo en cuanto iCloud pueda."
        case .done: nil
        }
    }
}

/// The month of «Hoy» closes into the key that «Recuperar mis gastos» opens: the same drawing, the other way.
/// While it goes up the key is dull and light runs over it; it is full of brass only once it is in iCloud.
struct BackupDrawing: View {
    let stage: BackupStage
    let days: [KeyMonth.Day]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @ScaledMetric(relativeTo: .body) private var cell = Theme.Size.monthCode
    @State private var clock = KeyMonth.Clock()
    @State private var glints = 0
    @State private var isIn = false

    /// Seconds from the month to the key.
    static let closing = Double(KeyMonth.Moment.resting(.full).time / Theme.Motion.Key.closes)

    private var isStill: Bool { MotionPolicy.isStill(reduceMotion: reduceMotion) }
    private var shines: Bool { stage == .uploading && scenePhase == .active && !isStill }

    private var pose: KeyMonth.Pose {
        switch stage {
        case .preparing: .full
        case .uploading, .waiting: .key
        case .done: .shut
        }
    }

    var body: some View {
        KeyMonth(days: days, pose: pose, cell: min(cell, Theme.Size.monthCode), glints: glints, isBusy: stage == .preparing,
                 closes: true, isStill: isStill, clock: clock)
            .frame(maxWidth: .infinity)
            .frame(height: Theme.Size.backupKey)
            // Once its room is open: before, the button passed over it on its way down.
            .opacity(isIn || isStill ? Theme.Opacity.visible : Theme.Opacity.hidden)
            .onAppear { withAnimation(isStill ? nil : .smooth(duration: Theme.Motion.Key.clears).delay(Theme.Motion.foldSeconds)) { isIn = true } }
            .accessibilityHidden(true)
            .task(id: shines) {
                // Once it has closed.
                guard shines, (try? await Task.sleep(for: .seconds(Self.closing))) != nil else { return }
                for number in 0... {
                    glints += 1
                    let pause = number < Theme.Motion.Key.firstShines ? Theme.Motion.Key.shines : Theme.Motion.Key.laterShines
                    guard (try? await Task.sleep(for: .seconds(pause))) != nil else { return }
                }
            }
    }
}
