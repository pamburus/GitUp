import Foundation

/// Narrow bridge to coordinate mutation and private layer sorting.
@objc public protocol GICompactLayoutMutation: NSObjectProtocol {
    @objc(placeCompactNode:column:) func place(node: GINode, column: CGFloat)
    @objc(placeCompactLine:column:) func place(line: GILine, column: CGFloat)
    @objc(placeCompactLayer:row:) func place(layer: GILayer, row: CGFloat)
    @objc(sortCompactLayer:) func sortNodes(in layer: GILayer)
}

@objc(GICompactLayoutResult)
public final class GICompactLayoutResult: NSObject {
    @objc public let size: CGSize
    @objc public let owningBranches: [NSNumber: GIBranch]
    @objc public let orderedBranches: [GIBranch]

    fileprivate init(size: CGSize, owningBranches: [NSNumber: GIBranch], orderedBranches: [GIBranch]) {
        self.size = size
        self.owningBranches = owningBranches
        self.orderedBranches = orderedBranches
        super.init()
    }
}

/// Coordinates compact placement, including retries for crowded trunk corridors.
@objc(GICompactLayout)
public final class GICompactLayout: NSObject {
    // Corridor retries change lane coordinates but share the same history.
    private struct BranchPlan {
        let ranking: GICompactBranchRanking
        let selection: GICompactBranchSelection
        let ownership: GICompactBranchOwnership
        let tips: GICompactTipClassification
        let grouping: GICompactSideGroups

        init(branches: [GIBranch], groupActiveBranches: Bool = false) {
            ranking = GICompactBranchRanking(branches: branches)
            selection = GICompactBranchSelection(rankedBranches: ranking.rankedBranches)
            ownership = GICompactBranchOwnership(trunkBranches: selection.trunkBranches, lengths: ranking.lengths, groupActiveBranches: groupActiveBranches)
            tips = GICompactTipClassification(rankedBranches: ranking.rankedBranches, owningBranches: ownership.owningBranches)
            grouping = GICompactSideGroups(ranking: ranking, selection: selection, ownership: ownership, tips: tips)
        }
    }

    /// Release each pass's temporary tables before retrying, matching the
    /// original autorelease-pool boundary and geometric spacing growth.
    @objc public static func compute(
        nodes: [GINode], layers: [GILayer], lines: [GILine], branches: [GIBranch],
        mutation: any GICompactLayoutMutation
    ) -> GICompactLayoutResult {
        let columns = placeColumns(nodes: nodes, layers: layers, lines: lines, branches: branches, mutation: mutation)
        return finish(columns, lines: lines, layers: layers, mutation: mutation)
    }

    @objc public static func placeColumns(
        nodes: [GINode], layers: [GILayer], lines: [GILine], branches: [GIBranch],
        mutation: any GICompactLayoutMutation
    ) -> GICompactLayoutResult {
        placeColumns(nodes: nodes, layers: layers, lines: lines, branches: branches, groupActiveBranches: false, mutation: mutation)
    }

    @objc public static func placeColumns(
        nodes: [GINode], layers: [GILayer], lines: [GILine], branches: [GIBranch],
        groupActiveBranches: Bool, mutation: any GICompactLayoutMutation
    ) -> GICompactLayoutResult {
        let plan = BranchPlan(branches: branches, groupActiveBranches: groupActiveBranches)
        var fullCorridors: [ObjectIdentifier: CGFloat] = [:]
        var spacing: UInt = 4
        while true {
            let result = autoreleasepool {
                placeColumns(nodes: nodes, layers: layers, lines: lines, branches: branches, plan: plan, spacing: spacing, fullCorridors: &fullCorridors, mutation: mutation)
            }
            if let result { return result }
            spacing &*= 2
        }
    }

    /// One pass returns nil when its bounded lane search needs more room.
    @objc public static func compute(
        nodes: [GINode], layers: [GILayer], lines: [GILine], branches: [GIBranch],
        spacing: UInt, mutation: any GICompactLayoutMutation
    ) -> GICompactLayoutResult? {
        var fullCorridors: [ObjectIdentifier: CGFloat] = [:]
        guard let columns = placeColumns(nodes: nodes, layers: layers, lines: lines, branches: branches,
                                         plan: BranchPlan(branches: branches), spacing: spacing, fullCorridors: &fullCorridors, mutation: mutation) else { return nil }
        return finish(columns, lines: lines, layers: layers, mutation: mutation)
    }

