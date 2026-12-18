import Foundation

/// Ranks spelling candidates using words established in the user's local writing history.
/// Candidates below the session threshold retain their original spell-checker order.
public enum KnownWordRanking {
    public static func rank(
        _ candidates: [String],
        sessionCounts: [String: Int],
        minimumSessions: Int
    ) -> [String] {
        candidates.enumerated().sorted { lhs, rhs in
            let leftCount = sessionCounts[lhs.element.lowercased()] ?? 0
            let rightCount = sessionCounts[rhs.element.lowercased()] ?? 0
            let leftWeight = leftCount >= minimumSessions ? leftCount : 0
            let rightWeight = rightCount >= minimumSessions ? rightCount : 0
            if leftWeight != rightWeight { return leftWeight > rightWeight }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }
}
