import CoreGraphics

/// Reads and writes one screen's brightness on a 0...100 scale.
@MainActor
protocol BrightnessBackend: AnyObject {
    /// Percent 0...100, or nil when the screen does not respond.
    func readBrightness() async -> Double?
    func writeBrightness(_ percent: Int)
    func reset()
}

@MainActor
final class DDCBrightnessBackend: BrightnessBackend {
    private let link: DDCLink

    init(link: DDCLink) { self.link = link }

    func readBrightness() async -> Double? {
        guard let reading = await link.read(.brightness), reading.maximum > 0 else { return nil }
        return (Double(reading.current) / Double(reading.maximum) * 100).rounded()
    }

    func writeBrightness(_ percent: Int) {
        link.set(.brightness, value: percent)
    }

    func reset() { link.reset() }
}

@MainActor
final class BuiltInBrightnessBackend: BrightnessBackend {
    private let displayID: CGDirectDisplayID

    init(displayID: CGDirectDisplayID) { self.displayID = displayID }

    func readBrightness() async -> Double? {
        BuiltInBrightness.get(displayID).map { ($0 * 100).rounded() }
    }

    func writeBrightness(_ percent: Int) {
        _ = BuiltInBrightness.set(displayID, Double(min(max(percent, 0), 100)) / 100)
    }

    func reset() {}
}
