import Foundation

/// Recognizes two consecutive acceptance keys in the same field. The caller resets the gate on
/// intervening input, focus changes, and dismissal. A recognized pair consumes the first press.
public struct DoubleTabGate<Field: Equatable> {
    private var first: (field: Field, at: ContinuousClock.Instant)?
    public var interval: Duration

    public init(interval: Duration = .milliseconds(350)) {
        self.interval = interval
    }

    public mutating func press(in field: Field, at now: ContinuousClock.Instant = .now) -> Bool {
        if let first, first.field == field {
            let elapsed = now - first.at
            if elapsed >= .zero && elapsed <= interval {
                self.first = nil
                return true
            }
        }
        first = (field, now)
        return false
    }

    public mutating func reset() { first = nil }
}
