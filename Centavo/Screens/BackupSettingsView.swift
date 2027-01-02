import CentavoCore
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// «Respaldo diario» in Ajustes: how it stands, where it goes, a backup now, and restoring one.
/// It runs by itself once a day (`DailyBackup.runIfDue`), and opens with a key in the person's
/// iCloud unless they want a password of their own (CI-1, 2026-12-26).
struct BackupSettingsView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var iconColumn = Theme.Size.iconColumn
    /// What it does as soon as it opens. `.newest`: the welcome's «¿Ya usabas Spendiem? Restaurar un
    /// respaldo» (2026-11-19), the same steps as «Restaurar respaldo». `.list`: «Elegir otro respaldo»
    /// on a new iPhone, whose newest is the one that didn't open (CI-1). `.page`: «Pruébalo» of «Novedades», which only shows it.
    enum Start { case newest, list, page }
    var start: Start?

    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var hasPassword = BackupPassword.lookup() != .missing
    @State private var newPassword = ""
    @State private var repeated = ""
    @State private var changingPassword = false
    /// Access to Spendiem's iCloud Drive folder, independent of the last upload.
    @State private var hasCloud = DailyBackup.hasCloud
    /// «Usar mi propia contraseña», still to be written.
    @State private var wantsPassword = false
    /// What is being written is the password their backups already have, not a new one; and it didn't open them.
    @State private var writesTheirs = false
    @State private var isWrong = false
    @State private var droppingPassword = false
    @State private var hadAutomation = ThisPhone.hadAutomation
    /// The restore waiting for iCloud to finish, which goes on by itself.
    @State private var waitingForCloud: Task<Void, Never>?
    @State private var showsPrevious = false
    @State private var shownPassword: String?
    /// Clearing a wrapped password after Face ID must not pull Change up with it.
    @State private var revealedSize: CGSize?

    @State private var folderName = DailyBackup.folderName
    @State private var choosingFolder = false
    /// What the folder being picked is for: one picker for the three.
    @State private var folderPurpose = FolderPurpose.backup

    @State private var last = DailyBackup.lastBackup
    @State private var cloud = DailyBackup.cloudState()
    /// The last backup was written apart (this phone had less than the one in the folder).
    @State private var aside = DailyBackup.aside
    @State private var confirmingTrust = false
    /// How many expenses this phone has when «Este iPhone es el bueno» is tapped.
    @State private var countNow: Int?
    /// The folder picked is only on this phone: said once, when it's picked.
    @State private var localFolder = false
    @State private var working = false
    /// The backup being made, from the first expense until iCloud has it (`BackupDrawing`).
    @State private var stage: BackupStage?
    /// A retry while waiting starts with a fresh month, even if the previous key is still visible.
    @State private var attempt = 0
    @State private var month = KeyMonth.Day.unknown()
    @State private var following: Task<Void, Never>?
    @State private var returningToOwn = false
    /// Nobody watches iCloud once the screen is gone.
    @State private var isHere = false
    /// Only while the data is being replaced (not while opening a file or backing up, which
    /// read or write iCloud and could wait long): «‹» is hidden then.
    @State private var replacing = false
    /// «Restaurar un respaldo» from the welcome, waiting for the screen to settle.
    @State private var askingToRestore: Task<Void, Never>?
    /// «Seguir respaldando aquí» under way (Face ID, the password, the folder): «‹» is hidden,
    /// or leaving between its steps dropped the setup without a word (independent review).
    @State private var settingUp = false
    @State private var problem: String?
    @State private var problemTitle = ""
    /// What solves the problem being said, when a button here does.
    @State private var problemFix: DailyBackup.Failure.Fix?
    /// Choosing the folder or writing the password to solve a backup that failed: once done, it backs up.
    @State private var fixing = false
    private enum PasswordField { case first, repeatPassword }
    @FocusState private var writingPassword: PasswordField?
    @State private var passwordTravel: PasswordTravel?
    @State private var leavingEditor: PasswordEditor?

    @State private var choosingFile = false
    @State private var fileToOpen: URL?
    @State private var typedPassword = ""
    @State private var askingPassword = false
    /// The password typed a moment ago didn't open the file: the alert says so.
    @State private var wrongTry = false
    @State private var pending: BackupPayload?
    /// The password that opened `pending`, to lock the safety copy when this phone has none.
    @State private var openedWith: String?
    /// What a restore has to do first with what's on this phone, read when the file opens.
    @State private var safetyPlan = BackupSafetyPlan.copyToFolder
    /// A restore that worked: what it brought, where the copy of before went, and whether
    /// «Seguir respaldando aquí» is offered.
    @State private var outcome: RestoreOutcome?
    /// The copy before restoring couldn't be written to the folder: another one is asked for.
    @State private var needsCopyFolder: BackupPayload?
    /// The backup to restore when it can't be known whether iCloud finished (`CloudImport`).
    @State private var cloudUnknown: BackupPayload?
    /// This phone was restored and has no daily backup set up: a line says so.
    @State private var notSetUp = DailyBackup.needsSetUpAfterRestore
    /// «Seguir respaldando aquí» worked: what's set, and what's still missing (the automation).
    @State private var setUpMessage: String?

    /// Copies «antes de restaurar» left inside the app by earlier restores.
    @State private var copies = DailyBackup.strandedCopies()
    @State private var removingCopy: BackupSafetyCopy?
    @State private var movingCopy: URL?
    @State private var moving = false

    private static let minimumLength = 8
    /// `start` already asked, once: coming back from a picker doesn't ask again.
    @State private var askedToRestore = false

    var body: some View {
        withPickers
            .modifier(RestoreAlerts(pending: $pending, outcome: $outcome, needsCopyFolder: $needsCopyFolder,
                                    cloudUnknown: $cloudUnknown,
                                    question: restoreQuestion, done: doneText,
                                    restore: { restore($0) }, restoreAnyway: { restore($0, anyway: true) }, keepWaiting: { waitForCloud(then: $0) },
                                    pickCopyFolder: askCopyFolder,
                                    keep: { Task { await keepBackingUp() } },
                                    later: { DailyBackup.sayLater() }))
            .alert("Respaldo configurado", isPresented: Self.shown($setUpMessage)) {
                Button("Entendido, cerrar", role: .cancel) { setUpMessage = nil }
            } message: {
                Text(setUpMessage ?? "")
            }
            .alert("Esa carpeta está solo en este iPhone", isPresented: $localFolder) {
                Button("Elegir otra") { folderPurpose = .backup; choosingFolder = true }
                Button("Usarla así", role: .cancel) { backUpAfterMoving() }
            } message: {
                Text("Si pierdes el iPhone, el respaldo se pierde con él. Elige una carpeta dentro de iCloud Drive.")
            }
            .alert("¿Guardar en la carpeta de Spendiem?", isPresented: $returningToOwn) {
                Button("Usar la de Spendiem") { useOwnFolder() }
                Button("Dejarla como está", role: .cancel) {}
            } message: {
                Text("Los respaldos nuevos irán a iCloud Drive › Spendiem. Los que ya tienes se quedan en «\(folderName ?? "")».")
            }
            .alert("¿Dejar de usar tu contraseña?", isPresented: $droppingPassword) {
                Button("Dejar de usarla") { Task { await dropPassword() } }
                Button("Conservarla", role: .cancel) {}
            } message: {
                Text("Los respaldos nuevos dependerán de iCloud para abrirse en otro iPhone. Los anteriores seguirán usando tu contraseña.")
            }
            .alert(problemTitle, isPresented: Self.shown($problem)) {
                if let problemFix { Button(Self.title(of: problemFix)) { solve(problemFix) } }
                if problemFix == .folder, canReturnToOwn { Button("Usar la de Spendiem en iCloud") { useOwnFolder() } }
                Button("Entendido, cerrar", role: .cancel) { problem = nil }
            } message: {
                Text(problem ?? "")
            }
            .confirmsRemoval(of: $removingCopy, question: { copy in
                TicketQuestion(title: String(localized: "¿Borrar esta copia?"), name: copy.title(now: AppClock.now),
                               detail: String(localized: "Antes de restaurar"),
                               note: String(localized: "Es lo que había en este iPhone antes de esa restauración. No se puede deshacer."))
            }) { copy in
                DailyBackup.removeStranded(copy)
                copies = DailyBackup.strandedCopies()
            }
    }

    /// The form itself. Apart from `body`: the CI's compiler gives up on one long chain.
    private var form: some View {
        sections
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                #if DEBUG
                if DemoData.backupSample { return }
                #endif
                let changes = NotificationCenter.default.notifications(named: .NSUbiquityIdentityDidChange)
                await refreshCloud()
                for await _ in changes { await refreshCloud() }
            }
    }

    /// Drive may have been turned back on in Settings. Wait for the folder lookup, not just the account change.
    private func refreshCloud() async {
        let state = await Task.detached(priority: .utility) {
            _ = DailyBackup.resolveOwnCloud()
            return DailyBackup.cloudState()
        }.value
        guard !Task.isCancelled else { return }
        hasCloud = DailyBackup.hasCloud
        folderName = DailyBackup.folderName
        hasPassword = BackupPassword.lookup() != .missing
        if !working {
            cloud = state
            if stage == .done && standing != .safe { show(nil) }
        }
    }

    private var sections: some View {
        // A non-lazy stack keeps even an offscreen field available for focus. The
        // keyboard scrolls to it once, without a separate scroll-to-top animation.
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                statusSection
                asideSection
                notSetUpSection
                waitingSection
                howSection
                automationSection
                restoreSection
                copiesSection
            }
            .buttonStyle(.plain)
            .padding(.horizontal, Theme.Space.screen)
            .padding(.vertical, Theme.Space.xxl)
        }
        .ticketForm()
        .foregroundStyle(Theme.ink)
        .onChange(of: dynamicTypeSize) { revealedSize = nil }
        .navigationBarTitleDisplayMode(.inline)
        .ticketBarTitle("Respaldo")
        // Not swiped away halfway through a restore: closing it then left the welcome unmarked
        // (independent review, 2026-11-19).
        .interactiveDismissDisabled(working || settingUp)
        // Nor left by «‹» to Ajustes and its «Listo» while the data is replaced: its outcome
        // (where the copy went, «Seguir respaldando aquí») was lost (independent review,
        // 2026-11-19; fourth QA round).
        .navigationBarBackButtonHidden(replacing || settingUp)
        // The check before «Cambiar contraseña» is for who's holding the phone now: leaving the
        // app closes the form, so coming back asks again.
        .onChange(of: scenePhase) { _, phase in
            // Shown after Face ID, it would stay in the app switcher's picture and be there on return.
            if phase != .active { shownPassword = nil }
            // The nightly run may have happened while the app was away.
            if phase == .active { aside = DailyBackup.aside }
            if phase == .background, changingPassword { cancelChanging() }
        }
        .navigationDestination(isPresented: $showsPrevious) {
            PreviousBackupsView(open: { url in goBack { await openPrevious(url) } },
                                pickFile: { goBack { await startRestoring(pickingFile: true) } })
        }
        .onDisappear {
            shownPassword = nil
            revealedSize = nil
            isHere = false
            following?.cancel()
            leavingEditor = nil
            passwordTravel = nil
            askingToRestore?.cancel()
            // Nobody would see it replace everything minutes later (independent review, 2026-12-26).
            stopWaiting()
        }
        .onAppear {
            isHere = true
            cloud = DailyBackup.cloudState()
            aside = DailyBackup.aside
            hasCloud = DailyBackup.hasCloud
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-centavo-carpeta-elegida") { pickSample() }
            if DemoData.backupSample { showSample() }
            #endif
            // Seen here, «Hoy» doesn't repeat it for a week.
            if !isReady { DailyBackup.sayLater() }
            // The one of today may still be going up.
            // Left halfway, what it said then is asked again, or the button would stay off.
            if cloud == .uploading || stage?.isBusy == true, !working { following?.cancel(); following = Task { await follow() } }
        }
        // The copies that are also in the folder, byte for byte, don't need to stay in the app.
        .task {
            if let start, start != .page, !askedToRestore {
                askedToRestore = true
                // Once Ajustes and this screen have finished coming in, and apart from the
                // tidying below: asked mid-transition, with no passcode to ask first, UIKit
                // dropped the file picker and its flag stayed on (independent review, 2026-11-19).
                // Left with «‹» before it starts: nothing is asked (Face ID came up over Ajustes
                // or «Hoy» after the screen was gone; independent review, 2026-11-19).
                askingToRestore = Task {
                    try? await Task.sleep(for: .seconds(Theme.Motion.Restore.afterArrival))
                    guard !Task.isCancelled else { return }
                    if start == .list { showsPrevious = true } else { await startRestoring() }
                }
            }
            await Task.detached { _ = DailyBackup.tidyStrandedCopies() }.value
            copies = DailyBackup.strandedCopies()
        }
    }

    /// The system's pickers: a folder (for the backup, for the copy before restoring, or to keep
    /// backing up here), the file to restore, and where a copy left in the app goes.
    private var withPickers: some View {
        form
            // The form with a cancel: closing the picker without a folder has to be known (the
            // copy before a restore).
            .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder], allowsMultipleSelection: false,
                          onCompletion: { pickedFolder($0.map(\.first)) }, onCancellation: { pickedFolder(.success(nil)) })
            .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.spendiemBackup, .data]) { result in
                guard case .success(let url) = result else { return }
                open(url, password: BackupPassword.read())
            }
            .alert("Contraseña del respaldo", isPresented: $askingPassword) {
                SecureField("Contraseña", text: $typedPassword)
                Button("Cancelar", role: .cancel) { typedPassword = ""; wrongTry = false }
                Button("Abrir") {
                    if let fileToOpen { open(fileToOpen, password: typedPassword, typed: true) }
                    typedPassword = ""
                }
            } message: {
                Text(passwordAsk)
            }
            // On its own view: two pickers of the same kind on one view can hide each other.
            .background {
                Color.clear.fileMover(isPresented: $moving, file: movingCopy) { result in
                    movingCopy = nil
                    copies = DailyBackup.strandedCopies()
                    if case .failure = result {
                        fail("No se guardó la copia", String(localized: "Sigue guardada dentro de Spendiem. Intenta otra vez."))
                    }
                }
            }
    }

    // MARK: Sections

    /// A restored phone without a daily backup: said here until it's set up, and in «Hoy».
    @ViewBuilder private var notSetUpSection: some View {
        if notSetUp && !isReady {
            BackupCard {
                NoteText(BackupSetupReminder.text, color: Theme.ink)
                    .accessibilityIdentifier("respaldo-sin-configurar")
                    // Seen here, «Hoy» doesn't repeat it for a week.
                    .onAppear { DailyBackup.sayLater() }
                if openedWith != nil || hasPassword {
                    Button { Task { await keepBackingUp() } } label: {
                        IconRow("Seguir respaldando aquí", systemImage: "arrow.triangle.2.circlepath") { EmptyView() }
                    }
                    .disabled(working)
                    .accessibilityIdentifier("respaldo-seguir-aqui")
                }
            } footer: {
                HintText("La contraseña y la carpeta no viajan en el respaldo.")
            }
        }
    }

    private var passwordOpen: Bool {
        changingPassword || (!hasPassword && (!hasCloud || wantsPassword))
    }

    /// Freeze only presentation while the fields close. The passwords themselves
    /// are cleared immediately, even on a reversal or on leaving the app.
    private struct PasswordEditor {
        let changing: Bool
        let existing: Bool
        let cancellable: Bool
        let problem: String?
        let fromRetry: Bool
        let retry: DailyBackup.Failure.Fix?
    }

    private var editor: PasswordEditor {
        if let leavingEditor { return leavingEditor }
        let fix = stage == nil ? pendingFix : nil
        return PasswordEditor(changing: hasPassword, existing: writesTheirs,
                              cancellable: hasCloud || wantsPassword, problem: passwordProblem,
                              fromRetry: fixing && wantsPassword, retry: fix == .folder ? nil : fix)
    }

    private var passwordFields: some View {
        VStack(alignment: .leading, spacing: Theme.Space.none) {
            if !hasCloud && !editor.changing {
                Divider()
                if let retry = editor.retry {
                    fixes(retry).padding(.vertical, Theme.Size.formRowAir)
                } else {
                    Button { writingPassword = .first } label: {
                        LinkActionLabel("Poner contraseña", alignment: .leading)
                    }
                    .disabled(working)
                    .accessibilityIdentifier("respaldo-poner-contrasena")
                    .padding(.vertical, Theme.Size.formRowAir)
                }
            }
            Divider()
            passwordControls
                .animation(Theme.Motion.animation(Theme.Motion.fold, reduceMotion: isStill), value: editor.problem == nil)
            passwordHint.padding(.bottom, Theme.Size.formRowAir)
        }
    }

    private var passwordControls: some View {
        BackupPasswordRows {
            passwordField
            if !editor.existing {
                Divider()
                secureEntry("Repítela", text: $repeated, prompt: Text("Repítela"), field: .repeatPassword)
                    .textContentType(.newPassword)
                    .accessibilityIdentifier("respaldo-repite")
            }
            if let problem = editor.problem {
                NoteText(problem, color: Theme.danger)
                    .accessibilityIdentifier("respaldo-contrasena-problema")
            }
            Divider()
            Button(action: keepPassword) {
                LinkActionLabel("Guardar contraseña", alignment: .leading)
            }
            .disabled(!passwordIsValid || working)
            // With VoiceOver the red line under the fields was silent and the button only said
            // «atenuado» (2026-11-18): the button says why, and a new reason is spoken once.
            .accessibilityHint(passwordProblem ?? "")
            .onChange(of: passwordProblem) { _, problem in
                if voiceOver, let problem { AccessibilityNotification.Announcement(problem).post() }
            }
            .accessibilityIdentifier("respaldo-guardar-contrasena")
            if editor.changing {
                Divider()
                Button(action: cancelChanging) {
                    Text("Conservar la contraseña")
                        .font(.ticket(.body))
                        .foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity, minHeight: Theme.Size.tapTarget, alignment: .leading)
                }
                .accessibilityIdentifier("respaldo-cancelar-cambio")
            } else if editor.existing {
                Divider()
                Button { newPassword = ""; fold { writesTheirs = false } } label: {
                    Text("No la recuerdo: crear una nueva")
                        .font(.ticket(.body))
                        .foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity, minHeight: Theme.Size.tapTarget, alignment: .leading)
                }
                .accessibilityIdentifier("respaldo-no-la-recuerdo")
            } else if editor.cancellable {
                Divider()
                Button(action: cancelChanging) {
                    Text("Seguir sin contraseña")
                        .font(.ticket(.body))
                        .foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity, minHeight: Theme.Size.tapTarget, alignment: .leading)
                }
                .accessibilityIdentifier("respaldo-sin-contrasena")
            }
        }
    }

    @ViewBuilder private var passwordHint: some View {
        if editor.changing {
            HintText("Los respaldos que ya tienes se abren con la contraseña anterior.")
        } else if editor.existing {
            HintText("Es la que abre los respaldos que ya tienes.")
        } else {
            HintText("La contraseña se usará en los próximos respaldos. Guárdala también en la app Contraseñas.")
        }
    }

    private var passwordField: some View {
        secureEntry("Contraseña", text: $newPassword, prompt: passwordPrompt, field: .first)
            .textContentType(editor.existing ? .password : .newPassword)
            .onChange(of: newPassword) { isWrong = false }
            .onChange(of: passwordOpen, initial: true) { _, open in
                if open && editor.fromRetry { writingPassword = .first }
            }
            .accessibilityIdentifier("respaldo-contrasena")
    }

    /// A native prompt is limited to one line. Let the same words wrap at
    /// large sizes and keep their height when the first bullet replaces them.
    private func secureEntry(_ title: LocalizedStringKey, text: Binding<String>, prompt: Text,
                             field: PasswordField) -> some View {
        ZStack(alignment: .leading) {
            prompt
                .foregroundStyle(Theme.faint)
                .fixedSize(horizontal: false, vertical: true)
                .opacity(text.wrappedValue.isEmpty ? Theme.Opacity.visible : Theme.Opacity.hidden)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
            SecureField(title, text: text, prompt: Text(verbatim: ""))
                .textFieldStyle(.plain)
                .focused($writingPassword, equals: field)
                // With the keyboard up, «Guardar contraseña» can sit behind it: Return moves on and then saves.
                .submitLabel(field == .first && !editor.existing ? .next : .done)
                .onSubmit { submitPassword(from: field) }
                .accessibilityHint(prompt)
        }
        .font(.ticket(.field))
        .frame(minHeight: Theme.Size.tapTarget)
        .contentShape(Rectangle())
        .onTapGesture { writingPassword = field }
    }

    private var passwordPrompt: Text {
        editor.existing ? Text("Tu contraseña de siempre") : Text("Contraseña, mínimo \(Self.minimumLength)")
    }

    /// Whether the person's expenses are safe, first of all, and the one thing to do about it (A2,
    /// 2026-12-22): the screen opened on the password.
    private var statusSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                statusHeading
                if stage == nil, !isLostFolder, pendingFix == .folder {
                    fixes(.folder).padding(.horizontal, Theme.Size.rowInset)
                }
                if let warning = BackupSetupReminder.openingWarning(hasCloud: hasCloud, hasPassword: hasPassword, hasBackup: last != nil),
                   pendingFix != .theirPassword {
                    WarningText(warning)
                        .padding(.horizontal, Theme.Size.rowInset)
                        .accessibilityIdentifier("respaldo-solo-aqui")
                }
            }
            if isLostFolder {
                lostFolderButtons
            } else if standing != .notSetUp {
                backUpButton
            }
            if stage == nil, let code = failureCode {
                HintText(code)
                    .padding(.horizontal, Theme.Size.rowInset)
                    .accessibilityIdentifier("respaldo-codigo")
            }
        }
    }

    /// Measure the captions at this width and type size before the first tap.
    /// The key occupies the same space at rest, through upload and on completion.
    private var statusHeading: some View {
        VStack(spacing: Theme.Space.xs) {
            ZStack(alignment: .leading) {
                if showsDrawing {
                    ForEach([BackupStage.preparing, .uploading, .waiting, .slow, .done], id: \.self) { one in
                        words(title: String(localized: one.title),
                              detail: one.detail.map { String(localized: $0) } ?? uploadedText(when: today, place: DailyBackup.placeInWords))
                            .hidden()
                            .accessibilityHidden(true)
                    }
                }
                words(title: stage.map { String(localized: $0.title) } ?? standing.title,
                      detail: stage?.detail.map { String(localized: $0) } ?? lastText)
                    .id(stage)
                    .transition(isStill ? .identity : Self.takesTurns)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(Theme.Motion.animation(Theme.Motion.fold, reduceMotion: isStill), value: stage)
            if showsDrawing {
                let drawingID = stage == nil ? nil : attempt
                ZStack {
                    BackupDrawing(stage: stage ?? (standing == .safe ? .done : .waiting), days: month)
                        .id(drawingID)
                        .transition(isStill ? .identity : .opacity)
                }
                .animation(Theme.Motion.animation(Theme.Motion.quick, reduceMotion: isStill), value: drawingID)
            }
        }
        .padding(.horizontal, Theme.Size.rowInset)
    }

    private var showsDrawing: Bool {
        stage != nil || (isReady && !isLostFolder)
    }

    private var backUpButton: some View {
        Button(action: backUpNow) {
            ZStack {
                // On a closed Duo at the largest type the icon cut off even the first word (2026-12-31).
                // One label, never a ViewThatFits: inside the glass it kept the icon alone and grew to fill the
                // screen with the text at its normal size (2027-01-01).
                PrimaryButtonLabel("Respaldar ahora", systemImage: dynamicTypeSize.isAccessibilitySize ? nil : "arrow.clockwise.icloud")
                    .opacity(working && stage == nil ? Theme.Opacity.hidden : Theme.Opacity.visible)
                if working, stage == nil { ProgressView() }
            }
        }
        .ticketProminent()
        // Off until it is up (Torre, 2026-12-27). It lights again if it fails or iCloud has no network.
        .disabled(stage?.isBusy ?? working)
        .accessibilityLabel("Respaldar ahora")
        .accessibilityIdentifier("respaldo-ahora")
    }

    /// The picked folder doesn't open: backing up now would only fail again, so what solves it takes its place (Torre, 2026-12-27).
    private var isLostFolder: Bool { stage == nil && pendingFix == .folder && DailyBackup.lastFailureReason?.failure == .folderGone }

    @ViewBuilder private var lostFolderButtons: some View {
        Button { if canReturnToOwn { useOwnFolder() } else { solve(.folder) } } label: {
            if canReturnToOwn { PrimaryButtonLabel("Usar la de Spendiem en iCloud") } else { PrimaryButtonLabel("Elegir carpeta") }
        }
        .ticketProminent()
        .disabled(working)
        .accessibilityIdentifier(canReturnToOwn ? "respaldo-usar-propia" : "respaldo-resolver")
        if canReturnToOwn {
            Button { solve(.folder) } label: { LinkActionLabel("Elegir otra carpeta") }
                .disabled(working)
                .accessibilityIdentifier("respaldo-resolver")
        }
    }

    private var isStill: Bool { MotionPolicy.isStill(reduceMotion: reduceMotion) }

    private static let takesTurns = AnyTransition.asymmetric(
        insertion: .opacity.animation(.smooth(duration: Theme.Motion.Key.clears).delay(Theme.Motion.Key.hushes)),
        removal: .opacity.animation(.smooth(duration: Theme.Motion.Key.hushes)))

    private func words(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Text(title)
                .font(.ticket(.heading))
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("respaldo-estado")
            NoteText(detail, color: Theme.muted)
                .accessibilityIdentifier("respaldo-ultimo")
        }
    }

    private func fixes(_ fix: DailyBackup.Failure.Fix) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.none) {
            Button { solve(fix) } label: { LinkActionLabel(Self.title(of: fix), alignment: .leading) }
                .disabled(working || (fix != .folder && hasCloud && passwordOpen && !editor.fromRetry))
                .accessibilityIdentifier("respaldo-resolver")
            if fix == .folder, canReturnToOwn {
                Button(action: useOwnFolder) { LinkActionLabel("Usar la de Spendiem en iCloud", alignment: .leading) }
                    .disabled(working)
                    .accessibilityIdentifier("respaldo-usar-propia")
            }
        }
    }

    /// Somewhere to put it and something to lock it with: Spendiem does the rest.
    private var isReady: Bool { folderName != nil && (hasPassword || hasCloud) }

    private var standing: BackupStanding {
        BackupStanding(isSetUp: isReady, last: last, cloud: cloud,
                       lastFailure: DailyBackup.lastFailure, isAside: aside != nil)
    }

    /// The last backup was written apart: what happened and the two ways out.
    @ViewBuilder private var asideSection: some View {
        if let aside {
            BackupCard {
                asideNote(aside)
                trustButton
                restoreInsteadButton
            } footer: {
                HintText(Self.asideHint)
            }
        }
    }

    private var howSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            TimelineView(.animation(paused: passwordTravel == nil)) { _ in
                let frame = isStill ? nil : passwordTravel?.frame(at: CACurrentMediaTime())
                passwordPanel(room: frame?.room ?? (passwordOpen ? 1 : 0),
                              actions: hasPassword ? (frame?.actions ?? 1) : 0)
                    .onChange(of: frame?.finished, initial: true) { _, finished in
                        if passwordTravel != nil, finished == true || isStill {
                            passwordTravel = nil
                            leavingEditor = nil
                        }
                    }
            }
            .transaction { transaction in
                if passwordTravel != nil {
                    transaction.disablesAnimations = true
                    transaction.animation = nil
                }
            }
            HintText(folderHint).padding(.horizontal, Theme.Size.rowInset)
        }
    }

    /// Both entry points can be present after a failed backup. Keep the retry
    /// below the fields when the person taps the ordinary row just above it.
    private func passwordPanel(room: CGFloat, actions: CGFloat) -> some View {
        let below = (passwordOpen || room > 0) && !editor.fromRetry
        return VStack(spacing: Theme.Space.none) {
            BackupPasswordPanel(room: room, actions: actions, open: passwordOpen) {
                whereRow.padding(.vertical, Theme.Size.formRowAir)
                if hasCloud {
                    rowDivider
                    ownPasswordRow.padding(.vertical, Theme.Size.formRowAir)
                    if !below { retryRow(actions: actions) }
                }
            } saved: {
                rowDivider
                passwordRows
            } fields: {
                passwordFields
            }
            if hasCloud && below { retryRow(actions: actions) }
        }
        .padding(.horizontal, Theme.Size.rowInset)
        .ticketPanel()
    }

    @ViewBuilder private func retryRow(actions: CGFloat) -> some View {
        if let retry = editor.retry {
            // When saving also retries the backup, retire its action while the
            // saved-password actions arrive, without dropping a whole row at the end.
            let retiring = passwordTravel?.saved == true && (stage != nil || pendingFix != retry)
            PasswordRoom(share: retiring ? 1 - actions : 1) {
                VStack(spacing: Theme.Space.none) {
                    Divider()
                    fixes(retry).padding(.vertical, Theme.Size.formRowAir)
                }
            }
            .clipped()
            .allowsHitTesting(!retiring)
            .accessibilityHidden(retiring)
        }
    }

    /// With iCloud nothing has to be chosen: another folder is an option, and there is a way back.
    @ViewBuilder private var whereRow: some View {
        if hasCloud {
            Menu {
                Picker("Dónde", selection: Binding { DailyBackup.folderSource == .picked } set: { picks in
                    if !picks, canReturnToOwn { returningToOwn = true }
                }) {
                    Text("La carpeta de Spendiem en iCloud").tag(false)
                    if canReturnToOwn { Text(folderName ?? "").tag(true) }
                }
                Button("Elegir otra carpeta", systemImage: "folder") { folderPurpose = .backup; choosingFolder = true }
            } label: { whereLabel }
                .disabled(working)
                .accessibilityIdentifier("respaldo-carpeta")
        } else {
            Button { folderPurpose = .backup; choosingFolder = true } label: { whereLabel }
                .disabled(working)
                .accessibilityIdentifier("respaldo-carpeta")
        }
    }

    private var whereLabel: some View {
        IconRow("Dónde", systemImage: "folder", endsInWords: true) {
            HStack(spacing: Theme.Space.s) {
                Text(placeName ?? String(localized: "Elegir"))
                    .font(.ticket(.detail))
                    .foregroundStyle(folderName == nil ? Theme.brass : Theme.muted)
                if hasCloud {
                    Image(systemName: "chevron.up.chevron.down")
                        .font(Theme.Symbol.regular)
                        .imageScale(.small)
                        .foregroundStyle(Theme.faint)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private var canReturnToOwn: Bool { hasCloud && DailyBackup.folderSource == .picked }

    private var placeName: String? {
        guard folderName != nil else { return nil }
        // A name in both languages.
        return DailyBackup.folderSource == .picked ? folderName : "iCloud › Spendiem"
    }

    private var ownPasswordRow: some View {
        Button {
            if passwordOpen { cancelChanging() }
            else if hasPassword { droppingPassword = true }
            else { changePasswordPanel { wantsPassword = true } }
        } label: {
            IconRow("Usar mi propia contraseña", systemImage: "lock", endsInWords: true) {
                ZStack(alignment: .trailing) {
                    Text("Sí").hidden()
                    Text(hasPassword ? "Sí" : "No")
                }
                .font(.ticket(.detail))
                .foregroundStyle(Theme.muted)
            }
        }
        .disabled((hasPassword || editor.fromRetry) && (passwordOpen || passwordTravel != nil))
        .accessibilityHint(hasPassword ? "Deja de usar tu contraseña para los respaldos nuevos" : "Solo quien la sepa podrá abrir tus respaldos")
        .accessibilityIdentifier("respaldo-propia")
    }

    private func fold(_ change: () -> Void) {
        withAnimation(Theme.Motion.animation(Theme.Motion.fold, reduceMotion: isStill), change)
    }

    /// Only where it ran: the automation of 21:00 isn't needed any more.
    @ViewBuilder private var automationSection: some View {
        if hadAutomation, isReady {
            BackupCard {
                VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                    Text("Ya puedes borrar la automatización")
                        .font(.ticket(.bodyStrong))
                        .foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    NoteText("El respaldo se hace solo cuando abres la app. En Atajos, abre Automatización y borra la que respalda cada noche. Si la dejas, no pasa nada.")
                }
                .accessibilityElement(children: .combine)
                Button {
                    UserDefaults.standard.removeObject(forKey: ThisPhone.automationKey)
                    fold { hadAutomation = false }
                } label: { LinkActionLabel("Entendido, cerrar", alignment: .leading) }
                    .accessibilityIdentifier("respaldo-automatizacion")
            }
        }
    }

    /// A restore that waits for iCloud says so and can be stopped; nothing has changed yet.
    @ViewBuilder private var waitingSection: some View {
        if waitingForCloud != nil {
            BackupCard {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
                    NoteText("iCloud está bajando tus gastos. En cuanto termine, se restaura tu respaldo. Si sales de aquí, no se restaura.", color: Theme.ink)
                    Spacer(minLength: Theme.Space.none)
                    ProgressView().accessibilityHidden(true)
                }
                .accessibilityIdentifier("respaldo-esperando")
                Button { stopWaiting() } label: { LinkActionLabel("No restaurar", alignment: .leading) }
                    .accessibilityIdentifier("respaldo-no-restaurar")
            }
        }
    }

    /// Between two rows, from where their words start: the same line as the other cards of the page.
    private var rowDivider: some View {
        Divider().padding(.leading, iconColumn + Theme.Space.m)
    }

    @ViewBuilder private var passwordRows: some View {
        Button {
            Task { await reveal() }
        } label: {
            IconRow("Ver contraseña", systemImage: "faceid", endsInWords: true) {
                if let shownPassword {
                    Text(shownPassword)
                        .font(.ticket(.footnote))
                        .foregroundStyle(Theme.ink)
                        .textSelection(.enabled)
                }
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                if shownPassword != nil { revealedSize = size }
                else if size.width != revealedSize?.width { revealedSize = nil }
            }
            .frame(minHeight: shownPassword == nil ? revealedSize?.height : nil)
        }
        .disabled(passwordOpen || passwordTravel != nil)
        .accessibilityIdentifier("respaldo-ver-contrasena")
        .padding(.vertical, Theme.Size.formRowAir)
        rowDivider
        Button {
            if changingPassword { cancelChanging() }
            else { Task { await startChanging() } }
        } label: {
            IconRow("Cambiar contraseña", systemImage: "key") { EmptyView() }
        }
        .accessibilityIdentifier("respaldo-cambiar-contrasena")
        .padding(.vertical, Theme.Size.formRowAir)
    }

    /// Why the last backup went apart, in one line; what to do about it are the two rows under
    /// it, each with its case (owner, 2026-11-11: it was fifty words with both ways mixed).
    private func asideNote(_ aside: BackupAsideNote) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxs) {
            SectionLabel("Respaldo guardado aparte")
                .accessibilityAddTraits(.isHeader)
            NoteText(Self.asideText(aside), color: Theme.ink)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("respaldo-aparte")
    }

    /// One way out of a backup apart: when it applies, quiet, over what it does, in brass.
    private func asideChoice(_ when: LocalizedStringResource, _ action: LocalizedStringResource) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxs) {
            Text(when)
                .font(.ticket(.detail))
                .foregroundStyle(Theme.muted)
            Text(action)
                .font(.ticket(.body))
                .foregroundStyle(Theme.brass)
                .multilineTextAlignment(.leading)
        }
        .frame(maxWidth: .infinity, minHeight: Theme.Size.tallRow, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// «Aquí falta algo»: the same restore as the row further down, offered where it is needed.
    private var restoreInsteadButton: some View {
        Button { Task { await startRestoring() } } label: {
            asideChoice("Aquí falta algo", "Restaurar el respaldo anterior")
        }
        .disabled(working)
        .accessibilityIdentifier("respaldo-aparte-restaurar")
    }

    /// «Este iPhone es el bueno»: asks, checks it's the owner, and writes the daily file from
    /// this phone even with less. The dialog is this screen's own for now.
    private var trustButton: some View {
        Button {
            countNow = try? context.fetchCount(FetchDescriptor<Expense>())
            confirmingTrust = true
        } label: {
            asideChoice("Aquí está lo correcto", "Este iPhone es el bueno")
        }
        .disabled(working)
        .accessibilityIdentifier("respaldo-este-iphone")
        .confirmationDialog("¿Respaldar desde este iPhone?", isPresented: $confirmingTrust, titleVisibility: .visible) {
            Button("Este iPhone es el bueno") { Task { await trustThisPhone() } }
            Button("Conservar el respaldo", role: .cancel) {}
        } message: {
            Text(Self.trustQuestion(expenses: countNow, missingIsHidden: missingIsHidden))
        }
    }

    static func asideText(_ aside: BackupAsideNote, now: Date = AppClock.now) -> String {
        aside.reason(now: now, namesMoney: false)
    }

    static var asideHint: String { String(localized: "El respaldo anterior sigue en tu carpeta, sin cambios.") }

    /// What went apart for is data this version doesn't show («Mi dinero» off, 2026-11-18).
    private var missingIsHidden: Bool { aside?.kind == .noMoney }

    /// `expenses`: what this phone has right now, which may no longer be what the note said.
    /// `missingIsHidden`: the expenses may be the same, so the count alone gave nothing to decide
    /// by (2026-11-18): it says that what's missing isn't on screen.
    static func trustQuestion(expenses: Int?, missingIsHidden: Bool = false) -> String {
        var rest = String(localized: "El respaldo de hoy se guardará con lo que hay en este iPhone, aunque tenga menos. El respaldo que tenía más no se borra: queda guardado con «reemplazado» en el nombre.")
        if missingIsHidden {
            let hidden = String(localized: "Lo que le falta a este iPhone es una parte de tus datos que la app no muestra; el respaldo de hoy se guardaría sin ella.",
                                comment: "Before «Este iPhone es el bueno»: the missing part is hidden data, don't name it")
            rest = hidden + " " + rest
        }
        guard let expenses else { return rest }
        let has: String
        if expenses == 1 {
            has = String(localized: "Este iPhone tiene ahora 1 gasto.")
        } else {
            has = String(localized: "Este iPhone tiene ahora \(expenses) gastos.")
        }
        return has + " " + rest
    }

    /// Copies «antes de restaurar» that earlier restores left inside the app, where Archivos
    /// doesn't show them (2026-11-11): each can be restored, taken out to Archivos or deleted.
    @ViewBuilder private var copiesSection: some View {
        if !copies.isEmpty {
            BackupCard {
                ForEach(copies) { copy in
                    Menu {
                        Button("Restaurar", systemImage: "clock.arrow.circlepath") { Task { await restoreCopy(copy) } }
                        Button("Guardar en Archivos", systemImage: "folder") { move(copy) }
                        Button("Borrar", systemImage: "trash", role: .destructive) { removingCopy = copy }
                    } label: {
                        IconRow(copy.title(now: AppClock.now), systemImage: "doc.badge.clock") {
                            Image(systemName: "ellipsis")
                                .font(Theme.Symbol.regular)
                                .foregroundStyle(Theme.muted)
                                .accessibilityHidden(true)
                        }
                    }
                    .disabled(working)
                    .accessibilityIdentifier("respaldo-copia")
                }
            } header: {
                Text("Copias de antes de restaurar").ticketCaption()
            } footer: {
                HintText("Lo que había en este iPhone antes de restaurar. Se abren con la contraseña que tenías ese día.")
            }
        }
    }

    /// Under «Carpeta»: with none picked and iCloud on, the backup already goes to iCloud (R1).
    private var folderHint: String {
        if folderName == nil { return String(localized: "Elige una carpeta de otro servicio para guardar la copia fuera de este iPhone.") }
        let runs = String(localized: "Se hace solo cada día, al abrir la app. Se guardan los últimos 30 días y uno por mes.")
        guard DailyBackup.folderSource == .picked, let folderName else {
            return String(localized: "Están en iCloud Drive › Spendiem. Si vacías esa carpeta, se borran tus respaldos.") + "\n" + runs
        }
        let warning = String(localized: "Están en «\(folderName)». Si vacías esa carpeta, se borran tus respaldos.")
        guard isReady else { return warning }
        return (hasCloud ? warning + " " + String(localized: "No tiene que ser esa: en «Dónde» puedes usar la de Spendiem.") : warning) + "\n" + runs
    }

    private var restoreSection: some View {
        BackupCard {
            Button { Task { await startRestoring() } } label: {
                IconRow("Restaurar respaldo", systemImage: "clock.arrow.circlepath") { EmptyView() }
            }
            .disabled(working)
            .accessibilityIdentifier("respaldo-restaurar")
            // The newest opens by itself (R1); an older one, or one elsewhere, from here.
            if folderName != nil {
                Button { showsPrevious = true } label: {
                    IconRow("Ver mis respaldos", systemImage: "tray.full") { RowChevron(.opens) }
                }
                .disabled(working)
                .accessibilityIdentifier("respaldo-anteriores")
            }
        } footer: {
            HintText("Antes de restaurar ves de qué día es y cuántos gastos trae. Nada cambia hasta que confirmas.")
        }
    }

    #if DEBUG
    /// `-centavo-carpeta-elegida`: another folder picked by hand, as whoever comes from an old version.
    private func pickSample() {
        let folder = URL.temporaryDirectory.appending(path: "Downloads")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? DailyBackup.choose(folder: folder)
        folderName = DailyBackup.folderName
    }

    /// `-centavo-respaldo-ejemplo -centavo-sin-icloud`: a previous backup, now without Drive.
    private func showSample() {
        let said = ProcessInfo.processInfo.arguments
        hasPassword = said.contains("-centavo-con-contrasena")
        folderName = hasCloud ? "Spendiem" : DailyBackup.folderName
        cloud = hasCloud ? .uploaded : nil
        hadAutomation = said.contains("-centavo-automatizacion")
        last = Calendar.current.date(bySettingHour: 9, minute: 41, second: 0, of: AppClock.now)
        // «-centavo-respaldo-fallo folderGone»: the first one failed, and why.
        if let place = said.firstIndex(of: "-centavo-respaldo-fallo"), said.indices.contains(place + 1),
           let failure = DailyBackup.Failure.saidOfABackup.first(where: { $0.name == said[place + 1] }) {
            last = nil
            DemoData.showBackupFailure(failure, at: AppClock.now)
        }
    }
    #endif

    // MARK: Actions

    /// What solves the last failure, while no backup has worked since.
    private var pendingFix: DailyBackup.Failure.Fix? {
        guard let failed = DailyBackup.lastFailure, failed > (last ?? .distantPast) else { return nil }
        return DailyBackup.lastFailureReason?.failure.fix
    }

    static func title(of fix: DailyBackup.Failure.Fix) -> String {
        switch fix {
        case .folder: String(localized: "Elegir carpeta")
        case .ownPassword: String(localized: "Crear una contraseña")
        case .theirPassword: String(localized: "Escribir mi contraseña")
        }
    }

    private func solve(_ fix: DailyBackup.Failure.Fix) {
        fixing = true
        switch fix {
        case .folder:
            folderPurpose = .backup
            choosingFolder = true
        case .ownPassword, .theirPassword:
            // An existing field can take focus now. A new one takes it at insertion.
            if passwordOpen { writingPassword = .first }
            changePasswordPanel { wantsPassword = true; writesTheirs = fix == .theirPassword }
        }
    }

    private var passwordIsValid: Bool {
        writesTheirs ? !newPassword.isEmpty && !isWrong : newPassword.count >= Self.minimumLength && newPassword == repeated
    }

    /// Why «Guardar contraseña» is off, once there's something typed to say it about.
    private var passwordProblem: String? {
        if writesTheirs { return isWrong ? String(localized: "Esa contraseña no abre tus respaldos. Prueba otra vez.") : nil }
        if !newPassword.isEmpty, newPassword.count < Self.minimumLength {
            let minimum = Self.minimumLength
            return String(localized: "Mínimo \(minimum) caracteres.")
        }
        if !repeated.isEmpty, repeated != newPassword { return String(localized: "No coinciden.") }
        return nil
    }

    /// The password alert's line: the first ask, or a retry after one that didn't open it.
    private var passwordAsk: String {
        if wrongTry { return String(localized: "Esa contraseña no abre este respaldo. Prueba otra vez.") }
        return String(localized: "Escribe la contraseña con la que se guardó este respaldo.")
    }

    /// The number the system gave, only while the failure is what the screen says.
    private var failureCode: String? {
        guard let failed = DailyBackup.lastFailure, failed > (last ?? .distantPast) else { return nil }
        return DailyBackup.lastFailureCode()
    }

    private var today: String {
        let time = AppClock.now.formatted(date: .omitted, time: .shortened)
        return String(localized: "hoy, \(time)")
    }

    private func uploadedText(when: String, place: String?) -> String {
        place.map { String(localized: "Último respaldo: \(when), en \($0).") } ?? String(localized: "Último respaldo: \(when), en iCloud.")
    }

    private var lastText: String {
        guard let last else { return DailyBackup.firstText(isReady: isReady) }
        let time = last.formatted(date: .omitted, time: .shortened)
        let when = AppClock.isToday(last) ? String(localized: "hoy, \(time)") : AppClock.relative(last, locale: .current)
        var text: String
        switch cloud {
        case .uploading: text = String(localized: "Último respaldo: \(when). Guardado, aún no sube a iCloud.").withSingleStops
        case .failed: text = String(localized: "Último respaldo: \(when). Guardado en el iPhone, pero no pudo subir a iCloud: revisa que tengas espacio.").withSingleStops
        case .local: text = String(localized: "Último respaldo: \(when). Está solo en este iPhone: elige una carpeta en iCloud Drive.").withSingleStops
        case .uploaded: text = uploadedText(when: when, place: DailyBackup.lastPlace)
        case nil: text = String(localized: "Último respaldo: \(when)")
        }
        if let failed = DailyBackup.lastFailure, failed > last {
            // Which failure it was when that says what to restore (2026-11-19).
            text += "\n" + DailyBackup.lastFailureText()
        }
        return text
    }

    /// The one their backups already have: tried on the newest before it is kept.
    private func saveTheirs() {
        guard passwordIsValid, !working else { return }
        working = true
        let secret = newPassword
        Task {
            let answer = await Task.detached { Result { try DailyBackup.isTheirs(secret) } }.value
            working = false
            guard newPassword == secret else { return }
            switch answer {
            case .success(true): savePassword()
            case .success(false): isWrong = true
            case .failure(let error): fail("No se guardó la contraseña", message(for: error))
            }
        }
    }

    private func submitPassword(from field: PasswordField) {
        if field == .first && !editor.existing {
            writingPassword = .repeatPassword
        } else if passwordIsValid && !working {
            keepPassword()
        }
    }

    private func keepPassword() {
        if writesTheirs { saveTheirs() } else { savePassword() }
    }

    private func savePassword() {
        guard passwordIsValid else { return }
        guard BackupPassword.save(newPassword) else {
            if hasPassword {
                fail("No se guardó la contraseña", String(localized: "La anterior sigue igual. Intenta otra vez."))
            } else {
                fail("No se guardó la contraseña", String(localized: "Intenta otra vez. Sin contraseña no se puede respaldar."))
            }
            return
        }
        let defaults = UserDefaults.standard, password = newPassword
        defaults.removeObject(forKey: DailyBackup.usesKeyKey)
        if hasPassword, defaults.string(forKey: DailyBackup.passwordInCloudKey) == "si" {
            // The person already said theirs goes in their iCloud: the new one too. If it can't, it is asked again.
            Task.detached {
                guard (try? BackupKeys.live.keepInCloud(password, now: AppClock.now)) == nil else { return }
                UserDefaults.standard.removeObject(forKey: DailyBackup.passwordInCloudKey)
            }
        } else if wantsPassword {
            // Whoever leaves the key for a password of their own doesn't want it in iCloud.
            defaults.set("no", forKey: DailyBackup.passwordInCloudKey)
        }
        closePasswordPanel(saved: true)
        backUpIfFixed()
    }

    private func backUpIfFixed() {
        guard fixing else { return }
        fixing = false
        backUpNow()
    }

    /// Back to the key in iCloud: the owner first, and only once the password stays kept on this
    /// phone, where it goes on opening what it locked.
    private func dropPassword() async {
        guard await OwnerCheck.confirm(reason: String(localized: "Para cambiar la contraseña del respaldo.")) else { return }
        let dropped = await Task.detached { () -> Bool in
            guard let password = BackupPassword.read(), BackupKeys.live.keepHere(password, now: AppClock.now) else { return false }
            UserDefaults.standard.set(true, forKey: DailyBackup.usesKeyKey)
            guard BackupPassword.forget() else { UserDefaults.standard.removeObject(forKey: DailyBackup.usesKeyKey); return false }
            return true
        }.value
        guard dropped else { return fail("No se quitó la contraseña", String(localized: "Sigue como estaba. Intenta otra vez.")) }
        shownPassword = nil
        revealedSize = nil
        fold { hasPassword = false }
    }

    /// From the list of backups: once this screen is back, so what it asks isn't dropped.
    private func goBack(then action: @escaping () async -> Void) {
        showsPrevious = false
        Task {
            try? await Task.sleep(for: .seconds(Theme.Motion.Restore.afterArrival))
            await action()
        }
    }

    private func openPrevious(_ url: URL) async {
        guard await OwnerCheck.confirm(reason: String(localized: "Para restaurar un respaldo.")) else { return }
        open(url, password: BackupPassword.read())
    }

    /// «Cambiar contraseña» asks the owner first (2026-11-02 audit): whoever holds the phone
    /// shouldn't be able to lock the next backups with a password only they know.
    private func startChanging() async {
        guard await OwnerCheck.confirm(reason: String(localized: "Para cambiar la contraseña del respaldo.")) else { return }
        shownPassword = nil
        changePasswordPanel { changingPassword = true }
    }

    private func cancelChanging() {
        closePasswordPanel(saved: false)
        fixing = false
    }

    private func closePasswordPanel(saved: Bool) {
        writingPassword = nil
        changePasswordPanel {
            newPassword = ""
            repeated = ""
            if saved { hasPassword = true }
            changingPassword = false
            wantsPassword = false
            writesTheirs = false
        }
    }

    private func changePasswordPanel(_ change: () -> Void) {
        let wasOpen = passwordOpen
        let before = editor
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            change()
            guard wasOpen != passwordOpen else { return }
            passwordTravel = PasswordTravel.starting(at: CACurrentMediaTime(), from: passwordTravel, opening: passwordOpen,
                                                     still: isStill, saved: hasPassword && !before.changing)
            leavingEditor = !passwordOpen && passwordTravel != nil ? before : nil
        }
    }

    /// Restoring opens a backup with the saved password and replaces everything: the owner first.
    /// With backups in Spendiem's own iCloud folder, the newest opens at once (R1): its day and
    /// count show before anything changes. Otherwise, or `pickingFile`, Archivos picks the file.
    private func startRestoring(pickingFile: Bool = false) async {
        guard await OwnerCheck.confirm(reason: String(localized: "Para restaurar un respaldo.")) else { return }
        // With a folder picked by hand, the newest file in Spendiem's own one is an old one.
        if !pickingFile, DailyBackup.folderSource != .picked, let newest = await Task.detached(operation: { DailyBackup.newestInOwnCloud() }).value {
            open(newest, password: BackupPassword.read())
            return
        }
        // Left on by a picker that never came up: off first, a moment, then on again, or setting
        // it would change nothing and the picker would never show.
        if choosingFile {
            choosingFile = false
            try? await Task.sleep(for: .seconds(Theme.Motion.Restore.pickerReset))
        }
        choosingFile = true
    }

    private func reveal() async {
        if shownPassword != nil { shownPassword = nil; revealedSize = nil; return }
        if await BackupPassword.unlock(reason: String(localized: "Para mostrar la contraseña del respaldo.")) {
            shownPassword = BackupPassword.read()
        }
    }

    /// The file is locked and written off the main thread: the screen keeps moving meanwhile.
    private func backUpNow() {
        guard !working else { return }
        Task { await make() }
    }

    private func make(trustingThisPhone: Bool = false) async {
        working = true
        following?.cancel()
        say(.preparing)
        let began = ContinuousClock.now
        do {
            last = try await DailyBackup.runNow(in: context, trustingThisPhone: trustingThisPhone, reading: { month = BroughtMonth($0).days })
            aside = DailyBackup.aside
            // Seen before it closes, however little it took.
            try? await Task.sleep(until: began + .seconds(Theme.Motion.Key.beforeClosing))
        } catch {
            working = false
            show(nil)
            aside = DailyBackup.aside
            return failBackup(error)
        }
        // From here on it can be left: iCloud goes on by itself.
        working = false
        if isHere { following = Task { await follow(closing: true) } }
    }

    /// Until iCloud has it, what iCloud says. `closing`: the month becomes the key first, and is not asked to fill halfway.
    private func follow(closing: Bool = false) async {
        var asked = 0
        // iCloud may not even answer: what it doesn't say in time is said for it.
        let patience = Task {
            try? await Task.sleep(for: .seconds(Theme.Motion.Key.slowAfter))
            if !Task.isCancelled, stage?.isBusy == true, !working { say(.slow) }
        }
        defer { patience.cancel() }
        while !Task.isCancelled {
            let state = await look()
            guard !Task.isCancelled else { return }
            cloud = state
            switch state {
            case .uploaded: return say(stage == nil || standing != .safe ? nil : .done)
            case .uploading: say(.goingUp(isMoving: await Task.detached { DailyBackup.isGoingUp() }.value, since: last))
            // What failed is said in words, and iCloud tries again by itself: it goes on being asked.
            case .failed: say(nil)
            // In a folder outside iCloud nothing goes up.
            case .local, nil: return say(nil)
            }
            asked += 1
            let pause = asked == 1 && closing ? BackupDrawing.closing : asked < Theme.Motion.Key.firstAsks ? Theme.Motion.Key.asks : Theme.Motion.Key.laterAsks
            try? await Task.sleep(for: .seconds(pause))
        }
    }

    private func look() async -> DailyBackup.CloudState? { await Task.detached { DailyBackup.cloudState() }.value }

    /// Reduced motion also cancels the heading and drawing transitions.
    private func show(_ next: BackupStage?) {
        var how = Transaction()
        how.disablesAnimations = isStill
        withTransaction(how) {
            if next == .preparing { attempt += 1 }
            stage = next
        }
    }

    private func say(_ next: BackupStage?) {
        guard next != stage else { return }
        show(next)
        if voiceOver, let next { AccessibilityNotification.Announcement(String(localized: next.title)).post() }
    }

    /// Kept somewhere else from now on: one is made there at once, or what the screen says would be of the other place.
    private func backUpAfterMoving() {
        guard isReady, ((try? context.fetchCount(FetchDescriptor<Expense>())) ?? 0) > 0 else { return }
        backUpNow()
    }

    private func useOwnFolder() {
        guard DailyBackup.useOwnCloud() else { return fail("No se pudo usar esa carpeta", String(localized: "Elige otra.")) }
        folderName = DailyBackup.folderName
        aside = DailyBackup.aside
        fixing = false
        backUpAfterMoving()
    }

    /// A backup that did nothing because another one is being written isn't a problem to show.
    private func failBackup(_ error: Error) {
        if case DailyBackup.Failure.busy = error { return }
        fail("No se pudo respaldar", message(for: error), fix: (error as? DailyBackup.Failure)?.fix)
    }

    /// After the dialog: the owner first, like «Cambiar contraseña» and restoring. Whoever holds
    /// the phone shouldn't be able to make a phone with less the backup of every day.
    private func trustThisPhone() async {
        guard !working else { return }
        guard await OwnerCheck.confirm(reason: String(localized: "Para respaldar desde este iPhone aunque tenga menos.")) else { return }
        // Again: «Respaldar ahora» may have been tapped while Face ID was asking.
        guard !working else { return }
        await make(trustingThisPhone: true)
    }

    private func open(_ url: URL, password: String?, typed: Bool = false) {
        fileToOpen = url
        wrongTry = false
        working = true
        // The key takes a moment to derive: off the main thread, so the screen doesn't freeze.
        Task {
            defer { working = false }
            do {
                let (payload, secret) = try await Task.detached { try DailyBackup.open(url, password: password) }.value
                openedWith = secret
                safetyPlan = DailyBackup.safetyPlan(in: context)
                pending = payload
            } catch DailyBackup.Failure.unreadable(.wrongPassword) {
                // The saved one not opening it is the first ask; a typed one is a retry.
                wrongTry = typed
                askingPassword = true
            } catch {
                fail("No se pudo abrir el respaldo", message(for: error))
            }
        }
    }

    /// Restores, keeping first a copy of what's here where the person can see it: in the
    /// backup's folder or in `chosen`, picked for this copy. With something to keep and no
    /// folder, the picker comes first; without one nothing is replaced (2026-11-11).
    private func restore(_ payload: BackupPayload, copyInto chosen: URL? = nil, anyway: Bool = false) {
        pending = nil
        guard !working else { return }
        // Asked once, before anything: restoring over half of iCloud doubles the other half.
        if chosen == nil {
            switch CloudImport.state {
            case .coming: return waitForCloud(then: payload)
            case .unknown where !anyway: return askAboutCloud(payload)
            case .unknown, .done, .noCloud: break
            }
        }
        if chosen == nil, DailyBackup.safetyPlan(in: context) == .askWhere {
            askCopyFolder(for: payload)
            return
        }
        // The copy is locked with the password that's set (or the backup's own, typed a moment
        // ago, when this phone has none yet).
        let saved = BackupPassword.read()
        guard let password = saved ?? openedWith else {
            fail("No se pudo restaurar", String(localized: "Abre el respaldo otra vez. No se cambió nada."))
            return
        }
        working = true
        replacing = true
        Task {
            defer { working = false; replacing = false }
            do {
                let copy = try await DailyBackup.restoreKeepingCopy(payload, in: context, password: password,
                                                                    copyInto: chosen, isStill: { anyway || CloudImport.state != .coming })
                DailyBackup.noteRestored()
                // The person already chose: a new iPhone has nothing left to ask.
                NewPhone.shared.finish()
                // With iCloud there is nothing to set up: the backups go on with the password that opened this one.
                if hasCloud, DailyBackup.adopt(password) { hasPassword = true }
                let offers = !DailyBackup.isSetUp
                notSetUp = offers
                outcome = RestoreOutcome(summary: payload.summary, copy: copy, copyUsesSavedPassword: saved != nil, copyUsesKey: BackupKey.isMade(password),
                                         offersSetUp: offers, hasPassword: BackupPassword.lookup() != .missing)
                aside = DailyBackup.aside
            } catch DailyBackup.Failure.cloudMoved {
                waitForCloud(then: payload)
            } catch DailyBackup.Failure.copyNotSaved where chosen == nil {
                // The backup's folder didn't take the copy: another one, or nothing is restored.
                needsCopyFolder = payload
            } catch DailyBackup.Failure.noPlaceForCopy {
                needsCopyFolder = payload
            } catch DailyBackup.Failure.halfRestored {
                var detail = message(for: DailyBackup.Failure.halfRestored)
                if let place = chosen?.lastPathComponent ?? folderName {
                    detail += " " + String(localized: "Está en «\(place)».")
                }
                fail("No se pudo restaurar", detail)
            } catch {
                fail("No se pudo restaurar", message(for: error))
            }
        }
    }

    /// The confirmation is still closing: a moment before the next alert. Cleared first, so one that
    /// iOS dropped can be asked again.
    private func askAboutCloud(_ payload: BackupPayload) {
        cloudUnknown = nil
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(Theme.Motion.Restore.afterArrival))
            cloudUnknown = payload
        }
    }

    /// Until iCloud ends, and then it goes on by itself; without a word from it, the person decides.
    private func waitForCloud(then payload: BackupPayload) {
        waitingForCloud?.cancel()
        waitingForCloud = Task { @MainActor in
            // At least a moment: «Seguir esperando» is answered with a wait, not with the same question.
            var looks = Theme.Motion.Restore.leastLooks
            while CloudImport.state == .coming || (CloudImport.state == .unknown && looks > 0) {
                looks -= 1
                try? await Task.sleep(for: Theme.Motion.Restore.expensesLook)
                guard !Task.isCancelled else { return }
            }
            waitingForCloud = nil
            restore(payload)
        }
    }

    private func stopWaiting() {
        waitingForCloud?.cancel()
        waitingForCloud = nil
    }

    private func askCopyFolder(for payload: BackupPayload) {
        needsCopyFolder = nil
        folderPurpose = .safetyCopy(payload)
        // The alert that asked may still be closing: as in `keepBackingUp`.
        Task { @MainActor in
            choosingFolder = false
            try? await Task.sleep(for: .seconds(Theme.Motion.Restore.pickerReset))
            choosingFolder = true
        }
    }

    /// The folder picker closed: with a folder, or without one (cancelled, or it failed).
    private func pickedFolder(_ result: Result<URL?, Error>) {
        let purpose = folderPurpose
        folderPurpose = .backup
        let url = (try? result.get()) ?? nil
        switch (purpose, url) {
        case (.safetyCopy(let payload), let url?):
            restore(payload, copyInto: url)
        case (.safetyCopy, nil):
            fail("No se restauró nada", String(localized: "Sin una carpeta donde guardar la copia de lo que hay en este iPhone, Spendiem no reemplaza tus datos."))
        case (.keepBackingUp, let url?):
            if useFolder(url) { finishSetUp(localOnly: !DailyBackup.isInCloud(url)) }
        case (.backup, let url?):
            guard useFolder(url) else { fixing = false; return }
            localFolder = !DailyBackup.isInCloud(url)
            // Only here, it is asked first whether to use it like that.
            fixing = false
            if !localFolder { backUpAfterMoving() }
        case (.keepBackingUp, nil), (.backup, nil):
            fixing = false
        }
    }

    private func useFolder(_ url: URL) -> Bool {
        do {
            try DailyBackup.choose(folder: url)
            folderName = DailyBackup.folderName
            aside = DailyBackup.aside
            return true
        } catch {
            fail("No se pudo usar esa carpeta", String(localized: "Elige otra."))
            return false
        }
    }

    /// «Seguir respaldando aquí» (2026-11-11): the owner first, like «Cambiar contraseña». The
    /// password that opened the file goes to this phone's Keychain (never over one that's
    /// already there), and the folder is the file's own if it can be written to, or one picked.
    private func keepBackingUp() async {
        guard !working, !settingUp else { return }
        settingUp = true
        defer { settingUp = false }
        guard await OwnerCheck.confirm(reason: String(localized: "Para seguir respaldando en este iPhone.")) else { return }
        if BackupPassword.lookup() == .missing, !BackupKey.isMade(openedWith ?? "") {
            guard let openedWith, BackupPassword.save(openedWith) else {
                fail("No se guardó la contraseña", String(localized: "Créala en esta pantalla, en «Contraseña», y elige la carpeta."))
                return
            }
            hasPassword = true
        }
        if DailyBackup.folderIsUsable {
            finishSetUp(localOnly: false)
        } else if let fileToOpen, DailyBackup.adoptFolder(of: fileToOpen) {
            folderName = DailyBackup.folderName
            aside = DailyBackup.aside
            finishSetUp(localOnly: !DailyBackup.isInCloud(fileToOpen.deletingLastPathComponent()))
        } else {
            folderPurpose = .keepBackingUp
            // Without a passcode the check returns at once, while the «Restaurado» alert is still
            // closing: the picker would be dropped and the flag stay on. A moment first, as the
            // file picker in `startRestoring`.
            choosingFolder = false
            try? await Task.sleep(for: .seconds(Theme.Motion.Restore.pickerReset))
            choosingFolder = true
        }
    }

    private func finishSetUp(localOnly: Bool) {
        openedWith = nil
        notSetUp = false
        setUpMessage = Self.setUpText(folder: folderName ?? "", localOnly: localOnly)
    }

    static func setUpText(folder: String, localOnly: Bool) -> String {
        var text = String(localized: "Este iPhone ya respalda en «\(folder)». Toca «Respaldar ahora» para hacer el primero.")
        if localOnly {
            text += " " + String(localized: "Esa carpeta está solo en este iPhone: si lo pierdes, el respaldo se pierde con él. Mejor elige una dentro de iCloud Drive.")
        }
        return text + "\n\n" + String(localized: "Desde ahora se hace solo cada día, al abrir la app.")
    }

    // MARK: Copies left inside the app

    private func restoreCopy(_ copy: BackupSafetyCopy) async {
        guard let url = DailyBackup.ownDocuments?.appending(path: copy.name) else { return }
        guard await OwnerCheck.confirm(reason: String(localized: "Para restaurar un respaldo.")) else { return }
        open(url, password: BackupPassword.read())
    }

    /// «Guardar en Archivos»: the system moves the file where the person says, so it leaves the app.
    private func move(_ copy: BackupSafetyCopy) {
        guard let url = DailyBackup.ownDocuments?.appending(path: copy.name) else { return }
        movingCopy = url
        moving = true
    }

    // MARK: Words

    /// «¿Restaurar este respaldo?»: what it brings, what it replaces, and where the copy of
    /// what's here goes, which depends on this phone (`BackupSafetyPlan`).
    private var restoreQuestion: String {
        guard let pending else { return "" }
        return Self.question(Self.describe(pending.summary), plan: safetyPlan, folder: folderName,
                             keepsSubscriptions: keepsSubscriptions(pending))
    }

    /// The backup says nothing of them and there are some here: they stay, and the question says so.
    private func keepsSubscriptions(_ payload: BackupPayload) -> Bool {
        DailyBackup.Settings.isBeforeSubscriptions(payload.settings) && !SubscriptionBook.saved.isEmpty
    }

    static func question(_ what: String, plan: BackupSafetyPlan, folder: String?,
                         keepsSubscriptions: Bool = false) -> String {
        let replaces = String(localized: "Reemplaza todo lo que hay en este iPhone, y en tus otros dispositivos si usan Spendiem con iCloud.")
        let copy: String
        switch plan {
        case .copyToFolder:
            if let folder {
                copy = String(localized: "Antes se guarda una copia de lo actual en tu carpeta «\(folder)».")
            } else {
                copy = String(localized: "Antes se guarda una copia de lo actual en tu carpeta.")
            }
        case .askWhere:
            copy = String(localized: "Antes hay que guardar una copia de lo actual donde puedas verla: al tocar «Restaurar» eliges la carpeta en Archivos. Si no eliges ninguna, no se restaura nada.")
        case .nothingToCopy:
            copy = String(localized: "Este iPhone no tiene gastos, ni presupuesto o listas tuyas, así que no hay nada que guardar antes.")
        }
        let question = "\(what)\n\n\(replaces) \(copy)"
        guard keepsSubscriptions else { return question }
        let stay = String(localized: "Este respaldo es anterior a los cobros que esperan tu pago; se quedan los que tienes.")
        return "\(question)\n\n\(stay)"
    }

    private var doneText: String {
        outcome.map(Self.done) ?? ""
    }

    static func done(_ outcome: RestoreOutcome) -> String {
        let count = outcome.summary.expenseCount
        var text: String
        if count == 1 {
            text = String(localized: "Se restauró 1 gasto y tus ajustes.")
        } else {
            text = String(localized: "Se restauraron \(count) gastos y tus ajustes.")
        }
        if let copy = outcome.copy {
            let folder = copy.folderName
            let name = copy.name
            text += " " + String(localized: "Lo que había antes quedó en la carpeta «\(folder)», como «\(name)».")
            if outcome.copyUsesKey {
                text += " " + String(localized: "Puedes abrir esa copia en este iPhone.")
            } else if outcome.copyUsesSavedPassword {
                text += " " + String(localized: "Se abre con la contraseña del respaldo de este iPhone.")
            } else {
                text += " " + String(localized: "Se abre con la misma contraseña de este respaldo.")
            }
        } else {
            text += " " + String(localized: "Este iPhone estaba vacío: no había nada que guardar antes.")
        }
        guard outcome.offersSetUp else { return text }
        let keep: String
        if outcome.hasPassword {
            keep = String(localized: "«Seguir respaldando aquí» usa la contraseña que ya tiene este iPhone y usa su misma carpeta, o te pide elegirla.")
        } else {
            keep = String(localized: "«Seguir respaldando aquí» guarda en este iPhone la contraseña con la que abriste este respaldo y usa su misma carpeta, o te pide elegirla.")
        }
        let reminder = BackupSetupReminder.text
        return "\(text)\n\n\(reminder) \(keep)"
    }

    /// `true` while there's something to show: an alert's flag from an optional.
    static func shown<Value>(_ value: Binding<Value?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }

    /// An alert that says what didn't work in its title, and why or what to do below.
    private func fail(_ title: LocalizedStringResource, _ detail: String, fix: DailyBackup.Failure.Fix? = nil) {
        problemFix = fix
        problemTitle = String(localized: title)
        problem = detail
    }

    /// «1 gasto», «3 gastos», in the phone's language.
    private static func expenseCount(_ number: Int) -> String {
        if number == 1 { return String(localized: "1 gasto") }
        return String(localized: "\(number) gastos")
    }

    private func message(for error: Error) -> String {
        if let failure = error as? DailyBackup.Failure { return String(localized: failure.localizedStringResource) }
        return String(localized: "Algo falló al guardar. No se cambió nada.")
    }

    private static func describe(_ summary: BackupSummary) -> String {
        let made = summary.createdAt.formatted(.dateTime.day().month(.wide).year().hour().minute().locale(.current))
        let expenses = expenseCount(summary.expenseCount)
        var text: String
        if let first = summary.firstExpense, let lastOne = summary.lastExpense {
            let style = Date.FormatStyle.dateTime.month(.abbreviated).year().locale(.current)
            let from = first.formatted(style)
            let to = lastOne.formatted(style)
            text = String(localized: "Del \(made): \(expenses) (de \(from) a \(to))")
        } else {
            text = String(localized: "Del \(made): \(expenses)")
        }
        // A backup from when there was «Mi dinero» still brings it back whole, without naming it.
        return text + "."
    }
}

