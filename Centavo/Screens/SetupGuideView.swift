import CentavoCore
import Combine
import SwiftUI

/// Walks the person through the Wallet automation in Atajos, one screen per step.
///
/// Apple does not let an app create that automation, so the next best thing is drawing each
/// Atajos screen as it will look and showing where to tap. Connecting the amount is two taps
/// in a row that nobody guesses, so that step plays them out on a loop, like a short video.
///
/// Each step reads like the welcome: a «Paso X de 8» caption with the brass emblem beside the
/// title, a short lead and the content; the dots between the bottom-bar buttons show where the
/// person is.
struct SetupGuideView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @AppStorage(CaptureArrival.dateKey) private var arrival: Double = 0
    @State private var step = GuideDebug.firstStep
    /// iOS 27 starts on adding the ready-made automation (`ShortcutInstallView`); the
    /// step-by-step guide is the way back if that fails.
    @State private var stepByStep = !ShortcutInstallView.available || GuideDebug.opensOnStep
    @State private var openFailed = false
    @State private var firstPageHeight: CGFloat = 0
    /// The floating guide that goes into Atajos with the person (Picture in Picture).
    @State private var companion = GuideCompanion()
    @ScaledMetric(relativeTo: .body) private var stepNumberWidth = Theme.Size.stepNumber
    @ScaledMetric(relativeTo: .body) private var thumbWidth = Theme.Size.companionThumbWidth
    @ScaledMetric(relativeTo: .body) private var thumbHeight = Theme.Size.companionThumbHeight

    private let steps = ShortcutsVersion.isIOS27 ? GuideStep.ios27 : GuideStep.all
    private var isLast: Bool { step == steps.count - 1 }
    /// The floating window is a video of pictures that VoiceOver can't read: with it on,
    /// «Abrir Atajos» just opens Atajos and the guide stays here (QA, 2026-11-18).
    private var floats: Bool { GuideCompanion.isSupported && !voiceOver }
    /// Say what the window is before it opens: only where it floats, and not once an attempt
    /// on this iPhone ended without it (2026-12-27).
    private var explainsWindow: Bool {
        (GuideCompanion.isSupported || GuideDebug.pretendsToFloat) && !voiceOver && !companion.windowFailed
    }

    var body: some View {
        NavigationStack {
            content
                .background(Theme.background.ignoresSafeArea())
                .navigationBarTitleDisplayMode(.inline)
                .ticketBarTitle("Conectar Wallet")
                .staysUnderItsBar()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cerrar", systemImage: "xmark") { dismiss() }
                            .labelStyle(.iconOnly)
                            .accessibilityIdentifier("hoja-listo")
                    }
                }
                .problemAlert("Abre Atajos", isPresented: $openFailed,
                              detail: String(localized: WalletSetup.missingApp),
                              retry: openShortcuts)
        }
        .presentationBackground(Theme.background)
        // Opening the guide starts the setup (or carries on with the one under way): only
        // a payment that arrives from here on makes it say «Llegó tu pago».
        .onAppear {
            CaptureArrival.openGuide()
            resumeStep()
        }
    }

    /// Back on the step the person was on, when the guide reopens within the same setup: if
    /// iOS closed Spendiem while they were in Atajos, it started over on step 1 (QA, 2026-11-18).
    private func resumeStep() {
        guard !GuideDebug.opensOnStep else { return }
        let defaults = UserDefaults.standard
        // The same index on iOS 26 and 27 describes different actions.
        guard defaults.object(forKey: GuideResume.versionKey) as? Bool == ShortcutsVersion.isIOS27 else { return }
        let saved = GuideResume.step(saved: defaults.object(forKey: GuideResume.stepKey) as? Int,
                                     savedSession: defaults.double(forKey: GuideResume.sessionKey),
                                     session: defaults.double(forKey: CaptureArrival.sessionKey),
                                     count: steps.count)
        guard let saved else { return }
        step = saved
        stepByStep = true
    }

    @ViewBuilder private var content: some View {
        if stepByStep {
            guide
        } else {
            ShortcutInstallView(done: { dismiss() }) {
                GuideResume.save(step)
                withAnimation(Theme.Motion.animation(Theme.Motion.settle, reduceMotion: reduceMotion)) { stepByStep = true }
            }
        }
    }

    private var guide: some View {
        TabView(selection: $step) {
            ForEach(steps.indices, id: \.self) { index in
                page(steps[index], number: index + 1).tag(index)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .task(id: floats) {
            if floats { companion.load(companionPages) } else { companion.stop() }
        }
        // While the window floats over Atajos, the guide follows it: coming back to Spendiem
        // lands on the step the person was on.
        .onChange(of: companion.step) { _, value in
            if companion.isFloating { step = value }
        }
        // A swipe or «Paso siguiente» changes the page without a word: say which step it is.
        .onChange(of: step) { _, value in
            guard voiceOver, steps.indices.contains(value) else { return }
            let number = value + 1
            let count = steps.count
            let title = steps[value].title
            AccessibilityNotification.Announcement(String(localized: "Paso \(number) de \(count). \(title)")).post()
        }
        .onChange(of: step) { _, value in
            if companion.isOpening { companion.stop() }
            GuideResume.save(value)
        }
        .onChange(of: arrival) { _, _ in
            if companion.isFloating { companion.stop() }
        }
        .onDisappear { companion.stop() }
        .background(Theme.background.ignoresSafeArea())
        // The layer the window floats from, hidden behind the paper: it has to be on screen,
        // but no thumbnail beside the button (owner, 2026-10-29).
        .background(alignment: .bottom) {
            if floats {
                CompanionLayerView(companion: companion)
                    .frame(width: thumbWidth, height: thumbHeight)
                    .accessibilityHidden(true)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .bottomBar) {
                if step == 0 && ShortcutInstallView.available {
                    Button("Anterior", systemImage: "chevron.left") {
                        GuideResume.clear()
                        stepByStep = false
                    }
                    .accessibilityHint("Conecta Wallet")
                    .accessibilityIdentifier("guia-anterior")
                } else {
                    Button("Paso anterior", systemImage: "chevron.left") {
                        guard step > 0 else { return }
                        withAnimation(Theme.Motion.animation(Theme.Motion.page, reduceMotion: reduceMotion)) { step -= 1 }
                    }
                    .disabled(step == 0)
                    .accessibilityIdentifier("guia-anterior")
                }
                Spacer()
                middleOfBar
                Spacer()
                Button("Paso siguiente", systemImage: "chevron.right") {
                    guard !isLast else { return }
                    withAnimation(Theme.Motion.animation(Theme.Motion.page, reduceMotion: reduceMotion)) { step += 1 }
                }
                .disabled(isLast)
                .accessibilityIdentifier("guia-siguiente")
            }
        }
    }

    private func page(_ guide: GuideStep, number: Int) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                StepHeader(step: number, of: steps.count, title: guide.title, systemImage: guide.symbol)

                // Before the picture, so it is read before «Abrir Atajos» is tapped (owner, 2026-12-27).
                if number == 1, ShortcutsVersion.isIOS27, ShortcutFile.bundled == nil {
                    noteRow(String(localized: "No se pudo abrir el archivo del atajo. Puedes armarlo aquí en ocho pasos."))
                }
                if explainsWindow, number == 1, !companion.isFloating {
                    noteRow(String(localized: "Esta guía te sigue a Atajos en una ventanita. No usa el micrófono."))
                        .accessibilityIdentifier("guia-ventanita")
                }

                // The screenshots are of Atajos in Spanish: in another language, say so before
                // them, so the ring is what the person follows (QA, 2026-11-18).
                if case .frames(let frames) = guide.scene, !frames.isEmpty, !GuideFrame.photosMatchLanguage {
                    noteRow(String(localized: "Las capturas son de un iPhone en español. Busca el mismo lugar en tu pantalla: el aro latón lo marca."))
                }

                if let warning = guide.warning { warningBlock(warning) }

                // The picture first, whole, and what to do under it (W1, 2026-12-22).
                picture(guide, number: number)
                if let lead = guide.lead {
                    Text(lead)
                        .font(.ticket(.body))
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }

                taps(guide)

                if floats, guide.opensShortcuts, companion.isFloating {
                    noteRow(String(localized: "La guía flota sobre Atajos. Avanza con ⏩."))
                }

                if let note = guide.note { noteRow(note) }

                if number == steps.count {
                    CaptureCheck(done: { dismiss() })
                    goodToKnow
                }
            }
            .padding(.horizontal, Theme.Space.screen)
            .padding(.vertical, Theme.Space.xxl)
            .coordinateSpace(.named("guia-inicio"))
        }
        .onScrollGeometryChange(for: CGFloat.self) { $0.containerSize.height } action: { _, height in
            if number == 1 { firstPageHeight = height }
        }
        // «Abrir Atajos» and the dots float: what scrolls under them fades, so no words show around the button.
        .overlay(alignment: .bottom) {
            LinearGradient(colors: [Theme.background.opacity(Theme.Opacity.hidden), Theme.background, Theme.background],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: Theme.Space.l)
                .background(alignment: .top) { Theme.background.padding(.top, Theme.Space.l).ignoresSafeArea() }
                .allowsHitTesting(false)
        }
    }

    /// A picture of the step in Atajos.
    @ViewBuilder private func picture(_ guide: GuideStep, number: Int) -> some View {
        if case .frames(let frames) = guide.scene {
            // One real screenshot per action, its instruction right above it.
            if !frames.isEmpty {
                GuideFrameSequence(frames: frames, pageHeight: number == 1 ? firstPageHeight : nil).id(number)
            }
        } else {
            // A picture of another app: it grows a little with the text, then stops. The
            // numbered steps carry the words and scale all the way.
            ShortcutsDrawing(scene: guide.scene, isActive: number - 1 == step)
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .accessibilityHidden(true)
        }
    }

    /// The step's numbered taps, in words.
    @ViewBuilder private func taps(_ guide: GuideStep) -> some View {
        if !guide.taps.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                ForEach(Array(guide.taps.enumerated()), id: \.offset) { index, tap in
                    instruction("\(index + 1)", text: tap)
                }
            }
            .padding(Theme.Space.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .ticketPanel()
        }
    }

    /// Between the two arrows, in the one bar there is (W2, 2026-12-22; it was a second bar on top
    /// of it): «Abrir Atajos» on the steps done there, the dots on the others. The button floats the
    /// guide and opens Atajos under it, already playing; without Picture in Picture it only opens it.
    @ViewBuilder private var middleOfBar: some View {
        if steps[step].opensShortcuts {
            Button(action: openShortcuts) {
                Text("Abrir Atajos")
                    .font(.ticket(.button))
                    .foregroundStyle(Theme.onBrass)
                    .padding(.horizontal, Theme.Space.s)
                    .opacity(companion.isOpening ? Theme.Opacity.hidden : Theme.Opacity.visible)
                    .overlay {
                        if companion.isOpening {
                            ProgressView().tint(Theme.onBrass).accessibilityHidden(true)
                        }
                    }
            }
            .ticketProminent()
            .disabled(companion.isOpening)
            .accessibilityLabel("Abrir Atajos")
            .accessibilityIdentifier("guia-abrir-atajos")
        } else {
            StepDots(current: step, of: steps.count)
                // The «Paso X de 8» caption above each title carries the progress.
                .accessibilityHidden(true)
                // Room inside the bar's glass: shifted toward a side, the last dot was
                // cut by the capsule's edge (owner, 2026-10-29).
                .padding(.horizontal, Theme.Space.s)
        }
    }

    private func openShortcuts() {
        if floats { companion.float(from: step, thenOpen: launchShortcuts) }
        else { launchShortcuts() }
    }

    private func launchShortcuts() {
        openURL(URL(string: "shortcuts://")!) { opened in
            if !opened {
                companion.stop()
                openFailed = true
            }
        }
    }

    /// Every picture of the guide, in order, for the floating window.
    private var companionPages: [GuideCompanion.Page] {
        // In English the screenshots may still be the Spanish ones: each says so in the
        // window too, as the guide does above them (QA, 2026-11-18).
        let spanishPhotos = !GuideFrame.photosMatchLanguage
        return steps.indices.flatMap { index -> [GuideCompanion.Page] in
            let guide = steps[index]
            var pages: [GuideCompanion.Page]
            if case .frames(let frames) = guide.scene, !frames.isEmpty {
                pages = frames.map { frame in
                    var photo: String?
                    if case .photo(let name) = frame.screen { photo = name }
                    return GuideCompanion.Page(step: index, stepTitle: guide.title, symbol: guide.symbol,
                                               caption: frame.caption, photo: photo, focus: frame.focus,
                                               isResult: frame.isResult, photoInSpanish: photo != nil && spanishPhotos)
                }
            } else {
                let lines = guide.taps.isEmpty ? [guide.lead ?? guide.title] : guide.taps
                pages = lines.map { GuideCompanion.Page(step: index, stepTitle: guide.title, symbol: guide.symbol,
                                                        caption: $0) }
            }
            // The step's trap goes first, before its tap: whoever follows only the window never
            // saw it, and that mistake fails without a word (QA, 2026-11-18).
            if let warning = guide.floatingWarning ?? guide.warning {
                let page = GuideCompanion.Page(step: index, stepTitle: guide.title,
                                               symbol: "exclamationmark.triangle", caption: warning)
                pages.insert(page, at: 0)
            }
            return pages
        }
    }

    /// One numbered instruction of a step: the number in brass, then what to do.
    private func instruction(_ number: String, text: String) -> some View {
        AdaptiveStack(spacing: Theme.Space.sm, alignment: .firstTextBaseline) {
            Text(number)
                .foregroundStyle(Theme.muted)
                .monospacedDigit()
                .frame(minWidth: stepNumberWidth, alignment: .leading)
            Text(text)
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.ticket(.body))
        .lineSpacing(Theme.Space.guideLine)
        .accessibilityElement(children: .combine)
    }

    /// The trap of a step told as a warning, not a quiet note: a triangle, brass, first lines.
    private func warningBlock(_ text: String) -> some View {
        WarningText(text, style: .callout)
            .lineSpacing(Theme.Space.guideLine)
            .padding(Theme.Space.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .ticketPanel()
            .accessibilityElement(children: .combine)
    }

    /// A quiet secondary block: an info mark under a step or inside «Bueno saber».
    private func noteRow(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.sm) {
            Image(systemName: "info.circle")
                .foregroundStyle(Theme.faint)
                .accessibilityHidden(true)
            Text(text)
                .font(.ticket(.detail))
                .foregroundStyle(Theme.muted)
                .lineSpacing(Theme.Space.guideLine)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// The last step's side panel: what the automation will and won't capture.
    private var goodToKnow: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Text("Bueno saber").ticketCaption()
            ForEach(GuideStep.notes, id: \.self) { note in
                noteRow(note)
            }
        }
        .padding(Theme.Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .ticketPanel()
    }
}

