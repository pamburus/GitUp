import Foundation

/// Classifies ancestor markers and reference label rows without placing them.
@objc(GICompactTipClassification)
public final class GICompactTipClassification: NSObject {
    @objc public let projectedTipCount: UInt
    @objc public let projectedTipAnchors: [NSNumber: GCHistoryCommit]
    @objc public let multilineTipCommits: Set<NSNumber>

    /// Only multiline tips on their own trunk reserve a column here.
    /// Projected marker padding is reserved when its side path is placed.
    @objc public func paddedTrunks(in rankedBranches: [GIBranch], trunkBranches: Set<GIBranch>) -> [GIBranch] {
        rankedBranches.filter { branch in
            guard let tip = branch.tipNode?.commit else { return false }
            let key = NSNumber(value: tip.autoIncrementID)
            return multilineTipCommits.contains(key) && projectedTipAnchors[key] == nil && trunkBranches.contains(branch)
        }
    }

    @objc public init(rankedBranches: [GIBranch], owningBranches: [NSNumber: GIBranch]) {
        var projectedCount: UInt = 0
        var anchors: [NSNumber: GCHistoryCommit] = [:]
        var multiline: Set<NSNumber> = []

        for branch in rankedBranches {
            guard let tip = branch.tipNode?.commit else { continue }
            let key = NSNumber(value: tip.autoIncrementID)
            if branch.mainLine?.isVirtual == true, let owner = owningBranches[key], owner !== branch {
                projectedCount += 1
                anchors[key] = tip
            }

            var rows = (branch.localBranches?.count ?? 0) + (branch.tags?.count ?? 0)
            // Match Foundation reference-name equality used by the existing
            // Objective-C label renderer, including non-ASCII branch names.
            var displayedUpstreams: Set<NSString> = []
            for case let local as GCHistoryLocalBranch in branch.localBranches ?? [] {
                if let name = local.upstream?.fullName {
                    displayedUpstreams.insert(name as NSString)
                }
            }
            for case let remote as GCHistoryRemoteBranch in branch.remoteBranches ?? [] {
                if let name = remote.fullName, !displayedUpstreams.contains(name as NSString) {
                    rows += 1
                }
            }
            if rows > 1 {
                multiline.insert(key)
            }
        }

        projectedTipCount = projectedCount
        projectedTipAnchors = anchors
        multilineTipCommits = multiline
        super.init()
    }
}
