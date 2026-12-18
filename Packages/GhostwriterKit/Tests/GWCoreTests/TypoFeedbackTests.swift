import Testing
@testable import GWCore

@Suite struct TypoFeedbackTests {
    @Test func requiresRepeatedAcceptanceBeforeLearning() {
        var feedback = TypoFeedback()
        feedback.recordAccepted("teh", correction: "the")
        #expect(feedback.learnedCorrection(for: "teh") == nil)

        feedback.recordAccepted("teh", correction: "the")
        #expect(feedback.learnedCorrection(for: "TEH") == "the")
    }

    @Test func rejectionCanRetractAnEarlierLearnedCorrection() {
        var feedback = TypoFeedback()
        feedback.recordAccepted("teh", correction: "the")
        feedback.recordAccepted("teh", correction: "the")
        #expect(feedback.learnedCorrection(for: "teh") == "the")

        feedback.recordRejected("teh", correction: "the")
        #expect(feedback.learnedCorrection(for: "teh") == "the")

        feedback.recordRejected("teh", correction: "the")
        #expect(feedback.learnedCorrection(for: "teh") == nil)
    }

    @Test func selectsTheCorrectionWithTheLargestNetAcceptanceCount() {
        var feedback = TypoFeedback()
        feedback.recordAccepted("teh", correction: "the")
        feedback.recordAccepted("teh", correction: "the")
        feedback.recordAccepted("teh", correction: "ten")
        feedback.recordAccepted("teh", correction: "ten")
        feedback.recordAccepted("teh", correction: "ten")
        #expect(feedback.learnedCorrection(for: "teh") == "ten")
    }

    @Test func resolvesEqualWeightsDeterministically() {
        var feedback = TypoFeedback()
        feedback.recordAccepted("teh", correction: "the")
        feedback.recordAccepted("teh", correction: "the")
        feedback.recordAccepted("teh", correction: "ten")
        feedback.recordAccepted("teh", correction: "ten")
        #expect(feedback.learnedCorrection(for: "teh") == "ten")
    }

    @Test func persistsOnlyBoundedWordPairRecords() {
        var feedback = TypoFeedback()
        for index in 0..<(TypoFeedback.recordLimit + 8) {
            feedback.recordAccepted("typo\(index)", correction: "word\(index)")
        }
        #expect(feedback.serializedRecords.count == TypoFeedback.recordLimit)
        #expect(feedback.learnedCorrection(for: "typo0") == nil)
    }

    @Test func ignoresMalformedStoredRecords() {
        let feedback = TypoFeedback(records: ["not-a-valid-record", "dGVo|dGhl|two|zero"])
        #expect(feedback.learnedCorrection(for: "teh") == nil)
    }

    @Test func keepsSentenceInitialAndMidSentenceCorrectionsSeparate() {
        var feedback = TypoFeedback()
        feedback.recordAccepted("teh", correction: "the")
        feedback.recordAccepted("teh", correction: "the")
        feedback.recordAccepted("Teh", correction: "The")
        feedback.recordAccepted("Teh", correction: "The")

        #expect(feedback.learnedCorrection(for: "teh") == "the")
        #expect(feedback.learnedCorrection(for: "Teh") == "The")
    }

    @Test func caseVariantsDoNotMigrateEachOthersVersionedRecords() {
        var feedback = TypoFeedback()
        feedback.recordAccepted("openai", correction: "OpenAI")
        feedback.recordAccepted("openai", correction: "OpenAI")
        feedback.recordAccepted("Openai", correction: "OpenAI")
        feedback.recordAccepted("Openai", correction: "OpenAI")

        #expect(feedback.learnedCorrection(for: "openai") == "OpenAI")
        #expect(feedback.learnedCorrection(for: "Openai") == "OpenAI")
    }

    @Test func readsLegacyRecordsAndAdaptsTheirInitialCase() {
        let feedback = TypoFeedback(records: ["dGVo|dGhl|2|0"])
        #expect(feedback.learnedCorrection(for: "teh") == "the")
        #expect(feedback.learnedCorrection(for: "Teh") == "The")
    }

    @Test func migratesLegacyAcceptanceCountersWhenAddingFeedback() {
        var feedback = TypoFeedback(records: ["dGVo|dGhl|2|0"])
        feedback.recordAccepted("teh", correction: "the")
        #expect(feedback.serializedRecords.count == 1)
        #expect(feedback.learnedCorrection(for: "teh") == "the")
    }

    @Test func rejectionCanRetractALegacyLearnedCorrection() {
        var feedback = TypoFeedback(records: ["dGVo|dGhl|2|0"])
        feedback.recordRejected("teh", correction: "the")
        #expect(feedback.learnedCorrection(for: "teh") == "the")
        feedback.recordRejected("teh", correction: "the")
        #expect(feedback.learnedCorrection(for: "teh") == nil)
    }
}