/// The guide's step, kept for the setup under way (2026-11-18): reopened within the same
/// session (`CaptureArrival.sessionKey`), it lands where the person was. Keys under
/// «respaldo.» stay on this iPhone, out of the backup.
enum GuideResume {
    static let stepKey = "respaldo.esteIPhone.guiaPaso"
    nonisolated static let shareKey = "respaldo.esteIPhone.guiaCompartir"
    static let versionKey = "respaldo.esteIPhone.guiaNotificacion"
    /// The session the step was saved in: a new setup starts on step 1.
    static let sessionKey = "respaldo.esteIPhone.guiaPasoSesion"

    // A handoff to any app is just an attempt. Cancellation clears the hint.
    @discardableResult
    static func noteShare(_ attempted: Bool, defaults: UserDefaults = .standard) -> Bool {
        if attempted {
            defaults.set(defaults.double(forKey: CaptureArrival.sessionKey), forKey: shareKey)
        } else {
            defaults.removeObject(forKey: shareKey)
        }
        return sharedThisSession(defaults: defaults)
    }

    static func sharedThisSession(defaults: UserDefaults = .standard) -> Bool {
        let session = defaults.double(forKey: CaptureArrival.sessionKey)
        return session > 0 && session == defaults.double(forKey: shareKey)
    }

