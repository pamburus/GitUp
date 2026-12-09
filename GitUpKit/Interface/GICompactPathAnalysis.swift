import Foundation

/// Inspects unpositioned paths without changing nodes, lanes, or reservations.
@objc(GICompactPathAnalysis)
public final class GICompactPathAnalysis: NSObject {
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
