import CentavoCore
import SwiftUI

struct GuidePage: View {
    let topic: GuideTopic
    let fold: CGFloat?
    let active: Bool
    let open: () -> Void

    @State private var player = GuidePlayback()
    @State private var visible = false
    @State private var replay = 0
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    private var lesson: GuideLesson { topic.lesson }
    private var still: Bool { MotionPolicy.isStill(reduceMotion: reduce) || voiceOver }
    private var canPlay: Bool { active && visible && phase == .active && !still }
    var body: some View {
        Group {
            if let fold {
                HStack(alignment: .top, spacing: Theme.Space.none) {
                    ScrollView { example.guideMargins() }.frame(width: fold)
                    ScrollView { instructions.guideMargins() }
                }
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: Theme.Space.s) {
                            example
                            instructions
                        }.guideMargins(top: Theme.Space.none)
                    }
                    .bottomBar(isShown: lesson.outside == nil) {
                        tryButton.padding(.horizontal, Theme.Space.screen)
                    }
                    .onChange(of: player.take) {
                        if player.manual && player.step != nil { proxy.scrollTo(topic, anchor: .top) }
                    }
                }
            }
        }
        .onChange(of: still) {
            if still { restart() }
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(lesson.group.title).ticketCaption()
                    .lineLimit(2).minimumScaleFactor(Theme.MinimumScale.text)
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    .clearOfFold(fold)
            }
        }
    }

    private func restart() {
        replay += 1
        player.replay()
    }

    private var example: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Text(lesson.title)
                .font(.ticket(typeSize.isAccessibilitySize ? .heading : .pageTitle))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("guia-tema-titulo")
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                AdaptiveStack {
                    if still || topic == .wallet { Text("Ejemplo").ticketCaption() }
                    else if player.finished { Text("Ahora tú").ticketCaption() }
                    else { Text("Mira").ticketCaption() }
                    Spacer(minLength: Theme.Space.none)
                    if !still {
                        Button(action: restart) {
                            Label("Verlo otra vez", systemImage: "arrow.counterclockwise")
                                .font(.ticket(.footnoteStrong)).foregroundStyle(Theme.brass)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .buttonStyle(.tapTarget)
                        .accessibilityIdentifier("guia-repetir")
                    }
                }
                .frame(minHeight: Theme.Size.tapTarget)
                movie
            }
            .padding(.horizontal, Theme.Space.l)
            .padding(.bottom, Theme.Space.l)
            .ticketPanel()
            .id(topic)
        }
    }

    private var movie: some View {
        let demo = topic.demo(mini: false)
        let shown = still && !player.manual ? demo.finalFrame : player.frame
        return GuideStage(topic: topic, frame: shown, mini: false, touch: canPlay ? player.touch : nil,
                          playing: canPlay && !player.finished) { target in
            if topic == .wallet && target == demo.finalFrame - 1 {
                if still { player.jump(demo.finalFrame) }
                else { player.showPurchase(at: target, instruction: demo.beats[target].step) }
            } else {
                player.jump(target)
            }
        }
        .id(replay)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(topic.summary))
        .accessibilityIdentifier("guia-ejemplo")
        .onScrollVisibilityChange(threshold: Theme.Motion.Guide.cardVisibility) { visible = $0 }
        .task(id: canPlay ? player.take : nil) {
            guard canPlay else { return }
            try? await player.play(demo.beats, mini: false)
        }
    }

    private var tryButton: some View {
        Button(action: open) { PrimaryButtonLabel("Pruébalo") }
            .ticketProminent()
            .accessibilityIdentifier("guia-pruebalo")
    }

    private var instructions: some View {
        let lines = topic.instructions(voiceOver: voiceOver)
        let interactive = topic == .wallet && !voiceOver
        return VStack(alignment: .leading, spacing: Theme.Space.m) {
            VStack(alignment: .leading, spacing: interactive ? Theme.Space.none : Theme.Space.s) {
                ForEach(lines.indices, id: \.self) { index in
                    if interactive {
                        Button {
                            let target = topic.setupSteps == nil ? [0, 2, 3, 4][index] : index
                            player.jump(target, instruction: index)
                        } label: {
                            line(lines[index], index)
                                .padding(.vertical, Theme.Space.xxs)
                                .frame(minHeight: Theme.Size.tapTarget)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("guia-paso-\(index + 1)")
                    } else {
                        line(lines[index], index)
                    }
                }
            }
            if let outside = lesson.outside {
                Label { Text(outside) } icon: { Image(systemName: "iphone") }
                    .font(.ticket(.callout)).foregroundStyle(Theme.muted)
                    .padding(Theme.Space.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .ticketOutline()
                    .accessibilityIdentifier("guia-fuera-\(topic.rawValue)")
            } else if fold != nil {
                tryButton
            }
            if topic == .wallet { help }
            if let next = topic.next {
                VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                    Text("Sigue").ticketCaption()
                    GuideRows(topics: [next], next: true)
                }
            }
        }
    }

    private func line(_ text: String, _ index: Int) -> some View {
        let dim = !still && player.step != nil && player.step != index
        return HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
            Text(verbatim: String(index + 1)).font(.ticket(.bodyStrong))
                .foregroundStyle(dim ? Theme.muted : Theme.brass)
            Text(text).font(.ticket(.body))
                .foregroundStyle(dim ? Theme.muted : Theme.ink)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private var help: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Text("Si algo no sale").guideHeading()
            ForEach(GuideTopic.walletHelp.indices, id: \.self) { index in
                let pair = GuideTopic.walletHelp[index]
                if pair.question.key == WalletSetup.noArrival.key {
                    WalletChecks()
                } else {
                    DisclosureGroup {
                        Text(pair.answer).font(.ticket(.callout)).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } label: {
                        Text(pair.question).font(.ticket(.body))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minHeight: Theme.Size.tapTarget)
                    }
                }
                Perforation()
            }
        }
    }
}
