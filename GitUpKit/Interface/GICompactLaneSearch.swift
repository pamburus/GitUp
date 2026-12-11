import Foundation

/// Searches existing reservations without moving nodes or updating occupancy.
@objc(GICompactLaneSearch)
public final class GICompactLaneSearch: NSObject {
    private let preference: GICompactLanePreference
    private let ancestorFan: Bool
    private let trunkOrigin: CGFloat
    private let trunkCount: UInt
    private let spacing: UInt

    @objc public init(preference: GICompactLanePreference, ancestorFan: Bool, trunkOrigin: CGFloat, trunkCount: UInt, spacing: UInt) {
        self.preference = preference
        self.ancestorFan = ancestorFan
        self.trunkOrigin = trunkOrigin
        self.trunkCount = trunkCount
        self.spacing = spacing
        super.init()
    }

    private func isTrunkLane(_ lane: CGFloat) -> Bool {
        lane >= trunkOrigin
            && abs((lane - trunkOrigin).remainder(dividingBy: CGFloat(spacing))) < 0.000001
            && lane < trunkOrigin + CGFloat(trunkCount * spacing)
    }

    /// A nil result requests the existing retry with more space between trunks.
    /// NSDictionary preserves the shared reservation tables without copying
    /// every NSIndexSet into a Swift value for each path.
    @objc public func findLane(
        in range: NSRange,
        occupied: NSDictionary,
        crossings: NSDictionary,
        projectedTip: Bool,
        projectedLabelPadding: Bool,
        titleRow: UInt,
        siblingRoom: NSValue?,
        excludeTrunks: Bool
    ) -> NSNumber? {
        func intersects(_ table: NSDictionary, _ lane: CGFloat, _ rows: NSRange) -> Bool {
            (table[NSNumber(value: Double(lane))] as? NSIndexSet)?.intersects(in: rows) ?? false
        }
        let spinOff = preference.spinOff
        let source = preference.sourceLane
        let lower = preference.lowerBound
        let upper = preference.upperBound
        let searchLimit = 2 * (UInt(occupied.count) + trunkCount * spacing + 2)
        var distance: UInt = 0
        while true {
            if !spinOff && upper < CGFloat.greatestFiniteMagnitude && distance > 2 * spacing * trunkCount {
                return nil
            }
            let nested = (spinOff && ancestorFan) || (spinOff && distance >= searchLimit)
            let relaxSideRoom = spinOff && distance >= 2 * searchLimit
            let searchDistance = relaxSideRoom ? distance - 2 * searchLimit
                : ((nested && !ancestorFan) ? distance - searchLimit : distance)
            // After the final relaxation, both sides move monotonically away
            // from the source. No later candidate can reenter a finite corridor.
            if relaxSideRoom && upper < .greatestFiniteMagnitude &&
                CGFloat(searchDistance / 2 + 1) > max(source - lower, upper - source) {
                return nil
            }
            let candidate: CGFloat
            if spinOff {
                candidate = source + CGFloat(searchDistance / 2 + 1) * (searchDistance.isMultiple(of: 2) ? -1 : 1)
            } else {
                candidate = preference.preferredLane + CGFloat((distance + 1) / 2) * (distance.isMultiple(of: 2) ? -1 : 1)
            }
            distance += 1
            if candidate < lower || candidate > upper { continue }
            if projectedTip && ancestorFan {
                var between = min(source, candidate) + 1
                while between < max(source, candidate) {
                    // All nearer lanes were occupied. Widen the trunk corridor
                    // rather than projecting this label across another history.
                    if isTrunkLane(between) { return nil }
                    between += 1
                }
            }
            var blocked = intersects(occupied, candidate, range)
            // Ancestor projections belong next to their real history. Rejecting
            // every lane crossed by a temporary connector can push the marker
            // across all permanent trunks, creating many more intersections.
            if projectedTip && !ancestorFan && !relaxSideRoom {
                blocked = blocked || intersects(crossings, candidate, range)
            }
            if projectedLabelPadding && intersects(occupied, candidate - 1, NSRange(location: Int(titleRow), length: 1)) {
                continue
            }
            if let room = siblingRoom, spinOff && !relaxSideRoom {
                if candidate - 1 < lower || candidate + 1 > upper
                    || intersects(occupied, candidate - 1, room.rangeValue)
                    || intersects(occupied, candidate + 1, room.rangeValue) {
                    continue
                }
            }
            if spinOff && !nested {
                blocked = blocked || intersects(crossings, candidate, range)
                // Do not cross a permanent trunk or another temporary path.
                var between = min(source, candidate) + 1
                while between < max(source, candidate) {
                    if isTrunkLane(between) || intersects(occupied, between, range) {
                        blocked = true
                        break
                    }
                    between += 1
                }
            }
            if !(excludeTrunks && isTrunkLane(candidate)) && !blocked {
                return NSNumber(value: Double(candidate))
            }
        }
    }
}
