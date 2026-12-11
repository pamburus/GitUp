import Foundation

/// Inspects paths and connector geometry without changing graph state.
@objc(GICompactPathAnalysis)
public final class GICompactPathAnalysis: NSObject {
    /// Drawing-line ownership can differ from real-commit ownership. Keep
    /// each owned dummy wait on the lane of the preceding real commit.
    @objc public static func trunkWaitLanes(in line: GILine, initialLane: CGFloat) -> [NSNumber: NSNumber] {
        let nodes = line.nodes as? [GINode] ?? []
        var lane = NSNumber(value: Double(initialLane))
        var waits: [NSNumber: NSNumber] = [:]
        for (index, node) in nodes.enumerated() {
            if !node.isDummy {
                lane = NSNumber(value: Double(node.x))
            } else if node.primaryLine === line {
                waits[NSNumber(value: index)] = lane
            }
        }
        return waits
    }

    /// Side lanes exclude trunk endpoints, allowing consecutive spin-offs to
    /// reuse a lane. Satellite tips retain their first row for marker placement.
    @objc public static func reservationRange(
        in path: [GINode],
        spinOff: Bool,
        firstRow: UInt,
        lastRow: UInt,
        satellite: Bool
    ) -> NSRange {
        if spinOff {
            let first = firstRow + (satellite ? 0 : 1)
            return NSRange(location: Int(first), length: Int(lastRow - first))
        }
        guard let first = path.first else { return NSRange(location: NSNotFound, length: 0) }
        var start = first.layer.index
        var end = start
        for node in path.dropFirst() {
            start = min(start, node.layer.index)
            end = max(end, node.layer.index)
        }
        return NSRange(location: Int(start), length: Int(end - start + 1))
    }

    /// Attaches to the nearest positioned real history, including remote paths
    /// that have already been placed beside the original trunk.
    @objc public static func sharedAttachment(
        in line: GILine,
        owners: [NSNumber: NSNumber],
        positionedLines: Set<GILine>,
        fallback: GINode?
    ) -> GINode? {
        for case let node as GINode in line.nodes where !node.isDummy {
            if let commit = node.commit,
               owners[NSNumber(value: commit.autoIncrementID)] != nil {
                return node
            }
            if node.primaryLine !== line, positionedLines.contains(node.primaryLine) {
                return node
            }
        }
        return fallback
    }

    /// Returns the real secondary-parent endpoint of a pure connector whose
    /// waiting lane was pushed outside its endpoints by occupied columns.
    @objc public static func mergeConnectorEnd(
        in line: GILine,
        owners: [NSNumber: NSNumber]
    ) -> NSNumber? {
        guard let nodes = line.nodes as? [GINode], let source = nodes.first, !line.isBranchMainLine, !source.isDummy,
              let sourceCommit = source.commit else { return nil }
        var end = 1
        while end < nodes.count && nodes[end].isDummy { end += 1 }
        guard end < nodes.count, end >= 2,
              let destinationCommit = nodes[end].commit,
              owners[NSNumber(value: sourceCommit.autoIncrementID)] == nil,
              owners[NSNumber(value: destinationCommit.autoIncrementID)] != nil else { return nil }
        let parents = sourceCommit.parents as? [GCHistoryCommit] ?? []
        guard parents.contains(where: { $0.isEqual(to: destinationCommit) }),
              parents.first?.isEqual(to: destinationCommit) != true else { return nil }
        let lower = min(nodes[0].x, nodes[end].x)
        let upper = max(nodes[0].x, nodes[end].x)
        guard !(upper <= lower) else { return nil }
        var outside = false
        for index in 1..<end {
            guard nodes[index].isDummy, nodes[index].primaryLine === line else { return nil }
            let lane = nodes[index].x
            outside = outside || lane < lower || lane > upper
        }
        return outside ? NSNumber(value: end) : nil
    }

