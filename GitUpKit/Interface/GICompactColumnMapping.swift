import Foundation

/// Removes globally empty columns while preserving lane order and label gaps.
@objc(GICompactColumnMapping)
public final class GICompactColumnMapping: NSObject {
    @objc public let columns: [NSNumber: NSNumber]

    @objc public convenience init(nodes: [GINode], paddingColumns: Set<NSNumber>) {
        self.init(nodeColumns: Set(nodes.lazy.map { NSNumber(value: Double($0.x)) }), paddingColumns: paddingColumns)
    }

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

/// Makes one lane of room while preserving the order of graph and label columns.
@objc(GICompactColumnInsertion)
public final class GICompactColumnInsertion: NSObject {
    @objc public let columns: [NSNumber: NSNumber]
    @objc public let paddingColumns: Set<NSNumber>

    @objc public convenience init(insertion: CGFloat, nodes: [GINode], lines: [GILine], paddingColumns: Set<NSNumber>) {
        let columns = Set(nodes.lazy.map { NSNumber(value: Double($0.x)) })
            .union(lines.lazy.map { NSNumber(value: Double($0.x)) })
        self.init(insertion: insertion, columns: columns, paddingColumns: paddingColumns)
    }

    @objc public init(insertion: CGFloat, columns: Set<NSNumber>, paddingColumns: Set<NSNumber>) {
        var mapping: [NSNumber: NSNumber] = [:]
        for column in columns.union(paddingColumns) {
            let lane = column.doubleValue
            mapping[column] = NSNumber(value: lane >= insertion ? lane + 1 : lane)
        }
        self.columns = mapping
        self.paddingColumns = Set(paddingColumns.compactMap { mapping[$0] })
        super.init()
    }
}