/// Keep the header and footer near their own card. The outer stack supplies
/// the larger space between sections, regardless of which ones are present.
private struct BackupCard<Content: View, Header: View, Footer: View>: View {
    let content: Content
    let header: Header
    let footer: Footer

    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header = { EmptyView() },
         @ViewBuilder footer: () -> Footer = { EmptyView() }) {
        self.content = content()
        self.header = header()
        self.footer = footer()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            header.padding(.horizontal, Theme.Size.rowInset)
            VStack(alignment: .leading, spacing: Theme.Space.none) {
                Group(subviews: content) { rows in
                    ForEach(rows) { row in
                        if row.id != rows.first?.id { Divider() }
                        row
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, Theme.Size.formRowAir)
                    }
                }
            }
            .padding(.horizontal, Theme.Size.rowInset)
            .ticketPanel()
            footer.padding(.horizontal, Theme.Size.rowInset)
        }
    }
}

/// Only the windows below the trigger change height. The full-size contents
/// stay at the top and are opaque even at the very first exposed pixel.
struct BackupPasswordPanel<Header: View, Saved: View, Fields: View>: View {
    let room: CGFloat
    let actions: CGFloat
    let open: Bool
    @ViewBuilder let header: Header
    @ViewBuilder let saved: Saved
    @ViewBuilder let fields: Fields

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.none) {
            header
            if actions > 0 {
                PasswordRoom(share: actions) {
                    VStack(spacing: Theme.Space.none) { saved }
                }
                .clipped()
                .allowsHitTesting(actions == 1)
                .accessibilityHidden(actions < 1)
            }
            if open || room > 0 {
                PasswordRoom(share: room) {
                    VStack(spacing: Theme.Space.none) { fields }
                }
                .clipped()
                .contentShape(Rectangle())
                .allowsHitTesting(open)
                .accessibilityHidden(!open || room < 1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct BackupPasswordRows<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Size.formRowAir) { content }
            .padding(.vertical, Theme.Size.formRowAir)
    }
}

