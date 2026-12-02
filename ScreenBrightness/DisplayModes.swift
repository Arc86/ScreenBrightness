import CoreGraphics
import os

/// Reads and switches a display's resolution modes (the "Larger Text / More Space" steps).
enum DisplayModes {
    static func all(for displayID: CGDirectDisplayID) -> [DisplayModeInfo] {
        rawModes(for: displayID).map(info(from:))
    }

    static func current(for displayID: CGDirectDisplayID) -> DisplayModeInfo? {
        CGDisplayCopyDisplayMode(displayID).map(info(from:))
    }

    /// The largest backing size; callers only use its aspect ratio to filter modes.
    static func native(for displayID: CGDirectDisplayID) -> (width: Int, height: Int)? {
        rawModes(for: displayID)
            .max { $0.pixelWidth * $0.pixelHeight < $1.pixelWidth * $1.pixelHeight }
            .map { (width: $0.pixelWidth, height: $0.pixelHeight) }
    }

    private static let log = Logger(subsystem: "com.jespermol.ScreenBrightness", category: "DisplayModes")

    /// Switches to the mode with this `ioDisplayModeID`. With `permanently` false the change lasts only
    /// while this app runs: macOS undoes it when the app quits or crashes.
    @discardableResult
    static func apply(_ modeID: Int32, to displayID: CGDirectDisplayID, permanently: Bool) -> Bool {
        guard let mode = rawModes(for: displayID).first(where: { $0.ioDisplayModeID == modeID }) else { return false }
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let config else { return false }
        guard CGConfigureDisplayWithDisplayMode(config, displayID, mode, nil) == .success else {
            CGCancelDisplayConfiguration(config)
            return false
        }
        guard CGCompleteDisplayConfiguration(config, permanently ? .permanently : .forAppOnly) == .success else {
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
