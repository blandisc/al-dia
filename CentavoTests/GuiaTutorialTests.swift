import CentavoCore
import XCTest
import UIKit
import SwiftUI
@testable import Centavo

@MainActor
final class GuiaTutorialTests: XCTestCase {
    func testBudgetExplainsBothStatesAndKeepsTheExample() {
        let figure = GuideTopic.hoy.instructions(voiceOver: false).joined(separator: " ")
        XCTAssertTrue(figure.hasPrefix("Con un presupuesto"))
        XCTAssertTrue(figure.contains("Sin él, ves lo que llevas en el mes"))
        XCTAssertTrue(figure.contains("aparta tus cobros"))
        let leftover = GuideTopic.sobra.instructions(voiceOver: false).joined(separator: " ")
        XCTAssertTrue(leftover.hasPrefix("Con un presupuesto"))
        for example in ["$258", "$181", "$335", "Se reparte"] { XCTAssertTrue(leftover.contains(example)) }
        let backup = GuideTopic.respaldo.instructions(voiceOver: false).joined(separator: " ")
        XCTAssertTrue(backup.contains("Sin iCloud, ponle contraseña y elige dónde guardarla."))
        XCTAssertFalse(backup.contains("sin contraseña"))
    }

    func testUncountedWithVoiceOverSaysTheSheet() {
        let spoken = GuideTopic.nocuenta.instructions(voiceOver: true).joined(separator: " ")
        XCTAssertFalse(spoken.contains("Mantén el dedo"))
        XCTAssertTrue(spoken.contains("enciende «No cuenta»"))
        XCTAssertFalse(spoken.contains("Más detalles") || spoken.contains("«Tipo»"))
        XCTAssertTrue(GuideTopic.nocuenta.instructions(voiceOver: false)[0].contains("Mantén el dedo"))
        for topic in GuideTopic.allCases where topic != .nocuenta {
            XCTAssertEqual(topic.instructions(voiceOver: false), topic.instructions(voiceOver: true))
        }
    }

    func testEverySceneHasStepsAndOneSpokenDescriptionInBothLanguages() throws {
        let english = try XCTUnwrap(Bundle.main.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:)))
        var texts = GuideTopic.walletHelp.flatMap { [$0.question, $0.answer] }
        for topic in GuideTopic.allCases {
            let lesson = topic.lesson
            texts += [lesson.group.title, lesson.title, topic.summary] + lesson.steps
            if let note = lesson.outside { texts.append(note) }
            XCTAssertNotNil(UIImage(systemName: lesson.icon), topic.rawValue)
            let title = lesson.title.key
            let translated = english.localizedString(forKey: title, value: nil, table: nil)
            XCTAssertEqual(GuideIndex.shared.results(for: title).first, topic, title)
            XCTAssertEqual(GuideIndex.shared.results(for: translated).first, topic, translated)
            let steps = topic.instructions(voiceOver: false)
            XCTAssertFalse(steps.isEmpty)
            let script = topic.demo(mini: false).beats
            XCTAssertFalse(script.isEmpty)
            for beat in script {
                XCTAssertTrue(steps.indices.contains(beat.step), topic.rawValue)
                XCTAssertGreaterThan(beat.rest, .zero)
            }
        }
        for text in texts {
            XCTAssertFalse(text.key.isEmpty)
            let translation = english.localizedString(forKey: text.key, value: "FALTA", table: nil)
            XCTAssertNotEqual(translation, "FALTA", text.key)
            XCTAssertFalse(translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.key)
        }
        XCTAssertEqual(GuideIndex.shared.results(for: "have my payments log themselves").first, .wallet)
    }

    /// Render only the example, without the panel, title or instructions.
    /// A script and a VoiceOver label alone must not pass for a drawing.
    func testEveryFinalFrameDrawsOnTheFoldedPhone() throws {
        for topic in GuideTopic.allCases {
            let end = topic.demo(mini: false).finalFrame
            XCTAssertGreaterThan(end, 0, topic.rawValue)
            for size in [DynamicTypeSize.large, .accessibility5] {
                let stage = GuideStage(topic: topic, frame: end, mini: false)
                    .environment(\.dynamicTypeSize, size)
                let renderer = ImageRenderer(content: stage)
                renderer.proposedSize = ProposedViewSize(width: 302, height: nil)
                let image = try XCTUnwrap(renderer.cgImage, topic.rawValue)
                let data = try XCTUnwrap(image.dataProvider?.data, topic.rawValue) as Data
                XCTAssertTrue(data.contains { $0 != 0 }, "\(topic) · \(size)")
                XCTAssertLessThanOrEqual(image.width, 302, "\(topic) · \(size)")
            }
        }
    }

    func testVisiblePreviewPlaysOnceAndReleasesTheNext() {
        let queue = GuidePreviews()
        queue.show(.wallet, visible: true)
        queue.show(.hoy, visible: true)
        XCTAssertEqual(queue.current, .wallet)
        queue.show(.wallet, visible: false)
        XCTAssertEqual(queue.current, .hoy)
        queue.finish(.hoy)
        XCTAssertNil(queue.current)
        queue.show(.hoy, visible: true)
        XCTAssertNil(queue.current)
    }

    func testCancelledMovieCannotAdvanceOrOverrideTheChosenStep() async {
        let player = GuidePlayback()
        let run = Task { try await player.play(GuideTopic.wallet.demo(mini: false).beats, mini: false) }
        run.cancel()
        _ = await run.result
        XCTAssertEqual(player.frame, 0)
        XCTAssertFalse(player.finished)
        player.jump(3, instruction: 2)
        XCTAssertEqual(player.frame, 3)
        XCTAssertEqual(player.step, 2)
        player.replay()
        XCTAssertEqual(player.frame, 0)
        XCTAssertNil(player.step)
        XCTAssertFalse(player.finished)
    }

    /// La guía empieza en el paso 1: no promete seguir donde iba. Una línea desde el 2026-12-22 (S6).
    func testWaitingDoesNotPromiseToResume() {
        XCTAssertFalse(CaptureCopy.waiting.contains("Toca para seguir"))
        XCTAssertTrue(CaptureCopy.waiting.contains("guía"))
    }

    /// En iOS 26 días sin pagos sin contacto no son un atajo roto: lo dice.
    func testQuietSaysWhatIOS26Catches() {
        if ShortcutsVersion.isIOS27 {
            XCTAssertTrue(CaptureCopy.quiet.contains("avisos de Wallet"))
        } else {
            XCTAssertTrue(CaptureCopy.quiet.contains("acercando el iPhone"))
            XCTAssertTrue(CaptureCopy.quiet.contains("en línea"))
        }
    }

    /// Las pruebas corren en español: ahí las capturas de la guía de iOS 27 coinciden.
    func testPhotosMatchSpanish() {
        XCTAssertTrue(GuideFrame.photosMatchLanguage)
    }
}
