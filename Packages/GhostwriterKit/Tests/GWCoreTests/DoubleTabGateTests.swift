import Foundation
import GWCore
import Testing

@Suite struct DoubleTabGateTests {
    @Test func acceptsWithinWindowAndConsumesPair() {
        var gate = DoubleTabGate<String>()
        let start = ContinuousClock.now
        let first = gate.press(in: "a", at: start)
        let second = gate.press(in: "a", at: start + .milliseconds(350))
        let third = gate.press(in: "a", at: start + .milliseconds(351))
        #expect(!first)
        #expect(second)
        #expect(!third)
    }

    @Test func latePressStartsNewPair() {
        var gate = DoubleTabGate<String>()
        let start = ContinuousClock.now
        let first = gate.press(in: "a", at: start)
        let late = gate.press(in: "a", at: start + .milliseconds(351))
        let next = gate.press(in: "a", at: start + .milliseconds(500))
        #expect(!first)
        #expect(!late)
        #expect(next)
    }

    @Test func fieldChangeAndResetBreakPair() {
        var gate = DoubleTabGate<String>()
        let start = ContinuousClock.now
        let first = gate.press(in: "a", at: start)
        let other = gate.press(in: "b", at: start + .milliseconds(20))
        let back = gate.press(in: "a", at: start + .milliseconds(40))
        gate.reset()
        let reset = gate.press(in: "a", at: start + .milliseconds(60))
        #expect(!first)
        #expect(!other)
        #expect(!back)
        #expect(!reset)
    }

    @Test func backwardsTimeDoesNotAccept() {
        var gate = DoubleTabGate<String>()
        let start = ContinuousClock.now
        let first = gate.press(in: "a", at: start)
        let backwards = gate.press(in: "a", at: start - .milliseconds(1))
        #expect(!first)
        #expect(!backwards)
    }
}
