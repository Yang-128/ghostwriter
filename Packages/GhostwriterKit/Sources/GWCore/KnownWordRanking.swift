import Foundation

/// Ranks spelling candidates using established words and phrase associations from local writing history.
/// Candidates without a reliable history signal retain their original spell-checker order.
public enum KnownWordRanking {
    public static func rank(
        _ candidates: [String],
        sessionCounts: [String: Int],
        contextualWeights: [String: Double] = [:],
        minimumSessions: Int
    ) -> [String] {
        candidates.enumerated().sorted { lhs, rhs in
            let leftContext = contextualWeights[lhs.element.lowercased()] ?? 0
            let rightContext = contextualWeights[rhs.element.lowercased()] ?? 0
            if leftContext != rightContext { return leftContext > rightContext }

            let leftCount = sessionCounts[lhs.element.lowercased()] ?? 0
            let rightCount = sessionCounts[rhs.element.lowercased()] ?? 0
            let leftWeight = leftCount >= minimumSessions ? leftCount : 0
            let rightWeight = rightCount >= minimumSessions ? rightCount : 0
            if leftWeight != rightWeight { return leftWeight > rightWeight }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }
}
