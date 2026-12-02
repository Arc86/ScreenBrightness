import Foundation
import Testing

@Suite struct ResolutionConfirmationTests {
    private let start = Date(timeIntervalSinceReferenceDate: 1000)

    @Test func remainingCountsDown() {
        let countdown = ResolutionCountdown(startedAt: start)
        #expect(countdown.remaining(at: start) == 15)
        #expect(countdown.remaining(at: start.addingTimeInterval(4.2)) == 11)
    }

    @Test func revertsAtFifteenSeconds() {
        let countdown = ResolutionCountdown(startedAt: start)
        #expect(!countdown.shouldRevert(at: start.addingTimeInterval(14.9)))
        #expect(countdown.shouldRevert(at: start.addingTimeInterval(15)))
        #expect(countdown.remaining(at: start.addingTimeInterval(20)) == 0)
    }
}