/// A reversal retraces the same curve from its current position. On the first
/// save, reveal the new actions only after the fields have fully retracted.
struct PasswordTravel {
    let start: Double
    let origin: Double
    let opening: Bool
    var saved = false

    static func starting(at now: Double, from previous: Self?, opening: Bool, still: Bool,
                         saved: Bool = false) -> Self? {
        guard !still else { return nil }
        let origin = previous?.position(at: now) ?? (opening ? 0 : 1)
        return Self(start: now, origin: origin, opening: opening, saved: saved)
    }

    private var closingDuration: Double { Theme.Motion.foldSeconds - Theme.Motion.revealOutSeconds }

    func position(at now: Double) -> Double {
        let elapsed = max(0, now - start)
        return opening ? min(1, origin + elapsed / Theme.Motion.foldSeconds)
            : max(0, origin - elapsed / closingDuration)
    }

    struct Frame {
        let room: CGFloat
        let actions: CGFloat
        let finished: Bool
    }

    func frame(at now: Double) -> Frame {
        func ease(_ x: Double) -> CGFloat { x * x * (3 - 2 * x) }
        let position = position(at: now)
        let afterClose = now - start - origin * closingDuration
        let actions = saved ? min(1, max(0, afterClose / Theme.Motion.foldSeconds)) : 1
        return Frame(room: ease(position), actions: ease(actions),
                     finished: position == (opening ? 1 : 0) && actions == 1)
    }
}

