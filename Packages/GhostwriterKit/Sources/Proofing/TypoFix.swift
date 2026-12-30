public struct TypoFix: Sendable, Hashable {
    public var word: String
    public var correction: String
    /// Characters from the end of the word to the end of the text, counted in grapheme clusters.
    public var distanceFromEnd: Int
    /// True when the fix came from a dictionary-valid contextual candidate rather than a misspelling.
    public var isContextual: Bool

    public init(word: String, correction: String, distanceFromEnd: Int, isContextual: Bool = false) {
        self.word = word
        self.correction = correction
        self.distanceFromEnd = distanceFromEnd
        self.isContextual = isContextual
    }

    /// The end of `text` from the first fixed word on, before and after the fixes; nil if a word is no longer there.
    public static func tail(of text: String, applying fixes: [TypoFix]) -> (original: String, corrected: String)? {
        let original = Array(text)
        var corrected = original
        var tailStart = original.count
        for fix in fixes.sorted(by: { $0.distanceFromEnd < $1.distanceFromEnd }) {
            let end = original.count - fix.distanceFromEnd
            let start = end - fix.word.count
            guard start >= 0, end <= original.count, String(original[start..<end]) == fix.word else { return nil }
            corrected.replaceSubrange(start..<end, with: Array(fix.correction))
            tailStart = min(tailStart, start)
        }
        return (String(original[tailStart...]), String(corrected[tailStart...]))
    }

    /// True when only spaces and punctuation follow the word.
    public func endsText(_ text: String) -> Bool {
        distanceFromEnd <= 3 && text.suffix(distanceFromEnd).allSatisfy { $0.isWhitespace || $0.isPunctuation }
    }
}

/// Policy deciding whether judged typo fixes apply automatically or are shown for acceptance.
public enum TypoDecision: Sendable, Equatable {
    public enum Action: Sendable, Equatable {
        case none
        case offer([TypoFix])
        case autoApplyWord(TypoFix)
        case autoApplySentence([TypoFix])
    }

    /// Chooses how to handle judged `fixes` for `textBefore`.
    ///
    /// - Parameters:
    ///   - fixes: Non-empty list of fixes that cleared `TypoJudge` (contextual candidates only enter when backed by a local model).
    ///   - allConfident: True when every fix returned `.autoFix` rather than `.offer`.
    ///   - textBefore: The field text ending at the caret.
    ///   - autoFixEnabled: Whether automatic fixing is turned on.
    ///   - conservativeAutoFix: When `true`, only confident single-word fixes at the caret apply automatically.
    ///     When `false`, every judged fix for an actually misspelled word (and any model-backed contextual fix) applies automatically.
    ///   - isSentenceEnd: Whether this check was triggered by a sentence-ending pass.
    ///   - languageSupported: Whether automatic fixing is enabled for the detected language.
    public static func decide(
        fixes: [TypoFix],
        allConfident: Bool,
        textBefore: String,
        autoFixEnabled: Bool,
        conservativeAutoFix: Bool = false,
        isSentenceEnd: Bool,
        languageSupported: Bool
    ) -> Action {
        guard !fixes.isEmpty else { return .none }
        guard autoFixEnabled, languageSupported else { return .offer(fixes) }
        if isSentenceEnd {
            if conservativeAutoFix && !allConfident { return .offer(fixes) }
            return .autoApplySentence(fixes)
        }
        if fixes.count == 1, let fix = fixes.first, fix.endsText(textBefore) {
            if !conservativeAutoFix || allConfident {
                return .autoApplyWord(fix)
            }
        }
        if !conservativeAutoFix {
            return .autoApplySentence(fixes)
        }
        return .offer(fixes)
    }
}

extension Misspelling {
    /// The text around the word for scoring: before it with `earlierFixes` applied, after it up to `next`.
    /// Other typos nearby make a model expect more typos.
    public func scoringContext(in text: String, next: Misspelling?, earlierFixes: [TypoFix]) -> (before: String, after: String) {
        let characters = Array(text)
        let end = characters.count - distanceFromEnd
        let start = end - word.count
        let afterEnd = next.map { characters.count - $0.distanceFromEnd - $0.word.count } ?? characters.count
        let before = String(characters[..<max(start, 0)])
        let after = String(characters[min(end, characters.count)..<max(afterEnd, end)])
        let shift = characters.count - start
        let local = earlierFixes.map { TypoFix(word: $0.word, correction: $0.correction, distanceFromEnd: $0.distanceFromEnd - shift) }
        guard !local.isEmpty, let tail = TypoFix.tail(of: before, applying: local) else { return (before, after) }
        return (String(before.dropLast(tail.original.count)) + tail.corrected, after)
    }
}
