import SwiftUI

/// One thing the app does, in the lists of Settings: its symbol, its name and what the person gains.
struct NewsRow: View {
    let item: NewsItem
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.m) {
            if !typeSize.isAccessibilitySize { CategoryIconTile(icon: item.icon, color: Theme.brass, background: Theme.raised) }
            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                AdaptiveStack(alignment: .firstTextBaseline) {
                    Text(item.title)
                        .font(.ticket(.bodyStrong))
                        .foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if item.place != nil {
                        if !typeSize.isAccessibilitySize { Spacer(minLength: Theme.Space.none) }
                        NewsVerb(item: item).layoutPriority(1)
                    }
                }
                NewsGain(item: item)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, Theme.Space.m)
        .frame(minHeight: Theme.Size.tallRow)
        .multilineTextAlignment(.leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(item.title))
        .accessibilityValue(Text(item.gain))
        .accessibilityHint(item.hint)
    }
}

/// «Pruébalo», or what this one does instead.
struct NewsVerb: View {
    let item: NewsItem

    var body: some View {
        Text(item.verb)
            .font(.ticket(.footnoteStrong))
            .foregroundStyle(Theme.brass)
    }
}

struct NewsGain: View {
    let item: NewsItem

    var body: some View {
        Text(item.gain)
            .font(.ticket(.footnote))
            .foregroundStyle(Theme.muted)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension NewsItem {
    var hint: Text {
        switch place {
        case nil: Text(verbatim: "")
        case .report: Text("Abre un correo ya escrito. Lo lees antes de mandarlo.")
        case .wallet: Text("Abre la guía del atajo")
        case .charges, .notice, .guide, .backup: Text("La abre para que la pruebes.")
        }
    }
}
