import Foundation

/// Selects visible trunks and related remote paths without assigning coordinates.
@objc(GICompactBranchSelection)
public final class GICompactBranchSelection: NSObject {
    @objc public let trunkBranches: [GIBranch]
    @objc public let satelliteBranches: [GIBranch]
    @objc public let satelliteAnchors: [NSNumber: GCHistoryCommit]

    @objc public init(rankedBranches: [GIBranch]) {
        var trunks: Set<ObjectIdentifier> = []
        var trunkCommits: Set<UInt> = []
        var satellites: [GIBranch] = []
        var anchors: [NSNumber: GCHistoryCommit] = [:]

        func tip(of branch: GIBranch) -> GCHistoryCommit? {
            (branch.mainLine?.nodes?.first as? GINode)?.commit
        }

        func addTrunk(_ branch: GIBranch, tip: GCHistoryCommit) {
            trunks.insert(ObjectIdentifier(branch))
            var commit: GCHistoryCommit? = tip
            while let current = commit, trunkCommits.insert(current.autoIncrementID).inserted {
                commit = current.parents?.first as? GCHistoryCommit
            }
        }

        // Local references claim their first-parent histories before remote tips,
        // even when a remote path ranks ahead of its local trunk.
        for branch in rankedBranches {
            // A deferred local tip belongs near its fork. Reserving a trunk
            // column for it widens unrelated connectors above its first row.
            if branch.tipNode.layer.index == 0, let tip = tip(of: branch), !(tip.localBranches?.isEmpty ?? true) {
                addTrunk(branch, tip: tip)
            }
        }

        for branch in rankedBranches where !trunks.contains(ObjectIdentifier(branch)) {
            guard let tip = tip(of: branch) else { continue }
            var ancestor: GCHistoryCommit? = tip
            while let current = ancestor, !trunkCommits.contains(current.autoIncrementID) {
                ancestor = current.parents?.first as? GCHistoryCommit
            }
            if let ancestor {
                satellites.append(branch)
                anchors[NSNumber(value: tip.autoIncrementID)] = ancestor
            } else {
                // Remote-only and unrelated histories each retain a trunk.
                addTrunk(branch, tip: tip)
            }
        }

        // Preserve ranking after selecting local and remote trunks in two passes.
        trunkBranches = rankedBranches.filter { trunks.contains(ObjectIdentifier($0)) }
        satelliteBranches = satellites
        satelliteAnchors = anchors
        super.init()
    }
}
