import Foundation

/// Assigns first-parent ownership separately from sibling branch display order.
@objc(GICompactBranchOwnership)
public final class GICompactBranchOwnership: NSObject {
    @objc public let owningBranches: [NSNumber: GIBranch]
    @objc public let displayBranches: [GIBranch]

    @objc public convenience init(trunkBranches: [GIBranch], lengths: [NSNumber: NSNumber]) {
        self.init(trunkBranches: trunkBranches, lengths: lengths, groupActiveBranches: false)
    }

    public init(trunkBranches: [GIBranch], lengths: [NSNumber: NSNumber], groupActiveBranches: Bool) {
        var owners: [UInt: GIBranch] = [:]
        for branch in trunkBranches {
            var commit = branch.tipNode?.commit
            while let current = commit, owners[current.autoIncrementID] == nil {
                owners[current.autoIncrementID] = branch
                commit = current.parents?.first as? GCHistoryCommit
            }
        }

        // Reorder only paths with one parent throughout their exclusive history.
        // Merge paths and commits already claimed by another trunk stay put.
        var siblingsByOwner: [ObjectIdentifier: [Int]] = [:]
        var topicOwners: [ObjectIdentifier: ObjectIdentifier] = [:]
        var forkLengths: [Int: UInt] = [:]
        for (index, branch) in trunkBranches.enumerated() {
            var commit = branch.tipNode?.commit
            var pureTopic = commit.map { owners[$0.autoIncrementID] === branch } ?? false
            while let current = commit, owners[current.autoIncrementID] === branch {
                guard current.parents?.count == 1 else {
                    pureTopic = false
                    break
                }
                commit = current.parents?.first as? GCHistoryCommit
            }
            if pureTopic, let fork = commit, let owner = owners[fork.autoIncrementID] {
                topicOwners[ObjectIdentifier(branch)] = ObjectIdentifier(owner)
                siblingsByOwner[ObjectIdentifier(owner), default: []].append(index)
                forkLengths[index] = lengths[NSNumber(value: fork.autoIncrementID)]?.uintValue ?? 0
            }
        }

        var displayed = trunkBranches
        for siblings in siblingsByOwner.values {
            let ordered = siblings.sorted { first, second in
                let firstLength = forkLengths[first] ?? 0
                let secondLength = forkLengths[second] ?? 0
                return firstLength == secondLength ? first < second : firstLength > secondLength
            }
            for (slot, source) in zip(siblings, ordered) {
                displayed[slot] = trunkBranches[source]
            }
        }
        // A topic can move next to its fork within a run of linear topics.
        // Keep each merge trunk in its ranked slot and preserve sibling order.
        var regions: [ObjectIdentifier: Int] = [:]
        var region = 0
        for branch in displayed {
            if topicOwners[ObjectIdentifier(branch)] == nil { region += 1 }
            regions[ObjectIdentifier(branch)] = region
        }
        topicOwners = topicOwners.filter { regions[$0.key] == regions[$0.value] }
        var children: [ObjectIdentifier: [GIBranch]] = [:]
        for branch in displayed {
            if let owner = topicOwners[ObjectIdentifier(branch)] {
                children[owner, default: []].append(branch)
            }
        }
        var pending = Array(displayed.filter { topicOwners[ObjectIdentifier($0)] == nil }.reversed())
        displayed.removeAll(keepingCapacity: true)
        while let branch = pending.popLast() {
            displayed.append(branch)
            if let topics = children[ObjectIdentifier(branch)] {
                pending.append(contentsOf: topics.reversed())
            }
        }
        owningBranches = Dictionary(uniqueKeysWithValues: owners.map {
            (NSNumber(value: $0.key), $0.value)
        })
        displayBranches = groupActiveBranches ? Self.groupFrequentlyMergedBranches(displayed, owners: owners, topicOwners: topicOwners) : displayed
        super.init()
    }

