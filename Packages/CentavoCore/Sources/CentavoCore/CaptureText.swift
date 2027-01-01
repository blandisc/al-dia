import Foundation

/// Finds the amount in whatever text the Wallet automation hands over.
///
/// Normally that is just the amount (`"$89.00"`). But in Atajos it is easy to connect the
/// whole payment instead of its «Importe». On iOS 27 that arrives as the merchant's name
/// alone (seen for real: "Oxxo Roble Mty 50ht1", twice), with no amount at all; other
/// setups may carry the amount among other text. Reading all of that as one number would save
/// a nonsense amount, so in a longer text only a figure with a currency next to it counts.
public enum CaptureText {
    /// The amount in `text`, or `nil` when there is none to trust.
    public static func amount(in text: String) -> ParsedAmount? {
        figure(in: text)?.amount
    }

    /// The amount and the exact piece of `text` it was read from («MXN 300.00» in «ALL 2 GO
    /// MXN 300.00»), so whoever keeps that piece reads the same amount from it again.
    public static func figure(in text: String) -> (text: String, amount: ParsedAmount)? {
        let visible = text.filter { !invisible.contains($0) }
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // An explicit code beside a dollar sign can appear on either side of the digits.
        let doubleMarker = visible.contains("$") ? explicitDollar.firstMatch(
            in: visible, range: NSRange(visible.startIndex..., in: visible)
        ).flatMap { Range($0.range, in: visible) } : nil
        func withCode(_ span: Range<String.Index>) -> (text: String, amount: ParsedAmount)? {
            // The two markers are inside the accounting sign: «($12 USD)».
            // Keep the pair in the saved fragment so reading it again also subtracts.
            // Only when nothing else comes: in «Oxxo ($12 USD)» it is a purchase.
            let wrapped = visible[..<span.lowerBound] == "(" && visible[span.upperBound...] == ")"
            let fragment = wrapped ? "(\(visible[span]))" : String(visible[span])
            let before = fragment.prefix { $0 != "$" }.filter(\.isLetter).uppercased()
            let after = fragment.drop { $0 != "$" }.filter(\.isLetter).uppercased()
            let code = after.isEmpty ? before : after
            // «US$12 USD» agrees, «MX$12 USD» must wait for review.
            if !before.isEmpty {
                let marker = before.count == 3 ? before : before + "$"
                guard CurrencyResolver.isoCode(for: marker, primary: "") == code else { return nil }
            }
            // Read the sign too: in «-USD $12» it belongs to the whole fragment.
            guard let parsed = AmountParser.parse(fragment.filter { !$0.isLetter && $0 != "$" }) else { return nil }
            return (fragment, ParsedAmount(value: parsed.value, currencyMarker: code))
        }
        if let doubleMarker, doubleMarker == visible.startIndex..<visible.endIndex { return withCode(doubleMarker) }
        // Just an amount, as Wallet sends it: read it whole, exactly as before.
        if matches(singleAmount, visible) {
            // A bank's initials ("BBVA 1234") look like a currency code but are not one.
            guard let parsed = AmountParser.parse(text) else { return nil }
            // Neither is a masked card nor a folio («•••• 1234», «#4521»): it would be saved as the amount.
            if let marker = parsed.currencyMarker,
               marker.contains(where: { "•*#·∙●".contains($0) })
                || (marker.allSatisfy(\.isUppercase) && !isCurrency(marker)) {
                return nil
            }
            return (visible, parsed)
        }
        // Anything longer: the first figure that carries a currency. A code that is also a
        // word («ALL 2 GO MXN 300.00»: ALL is the Albanian lek) only when there is no other.
        var found: [(text: String, amount: ParsedAmount, isWord: Bool, start: String.Index)] = []
        for (candidate, start) in candidates(in: visible) {
            if let parsed = AmountParser.parse(candidate), let marker = parsed.currencyMarker,
               isCurrency(marker) {
                found.append((candidate, parsed, codesThatAreWords.contains(marker), start))
            }
        }
        // A charge and a balance (or two amounts in different currencies) cannot be
        // reliably distinguished. Leave them for review instead of picking the first.
        let unambiguous = found.filter { !$0.isWord }
        let options = unambiguous.isEmpty ? found : unambiguous
        // «$89 MXN» matches both patterns at the same digits. Two separate
        // occurrences of $89, even when equal, still need review.
        guard let match = options.first, options.allSatisfy({ $0.start == match.start }) else { return nil }
        // Keep both markers in the fragment so neither becomes the shop. A bare
        // dollar sign must never override the explicit currency on the same figure.
        if let doubleMarker, visible[doubleMarker].firstIndex(where: \.isNumber) == match.start {
            return withCode(doubleMarker)
        }
        return (match.text, match.amount)
    }

    /// What to say of `text` back to the person: the piece the amount was read from («MXN
    /// 300.00» in «ALL 2 GO MXN 300.00»), or `text` as it came when nothing read (2026-11-18).
    /// The whole payment repeated the shop's name next to it, in capitals.
    public static func shown(_ text: String) -> String {
        figure(in: text)?.text ?? text
    }

