import Foundation

/// Assigns first-parent ownership separately from sibling branch display order.
@objc(GICompactBranchOwnership)
public final class GICompactBranchOwnership: NSObject {
    @objc public let owningBranches: [NSNumber: GIBranch]
    @objc public let displayBranches: [GIBranch]

    @objc public init(trunkBranches: [GIBranch], lengths: [NSNumber: NSNumber]) {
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
        displayBranches = displayed
        super.init()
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
