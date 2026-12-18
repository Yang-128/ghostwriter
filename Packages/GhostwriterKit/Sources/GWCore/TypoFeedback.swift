import Foundation

/// Compact, privacy-preserving feedback for word-level typo corrections.
/// Records contain only the original word, proposed correction, and accepted/rejected counts.
public struct TypoFeedback: Sendable {
    public static let recordLimit = 512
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

    /// Returns a correction only after at least two net-positive acceptances.
    /// Ties are resolved lexically so the result is stable across launches.
    public func learnedCorrection(for word: String) -> String? {
        let prefix = Self.encoded(word.lowercased()) + "|"
        return records.compactMap { record -> (correction: String, weight: Int)? in
            guard record.hasPrefix(prefix) else { return nil }
            let fields = record.split(separator: "|", omittingEmptySubsequences: false)
            guard fields.count == 4,
                  let data = Data(base64Encoded: String(fields[1])),
                  let correction = String(data: data, encoding: .utf8),
                  let accepted = Int(fields[2]),
                  let rejected = Int(fields[3]),
                  accepted >= 2, accepted > rejected else { return nil }
            return (correction, accepted - rejected)
        }.max {
            $0.weight == $1.weight ? $0.correction > $1.correction : $0.weight < $1.weight
        }?.correction
    }

    private static func encoded(_ value: String) -> String {
        Data(value.utf8).base64EncodedString()
    }

    private mutating func update(_ word: String, correction: String, accepted: Bool) {
        guard !word.isEmpty, !correction.isEmpty else { return }
        let key = Self.encoded(word.lowercased()) + "|" + Self.encoded(correction)
        if let index = records.firstIndex(where: { $0.hasPrefix(key + "|") }) {
            let fields = records[index].split(separator: "|", omittingEmptySubsequences: false)
            guard fields.count == 4,
                  let acceptedCount = Int(fields[2]),
                  let rejectedCount = Int(fields[3]) else {
                records.remove(at: index)
                records.append(key + "|" + (accepted ? "1|0" : "0|1"))
                records = Array(records.suffix(Self.recordLimit))
                return
            }
            let nextAccepted = accepted ? acceptedCount.addingReportingOverflow(1).partialValue : acceptedCount
            let nextRejected = accepted ? rejectedCount : rejectedCount.addingReportingOverflow(1).partialValue
            records[index] = key + "|" + String(nextAccepted) + "|" + String(nextRejected)
        } else {
            records.append(key + "|" + (accepted ? "1|0" : "0|1"))
        }
        records = Array(records.suffix(Self.recordLimit))
    }
}
