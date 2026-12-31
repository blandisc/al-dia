import SwiftUI
import UIKit

/// The small spaced title in a sheet's bar, and with it the sheet's two sides alike.
struct SheetTitle: ViewModifier {
    let shown: String
    /// What the system keeps at the left of the page and the page takes back.
    @State private var strip: CGFloat = Theme.Space.none

    func body(content: Content) -> some View {
        content
            .background { SheetSides { strip = $0 } }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(shown)
                        .font(.ticket(.footnoteStrong))
                        .tracking(Theme.Tracking.title)
                        .textCase(.uppercase)
                        .accessibilityAddTraits(.isHeader)
                        // The bar centers it in what the strip leaves; the sheet's middle is half a strip away.
                        .offset(x: -strip / 2)
                }
            }
    }
}

/// On the left half of the open iPhone Duo the system stands a column at the left of every page for its
/// buttons. A sheet has there only the way out, up in the title's row: its cards ended against the right
/// edge, beside an empty strip (owner, 2026-12-31). The page takes that strip back, and scrolls under the
/// way out as on any iPhone. The column at the right, with the clock, stays as the system has it.
///
/// In UIKit because it reaches everything on the page at once, the bar at the bottom included.
private struct SheetSides: UIViewControllerRepresentable {
    let onChange: (CGFloat) -> Void

    func makeUIViewController(context: Context) -> Reader { Reader(onChange: onChange) }

    func updateUIViewController(_ reader: Reader, context: Context) { reader.even() }

    final class Reader: UIViewController {
        private let onChange: (CGFloat) -> Void
        private var last: CGFloat = 0

        init(onChange: @escaping (CGFloat) -> Void) {
            self.onChange = onChange
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("Solo desde código") }

        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
        }

        override func viewIsAppearing(_ animated: Bool) {
            super.viewIsAppearing(animated)
            even()
        }

        override func viewSafeAreaInsetsDidChange() {
            super.viewSafeAreaInsetsDidChange()
            even()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            even()
        }

        func even() {
            guard let stack = navigationController,
                  let page = stack.viewControllers.first(where: { view.isDescendant(of: $0.view) }) else { return }
            // Read from the bar, which keeps the system's column whatever the page does with it.
            let column = stack.navigationBar.safeAreaInsets
            let strip = column.right == 0 ? column.left : 0
            if page.additionalSafeAreaInsets.left != -strip { page.additionalSafeAreaInsets.left = -strip }
            guard strip != last else { return }
            last = strip
            // After this layout: the title can't change while it is being laid out.
            Task { onChange(strip) }
        }
    }
}
