import Foundation

/// Plans side-path delays within spare rows while leaving external parents fixed.
@objc(GICompactRowRelaxation)
public final class GICompactRowRelaxation: NSObject {
    @objc public let minimumRows: [NSNumber: NSNumber]
    @objc public let changed: Bool

    @objc public init(nodes: [GINode], lines: [GILine], columns: [NSNumber: NSNumber]) {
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
            var movable: [GCHistoryCommit] = []
            var members: Set<NSNumber> = []
            for node in path.dropFirst() where !node.isDummy {
                if node.primaryLine !== line { break }
                if let commit = node.commit {
                    movable.append(commit)
                    members.insert(NSNumber(value: commit.autoIncrementID))
                }
            }
            guard let first = movable.first else { continue }
            let sourceKey = NSNumber(value: sourceCommit.autoIncrementID)
            let firstKey = NSNumber(value: first.autoIncrementID)
            let sourceRow = rows[sourceKey]?.intValue ?? 0
            let firstRow = rows[firstKey]?.intValue ?? 0
            let required = ceil(abs((columns[firstKey]?.doubleValue ?? 0) - (columns[sourceKey]?.doubleValue ?? 0)))
            var shift = Int(required) - (firstRow - sourceRow)
            if shift <= 0 { continue }
            // Every parent outside the movable sequence bounds the delay.
            for commit in movable {
                let row = rows[NSNumber(value: commit.autoIncrementID)]?.intValue ?? 0
                for case let parent as GCHistoryCommit in commit.parents ?? [] {
                    let key = NSNumber(value: parent.autoIncrementID)
                    if !members.contains(key), let parentRow = rows[key] {
                        shift = min(shift, parentRow.intValue - row - 1)
                    }
                }
            }
            if shift <= 0 { continue }
            for commit in movable {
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
