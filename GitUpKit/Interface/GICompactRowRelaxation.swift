import Foundation

/// Plans side-path delays within spare rows while leaving external parents fixed.
@objc(GICompactRowRelaxation)
public final class GICompactRowRelaxation: NSObject {
    @objc public let minimumRows: [NSNumber: NSNumber]
    @objc public let changed: Bool

    @objc public init(nodes: [GINode], lines: [GILine]) {
        var rows: [NSNumber: NSNumber] = [:]
        for node in nodes where !node.isDummy {
            if let commit = node.commit {
                rows[NSNumber(value: commit.autoIncrementID)] = NSNumber(value: node.layer.index)
            }
        }
        var changed = false
        for line in lines {
            let path = line.nodes as? [GINode] ?? []
            guard let source = path.first, !source.isDummy,
                  source.primaryLine !== line, !line.isBranchMainLine,
                  let sourceCommit = source.commit else { continue }
            var movable: [GINode] = []
            var members: Set<NSNumber> = []
            for node in path.dropFirst() where !node.isDummy {
                if node.primaryLine !== line { break }
                if let commit = node.commit {
                    movable.append(node)
                    members.insert(NSNumber(value: commit.autoIncrementID))
                }
            }
            guard let firstNode = movable.first, let first = firstNode.commit else { continue }
            let sourceKey = NSNumber(value: sourceCommit.autoIncrementID)
            let firstKey = NSNumber(value: first.autoIncrementID)
            let sourceRow = rows[sourceKey]?.intValue ?? 0
            let firstRow = rows[firstKey]?.intValue ?? 0
            let required = GICompactCurve.minimumBendRows(forWidth: firstNode.x - source.x)
            var shift = Int(required) - (firstRow - sourceRow)
            if shift <= 0 { continue }
            // Every parent outside the movable sequence bounds the delay.
            for node in movable {
                guard let commit = node.commit else { continue }
                let row = rows[NSNumber(value: commit.autoIncrementID)]?.intValue ?? 0
                for case let parent as GCHistoryCommit in commit.parents ?? [] {
                    let key = NSNumber(value: parent.autoIncrementID)
                    if !members.contains(key), let parentRow = rows[key] {
                        shift = min(shift, parentRow.intValue - row - 1)
                    }
                }
            }
            if shift <= 0 { continue }
            for node in movable {
                guard let commit = node.commit else { continue }
                let key = NSNumber(value: commit.autoIncrementID)
                rows[key] = NSNumber(value: (rows[key]?.intValue ?? 0) + shift)
            }
            changed = true
        }
        minimumRows = rows
        self.changed = changed
        super.init()
    }
}

/// Allocates enough vertical room for each adjacent bend while preserving row
/// order and topology. Concurrent bends share the same added blank interval.
enum GICompactBendSpacing {
    static func rows(lines: [GILine], layers: [GILayer], planner: GICompactCurvePlanner, allowedEnds: Set<Int>?) -> [CGFloat] {
        var constraints: [Int: [(Int, CGFloat)]] = [:]
        for line in lines {
            let nodes = planner.nodes(for: line)
            for span in planner.ranges(for: line) {
                let first = nodes[span.location], last = nodes[NSMaxRange(span)]
                let width = GICompactCurve.minimumBendRows(forWidth: last.x - first.x)
                if last.layer.y - first.layer.y + 0.001 < width {
                    constraints[Int(last.layer.index), default: []].append((Int(first.layer.index), width))
                }
            }
        }
        // Neighboring arrivals need room to stagger both bend endpoints, not
        // just enough height for each individual width.
        for constraint in planner.alignmentConstraints where constraint.end.y - constraint.start.y + 0.001 < constraint.distance {
            constraints[Int(constraint.end.index), default: []].append((Int(constraint.start.index), constraint.distance))
        }
        var rows = layers.map { $0.y }
        for index in rows.indices {
            if index > 0 {
                rows[index] = max(rows[index], rows[index - 1] + layers[index].y - layers[index - 1].y)
            }
            if let allowedEnds, !allowedEnds.contains(index) { continue }
            for (start, distance) in constraints[index] ?? [] {
                rows[index] = max(rows[index], rows[start] + distance)
            }
        }
        return rows
    }
}
