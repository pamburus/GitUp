import Foundation

/// Shared grid geometry for compact connector planning and rendering.
@objcMembers
public final class GICompactCurve: NSObject {
    public let start: CGPoint
    public let firstControl: CGPoint
    public let secondControl: CGPoint
    public let end: CGPoint
    /// A tall route can contain local bends joined by vertical waiting pieces.
    /// An empty array denotes a single cubic, preserving the basic geometry API.
    public let segments: [GICompactCurve]

    /// Fraction of local bend height locating the vertical target.
    public static let defaultVerticalHandleFraction: CGFloat = 0.5
    /// Both handles reach their common target in mixed bends.
    public static let commonTargetHandleScale: CGFloat = 1.0
    /// Preferred local bend height per horizontal cell.
    public static let optimalBendHeightRatio: CGFloat = 0.5

    public static func optimalBendHeight(forWidth width: CGFloat) -> CGFloat {
        abs(width) * optimalBendHeightRatio
    }

    public static func minimumBendRows(forWidth width: CGFloat) -> CGFloat {
        ceil(optimalBendHeight(forWidth: width) - 0.001)
    }

    public convenience init(start: CGPoint, end: CGPoint, entryDiagonal: Bool, exitDiagonal: Bool) {
        self.init(start: start, end: end, entryDiagonal: entryDiagonal, exitDiagonal: exitDiagonal,
                  verticalHandleFraction: Self.defaultVerticalHandleFraction)
    }

    /// Construct one cubic in the rectangle between its local routing points.
    /// For a mixed bend, measure the handle fraction of the rectangle's height
    /// from the vertical endpoint toward the diagonal endpoint. Both control
    /// points coincide there, on the vertical endpoint's column. The diagonal
    /// handle spans the full width and the remaining height of the rectangle.
    /// For example, from (0, 0) diagonally to (8, 4) vertically, both controls
    /// are (8, 2) with the default fraction. Mirroring the bend mirrors the handles.
    ///
    /// With two vertical tangents each handle stays on its own column. With two
    /// diagonal tangents the common control point lies on the endpoint chord.
    public init(start: CGPoint, end: CGPoint, entryDiagonal: Bool, exitDiagonal: Bool, verticalHandleFraction: CGFloat) {
        precondition(verticalHandleFraction > 0 && verticalHandleFraction < 1)
        self.start = start
        self.end = end
        segments = []
        let drop = end.y - start.y
        let handle = drop * verticalHandleFraction
        let entryVertical = CGPoint(x: start.x, y: start.y + handle)
        let exitVertical = CGPoint(x: end.x, y: end.y - handle)
        if !entryDiagonal && !exitDiagonal {
            firstControl = entryVertical
            secondControl = exitVertical
        } else {
            // Resolve a common target on the vertical side, then place each
            // control tip at that target.
            let shared = !entryDiagonal ? entryVertical : (!exitDiagonal ? exitVertical :
                CGPoint(x: start.x + (end.x - start.x) * verticalHandleFraction,
                        y: start.y + handle))
            firstControl = CGPoint(
                x: start.x + (shared.x - start.x) * Self.commonTargetHandleScale,
                y: start.y + (shared.y - start.y) * Self.commonTargetHandleScale)
            secondControl = CGPoint(
                x: end.x + (shared.x - end.x) * Self.commonTargetHandleScale,
                y: end.y + (shared.y - end.y) * Self.commonTargetHandleScale)
        }
        super.init()
    }

    private init(first: GICompactCurve, between: [GICompactCurve] = [], last: GICompactCurve) {
        start = first.start
        firstControl = first.firstControl
        secondControl = last.secondControl
        end = last.end
        segments = [first] + between + [last]
        super.init()
    }

    /// For a mixed bend with enough room, width W gives a local height of W/2.
    /// The default handle fraction then puts the common target W/4 vertically
    /// from the diagonal endpoint. These factors apply to different dimensions.
    /// Extra room belongs to vertical waits, not to longer diagonal handles.
    /// Each local bend uses the configured height/width ratio; its vertical handle uses
    /// the configured height fraction. Clearance sampling and drawing consume the same pieces.
    public static func route(start: CGPoint, end: CGPoint, entryDiagonal: Bool, exitDiagonal: Bool) -> GICompactCurve {
        route(start: start, end: end, entryDiagonal: entryDiagonal, exitDiagonal: exitDiagonal,
              verticalHandleFraction: defaultVerticalHandleFraction)
    }

