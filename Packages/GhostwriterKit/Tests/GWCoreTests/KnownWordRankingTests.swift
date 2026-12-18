import Testing
@testable import GWCore

@Suite struct KnownWordRankingTests {
    @Test func promotesEstablishedWordsBySessionFrequency() {
        let candidates = ["form", "from", "foam", "firm"]
        let counts = ["from": 12, "foam": 5, "firm": 2]
        #expect(KnownWordRanking.rank(candidates, sessionCounts: counts, minimumSessions: 3) == [
            "from", "foam", "form", "firm"
        ])
    }

    @Test func leavesUnestablishedCandidatesInSpellCheckerOrder() {
        let candidates = ["teh", "the", "ten", "tech"]
        let counts = ["the": 2, "ten": 1, "tech": 2]
        #expect(KnownWordRanking.rank(candidates, sessionCounts: counts, minimumSessions: 3) == candidates)
    }

    @Test func preservesOriginalOrderForEqualFrequencies() {
        let candidates = ["their", "there", "they're"]
        let counts = ["their": 5, "there": 5, "they're": 5]
        #expect(KnownWordRanking.rank(candidates, sessionCounts: counts, minimumSessions: 3) == candidates)
    }

    @Test func matchesVocabularyWithoutCaseSensitivity() {
        #expect(KnownWordRanking.rank(
            ["kubernets", "KUBERNETES", "Kuberneets"],
            sessionCounts: ["kubernetes": 7],
            minimumSessions: 3
        ) == ["KUBERNETES", "kubernets", "Kuberneets"])
    }

    @Test func matchesVocabularyWithoutLatinDiacritics() {
        #expect(KnownWordRanking.rank(
            ["caff", "café", "caffee"],
            sessionCounts: ["cafe": 7],
            minimumSessions: 3
        ) == ["café", "caff", "caffee"])
    }

    @Test func doesNotPromoteCandidatesWhenTheHistoryIsEmpty() {
        let candidates = ["their", "there", "they're"]
        #expect(KnownWordRanking.rank(candidates, sessionCounts: [:], minimumSessions: 3) == candidates)
    }

    @Test func phraseAssociationOutranksGeneralWordFrequency() {
        let candidates = ["form", "from", "foam"]
        let counts = ["form": 20, "from": 4, "foam": 5]
        let context = ["from": 0.8, "foam": 0.2]
        #expect(KnownWordRanking.rank(
            candidates, sessionCounts: counts, contextualWeights: context, minimumSessions: 3
        ) == ["from", "foam", "form"])
    }

    @Test func preservesOriginalOrderWhenContextAndFrequencyAreEqual() {
        let candidates = ["their", "there", "they're"]
        let counts = ["their": 4, "there": 4, "they're": 4]
        let context = ["their": 0.5, "there": 0.5, "they're": 0.5]
        #expect(KnownWordRanking.rank(
            candidates, sessionCounts: counts, contextualWeights: context, minimumSessions: 3
        ) == candidates)
    }

    @Test func prioritizesSingleCharacterInsertionsAndOmissions() {
        #expect(KnownWordRanking.rank(
            ["tommorrow", "tomorrow", "tomorow"],
            sessionCounts: [:],
            typedWord: "tomorow",
            minimumSessions: 3
        ) == ["tomorrow", "tommorrow", "tomorow"])
        #expect(KnownWordRanking.isSingleInsertionOrOmission("tomorow", "tomorrow"))
        #expect(KnownWordRanking.isSingleInsertionOrOmission("tommorrow", "tomorrow"))
    }

    @Test func doesNotTreatSubstitutionsOrTranspositionsAsInsertionOrOmission() {
        #expect(!KnownWordRanking.isSingleInsertionOrOmission("teh", "the"))
        #expect(!KnownWordRanking.isSingleInsertionOrOmission("form", "from"))
        #expect(!KnownWordRanking.isSingleInsertionOrOmission("recieve", "receive"))
    }

    @Test func phraseContextStillOutranksSingleCharacterEditPriority() {
        #expect(KnownWordRanking.rank(
            ["tomorow", "tomorrow"],
            sessionCounts: [:],
            contextualWeights: ["tomorow": 0.8],
            typedWord: "tomorow",
            minimumSessions: 3
        ) == ["tomorow", "tomorrow"])
    }

    @Test func normalizesDiacriticsInPhraseAssociations() {
        #expect(KnownWordRanking.rank(
            ["caff", "cafe"],
            sessionCounts: [:],
            contextualWeights: ["café": 0.8],
            minimumSessions: 3
        ) == ["cafe", "caff"])
    }
}
