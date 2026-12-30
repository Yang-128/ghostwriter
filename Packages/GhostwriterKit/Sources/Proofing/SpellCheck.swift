import AppKit

public struct Misspelling: Sendable, Hashable {
    public var word: String
    /// Characters from the end of the word to the end of the checked text, counted in grapheme clusters.
    public var distanceFromEnd: Int
    /// Best first.
    public var guesses: [String]
    /// The spell checker's own autocorrection, also first in `guesses`.
    public var correction: String?
    /// True when the word itself is dictionary-valid or short and must only be changed with strong local-model evidence.
    public var requiresContextualScore: Bool

    public init(
        word: String,
        distanceFromEnd: Int,
        guesses: [String],
        correction: String? = nil,
        requiresContextualScore: Bool = false
    ) {
        self.word = word
        self.distanceFromEnd = distanceFromEnd
        self.guesses = guesses
        self.correction = correction
        self.requiresContextualScore = requiresContextualScore
    }
}

@MainActor
public enum SpellCheck {
    nonisolated static let maxGuesses = 4
    nonisolated static let sentenceEnds: Set<Character> = [".", "!", "?", "\n", "。", "！", "？", "؟"]
    nonisolated private static let attachedToWord: Set<Character> = ["@", "#", "/", "\\", "_", "-", ":", "$", "%", "&", "=", "+", "~", "`", "*"]
    private nonisolated static let apostrophes: Set<Character> = ["'", "\u{2019}"]
    private nonisolated static let protectedDoubleCaps: Set<String> = ["KBps", "MBps", "GBps", "TBps"]

    public static func endsSentence(_ text: String) -> Bool {
        text.last.map { sentenceEnds.contains($0) } ?? false
    }

    /// True when `textBefore` ends a sentence that actually has words to check (skips blank lines and newlines
    /// immediately following `.`, `!`, `?`, or another newline).
    public static func endsNewSentence(_ textBefore: String) -> Bool {
        guard let last = textBefore.last, sentenceEnds.contains(last) else { return false }
        guard last.isNewline else { return true }
        var index = textBefore.dropLast().endIndex
        while index > textBefore.startIndex {
            let previous = textBefore.index(before: index)
            let char = textBefore[previous]
            if char == " " || char == "\t" {
                index = previous
                continue
            }
            return !sentenceEnds.contains(char)
        }
        return false
    }

    /// Whether a space or punctuation ends `textBefore`: only then can `lastWord` or `sentence` find a misspelling.
    /// An apostrophe right after a letter can still continue the word, as in "isn't" or "aujourd'hui".
    public static func finishesWord(_ textBefore: String) -> Bool {
        guard let last = textBefore.last else { return false }
        if apostrophes.contains(last) { return !(textBefore.dropLast().last?.isLetter ?? false) }
        return last.isWhitespace || last.isPunctuation
    }

    /// The word that a space or punctuation has just finished, with any apostrophes that end it.
    public static func lastWord(in textBefore: String, language: String?) -> Misspelling? {
        guard finishesWord(textBefore) else { return nil }
        let characters = Array(textBefore)
        guard let token = tokens(in: characters).last,
              characters[token.end..<(characters.count - 1)].allSatisfy(apostrophes.contains) else { return nil }
        let wordRange = token.start..<token.end
        if let stray = Contractions.strayContractions(in: characters, language: language)
            .last(where: { $0.range.upperBound == wordRange.upperBound }) {
            return stray.misspelling
        }
        return check(token, in: characters, language: language)
    }

    /// Every misspelled word (and optionally contextual candidates) in the sentence that ends `textBefore`.
    public static func sentence(
        endingAt textBefore: String, language: String?, includeContextual: Bool = false
    ) -> [Misspelling] {
        let characters = Array(textBefore)
        var end = characters.count
        while end > 0, characters[end - 1].isWhitespace || sentenceEnds.contains(characters[end - 1]) { end -= 1 }
        var start = end
        while start > 0, !sentenceEnds.contains(characters[start - 1]) { start -= 1 }
        return candidates(in: characters, range: start..<end, language: language, includeContextual: includeContextual)
    }

