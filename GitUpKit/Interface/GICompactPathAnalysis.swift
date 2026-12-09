import Foundation

/// Inspects paths and connector geometry without changing graph state.
@objc(GICompactPathAnalysis)
public final class GICompactPathAnalysis: NSObject {
    /// Counts only proper crossings. Shared endpoints, collinear overlaps and
    /// orientation products within the existing tolerance do not block a route.
    @objc(segmentsCrossFrom:to:from:to:)
    public static func segmentsCross(from a: CGPoint, to b: CGPoint, from c: CGPoint, to d: CGPoint) -> Bool {
        if max(a.y, b.y) < min(c.y, d.y) || max(c.y, d.y) < min(a.y, b.y) ||
            max(a.x, b.x) < min(c.x, d.x) || max(c.x, d.x) < min(a.x, b.x) {
            return false
        }
        func orientation(_ p: CGPoint, _ q: CGPoint, _ r: CGPoint) -> CGFloat {
            (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x)
        }
        return orientation(a, b, c) * orientation(a, b, d) < -0.0001 &&
            orientation(c, d, a) * orientation(c, d, b) < -0.0001
    }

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

/// A candidate connector path before a new column is inserted.
@objc(GICompactConnectorRoute)
public final class GICompactConnectorRoute: NSObject {
    @objc public let source: CGPoint
    @objc public let departure: CGPoint
    @objc public let arrival: CGPoint
    @objc public let destination: CGPoint

    @objc public init(source: CGPoint, destination: CGPoint, lane: CGFloat) {
        self.source = source
        self.destination = destination
        let halfHeight = (destination.y - source.y) / 2
        departure = CGPoint(x: lane, y: source.y + min(abs(lane - source.x), halfHeight))
        arrival = CGPoint(x: lane, y: destination.y - min(abs(destination.x - lane), halfHeight))
        super.init()
    }
}
