import CentavoCore
import SwiftUI

extension GuideStage {
    var gym: some View { charge(8) }
    var rent: some View { charge(20) }

    @ViewBuilder private func charge(_ day: Int) -> some View {
        if let item = Self.charges[day]?.first {
            ChargeRow(item: item, currency: Self.pesos, perforated: false, open: {})
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder var addCharge: some View {
        let days: Set<Int> = chosenCharges ?? (frame > 1 ? [8, 20] : frame == 1 ? [8] : [])
        let reserved = days.compactMap { Self.charges[$0]?.first?.amount }.reduce(Decimal.zero, +)
        // All sample charges are whole pesos. Converting a repeating
        // Decimal quotient with intValue can return zero.
        let value = (8000 - NSDecimalNumber(decimal: reserved).intValue) / 31
        figure(value)
        Text("\(Self.whole(reserved)) apartados para cobros").font(.ticket(.footnote))
        ticket(today: 1, paid: 0, reserved: days)
        Text("Agregar cobro").ticketCaption()
        AdaptiveStack {
            chargeTile("Gimnasio", "dumbbell", 3, day: 8, days: days, target: 1)
            chargeTile("Luz", "bolt", 5, day: 15, days: days, target: 0)
            chargeTile("Renta", "house", 7, day: 20, days: days, target: 2)
        }
    }

    private func chargeTile(_ name: LocalizedStringResource, _ icon: String, _ color: Int,
                            day: Int, days: Set<Int>, target: Int) -> some View {
        Button {
            chosenCharges = days.symmetricDifference([day])
            jump(frame)
        } label: {
            CategoryTile(name: name, icon: icon, color: Theme.categories[color], selected: days.contains(day), twoLines: true)
        }.buttonStyle(.tilePress).guideTouch(touch == target)
    }

    @ViewBuilder var ways: some View {
        option("Cuando llegue mi pago", "wallet.pass", frame == 1, 1)
        option("Solo, cada día 20", "calendar.badge.clock", frame == 2, 2)
        Perforation()
        switch frame {
        case 1: notice("Gimnasio", amount: 310)
        case 2: rent
        case 3:
            Text("¿Se cobró Gimnasio?")
            action("Anotar $310", 4, icon: "plus")
        case 4: gym
        default: Text("¿Cómo se anota?").ticketCaption()
        }
    }

    private func option(_ title: LocalizedStringResource, _ icon: String, _ selected: Bool, _ target: Int) -> some View {
        Button { jump(target) } label: {
            HStack(spacing: Theme.Space.s) {
                Image(systemName: icon).foregroundStyle(Theme.brass)
                Text(title).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: Theme.Space.none)
                if selected { Image(systemName: "checkmark").foregroundStyle(Theme.brass) }
            }
            .padding(.horizontal, Theme.Space.s)
            .frame(minHeight: Theme.Size.tallRow)
            .selectableCard(selected: selected)
            .contentShape(Rectangle())
        }.buttonStyle(.plain).guideTouch(touch == target)
    }

    @ViewBuilder var verify: some View {
        if frame == 0 {
            Text("¿Se cobró Gimnasio?").font(.ticket(.headline))
            action("Revisar", 1)
        } else if frame == 1 {
            Text("¿Fue este pago?").ticketCaption()
            row("Gimnasio", "Banco azul", "$310.00", icon: "dumbbell", color: Theme.categories[3])
            action("Es este", 2)
            action("Esta vez no se cobró", 3)
        } else if frame == 2 { gym }
        Perforation()
        charge(15)
        rent
    }

    @ViewBuilder var reminder: some View {
        if frame > 0 {
            PhoneNoticeCard(title: String(localized: "Mañana se cobra Gimnasio"),
                            words: String(localized: "$310, cada mes.")) { AppIconTile() }
                .modifier(GuideArrival(animate: playing))
        }
        row("Gimnasio", "Próximo cobro · 8 nov", "$310", icon: "dumbbell", color: Theme.categories[3])
        exampleSwitch("Avisarme antes")
        if frame == 2 { Text("El 7 nov te llega este aviso.").font(.ticket(.footnote)) }
    }

    func exampleSwitch(_ title: LocalizedStringResource) -> some View {
        Toggle(isOn: Binding(get: { frame > 0 }, set: { jump($0 ? 2 : 0) })) { Text(title) }
            .frame(minHeight: Theme.Size.tapTarget).tint(Theme.brass)
            .guideTouch(touch == 1)
    }

    @ViewBuilder var group: some View {
        row("Películas", "3 pagos de $129", "$129", icon: "play.rectangle", color: Theme.categories[4])
        if frame != 2 {
            if frame == 1 {
                ForEach([Self.day(8), Self.day(-22), Self.day(-53)], id: \.self) { date in
                    HStack {
                        Text(date, format: .dateTime.month().day())
                        Spacer()
                        Text(verbatim: "$129.00")
                    }.font(.ticket(.footnote))
                }
            }
            action("Juntar", frame + 1, icon: "rectangle.stack")
        } else {
            let next = (1...3).compactMap { Calendar.current.date(byAdding: .month, value: $0, to: Self.day(8)) }
            RepeatTimeline(start: Self.day(8), next: next, how: .payment, icon: "play.rectangle", color: Theme.categories[4])
        }
    }

    func tile(_ name: LocalizedStringResource, _ icon: String, _ color: Int, selected: Bool = false,
              hidden: Bool = false, star: Bool = false, target: Int) -> some View {
        Button { jump(target) } label: {
            CategoryTile(name: name, icon: icon, color: Theme.categories[color], selected: selected,
                         badge: hidden ? "eye.slash" : star ? "star.fill" : nil, dimmed: hidden, twoLines: true)
        }.buttonStyle(.tilePress).guideTouch(touch == target)
    }

    @ViewBuilder var cards: some View {
        let blue = mini ? frame == 1 : frame == 2
        let gray = frame == 3
        Text("Formas de pago").ticketCaption()
        AdaptiveStack {
            tile("Efectivo", "banknote", 7, star: !blue && !gray, target: 4)
            tile("Tarjeta azul", "creditcard", 2, star: blue, target: 2)
            if frame > 0 || mini {
                tile("Tarjeta gris", "creditcard", 4, star: gray, target: 3)
            } else {
                Button { jump(1) } label: {
                    CategoryTile(name: "Nueva", icon: "plus", isAction: true, twoLines: true)
                }.buttonStyle(.tilePress).guideTouch(touch == 1)
            }
        }
        if !mini {
            Perforation()
            Text("Con qué").ticketCaption()
            if blue { Text("Tarjeta azul") } else if gray { Text("Tarjeta gris") } else { Text("Efectivo") }
        }
    }

    @ViewBuilder var hide: some View {
        Text("Categorías").ticketCaption()
        let items = CategoryStyle.common.filter { ["Despensa", "Comida", "Café", "Transporte", "Salidas", "Hogar"].contains($0.name) }
        let excluded: Set<String> = hiddenNames ?? (frame == 2 ? ["Salidas", "Hogar"] : frame == 1 ? ["Salidas"] : [])
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Theme.Space.s), count: typeSize.isAccessibilitySize ? 1 : 3), spacing: Theme.Space.s) {
            ForEach(items, id: \.name) { item in
                let hidden = excluded.contains(item.name)
                Button {
                    hiddenNames = excluded.symmetricDifference([item.name])
                    jump(frame)
                } label: {
                    CategoryTile(name: CategoryStyle.shown(item.name), icon: item.icon, color: Theme.categories[item.color],
                                 badge: hidden ? "eye.slash" : nil, dimmed: hidden, twoLines: true)
                }
                .buttonStyle(.tilePress)
                .guideTouch((item.name == "Salidas" && touch == 1) || (item.name == "Hogar" && touch == 2))
            }
        }
        Text("Al anotar").ticketCaption()
        Text(items.filter { !excluded.contains($0.name) }.map { CategoryStyle.shown($0.name) }.joined(separator: " · "))
            .font(.ticket(.footnote))
    }

    @ViewBuilder var currency: some View {
        let usd = frame == 1
        figure(usd ? 20 : 2862, "Llevas este mes", currency: usd ? "USD" : Self.pesos)
        let other = usd ? "MX$2,862.00" : "USD 20.00"
        Text("Más \(other) en otra moneda").font(.ticket(.footnote))
        row("App de notas", "Suscripciones", usd ? "$20.00" : "USD 20.00", icon: "play.rectangle", color: Theme.categories[4])
        row("Cafetería", "Café", usd ? "MX$65.00" : "$65.00", icon: "cup.and.saucer", color: Theme.categories[6])
        options(["MXN", "USD"], selected: usd ? 1 : 0, targets: [2, 1])
    }
}