    /// Completed words in the current sentence up to the caret — trims an unfinished trailing word when typing
    /// so rapid-typing catch-up never flags a half-typed token.
    public static func completedSentence(
        in textBefore: String, language: String?, includeContextual: Bool = false
    ) -> [Misspelling] {
        let characters = Array(textBefore)
        var end = characters.count
        if !finishesWord(textBefore) {
            while end > 0, !characters[end - 1].isWhitespace && !sentenceEnds.contains(characters[end - 1]) { end -= 1 }
        }
        while end > 0, characters[end - 1].isWhitespace || sentenceEnds.contains(characters[end - 1]) { end -= 1 }
        var start = end
        while start > 0, !sentenceEnds.contains(characters[start - 1]) { start -= 1 }
        guard start < end else { return [] }
        return candidates(in: characters, range: start..<end, language: language, includeContextual: includeContextual)
    }

    /// Every misspelled word in `text`.
    public static func misspellings(in text: String, language: String?) -> [Misspelling] {
        let characters = Array(text)
        return candidates(in: characters, range: 0..<characters.count, language: language, includeContextual: false)
    }

    private static func candidates(
        in characters: [Character], range: Range<Int>, language: String?, includeContextual: Bool
    ) -> [Misspelling] {
        let stray = Contractions.strayContractions(in: characters, language: language)
            .filter { $0.range.lowerBound >= range.lowerBound && $0.range.upperBound <= range.upperBound }
        var taken = stray.map(\.range)
        var found: [(range: Range<Int>, misspelling: Misspelling)] = stray
        for token in tokens(in: characters) where token.start >= range.lowerBound && token.end <= range.upperBound {
            let tokenRange = token.start..<token.end
            guard !taken.contains(where: { $0.overlaps(tokenRange) }) else { continue }
            if let misspelling = check(token, in: characters, language: language) {
                taken.append(tokenRange)
                found.append((tokenRange, misspelling))
            }
        }
        if includeContextual {
            found.append(contentsOf: ContextualCandidates.candidates(
                in: characters, range: range, language: language, excluding: taken
            ))
        }
        return found
            .sorted { $0.misspelling.distanceFromEnd > $1.misspelling.distanceFromEnd }
            .map(\.misspelling)
    }

    /// Every misspelled word, replaced by the guess the model finds most likely in its place.
    public static func proposedEdits(
        in text: String, language: String?, textAfterLimit: Int = EditVerifier.defaultTextAfter, score: EditVerifier.Score
    ) async throws -> [ScoredEdit] {
        let characters = Array(text)
        let words = misspellings(in: text, language: language).map { misspelling in
            let end = characters.count - misspelling.distanceFromEnd
            return EditVerifier.Candidates(
                range: (end - misspelling.word.count)..<end, replacements: Array(misspelling.guesses.prefix(TypoJudge.scoredGuesses))
            )
        }
        return try await EditVerifier.best(of: words, in: characters, textAfterLimit: textAfterLimit, score: score)
    }

    struct Token: Equatable {
        var start: Int
        var end: Int
        var word: String
    }

    nonisolated static func tokens(in characters: [Character]) -> [Token] {
        var result: [Token] = []
        var start: Int?
        for offset in 0...characters.count {
            let inWord = offset < characters.count && isWordCharacter(characters, at: offset, start: start)
            switch (inWord, start) {
            case (true, nil):
                start = offset
            case (false, let wordStart?):
                result.append(Token(start: wordStart, end: offset, word: String(characters[wordStart..<offset])))
                start = nil
            default:
                break
            }
        }
        return result
    }

    private nonisolated static func isWordCharacter(_ characters: [Character], at offset: Int, start: Int?) -> Bool {
        let character = characters[offset]
        if character.isLetter || character.isNumber { return true }
        guard start != nil, apostrophes.contains(character), offset + 1 < characters.count else { return false }
        return characters[offset + 1].isLetter
    }

    nonisolated static func isAttached(start: Int, end: Int, in characters: [Character]) -> Bool {
        if start > 0, attachedToWord.contains(characters[start - 1]) || characters[start - 1] == "." { return true }
        if end < characters.count {
            let next = characters[end]
            if attachedToWord.contains(next) { return true }
            if next == "." || next == "'", end + 1 < characters.count, characters[end + 1].isLetter { return true }
        }
        return false
    }

