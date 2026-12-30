import CentavoCore
import SwiftUI

extension GuideTopic {
    @MainActor var setupSteps: [GuideStep]? {
        guard self == .wallet, !ShortcutInstallView.available else { return nil }
        return ShortcutsVersion.isIOS27 ? GuideStep.ios27 : GuideStep.all
    }

    @MainActor func instructions(voiceOver: Bool) -> [String] {
        if let setupSteps { return setupSteps.map(\.title) }
        if voiceOver && self == .nocuenta {
            return [String(localized: "Ábrelo y enciende «No cuenta»."),
                    String(localized: "Un traspaso o pago de tarjeta se queda en la lista sin restar.")]
        }
        return lesson.steps.map { String(localized: $0) }
    }

    @MainActor func demo(mini: Bool) -> GuideDemo {
        mini ? .preview(self) : .lesson(self, walletSteps: setupSteps?.count)
    }
}

/// One queue per index. Two previews can fit on a Duo, but never run together.
@MainActor @Observable
final class GuidePreviews {
    private var visible: [GuideTopic] = []
    private var played: Set<GuideTopic> = []
    var current: GuideTopic? { visible.first { !played.contains($0) } }
    func show(_ topic: GuideTopic, visible isHere: Bool) {
        visible.removeAll { $0 == topic }
        if isHere { visible.append(topic) }
    }
    func finish(_ topic: GuideTopic) { played.insert(topic) }
    func finished(_ topic: GuideTopic) -> Bool { played.contains(topic) }
}

@MainActor @Observable
final class GuidePlayback {
    private(set) var frame = 0
    private(set) var step: Int?
    private(set) var touch: Int?
    private(set) var finished = false
    private(set) var take = 0
    private(set) var manual = false

    func replay() {
        frame = 0
        touch = nil
        step = nil
        finished = false
        manual = false
        take += 1
    }

    func jump(_ target: Int, instruction: Int? = nil) {
        touch = nil
        manual = true
        frame = target
        step = instruction
        finished = true
        take += 1
    }

    /// The user can also make the sample purchase. Let Wallet finish
    /// without requiring another tap to turn its notice into a payment.
    func showPurchase(at target: Int, instruction: Int) {
        replay()
        frame = target
        step = instruction
    }

    func play(_ script: [GuideBeat], mini: Bool) async throws {
        guard !finished else { return }
        let run = take
        var delay = mini ? Theme.Motion.Guide.previewDelay : Theme.Motion.Guide.cardDelay
        if frame > 0 && frame < script.count {
            delay = script[frame - 1].rest
        } else if let first = script.first, !first.tap {
            delay = max(delay, first.rest)
        }
        try await Task.sleep(for: delay)
        for index in script.indices where index >= frame {
            try Task.checkCancellation()
            guard run == take else { return }
            let beat = script[index]
            step = beat.step
            if beat.tap {
                touch = index + 1
                try await Task.sleep(for: Theme.Motion.Guide.tap)
                guard run == take else { return }
            }
            // Only gestures and artwork animate. Never interpolate two
            // versions of a label or move a payment across another row.
            Theme.Motion.instantly {
                touch = nil
                frame = index + 1
            }
            try await Task.sleep(for: beat.rest)
        }
        try Task.checkCancellation()
        guard run == take else { return }
        step = nil
        finished = true
    }
}

struct GuidePreview: View {
    let topic: GuideTopic
    let queue: GuidePreviews
    let active: Bool
    @State private var player = GuidePlayback()
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    var body: some View {
        let still = MotionPolicy.isStill(reduceMotion: reduce) || voiceOver
        let play = !still && active && phase == .active && queue.current == topic
        let demo = topic.demo(mini: true)
        let shown = still || queue.finished(topic) ? demo.finalFrame : player.frame
        GuideStage(topic: topic, frame: shown, mini: true, touch: play ? player.touch : nil,
                   playing: play && !player.finished)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onScrollVisibilityChange(threshold: Theme.Motion.Guide.previewVisibility) {
                if !demo.beats.isEmpty { queue.show(topic, visible: $0) }
            }
            .onDisappear { queue.show(topic, visible: false) }
            .task(id: play) {
                guard play else { return }
                do {
                    try await player.play(demo.beats, mini: true)
                    queue.finish(topic)
                } catch { return }
            }
    }
}
