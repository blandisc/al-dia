import CentavoCore
import SwiftUI

/// Draw over the two bars as well as the list. The scroll positions, bar
/// insets, original text measurements and carousel never change owners.
struct PurchaseLayer: ViewModifier {
    let session: PurchaseSession
    let currency: String
    let fold: CGFloat?
    let available: Bool
    let quiet: Bool
    let record: () -> Void
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    private struct Eligibility: Equatable {
        let available: Bool
        let quiet: Bool
    }

    func body(content: Content) -> some View {
        let ready = available && phase == .active && session.pace != nil
            && !session.figure.isEmpty && !session.hero.isEmpty
        let clear = quiet && !session.hasWarning && !session.scrolled && !session.ledgerScrolled
        let eligibility = Eligibility(available: ready && !session.open, quiet: clear)
        content
            .accessibilityHidden(voiceOver && session.presented && available)
            .overlay {
                Group {
                    if session.presented, let pace = session.pace {
                        PurchaseEditor(session: session, pace: pace, currency: currency, fold: fold,
                                       announce: available, record: record)
                            .transition(.identity)
                    } else if session.hint && ready && clear {
                        GeometryReader { proxy in
                            let origin = proxy.frame(in: .global).origin
                            Text("¿Y si compro esto? Toca la cifra")
                                .font(.ticket(.callout))
                                .foregroundStyle(Theme.brass)
                                .lineLimit(2)
                                .minimumScaleFactor(Theme.MinimumScale.figure)
                                .frame(width: session.hero.width, height: session.lineHeight, alignment: .topLeading)
                                .offset(x: session.hero.minX - origin.x, y: session.lineY - origin.y)
                                .accessibilityIdentifier("compra-aviso")
                        }
                        .allowsHitTesting(false)
                        .transition(.opacity)
                    }
                }
                .animation(session.hint ? Theme.Purchase.arrive : Theme.Purchase.leave, value: session.hint)
            }
            .task(id: eligibility) { await session.teach(available: eligibility.available, quiet: eligibility.quiet) }
    }
}

private extension PurchaseSession {
    var lineY: CGFloat { figure.maxY + Theme.Space.xxs }
    var lineHeight: CGFloat { max(hero.maxY - lineY, Theme.Space.xl) + Theme.Space.s }
}

private struct PurchaseEditor: View {
    let session: PurchaseSession
    let pace: BudgetPace
    let currency: String
    let fold: CGFloat?
    let announce: Bool
    let record: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false
    @State private var padHeight: CGFloat = 0
    private var visible: Bool { appeared && session.open }

    private func dismiss() { session.close(animated: true, still: still) }

    private var still: Bool { MotionPolicy.isStill(reduceMotion: reduceMotion) }

