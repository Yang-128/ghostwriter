import Foundation

/// Ranks spelling candidates using established words and phrase associations from local writing history.
/// Candidates without a reliable history signal retain their original spell-checker order.
public enum KnownWordRanking {
    public static func rank(
        _ candidates: [String],
        sessionCounts: [String: Int],
        contextualWeights: [String: Double] = [:],
        typedWord: String? = nil,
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

            if let typedWord {
                let leftEdit = Self.isSingleInsertionOrOmission(typedWord, lhs.element)
                let rightEdit = Self.isSingleInsertionOrOmission(typedWord, rhs.element)
                if leftEdit != rightEdit { return leftEdit }
            }

            let leftCount = sessionCounts[Self.fold(lhs.element)] ?? 0
            let rightCount = sessionCounts[Self.fold(rhs.element)] ?? 0
            let leftWeight = leftCount >= minimumSessions ? leftCount : 0
            let rightWeight = rightCount >= minimumSessions ? rightCount : 0
            if leftWeight != rightWeight { return leftWeight > rightWeight }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    /// True only when one word is formed from the other by inserting or omitting one character.
    /// Same-length substitutions and transpositions deliberately do not receive this priority.
    public static func isSingleInsertionOrOmission(_ typed: String, _ candidate: String) -> Bool {
        let left = Array(fold(typed))
        let right = Array(fold(candidate))
        guard abs(left.count - right.count) == 1 else { return false }
        let shorter = left.count < right.count ? left : right
        let longer = left.count < right.count ? right : left
        var shortIndex = 0
        var longIndex = 0
        var skipped = false
        while shortIndex < shorter.count, longIndex < longer.count {
            if shorter[shortIndex] == longer[longIndex] {
                shortIndex += 1
                longIndex += 1
            } else if !skipped {
                skipped = true
                longIndex += 1
            } else {
                return false
            }
        }
        return true
    }

    private static func fold(_ word: String) -> String {
        let lowered = word.lowercased()
        guard lowered.utf8.contains(where: { $0 >= 0x80 }) else { return lowered }
        return lowered.folding(options: .diacriticInsensitive, locale: nil)
    }
}
