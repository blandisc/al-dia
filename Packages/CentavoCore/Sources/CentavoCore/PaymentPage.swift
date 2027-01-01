/// Two rows under the figure, including on subsequent pages. A correction can shrink
/// the list before the page is reset, so every range is valid for the new counts too.
public struct PaymentPage: Equatable, Sendable {
    public let total: Int
    public let start: Int
    public let next: Int
    public let pending: Range<Int>
    public let repeated: Range<Int>
    public var remaining: Int { total - next }

    public init(pending: Int, repeated: Int, offset: Int) {
        total = pending + repeated
        start = (0..<total).contains(offset) ? offset : 0
        next = min(total, start + 2)
        self.pending = min(pending, start)..<min(pending, next)
        self.repeated = max(0, start - pending)..<max(0, next - pending)
    }
}