    var body: some View {
        GeometryReader { box in
            let origin = box.frame(in: .global).origin
            let hero = session.hero.offsetBy(dx: -origin.x, dy: -origin.y)
            let figure = session.figure.offsetBy(dx: -origin.x, dy: -origin.y)
            let end = session.grid.maxY - origin.y
            let padRoom = fold == nil ? box.size.height - end : box.size.height
            let dx = fold ?? 0
            let width = box.size.width - dx
            let inBar = !session.name.isEmpty && session.name.maxY <= origin.y
            ZStack(alignment: .topLeading) {
                Color.clear.contentShape(Rectangle())
                    .onTapGesture(coordinateSpace: .local) { point in
                        if !session.open, figure.contains(point) { session.start() }
                    }
                // The bar stays in place under this layer. On top, its buttons would show behind «Cerrar»;
                // on the side (iPhone Duo) they only dim, as in the approved design; above it, nothing is covered.
                if inBar {
                    EmptyView()
                } else if box.safeAreaInsets.trailing < Theme.Size.tapTarget {
                    Theme.background.frame(height: Theme.Size.tallRow)
                        .opacity(visible ? Theme.Opacity.visible : Theme.Opacity.hidden)
                        .animation(Theme.Purchase.cross, value: visible)
                } else {
                    Theme.background.opacity(visible ? Theme.Purchase.aside : Theme.Opacity.hidden)
                        .frame(width: box.safeAreaInsets.trailing)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .offset(x: box.safeAreaInsets.trailing)
                        .ignoresSafeArea(edges: .vertical)
                        .animation(Theme.Purchase.cross, value: visible)
                        .allowsHitTesting(false)
                }
                PurchaseField(session: session, pace: pace, currency: currency, hero: hero,
                              figure: figure, floor: fold == nil && padHeight > 0 ? box.size.height - padHeight : nil,
                              visible: visible, still: still, announce: announce)
                if !inBar {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(Theme.Symbol.regular)
                            .foregroundStyle(Theme.brass)
                            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                            .frame(width: Theme.Size.tapTarget, height: Theme.Size.tapTarget)
                            .background(Theme.raised, in: Circle())
                    }
                    .buttonStyle(.tapTarget)
                    .accessibilityLabel("Cerrar")
                    .accessibilityIdentifier("compra-cerrar")
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, Theme.Space.screen)
                    // With the bar on the side there is no row above: level with «spendiem.», never against the edge.
                    .padding(.top, box.safeAreaInsets.trailing < Theme.Size.tapTarget ? Theme.Space.none : Theme.Purchase.closeBeside)
                }
                PurchasePad(session: session, split: fold != nil, room: padRoom,
                            height: box.size.height + box.safeAreaInsets.top + box.safeAreaInsets.bottom,
                            record: record)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { padHeight = $0 }
                    .frame(width: width)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .offset(x: dx)
                    .offset(y: visible || still ? Theme.Space.none : box.size.height)
                    .opacity(visible || !still ? Theme.Opacity.visible : Theme.Opacity.hidden)
                    .animation(still ? Theme.Purchase.cross : Theme.Purchase.move, value: visible)
                    .allowsHitTesting(visible)
            }
            .simultaneousGesture(DragGesture().onEnded { drag in
                let distance = drag.translation
                if distance.width > Theme.Purchase.swipe && distance.width > abs(distance.height) {
                    dismiss()
                }
            })
            .accessibilityAction(.escape) { dismiss() }
            .accessibilityElement(children: .contain)
            .onChange(of: inBar && session.open, initial: true) { _, now in session.closesInBar = now }
            .onDisappear { session.closesInBar = false }
        }
        .onAppear { appeared = true }
    }
}

private struct PurchaseField: View {
    let session: PurchaseSession
    let pace: BudgetPace
    let currency: String
    let hero: CGRect
    let figure: CGRect
    /// Where the keypad starts, when it sits below the answer.
    let floor: CGFloat?
    let visible: Bool
    let still: Bool
    let announce: Bool
    @State private var answer: CGFloat = 0
    @ScaledMetric(relativeTo: .largeTitle) private var full = TicketStyle.hero.size
    @ScaledMetric(relativeTo: .callout) private var small = TicketStyle.callout.size

    private var balance: Decimal {
        if pace.isOverspent { return -pace.overspentShown }
        if let fixed = pace.fixedOverBudgetShown { return -fixed }
        return pace.dailyAllowance
    }

    private var formatted: String {
        balance.magnitude.formatted(currencyStyle(currency).precision(.fractionLength(0)))
    }

    private var symbol: String { String(formatted.prefix(while: { !$0.isNumber })) }

