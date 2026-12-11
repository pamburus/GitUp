import Foundation

/// Shares row reservations with lane searching while keeping updates in Swift.
@objc(GICompactLaneReservations)
public final class GICompactLaneReservations: NSObject {
    private let occupiedRows = NSMutableDictionary()
    private let crossedRows = NSMutableDictionary()

    @objc public var occupied: NSDictionary { occupiedRows }
    @objc public var crossings: NSDictionary { crossedRows }

    @objc public override init() {
        super.init()
    }

    @objc public func reserve(lane: CGFloat, row: UInt) {
        rows(for: lane).add(Int(row))
    }

    func rows(for lane: CGFloat) -> NSMutableIndexSet {
        let key = NSNumber(value: Double(lane))
        if let existing = occupiedRows[key] as? NSMutableIndexSet { return existing }
        let rows = NSMutableIndexSet()
        occupiedRows[key] = rows
        return rows
    }

    /// Placement has already reserved each real/dummy node on this lane.
    /// Match the existing no-op if no lane entry has been created.
    @objc public func extendExistingLane(_ lane: CGFloat, range: NSRange) {
        (occupiedRows[NSNumber(value: Double(lane))] as? NSMutableIndexSet)?.add(in: range)
    }

    @objc public func reserveCrossing(fromLane: CGFloat, fromRow: UInt, toLane: CGFloat, toRow: UInt) {
        let range = NSRange(location: Int(fromRow), length: Int(toRow - fromRow + 1))
        var column = floor(min(fromLane, toLane)) + 1
        while column < max(fromLane, toLane) {
            let key = NSNumber(value: Double(column))
            let rows: NSMutableIndexSet
            if let existing = crossedRows[key] as? NSMutableIndexSet {
                rows = existing
            } else {
                rows = NSMutableIndexSet()
                crossedRows[key] = rows
            }
            rows.add(in: range)
            column += 1
        }
    }
}
