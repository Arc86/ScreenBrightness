import Foundation

struct DisplayModeInfo: Equatable, Sendable {
    let id: Int32
    let width: Int
    let height: Int
    let pixelWidth: Int
    let pixelHeight: Int
    let refreshRate: Double
    let isUsableForDesktop: Bool

    var isHiDPI: Bool { pixelWidth > width }
}

/// Picks the handful of resolutions worth offering on a "Larger Text" to "More Space" slider.
enum DisplayModeSelection {
    /// Modes ordered from Larger Text (smallest width) to More Space (largest). Always contains `current`.
    static func steps(
        from modes: [DisplayModeInfo],
        current: DisplayModeInfo,
        nativeWidth: Int,
        nativeHeight: Int,
        maxSteps: Int = 5
    ) -> [DisplayModeInfo] {
        let nativeAspect = Double(nativeWidth) / Double(nativeHeight)
        let usable = modes.filter {
            $0.isUsableForDesktop
                && $0.height > 0
                && abs(Double($0.width) / Double($0.height) - nativeAspect) < 0.01
                && abs($0.refreshRate - current.refreshRate) < 0.5
        }
        let hiDPI = usable.filter(\.isHiDPI)
        let pool = hiDPI.isEmpty ? usable : hiDPI

        // One mode per width, preferring the sharper one.
        var byWidth: [Int: DisplayModeInfo] = [:]
        for mode in pool {
            if let existing = byWidth[mode.width], existing.pixelWidth >= mode.pixelWidth { continue }
            byWidth[mode.width] = mode
        }
        var candidates = byWidth.values.sorted { $0.width < $1.width }

        // The current mode may have been filtered out; it must still be offered.
        if !candidates.contains(current) {
            if let index = candidates.firstIndex(where: { $0.width == current.width }) {
                candidates[index] = current
            } else {
                candidates.append(current)
                candidates.sort { $0.width < $1.width }
            }
        }

        guard maxSteps >= 2, candidates.count > maxSteps else { return candidates }

        let last = candidates.count - 1
        var picks = (0..<maxSteps).map {
            Int((Double($0) * Double(last) / Double(maxSteps - 1)).rounded())
        }
        let currentIndex = candidates.firstIndex(of: current)!
        if !picks.contains(currentIndex) {
            // Keep the first and last picks so the range always spans smallest to largest.
            let nearest = picks.indices.dropFirst().dropLast()
                .min { abs(picks[$0] - currentIndex) < abs(picks[$1] - currentIndex) }!
            picks[nearest] = currentIndex
        }
        return picks.sorted().map { candidates[$0] }
    }
}
