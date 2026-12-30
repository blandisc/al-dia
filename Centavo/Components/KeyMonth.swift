import CentavoCore
import SwiftUI
import UIKit

/// The key of the backup and the month's boleto, one drawing (2026-12-26): the teeth of the key are the
/// bars of «Hoy». Waiting, it is dull brass and light goes over it now and then. When the
/// backup opens it fills with brass, levels, and its teeth lie down along the month, where each day
/// grows to what it had.
///
/// Core Animation moves it, not SwiftUI: writing the expenses down takes the main thread for a while,
/// and a drawing that asks that thread for every frame stopped halfway (seen frame by frame).
struct KeyMonth: UIViewRepresentable {
    nonisolated struct Day: Equatable {
        enum Kind { case past, over, today, ahead }
        var kind = Kind.past
        /// How much of its cell went, 0…1.
        var spent: CGFloat = 0
    }

    /// Where the drawing is. Each one comes out of the one before.
    enum Pose: Equatable {
        /// The key, on its way.
        case key
        /// The month, its days still empty.
        case month
        /// Each day with what it had.
        case full
        /// The key again, whole and full of brass: a backup that is already in iCloud.
        case shut
    }

    /// How far it is, in the seconds of one clock: the key opens and lies down, and then its days grow.
    /// The clock runs evenly and each part has its own ease, so where it is can be told at any time and
    /// another drawing can go on from there (`MonthLanding`).
    nonisolated struct Moment: Equatable {
        var time: CGFloat = 0
        /// Its days begin before the last teeth are down, unless it had stopped as an empty month.
        var growsAt = Theme.Motion.Key.grows

        var end: Moment { Moment(time: growsAt + Theme.Motion.Key.growing, growsAt: growsAt) }

        static func resting(_ pose: Pose) -> Moment {
            switch pose {
            case .key: Moment()
            case .month: Moment(time: Theme.Motion.Key.laid, growsAt: Theme.Motion.Key.laid)
            case .full: Moment().end
            case .shut: Moment(time: Theme.Motion.Key.filled)
            }
        }
    }

    /// Since when it goes from a pose to the next, for whoever takes over from it. In the time Core
    /// Animation keeps: two drawings on the same clock are in step even if one of them came late.
    @MainActor final class Clock {
        fileprivate(set) var from = Moment(), to = Moment(), start = CACurrentMediaTime()
        /// Nothing moves before then: its sheet is still going up.
        fileprivate var readyAt = CACurrentMediaTime()

        func waits(_ seconds: Double) { readyAt = CACurrentMediaTime() + seconds }
        /// Seconds left of that.
        var lead: Double { max(readyAt - CACurrentMediaTime(), 0) }

        /// Its own seconds for each one of the wall: it closes faster than it opens.
        private var pace: CGFloat = 1

        fileprivate func runs(from: Moment, to: Moment, since start: CFTimeInterval = CACurrentMediaTime(), pace: CGFloat = 1) {
            (self.from, self.to, self.start, self.pace) = (from, to, start, pace)
        }

        var moment: Moment {
            let gone = CGFloat(max(CACurrentMediaTime() - start, 0)) * pace
            return Moment(time: to.time >= from.time ? min(from.time + gone, to.time) : max(from.time - gone, to.time), growsAt: to.growsAt)
        }
    }

    let days: [Day]
    let pose: Pose
    /// Height of the boleto's cells, at the bottom of the drawing.
    let cell: CGFloat
    /// Goes up each time light runs over it.
    var glints = 0
    /// The month is being put in place: light goes on over its days until that is done.
    var isBusy = false
    /// A backup being made: the month closes into its key, the same way back. Otherwise the key again is another try.
    var closes = false
    /// With no movement: each pose is drawn as it ends.
    let isStill: Bool
    var clock: Clock?

    func makeUIView(context: Context) -> KeyMonthView { KeyMonthView() }

