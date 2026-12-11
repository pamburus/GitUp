import Foundation

/// Groups remote first-parent paths and orders them alongside projected tips.
@objc(GICompactSideGroups)
public final class GICompactSideGroups: NSObject {
    @objc public let sideGroups: [[GIBranch]]
    @objc public let relatedSatellites: Set<GIBranch>

    private let owningBranches: [NSNumber: GIBranch]
    private let displayBranches: [GIBranch]
    private let trunkBranches: [GIBranch]
    private let projectedTipAnchors: [NSNumber: GCHistoryCommit]
    private let lengths: [NSNumber: NSNumber]

    @objc public init(
        ranking: GICompactBranchRanking,
        selection: GICompactBranchSelection,
        ownership: GICompactBranchOwnership,
        tips: GICompactTipClassification
    ) {
        owningBranches = ownership.owningBranches
        displayBranches = ownership.displayBranches
        trunkBranches = selection.trunkBranches
        projectedTipAnchors = tips.projectedTipAnchors
        lengths = ranking.lengths

        var remoteFamilies: [UInt: Int] = [:]
        var families: [[GIBranch]] = []
        for branch in selection.satelliteBranches {
            var commit = branch.tipNode?.commit
            var path: [UInt] = []
            var family: Int?
            while let current = commit, ownership.owningBranches[NSNumber(value: current.autoIncrementID)] == nil {
                if let existing = remoteFamilies[current.autoIncrementID] {
                    family = existing
                    break
                }
                path.append(current.autoIncrementID)
                commit = current.parents?.first as? GCHistoryCommit
            }
            let index = family ?? families.count
            if family == nil {
                families.append([])
            }
            for key in path {
                remoteFamilies[key] = index
            }
            families[index].append(branch)
        }

        var groups: [[GIBranch]] = []
        var related: Set<GIBranch> = []
        for branch in ranking.rankedBranches {
            if let tip = branch.tipNode?.commit,
               tips.projectedTipAnchors[NSNumber(value: tip.autoIncrementID)] != nil {
                groups.append([branch])
            }
        }
        for family in families {
            if family.count > 1 {
                related.formUnion(family)
            }
            // Projected tips already have their own group, even when their
            // original drawing line also belongs to a remote family.
            let remaining = family.filter { branch in
                guard let tip = branch.tipNode?.commit else { return true }
                return tips.projectedTipAnchors[NSNumber(value: tip.autoIncrementID)] == nil
            }
            if !remaining.isEmpty {
                groups.append(remaining)
            }
        }

        var rankedIndices: [ObjectIdentifier: Int] = [:]
        for (index, branch) in ranking.rankedBranches.enumerated() {
            let key = ObjectIdentifier(branch)
            if rankedIndices[key] == nil {
                rankedIndices[key] = index
            }
        }
        func attachmentLength(_ group: [GIBranch]) -> UInt {
            guard let tip = group.first?.tipNode?.commit else { return 0 }
            let key = NSNumber(value: tip.autoIncrementID)
            guard let anchor = tips.projectedTipAnchors[key] ?? selection.satelliteAnchors[key] else { return 0 }
            return ranking.lengths[NSNumber(value: anchor.autoIncrementID)]?.uintValue ?? 0
        }
        func rank(_ group: [GIBranch]) -> Int {
            guard let first = group.first else { return Int.max }
            return rankedIndices[ObjectIdentifier(first)] ?? Int.max
        }
        sideGroups = groups.sorted { first, second in
            let firstLength = attachmentLength(first)
            let secondLength = attachmentLength(second)
            return firstLength == secondLength ? rank(first) < rank(second) : firstLength > secondLength
        }
        relatedSatellites = related
        super.init()
    }

