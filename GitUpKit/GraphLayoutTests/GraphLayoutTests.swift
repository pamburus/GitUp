import Foundation
import AppKit
import Testing
import GitUpKit

@MainActor
@Suite("Compact graph layout", .serialized)
struct GraphLayoutTests {
    private func withGraph(_ notation: String, compact: Bool = true, virtual: Bool = false, _ check: (GIGraph, GCHistory) throws -> Void) throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        let repository = try GCRepository(newLocalRepository: path, bare: true)
        defer { try? FileManager.default.removeItem(atPath: path) }
        _ = try repository.createMockCommitHierarchy(fromNotation: notation, force: true)
        let history = try repository.loadHistory(using: .none)
        let graph = try #require(GIGraph(history: history, options: GIGraphOptions(rawValue: (compact ? 32 : 0) | (virtual ? 1 : 0))))
        try check(graph, history)
    }

    private func x(_ name: String, _ graph: GIGraph, _ history: GCHistory) throws -> Double {
        let commit = try #require(history.mockCommit(withName: name))
        let node = try #require(graph.node(for: commit))
        return try #require(node.value(forKey: "x") as? Double)
    }

    @Test("Longest first-parent history is leftmost")
    func longestHistoryIsLeftmost() throws {
        try withGraph("r0 - s1(r0) - s2 - s3 - s4<stable>\nd0(r0) - d1<develop>") { graph, history in
            let left = try x("s4", graph, history)
            let right = try x("d1", graph, history)
            let ancestor = try x("s1", graph, history)
            #expect(left < right)
            #expect(ancestor == left)
        }
    }

    @Test("Repeated integrations reuse an inner lane including preparation")
    func integrationsStayBetweenTrunks() throws {
        let notation = """
        r0 - s1(r0) - s2 - s3 - s4 - s5 - s6 - s7 - s8<stable>
        d0(r0)
        m1(d0,s1)
        d1(d0,m1)
        c1(d1)
        m2(c1,s2)
        d2(d1,m2)
        m3(d2,s3)
        d3(d2,m3)<develop>
        """
        try withGraph(notation) { graph, history in
            let left = try x("s8", graph, history)
            let right = try x("d3", graph, history)
            for name in ["m1", "m2", "m3", "c1"] {
                let position = try x(name, graph, history)
                #expect(position > left)
                #expect(position < right)
            }
            let first = try x("m1", graph, history)
            let third = try x("m3", graph, history)
            #expect(first == third)
            let preparation = try x("c1", graph, history)
            let integration = try x("m2", graph, history)
            #expect(preparation == integration)
            for name in ["d0", "d1", "d2", "d3"] {
                let position = try x(name, graph, history)
                #expect(position == right)
            }
        }
    }

    @Test("Opt-in preserves topology and prevents overlapping nodes")
    func topologyAndCollisions() throws {
        try withGraph("r0 - a1(r0) - a2<alpha>\nb0(r0) - b1<beta>\nm0(a2,b1)<merged>") { graph, history in
            for case let layer as GILayer in graph.layers {
                let layerNodes = try #require(layer.nodes as? [GINode])
                let positions = try layerNodes.map { value in
                    let node = try #require(value as? GINode)
                    return try #require(node.value(forKey: "x") as? Double)
                }
                #expect(Set(positions).count == positions.count)
            }
            for case let commit as GCHistoryCommit in history.allCommits {
                let node = try #require(graph.node(for: commit))
                #expect(!node.isDummy)
                #expect(node.parentCount == commit.parents.count)
            }
        }
    }
    @Test("A stable spin-off stays one cell to its left")
    func spinOffLeftOfStable() throws {
        let notation = "r0 - a1(r0) - a2 - a3 - a4 - a5 - a6 - a7 - a8<left>\nb0(r0) - b1 - b2<right>\nf0(a4) - f1\na9(a8,f1)<left>"
        try withGraph(notation) { graph, history in
            let feature = try x("f1", graph, history)
            let source = try x("a9", graph, history)
            #expect(feature == source - 1)
        }
    }

    @Test("A develop spin-off can use a free inner cell")
    func spinOffBetweenTrunks() throws {
        let notation = "r0 - s1(r0) - s2 - s3 - s4 - s5 - s6 - s7 - s8<stable>\nd0(r0) - d1\nf0(d0) - f1\nd2(d1,f1)<develop>"
        try withGraph(notation) { graph, history in
            let feature = try x("f1", graph, history)
            let stable = try x("s8", graph, history)
            let develop = try x("d2", graph, history)
            #expect(feature == develop - 1)
            #expect(feature > stable)
        }
    }

    @Test("A spin-off avoids crossing an overlapping integration")
    func spinOffAvoidsIntegration() throws {
        let notation = "r0 - s1(r0) - s2 - s3 - s4 - s5 - s6 - s7 - s8<stable>\nd0(r0)\nf0(d0) - f1\nm1(d0,s2)\nd1(d0,m1)\nd2(d1,f1)<develop>"
        try withGraph(notation) { graph, history in
            let feature = try x("f1", graph, history)
            let develop = try x("d2", graph, history)
            let merge = try x("m1", graph, history)
            #expect(feature == develop + 1)
            #expect(merge < develop)
        }
    }

    @Test("Ordinary commits preserve existing lanes and colors")
    func newCommitStability() throws {
        let base = "r0 - s1(r0) - s2 - s3 - s4 - s5 - s6 - s7 - s8<stable>\nd0(r0) - d1<develop>"
        var before: [String: Double] = [:]
        var colors: [String: NSObject] = [:]
        try withGraph(base) { graph, history in
            for name in ["s8", "s1", "d1", "d0"] {
                before[name] = try x(name, graph, history)
                let commit = try #require(history.mockCommit(withName: name))
                let node = try #require(graph.node(for: commit))
                colors[name] = try #require(node.value(forKey: "color") as? NSObject)
            }
        }
        try withGraph(base + "\nd2(d1)<develop>") { graph, history in
            for (name, position) in before {
                let after = try x(name, graph, history)
                #expect(after == position)
                let commit = try #require(history.mockCommit(withName: name))
                let node = try #require(graph.node(for: commit))
                let color = try #require(node.value(forKey: "color") as? NSObject)
                #expect(color == colors[name])
            }
        }
    }

    @Test("Virtual tips, unrelated roots and octopus merges have unique positions")
    func complexTopology() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        let repository = try GCRepository(newLocalRepository: path, bare: true)
        defer { try? FileManager.default.removeItem(atPath: path) }
        _ = try repository.createMockCommitHierarchy(fromNotation: "a0 - a1<old> - a2<alpha>\nb0 - b1<beta>\nc0(a0) - c1<feature>\nm0(a2,b1,c1)<merged>", force: true)
        let history = try repository.loadHistory(using: .none)
        let graph = try #require(GIGraph(history: history, options: GIGraphOptions(rawValue: 33)))
        for case let layer as GILayer in graph.layers {
            let nodes = try #require(layer.nodes as? [GINode])
            let positions = try nodes.map { try #require($0.value(forKey: "x") as? Double) }
            #expect(Set(positions).count == positions.count)
        }
    }

    @Test("Overlapping integrations expand the corridor rather than escape it")
    func overlappingIntegrations() throws {
        let notation = "r0 - s1(r0) - s2 - s3 - s4 - s5 - s6 - s7 - s8<stable>\nd0(r0)\nm1(d0,s1)\nm2(d0,s2)\nm3(d0,s3)\nm4(d0,s4)\nd1(d0,m1,m2,m3,m4)<develop>"
        try withGraph(notation) { graph, history in
            let left = try x("s8", graph, history)
            let right = try x("d1", graph, history)
            var positions: Set<Double> = []
            for name in ["m1", "m2", "m3", "m4"] {
                let position = try x(name, graph, history)
                #expect(position > left && position < right)
                positions.insert(position)
            }
            #expect(positions.count == 4)
        }
    }

    @Test("Compact layout is opt-in")
    func legacyLayoutRemainsDefault() throws {
        try withGraph("r0 - s1(r0) - s2 - s3 - s4<stable>\nd0(r0) - d1<develop>", compact: false) { graph, history in
            let short = try x("d1", graph, history)
            let long = try x("s4", graph, history)
            #expect(short == 0)
            #expect(long == 3)
        }
    }

    @Test("Crowded corridors allocate many simultaneous integrations")
    func manyConcurrentIntegrations() throws {
        var notation = "r0 - s1(r0)"
        for i in 2...50 { notation += " - s\(i)" }
        notation += "<stable>\nd0(r0)\n"
        for i in 1...32 { notation += "m\(i)(d0,s\(i))\n" }
        notation += "d1(d0," + (1...32).map { "m\($0)" }.joined(separator: ",") + ")<develop>"
        try withGraph(notation) { graph, history in
            let right = try x("d1", graph, history)
            let positions = try (1...32).map { try x("m\($0)", graph, history) }
            #expect(Set(positions).count == 32)
            #expect(positions.allSatisfy { $0 > 0 && $0 < right })
        }
    }

    @Test("Integration nodes retain develop color and stable connections retain stable color")
    func integrationColorsFollowTheirPaths() throws {
        let notation = "r0 - s1(r0) - s2 - s3 - s4 - s5<stable>\nd0(r0)\nc0(d0)\nm0(c0,s1)\nd1(d0,m0)<develop>"
        try withGraph(notation) { graph, history in
            func color(_ name: String) throws -> NSObject {
                let commit = try #require(history.mockCommit(withName: name))
                let node = try #require(graph.node(for: commit))
                return try #require(node.value(forKey: "color") as? NSObject)
            }
            let develop = try color("d1")
            let stable = try color("s5")
            let integration = try color("m0")
            let preparation = try color("c0")
            #expect(integration == develop)
            #expect(preparation == develop)
            let stableCommit = try #require(history.mockCommit(withName: "s1"))
            let mergeCommit = try #require(history.mockCommit(withName: "m0"))
            let merge = try #require(graph.node(for: mergeCommit))
            let connector = try #require((graph.lines as? [GILine])?.first { line in
                guard let first = line.nodes?.first as? GINode, let last = line.nodes?.last as? GINode else { return false }
                return first === merge && (line.nodes as? [GINode])?.contains(where: { !$0.isDummy && $0.commit === stableCommit }) == true
            })
            let connectorColor = try #require(connector.value(forKey: "color") as? NSObject)
            #expect(connectorColor == stable)
        }
    }

    @Test("A stable-derived integration retains stable color when merged into develop")
    func stableDerivedIntegrationColor() throws {
        let notation = "r0 - s1(r0) - s2 - s3 - s4 - s5<stable>\nd0(r0) - d1\nf0(s1,d0)\nf1(f0)\nd2(d1,f1)<develop>"
        try withGraph(notation) { graph, history in
            func color(_ name: String) throws -> NSObject {
                let commit = try #require(history.mockCommit(withName: name))
                let node = try #require(graph.node(for: commit))
                return try #require(node.value(forKey: "color") as? NSObject)
            }
            let stable = try color("s5")
            for name in ["f0", "f1"] {
                let actual = try color(name)
                #expect(actual == stable)
            }
        }
    }

    @Test("Shared history renders its owning trunk color before divergence")
    func sharedHistoryStrokeColor() throws {
        let notation = "r0 - r1 - r2<master>\ns0(r2) - s1<stable>\nd0(r2) - d1 - d2 - d3 - d4<develop>"
        try withGraph(notation, virtual: true) { graph, history in
            let root = try #require(graph.node(for: history.mockCommit(withName: "r0")))
            let shared = try #require(graph.node(for: history.mockCommit(withName: "r1")))
            let expected = try #require((shared.value(forKey: "color") as? NSColor)?.usingColorSpace(.deviceRGB))
            // Reproduce the original builder retaining stable's drawing-line
            // identity after compact layout assigns shared ancestry to develop.
            let stable = try #require(graph.node(for: history.mockCommit(withName: "s1")))
            let stableColor = try #require(stable.value(forKey: "color") as? NSColor)
            let originalLine = try #require(shared.value(forKey: "primaryLine") as? NSObject)
            originalLine.setValue(stableColor, forKey: "color")
            #expect(stableColor != (shared.value(forKey: "color") as? NSColor))
            let view = GIGraphView(frame: NSRect(x: 0, y: 0, width: 1000, height: 1000))
            view.graph = graph
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let start = view.position(for: shared)
            let end = view.position(for: root)
            let point = NSPoint(x: start.x, y: (start.y + end.y) / 2)
            let scaleX = Double(bitmap.pixelsWide) / view.bounds.width
            let scaleY = Double(bitmap.pixelsHigh) / view.bounds.height
            let pixel = try #require(bitmap.colorAt(x: Int(point.x * scaleX), y: bitmap.pixelsHigh - 1 - Int(point.y * scaleY))?.usingColorSpace(.deviceRGB))
            #expect(abs(pixel.redComponent - expected.redComponent) < 0.05)
            #expect(abs(pixel.greenComponent - expected.greenComponent) < 0.05)
            #expect(abs(pixel.blueComponent - expected.blueComponent) < 0.05)
        }
    }

    @Test("Stable keeps its color through waiting rows until the shared ancestor")
    func stableWaitingStrokeColor() throws {
        let notation = "r0 - r1 - r2<master>\ns0(r2) - s1<stable>\nd0(r2) - d1 - d2 - d3 - d4<develop>"
        try withGraph(notation, virtual: true) { graph, history in
            let stable = try #require(graph.node(for: history.mockCommit(withName: "s0")))
            let expected = try #require((stable.value(forKey: "color") as? NSColor)?.usingColorSpace(.deviceRGB))
            let nodes = try #require(stable.primaryLine.nodes as? [GINode])
            let pair = try #require(zip(nodes, nodes.dropFirst()).first { child, parent in
                child.isDummy && parent.isDummy && child.layer.index > stable.layer.index
            })
            let view = GIGraphView(frame: NSRect(x: 0, y: 0, width: 1000, height: 1000))
            view.graph = graph
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let start = view.position(for: pair.0)
            let end = view.position(for: pair.1)
            let point = NSPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
            let scaleX = Double(bitmap.pixelsWide) / view.bounds.width
            let scaleY = Double(bitmap.pixelsHigh) / view.bounds.height
            let pixel = try #require(bitmap.colorAt(x: Int(point.x * scaleX), y: bitmap.pixelsHigh - 1 - Int(point.y * scaleY))?.usingColorSpace(.deviceRGB))
            #expect(abs(pixel.redComponent - expected.redComponent) < 0.05)
            #expect(abs(pixel.greenComponent - expected.greenComponent) < 0.05)
            #expect(abs(pixel.blueComponent - expected.blueComponent) < 0.05)
        }
    }

    @Test("Every merge stays above all parents")
    func mergeTimelineOrder() throws {
        try withGraph("r0 - a1(r0) - a2<alpha>\nb0(r0) - b1<beta>\nc0(r0) - c1<gamma>\nm0(a2,b1,c1)<merged>") { graph, history in
            for case let commit as GCHistoryCommit in history.allCommits {
                let child = try #require(graph.node(for: commit))
                for case let parentCommit as GCHistoryCommit in commit.parents {
                    let parent = try #require(graph.node(for: parentCommit))
                    #expect(child.layer.index < parent.layer.index)
                }
            }
        }
    }

    @Test("Sequential spin-offs reuse the left lane when they share a trunk endpoint")
    func sequentialSpinOffsPreferSameSide() throws {
        let notation = "r0 - a1(r0) - a2\nf0(a1)\na3(a2,f0)\ng0(a3)\na4(a3,g0) - a5 - a6<stable>\nd0(r0) - d1<develop>"
        try withGraph(notation) { graph, history in
            let trunk = try x("a6", graph, history)
            for name in ["f0", "g0"] {
                let position = try x(name, graph, history)
                #expect(position == trunk - 1)
            }
        }
    }

    @Test("Remote topics stay beside local trunks instead of separating them")
    func remoteTopicsStayNearTheirTrunk() throws {
        let notation = "r0\nd0(r0) - d1 - d2 - d3 - d4<develop>\ns0(r0) - s1 - s2 - s3<stable>\nt0(d3) - t1 - t2[origin/topic-one]\nu0(d2) - u1 - u2[origin/topic-two]"
        try withGraph(notation, virtual: true) { graph, history in
            let develop = try x("d4", graph, history)
            let stable = try x("s3", graph, history)
            #expect(stable > develop && stable <= develop + 4)
            for name in ["t0", "t1", "t2", "u0", "u1", "u2"] {
                let position = try x(name, graph, history)
                #expect(abs(position - develop) <= 2)
            }
        }
    }

    @Test("Remote tips cannot make local first-parent waiting rows wavy")
    func remoteTipsKeepTrunksStraight() throws {
        let notation = "r0\nd0(r0) - d1 - d2 - d3 - d4<develop>\ns0(r0) - s1 - s2 - s3<stable>\nt0(d3) - t1 - t2[origin/topic-one]\nu0(d2) - u1 - u2[origin/topic-two]"
        try withGraph(notation, virtual: true) { graph, history in
            for case let line as GILine in graph.lines where line.isBranchMainLine {
                let nodes = try #require(line.nodes as? [GINode])
                var previous: GINode?
                var waiting: [GINode] = []
                for node in nodes {
                    if node.isDummy {
                        waiting.append(node)
                    } else {
                        if let previous {
                            let startX = try #require(previous.value(forKey: "x") as? Double)
                            let endX = try #require(node.value(forKey: "x") as? Double)
                            if startX == endX {
                                for dummy in waiting {
                                    let position = try #require(dummy.value(forKey: "x") as? Double)
                                    #expect(position == startX)
                                }
                            }
                        }
                        previous = node
                        waiting = []
                    }
                }
            }
        }
    }

    @Test("Open remote topics stay outside the repeated-merge corridor")
    func remoteTipsStayOutsideMergeCorridor() throws {
        var notation = "r0\ns0(r0) - s1 - s2<stable>\nd0(r0) - d1 - d2 - d3 - d4 - d5 - d6\nm0(d6,s1)\nd7(d6,m0)<develop>"
        for index in 0..<6 {
            notation += "\ntopic\(index)(d3)[origin/topic-\(index)]"
        }
        try withGraph(notation, virtual: true) { graph, history in
            let develop = try x("d7", graph, history)
            let stable = try x("s2", graph, history)
            #expect(stable > develop && stable <= develop + 4)
            for index in 0..<6 {
                let position = try x("topic\(index)", graph, history)
                #expect(position < develop)
            }
        }
    }

    @Test("Remote-only repositories retain trunks for unrelated histories")
    func remoteOnlyHistory() throws {
        let notation = "a0 - a1 - a2 - a3[origin/main]\nf0(a1) - f1[origin/topic]\nz0 - z1[origin/unrelated]"
        try withGraph(notation, virtual: true) { graph, history in
            let main = try x("a3", graph, history)
            let unrelated = try x("z1", graph, history)
            let topic = try x("f1", graph, history)
            #expect(main < unrelated)
            #expect(topic < main)
            for case let layer as GILayer in graph.layers {
                let nodes = try #require(layer.nodes as? [GINode])
                let positions = try nodes.map { try #require($0.value(forKey: "x") as? Double) }
                #expect(Set(positions).count == positions.count)
            }
        }
    }

    @Test("A remote integration tip stays between the trunks it connects")
    func remoteMergeTipUsesCorridor() throws {
        let notation = "r0\ns0(r0) - s1 - s2<stable>\nd0(r0) - d1 - d2 - d3<develop>\nm0(d3,s2)[origin/integration]\nf0(d3)[origin/topic]"
        try withGraph(notation, virtual: true) { graph, history in
            let develop = try x("d3", graph, history)
            let stable = try x("s2", graph, history)
            let merge = try x("m0", graph, history)
            let feature = try x("f0", graph, history)
            #expect(merge > develop && merge < stable)
            #expect(feature < develop)
        }
    }

    @Test("Ancestor remote tips and sibling topics use opposite sides of their shared path")
    func relatedRemoteTipsAvoidCrossing() throws {
        let notation = "z0\nd0(z0) - d1 - d2 - d3 - d4 - d5<develop>\ns0(z0) - s1<stable>\na0(d2)[origin/renovate]\nf0(a0)[origin/automerge]\nr0(a0) - r1[origin/rehearsal]"
        try withGraph(notation, virtual: true) { graph, history in
            let rehearsal = try x("r1", graph, history)
            let feature = try x("f0", graph, history)
            let branch = try #require((graph.branches as? [GIBranch])?.first { branch in
                (branch.remoteBranches as? [GCHistoryRemoteBranch])?.contains { $0.name == "origin/renovate" } == true
            })
            let virtualTip = try #require(branch.tipNode.value(forKey: "x") as? Double)
            #expect((virtualTip - rehearsal) * (feature - rehearsal) < 0)
        }
    }

    @Test("Hidden ancestor tips do not demand extra satellite side room")
    func hiddenAncestorTipDoesNotBlockPlacement() throws {
        let notation = "r0\nd0(r0) - d1 - d2 - d3 - d4\nf0(r0)[origin/base]\nf1(f0)[origin/topic]\ng0(f0)\nd5(d4,g0)<develop>"
        try withGraph(notation) { graph, history in
            let topic = try x("f1", graph, history)
            let trunk = try x("d5", graph, history)
            #expect(topic < trunk)
        }
    }

    @Test("Crowded remote families preserve opposite sides during nested routing")
    func crowdedRemoteFamilyUsesBothSides() throws {
        let notation = "z0\nd0(z0) - d1 - d2 - d3 - d4 - d5 - d6 - d7 - d8 - d9 - d10<develop>\ns0(z0) - s1<stable>\na0(d2)[origin/renovate]\nf0(a0)[origin/automerge]\nr0(a0) - r1[origin/rehearsal]\nt0(d8) - t1 - t2 - t3[origin/unrelated-topic]"
        try withGraph(notation, virtual: true) { graph, history in
            let rehearsal = try x("r1", graph, history)
            let feature = try x("f0", graph, history)
            let branch = try #require((graph.branches as? [GIBranch])?.first { branch in
                (branch.remoteBranches as? [GCHistoryRemoteBranch])?.contains { $0.name == "origin/renovate" } == true
            })
            let virtualTip = try #require(branch.tipNode.value(forKey: "x") as? Double)
            #expect((virtualTip - rehearsal) * (feature - rehearsal) < 0)
        }
    }

    @Test("Many local topic refs do not leave permanently empty columns")
    func manyLocalTopicsUseCompactColumns() throws {
        var notation = "r0\nm0(r0) - m1 - m2 - m3 - m4 - m5 - m6 - m7 - m8<main>"
        for index in 0..<24 {
            notation += "\nfeature\(index)(m2)<topic-\(index)>"
        }
        try withGraph(notation, virtual: true) { graph, history in
            var columns = Set<Double>()
            for case let node as GINode in graph.nodes {
                columns.insert(try #require(node.value(forKey: "x") as? Double))
            }
            let first = try #require(columns.min())
            let last = try #require(columns.max())
            #expect(last - first == Double(columns.count - 1))
            for case let layer as GILayer in graph.layers {
                let nodes = try #require(layer.nodes as? [GINode])
                let positions = try nodes.map { try #require($0.value(forKey: "x") as? Double) }
                #expect(Set(positions).count == positions.count)
            }
        }
    }

    @Test("Multiple concurrent spin-offs terminate with distinct positions")
    func concurrentSpinOffs() throws {
        let notation = "r0 - a1(r0) - a2 - a3 - a4 - a5 - a6 - a7 - a8<stable>\nd0(r0) - d1<develop>\nf0(a3) - f1\ng0(a3) - g1\nh0(a3) - h1\na9(a8,f1,g1,h1)<stable>"
        try withGraph(notation) { graph, history in
            let features = try ["f1", "g1", "h1"].map { try x($0, graph, history) }
            #expect(Set(features).count == 3)
        }
    }

}
