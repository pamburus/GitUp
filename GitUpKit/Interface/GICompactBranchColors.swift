import Foundation

/// Selects stable palette entries from reference names, independent of tip SHA.
@objc(GICompactBranchColors)
public final class GICompactBranchColors: NSObject {
    /// Follows first parents independently of drawing-line ownership, caching
    /// each traversed commit so preparation commits share their trunk's color.
    @objc public static func colorOwners(nodes: [GINode], owningBranches: [NSNumber: GIBranch]) -> [NSNumber: GIBranch] {
        var owners = owningBranches
        for node in nodes {
            var ancestor = node.commit
            var path: [NSNumber] = []
            var owner: GIBranch?
            while let commit = ancestor {
                let key = NSNumber(value: commit.autoIncrementID)
                if let existing = owners[key] {
                    owner = existing
                    break
                }
                path.append(key)
                ancestor = commit.parents?.first as? GCHistoryCommit
            }
            if let selected = owner ?? node.primaryLine?.branch {
                for key in path { owners[key] = selected }
            }
        }
        return owners
    }

    @objc public static func colorIndex(referenceNames: [String], fallbackSHA: String, paletteSize: UInt) -> UInt {
        precondition(paletteSize > 0)
        let name = referenceNames.sorted { ($0 as NSString).compare($1) == .orderedAscending }.first ?? fallbackSHA
        var hash: UInt = 0
        // NSString's original loop hashes UTF-16 code units with unsigned wraparound.
        for unit in name.utf16 {
            hash = hash &* 33 &+ UInt(unit)
        }
        return hash % paletteSize
    }
}
