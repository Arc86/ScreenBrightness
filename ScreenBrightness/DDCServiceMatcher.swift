import Foundation

/// What identifies a display: the same four values come from the IORegistry (DDC side)
/// and from CoreGraphics (screen side).
struct DisplayIdentity: Equatable, Sendable {
    let vendorID: UInt32
    let productID: UInt32
    let serial: UInt32
    let name: String
}

/// Pairs DDC services with online displays. Anything that cannot be paired one-to-one is left
/// out, because writing brightness to the wrong monitor is worse than not writing at all.
enum DDCServiceMatcher {
    /// Maps a service index to a display ID.
    static func match(services: [DisplayIdentity], displays: [(id: UInt32, identity: DisplayIdentity)]) -> [Int: UInt32] {
        var candidates: [(service: Int, display: Int)] = []
        for (s, service) in services.enumerated() {
            for (d, display) in displays.enumerated() where matches(service, display.identity) {
                candidates.append((s, d))
            }
        }
        var result: [Int: UInt32] = [:]
        for pair in candidates {
            let serviceIsUnique = candidates.filter { $0.service == pair.service }.count == 1
            let displayIsUnique = candidates.filter { $0.display == pair.display }.count == 1
            if serviceIsUnique && displayIsUnique {
                result[pair.service] = displays[pair.display].id
            }
        }
        return result
    }

    private static func matches(_ a: DisplayIdentity, _ b: DisplayIdentity) -> Bool {
        guard a.vendorID == b.vendorID, a.productID == b.productID else { return false }
        return a.serial == 0 || b.serial == 0 || a.serial == b.serial
    }
}
