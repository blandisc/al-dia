/// Only the single line can be pinned while typing with accessibility text.
/// The edges come from the page *before* it reserves space for any buttons.
public enum SaveBarSpace: Equatable, Sendable {
    case standard, compact, inline

    public init(accessibility: Bool, keyboard: Bool, headerBottom: Double, keyboardTop: Double,
                fieldHeight: Double?, touchHeight: Double) {
        guard accessibility && keyboard else {
            self = .standard
            return
        }
        guard let fieldHeight, fieldHeight > 0, keyboardTop - headerBottom >= fieldHeight + touchHeight else {
            self = .inline
            return
        }
        self = .compact
    }
}
