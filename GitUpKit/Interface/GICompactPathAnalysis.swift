import Foundation

/// Inspects unpositioned paths without changing nodes, lanes, or reservations.
@objc(GICompactPathAnalysis)
public final class GICompactPathAnalysis: NSObject {
    /// A remote marker containing only its own dummy prefix can move beside
    /// its real attachment when the allocated lane is more than two cells away.
    @objc public static func remotePrefixInsertion(
        for branch: GIBranch,
        sourceLane: CGFloat,
        attachmentLane: CGFloat,
        owners: [NSNumber: NSNumber]
    ) -> NSNumber? {
        guard let nodes = branch.mainLine.nodes as? [GINode],
              let first = nodes.first, let attachment = nodes.last,
              first.isDummy, !attachment.isDummy,
              (branch.tipNode?.commit?.localBranches?.count ?? 0) == 0,
              let commit = first.commit,
              owners[NSNumber(value: commit.autoIncrementID)] == nil,
              !(abs(sourceLane - attachmentLane) <= 2) else { return nil }
        for node in nodes.dropLast() {
            guard node.isDummy, node.primaryLine === branch.mainLine else { return nil }
        }
        return NSNumber(value: Double(attachmentLane))
    }

    /// Returns the first secondary-parent lane outside the source trunk.
    @objc public static func incomingLane(
        in path: [GINode],
        owners: [NSNumber: NSNumber],
        sourceLane: CGFloat
    ) -> NSNumber? {
        for node in path where !node.isDummy {
            let parents = node.commit?.parents as? [GCHistoryCommit] ?? []
            for parent in parents.dropFirst() {
                if let lane = owners[NSNumber(value: parent.autoIncrementID)],
                   !(abs(lane.doubleValue - sourceLane) < 0.000001) {
                    return lane
                }
            }
        }
        return nil
    }

    /// Sibling tips need space above their shared fork, rather than beside
    /// the entire older first-parent history below it.
    @objc public static func siblingRoom(
        in path: [GINode],
        tipNode: GINode,
        satelliteAnchors: [NSNumber: GCHistoryCommit]
    ) -> NSValue? {
        for node in path where !node.isDummy && node !== tipNode {
            guard let commit = node.commit,
                  satelliteAnchors[NSNumber(value: commit.autoIncrementID)] != nil,
                  (commit.children?.count ?? 0) > 1 else { continue }
            let firstRow = tipNode.layer.index
            return NSValue(range: NSRange(location: Int(firstRow), length: Int(node.layer.index - firstRow)))
        }
        return nil
    }
}
