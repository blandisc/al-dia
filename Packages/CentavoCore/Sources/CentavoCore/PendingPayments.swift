import Foundation

/// A Wallet payment the capture received and could not write down: its amount didn't read, or
/// the app couldn't open or save its expenses right then (2026-11-11, the map of states).
///
/// Kept outside the store, so it survives the store failing, until the person writes it down
/// or discards it. A payment that comes in right after it does not take it away.
public struct PendingPayment: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// The notice arrived without an amount that could be read.
        case unread
        /// It read, and the app couldn't open or save the expenses.
        case unsaved
    }

    public let id: UUID
    public let kind: Kind
    /// What the person sees: «Google», «$120 en Google».
    public let text: String
    public let date: Date
    /// What was read of a payment that couldn't be saved, to fill the sheet with.
    public var amount: String?
    public var merchant: String?
    public var card: String?
    /// The day the person said it was spent («230 de tacos el 30»), when it isn't the day it
    /// arrived. `date` stays the arrival, which orders the list and ages it out; the sheet
    /// starts on this day. Absent in what earlier versions kept.
    public var spentOn: Date?
    /// Only when known. Older notices were also used by Siri and must not become Wallet evidence.
    public var fromWallet: Bool?
    public var rawNotice: String?
    /// What the capture read, before any display formatting or later currency change.
    /// Keep cents as text like BackupExpense. LenientList's JSONSerialization round trip
    /// can turn a JSON number such as 19.95 into 19.949999999999999.
    private var capturedNumber: String?
    public var capturedValue: Decimal? {
        get { capturedNumber.flatMap(BackupNumber.value) }
        set { capturedNumber = newValue.map(BackupNumber.text) }
    }
    public var capturedCurrency: String?
    public var category: String?
    /// A failed CSV save retains the exact row the importer prepared, including «Cuenta».
    public var imported: BackupExpense?
    public var importReview: Bool?
    public var paymentDate: Date { spentOn ?? date }

    /// Never try to extract digits from the description of an unread notification.
    public func quickAmount(primary: String) -> ParsedAmount? {
        guard kind == .unsaved, importReview != true else { return nil }
        let read: ParsedAmount
        if let imported {
            guard let value = imported.amountValue else { return nil }
            read = ParsedAmount(value: value, currencyMarker: imported.currencyMarker)
        } else if let capturedValue {
            read = ParsedAmount(value: capturedValue, currencyMarker: capturedCurrency)
        } else if let amount, let parsed = CaptureText.amount(in: amount) {
            read = parsed
        } else { return nil }
        guard read.value > 0, !read.hasMoreThanCents,
              let code = CurrencyResolver.isoCode(for: read.currencyMarker, primary: primary),
              Locale.commonISOCurrencyCodes.contains(code) else { return nil }
        return ParsedAmount(value: read.value, currencyMarker: code)
    }
    /// A notice that read as a charge whose amount didn't make it (`unread(always: true)`):
    /// money Wallet charged, kept until the person removes it, whatever its text looks like
    /// («American Express México» has no figure). Absent (`nil`) in what earlier versions kept
    /// (independent review, 2026-11-19).
    var isCharge: Bool?

    public init(id: UUID = UUID(), kind: Kind, text: String, date: Date,
                amount: String? = nil, merchant: String? = nil, card: String? = nil, spentOn: Date? = nil,
                isCharge: Bool? = nil) {
        self.id = id
        self.kind = kind
        self.text = text
        self.date = date
        self.amount = amount
        self.merchant = merchant
        self.card = card
        self.spentOn = spentOn
        self.isCharge = isCharge
    }

    /// The longest text kept of a notice: a line of a notification, not a document.
    static let maxText = 80

    /// A notice the capture couldn't read, if it is worth keeping.
    ///
    /// Not every Wallet notification is a charge: a pass or a promotion comes as title and
    /// body and is let go. One line with no figure looks like a wrong wiring in Atajos (only
    /// the merchant arrived) and is kept. `always`: it read as a charge whose amount still
    /// didn't make it, so it is kept whatever it looks like.
    public static func unread(_ notice: String, always: Bool = false, date: Date, id: UUID = UUID()) -> PendingPayment? {
        let lines = clean(notice)
        guard let first = lines.first,
              always || (lines.count == 1 && !first.contains(where: \.isNumber)) else { return nil }
        // A broken amount often follows the card. Keeping just the first line lost
        // the figure and made a second payment able to clear this one by shop name.
        let text = always ? lines.joined(separator: "\n") : String(first.prefix(maxText))
        return PendingPayment(id: id, kind: .unread, text: text, date: date, isCharge: always)
    }

    /// A charge whose amount didn't read, from the automation that also brings the shop and the
    /// card («Registrar gasto»): the notice as it came, or, when «Importe» arrived empty, what the
    /// shop and the card say of it (2026-12-09: an empty «Importe» with «Oxxo» kept nothing, and
    /// the payment vanished with only an error in Atajos, where nobody sees it). `nil` only when
    /// nothing at all arrived.
    public static func unreadCharge(_ amount: String, merchant: String?, card: String?, date: Date,
                                    id: UUID = UUID()) -> PendingPayment? {
        let shop = clean(merchant ?? "").first
        let source = clean(card ?? "").first
        guard let text = [clean(amount).joined(separator: "\n"), shop, source]
            .compactMap({ $0 }).first(where: { !$0.isEmpty }) else { return nil }
        return PendingPayment(id: id, kind: .unread, text: text, date: date,
                              merchant: shop, card: source, isCharge: true)
    }

    /// A payment that read and couldn't be saved: «$120 en Google». `nil` with nothing to show.
    /// `spentOn`: the day that was said, when one was (see `spentOn`).
    public static func unsaved(amount: String, merchant: String?, card: String?, date: Date,
                               spentOn: Date? = nil, id: UUID = UUID()) -> PendingPayment? {
        // The piece the amount was read from, when the whole payment was connected to «Importe»
        // («American Express México⏎Google⏎MXN 120.00»): its first line, or the first 80 of a long
        // one, lost the figure and «Anotar» opened with no amount (2026-11-18). As it came when
        // nothing reads (a currency with figures that don't, kept all the same).
        let source = CaptureText.figure(in: amount)?.text ?? amount
        let amountLine = clean(source).first.map { String($0.prefix(maxText)) }
        let shop = clean(merchant ?? "").first.map { String($0.prefix(maxText)) }
        let cardName = clean(card ?? "").first.map { String($0.prefix(maxText)) }
        let text: String
        switch (amountLine, shop) {
        case (let amount?, let shop?): text = line(amount: amount, merchant: shop)
        case (let amount?, nil): text = amount
        case (nil, let shop?): text = shop
        case (nil, nil): return nil
        }
        return PendingPayment(id: id, kind: .unsaved, text: text, date: date,
                              amount: amountLine, merchant: shop, card: cardName, spentOn: spentOn)
    }

    /// «$120 en Google», in the language of the screen that shows it.
    public static func line(amount: String, merchant: String) -> String {
        String(localized: "\(amount) en \(merchant)", bundle: .main,
               comment: "Pago pendiente de anotar: el monto y el comercio («$120 en Google»)")
    }

    /// What the person sees, put together when shown (2026-11-18): `text` was written in the
    /// language of the moment it was kept, and after a change of the iPhone's language it read
    /// «$120 en Google» in English. One kept before has its parts, so it is put together too.
    public var display: String {
        guard kind == .unsaved, let amount, let merchant else { return WalletNotice.oneLine(text) }
        return Self.line(amount: amount, merchant: merchant)
    }

    /// Only a name arrived, with no figure and no currency («Oxxo»): the one kind of notice a
    /// good payment from the same shop may take away by itself (`PendingPayments.settling`).
    /// One with a figure or a currency is money that didn't read, and only the person removes it.
    var isNameOnly: Bool {
        kind == .unread && importReview != true && !text.contains(where: \.isNewline) && !text.contains(where: \.isNumber)
            && !text.isEmpty && text != card && !WalletNotice.needsReview(text)
    }

    /// Whether it may age out of the list or make room in it: only a notice that brought just a
    /// name and wasn't read as a charge. Anything else is something the capture received and
    /// couldn't write down, and only the person removes it (CLAUDE.md; independent review,
    /// 2026-11-19: a charge whose figure didn't read went after 30 days).
    /// Only what is known not to be a charge: one kept by an earlier version (`nil`) stays, as
    /// a charge would (independent review, 2026-11-19).
    var mayAgeOut: Bool { isNameOnly && isCharge == false }

    /// What the sheet of a new expense starts with for this payment: all that was read of one
    /// that couldn't be saved; of a notice with no amount, its text as the shop when it looks
    /// like a name. `primary`: the currency a bare «$» stands for.
    public func prefill(primary: String) -> ExpensePrefill {
        var fill = ExpensePrefill(date: paymentDate)
        fill.category = category
        fill.currency = capturedCurrency
        if let imported {
            fill.countedAmount = imported.countedValue ?? nil
            fill.uncountedReason = imported.uncountedReason
        }
        switch kind {
        case .unsaved:
            let known = capturedValue.map { ParsedAmount(value: $0, currencyMarker: capturedCurrency) }
            if let read = known ?? amount.flatMap(CaptureText.amount(in:)), read.value != 0 {
                fill.amountText = AmountTyping.grouped(read.value.magnitude
                    .formatted(.number.precision(.fractionLength(2)).grouping(.never).locale(AmountTyping.written)))
                fill.isRefund = read.value < 0
                fill.currency = CurrencyResolver.isoCode(for: read.currencyMarker, primary: primary)
            }
            fill.merchant = merchant
            fill.card = card
        case .unread:
            fill.merchant = merchant ?? (isNameOnly ? text : nil)
            fill.card = card
        }
        return fill
    }

    private static func clean(_ text: String) -> [String] {
        text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}