    /// A merge links the branch carrying the merge commit to the branch
    /// carrying its incoming parent. Count both directions together.
    private static func groupFrequentlyMergedBranches(_ branches: [GIBranch],
                                                      owners: [UInt: GIBranch],
                                                      topicOwners: [ObjectIdentifier: ObjectIdentifier]) -> [GIBranch] {
        let indices = Dictionary(uniqueKeysWithValues: branches.enumerated().map { (ObjectIdentifier($0.element), $0.offset) })
        var links = Array(repeating: [Int: Int](), count: branches.count)
        var merges = Array(repeating: 0, count: branches.count)
        var lengths = Array(repeating: 0, count: branches.count)
        var forks: [Int: Int] = [:]
        for (index, branch) in branches.enumerated() {
            var commit = branch.tipNode?.commit
            while let current = commit, owners[current.autoIncrementID] === branch {
                lengths[index] += 1
                let parents = current.parents as? [GCHistoryCommit] ?? []
                merges[index] += max(0, parents.count - 1)
                for parent in parents.dropFirst() {
                    if let owner = owners[parent.autoIncrementID], let other = indices[ObjectIdentifier(owner)], other != index {
                        merges[other] += 1
                        links[index][other, default: 0] += 1
                        links[other][index, default: 0] += 1
                    }
                }
                commit = parents.first
            }
            if let commit, let owner = owners[commit.autoIncrementID] {
                forks[index] = indices[ObjectIdentifier(owner)]
            }
        }

        // Require more than one exclusive commit and an above-average
        // exclusive history before moving a branch ahead of short topics.
        let meanLength = lengths.reduce(0, +) / max(1, branches.count)
        let trunks = branches.indices.filter { lengths[$0] > max(1, meanLength) && merges[$0] >= 2 }
        guard trunks.count > 1 else { return branches }
        let scores = lengths.indices.map { lengths[$0] + 2 * merges[$0] }
        let ranked = trunks.sorted { a, b in
            scores[a] == scores[b] ? a < b : scores[a] > scores[b]
        }
        var remaining = Set(trunks)
        var result: [GIBranch] = []
        for start in ranked where remaining.contains(start) {
            var next: Int? = start
            while let index = next {
                remaining.remove(index)
                result.append(branches[index])
                next = links[index].keys.filter { remaining.contains($0) }.max { a, b in
                    let left = links[index][a, default: 0]
                    let right = links[index][b, default: 0]
                    if left != right { return left < right }
                    return scores[a] == scores[b] ? a > b : scores[a] < scores[b]
                }
            }
        }
        let promoted = Set(trunks)
        // Place the remaining branches alternately outward, keeping the
        // highest-ranked topics nearest the shared trunks on each side.
        let others = branches.indices.filter { !promoted.contains($0) }
        var left: [GIBranch] = []
        var right: [GIBranch] = []
        var neighbours: [Int: [GIBranch]] = [:]
        var onLeft: [ObjectIdentifier: Bool] = [:]
        for index in others {
            let branch = branches[index]
            let key = ObjectIdentifier(branch)
            if let fork = forks[index], promoted.contains(fork) {
                neighbours[fork, default: []].append(branch)
                continue
            }
            let useLeft = topicOwners[key].flatMap { onLeft[$0] } ?? (left.count <= right.count)
            onLeft[key] = useLeft
            if useLeft { left.append(branch) }
            else { right.append(branch) }
        }
        // Keep each chain of directly merging long-lived branches adjacent.
        // Place its topics at the end of that chain, beside their fork group.
        var clustered: [GIBranch] = []
        var topics: [GIBranch] = []
        for (position, branch) in result.enumerated() {
            clustered.append(branch)
            guard let index = indices[ObjectIdentifier(branch)] else { continue }
            topics += neighbours[index] ?? []
            if position + 1 < result.count,
               let next = indices[ObjectIdentifier(result[position + 1])], links[index][next] != nil { continue }
            clustered += topics
            topics.removeAll(keepingCapacity: true)
        }
        return left.reversed() + clustered + right
    }
}

/// Initial trunk columns and real-commit lanes before side paths are placed.
@objc(GICompactTrunkPlacement)
public final class GICompactTrunkPlacement: NSObject {
    @objc public let origin: CGFloat
    @objc public let count: UInt
    @objc public let lanes: [GIBranch: NSNumber]
    @objc public let owners: [NSNumber: NSNumber]

    @objc public init(displayBranches: [GIBranch], owningBranches: [NSNumber: GIBranch], satelliteCount: UInt, projectedTipCount: UInt, spacing: UInt) {
        // Ancestor marker projections reserve three cells each. The final
        // column compaction removes any of this capacity that remains unused.
        // Retries also need to widen the corridor left of the first trunk.
        let origin = CGFloat(1 + satelliteCount + 3 * projectedTipCount) + CGFloat(spacing > 4 ? spacing - 4 : 0)
        var lanes: [GIBranch: NSNumber] = [:]
        for (index, branch) in displayBranches.enumerated() {
            lanes[branch] = NSNumber(value: Double(origin + CGFloat(UInt(index) * spacing)))
        }
        var owners: [NSNumber: NSNumber] = [:]
        for (key, branch) in owningBranches {
            owners[key] = lanes[branch]
        }
        self.origin = origin
        count = UInt(displayBranches.count)
        self.lanes = lanes
        self.owners = owners
        super.init()
    }
}

/// Keeps temporary connector capacity outside the permanent local trunks.
@objc(GICompactTrunkCorridor)
public final class GICompactTrunkCorridor: NSObject {
    private var first = CGFloat.greatestFiniteMagnitude
    private var last = -CGFloat.greatestFiniteMagnitude

    @objc public init(lanes: [NSNumber]) {
        super.init()
        for lane in lanes {
            first = min(first, CGFloat(lane.doubleValue))
            last = max(last, CGFloat(lane.doubleValue))
        }
    }

    @objc public func blocksInsertion(at lane: CGFloat) -> Bool {
        lane > first && lane <= last
    }

    @objc public func insertColumn(at lane: CGFloat) {
        if first >= lane { first += 1 }
        if last >= lane { last += 1 }
    }
}
