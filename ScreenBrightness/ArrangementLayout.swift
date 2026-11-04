import CoreGraphics

/// A screen's rectangle in global CoreGraphics coordinates: y grows downward and the main screen's origin is (0, 0).
struct ScreenFrame: Equatable, Sendable {
    var id: UInt32
    var frame: CGRect
}

/// Pure geometry for arranging screens: snapping a dragged screen against its neighbours, swapping, aligning, and
/// re-anchoring the main screen. Every result keeps the main screen at (0, 0).
enum ArrangementLayout {
    private static let tolerance = 0.001

    // MARK: Public

    static func snapped(moving id: UInt32, to proposedOrigin: CGPoint, in screens: [ScreenFrame]) -> [ScreenFrame] {
        guard let index = screens.firstIndex(where: { $0.id == id }) else { return screens }
        let mainID = mainScreen(in: screens)?.id ?? screens[0].id
        var result = screens
        let others = screens.filter { $0.id != id }.map(\.frame)
        guard !others.isEmpty else {
            result[index].frame.origin = .zero
            return result
        }
        result[index].frame.origin = bestPlacement(
            size: screens[index].frame.size, proposed: proposedOrigin, targets: others, obstacles: others)
        return normalized(repacked(result, mainID: mainID), mainID: mainID)
    }

    /// Exchanges the two screens' order in their row, keeping each screen's `minY` and the row's leftmost `minX`.
    static func swapped(_ a: UInt32, _ b: UInt32, in screens: [ScreenFrame]) -> [ScreenFrame] {
        guard let first = screens.first(where: { $0.id == a }), let second = screens.first(where: { $0.id == b }),
              a != b else { return screens }
        let mainID = mainScreen(in: screens)?.id ?? screens[0].id
        let rowIDs = Set(screens.filter {
            verticalOverlap($0.frame, first.frame) > tolerance || verticalOverlap($0.frame, second.frame) > tolerance
        }.map(\.id))
        var row = screens.filter { rowIDs.contains($0.id) }.sorted { $0.frame.minX < $1.frame.minX }
        guard let i = row.firstIndex(where: { $0.id == a }), let j = row.firstIndex(where: { $0.id == b }) else {
            return screens
        }
        var x = row[0].frame.minX
        row.swapAt(i, j)
        var placed: [UInt32: CGPoint] = [:]
        for screen in row {
            placed[screen.id] = CGPoint(x: x, y: screen.frame.minY)
            x += screen.frame.width
        }
        var result = screens
        for k in result.indices {
            if let origin = placed[result[k].id] { result[k].frame.origin = origin }
        }
        return normalized(repacked(result, mainID: mainID), mainID: mainID)
    }

    /// The right-hand neighbour in the same row, or the left-hand one if `id` is rightmost.
    static func neighbor(of id: UInt32, in screens: [ScreenFrame]) -> UInt32? {
        guard let me = screens.first(where: { $0.id == id }) else { return nil }
        let row = screens.filter { $0.id != id && verticalOverlap($0.frame, me.frame) > tolerance }
        if let right = row.filter({ $0.frame.minX > me.frame.minX }).min(by: { $0.frame.minX < $1.frame.minX }) {
            return right.id
        }
        return row.filter { $0.frame.minX < me.frame.minX }.max(by: { $0.frame.minX < $1.frame.minX })?.id
    }

    /// Aligns the bottom edge with the main screen's for every screen that is not stacked above or below another.
    static func bottomsAligned(_ screens: [ScreenFrame]) -> [ScreenFrame] {
        guard let main = mainScreen(in: screens) else { return screens }
        var result = screens
        for k in result.indices where result[k].id != main.id {
            let stacked = screens.contains {
                $0.id != result[k].id && horizontalOverlap($0.frame, result[k].frame) > tolerance
            }
            if !stacked { result[k].frame.origin.y = main.frame.maxY - result[k].frame.height }
        }
        return result
    }

    static func withMain(_ id: UInt32, in screens: [ScreenFrame]) -> [ScreenFrame] {
        guard let target = screens.first(where: { $0.id == id }) else { return screens }
        return translated(screens, dx: -target.frame.minX, dy: -target.frame.minY)
    }

    /// No overlaps, and every screen shares an edge segment of at least 1 pt with main's connected group.
    static func isValid(_ screens: [ScreenFrame]) -> Bool {
        guard let main = mainScreen(in: screens) else { return false }
        for (i, a) in screens.enumerated() {
            for b in screens[(i + 1)...] where overlaps(a.frame, b.frame) { return false }
        }
        return connectedGroup(screens, mainID: main.id).count == screens.count
    }

    // MARK: Geometry

    private static func mainScreen(in screens: [ScreenFrame]) -> ScreenFrame? {
        screens.first { $0.frame.origin == .zero }
    }

    private static func overlaps(_ a: CGRect, _ b: CGRect) -> Bool {
        horizontalOverlap(a, b) > tolerance && verticalOverlap(a, b) > tolerance
    }