    func updateUIView(_ view: KeyMonthView, context: Context) {
        view.show(days, pose: pose, cell: cell, closes: closes, isStill: isStill, clock: clock)
        view.shine(glints)
        view.gleam(isBusy && pose == .full && !isStill)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: KeyMonthView, context: Context) -> CGSize? { proposal.replacingUnspecifiedDimensions() }
}

/// What draws it: a layer for each color, each with its path along the way already worked out.
final class KeyMonthView: UIView {
    private let track = CAShapeLayer(), dull = CAShapeLayer(), iron = CAShapeLayer(), dullTeeth = CAShapeLayer(), past = CAShapeLayer(), ahead = CAShapeLayer()
    private let brass = CALayer(), ironBrass = CAShapeLayer(), bars = CAShapeLayer(), wipe = CAShapeLayer()
    private let over = CAShapeLayer(), today = CAShapeLayer()
    private let light = CALayer(), ironLight = CAShapeLayer(), teethLight = CAShapeLayer(), beam = CAGradientLayer()
    private let glow = CAShapeLayer(), glowBeam = CAGradientLayer()

    private var days: [KeyMonth.Day] = []
    private var pose = KeyMonth.Pose.key
    private var moment = KeyMonth.Moment()
    private var cell: CGFloat = 0
    private var isStill = false
    /// It closes into a key still on its way: the brass goes out of it, and the key is never seen full.
    private var dims = false
    private var glints = 0
    private var drawn = CGSize.zero
    private var clock = KeyMonth.Clock()
    /// Somebody else says what to draw (`MonthLanding`).
    var isLed = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        func fill(_ layer: CAShapeLayer, _ color: Color) { layer.fillColor = UIColor(color).cgColor }
        func line(_ layer: CAShapeLayer, _ color: Color, _ width: CGFloat) {
            (layer.fillColor, layer.strokeColor, layer.lineWidth) = (nil, UIColor(color).cgColor, width)
        }
        fill(track, Theme.raised)
        // On its way it is dull brass, and the light over it is the bright one.
        fill(dull, Theme.brassLow)
        fill(dullTeeth, Theme.brassMid)
        line(iron, Theme.brassMid, Theme.Stroke.emphasis)
        line(past, Theme.dimmed, Theme.Stroke.hairline)
        line(ahead, Theme.dimmed, Theme.Stroke.hairline)
        fill(ironBrass, Theme.brass)
        fill(bars, Theme.brass)
        fill(over, Theme.danger)
        line(today, Theme.ink, Theme.Stroke.emphasis)
        fill(ironLight, Theme.brass)
        fill(teethLight, Theme.brass)
        glow.fillColor = UIColor(Theme.ink).withAlphaComponent(Theme.Opacity.glow).cgColor
        brass.addSublayer(ironBrass)
        brass.addSublayer(bars)
        brass.mask = wipe
        light.addSublayer(ironLight)
        light.addSublayer(teethLight)
        for beam in [beam, glowBeam] {
            beam.colors = [UIColor.clear.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor] // ds-allow: solo la forma de la luz
            (beam.startPoint, beam.endPoint) = (CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5))
        }
        glow.mask = glowBeam
        light.mask = beam
        for piece in [track, dull, iron, past, ahead, dullTeeth, brass, glow, over, today, light] { layer.addSublayer(piece) }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != drawn, !isLed else { return }
        drawn = bounds.size
        rest()
    }

    fileprivate func show(_ days: [KeyMonth.Day], pose: KeyMonth.Pose, cell: CGFloat, closes: Bool, isStill: Bool, clock: KeyMonth.Clock?) {
        if let clock { self.clock = clock }
        if pose != self.pose { dims = closes && pose == .key }
        let old = self.pose, changes = days != self.days || cell != self.cell || isStill != self.isStill
        (self.days, self.pose, self.cell, self.isStill) = (days, pose, cell, isStill)
        guard bounds.width > 0 else { return }
        guard old != pose else { if changes { rest() }; return }
        // Back to the key is another try: nothing to tell.
        guard !isStill, pose != .key || closes else { return rest() }
        let now = self.clock.moment, begins = CACurrentMediaTime() + self.clock.lead
        if closes, now.time > KeyMonth.Moment.resting(pose).time {
            moment = .resting(pose)
            let pace = Theme.Motion.Key.closes, start = Way(days: days, moment: now, frame: bounds), end = Way(days: days, moment: moment, frame: bounds)
            let since = run(from: start, to: end, seconds: Double((now.time - moment.time) / pace), since: begins)
            return self.clock.runs(from: now, to: moment, since: since, pace: pace)
        }
        let from = KeyMonth.Moment(time: now.time, growsAt: old == .month ? max(now.time, KeyMonth.Moment.resting(.month).time) : KeyMonth.Moment.resting(pose).growsAt)
        let to = old == .month ? from.end : .resting(pose)
        moment = to
        let start = Way(days: days, moment: from, frame: bounds), end = Way(days: days, moment: to, frame: bounds)
        self.clock.runs(from: from, to: to, since: run(from: start, to: end, seconds: Double(to.time - from.time), since: begins))
    }

    private func rest() {
        moment = .resting(pose)
        clock.runs(from: moment, to: moment)
        draw(Way(days: days, moment: moment, frame: bounds))
    }

    // MARK: Along the way

    /// What it is at some point: the days, how far it is and where it is.
    struct Way {
        var days: [KeyMonth.Day]
        var moment: KeyMonth.Moment
        var frame: CGRect
    }

    private func pieces(_ way: Way, cell: CGFloat, isMoving: Bool) -> [(CAShapeLayer, path: CGPath, opacity: CGFloat)] {
        let plan = KeyPlan(days: way.days, frame: way.frame, cell: cell, moment: way.moment, isMoving: isMoving)
        let iron = dims ? plan.ironShown : plan.outlined, brass = dims ? 0 : plan.ironShown, bar = dims ? 1 - plan.outlined : 1
        return [(track, plan.path(.track), plan.shown), (dull, plan.iron, iron), (self.iron, plan.outline, plan.outlined), (dullTeeth, plan.path(.tooth), plan.outlined),
                (past, plan.path(.pastOutline), 1 - plan.shown),
                (ahead, plan.path(.aheadOutline), 1), (ironBrass, plan.iron, brass), (bars, plan.path(.bar), bar),
                (wipe, dims ? plan.whole : plan.wipe, 1), (over, plan.path(.over), 1), (today, plan.path(.today), plan.shown)]
    }

    func draw(_ way: Way, cell: CGFloat? = nil) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (layer, path, opacity) in pieces(way, cell: cell ?? self.cell, isMoving: false) {
            layer.removeAllAnimations()
            (layer.path, layer.opacity) = (path, Float(opacity))
        }
        let plan = KeyPlan(days: way.days, frame: way.frame, cell: cell ?? self.cell, moment: way.moment, isMoving: false)
        (ironLight.path, ironLight.opacity, teethLight.path) = (plan.iron, Float(plan.outlined), plan.path(.tooth))
        glow.path = plan.path(.bar)
        for beam in [beam, glowBeam] {
            beam.bounds = CGRect(origin: .zero, size: CGSize(width: way.frame.width * Theme.Size.sheenShare, height: way.frame.height + Theme.Size.keyRing))
            beam.position = CGPoint(x: -way.frame.width * Theme.Size.sheenShare, y: way.frame.midY)
        }
        CATransaction.commit()
    }

    /// From one to the other, worked out before it starts. `since`: when it began, if it already did; the
    /// answer says when it does.
    @discardableResult
    func run(from: Way, to: Way, seconds: Double, cell: CGFloat? = nil, since start: CFTimeInterval? = nil, ease: (CGFloat) -> CGFloat = { $0 }) -> CFTimeInterval {
        guard seconds > 0 else {
            draw(to, cell: cell)
            return CACurrentMediaTime()
        }
        let steps = max(Int(seconds * Theme.Motion.Key.steps), 1), count = min(from.days.count, to.days.count)
        let all = (0...steps).map { step -> [(CAShapeLayer, path: CGPath, opacity: CGFloat)] in
            let part = ease(CGFloat(step) / CGFloat(steps))
            func mix(_ one: CGFloat, _ other: CGFloat) -> CGFloat { one + (other - one) * part }
            let days = (0..<count).map { KeyMonth.Day(kind: to.days[$0].kind, spent: mix(from.days[$0].spent, to.days[$0].spent)) }
            let frame = CGRect(x: mix(from.frame.minX, to.frame.minX), y: mix(from.frame.minY, to.frame.minY),
                               width: mix(from.frame.width, to.frame.width), height: mix(from.frame.height, to.frame.height))
            let moment = KeyMonth.Moment(time: mix(from.moment.time, to.moment.time), growsAt: to.moment.growsAt)
            return pieces(Way(days: days, moment: moment, frame: frame), cell: cell ?? self.cell, isMoving: true)
        }
        // Both at once: on its own, the end was seen for a frame before it set off.
        CATransaction.begin()
        defer { CATransaction.commit() }
        // The brass takes over from the light.
        beam.removeAllAnimations()
        draw(to, cell: cell)
        let start = start ?? CACurrentMediaTime()
        for index in all[0].indices {
            for (key, values) in [("path", all.map { $0[index].path as Any }), ("opacity", all.map { $0[index].opacity as Any })] {
                let animation = CAKeyframeAnimation(keyPath: key)
                (animation.values, animation.duration, animation.calculationMode) = (values, seconds, .linear)
                (animation.beginTime, animation.fillMode) = (start, .backwards)
                all[0][index].0.add(animation, forKey: key)
            }
        }
        return start
    }

    /// Light over its lines, once, from the ring to the tip.
    fileprivate func shine(_ glints: Int) {
        guard glints != self.glints else { return }
        self.glints = glints
        guard !isStill, glints > 0 else { return }
        beam.add(pass, forKey: "luz")
    }

    private var pass: CABasicAnimation {
        let pass = CABasicAnimation(keyPath: "position.x")
        (pass.fromValue, pass.toValue) = (-beam.bounds.width / 2, bounds.width + beam.bounds.width / 2)
        (pass.duration, pass.timingFunction) = (Theme.Motion.Key.shine, CAMediaTimingFunction(name: .easeInEaseOut))
        return pass
    }

    /// Over the days already drawn, once they are up and again for as long as it takes.
    fileprivate func gleam(_ goes: Bool) {
        guard goes else { return glowBeam.removeAllAnimations() }
        guard bounds.width > 0, glowBeam.animation(forKey: "luz") == nil else { return }
        let round = CAAnimationGroup()
        (round.animations, round.duration, round.repeatCount) = ([pass], Theme.Motion.Key.gleams, .infinity)
        round.beginTime = clock.start + Double(clock.to.time - clock.from.time)
        glowBeam.add(round, forKey: "luz")
    }
}

