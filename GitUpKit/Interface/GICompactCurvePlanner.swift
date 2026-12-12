import Foundation

/// Plans compact connectors together so wider bends preserve existing crossings
/// while leaving real commit dots and unrelated branches clear.
@objc(GICompactCurvePlanner)
public final class GICompactCurvePlanner: NSObject {
    private struct CurveKey: Hashable {
        let first: ObjectIdentifier
        let last: ObjectIdentifier
    }

    public private(set) var alignmentConstraints: [(start: GILayer, end: GILayer, distance: CGFloat)] = []

    private struct AlignedCurve {
        let curve: GICompactCurve
        let anchors: [GINode]
        let positions: [CGPoint]

        var matchesLayout: Bool {
            zip(anchors, positions).allSatisfy { node, position in
                abs(node.x - position.x) < 0.000001 && abs(node.layer.y - position.y) < 0.000001
            }
        }
    }

    private var alignedCurves: [CurveKey: AlignedCurve] = [:]
    private var endpoints: Set<ObjectIdentifier> = []
    private var connectionSides: [ObjectIdentifier: Int] = [:]
    private var plannedSpans: [ObjectIdentifier: [NSRange]] = [:]
    private let lineNodes: [ObjectIdentifier: [GINode]]

    @objc public convenience init(graph: GIGraph) {
        self.init(lines: graph.lines as? [GILine] ?? [], layers: graph.layers as? [GILayer] ?? [])
    }

    public init(lines: [GILine], layers: [GILayer]) {
        lineNodes = Dictionary(uniqueKeysWithValues: lines.map {
            (ObjectIdentifier($0), $0.nodes as? [GINode] ?? [])
        })
        super.init()
        classify(lines: lines)
        plan(lines: lines, layers: layers)
    }

    // Row spacing changes geometry while preserving node ownership and lanes.
    func replan(lines: [GILine], layers: [GILayer]) {
        alignedCurves.removeAll(keepingCapacity: true)
        plannedSpans.removeAll(keepingCapacity: true)
        alignmentConstraints.removeAll(keepingCapacity: true)
        plan(lines: lines, layers: layers)
    }

    @objc public func spans(for line: GILine) -> [NSValue] {
        ranges(for: line).map { NSValue(range: $0) }
    }

    func ranges(for line: GILine) -> [NSRange] {
        plannedSpans[ObjectIdentifier(line)] ?? []
    }

    @objc(curveForNodes:span:)
    public func curve(nodes: [GINode], span: NSRange) -> GICompactCurve {
        let last = NSMaxRange(span)
        let firstNode = nodes[span.location]
        let lastNode = nodes[last]
        let key = CurveKey(first: ObjectIdentifier(firstNode), last: ObjectIdentifier(lastNode))
        if let aligned = alignedCurves[key], aligned.matchesLayout { return aligned.curve }
        let start = point(firstNode)
        let end = point(lastNode)
        // Choose the tangent independently at each end of a side connector.
        // Use a diagonal tangent where the same branch runs straight through the
        // commit: one drawing line stays in the same column all the way from the
        // preceding real commit through the dot to the following real commit.
        // Use a vertical tangent at a terminal (such as a branch tip) or an
        // isolated dot where bends enter and leave. Two different drawing lines
        // can align at a dot, and bends can have short vertical waits beside it.
        // Neither establishes a straight-through branch.
        //
        // The planner approximates this distinction using drawing-line endpoints,
        // dummy waits and the sides from which neighboring connections approach.
        var entryDiagonal = !firstNode.isDummy && !endpoints.contains(ObjectIdentifier(firstNode))
        var exitDiagonal = !lastNode.isDummy && !endpoints.contains(ObjectIdentifier(lastNode))
        // Keep a one-sided connection on its vertical track when there is enough
        // bend room, including extra blank rows shared with wider bends.
        // A diagonal tangent here would also select an unnecessary middle lane.
        // Opposite-side fans retain their diagonal departures and arrivals.
        if end.y - start.y >= GICompactCurve.optimalBendHeight(forWidth: end.x - start.x) - 0.001 {
            if connectionSides[ObjectIdentifier(firstNode)] != 3, span.location > 0,
               abs(nodes[span.location - 1].x - start.x) < 0.001 { entryDiagonal = false }
            if connectionSides[ObjectIdentifier(lastNode)] != 3, last + 1 < nodes.count,
               abs(nodes[last + 1].x - end.x) < 0.001 { exitDiagonal = false }
        }
        // A split merge approach may have temporary columns strictly between
        // its endpoints. Try a continuous bend through that open corridor.
        // The planner checks intermediate commit dots and existing crossings
        // before accepting the span.
        if isInteriorMergeApproach(nodes, span) {
            return GICompactCurve(start: start, end: end, entryDiagonal: entryDiagonal, exitDiagonal: exitDiagonal)
        }
        return GICompactCurve.route(start: start, end: end, entryDiagonal: entryDiagonal, exitDiagonal: exitDiagonal)
    }

