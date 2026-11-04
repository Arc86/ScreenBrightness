import AppKit

/// One online screen, built-in or external. Mirrored displays are kept, because brightness is per panel.
struct ScreenInfo: Equatable, Sendable {
    let displayID: CGDirectDisplayID
    let name: String
    let isBuiltIn: Bool
    let identity: DisplayIdentity

    /// Key for per-model cached data such as the capabilities string.
    var modelKey: String { "\(identity.vendorID)-\(identity.productID)" }
    /// Key that tells two units of the same model apart.
    var unitKey: String { "\(identity.vendorID)-\(identity.productID)-\(identity.serial)" }

    @MainActor
    static func online() -> [ScreenInfo] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 32)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).map { id in
            let builtIn = CGDisplayIsBuiltin(id) != 0
            let name = screen(for: id)?.localizedName ?? (builtIn ? "Built-in Display" : "External Display")
            let identity = DisplayIdentity(
                vendorID: CGDisplayVendorNumber(id), productID: CGDisplayModelNumber(id),
                serial: CGDisplaySerialNumber(id), name: name)
            return ScreenInfo(displayID: id, name: name, isBuiltIn: builtIn, identity: identity)
        }
    }

    @MainActor
    private static func screen(for id: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id
        }
    }

    @MainActor
    var screen: NSScreen? { Self.screen(for: displayID) }

    /// True while macOS drives the screen in HDR mode.
    @MainActor
    var isHDRActive: Bool {
        (screen?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1) > 1
    }
}
