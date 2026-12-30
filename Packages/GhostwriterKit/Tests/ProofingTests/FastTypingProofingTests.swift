import Testing
@testable import Proofing

@Suite struct TypoDecisionPolicy {
    private let endFix = TypoFix(word: "ypre", correction: "type", distanceFromEnd: 1)
    private let earlierFix = TypoFix(word: "recieve", correction: "receive", distanceFromEnd: 10)

    @Test func returnsNoneWhenNoFixes() {
        let action = TypoDecision.decide(
            fixes: [], allConfident: true, textBefore: "hello ",
            autoFixEnabled: true, isSentenceEnd: false, languageSupported: true
        )
        #expect(action == .none)
    }

    @Test func automaticModeAppliesConfidentAndOfferedSingleWordFixes() {
        let confident = TypoDecision.decide(
            fixes: [endFix], allConfident: true, textBefore: "to ypre ",
            autoFixEnabled: true, conservativeAutoFix: false, isSentenceEnd: false, languageSupported: true
        )
        let offered = TypoDecision.decide(
            fixes: [endFix], allConfident: false, textBefore: "to ypre ",
            autoFixEnabled: true, conservativeAutoFix: false, isSentenceEnd: false, languageSupported: true
        )
        #expect(confident == .autoApplyWord(endFix))
        #expect(offered == .autoApplyWord(endFix))
    }

    @Test func conservativeModeOffersNonConfidentFixes() {
        let offered = TypoDecision.decide(
            fixes: [endFix], allConfident: false, textBefore: "to ypre ",
            autoFixEnabled: true, conservativeAutoFix: true, isSentenceEnd: false, languageSupported: true
        )
        let confident = TypoDecision.decide(
            fixes: [endFix], allConfident: true, textBefore: "to ypre ",
            autoFixEnabled: true, conservativeAutoFix: true, isSentenceEnd: false, languageSupported: true
        )
        #expect(offered == .offer([endFix]))
        #expect(confident == .autoApplyWord(endFix))
    }

    @Test func automaticModeCatchesUpEarlierFixesNotAtCaret() {
        let action = TypoDecision.decide(
            fixes: [earlierFix], allConfident: false, textBefore: "I recieve it now",
            autoFixEnabled: true, conservativeAutoFix: false, isSentenceEnd: false, languageSupported: true
        )
        #expect(action == .autoApplySentence([earlierFix]))
    }

    @Test func sentenceEndAppliesAsSingleBatchInAutomaticMode() {
        let batch = [earlierFix, endFix]
        let auto = TypoDecision.decide(
            fixes: batch, allConfident: false, textBefore: "I recieve teh ypre.",
            autoFixEnabled: true, conservativeAutoFix: false, isSentenceEnd: true, languageSupported: true
        )
        let conservative = TypoDecision.decide(
            fixes: batch, allConfident: false, textBefore: "I recieve teh ypre.",
            autoFixEnabled: true, conservativeAutoFix: true, isSentenceEnd: true, languageSupported: true
        )
        #expect(auto == .autoApplySentence(batch))
        #expect(conservative == .offer(batch))
    }

    @Test func offersWhenAutoFixDisabledOrLanguageUnsupported() {
        let disabled = TypoDecision.decide(
            fixes: [endFix], allConfident: true, textBefore: "to ypre ",
            autoFixEnabled: false, isSentenceEnd: false, languageSupported: true
        )
        let unsupported = TypoDecision.decide(
            fixes: [endFix], allConfident: true, textBefore: "to ypre ",
            autoFixEnabled: true, isSentenceEnd: false, languageSupported: false
        )
        #expect(disabled == .offer([endFix]))
        #expect(unsupported == .offer([endFix]))
    }
}

@MainActor @Suite struct SentenceEndAndCatchUp {
    @Test func detectsNewlineAsSentenceEnd() {
        #expect(SpellCheck.endsSentence("Done\n"))
        #expect(SpellCheck.endsSentence("Done."))
        #expect(SpellCheck.endsSentence("Done!"))
        #expect(SpellCheck.endsSentence("Done?"))
        #expect(!SpellCheck.endsSentence("Done"))
    }

