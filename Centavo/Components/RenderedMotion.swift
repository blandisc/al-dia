import SwiftUI
import UIKit

// What comes in while the main thread is busy (2026-12-26): Core Animation takes it from there, frame by
// frame, so writing the expenses down doesn't leave it halfway (`KeyMonth`).

/// Shows or hides what it has inside, on its own.
struct RenderedFade<Content: View>: UIViewRepresentable {
    let isShown: Bool
    let isStill: Bool
    /// Seconds before it starts to come in.
    var wait: Double = 0
    @ViewBuilder let content: Content

    private var inside: UIContentConfiguration { UIHostingConfiguration { content }.margins(.all, 0) }

    func makeUIView(context: Context) -> FadeView {
        let view = FadeView(inside)
        view.layer.opacity = isShown ? 1 : 0
        return view
    }

    func updateUIView(_ view: FadeView, context: Context) {
        view.inside.configuration = inside
        view.layer.show(isShown, wait: wait, isStill: isStill)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: FadeView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite else { return uiView.inside.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize) }
        let room = CGSize(width: width, height: UIView.layoutFittingCompressedSize.height)
        return uiView.inside.systemLayoutSizeFitting(room, withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
    }
}

final class FadeView: UIView {
    fileprivate let inside: UIView & UIContentView

    init(_ inside: UIContentConfiguration) {
        self.inside = inside.makeContentView()
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        self.inside.backgroundColor = .clear
        addSubview(self.inside)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        inside.frame = bounds
    }
}

/// A count that goes up to its figure, each step of it already drawn.
struct RenderedCount: UIViewRepresentable {
    let value: Int
    let isShown: Bool
    let isStill: Bool
    var wait: Double = 0

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.displayScale) private var scale

    private func figure(_ number: Int) -> some View {
        Text(number, format: .number.locale(ExpenseListView.mexico))
            .heroFigure()
            .monospacedDigit()
            .foregroundStyle(Theme.brass)
            .environment(\.dynamicTypeSize, typeSize)
    }

    private func drawing(_ number: Int, in size: CGSize) -> CGImage? {
        // With air around: the figure is trimmed to its digits, and what sticks out was cut.
        let air = Theme.Space.xl
        let renderer = ImageRenderer(content: figure(number).frame(width: size.width, height: size.height, alignment: .leading).padding(air))
        renderer.scale = scale
        return renderer.cgImage
    }

    func makeUIView(context: Context) -> CountView { CountView() }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: CountView, context: Context) -> CGSize? {
        // Never wider than its room: it pushed everything else to the edge with the large types.
        let size = UIHostingController(rootView: figure(value).fixedSize()).sizeThatFits(in: CGSize(width: CGFloat.infinity, height: .infinity))
        return CGSize(width: min(size.width, proposal.width ?? .infinity), height: size.height)
    }

    func updateUIView(_ view: CountView, context: Context) {
        let size = sizeThatFits(.unspecified, uiView: view, context: context) ?? .zero
        view.air = Theme.Space.xl
        guard view.shown != (isShown ? value : nil) || view.typeSize != typeSize else { return }
        let isNew = view.shown == nil
        (view.shown, view.typeSize) = (isShown ? value : nil, typeSize)
        view.figure.removeAllAnimations()
        view.figure.contents = drawing(value, in: size)
        if isShown, isNew, !isStill, value > 0 {
            let steps = Theme.Motion.Key.countSteps
            let images = (0...steps).compactMap { step -> CGImage? in
                let part = Double(step) / Double(steps), soft = part * part * (3 - 2 * part)
                return drawing(Int((Double(value) * soft).rounded()), in: size)
            }
            let count = CAKeyframeAnimation(keyPath: "contents")
            (count.values, count.calculationMode, count.duration) = (images, .discrete, Theme.Motion.Key.counting)
            (count.beginTime, count.fillMode) = (CACurrentMediaTime() + wait, .backwards)
            view.figure.add(count, forKey: "cuenta")
        }
        view.layer.show(isShown, wait: wait, isStill: isStill)
    }
}

final class CountView: UIView {
    let figure = CALayer()
    fileprivate var shown: Int?
    fileprivate var typeSize: DynamicTypeSize?
    fileprivate var air: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.opacity = 0
        layer.addSublayer(figure)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        figure.frame = bounds.insetBy(dx: -air, dy: -air)
        CATransaction.commit()
    }
}

private extension CALayer {
    func show(_ isShown: Bool, wait: Double, isStill: Bool) {
        let target: Float = isShown ? 1 : 0
        guard opacity != target else { return }
        let old = opacity
        opacity = target
        guard isShown, !isStill else { return removeAnimation(forKey: "entrada") }
        let fade = CABasicAnimation(keyPath: "opacity")
        (fade.fromValue, fade.toValue, fade.duration) = (old, target, Theme.Motion.Key.saying)
        (fade.beginTime, fade.fillMode) = (CACurrentMediaTime() + wait, .backwards)
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        add(fade, forKey: "entrada")
    }
}
