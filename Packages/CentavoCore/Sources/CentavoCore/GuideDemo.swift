/// A beat points at the instruction and (optionally) a control, then shows the
/// next frame for a moment. Frame zero is the untouched example.
public struct GuideBeat: Sendable {
    public let step: Int
    public let rest: Duration
    public let tap: Bool

    public init(_ step: Int, _ milliseconds: Int, tap: Bool = true) {
        self.step = step
        rest = .milliseconds(milliseconds)
        self.tap = tap
    }
}

/// The drawing and its script travel together. GuideStage renders every drawing
/// exhaustively. Stopping early, replaying and Reduce Motion use the same frames.
public struct GuideDemo: Sendable {
    public enum Drawing: Sendable {
        case spending, budget, leftover, breakdown, wallet, editor, speech, refund
        case swipe, menu, duplicate, report, categories, calendar, months, search
        case addCharge, ways, verify, reminder, group, cards, hide, currency, widget
        case lock, backup, cloud, csv, scrub, location, actionButton
    }

    public let drawing: Drawing
    public let beats: [GuideBeat]
    public var finalFrame: Int { beats.count }

    private init(_ drawing: Drawing, _ beats: [GuideBeat]) {
        self.drawing = drawing
        self.beats = beats
    }

    /// On phones without the bundled shortcut, use the actual setup steps.
    public static func lesson(_ topic: GuideTopic, walletSteps: Int? = nil) -> Self {
        switch topic {
        case .hoy: .init(.spending, [.init(1, 760), .init(1, 760), .init(2, 500)])
        case .presupuesto: .init(.budget, [.init(1, 850), .init(2, 500)])
        case .sobra: .init(.leftover, [.init(1, 600)])
        case .cuenta: .init(.breakdown, [.init(0, 600)])
        case .wallet:
            if let count = walletSteps, count > 0 {
                // The first setup page is already visible at frame zero.
                .init(.wallet, (1..<count).map { GuideBeat($0, 1000, tap: false) } +
                      [.init(count - 1, 800), .init(count - 1, 500, tap: false)])
            } else {
                .init(.wallet, [.init(0, 700), .init(0, 700), .init(1, 800), .init(2, 800),
                                .init(3, 800), .init(3, 500, tap: false)])
            }
        case .mano:
            .init(.editor, [.init(0, 420), .init(1, 340), .init(1, 420, tap: false),
                            .init(1, 500, tap: false), .init(2, 600), .init(2, 500)])
        case .siri: .init(.speech, [.init(0, 750), .init(0, 1100, tap: false), .init(1, 700), .init(1, 500, tap: false)])
        case .devolucion: .init(.refund, [.init(1, 500)])
        case .editar: .init(.editor, [.init(0, 700), .init(1, 650), .init(1, 550), .init(1, 800), .init(2, 500, tap: false)])
        case .borrar: .init(.swipe, [.init(0, 650), .init(0, 800), .init(1, 500)])
        case .nocuenta: .init(.menu, [.init(0, 750), .init(1, 500)])
        case .repetida: .init(.duplicate, [.init(1, 750), .init(1, 750), .init(1, 500)])
        case .reportar: .init(.report, [.init(0, 750), .init(1, 500, tap: false)])
        case .categorias: .init(.categories, [.init(1, 600)])
        case .calendario: .init(.calendar, [.init(0, 800), .init(1, 500)])
        case .meses: .init(.months, [.init(0, 750), .init(0, 700), .init(1, 750), .init(1, 500)])
        case .buscar: .init(.search, [.init(0, 500), .init(1, 800), .init(1, 850), .init(1, 500)])
        case .cobro: .init(.addCharge, [.init(1, 900), .init(2, 500)])
        case .formas: .init(.ways, [.init(0, 1000), .init(1, 1000), .init(2, 900, tap: false), .init(2, 500)])
        case .verificar: .init(.verify, [.init(0, 900), .init(1, 500)])
        case .aviso: .init(.reminder, [.init(0, 850), .init(1, 500, tap: false)])
        case .juntar: .init(.group, [.init(1, 950), .init(1, 500)])
        case .dejar: .init(.swipe, [.init(0, 650), .init(1, 800), .init(1, 500)])
        case .tarjetas: .init(.cards, [.init(1, 850), .init(2, 500)])
        case .ocultar: .init(.hide, [.init(1, 800), .init(1, 500)])
        case .moneda: .init(.currency, [.init(2, 500)])
        case .widget: .init(.widget, [.init(2, 900), .init(1, 900), .init(1, 500)])
        case .bloqueo: .init(.lock, [.init(1, 850), .init(1, 500)])
        case .respaldo: .init(.backup, [.init(1, 780), .init(2, 500, tap: false)])
        case .donde: .init(.cloud, [.init(0, 800), .init(0, 500, tap: false)])
        case .csv: .init(.csv, [.init(0, 500)])
        case .dedo: .init(.scrub, (0..<5).map { GuideBeat($0 == 0 ? 0 : 1, 430, tap: false) })
        case .menu: .init(.menu, [.init(0, 800), .init(1, 850), .init(0, 500)])
        case .frase: .init(.speech, [.init(0, 850), .init(1, 500)])
        case .vercomo: .init(.categories, [.init(1, 500)])
        case .nocuentan: .init(.search, [.init(0, 500)])
        case .lugar: .init(.location, [.init(0, 600), .init(1, 500, tap: false)])
        case .accion: .init(.actionButton, [.init(1, 500)])
        }
    }

    public static func preview(_ topic: GuideTopic) -> Self {
        switch topic {
        case .wallet: .init(.wallet, [.init(0, 500, tap: false)])
        case .hoy: .init(.spending, [.init(1, 500, tap: false)])
        case .borrar: .init(.swipe, [.init(0, 650)])
        case .tarjetas: .init(.cards, [.init(2, 500)])
        case .cobro: .init(.calendar, [])
        case .widget: .init(.widget, [])
        default: lesson(topic)
        }
    }
}