    @Test func skipsBlankLinesAndNewlinesRightAfterPunctuation() {
        #expect(SpellCheck.endsNewSentence("Done\n"))
        #expect(SpellCheck.endsNewSentence("Done."))
        #expect(!SpellCheck.endsNewSentence("Done.\n"))
        #expect(!SpellCheck.endsNewSentence("Done.\n\n"))
        #expect(!SpellCheck.endsNewSentence("\n"))
    }

    @Test func findsTyposBeforeTrailingNewline() {
        let typos = SpellCheck.sentence(endingAt: "Old sentnce.\nI recieve teh mail\n", language: "en")
        #expect(typos.map(\.word) == ["recieve", "teh"])
    }

    @Test func completedSentenceIgnoresUnfinishedTrailingWord() {
        let typos = SpellCheck.completedSentence(in: "I recieve teh ne", language: "en")
        #expect(typos.map(\.word) == ["recieve", "teh"])
    }

    @Test func sentenceBatchAppliesAndRevertsCleanly() throws {
        let text = "I recieve teh mail and al ot of fats."
        let fixes = [
            TypoFix(word: "recieve", correction: "receive", distanceFromEnd: 28),
            TypoFix(word: "teh", correction: "the", distanceFromEnd: 24),
            TypoFix(word: "al ot", correction: "a lot", distanceFromEnd: 9),
            TypoFix(word: "fats", correction: "fast", distanceFromEnd: 1, isContextual: true),
        ]
        let tail = try #require(TypoFix.tail(of: text, applying: fixes))
        #expect(tail.original == "recieve teh mail and al ot of fats.")
        #expect(tail.corrected == "receive the mail and a lot of fast.")
        let edit = Proofread(original: tail.original, corrected: tail.corrected)
        let appliedText = String(text.dropLast(tail.original.count)) + tail.corrected
        #expect(edit.canRevert(textBefore: appliedText, selectedText: ""))
        #expect(!edit.canRevert(textBefore: appliedText + " extra", selectedText: ""))
        #expect(!edit.canRevert(textBefore: appliedText, selectedText: "fast"))
        #expect(edit.reverted.corrected == tail.original)
    }
}

@MainActor @Suite struct MechanicalSlips {
    @Test func detectsLeadingDoubleCapSlips() throws {
        let sounds = try #require(SpellCheck.lastWord(in: "SOunds ", language: "en"))
        #expect(sounds.word == "SOunds")
        #expect(sounds.guesses.first == "Sounds")
        let this = try #require(SpellCheck.lastWord(in: "THis ", language: "en"))
        #expect(this.word == "THis")
        #expect(this.guesses.first == "This")
    }

    @Test func skipsAcronymsMixedCaseBrandsAndUnits() {
        for word in ["GPU", "HTTP", "URL", "API", "iPhone", "SwiftUI", "URLSession", "PostgreSQL", "GitHub", "MBps"] {
            #expect(SpellCheck.lastWord(in: "use \(word) ", language: "en") == nil, "\(word)")
        }
        #expect(SpellCheck.lastWord(in: "ping @SOunds ", language: "en") == nil)
        #expect(SpellCheck.lastWord(in: "visit SOunds.com ", language: "en") == nil)
    }

    @Test func detectsStraySemicolonContractions() throws {
        let cases: [(String, String)] = [
            ("I;m", "I'm"),
            ("don;t", "don't"),
            ("didn;t", "didn't"),
            ("can;t", "can't"),
            ("isn;t", "isn't"),
            ("it;s", "it's"),
            ("that;s", "that's"),
        ]
        for (raw, expected) in cases {
            let typo = try #require(SpellCheck.lastWord(in: "say \(raw) ", language: "en"), "\(raw)")
            #expect(typo.word == raw)
            #expect(typo.guesses.first == expected)
        }
    }

