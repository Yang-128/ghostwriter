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
            ["Kubernetes", "kubernets", "KuberneTes"],
            sessionCounts: ["kubernetes": 7],
            minimumSessions: 3
        ) == ["Kubernetes", "kubernets", "KuberneTes"])
    }

    @Test func doesNotPromoteCandidatesWhenTheHistoryIsEmpty() {
        let candidates = ["their", "there", "they're"]
        #expect(KnownWordRanking.rank(candidates, sessionCounts: [:], minimumSessions: 3) == candidates)
    }
}
