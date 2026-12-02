import Foundation

/// The "Keep this resolution?" timer: pure, so the tests can step through time.
struct ResolutionCountdown: Equatable {
    let startedAt: Date
    let duration: TimeInterval = 15

    /// Whole seconds left, rounded up so the prompt never shows 0 while it is still waiting.
    func remaining(at date: Date) -> Int {
        let left = duration - date.timeIntervalSince(startedAt)
        return max(0, Int(left.rounded(.up)))
    }

    func shouldRevert(at date: Date) -> Bool {
        date.timeIntervalSince(startedAt) >= duration
    }
}