    private static func finish(_ columns: GICompactLayoutResult, lines: [GILine], layers: [GILayer],
                               mutation: any GICompactLayoutMutation) -> GICompactLayoutResult {
        let height = applyBendSpacing(lines: lines, layers: layers, mutation: mutation)
        return GICompactLayoutResult(size: CGSize(width: columns.size.width, height: height),
                                     owningBranches: columns.owningBranches, orderedBranches: columns.orderedBranches)
    }

    private static func placeColumns(
        nodes: [GINode], layers: [GILayer], lines: [GILine], branches: [GIBranch],
        plan: BranchPlan, spacing: UInt, fullCorridors: inout [ObjectIdentifier: CGFloat], mutation: any GICompactLayoutMutation
    ) -> GICompactLayoutResult? {
        guard !layers.isEmpty else {
            return GICompactLayoutResult(size: .zero, owningBranches: [:], orderedBranches: branches)
        }
        let ranking = plan.ranking
        let selection = plan.selection
        let ownership = plan.ownership
        let tips = plan.tips
        let trunks = GICompactTrunkPlacement(displayBranches: ownership.displayBranches, owningBranches: ownership.owningBranches,
                                            satelliteCount: UInt(selection.satelliteBranches.count),
                                            projectedTipCount: tips.projectedTipCount, spacing: spacing)
        let owners = trunks.owners
        let reservations = GICompactLaneReservations()
        var realNodes: [NSNumber: GINode] = [:]
        for branch in ownership.displayBranches {
            if let line = branch.mainLine {
                mutation.place(line: line, column: CGFloat(trunks.lanes[branch]?.doubleValue ?? 0))
            }
        }
        for node in nodes where !node.isDummy {
            guard let commit = node.commit else { continue }
            let key = NSNumber(value: commit.autoIncrementID)
            realNodes[key] = node
            if let lane = owners[key] {
                mutation.place(node: node, column: CGFloat(lane.doubleValue))
                reservations.reserve(lane: node.x, row: node.layer.index)
            }
        }
        var titlePadding: Set<NSNumber> = []
        for branch in tips.paddedTrunks(in: ranking.rankedBranches, trunkBranches: Set(selection.trunkBranches)) {
            guard let line = branch.mainLine, let tip = branch.tipNode else { continue }
            reservations.reserve(lane: line.x - 1, row: tip.layer.index)
            titlePadding.insert(NSNumber(value: Double(line.x - 1)))
        }

        let grouping = plan.grouping
        var positioned: Set<GILine> = []
        func applyWaits(_ waits: [NSNumber: NSNumber], to line: GILine) {
            let path = line.nodes as? [GINode] ?? []
            for (index, lane) in waits {
                let node = path[index.intValue]
                mutation.place(node: node, column: CGFloat(lane.doubleValue))
                reservations.reserve(lane: node.x, row: node.layer.index)
            }
        }
        var mergeTips: [GILine] = []
        for line in grouping.orderedLines(lines, owners: owners) {
            let lineNodes = line.nodes as? [GINode] ?? []
            guard let tip = lineNodes.first else { continue }
            let classification = GICompactLineClassification(
                line: line, projectedTipAnchors: tips.projectedTipAnchors,
                satelliteAnchors: selection.satelliteAnchors, multilineTipCommits: tips.multilineTipCommits,
                relatedSatellites: grouping.relatedSatellites, grouping: grouping)
            let anchor = classification.satelliteAnchor
            if line.isBranchMainLine && anchor == nil {
                applyWaits(GICompactPathAnalysis.trunkWaitLanes(in: line, initialLane: line.x), to: line)
                positioned.insert(line)
                continue
            }
            var attachment = anchor.flatMap { realNodes[NSNumber(value: $0.autoIncrementID)] }
            if anchor != nil {
                attachment = GICompactPathAnalysis.sharedAttachment(in: line, owners: owners, positionedLines: positioned, fallback: attachment)
            }
            let placement = GICompactPathPlacement(line: line, owners: owners, satellite: anchor != nil, attachment: attachment)
            let path = placement.path
            applyWaits(placement.sharedWaitLanes, to: line)
            if path.isEmpty { continue }
            let siblingRoom = anchor == nil ? nil : GICompactPathAnalysis.siblingRoom(in: path, tipNode: tip, satelliteAnchors: selection.satelliteAnchors)
            let preference: GICompactLanePreference
            if let anchor {
                let trunkLane = CGFloat(owners[NSNumber(value: anchor.autoIncrementID)]?.doubleValue ?? 0)
                let incoming = GICompactPathAnalysis.incomingLane(in: path, owners: owners, sourceLane: trunkLane)
                preference = GICompactLanePreference(
                    satelliteSourceLane: attachment?.x ?? 0, trunkLane: trunkLane, trunkOrigin: trunks.origin,
                    ancestorFan: classification.ancestorFan, projectedLabelPadding: classification.projectedLabelPadding,
                    incomingLane: incoming)
            } else if !line.isBranchMainLine {
                preference = GICompactLanePreference(sidePath: line, path: path, owners: owners)
            } else {
                preference = GICompactLanePreference(initialLane: line.x)
            }
            let last = anchor == nil ? lineNodes.last : attachment
            let range = GICompactPathAnalysis.reservationRange(
                in: path, spinOff: preference.spinOff, firstRow: tip.layer.index,
                lastRow: last?.layer.index ?? 0, satellite: anchor != nil)
            func findLane(_ preference: GICompactLanePreference) -> NSNumber? {
                let search = GICompactLaneSearch(preference: preference, ancestorFan: classification.ancestorFan,
                                                 trunkOrigin: trunks.origin, trunkCount: trunks.count, spacing: spacing)
                return search.findLane(
                    in: range, occupied: reservations.occupied, crossings: reservations.crossings,
                    projectedTip: classification.projectedTipAnchor != nil,
                    projectedLabelPadding: classification.projectedLabelPadding, titleRow: tip.layer.index,
                    siblingRoom: siblingRoom, excludeTrunks: !line.isBranchMainLine || anchor != nil)
            }
            var selected = findLane(preference)
            // A distant free lane inside a crowded corridor can cut across all
            // the intervening paths. Keep the ordinary temporary placement and
            // score gaps once the other lines have their final positions below.
            if anchor == nil, tip === line.branch.tipNode, owners[NSNumber(value: tip.commit.autoIncrementID)] == nil,
               preference.upperBound < .greatestFiniteMagnitude,
               selected?.doubleValue != Double(preference.preferredLane) {
                selected = findLane(GICompactLanePreference(sourceLane: preference.sourceLane, owned: false, incomingLane: nil))
            }
            // A bounded integration should first benefit from normal trunk widening.
            // If the same line fails again without gaining room, its temporary
            // endpoint moved with the trunk. Search the rest of that trunk corridor.
            if selected == nil && anchor == nil && !preference.spinOff && preference.upperBound < .greatestFiniteMagnitude {
                let width = preference.upperBound - preference.lowerBound
                let previous = fullCorridors.updateValue(width, forKey: ObjectIdentifier(line))
                if let previous, width <= previous,
                   let wider = preference.detourWithinSurroundingTrunks(origin: trunks.origin, count: trunks.count, spacing: spacing) {
                    selected = findLane(wider)
                }
            }
            guard let selected else { return nil }
            let lane = CGFloat(selected.doubleValue)
            mutation.place(line: line, column: lane)
            positioned.insert(line)
            let occupiedRows = reservations.rows(for: lane)
            let reserveRange = !line.isBranchMainLine || anchor != nil
            if reserveRange { occupiedRows.add(in: range) }
            for node in path {
                mutation.place(node: node, column: lane)
                let row = Int(node.layer.index)
                // Spin-offs can own endpoint nodes outside their reserved corridor.
                if !reserveRange || !NSLocationInRange(row, range) { occupiedRows.add(row) }
            }
            if classification.projectedLabelPadding {
                reservations.reserve(lane: lane - 1, row: tip.layer.index)
                titlePadding.insert(NSNumber(value: Double(lane - 1)))
            }
            for (child, parent) in zip(lineNodes, lineNodes.dropFirst()) {
                reservations.reserveCrossing(fromLane: child.x, fromRow: child.layer.index, toLane: parent.x, toRow: parent.layer.index)
            }
            if anchor != nil, path.count == 1, path[0] === tip, tip.commit.parents.count == 2 {
                mergeTips.append(line)
            }
        }
        relocateMergeTips(mergeTips, lines: lines, reservations: reservations, mutation: mutation) { lane in
            lane >= trunks.origin && lane < trunks.origin + CGFloat(trunks.count * spacing)
                && abs((lane - trunks.origin).remainder(dividingBy: CGFloat(spacing))) < 0.000001
        }

        // Insertion preserves every existing column's order.
        func insertColumn(_ lane: CGFloat) {
            for node in nodes where node.x >= lane {
                mutation.place(node: node, column: node.x + 1)
            }
            for line in lines where line.x >= lane {
                mutation.place(line: line, column: line.x + 1)
            }
            titlePadding = Set(titlePadding.map { $0.doubleValue >= lane ? NSNumber(value: $0.doubleValue + 1) : $0 })
        }
        let obstacles = GICompactConnectorObstacles()
        for line in lines { obstacles.append(line: line) }
        let localLanes = ownership.displayBranches.compactMap { branch -> NSNumber? in
            guard !(branch.tipNode?.commit?.localBranches?.isEmpty ?? true), let line = branch.mainLine else { return nil }
            return NSNumber(value: Double(line.x))
        }
        let corridor = GICompactTrunkCorridor(lanes: localLanes)
        for line in lines {
            let path = line.nodes as? [GINode] ?? []
            guard let end = GICompactPathAnalysis.mergeConnectorEnd(in: line, owners: owners),
                  let source = path.first else { continue }
            let index = end.intValue
            let destination = path[index]
            let lane = GICompactPathAnalysis.connectorInsertionLane(
                from: CGPoint(x: source.x, y: source.layer.y),
                to: CGPoint(x: destination.x, y: destination.layer.y)) { route in
                    obstacles.crossings(route: route, excluding: line)
                }
            if corridor.blocksInsertion(at: lane) {
                guard source === line.branch.tipNode else { continue }
                let start = CGPoint(x: source.x, y: source.layer.y)
                let end = CGPoint(x: destination.x, y: destination.layer.y)
                let current = GICompactConnectorRoute(source: start, destination: end, lane: path[1].x)
                let candidate = GICompactConnectorRoute(source: start, destination: end, lane: lane - 0.5)
                let before = obstacles.crossings(route: current, excluding: line)
                let after = obstacles.crossings(route: candidate, excluding: line)
                // With equal crossing scores the interior gap removes the
                // reversal without adding a predicted intersection.
                guard after <= before else { continue }
            }
            insertColumn(lane)
            corridor.insertColumn(at: lane)
            obstacles.insertColumn(at: lane)
            for node in path[1..<index] { mutation.place(node: node, column: lane) }
            mutation.place(line: line, column: lane)
            obstacles.reroute(owner: line, fromRow: source.layer.y, toRow: destination.layer.y, lane: lane)
        }
        for branch in ranking.rankedBranches {
            guard let insertion = GICompactPathAnalysis.remotePrefixInsertion(for: branch, owners: owners),
                  let line = branch.mainLine else { continue }
            let lane = CGFloat(insertion.doubleValue)
            insertColumn(lane)
            for case let node as GINode in line.nodes.dropLast() { mutation.place(node: node, column: lane) }
            mutation.place(line: line, column: lane)
        }

        let mapping = GICompactColumnMapping(nodes: nodes, paddingColumns: titlePadding).columns
        for node in nodes {
            mutation.place(node: node, column: CGFloat(mapping[NSNumber(value: Double(node.x))]?.doubleValue ?? 0))
        }
        for line in lines {
            if let column = mapping[NSNumber(value: Double(line.x))] {
                mutation.place(line: line, column: CGFloat(column.doubleValue))
            }
        }
        var maxX: CGFloat = 0
        for layer in layers {
            mutation.place(layer: layer, row: CGFloat(layer.index))
            mutation.sortNodes(in: layer)
            for case let node as GINode in layer.nodes { maxX = max(maxX, node.x) }
        }
        let ordered = branches.sorted {
            NSNumber(value: Double($0.tipNode?.x ?? 0)).compare(NSNumber(value: Double($1.tipNode?.x ?? 0))) == .orderedAscending
        }
        return GICompactLayoutResult(size: CGSize(width: maxX, height: layers.last?.y ?? 0),
                                     owningBranches: ownership.owningBranches, orderedBranches: ordered)
    }

