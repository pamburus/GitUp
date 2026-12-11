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

/// Select row-zero branches after visibility filters, then fit other leaves
/// against their visible parents without changing the commit DAG.
@objc(GICompactTipPromotion)
public final class GICompactTipPromotion: NSObject {
    @objc public let rows: [NSNumber: NSNumber]
    @objc public let localLabels: IndexSet
    @objc public let protectedTips: IndexSet

    @objc public init(branches: [GIBranch], nodes: [GINode], limit: Int) {
        let named = branches.filter { branch in
            let tip = branch.tipNode.commit
            return !(tip?.localBranches?.isEmpty ?? true) || !(tip?.remoteBranches?.isEmpty ?? true)
        }
        let ranked = GICompactBranchRanking(branches: named).rankedBranches
        let tips = Set(named.map { $0.tipNode.commit.autoIncrementID })
        var owners: [UInt: Int] = [:]
        var counts = Array(repeating: 0, count: ranked.count)
        var activity = counts
        var exempt = Set<Int>()
        for (index, branch) in ranked.enumerated() {
            var commit = branch.tipNode.commit
            while let current = commit, owners[current.autoIncrementID] == nil {
                owners[current.autoIncrementID] = index
                counts[index] += 1
                activity[index] += current.tags?.count ?? 0
                let parents = current.parents as? [GCHistoryCommit] ?? []
                if parents.isEmpty { exempt.insert(index) }
                commit = parents.first
                // An older named tip owns its own history, even when a newer
                // feature has a longer total first-parent path through it.
                if let commit, tips.contains(commit.autoIncrementID),
                   let children = commit.children as? [GCHistoryCommit],
                   children.filter({ ($0.parents.first as? GCHistoryCommit) === commit }).count > 1 { break }
            }
        }
        let real = nodes.filter { !$0.isDummy }
        for node in real where node.commit.parents.count > 1 {
            let parents = node.commit.parents as? [GCHistoryCommit] ?? []
            if let owner = owners[node.commit.autoIncrementID] { activity[owner] += parents.count - 1 }
            for parent in parents.dropFirst() {
                if let owner = owners[parent.autoIncrementID] { activity[owner] += 1 }
            }
        }
        let mean = max(1, owners.count / max(1, named.count))
        for index in ranked.indices where counts[index] > mean &&
            (activity[index] >= 2 || counts[index] >= max(8, 2 * mean)) {
            exempt.insert(index)
        }
        let permanent = Set(exempt.map { ranked[$0].tipNode.commit.autoIncrementID })
        protectedTips = IndexSet(permanent.map { Int($0) })
        var deferred = Set<UInt>()
        var labels = IndexSet()
        for virtual in [false, true] {
            let candidates = named.map(\.tipNode).compactMap { $0 }.filter {
                $0.isDummy == virtual && !permanent.contains($0.commit.autoIncrementID)
            }.sorted { $0.commit.reverseTimeCompare($1.commit) == .orderedAscending }
            for tip in candidates.dropFirst(limit) {
                labels.insert(Int(tip.commit.autoIncrementID))
                if !virtual { deferred.insert(tip.commit.autoIncrementID) }
            }
        }

        // Parents occur later in drawing order. Working back from them gives
        // each private tail its latest feasible start while keeping forks fixed.
        var latest: [UInt: Int] = [:]
        var starts: [NSNumber: NSNumber] = [:]
        for node in real.reversed() {
            guard let commit = node.commit else { continue }
            let id = commit.autoIncrementID
            var row = Int(node.layer.index)
            if let owner = owners[id], deferred.contains(ranked[owner].tipNode.commit.autoIncrementID),
               commit.children.count <= 1,
               let parents = commit.parents as? [GCHistoryCommit],
               let earliestParent = parents.compactMap({ latest[$0.autoIncrementID] }).min() {
                row = max(row, earliestParent - 1)
            }
            latest[id] = row
            if deferred.contains(id) { starts[NSNumber(value: id)] = NSNumber(value: max(1, row)) }
        }
        rows = starts
        localLabels = labels
        super.init()
    }
}
