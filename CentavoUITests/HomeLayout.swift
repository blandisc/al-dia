import Foundation

/// Bars only limit a row in the columns they cover. In particular, on a closed Duo
/// the «+» is low on the screen but beside the list.
struct HomeLayout: Equatable {
    let window: CGRect
    let row: CGRect
    let navigation: CGRect?
    let bars: [CGRect]
    let plus: CGRect?
    /// «Buscar» floats at the other lower corner and covers the row's first words.
    var search: CGRect?

    private func spansRow(_ bar: CGRect) -> Bool {
        !bar.isEmpty && bar.minX < row.maxX && row.minX < bar.maxX
    }

    var top: CGFloat {
        guard let navigation, spansRow(navigation) else { return window.minY }
        return max(window.minY, navigation.maxY)
    }

    var bottom: CGFloat {
        // iOS 27 sometimes reports a full-screen toolbar. Only then (or without
        // a reported bar) use the button and its margin as the lower edge.
        let edges = bars.filter { spansRow($0) && $0.minY > window.midY }.map(\.minY)
        if let edge = edges.min() { return min(window.maxY, edge) }
        let buttons = [plus, search].compactMap { $0 }.filter { spansRow($0) && $0.minY > window.midY }
        guard let edge = buttons.map(\.minY).min() else { return window.maxY }
        return min(window.maxY, edge - 16)
    }

    var fits: Bool {
        guard !row.isEmpty, window.contains(row), row.minY >= top, row.maxY <= bottom else { return false }
        // A real side bar has no lower edge to scroll above. The row must still clear it.
        return !bars.contains { bar in
            let atSide = bar.maxX <= window.midX || bar.minX >= window.midX
            return atSide && !bar.intersection(row).isEmpty
        }
    }
}
