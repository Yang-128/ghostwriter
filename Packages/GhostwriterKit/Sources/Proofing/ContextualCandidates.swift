import AppKit

/// Local contextual candidates for dictionary-valid slips, split-word mistakes, and short 2-letter completions.
/// Every returned `Misspelling` sets `requiresContextualScore = true` so it is never modified without strong
/// local sentence-model evidence.
@MainActor
public enum ContextualCandidates {
    /// High-frequency dictionary-valid slips and adjacent-letter transpositions (lowercased).
    nonisolated static let wordConfusions: [String: [String]] = [
        "fats": ["fast"],
        "form": ["from"],
        "iso": ["so", "is"],
        "se": ["see", "so"],
        "fi": ["fix", "if"],
        "fo": ["of", "for"],
        "si": ["is", "so"],
        "ot": ["to"],
        "fro": ["for"],
        "nto": ["not"],
        "nad": ["and"],
        "cna": ["can"],
        "thna": ["than"],
        "thne": ["then"],
        "sing": ["sign"],
        "sign": ["sing"],
        "calm": ["claim"],
        "dairy": ["diary"],
        "trial": ["trail"],
        "trail": ["trial"],
        "quite": ["quiet"],
        "quiet": ["quite"],
        "angle": ["angel"],
        "angel": ["angle"],
    ]

    /// Common two-word split mistakes (lowercased, single space between parts).
    nonisolated static let splitWords: [String: String] = [
        "al ot": "a lot",
        "be cause": "because",
        "be fore": "before",
        "be tween": "between",
        "be side": "beside",
        "be come": "become",
        "be hind": "behind",
        "be low": "below",
        "be yond": "beyond",
        "to day": "today",
        "to night": "tonight",
        "to morrow": "tomorrow",
        "to gether": "together",
        "to ward": "toward",
        "to wards": "towards",
        "in to": "into",
        "on to": "onto",
        "up on": "upon",
        "with out": "without",
        "with in": "within",
        "can not": "cannot",
        "may be": "maybe",
        "any way": "anyway",
        "any one": "anyone",
        "any thing": "anything",
        "any where": "anywhere",
        "every one": "everyone",
        "every thing": "everything",
        "every where": "everywhere",
        "some one": "someone",
        "some thing": "something",
        "some where": "somewhere",
        "some times": "sometimes",
        "some how": "somehow",
        "some what": "somewhat",
        "no thing": "nothing",
        "no where": "nowhere",
        "how ever": "however",
        "what ever": "whatever",
        "when ever": "whenever",
        "where ever": "wherever",
        "who ever": "whoever",
        "there fore": "therefore",
        "other wise": "otherwise",
        "mean while": "meanwhile",
        "under stand": "understand",
        "al ready": "already",
        "al ways": "always",
        "al most": "almost",
        "al though": "although",
        "al so": "also",
        "a bout": "about",
        "a round": "around",
        "a cross": "across",
        "a long": "along",
        "a mong": "among",
        "a gain": "again",
        "a way": "away",
        "a head": "ahead",
        "a lone": "alone",
        "a side": "aside",
        "a part": "apart",
        "a live": "alive",
        "a sleep": "asleep",
        "a wake": "awake",
        "my self": "myself",
        "your self": "yourself",
        "him self": "himself",
        "her self": "herself",
        "it self": "itself",
        "our selves": "ourselves",
        "them selves": "themselves",
        "for get": "forget",
        "per haps": "perhaps",
        "over all": "overall",
        "back ground": "background",
        "out side": "outside",
        "in side": "inside",
        "through out": "throughout",
        "in deed": "indeed",
        "in stead": "instead",
        "re ally": "really",
        "re turn": "return",
        "un til": "until",
    ]

    /// Priority 3-letter completions for 2-letter prefixes so common words like `fix` are not dropped
    /// by alphabetical truncation of `NSSpellChecker.completions`.
    nonisolated static let priorityShortCompletions: [String: [String]] = [
        "fi": ["fix", "fit", "fin"],
        "se": ["see", "set", "sec"],
        "th": ["the"],
        "wh": ["who", "why"],
        "ca": ["can", "car"],
        "ha": ["has", "had"],
        "wa": ["was", "way"],
        "yo": ["you"],
        "ar": ["are"],
        "bu": ["but", "buy"],
        "fo": ["for"],
        "ge": ["get"],
        "ma": ["may", "man"],
        "ne": ["new"],
        "ou": ["out", "our"],
        "sa": ["say", "saw"],
        "wi": ["win", "wit"],
    ]

    /// Common 2-letter English words that should not be expanded via completion ranking.
    nonisolated private static let commonTwoLetterWords: Set<String> = [
        "am", "an", "as", "at", "be", "by", "do", "go", "he", "hi", "if", "in", "is", "it",
        "me", "my", "no", "of", "ok", "on", "or", "so", "to", "up", "us", "we",
    ]

