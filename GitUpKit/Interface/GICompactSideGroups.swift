import Foundation

/// Groups remote first-parent paths and orders them alongside projected tips.
@objc(GICompactSideGroups)
public final class GICompactSideGroups: NSObject {
    @objc public let sideGroups: [[GIBranch]]
    @objc public let relatedSatellites: Set<GIBranch>

    private let owningBranches: [NSNumber: GIBranch]
    private let displayBranches: [GIBranch]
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