    /// The step to reopen on, or nil to start from the beginning.
    static func step(saved: Int?, savedSession: Double, session: Double, count: Int) -> Int? {
        guard let saved, session > 0, savedSession == session, saved >= 0, saved < count else { return nil }
        return saved
    }

    static func clear(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: versionKey)
        defaults.removeObject(forKey: stepKey)
        defaults.removeObject(forKey: sessionKey)
    }

    static func save(_ step: Int, defaults: UserDefaults = .standard) {
        defaults.set(ShortcutsVersion.isIOS27, forKey: versionKey)
        defaults.set(step, forKey: stepKey)
        defaults.set(defaults.double(forKey: CaptureArrival.sessionKey), forKey: sessionKey)
    }
}

/// Debug only: `-centavo-guia-paso N` opens the guide on step N when the app starts, for
/// screenshots of each step.
enum GuideDebug {
    static var firstStep: Int {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let at = args.firstIndex(of: "-centavo-guia-paso"), at + 1 < args.count {
            let count = ShortcutsVersion.isIOS27 ? GuideStep.ios27.count : GuideStep.all.count
            return min(max(0, Int(args[at + 1]) ?? 0), count - 1)
        }
        #endif
        return 0
    }

    /// `-centavo-guia-paso N` or `-centavo-atajo` (the ready-made automation, iOS 27).
    static var opensAtLaunch: Bool {
        #if DEBUG
        opensOnStep || ProcessInfo.processInfo.arguments.contains("-centavo-atajo")
        #else
        false
        #endif
    }

