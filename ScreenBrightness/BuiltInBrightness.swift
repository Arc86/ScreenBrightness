import Foundation
import CoreGraphics

/// Built-in panel brightness through the private DisplayServices framework.
enum BuiltInBrightness {
    private typealias GetFunction = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetFunction = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private nonisolated(unsafe) static let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)

    private static func symbol(_ name: String) -> UnsafeMutableRawPointer? {
        handle.flatMap { dlsym($0, name) }
    }

    /// Brightness as a fraction 0...1, or nil when unavailable.
    static func get(_ id: CGDirectDisplayID) -> Double? {
        guard let pointer = symbol("DisplayServicesGetBrightness") else { return nil }
        let function = unsafeBitCast(pointer, to: GetFunction.self)
        var value: Float = 0
        guard function(id, &value) == 0 else { return nil }
        return Double(value)
    }

    static func set(_ id: CGDirectDisplayID, _ fraction: Double) -> Bool {
        guard let pointer = symbol("DisplayServicesSetBrightness") else { return false }
        let function = unsafeBitCast(pointer, to: SetFunction.self)
        return function(id, Float(min(max(fraction, 0), 1))) == 0
    }

    /// Whether "Automatically adjust brightness" is on, read from CoreBrightness. Nil when no
    /// readable source exists; callers treat nil as on.
    static func isAutoBrightnessEnabled() -> Bool? {
        guard dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY) != nil,
              let type = NSClassFromString("BrightnessSystemClient") as? NSObject.Type else { return nil }
        let client = type.init()
        let selector = NSSelectorFromString("copyPropertyForKey:")
        guard client.responds(to: selector) else { return nil }
        for key in ["CBAutoBrightnessEnabled", "DisplayBrightnessAuto"] {
            if let value = client.perform(selector, with: key)?.takeRetainedValue() as? NSNumber {
                return value.boolValue
            }
        }
        return nil
    }
}
