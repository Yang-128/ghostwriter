import Foundation
import GWCore
import Testing

@Suite struct DoubleTabGateTests {
    @Test func acceptsWithinWindowAndConsumesPair() {
        var gate = DoubleTabGate<String>()
        let start = ContinuousClock.now
        let press1 = gate.press(in: "a", at: start)
        #expect(press1 == false)
        let press2 = gate.press(in: "a", at: start + .milliseconds(350)
        #expect(press2 == true))
        let press3 = gate.press(in: "a", at: start + .milliseconds(351)
        #expect(press3 == false))
    }

    @Test func latePressStartsNewPair() {
        var gate = DoubleTabGate<String>()
        let start = ContinuousClock.now
        let press4 = gate.press(in: "a", at: start)
        #expect(press4 == false)
        let press5 = gate.press(in: "a", at: start + .milliseconds(351)
        #expect(press5 == false))
        let press6 = gate.press(in: "a", at: start + .milliseconds(500)
        #expect(press6 == true))
    }

    @Test func fieldChangeAndResetBreakPair() {
        var gate = DoubleTabGate<String>()
        let start = ContinuousClock.now
        let press7 = gate.press(in: "a", at: start)
        #expect(press7 == false)
        let press8 = gate.press(in: "b", at: start + .milliseconds(20)
        #expect(press8 == false))
        let press9 = gate.press(in: "a", at: start + .milliseconds(40)
        #expect(press9 == false))
        gate.reset()
        let press10 = gate.press(in: "a", at: start + .milliseconds(60)
        #expect(press10 == false))
    }

    @Test func backwardsTimeDoesNotAccept() {
        var gate = DoubleTabGate<String>()
        let start = ContinuousClock.now
        let press11 = gate.press(in: "a", at: start)
        #expect(press11 == false)
        let press12 = gate.press(in: "a", at: start - .milliseconds(1)
        #expect(press12 == false))
    }
}