    static var opensOnStep: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-centavo-guia-paso")
        #else
        false
        #endif
    }

    /// `-centavo-guia-flota`: says what the floating window is where Picture in Picture does not
    /// exist (the simulator). Only the sentence: «Abrir Atajos» does what it always does.
    static var pretendsToFloat: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-centavo-guia-flota")
        #else
        false
        #endif
    }

    /// `-centavo-guia-llega-pago`: a moment after the guide's check is on screen, a payment
    /// «arrives» as if the automation had just saved it, to see and test «Llegó tu pago».
    @MainActor static func deliverPayment() async {
        #if DEBUG
        guard ProcessInfo.processInfo.arguments.contains("-centavo-guia-llega-pago") else { return }
        try? await Task.sleep(for: .milliseconds(1500))
        guard !Task.isCancelled else { return }
        CaptureArrival.note(amount: "$47.50", merchant: "Abarrotes")
        #endif
    }
}

// MARK: - The steps

struct GuideStep {
    let title: String
    /// The symbol of the step's brass emblem.
    let symbol: String
    var lead: String? = nil
    let taps: [String]
    var warning: String? = nil
    /// The warning, short enough for the floating window (2026-11-18).
    var floatingWarning: String? = nil
    var note: String? = nil
    var opensShortcuts = false
    let scene: ShortcutsScene

