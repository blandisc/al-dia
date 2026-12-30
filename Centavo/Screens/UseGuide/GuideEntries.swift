import CentavoCore
import SwiftUI

extension GuideStage {
    @ViewBuilder var wallet: some View {
        if mini {
            // Measure both alternatives. Taxi always starts below the taller
            // one, including a notification that wraps in the other language.
            ZStack(alignment: .leading) {
                if frame == 0 { notice() } else { notice().hidden() }
                if frame > 0 { deposit } else { payment("Cafetería", 65, "Café").hidden() }
            }
            payment("Taxi", 92, "Transporte")
        } else if let steps = topic.setupSteps, steps.indices.contains(frame) {
            if frame == steps.count - 1 {
                // The last manual step has no photo. It asks for a purchase.
                if let tap = steps[frame].taps.first { Text(tap) }
                action("Pagar un café", steps.count, icon: "cup.and.saucer")
            } else {
                setup(steps[frame])
            }
        } else if frame >= (topic.setupSteps?.count ?? 5) {
            notice()
            if frame == topic.demo(mini: false).finalFrame {
                HStack(spacing: Theme.Space.s) {
                    Image(systemName: "arrow.down").frame(width: Theme.Size.rowTile)
                    Label("Llegó tu pago", systemImage: "checkmark.circle.fill")
                }.font(.ticket(.footnoteStrong)).foregroundStyle(Theme.good)
                deposit
            }
        } else {
            installation
        }
    }

    @ViewBuilder private func setup(_ step: GuideStep) -> some View {
        Text(step.title).font(.ticket(.headline))
        if case .frames(let frames) = step.scene, let first = frames.first {
            if GuideFrame.photosMatchLanguage {
                GuideFramePhoto(frame: first).frame(maxHeight: Theme.Size.stageArt)
            } else {
                Image(systemName: step.symbol).font(.ticket(.display)).foregroundStyle(Theme.brass)
            }
            Text(first.caption).font(.ticket(.footnote))
        } else {
            ShortcutsDrawing(scene: step.scene, isActive: false)
            if let tap = step.taps.first { Text(tap).font(.ticket(.footnote)) }
        }
    }

    private var deposit: some View {
        payment("Cafetería", 65, "Café").modifier(GuideArrival(animate: playing))
    }

    @ViewBuilder private var installation: some View {
        HStack(spacing: Theme.Space.m) {
            WalletGlyph().frame(width: Theme.Size.stepEmblem, height: Theme.Size.stepEmblem)
            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                if frame == 0 {
                    Text("Conecta Wallet").font(.ticket(.headline))
                    Text("El atajo ya viene armado.").font(.ticket(.footnote)).foregroundStyle(Theme.muted)
                } else {
                    // Shortcuts displays the bundled file's Spanish name in both languages.
                    Text(verbatim: "Registrar aviso de Wallet").font(.ticket(.bodyStrong))
                    if frame == 2 {
                        Text("Al recibir una notificación de Wallet").font(.ticket(.footnote)).foregroundStyle(Theme.muted)
                    }
                }
            }
        }
        Perforation()
        switch frame {
        case 0:
            action("Agregar a Atajos", 1, icon: "plus.square.on.square")
        case 1:
            AdaptiveStack(spacing: Theme.Space.s) {
                Label("Mensajes", systemImage: "message.fill").foregroundStyle(Theme.muted)
                action("Atajos", 2, icon: "square.2.layers.3d.fill")
                    .background(Theme.raised, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
            }
        case 2:
            action("Agregar atajo", 3, icon: "plus")
        default:
            Toggle(isOn: Binding(get: { frame == 4 }, set: { jump($0 ? 4 : 3) })) {
                if frame == 3 { Text("La automatización está apagada") }
                else { Text("La automatización está encendida") }
            }.tint(Theme.brass).frame(minHeight: Theme.Size.tapTarget).guideTouch(touch == 4)
            if frame == 4 {
                action("Pagar un café", 5, icon: "cup.and.saucer")
            }
        }
    }