    /// A remote merge tip without other own commits reaches its first parent
    /// in one edge from any lane. Placing it beside the branch it merged keeps
    /// the second-parent connector short and lets the tip's own lane disappear.
    /// The tip moves only to a free lane strictly nearer that branch, between
    /// both parents, so neither edge can reverse direction.
    static func relocateMergeTips(_ tips: [GILine], lines: [GILine], reservations: GICompactLaneReservations,
                                  mutation: any GICompactLayoutMutation, isTrunkLane: (CGFloat) -> Bool) {
        guard !tips.isEmpty else { return }
        var connectors: [ObjectIdentifier: [GILine]] = [:]
        for line in lines {
            if let source = line.nodes.first as? GINode {
                connectors[ObjectIdentifier(source), default: []].append(line)
            }
        }
        for line in tips {
            guard let path = line.nodes as? [GINode], path.count > 1, !path[1].isDummy else { continue }
            let tip = path[0], first = path[1]
            let parents = tip.commit.parents as? [GCHistoryCommit] ?? []
            guard let connector = connectors[ObjectIdentifier(tip)]?.first(where: { $0 !== line }),
                  let route = connector.nodes as? [GINode],
                  let target = route.dropFirst().first(where: { !$0.isDummy }),
                  parents.count == 2, parents[1].isEqual(to: target.commit),
                  first.x != target.x else { continue }
            let waits = route.dropFirst().prefix { $0.isDummy }
            let rows = NSRange(location: Int(tip.layer.index), length: waits.count + 1)
            let step: CGFloat = first.x > target.x ? 1 : -1
            var lane = target.x + step
            while abs(lane - target.x) < abs(tip.x - target.x), (lane - first.x) * step < 0 {
                // The connector's own waits do not block their lane.
                let occupied = (reservations.occupied[NSNumber(value: Double(lane))] as? NSIndexSet)?.mutableCopy() as? NSMutableIndexSet
                for node in waits where node.x == lane { occupied?.remove(Int(node.layer.index)) }
                if isTrunkLane(lane) || occupied?.intersects(in: rows) == true {
                    lane += step
                    continue
                }
                mutation.place(node: tip, column: lane)
                mutation.place(line: line, column: lane)
                for node in waits { mutation.place(node: node, column: lane) }
                mutation.place(line: connector, column: lane)
                reservations.rows(for: lane).add(in: rows)
                break
            }
        }
    }

