import Foundation

/// Chooses the preferred lane and allowed corridor without placing the path.
@objc(GICompactLanePreference)
public final class GICompactLanePreference: NSObject {
    @objc public let preferredLane: CGFloat
    @objc public let lowerBound: CGFloat
    @objc public let upperBound: CGFloat
    @objc public let sourceLane: CGFloat
    @objc public let spinOff: Bool

    private init(preferred: CGFloat, lower: CGFloat, upper: CGFloat, source: CGFloat, spinOff: Bool) {
        preferredLane = preferred
        lowerBound = lower
        upperBound = upper
        sourceLane = source
        self.spinOff = spinOff
        super.init()
    }

    // A temporary source can move along with its destination when trunk
    // spacing doubles. Widen only up to the permanent trunks on either side.
    func detourWithinSurroundingTrunks(origin: CGFloat, count: UInt, spacing: UInt) -> GICompactLanePreference? {
        var lower: CGFloat = 0
        var upper = CGFloat.greatestFiniteMagnitude
        for index in 0..<count {
            let lane = origin + CGFloat(index * spacing)
            if lane < lowerBound { lower = lane + 1 }
            if lane > upperBound {
                upper = lane - 1
                break
            }
        }
        guard lower < lowerBound || upper > upperBound else { return nil }
        return GICompactLanePreference(preferred: preferredLane, lower: lower, upper: upper,
                                       source: sourceLane, spinOff: false)
    }

    @objc public convenience init(initialLane: CGFloat) {
        self.init(preferred: initialLane, lower: 0, upper: .greatestFiniteMagnitude, source: 0, spinOff: false)
    }

    @objc public convenience init(
        satelliteSourceLane: CGFloat,
        trunkLane: CGFloat,
        trunkOrigin: CGFloat,
        ancestorFan: Bool,
        projectedLabelPadding: Bool,
        incomingLane: NSNumber?
    ) {
        var lower: CGFloat = 0
        var upper = CGFloat.greatestFiniteMagnitude
        if ancestorFan {
            // Ordered ancestor prefixes stay on the left of their shared path.
            upper = satelliteSourceLane - 1
            if projectedLabelPadding { lower = 1 }
        } else if abs(trunkLane - trunkOrigin) < 0.000001 {
            upper = trunkLane - 1
        } else {
            lower = trunkLane + 1
        }
        if let incoming = incomingLane {
            // A remote integration uses the corridor between trunks instead.
            let lane = CGFloat(incoming.doubleValue)
            self.init(preferred: floor((trunkLane + lane) / 2),
                      lower: min(trunkLane, lane) + 1, upper: max(trunkLane, lane) - 1,
                      source: trunkLane, spinOff: false)
        } else {
            self.init(preferred: satelliteSourceLane, lower: lower, upper: upper,
                      source: satelliteSourceLane, spinOff: true)
        }
    }

    /// Preparation commits follow the integration path containing them. When
    /// no merge supplies an incoming lane, an owned path can use its far trunk.
    @objc public convenience init(sidePath line: GILine, path: [GINode], owners: [NSNumber: NSNumber]) {
        let nodes = line.nodes as? [GINode] ?? []
        let sourceOwner = nodes.first?.commit.flatMap { owners[NSNumber(value: $0.autoIncrementID)] }
        let source = sourceOwner.map { CGFloat($0.doubleValue) } ?? nodes.first?.x ?? 0
        // A merge connector joins its direct second parent, even when its
        // drawing line continues through that parent's older shared ancestry.
        let destination = nodes.dropFirst().first { !$0.isDummy }
        let parents = nodes.first?.commit?.parents as? [GCHistoryCommit] ?? []
        let directParent = destination?.commit.flatMap { target in
            parents.dropFirst().contains { $0.isEqual(to: target) } ? target : nil
        }
        // A remote tip's pure merge connector can have a positioned source
        // without a trunk owner. Search toward its direct parent first.
        if sourceOwner == nil, nodes.first === line.branch.tipNode, !path.isEmpty, path.allSatisfy(\.isDummy),
           let parent = directParent, let owner = owners[NSNumber(value: parent.autoIncrementID)] {
            let target = CGFloat(owner.doubleValue)
            if abs(target - source) >= 2 {
                self.init(preferred: source + (target > source ? 1 : -1),
                          lower: min(source, target) + 1, upper: max(source, target) - 1,
                          source: source, spinOff: false)
                return
            }
        }
        var incoming = sourceOwner == nil ? nil : directParent.flatMap { owners[NSNumber(value: $0.autoIncrementID)] }
        if let lane = incoming, abs(lane.doubleValue - source) < 0.000001 { incoming = nil }
        // When a side path rejoins its source trunk through a first parent,
        // keep the merge beside that trunk. Its secondary parent already
        // has a separate drawing line.
        if sourceOwner == nil,
           let last = path.last(where: { !$0.isDummy }),
           let parent = last.commit?.parents?.first as? GCHistoryCommit,
           let end = nodes.last, end.commit?.isEqual(to: parent) == true,
           end.x == source, end.primaryLine === nodes.first?.primaryLine {
            self.init(sourceLane: source, owned: false, incomingLane: nil)
            return
        }
        if incoming == nil {
            incoming = GICompactPathAnalysis.incomingLane(in: path, owners: owners, sourceLane: source)
        }
        if incoming == nil, sourceOwner != nil,
           let ancestor = nodes.last?.commit,
           let ancestorOwner = owners[NSNumber(value: ancestor.autoIncrementID)],
           !(abs(ancestorOwner.doubleValue - source) < 0.000001) {
            incoming = ancestorOwner
        }
        self.init(sourceLane: source, owned: sourceOwner != nil, incomingLane: incoming)
    }

    @objc public convenience init(sourceLane: CGFloat, owned: Bool, incomingLane: NSNumber?) {
        if let incoming = incomingLane {
            let lane = CGFloat(incoming.doubleValue)
            self.init(preferred: floor((sourceLane + lane) / 2),
                      lower: min(sourceLane, lane) + 1, upper: max(sourceLane, lane) - 1,
                      source: sourceLane, spinOff: false)
        } else {
            // Unowned continuations stay with their integration; closed topics
            // search symmetrically on both sides of their owning trunk.
            self.init(preferred: owned ? sourceLane : sourceLane + 1,
                      lower: 0, upper: .greatestFiniteMagnitude,
                      source: sourceLane, spinOff: owned)
        }
    }
}