    private func point(_ node: GINode) -> CGPoint {
        CGPoint(x: node.x, y: node.layer.y)
    }

    func nodes(for line: GILine) -> [GINode] {
        lineNodes[ObjectIdentifier(line)] ?? []
    }

    private func classify(lines: [GILine]) {
        for line in lines {
            let nodes = nodes(for: line)
            let owned = nodes.filter { !$0.isDummy && $0.primaryLine === line }
            if let first = owned.first { endpoints.insert(ObjectIdentifier(first)) }
            // The oldest owned commit is also an endpoint when this drawing
            // line continues into another branch's ancestry.
            if let last = owned.last, last !== nodes.last { endpoints.insert(ObjectIdentifier(last)) }
            for (child, parent) in zip(nodes, nodes.dropFirst()) {
                let delta = parent.x - child.x
                if abs(delta) < 0.001 { continue }
                connectionSides[ObjectIdentifier(child), default: 0] |= delta < 0 ? 1 : 2
                connectionSides[ObjectIdentifier(parent), default: 0] |= delta < 0 ? 2 : 1
            }
        }
    }

    private func isInteriorMergeApproach(_ nodes: [GINode], _ span: NSRange) -> Bool {
        let end = NSMaxRange(span)
        guard span.location == 0, span.length > 1, !nodes[0].isDummy, !nodes[end].isDummy,
              let parents = nodes[0].commit.parents as? [GCHistoryCommit],
              parents.dropFirst().contains(where: { $0 === nodes[end].commit }) else { return false }
        let direction: CGFloat = nodes[end].x > nodes[0].x ? 1 : -1
        return (1...end).allSatisfy { index in
            (index == end || nodes[index].isDummy) && direction * (nodes[index].x - nodes[index-1].x) > 0.001
        }
    }

    private func spans(nodes: [GINode], arrivals: [Int: NSRange]) -> [NSRange] {
        var ends: [Int: Int] = [:]
        for span in arrivals.values { ends[span.location] = NSMaxRange(span) }
        var result: [NSRange] = []
        var first = 0
        while first + 1 < nodes.count {
            var last = ends[first] ?? first + 1
            while nodes[last].isDummy && last + 1 < nodes.count && ends[last] == nil {
                // A straight vertical wait is collinear at every row spacing.
                let ax = nodes[first].x, bx = nodes[last].x, cx = nodes[last + 1].x
                if ax == bx && bx == cx {
                    last += 1
                    continue
                }
                let a = CGPoint(x: ax, y: nodes[first].layer.y)
                let b = CGPoint(x: bx, y: nodes[last].layer.y)
                let c = CGPoint(x: cx, y: nodes[last + 1].layer.y)
                if abs((b.x-a.x)*(c.y-b.y) - (b.y-a.y)*(c.x-b.x)) > 0.001 ||
                    (abs(b.x-a.x) >= 0.001 && abs(c.x-b.x) >= 0.001 &&
                     (b.x-a.x)*(c.x-b.x) < 0) { break }
                last += 1
            }
            result.append(NSRange(location: first, length: last - first))
            first = last
        }
        return result
    }