    @Test func leavesClauseSemicolonsCodeAndNonEnglishAlone() {
        #expect(SpellCheck.lastWord(in: "done; next ", language: "en") == nil)
        #expect(SpellCheck.lastWord(in: "call foo;bar ", language: "en") == nil)
        #expect(SpellCheck.lastWord(in: "a;b ", language: "en") == nil)
        #expect(SpellCheck.lastWord(in: "src/don;t ", language: "en") == nil)
        #expect(SpellCheck.lastWord(in: "DON;T ", language: "en") == nil)
        #expect(SpellCheck.lastWord(in: "voir I;m ", language: "fr") == nil)
    }

    @Test func mergesStrayContractionsInsideSentence() {
        let typos = SpellCheck.sentence(endingAt: "Interstingly I;m going.", language: "en")
        #expect(typos.map(\.word) == ["Interstingly", "I;m"])
        #expect(typos.map { $0.guesses.first } == ["Interestingly", "I'm"])
    }
}

@MainActor @Suite struct ContextualCorrections {
    @Test func skipsContextualCandidatesUnlessRequested() {
        #expect(SpellCheck.sentence(endingAt: "I type very fats.", language: "en", includeContextual: false).isEmpty)
        let contextual = SpellCheck.sentence(endingAt: "I type very fats.", language: "en", includeContextual: true)
        #expect(contextual.contains { $0.word == "fats" && $0.guesses.first == "fast" && $0.requiresContextualScore })
    }

    @Test func detectsSplitWordAndAvoidsDuplicateSubToken() {
        let contextual = SpellCheck.sentence(endingAt: "There are al ot of bugs.", language: "en", includeContextual: true)
        #expect(contextual.contains { $0.word == "al ot" && $0.guesses.first == "a lot" && $0.requiresContextualScore })
        #expect(!contextual.contains { $0.word == "ot" })
    }

    @Test func ranksLikelyShortCompletionsAheadOfAlphabeticalTruncation() {
        let ranked = ContextualCandidates.rankedShortCompletions(
            for: "fi",
            dictionaryCompletions: ["fi", "fib", "fid", "fig", "fin", "fir", "fit", "fix"],
            limit: 4
        )
        #expect(ranked.first == "fix")
        #expect(ContextualCandidates.rankedShortCompletions(for: "no", dictionaryCompletions: ["no", "nod", "nor", "not"], limit: 4).isEmpty)
    }

    @Test func skipsHyphenatedShortTokens() {
        let contextual = SpellCheck.sentence(endingAt: "Connected to wi-fi.", language: "en", includeContextual: true)
        #expect(!contextual.contains { $0.word == "fi" })
    }

    @Test func neverChangesDictionaryValidWordWithoutLocalModel() async {
        let fats = Misspelling(word: "fats", distanceFromEnd: 1, guesses: ["fast"], requiresContextualScore: true)
        let fi = Misspelling(word: "fi", distanceFromEnd: 1, guesses: ["fix", "if", "fit", "fin"], requiresContextualScore: true)
        #expect(await TypoJudge().judge(fats, score: nil).verdict == .keep)
        #expect(await TypoJudge().judge(fi, score: nil).verdict == .keep)
    }

    @Test func requiresStrongLocalModelEvidenceForContextualCandidates() async {
        let fats = Misspelling(word: "fats", distanceFromEnd: 1, guesses: ["fast"], requiresContextualScore: true)
        let fi = Misspelling(word: "fi", distanceFromEnd: 1, guesses: ["fix", "if", "fit", "fin"], requiresContextualScore: true)

        #expect(await TypoJudge().judge(fats) { ["fats": -12, "fast": -4][$0] ?? -99 }.verdict == .autoFix("fast"))
        #expect(await TypoJudge().judge(fats) { ["fats": -4, "fast": -9][$0] ?? -99 }.verdict == .keep)
        #expect(await TypoJudge().judge(fats) { ["fats": -8, "fast": -5][$0] ?? -99 }.verdict == .keep)

        #expect(await TypoJudge().judge(fi) { ["fi": -12, "fix": -3, "if": -10, "fit": -11, "fin": -12][$0] ?? -99 }.verdict == .autoFix("fix"))
        #expect(await TypoJudge().judge(fi) { ["fi": -5, "fix": -6, "if": -7][$0] ?? -99 }.verdict == .keep)
    }
}