extension KeyMonth.Day {
    /// The days of a month nothing is known of yet: only which ones are still to come.
    static func unknown(now: Date = AppClock.now) -> [KeyMonth.Day] {
        let calendar = Calendar.current
        let count = calendar.range(of: .day, in: .month, for: now)?.count ?? 31, today = calendar.component(.day, from: now)
        return (1...count).map { KeyMonth.Day(kind: $0 < today ? .past : $0 == today ? .today : .ahead) }
    }

    /// Where today is in them, from 1.
    static func today(in days: [KeyMonth.Day]) -> Int? { days.firstIndex { $0.kind == .today }.map { $0 + 1 } }

    /// The days as «Hoy» draws them.
    static func all(of code: MonthCode) -> [KeyMonth.Day] {
        code.days.map { day in
            let kind: Kind = day.kind == .future ? .ahead : day.kind == .today ? .today : code.isOver(day) ? .over : .past
            return KeyMonth.Day(kind: kind, spent: code.isOver(day) ? 1 : code.share(of: day))
        }
    }
}

extension MonthAxis {
    init(days: [KeyMonth.Day]) { self.init(count: days.count, marked: KeyMonth.Day.today(in: days)) }
}

/// Where everything is between the key and the month, in the drawing's own room.
private nonisolated struct KeyPlan {
    enum Part { case track, pastOutline, aheadOutline, tooth, bar, over, today }

    let days: [KeyMonth.Day]
    let frame: CGRect
    let cell: CGFloat
    let moment: KeyMonth.Moment
    /// Core Animation goes from a path to the next only when both have the same points.
    let isMoving: Bool

    private var count: Int { days.count }
    private var time: CGFloat { moment.time }

    /// How tall each tooth is cut, against the tallest: a key's, not anybody's days.
    private static let cuts: [CGFloat] = [0.9, 0.9, 0.62, 0.62, 0.36, 0.62, 0.8, 0.8, 0.5, 0.3, 0.3, 0.56, 0.86, 0.86, 0.6, 0.42,
                                          0.42, 0.7, 1, 0.7, 0.46, 0.46, 0.3, 0.56, 0.76, 0.76, 0.5, 0.5, 0.36, 0.22, 0.22]

    /// How far the clock is between two of its seconds, 0…1.
    private func part(_ from: CGFloat, _ to: CGFloat) -> CGFloat { min(max((time - from) / (to - from), 0), 1) }
    /// In and out softly, never past its end.
    private func soft(_ part: CGFloat) -> CGFloat { part * part * part * (part * (part * 6 - 15) + 10) }
    private func mix(_ from: CGFloat, _ to: CGFloat, _ part: CGFloat) -> CGFloat { from + (to - from) * part }

    private var lying: CGFloat { part(Theme.Motion.Key.lies, Theme.Motion.Key.laid) }
    /// How much is seen of what only the month has, of the brass ring and shaft, and of their outline.
    var shown: CGFloat { lying }
    var ironShown: CGFloat { 1 - part(Theme.Motion.Key.lies, Theme.Motion.Key.ironGone) }
    var outlined: CGFloat { 1 - part(Theme.Motion.Key.filled, Theme.Motion.Key.lies) }

    private var gap: CGFloat { Theme.Size.monthBarCellGap }
    private var length: CGFloat { min(frame.width, Theme.Size.keyLength) }
    private var ring: CGFloat { min(frame.height * Theme.Size.keyRingShare, Theme.Size.keyRing) }
    private var scale: CGFloat { ring / Theme.Size.keyRing }
    private var start: CGFloat { frame.minX + (frame.width - length) / 2 }
    /// The middle of the shaft.
    private var level: CGFloat { frame.midY + Theme.Size.keyDrop * scale }
    private var bladeStart: CGFloat { start + ring + Theme.Size.keyNeck * scale }
    private var blade: CGFloat { start + length - Theme.Size.keyTip * scale - bladeStart }

    /// It leans while it comes, and goes level as it turns.
    private var tilt: CGAffineTransform {
        let angle = -Theme.Size.keyTilt * (1 - soft(part(Theme.Motion.Key.turns, Theme.Motion.Key.turned))) * .pi / 180
        return CGAffineTransform(translationX: frame.midX, y: level).rotated(by: angle).translatedBy(x: -frame.midX, y: -level)
    }

    /// The left ones lie down first, and their days grow one after the other.
    private func down(_ index: Int) -> CGFloat { soft(late(index, Theme.Size.keyLag, lying)) }
    private func up(_ index: Int) -> CGFloat { soft(late(index, Theme.Size.keyDayLag, part(moment.growsAt, moment.growsAt + Theme.Motion.Key.growing))) }

    private func late(_ index: Int, _ lag: CGFloat, _ part: CGFloat) -> CGFloat {
        min(max(part * (1 + lag) - lag * CGFloat(index) / CGFloat(max(count - 1, 1)), 0), 1)
    }

    private func cut(_ index: Int) -> CGFloat { Self.cuts[index % Self.cuts.count] * Theme.Size.keyTeeth * scale }

    /// A tooth as it is cut in the key, and as the whole cell of its day.
    private func tooth(_ index: Int) -> CGRect {
        let part = down(index), gaps = gap * CGFloat(count - 1)
        let small = (blade - gaps) / CGFloat(count), wide = (frame.width - gaps) / CGFloat(count)
        let bottom = mix(level - Theme.Size.keyShaft * scale / 2 - gap, frame.maxY, part), height = mix(cut(index), cell, part)
        return CGRect(x: mix(bladeStart + CGFloat(index) * (small + gap), frame.minX + CGFloat(index) * (wide + gap), part), y: bottom - height,
                      width: mix(small, wide, part), height: height)
    }

    /// What is brass of it: the whole tooth, then a line on the ground, then what the day had. A day to
    /// come lets go of it as it lies down.
    private func bar(_ index: Int) -> CGRect {
        let tooth = tooth(index), risen = up(index), day = days[index]
        let had = day.kind == .ahead ? 0 : Theme.Size.keyLine * (1 - risen) + cell * day.spent * risen
        let height = mix(cut(index), had, down(index))
        return CGRect(x: tooth.minX, y: tooth.maxY - height, width: tooth.width, height: height)
    }

    // MARK: Paths

    func path(_ part: Part) -> CGPath {
        let path = CGMutablePath()
        var tilt = tilt
        for index in days.indices { if let piece = piece(part, index) { add(piece, to: path) } }
        return path.copy(using: &tilt) ?? path
    }

    private func piece(_ part: Part, _ index: Int) -> CGRect? {
        // A line is drawn on both sides of its path: inside, as `strokeBorder` does in «Hoy».
        let line = Theme.Stroke.hairline / 2, strong = Theme.Stroke.emphasis / 2, day = days[index], isAhead = day.kind == .ahead
        switch part {
        case .track: return isAhead ? nil : tooth(index)
        case .pastOutline: return isAhead ? nil : tooth(index).insetBy(dx: line, dy: line)
        case .aheadOutline: return isAhead ? tooth(index).insetBy(dx: line, dy: line) : nil
        case .tooth: return tooth(index)
        case .bar: return bar(index)
        case .today: return day.kind == .today ? tooth(index).insetBy(dx: strong, dy: strong) : nil
        case .over:
            // Red once it is past the limit, not before: it grows over the brass as it gets there.
            guard day.kind == .over || (day.kind == .today && (isMoving || day.spent >= 1)) else { return nil }
            let bar = bar(index), high = day.kind == .today && day.spent < 1 ? 0 : bar.height * up(index)
            return CGRect(x: bar.minX, y: bar.maxY - high, width: bar.width, height: high)
        }
    }

    private func add(_ rect: CGRect, to path: CGMutablePath) {
        let rect = CGRect(x: rect.minX, y: rect.minY, width: max(rect.width, Theme.Size.keyLeast), height: max(rect.height, Theme.Size.keyLeast))
        let round = min(Theme.Radius.bar, rect.width / 2, rect.height / 2)
        if isMoving {
            path.addEvenRect(rect, round)
        } else if rect.height > Theme.Size.keyLeast {
            path.addPath(Path(roundedRect: rect, cornerRadius: round, style: .continuous).cgPath)
        }
    }

    /// Its ring gives itself to the shaft, which goes down with the first tooth, so the others come down
    /// on it and never cross it, and gets as long as the month.
    private var head: CGRect {
        let spread = down(0), side = ring * (1 - spread * Theme.Size.keyRingGives)
        let middle = CGPoint(x: mix(start + ring / 2, frame.minX + side / 2, spread), y: mix(level, frame.maxY - side / 2, spread))
        return CGRect(x: middle.x - side / 2, y: middle.y - side / 2, width: side, height: side)
    }

    private var shaft: CGRect {
        let spread = down(0), thick = mix(Theme.Size.keyShaft * scale, Theme.Size.keyLine, spread)
        let from = mix(start + ring - Theme.Size.keyShaft * scale, frame.minX, spread), to = mix(start + length, frame.maxX, spread)
        return CGRect(x: from, y: mix(level - thick / 2, frame.maxY - thick, spread), width: to - from, height: thick)
    }

    private var eye: CGRect {
        let hole = head.width * Theme.Size.keyHoleShare
        return CGRect(x: head.minX + hole / 2, y: head.midY - hole / 2, width: hole, height: hole)
    }

    /// Filled: the hole goes around the other way, so it stays empty.
    var iron: CGPath {
        let path = CGMutablePath(), end = min(shaft.height, shaft.width) / 2, eye = eye
        var tilt = tilt
        path.addEllipse(in: head)
        path.addEvenRect(shaft, end)
        path.addEllipse(in: eye, transform: CGAffineTransform(translationX: eye.midX * 2, y: 0).scaledBy(x: -1, y: 1))
        return path.copy(using: &tilt) ?? path
    }

    /// In one line around both. It is gone before they change shape.
    var outline: CGPath {
        var still = self, tilt = tilt
        if time > Theme.Motion.Key.lies { still = KeyPlan(days: days, frame: frame, cell: cell, moment: .init(time: Theme.Motion.Key.lies), isMoving: isMoving) }
        let end = still.shaft.height / 2
        let whole = CGPath(ellipseIn: still.head, transform: nil).union(CGPath(roundedRect: still.shaft, cornerWidth: end, cornerHeight: end, transform: nil))
        let path = CGMutablePath()
        path.addPath(whole)
        path.addEllipse(in: still.eye)
        return path.copy(using: &tilt) ?? path
    }

    /// It fills with brass from the ring to the tip. Taller than the drawing: leaning, it goes a little out of it.
    var wipe: CGPath {
        let empty = 1 - part(0, Theme.Motion.Key.filled)
        return wipe(frame.width * (1 - empty * empty))
    }

    var whole: CGPath { wipe(frame.width) }

    private func wipe(_ wide: CGFloat) -> CGPath {
        CGPath(rect: frame.insetBy(dx: 0, dy: -frame.height).divided(atDistance: wide, from: .minXEdge).slice, transform: nil)
    }
}