    public static func route(start: CGPoint, end: CGPoint, entryDiagonal: Bool, exitDiagonal: Bool, verticalHandleFraction: CGFloat) -> GICompactCurve {
        let width = abs(end.x - start.x)
        let height = end.y - start.y
        let bendHeight = optimalBendHeight(forWidth: width)
        guard width > 0.001, height - bendHeight > 0.001 else {
            return GICompactCurve(start: start, end: end, entryDiagonal: entryDiagonal, exitDiagonal: exitDiagonal, verticalHandleFraction: verticalHandleFraction)
        }
        if !entryDiagonal {
            let corner = CGPoint(x: start.x, y: end.y - bendHeight)
            return GICompactCurve(
                first: GICompactCurve(start: start, end: corner, entryDiagonal: false, exitDiagonal: false, verticalHandleFraction: verticalHandleFraction),
                last: GICompactCurve(start: corner, end: end, entryDiagonal: false, exitDiagonal: exitDiagonal, verticalHandleFraction: verticalHandleFraction))
        }
        if !exitDiagonal {
            let corner = CGPoint(x: end.x, y: start.y + bendHeight)
            return GICompactCurve(
                first: GICompactCurve(start: start, end: corner, entryDiagonal: entryDiagonal, exitDiagonal: false, verticalHandleFraction: verticalHandleFraction),
                last: GICompactCurve(start: corner, end: end, entryDiagonal: false, exitDiagonal: false, verticalHandleFraction: verticalHandleFraction))
        }
        // Keep diagonal tangents at both real dots by using two local bends
        // and placing the spare vertical room on the intermediate lane.
        let middleX = (start.x + end.x) / 2
        let departure = CGPoint(x: middleX, y: start.y + bendHeight / 2)
        let arrival = CGPoint(x: middleX, y: end.y - bendHeight / 2)
        return GICompactCurve(
            first: GICompactCurve(start: start, end: departure, entryDiagonal: true, exitDiagonal: false, verticalHandleFraction: verticalHandleFraction),
            between: [GICompactCurve(start: departure, end: arrival, entryDiagonal: false, exitDiagonal: false, verticalHandleFraction: verticalHandleFraction)],
            last: GICompactCurve(start: arrival, end: end, entryDiagonal: false, exitDiagonal: true, verticalHandleFraction: verticalHandleFraction))
    }

    /// Move both bend endpoints inside their straight waits so neighboring
    /// routes share a diagonal corridor, without moving the route's anchors.
    public static func alignedVerticalRoutes(_ routes: [GICompactCurve]) -> [GICompactCurve] {
        guard routes.count > 1, let first = routes.first else { return routes }
        let direction: CGFloat = first.end.x > first.start.x ? 1 : -1
        var lower = -CGFloat.infinity
        var upper = CGFloat.infinity
        for route in routes {
            let width = direction * (route.end.x - route.start.x)
            guard width > 0.001, route.end.y - route.start.y + 0.001 >= optimalBendHeight(forWidth: width),
                  abs(route.firstControl.x - route.start.x) < 0.001,
                  abs(route.secondControl.x - route.end.x) < 0.001 else { return routes }
            lower = max(lower, route.start.y + optimalBendHeightRatio * direction * route.end.x)
            upper = min(upper, route.end.y + optimalBendHeightRatio * direction * route.start.x)
        }
        guard upper >= lower else { return routes }
        return routes.map { route in
            let bendStart = CGPoint(x: route.start.x, y: max(route.start.y, upper - optimalBendHeightRatio * direction * route.end.x))
            let bendEnd = CGPoint(x: route.end.x, y: min(route.end.y, upper - optimalBendHeightRatio * direction * route.start.x))
            var pieces: [GICompactCurve] = []
            if bendStart.y - route.start.y > 0 {
                pieces.append(GICompactCurve(start: route.start, end: bendStart, entryDiagonal: false, exitDiagonal: false))
            }
            pieces.append(GICompactCurve(start: bendStart, end: bendEnd, entryDiagonal: false, exitDiagonal: false))
            if route.end.y - bendEnd.y > 0 {
                pieces.append(GICompactCurve(start: bendEnd, end: route.end, entryDiagonal: false, exitDiagonal: false))
            }
            guard let first = pieces.first, let last = pieces.last else { return route }
            if pieces.count == 1 { return first }
            return GICompactCurve(first: first, between: Array(pieces.dropFirst().dropLast()), last: last)
        }
    }

    public func x(atRow row: CGFloat) -> CGFloat {
        if !segments.isEmpty {
            for segment in segments where row <= segment.end.y { return segment.x(atRow: row) }
            return end.x
        }
        if abs(start.x - end.x) < 0.001 || row <= start.y { return start.x }
        if row >= end.y { return end.x }
        var lower: CGFloat = 0
        var upper: CGFloat = 1
        // Closely converging shortened handles need subpixel ordering precision.
        for _ in 0..<24 {
            let t = (lower + upper) / 2
            let u = 1 - t
            let y = u*u*u*start.y + 3*u*u*t*firstControl.y +
                3*u*t*t*secondControl.y + t*t*t*end.y
            if y < row { lower = t } else { upper = t }
        }
        let t = (lower + upper) / 2
        let u = 1 - t
        return u*u*u*start.x + 3*u*u*t*firstControl.x +
            3*u*t*t*secondControl.x + t*t*t*end.x
    }

    public func intersects(_ other: GICompactCurve) -> Bool {
        if max(start.x, end.x) < min(other.start.x, other.end.x) - 0.1 ||
            max(other.start.x, other.end.x) < min(start.x, end.x) - 0.1 { return false }
        let top = max(start.y, other.start.y)
        let bottom = min(end.y, other.end.y)
        var previous: CGFloat = 0
        var row = top
        while row <= bottom + 0.001 {
            let gap = x(atRow: row) - other.x(atRow: row)
            if abs(gap) < 0.1 || (row > top && previous * gap < 0) { return true }
            previous = gap
            row += 0.125
        }
        return false
    }
}