    // Every step done inside Atajos carries the dock, as in iOS 27: whoever left the floating
    // window halfway had no way back to it but going back to step 1 (QA, 2026-11-18).
    // Labels checked against Atajos in iOS 26 (es-MX): «Automatización», «Nueva automatización»,
    // «Wallet», «Ejecutar de inmediato», «Notificar al ejecutar», «Crear nuevo atajo».
    static let all: [GuideStep] = [
        GuideStep(
            title: String(localized: "Abre Atajos"),
            symbol: "square.2.layers.3d",
            lead: String(localized: "Si ya funciona, conserva tu automatización."),
            taps: [String(localized: "Abre Atajos. Si la borraste, reinstálala desde App Store."),
                   String(localized: "Abajo, al centro, toca «Automatización».")],
            opensShortcuts: true,
            scene: .tabs
        ),
        GuideStep(
            title: String(localized: "Elige «Wallet»"),
            symbol: "wallet.pass",
            lead: String(localized: "Atajos se dispara con el pago sin contacto de Wallet."),
            taps: [String(localized: "Toca «Nueva automatización» (o «+» arriba, si ya tienes otras)."),
                   String(localized: "En el buscador de abajo escribe «Wallet»."),
                   String(localized: "Toca «Wallet»: «Al realizar un pago sin contacto…».")],
            note: String(localized: "Antes se llamaba «Transacción». Si Wallet no tiene tarjetas, agrega una primero."),
            opensShortcuts: true,
            scene: .wallet
        ),
        GuideStep(
            title: String(localized: "Que corra sola"),
            symbol: "play.fill",
            taps: [String(localized: "Elige tus tarjetas y deja todas las categorías."),
                   String(localized: "Marca «Ejecutar de inmediato»."),
                   String(localized: "Deja «Notificar al ejecutar» apagado."),
                   String(localized: "Toca «Siguiente».")],
            opensShortcuts: true,
            scene: .runOptions
        ),
        GuideStep(
            title: String(localized: "Toca «Crear nuevo atajo»"),
            symbol: "plus.square",
            taps: [String(localized: "Arriba, en «Empezar», toca «Crear nuevo atajo».")],
            warning: String(localized: "Ojo: no toques Spendiem en la lista de apps. Así la automatización se crea sin el importe del pago y no anota nada. Si ya lo hiciste, ve a «Automatización», desliza esa automatización a la izquierda, bórrala y empieza de nuevo."),
            floatingWarning: String(localized: "Ojo: en esta pantalla no toques Spendiem en la lista de apps. Si lo haces, no se anota nada."),
            opensShortcuts: true,
            scene: .newShortcut
        ),
        GuideStep(
            title: String(localized: "Agrega «Registrar gasto»"),
            symbol: "magnifyingglass",
            lead: String(localized: "La acción de Spendiem que guarda cada pago."),
            taps: [String(localized: "Toca «Buscar acciones» y escribe «Registrar gasto»."),
                   String(localized: "Toca «Registrar gasto», la de Spendiem.")],
            opensShortcuts: true,
            scene: .addAction
        ),
        GuideStep(
            title: String(localized: "Conecta el importe"),
            symbol: "dollarsign.circle",
            lead: String(localized: "Dos datos del pago se conectan en la acción: el importe y el comercio."),
            taps: [String(localized: "En la acción, toca la palabra azul «Importe»."),
                   String(localized: "Arriba del teclado aparece «Entrada del atajo». Tócala."),
                   String(localized: "En la acción quedó una burbuja azul. Tócala otra vez."),
                   String(localized: "Se abre una lista: elige «Importe».")],
            note: String(localized: "Este es el paso que nadie adivina: hay que tocar la burbuja una segunda vez para elegir qué dato del pago va en cada lugar."),
            opensShortcuts: true,
            scene: .connect(field: "Importe", done: [])
        ),
        GuideStep(
            title: String(localized: "Conecta el comercio"),
            symbol: "bag",
            lead: String(localized: "Así cada pago llega con el lugar donde lo hiciste."),
            taps: [String(localized: "Toca la palabra azul «Comercio»."),
                   String(localized: "Toca «Entrada del atajo» arriba del teclado."),
                   String(localized: "Toca la burbuja y elige «Comercio»."),
                   String(localized: "Arriba a la derecha, toca la palomita azul para guardar.")],
            note: String(localized: "La tarjeta es opcional. Si la quieres, toca la flechita de la acción para ver «Tarjeta» y conéctala igual, eligiendo la tarjeta en la lista."),
            opensShortcuts: true,
            scene: .connect(field: "Comercio", done: ["Importe"])
        ),
        GuideStep(
            title: String(localized: "Pruébalo"),
            symbol: "creditcard",
            taps: [String(localized: "Acerca el iPhone a la terminal al pagar. Si pide permiso, toca «Permitir»."),
                   String(localized: "Vuelve a Spendiem y revisa Hoy.")],
            scene: .finished
        ),
    ]

