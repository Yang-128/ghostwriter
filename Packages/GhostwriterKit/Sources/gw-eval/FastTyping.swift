import Foundation
import Proofing

struct FastTypingExpected: Codable {
    var word: String
    var correction: String
}

struct FastTypingRow: Decodable {
    var id: String
    var lang: String
    var category: String
    var text: String
    var expected: [FastTypingExpected]
}

struct FastTypingCategorySummary: Encodable {
    var rows: Int
    var expectedFixes: Int
    var appliedFixes: Int
    var correctFixes: Int
    var falsePositives: Int

    var fixRate: Double? { TypoTally.ratio(correctFixes, expectedFixes) }
    var falsePositiveRate: Double? { TypoTally.ratio(falsePositives, rows) }
}

struct FastTypingLatency: Encodable {
    var wordBoundaryP50: Double
    var wordBoundaryP95: Double
    var wordBoundarySamples: Int
    var sentenceEndP50: Double
    var sentenceEndP95: Double
    var sentenceEndSamples: Int
}

struct FastTypingRowResult: Encodable {
    var id: String
    var category: String
    var text: String
    var applied: [FastTypingExpected]
    var expectedCount: Int
    var correctCount: Int
    var wordBoundaryMilliseconds: [Double]
    var sentenceEndMilliseconds: Double
}

struct FastTypingReport: Encodable {
    var model: String
    var overallFixRate: Double?
    var cleanFalsePositiveRate: Double?
    var byCategory: [String: FastTypingCategorySummary]
    var latency: FastTypingLatency
    var rows: [FastTypingRowResult]
}