/// A Wallet payment that already took a name-only notice as its own (`PendingPayments`): its
/// shops and when they were paired. Kept a couple of minutes, so a payment takes one notice
/// only (2026-11-19).
public struct NoticePairing: Codable, Equatable, Sendable {
    public let shops: [String]
    public let date: Date

    public init(shops: [String], date: Date) {
        self.shops = shops
        self.date = date
    }
}

/// What a pending payment fills the sheet of a new expense with (`PendingPayment.prefill`).
/// `nil` is «not known»: the sheet keeps its own start for it.
public struct ExpensePrefill: Equatable, Sendable {
    /// As the amount field writes it: «1,234.50».
    public var amountText: String?
    public var category: String?
    /// The review sheet must keep the same budget share as a one-tap CSV retry.
    public var countedAmount: Decimal?
    public var uncountedReason: String?
    public var isRefund = false
    /// ISO code, when the payment said its currency.
    public var currency: String?
    public var merchant: String?
    public var card: String?
    public var date: Date?

    public init(amountText: String? = nil, isRefund: Bool = false, currency: String? = nil,
                merchant: String? = nil, card: String? = nil, date: Date? = nil) {
        self.amountText = amountText
        self.isRefund = isRefund
        self.currency = currency
        self.merchant = merchant
        self.card = card
        self.date = date
    }
}

