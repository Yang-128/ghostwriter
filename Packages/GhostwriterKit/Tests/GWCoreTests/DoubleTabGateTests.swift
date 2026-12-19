import Foundation
import GWCore
import Testing

@Suite struct DoubleTabGateTests {
    @Test func acceptsWithinWindowAndConsumesPair() {
        var gate = DoubleTabGate<String>()
        let start = ContinuousClock.now
        #expect(!gate.press(in: "a", at: start))
        #expect(gate.press(in: "a", at: start + .milliseconds(350)))
        #expect(!gate.press(in: "a", at: start + .milliseconds(351)))
    }

    @Test func latePressStartsNewPair() {
        var gate = DoubleTabGate<String>()
        let start = ContinuousClock.now
        #expect(!gate.press(in: "a", at: start))
        #expect(!gate.press(in: "a", at: start + .milliseconds(351)))
        #expect(gate.press(in: "a", at: start + .milliseconds(500)))
    }

    @Test func fieldChangeAndResetBreakPair() {
        var gate = DoubleTabGate<String>()
        let start = ContinuousClock.now
        #expect(!gate.press(in: "a", at: start))
        #expect(!gate.press(in: "b", at: start + .milliseconds(20)))
        #expect(!gate.press(in: "a", at: start + .milliseconds(40)))
        gate.reset()
        #expect(!gate.press(in: "a", at: start + .milliseconds(60)))
    }

    @Test func backwardsTimeDoesNotAccept() {
        var gate = DoubleTabGate<String>()
        let start = ContinuousClock.now
        #expect(!gate.press(in: "a", at: start))
        #expect(!gate.press(in: "a", at: start - .milliseconds(1)))
    }
}