/// Measure at full height even at zero. Only the clipped window changes, so
/// large type wraps exactly once and the next row follows the same edge.
private struct PasswordRoom: Layout {
    let share: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(.init(width: proposal.width, height: nil)) ?? .zero
        return CGSize(width: size.width, height: size.height * share)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: .init(width: bounds.width, height: nil))
    }
}

/// What the folder picker was opened for.
private enum FolderPurpose {
    /// «Carpeta»: where the daily backup goes.
    case backup
    /// Where the copy of what's here goes before this restore, when the backup has no folder.
    case safetyCopy(BackupPayload)
    /// «Seguir respaldando aquí», when the restored file's own folder can't be used.
    case keepBackingUp
}

/// A restore that worked, as «Listo» tells it.
struct RestoreOutcome: Equatable {
    var summary: BackupSummary
    /// Where what was here before went; `nil` when the phone was empty.
    var copy: DailyBackup.SafetyCopy?
    /// The copy is locked with this phone's password, not with the one typed for the file.
    var copyUsesSavedPassword: Bool
    /// It is locked with Spendiem's key: nothing to remember.
    var copyUsesKey = false
    /// The daily backup isn't set up on this phone: «Seguir respaldando aquí» / «Ahora no».
    var offersSetUp: Bool
    /// This phone already has a backup password (only the folder is missing).
    var hasPassword: Bool
}

