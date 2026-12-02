import Foundation

/// Whether a monitor shared by several computers is showing this Mac, judged by its input source
/// (VCP 0x60). Many monitors take DDC commands on inputs they aren't showing, so without this check
/// an idle Mac would dim the monitor while someone works on the other one. Pure, so it can be tested.
enum InputOwnership: Equatable {
    /// The monitor is on this Mac's input.
    case thisMac
    /// The monitor is on another input: leave it alone, except for switching inputs.
    case otherInput
    /// No home input learned yet, or the monitor doesn't report its input.
    case unknown

    /// Unknown counts as this Mac, so monitors without input readings behave as they always have.
    var allowsWrites: Bool { self != .otherInput }

    static func state(home: Int?, current: Int?) -> InputOwnership {
        guard let home, let current else { return .unknown }
        return home == current ? .thisMac : .otherInput
    }

    /// How recently someone must have used this Mac for a reading to say which input is its own.
    static let presenceWindow: TimeInterval = 30

    /// The first input seen while someone is using this Mac becomes home. An idle Mac may be reading
    /// the input the user picked for the other computer, so it learns nothing. Once set, only the user
    /// changes it ("This Mac uses …"), because a later reading may be the other computer's input.
    static func learnedHome(saved: Int?, reading: Int?, secondsSinceInput: TimeInterval) -> Int? {
        if let saved { return saved }
        guard secondsSinceInput < presenceWindow else { return nil }
        return reading
    }

    /// Whether a reading taken at `checkedAt` can still be trusted. A `maxAge` of 0 always re-reads.
    static func isFresh(checkedAt: Date?, now: Date, maxAge: TimeInterval) -> Bool {
        guard let checkedAt else { return false }
        return now.timeIntervalSince(checkedAt) < maxAge
    }
}