    private static func horizontalOverlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        min(a.maxX, b.maxX) - max(a.minX, b.minX)
    }

    private static func verticalOverlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        min(a.maxY, b.maxY) - max(a.minY, b.minY)
    }

    /// Edges meet and share a segment of at least 1 pt.
    private static func touches(_ a: CGRect, _ b: CGRect) -> Bool {
        let sideBySide = abs(a.maxX - b.minX) < tolerance || abs(b.maxX - a.minX) < tolerance
        let stacked = abs(a.maxY - b.minY) < tolerance || abs(b.maxY - a.minY) < tolerance
        return (sideBySide && verticalOverlap(a, b) >= 1 - tolerance)
            || (stacked && horizontalOverlap(a, b) >= 1 - tolerance)
    }

    private static func connectedGroup(_ screens: [ScreenFrame], mainID: UInt32) -> Set<UInt32> {
        var group: Set<UInt32> = [mainID]
        var grew = true
        while grew {
            grew = false
            for s in screens where !group.contains(s.id) {
                if screens.contains(where: { group.contains($0.id) && touches($0.frame, s.frame) }) {
                    group.insert(s.id)
                    grew = true
                }
            }
        }
        return group
    }

    private static func translated(_ screens: [ScreenFrame], dx: CGFloat, dy: CGFloat) -> [ScreenFrame] {
        screens.map { ScreenFrame(id: $0.id, frame: $0.frame.offsetBy(dx: dx, dy: dy)) }
    }

    private static func normalized(_ screens: [ScreenFrame], mainID: UInt32) -> [ScreenFrame] {
        withMain(mainID, in: screens)
    }

    // MARK: Snapping

    /// The origin that puts a screen of `size` against one side of a target, chosen by the direction of the proposed
    /// centre relative to the target's centre, and clamped so the shared edge keeps at least 1 pt.
    private static func placement(size: CGSize, proposed: CGPoint, side: Side?, against o: CGRect) -> CGPoint {
        let chosen = side ?? {
            let dx = (proposed.x + size.width / 2 - o.midX) / ((size.width + o.width) / 2)
            let dy = (proposed.y + size.height / 2 - o.midY) / ((size.height + o.height) / 2)
            if abs(dx) >= abs(dy) { return dx > 0 ? Side.right : .left }
            return dy > 0 ? .below : .above
        }()
        let y = min(max(proposed.y, o.minY - size.height + 1), o.maxY - 1)
        let x = min(max(proposed.x, o.minX - size.width + 1), o.maxX - 1)
        switch chosen {
        case .left: return CGPoint(x: o.minX - size.width, y: y)
        case .right: return CGPoint(x: o.maxX, y: y)
        case .above: return CGPoint(x: x, y: o.minY - size.height)
        case .below: return CGPoint(x: x, y: o.maxY)
        }
    }

    private enum Side: CaseIterable { case left, right, above, below }

    /// The non-overlapping placement nearest to `proposed`; falls back to every side of every target.
    private static func bestPlacement(size: CGSize, proposed: CGPoint, targets: [CGRect], obstacles: [CGRect]) -> CGPoint {
        func best(_ origins: [CGPoint]) -> CGPoint? {
            origins
                .filter { origin in
                    let rect = CGRect(origin: origin, size: size)
                    return !obstacles.contains { overlaps(rect, $0) }
                }
                .min { distance($0, proposed) < distance($1, proposed) }
        }
        let preferred = targets.map { placement(size: size, proposed: proposed, side: nil, against: $0) }
        if let origin = best(preferred) { return origin }
        let every = targets.flatMap { target in
            Side.allCases.map { placement(size: size, proposed: proposed, side: $0, against: target) }
        }
        if let origin = best(every) { return origin }
        return CGPoint(x: obstacles.map(\.maxX).max() ?? 0, y: targets.first?.minY ?? 0)
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }

    /// Re-attaches screens that lost contact with main's group, nearest first, until everything is connected.
    private static func repacked(_ screens: [ScreenFrame], mainID: UInt32) -> [ScreenFrame] {
        var result = screens
        for _ in 0...screens.count {
            let group = connectedGroup(result, mainID: mainID)
            let loose = result.indices.filter { !group.contains(result[$0].id) }
            if loose.isEmpty { break }
            let groupFrames = result.filter { group.contains($0.id) }.map(\.frame)
            var best: (index: Int, origin: CGPoint, distance: CGFloat)?
            for k in loose {
                let obstacles = result.indices.filter { $0 != k }.map { result[$0].frame }
                let origin = bestPlacement(
                    size: result[k].frame.size, proposed: result[k].frame.origin, targets: groupFrames, obstacles: obstacles)
                let d = distance(origin, result[k].frame.origin)
                if best == nil || d < best!.distance { best = (k, origin, d) }
            }
            if let best { result[best.index].frame.origin = best.origin }
        }
        return result
    }
}
