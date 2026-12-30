import CentavoCore
import SwiftData
import SwiftUI

/// «Recuperar mis gastos» on a new iPhone (2026-12-26, CI-1): one sheet that says what it is waiting
/// for and goes by itself once it is done, straight to «Hoy». It only asks what nobody else can answer.
struct RecoverSheet: View {
    let phone: NewPhone
    /// It has everything back.
    let recovered: () -> Void
    /// «Respaldo», to look at the backups one by one.
    let openBackups: () -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var password = ""
    /// A password being tried: its field stays where it was, off, until it is known.
    @State private var trying = false
    @FocusState private var typing: Bool
    @State private var work: Task<Void, Never>?
    @State private var height: CGFloat = Theme.Size.recoverSheet
    @State private var clock = KeyMonth.Clock()
    /// Where the drawing's cells are in the window, for them to go on to «Hoy» from there.
    @State private var strip = CGRect.zero
    /// They already left.
    @State private var isGone = false
    @State private var glints = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    @ScaledMetric(relativeTo: .body) private var cell = Theme.Size.monthCode

    private var isStill: Bool { MotionPolicy.isStill(reduceMotion: reduceMotion) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.l) {
                if isWaiting {
                    waitingWords
                    drawing
                    leaving
                } else {
                    words
                    if asksPassword { field }
                    buttons
                }
            }
            .padding(.horizontal, Theme.Space.screen)
            .padding(.top, Theme.Space.xxxl)
            .padding(.bottom, typeSize.isAccessibilitySize ? Theme.Space.l : Theme.Space.s)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .shortSheet()
        .presentationDetents([.height(height)])
        .presentationBackground(Theme.background)
        .presentationCornerRadius(Theme.Radius.sheet)
        // Closed with the finger halfway, nobody would know whether it went on.
        .interactiveDismissDisabled()
        // From the welcome the person already said so; over «Hoy» it is asked first.
        .onAppear { clock.waits(Theme.Motion.Key.sheetUp) }
        .onAppear { if phone.step == .idle, !phone.offersBackup { start() } }
        .onDisappear { work?.cancel() }
        .task(id: shines) { await shine() }
        .onChange(of: phone.step) { _, step in
            if step != .opening { trying = false }
            wait = step == .waitingForCloud ? 0 : Theme.Motion.Key.says
            if isWrong { typing = true }
            if step == .done { enter() } else if voiceOver, !isChecking { AccessibilityNotification.Announcement(isWrong ? Self.wrong : title).post() }
        }
    }

    private func start(password: String? = nil, anyway: Bool = false, waits: Bool = false) {
        work?.cancel()
        trying = password != nil
        work = Task { await phone.recover(in: context, password: password, anyway: anyway, waits: waits) }
    }

    private func leave() {
        work?.cancel()
        phone.leave()
        dismiss()
    }

    // MARK: Words

    private var asksFirst: Bool { phone.step == .idle && phone.offersBackup }

    private var isChecking: Bool { trying && phone.step == .opening && !phone.isRestoring }
    private var isWrong: Bool { phone.step == .needsPassword(wrong: true) }
    private var asksPassword: Bool {
        if case .needsPassword = phone.step { true } else { isChecking }
    }

    private static var wrong: String { String(localized: "Esa contraseña no abre este respaldo. Prueba otra vez.") }

    private var title: String { title(of: phone.step) }
    private var detail: String { detail(of: phone.step) }

    private func title(of step: NewPhone.Step) -> String {
        switch step {
        case .opening where isChecking: String(localized: "Este respaldo tiene contraseña")
        case .idle where asksFirst: String(localized: "¿Recuperar tu respaldo?")
        case .idle, .opening, .done: String(localized: "Recuperando tus gastos")
        case .waitingForKey: String(localized: "Esperando a iCloud")
        case .waitingForCloud: String(localized: "iCloud está bajando tus gastos")
        case .asking: String(localized: "No se sabe si faltan gastos por bajar")
        case .needsPassword: String(localized: "Este respaldo tiene contraseña")
        case .differs: String(localized: "Aquí ya hay gastos")
        case .failed: String(localized: "No se pudo recuperar")
        }
    }

    private func detail(of step: NewPhone.Step) -> String {
        switch step {
        case .idle where asksFirst:
            [phone.foundText, String(localized: "Trae tus gastos y tus ajustes; de lo que ya pusiste aquí se guarda una copia. Si ahora no, lo encuentras en Ajustes › Respaldo diario.")]
                .compactMap(\.self).joined(separator: " ")
        case .opening where isChecking: Self.whichPassword
        case .idle, .opening, .done: String(localized: "Tarda unos segundos.")
        case .waitingForKey: String(localized: "Este iPhone aún no puede abrir el respaldo. Puedes esperar o volver a intentarlo más tarde.")
        case .waitingForCloud: String(localized: "En cuanto termine, entras. Si te vas, siguen bajando.")
        case .asking: String(localized: "Si recuperas ahora y luego bajan más, algunos gastos pueden quedar repetidos. Revisa que tengas internet.")
        case .needsPassword: Self.whichPassword
        case .differs(let here, let inBackup):
            here == 1 ? String(localized: "Este iPhone tiene 1 gasto y tu respaldo, \(inBackup). Si lo recuperas, reemplaza lo de aquí y antes se guarda una copia.")
                : String(localized: "Este iPhone tiene \(here) gastos y tu respaldo, \(inBackup). Si lo recuperas, reemplaza lo de aquí y antes se guarda una copia.")
        case .failed(let why): why
        }
    }

    private static var whichPassword: String {
        String(localized: "Escribe la contraseña que elegiste para este respaldo.")
    }

    private var isWaiting: Bool {
        switch phone.step {
        case .idle: !asksFirst
        case .opening: !isChecking
        case .waitingForKey, .waitingForCloud, .done: true
        default: false
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            heading(title)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("recuperar-titulo")
            explanation(detail)
        }
    }

    private func explanation(_ text: String) -> some View {
        Text(text)
            .font(.ticket(.body))
            .foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(.ticket(.heading))
            .foregroundStyle(Theme.ink)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: While it comes

    /// In the room of the longest: from one to the next, only the drawing moves.
    private var waitingWords: some View {
        ZStack(alignment: .topLeading) {
            ForEach([NewPhone.Step.opening, .waitingForKey, .waitingForCloud], id: \.self) { step in
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    heading(title(of: step))
                    explanation(detail(of: step))
                }
            }
            .hidden()
            words
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The key comes; the backup opens and the key is the month; its days fill as they are put in place.
    private var pose: KeyMonth.Pose {
        switch phone.step {
        case _ where phone.brings == nil: .key
        case .done: .full
        case .opening: phone.isRestoring ? .full : .month
        default: .month
        }
    }

    private var isFull: Bool { pose == .full }
    /// Behind the teeth; at once if they were already down.
    @State private var wait = Theme.Motion.Key.says

    private var days: [KeyMonth.Day] { phone.brings?.days ?? KeyMonth.Day.unknown() }

    /// The figure and the month as «Hoy» has them; the key takes the room of both.
    private var drawing: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxs) {
            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                RenderedFade(isShown: isFull, isStill: isStill, wait: wait + clock.lead) {
                    Text("Gastos en tu respaldo").ticketCaption(strong: true).frame(maxWidth: .infinity, alignment: .leading)
                }
                RenderedCount(value: phone.brings?.expenses ?? 0, isShown: isFull, isStill: isStill, wait: wait + clock.lead)
            }
            .padding(.bottom, Theme.Space.xxl + cell)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay {
                KeyMonth(days: days, pose: pose, cell: cell, glints: glints, isBusy: phone.isRestoring, isStill: isStill, clock: clock)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { strip = $0 }
                    .opacity(isGone ? Theme.Opacity.hidden : Theme.Opacity.visible)
            }
            RenderedFade(isShown: pose != .key, isStill: isStill, wait: Theme.Motion.Key.says + clock.lead) { MonthAxis(days: days) }
                .opacity(isGone ? Theme.Opacity.hidden : Theme.Opacity.visible)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Gastos en tu respaldo"))
        .accessibilityValue(Text(phone.brings?.expenses ?? 0, format: .number))
        .accessibilityHidden(pose != .full)
    }

    /// Light runs over the drawing only while something is on its way and somebody can see it.
    private var shines: Bool { isWaiting && phone.step != .done && !phone.isRestoring && scenePhase == .active && !isStill }

    private func shine() async {
        guard shines, (try? await Task.sleep(for: .seconds(Theme.Motion.Key.beforeShine))) != nil else { return }
        for number in 0... {
            glints += 1
            let pause = number < Theme.Motion.Key.firstShines ? Theme.Motion.Key.shines : Theme.Motion.Key.laterShines
            guard (try? await Task.sleep(for: .seconds(pause))) != nil else { return }
        }
    }

    private func enter() {
        land()
        // A picture of this one fades out over «Hoy» (`MonthLanding`): nothing slides under it.
        var leaves = Transaction()
        leaves.disablesAnimations = MonthLanding.shared.isComing
        withTransaction(leaves) { recovered() }
    }

    /// The month goes to its place in «Hoy» while this closes. With the large types it has another one.
    private func land() {
        guard !isStill, !typeSize.isAccessibilitySize, phone.brings != nil,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive }),
              let window = scene.keyWindow
        else { return }
        let cells = CGRect(x: strip.minX, y: strip.maxY - cell, width: strip.width, height: cell)
        MonthLanding.shared.fly(from: .init(cells: cells, days: days), on: clock, height: strip.height, over: window)
        isGone = true
    }

    private var isStaying: Bool { phone.isRestoring || phone.step == .done }

    private var hasOthers: Bool { phone.step == .waitingForKey }

    /// One line, quieter than the words, and always in the same place.
    private var leaving: some View {
        AdaptiveStack {
            QuietButton("Ahora no", identifier: "recuperar-ahora-no", action: leave)
            if !typeSize.isAccessibilitySize { Spacer(minLength: Theme.Space.s) }
            // One under the other, its room is always kept: the sheet doesn't change height.
            if hasOthers || typeSize.isAccessibilitySize {
                QuietButton("Elegir otro respaldo", identifier: "recuperar-otro", action: openBackups)
                    .opacity(hasOthers ? Theme.Opacity.visible : Theme.Opacity.hidden)
                    .disabled(!hasOthers)
                    .accessibilityHidden(!hasOthers)
            }
        }
        .frame(minHeight: Theme.Size.sheetTapTarget)
        .opacity(isStaying ? Theme.Opacity.hidden : Theme.Opacity.visible)
        .disabled(isStaying)
        .accessibilityHidden(isStaying)
    }

    private var field: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            secureField
            if isWrong { NoteText(Self.wrong, color: Theme.danger).accessibilityIdentifier("recuperar-contrasena-problema") }
        }
    }

    private var secureField: some View {
        SecureField("Contraseña", text: $password, prompt: Text("Contraseña").foregroundStyle(Theme.faint))
            .font(.ticket(.field))
            .textContentType(.password)
            .focused($typing)
            .disabled(isChecking)
            .submitLabel(.go)
            .onSubmit { if !password.isEmpty { start(password: password) } }
            .padding(Theme.Space.m)
            .frame(minHeight: Theme.Size.sheetTapTarget)
            .ticketPanel()
            .accessibilityIdentifier("recuperar-contrasena")
    }

    // MARK: What can be done

    private var buttons: some View {
        VStack(spacing: Theme.Space.xxs) {
            switch phone.step {
            case .idle where asksFirst: primary("Recuperar mis gastos") { start() }
            case .asking:
                primary("Seguir esperando") { start(waits: true) }
                SecondaryButton("Recuperar ahora", identifier: "recuperar-ahora") { start(anyway: true) }
            case _ where asksPassword:
                primary("Abrir mi respaldo") { start(password: password) }.disabled(password.isEmpty || isChecking)
            case .differs: primary("Ver mis respaldos", action: openBackups)
            case .failed:
                primary("Intentar otra vez") { start() }
                SecondaryButton("Elegir otro respaldo", identifier: "recuperar-otro", action: openBackups)
            default: EmptyView()
            }
            SecondaryButton("Ahora no", identifier: "recuperar-ahora-no", action: leave)
                .opacity(phone.isRestoring ? Theme.Opacity.hidden : Theme.Opacity.visible)
                .disabled(phone.isRestoring)
                .accessibilityHidden(phone.isRestoring)
        }
        .frame(maxWidth: .infinity)
    }

    private func primary(_ title: LocalizedStringResource, action: @escaping () -> Void) -> some View {
        Button(action: action) { PrimaryButtonLabel(title) }
            .ticketProminent()
            .accessibilityIdentifier("recuperar-principal")
    }
}
