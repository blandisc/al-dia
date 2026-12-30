import CentavoCore
import SwiftUI
import UIKit

/// The month drawn by «Recuperar mis gastos» goes to its place in «Hoy» (2026-12-26). The sheet, and the
/// welcome under it, are gone at once and a picture of them fades out: sliding down, they cut their own
/// words. It travels over that, in a window of its own that nobody can touch, so «Hoy» can be used from the first moment. If its place doesn't show up it lets go.
@MainActor @Observable
final class MonthLanding {
    static let shared = MonthLanding()

    /// «Hoy» keeps its own month unseen: this one is about to take its place.
    private(set) var isComing = false
    @ObservationIgnored private var found: Place?
    @ObservationIgnored private var work: Task<Void, Never>?

    struct Place: Equatable {
        /// Its cells, in the window, and its days.
        var cells: CGRect
        var days: [KeyMonth.Day]
    }

    /// From where the sheet has it. `clock`: its drawing goes on from there and ends on the way, so nobody
    /// waits for it. `height`: how tall that drawing is, with its cells at the bottom.
    func fly(from start: Place, on clock: KeyMonth.Clock, height: CGFloat, over window: UIWindow) {
        guard work == nil, !start.cells.isEmpty, let scene = window.windowScene else { return }
        found = nil
        isComing = true
        let over = LandingWindow(windowScene: scene)
        over.show(start, on: clock, height: height, leaving: window.snapshotView(afterScreenUpdates: false))
        work = Task { [weak self] in
            await self?.land(over, from: start, on: clock)
            over.isHidden = true
            self?.work = nil
        }
    }

    private func land(_ over: LandingWindow, from start: Place, on clock: KeyMonth.Clock) async {
        var last: Place?
        for _ in 0..<Int(Theme.Motion.Key.landingWait / Theme.Motion.Key.landingLook) {
            await wait(Theme.Motion.Key.landingLook)
            // Twice in the same place: «Hoy» is laid out.
            if let found, found == last { break }
            last = found
        }
        guard let place = found, place == last else {
            isComing = false
            UIView.animate(withDuration: Theme.Motion.Key.letGo) { over.rootViewController?.view.alpha = 0 }
            return await wait(Theme.Motion.Key.letGo)
        }
        await wait(over.move(from: start, at: clock.moment, to: place) + Theme.Motion.Key.landingLook)
        isComing = false
        // «Hoy» draws its own before this one goes, and the rest of it ends coming in.
        await wait(max(Theme.Motion.Key.clears - Theme.Motion.Key.passes, .zero) + Theme.Motion.Key.landingLook)
    }

    private func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

    /// Behind the month of «Hoy», only while one is coming.
    func place(for code: MonthCode, cell: CGFloat) -> some View {
        Color.clear.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { [weak self] frame in
            self?.found = Place(cells: CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: cell), days: KeyMonth.Day.all(of: code))
        }
    }
}

/// Over everything, and out of reach.
private final class LandingWindow: UIWindow {
    private let month = KeyMonthView()
    /// Its axis, and the paper behind both: what it goes over isn't read through it.
    private let paper = UIView()
    /// More paper while it is still a key, which is taller.
    private let sheet = UIView()
    /// What was on screen, without the month. It stays until «Hoy» is ready under it, and then it goes first.
    private let old = UIView()
    /// Then «Hoy» comes in by parts: its figure while the month goes up, and what is in the month's way
    /// once it has gone by. Never two texts in one place, nor the month over somebody else's.
    private let upper = UIView(), lower = UIView(), beside = UIView()
    private var axis: UIView?
    private var height = Theme.Space.none

    func show(_ place: MonthLanding.Place, on clock: KeyMonth.Clock, height: CGFloat, leaving picture: UIView?) {
        self.height = height
        windowLevel = .normal + 1
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        let root = UIViewController()
        root.view.backgroundColor = .clear
        rootViewController = root
        paper.backgroundColor = UIColor(Theme.background)
        paper.frame = around(place)
        sheet.backgroundColor = UIColor(Theme.background)
        sheet.frame = way(place, clock.to).frame.insetBy(dx: -Theme.Space.s, dy: -Theme.Space.s)
        let axis = UIHostingConfiguration { MonthAxis(days: place.days) }.margins(.all, 0).makeContentView()
        axis.backgroundColor = .clear
        axis.frame = CGRect(x: place.cells.minX - paper.frame.minX, y: place.cells.maxY + Theme.Space.xxs - paper.frame.minY,
                            width: place.cells.width, height: axis.systemLayoutSizeFitting(place.cells.size).height)
        paper.addSubview(axis)
        self.axis = axis
        month.isLed = true
        month.frame = CGRect(origin: .zero, size: frame.size)
        // No edge to be seen: what it goes over fades into it instead of being cut.
        for view in [sheet, paper] {
            view.layer.shadowColor = UIColor(Theme.background).cgColor
            (view.layer.shadowOpacity, view.layer.shadowRadius, view.layer.shadowOffset) = (1, Theme.Space.s, .zero)
            view.layer.shadowPath = CGPath(rect: view.bounds.insetBy(dx: -Theme.Space.s, dy: -Theme.Space.s), transform: nil)
        }
        if let picture {
            old.addSubview(picture)
            for patch in clock.moment.time < Theme.Motion.Key.laid ? [paper, sheet] : [paper] {
                let blank = UIView(frame: patch.frame)
                blank.backgroundColor = UIColor(Theme.background)
                old.addSubview(blank)
            }
            lower.frame = picture.frame
        }
        for veil in [upper, lower, beside] { veil.backgroundColor = UIColor(Theme.background) }
        for view in [upper, lower, beside, old, sheet, paper, month] { root.view.addSubview(view) }
        // Not the key window: the keyboard and the alerts stay where they were.
        isHidden = false
        month.run(from: way(place, clock.from), to: way(place, clock.to), seconds: Double(clock.to.time - clock.from.time), cell: place.cells.height, since: clock.start)
        // The numbers wait for the teeth, as in the sheet; the rest of the paper goes as they lie down.
        let laid = clock.start + Double(Theme.Motion.Key.laid - clock.from.time)
        fade(axis.layer, from: 0, to: 1, since: laid - Theme.Motion.Key.saying)
        fade(sheet.layer, from: 1, to: 0, since: laid - Theme.Motion.Key.saying)
    }