    /// Detects a leading double-cap shift slip (`AAxxx` -> `Aaxxx`, length >= 4) while skipping acronyms,
    /// camelCase, brand names, and protected data-rate units (`KBps`, `MBps`, `GBps`, `TBps`).
    nonisolated static func doubleCapCandidate(for token: Token, in characters: [Character]) -> String? {
        let word = token.word
        guard word.count >= 4, !protectedDoubleCaps.contains(word),
              !isAttached(start: token.start, end: token.end, in: characters)
        else { return nil }
        let letters = Array(word)
        guard letters.allSatisfy(\.isLetter),
              letters[0].isUppercase, letters[1].isUppercase,
              letters.dropFirst(2).allSatisfy(\.isLowercase)
        else { return nil }
        return String([letters[0]]) + letters[1].lowercased() + String(letters.dropFirst(2))
    }

    static func isCheckable(_ token: Token, in characters: [Character]) -> Bool {
        let word = token.word
        guard word.count >= 3, word.allSatisfy({ $0.isLetter || apostrophes.contains($0) }) else { return false }
        if word.dropFirst().contains(where: \.isUppercase) { return false }
        if let first = word.first, first.isUppercase, !isSentenceStart(token.start, in: characters) { return false }
        return !isAttached(start: token.start, end: token.end, in: characters)
    }

    nonisolated static func isSentenceStart(_ offset: Int, in characters: [Character]) -> Bool {
        var index = offset - 1
        while index >= 0, characters[index] == " " || characters[index] == "\t" || characters[index] == "\"" || characters[index] == "(" {
            index -= 1
        }
        return index < 0 || sentenceEnds.contains(characters[index])
    }

    private static func check(_ token: Token, in characters: [Character], language: String?) -> Misspelling? {
        let checker = NSSpellChecker.shared
        let dictionary = dictionary(for: language)
        if let normalized = doubleCapCandidate(for: token, in: characters) {
            let valid = checker.checkSpelling(
                of: normalized.lowercased(), startingAt: 0, language: dictionary, wrap: false,
                inSpellDocumentWithTag: 0, wordCount: nil
            ).location == NSNotFound
            if valid {
                return Misspelling(
                    word: token.word,
                    distanceFromEnd: characters.count - token.end,
                    guesses: [normalized],
                    correction: normalized
                )
            }
            return nil
        }
        guard isCheckable(token, in: characters) else { return nil }
        let word = token.word
        let misspelled = checker.checkSpelling(
            of: word, startingAt: 0, language: dictionary, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil
        )
        guard misspelled.location != NSNotFound else { return nil }
        let range = NSRange(location: 0, length: (word as NSString).length)
        let language = dictionary ?? checker.language()
        let correction = checker.correction(forWordRange: range, in: word, language: language, inSpellDocumentWithTag: 0)
        let guesses = checker.guesses(forWordRange: range, in: word, language: language, inSpellDocumentWithTag: 0) ?? []
        var seen: Set<String> = [word]
        let ordered = ([correction].compactMap { $0 } + guesses)
            .map { matchingCase($0, of: word) }
            .filter { seen.insert($0).inserted }
        return Misspelling(
            word: word, distanceFromEnd: characters.count - token.end, guesses: Array(ordered.prefix(maxGuesses)),
            correction: correction.map { matchingCase($0, of: word) }
        )
    }

    nonisolated static func matchingCase(_ guess: String, of word: String) -> String {
        guard let first = word.first, first.isUppercase, let guessFirst = guess.first, guessFirst.isLowercase else { return guess }
        return guessFirst.uppercased() + guess.dropFirst()
    }

    static func dictionary(for language: String?) -> String? {
        guard let language else { return nil }
        let available = NSSpellChecker.shared.availableLanguages
        if available.contains(language) { return language }
        let base = language.split(separator: "-").first.map(String.init) ?? language
        if let preferred = Locale.current.region.map({ base + "_" + $0.identifier }), available.contains(preferred) {
            return preferred
        }
        return available.first { $0 == base || $0.hasPrefix(base + "_") }
    }
}
