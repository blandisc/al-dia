import CentavoCore
import SwiftUI

/// «Guardar» at the bottom right, under the thumb, riding above the keyboard, with a short
/// line on its left saying what will be saved, or what is still missing. The same in every
/// sheet that saves something; the «✕» that leaves stays at the top left (`CloseItem`).
private struct SaveBar: View {
    let summary: String
    let enabled: Bool
    let identifier: String
    /// While one more field is missing and the cursor can go to it, the line on the left is that
    /// step, in words (G4, 2026-12-22): the number pad has no key for it.
    let next: NextField?
    let compact: Bool
    let action: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    /// On iOS 27, and on any wide sheet, the words inside a card start a little further in; the button
    /// doesn't. It was taken for something of the iPhone Duo (2026-12-25).
    @State private var startsFurtherIn = false

    /// On the line of the sections' text (card 16 + row 16).
    private var textInset: CGFloat { startsFurtherIn ? Theme.Space.l + Theme.Space.xxs : Theme.Space.l }

    var body: some View {
        contents(stacked: typeSize.isAccessibilitySize && !compact)
            .cardMargins()
            .onGeometryChange(for: Bool.self) { proxy in
                #if compiler(>=6.4)
                if #available(iOS 27, *) { return true }
                #endif
                return proxy.safeAreaInsets.trailing > 0 || proxy.size.width >= Theme.Size.wideSheet
            } action: { startsFurtherIn = $0 }
    }

    private func contents(stacked: Bool) -> some View {
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Space.sm))
            : AnyLayout(HStackLayout(spacing: compact ? Theme.Space.s : Theme.Space.m))
        return layout {
            summaryLine(stacked: stacked)
            saveButton(stacked: stacked)
                .fixedSize(horizontal: compact, vertical: false)
        }
        .frame(height: compact ? Theme.Size.tapTarget : nil)
    }

    @ViewBuilder private func summaryLine(stacked: Bool) -> some View {
        if let next {
            Button(action: next.go) {
                HStack(spacing: Theme.Space.xs) {
                    if compact {
                        Text(next.title).lineLimit(1).minimumScaleFactor(Theme.MinimumScale.text)
                    } else {
                        Text(next.title)
                    }
                    Image(systemName: "arrow.right")
                        .imageScale(.small)
                        .accessibilityHidden(true)
                }
                .font(.ticket(.footnoteStrong))
                .foregroundStyle(Theme.brass)
                .frame(maxWidth: .infinity, minHeight: Theme.Size.tapTarget, alignment: .leading)
                .padding(.leading, textInset)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("siguiente-teclado")
        } else {
            said(stacked: stacked)
        }
    }

    private func said(stacked: Bool) -> some View {
        Group {
            if compact {
                // A single run: DottedLine can insert hard breaks between facts.
                Text(verbatim: summary).lineLimit(1)
                    .minimumScaleFactor(Theme.MinimumScale.text)
            } else {
                DottedLine(summary).lineLimit(stacked ? 4 : 2)
            }
        }
        .font(.ticket(.detail))
        .foregroundStyle(enabled ? Theme.ink : Theme.muted)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, textInset)
        .accessibilityLabel(summary)
        .accessibilityIdentifier("resumen-guardar")
    }

    private func saveButton(stacked: Bool) -> some View {
        let label = Text("Guardar")
            .font(.ticket(.button))
            .foregroundStyle(enabled ? Theme.onBrass : Theme.muted)
            .padding(.horizontal, Theme.Space.s)
        return Group {
            if compact {
                // The prominent style adds vertical padding outside its label. Put the
                // same glass directly on the 44 pt target so the whole row stays that high.
                Button(action: action) {
                    label.lineLimit(1)
                        .minimumScaleFactor(Theme.MinimumScale.text)
                        .frame(height: Theme.Size.tapTarget)
                        .contentShape(Rectangle())
                        .glassEffect(.regular.tint(enabled ? Theme.brass : nil).interactive(enabled))
                }
                .buttonStyle(.plain)
            } else {
                Button(action: action) {
                    label.frame(maxWidth: stacked ? .infinity : nil, minHeight: Theme.Size.capsuleLabel)
                        .contentShape(Rectangle())
                }
                .ticketProminent()
            }
        }
        .disabled(!enabled)
        .accessibilityIdentifier(identifier)
    }
}

/// **The** bar at the bottom with the app's own buttons: its air and the solid paper under it (owner,
/// 2026-12-24, BN1: it took 114 pt for a button of 48).
private struct BottomBar<Bar: View>: ViewModifier {
    let fades: Bool
    let isShown: Bool
    let compact: Bool
    let bar: Bar
    /// What the system keeps under the page: the home indicator's strip, or the whole keyboard. Read
    /// from the page and never from the bar: sinking changed the bar's own reading, that moved it
    /// again, and with the largest type the app hung (2026-12-24).
    @State private var below: CGFloat = Theme.Space.none

