import Foundation

/// Shared grid geometry for compact connector planning and rendering.
@objcMembers
public final class GICompactCurve: NSObject {
    public let start: CGPoint
    public let firstControl: CGPoint
    public let secondControl: CGPoint
    public let end: CGPoint

    public init(start: CGPoint, end: CGPoint, entryDiagonal: Bool, exitDiagonal: Bool) {
        self.start = start
        self.end = end
        let drop = end.y - start.y
        let delta = end.x - start.x
        let direction: CGFloat = abs(delta) > 0.001 ? (delta < 0 ? -1 : 1) : 0
        let entrySlope = entryDiagonal ? direction : 0
        let exitSlope = exitDiagonal ? direction : 0
        let entry = drop / 2 / hypot(entrySlope, 1)
        let exit = drop / 2 / hypot(exitSlope, 1)
        firstControl = CGPoint(x: start.x + entrySlope * entry, y: start.y + entry)
        secondControl = CGPoint(x: end.x - exitSlope * exit, y: end.y - exit)
        super.init()
    }

    public func x(atRow row: CGFloat) -> CGFloat {
        if abs(start.x - end.x) < 0.001 || row <= start.y { return start.x }
        if row >= end.y { return end.x }
        var lower: CGFloat = 0
        var upper: CGFloat = 1
        for _ in 0..<18 {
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
