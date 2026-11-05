import CoreGraphics

/// Reads and switches a display's resolution modes (the "Larger Text / More Space" steps).
enum DisplayModes {
    static func all(for displayID: CGDirectDisplayID) -> [DisplayModeInfo] {
        rawModes(for: displayID).map(info(from:))
    }

    static func current(for displayID: CGDirectDisplayID) -> DisplayModeInfo? {
        CGDisplayCopyDisplayMode(displayID).map(info(from:))
    }

    /// The largest mode by pixel count, which is the panel's native resolution.
    static func native(for displayID: CGDirectDisplayID) -> (width: Int, height: Int)? {
        rawModes(for: displayID)
            .max { $0.pixelWidth * $0.pixelHeight < $1.pixelWidth * $1.pixelHeight }
            .map { (width: $0.pixelWidth, height: $0.pixelHeight) }
    }

    /// Switches to the mode with this `ioDisplayModeID` and keeps it across restarts.
    @discardableResult
    static func apply(_ modeID: Int32, to displayID: CGDirectDisplayID) -> Bool {
        guard let mode = rawModes(for: displayID).first(where: { $0.ioDisplayModeID == modeID }) else { return false }
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let config else { return false }
        guard CGConfigureDisplayWithDisplayMode(config, displayID, mode, nil) == .success else {
            CGCancelDisplayConfiguration(config)
            return false
        }
        guard CGCompleteDisplayConfiguration(config, .permanently) == .success else {
            CGCancelDisplayConfiguration(config)
            return false
        }
        return true
    }

    private static func rawModes(for displayID: CGDirectDisplayID) -> [CGDisplayMode] {
        let options = [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
        return (CGDisplayCopyAllDisplayModes(displayID, options) as? [CGDisplayMode]) ?? []
    }

    private static func info(from mode: CGDisplayMode) -> DisplayModeInfo {
        DisplayModeInfo(id: mode.ioDisplayModeID, width: mode.width, height: mode.height,
                        pixelWidth: mode.pixelWidth, pixelHeight: mode.pixelHeight,
                        refreshRate: mode.refreshRate, isUsableForDesktop: mode.isUsableForDesktopGUI())
    }
}