/// Benchmarks local word-boundary and sentence-end autocorrect stages separately, with zero cloud calls.
@MainActor
func evaluateFastTyping(_ options: Options, set: URL) async throws {
    let rows: [FastTypingRow] = try {
        let all = try decodeLines(FastTypingRow.self, from: set)
        return options.limit.map { Array(all.prefix($0)) } ?? all
    }()
    let harness = options.noModel ? nil : try await Harness.load(options)
    let judge = TypoJudge()

    func makeScorer(for row: FastTypingRow, textBefore: String, misspelling: Misspelling, next: Misspelling?, earlierFixes: [TypoFix]) throws -> (@Sendable (String) async throws -> Double)? {
        guard let harness else { return nil }
        let context = misspelling.scoringContext(in: textBefore, next: next, earlierFixes: earlierFixes)
        let request = try harness.request(for: Row(id: row.id, app: "TextEdit", kind: "text", before: context.before), before: context.before)
        let engine = harness.engine
        let prompt = request.prompt
        let partial = request.partialWord
        let suffix = context.after
        return { candidate in
            let scored = try await engine.score(prompt: prompt, continuation: partial + candidate + suffix)
            guard scored.characters > 0 else { throw UnscoredContinuation() }
            return scored.logprob
        }
    }

    var allWordMs: [Double] = []
    var allSentenceMs: [Double] = []
    var rowResults: [FastTypingRowResult] = []
    var categoryTotals: [String: FastTypingCategorySummary] = [:]

    for row in rows {
        // 1. Word-boundary stage: evaluate every finished word boundary as if typed sequentially.
        var wordMs: [Double] = []
        let chars = Array(row.text)
        for index in 1...chars.count {
            let prefix = String(chars[..<index])
            guard SpellCheck.finishesWord(prefix), !SpellCheck.endsNewSentence(prefix) else { continue }
            let start = ContinuousClock.now
            if let misspelling = SpellCheck.lastWord(in: prefix, language: row.lang) {
                let scorer = try makeScorer(for: row, textBefore: prefix, misspelling: misspelling, next: nil, earlierFixes: [])
                let judgment = await judge.judge(misspelling, score: scorer)
                if let correction = judgment.verdict.correction {
                    let fix = TypoFix(
                        word: misspelling.word,
                        correction: correction,
                        distanceFromEnd: misspelling.distanceFromEnd,
                        isContextual: misspelling.requiresContextualScore
                    )
                    let confident: Bool = if case .autoFix = judgment.verdict { true } else { false }
                    _ = TypoDecision.decide(
                        fixes: [fix],
                        allConfident: confident,
                        textBefore: prefix,
                        autoFixEnabled: true,
                        conservativeAutoFix: false,
                        isSentenceEnd: false,
                        languageSupported: true
                    )
                }
            }
            let elapsed = milliseconds(since: start)
            wordMs.append(elapsed)
            allWordMs.append(elapsed)
        }

        // 2. Local sentence-end stage: full sentence pass including contextual candidates.
        let sentenceStart = ContinuousClock.now
        let candidates = SpellCheck.sentence(endingAt: row.text, language: row.lang, includeContextual: true)
        var fixes: [TypoFix] = []
        var allConfident = true
        for (index, misspelling) in candidates.enumerated() {
            let next = candidates.indices.contains(index + 1) ? candidates[index + 1] : nil
            let scorer = try makeScorer(for: row, textBefore: row.text, misspelling: misspelling, next: next, earlierFixes: fixes)
            let judgment = await judge.judge(misspelling, score: scorer)
            guard let correction = judgment.verdict.correction else { continue }
            if case .offer = judgment.verdict { allConfident = false }
            fixes.append(TypoFix(
                word: misspelling.word,
                correction: correction,
                distanceFromEnd: misspelling.distanceFromEnd,
                isContextual: misspelling.requiresContextualScore
            ))
        }
        let action = TypoDecision.decide(
            fixes: fixes,
            allConfident: allConfident,
            textBefore: row.text,
            autoFixEnabled: true,
            conservativeAutoFix: false,
            isSentenceEnd: true,
            languageSupported: true
        )
        let sentenceMs = milliseconds(since: sentenceStart)
        allSentenceMs.append(sentenceMs)

        let appliedFixes: [TypoFix] = switch action {
        case .autoApplyWord(let fix): [fix]
        case .autoApplySentence(let batch): batch
        case .offer, .none: []
        }
        let applied = appliedFixes.map { FastTypingExpected(word: $0.word, correction: $0.correction) }
        let appliedMap = Dictionary(applied.map { ($0.word, $0.correction) }, uniquingKeysWith: { first, _ in first })
        let correctCount = row.expected.filter { appliedMap[$0.word] == $0.correction }.count
        let isClean = row.expected.isEmpty

        var summary = categoryTotals[row.category] ?? FastTypingCategorySummary(
            rows: 0, expectedFixes: 0, appliedFixes: 0, correctFixes: 0, falsePositives: 0
        )
        summary.rows += 1
        summary.expectedFixes += row.expected.count
        summary.appliedFixes += applied.count
        summary.correctFixes += correctCount
        if isClean, !applied.isEmpty { summary.falsePositives += 1 }
        categoryTotals[row.category] = summary

        rowResults.append(FastTypingRowResult(
            id: row.id,
            category: row.category,
            text: row.text,
            applied: applied,
            expectedCount: row.expected.count,
            correctCount: correctCount,
            wordBoundaryMilliseconds: wordMs,
            sentenceEndMilliseconds: sentenceMs
        ))

        if options.verbose {
            let status = isClean
                ? (applied.isEmpty ? "clean" : "FALSE-POS \(applied)")
                : "\(correctCount)/\(row.expected.count)"
            print("  \(row.id) [\(row.category)] \(status) (\(format(sentenceMs, 1)) ms)")
        }
    }

    let expectedTotal = rowResults.reduce(0) { $0 + $1.expectedCount }
    let correctTotal = rowResults.reduce(0) { $0 + $1.correctCount }
    let cleanRows = rowResults.filter { $0.expectedCount == 0 }
    let cleanFlagged = cleanRows.filter { !$0.applied.isEmpty }.count
    let latency = FastTypingLatency(
        wordBoundaryP50: Metrics.percentile(allWordMs, 0.5),
        wordBoundaryP95: Metrics.percentile(allWordMs, 0.95),
        wordBoundarySamples: allWordMs.count,
        sentenceEndP50: Metrics.percentile(allSentenceMs, 0.5),
        sentenceEndP95: Metrics.percentile(allSentenceMs, 0.95),
        sentenceEndSamples: allSentenceMs.count
    )
    let report = FastTypingReport(
        model: options.noModel ? "spell-checker-only" : options.model.lastPathComponent,
        overallFixRate: TypoTally.ratio(correctTotal, expectedTotal),
        cleanFalsePositiveRate: TypoTally.ratio(cleanFlagged, cleanRows.count),
        byCategory: categoryTotals,
        latency: latency,
        rows: rowResults
    )

    print("\nfast-typing benchmark (\(report.model), \(rows.count) rows)")
    print("category".padding(toLength: 19, withPad: " ", startingAt: 0) + "  rows   fix-rate   false-pos")
    for category in categoryTotals.keys.sorted() {
        guard let summary = categoryTotals[category] else { continue }
        let fixText = summary.expectedFixes > 0 ? "\(summary.correctFixes)/\(summary.expectedFixes) (\(percent(summary.fixRate)))" : "-"
        let fpText = summary.expectedFixes == 0 ? "\(summary.falsePositives)/\(summary.rows) (\(percent(summary.falsePositiveRate)))" : "-"
        print(category.padding(toLength: 19, withPad: " ", startingAt: 0)
              + String(summary.rows).leftPadded(6)
              + fixText.leftPadded(15)
              + fpText.leftPadded(12))
    }
    print("""

        overall fix rate:     \(correctTotal)/\(expectedTotal) (\(percent(report.overallFixRate)))
        clean false-positive: \(cleanFlagged)/\(cleanRows.count) (\(percent(report.cleanFalsePositiveRate)))
        word-boundary p50/p95: \(format(latency.wordBoundaryP50, 2)) / \(format(latency.wordBoundaryP95, 2)) ms (\(latency.wordBoundarySamples) boundaries)
        sentence-end  p50/p95: \(format(latency.sentenceEndP50, 2)) / \(format(latency.sentenceEndP95, 2)) ms (\(latency.sentenceEndSamples) sentences)
        """)

    if let json = options.json {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(report).write(to: json)
        print("wrote \(json.path)")
    }
}
