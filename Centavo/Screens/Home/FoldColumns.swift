import SwiftUI

/// Where a screen splits in two on the open iPhone Duo (D1 and D3, 2026-12-23): at the fold, the
/// middle of the whole screen, so nothing is written across it.
enum FoldColumns {
    /// How wide the left column is, from the view's leading edge to the fold; `nil`, one column:
    /// an iPhone, the Duo closed or standing up, or next to another app.
    static func split(_ screen: FoldMeasure, isRegular: Bool) -> CGFloat? {
        guard isRegular, screen.width >= Theme.Size.twoColumns else { return nil }
        let whole = screen.width + screen.leading + screen.trailing
        return (whole / 2 - screen.leading).rounded()
    }
}

/// What the split is worked out from, measured together.
struct FoldMeasure: Equatable {
    let width: CGFloat
    let leading: CGFloat
    let trailing: CGFloat
}

private struct ReadsFold: ViewModifier {
    @Binding var fold: CGFloat?
    let width: Binding<CGFloat?>?
    @Environment(\.horizontalSizeClass) private var across
    @Environment(\.verticalSizeClass) private var down
    @State private var measure: FoldMeasure?

    private var isRegular: Bool { across == .regular && down == .regular }

    // At once: with the animation of whatever opened the screen, it came in in one column
    // and faded into two a second later (2026-12-23). Publish the width in the same
    // transaction so even the first frame of a recovered month has the right columns.
    private func update(_ screen: FoldMeasure?) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            if let screen { width?.wrappedValue = screen.width }
            fold = screen.flatMap { FoldColumns.split($0, isRegular: isRegular) }
        }
    }

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: FoldMeasure.self) { proxy in
                FoldMeasure(width: proxy.size.width, leading: proxy.safeAreaInsets.leading,
                            trailing: proxy.safeAreaInsets.trailing)
            } action: { screen in
                // A transient zero must not replace the last usable measurement on a size class change.
                guard screen.width > Theme.Space.none else { return }
                measure = screen
                update(screen)
            }
            .onChange(of: isRegular, initial: true) { _, _ in
                // Clear a previous split on entry if this view has not been measured yet.
                update(measure)
            }
    }
}

extension View {
    /// Writes down where this screen splits in two, `nil` while it doesn't (`FoldColumns`).
    func readsFold(_ fold: Binding<CGFloat?>, width: Binding<CGFloat?>? = nil) -> some View {
        modifier(ReadsFold(fold: fold, width: width))
    }
}

extension View {
    /// The bar's title on the open iPhone Duo: the system centres it by the buttons at its side,
    /// and its last letter fell on the fold (2026-12-23). To the left it is whole, and ends with
    /// the first column: «spendiem.» is two letters longer than the name before it (2026-12-26).
    func clearOfFold(_ fold: CGFloat?) -> some View {
        padding(.trailing, fold == nil ? Theme.Space.none : Theme.Size.foldRoom)
    }
}