    private func fade(_ layer: CALayer, from: Float, to: Float, since start: CFTimeInterval) {
        let fade = CABasicAnimation(keyPath: "opacity")
        (fade.fromValue, fade.toValue, fade.duration) = (from, to, Theme.Motion.Key.saying)
        (fade.beginTime, fade.fillMode) = (start, .backwards)
        layer.opacity = to
        layer.add(fade, forKey: "papel")
    }

    /// Answers how long it takes: more if it has yet to stop being a key.
    func move(from start: MonthLanding.Place, at moment: KeyMonth.Moment, to end: MonthLanding.Place) -> Double {
        let left = Double(max(Theme.Motion.Key.laid - moment.time, 0))
        let seconds = Theme.Motion.Key.landing + left * Theme.Motion.Key.hurry, steps = Int(seconds * Theme.Motion.Key.steps)
        func ease(_ part: CGFloat) -> CGFloat { part * part * (3 - 2 * part) }
        let whole = lower.frame, line = max(end.cells.minY - Theme.Space.xs, 0)
        // On the open iPhone Duo the other column comes in whole, with the last part: a line across it cut it in two.
        let hasTwo = whole.maxX - end.cells.maxX > end.cells.width / 2
        let (column, other) = whole.divided(atDistance: hasTwo ? end.cells.maxX + Theme.Space.s : whole.width, from: .minXEdge)
        (upper.frame, lower.frame) = column.divided(atDistance: line, from: .minYEdge)
        beside.frame = other
        func clear(_ view: UIView, _ lasts: Double, after wait: Double) {
            UIView.animate(withDuration: lasts, delay: wait, options: .curveEaseOut) { view.alpha = 0 }
        }
        clear(old, Theme.Motion.Key.hushes, after: .zero)
        clear(upper, Theme.Motion.Key.clears, after: Theme.Motion.Key.hushes)
        for view in [lower, beside] { clear(view, Theme.Motion.Key.clears, after: seconds - Theme.Motion.Key.passes) }
        // On the same steps and setting off together, or the axis came apart from its days.
        CATransaction.begin()
        defer { CATransaction.commit() }
        let begin = month.run(from: way(start, moment), to: way(end, moment.end), seconds: seconds, cell: end.cells.height, ease: ease)
        let from = paper.frame, to = around(end), wider = to.width / from.width
        // The sheet is a little narrower than «Hoy»: nobody sees its numbers stretch. Any more and they wait.
        if abs(wider - 1) > Theme.Size.axisStretch { axis?.isHidden = true }
        for view in [paper, sheet] {
            let values = (0...steps).map { step -> CATransform3D in
                let part = ease(CGFloat(step) / CGFloat(steps))
                let move = CATransform3DMakeTranslation((to.midX - from.midX) * part, (to.minY - from.minY) * part, 0)
                return CATransform3DScale(move, 1 + (wider - 1) * part, 1, 1)
            }
            let go = CAKeyframeAnimation(keyPath: "transform")
            (go.values, go.duration, go.beginTime) = (values, seconds, begin)
            view.layer.transform = values[steps]
            view.layer.add(go, forKey: "ida")
        }
        // Gone before it gets there: what is right under the month doesn't blink as this window closes.
        for (key, from, to) in [("backgroundColor", UIColor(Theme.background).cgColor as Any, UIColor.clear.cgColor as Any), ("shadowOpacity", 1, 0)] {
            let thin = CABasicAnimation(keyPath: key)
            (thin.fromValue, thin.toValue, thin.duration) = (from, to, Theme.Motion.Key.passes)
            (thin.beginTime, thin.fillMode, thin.isRemovedOnCompletion) = (begin + seconds - Theme.Motion.Key.passes, .forwards, false)
            paper.layer.add(thin, forKey: key)
        }
        return seconds
    }

    private func way(_ place: MonthLanding.Place, _ moment: KeyMonth.Moment) -> KeyMonthView.Way {
        .init(days: place.days, moment: moment, frame: CGRect(x: place.cells.minX, y: place.cells.maxY - height, width: place.cells.width, height: height))
    }

    private func around(_ place: MonthLanding.Place) -> CGRect {
        var all = place.cells
        all.size.height += Theme.Space.xl
        return all.insetBy(dx: -Theme.Space.s, dy: -Theme.Space.s)
    }
}
