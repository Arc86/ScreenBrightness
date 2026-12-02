import CoreGraphics

/// Picks which screens a shared action reaches. Pure, so the rules can be tested without real displays.
enum ScreenSelection {
    /// The indices of the screens that presets, the schedule and idle dimming act on: every ready screen,
    /// except the built-in one unless macOS's auto-brightness is known to be off (unreadable counts as on).
    /// `autoBrightness` is read at most once, and only when a ready built-in screen needs it.
    static func shared(_ screens: [(isBuiltIn: Bool, isReady: Bool)], autoBrightness: () -> Bool?) -> [Int] {
        var includesBuiltIn: Bool?
        return screens.indices.filter { index in
            let screen = screens[index]
            guard screen.isReady else { return false }
            guard screen.isBuiltIn else { return true }
            if includesBuiltIn == nil { includesBuiltIn = autoBrightness() == false }
            return includesBuiltIn ?? false
        }
    }

    /// The index of the frame holding `point`, in AppKit coordinates. Uses `NSMouseInRect`'s rule for
    /// unflipped views: the top edge is inside and the bottom edge isn't, since `NSEvent.mouseLocation`
    /// reports y == maxY with the pointer in a screen's top row (the menu bar).
    static func index(containing point: CGPoint, in frames: [CGRect]) -> Int? {
        frames.firstIndex { frame in
            point.x >= frame.minX && point.x < frame.maxX && point.y > frame.minY && point.y <= frame.maxY
        }
    }

    /// The levels to put back when idle dimming ends, in `online` order: screens that went away while
    /// dimmed and screens in `except` (just set by the user) are skipped.
    static func idleRestores(
        saved: [UInt32: Double], online: [UInt32], except: Set<UInt32>
    ) -> [(id: UInt32, level: Double)] {
        online.compactMap { id in
            guard !except.contains(id), let level = saved[id] else { return nil }
            return (id: id, level: level)
        }
    }
}