    // Checked against Atajos in iOS 27.0 (es-MX, simulator, 2026-10-15): Biblioteca →
    // Automatización → «Nuevo atajo» opens «Describir un atajo»; «Editor» shows the action
    // list with an «Automatización» category holding «Wallet» («Cuando se use»). «Entrada de
    // atajo» is NOT the payment there: inserting it adds «Recibir… de Ningún lado».
    // Not verifiable without cards in Wallet: the variable picked from the Wallet block.
    // iOS 27: only purchases for which Wallet sends a notification. Checked in the iOS 27 simulator
    // (es-MX, 2026-10-17): «Al recibir una notificación de [App]», pick Wallet; the action's
    // «Notificación» field does not connect by itself.
    static let ios27: [GuideStep] = [
        GuideStep(
            title: String(localized: "Crea un atajo nuevo"),
            symbol: "plus.square",
            lead: String(localized: "Si ya se anotan tus pagos, conserva tu atajo."),
            taps: [],
            opensShortcuts: true,
            scene: .frames(GuideFrame.newShortcut)
        ),
        GuideStep(
            title: String(localized: "Que se active con una notificación"),
            symbol: "bell.badge.fill",
            lead: String(localized: "Para compras en línea o sin contacto, si Wallet envía un aviso."),
            taps: [],
            opensShortcuts: true,
            scene: .frames(GuideFrame.pickNotification)
        ),
        GuideStep(
            title: String(localized: "Que sea la de Wallet"),
            symbol: "wallet.pass",
            lead: String(localized: "Solo las notificaciones de Wallet abren este atajo."),
            taps: [],
            opensShortcuts: true,
            scene: .frames(GuideFrame.pickWalletApp)
        ),
        GuideStep(
            title: String(localized: "Agrega a Spendiem"),
            symbol: "magnifyingglass",
            lead: String(localized: "La acción de Spendiem que guarda cada aviso de Wallet."),
            taps: [],
            note: String(localized: "Si no aparece, abre Spendiem y vuelve a buscar la acción en Atajos."),
            opensShortcuts: true,
            scene: .frames(GuideFrame.addNoticeAction)
        ),
        GuideStep(
            title: String(localized: "Conecta el aviso"),
            symbol: "link",
            lead: String(localized: "Así Spendiem recibe cada aviso de Wallet con el monto y la tarjeta. Son tres toques."),
            taps: [],
            opensShortcuts: true,
            scene: .frames(GuideFrame.connectNotice)
        ),
        // Atajos hands the notification over without its subtitle, which is where Wallet puts
        // the merchant (seen on the owner's iPhone, 2026-10-21): it has to be connected apart.
        GuideStep(
            title: String(localized: "Conecta el comercio"),
            symbol: "bag",
            lead: String(localized: "Wallet manda el nombre de la tienda aparte. Se conecta casi igual que el paso anterior."),
            taps: [],
            opensShortcuts: true,
            scene: .frames(GuideFrame.connectSubtitle)
        ),
        // The same purchase through both automations arrives twice, each with its own text
        // (2026-11-02, second audit): the old one goes.
        GuideStep(
            title: String(localized: "Guárdalo"),
            symbol: "checkmark.circle",
            taps: [],
            warning: ShortcutInstallView.removeOldAutomation,
            opensShortcuts: true,
            scene: .frames(GuideFrame.saveNotice)
        ),
        GuideStep(
            title: String(localized: "Pruébalo"),
            symbol: "creditcard",
            taps: [String(localized: "Al pagar con Apple Pay, toca «Permitir» si iOS te lo pide."),
                   String(localized: "Vuelve a Spendiem y revisa Hoy.")],
            scene: .frames([])
        ),
    ]

