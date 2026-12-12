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

/// Reserve available rows for merge approaches using the visible DAG. The
/// earliest and latest legal rows bound every move, so a side path cannot
/// extend the history or pass its fork. Only delayed commits need overrides.
@objc(GICompactHistoryRows)
public final class GICompactHistoryRows: NSObject {
    @objc public static func delays(ordered: [GCHistoryCommit], tips: [GCHistoryCommit],
                                    starts: [NSNumber: NSNumber]) -> [NSNumber: NSNumber] {
        var earliest: [UInt: Int] = [:]
        var trunk = Set<UInt>()
        for tip in tips {
            var commit: GCHistoryCommit? = tip
            while let current = commit, trunk.insert(current.autoIncrementID).inserted {
                commit = current.parents.first as? GCHistoryCommit
            }
        }
        for commit in ordered {
            let id = commit.autoIncrementID
            let row = max(earliest[id] ?? 0, starts[NSNumber(value: id)]?.intValue ?? 0)
            earliest[id] = row
            for case let parent as GCHistoryCommit in commit.parents {
                earliest[parent.autoIncrementID] = max(earliest[parent.autoIncrementID] ?? 0, row + 1)
            }
        }
        var latest = earliest
        for commit in ordered.reversed() where !trunk.contains(commit.autoIncrementID) {
            let parents = commit.parents as? [GCHistoryCommit] ?? []
            if let bound = parents.compactMap({ latest[$0.autoIncrementID] }).min() {
                latest[commit.autoIncrementID] = bound - 1
            }
        }
        var rows = earliest
        var delays: [NSNumber: NSNumber] = [:]
        for commit in ordered {
            let id = commit.autoIncrementID
            let row = rows[id] ?? 0
            if row > earliest[id, default: 0] { delays[NSNumber(value: id)] = NSNumber(value: row) }
            for (index, parent) in (commit.parents as? [GCHistoryCommit] ?? []).enumerated() {
                let key = parent.autoIncrementID
                // Put an unowned merge side path within its available interval.
                // Leave the named first-parent histories in their original rows.
                let bound = latest[key, default: row + 1]
                let slack = max(0, bound - row - 1)
                let delay = index > 0 && !trunk.contains(key) ? slack / 2 : 0
                rows[key] = max(rows[key, default: 0], min(bound, row + 1 + delay))
            }
        }
        return delays
    }
}

/// Select row-zero branches after visibility filters, then fit other leaves
/// against their visible parents without changing the commit DAG.
@objc(GICompactTipPromotion)
public final class GICompactTipPromotion: NSObject {
    @objc public let rows: [NSNumber: NSNumber]
    @objc public let localLabels: IndexSet
    @objc public let protectedTips: IndexSet
    @objc public let eligibleTips: IndexSet
    @objc public let virtualTips: IndexSet

    @objc public init(tips candidates: [GCHistoryCommit], ordered: [GCHistoryCommit], limit: Int) {
        let named = candidates.filter { !($0.localBranches?.isEmpty ?? true) || !($0.remoteBranches?.isEmpty ?? true) }
        let visible = Set(ordered.map(\.autoIncrementID))
        eligibleTips = IndexSet(named.map { Int($0.autoIncrementID) })
        let virtual = IndexSet(named.compactMap { tip -> Int? in
            let children = tip.children as? [GCHistoryCommit] ?? []
            return children.contains { visible.contains($0.autoIncrementID) } ? Int(tip.autoIncrementID) : nil
        })
        virtualTips = virtual
        var lengths: [UInt: Int] = [:]
        for commit in ordered.reversed() {
            let parent = commit.parents.first as? GCHistoryCommit
            lengths[commit.autoIncrementID] = 1 + (parent.flatMap { lengths[$0.autoIncrementID] } ?? 0)
        }
        func identity(_ commit: GCHistoryCommit) -> String {
            let refs = (commit.localBranches ?? []) + (commit.remoteBranches ?? [])
            return refs.compactMap { ($0 as? GCReference)?.fullName }.min() ?? commit.sha1
        }
        let ranked = named.sorted {
            let a = lengths[$0.autoIncrementID] ?? 0, b = lengths[$1.autoIncrementID] ?? 0
            return a == b ? identity($0) < identity($1) : a > b
        }
        let tips = Set(named.map(\.autoIncrementID))
        var owners: [UInt: Int] = [:]
        var counts = Array(repeating: 0, count: ranked.count)
        var activity = counts
        var exempt = Set<Int>()
        for (index, tip) in ranked.enumerated() {
            var commit: GCHistoryCommit? = tip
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
        for commit in ordered where commit.parents.count > 1 {
            let parents = commit.parents as? [GCHistoryCommit] ?? []
            if let owner = owners[commit.autoIncrementID] { activity[owner] += parents.count - 1 }
            for parent in parents.dropFirst() {
                if let owner = owners[parent.autoIncrementID] { activity[owner] += 1 }
            }
        }
        let mean = max(1, owners.count / max(1, named.count))
        for index in ranked.indices where counts[index] > mean &&
            (activity[index] >= 2 || counts[index] >= max(8, 2 * mean)) {
            exempt.insert(index)
        }
        let permanent = Set(exempt.map { ranked[$0].autoIncrementID })
        protectedTips = IndexSet(permanent.map { Int($0) })
        var deferred = Set<UInt>()
        var labels = IndexSet()
        for isVirtual in [false, true] {
            let eligible = named.filter { commit in
                return virtual.contains(Int(commit.autoIncrementID)) == isVirtual && !permanent.contains(commit.autoIncrementID)
            }.sorted { $0.reverseTimeCompare($1) == .orderedAscending }
            for tip in eligible.dropFirst(limit) {
                labels.insert(Int(tip.autoIncrementID))
                if !isVirtual { deferred.insert(tip.autoIncrementID) }
            }
        }

        // Parents occur later in drawing order. Working back from them gives
        // each private tail its latest feasible start while keeping forks fixed.
        var latest: [UInt: Int] = [:]
        var starts: [NSNumber: NSNumber] = [:]
        var earliest: [UInt: Int] = [:]
        for commit in ordered {
            let row = earliest[commit.autoIncrementID] ?? 0
            for case let parent as GCHistoryCommit in commit.parents {
                earliest[parent.autoIncrementID] = max(earliest[parent.autoIncrementID] ?? 0, row + 1)
            }
        }
        for commit in ordered.reversed() {
            let id = commit.autoIncrementID
            var row = earliest[id] ?? 0
            if let owner = owners[id], deferred.contains(ranked[owner].autoIncrementID),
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
