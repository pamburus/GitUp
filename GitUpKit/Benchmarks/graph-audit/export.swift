import Foundation
import GitUpKit

typealias Record = [String: Any]

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

let arguments = Array(CommandLine.arguments.dropFirst())
guard arguments.count >= 2, arguments.count.isMultiple(of: 2) else { fail("Expected REPOSITORY OUTPUT followed by option/value pairs") }
var flags: UInt = 247, limit: UInt = 5
var timestamp: TimeInterval?
for i in stride(from: 2, to: arguments.count, by: 2) {
    let value = arguments[i + 1]
    switch arguments[i] {
    case "--limit":
        guard let n = UInt(value), n <= Int.max else { fail("Invalid limit") }
        limit = n
    case "--options":
        guard let n = UInt(value), n <= 255, n & 32 != 0 else { fail("Expected compact layout option mask (bit 32 set)") }
        flags = n
    case "--as-of":
        guard let t = Int64(value) else { fail("Expected Unix timestamp") }
        timestamp = Double(t)
    default: fail("Unknown option " + arguments[i])
    }
}
let repository = try GCRepository(existingLocalRepository: arguments[0])
let history = try repository.loadHistory(using: .none)
let commits = (history.allCommits as? [GCHistoryCommit] ?? []).sorted { $0.sha1 < $1.sha1 }
let asOf = timestamp ?? commits.map { $0.timeIntervalSinceReferenceDate + Date.timeIntervalBetween1970AndReferenceDate }.max() ?? 0
let graph = GIGraph(history: history, options: GIGraphOptions(rawValue: flags), compactTipLimit: limit,
                    referenceDate: Date(timeIntervalSince1970: asOf))!
let nodes = graph.nodes as! [GINode], lines = graph.lines as! [GILine]
let nodeID = Dictionary(uniqueKeysWithValues: nodes.enumerated().map { (ObjectIdentifier($0.element), $0.offset) })
let lineID = Dictionary(uniqueKeysWithValues: lines.enumerated().map { (ObjectIdentifier($0.element), $0.offset) })
let planner = graph.compactCurvePlanner!
func point(_ p: CGPoint) -> [CGFloat] { [p.x, p.y] }
func shaList(_ set: IndexSet?) -> [String] {
    guard let set else { return [] }
    return commits.filter { set.contains(Int($0.autoIncrementID)) }.map { $0.sha1 }
}
func names(_ refs: [Any]?) -> [String] {
    (refs as? [GCReference] ?? []).map { $0.fullName }.sorted()
}
let dag = commits.map { c -> Record in
    ["sha": c.sha1!, "parents": (c.parents as! [GCHistoryCommit]).map { $0.sha1! },
     "local": names(c.localBranches), "remote": names(c.remoteBranches), "tags": names(c.tags),
     "time": c.timeIntervalSinceReferenceDate + Date.timeIntervalBetween1970AndReferenceDate]
}
let vertices = nodes.map { n -> Record in
    ["sha": n.commit.sha1!, "row": n.layer.index, "x": n.x, "dummy": n.isDummy,
     "line": lineID[ObjectIdentifier(n.primaryLine)]!, "trunkContinuation": n.compactFirstParentIsTrunkContinuation,
     "parents": (0..<n.parentCount).map { nodeID[ObjectIdentifier(n.parent(at: $0)!)]! }]
}
let paths = lines.map { line -> Record in
    let path = line.nodes as! [GINode]
    var spans: [Record] = []
    GICompactLineRenderer.enumerateStrokes(line: line, planner: planner) { range, width, dashed, color in
        let curve = planner.curve(nodes: path, span: range)
        let pieces = curve.segments.isEmpty ? [curve] : curve.segments
        spans.append(["from": range.location, "to": NSMaxRange(range), "width": width, "dashed": dashed,
                      "colorCommit": color.commit.sha1!, "cubics": pieces.map { [point($0.start), point($0.firstControl), point($0.secondControl), point($0.end)] }])
    }
    return ["main": line.isBranchMainLine, "virtual": line.isVirtual, "tip": line.branch.tipNode.commit.sha1!,
            "nodes": path.map { nodeID[ObjectIdentifier($0)]! }, "spans": spans]
}
let promotion = graph.tipPromotion
let document: Record = ["version": 1, "options": flags, "limit": limit, "asOf": asOf,
                        "head": history.headCommit?.sha1 as Any, "commits": dag,
                        "eligible": shaList(promotion?.eligibleTips), "virtual": shaList(promotion?.virtualTips),
                        "protected": shaList(promotion?.protectedTips), "hidden": shaList(graph.hiddenBranchTips),
                        "localLabels": shaList(graph.locallyLabeledTips),
                        "tips": (graph.branches as! [GIBranch]).map { nodeID[ObjectIdentifier($0.tipNode)]! },
                        "alignment": planner.alignmentConstraints.map { [$0.start.index, $0.end.index, $0.distance] as [Any] },
                        "rows": (graph.layers as! [GILayer]).map { $0.y }, "nodes": vertices, "lines": paths]
let data = try JSONSerialization.data(withJSONObject: document, options: [.sortedKeys])
try data.write(to: URL(fileURLWithPath: arguments[1]), options: .atomic)