private extension CGMutablePath {
    /// A rounded rectangle with the same points whatever its size. The system's drops some when it is
    /// very low, and between one and the other the bars came out tangled.
    nonisolated func addEvenRect(_ rect: CGRect, _ round: CGFloat) {
        /// How far a curve pulls to pass for a quarter of a circle.
        let pull = round * 0.4477
        let (left, right, top, bottom) = (rect.minX, rect.maxX, rect.minY, rect.maxY)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        move(to: point(left + round, top))
        addLine(to: point(right - round, top))
        addCurve(to: point(right, top + round), control1: point(right - pull, top), control2: point(right, top + pull))
        addLine(to: point(right, bottom - round))
        addCurve(to: point(right - round, bottom), control1: point(right, bottom - pull), control2: point(right - pull, bottom))
        addLine(to: point(left + round, bottom))
        addCurve(to: point(left, bottom - round), control1: point(left + pull, bottom), control2: point(left, bottom - pull))
        addLine(to: point(left, top + round))
        addCurve(to: point(left + round, top), control1: point(left, top + pull), control2: point(left + pull, top))
        closeSubpath()
    }
}

#Preview("La llave y el mes") {
    @Previewable @State var pose = KeyMonth.Pose.key
    let spent = (1...31).map { WelcomeSample.spent(on: $0) }
    let days = KeyMonth.Day.unknown().enumerated().map { KeyMonth.Day(kind: $1.kind, spent: $1.kind == .ahead ? 0 : spent[$0]) }
    KeyMonth(days: days, pose: pose, cell: Theme.Size.monthCode, isStill: false)
        .frame(height: Theme.Size.stageArt)
        .onTapGesture { pose = pose == .key ? .full : .key }
        .padding(Theme.Space.screen)
        .ticketPreview()
}
