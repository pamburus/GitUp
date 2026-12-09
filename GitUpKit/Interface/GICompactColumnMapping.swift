import Foundation

/// Removes globally empty columns while preserving lane order and label gaps.
@objc(GICompactColumnMapping)
public final class GICompactColumnMapping: NSObject {
    @objc public let columns: [NSNumber: NSNumber]

    @objc public init(nodeColumns: Set<NSNumber>, paddingColumns: Set<NSNumber>) {
        let ordered = paddingColumns.union(nodeColumns).sorted {
            $0.compare($1) == .orderedAscending
        }
        var mapping: [NSNumber: NSNumber] = [:]
        var column: CGFloat = (ordered.first?.doubleValue ?? 0) > 0 ? 1 : 0
        for original in ordered {
            mapping[original] = NSNumber(value: Double(column))
            // A label-only gap needs half the width of an actual graph lane.
            column += nodeColumns.contains(original) ? 1 : 0.5
        }
        columns = mapping
        super.init()
    }
}