    /// ISO codes that are also words in a shop's name or a sentence: «ALL», «TOP», «CUP», «ron», «ves».
    static let codesThatAreWords: Set<String> = ["ALL", "BAM", "BOB", "CUP", "GEL", "MAD", "MOP", "PEN",
                                                  "RON", "RUB", "SOS", "TOP", "TRY", "VES"]

    /// Direction marks some languages wrap amounts in. `AmountParser` already skips them.
    private static let invisible = Set("\u{200B}\u{200E}\u{200F}\u{202A}\u{202B}\u{202C}\u{202D}\u{202E}\u{2066}\u{2067}\u{2068}\u{2069}")

    /// A number, grouped with spaces too (`1 234,56`), but only by a run of exactly three on
    /// the same line: the card's last four after an amount ("$89.00 1234") stay apart.
    private static let digits = #"\d(?:[\d.,'’  ]|[    ](?=\d{3}(?!\d)))*"#
    /// One number with at most one marker, on one side: a short run with a symbol in it
    /// (`$`, `MX$`, `Bs.`, `€`) or capital letters (`USD`). "Nu 1234" is not an amount.
    private static let marker = #"(?:[^\d\s()]{0,3}[^\d\s()\p{L}][^\d\s()]{0,3}|\p{Lu}{2,4})"#
    private static let singleAmount = try! NSRegularExpression(
        pattern: #"^\(?[-−–]?\s?(?:\#(marker)\s?)?[-−–]?\#(digits)\)?$|^\(?[-−–]?\#(digits)(?:\s?\#(marker))?\)?$"#
    )
    private static let symbols = "$€£¥₱₩₹"
    private static let dollarCode = #"(?:USD|MXN|CAD|AUD|NZD|HKD|SGD|TWD|ARS|CLP|COP|UYU)"#
    private static let dollarFigure = #"\$\h?[-−–]?\#(digits)"#
    private static let explicitDollar = try! NSRegularExpression(
        pattern: #"(?i)[-−–]?(?:\b\#(dollarCode)\h*[-−–]?\#(dollarFigure)(?:\h*\#(dollarCode)\b)?|(?:\b[A-Z]{1,2})?\#(dollarFigure)\h*\#(dollarCode)\b)"#
    )
    private static let figures: [NSRegularExpression] = [
        // `$89.00`, `MX$1,234.50`, `-$230`, `USD 24.99`
        #"[-−–]?(?:[A-Z]{1,2}\$|\b[A-Z]{3}\b|[\#(symbols)])\s?[-−–]?\#(digits)"#,
        // `12,50 €`, `24.99 USD`
        // On the same line: in «Tienda 24\n$120», 24 is the shop's and not an amount.
        #"[-−–]?\#(digits)[^\S\r\n]?(?:[\#(symbols)]|\b[A-Z]{3}\b)"#,
    ].map { try! NSRegularExpression(pattern: $0) }

    /// A symbol (`$`, `MX$`, `€`) or a real ISO code (`USD`). "BBVA" or "Nu" are not.
    static func isCurrency(_ marker: String) -> Bool {
        if marker.contains(where: { symbols.contains($0) }) { return marker.count <= 3 }
        return marker.count == 3 && Locale.commonISOCurrencyCodes.contains(marker)
    }

    /// What may stick to a figure without breaking it: a code in either case («120MXN»,
    /// «120mxn»), «pesos», or «moneda nacional» («120MN», «120 M.N.» written together).
    private static func endsAsCurrency(_ rest: Substring) -> Bool {
        let word = rest.prefix { $0.isLetter || $0.isNumber }.lowercased()
        return isCurrency(word.uppercased()) || word == "mn" || word == "pesos"
            || rest.lowercased().hasPrefix("m.n")
    }

    private static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// Currency-looking figures in reading order, trailing punctuation trimmed.
    private static func candidates(in text: String) -> [(String, String.Index)] {
        let range = NSRange(text.startIndex..., in: text)
        return figures
            .flatMap { $0.matches(in: text, range: range) }
            .sorted { $0.range.location < $1.range.location }
            .compactMap { match in
                guard let found = Range(match.range, in: text),
                      let start = text[found].firstIndex(where: \.isNumber) else { return nil }
                // Never take a prefix or suffix of a broken number («MXN 3I9», «1O0 USD»).
                if let next = text[found.upperBound...].first, next.isLetter,
                   text[found].last?.isNumber == true {
                    guard endsAsCurrency(text[found.upperBound...]) else { return nil }
                }
                if let prior = text[..<found.lowerBound].last, prior.isLetter,
                   text[found].first?.isNumber == true { return nil }
                var candidate = String(text[found])
                while let last = candidate.last, ".,'’ \u{00A0}\u{202F}".contains(last) {
                    candidate.removeLast()
                }
                return (candidate, start)
            }
    }
}
