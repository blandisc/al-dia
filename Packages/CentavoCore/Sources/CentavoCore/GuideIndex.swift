import Foundation

/// Both languages stay searchable regardless of the phone's current language.
public struct GuideIndex: Sendable {
    private struct Entry: Sendable {
        let topic: GuideTopic
        let title: String
        let synonyms: String
        let body: String

        func score(_ words: [String]) -> Int {
            var score = 0
            for word in words {
                let stem = word.count <= 2 ? " " + word + " " : word.count > 5 ? String(word.dropLast()) : word
                if title.contains(stem) { score += 5 }
                else if synonyms.contains(stem) { score += 3 }
                else if body.contains(stem) { score += 1 }
                else { return 0 }
            }
            return score
        }
    }

    private let entries: [Entry]
    private static let ignored: Set<String> = [
        "de", "del", "la", "el", "un", "una", "mi", "mis", "en", "que", "como", "quiero",
        "los", "las", "me", "se", "para", "the", "to", "my", "how", "do", "can", "want"
    ]

    public static let shared: GuideIndex = {
        let english = Bundle.main.url(forResource: "en", withExtension: "lproj").flatMap(Bundle.init(url:))
        return GuideIndex { english?.localizedString(forKey: $0, value: nil, table: nil) ?? "" }
    }()

    public init(english: (String) -> String) {
        func both(_ text: LocalizedStringResource) -> String { text.key + " " + english(text.key) }
        entries = GuideTopic.allCases.map { topic in
            let lesson = topic.lesson
            var content = lesson.steps
            if let note = lesson.outside { content.append(note) }
            if topic == .wallet {
                content += GuideTopic.walletHelp.flatMap { [$0.question, $0.answer] }
                content += WalletSetup.checks(usesNotices: true) + [WalletSetup.manual]
            }
            return Entry(topic: topic, title: Self.fold(both(lesson.title)),
                         synonyms: Self.fold(lesson.keywords),
                         body: Self.fold(content.map(both).joined(separator: " ")))
        }
    }

    private static func fold(_ text: String) -> String {
        " " + TextFold.fold(text).components(separatedBy: CharacterSet.alphanumerics.inverted).joined(separator: " ") + " "
    }

    public func results(for query: String) -> [GuideTopic] {
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return GuideTopic.allCases }
        let words = Self.fold(query).split(separator: " ").map(String.init)
            .filter { $0.count > 1 && !Self.ignored.contains($0) }
        return entries.map { ($0.topic, $0.score(words)) }.filter { $0.1 > 0 }
            .sorted { $0.1 > $1.1 }.map { $0.0 }
    }
}

extension GuideTopic {
    /// On a fresh install the calendar and daily allowance first need a budget.
    public func destination(hasBudget: Bool, hasExpenses: Bool) -> GuideDestination {
        if !hasBudget && (self == .hoy || self == .cuenta || (!hasExpenses && lesson.destination == .calendar)) {
            return .budget
        }
        return lesson.destination
    }
}