    private func initialArrivals(nodes: [GINode]) -> [Int: NSRange] {
        guard nodes.count > 1 else { return [:] }
        var arrivals: [Int: NSRange] = [:]
        for end in 1..<nodes.count {
            let waiting = nodes[end - 1]
            let width = abs(nodes[end].x - waiting.x)
            if !waiting.isDummy || width <= 1 { continue }
            var first = end - 1
            while first > 0 && nodes[first - 1].isDummy &&
                abs(nodes[first - 1].x - waiting.x) < 0.001 &&
                nodes[end].layer.y - nodes[first - 1].layer.y <= GICompactCurve.minimumBendRows(forWidth: width) { first -= 1 }
            if first + 1 < end { arrivals[end] = NSRange(location: first, length: end - first) }
        }
        for first in 0..<(nodes.count - 1) {
            let waiting = nodes[first + 1]
            let width = abs(waiting.x - nodes[first].x)
            if nodes[first].isDummy || !waiting.isDummy || width <= 1 { continue }
            var runEnd = first + 1
            while runEnd + 1 < nodes.count && nodes[runEnd].isDummy &&
                abs(nodes[runEnd].x - waiting.x) < 0.001 { runEnd += 1 }
            var last = first + 1
            while last + 1 <= runEnd && abs(nodes[last + 1].x - waiting.x) < 0.001 &&
                nodes[last + 1].layer.y - nodes[first].layer.y <= GICompactCurve.minimumBendRows(forWidth: width) { last += 1 }
            if let arrival = arrivals[runEnd], arrival.location < last {
                // Competing bends share a short waiting track proportionally.
                let otherWidth = abs(nodes[runEnd].x - waiting.x)
                let offset = floor(CGFloat(runEnd - first) * width / (width + otherWidth))
                let split = max(first + 1, min(runEnd - 1, first + Int(offset)))
                last = min(last, split)
                let arrivalStart = max(arrival.location, split)
                arrivals[runEnd] = arrivalStart + 1 < runEnd ?
                    NSRange(location: arrivalStart, length: runEnd - arrivalStart) : nil
            }
            if first + 1 < last { arrivals[first + 1] = NSRange(location: first, length: last - first) }
        }
        var mergeEnd = 1
        while mergeEnd < nodes.count && nodes[mergeEnd].isDummy { mergeEnd += 1 }
        if mergeEnd > 1, mergeEnd < nodes.count, !nodes[0].isDummy,
           let commit = nodes[0].commit, let destination = nodes[mergeEnd].commit,
           let parents = commit.parents as? [GCCommit], parents.count > 1,
           parents.contains(where: { $0.isEqual(to: destination) }),
           parents.first?.isEqual(to: destination) != true {
            let curve = curve(nodes: nodes, span: NSRange(location: 0, length: mergeEnd))
            let width = abs(curve.end.x - curve.start.x)
            let height = curve.end.y - curve.start.y
            let direction: CGFloat = curve.end.x >= curve.start.x ? 1 : -1
            var monotone = direction * (curve.firstControl.x - curve.start.x) >= 0 &&
                direction * (curve.secondControl.x - curve.firstControl.x) >= 0 &&
                direction * (curve.end.x - curve.secondControl.x) >= 0
            for index in 1...mergeEnd where direction * (nodes[index].x - nodes[index - 1].x) < -0.001 {
                monotone = false
            }
            if width > 0.001 && (height <= 2 * sqrt(2) * width || isInteriorMergeApproach(nodes, NSRange(location: 0, length: mergeEnd))) && monotone {
                // Replace only this merge prefix, retaining older local bends.
                arrivals = arrivals.filter { $0.value.location >= mergeEnd }
                arrivals[mergeEnd] = NSRange(location: 0, length: mergeEnd)
            }
        }
        return arrivals
    }

    private func existingCrossing(original: GICompactCurve, nodes: [GINode], edge: Int, otherNodes: [GINode]) -> Bool {
        guard !otherNodes.isEmpty else { return false }
        var lower = 0, upper = otherNodes.count - 1
        while lower < upper {
            let middle = (lower + upper) / 2
            if otherNodes[middle].layer.y < original.start.y { lower = middle + 1 } else { upper = middle }
        }
        var index = lower > 0 ? lower - 1 : 0
        while index + 1 < otherNodes.count && otherNodes[index].layer.y < original.end.y {
            defer { index += 1 }
            if nodes[edge - 1] === otherNodes[index] || nodes[edge - 1] === otherNodes[index + 1] ||
                nodes[edge] === otherNodes[index] || nodes[edge] === otherNodes[index + 1] { continue }
            if original.intersects(curve(nodes: otherNodes, span: NSRange(location: index, length: 1))) { return true }
        }
        return false
    }

    private struct Cell: Hashable {
        let row: Int
        let column: Int
    }

    private final class Record {
        let line: GILine
        let span: NSRange
        let curve: GICompactCurve

        init(line: GILine, span: NSRange, curve: GICompactCurve) {
            self.line = line
            self.span = span
            self.curve = curve
        }
    }

    private struct Crossing: Hashable {
        let line: ObjectIdentifier
        let edge: Int
        let branch: ObjectIdentifier
    }

