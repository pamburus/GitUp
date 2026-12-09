import Foundation

/// First-parent lengths and deterministic branch order for compact graph layout.
@objc(GICompactBranchRanking)
public final class GICompactBranchRanking: NSObject {
    @objc public let rankedBranches: [GIBranch]
    @objc public let lengths: [NSNumber: NSNumber]

    @objc public init(branches: [GIBranch]) {
        var commitLengths: [UInt: UInt] = [:]
        for branch in branches {
            var commit = (branch.mainLine?.nodes?.first as? GINode)?.commit
            var path: [GCHistoryCommit] = []
            while let current = commit, commitLengths[current.autoIncrementID] == nil {
                path.append(current)
                commit = current.parents?.first as? GCHistoryCommit
            }
            var length = commit.flatMap { commitLengths[$0.autoIncrementID] } ?? 0
            for ancestor in path.reversed() {
                length += 1
                commitLengths[ancestor.autoIncrementID] = length
            }
        }

        func identity(_ branch: GIBranch) -> NSString {
            guard let tip = (branch.mainLine?.nodes?.first as? GINode)?.commit else {
                return ""
            }
            let references = (tip.localBranches ?? []) + (tip.remoteBranches ?? [])
            let names = references.compactMap { ($0 as? GCReference)?.fullName as NSString? }
            return names.sorted { $0.compare($1 as String) == .orderedAscending }.first ?? (tip.sha1 as NSString? ?? "")
        }

        rankedBranches = branches.sorted { first, second in
            let firstTip = (first.mainLine?.nodes?.first as? GINode)?.commit
            let secondTip = (second.mainLine?.nodes?.first as? GINode)?.commit
            let firstLength = firstTip.flatMap { commitLengths[$0.autoIncrementID] } ?? 0
            let secondLength = secondTip.flatMap { commitLengths[$0.autoIncrementID] } ?? 0
            if firstLength != secondLength {
                return firstLength > secondLength
            }
            return identity(first).compare(identity(second) as String) == .orderedAscending
        }
        lengths = Dictionary(uniqueKeysWithValues: commitLengths.map {
            (NSNumber(value: $0.key), NSNumber(value: $0.value))
        })
        super.init()
    }
}
