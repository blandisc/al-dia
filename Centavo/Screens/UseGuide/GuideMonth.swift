import CentavoCore
import SwiftUI

extension GuideStage {
    static let spent = [108, 181, 0, 142, 237, 77, 165, 310, 52, 206, 116, 65]
    static func day(_ number: Int) -> Date {
        Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 10, day: number)) ?? .distantPast
    }

    func ticket(today: Int = 12, paid: Int = 65, reserved: Set<Int> = [], share: CGFloat = 0,
                carry: Bool = false) -> some View {
        let days = (1...31).map { number in
            let amount = number < today ? Self.spent[number - 1] : number == today ? paid : 0
            let portion = carry && number == today + 1 ? 1 : share
            return MonthTicket.Day(spent: min(1, CGFloat(amount) / 258), share: number > today ? portion : 0,
                                   isMarked: reserved.contains(number), isOver: amount > 258, isAhead: number > today)
        }
        return MonthTicket(days: days, outlined: today)
    }

    @ViewBuilder var spending: some View {
        let paid = paidByHand ?? [0, 65, 205, 415][frame]
        let left = Self.whole(Decimal(5161 - paid))
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            figure(258 - paid)
            Text("Quedan \(left) de $8,000 · 20 días").font(.ticket(.footnote)).foregroundStyle(Theme.muted)
            ticket(paid: paid)
        }
        if !mini {
            Text("Paga algo y mírala").ticketCaption()
            options(["Cafetería $65", "Mercado $140", "Taquería $210"], selected: paid == 0 ? nil : frame - 1, targets: [1, 2, 3]) { index in
                paidByHand = paid + [65, 140, 210][index]
                jump(index + 1)
            }
        }
    }

    @ViewBuilder var budget: some View {
        let amount = [8000, 5000, 12000, 8000][frame]
        let daily = Self.whole(Decimal(amount / 31))
        figure(amount, "Cada mes · MXN")
        Text("\(Self.whole(Decimal(amount))) al mes · \(daily) por día").font(.ticket(.footnote))
        ticket(today: 1, paid: 0, share: CGFloat(amount) / 12000)
        options(["$5,000", "$8,000", "$12,000"], selected: [1, 0, 2, 1][frame], targets: [1, 3, 2])
    }

    @ViewBuilder var leftover: some View {
        let spread = frame == 1
        options(["Se acumula", "Se reparte"], selected: spread ? 1 : 0, targets: [2, 1])
        figure(spread ? 262 : 335, "Mañana puedes gastar")
        if spread { Text("Hoy te sobran $77. Cada día que queda sube $4.") }
        else { Text("Hoy te sobran $77. Mañana sube $77.") }
        ticket(paid: 181, share: spread ? 262 / 516 : 258 / 516, carry: !spread)
    }

    @ViewBuilder var breakdown: some View {
        let pace = BudgetPace(budget: 8000, spent: 2862, spentToday: 65, on: Self.day(12),
                              calendar: Calendar(identifier: .gregorian))
        if let pace { figure(NSDecimalNumber(decimal: pace.dailyAllowance).intValue) }
        ticket()
        AdaptiveStack {
            Text("Boleto").foregroundStyle(Theme.brass)
            Text("Calendario").foregroundStyle(Theme.muted)
            Spacer(minLength: Theme.Space.none)
            Button { jump(frame == 0 ? 1 : 0) } label: {
                HStack(spacing: Theme.Space.xxs) { Text("ver cuenta"); RowChevron(.folds(frame > 0)) }
            }.buttonStyle(.tapTarget).guideTouch(touch == 1)
        }.font(.ticket(.footnote))
        if frame > 0, let pace {
            // Just the four lines that explain today's figure in MonthSum.
            let sum = pace.sum
            VStack(spacing: Theme.Space.xxs) {
                calculation("= Por día", sum.perDay)
                calculation("+ Sobró de otros días", sum.carriedOver)
                calculation("− Gastado hoy", sum.variableToday)
                Perforation()
                calculation("= Hoy puedes gastar", pace.dailyAllowance).foregroundStyle(Theme.brass)
            }
            .font(.ticket(.footnote))
            .modifier(GuideArrival(animate: playing))
        }
    }

    private func calculation(_ title: LocalizedStringResource, _ amount: Decimal) -> some View {
        AdaptiveStack {
            Text(title)
            Spacer(minLength: Theme.Space.none)
            Text(Self.whole(amount)).monospacedDigit().fixedSize()
        }
    }

    @ViewBuilder var categories: some View {
        let style: WhereItGoesStyle = topic == .categorias ? .bar : frame == 1 ? .mosaic : frame == 2 ? .hidden : .bar
        let shares = Self.shares
        let selection = topic == .categorias && frame == 1 ? shares[2] : chosenShare
        if topic == .vercomo {
            options(["Lista", "Mosaico", "Mínima"], selected: frame % 3, targets: [3, 1, 2])
        }
        if style != .hidden {
            WhereItGoes(shares: shares, style: style, money: Self.whole, selected: selection,
                        onSelect: { share in
                            chosenShare = share
                            jump(topic == .categorias ? 2 : frame)
                        }, showsAll: $showAllCategories, month: Self.day(1))
                .environment(\.guideCategoryTouch, topic == .categorias && touch == 1)
        } else {
            ticket()
        }
        if !mini && topic == .categorias {
            Perforation()
            switch selection?.category {
            case "Despensa":
                payment("Mercado", 640, "Despensa")
                payment("Frutería", 500, "Despensa")
            case "Comida":
                payment("Taquería", 418, "Comida")
                payment("Fonda", 362, "Comida")
            case "Café":
                payment("Cafetería", 225, "Café")
                payment("Panadería", 197, "Café")
            case "Transporte":
                payment("Taxi", 292, "Transporte")
                payment("Gasolina", 228, "Transporte")
            default:
                payment("Cafetería", 225, "Café")
                payment("Mercado", 640, "Despensa")
            }
        }
    }

    static var shares: [CategoryShare] {
        let values = [("Despensa", 1140), ("Comida", 780), ("Transporte", 520), ("Café", 422)]
        return values.map { CategoryShare(category: $0.0, share: Double($0.1) / 2862, amount: Decimal($0.1)) }
    }

    private static let dates: MonthCalendar = {
        let amounts = spent.enumerated().map { ExpenseAmount(value: Decimal($0.element), date: day($0.offset + 1)) }
        return MonthCalendar.make(amounts, inMonthOf: day(1), primary: pesos, today: day(12))
    }()

    @ViewBuilder var calendar: some View {
        let day = frame == 2 ? 8 : pickedDay
        if !mini { options(["Boleto", "Calendario"], selected: frame == 0 ? 0 : 1, targets: [0, 1]) }
        if mini {
            CalendarPage(model: Self.dates, month: Self.day(1), overDays: [8], charges: Self.charges)
        } else if frame == 0 {
            ticket()
        } else {
            let columns = CGFloat(Self.dates.weekdaySymbols.count)
            let weekWidth = columns * Theme.Size.tapTarget + (columns - 1) * Theme.Space.xxs
            let page = CalendarPage(model: Self.dates, month: Self.day(1), overDays: [8], selectedDay: day,
                                    onSelectDay: { pickedDay = $0; jump(1) })
                .frame(minWidth: weekWidth)
                .environment(\.guideDayTouch, touch == 2 ? 8 : nil)
            ViewThatFits(in: .horizontal) {
                page
                ScrollView(.horizontal) { page }
            }
            .padding(.horizontal, -Theme.Space.l)
            if let day, Self.spent.indices.contains(day - 1) {
                let amount = Self.spent[day - 1]
                Text(Self.day(day), format: .dateTime.day().month()).ticketCaption()
                if day == 8 {
                    gym
                } else if amount == 0 {
                    Text("Sin gastos").foregroundStyle(Theme.muted)
                } else {
                    payment("Taquería", amount * 3 / 5, "Comida")
                    payment("Taxi", amount - amount * 3 / 5, "Transporte")
                }
            }
        }
    }

    static let charges: [Int: [ChargeItem]] = {
        let rows: [(Int, LocalizedStringResource, String, Decimal, Int)] = [
            (8, "Gimnasio", "dumbbell", 310, 3), (15, "Luz", "bolt", 620, 5), (20, "Renta", "house", 1860, 7)
        ]
        var result = [Int: [ChargeItem]]()
        for (number, name, icon, amount, color) in rows {
            result[number] = [ChargeItem(id: String(number), source: .plan(UUID()), name: String(localized: name),
                                         icon: icon, color: color, date: day(number), amount: amount, currency: pesos,
                                         isEstimated: number == 15, status: number == 8 ? .paid : .next,
                                         isPending: number > 12, ruleText: String(localized: "Cada mes"))]
        }
        return result
    }()

    @ViewBuilder var months: some View {
        let names: [LocalizedStringResource] = ["octubre", "septiembre", "agosto"]
        let selected = frame == 4 ? 2 : frame == 1 ? 1 : 0
        AdaptiveStack(spacing: Theme.Space.m) {
            Button("Mes anterior", systemImage: "chevron.left") { jump(selected == 0 ? 1 : 4) }
                .buttonStyle(.tapTarget)
                .disabled(selected == 2)
                .guideTouch(touch == 1 || touch == 3)
                .onLongPressGesture { jump(3) }
            Button("Mes siguiente", systemImage: "chevron.right") { jump(selected == 2 ? 1 : 2) }
                .buttonStyle(.tapTarget).disabled(selected == 0).guideTouch(touch == 2)
            Text(names[selected]).font(.ticket(.headline))
        }.labelStyle(.iconOnly)
        if frame == 3 {
            options(names, selected: selected, targets: [2, 1, 4])
        } else if selected == 0 { figure(2862, "Llevas este mes") }
        else { figure(selected == 1 ? 7640 : 8210, "Gastaste") }
        ticket()
    }

    var scrub: some View {
        let inputs: [MonthCode.DayInput] = (0..<31).map { index in
            let amount = Decimal(index < Self.spent.count ? Self.spent[index] : 0)
            return MonthCode.DayInput(total: amount, variable: amount, payments: amount > 0 ? index % 3 + 1 : 0)
        }
        let code = MonthCode(days: inputs, today: 12, limitPerDay: 258)
        let entrance = Entrance()
        entrance.todayBreathed = true
        entrance.codeShown = true
        let selected = pickedDay ?? [12, 12, 11, 10, 9, 8][frame]
        return MonthCodeView(code: code, selectedDay: selected,
                             onSelectDay: { pickedDay = $0; jump(frame) },
                             onScrubbing: { if $0 { jump(frame) } },
                             wholeMoney: Self.whole, month: Self.day(1), entrance: entrance,
                             showGuideFinger: playing && frame > 0)
            // MonthCodeView normally animates the entire day card internally.
            // Only the finger should travel when the day changes here.
            .transaction { transaction in
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
    }
}

/// Measured in the illustration's text size, including at AX5.
struct GuideDayTouch: View {
    let selected: Int
    let count: Int
    @ScaledMetric(relativeTo: .body) private var height = Theme.Size.monthCode

    var body: some View {
        GeometryReader { proxy in
            let gap = Theme.Size.monthBarCellGap
            let step = (proxy.size.width + gap) / CGFloat(count)
            GuideFinger()
                .position(x: (CGFloat(selected) - 0.5) * step - gap / 2, y: height / 2)
                .animation(Theme.Motion.quick, value: selected)
        }.allowsHitTesting(false)
    }
}

extension EnvironmentValues {
    @Entry var guideCategoryTouch = false
    @Entry var guideDayTouch: Int?
}