    private func branchKey(_ line: GILine) -> ObjectIdentifier {
        if let branch = line.branch { return ObjectIdentifier(branch) }
        return ObjectIdentifier(line)
    }

    private func visitCells(of curve: GICompactCurve, _ visit: (Cell) -> Void) {
        var row = Int(floor(curve.start.y))
        while row < Int(ceil(curve.end.y)) {
            let a = curve.x(atRow: CGFloat(row)), b = curve.x(atRow: CGFloat(row + 1))
            let first = Int(floor(min(a, b) - 0.1))
            let last = Int(floor(max(a, b) + 0.1))
            for column in first...last { visit(Cell(row: row, column: column)) }
            row += 1
        }
    }

    private func alignBends(records: [Record], layers: [GILayer]) {
        func key(_ record: Record) -> CurveKey {
            let path = nodes(for: record.line)
            return CurveKey(first: ObjectIdentifier(path[record.span.location]),
                            last: ObjectIdentifier(path[NSMaxRange(record.span)]))
        }
        func current(_ record: Record) -> GICompactCurve {
            if let aligned = alignedCurves[key(record)], aligned.matchesLayout { return aligned.curve }
            return record.curve
        }
        var groups: [[Record]] = []
        for record in records {
            let curve = record.curve
            let width = abs(curve.end.x - curve.start.x)
            guard width > 1, curve.end.y - curve.start.y + 0.001 >= GICompactCurve.optimalBendHeight(forWidth: width),
                  abs(curve.firstControl.x - curve.start.x) < 0.001,
                  abs(curve.secondControl.x - curve.end.x) < 0.001 else { continue }
            let direction: CGFloat = curve.end.x > curve.start.x ? 1 : -1
            if let index = groups.firstIndex(where: { group in
                guard let first = group.first,
                      abs(first.curve.end.y - curve.end.y) < 0.001,
                      direction * (first.curve.end.x - first.curve.start.x) > 0 else { return false }
                var overlaps = false
                for member in group {
                    let other = member.curve
                    if (curve.start.x - other.start.x) * (curve.end.x - other.end.x) < -0.001 { return false }
                    overlaps = overlaps || max(min(curve.start.x, curve.end.x), min(other.start.x, other.end.x)) <
                        min(max(curve.start.x, curve.end.x), max(other.start.x, other.end.x))
                }
                return overlaps
            }) {
                groups[index].append(record)
            } else {
                groups.append([record])
            }
        }
        for group in groups where group.count > 1 {
            let direction: CGFloat = group[0].curve.end.x > group[0].curve.start.x ? 1 : -1
            let firstLane = group.map { direction * $0.curve.start.x }.min() ?? 0
            let proposals = GICompactCurve.alignedVerticalRoutes(group.map(\.curve))
            let proposedByKey = Dictionary(group.enumerated().map { (key($0.element), proposals[$0.offset]) }, uniquingKeysWith: { first, _ in first })
            var valid = true
            for (index, record) in group.enumerated() {
                let proposed = proposals[index]
                let original = current(record)
                let path = nodes(for: record.line)
                let first = path[record.span.location], last = path[NSMaxRange(record.span)]
                for layer in layers[(Int(first.layer.index) + 1)..<Int(last.layer.index)] {
                    let oldX = original.x(atRow: layer.y)
                    let newX = proposed.x(atRow: layer.y)
                    if (layer.nodes as? [GINode] ?? []).contains(where: {
                        !$0.isDummy && abs($0.x - newX) < 0.25 && abs($0.x - oldX) >= 0.25
                    }) { valid = false; break }
                }
                if !valid { break }
                for other in records where other.line !== record.line {
                    // Alignment preserves endpoints and the intersection test's
                    // vertical tolerance. Disjoint intervals need no geometry.
                    if other.curve.end.y + 0.001 < proposed.start.y || proposed.end.y + 0.001 < other.curve.start.y { continue }
                    let otherPath = nodes(for: other.line)
                    let a = otherPath[other.span.location], b = otherPath[NSMaxRange(other.span)]
                    if first === a || first === b || last === a || last === b { continue }
                    let otherOriginal = current(other)
                    let otherProposed = proposedByKey[key(other)] ?? otherOriginal
                    if proposed.intersects(otherProposed) && !original.intersects(otherOriginal) {
                        valid = false
                        break
                    }
                }
                if !valid { break }
            }
            if valid {
                for record in group {
                    let path = nodes(for: record.line)
                    alignmentConstraints.append((path[record.span.location].layer, path[NSMaxRange(record.span)].layer,
                                                 GICompactCurve.minimumBendRows(forWidth: direction * record.curve.end.x - firstLane)))
                }
                let anchors = group.flatMap { record -> [GINode] in
                    let path = nodes(for: record.line)
                    return [path[record.span.location], path[NSMaxRange(record.span)]]
                }
                let positions = anchors.map(point)
                for (index, record) in group.enumerated() {
                    alignedCurves[key(record)] = AlignedCurve(curve: proposals[index], anchors: anchors, positions: positions)
                }
            }
        }
    }