    var body: some View {
        let compact = hero.minY < Theme.Size.tapTarget
        let y = compact ? max(figure.midY, Theme.Space.xl + figure.height / 2) : figure.midY
        let line = y + figure.height / 2 + Theme.Space.xxs
        let width = hero.width
        let cost = session.price
        let size = min(full, (figure.width - Theme.Space.outset) / CGFloat(max(1, formatted.count)) / TicketFont.advance
                        - Theme.Tracking.hero / TicketFont.advance)
        let prefix = CGFloat(symbol.count) * (size * TicketFont.advance + Theme.Tracking.hero)
        let room = max(Theme.Size.tapTarget, width - prefix)
        let fit = min(size, room / (CGFloat(max(1, cost.text.count)) * TicketFont.advance))
        let now = balance < 0 ? String(localized: "Ya te pasaste por \(formatted)") :
            String(localized: "Ahora puedes gastar \(formatted)")
        let captionWidth = width - (compact ? Theme.Size.tallRow : 0)
        let captionSize = min(small, captionWidth / (CGFloat(now.count) * TicketFont.advance))
        let fieldTop = y - figure.height / 2
        // With large text the original title takes two lines: this one stays next to the amount.
        let captionLine = captionSize * TicketFont.lineHeight
        let top = compact ? Theme.Space.none : max(hero.minY, fieldTop - captionLine - Theme.Space.xxs)
        // With the largest text the answer takes two lines: everything rises so the keypad never covers it.
        let covered = floor.map { line + answer + Theme.Space.xs - $0 } ?? 0
        let lift = min(max(0, covered), max(0, top - hero.minY))
        let digits = String(formatted.dropFirst(symbol.count))
        let text = caption(now, digits: digits, size: captionSize)
        let startX = prefix + Theme.Space.outset
        let endX = CGFloat(text.offset) * captionSize * TicketFont.advance
        ZStack(alignment: .topLeading) {
            Text(text.title)
                .font(TicketFont.fixed(size: captionSize, weight: .regular))
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
                .offset(y: top)
                .accessibilityLabel(now)
                .opacity(visible ? Theme.Opacity.visible : Theme.Opacity.hidden)
                .animation(still ? Theme.Purchase.cross : Theme.Purchase.flight, value: visible)
            Text(verbatim: symbol)
                .font(TicketFont.fixed(size: size, weight: .medium))
                .tracking(Theme.Tracking.hero)
                .foregroundStyle(Theme.brass)
                .frame(height: figure.height)
                .offset(x: Theme.Space.outset, y: fieldTop)
                .accessibilityHidden(true)
            if !still {
                Text(verbatim: digits)
                    .font(TicketFont.fixed(size: size, weight: .medium))
                    .tracking(Theme.Tracking.hero)
                    .foregroundStyle(balance < 0 ? Theme.danger : Theme.brass)
                    .fixedSize()
                    .frame(height: figure.height)
                    .modifier(BalanceFlight(progress: visible ? 1 : 0, start: CGPoint(x: startX, y: y),
                                            end: CGPoint(x: endX, y: top + captionLine / 2),
                                            scale: captionSize / size, height: figure.height))
                    .animation(Theme.Purchase.phase, value: visible)
                    .accessibilityHidden(true)
            }
            price(cost, size: fit, width: room)
                .frame(width: room, height: figure.height, alignment: .leading)
                .offset(x: prefix, y: fieldTop)
                .opacity(visible ? Theme.Opacity.visible : Theme.Opacity.hidden)
                .animation(still ? Theme.Purchase.cross : Theme.Purchase.type, value: visible)
                .allowsHitTesting(false)
            if let quote = PurchaseQuote(pace: pace, current: true, price: cost.amount, typedCents: cost.typedCents),
               !cost.text.isEmpty {
                PurchaseResult(quote: quote, currency: currency, price: cost.amount, width: width,
                               height: session.lineHeight, still: still, announce: announce && visible) { answer = $0 }
                    .offset(y: line)
                    .opacity(visible ? Theme.Opacity.visible : Theme.Opacity.hidden)
                    .animation(still ? Theme.Purchase.cross : Theme.Purchase.roll, value: visible)
            }
        }
        .offset(x: hero.minX, y: visible ? -lift : Theme.Space.none)
        .animation(still ? Theme.Purchase.cross : Theme.Purchase.move, value: visible)
        .animation(still ? Theme.Purchase.cross : Theme.Purchase.type, value: lift)
        .allowsHitTesting(false)
    }

