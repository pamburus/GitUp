import Foundation

/// Selects stable palette entries from reference names, independent of tip SHA.
@objc(GICompactBranchColors)
public final class GICompactBranchColors: NSObject {
    @objc public static func paletteIndex(for branch: GIBranch, paletteSize: UInt) -> UInt {
        let tip = (branch.mainLine?.nodes.first as? GINode)?.commit
        var names: [String] = []
        for case let reference as GCReference in (tip?.localBranches ?? []) + (tip?.remoteBranches ?? []) {
            if let name = reference.fullName { names.append(name) }
        }
        return colorIndex(referenceNames: names, fallbackSHA: tip?.sha1 ?? "", paletteSize: paletteSize)
    }

    /// A connector takes the first real parent's color, skipping its source
    /// and dummy waits. A line with no real parent retains its branch color.
    @objc public static func connectorOwner(for line: GILine, colorOwners: [NSNumber: GIBranch]) -> GIBranch? {
        let nodes = line.nodes as? [GINode] ?? []
        for node in nodes.dropFirst() where !node.isDummy {
            return node.commit.flatMap { colorOwners[NSNumber(value: $0.autoIncrementID)] }
        }
        return line.branch
    }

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

#if canImport(AppKit)
import AppKit

extension GICompactBranchColors {
    /// Apply a complete graph's colors through the private model setters.
    /// Drawing-line colors are tracked separately from first-parent ownership.
    @objc public static func apply(
        nodes: [GINode], lines: [GILine], branches: [GIBranch], owningBranches: [NSNumber: GIBranch],
        palette: [NSColor], setNodeColor: (GINode, NSColor?) -> Void, setLineColor: (GILine, NSColor?) -> Void
    ) {
        var mainLineColors: [GILine: NSColor] = [:]
        for branch in branches {
            let index = paletteIndex(for: branch, paletteSize: UInt(palette.count))
            if let mainLine = branch.mainLine {
                let color = palette[Int(index)]
                mainLineColors[mainLine] = color
                setLineColor(mainLine, color)
            }
        }
        let owners = colorOwners(nodes: nodes, owningBranches: owningBranches)
        for node in nodes {
            let owner = node.commit.flatMap { owners[NSNumber(value: $0.autoIncrementID)] }
            let color = owner?.mainLine.flatMap { mainLineColors[$0] }
            setNodeColor(node, color)
        }
        for line in lines where !line.isBranchMainLine {
            let owner = connectorOwner(for: line, colorOwners: owners)
            let color = owner?.mainLine.flatMap { mainLineColors[$0] }
            setLineColor(line, color)
        }
    }
}
#endif