    static let notes: [String] = [
        String(localized: WalletSetup.coverage),
        String(localized: "Si se anotó un pago rechazado, compruébalo antes de borrarlo."),
    ]
}

// MARK: - Is it working?

/// Only an actual save on this phone during setup earns the confirmation.
struct CaptureCheck: View {
    /// Close just this sheet. Welcome or the live guide can be underneath.
    let done: () -> Void
    var statusChanged: (Bool) -> Void = { _ in }
    // Read by hand and not with `@AppStorage`: these keys have dots (what keeps them out of
    // the backup), and `UserDefaults` doesn't announce changes to such keys one by one. Read
    // again on any change to the settings and when the app comes back to the front.
    @State private var session = UserDefaults.standard.double(forKey: CaptureArrival.sessionKey)
    @State private var arrived = UserDefaults.standard.double(forKey: CaptureArrival.dateKey)
    /// In the iPhone's language now (`latestText`), not the one it was kept in.
    @State private var arrivedText = CaptureArrival.latestText()
    @State private var pending = UnreadNotice.pending()
    @AccessibilityFocusState private var focusesArrival: Bool
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var proof: CaptureProof {
        CaptureArrival.proof(session: session, arrived: arrived, lastKnown: CaptureArrival.date(
            UserDefaults.standard.double(forKey: WalletWatch.lastArrivalKey)))
    }

