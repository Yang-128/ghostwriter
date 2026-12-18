import Foundation

/// Compact, privacy-preserving feedback for word-level typo corrections.
/// Records contain only the original word, proposed correction, and accepted/rejected counts.
public struct TypoFeedback: Sendable {
    public static let recordLimit = 512
    private static let currentRecordVersion = "v2"
    private var records: [String]

    public init(records: [String] = []) {
        self.records = Array(records.suffix(Self.recordLimit))
    }

    public var serializedRecords: [String] { records }

    public mutating func recordAccepted(_ word: String, correction: String) {
        update(word, correction: correction, accepted: true)
    }

    public mutating func recordRejected(_ word: String, correction: String) {
        update(word, correction: correction, accepted: false)
    }

    /// Matches the original word's case so sentence-initial feedback is not reused mid-sentence.
    public func learnedCorrection(for word: String) -> String? {
        let exactPrefix = Self.encoded(word) + "|"
        let exact = records.compactMap { record -> (correction: String, weight: Int)? in
            guard record.hasPrefix(exactPrefix) else { return nil }
            let fields = record.split(separator: "|", omittingEmptySubsequences: false)
            guard fields.count == 5, fields[2] == Self.currentRecordVersion,
                  let correction = Self.decode(fields[1]),
                  let accepted = Int(fields[3]), let rejected = Int(fields[4]),
                  accepted >= 2, accepted > rejected else { return nil }
            return (correction, accepted - rejected)
        }
        if let learned = Self.strongest(exact) { return learned }

        // Read older case-insensitive records written before the versioned, case-aware format.
        let legacyPrefix = Self.encoded(word.lowercased()) + "|"
        let legacy = records.compactMap { record -> (correction: String, weight: Int)? in
            guard record.hasPrefix(legacyPrefix) else { return nil }
            let fields = record.split(separator: "|", omittingEmptySubsequences: false)
            guard fields.count == 4,
                  let correction = Self.decode(fields[1]),
                  let accepted = Int(fields[2]), let rejected = Int(fields[3]),
                  accepted >= 2, accepted > rejected else { return nil }
            return (Self.matchingCase(correction, of: word), accepted - rejected)
        }
        return Self.strongest(legacy)
    }

    private static func strongest(_ candidates: [(correction: String, weight: Int)]) -> String? {
        candidates.max {
            $0.weight == $1.weight ? $0.correction > $1.correction : $0.weight < $1.weight
        }?.correction
    }

    private static func encoded(_ value: String) -> String {
        Data(value.utf8).base64EncodedString()
    }

    private static func decode(_ value: Substring) -> String? {
        guard let data = Data(base64Encoded: String(value)) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func matchingCase(_ correction: String, of word: String) -> String {
        guard let wordFirst = word.first, let correctionFirst = correction.first else { return correction }
        if wordFirst.isUppercase, correctionFirst.isLowercase {
            return correctionFirst.uppercased() + correction.dropFirst()
        }
        if wordFirst.isLowercase, correctionFirst.isUppercase {
            return correctionFirst.lowercased() + correction.dropFirst()
        }
        return correction
    }

    private mutating func update(_ word: String, correction: String, accepted: Bool) {
        guard !word.isEmpty, !correction.isEmpty else { return }
        let key = Self.encoded(word) + "|" + Self.encoded(correction) + "|" + Self.currentRecordVersion
        let legacyKey = Self.encoded(word.lowercased()) + "|" + Self.encoded(correction)

        var acceptedCount = 0
        var rejectedCount = 0
        if let index = records.firstIndex(where: { $0.hasPrefix(key + "|") }) {
            let fields = records[index].split(separator: "|", omittingEmptySubsequences: false)
            guard fields.count == 5, fields[2] == Self.currentRecordVersion,
                  let storedAccepted = Int(fields[3]), let storedRejected = Int(fields[4]) else {
                records.remove(at: index)
                records.append(key + "|" + (accepted ? "1|0" : "0|1"))
                records = Array(records.suffix(Self.recordLimit))
                return
            }
            acceptedCount = storedAccepted
            rejectedCount = storedRejected
        } else if let index = records.firstIndex(where: { record in
            guard record.hasPrefix(legacyKey + "|") else { return false }
            return record.split(separator: "|", omittingEmptySubsequences: false).count == 4
        }) {
            let fields = records[index].split(separator: "|", omittingEmptySubsequences: false)
            if let storedAccepted = Int(fields[2]), let storedRejected = Int(fields[3]) {
                acceptedCount = storedAccepted
                rejectedCount = storedRejected
            }
            records.remove(at: index)
        }

        if accepted, acceptedCount < Int.max {
            acceptedCount += 1
        } else if !accepted, rejectedCount < Int.max {
            rejectedCount += 1
        }
        let updated = key + "|" + String(acceptedCount) + "|" + String(rejectedCount)
        if let index = records.firstIndex(where: { $0.hasPrefix(key + "|") }) {
            records[index] = updated
        } else {
            records.append(updated)
        }
        records = Array(records.suffix(Self.recordLimit))
    }
}