    private func plan(lines: [GILine], layers: [GILayer]) {
        var plans: [ObjectIdentifier: [Int: NSRange]] = [:]
        for line in lines { plans[ObjectIdentifier(line)] = initialArrivals(nodes: nodes(for: line)) }
        // Without candidate arrivals there is nothing to contract. Build the
        // spatial index only when a crossing query can actually use it.
        if plans.values.allSatisfy({ $0.isEmpty }) {
            var records: [Record] = []
            var hasWideBend = false
            for line in lines {
                let path = nodes(for: line)
                let ranges = spans(nodes: path, arrivals: [:])
                plannedSpans[ObjectIdentifier(line)] = ranges
                if !hasWideBend {
                    hasWideBend = ranges.contains { abs(path[NSMaxRange($0)].x - path[$0.location].x) > 1 }
                }
            }
            // Alignment validates proposals against all other curves.
            if hasWideBend {
                for line in lines {
                    let path = nodes(for: line)
                    for span in plannedSpans[ObjectIdentifier(line)] ?? [] {
                        records.append(Record(line: line, span: span, curve: curve(nodes: path, span: span)))
                    }
                }
                alignBends(records: records, layers: layers)
            }
            return
        }
        var rows: [Cell: [Record]] = [:]
        // A long vertical wait touches the same columns on every row. Index
        // it once per band and check its exact row extent at query time.
        let bandHeight = 32
        var verticalBands: [Cell: [Record]] = [:]
        func updateIndex(_ record: Record, inserting: Bool) {
            let curve = record.curve
            if curve.start.x == curve.end.x {
                let firstRow = Int(floor(curve.start.y))
                let endRow = Int(ceil(curve.end.y))
                guard firstRow < endRow else { return }
                for band in (firstRow / bandHeight)...((endRow - 1) / bandHeight) {
                    for column in Int(floor(curve.start.x - 0.1))...Int(floor(curve.start.x + 0.1)) {
                        let cell = Cell(row: band, column: column)
                        if inserting { verticalBands[cell, default: []].append(record) }
                        else { verticalBands[cell]?.removeAll { $0 === record } }
                    }
                }
            } else {
                visitCells(of: curve) { cell in
                    if inserting { rows[cell, default: []].append(record) }
                    else { rows[cell]?.removeAll { $0 === record } }
                }
            }
        }
        var recordsByLine: [ObjectIdentifier: [Record]] = [:]
        // Reindex only changed lines between retries; rebuilding every record
        // for each contracted bend is quadratic on histories with many refs.
        func indexLine(_ line: GILine) {
            let key = ObjectIdentifier(line)
            for record in recordsByLine[key] ?? [] {
                updateIndex(record, inserting: false)
            }
            let nodes = nodes(for: line)
            let records = spans(nodes: nodes, arrivals: plans[key] ?? [:]).map { span in
                Record(line: line, span: span, curve: curve(nodes: nodes, span: span))
            }
            for record in records {
                updateIndex(record, inserting: true)
            }
            recordsByLine[key] = records
        }
        for line in lines { autoreleasepool { indexLine(line) } }
        // Most drawing lines cover only a small part of their branch's history.
        // Bucket by logical layer, which stays fixed when bend spacing changes.
        let bucketHeight: UInt = 64
        struct BranchRows: Hashable {
            let branch: ObjectIdentifier
            let bucket: UInt
        }
        var branchLines: [BranchRows: [GILine]] = [:]
        for line in lines {
            let path = nodes(for: line)
            guard path.count > 1, let first = path.first, let last = path.last else { continue }
            let branch = branchKey(line)
            for bucket in (first.layer.index / bucketHeight)...(last.layer.index / bucketHeight) {
                branchLines[BranchRows(branch: branch, bucket: bucket), default: []].append(line)
            }
        }
        var existingCrossings: [Crossing: Bool] = [:]
        var changed: Bool
        repeat {
            changed = false
            autoreleasepool {
                for line in lines {
                    let key = ObjectIdentifier(line)
                    let nodes = nodes(for: line)
                    var arrivals = plans[key] ?? [:]
                    var lineChanged = false
                    for edge in arrivals.keys.sorted() {
                        while let proposed = arrivals[edge] {
                            let first = proposed.location, end = NSMaxRange(proposed)
                            let departure = edge == first + 1
                            let curve = curve(nodes: nodes, span: proposed)
                            // Membership is by record identity, avoiding the
                            // equal-length NSArray hash collisions of old records.
                            var neighbours: [Record] = []
                            var seen: Set<ObjectIdentifier> = []
                            visitCells(of: curve) { cell in
                                let band = Cell(row: cell.row / bandHeight, column: cell.column)
                                for record in verticalBands[band] ?? [] where
                                    record.curve.start.y < CGFloat(cell.row + 1) && record.curve.end.y > CGFloat(cell.row) &&
                                    seen.insert(ObjectIdentifier(record)).inserted {
                                    neighbours.append(record)
                                }
                                for record in rows[cell] ?? [] where seen.insert(ObjectIdentifier(record)).inserted {
                                    neighbours.append(record)
                                }
                            }
                            var blocked = false
                            let firstRow = Int(nodes[first].layer.index) + 1
                            let lastRow = Int(nodes[end].layer.index)
                            if firstRow < lastRow {
                                for row in firstRow..<lastRow {
                                    let x = curve.x(atRow: layers[row].y)
                                    if (layers[row].nodes as? [GINode] ?? []).contains(where: { !$0.isDummy && abs($0.x - x) < 0.25 }) {
                                        blocked = true
                                        break
                                    }
                                }
                            }
                            for record in neighbours {
                                if blocked { break }
                                if record.line === line { continue }
                                let otherNodes = self.nodes(for: record.line)
                                let otherFirst = record.span.location, otherEnd = NSMaxRange(record.span)
                                if nodes[first] === otherNodes[otherFirst] || nodes[first] === otherNodes[otherEnd] ||
                                    nodes[end] === otherNodes[otherFirst] || nodes[end] === otherNodes[otherEnd] { continue }
                                if curve.intersects(record.curve) {
                                    // A continuous merge bend replaces the entire approach.
                                    // Its crossing with this particular line can already
                                    // occur before the final dummy-to-parent segment.
                                    if isInteriorMergeApproach(nodes, proposed),
                                       (first+1...end).contains(where: { step in
                                           let old = self.curve(nodes: nodes, span: NSRange(location: step-1, length: 1))
                                           return existingCrossing(original: old, nodes: nodes, edge: step, otherNodes: otherNodes)
                                       }) { continue }
                                    let branch = branchKey(record.line)
                                    let crossing = Crossing(line: key, edge: edge, branch: branch)
                                    let existing: Bool
                                    if let cached = existingCrossings[crossing] {
                                        existing = cached
                                    } else {
                                        let original = self.curve(nodes: nodes, span: NSRange(location: edge - 1, length: 1))
                                        let buckets = (nodes[edge - 1].layer.index / bucketHeight)...(nodes[edge].layer.index / bucketHeight)
                                        existing = buckets.contains { bucket in
                                            let nearby = branchLines[BranchRows(branch: branch, bucket: bucket)] ?? []
                                            return nearby.contains { other in
                                                other !== line && existingCrossing(original: original, nodes: nodes, edge: edge, otherNodes: self.nodes(for: other))
                                            }
                                        }
                                        existingCrossings[crossing] = existing
                                    }
                                    blocked = !existing
                                }
                            }
                            if blocked {
                                if first + 2 < end {
                                    arrivals[edge] = NSRange(location: departure ? first : first + 1, length: end - first - 1)
                                } else {
                                    arrivals.removeValue(forKey: edge)
                                }
                                changed = true
                                lineChanged = true
                            } else { break }
                        }
                    }
                    plans[key] = arrivals
                    if lineChanged { indexLine(line) }
                }
            }
        } while changed
        for line in lines {
            plannedSpans[ObjectIdentifier(line)] = recordsByLine[ObjectIdentifier(line)]?.map(\.span) ?? []
        }
        alignBends(records: lines.flatMap { recordsByLine[ObjectIdentifier($0)] ?? [] }, layers: layers)
    }
}
