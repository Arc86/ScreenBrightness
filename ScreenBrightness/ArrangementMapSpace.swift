import CoreGraphics

/// Maps global screen coordinates (y grows downward, like SwiftUI) into the arrangement map and back.
/// The union of all frames is scaled to fit `size` and centred in it, so only a scale and an offset are needed.
struct ArrangementMapSpace: Equatable, Sendable {
    let scale: CGFloat
    private let unionOrigin: CGPoint
    private let offset: CGPoint

    init(frames: [CGRect], size: CGSize) {
        let union = frames.reduce(CGRect.null) { $0.union($1) }
        guard !union.isNull, union.width > 0, union.height > 0 else {
            scale = 1
            unionOrigin = .zero
            offset = .zero
            return
        }
        let scale = min(size.width / union.width, size.height / union.height)
        self.scale = scale
        unionOrigin = union.origin
        offset = CGPoint(x: (size.width - union.width * scale) / 2, y: (size.height - union.height * scale) / 2)
    }

    func mapRect(for global: CGRect) -> CGRect {
        CGRect(x: (global.minX - unionOrigin.x) * scale + offset.x,
               y: (global.minY - unionOrigin.y) * scale + offset.y,
               width: global.width * scale, height: global.height * scale)
    }

    /// A drag distance in the map, as the distance it stands for on the real screens.
    func globalDelta(forMapDelta delta: CGSize) -> CGSize {
        CGSize(width: delta.width / scale, height: delta.height / scale)
    }

    /// Where a dragged screen's origin lands in global coordinates, given its frame and the drag distance in the map.
    func proposedOrigin(for frame: CGRect, mapTranslation: CGSize) -> CGPoint {
        let delta = globalDelta(forMapDelta: mapTranslation)
        return CGPoint(x: frame.minX + delta.width, y: frame.minY + delta.height)
    }
}

/// A short label for a screen tile; the full name belongs in a tooltip.
enum ScreenShortName {
    private static let maximumLength = 12

    static func make(_ name: String) -> String {
        let words = name.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let first = words.first else { return "Display" }
        // A bare brand such as "LG" says little, so keep the next word too.
        let label = first.count <= 3 && words.count > 1 ? "\(first) \(words[1])" : first
        guard label.count > maximumLength else { return label }
        return String(label.prefix(maximumLength - 1)) + "…"
    }
}