/// The list of payments waiting to be written down, newest first. Only the notices that brought
/// just a name (`mayAgeOut`) last `keepDays` and make room past `limit`, oldest first. A
/// payment that couldn't be saved (`.unsaved`), a notice with a figure or a currency, and a
/// charge whose amount didn't read (`isCharge`) are real money that Wallet charged: they never
/// age out and never make room, only the person removes them («Anotar» or «Descartar»;
/// 2026-11-18, «un pago nunca se pierde»: a week of a failing store, or a month without opening
/// «Hoy», used to drop them with no warning; 2026-11-19, the notices too).
public enum PendingPayments {
    /// Home's totals and duplicates are about this month only. Keep the other months in
    /// the underlying list and show their unresolved payments with the usual age limits.
    public static func forHome(_ list: [PendingPayment], now: Date, calendar _: Calendar = .current) -> [PendingPayment] {
        current(list, now: now)
    }

    public static let limit = 20
    static let keepDays = 30

    /// What is still waiting at `now`, newest first.
    public static func current(_ list: [PendingPayment], now: Date) -> [PendingPayment] {
        let oldest = now.addingTimeInterval(-TimeInterval(keepDays) * 24 * 3600)
        var seen = Set<UUID>()
        let kept = list.filter { payment in
            let fresh = !payment.mayAgeOut || payment.date >= oldest
            return fresh && seen.insert(payment.id).inserted
        }
        // Stable: two that arrived in the same instant keep the order they came in.
        var sorted = kept.enumerated().sorted {
            $0.element.date != $1.element.date ? $0.element.date > $1.element.date : $0.offset < $1.offset
        }.map(\.element)
        while sorted.count > limit, let notice = sorted.lastIndex(where: \.mayAgeOut) {
            sorted.remove(at: notice)
        }
        return sorted
    }

