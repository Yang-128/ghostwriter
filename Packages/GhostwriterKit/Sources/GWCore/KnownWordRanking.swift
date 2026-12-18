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
        let foldedContext = Dictionary(
            contextualWeights.map { (Self.fold($0.key), $0.value) },
            uniquingKeysWith: max
        )
        return candidates.enumerated().sorted { lhs, rhs in
            let leftContext = foldedContext[Self.fold(lhs.element)] ?? 0
            let rightContext = foldedContext[Self.fold(rhs.element)] ?? 0
            if leftContext != rightContext { return leftContext > rightContext }

            let leftCount = sessionCounts[Self.fold(lhs.element)] ?? 0
            let rightCount = sessionCounts[Self.fold(rhs.element)] ?? 0
            let leftWeight = leftCount >= minimumSessions ? leftCount : 0
            let rightWeight = rightCount >= minimumSessions ? rightCount : 0
            if leftWeight != rightWeight { return leftWeight > rightWeight }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    private static func fold(_ word: String) -> String {
        let lowered = word.lowercased()
        guard lowered.utf8.contains(where: { $0 >= 0x80 }) else { return lowered }
        return lowered.folding(options: .diacriticInsensitive, locale: nil)
    }
}
