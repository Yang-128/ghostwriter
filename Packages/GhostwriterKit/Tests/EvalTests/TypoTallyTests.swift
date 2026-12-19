import Foundation
import Testing
@testable import gw_eval

@Suite struct TypoTallyTests {
    private func result(_ kind: String, _ truth: String, operation: String? = nil) -> TypoResult {
        TypoResult(id: UUID().uuidString, lang: "en", kind: kind, operation: operation,
                   typed: "typed", truth: truth, spellMilliseconds: 0)
    }

    @Test func distinguishesOffersAutomaticFixesAndCleanFalsePositives() {
        let tally = TypoTally([
            (result("typo", "tomorrow"), .autoFix("tomorrow")),
            (result("typo", "hello"), .offer("help")),
            (result("typo", "world"), .keep),
            (result("clean", "word"), .autoFix("ward")),
            (result("clean", "name"), .keep),
        ])
        #expect(tally.typoRows == 3)
        #expect(tally.cleanRows == 2)
        #expect(tally.offered == 3)
        #expect(tally.offeredRight == 1)
        #expect(tally.typosFixed == 1)
        #expect(tally.cleanFlagged == 1)
        #expect(tally.autoFixed == 2)
        #expect(tally.autoFixedRight == 1)
        #expect(tally.typosAutoFixed == 1)
        #expect(tally.cleanAutoFixed == 1)
        #expect(tally.offerPrecision == 1.0 / 3.0)
        #expect(tally.recall == 1.0 / 3.0)
        #expect(tally.falseFlags == 0.5)
        #expect(tally.autoFixPrecision == 0.5)
        #expect(tally.autoFixCoverage == 1.0 / 3.0)
    }

    @Test func emptyGroupsHaveNoRates() {
        let tally = TypoTally([])
        #expect(tally.offerPrecision == nil)
        #expect(tally.recall == nil)
        #expect(tally.falseFlags == nil)
        #expect(tally.autoFixPrecision == nil)
        #expect(tally.autoFixCoverage == nil)
    }

    @Test func operationBreakdownIsEncoded() throws {
        let insertion = TypoTally([(result("typo", "hello", operation: "insertion"), .offer("hello"))])
        let omission = TypoTally([(result("typo", "world", operation: "omission"), .keep)])
        let config = TypoConfig(name: "test", offerMargin: 3, autoFixMargin: 8,
                                all: TypoTally([]), byLanguage: [:],
                                byOperation: ["insertion": insertion, "omission": omission])
        let json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(config)) as? [String: Any])
        let operations = try #require(json["byOperation"] as? [String: [String: Any]])
        #expect(operations["insertion"]?["offeredRight"] as? Int == 1)
        #expect(operations["omission"]?["offeredRight"] as? Int == 0)
    }
}
