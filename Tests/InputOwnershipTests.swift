import Foundation
import Testing

@Suite struct InputOwnershipTests {
    // MARK: State

    @Test func monitorOnTheHomeInputShowsThisMac() {
        #expect(InputOwnership.state(home: 0x11, current: 0x11) == .thisMac)
    }

    @Test func monitorOnAnotherInputShowsSomethingElse() {
        #expect(InputOwnership.state(home: 0x11, current: 0x0F) == .otherInput)
    }

    @Test func unknownInputsCountAsThisMac() {
        // Without both readings there's nothing to go on, so the app behaves as it always has.
        #expect(InputOwnership.state(home: nil, current: 0x0F) == .unknown)
        #expect(InputOwnership.state(home: 0x11, current: nil) == .unknown)
        #expect(InputOwnership.state(home: nil, current: 0x0F).allowsWrites)
        #expect(InputOwnership.state(home: 0x11, current: nil).allowsWrites)
        #expect(InputOwnership.thisMac.allowsWrites)
        #expect(!InputOwnership.otherInput.allowsWrites)
    }

    // MARK: Learning

    @Test func firstReadingWhileTheUserIsHereBecomesHome() {
        #expect(InputOwnership.learnedHome(saved: nil, reading: 0x12, secondsSinceInput: 5) == 0x12)
    }

    @Test func readingWhileTheUserIsAwayLearnsNothing() {
        // An idle Mac may be reading the input the user picked for the other computer.
        #expect(InputOwnership.learnedHome(saved: nil, reading: 0x12, secondsSinceInput: 600) == nil)
    }

    @Test func savedHomeIsKeptWhenTheMonitorSwitchesAway() {
        #expect(InputOwnership.learnedHome(saved: 0x11, reading: 0x12, secondsSinceInput: 0) == 0x11)
    }

    @Test func failedReadingLearnsNothing() {
        #expect(InputOwnership.learnedHome(saved: nil, reading: nil, secondsSinceInput: 0) == nil)
    }

    // MARK: Freshness

    @Test func readingIsFreshWithinMaxAge() {
        let now = Date(timeIntervalSinceReferenceDate: 1000)
        #expect(InputOwnership.isFresh(checkedAt: now.addingTimeInterval(-1), now: now, maxAge: 2))
        #expect(!InputOwnership.isFresh(checkedAt: now.addingTimeInterval(-3), now: now, maxAge: 2))
        #expect(!InputOwnership.isFresh(checkedAt: nil, now: now, maxAge: 2))
    }

    @Test func maxAgeZeroAlwaysRereads() {
        let now = Date(timeIntervalSinceReferenceDate: 1000)
        #expect(!InputOwnership.isFresh(checkedAt: now, now: now, maxAge: 0))
    }
}