    /// Ranks 3-letter completions for a 2-letter word, placing high-frequency priority words before
    /// alphabetical dictionary completions so words like `fix` are never truncated away.
    nonisolated public static func rankedShortCompletions(
        for word: String, dictionaryCompletions: [String], limit: Int = SpellCheck.maxGuesses
    ) -> [String] {
        let lower = word.lowercased()
        guard lower.count == 2, lower.allSatisfy(\.isLetter), !commonTwoLetterWords.contains(lower) else {
            return []
        }
        var seen: Set<String> = [lower]
        var ranked: [String] = []
        let priority = priorityShortCompletions[lower] ?? []
        let filteredDictionary = dictionaryCompletions
            .map { $0.lowercased() }
            .filter { $0.count == 3 && $0.hasPrefix(lower) && $0.allSatisfy(\.isLetter) }
        for candidate in priority + filteredDictionary {
            guard seen.insert(candidate).inserted else { continue }
            ranked.append(SpellCheck.matchingCase(candidate, of: word))
            if ranked.count >= limit { break }
        }
        return ranked
    }

    /// Returns contextual candidates within `start..<end` of `characters`, excluding any range overlapping `excluded`.
    /// Only runs for English (or unspecified language) to keep latency bounded and precision high.
    static func candidates(
        in characters: [Character],
        range sentenceRange: Range<Int>,
        language: String?,
        excluding excluded: [Range<Int>]
    ) -> [(range: Range<Int>, misspelling: Misspelling)] {
        guard language == nil || Contractions.isEnglish(language) else { return [] }
        let sentenceTokens = SpellCheck.tokens(in: characters)
            .filter { $0.start >= sentenceRange.lowerBound && $0.end <= sentenceRange.upperBound }
        var taken = excluded
        var results: [(range: Range<Int>, misspelling: Misspelling)] = []

        func overlapsTaken(_ range: Range<Int>) -> Bool {
            taken.contains { $0.overlaps(range) }
        }

        // 1. Split-word mistakes take priority over single-word confusion checks on the same tokens.
        if sentenceTokens.count >= 2 {
            for index in 0..<(sentenceTokens.count - 1) {
                let first = sentenceTokens[index]
                let second = sentenceTokens[index + 1]
                let gap = characters[first.end..<second.start]
                guard !gap.isEmpty, gap.allSatisfy({ $0 == " " || $0 == "\t" }) else { continue }
                let pairRange = first.start..<second.end
                guard !overlapsTaken(pairRange),
                      first.word.allSatisfy(\.isLetter), second.word.allSatisfy(\.isLetter),
                      !SpellCheck.isAttached(start: first.start, end: second.end, in: characters)
                else { continue }
                // Skip capitalized second words (e.g. proper nouns) and mid-sentence capitalized first words.
                if second.word.contains(where: \.isUppercase) { continue }
                if first.word.dropFirst().contains(where: \.isUppercase) { continue }
                if first.word.first?.isUppercase == true, !SpellCheck.isSentenceStart(first.start, in: characters) { continue }
                let key = first.word.lowercased() + " " + second.word.lowercased()
                guard let merged = splitWords[key] else { continue }
                let raw = String(characters[pairRange])
                let replacement = SpellCheck.matchingCase(merged, of: first.word)
                taken.append(pairRange)
                results.append((
                    range: pairRange,
                    misspelling: Misspelling(
                        word: raw,
                        distanceFromEnd: characters.count - second.end,
                        guesses: [replacement],
                        correction: nil,
                        requiresContextualScore: true
                    )
                ))
            }
        }

        // 2. Single-word dictionary-valid confusions and ranked 2-letter completions.
        for token in sentenceTokens {
            let tokenRange = token.start..<token.end
            guard !overlapsTaken(tokenRange),
                  token.word.allSatisfy(\.isLetter),
                  !SpellCheck.isAttached(start: token.start, end: token.end, in: characters),
                  !token.word.dropFirst().contains(where: \.isUppercase)
            else { continue }
            if token.word.first?.isUppercase == true, !SpellCheck.isSentenceStart(token.start, in: characters) { continue }
            let lower = token.word.lowercased()
            var candidates: [String] = []
            var seen: Set<String> = [token.word]
            if let confusions = wordConfusions[lower] {
                for guess in confusions {
                    let cased = SpellCheck.matchingCase(guess, of: token.word)
                    if seen.insert(cased).inserted { candidates.append(cased) }
                }
            }
            if lower.count == 2, !commonTwoLetterWords.contains(lower) {
                let dictCompletions = shortCompletions(for: lower, language: language)
                for guess in rankedShortCompletions(for: token.word, dictionaryCompletions: dictCompletions) {
                    if seen.insert(guess).inserted { candidates.append(guess) }
                }
            }
            guard !candidates.isEmpty else { continue }
            taken.append(tokenRange)
            results.append((
                range: tokenRange,
                misspelling: Misspelling(
                    word: token.word,
                    distanceFromEnd: characters.count - token.end,
                    guesses: Array(candidates.prefix(SpellCheck.maxGuesses)),
                    correction: nil,
                    requiresContextualScore: true
                )
            ))
        }

        return results.sorted { $0.misspelling.distanceFromEnd > $1.misspelling.distanceFromEnd }
    }

    private static func shortCompletions(for word: String, language: String?) -> [String] {
        let checker = NSSpellChecker.shared
        let dictionary = SpellCheck.dictionary(for: language)
        let range = NSRange(location: 0, length: (word as NSString).length)
        return checker.completions(forPartialWordRange: range, in: word, language: dictionary, inSpellDocumentWithTag: 0) ?? []
    }
}
