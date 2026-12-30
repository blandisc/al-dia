import Foundation
import Testing
@testable import CentavoCore

struct GuideTests {
    @Test func indexAndNextFollowTheSameOrder() {
        let order = """
        hoy presupuesto sobra cuenta wallet mano siri devolucion editar borrar nocuenta repetida reportar
        categorias calendario meses buscar cobro formas verificar aviso juntar dejar tarjetas ocultar moneda
        widget bloqueo respaldo donde csv dedo menu frase vercomo nocuentan lugar accion
        """.split(whereSeparator: \.isWhitespace).map(String.init)
        let topics = GuideGroup.allCases.flatMap(\.topics)
        #expect(topics.map(\.rawValue) == order)
        #expect(GuideTopic.allCases == topics)
        #expect(Set(topics).count == 38)
        for (topic, next) in zip(topics, topics.dropFirst()) {
            #expect(topic.next == (next == .dedo ? nil : next))
        }
        #expect(GuideTopic.accion.next == nil)
        #expect(GuideGroup.allCases.compactMap(\.preview) == [.hoy, .borrar, .categorias, .cobro, .tarjetas, .widget, .respaldo, .dedo])
    }

    @Test func everyTopicHasItsExpectedDestination() throws {
        let routes: [(GuideDestination, [GuideTopic])] = [
            (.home, [.hoy, .cuenta, .editar, .borrar, .nocuenta, .repetida, .categorias, .meses, .dedo, .menu, .vercomo]),
            (.calendar, [.calendario, .juntar]), (.budget, [.presupuesto, .sobra]),
            (.expense, [.mano, .devolucion]), (.wallet, [.wallet]), (.search, [.buscar, .nocuentan]),
            (.charges, [.cobro, .formas, .verificar, .aviso, .dejar]), (.catalogs, [.tarjetas, .ocultar]),
            (.settings, [.reportar, .moneda, .donde, .csv, .lugar]), (.backup, [.respaldo]),
            (.siri, [.siri, .frase]), (.homeScreen, [.widget]), (.lockScreen, [.bloqueo]), (.actionButton, [.accion])
        ]
        #expect(Set(routes.flatMap { $0.1 }) == Set(GuideTopic.allCases))
        for (destination, topics) in routes {
            for topic in topics {
                #expect(topic.lesson.destination == destination)
                let system: [GuideDestination] = [.siri, .homeScreen, .lockScreen, .actionButton]
                #expect((topic.lesson.outside != nil) == system.contains(destination))
            }
        }
    }

    @Test func everyLessonReachesItsDrawingAndTeachingFrame() throws {
        // Independent of the script length. A missing beat must not quietly
        // change what Reduce Motion shows, e.g. stop at Save before the receipt.
        let expected: [GuideTopic: (GuideDemo.Drawing, Int)] = [
            .hoy: (.spending, 3), .presupuesto: (.budget, 2), .sobra: (.leftover, 1), .cuenta: (.breakdown, 1),
            .wallet: (.wallet, 6), .mano: (.editor, 6), .siri: (.speech, 4), .devolucion: (.refund, 1),
            .editar: (.editor, 5), .borrar: (.swipe, 3), .nocuenta: (.menu, 2), .repetida: (.duplicate, 3),
            .reportar: (.report, 2), .categorias: (.categories, 1), .calendario: (.calendar, 2),
            .meses: (.months, 4), .buscar: (.search, 4), .cobro: (.addCharge, 2), .formas: (.ways, 4),
            .verificar: (.verify, 2), .aviso: (.reminder, 2), .juntar: (.group, 2), .dejar: (.swipe, 3),
            .tarjetas: (.cards, 2), .ocultar: (.hide, 2), .moneda: (.currency, 1), .widget: (.widget, 3),
            .bloqueo: (.lock, 2), .respaldo: (.backup, 2), .donde: (.cloud, 2), .csv: (.csv, 1),
            .dedo: (.scrub, 5), .menu: (.menu, 3), .frase: (.speech, 2), .vercomo: (.categories, 1),
            .nocuentan: (.search, 1), .lugar: (.location, 2), .accion: (.actionButton, 1)
        ]
        for topic in GuideTopic.allCases {
            let (drawing, end) = try #require(expected[topic])
            let demo = GuideDemo.lesson(topic)
            #expect(demo.drawing == drawing, "\(topic)")
            #expect(demo.finalFrame == end, "\(topic)")
            #expect(!demo.beats.isEmpty)
            for beat in demo.beats {
                #expect(topic.lesson.steps.indices.contains(beat.step))
                #expect(beat.rest > .zero)
            }
        }
        let manual = GuideDemo.lesson(.wallet, walletSteps: 8)
        #expect(manual.drawing == .wallet)
        #expect(manual.finalFrame == 9)
        #expect(manual.beats.allSatisfy { (0..<8).contains($0.step) })
    }

    @Test func beforeThereIsABudget() {
        for topic in GuideTopic.allCases {
            let route = topic.lesson.destination
            #expect(topic.destination(hasBudget: true, hasExpenses: false) == route)
            let needsBudget = topic == .hoy || topic == .cuenta
            #expect(topic.destination(hasBudget: false, hasExpenses: true) == (needsBudget ? .budget : route))
            let empty = needsBudget || route == .calendar
            #expect(topic.destination(hasBudget: false, hasExpenses: false) == (empty ? .budget : route))
        }
    }

    @Test func accentedWordsAndSynonyms() {
        let index = GuideIndex { _ in "" }
        for (query, topic) in [
            ("¿Cómo CONÉCTAR mi Wallet?", GuideTopic.wallet), ("automatizacion", .wallet),
            ("Apple Pay", .wallet), ("reembolso", .devolucion), ("tarjeta de crédito", .tarjetas),
            ("anotar en efectivo", .mano), ("notificacion anual", .aviso), ("duplicado", .repetida),
            ("hoja de calculo", .csv), ("backup", .respaldo), ("subscription gym", .cobro),
            ("delete expense", .borrar), ("no cuentan", .nocuentan), ("ubicación", .lugar),
            ("back up", .respaldo), ("widget bloqueo", .bloqueo), ("ver cuenta", .cuenta)
        ] {
            #expect(index.results(for: query).first == topic, "\(query)")
        }
        #expect(index.results(for: "   ") == GuideTopic.allCases)
        #expect(index.results(for: "el de la").isEmpty)
        #expect(index.results(for: "Wallet inexistente").isEmpty)
        #expect(index.results(for: "categoría") == index.results(for: "categoria"))
    }

    @Test func searchesEnglishTitlesStepsAndTroubleshootingEvenInSpanish() {
        let index = GuideIndex { key in
            switch key {
            case GuideTopic.cuenta.lesson.title.key: "Where does that figure come from?"
            case GuideTopic.dedo.lesson.steps[1].key: "Each day tells you how much and how many."
            case GuideTopic.walletHelp[1].answer.key: "Check your automation settings."
            default: ""
            }
        }
        #expect(index.results(for: "where figure").first == .cuenta)
        #expect(index.results(for: "day tells").first == .dedo)
        #expect(index.results(for: "automation settings").first == .wallet)
        #expect(index.results(for: "de dónde sale").first == .cuenta)
    }
}