    @ViewBuilder var editor: some View {
        let editing = topic == .editar
        let category = ["Comida", "Café", "Despensa"][categoryChoice]
        let choose = editing ? 3 : 5
        let save = choose + 1
        if (1...choose).contains(frame) {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                if editing { Text("Editar gasto").ticketCaption() }
                else { Text("Nuevo gasto").ticketCaption() }
                editorFields(editing: editing)
                Perforation()
                options(["Comida", "Café", "Despensa"], selected: frame == choose ? categoryChoice : nil, targets: [choose, 0, 0]) { index in
                    categoryChoice = index
                    jump(choose)
                }
                action("Guardar", save).disabled(!editing && frame == 1)
            }
        } else {
            HStack {
                Text("Hoy").ticketCaption()
                if !editing {
                    Spacer()
                    Button("Anotar gasto", systemImage: "plus") { jump(1) }
                        .labelStyle(.iconOnly).buttonStyle(.tapTarget).guideTouch(touch == 1)
                }
            }
            if editing {
                Button { jump(1) } label: {
                    if frame == 0 {
                        ExpenseRowLayout(name: String("REST 4471 CTRO"), tile: CategoryIconTile(icon: "tag", color: Theme.muted)) {
                            ExpenseMetaText("Elegir categoría")
                        } amount: { Text(verbatim: "$118.00") }
                    } else { payment("Taquería", 118, category) }
                }.buttonStyle(.tapTarget).guideTouch(touch == 1)
                if frame == 5 {
                    Text("El siguiente que llega").ticketCaption()
                    payment("Taquería", 92, category).modifier(GuideArrival(animate: playing))
                }
            } else {
                if frame == save {
                    payment("Panadería", 45, category).modifier(GuideArrival(animate: playing))
                }
                payment("Taxi", 92, "Transporte")
            }
        }
    }

    @ViewBuilder private func editorFields(editing: Bool) -> some View {
        if editing {
            Text(verbatim: "$118").font(.ticket(.display))
            Button { jump(2) } label: {
                Text(frame == 1 ? "REST 4471 CTRO" : String(localized: "Taquería"))
                    .contentTransition(.identity)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(.tapTarget).guideTouch(touch == 2)
        } else {
            Button { jump(4) } label: {
                HStack(spacing: Theme.Space.xxs) {
                    Text(verbatim: frame == 1 ? "$0" : frame == 2 ? "$4" : "$45")
                        .font(.ticket(.display)).contentTransition(.identity)
                    if frame <= 3 {
                        Rectangle().fill(Theme.brass).frame(width: Theme.Stroke.strong, height: Theme.Size.rowTile)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(.tapTarget).guideTouch(touch == 2)
            if frame < 4 { Text("Comercio").foregroundStyle(Theme.muted) } else { Text("Panadería") }
        }
    }

    @ViewBuilder var speech: some View {
        HStack(alignment: .top, spacing: Theme.Space.s) {
            Image(systemName: "waveform.circle.fill").font(.ticket(.display)).foregroundStyle(Theme.brass)
            if topic == .frase {
                if frame == 0 { Text("Oye Siri…") }
                else if frame == 1 { Text("¿Qué gastaste?") }
                else { Text("230 de tacos ayer, en efectivo") }
            } else {
                switch frame {
                case 1: Text("¿Qué gastaste?")
                case 2: Text("Anotado: $45.00 en Panadería, con efectivo.")
                case 3: Text("Oye Siri…")
                case 4: Text("Hoy puedes gastar $193.")
                default: Text("Oye Siri…")
                }
            }
        }
        Perforation()
        if topic == .frase {
            if frame == 0 { action("Anota esto en Spendiem", 1) }
            else if frame == 1 { action("230 de tacos ayer, en efectivo", 2) }
            else { row("Tacos", "Ayer · Efectivo", "$230.00", icon: "fork.knife", color: Theme.categories[1]) }
        } else {
            action("Anotar gasto en Spendiem", 2).guideTouch(touch == 1)
            action("Cuánto puedo gastar hoy en Spendiem", 4).guideTouch(touch == 3)
        }
    }

    @ViewBuilder var refund: some View {
        figure(frame == 0 ? 2862 : 2382, "Llevas este mes")
        row("Lámpara", "Hogar", frame == 0 ? "$240.00" : "−$240.00", icon: "house", color: Theme.categories[7])
        Perforation()
        Text("Tipo").ticketCaption()
        options(["Gasto", "Devolución"], selected: frame, targets: [0, 1])
    }

    @ViewBuilder var swipe: some View {
        let stop = topic == .dejar
        let swiping = touch == 1
        let swipeSpace = frame == 0 ? Theme.Size.rowTile : Theme.Space.none
        let verb: LocalizedStringResource = stop ? "Dejar de repetir" : "Borrar"
        if stop { Text("Se repiten").ticketCaption() } else { Text("Hoy").ticketCaption() }
        if frame != 3 {
            AdaptiveStack(spacing: Theme.Space.s, stackedSpacing: Theme.Space.s) {
                Group {
                    if frame == 1 {
                        // The action takes a column. Stack the amount under
                        // the name so even “Coffee shop” stays whole.
                        HStack(spacing: Theme.Space.s) {
                            CategoryIconTile(icon: stop ? "dumbbell" : "cup.and.saucer",
                                             color: Theme.categories[stop ? 3 : 6])
                            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                                Text(stop ? String(localized: "Gimnasio") : String(localized: "Cafetería")).rowName()
                                Text(verbatim: stop ? "$310" : "$65.00").font(.ticket(.headline))
                            }
                        }
                    } else if stop { gym } else { payment("Cafetería", 65, "Café") }
                }.frame(maxWidth: .infinity, alignment: .leading)
                if frame == 1 {
                    Button { jump(2) } label: {
                        Text(verb).font(.ticket(.footnoteStrong)).foregroundStyle(Theme.onBrass)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, Theme.Space.xxs)
                            .frame(width: typeSize.isAccessibilitySize ? nil : Theme.Size.swipeButton)
                            .frame(maxWidth: typeSize.isAccessibilitySize ? .infinity : nil, minHeight: Theme.Size.tallRow)
                            .background(Theme.danger, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
                    }.buttonStyle(.plain).guideTouch(touch == 2)
                }
            }
            .padding(.bottom, swipeSpace)
            .contentShape(Rectangle())
            .overlay {
                GeometryReader { proxy in
                    GuideFinger()
                        .position(x: proxy.size.width * (swiping ? 1.0 / 4 : 3.0 / 4), y: proxy.size.height - Theme.Size.rowTile / 2)
                        .animation(swiping ? Theme.Motion.quick : nil, value: swiping)
                        .opacity(swiping ? Theme.Opacity.visible : Theme.Opacity.hidden)
                }.allowsHitTesting(false)
            }
            .gesture(SidewaysPan { distance, _ in jump(distance < 0 ? 1 : 0) })
        }
        if stop { rent } else { payment("Taxi", 92, "Transporte") }
        if frame == 2 {
            confirmation(stop: stop)
        } else if frame == 3 {
            if stop {
                Perforation()
                Text("Pagado").ticketCaption()
                row("Gimnasio", "Cada mes", "$310.00", icon: "dumbbell", color: Theme.categories[3])
            } else {
                let name = String(localized: "Cafetería")
                AdaptiveStack {
                    Text("Borraste \(name)").font(.ticket(.footnote))
                    Spacer(minLength: Theme.Space.none)
                    Button { jump(0) } label: { LinkActionLabel("Deshacer", fillsWidth: false) }
                        .buttonStyle(.plain)
                }
            }
        }
    }

    private func confirmation(stop: Bool) -> some View {
        VStack(spacing: Theme.Space.s) {
            if stop { Text("¿Dejar de repetir este cobro?") } else { Text("¿Borrar este gasto?") }
            AdaptiveStack {
                action("Conservar", 0)
                Button { jump(3) } label: {
                    if stop { Text("Dejar de repetir") } else { Text("Borrar") }
                }
                .font(.ticket(.bodyStrong)).foregroundStyle(Theme.danger).buttonStyle(.tapTarget).guideTouch(touch == 3)
            }
        }
        .padding(Theme.Space.s)
        .background(Theme.background, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
    }

    @ViewBuilder var menu: some View {
        let all = topic == .menu
        if !all { figure(frame >= 2 ? 193 : -1807) }
        Text("Hoy").ticketCaption()
        Group {
            if all { payment("Taquería", 118, frame >= 2 ? "Salidas" : "Comida") }
            else { payment("Pago de tarjeta", 2000, excluded: frame >= 2) }
        }
        .contentShape(Rectangle())
        .guideTouch(touch == 1 || touch == 3 && all)
        .onLongPressGesture { jump(all && frame >= 2 ? 3 : 1) }
        if frame == 1 || (all && frame == 3) {
            if all {
                action("Categoría", 2, icon: "tag")
                action("Anotar otra vez", 4, icon: "arrow.counterclockwise")
            } else { action("No cuenta", 2, icon: "nosign") }
        }
        if all && frame == 4 { payment("Taquería", 118, "Salidas") }
        payment("Cafetería", 65, "Café")
    }

    @ViewBuilder var duplicate: some View {
        Text("Hoy").ticketCaption()
        if frame != 3 {
            row("Cafetería", frame == 4 ? "Café" : "¿Repetida? · 9:42", "$65.00", icon: "cup.and.saucer", color: Theme.categories[6])
                .contentShape(Rectangle()).guideTouch(touch == 1).onLongPressGesture { jump(1) }
        }
        payment("Cafetería", 65, "Café")
        if frame == 1 {
            action("No es repetida", 4, icon: "checkmark.circle")
            action("Borrar gasto", 2, icon: "trash")
        }
        if frame == 2 { confirmation(stop: false) }
    }

    @ViewBuilder var report: some View {
        action("Algo no se anotó bien", frame == 0 ? 2 : 0, icon: "envelope").guideTouch(touch == 1)
        if frame > 0 {
            Perforation()
            Text("Spendiem: algo no se anotó bien").font(.ticket(.bodyStrong))
            Text("Cuéntanos qué pasó.").foregroundStyle(Theme.muted)
            if frame == 2 {
                VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                    Text("Tus montos")
                    Text("Tus comercios")
                    Text("Tus tarjetas")
                }.strikethrough().font(.ticket(.footnote))
            }
        }
    }

    @ViewBuilder var search: some View {
        let only = topic == .nocuentan
        let queries: [LocalizedStringResource] = only ? ["No cuentan"] : ["Taxi", "septiembre", "más de 400"]
        Button { jump(frame == 0 ? 1 : 0) } label: {
            HStack(spacing: Theme.Space.s) {
                Image(systemName: "magnifyingglass")
                if frame == 0 || (!only && frame == 1) { Text("Comercio, mes o monto…").foregroundStyle(Theme.muted) }
                else { Text(queries[only ? 0 : frame - 2]) }
            }.font(.ticket(.footnote)).frame(maxWidth: .infinity, alignment: .leading)
        }.buttonStyle(.tapTarget)
        .guideTouch(!only && touch == 1)
        if only || frame > 0 {
            options(queries, selected: only ? frame - 1 : frame - 2, targets: only ? [1] : [2, 3, 4])
        }
        if only && frame > 0 {
            payment("Pago de tarjeta", 2000, excluded: true)
            payment("Traspaso", 500, excluded: true)
        } else {
            if frame <= 3 { payment("Taxi", 292, "Transporte") }
            if frame < 2 || frame == 4 { payment("Mercado", 640, "Despensa") }
            if frame >= 3 { payment("Taquería", 418, "Comida") }
        }
    }
}