    /// Coalesces vertical waiting runs so long histories do not multiply
    /// crossing checks. Each range runs from its first to last node index.
    @objc public static func obstacleRanges(columns: [NSNumber]) -> [NSValue] {
        obstacleRanges(count: columns.count) { CGFloat(columns[$0].doubleValue) }.map { NSValue(range: $0) }
    }

    fileprivate static func obstacleRanges(count: Int, column: (Int) -> CGFloat) -> [NSRange] {
        var ranges: [NSRange] = []
        var first = 0
        while first + 1 < count {
            var last = first + 1
            while last + 1 < count &&
                abs(column(first) - column(last)) < 0.000001 &&
                abs(column(last) - column(last + 1)) < 0.000001 {
                last += 1
            }
            ranges.append(NSRange(location: first, length: last - first))
            first = last
        }
        return ranges
    }

    /// Scores the gaps between endpoint lanes without moving graph coordinates.
    /// Equal crossing counts prefer the shortest departure, retaining the first
    /// candidate when both scores tie.
    @objc public static func connectorInsertionLane(
        from source: CGPoint,
        to destination: CGPoint,
        crossingCount: (GICompactConnectorRoute) -> UInt
    ) -> CGFloat {
        let lower = min(source.x, destination.x)
        let upper = max(source.x, destination.x)
        var lane = floor((lower + upper) / 2) + 1
        var bestCrossings = UInt.max
        var bestDeparture = CGFloat.greatestFiniteMagnitude
        var candidate = floor(lower) + 1
        while candidate <= upper {
            let x = candidate - 0.5
            let route = GICompactConnectorRoute(source: source, destination: destination, lane: x)
            let count = crossingCount(route)
            let departure = abs(x - source.x)
            if count < bestCrossings || (count == bestCrossings && departure < bestDeparture) {
                bestCrossings = count
                bestDeparture = departure
                lane = candidate
            }
            candidate += 1
        }
        return lane
    }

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
        owners: [NSNumber: NSNumber]
    ) -> NSNumber? {
        guard let nodes = branch.mainLine.nodes as? [GINode],
              let first = nodes.first, let attachment = nodes.last,
              first.isDummy, !attachment.isDummy,
              (branch.tipNode?.commit?.localBranches?.count ?? 0) == 0,
              let commit = first.commit,
              owners[NSNumber(value: commit.autoIncrementID)] == nil,
              !(abs(first.x - attachment.x) <= 2) else { return nil }
        for node in nodes.dropLast() {
            guard node.isDummy, node.primaryLine === branch.mainLine else { return nil }
        }
        return NSNumber(value: Double(attachment.x))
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

/// Mutable obstacle geometry shared by successive connector-routing decisions.
@objc(GICompactConnectorObstacles)
public final class GICompactConnectorObstacles: NSObject {
    private struct Segment {
        var start: CGPoint
        var end: CGPoint
        let owner: NSObject
    }

    private var segments: [Segment] = []

    // Rows stay fixed across column insertions and reroutes. Store segment
    // indices so queries always see the current horizontal coordinates.
    private struct RowInterval {
        let segment: Int
        let lower: CGFloat
        var subtreeUpper: CGFloat
    }

    private var rowIndex: [RowInterval] = []

    private func indexRowsIfNeeded() {
        guard rowIndex.count != segments.count else { return }
        rowIndex = segments.indices.map {
            let segment = segments[$0]
            return RowInterval(segment: $0, lower: min(segment.start.y, segment.end.y),
                               subtreeUpper: max(segment.start.y, segment.end.y))
        }.sorted { $0.lower < $1.lower }

        // Each midpoint is the root of its half-open subrange.
        func summarize(_ lower: Int, _ upper: Int) -> CGFloat {
            guard lower < upper else { return -.infinity }
            let middle = lower + (upper - lower) / 2
            let left = summarize(lower, middle)
            let right = summarize(middle + 1, upper)
            let maximum = max(rowIndex[middle].subtreeUpper, left, right)
            rowIndex[middle].subtreeUpper = maximum
            return maximum
        }
        _ = summarize(0, rowIndex.count)
    }

    @objc public func append(line: GILine) {
        let nodes = line.nodes as? [GINode] ?? []
        for range in GICompactPathAnalysis.obstacleRanges(count: nodes.count, column: { nodes[$0].x }) {
            let first = nodes[range.location]
            let last = nodes[NSMaxRange(range)]
            append(start: CGPoint(x: first.x, y: first.layer.y), end: CGPoint(x: last.x, y: last.layer.y), owner: line)
        }
    }

    @objc public func append(start: CGPoint, end: CGPoint, owner: NSObject) {
        segments.append(Segment(start: start, end: end, owner: owner))
    }

    @objc public func crossings(route: GICompactConnectorRoute, excluding owner: NSObject) -> UInt {
        var count: UInt = 0
        indexRowsIfNeeded()
        let firstRow = min(route.source.y, route.departure.y, route.arrival.y, route.destination.y)
        let lastRow = max(route.source.y, route.departure.y, route.arrival.y, route.destination.y)
        func visit(_ lower: Int, _ upper: Int) {
            guard lower < upper else { return }
            let middle = lower + (upper - lower) / 2
            let interval = rowIndex[middle]
            guard interval.subtreeUpper >= firstRow else { return }
            visit(lower, middle)
            guard interval.lower <= lastRow else { return }
            visit(middle + 1, upper)
            let segment = segments[interval.segment]
            guard segment.owner !== owner, max(segment.start.y, segment.end.y) >= firstRow else { return }
            if GICompactPathAnalysis.segmentsCross(from: route.source, to: route.departure, from: segment.start, to: segment.end) { count += 1 }
            if GICompactPathAnalysis.segmentsCross(from: route.departure, to: route.arrival, from: segment.start, to: segment.end) { count += 1 }
            if GICompactPathAnalysis.segmentsCross(from: route.arrival, to: route.destination, from: segment.start, to: segment.end) { count += 1 }
        }
        visit(0, rowIndex.count)
        return count
    }

    @objc public func insertColumn(at lane: CGFloat) {
        for index in segments.indices {
            if segments[index].start.x >= lane { segments[index].start.x += 1 }
            if segments[index].end.x >= lane { segments[index].end.x += 1 }
        }
    }

    @objc public func reroute(owner: NSObject, fromRow: CGFloat, toRow: CGFloat, lane: CGFloat) {
        for index in segments.indices where segments[index].owner === owner {
            if segments[index].start.y > fromRow && segments[index].start.y < toRow { segments[index].start.x = lane }
            if segments[index].end.y > fromRow && segments[index].end.y < toRow { segments[index].end.x = lane }
        }
    }
}

/// Selects unpositioned nodes and keeps older dummy waits on shared history.
@objc(GICompactPathPlacement)
public final class GICompactPathPlacement: NSObject {
    @objc public let path: [GINode]
    /// Node indices mapped to the lane of their preceding real commit.
    @objc public let sharedWaitLanes: [NSNumber: NSNumber]

    @objc public init(line: GILine, owners: [NSNumber: NSNumber], satellite: Bool, attachment: GINode?) {
        let nodes = line.nodes as? [GINode] ?? []
        var path: [GINode] = []
        var waits: [NSNumber: NSNumber] = [:]
        var reachedTrunk = false
        var sharedLane: NSNumber = 0
        for (index, node) in nodes.enumerated() {
            let owned = node.commit.flatMap { owners[NSNumber(value: $0.autoIncrementID)] } != nil
            let joinsOwnedHistory = !satellite && !line.isBranchMainLine && index > 0 && owned
            if !node.isDummy && (reachedTrunk || (satellite && node === attachment) || joinsOwnedHistory) {
                reachedTrunk = true
                sharedLane = NSNumber(value: Double(node.x))
            }
            if reachedTrunk {
                if node.isDummy && node.primaryLine === line {
                    waits[NSNumber(value: index)] = sharedLane
                }
                continue
            }
            if node.primaryLine === line && (node.isDummy || !owned) {
                path.append(node)
            }
        }
        self.path = path
        sharedWaitLanes = waits
        super.init()
    }
}