    /// Locate the destination in the translated sentence, even if words follow the amount.
    private func caption(_ now: String, digits: String, size: CGFloat) -> (title: AttributedString, offset: Int) {
        var title = AttributedString(now)
        if let whole = title.range(of: formatted) {
            title[whole].foregroundColor = balance < 0 ? Theme.danger : Theme.brass
            title[whole].font = TicketFont.fixed(size: size, weight: .medium)
        }
        guard let range = title.range(of: digits) else { return (title, 0) }
        let offset = title.characters.distance(from: title.startIndex, to: range.lowerBound)
        if !still { title[range].foregroundColor = .clear }
        return (title, offset)
    }

    private func price(_ cost: PurchasePrice, size: CGFloat, width: CGFloat) -> some View {
        let empty = cost.text.isEmpty
        let placeholder = String(localized: "Precio")
        let fontSize = empty ? min(size, width / (CGFloat(placeholder.count) * TicketFont.advance)) : size
        return Text(verbatim: empty ? placeholder : cost.text)
            .font(TicketFont.fixed(size: fontSize, weight: .medium))
            .monospacedDigit()
            .lineLimit(1)
            .foregroundStyle(empty ? Theme.muted : Theme.ink)
            .contentTransition(still ? .opacity : .numericText(value: NSDecimalNumber(decimal: cost.amount).doubleValue))
            .animation(still ? Theme.Purchase.cross : Theme.Purchase.type, value: cost.text)
            .frame(width: width, alignment: .leading)
            .background(alignment: .bottom) {
                // The comma hangs below the figures: the line opens around it instead of crossing it.
                PriceLine(commas: empty ? [] : cost.text.enumerated().filter { $0.element == "," }.map(\.offset),
                          cell: fontSize * TicketFont.advance)
                    .fill(Theme.brass).frame(height: Theme.Stroke.hairline)
                    .offset(y: Theme.Space.heroTrim)
            }
            .accessibilityLabel(Text(verbatim: placeholder))
            .accessibilityValue(cost.text)
            .accessibilityIdentifier("compra-precio")
    }
}

/// The line under the price, open where a comma crosses it.
private struct PriceLine: Shape {
    let commas: [Int]
    let cell: CGFloat

    private func piece(_ from: CGFloat, _ to: CGFloat, in rect: CGRect) -> CGRect {
        CGRect(origin: CGPoint(x: from, y: rect.minY), size: CGSize(width: max(.zero, to - from), height: rect.height))
    }

    func path(in rect: CGRect) -> Path {
        let air = cell * Theme.Purchase.commaAir
        var path = Path(), from = rect.minX
        for place in commas {
            let middle = (CGFloat(place) + 0.5) * cell
            path.addRect(piece(from, middle - air, in: rect))
            from = middle + air
        }
        path.addRect(piece(from, rect.maxX, in: rect))
        return path
    }
}

/// The paths in move() run on one reversible phase. A second tap while closing
/// retargets SwiftUI's presentation value without resetting the digit positions.
private struct BalanceFlight: ViewModifier, Animatable {
    var progress: CGFloat
    let start: CGPoint
    let end: CGPoint
    let scale: CGFloat
    let height: CGFloat

    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    private func step(_ a: CGFloat, _ b: CGFloat) -> CGFloat {
        let t = min(1, max(0, (progress - a) / (b - a)))
        return t * t * (3 - 2 * t)
    }

    func body(content: Content) -> some View {
        let shrink = step(0.12, 0.45)
        let flight = step(0.17, 0.64)
        let x = start.x + (end.x - start.x) * flight
        let y = start.y + (end.y - start.y) * shrink - height / 2
        let factor = 1 + (scale - 1) * shrink
        content.scaleEffect(factor, anchor: .leading).offset(x: x, y: y)
    }
}