    /// «Último pago: hace 2 días. Paga algo acercando el iPhone para comprobar.»
    private static func earlier(_ last: Date) -> String {
        let when = AppClock.relative(last)
        let proveIt = CaptureCopy.proveIt
        return String(localized: "Último pago: \(when). \(proveIt)")
    }

    private func arrival(_ date: Date) -> String {
        let when = AppClock.relative(date)
        if arrivedText.isEmpty {
            return String(localized: "Llegó un pago, \(when).")
        }
        let payment = arrivedText
        return String(localized: "Llegó \(payment), \(when).")
    }

    private static func waitingTitle(_ last: Date?) -> String {
        if last == nil {
            return String(localized: "Esperando tu primer pago")
        }
        return String(localized: "Esperando un pago nuevo")
    }

    var body: some View {
        let proof = proof
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            switch proof {
            case .working(let date): celebration(date).movesAsOne().transition(.unfold)
            case .waiting(let last): waiting(last).movesAsOne().transition(.unfold)
            }
        }
        .padding(Theme.Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .ticketPanel()
        .animation(Theme.Motion.animation(Theme.Motion.toggle, reduceMotion: reduceMotion), value: proof.isWorking)
        .sensoryFeedback(.success, trigger: proof.isWorking) { old, new in !old && new }
        .task { await GuideDebug.deliverPayment() }
        .onAppear(perform: reload)
        .onChange(of: proof.isWorking, initial: true) { _, works in
            statusChanged(works)
            if works { focusesArrival = true }
        }
        // The intents write the arrival straight to `UserDefaults`, often with the app behind.
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)) { _ in reload() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { reload() } }
    }

    /// The best moment of the setup gets its own room (W3, 2026-12-22; it was a line with a check):
    /// it works, the payment that proves it, and the way to see the day.
    @ViewBuilder private func celebration(_ date: Date) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Image(systemName: "checkmark.circle.fill")
                .font(Theme.Symbol.large)
                .foregroundStyle(Theme.good)
                .accessibilityHidden(true)
            Text("Llegó tu pago")
                .font(.ticket(.pageTitle))
                .foregroundStyle(Theme.ink)
            Text(arrival(date))
                .font(.ticket(.body))
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text("Se anotó en este iPhone.")
                .font(.ticket(.callout))
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("guia-comprobacion")
        .accessibilityFocused($focusesArrival)
        Button(action: done) { PrimaryButtonLabel("Cerrar la guía", systemImage: "checkmark") }
            .ticketProminent()
            .accessibilityIdentifier("guia-ver-mi-dia")
    }

    @ViewBuilder private func waiting(_ last: Date?) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxs) {
            Text(pending.isEmpty ? Self.waitingTitle(last) : String(localized: "Hay un pendiente en Hoy"))
                .font(.ticket(.button))
                .foregroundStyle(Theme.ink)
            if pending.isEmpty, let last {
                // A payment from before the guide was opened: said, and not taken as proof.
                Text(Self.earlier(last))
                    .font(.ticket(.detail))
                    .foregroundStyle(Theme.ink)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("guia-comprobacion")
        WalletChecks()
    }

    private func reload() {
        let defaults = UserDefaults.standard
        let newSession = defaults.double(forKey: CaptureArrival.sessionKey)
        let newArrived = defaults.double(forKey: CaptureArrival.dateKey)
        let newText = CaptureArrival.latestText(defaults: defaults)
        let newPending = UnreadNotice.pending(defaults: defaults)
        if newPending != pending { pending = newPending }
        if newSession != session { session = newSession }
        if newText != arrivedText { arrivedText = newText }
        if newArrived != arrived { arrived = newArrived }
    }
}

/// Rare cases stay behind one accessible disclosure on both paths and in the live lesson.
struct WalletChecks: View {
    var body: some View {
        let checks = WalletSetup.checks(usesNotices: ShortcutsVersion.isIOS27)
        DisclosureGroup {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                ForEach(checks.indices, id: \.self) { index in
                    Text(checks[index])
                        .font(.ticket(.callout))
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Text(WalletSetup.noArrival)
                .font(.ticket(.bodyStrong))
                .foregroundStyle(Theme.brass)
                .frame(minHeight: Theme.Size.tapTarget)
        }
        .accessibilityIdentifier("guia-no-llega")
    }
}

#Preview { SetupGuideView().ticketPreview() }