    /// Orders paths for placement without changing their coordinates or routing.
    @objc public func orderedLines(_ allLines: [GILine], owners: [NSNumber: NSNumber]) -> [GILine] {
        var lines = trunkBranches.compactMap { branch -> GILine? in
            guard let tip = branch.tipNode?.commit,
                  projectedTipAnchors[NSNumber(value: tip.autoIncrementID)] == nil else { return nil }
            return branch.mainLine
        }
        var integrations: [GILine] = []
        var features: [GILine] = []
        var continuations: [GILine] = []
        for line in allLines where !line.isBranchMainLine {
            let nodes = line.nodes as? [GINode] ?? []
            guard let child = nodes.first?.commit,
                  let source = owners[NSNumber(value: child.autoIncrementID)] else {
                continuations.append(line)
                continue
            }
            let ancestorOwner = nodes.last?.commit.flatMap { owners[NSNumber(value: $0.autoIncrementID)] }
            var integration = ancestorOwner.map { $0 != source } ?? false
            for node in nodes where node.primaryLine === line && !node.isDummy {
                let parents = node.commit?.parents as? [GCHistoryCommit] ?? []
                for parent in parents.dropFirst() {
                    if let owner = owners[NSNumber(value: parent.autoIncrementID)], owner != source {
                        integration = true
                    }
                }
            }
            if integration {
                integrations.append(line)
            } else {
                features.append(line)
            }
        }
        // Short closed paths need inner lanes. Placing an enclosing path first
        // leaves it between the trunk and later nested departures/arrivals.
        let orderedFeatures = features.enumerated().sorted { a, b in
            func extent(_ line: GILine) -> UInt {
                guard let first = line.nodes.first as? GINode,
                      let last = line.nodes.last as? GINode else { return 0 }
                return last.layer.index - first.layer.index
            }
            let firstExtent = extent(a.element), secondExtent = extent(b.element)
            return firstExtent == secondExtent ? a.offset < b.offset : firstExtent < secondExtent
        }.map(\.element)
        lines.append(contentsOf: orderedFeatures)
        lines.append(contentsOf: integrations)
        var laterContinuations: [GILine] = []
        for line in continuations {
            let child = (line.nodes.first as? GINode)
            if let primary = child?.primaryLine, integrations.contains(primary) {
                lines.append(line)
            } else {
                laterContinuations.append(line)
            }
        }
        for group in sideGroups {
            for branch in group {
                if let mainLine = branch.mainLine, !lines.contains(mainLine) {
                    lines.append(mainLine)
                }
            }
        }
        lines.append(contentsOf: laterContinuations)
        return lines
    }

    /// Keeps side paths inside a trunk's ordered ancestor markers, including
    /// a direct continuation of its tip when just one marker is displayed.
    @objc public func joinsAncestorFan(_ anchor: GCHistoryCommit) -> Bool {
        let owner = owningBranches[NSNumber(value: anchor.autoIncrementID)]
        var youngest: UInt = 0
        var oldest = UInt.max
        for branch in displayBranches {
            guard let commit = branch.tipNode?.commit,
                  let tip = projectedTipAnchors[NSNumber(value: commit.autoIncrementID)],
                  owningBranches[NSNumber(value: tip.autoIncrementID)] === owner else { continue }
            let length = lengths[NSNumber(value: tip.autoIncrementID)]?.uintValue ?? 0
            oldest = min(oldest, length)
            youngest = max(youngest, length)
        }
        let attachment = lengths[NSNumber(value: anchor.autoIncrementID)]?.uintValue ?? 0
        let trunkTip = owner?.tipNode?.commit.flatMap {
            lengths[NSNumber(value: $0.autoIncrementID)]?.uintValue
        } ?? 0
        return (oldest < youngest && attachment >= oldest && attachment <= youngest)
            || (oldest != UInt.max && attachment == trunkTip)
    }

}

/// Classifies a drawing line before its attachment and lane are selected.
@objc(GICompactLineClassification)
public final class GICompactLineClassification: NSObject {
    @objc public let projectedTipAnchor: GCHistoryCommit?
    @objc public let satelliteAnchor: GCHistoryCommit?
    @objc public let ancestorFan: Bool
    @objc public let projectedLabelPadding: Bool

    @objc public init(line: GILine, projectedTipAnchors: [NSNumber: GCHistoryCommit], satelliteAnchors: [NSNumber: GCHistoryCommit], multilineTipCommits: Set<NSNumber>, relatedSatellites: Set<GIBranch>, grouping: GICompactSideGroups) {
        let tip = (line.nodes.first as? GINode)?.commit
        let key = tip.map { NSNumber(value: $0.autoIncrementID) }
        let projected = line.isBranchMainLine ? key.flatMap { projectedTipAnchors[$0] } : nil
        let satellite = projected ?? (line.isBranchMainLine ? key.flatMap { satelliteAnchors[$0] } : nil)
        projectedTipAnchor = projected
        satelliteAnchor = satellite
        ancestorFan = projected != nil || (satellite.map { anchor in
            !relatedSatellites.contains(line.branch) && grouping.joinsAncestorFan(anchor)
        } ?? false)
        projectedLabelPadding = line.isBranchMainLine && (key.map { multilineTipCommits.contains($0) } ?? false)
        super.init()
    }
}
