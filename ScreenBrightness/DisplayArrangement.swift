import CoreGraphics

/// Reads and changes where the active displays sit relative to each other (System Settings > Displays > Arrange).
enum DisplayArrangement {
    /// Active displays in global CoreGraphics coordinates. Mirror followers are left out, so a mirrored set is one tile.
    static func current() -> [ScreenFrame] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 32)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(UInt32(ids.count), &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count))
            .filter { CGDisplayMirrorsDisplay($0) == kCGNullDirectDisplay }
            .map { ScreenFrame(id: $0, frame: CGDisplayBounds($0)) }
    }

    /// Moves every screen to its frame's origin and makes that the permanent arrangement.
    /// Callers must check `ArrangementLayout.isValid` first. Returns false, changing nothing, if macOS refuses.
    static func apply(_ screens: [ScreenFrame]) -> Bool {
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let config else { return false }
        for screen in screens {
            let x = Int32(screen.frame.minX.rounded())
            let y = Int32(screen.frame.minY.rounded())
            guard CGConfigureDisplayOrigin(config, screen.id, x, y) == .success else {
                CGCancelDisplayConfiguration(config)
                return false
            }
        }
        guard CGCompleteDisplayConfiguration(config, .permanently) == .success else {
            CGCancelDisplayConfiguration(config)
            return false
        }
        return true
    }
}