    /// A good payment was saved at `date` in `merchants` (as sent and as it ended up named):
    /// a notice that brought only a name, from a shop that starts alike and within the two
    /// minutes the two automations take (`CaptureGuard.otherSourceWindow`), was that same
    /// payment and goes by itself. Anything with a figure or a currency stays.
    ///
    /// One notice at most, the closest in time: one payment comes with one notice, and a
    /// second one from the same shop is another purchase whose amount didn't arrive
    /// (2026-11-19: two purchases at the same Oxxo, and the second was lost with no pending).
    public static func settling(_ list: [PendingPayment], savedIn merchants: [String], at date: Date) -> [PendingPayment] {
        let matching = list.indices.filter { isSettled(list[$0], by: merchants, at: date) }
        guard let closest = matching.min(by: { first, second in
            abs(list[first].date.timeIntervalSince(date)) < abs(list[second].date.timeIntervalSince(date))
        }) else { return list }
        var left = list
        left.remove(at: closest)
        return left
    }

    /// Whether a notice could be the same payment as one saved in `merchants` (see `settling`).
    public static func isSettled(_ payment: PendingPayment, by merchants: [String], at date: Date) -> Bool {
        // Charges too (2026-11-19): every capture keeps its notices as charges, so leaving them
        // out would undo this pairing and every Wallet notice would stay beside its payment.
        payment.isNameOnly
            && abs(payment.date.timeIntervalSince(date)) <= CaptureGuard.otherSourceWindow
            && merchants.contains { CaptureGuard.shopsAlike(payment.text, $0) }
    }

    /// Whether a notice that just arrived is the payment of one of `saved` (the shops of each
    /// Wallet payment saved in the last two minutes) and is not kept. One to one (2026-11-19):
    /// a payment that already took a notice (`paired`) takes no other, so the second purchase
    /// at the same shop whose amount didn't arrive stays pending. With doubt, it is kept.
    public static func isSettled(_ payment: PendingPayment, among saved: [[String]],
                                 paired: [NoticePairing], at date: Date) -> Bool {
        let payments = saved.filter { isSettled(payment, by: $0, at: date) }.count
        let taken = paired.filter { pairing in
            abs(pairing.date.timeIntervalSince(date)) <= CaptureGuard.otherSourceWindow
                && isSettled(payment, by: pairing.shops, at: date)
        }.count
        return payments > taken
    }

    /// The pairings still inside the two minutes at `date`, plus `new` if given: what is kept.
    public static func pairings(_ list: [NoticePairing], adding new: NoticePairing? = nil,
                                at date: Date) -> [NoticePairing] {
        let recent = list.filter { abs($0.date.timeIntervalSince(date)) <= CaptureGuard.otherSourceWindow }
        return recent + (new.map { [$0] } ?? [])
    }

    public static func adding(_ payment: PendingPayment, to list: [PendingPayment], now: Date) -> [PendingPayment] {
        current(list + [payment], now: now)
    }

    public static func removing(_ id: UUID, from list: [PendingPayment]) -> [PendingPayment] {
        removing([id], from: list)
    }

    /// The confirmation covered these IDs only. Another payment may have arrived meanwhile.
    public static func removing(_ ids: Set<UUID>, from list: [PendingPayment]) -> [PendingPayment] {
        list.filter { !ids.contains($0.id) }
    }

    /// The list as it is kept (JSON text). One item that doesn't read doesn't empty the rest.
    public static func decode(_ stored: String) -> [PendingPayment] {
        LenientList.decode(PendingPayment.self, from: stored).items
    }

    public static func encode(_ list: [PendingPayment]) -> String {
        list.isEmpty ? "" : LenientList.encode(list)
    }

    /// «1 pago no se pudo guardar», «2 pagos no se pudieron leer»; mixed, «3 pagos sin anotar».
    public static func title(for list: [PendingPayment]) -> String {
        let count = list.count
        let kinds = Set(list.map(\.kind))
        guard kinds.count == 1, let kind = kinds.first else {
            if count == 1 {
                return String(localized: "1 pago sin anotar", bundle: .main,
                              comment: "Hoy: pagos de Wallet que esperan, de los dos tipos")
            }
            return String(localized: "\(count) pagos sin anotar", bundle: .main,
                          comment: "Hoy: pagos de Wallet que esperan, de los dos tipos")
        }
        if kind == .unread {
            if count == 1 {
                return String(localized: "1 pago no se pudo leer", bundle: .main,
                              comment: "Hoy: avisos de Wallet sin monto legible")
            }
            return String(localized: "\(count) pagos no se pudieron leer", bundle: .main,
                          comment: "Hoy: avisos de Wallet sin monto legible")
        }
        if count == 1 {
            return String(localized: "1 pago no se pudo guardar", bundle: .main,
                          comment: "Hoy: pagos que se leyeron y no se pudieron guardar")
        }
        return String(localized: "\(count) pagos no se pudieron guardar", bundle: .main,
                      comment: "Hoy: pagos que se leyeron y no se pudieron guardar")
    }
}
