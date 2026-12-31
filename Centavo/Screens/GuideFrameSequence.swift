import SwiftUI

/// A step's pictures, one under the other, each with its instruction right above it: a
/// still picture per action reads better than a loop that moves on before you are done.
///
/// Out of `GuideFrames.swift` (2026-12-09): that file draws Atajos and the lint leaves its
/// numbers alone, but the numbers and captions here are Spendiem's own, so they use its tokens
/// (the caption was a fixed 15 pt, the same as `.bodyStrong` and `.body`).
struct GuideFrameSequence: View {
    let frames: [GuideFrame]
    var pageHeight: CGFloat?
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var firstPhotoTop: CGFloat = 0

    // On a short screen the + at the bottom was behind «Abrir Atajos». Keep the
    // whole picture. With very little room, scroll it at full width instead.
    private var firstPhotoLimit: CGFloat? {
        guard let pageHeight, !typeSize.isAccessibilitySize, firstPhotoTop > 0 else { return nil }
        let room = pageHeight - firstPhotoTop - Theme.Space.l
        return room >= Theme.Size.stageArtLeast ? room : nil
    }

    @ScaledMetric(relativeTo: .body) private var badge = Theme.Size.stepBadge

    var body: some View {
        let numbered = frames.filter { !$0.isResult }.count > 1
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            ForEach(Array(frames.enumerated()), id: \.element.id) { index, frame in
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    caption(frame, number: numbered ? index + 1 : nil)
                    // A picture of another app: it grows a little with the text, then stops.
                    GuideFramePhoto(frame: frame)
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
                        .frame(maxWidth: .infinity, maxHeight: index == frames.startIndex ? firstPhotoLimit : nil)
                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("guia-inicio")).minY } action: { top in
                            if index == 0, pageHeight != nil { firstPhotoTop = top }
                        }
                        .accessibilityHidden(true)
                }
            }
        }
    }

    /// The action in words, led by its number (or a check for what it should look like).
    private func caption(_ frame: GuideFrame, number: Int?) -> some View {
        // At an accessibility size the number goes above: a long word keeps the whole width
        // and never breaks in two («Automatizació-n», 2026-12-30).
        AdaptiveStack(spacing: Theme.Space.s, alignment: .firstTextBaseline) {
            if frame.isResult {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Theme.brass)
                    .accessibilityHidden(true)
            } else if let number {
                Text("\(number)")
                    .font(.ticket(.bodyStrong))
                    .foregroundStyle(Theme.onBrass)
                    .frame(minWidth: badge, minHeight: badge)
                    .background(Theme.brass, in: Circle())
            }
            // Ink for results too: gray read poorly in the research (2026-10-29).
            Text(frame.caption)
                .font(.ticket(frame.isResult ? .body : .bodyStrong))
                .foregroundStyle(Theme.ink)
                .lineSpacing(Theme.Space.guideLine)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