/// The questions and answers of a restore. Apart from the screen's `body`: the CI's compiler
/// gives up on one long chain.
private struct RestoreAlerts: ViewModifier {
    @Binding var pending: BackupPayload?
    @Binding var outcome: RestoreOutcome?
    @Binding var needsCopyFolder: BackupPayload?
    @Binding var cloudUnknown: BackupPayload?
    let question: String
    let done: String
    let restore: (BackupPayload) -> Void
    let restoreAnyway: (BackupPayload) -> Void
    let keepWaiting: (BackupPayload) -> Void
    let pickCopyFolder: (BackupPayload) -> Void
    let keep: () -> Void
    let later: () -> Void

    func body(content: Content) -> some View {
        content
            .alert("¿Restaurar este respaldo?", isPresented: BackupSettingsView.shown($pending)) {
                Button("Conservar lo de este iPhone", role: .cancel) { pending = nil }
                Button("Restaurar", role: .destructive) { if let pending { restore(pending) } }
            } message: {
                Text(question)
            }
            .alert("No se sabe si iCloud ya terminó", isPresented: BackupSettingsView.shown($cloudUnknown)) {
                Button("Seguir esperando") { if let cloudUnknown { keepWaiting(cloudUnknown) } }
                Button("Restaurar ahora", role: .destructive) { if let cloudUnknown { restoreAnyway(cloudUnknown) } }
                Button("No restaurar", role: .cancel) { cloudUnknown = nil }
            } message: {
                Text("Si restauras ahora y luego bajan más gastos, algunos pueden quedar repetidos. Revisa que tengas internet.")
            }
            .alert("Listo", isPresented: BackupSettingsView.shown($outcome)) {
                if outcome?.offersSetUp == true {
                    Button("Seguir respaldando aquí") { outcome = nil; keep() }
                    Button("Ahora no", role: .cancel) { later(); outcome = nil }
                } else {
                    Button("Entendido, cerrar", role: .cancel) { outcome = nil }
                }
            } message: {
                Text(done)
            }
            .alert("Falta dónde guardar la copia", isPresented: BackupSettingsView.shown($needsCopyFolder)) {
                Button("Elegir carpeta") { if let needsCopyFolder { pickCopyFolder(needsCopyFolder) } }
                Button("No restaurar", role: .cancel) { needsCopyFolder = nil }
            } message: {
                Text("La copia de lo que hay en este iPhone no se pudo guardar en la carpeta del respaldo, así que no se restauró nada. Elige una carpeta para esa copia; al elegirla se restaura.")
            }
    }
}

extension UTType {
    /// The backup file, so the picker doesn't grey it out.
    static let spendiemBackup = UTType(exportedAs: "com.blandisc.centavo.respaldo", conformingTo: .data)
}

#Preview {
    NavigationStack { BackupSettingsView() }
        .ticketPreview()
}