    /// Down into the home indicator's strip, leaving the line itself free, and never into the
    /// keyboard.
    private var sink: CGFloat {
        below < Theme.Size.tapTarget ? max(below - Theme.Space.xl, Theme.Space.none) : Theme.Space.none
    }

    func body(content: Content) -> some View {
        content
            // The system's own effect is off: besides redundant, it went ahead of the bar while the
            // keyboard rose, a gray slab over the form (2026-12-23).
            .scrollEdgeEffectHidden(for: .bottom)
            .safeAreaInset(edge: .bottom, spacing: compact ? Theme.Space.none : nil) {
                if isShown {
                    if compact { bar.background(Theme.background) }
                    else { shown }
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { below = $0 }
    }

    private var shown: some View {
        bar
            .padding(.top, Theme.Space.s)
            // With no strip, or a thin one (on its side), a little air of its own.
            .padding(.bottom, sink > Theme.Space.none ? -sink : Theme.Space.s)
            // The system's fade alone let the form show through the words, first with accessibility
            // type and then with any («MÁS DETALLES» behind the summary, 2026-12-23): solid under
            // them, and the fade only above.
            .background { BottomBarBacking(fades: fades) }
    }
}

extension View {
    /// Puts a bar at the bottom of a sheet or a page. `saveBar` for «Guardar»; this one for other
    /// buttons.
    func bottomBar(fades: Bool = true, isShown: Bool = true, @ViewBuilder _ bar: () -> some View) -> some View {
        modifier(BottomBar(fades: fades, isShown: isShown, compact: false, bar: bar()))
    }
}

/// Under a bar at the bottom: solid behind its words, and what scrolls beneath fades out above it.
private struct BottomBarBacking: View {
    let fades: Bool

    var body: some View {
        VStack(spacing: Theme.Space.none) {
            LinearGradient(colors: [Theme.background.opacity(Theme.Opacity.hidden), Theme.background],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: fades ? Theme.Space.l : Theme.Space.none)
            Theme.background
        }
        .padding(.top, fades ? -Theme.Space.l : Theme.Space.none)
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

/// The field the cursor goes to next, offered in the save bar: «Ir al comercio».
struct NextField {
    let title: LocalizedStringResource
    let go: () -> Void

    init(_ title: LocalizedStringResource, go: @escaping () -> Void) {
        self.title = title
        self.go = go
    }
}

/// The scroll target is the form row, even when the field shares it with a preview below.
enum SaveField: Hashable {
    case amount, name, merchant
}

extension View {
    /// Puts the sheet's «Guardar» at the bottom (see `SaveBar`). A literal summary is looked
    /// up in the catalog.
    func saveBar(_ summary: LocalizedStringResource, enabled: Bool, identifier: String = "hoja-guardar",
                 focused: SaveField? = nil, next: NextField? = nil, action: @escaping () -> Void) -> some View {
        saveBar(String(localized: summary), enabled: enabled, identifier: identifier,
                focused: focused, next: next, action: action)
    }

    /// The same, with a summary made at run time («$89.00 en Tienda»), shown as it is.
    @_disfavoredOverload
    func saveBar<S: StringProtocol>(_ summary: S, enabled: Bool, identifier: String = "hoja-guardar",
                                    focused: SaveField? = nil, next: NextField? = nil,
                                    action: @escaping () -> Void) -> some View {
        modifier(SaveBarPlacement(focused: focused) { compact in
            SaveBar(summary: String(summary), enabled: enabled, identifier: identifier,
                    next: next, compact: compact, action: action)
        })
    }
}

extension View {
    /// The edges of a form's cards, for what sits under them in a bar.
    func cardMargins() -> some View { modifier(CardMargins()) }

    /// For a form that starts with the name of what it is about, and no caption over it: the system
    /// leaves the room of one, and it read as if something were missing.
    /// With `staysUnderItsBar()`, which on the closed iPhone Duo brings that room too (2026-12-24).
    func startsWithItsHead() -> some View { contentMargins(.top, Theme.Space.none, for: .scrollContent) }
}

private struct CardMargins: ViewModifier {
    /// The closed iPhone Duo keeps a column at the side for its camera: there the cards reach it
    /// with no margin of their own.
    @State private var hasSideColumn = false

    func body(content: Content) -> some View {
        content
            .padding(.leading, Theme.Space.l)
            .padding(.trailing, hasSideColumn ? Theme.Space.none : Theme.Space.l)
            .onGeometryChange(for: Bool.self) { $0.safeAreaInsets.trailing > 0 } action: { hasSideColumn = $0 }
    }
}

private extension EnvironmentValues {
    @Entry var inlineSaveBar: SaveBar?
    @Entry var saveFieldHeights: Binding<[SaveField: CGFloat]>?
}

/// Keep the same Form (and first responder) when the action moves into its last section.
struct SaveForm<Rows: View>: View {
    var onDragToDismiss: (() -> Void)? = nil
    @ViewBuilder var rows: () -> Rows
    @Environment(\.inlineSaveBar) private var inlineBar

    var body: some View {
        Form {
            rows()
            if let inlineBar {
                Section {
                    inlineBar
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
        }
        // An upward swipe must still reach «Ir al nombre» on a short page. A downward
        // swipe can dismiss the keyboard as usual, even on the number pad.
        .scrollDismissesKeyboard(inlineBar == nil ? .immediately : .interactively)
        .simultaneousGesture(DragGesture(minimumDistance: Theme.Space.xl).onChanged { drag in
            guard abs(drag.translation.height) > abs(drag.translation.width) else { return }
            onDragToDismiss?()
        }, isEnabled: inlineBar == nil && onDragToDismiss != nil)
    }
}

extension View {
    /// Measure the input itself, excluding previews below it. Keep the scroll ID on the row.
    func saveFieldHeight(_ field: SaveField) -> some View {
        modifier(SaveFieldHeight(field: field))
    }
}

private struct SaveFieldHeight: ViewModifier {
    let field: SaveField
    @Environment(\.saveFieldHeights) private var heights

    func body(content: Content) -> some View {
        let measuring = heights != nil
        content.onGeometryChange(for: CGFloat?.self) { measuring ? $0.size.height : nil } action: { height in
            if let height { heights?.wrappedValue[field] = height }
        }
    }
}

private struct SaveBarPlacement: ViewModifier {
    let focused: SaveField?
    let bar: (Bool) -> SaveBar
    @Environment(\.dynamicTypeSize) private var typeSize
    @Namespace private var page
    @State private var keyboardUp = false
    @State private var headerBottom: CGFloat = .zero
    @State private var keyboardTop: CGFloat = .zero
    @State private var heights: [SaveField: CGFloat] = [:]

    private struct Placement: Equatable {
        let field: SaveField
        let space: SaveBarSpace
        let headerBottom: CGFloat
        let keyboardTop: CGFloat
    }

    func body(content: Content) -> some View {
        let accessibility = typeSize.isAccessibilitySize
        let fieldHeight = focused.flatMap { heights[$0] }
        let space = SaveBarSpace(accessibility: accessibility, keyboard: keyboardUp,
                                 headerBottom: headerBottom, keyboardTop: keyboardTop,
                                 fieldHeight: fieldHeight.map(Double.init), touchHeight: Theme.Size.tapTarget)
        let compact = space != .standard
        let placement = compact ? focused.map {
            Placement(field: $0, space: space, headerBottom: headerBottom, keyboardTop: keyboardTop)
        } : nil
        let coordinateSpace = page
        let saveBar = bar(compact)
        ScrollViewReader { form in
            content
                .environment(\.saveFieldHeights, accessibility ? $heights : nil)
                .environment(\.inlineSaveBar, space == .inline ? saveBar : nil)
                .staysUnderItsBar()
                .modifier(BottomBar(fades: true, isShown: space != .inline, compact: compact, bar: saveBar))
                // A zero-height sibling at the actual keyboard edge, OUTSIDE the bar's
                // inset. Pinning or removing the bar cannot move either measured edge.
                .safeAreaInset(edge: .bottom, spacing: Theme.Space.none) {
                    if compact {
                        Color.clear.frame(height: Theme.Space.none)
                            .onGeometryChange(for: CGFloat.self) { proxy in
                                proxy.frame(in: .named(coordinateSpace)).minY
                            } action: { keyboardTop = $0 }
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { headerBottom = $0 }
                .coordinateSpace(.named(page))
                .tracksKeyboard($keyboardUp)
                .task(id: placement) {
                    guard let placement else { return }
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    form.scrollTo(placement.field, anchor: .top)
                }
                // The system can finish its own scroll after the safe area has settled.
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
                    keyboardUp = true
                    if let placement { form.scrollTo(placement.field, anchor: .top) }
                }
        }
    }
}

#Preview("Barra de guardar") {
    NavigationStack {
        SaveForm {
            Section { Text("Contenido de la hoja").font(.ticket(.body)) }
                .listRowBackground(Theme.surface)
        }
        .ticketForm()
        .navigationBarTitleDisplayMode(.inline)
        .ticketBarTitle("Nuevo gasto")
        .saveBar("$89.00 en Tienda", enabled: true) {}
    }
    .ticketPreview()
}