    @objc public static func applyBendSpacing(lines: [GILine], layers: [GILayer],
                                              mutation: any GICompactLayoutMutation) -> CGFloat {
        _ = finalCurvePlanner(lines: lines, layers: layers, mutation: mutation)
        return layers.last?.y ?? 0
    }

    @objc public static func finalCurvePlanner(lines: [GILine], layers: [GILayer],
                                               mutation: any GICompactLayoutMutation) -> GICompactCurvePlanner {
        let planner = GICompactCurvePlanner(lines: lines, layers: layers)
        var lowerX: CGFloat = 0
        var upperX: CGFloat = 0
        for layer in layers {
            // Column placement sorts the nodes in each layer.
            if let first = layer.nodes.first as? GINode { lowerX = min(lowerX, first.x) }
            if let last = layer.nodes.last as? GINode { upperX = max(upperX, last.x) }
        }
        // Merge prefixes can span up to 2√2 times their width. Include the
        // neighboring routes that could enter the affected interval.
        let reach = Int(ceil(2 * sqrt(2) * (upperX - lowerX))) + 1
        var candidates = lines
        var localEnds: Set<Int>?
        while true {
            let changes: Set<Int> = autoreleasepool {
                let rows = GICompactBendSpacing.rows(lines: candidates, layers: layers, planner: planner, allowedEnds: localEnds)
                var changedGaps: Set<Int> = []
                var previousShift: CGFloat = 0
                for (index, layer) in layers.enumerated() {
                    let shift = rows[index] - layer.y
                    if shift - previousShift > 0.001 { changedGaps.insert(index) }
                    if shift > 0.001 { mutation.place(layer: layer, row: rows[index]) }
                    previousShift = shift
                }
                return changedGaps
            }
            if changes.isEmpty && localEnds == nil {
                return planner
            }

            candidates = lines
            localEnds = nil
            var window = IndexSet()
            for end in changes {
                window.insert(integersIn: max(0, end - reach)...min(layers.count - 1, end + reach))
                if window.count >= layers.count / 2 { break }
            }
            if !window.isEmpty && window.count < layers.count / 2 {
                var nearby: Set<ObjectIdentifier> = []
                for row in window {
                    for case let line as GILine in layers[row].lines { nearby.insert(ObjectIdentifier(line)) }
                }
                if nearby.count < lines.count {
                    candidates = lines.filter { nearby.contains(ObjectIdentifier($0)) }
                    localEnds = changes
                }
            }
            // A local pass can settle existing gaps. Only a full pass may
            // establish convergence and supply the graph's rendering plan.
            autoreleasepool { planner.replan(lines: candidates, layers: layers) }
        }
    }
}
