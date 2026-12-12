import Foundation
import AppKit
import Testing
import GitUpKit

@MainActor
@Suite("Compact graph layout", .serialized)
struct GraphLayoutTests {
    @Test("Mixed handles reach their common vertical target", arguments: [-1.0, 1.0], [0.25, 0.5, 0.75])
    func mixedHandlesApproachCommonTarget(direction: Double, fraction: Double) {
        for height in [2.0, 8.0] {
            let start = CGPoint(x: 10, y: 3)
            let end = CGPoint(x: 10 + direction * 4, y: 3 + height)
            for verticalStart in [false, true] {
                let curve = GICompactCurve(start: start, end: end, entryDiagonal: !verticalStart, exitDiagonal: verticalStart, verticalHandleFraction: fraction)
                let expected = CGPoint(x: verticalStart ? start.x : end.x,
                                       y: verticalStart ? start.y + height * fraction : end.y - height * fraction)
                #expect(curve.firstControl == expected)
                #expect(curve.secondControl == expected)
            }
        }
    }

    @Test("Nested shortened-handle bends retain lane order", arguments: [-1.0, 1.0], [0.25, 0.5, 0.75])
    func nestedShortenedHandleBendsRetainOrder(direction: Double, fraction: Double) {
        let inner = GICompactCurve(start: CGPoint(x: direction * 4, y: 12), end: CGPoint(x: 0, y: 16),
                                   entryDiagonal: false, exitDiagonal: true, verticalHandleFraction: fraction)
        let outer = GICompactCurve(start: CGPoint(x: direction * 8, y: 8), end: CGPoint(x: 0, y: 16),
                                   entryDiagonal: false, exitDiagonal: true, verticalHandleFraction: fraction)
        for index in 0..<32 {
            let row = 12 + Double(index) / 8
            #expect(direction * (outer.x(atRow: row) - inner.x(atRow: row)) > 0)
        }
        let compound = GICompactCurve.route(start: CGPoint(x: direction * 4, y: 0), end: CGPoint(x: 0, y: 16),
                                            entryDiagonal: false, exitDiagonal: true, verticalHandleFraction: fraction)
        let bend = compound.segments.last
        #expect(abs((bend?.secondControl.x ?? 0) - direction * 4) < 0.000001)
        #expect(abs((bend?.firstControl.y ?? 0) - (16 - 4 * GICompactCurve.optimalBendHeightRatio * (1 - fraction))) < 0.000001)
    }

    @Test("Neighboring bends align both endpoints inside spare waits", arguments: [-1.0, 1.0])
    func neighboringBendsAlignEndpoints(direction: Double) {
        let starts = [CGPoint(x: direction * 53, y: 32), CGPoint(x: direction * 55, y: 109), CGPoint(x: direction * 57, y: 109)]
        let ends = [CGPoint(x: direction * 73, y: 131), CGPoint(x: direction * 74, y: 131), CGPoint(x: direction * 75, y: 131)]
        let original = zip(starts, ends).map { GICompactCurve.route(start: $0, end: $1, entryDiagonal: false, exitDiagonal: false) }
        let aligned = GICompactCurve.alignedVerticalRoutes(original)
        for (index, route) in aligned.enumerated() {
            #expect(route.start == starts[index] && route.end == ends[index])
            let bends = route.segments.filter { abs($0.end.x - $0.start.x) > 0.001 }
            #expect(bends.count == 1)
            guard let bend = bends.first else { continue }
            #expect(abs(bend.start.y - (157.5 - GICompactCurve.optimalBendHeightRatio * direction * bend.end.x)) < 0.001)
            #expect(abs(bend.end.y - (157.5 - GICompactCurve.optimalBendHeightRatio * direction * bend.start.x)) < 0.001)
            #expect(abs(bend.end.y - bend.start.y - abs(bend.end.x - bend.start.x) * GICompactCurve.optimalBendHeightRatio) < 0.001)
        }
        for row in 109..<131 {
            #expect(direction * (aligned[1].x(atRow: Double(row)) - aligned[0].x(atRow: Double(row))) > 0)
            #expect(direction * (aligned[2].x(atRow: Double(row)) - aligned[1].x(atRow: Double(row))) > 0)
        }
    }

    @Test("Optimal local bends use half their horizontal width", arguments: [-1.0, 1.0])
    func optimalBendsUseHalfWidth(direction: Double) {
        for tangents in 0..<4 {
            let route = GICompactCurve.route(start: .zero, end: CGPoint(x: direction * 8, y: 20),
                                             entryDiagonal: tangents & 1 != 0, exitDiagonal: tangents & 2 != 0)
            let bends = route.segments.filter { abs($0.end.x - $0.start.x) > 0.001 }
            #expect(!bends.isEmpty)
            for bend in bends {
                #expect(abs(bend.end.y - bend.start.y - abs(bend.end.x - bend.start.x) * 0.5) < 0.000001)
                let quarterWidth = abs(bend.end.x - bend.start.x) * 0.25
                if abs(bend.firstControl.x - bend.start.x) < 0.000001 {
                    #expect(abs(bend.firstControl.y - bend.start.y - quarterWidth) < 0.000001)
                }
                if abs(bend.secondControl.x - bend.end.x) < 0.000001 {
                    #expect(abs(bend.end.y - bend.secondControl.y - quarterWidth) < 0.000001)
                }
            }
        }
    }

    @Test("Swift curves preserve endpoint handles and opposite-side fans", arguments: [-1.0, 1.0])
    func swiftCurveHandles(direction: Double) {
        let endpoint = GICompactCurve(start: .zero, end: CGPoint(x: direction * 2, y: 2), entryDiagonal: false, exitDiagonal: false)
        #expect(endpoint.firstControl == CGPoint(x: 0, y: 1))
        #expect(endpoint.secondControl == CGPoint(x: direction * 2, y: 1))
        let fan = GICompactCurve(start: .zero, end: CGPoint(x: direction * 2, y: 2), entryDiagonal: true, exitDiagonal: true)
        #expect(fan.firstControl == CGPoint(x: direction, y: 1))
        #expect(fan.secondControl == CGPoint(x: direction, y: 1))
        #expect(abs(fan.x(atRow: 1) - direction) < 0.00001)
        #expect(abs(fan.x(atRow: -1)) < 0.000001)
        #expect(abs(fan.x(atRow: 3) - direction * 2) < 0.000001)
    }

    @Test("Swift curve clearance distinguishes crossing, separated and disjoint rows")
    func swiftCurveClearance() {
        let diagonal = GICompactCurve(start: .zero, end: CGPoint(x: 2, y: 2), entryDiagonal: true, exitDiagonal: true)
        let crossing = GICompactCurve(start: CGPoint(x: 2, y: 0), end: CGPoint(x: 0, y: 2), entryDiagonal: false, exitDiagonal: false)
        let separate = GICompactCurve(start: CGPoint(x: 3, y: 0), end: CGPoint(x: 3, y: 2), entryDiagonal: false, exitDiagonal: false)
        let later = GICompactCurve(start: CGPoint(x: 0, y: 3), end: CGPoint(x: 2, y: 5), entryDiagonal: true, exitDiagonal: true)
        #expect(diagonal.intersects(crossing))
        #expect(!diagonal.intersects(separate))
        #expect(!diagonal.intersects(later))
        #expect(abs(separate.x(atRow: 1) - 3) < 0.000001)
    }

    @Test("Swift bend planner preserves complete compact span plans", arguments: [0, 1, 2, 3], [-1.0, 1.0])
    func swiftCurvePlannerPreservesPlans(fixture: Int, direction: Double) throws {
        let notations = [
            "a0 - a1 - a2<main>",
            "r0 - a1(r0) - a2 - a3 - a4 - a5 - a6 - a7 - a8<main>\nf0(r0)<topic>",
            "r0 - a1(r0) - a2 - a3 - a4 - a5 - a6 - a7 - a8 - a9 - a10 - a11 - a12<main>\nf0(r0) - f1 - f2 - f3\nm0(a11,f3)\nm1(a12,f3,m0)<topic>\ng0(r0)<outer>",
            "a0 - a1 - a2 - a3 - a4 - a5<main>\nm1(a5,a1)<topic>\nf0(a2) - f1[origin/topic]"
        ]
        try withGraph(notations[fixture]) { graph, _ in
            let nodes = try #require(graph.nodes as? [GINode])
            for node in nodes { node.setValue(20 + direction * node.x, forKey: "x") }
            let view = GIGraphView(frame: .zero)
            view.graph = graph
            let rendered = try #require(view.value(forKey: "compactSpans") as? [NSValue: [NSValue]])
            let lines = try #require(graph.lines as? [GILine])
            let planner = GICompactCurvePlanner(graph: graph)
            for line in lines {
                #expect(planner.spans(for: line) == rendered[NSValue(nonretainedObject: line)])
            }
            let signature = lines.map { line in
                planner.spans(for: line).map { value in
                    "\(value.rangeValue.location):\(value.rangeValue.length)"
                }.joined(separator: ",")
            }.joined(separator: "|")
            let expected = [
                "0:1,1:1",
                "0:1,1:1,2:1,3:1,4:1,5:1,6:1,7:1|0:7,7:1",
                "0:12,12:1|0:1,1:1,2:1,3:1,4:1,5:1,6:1,7:1,8:1,9:1,10:1,11:1,12:1|0:1,1:1,2:1,3:1,4:1,5:7,12:1|0:1,1:1|0:1",
                "0:1,1:1,2:1,3:1,4:1,5:1|0:1,1:2,3:1|0:1,1:3,4:1"
            ]
            #expect(signature == expected[fixture])
        }
    }

    @Test("Compact tips use independent quotas and keep overflow commits visible", arguments: [0, 2, 5])
    func tipPromotionQuotas(limit: Int) throws {
        var notation = "a0 - a1 - a2 - a3 - a4 - a5 - a6 - a7 - a8 - a9<main>"
        for i in 0..<7 {
            notation += "\nf\(i)(a1)<topic-\(i)>"
            notation += "\nv\(i)(a2)<marker-\(i)> - z\(i)(v\(i))<leaf-\(i)>"
        }
        try withGraph(notation, virtual: true) { baseline, history in
            let graph = GIGraph(history: history, options: GIGraphOptions(rawValue: 161), compactTipLimit: UInt(limit))!
            let main = try #require(graph.node(for: history.mockCommit(withName: "a9")))
            #expect(main.layer.index == 0)
            for dummy in [false, true] {
                let candidates = (baseline.branches as? [GIBranch] ?? []).map { $0.tipNode! }
                    .filter { $0.isDummy == dummy && $0.commit !== main.commit }
                    .sorted { $0.commit.reverseTimeCompare($1.commit) == .orderedAscending }
                #expect(candidates.count > limit)
                for (index, tip) in candidates.enumerated() {
                    let node = try #require(graph.node(for: tip.commit))
                    #expect(graph.locallyLabeledTips.contains(Int(tip.commit.autoIncrementID)) == (index >= limit))
                    if !dummy { #expect((node.layer.index == 0) == (index < limit)) }
                }
            }
        }
    }

    @Test("Hiding stale tips prunes private commits and keeps shared ancestry")
    func hiddenOverflowHistory() throws {
        let notation = "a0 - a1 - a2<marker> - a3 - a4 - a5 - a6 - a7 - a8 - a9<main>\nf0(a1) - f1<topic>"
        try withGraph(notation, virtual: true) { _, history in
            let graph = try #require(GIGraph(history: history, options: GIGraphOptions(rawValue: 163), compactTipLimit: 0))
            let main = try #require(graph.node(for: history.mockCommit(withName: "a9")))
            #expect(main.layer.index == 0)
            let shared = try #require(graph.node(for: history.mockCommit(withName: "a2")))
            #expect(graph.hiddenBranchTips.contains(Int(shared.commit.autoIncrementID)))
            #expect(graph.node(for: history.mockCommit(withName: "f1")) == nil)
            #expect(graph.node(for: history.mockCommit(withName: "f0")) == nil)
            #expect(graph.branches.count == 1)
        }
    }

    @Test("A merged remote topic keeps its first-parent stroke through its own merge")
    func remoteTopicMergeStroke() throws {
        let commits = "a0 - a1 - a2 - a3 - a4 - a5 - a6 - a7 - a8\nt0(a0) - t1 - t2(t1,a2)[origin/topic]\nm0(a8,t2)<main>"
        try withGraph(commits) { graph, history in
            let merge = try #require(graph.node(for: history.mockCommit(withName: "t2")))
            #expect(merge.parentCount == 2)
            #expect(merge.compactFirstParentIsTrunkContinuation)
        }
    }

    @Test("A filtered remote tip on merged history cannot start a thick branch")
    func invisibleTipStroke() throws {
        let commits = "a0 - a1 - a2 - a3 - a4 - a5 - a6 - a7 - a8\nt0(a0) - t1[origin/topic]\nm0(a8,t1)<main>"
        try withGraph(commits) { _, history in
            for virtual in [false, true] {
                let flags: UInt = virtual ? 161 : 160
                let graph = try #require(GIGraph(history: history, options: GIGraphOptions(rawValue: flags), compactTipLimit: 5))
                let node = try #require(graph.node(for: history.mockCommit(withName: "t1")))
                #expect(node.compactFirstParentIsTrunkContinuation == virtual)
                let parent = try #require(graph.node(for: history.mockCommit(withName: "t0")))
                let line = try #require((graph.lines as? [GILine])?.first { line in
                    guard let path = line.nodes as? [GINode], let i = path.firstIndex(of: node),
                          i + 1 < path.count else { return false }
                    return path[i + 1] === node.parent(at: 0)
                })
                for case let point as GINode in graph.nodes { point.setValue(0.0, forKey: "x") }
                let bitmap = try compactLineBitmap(line: line, graph: graph) { _ in .red }
                let y = Int(30 + (12 - (node.layer.y + parent.layer.y) / 2) * 30)
                #expect(try compactPixel(bitmap, x: 32, y: y)[3] == 255)
                #expect(try compactPixel(bitmap, x: 35, y: y)[3] == (virtual ? 255 : 0))
            }
        }
    }

    @Test("A remote merge tip sits between its local branch and the branch it merged")
    func remoteMergeTipBesideMergedBranch() throws {
        let commits = "r0 - a1(r0) - a2 - a3\nl0(a1) - l1 - l2 - l3<local>\ns0(l2) - s1[origin/stable]\nm0(l3,s0)[origin/local]\na4(a3,s1) - a5<main>"
        try withGraph(commits) { _, history in
            // Mock commits are old, so keep stale branches visible.
            let graph = try #require(GIGraph(history: history, options: GIGraphOptions(rawValue: 245), compactTipLimit: 5))
            let merge = try x("m0", graph, history), first = try x("l3", graph, history), second = try x("s0", graph, history)
            // Outside the local lane, its second-parent connector crossed that lane.
            #expect((merge - first) * (second - merge) > 0)
        }
    }

    @Test("Deferred local tips share fork corridors instead of reserving full-height trunk columns")
    func deferredTipsUseForkCorridors() throws {
        try withGraph("a0 - a1 - a2 - a3 - a4 - a5<main>\nf0(a0)<topic>\ng0(a0)<other>") { _, history in
            let graph = try #require(GIGraph(history: history, options: GIGraphOptions(rawValue: 160), compactTipLimit: 0))
            let branches = try #require(graph.branches as? [GIBranch])
            let selection = GICompactBranchSelection(rankedBranches: GICompactBranchRanking(branches: branches).rankedBranches)
            #expect(selection.trunkBranches.count == 1)
            #expect(selection.satelliteBranches.count == 2)
        }
    }

    private func compactLineBitmap(line: GILine, graph: GIGraph, dirtyRect: CGRect = CGRect(x: 0, y: 0, width: 512, height: 512), color: (GINode) -> NSColor) throws -> CGContext {
        let context = try #require(CGContext(data: nil, width: 512, height: 512, bitsPerComponent: 8, bytesPerRow: 512 * 4,
                                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
        context.setShouldAntialias(false)
        context.setLineWidth(11)
        context.setLineJoin(.bevel)
        context.setStrokeColor(NSColor.green.cgColor)
        GICompactLineRenderer.draw(line: line, planner: GICompactCurvePlanner(graph: graph), context: context,
                                   horizontalInset: 32, graphHeight: 12, dirtyRect: dirtyRect, colorForNode: color)
        context.move(to: CGPoint(x: 400, y: 20))
        context.addLine(to: CGPoint(x: 430, y: 20))
        context.strokePath()
        #expect(try compactPixel(context, x: 410, y: 24) == [0, 255, 0, 255])
        #expect(try compactPixel(context, x: 410, y: 26)[3] == 0)
        return context
    }

    private func compactPixel(_ context: CGContext, x: Int, y: Int) throws -> [UInt8] {
        let data = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        let offset = (context.height - 1 - y) * context.bytesPerRow + x * 4
        return Array(UnsafeBufferPointer(start: data + offset, count: 4))
    }

    @Test("Swift compact strokes switch color at real children and preserve caller state", arguments: [false, true])
    func swiftCompactRendererRealChildColors(partial: Bool) throws {
        try withGraph("a0 - a1 - a2<main>") { graph, history in
            let tip = try #require(graph.node(for: history.mockCommit(withName: "a2")))
            let middle = try #require(graph.node(for: history.mockCommit(withName: "a1")))
            let root = try #require(graph.node(for: history.mockCommit(withName: "a0")))
            for case let node as GINode in graph.nodes { node.setValue(0.0, forKey: "x") }
            let firstY = Int(30 + (12 - (tip.layer.y + middle.layer.y) / 2) * 30)
            let secondY = Int(30 + (12 - (middle.layer.y + root.layer.y) / 2) * 30)
            let dirty = partial ? CGRect(x: 25, y: secondY - 20, width: 14, height: 1) : CGRect(x: 0, y: 0, width: 512, height: 512)
            let bitmap = try compactLineBitmap(line: tip.primaryLine, graph: graph, dirtyRect: dirty) { $0 === tip ? .red : .blue }
            #expect(try compactPixel(bitmap, x: 32, y: secondY) == [0, 0, 255, 255])
            #expect(try compactPixel(bitmap, x: 35, y: secondY)[3] == 255)
            #expect(try compactPixel(bitmap, x: 37, y: secondY)[3] == 0)
            if partial {
                #expect(try compactPixel(bitmap, x: 32, y: firstY)[3] == 0)
            } else {
                #expect(try compactPixel(bitmap, x: 32, y: firstY) == [255, 0, 0, 255])
            }
        }
    }

    @Test("A shared first parent preserves thick branch strokes and its trunk continuation")
    func compactForkStrokeWidths() throws {
        try withGraph("r0 - a1(r0) - a2 - a3 - a4<main>\nf0(a1)<topic>\ng0(a1)<other>") { graph, history in
            for case let node as GINode in graph.nodes { node.setValue(0.0, forKey: "x") }
            // Reproduce a trunk continuation carried by a secondary drawing line.
            // Stroke ownership was assigned from the first-parent graph at layout time.
            let main = try #require(graph.node(for: history.mockCommit(withName: "a4"))).primaryLine
            main?.branch.setValue(nil, forKey: "mainLine")
            for (name, parentName, thick) in [("a1", "r0", true), ("a2", "a1", true),
                                              ("f0", "a1", true), ("g0", "a1", true)] {
                let child = try #require(graph.node(for: history.mockCommit(withName: name)))
                let parent = try #require(graph.node(for: history.mockCommit(withName: parentName)))
                let bitmap = try compactLineBitmap(line: child.primaryLine, graph: graph) { _ in .red }
                let y = Int(30 + (12 - (child.layer.y + parent.layer.y) / 2) * 30)
                #expect(try compactPixel(bitmap, x: 32, y: y)[3] == 255)
                #expect(try compactPixel(bitmap, x: 35, y: y)[3] == (thick ? 255 : 0))
            }
        }
    }

    @Test("Advancing a remote tip preserves its earlier first-parent stroke", arguments: [false, true])
    func compactRemoteTipFirstParentStroke(advanced: Bool) throws {
        let topic = advanced ? "f0(a1) - f1 - f2[origin/stable]" : "f0(a1)[origin/stable]"
        try withGraph("r0 - a1(r0) - a2 - a3 - a4<main>\n" + topic) { graph, history in
            let tip = try #require(graph.node(for: history.mockCommit(withName: "f0")))
            let parent = try #require(graph.node(for: history.mockCommit(withName: "a1")))
            let line = try #require(tip.primaryLine)
            line.branch.setValue(nil, forKey: "mainLine")
            for case let node as GINode in graph.nodes { node.setValue(0.0, forKey: "x") }
            let bitmap = try compactLineBitmap(line: line, graph: graph) { _ in .red }
            let y = Int(30 + (12 - (tip.layer.y + parent.layer.y) / 2) * 30)
            #expect(try compactPixel(bitmap, x: 35, y: y)[3] == 255)
        }
    }

    @Test("Swift compact strokes carry the last real child's color across dummy waits")
    func swiftCompactRendererWaitingColor() throws {
        try withGraph("r0 - a1(r0) - a2 - a3 - a4 - a5 - a6 - a7 - a8<main>\nf0(r0)<topic>") { graph, history in
            let tip = try #require(graph.node(for: history.mockCommit(withName: "f0")))
            let root = try #require(graph.node(for: history.mockCommit(withName: "r0")))
            let nodes = try #require(tip.primaryLine.nodes as? [GINode])
            let hasWaitingNodes = nodes.contains { $0.isDummy }
            #expect(hasWaitingNodes)
            for case let node as GINode in graph.nodes { node.setValue(0.0, forKey: "x") }
            let bitmap = try compactLineBitmap(line: tip.primaryLine, graph: graph) { $0 === tip ? .red : .blue }
            let waiting = try #require(nodes.dropLast().last)
            let y = Int(30 + (12 - (waiting.layer.y + root.layer.y) / 2) * 30)
            #expect(try compactPixel(bitmap, x: 32, y: y) == [255, 0, 0, 255])
        }
    }

    @Test("Swift compact virtual prefixes use thin dashed strokes")
    func swiftCompactRendererVirtualPrefix() throws {
        try withGraph("r0 - a1(r0)<old> - a2 - a3<main>", virtual: true) { graph, _ in
            let lines = try #require(graph.lines as? [GILine])
            let virtualLine = lines.first { $0.isVirtual }
            let line = try #require(virtualLine)
            let nodes = try #require(line.nodes as? [GINode])
            let first = try #require(nodes.first)
            let real = try #require(nodes.first(where: { !$0.isDummy }))
            for case let node as GINode in graph.nodes { node.setValue(0.0, forKey: "x") }
            let bitmap = try compactLineBitmap(line: line, graph: graph) { _ in .red }
            let top = Int(30 + (12 - first.layer.y) * 30)
            let bottom = Int(30 + (12 - real.layer.y) * 30)
            let alphas = try ((bottom + 1)..<top).map { try compactPixel(bitmap, x: 32, y: $0)[3] }
            #expect(alphas.contains(0) && alphas.contains(255))
            for y in (bottom + 1)..<top { #expect(try compactPixel(bitmap, x: 35, y: y)[3] == 0) }
        }
    }

    @Test("Swift compact titles combine upstreams, suppress duplicates and retain tags", arguments: [false, true])
    func swiftCompactTitleReferences(linked: Bool) throws {
        try withGraph("a0 - a1<main>[origin/main]{v1}", virtual: true) { graph, history in
            let local = try #require(history.historyLocalBranch(withName: "main"))
            let remote = try #require(history.historyRemoteBranch(withName: "origin/main"))
            if linked { local.setValue(remote, forKey: "upstream") }
            let branch = try #require((graph.branches as? [GIBranch])?.first)
            let title = GICompactBranchTitles.title(for: branch, color: .red)
            #expect(title.string == (linked ? "main → origin/main\n[v1]\n" : "main\norigin/main\n[v1]\n"))
            let mainColor = try #require(title.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)
            #expect(mainColor == NSColor.labelColor)
            if linked {
                let prefix = (title.string as NSString).range(of: "origin/")
                let prefixColor = try #require(title.attribute(.foregroundColor, at: prefix.location, effectiveRange: nil) as? NSColor)
                #expect(prefixColor != mainColor)
            }
        }
    }

    @Test("Swift compact title attributes use UTF16 reference ranges")
    func swiftCompactTitleUnicodeRanges() throws {
        let name = "feature/🌿-café"
        try withGraph("a0 - a1<\(name)>{版本}", virtual: true) { graph, _ in
            let branch = try #require((graph.branches as? [GIBranch])?.first)
            let title = GICompactBranchTitles.title(for: branch, color: .blue)
            #expect(title.string == "\(name)\n[版本]\n")
            let range = (title.string as NSString).range(of: name)
            for index in range.location..<NSMaxRange(range) {
                let color = try #require(title.attribute(.foregroundColor, at: index, effectiveRange: nil) as? NSColor)
                #expect(color == NSColor.labelColor)
            }
            let bracket = (title.string as NSString).range(of: "[")
            let bracketColor = try #require(title.attribute(.foregroundColor, at: bracket.location, effectiveRange: nil) as? NSColor)
            #expect(bracketColor != NSColor.labelColor)
        }
    }

    @Test("Swift compact title measurement follows translated tip coordinates")
    func swiftCompactTitleMeasurementTranslation() throws {
        try withGraph("a0 - a1<topic>") { graph, _ in
            let branches = try #require(graph.branches as? [GIBranch])
            let tip = try #require(branches.first?.tipNode)
            let original = GICompactBranchTitles.size(for: branches)
            tip.setValue(tip.x + 3, forKey: "x")
            let translated = GICompactBranchTitles.size(for: branches)
            #expect(abs(translated.width - original.width - 90) < 0.000001)
            #expect(abs(translated.height - original.height) < 0.000001)
            #expect(GICompactBranchTitles.size(for: []) == .zero)
        }
    }

    @Test("Swift compact titles omit branches without references")
    func swiftCompactTitleEmptyReferences() {
        let branch = GIBranch()
        #expect(GICompactBranchTitles.title(for: branch, color: .red).length == 0)
        #expect(GICompactBranchTitles.size(for: [branch]) == .zero)
    }

    @Test("Swift compact color application preserves every node and line", arguments: [
        "a0 - a1 - a2<main>",
        "r0 - a1(r0) - a2 - a3<main>\nf0(r0) - f1\nm1(a3,f1)<topic>",
        "r0 - a1(r0)<old> - a2 - a3<main>\nf0(r0)[origin/topic]"
    ])
    func swiftCompactColorApplicationParity(notation: String) throws {
        try withGraph(notation, virtual: true) { graph, _ in
            let nodes = try #require(graph.nodes as? [GINode])
            let lines = try #require(graph.lines as? [GILine])
            let branches = try #require(graph.branches as? [GIBranch])
            let owners = try #require(graph.value(forKey: "compactCommitBranches") as? [NSNumber: GIBranch])
            var nodeColors: [GINode: NSColor?] = [:]
            var lineColors: [GILine: NSColor?] = [:]
            let setNodeColor: (GINode, NSColor?) -> Void = { nodeColors.updateValue($1, forKey: $0) }
            let setLineColor: (GILine, NSColor?) -> Void = { lineColors.updateValue($1, forKey: $0) }
            GICompactBranchColors.apply(nodes: nodes, lines: lines, branches: branches, owningBranches: owners,
                                        palette: NSColor.gitUpGraphAlternatingBranchColors,
                                        setNodeColor: setNodeColor, setLineColor: setLineColor)
            #expect(nodeColors.count == nodes.count)
            #expect(lineColors.count == lines.count)
            for node in nodes {
                let actual = try #require(nodeColors[node])
                #expect(actual == (node.value(forKey: "color") as? NSColor))
            }
            for line in lines {
                let actual = try #require(lineColors[line])
                #expect(actual == (line.value(forKey: "color") as? NSColor))
            }
        }
    }

    @Test("Swift compact view metrics reserve graph and title extents")
    func swiftCompactViewMetricsExtents() {
        let empty = GICompactViewMetrics(nodes: [], graphSize: .zero, titleSize: .zero)
        #expect(abs(empty.horizontalInset - 24) < 0.000001)
        #expect(empty.minimumSize == CGSize(width: 454, height: 42))
        let titles = GICompactViewMetrics(nodes: [], graphSize: CGSize(width: 2, height: 5), titleSize: CGSize(width: 1000, height: 200))
        #expect(titles.minimumSize == CGSize(width: 1036, height: 392))
        let graph = GICompactViewMetrics(nodes: [], graphSize: CGSize(width: 20, height: 5), titleSize: CGSize(width: 10, height: 20))
        #expect(graph.minimumSize == CGSize(width: 1054, height: 212))
    }

    @Test("Swift compact view size is invariant under horizontal grid translation")
    func swiftCompactViewMetricsTranslation() throws {
        try withGraph("r0 - a1(r0) - a2<main>\nf0(r0)<topic>") { graph, _ in
            let nodes = try #require(graph.nodes as? [GINode])
            let branches = try #require(graph.branches as? [GIBranch])
            let titleSize = GICompactBranchTitles.size(for: branches)
            let original = GICompactViewMetrics(nodes: nodes, graphSize: graph.size, titleSize: titleSize)
            for node in nodes { node.setValue(node.x - 20, forKey: "x") }
            let translated = GICompactViewMetrics(nodes: nodes, graphSize: CGSize(width: graph.size.width - 20, height: graph.size.height),
                                                 titleSize: CGSize(width: titleSize.width - 600, height: titleSize.height))
            #expect(abs(translated.horizontalInset - original.horizontalInset - 600) < 0.000001)
            #expect(abs(translated.minimumSize.width - original.minimumSize.width) < 0.000001)
            #expect(abs(translated.minimumSize.height - original.minimumSize.height) < 0.000001)
        }
    }

    private func sideGroups(for graph: GIGraph) throws -> GICompactSideGroups {
        let branches = try #require(graph.branches as? [GIBranch])
        let ranking = GICompactBranchRanking(branches: branches)
        let selection = GICompactBranchSelection(rankedBranches: ranking.rankedBranches)
        let ownership = GICompactBranchOwnership(trunkBranches: selection.trunkBranches, lengths: ranking.lengths)
        let tips = GICompactTipClassification(rankedBranches: ranking.rankedBranches, owningBranches: ownership.owningBranches)
        return GICompactSideGroups(ranking: ranking, selection: selection, ownership: ownership, tips: tips)
    }

    @Test("Swift layout retries crowded corridors without changing final geometry")
    func swiftLayoutCoordinatorRetriesCrowdedCorridors() throws {
        var notation = "r0 - s1(r0)"
        for index in 2...50 { notation += " - s\(index)" }
        notation += "<stable>\nd0(r0)\n"
        for index in 1...32 { notation += "m\(index)(d0,s\(index))\n" }
        notation += "d1(d0," + (1...32).map { "m\($0)" }.joined(separator: ",") + ")<develop>"
        try withGraph(notation) { graph, _ in
            let nodes = try #require(graph.nodes as? [GINode])
            let layers = try #require(graph.layers as? [GILayer])
            let lines = try #require(graph.lines as? [GILine])
            let branches = try #require(graph.branches as? [GIBranch])
            let mutation = try #require(graph as? any GICompactLayoutMutation)
            let expectedNodes = nodes.map { $0.x }
            let expectedLines = lines.map { $0.x }
            let expectedSize = graph.size
            #expect(GICompactLayout.compute(nodes: nodes, layers: layers, lines: lines, branches: branches, spacing: 4, mutation: mutation) == nil)
            let result = GICompactLayout.compute(nodes: nodes, layers: layers, lines: lines, branches: branches, mutation: mutation)
            #expect(nodes.map { $0.x } == expectedNodes)
            #expect(lines.map { $0.x } == expectedLines)
            #expect(result.size == expectedSize && result.orderedBranches == branches)
        }
    }

    @Test("Swift empty layout leaves existing graph coordinates untouched")
    func swiftLayoutCoordinatorPreservesEmptyInput() throws {
        try withGraph("a0<main>", compact: false) { graph, _ in
            let node = try #require((graph.nodes as? [GINode])?.first)
            let original = node.x
            let mutation = try #require(graph as? any GICompactLayoutMutation)
            let result = GICompactLayout.compute(nodes: [], layers: [], lines: [], branches: [], mutation: mutation)
            #expect(result.size == .zero)
            #expect(result.owningBranches.isEmpty && result.orderedBranches.isEmpty)
            #expect(abs(node.x - original) < 0.000001)
        }
    }

    @Test("Swift layout coordinator preserves complete graph geometry", arguments: [
        "a0 - a1 - a2<main>",
        "a0 - a1 - a2 - a3 - a4 - a5 - a6<main>\nf0(a1) - f1 - f2[origin/topic]\ng0(a2) - g1[origin/other]",
        "r0 - a1(r0) - a2 - a3 - a4 - a5 - a6 - a7 - a8 - a9 - a10<main>\nf0(r0) - f1 - f2 - f3\nm0(a9,f3)\nm1(a10,f3,m0)<topic>\ng0(r0)<outer>"
    ])
    func swiftLayoutCoordinatorPreservesGeometry(notation: String) throws {
        try withGraph(notation, virtual: true) { graph, _ in
            let nodes = try #require(graph.nodes as? [GINode])
            let layers = try #require(graph.layers as? [GILayer])
            let lines = try #require(graph.lines as? [GILine])
            let branches = try #require(graph.branches as? [GIBranch])
            let originalNodes = nodes.map { $0.x }
            let originalLines = lines.map { $0.x }
            let originalSize = graph.size
            // Column baselines from the original coordinator, with half-height
            // bend spacing reflected in the crowded fixture’s height.
            let expectedNodes: [CGFloat]
            let expectedLines: [CGFloat]
            let expectedSize: CGSize
            if notation.hasPrefix("r0") {
                expectedNodes = [4, 2, 1, 4, 2, 3, 1, 4, 2, 3, 4, 2, 3, 4, 2, 3, 4, 2, 3, 4, 2, 3, 4, 2, 3, 4, 2, 3, 4, 2, 3, 4, 2, 3, 2]
                expectedLines = [4, 2, 1, 3, 1, 0]
                expectedSize = CGSize(width: 4, height: 11)
            } else if notation.contains("origin/topic") {
                expectedNodes = [2, 1, 3, 2, 1, 3, 2, 1, 3, 2, 1, 3, 3, 1, 3, 3]
                expectedLines = [2, 1, 3]
                expectedSize = CGSize(width: 3, height: 6)
            } else {
                expectedNodes = [1, 1, 1]
                expectedLines = [1]
                expectedSize = CGSize(width: 1, height: 2)
            }
            #expect(originalNodes == expectedNodes)
            #expect(originalLines == expectedLines)
            #expect(originalSize == expectedSize)
            let mutation = try #require(graph as? any GICompactLayoutMutation)
            var spacing: UInt = 4
            var result: GICompactLayoutResult?
            while result == nil && spacing <= 256 {
                result = GICompactLayout.compute(nodes: nodes, layers: layers, lines: lines, branches: branches, spacing: spacing, mutation: mutation)
                spacing *= 2
            }
            let layout = try #require(result)
            #expect(nodes.map { $0.x } == originalNodes)
            #expect(lines.map { $0.x } == originalLines)
            #expect(layout.size == originalSize)
            #expect(layout.orderedBranches == branches)
        }
    }

    @Test("Swift column mappings read node and line positions directly")
    func swiftColumnMappingReadsGraphCoordinates() throws {
        try withGraph("a0 - a1 - a2<main>", compact: false) { graph, _ in
            let nodes = try #require(graph.nodes as? [GINode])
            let lines = try #require(graph.lines as? [GILine])
            for node in nodes { node.setValue(2.0, forKey: "x") }
            for line in lines {
                line.setValue(7.0, forKey: "x")
                #expect(abs(line.x - 7) < 0.000001)
            }
            let insertion = GICompactColumnInsertion(insertion: 0, nodes: nodes, lines: lines, paddingColumns: [1])
            #expect(insertion.columns == [1: 2, 2: 3, 7: 8])
            #expect(insertion.paddingColumns == [2])
            let compact = GICompactColumnMapping(nodes: nodes, paddingColumns: [1])
            #expect(compact.columns == [1: 1, 2: 1.5])
        }
    }

    @Test("Swift obstacle construction reads node and layer coordinates")
    func swiftObstacleConstructionPreservesGraphGeometry() throws {
        try withGraph("a0 - a1 - a2<main>", compact: false) { graph, history in
            let top = try #require(graph.node(for: history.mockCommit(withName: "a2")))
            let bottom = try #require(graph.node(for: history.mockCommit(withName: "a0")))
            let line = try #require(top.primaryLine)
            for case let node as GINode in line.nodes { node.setValue(2.0, forKey: "x") }
            #expect(abs(top.layer.y) < 0.000001)
            #expect(abs(bottom.layer.y - 2) < 0.000001)
            let obstacles = GICompactConnectorObstacles()
            obstacles.append(line: line)
            let route = GICompactConnectorRoute(source: CGPoint(x: 0, y: -1), destination: CGPoint(x: 4, y: 3), lane: 3)
            #expect(obstacles.crossings(route: route, excluding: NSObject()) == 1)
            #expect(obstacles.crossings(route: route, excluding: line) == 0)
        }
    }

    @Test("Swift trunk label padding retains ranked order and excludes non-trunks")
    func swiftTrunkLabelPaddingPreservesSelection() throws {
        try withGraph("a0 - a1<main>[origin/main]\nb0 - b1<other>[origin/other]\nc0 - c1<single>", compact: false) { graph, _ in
            let branches = try #require(graph.branches as? [GIBranch])
            let tips = GICompactTipClassification(rankedBranches: branches, owningBranches: [:])
            let multiline = branches.filter { ($0.tipNode.commit?.localBranches?.count ?? 0) + ($0.tipNode.commit?.remoteBranches?.count ?? 0) > 1 }
            #expect(multiline.count == 2)
            let ordered = Array(branches.reversed())
            #expect(tips.paddedTrunks(in: ordered, trunkBranches: Set(branches)) == Array(multiline.reversed()))
            #expect(tips.paddedTrunks(in: ordered, trunkBranches: []) == [])
            let selected = try #require(multiline.first)
            #expect(tips.paddedTrunks(in: ordered, trunkBranches: [selected]) == [selected])
        }
    }

    @Test("Swift projected multiline tips do not reserve padding on their old trunk")
    func swiftTrunkLabelPaddingExcludesProjectedMarkers() throws {
        try withGraph("a0 - a1<older>[origin/older] - a2 - a3<main>", compact: false, virtual: true) { graph, _ in
            let branches = try #require(graph.branches as? [GIBranch])
            let ranking = GICompactBranchRanking(branches: branches)
            let selection = GICompactBranchSelection(rankedBranches: ranking.rankedBranches)
            let ownership = GICompactBranchOwnership(trunkBranches: selection.trunkBranches, lengths: ranking.lengths)
            let tips = GICompactTipClassification(rankedBranches: ranking.rankedBranches, owningBranches: ownership.owningBranches)
            #expect(!tips.projectedTipAnchors.isEmpty && !tips.multilineTipCommits.isEmpty)
            #expect(tips.paddedTrunks(in: branches, trunkBranches: Set(branches)).isEmpty)
        }
    }

    @Test("Swift branch palette selection collects full local and remote names")
    func swiftBranchPalettePreservesReferenceNames() throws {
        try withGraph("a0 - a1<main><alias>[origin/main]{v1}", compact: false) { graph, _ in
            let branch = try #require((graph.branches as? [GIBranch])?.first)
            let expected = GICompactBranchColors.colorIndex(referenceNames: ["refs/heads/main", "refs/heads/alias", "refs/remotes/origin/main"], fallbackSHA: "unused", paletteSize: 7)
            #expect(GICompactBranchColors.paletteIndex(for: branch, paletteSize: 7) == expected)
        }
        try withGraph("a0 - a1{v1}", compact: false) { graph, history in
            let branch = try #require((graph.branches as? [GIBranch])?.first)
            let commit = try #require(history.mockCommit(withName: "a1"))
            let sha = try #require(commit.sha1)
            #expect(GICompactBranchColors.paletteIndex(for: branch, paletteSize: 7) == GICompactBranchColors.colorIndex(referenceNames: [], fallbackSHA: sha, paletteSize: 7))
        }
    }

    @Test("Swift connector colors follow the first real commit after the source")
    func swiftConnectorColorOwnerPreservesFirstRealCommit() throws {
        try withGraph("r0 - a1(r0) - a2\nf0(r0) - f1<topic>\nm1(a2,f1)<main>", compact: false, virtual: true) { graph, history in
            let source = try #require(graph.node(for: history.mockCommit(withName: "m1")))
            let side = try #require(graph.node(for: history.mockCommit(withName: "f1")))
            let line = try #require((graph.lines as? [GILine])?.first {
                !$0.isBranchMainLine && ($0.nodes.first as? GINode) === source && ($0.nodes as? [GINode])?.contains(side) == true
            })
            let branches = try #require(graph.branches as? [GIBranch])
            let main = try #require(branches.first { $0.tipNode.commit === source.commit })
            let topic = try #require(branches.first { $0.tipNode.commit === side.commit })
            let sourceCommit = try #require(source.commit)
            let sideCommit = try #require(side.commit)
            let owners = [NSNumber(value: sourceCommit.autoIncrementID): main, NSNumber(value: sideCommit.autoIncrementID): topic]
            #expect(GICompactBranchColors.connectorOwner(for: line, colorOwners: owners) === topic)
        }
    }

    @Test("Swift local trunk corridors retain asymmetric insertion boundaries")
    func swiftTrunkCorridorPreservesBoundaries() {
        let corridor = GICompactTrunkCorridor(lanes: [11, 5, 8])
        #expect(!corridor.blocksInsertion(at: 5))
        #expect(corridor.blocksInsertion(at: 5.5))
        #expect(corridor.blocksInsertion(at: 11))
        #expect(!corridor.blocksInsertion(at: 11.5))
        corridor.insertColumn(at: 5)
        #expect(!corridor.blocksInsertion(at: 6))
        #expect(corridor.blocksInsertion(at: 6.5))
        #expect(corridor.blocksInsertion(at: 12))
        #expect(!corridor.blocksInsertion(at: 12.5))
        corridor.insertColumn(at: 13)
        #expect(!corridor.blocksInsertion(at: 12.5))
    }

    @Test("Swift empty and single-trunk corridors never block insertion")
    func swiftTrunkCorridorPreservesDegenerateBounds() {
        for lanes: [NSNumber] in [[], [5]] {
            let corridor = GICompactTrunkCorridor(lanes: lanes)
            for lane: CGFloat in [-2, 0, 4.5, 5, 5.5, 20] {
                #expect(!corridor.blocksInsertion(at: lane))
            }
            corridor.insertColumn(at: 0)
            #expect(!corridor.blocksInsertion(at: 6))
        }
    }

    @Test("Swift trunk placement preserves display order and owner lanes", arguments: [false, true])
    func swiftTrunkPlacementPreservesOrder(reverse: Bool) throws {
        try withGraph("a0 - a1 - a2<main>\nb0 - b1<other>", compact: false) { graph, history in
            let branches = try #require(graph.branches as? [GIBranch])
            #expect(branches.count == 2)
            let ordered = reverse ? Array(branches.reversed()) : branches
            let first = try #require(history.mockCommit(withName: "a0"))
            let second = try #require(history.mockCommit(withName: "b0"))
            let seeds = [NSNumber(value: first.autoIncrementID): ordered[0], NSNumber(value: second.autoIncrementID): ordered[1]]
            let placement = GICompactTrunkPlacement(displayBranches: ordered, owningBranches: seeds, satelliteCount: 2, projectedTipCount: 2, spacing: 4)
            #expect(placement.origin == 9 && placement.count == 2)
            #expect(placement.lanes[ordered[0]] == 9 && placement.lanes[ordered[1]] == 13)
            #expect(placement.owners[NSNumber(value: first.autoIncrementID)] == 9)
            #expect(placement.owners[NSNumber(value: second.autoIncrementID)] == 13)
        }
    }

    @Test("Swift trunk placement retains the margin with no branches")
    func swiftTrunkPlacementPreservesEmptyInput() {
        let placement = GICompactTrunkPlacement(displayBranches: [], owningBranches: [:], satelliteCount: 0, projectedTipCount: 0, spacing: 1)
        #expect(placement.origin == 1 && placement.count == 0)
        #expect(placement.lanes.isEmpty && placement.owners.isEmpty)
    }

    @Test("Swift line classification preserves projected precedence and related fan exclusions", arguments: [false, true])
    func swiftLineClassificationPreservesAnchors(related: Bool) throws {
        try withGraph("a0 - a1 - a2<older> - a3 - a4 - a5<newer> - a6 - a7 - a8<main>", compact: false, virtual: true) { graph, history in
            let tip = try #require(history.mockCommit(withName: "a8"))
            let branch = try #require((graph.branches as? [GIBranch])?.first { $0.tipNode.commit === tip })
            let line = try #require(branch.mainLine)
            let anchor = try #require(history.mockCommit(withName: "a2"))
            let projected = try #require(history.mockCommit(withName: "a5"))
            let key = NSNumber(value: tip.autoIncrementID)
            let groups = try sideGroups(for: graph)
            let relatedBranches: Set<GIBranch> = related ? [branch] : []
            let satellite = GICompactLineClassification(line: line, projectedTipAnchors: [:], satelliteAnchors: [key: anchor], multilineTipCommits: [key], relatedSatellites: relatedBranches, grouping: groups)
            #expect(satellite.projectedTipAnchor == nil)
            #expect(satellite.satelliteAnchor === anchor)
            #expect(satellite.ancestorFan == !related)
            #expect(satellite.projectedLabelPadding)
            let marker = GICompactLineClassification(line: line, projectedTipAnchors: [key: projected], satelliteAnchors: [key: anchor], multilineTipCommits: [], relatedSatellites: relatedBranches, grouping: groups)
            #expect(marker.projectedTipAnchor === projected && marker.satelliteAnchor === projected)
            #expect(marker.ancestorFan && !marker.projectedLabelPadding)
        }
    }

    @Test("Swift connector classification ignores branch-only markers and padding")
    func swiftLineClassificationPreservesConnectorRules() throws {
        try withGraph("r0 - a1(r0) - a2\nf0(r0) - f1\nm1(a2,f1)<main>", compact: false) { graph, history in
            let line = try #require((graph.lines as? [GILine])?.first { !$0.isBranchMainLine })
            let tip = try #require((line.nodes.first as? GINode)?.commit)
            let anchor = try #require(history.mockCommit(withName: "r0"))
            let key = NSNumber(value: tip.autoIncrementID)
            let groups = try sideGroups(for: graph)
            let classification = GICompactLineClassification(line: line, projectedTipAnchors: [key: anchor], satelliteAnchors: [key: anchor], multilineTipCommits: [key], relatedSatellites: [], grouping: groups)
            #expect(classification.projectedTipAnchor == nil && classification.satelliteAnchor == nil)
            #expect(!classification.ancestorFan && !classification.projectedLabelPadding)
        }
    }

    @Test("Swift row relaxation preserves bend room and fixed external parents", arguments: [-1.0, 1.0], [2.0, 100.0])
    func swiftRowRelaxationPreservesParentBounds(direction: Double, width: Double) throws {
        let main = "r0 - a1(r0) - a2 - a3 - a4\nf0(r0) - f1 - f2 - f3\nm1(a4,f3)" + (5...20).map { $0 == 5 ? " - a5(m1)" : " - a\($0)" }.joined() + "<main>"
        let other = "d0(r0)" + (1...30).map { " - d\($0)" }.joined() + "<other>"
        try withGraph(main + "\n" + other, compact: false) { graph, history in
            let source = try #require(graph.node(for: history.mockCommit(withName: "m1")))
            let first = try #require(graph.node(for: history.mockCommit(withName: "f3")))
            let root = try #require(graph.node(for: history.mockCommit(withName: "r0")))
            let line = try #require((graph.lines as? [GILine])?.first {
                !$0.isBranchMainLine && ($0.nodes.first as? GINode) === source && ($0.nodes as? [GINode])?.contains(first) == true
            })
            let nodes = try #require(graph.nodes as? [GINode])
            for node in nodes where !node.isDummy {
                node.setValue(0.0, forKey: "x")
            }
            let sourceCommit = try #require(source.commit)
            let firstCommit = try #require(first.commit)
            let rootCommit = try #require(root.commit)
            source.setValue(width * direction, forKey: "x")
            #expect(abs(source.x - width * direction) < 0.000001)
            let originalRow = Int(first.layer.index)
            let plan = GICompactRowRelaxation(nodes: nodes, lines: [line])
            let sourceRow = try #require(plan.minimumRows[NSNumber(value: sourceCommit.autoIncrementID)]).intValue
            let movedRow = try #require(plan.minimumRows[NSNumber(value: firstCommit.autoIncrementID)]).intValue
            let required = Int(GICompactCurve.minimumBendRows(forWidth: width))
            #expect(plan.changed == (required > originalRow - sourceRow))
            #expect(movedRow >= originalRow)
            if width < 100 { #expect(movedRow - sourceRow == required) }
            #expect(plan.minimumRows[NSNumber(value: rootCommit.autoIncrementID)] == NSNumber(value: root.layer.index))
            #expect(first.layer.index == originalRow)
            for node in nodes where !node.isDummy {
                let commit = try #require(node.commit)
                let row = try #require(plan.minimumRows[NSNumber(value: commit.autoIncrementID)]).intValue
                for case let parent as GCHistoryCommit in commit.parents ?? [] {
                    if let parentRow = plan.minimumRows[NSNumber(value: parent.autoIncrementID)] { #expect(row < parentRow.intValue) }
                }
            }
            source.setValue(0.0, forKey: "x")
            let unchanged = GICompactRowRelaxation(nodes: nodes, lines: [line])
            #expect(!unchanged.changed)
        }
    }

    @Test("Swift color ownership follows first parents and preserves seeded owners")
    func swiftColorOwnershipPreservesFirstParents() throws {
        try withGraph("r0 - a1(r0) - a2 - a3\nf0(r0) - f1 - f2<topic>\nm1(a3,f2)<main>", compact: false, virtual: true) { graph, history in
            let main = try #require(graph.node(for: history.mockCommit(withName: "m1")))
            let topic = try #require(graph.node(for: history.mockCommit(withName: "f2")))
            let trunk = try #require(graph.node(for: history.mockCommit(withName: "a1")))
            let fork = try #require(graph.node(for: history.mockCommit(withName: "f0")))
            let branches = try #require(graph.branches as? [GIBranch])
            let mainBranch = try #require(branches.first { $0.tipNode.commit === main.commit })
            let topicBranch = try #require(branches.first { $0.tipNode.commit === topic.commit })
            let mainCommit = try #require(main.commit)
            let topicCommit = try #require(topic.commit)
            let trunkCommit = try #require(trunk.commit)
            let forkCommit = try #require(fork.commit)
            let seeds = [NSNumber(value: trunkCommit.autoIncrementID): mainBranch, NSNumber(value: forkCommit.autoIncrementID): topicBranch]
            let nodes = try #require(graph.nodes as? [GINode])
            for ordered in [nodes, Array(nodes.reversed())] {
                let owners = GICompactBranchColors.colorOwners(nodes: ordered, owningBranches: seeds)
                #expect(owners[NSNumber(value: mainCommit.autoIncrementID)] === mainBranch)
                #expect(owners[NSNumber(value: topicCommit.autoIncrementID)] === topicBranch)
                #expect(owners[NSNumber(value: trunkCommit.autoIncrementID)] === mainBranch)
                #expect(owners[NSNumber(value: forkCommit.autoIncrementID)] === topicBranch)
            }
        }
    }

    @Test("Swift color ownership falls back to the drawing branch and memoizes ancestry")
    func swiftColorOwnershipPreservesFallback() throws {
        try withGraph("a0 - a1 - a2<main>", compact: false) { graph, history in
            let tip = try #require(graph.node(for: history.mockCommit(withName: "a2")))
            let branch = try #require(tip.primaryLine?.branch)
            let owners = GICompactBranchColors.colorOwners(nodes: [tip, tip], owningBranches: [:])
            #expect(owners.count == 3)
            for name in ["a0", "a1", "a2"] {
                let commit = try #require(history.mockCommit(withName: name))
                #expect(owners[NSNumber(value: commit.autoIncrementID)] === branch)
            }
            #expect(GICompactBranchColors.colorOwners(nodes: [], owningBranches: owners) == owners)
        }
    }

    @Test("Swift branch colors retain UTF-16 hashing and unsigned overflow")
    func swiftBranchColorsPreserveHashing() {
        let cases: [(String, UInt)] = [
            ("refs/heads/main", 4), ("refs/remotes/origin/topic", 2),
            ("refs/heads/é", 4), ("refs/heads/😀", 1),
            (String(repeating: "x", count: 100), 1)
        ]
        for (name, expected) in cases {
            #expect(GICompactBranchColors.colorIndex(referenceNames: [name], fallbackSHA: "unused", paletteSize: 7) == expected)
        }
    }

    @Test("Swift branch colors use the first sorted full reference name or SHA")
    func swiftBranchColorsPreserveReferenceSelection() {
        for names in [["refs/remotes/origin/topic", "refs/heads/main"], ["refs/heads/main", "refs/remotes/origin/topic"]] {
            #expect(GICompactBranchColors.colorIndex(referenceNames: names, fallbackSHA: "unused", paletteSize: 7) == 4)
        }
        #expect(GICompactBranchColors.colorIndex(referenceNames: [], fallbackSHA: "abcdef0123456789", paletteSize: 7) == 2)
        #expect(GICompactBranchColors.colorIndex(referenceNames: [], fallbackSHA: "", paletteSize: 7) == 0)
        #expect(GICompactBranchColors.colorIndex(referenceNames: ["refs/heads/main"], fallbackSHA: "unused", paletteSize: 1) == 0)
    }

    @Test("Swift side-path preferences retain endpoint fallback tolerance", arguments: [0.0, 0.0000005, 0.000002, -4.0])
    func swiftSidePathPreferencePreservesEndpointFallback(offset: Double) throws {
        try withGraph("r0 - a1(r0) - a2 - a3\nf0(r0) - f1 - f2\nm1(a3,f2)<main>", compact: false) { graph, history in
            let source = try #require(graph.node(for: history.mockCommit(withName: "m1")))
            let side = try #require(graph.node(for: history.mockCommit(withName: "f2")))
            let line = try #require((graph.lines as? [GILine])?.first {
                !$0.isBranchMainLine && ($0.nodes.first as? GINode) === source && ($0.nodes as? [GINode])?.contains(side) == true
            })
            let attachment = try #require(line.nodes.last as? GINode)
            let sourceCommit = try #require(source.commit)
            let attachmentCommit = try #require(attachment.commit)
            let owners: [NSNumber: NSNumber] = [NSNumber(value: sourceCommit.autoIncrementID): 5, NSNumber(value: attachmentCommit.autoIncrementID): NSNumber(value: 5 + offset)]
            source.setValue(99.0, forKey: "x")
            let preference = GICompactLanePreference(sidePath: line, path: [], owners: owners)
            #expect(preference.sourceLane == 5)
            #expect(preference.spinOff == (abs(offset) < 0.000001))
            if abs(offset) >= 0.000001 {
                #expect(abs(Double(preference.preferredLane) - floor((10 + offset) / 2)) < 0.000001)
            }
            let unowned = GICompactLanePreference(sidePath: line, path: [], owners: [NSNumber(value: attachmentCommit.autoIncrementID): 1])
            #expect(unowned.sourceLane == 99 && unowned.preferredLane == 100 && !unowned.spinOff)
            let sideCommit = try #require(side.commit)
            var incomingOwners = owners
            incomingOwners[NSNumber(value: sideCommit.autoIncrementID)] = 9
            let incoming = GICompactLanePreference(sidePath: line, path: [source], owners: incomingOwners)
            #expect(incoming.preferredLane == 7 && !incoming.spinOff)
        }
    }

    @Test("Swift trunk waits retain initial and preceding real lanes")
    func swiftTrunkWaitsPreserveRealCommitLanes() throws {
        let notation = "r0 - r1 - r2<master>\ns0(r2) - s1<stable>\nd0(r2) - d1 - d2 - d3 - d4<develop>"
        try withGraph(notation, virtual: true) { graph, history in
            let stable = try #require(graph.node(for: history.mockCommit(withName: "s0")))
            let root = try #require(graph.node(for: history.mockCommit(withName: "r2")))
            let line = try #require(stable.primaryLine)
            let nodes = try #require(line.nodes as? [GINode])
            let columns = nodes.map { NSNumber(value: $0.layer.index * 10) }
            for (index, node) in nodes.enumerated() { node.setValue(columns[index], forKey: "x") }
            let stableIndex = try #require(nodes.firstIndex(of: stable))
            let rootIndex = try #require(nodes.firstIndex(of: root))
            let waits = GICompactPathAnalysis.trunkWaitLanes(in: line, initialLane: 99)
            let waiting = nodes.indices.filter { $0 > stableIndex && $0 < rootIndex && nodes[$0].isDummy && nodes[$0].primaryLine === line }
            #expect(!waiting.isEmpty)
            for index in waiting { #expect(waits[NSNumber(value: index)] == columns[stableIndex]) }
            #expect(waits[NSNumber(value: stableIndex)] == nil)
            let firstReal = try #require(nodes.firstIndex { !$0.isDummy })
            let prefix = nodes.indices.filter { $0 < firstReal && nodes[$0].primaryLine === line }
            for index in prefix { #expect(waits[NSNumber(value: index)] == 99) }
        }
    }

    @Test("Swift trunk marker prefixes use their initial lane")
    func swiftTrunkWaitsPreserveInitialLane() throws {
        try withGraph("a0 - a1 - a2<older> - a3 - a4<main>", compact: false, virtual: true) { graph, _ in
            let branches = try #require(graph.branches as? [GIBranch])
            let branch = try #require(branches.first { $0.tipNode.isDummy })
            let line = try #require(branch.mainLine)
            let nodes = try #require(line.nodes as? [GINode])
            for node in nodes { node.setValue(5.0, forKey: "x") }
            let waits = GICompactPathAnalysis.trunkWaitLanes(in: line, initialLane: 99)
            #expect(waits[0] == 99)
        }
    }

    @Test("Swift placement paths exclude owned real commits and stop at satellite attachments")
    func swiftPlacementPathPreservesAttachment() throws {
        try withGraph("a0 - a1 - a2 - a3<main>\nf0(a1) - f1 - f2[origin/topic]", compact: false, virtual: true) { graph, history in
            let tip = try #require(graph.node(for: history.mockCommit(withName: "f2")))
            let middle = try #require(graph.node(for: history.mockCommit(withName: "f1")))
            let older = try #require(graph.node(for: history.mockCommit(withName: "f0")))
            let line = try #require(tip.primaryLine)
            let nodes = try #require(line.nodes as? [GINode])
            let columns = nodes.map { NSNumber(value: $0.layer.index * 10) }
            for (index, node) in nodes.enumerated() { node.setValue(columns[index], forKey: "x") }
            let commit = try #require(middle.commit)
            let regular = GICompactPathPlacement(line: line, owners: [NSNumber(value: commit.autoIncrementID): 0], satellite: false, attachment: nil)
            #expect(regular.path.contains(tip))
            #expect(!regular.path.contains(middle))
            #expect(regular.path.contains(older))
            #expect(regular.sharedWaitLanes.isEmpty)
            let satellite = GICompactPathPlacement(line: line, owners: [:], satellite: true, attachment: middle)
            #expect(satellite.path.contains(tip))
            #expect(!satellite.path.contains(middle) && !satellite.path.contains(older))
        }
    }

    @Test("Swift shared waits follow the preceding real attachment lane")
    func swiftPlacementPathPreservesSharedWaits() throws {
        let notation = "r0 - r1 - r2<master>\ns0(r2) - s1<stable>\nd0(r2) - d1 - d2 - d3 - d4<develop>"
        try withGraph(notation, virtual: true) { graph, history in
            let tip = try #require(graph.node(for: history.mockCommit(withName: "s0")))
            let older = try #require(graph.node(for: history.mockCommit(withName: "r2")))
            let line = try #require(tip.primaryLine)
            let nodes = try #require(line.nodes as? [GINode])
            let columns = nodes.map { NSNumber(value: $0.layer.index * 10) }
            for (index, node) in nodes.enumerated() { node.setValue(columns[index], forKey: "x") }
            let tipIndex = try #require(nodes.firstIndex(of: tip))
            let olderIndex = try #require(nodes.firstIndex(of: older))
            let waiting = nodes.indices.filter { $0 > tipIndex && $0 < olderIndex && nodes[$0].isDummy && nodes[$0].primaryLine === line }
            #expect(!waiting.isEmpty)
            let placement = GICompactPathPlacement(line: line, owners: [:], satellite: true, attachment: tip)
            for index in waiting {
                #expect(placement.sharedWaitLanes[NSNumber(value: index)] == columns[tipIndex])
                #expect(!placement.path.contains(nodes[index]))
            }
        }
    }

    @Test("Swift path reservations include every occupied row regardless of path order")
    func swiftPathReservationIncludesOccupiedRows() throws {
        try withGraph("a0 - a1 - a2 - a3 - a4<main>", compact: false) { graph, history in
            let top = try #require(graph.node(for: history.mockCommit(withName: "a4")))
            let bottom = try #require(graph.node(for: history.mockCommit(withName: "a1")))
            let expected = NSRange(location: Int(top.layer.index), length: Int(bottom.layer.index - top.layer.index + 1))
            for path in [[top, bottom], [bottom, top]] {
                #expect(GICompactPathAnalysis.reservationRange(in: path, spinOff: false, firstRow: 100, lastRow: 200, satellite: false) == expected)
            }
            #expect(GICompactPathAnalysis.reservationRange(in: [top], spinOff: false, firstRow: 100, lastRow: 200, satellite: false) == NSRange(location: Int(top.layer.index), length: 1))
        }
    }

    @Test("Swift spin-off reservations exclude trunk endpoints", arguments: [false, true])
    func swiftPathReservationPreservesEndpoints(satellite: Bool) {
        let expected = satellite ? NSRange(location: 4, length: 5) : NSRange(location: 5, length: 4)
        #expect(GICompactPathAnalysis.reservationRange(in: [], spinOff: true, firstRow: 4, lastRow: 9, satellite: satellite) == expected)
        #expect(GICompactPathAnalysis.reservationRange(in: [], spinOff: true, firstRow: 4, lastRow: 5, satellite: false) == NSRange(location: 5, length: 0))
    }

    @Test("Swift shared attachments prefer the nearest real owned node")
    func swiftSharedAttachmentPreservesPathOrder() throws {
        try withGraph("a0 - a1 - a2 - a3<main>\nf0(a1) - f1 - f2[origin/topic]", compact: false, virtual: true) { graph, history in
            let tip = try #require(graph.node(for: history.mockCommit(withName: "f2")))
            let middle = try #require(graph.node(for: history.mockCommit(withName: "f1")))
            let older = try #require(graph.node(for: history.mockCommit(withName: "f0")))
            let fallback = try #require(graph.node(for: history.mockCommit(withName: "a0")))
            let line = try #require(tip.primaryLine)
            let middleCommit = try #require(middle.commit)
            let olderCommit = try #require(older.commit)
            let owners: [NSNumber: NSNumber] = [NSNumber(value: middleCommit.autoIncrementID): 0, NSNumber(value: olderCommit.autoIncrementID): 2]
            #expect(GICompactPathAnalysis.sharedAttachment(in: line, owners: owners, positionedLines: [], fallback: fallback) === middle)
            #expect(GICompactPathAnalysis.sharedAttachment(in: line, owners: [:], positionedLines: [line], fallback: fallback) === fallback)
            let tipCommit = try #require(tip.commit)
            #expect(GICompactPathAnalysis.sharedAttachment(in: line, owners: [NSNumber(value: tipCommit.autoIncrementID): 0], positionedLines: [], fallback: fallback) === tip)
        }
    }

    @Test("Swift shared attachments use already positioned shared paths before fallback")
    func swiftSharedAttachmentPreservesPositionedPaths() throws {
        try withGraph("a0 - a1 - a2 - a3<main>\nf0(a1) - f1 - f2[origin/topic]", compact: false, virtual: true) { graph, history in
            let tip = try #require(graph.node(for: history.mockCommit(withName: "a3")))
            let shared = try #require(graph.node(for: history.mockCommit(withName: "a1")))
            let fallback = try #require(graph.node(for: history.mockCommit(withName: "a0")))
            #expect(shared.primaryLine !== tip.primaryLine)
            #expect(GICompactPathAnalysis.sharedAttachment(in: tip.primaryLine, owners: [:], positionedLines: [shared.primaryLine], fallback: fallback) === shared)
            #expect(GICompactPathAnalysis.sharedAttachment(in: tip.primaryLine, owners: [:], positionedLines: [], fallback: nil) == nil)
        }
    }

    @Test("Swift obstacles count route segments and exclude their own owner")
    func swiftObstacleStorageCountsCrossings() {
        let obstacles = GICompactConnectorObstacles()
        let own = NSObject()
        let other = NSObject()
        let route = GICompactConnectorRoute(source: CGPoint(x: 2, y: 0), destination: CGPoint(x: 2, y: 6), lane: 2)
        #expect(obstacles.crossings(route: route, excluding: own) == 0)
        obstacles.append(start: CGPoint(x: 0, y: 2), end: CGPoint(x: 4, y: 2), owner: other)
        obstacles.append(start: CGPoint(x: 0, y: 4), end: CGPoint(x: 4, y: 4), owner: own)
        #expect(obstacles.crossings(route: route, excluding: own) == 1)
        #expect(obstacles.crossings(route: route, excluding: NSObject()) == 2)
    }

    @Test("Swift obstacles shift endpoints at the inserted column")
    func swiftObstacleStoragePreservesInsertion() {
        let obstacles = GICompactConnectorObstacles()
        let owner = NSObject()
        let route = GICompactConnectorRoute(source: CGPoint(x: 4.5, y: 0), destination: CGPoint(x: 4.5, y: 6), lane: 4.5)
        obstacles.append(start: CGPoint(x: 0, y: 3), end: CGPoint(x: 4, y: 3), owner: owner)
        #expect(obstacles.crossings(route: route, excluding: NSObject()) == 0)
        obstacles.insertColumn(at: 4)
        #expect(obstacles.crossings(route: route, excluding: NSObject()) == 1)
    }

    @Test("Swift obstacles reroute only matching endpoints strictly inside the row bounds")
    func swiftObstacleStoragePreservesRerouting() {
        let obstacles = GICompactConnectorObstacles()
        let owner = NSObject()
        let other = NSObject()
        let route = GICompactConnectorRoute(source: CGPoint(x: 0, y: 0), destination: CGPoint(x: 4, y: 6), lane: 3)
        obstacles.append(start: CGPoint(x: 0, y: 1), end: CGPoint(x: 0, y: 5), owner: owner)
        obstacles.append(start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: 6), owner: owner)
        obstacles.append(start: CGPoint(x: 0, y: 1), end: CGPoint(x: 0, y: 5), owner: other)
        #expect(obstacles.crossings(route: route, excluding: NSObject()) == 0)
        obstacles.reroute(owner: owner, fromRow: 0, toRow: 6, lane: 2)
        #expect(obstacles.crossings(route: route, excluding: NSObject()) == 1)
        #expect(obstacles.crossings(route: route, excluding: owner) == 0)
    }

    @Test("Swift column insertion shifts lanes at and beyond the insertion", arguments: [-2.0, 0.0, 2.5])
    func swiftColumnInsertionPreservesBoundary(insertion: Double) {
        let before = NSNumber(value: insertion - 0.5)
        let boundary = NSNumber(value: insertion)
        let after = NSNumber(value: insertion + 2)
        let paddingOnly = NSNumber(value: insertion + 0.5)
        let mapping = GICompactColumnInsertion(insertion: insertion, columns: [before, boundary, after], paddingColumns: [before, boundary, paddingOnly])
        #expect(mapping.columns[before] == before)
        #expect(mapping.columns[boundary] == NSNumber(value: insertion + 1))
        #expect(mapping.columns[after] == NSNumber(value: insertion + 3))
        #expect(mapping.paddingColumns == [before, NSNumber(value: insertion + 1), NSNumber(value: insertion + 1.5)])
        #expect(mapping.columns[paddingOnly] == NSNumber(value: insertion + 1.5))
    }

    @Test("Swift column insertion handles empty and repeated insertions")
    func swiftColumnInsertionPreservesRepeatedShifts() {
        let empty = GICompactColumnInsertion(insertion: 0, columns: [], paddingColumns: [])
        #expect(empty.columns.isEmpty && empty.paddingColumns.isEmpty)
        let first = GICompactColumnInsertion(insertion: 1, columns: [0, 1, 2], paddingColumns: [1.5])
        let next = GICompactColumnInsertion(insertion: 2, columns: Set(first.columns.values), paddingColumns: first.paddingColumns)
        #expect(next.columns == [0: 0, 2: 3, 2.5: 3.5, 3: 4])
        #expect(next.paddingColumns == [3.5])
    }

    @Test("Swift merge connector eligibility retains ownership and outside-lane checks", arguments: [-1.0, 1.0])
    func swiftMergeConnectorEligibility(direction: Double) throws {
        let main = "r0 - a1(r0)" + (2...12).map { " - a\($0)" }.joined() + "<main>"
        try withGraph(main + "\nf0(a1) - f1 - f2\nm0(f2,a2)[origin/topic]", compact: false, virtual: true) { graph, history in
            let source = try #require(graph.node(for: history.mockCommit(withName: "m0")))
            let destination = try #require(graph.node(for: history.mockCommit(withName: "a2")))
            let connector = try #require((graph.lines as? [GILine])?.first {
                ($0.nodes.first as? GINode) === source && ($0.nodes as? [GINode])?.contains { $0 === destination } == true
            })
            let nodes = try #require(connector.nodes as? [GINode])
            let end = try #require(nodes.firstIndex { $0 === destination })
            #expect(end >= 2)
            let sourceCommit = try #require(source.commit)
            let destinationCommit = try #require(destination.commit)
            let sourceKey = NSNumber(value: sourceCommit.autoIncrementID)
            let destinationKey = NSNumber(value: destinationCommit.autoIncrementID)
            for node in nodes { node.setValue(6 * direction, forKey: "x") }
            nodes[0].setValue(0.0, forKey: "x")
            nodes[end].setValue(4 * direction, forKey: "x")
            #expect(GICompactPathAnalysis.mergeConnectorEnd(in: connector, owners: [destinationKey: 0]) == NSNumber(value: end))
            #expect(GICompactPathAnalysis.mergeConnectorEnd(in: connector, owners: [:]) == nil)
            #expect(GICompactPathAnalysis.mergeConnectorEnd(in: connector, owners: [destinationKey: 0, sourceKey: 0]) == nil)
            for index in 1..<end { nodes[index].setValue(2 * direction, forKey: "x") }
            #expect(GICompactPathAnalysis.mergeConnectorEnd(in: connector, owners: [destinationKey: 0]) == nil)
        }
    }

    @Test("Swift obstacle grouping coalesces only consecutive vertical segments")
    func swiftObstacleGroupingPreservesSegments() {
        func ranges(_ columns: [NSNumber]) -> [NSRange] {
            GICompactPathAnalysis.obstacleRanges(columns: columns).map(\.rangeValue)
        }
        #expect(ranges([]).isEmpty)
        #expect(ranges([3]).isEmpty)
        #expect(ranges([3, 3]) == [NSRange(location: 0, length: 1)])
        #expect(ranges([3, 3, 3, 4, 4, 4, 3]) == [
            NSRange(location: 0, length: 2), NSRange(location: 2, length: 1),
            NSRange(location: 3, length: 2), NSRange(location: 5, length: 1)
        ])
        #expect(ranges([0, 1, 2]) == [NSRange(location: 0, length: 1), NSRange(location: 1, length: 1)])
    }

    @Test("Swift obstacle grouping retains its start-relative coordinate tolerance")
    func swiftObstacleGroupingPreservesTolerance() {
        let columns: [NSNumber] = [0, 0.0000006, 0.0000012, 0.0000018]
        let ranges = GICompactPathAnalysis.obstacleRanges(columns: columns).map(\.rangeValue)
        #expect(ranges == [NSRange(location: 0, length: 2), NSRange(location: 2, length: 1)])
        let boundary = GICompactPathAnalysis.obstacleRanges(columns: [0, 0.000001, 0.000001]).map(\.rangeValue)
        #expect(boundary == [NSRange(location: 0, length: 1), NSRange(location: 1, length: 1)])
    }

    @Test("Swift connector lane search prefers fewer crossings before shorter departure", arguments: [false, true])
    func swiftConnectorLaneSearchPreservesPriority(reverse: Bool) {
        let source = CGPoint(x: reverse ? 8 : 0, y: 0)
        let destination = CGPoint(x: reverse ? 0 : 8, y: 12)
        var visited: [CGFloat] = []
        let nearest = GICompactPathAnalysis.connectorInsertionLane(from: source, to: destination) { route in
            visited.append(route.departure.x)
            return 0
        }
        #expect(nearest == (reverse ? 8 : 1))
        #expect(visited == [0.5, 1.5, 2.5, 3.5, 4.5, 5.5, 6.5, 7.5])
        let fewerCrossings = GICompactPathAnalysis.connectorInsertionLane(from: source, to: destination) { route in
            abs(route.departure.x - 3.5) < 0.000001 ? 0 : 1
        }
        #expect(fewerCrossings == 4)
    }

    @Test("Swift connector lane search preserves fractional bounds and empty fallback")
    func swiftConnectorLaneSearchPreservesBounds() {
        var visited: [CGFloat] = []
        let lane = GICompactPathAnalysis.connectorInsertionLane(from: CGPoint(x: -1.5, y: 0), to: CGPoint(x: 1.5, y: 5)) { route in
            visited.append(route.departure.x)
            return 0
        }
        #expect(lane == -1)
        #expect(visited == [-1.5, -0.5, 0.5])
        let fallback = GICompactPathAnalysis.connectorInsertionLane(from: CGPoint(x: 0.1, y: 0), to: CGPoint(x: 0.2, y: 1)) { _ in
            Issue.record("An empty candidate range must not score a route")
            return 0
        }
        #expect(fallback == 1)
    }

    @Test("Swift connector routes preserve adjacent bend spans", arguments: [false, true], [2.0, 12.0])
    func swiftConnectorRoutePreservesBends(reverse: Bool, height: Double) throws {
        let source = CGPoint(x: reverse ? 8 : 0, y: 3)
        let destination = CGPoint(x: reverse ? 0 : 8, y: 3 + height)
        let route = GICompactConnectorRoute(source: source, destination: destination, lane: 2.5)
        #expect(route.source == source)
        #expect(route.destination == destination)
        let departure = min(reverse ? 5.5 : 2.5, height / 2)
        let arrival = min(reverse ? 2.5 : 5.5, height / 2)
        #expect(route.departure == CGPoint(x: 2.5, y: 3 + departure))
        #expect(route.arrival == CGPoint(x: 2.5, y: 3 + height - arrival))
    }

    @Test("Swift connector crossings exclude endpoints and collinear overlaps")
    func swiftConnectorCrossingBoundaries() {
        let a = CGPoint(x: 0, y: 0)
        let b = CGPoint(x: 2, y: 2)
        let cases: [(CGPoint, CGPoint, Bool)] = [
            (CGPoint(x: 0, y: 2), CGPoint(x: 2, y: 0), true),
            (CGPoint(x: 2, y: 2), CGPoint(x: 3, y: 0), false),
            (CGPoint(x: 1, y: 1), CGPoint(x: 1, y: 3), false),
            (CGPoint(x: 1, y: 1), CGPoint(x: 3, y: 3), false),
            (CGPoint(x: 3, y: 0), CGPoint(x: 3, y: 2), false),
            (CGPoint(x: 0, y: 3), CGPoint(x: 2, y: 3), false),
            (CGPoint(x: 1, y: 1), CGPoint(x: 1, y: 1), false),
            (CGPoint(x: 1, y: 0.999), CGPoint(x: 1, y: 1.001), false),
            (CGPoint(x: 1, y: 0.99), CGPoint(x: 1, y: 1.01), true)
        ]
        for (c, d, expected) in cases {
            #expect(GICompactPathAnalysis.segmentsCross(from: a, to: b, from: c, to: d) == expected)
            #expect(GICompactPathAnalysis.segmentsCross(from: d, to: c, from: b, to: a) == expected)
            #expect(GICompactPathAnalysis.segmentsCross(from: c, to: d, from: a, to: b) == expected)
        }
    }

    @Test("Swift remote ancestor prefixes retain the two-cell distance threshold", arguments: [-3.0, -2.0, 2.0, 3.0])
    func swiftRemotePrefixPreservesDistance(distance: Double) throws {
        try withGraph("a0 - a1 - a2[origin/older] - a3 - a4<main>", compact: false, virtual: true) { graph, _ in
            let branches = try #require(graph.branches as? [GIBranch])
            let branch = try #require(branches.first { ($0.tipNode?.commit?.localBranches?.count ?? 0) == 0 })
            let nodes = try #require(branch.mainLine.nodes as? [GINode])
            let first = try #require(nodes.first)
            let attachment = try #require(nodes.last)
            #expect(first.isDummy && !attachment.isDummy)
            first.setValue(10 + distance, forKey: "x")
            attachment.setValue(10.0, forKey: "x")
            let expected: NSNumber? = abs(distance) > 2 ? 10 : nil
            #expect(GICompactPathAnalysis.remotePrefixInsertion(for: branch, owners: [:]) == expected)
            let commit = try #require(first.commit)
            #expect(GICompactPathAnalysis.remotePrefixInsertion(for: branch, owners: [NSNumber(value: commit.autoIncrementID): 0]) == nil)
            let local = try #require(branches.first { ($0.tipNode?.commit?.localBranches?.count ?? 0) > 0 })
            #expect(GICompactPathAnalysis.remotePrefixInsertion(for: local, owners: [:]) == nil)
        }
    }

    @Test("Swift column compaction handles empty input")
    func swiftColumnMappingHandlesEmptyInput() {
        #expect(GICompactColumnMapping(nodeColumns: [], paddingColumns: []).columns.isEmpty)
    }

    @Test("Swift column compaction preserves the leading margin", arguments: [-2.0, 0.0, 2.0])
    func swiftColumnMappingPreservesLeadingMargin(first: Double) {
        let mapping = GICompactColumnMapping(nodeColumns: [NSNumber(value: first), NSNumber(value: first + 10)], paddingColumns: [])
        let origin = first > 0 ? 1 : 0
        #expect(mapping.columns[NSNumber(value: first)] == NSNumber(value: origin))
        #expect(mapping.columns[NSNumber(value: first + 10)] == NSNumber(value: origin + 1))
        #expect(mapping.columns[NSNumber(value: first + 5)] == nil)
    }

    @Test("Swift column compaction keeps half-width gaps only for label-only columns")
    func swiftColumnMappingPreservesLabelGaps() {
        let mapping = GICompactColumnMapping(nodeColumns: [3, 5], paddingColumns: [2, 3, 4])
        #expect(mapping.columns == [2: 1, 3: 1.5, 4: 2.5, 5: 3])
    }

    @Test("Swift column compaction orders fractional lanes numerically")
    func swiftColumnMappingPreservesFractionalOrder() {
        let mapping = GICompactColumnMapping(nodeColumns: [0, 0.5, 2, 10], paddingColumns: [1.5])
        #expect(mapping.columns == [0: 0, 0.5: 1, 1.5: 2, 2: 2.5, 10: 3.5])
    }

    @Test("Swift reservations accumulate rows without copying shared tables")
    func swiftReservationsAccumulateRows() throws {
        let reservations = GICompactLaneReservations()
        let table = reservations.occupied
        reservations.reserve(lane: 0, row: 2)
        reservations.reserve(lane: 0, row: 4)
        reservations.reserve(lane: 0, row: 2)
        let rows = try #require(table[0] as? NSIndexSet)
        #expect(rows == NSIndexSet(indexSet: IndexSet([2, 4])))
        #expect(table === reservations.occupied)
        reservations.reserve(lane: 0.5, row: 3)
        #expect((table[0.5] as? NSIndexSet)?.contains(3) == true)
        #expect(table.count == 2)
    }

    @Test("Swift reservations extend only an already occupied lane")
    func swiftReservationsExtendExistingLane() throws {
        let reservations = GICompactLaneReservations()
        reservations.extendExistingLane(3, range: NSRange(location: 5, length: 3))
        #expect(reservations.occupied.count == 0)
        reservations.reserve(lane: 3, row: 1)
        reservations.extendExistingLane(3, range: NSRange(location: 5, length: 3))
        let rows = try #require(reservations.occupied[3] as? NSIndexSet)
        #expect(rows.contains(1))
        #expect(rows.contains(in: NSRange(location: 5, length: 3)))
        #expect(!rows.contains(4))
        #expect(!rows.contains(8))
    }

    @Test("Swift crossing reservations exclude endpoint lanes and include endpoint rows", arguments: [false, true])
    func swiftReservationsPreserveCrossingBounds(reverse: Bool) throws {
        let reservations = GICompactLaneReservations()
        let table = reservations.crossings
        reservations.reserveCrossing(fromLane: reverse ? 4 : 0, fromRow: 5, toLane: reverse ? 0 : 4, toRow: 8)
        #expect(table.count == 3)
        #expect(table[0] == nil && table[4] == nil)
        for column in 1...3 {
            let rows = try #require(table[column] as? NSIndexSet)
            #expect(rows == NSIndexSet(indexesIn: NSRange(location: 5, length: 4)))
        }
        reservations.reserveCrossing(fromLane: 0, fromRow: 10, toLane: 2, toRow: 10)
        #expect((table[1] as? NSIndexSet)?.contains(10) == true)
        #expect(table === reservations.crossings)
    }

    @Test("Swift crossing reservations preserve fractional lane boundaries")
    func swiftReservationsHandleFractionalLanes() throws {
        let reservations = GICompactLaneReservations()
        reservations.reserveCrossing(fromLane: -0.5, fromRow: 0, toLane: 1.5, toRow: 2)
        #expect(reservations.crossings.count == 2)
        #expect((reservations.crossings[0] as? NSIndexSet)?.count == 3)
        #expect((reservations.crossings[1] as? NSIndexSet)?.count == 3)
        reservations.reserveCrossing(fromLane: 7, fromRow: 3, toLane: 7, toRow: 8)
        #expect(reservations.crossings.count == 2)
    }

    private func laneSearch(_ preference: GICompactLanePreference, fan: Bool = false, trunks: UInt = 0, origin: CGFloat = 5, spacing: UInt = 4) -> GICompactLaneSearch {
        GICompactLaneSearch(preference: preference, ancestorFan: fan, trunkOrigin: origin, trunkCount: trunks, spacing: spacing)
    }

    @Test("Swift lane search visits nearest candidates in their existing order", arguments: [false, true])
    func swiftLaneSearchPreservesCandidateOrder(blockLeft: Bool) {
        let range = NSRange(location: 10, length: 3)
        let occupied: NSDictionary = blockLeft ? [4: NSIndexSet(index: 11)] : [:]
        let search = laneSearch(GICompactLanePreference(sourceLane: 5, owned: true, incomingLane: nil))
        #expect(search.findLane(in: range, occupied: occupied, crossings: [:], projectedTip: false, projectedLabelPadding: false, titleRow: 10, siblingRoom: nil, excludeTrunks: false) == (blockLeft ? 6 : 4))
    }

    @Test("Swift lane search distinguishes occupied rows from unrelated rows", arguments: [false, true])
    func swiftLaneSearchRespectsRowRanges(overlaps: Bool) {
        let search = laneSearch(GICompactLanePreference(initialLane: 5))
        let occupied: NSDictionary = [5: NSIndexSet(index: overlaps ? 11 : 13)]
        #expect(search.findLane(in: NSRange(location: 10, length: 3), occupied: occupied, crossings: [:], projectedTip: false, projectedLabelPadding: false, titleRow: 10, siblingRoom: nil, excludeTrunks: false) == (overlaps ? 6 : 5))
    }

    @Test("Swift lane search reserves trunk columns even in empty rows")
    func swiftLaneSearchExcludesPermanentTrunks() {
        let search = laneSearch(GICompactLanePreference(initialLane: 5), trunks: 2)
        #expect(search.findLane(in: NSRange(location: 10, length: 3), occupied: [:], crossings: [:], projectedTip: false, projectedLabelPadding: false, titleRow: 10, siblingRoom: nil, excludeTrunks: true) == 6)
    }

    @Test("A full satellite corridor terminates after relaxing side room")
    func fullSatelliteCorridor() {
        let preference = GICompactLanePreference(satelliteSourceLane: 2, trunkLane: 2, trunkOrigin: 2,
                                                ancestorFan: false, projectedLabelPadding: false, incomingLane: nil)
        let search = GICompactLaneSearch(preference: preference, ancestorFan: false, trunkOrigin: 2, trunkCount: 1, spacing: 4)
        let rows = NSIndexSet(index: 10)
        #expect(search.findLane(in: NSRange(location: 10, length: 1), occupied: [0: rows, 1: rows], crossings: [:],
                                projectedTip: false, projectedLabelPadding: false, titleRow: 10, siblingRoom: nil, excludeTrunks: true) == nil)
    }

    @Test("Swift lane search requests spacing retry for a full integration corridor")
    func swiftLaneSearchRetriesFullCorridor() {
        let search = laneSearch(GICompactLanePreference(sourceLane: 5, owned: true, incomingLane: 9), trunks: 2)
        let rows = NSIndexSet(index: 10)
        #expect(search.findLane(in: NSRange(location: 10, length: 1), occupied: [6: rows, 7: rows, 8: rows], crossings: [:], projectedTip: false, projectedLabelPadding: false, titleRow: 10, siblingRoom: nil, excludeTrunks: true) == nil)
    }

    @Test("Swift projected tips avoid crossing reservations", arguments: [false, true])
    func swiftLaneSearchRespectsProjectedCrossings(projected: Bool) {
        let search = laneSearch(GICompactLanePreference(initialLane: 5))
        #expect(search.findLane(in: NSRange(location: 10, length: 1), occupied: [:], crossings: [5: NSIndexSet(index: 10)], projectedTip: projected, projectedLabelPadding: false, titleRow: 10, siblingRoom: nil, excludeTrunks: false) == (projected ? 6 : 5))
    }

    @Test("Swift lane search keeps room for labels and sibling tips")
    func swiftLaneSearchPreservesSideRoom() {
        let search = laneSearch(GICompactLanePreference(initialLane: 5))
        #expect(search.findLane(in: NSRange(location: 20, length: 1), occupied: [4: NSIndexSet(index: 10)], crossings: [:], projectedTip: false, projectedLabelPadding: true, titleRow: 10, siblingRoom: nil, excludeTrunks: false) == 6)
        let topic = laneSearch(GICompactLanePreference(sourceLane: 5, owned: true, incomingLane: nil))
        #expect(topic.findLane(in: NSRange(location: 20, length: 1), occupied: [3: NSIndexSet(index: 10)], crossings: [:], projectedTip: false, projectedLabelPadding: false, titleRow: 10, siblingRoom: NSValue(range: NSRange(location: 10, length: 1)), excludeTrunks: false) == 6)
    }

    @Test("Swift lane search permits nested detours only after strict routes are exhausted")
    func swiftLaneSearchFallsBackToNestedRoutes() {
        let search = laneSearch(GICompactLanePreference(sourceLane: 5, owned: true, incomingLane: nil), spacing: 1)
        let rows = NSIndexSet(index: 10)
        #expect(search.findLane(in: NSRange(location: 10, length: 1), occupied: [:], crossings: [4: rows, 6: rows, 3: rows, 7: rows], projectedTip: false, projectedLabelPadding: false, titleRow: 10, siblingRoom: nil, excludeTrunks: false) == 4)
        #expect(search.findLane(in: NSRange(location: 10, length: 1), occupied: [4: rows, 6: rows], crossings: [:], projectedTip: false, projectedLabelPadding: false, titleRow: 10, siblingRoom: nil, excludeTrunks: false) == 3)
    }

    @Test("Swift satellite lane bounds preserve outside placement and ancestor fans", arguments: [false, true], [false, true])
    func swiftSatelliteLaneBoundsPreservePlacement(fan: Bool, padding: Bool) {
        let first = GICompactLanePreference(satelliteSourceLane: 8, trunkLane: 5, trunkOrigin: 5, ancestorFan: fan, projectedLabelPadding: padding, incomingLane: nil)
        #expect(first.preferredLane == 8)
        #expect(first.sourceLane == 8)
        #expect(first.spinOff)
        #expect(first.upperBound == (fan ? 7 : 4))
        #expect(first.lowerBound == (fan && padding ? 1 : 0))
        let later = GICompactLanePreference(satelliteSourceLane: 14, trunkLane: 11, trunkOrigin: 5, ancestorFan: fan, projectedLabelPadding: padding, incomingLane: nil)
        #expect(later.lowerBound == (fan ? (padding ? 1 : 0) : 12))
        #expect(later.upperBound == (fan ? 13 : CGFloat.greatestFiniteMagnitude))
    }

    @Test("Swift remote integrations override satellite fan bounds", arguments: [0.0, 14.0])
    func swiftSatelliteIntegrationUsesTrunkCorridor(incoming: Double) {
        let preference = GICompactLanePreference(satelliteSourceLane: 8, trunkLane: 5, trunkOrigin: 5, ancestorFan: true, projectedLabelPadding: true, incomingLane: NSNumber(value: incoming))
        let incomingLane = CGFloat(incoming)
        #expect(!preference.spinOff)
        #expect(preference.sourceLane == 5)
        #expect(preference.preferredLane == floor((5 + incomingLane) / 2))
        #expect(preference.lowerBound == min(5, incomingLane) + 1)
        #expect(preference.upperBound == max(5, incomingLane) - 1)
    }

    @Test("Swift feature and continuation lanes retain ownership semantics", arguments: [false, true])
    func swiftFeatureLanePreferencePreservesOwnership(owned: Bool) {
        let preference = GICompactLanePreference(sourceLane: 0, owned: owned, incomingLane: nil)
        #expect(preference.sourceLane == 0)
        #expect(preference.preferredLane == (owned ? 0 : 1))
        #expect(preference.spinOff == owned)
        #expect(preference.lowerBound == 0)
        #expect(preference.upperBound == CGFloat.greatestFiniteMagnitude)
        let integration = GICompactLanePreference(sourceLane: 8, owned: owned, incomingLane: 1)
        #expect(!integration.spinOff)
        #expect(integration.preferredLane == 4)
        #expect(integration.lowerBound == 2)
        #expect(integration.upperBound == 7)
    }

    @Test("Swift default lane preference retains its initial lane")
    func swiftDefaultLanePreferencePreservesInitialLane() {
        let preference = GICompactLanePreference(initialLane: 3)
        #expect(preference.preferredLane == 3)
        #expect(preference.sourceLane == 0)
        #expect(!preference.spinOff)
        #expect(preference.lowerBound == 0)
        #expect(preference.upperBound == CGFloat.greatestFiniteMagnitude)
    }

    @Test("Swift path analysis ignores same-lane parents within coordinate tolerance", arguments: [0.0, 0.0000005, 0.000002])
    func swiftPathIncomingLanePreservesTolerance(offset: Double) throws {
        let notation = "a0 - a1\nf0(a0)\ng0(a0)\nm1(a1,f0,g0)<main>"
        try withGraph(notation, compact: false) { graph, history in
            let merge = try #require(graph.node(for: history.mockCommit(withName: "m1")))
            let first = try #require(history.mockCommit(withName: "f0"))
            let second = try #require(history.mockCommit(withName: "g0"))
            let owners: [NSNumber: NSNumber] = [NSNumber(value: first.autoIncrementID): NSNumber(value: 5 + offset), NSNumber(value: second.autoIncrementID): 0]
            let incoming = GICompactPathAnalysis.incomingLane(in: [merge], owners: owners, sourceLane: 5)
            #expect(incoming == (offset < 0.000001 ? 0 : NSNumber(value: 5 + offset)))
            #expect(GICompactPathAnalysis.incomingLane(in: [], owners: owners, sourceLane: 5) == nil)
        }
    }

    @Test("Swift incoming-lane analysis follows path order and ignores first parents")
    func swiftPathIncomingLaneKeepsFirstMatch() throws {
        let notation = "r0 - a1(r0) - a2\nf0(r0)\ng0(r0)\nm0(a1,f0)<older>\nm1(a2,g0)<main>"
        try withGraph(notation, compact: false) { graph, history in
            let first = try #require(graph.node(for: history.mockCommit(withName: "m1")))
            let second = try #require(graph.node(for: history.mockCommit(withName: "m0")))
            let f = try #require(history.mockCommit(withName: "f0"))
            let g = try #require(history.mockCommit(withName: "g0"))
            let a = try #require(history.mockCommit(withName: "a2"))
            let owners: [NSNumber: NSNumber] = [NSNumber(value: f.autoIncrementID): 3, NSNumber(value: g.autoIncrementID): 7, NSNumber(value: a.autoIncrementID): 9]
            #expect(GICompactPathAnalysis.incomingLane(in: [first, second], owners: owners, sourceLane: 1) == 7)
            #expect(GICompactPathAnalysis.incomingLane(in: [second, first], owners: owners, sourceLane: 1) == 3)
            #expect(GICompactPathAnalysis.incomingLane(in: [first], owners: [:], sourceLane: 1) == nil)
        }
    }

    @Test("Swift path analysis reserves sibling space only above a shared fork", arguments: [false, true])
    func swiftPathSiblingRoomPreservesForkRange(includeAnchor: Bool) throws {
        let notation = "a0 - a1 - a2<main>\nf0(a1) - f1 - f2[origin/alpha]\ng0(f0)[origin/beta]"
        try withGraph(notation, compact: false, virtual: true) { graph, history in
            let tip = try #require(graph.node(for: history.mockCommit(withName: "f2")))
            let middle = try #require(graph.node(for: history.mockCommit(withName: "f1")))
            let fork = try #require(graph.node(for: history.mockCommit(withName: "f0")))
            let commit = try #require(fork.commit)
            let anchors: [NSNumber: GCHistoryCommit] = includeAnchor ? [NSNumber(value: commit.autoIncrementID): commit] : [:]
            let room = GICompactPathAnalysis.siblingRoom(in: [tip, middle, fork], tipNode: tip, satelliteAnchors: anchors)
            if includeAnchor {
                let range = try #require(room).rangeValue
                #expect(range.location == tip.layer.index)
                #expect(range.length == fork.layer.index - tip.layer.index)
            } else {
                #expect(room == nil)
            }
            #expect(GICompactPathAnalysis.siblingRoom(in: [fork], tipNode: fork, satelliteAnchors: anchors) == nil)
        }
    }

    @Test("Swift line ordering handles an empty graph")
    func swiftLineOrderingHandlesEmptyInput() {
        let ranking = GICompactBranchRanking(branches: [])
        let selection = GICompactBranchSelection(rankedBranches: [])
        let ownership = GICompactBranchOwnership(trunkBranches: [], lengths: [:])
        let tips = GICompactTipClassification(rankedBranches: [], owningBranches: [:])
        let groups = GICompactSideGroups(ranking: ranking, selection: selection, ownership: ownership, tips: tips)
        #expect(groups.orderedLines([], owners: [:]).isEmpty)
    }

    @Test("Swift line ordering reserves feature paths before integrations", arguments: [0, 1])
    func swiftLineOrderingPlacesFeaturesFirst(source: Int) throws {
        let notation = "a0 - a1 - a2 - a3\nf0(a1) - f1\ng0(a2) - g1\nm1(a3,f1,g1)<main>"
        try withGraph(notation, compact: false) { graph, history in
            let groups = try sideGroups(for: graph)
            let paths = try #require(graph.lines as? [GILine]).filter { !$0.isBranchMainLine }
            let fork = try #require(history.mockCommit(withName: "a1"))
            let otherFork = try #require(history.mockCommit(withName: "a2"))
            let merge = try #require(history.mockCommit(withName: "m1"))
            let feature = try #require(paths.first { ($0.nodes.last as? GINode)?.commit == fork })
            let integration = try #require(paths.first { ($0.nodes.last as? GINode)?.commit == otherFork })
            let owners: [NSNumber: NSNumber] = [NSNumber(value: merge.autoIncrementID): NSNumber(value: source), NSNumber(value: fork.autoIncrementID): NSNumber(value: source), NSNumber(value: otherFork.autoIncrementID): NSNumber(value: source + 1)]
            let ordered = groups.orderedLines([integration, feature], owners: owners)
            #expect(Array(ordered.suffix(2)) == [feature, integration])
        }
    }

    @Test("Nested side paths reserve inner lanes before enclosing paths")
    func nestedSidePathsPlaceInnerFirst() throws {
        let notation = "a0 - a1 - a2 - a3 - a4 - a5 - a6\nf0(a0)\ng0(a3)\nm0(a6,g0) - a7(m0) - a8 - a9 - a10\nm1(a10,f0)<main>"
        try withGraph(notation, compact: false) { graph, history in
            let groups = try sideGroups(for: graph)
            let paths = try #require(graph.lines as? [GILine]).filter { !$0.isBranchMainLine }
            let a0 = try #require(history.mockCommit(withName: "a0"))
            let a3 = try #require(history.mockCommit(withName: "a3"))
            let outer = try #require(paths.first { ($0.nodes.last as? GINode)?.commit == a0 })
            let inner = try #require(paths.first { ($0.nodes.last as? GINode)?.commit == a3 })
            let owners: [NSNumber: NSNumber] = Dictionary(uniqueKeysWithValues: [outer, inner].flatMap { line in
                [line.nodes.first as? GINode, line.nodes.last as? GINode].compactMap { $0?.commit }.map {
                    (NSNumber(value: $0.autoIncrementID), NSNumber(value: 0))
                }
            })
            let ordered = groups.orderedLines([outer, inner], owners: owners)
            let innerIndex = try #require(ordered.firstIndex(of: inner))
            let outerIndex = try #require(ordered.firstIndex(of: outer))
            #expect(innerIndex < outerIndex)
        }
    }

    @Test("Enclosing side paths leave nested bends clear", arguments: [-1.0, 1.0])
    func nestedSidePathsAvoidCrossings(direction: Double) throws {
        let notation = "a0 - a1 - a2 - a3 - a4 - a5 - a6\nf0(a0)\ng0(a3)\nm0(a6,g0) - a7(m0) - a8 - a9 - a10\nm1(a10,f0)<main>"
        try withGraph(notation) { graph, history in
            let a0 = try #require(history.mockCommit(withName: "a0"))
            let a3 = try #require(history.mockCommit(withName: "a3"))
            let paths = try #require(graph.lines as? [GILine]).filter { !$0.isBranchMainLine }
            let outer = try #require(paths.first { ($0.nodes.last as? GINode)?.commit == a0 })
            let inner = try #require(paths.first { ($0.nodes.last as? GINode)?.commit == a3 })
            for case let node as GINode in graph.nodes { node.setValue(node.x * direction, forKey: "x") }
            let planner = GICompactCurvePlanner(graph: graph)
            func curves(_ line: GILine) throws -> [GICompactCurve] {
                let nodes = try #require(line.nodes as? [GINode])
                return planner.spans(for: line).map { planner.curve(nodes: nodes, span: $0.rangeValue) }
            }
            for a in try curves(outer) {
                for b in try curves(inner) { #expect(!a.intersects(b)) }
            }
        }
    }

    @Test("Swift integration continuations precede projected markers")
    func swiftLineOrderingKeepsIntegrationPrefixesTogether() throws {
        let notation = "a0 - a1 - a2<marker> - a3\nb0(a0) - b1 - b2<other>\nf0(a1) - f1\ni0(b2,f1)\nm1(a3,i0)<main>"
        try withGraph(notation, compact: false, virtual: true) { graph, history in
            let groups = try sideGroups(for: graph)
            let allLines = try #require(graph.lines as? [GILine])
            let paths = allLines.filter { !$0.isBranchMainLine }
            let innerMerge = try #require(history.mockCommit(withName: "i0"))
            let outerMerge = try #require(history.mockCommit(withName: "m1"))
            let attachment = try #require(history.mockCommit(withName: "a0"))
            let continuation = try #require(paths.first { ($0.nodes.first as? GINode)?.commit == innerMerge })
            let integration = try #require((continuation.nodes.first as? GINode)?.primaryLine)
            #expect(paths.contains(integration))
            #expect((integration.nodes.first as? GINode)?.commit == outerMerge)
            #expect((integration.nodes.last as? GINode)?.commit == attachment)
            let owners: [NSNumber: NSNumber] = [NSNumber(value: outerMerge.autoIncrementID): 0, NSNumber(value: attachment.autoIncrementID): 1]
            let ordered = groups.orderedLines(allLines, owners: owners)
            let integrationIndex = try #require(ordered.firstIndex(of: integration))
            let continuationIndex = try #require(ordered.firstIndex(of: continuation))
            let markerCommit = try #require(history.mockCommit(withName: "a2"))
            let branches = try #require(graph.branches as? [GIBranch])
            let marker = try #require(branches.first { $0.tipNode.commit == markerCommit })
            let markerIndex = try #require(ordered.firstIndex(of: marker.mainLine))
            #expect(integrationIndex < continuationIndex)
            #expect(continuationIndex < markerIndex)
        }
    }

    @Test("Swift line ordering places unowned continuations after projected markers")
    func swiftLineOrderingKeepsContinuationsAfterMarkers() throws {
        let notation = "a0 - a1<marker> - a2 - a3\nf0(a1) - f1\nm1(a3,f1)<main>"
        try withGraph(notation, compact: false, virtual: true) { graph, history in
            let groups = try sideGroups(for: graph)
            let allLines = try #require(graph.lines as? [GILine])
            let continuations = allLines.filter { !$0.isBranchMainLine }
            #expect(!continuations.isEmpty)
            let markerCommit = try #require(history.mockCommit(withName: "a1"))
            let branches = try #require(graph.branches as? [GIBranch])
            let marker = try #require(branches.first { $0.tipNode.commit == markerCommit })
            let ordered = groups.orderedLines(allLines, owners: [:])
            let markerIndex = try #require(ordered.firstIndex(of: marker.mainLine))
            for continuation in continuations {
                #expect(try #require(ordered.firstIndex(of: continuation)) > markerIndex)
            }
            #expect(Array(ordered.suffix(continuations.count)) == continuations)
            #expect(Set(ordered).count == ordered.count)
        }
    }

    @Test("Swift ancestor fans include marker bounds and trunk continuations")
    func swiftAncestorFanPreservesBounds() throws {
        try withGraph("a0 - a1 - a2<older> - a3 - a4 - a5<newer> - a6 - a7 - a8<main>", compact: false, virtual: true) { graph, history in
            let groups = try sideGroups(for: graph)
            for (name, expected) in [("a0", false), ("a1", false), ("a2", true), ("a3", true), ("a5", true), ("a6", false), ("a8", true)] {
                let anchor = try #require(history.mockCommit(withName: name))
                #expect(groups.joinsAncestorFan(anchor) == expected)
            }
        }
    }

    @Test("A single ancestor marker includes only the trunk-tip continuation")
    func swiftAncestorFanWithSingleMarker() throws {
        try withGraph("a0 - a1 - a2<older> - a3 - a4<main>", compact: false, virtual: true) { graph, history in
            let groups = try sideGroups(for: graph)
            for (name, expected) in [("a1", false), ("a2", false), ("a3", false), ("a4", true)] {
                let anchor = try #require(history.mockCommit(withName: name))
                #expect(groups.joinsAncestorFan(anchor) == expected)
            }
        }
    }

    @Test("Ancestor fans stay with their owning trunk")
    func swiftAncestorFanKeepsOwnersSeparate() throws {
        let notation = "a0 - a1<older> - a2 - a3<newer> - a4<main>\nb0 - b1 - b2<other>"
        try withGraph(notation, compact: false, virtual: true) { graph, history in
            let groups = try sideGroups(for: graph)
            for name in ["b0", "b1", "b2"] {
                let anchor = try #require(history.mockCommit(withName: name))
                #expect(!groups.joinsAncestorFan(anchor))
            }
        }
    }

    @Test("Swift side grouping handles empty input")
    func swiftSideGroupingHandlesEmptyInput() {
        let ranking = GICompactBranchRanking(branches: [])
        let selection = GICompactBranchSelection(rankedBranches: [])
        let ownership = GICompactBranchOwnership(trunkBranches: [], lengths: [:])
        let tips = GICompactTipClassification(rankedBranches: [], owningBranches: [:])
        let groups = GICompactSideGroups(ranking: ranking, selection: selection, ownership: ownership, tips: tips)
        #expect(groups.sideGroups.isEmpty)
        #expect(groups.relatedSatellites.isEmpty)
    }

    @Test("Swift side grouping keeps exclusive remote ancestry together and orders attachments")
    func swiftSideGroupingPreservesRemoteFamilies() throws {
        let main = "a0 - a1 - a2 - a3<marker> - a4 - a5 - a6 - a7 - a8<main>"
        let remote = "f0(a2) - f1[origin/older] - f2[origin/newer]\ng0(a4) - g1[origin/other]"
        try withGraph(main + "\n" + remote, compact: false, virtual: true) { graph, history in
            let groups = try sideGroups(for: graph)
            let expected = try [["g1"], ["a3"], ["f2", "f1"]].map { names in
                try names.map { try #require(history.mockCommit(withName: $0)) }
            }
            #expect(groups.sideGroups.map { $0.map { $0.tipNode.commit } } == expected)
            let related = Set(groups.relatedSatellites.compactMap { $0.tipNode.commit })
            #expect(related == Set(expected[2]))
        }
    }

    @Test("Swift side grouping does not join paths that share only a trunk attachment")
    func swiftSideGroupingKeepsIndependentPathsSeparate() throws {
        let notation = "a0 - a1 - a2 - a3 - a4<main>\nf0(a2) - f1[origin/alpha]\ng0(a2) - g1[origin/beta]"
        try withGraph(notation, compact: false, virtual: true) { graph, history in
            let groups = try sideGroups(for: graph)
            let alpha = try #require(history.mockCommit(withName: "f1"))
            let beta = try #require(history.mockCommit(withName: "g1"))
            #expect(groups.sideGroups.map { $0.map { $0.tipNode.commit } } == [[alpha], [beta]])
            #expect(groups.relatedSatellites.isEmpty)
        }
    }

    @Test("Swift side grouping breaks equal attachment ties by branch ranking")
    func swiftSideGroupingPreservesRankedTies() throws {
        let notation = "a0 - a1 - a2<marker> - a3 - a4<main>\nf0(a2) - f1[origin/topic]"
        try withGraph(notation, compact: false, virtual: true) { graph, history in
            let groups = try sideGroups(for: graph)
            let topic = try #require(history.mockCommit(withName: "f1"))
            let marker = try #require(history.mockCommit(withName: "a2"))
            #expect(groups.sideGroups.map { $0.map { $0.tipNode.commit } } == [[topic], [marker]])
            #expect(groups.relatedSatellites.isEmpty)
        }
    }

    @Test("Swift tip classification handles empty input")
    func swiftTipClassificationHandlesEmptyInput() {
        let tips = GICompactTipClassification(rankedBranches: [], owningBranches: [:])
        #expect(tips.projectedTipCount == 0)
        #expect(tips.projectedTipAnchors.isEmpty)
        #expect(tips.multilineTipCommits.isEmpty)
    }

    @Test("Swift tip classification projects ancestor refs onto their owning history")
    func swiftTipClassificationPreservesAncestorProjections() throws {
        try withGraph("a0 - a1<older> - a2 - a3<main>", compact: false, virtual: true) { graph, history in
            let branches = try #require(graph.branches as? [GIBranch])
            let ranking = GICompactBranchRanking(branches: branches)
            let selection = GICompactBranchSelection(rankedBranches: ranking.rankedBranches)
            let ownership = GICompactBranchOwnership(trunkBranches: selection.trunkBranches, lengths: ranking.lengths)
            let tips = GICompactTipClassification(rankedBranches: ranking.rankedBranches, owningBranches: ownership.owningBranches)
            let older = try #require(history.mockCommit(withName: "a1"))
            #expect(tips.projectedTipCount == 1)
            #expect(tips.projectedTipAnchors.count == 1)
            #expect(tips.projectedTipAnchors[NSNumber(value: older.autoIncrementID)] === older)
            #expect(tips.multilineTipCommits.isEmpty)
        }
    }

    @Test("Swift tip labels share one row with a displayed upstream")
    func swiftTipClassificationCombinesUpstreamLabels() throws {
        try withGraph("a0 - a1<main>[origin/main]", compact: false, virtual: true) { graph, history in
            let branches = try #require(graph.branches as? [GIBranch])
            let commit = try #require(history.mockCommit(withName: "a1"))
            let key = NSNumber(value: commit.autoIncrementID)
            let separate = GICompactTipClassification(rankedBranches: branches, owningBranches: [:])
            #expect(separate.multilineTipCommits.contains(key))
            let local = try #require(history.historyLocalBranch(withName: "main"))
            let remote = try #require(history.historyRemoteBranch(withName: "origin/main"))
            local.setValue(remote, forKey: "upstream")
            let combined = GICompactTipClassification(rankedBranches: branches, owningBranches: [:])
            #expect(combined.multilineTipCommits.isEmpty)
            #expect(combined.projectedTipCount == 0)
        }
    }

    @Test("Swift tip labels retain a tag row alongside a combined upstream label")
    func swiftTipClassificationRetainsTagRows() throws {
        try withGraph("a0 - a1<main>[origin/main]{v1}", compact: false, virtual: true) { graph, history in
            let branches = try #require(graph.branches as? [GIBranch])
            let local = try #require(history.historyLocalBranch(withName: "main"))
            let remote = try #require(history.historyRemoteBranch(withName: "origin/main"))
            local.setValue(remote, forKey: "upstream")
            let tips = GICompactTipClassification(rankedBranches: branches, owningBranches: [:])
            let commit = try #require(history.mockCommit(withName: "a1"))
            #expect(tips.multilineTipCommits == [NSNumber(value: commit.autoIncrementID)])
        }
    }

    @Test("Swift commit ownership handles empty input")
    func swiftCommitOwnershipHandlesEmptyInput() {
        let ownership = GICompactBranchOwnership(trunkBranches: [], lengths: [:])
        #expect(ownership.owningBranches.isEmpty)
        #expect(ownership.displayBranches.isEmpty)
    }

    @Test("Swift commit ownership keeps shared ancestors on the longest trunk")
    func swiftCommitOwnershipPreservesSharedAncestors() throws {
        try withGraph("a0 - a1 - a2 - a3 - a4<main>\nf0(a1) - f1<topic>", compact: false) { graph, history in
            let branches = try #require(graph.branches as? [GIBranch])
            let ranking = GICompactBranchRanking(branches: branches)
            let selection = GICompactBranchSelection(rankedBranches: ranking.rankedBranches)
            let ownership = GICompactBranchOwnership(trunkBranches: selection.trunkBranches, lengths: ranking.lengths)
            let main = try #require(selection.trunkBranches.first)
            let topic = try #require(selection.trunkBranches.last)
            for name in ["a0", "a1", "a2", "a3", "a4"] {
                let commit = try #require(history.mockCommit(withName: name))
                #expect(ownership.owningBranches[NSNumber(value: commit.autoIncrementID)] === main)
            }
            for name in ["f0", "f1"] {
                let commit = try #require(history.mockCommit(withName: name))
                #expect(ownership.owningBranches[NSNumber(value: commit.autoIncrementID)] === topic)
            }
        }
    }

    @Test("Swift sibling display order follows forks without changing commit ownership")
    func swiftSiblingDisplayOrderPreservesOwnership() throws {
        let main = "r0 - a1(r0)" + (2...8).map { " - a\($0)" }.joined() + "<main>"
        try withGraph(main + "\nf0(a2) - f1 - f2<older>\ng0(a3)<newer>", compact: false) { graph, history in
            let branches = try #require(graph.branches as? [GIBranch])
            let ranking = GICompactBranchRanking(branches: branches)
            let selection = GICompactBranchSelection(rankedBranches: ranking.rankedBranches)
            let ownership = GICompactBranchOwnership(trunkBranches: selection.trunkBranches, lengths: ranking.lengths)
            let expected = try ["a8", "g0", "f2"].map { try #require(history.mockCommit(withName: $0)) }
            #expect(ownership.displayBranches.map { $0.tipNode.commit } == expected)
            let older = try #require(selection.trunkBranches.first { $0.tipNode.commit === expected[2] })
            let commit = try #require(history.mockCommit(withName: "f0"))
            #expect(ownership.owningBranches[NSNumber(value: commit.autoIncrementID)] === older)
        }
    }

    @Test("A nested topic sits beside its fork within a run of linear topics")
    func nestedTopicFollowsFork() throws {
        let notation = "r0 - a1(r0) - a2 - a3<main>\nf0(a1) - f1<feature>\ng0(a1)<other>\nh0(f0)<nested>"
        try withGraph(notation, compact: false) { graph, history in
            let branches = try #require(graph.branches as? [GIBranch])
            let ranked = try ["a3", "f1", "g0", "h0"].map { name in
                let tip = try #require(history.mockCommit(withName: name))
                return try #require(branches.first { $0.tipNode.commit === tip })
            }
            let ownership = GICompactBranchOwnership(trunkBranches: ranked, lengths: [:])
            #expect(ownership.displayBranches == [ranked[0], ranked[1], ranked[3], ranked[2]])
        }
    }

    @Test("Long histories with repeated cross-merges occupy adjacent trunk slots")
    func frequentlyMergedTrunkOrder() throws {
        let notation = "a0 - a1\nb0 - b1\na2(a1,b1)\nb2(b1,a2)\na3(a2,b2) - a4<one>\nb3(b2,a3) - b4<two>\nf0(a1)<feature>\ng0(b1)<other>"
        try withGraph(notation, compact: false) { graph, history in
            let branches = try #require(graph.branches as? [GIBranch])
            let ranked = try ["a4", "f0", "b4", "g0"].map { name in
                let tip = try #require(history.mockCommit(withName: name))
                return try #require(branches.first { $0.tipNode.commit === tip })
            }
            let ownership = GICompactBranchOwnership(trunkBranches: ranked, lengths: [:], groupActiveBranches: true)
            let order = ownership.displayBranches
            let first = try #require(order.firstIndex(of: ranked[0]))
            let second = try #require(order.firstIndex(of: ranked[2]))
            #expect(abs(first - second) == 1)
            #expect(Set(order) == Set(ranked))
        }
    }

    @Test("Independent merge groups keep their forked topics nearby")
    func independentMergeGroupTopics() throws {
        let primary = "a0 - a1\nb0 - b1\na2(a1,b1)\nb2(b1,a2)\na3(a2,b2) - a4<one>\nb3(b2,a3) - b4<two>\nf0(a1)<feature>"
        let secondary = "c0 - c1\nd0 - d1\nc2(c1,d1)\nd2(d1,c2)\nc3(c2,d2) - c4<three>\nd3(d2,c3) - d4<four>\ng0(c1)<topic>"
        try withGraph(primary + "\n" + secondary, compact: false) { graph, history in
            let branches = try #require(graph.branches as? [GIBranch])
            let ranked = try ["a4", "b4", "c4", "d4", "f0", "g0"].map { name in
                let commit = try #require(history.mockCommit(withName: name))
                return try #require(branches.first { $0.tipNode.commit === commit })
            }
            let ordered = GICompactBranchOwnership(trunkBranches: ranked, lengths: [:], groupActiveBranches: true).displayBranches
            for group in [[ranked[0], ranked[1], ranked[4]], [ranked[2], ranked[3], ranked[5]]] {
                let positions = try group.map { branch in try #require(ordered.firstIndex(of: branch)) }
                #expect(abs(positions[0] - positions[1]) == 1)
                #expect(positions.max()! - positions.min()! == 2)
            }
        }
    }

    @Test("Topics of an unpromoted branch follow it outward, newest fork nearest")
    func unpromotedBranchTopicsFollowFork() throws {
        let trunks = "a0 - a1\nb0 - b1\na2(a1,b1)\nb2(b1,a2)\na3(a2,b2) - a4<one>\nb3(b2,a3) - b4<two>"
        let side = "s0(a1) - s1 - s2 - s3<side>\nt0(s1)<older>\nu0(s2)<newer>\nx0<unrelated>"
        try withGraph(trunks + "\n" + side, compact: false) { graph, history in
            let branches = try #require(graph.branches as? [GIBranch])
            // Unrelated history between the topics and their fork in rank order
            // used to scatter them across both outer sides.
            let ranked = try ["a4", "b4", "s3", "x0", "t0", "u0"].map { name in
                let commit = try #require(history.mockCommit(withName: name))
                return try #require(branches.first { $0.tipNode.commit === commit })
            }
            let ordered = GICompactBranchOwnership(trunkBranches: ranked, lengths: [:], groupActiveBranches: true).displayBranches
            let side = try #require(ordered.firstIndex(of: ranked[2]))
            #expect(Array(ordered[side...].prefix(3)) == [ranked[2], ranked[5], ranked[4]])
            #expect(Set(ordered) == Set(ranked))
        }
    }

    @Test("Swift sibling ordering leaves merge paths in their ranked slots")
    func swiftSiblingOrderingPreservesMergeSlots() throws {
        let main = "r0 - a1(r0)" + (2...8).map { " - a\($0)" }.joined() + "<main>"
        let topics = "f0(a1) - f1 - f2 - f3 - f4 - f5<older>\nm0(a4,f5) - m1<integration>\ng0(a5)<newer>"
        try withGraph(main + "\n" + topics, compact: false, virtual: true) { graph, history in
            let branches = try #require(graph.branches as? [GIBranch])
            let ranking = GICompactBranchRanking(branches: branches)
            let selection = GICompactBranchSelection(rankedBranches: ranking.rankedBranches)
            let ownership = GICompactBranchOwnership(trunkBranches: selection.trunkBranches, lengths: ranking.lengths)
            let expected = try ["a8", "g0", "m1", "f5"].map { try #require(history.mockCommit(withName: $0)) }
            #expect(ownership.displayBranches.map { $0.tipNode.commit } == expected)
            #expect(ownership.displayBranches[2] === selection.trunkBranches[2])
        }
    }

    @Test("Swift trunk selection handles empty input")
    func swiftTrunkSelectionHandlesEmptyInput() {
        let selection = GICompactBranchSelection(rankedBranches: [])
        #expect(selection.trunkBranches.isEmpty)
        #expect(selection.satelliteBranches.isEmpty)
        #expect(selection.satelliteAnchors.isEmpty)
    }

    @Test("Swift trunk selection keeps related remote paths beside local trunks")
    func swiftTrunkSelectionPreservesLocalTrunks() throws {
        let notation = "a0 - a1 - a2<main>\nf0(a1) - f1[origin/topic]\nu0 - u1 - u2 - u3[origin/unrelated]"
        try withGraph(notation, compact: false, virtual: true) { graph, history in
            let branches = try #require(graph.branches as? [GIBranch])
            let ranking = GICompactBranchRanking(branches: branches)
            let selection = GICompactBranchSelection(rankedBranches: ranking.rankedBranches)
            let main = try #require(history.mockCommit(withName: "a2"))
            let remote = try #require(history.mockCommit(withName: "f1"))
            let unrelated = try #require(history.mockCommit(withName: "u3"))
            let anchor = try #require(history.mockCommit(withName: "a1"))
            #expect(selection.trunkBranches.map { $0.tipNode.commit } == [unrelated, main])
            #expect(selection.satelliteBranches.map { $0.tipNode.commit } == [remote])
            #expect(selection.satelliteAnchors.count == 1)
            #expect(selection.satelliteAnchors[NSNumber(value: remote.autoIncrementID)] === anchor)
        }
    }

    @Test("Swift remote-only selection keeps independent histories and anchors ancestor tips")
    func swiftTrunkSelectionPreservesRemoteOnlyHistories() throws {
        let notation = "a0 - a1[origin/old] - a2[origin/new]\nb0 - b1[origin/independent]"
        try withGraph(notation, compact: false, virtual: true) { graph, history in
            let branches = try #require(graph.branches as? [GIBranch])
            let ranking = GICompactBranchRanking(branches: branches)
            let selection = GICompactBranchSelection(rankedBranches: ranking.rankedBranches)
            let newest = try #require(history.mockCommit(withName: "a2"))
            let older = try #require(history.mockCommit(withName: "a1"))
            let independent = try #require(history.mockCommit(withName: "b1"))
            #expect(selection.trunkBranches.map { $0.tipNode.commit } == [newest, independent])
            #expect(selection.satelliteBranches.map { $0.tipNode.commit } == [older])
            #expect(selection.satelliteAnchors[NSNumber(value: older.autoIncrementID)] === older)
        }
    }

    @Test("Swift ranking handles an empty branch list")
    func swiftRankingHandlesEmptyInput() {
        let ranking = GICompactBranchRanking(branches: [])
        #expect(ranking.rankedBranches.isEmpty)
        #expect(ranking.lengths.isEmpty)
    }

    @Test("Swift ranking counts only first parents, including roots")
    func swiftRankingCountsFirstParents() throws {
        let notation = "a0 - a1 - a2<main>\nb0 - b1 - b2 - b3 - b4 - b5<side>\nm0(a0,b5)<merge>"
        try withGraph(notation, compact: false, virtual: true) { graph, history in
            let branches = try #require(graph.branches as? [GIBranch])
            let ranking = GICompactBranchRanking(branches: branches)
            for (name, length) in [("a0", 1), ("a2", 3), ("b5", 6), ("m0", 2)] {
                let commit = try #require(history.mockCommit(withName: name))
                #expect(ranking.lengths[NSNumber(value: commit.autoIncrementID)] == NSNumber(value: length))
            }
            let expected = try ["b5", "a2", "m0"].map { try #require(history.mockCommit(withName: $0)) }
            #expect(ranking.rankedBranches.map { $0.tipNode.commit } == expected)
        }
    }

    @Test("Swift ranking breaks equal-length ties by reference name regardless of input order")
    func swiftRankingUsesReferenceNames() throws {
        try withGraph("a0 - a1<zeta>\nb0 - b1<alpha>", compact: false) { graph, history in
            let branches = try #require(graph.branches as? [GIBranch])
            let alpha = try #require(history.mockCommit(withName: "b1"))
            let zeta = try #require(history.mockCommit(withName: "a1"))
            for input in [branches, Array(branches.reversed())] {
                let ranking = GICompactBranchRanking(branches: input)
                #expect(ranking.rankedBranches.map { $0.tipNode.commit } == [alpha, zeta])
            }
        }
    }

    @Test("Shared upstream work branches do not reorder independent trunks")
    func sharedUpstreamPreservesIndependentTrunkOrder() throws {
        let main = "r0 - a1(r0)" + (2...30).map { " - a\($0)" }.joined() + "<main>"
        let secondary = "b0" + (1...10).map { " - b\($0)" }.joined() + "<secondary>[origin/secondary]"
        let topics = "f0(b8) - f1<work-one>\ng0(b5) - g1<work-two>"
        try withGraph(main + "\n" + secondary + "\n" + topics, virtual: true) { _, history in
            let upstream = try #require(history.historyRemoteBranch(withName: "origin/secondary"))
            for name in ["secondary", "work-one", "work-two"] {
                let local = try #require(history.historyLocalBranch(withName: name))
                local.setValue(upstream, forKey: "upstream")
            }
            let graph = try #require(GIGraph(history: history, options: GIGraphOptions(rawValue: 33)))
            #expect(try x("a30", graph, history) < x("b10", graph, history))
        }
    }

    @Test("Merge corridors use the direct parent rather than older shared ancestry", arguments: [-1.0, 1.0])
    func mergeCorridorFollowsDirectParent(direction: Double) throws {
        try withGraph("r0 - a1(r0) - a2 - a3<main>\nf0(r0) - f1<topic>\nm0(a3,f1)<merge>", compact: false) { graph, history in
            let source = try #require(graph.node(for: history.mockCommit(withName: "m0")))
            let destination = try #require(graph.node(for: history.mockCommit(withName: "f1")))
            let root = try #require(graph.node(for: history.mockCommit(withName: "r0")))
            let line = try #require((graph.lines as? [GILine])?.first {
                !$0.isBranchMainLine && ($0.nodes.first as? GINode) === source &&
                ($0.nodes as? [GINode])?.contains(destination) == true
            })
            let owners = Dictionary(uniqueKeysWithValues: [(source, 10.0), (destination, 10 + direction * 8), (root, 10 - direction * 4)].map {
                (NSNumber(value: $0.0.commit.autoIncrementID), NSNumber(value: $0.1))
            })
            let placement = GICompactPathPlacement(line: line, owners: owners, satellite: false, attachment: nil)
            let routeNodes = try #require(line.nodes as? [GINode])
            let destinationIndex = try #require(routeNodes.firstIndex { $0 === destination })
            #expect(placement.path.allSatisfy { node in routeNodes[..<destinationIndex].contains(node) })
            let olderWaits = routeNodes.enumerated().filter { $0.offset > destinationIndex && $0.element.isDummy && $0.element.primaryLine === line }
            #expect(!olderWaits.isEmpty)
            for (index, node) in olderWaits {
                let preceding = try #require(routeNodes[..<index].last { !$0.isDummy })
                #expect(placement.sharedWaitLanes[NSNumber(value: index)] == NSNumber(value: Double(preceding.x)))
                #expect(!placement.path.contains(node))
            }
            let preference = GICompactLanePreference(sidePath: line, path: placement.path, owners: owners)
            #expect(preference.lowerBound > min(10, 10 + direction * 8))
            #expect(preference.upperBound < max(10, 10 + direction * 8))
            #expect(preference.preferredLane > min(10, 10 + direction * 8))
            #expect(preference.preferredLane < max(10, 10 + direction * 8))
        }
    }

    // Synthetic topology from stable-minimal; never reads an external repository.
    private var crossingTrunksNotation: String {
        var paths = ["r0" + (1..<20).map { " - a\($0)" + ($0 == 1 ? "(r0)" : "") + ([2: "<stable>", 3: "<archive0>", 4: "<archive1>", 19: "<develop>"][$0] ?? "") }.joined()]
        for branch in 0..<8 {
            let prefix = ["pa", "pb", "pc", "pd", "pe", "pf", "pg", "ph"][branch]
            let short = ["sa", "sb", "sc", "sd", "se", "sf", "sg", "sh"][branch]
            let length = 22 + branch % 3
            paths.append("\(prefix)0(r0)" + (1..<length).map { " - \(prefix)\($0)" }.joined())
            let shortLength = 10 + branch % 3
            paths.append("\(short)0(r0)" + (1..<shortLength).map { " - \(short)\($0)" }.joined() + "<short\(branch)>")
            paths.append("m\(branch)x0(\(prefix)\(length - 1),\(short)\(shortLength - 1))<parallel\(branch)>")
        }
        return paths.joined(separator: "\n")
    }

    @Test("Scratch merge corridors align without moving anchors", arguments: [-1.0, 1.0])
    func scratchMergeCorridorsAlign(direction: Double) throws {
        try withGraph(crossingTrunksNotation, virtual: true) { graph, _ in
            let nodes = try #require(graph.nodes as? [GINode])
            if direction < 0 {
                for node in nodes { node.setValue(100 - node.x, forKey: "x") }
            }
            let planner = GICompactCurvePlanner(graph: graph)
            var moved = 0
            for case let line as GILine in graph.lines {
                let path = try #require(line.nodes as? [GINode])
                for value in planner.spans(for: line) {
                    let span = value.rangeValue
                    let first = path[span.location], last = path[NSMaxRange(span)]
                    let route = planner.curve(nodes: path, span: span)
                    #expect(route.start == CGPoint(x: first.x, y: first.layer.y))
                    #expect(route.end == CGPoint(x: last.x, y: last.layer.y))
                    for (a, b) in zip(route.segments, route.segments.dropFirst()) { #expect(a.end == b.start) }
                    if abs(route.firstControl.x - route.start.x) < 0.001 && abs(route.secondControl.x - route.end.x) < 0.001,
                       let bend = route.segments.first(where: { abs($0.end.x - $0.start.x) > 0.001 }),
                       route.end.y - bend.end.y > 0.001 {
                        moved += 1
                        let saved = first.layer.y
                        first.layer.setValue(saved - 0.25, forKey: "y")
                        let refreshed = planner.curve(nodes: path, span: span)
                        #expect(abs(refreshed.start.y - first.layer.y) < 0.000001)
                        first.layer.setValue(saved, forKey: "y")
                    }
                }
            }
            #expect(moved > 1)
        }
    }

    @Test("Projected ancestors widen a crowded corridor instead of crossing a trunk")
    func projectedAncestorRetriesBeforeCrossingTrunk() {
        let preference = GICompactLanePreference(satelliteSourceLane: 20, trunkLane: 20, trunkOrigin: 4,
                                                ancestorFan: true, projectedLabelPadding: false, incomingLane: nil)
        let occupied: NSDictionary = [17: NSIndexSet(index: 10), 18: NSIndexSet(index: 10), 19: NSIndexSet(index: 10)]
        let narrow = laneSearch(preference, fan: true, trunks: 5, origin: 4, spacing: 4)
        #expect(narrow.findLane(in: NSRange(location: 10, length: 1), occupied: occupied, crossings: [:],
                               projectedTip: true, projectedLabelPadding: false, titleRow: 10,
                               siblingRoom: nil, excludeTrunks: true) == nil)
        let wider = laneSearch(preference, fan: true, trunks: 3, origin: 4, spacing: 8)
        #expect(wider.findLane(in: NSRange(location: 10, length: 1), occupied: occupied, crossings: [:],
                              projectedTip: true, projectedLabelPadding: false, titleRow: 10,
                              siblingRoom: nil, excludeTrunks: true) == 16)
    }

    @Test("Crossing trunks insert enough blank space for adjacent bends")
    func crossingTrunksHaveBendRoom() throws {
        try withGraph(crossingTrunksNotation, virtual: true) { graph, history in
            let root = try #require(graph.node(for: history.mockCommit(withName: "r0")))
            let lines = try #require(graph.lines as? [GILine])
            let planner = GICompactCurvePlanner(graph: graph)
            var maximumWidth: CGFloat = 1
            for line in lines {
                let nodes = try #require(line.nodes as? [GINode])
                for value in planner.spans(for: line) {
                    let span = value.rangeValue
                    let a = nodes[span.location], b = nodes[NSMaxRange(span)]
                    let width = abs(b.x - a.x)
                    #expect(b.layer.y - a.layer.y + 0.001 >= width * GICompactCurve.optimalBendHeightRatio,
                            "Insufficient room between adjacent route points: \(width) columns")
                    if b === root { maximumWidth = max(maximumWidth, width) }
                }
            }
            #expect(maximumWidth > 2)
            #expect(abs(graph.size.height - root.layer.y) < 0.001)
            for node in graph.nodes as? [GINode] ?? [] {
                for index in 0..<node.parentCount {
                    let parent = try #require(node.parent(at: index))
                    #expect(parent.layer.index == node.layer.index + 1)
                }
            }
        }
    }

    @Test("One-sided parent bends keep their own lane through shared blank rows", arguments: [-1.0, 1.0], [2.0, 6.0, 12.0])
    func oneSidedParentBendKeepsOwnLane(direction: Double, height: Double) throws {
        try withGraph("a0 - a1 - a2 - a3<main>", compact: false) { graph, history in
            let parent = try #require(graph.node(for: history.mockCommit(withName: "a0")))
            let source = try #require(graph.node(for: history.mockCommit(withName: "a1")))
            for case let node as GINode in graph.nodes { node.setValue(10.0, forKey: "x") }
            parent.setValue(10 + direction * 2, forKey: "x")
            parent.layer.setValue(source.layer.y + height, forKey: "y")
            let planner = GICompactCurvePlanner(graph: graph)
            let nodes = try #require(source.primaryLine.nodes as? [GINode])
            let index = try #require(nodes.firstIndex { $0 === source })
            let route = planner.curve(nodes: nodes, span: NSRange(location: index, length: 1))
            #expect(abs(route.firstControl.x - source.x) < 0.001)
            let bends = (route.segments.isEmpty ? [route] : route.segments).filter { abs($0.end.x - $0.start.x) > 0.001 }
            #expect(bends.count == 1)
            let bend = try #require(bends.first)
            #expect(abs(bend.start.x - source.x) < 0.001)
            #expect(abs(bend.end.x - parent.x) < 0.001)
            #expect(abs((bend.end.y - bend.start.y) - 2 * GICompactCurve.optimalBendHeightRatio) < 0.001)
            if height > 2 {
                #expect(abs(route.x(atRow: source.layer.y + (height - 2) / 2) - source.x) < 0.001)
            }
        }
    }

    @Test("Opposite-side fans retain diagonal departures inside blank rows", arguments: [-1.0, 1.0])
    func oppositeSideFanKeepsDiagonalDeparture(direction: Double) throws {
        try withGraph("r0 - a1(r0) - a2<main>\nf0(r0)\nm0(a2,f0) - m1<merge>", compact: false) { graph, history in
            let source = try #require(graph.node(for: history.mockCommit(withName: "m0")))
            let newer = try #require(graph.node(for: history.mockCommit(withName: "m1")))
            let right = try #require(graph.node(for: history.mockCommit(withName: "a2")))
            let left = try #require(graph.node(for: history.mockCommit(withName: "f0")))
            for case let node as GINode in graph.nodes { node.setValue(10 + direction * 2, forKey: "x") }
            source.setValue(10.0, forKey: "x")
            newer.setValue(10.0, forKey: "x")
            left.setValue(10 - direction * 2, forKey: "x")
            right.layer.setValue(source.layer.y + 8, forKey: "y")
            let planner = GICompactCurvePlanner(graph: graph)
            var checked = 0
            for case let line as GILine in graph.lines {
                let nodes = try #require(line.nodes as? [GINode])
                guard let index = nodes.firstIndex(where: { $0 === source }), index + 1 < nodes.count else { continue }
                let route = planner.curve(nodes: nodes, span: NSRange(location: index, length: 1))
                let travel = nodes[index + 1].x - source.x
                if abs(travel) < 0.001 { continue }
                #expect((route.firstControl.x - source.x) * travel > 0)
                checked += 1
            }
            #expect(checked == 2)
        }
    }

    @Test("Resolved bends use adjacent routing points rather than commit dots", arguments: [-1.0, 1.0])
    func waitingConnectionUsesBendRectangle(direction: Double) throws {
        try withGraph("r0 - a1(r0) - a2 - a3 - a4 - a5 - a6 - a7 - a8<main>\nf0(r0)<topic>") { graph, history in
            let child = try #require(graph.node(for: history.mockCommit(withName: "f0")))
            let parent = try #require(graph.node(for: history.mockCommit(withName: "r0")))
            let nodes = try #require(child.primaryLine.nodes as? [GINode])
            for case let node as GINode in graph.nodes { node.setValue(0.0, forKey: "x") }
            for node in nodes { node.setValue(40.0, forKey: "x") }
            parent.setValue(40 + direction * 31, forKey: "x")
            child.layer.setValue(0.0, forKey: "y")
            parent.layer.setValue(26.0, forKey: "y")
            let planner = GICompactCurvePlanner(graph: graph)
            let span = try #require(planner.spans(for: child.primaryLine).last?.rangeValue)
            #expect(nodes[span.location].isDummy)
            let route = planner.curve(nodes: nodes, span: span)
            let local = try #require(route.segments.last)
            #expect(local.start.y > child.layer.y)
            #expect(abs(local.secondControl.x - local.start.x) < 0.000001)
            #expect(abs(local.end.y - local.start.y - 31 * GICompactCurve.optimalBendHeightRatio) < 0.000001)
            // After extra spacing, inspect the final local bend, excluding its
            // resolved vertical wait. No tangent angle is cached by the planner.
            parent.layer.setValue(40.0, forKey: "y")
            let spaced = planner.curve(nodes: nodes, span: span)
            let bend = try #require(spaced.segments.last)
            #expect(abs(bend.end.y - bend.start.y - 31 * GICompactCurve.optimalBendHeightRatio) < 0.000001)
            #expect(abs((bend.end.x - bend.secondControl.x) / (bend.end.y - bend.secondControl.y) - direction / (GICompactCurve.optimalBendHeightRatio * (1 - GICompactCurve.defaultVerticalHandleFraction))) < 0.000001)
        }
    }

    @Test("Compound route clearance includes vertical waits and bend joins", arguments: [2.0, 8.0, 10.0])
    func compoundRouteClearanceIncludesJoins(row: Double) {
        let route = GICompactCurve.route(start: .zero, end: CGPoint(x: 4, y: 12), entryDiagonal: false, exitDiagonal: true)
        let x = route.x(atRow: row)
        let crossing = GICompactCurve(start: CGPoint(x: x - 2, y: row - 0.5), end: CGPoint(x: x + 2, y: row + 0.5), entryDiagonal: false, exitDiagonal: false)
        let separate = GICompactCurve(start: CGPoint(x: 20, y: row - 0.5), end: CGPoint(x: 20, y: row + 0.5), entryDiagonal: false, exitDiagonal: false)
        #expect(route.intersects(crossing))
        #expect(crossing.intersects(route))
        #expect(!route.intersects(separate))
        #expect(!separate.intersects(route))
    }

    @Test("Tall routes keep local bend proportions and endpoint tangents", arguments: [-1.0, 1.0], [0, 1, 2, 3])
    func tallRoutesPreserveLocalHandles(direction: Double, tangents: Int) {
        let start = CGPoint(x: 6, y: 3)
        let end = CGPoint(x: 6 + direction * 4, y: 19)
        let entry = tangents & 1 != 0
        let exit = tangents & 2 != 0
        let route = GICompactCurve.route(start: start, end: end, entryDiagonal: entry, exitDiagonal: exit)
        #expect(route.start == start && route.end == end)
        #expect(route.segments.count == (entry && exit ? 3 : 2))
        for segment in route.segments {
            let height = segment.end.y - segment.start.y
            let width = abs(segment.end.x - segment.start.x)
            if width > 0.001 { #expect(abs(height - width * GICompactCurve.optimalBendHeightRatio) < 0.001) }
            // Each piece has at least one vertical handle, whose length remains
            // the configured fraction of its actual height.
            let firstVertical = abs(segment.firstControl.x - segment.start.x) < 0.001
            let verticalLength = firstVertical ? segment.firstControl.y - segment.start.y : segment.end.y - segment.secondControl.y
            #expect(abs(verticalLength - height * GICompactCurve.defaultVerticalHandleFraction) < 0.001)
        }
        #expect(abs((route.firstControl.x - start.x) / (route.firstControl.y - start.y) - (entry ? direction / (GICompactCurve.optimalBendHeightRatio * (1 - GICompactCurve.defaultVerticalHandleFraction)) : 0)) < 0.001)
        #expect(abs((end.x - route.secondControl.x) / (end.y - route.secondControl.y) - (exit ? direction / (GICompactCurve.optimalBendHeightRatio * (1 - GICompactCurve.defaultVerticalHandleFraction)) : 0)) < 0.001)
        for (a, b) in zip(route.segments, route.segments.dropFirst()) {
            #expect(a.end == b.start)
            #expect(abs(a.end.x - a.secondControl.x) < 0.001)
            #expect(abs(b.firstControl.x - b.start.x) < 0.001)
        }
    }

    @Test("Compact renderer and clearance keep a one-sided bend on its own waiting track")
    func localWaitingTrackIsRendered() throws {
        try withGraph("a0 - a1 - a2<main>", compact: false) { graph, history in
            let root = try #require(graph.node(for: history.mockCommit(withName: "a0")))
            let middle = try #require(graph.node(for: history.mockCommit(withName: "a1")))
            let tip = try #require(graph.node(for: history.mockCommit(withName: "a2")))
            tip.setValue(0.0, forKey: "x")
            middle.setValue(0.0, forKey: "x")
            root.setValue(4.0, forKey: "x")
            root.layer.setValue(12.0, forKey: "y")
            let planner = GICompactCurvePlanner(graph: graph)
            let nodes = try #require(tip.primaryLine.nodes as? [GINode])
            let route = planner.curve(nodes: nodes, span: NSRange(location: 1, length: 1))
            #expect(abs(route.x(atRow: 4) - middle.x) < 0.001)
            let bitmap = try compactLineBitmap(line: tip.primaryLine, graph: graph) { _ in .red }
            #expect(try compactPixel(bitmap, x: 32, y: 270) == [255, 0, 0, 255])
            #expect(try compactPixel(bitmap, x: 92, y: 270)[3] == 0)
        }
    }

    @Test("Narrow bends inside shared blank rows do not reverse", arguments: [-1.0, 1.0])
    func narrowBendsStayMonotoneInSharedRows(direction: Double) throws {
        try withGraph(crossingTrunksNotation, virtual: true) { graph, _ in
            for case let node as GINode in graph.nodes { node.setValue(40 + direction * node.x, forKey: "x") }
            let planner = GICompactCurvePlanner(graph: graph)
            for case let line as GILine in graph.lines {
                let nodes = try #require(line.nodes as? [GINode])
                for value in planner.spans(for: line) {
                    let curve = planner.curve(nodes: nodes, span: value.rangeValue)
                    let delta = curve.end.x - curve.start.x
                    if abs(delta) < 0.001 { continue }
                    let travel: CGFloat = delta < 0 ? -1 : 1
                    var previous = curve.start.x
                    for sample in 1...16 {
                        let row = curve.start.y + (curve.end.y - curve.start.y) * CGFloat(sample) / 16
                        let x = curve.x(atRow: row)
                        #expect(travel * (x - previous) >= -0.001)
                        #expect(x >= min(curve.start.x, curve.end.x) - 0.001)
                        #expect(x <= max(curve.start.x, curve.end.x) + 0.001)
                        previous = x
                    }
                }
            }
        }
    }

    @Test("Viewport focus survives blank rows reserved for bends")
    func viewportFocusSurvivesBendSpacing() throws {
        try withGraph(crossingTrunksNotation, virtual: true) { graph, _ in
            let layers = try #require(graph.layers as? [GILayer])
            let gap = try #require(zip(layers, layers.dropFirst()).first { $0.1.y - $0.0.y > 2 })
            let scroll = NSScrollView(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
            let view = GIGraphView(frame: .zero)
            scroll.documentView = view
            view.graph = graph
            let upper = view.position(for: gap.0)
            let lower = view.position(for: gap.1)
            let middle = (upper + lower) / 2
            scroll.contentView.scroll(to: CGPoint(x: 0, y: middle - scroll.contentView.bounds.height / 2))
            #expect(view.findLayer(atPosition: middle) == nil)
            let focused = try #require(view.focusedNode)
            #expect(focused.layer === gap.0 || focused.layer === gap.1)
            for fraction in [0.25, 0.75] {
                let y = lower + (upper - lower) * fraction
                scroll.contentView.scroll(to: CGPoint(x: 0, y: y - scroll.contentView.bounds.height / 2))
                let nearest = try #require(view.focusedNode)
                #expect(nearest.layer === (fraction < 0.5 ? gap.1 : gap.0))
            }
        }
    }

    @Test("Projected stable marker does not cross unrelated permanent histories")
    func stableMarkerStaysBesideHistory() throws {
        try withGraph(crossingTrunksNotation, virtual: true) { graph, history in
            let reference = try #require(history.historyLocalBranch(withName: "stable"))
            let real = try #require(graph.node(for: reference.tipCommit))
            let branch = try #require((graph.branches as? [GIBranch])?.first { ($0.localBranches as? [GCHistoryLocalBranch] ?? []).contains(reference) })
            let marker = try #require(branch.tipNode)
            let between = (graph.nodes as? [GINode] ?? []).filter {
                !$0.isDummy && $0 !== real && $0.layer === real.layer &&
                $0.x > min(marker.x, real.x) && $0.x < max(marker.x, real.x)
            }
            #expect(between.isEmpty, "Stable projection crosses \(between.count) unrelated histories")
        }
    }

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

    @Test("Adjacent side-branch commits borrow waiting rows without growing the graph")
    func sideBranchCommitsUseWaitingRows() throws {
        let main = "r0 - a1(r0) - a2 - a3 - a4\nf0(r0) - f1 - f2 - f3\nm1(a4,f3)" + (5...20).map { $0 == 5 ? " - a5(m1)" : " - a\($0)" }.joined() + "<main>"
        let other = "d0(r0)" + (1...30).map { " - d\($0)" }.joined() + "<other>"
        try withGraph(main + "\n" + other) { graph, history in
            let merge = try #require(graph.node(for: history.mockCommit(withName: "m1")))
            let tip = try #require(graph.node(for: history.mockCommit(withName: "f3")))
            let root = try #require(graph.node(for: history.mockCommit(withName: "r0")))
            let height = graph.size.height
            let rootRow = root.layer.index
            let mergeRow = merge.layer.index
            merge.setValue(3.0, forKey: "x")
            tip.setValue(1.0, forKey: "x")
            _ = graph.perform(NSSelectorFromString("_relaxCompactCommitRows"))
            let moved = try #require(graph.node(for: history.mockCommit(withName: "f3")))
            let fixedMerge = try #require(graph.node(for: history.mockCommit(withName: "m1")))
            let fixedRoot = try #require(graph.node(for: history.mockCommit(withName: "r0")))
            #expect(moved.layer.index >= fixedMerge.layer.index + UInt(GICompactCurve.minimumBendRows(forWidth: 2)))
            #expect(fixedMerge.layer.index == mergeRow)
            #expect(fixedRoot.layer.index == rootRow)
            #expect(graph.size.height == height)
            let view = GIGraphView(frame: .zero)
            let route = try #require((graph.lines as? [GILine])?.first {
                ($0.nodes.first as? GINode) === fixedMerge && ($0.nodes as? [GINode])?.contains { $0 === moved } == true
            })
            fixedMerge.setValue(102.0, forKey: "x")
            moved.setValue(100.0, forKey: "x")
            for case let node as GINode in route.nodes where node.isDummy { node.setValue(100.0, forKey: "x") }
            view.graph = graph
            let spans = try #require(view.value(forKey: "compactSpans") as? [NSValue: [NSValue]])
            let bend = try #require(spans[NSValue(nonretainedObject: route)]?.first?.rangeValue)
            let routeNodes = try #require(route.nodes as? [GINode])
            #expect(routeNodes[NSMaxRange(bend)].layer.index >= fixedMerge.layer.index + UInt(GICompactCurve.minimumBendRows(forWidth: 2)))

            for case let route as GILine in graph.lines {
                let nodes = try #require(route.nodes as? [GINode])
                for (child, parent) in zip(nodes, nodes.dropFirst()) {
                    #expect(child.layer.index + 1 == parent.layer.index)
                }
            }
        }
    }

    @Test("An older remote marker stays beside its positioned remote path")
    func olderRemoteMarkerFollowsActualAttachment() throws {
        let main = "r0 - a1(r0)<older>" + (2...20).map { $0 == 3 ? " - a3<newer>" : " - a\($0)" }.joined() + "<main>"
        let develop = "d0(r0)" + (1...12).map { " - d\($0)" }.joined() + "<develop>"
        try withGraph(main + "\n" + develop + "\nf0(a2,d2) - f1[origin/old] - f2 - f3[origin/new]", virtual: true) { graph, history in
            let commit = try #require(history.mockCommit(withName: "f1"))
            let marker = try #require((graph.branches as? [GIBranch])?.first { $0.tipNode.commit === commit })
            let tipX = try #require(marker.tipNode.value(forKey: "x") as? Double)
            let pathX = try x("f1", graph, history)
            let trunkX = try x("a20", graph, history)
            #expect(pathX > trunkX)
            #expect(tipX > trunkX)
            #expect(abs(tipX - pathX) <= 2)
        }
    }

    @Test("Multi-row remote path titles reserve half a cell on their left")
    func remotePathTitleReservesPadding() throws {
        let main = "r0 - a1(r0)" + (2...20).map { " - a\($0)" }.joined() + "<main>"
        let topics = "f0(d1) - f1[origin/topic]{version}\ng0(d1) - g1[origin/other]\nh0(d1) - h1[origin/third]"
        let develop = "d0(r0)" + (1...12).map { " - d\($0)" }.joined() + "<develop>"
        try withGraph(main + "\n" + develop + "\n" + topics, virtual: true) { graph, history in
            let commit = try #require(history.mockCommit(withName: "f1"))
            let branch = try #require((graph.branches as? [GIBranch])?.first { $0.tipNode.commit === commit })
            let tipX = try #require(branch.tipNode.value(forKey: "x") as? Double)
            let left = (graph.branches as? [GIBranch])?.compactMap { candidate -> Double? in
                let lane = candidate.tipNode.value(forKey: "x") as? Double
                return lane.flatMap { $0 < tipX ? $0 : nil }
            }.max() ?? 0
            #expect(tipX - left >= 1.5)
        }
    }

    @Test("A remote merge's waiting lane stays inside its direct second-parent corridor", arguments: [-1.0, 1.0])
    func remoteMergeWaitUsesDirectParent(direction: Double) throws {
        let main = "r0 - a1(r0)" + (2...20).map { " - a\($0)" }.joined() + "<main>"
        try withGraph(main + "\nf0(a1) - f1\nm0(f1,a2)[origin/topic]", virtual: true) { graph, history in
            let source = try #require(graph.node(for: history.mockCommit(withName: "m0")))
            let parent = try #require(graph.node(for: history.mockCommit(withName: "a2")))
            let line = try #require((graph.lines as? [GILine])?.first {
                !$0.isBranchMainLine && ($0.nodes.first as? GINode) === source
            })
            let nodes = try #require(line.nodes as? [GINode])
            let waits = Array(nodes.dropFirst().prefix(while: { $0.isDummy }))
            #expect(!waits.isEmpty)
            source.setValue(12.0, forKey: "x")
            let target = 12 + direction * 8
            let preference = GICompactLanePreference(sidePath: line, path: waits,
                owners: [NSNumber(value: parent.commit.autoIncrementID): NSNumber(value: target)])
            #expect(preference.lowerBound > min(source.x, target))
            #expect(preference.upperBound < max(source.x, target))
        }
    }

    @Test("A remote merge between projected tips does not cross its second parent's trunk")
    func remoteMergeBetweenProjectedTips() throws {
        let main = (0...24).map { index in
            "a\(index)" + ([1, 15].contains(index) ? "<ref\(index)>" : (index == 24 ? "<main>" : ""))
        }.joined(separator: " - ")
        try withGraph(main + "\nf0(a5) - f1\nm0(f1,a16)[origin/update]", virtual: true) { graph, history in
            let source = try #require(graph.node(for: history.mockCommit(withName: "m0")))
            let parent = try #require(graph.node(for: history.mockCommit(withName: "a16")))
            let line = try #require((graph.lines as? [GILine])?.first {
                !$0.isBranchMainLine && ($0.nodes.first as? GINode) === source
            })
            let nodes = try #require(line.nodes as? [GINode])
            let end = try #require(nodes.firstIndex { $0 === parent })
            let planner = try #require(graph.value(forKey: "compactCurvePlanner") as? GICompactCurvePlanner)
            let corridor = min(source.x, parent.x)...max(source.x, parent.x)
            for span in planner.spans(for: line).map(\.rangeValue) where span.location < end {
                let curve = planner.curve(nodes: nodes, span: span)
                // A cubic stays inside the convex hull of its four control points.
                for piece in curve.segments.isEmpty ? [curve] : curve.segments {
                    #expect([piece.start, piece.firstControl, piece.secondControl, piece.end].allSatisfy { corridor.contains($0.x) })
                }
            }
        }
    }

    @Test("Remote merge connectors stay between their temporary source and trunk parent")
    func remoteMergeConnectorUsesEndpointCorridor() throws {
        let main = "r0 - a1(r0)" + (2...30).map { " - a\($0)" }.joined() + "<main>"
        let topics = (0..<8).map { "f\($0)x0(a1) - f\($0)x1(f\($0)x0)\nm\($0)(f\($0)x1,a2)[origin/topic-\($0)]" }.joined(separator: "\n")
        try withGraph(main + "\n" + topics, virtual: true) { graph, history in
            let parent = try #require(graph.node(for: history.mockCommit(withName: "a2")))
            let parentX = try #require(parent.value(forKey: "x") as? Double)
            for index in 0..<8 {
                let source = try #require(graph.node(for: history.mockCommit(withName: "m\(index)")))
                let sourceX = try #require(source.value(forKey: "x") as? Double)
                let route = try #require((graph.lines as? [GILine])?.first {
                    ($0.nodes.first as? GINode) === source && ($0.nodes as? [GINode])?.contains { $0 === parent } == true
                })
                for case let node as GINode in route.nodes where node.isDummy && node.layer.index < parent.layer.index {
                    let lane = try #require(node.value(forKey: "x") as? Double)
                    #expect(lane >= min(sourceX, parentX) && lane <= max(sourceX, parentX))
                }
            }
        }
    }

    @Test("An older trunk connection stays outside newer side paths")
    func olderConnectorAvoidsNewerSidePaths() throws {
        let main = "r0 - a1(r0)" + (2...30).map { " - a\($0)" }.joined() + "<main>"
        let newer = (0..<6).map { "g\($0)x0(a3) - g\($0)x1(g\($0)x0)[origin/newer-\($0)]" }.joined(separator: "\n")
        try withGraph(main + "\n" + newer + "\nf0(a1) - f1\nm0(f1,a2)[origin/older]", virtual: true) { graph, history in
            let source = try #require(graph.node(for: history.mockCommit(withName: "m0")))
            let parent = try #require(graph.node(for: history.mockCommit(withName: "a2")))
            let connector = try #require((graph.lines as? [GILine])?.first {
                ($0.nodes.first as? GINode) === source && ($0.nodes as? [GINode])?.contains { $0 === parent } == true
            })
            let waiting = try #require((connector.nodes as? [GINode])?.first { $0.isDummy })
            let lane = try #require(waiting.value(forKey: "x") as? Double)
            for index in 0..<6 {
                let newerLane = try x("g\(index)x1", graph, history)
                #expect(lane < newerLane)
            }
        }
    }

    @Test("Many long waiting branches do not stall curve planning")
    func manyWaitingBranchesRemainResponsive() throws {
        let trunk = "r0 - a1(r0)" + (2...60).map { " - a\($0)" }.joined() + "<main>"
        let topics = (0..<60).map { "t\($0)(r0)<topic-\($0)>" }.joined(separator: "\n")
        try withGraph(trunk + "\n" + topics) { graph, _ in
            let view = GIGraphView(frame: .zero)
            let start = ProcessInfo.processInfo.systemUptime
            view.graph = graph
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            #expect(elapsed < 5, "Curve planning took \(elapsed) seconds for 60 waiting branches")
            let spans = try #require(view.value(forKey: "compactSpans") as? [NSValue: [NSValue]])
            let segments = spans.values.reduce(0) { $0 + $1.count }
            #expect(segments < 500)
        }
    }

    @Test("A dashed connector uses height at both bends despite existing crossings")
    func dashedConnectorUsesBothWaitingBends() throws {
        let right = "r0 - a1(r0)" + (2...14).map { " - a\($0)" }.joined() + "<right>"
        let left = "d0(r0)" + (1...16).map { " - d\($0)" }.joined()
        try withGraph(right + "\n" + left + "\nm1(d16,a1)<left>\nf0(r0)<crossing>") { graph, history in
            let merge = try #require(graph.node(for: history.mockCommit(withName: "m1")))
            let parent = try #require(graph.node(for: history.mockCommit(withName: "a1")))
            let crossing = try #require(graph.node(for: history.mockCommit(withName: "f0")))
            let connector = try #require((graph.lines as? [GILine])?.first {
                ($0.nodes.first as? GINode) === merge && ($0.nodes as? [GINode])?.contains(where: { $0 === parent }) == true
            })
            for case let node as GINode in graph.nodes {
                let lane = node.primaryLine === parent.primaryLine ? 2.0 : (node.primaryLine === crossing.primaryLine ? 4.0 : 0.0)
                node.setValue(lane, forKey: "x")
            }
            for case let node as GINode in connector.nodes where node.isDummy { node.setValue(6.0, forKey: "x") }
            let view = GIGraphView(frame: .zero)
            view.graph = graph
            let allSpans = try #require(view.value(forKey: "compactSpans") as? [NSValue: [NSValue]])
            let spans = try #require(allSpans[NSValue(nonretainedObject: connector)])
            let departure = try #require(spans.first?.rangeValue)
            let connectorNodes = try #require(connector.nodes as? [GINode])
            let parentIndex = try #require(connectorNodes.firstIndex { $0 === parent })
            let arrival = try #require(spans.first { NSMaxRange($0.rangeValue) == parentIndex }?.rangeValue)
            #expect(departure.location == 0 && departure.length == Int(GICompactCurve.minimumBendRows(forWidth: 6)))
            #expect(arrival.length == Int(GICompactCurve.minimumBendRows(forWidth: 4)))
        }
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
                let positions = try layerNodes.map { node in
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

    @Test("A spin-off gets the adjacent lane before an overlapping integration")
    func spinOffHasPriorityOverIntegration() throws {
        let notation = "r0 - s1(r0) - s2 - s3 - s4 - s5 - s6 - s7 - s8<stable>\nd0(r0)\nf0(d0) - f1\nm1(d0,s2)\nd1(d0,m1)\nd2(d1,f1)<develop>"
        try withGraph(notation) { graph, history in
            let feature = try x("f1", graph, history)
            let develop = try x("d2", graph, history)
            let merge = try x("m1", graph, history)
            #expect(feature == develop - 1)
            #expect(merge < feature)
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
                guard let first = line.nodes?.first as? GINode else { return false }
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

    @Test("An isolated older local ref does not reorder a newer remote family")
    func remoteFamilyOutsideAncestorFan() throws {
        let notation = "z0\nd0(z0)<old> - d1 - d2 - d3 - d4 - d5<develop>\ns0(z0) - s1<stable>\na0(d2)[origin/renovate]\nf0(a0)[origin/automerge]\nr0(a0) - r1[origin/rehearsal]"
        try withGraph(notation, virtual: true) { graph, history in
            let rehearsal = try x("r1", graph, history)
            let feature = try x("f0", graph, history)
            let commit = try #require(history.mockCommit(withName: "a0"))
            let branch = try #require((graph.branches as? [GIBranch])?.first { $0.tipNode.commit == commit })
            let marker = try #require(branch.tipNode.value(forKey: "x") as? Double)
            #expect((marker - rehearsal) * (feature - rehearsal) < 0)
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

    @Test("An ancestor local tip stays near its actual commit instead of beyond a sibling")
    func projectedLocalTipStaysNearCommit() throws {
        let notation = "r0 - b0(r0)\nm0(b0)<main>\nf0(b0)<chore-release>\nx0(m0) - x1<topic-newer>"
        try withGraph(notation, virtual: true) { graph, history in
            let main = try #require((graph.branches as? [GIBranch])?.first { branch in
                (branch.localBranches as? [GCHistoryLocalBranch])?.contains { $0.name == "main" } == true
            })
            let projected = try #require(main.tipNode.value(forKey: "x") as? Double)
            let sibling = try x("f0", graph, history)
            let actual = try x("m0", graph, history)
            #expect(main.tipNode.isDummy)
            #expect(projected < sibling)
            #expect(abs(projected - actual) == 1)
        }
    }

    @Test("Local and remote ancestor tips follow their first-parent order")
    func ancestorTipOrder() throws {
        let notation = "r0 - a1(r0)<old-one> - a2<old-two> - a3<main> - a4[origin/main] - a5<topic-newer>"
        try withGraph(notation, virtual: true) { graph, history in
            func tip(_ name: String) throws -> Double {
                let commit = try #require(history.mockCommit(withName: name))
                let branch = try #require((graph.branches as? [GIBranch])?.first { $0.tipNode.commit == commit })
                return try #require(branch.tipNode.value(forKey: "x") as? Double)
            }
            let positions = try ["a1", "a2", "a3", "a4", "a5"].map(tip)
            for pair in zip(positions, positions.dropFirst()) {
                #expect(pair.1 - pair.0 == 1)
            }
        }
    }

    @Test("A two-row ancestor tip reserves half an extra cell")
    func ancestorLabelPaddingIsCompact() throws {
        try withGraph("r0 - a1(r0)<main> - a2[origin/main]{v1} - a3<topic>", virtual: true) { graph, history in
            let tips = try ["a1", "a2", "a3"].map { name in
                let commit = try #require(history.mockCommit(withName: name))
                let branch = try #require((graph.branches as? [GIBranch])?.first { $0.tipNode.commit == commit })
                return try #require(branch.tipNode.value(forKey: "x") as? Double)
            }
            #expect(tips[0] < tips[1] && tips[1] < tips[2])
            #expect(tips[2] - tips[0] == 2.5)
        }
    }

    @Test("A real remote path stays beside the ancestor tips around its fork")
    func realRemotePathInterleavesWithAncestorTips() throws {
        let notation = "r0 - a1(r0)<old-one> - a2<old-two> - a3 - a4<main> - a5[origin/main] - a6<topic>\nf0(a3) - f1[origin/feature]"
        try withGraph(notation, virtual: true) { graph, history in
            func tip(_ name: String) throws -> Double {
                let commit = try #require(history.mockCommit(withName: name))
                let branch = try #require((graph.branches as? [GIBranch])?.first { $0.tipNode.commit == commit })
                return try #require(branch.tipNode.value(forKey: "x") as? Double)
            }
            let feature = try x("f1", graph, history)
            let main = try tip("a4")
            let old = try tip("a2")
            #expect(feature < main)
            #expect(feature > old)
            #expect(main - feature == 1)
        }
    }

    @Test("Sibling local topics follow their fork order, not exclusive path length")
    func siblingLocalTopicsFollowForkOrder() throws {
        let notation = "r0 - a1(r0) - a2 - a3 - a4 - a5 - a6 - a7 - a8<main>\nf0(a2) - f1 - f2<older-topic>\ng0(a3)<newer-topic>"
        try withGraph(notation, virtual: true) { graph, history in
            let newer = try x("g0", graph, history)
            let older = try x("f2", graph, history)
            let main = try x("a8", graph, history)
            #expect(newer < older)
            #expect(main < newer)
        }
    }

    @Test("A clear title row is not clipped by a neighbouring two-row tip")
    func clearTitleRowRendersFully() throws {
        try withGraph("r0 - a1(r0)<renovate-digest>{wt/theme-names} - a2<security>{v0.9.1} - a3<topic>", virtual: true) { graph, history in
            let first = try #require(history.mockCommit(withName: "a1"))
            let second = try #require(history.mockCommit(withName: "a2"))
            let left = try #require((graph.branches as? [GIBranch])?.first { $0.tipNode.commit == first })
            let right = try #require((graph.branches as? [GIBranch])?.first { $0.tipNode.commit == second })
            left.tipNode.setValue(10.0, forKey: "x")
            right.tipNode.setValue(11.5, forKey: "x")
            for case let branch as GIBranch in graph.branches where branch !== left && branch !== right {
                branch.tipNode.setValue(1001.0, forKey: "x")
            }
            let view = GIGraphView(frame: NSRect(x: 0, y: 0, width: 1600, height: 1000))
            view.graph = graph
            @MainActor func render() throws -> NSBitmapImageRep {
                let cachedBitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
                let bitmap = try #require(cachedBitmap)
                view.cacheDisplay(in: view.bounds, to: bitmap)
                return bitmap
            }
            let crowded = try render()
            right.tipNode.setValue(1000.0, forKey: "x")
            let isolated = try render()
            let base = view.position(for: left.tipNode)
            let scaleX = Double(isolated.pixelsWide) / view.bounds.width
            let scaleY = Double(isolated.pixelsHigh) / view.bounds.height
            var mismatches = 0
            // Inspect the end of the lower title row, which has clear space
            // even though the neighbouring tip has a taller title block.
            for dx in 35..<95 {
                for normal in 7..<28 {
                    let px = Int((base.x + Double(dx)) * scaleX)
                    let py = isolated.pixelsHigh - 1 - Int((base.y + Double(dx + normal)) * scaleY)
                    guard px >= 0, py >= 0, px < isolated.pixelsWide, py < isolated.pixelsHigh else { continue }
                    let expected = try #require(isolated.colorAt(x: px, y: py)?.usingColorSpace(.deviceRGB))
                    let actual = try #require(crowded.colorAt(x: px, y: py)?.usingColorSpace(.deviceRGB))
                    if abs(expected.redComponent - actual.redComponent) + abs(expected.greenComponent - actual.greenComponent) + abs(expected.blueComponent - actual.blueComponent) > 0.1 {
                        mismatches += 1
                    }
                }
            }
            #expect(mismatches < 5)
        }
    }

    @Test("An old local marker stays outside a newer fork and merge waiting path")
    func oldMarkerOutsideNewerPaths() throws {
        let notation = "r0<master>\ns0(r0) - s1 - s2 - s3 - s4 - s5 - s6<stable>\nd0(r0) - d1\nm0(d1,s0)\nd2(d1,m0) - d3 - d4 - d5 - d6 - d7 - d8 - d9<develop>\nf0(d9)[origin/topic]"
        try withGraph(notation, virtual: true) { graph, history in
            let root = try #require(history.mockCommit(withName: "r0"))
            let marker = try #require((graph.branches as? [GIBranch])?.first { $0.tipNode.commit == root })
            let master = try #require(marker.tipNode.value(forKey: "x") as? Double)
            let feature = try x("f0", graph, history)
            let develop = try x("d9", graph, history)
            #expect(master < feature && feature < develop)
            let merge = try #require(history.mockCommit(withName: "m0"))
            let incoming = try #require(history.mockCommit(withName: "s0"))
            var waitingCount = 0
            for case let line as GILine in graph.lines {
                let nodes = try #require(line.nodes as? [GINode])
                if nodes.first?.commit == merge && nodes.contains(where: { !$0.isDummy && $0.commit == incoming }) {
                    for node in nodes where node.isDummy {
                        let waiting = try #require(node.value(forKey: "x") as? Double)
                        waitingCount += 1
                        #expect(master < waiting)
                    }
                }
            }
            #expect(waitingCount > 0)
        }
    }

    @Test("A long virtual marker stays outside newer side-path connections")
    func longMarkerAvoidsSidePathCrossings() throws {
        let notation = "r0<master> - a1(r0) - a2 - a3 - a4 - a5 - a6 - a7 - a8<develop>\nf0(a3) - f1[origin/topic]"
        try withGraph(notation, virtual: true) { graph, history in
            let root = try #require(history.mockCommit(withName: "r0"))
            let marker = try #require((graph.branches as? [GIBranch])?.first { $0.tipNode.commit == root })
            let master = try #require(marker.tipNode.value(forKey: "x") as? Double)
            let topic = try x("f1", graph, history)
            let trunk = try x("a8", graph, history)
            #expect(master < topic && topic < trunk)
        }
    }

    @Test("Compact view reserves room for full long titles and uses a small left margin")
    func compactViewFitsLongTitles() throws {
        let name = "feature/" + String(repeating: "long-description-", count: 6)
        try withGraph("r0 - a1(r0)<\(name)>", virtual: true) { graph, history in
            let view = GIGraphView(frame: .zero)
            view.graph = graph
            let commit = try #require(history.mockCommit(withName: "a1"))
            let node = try #require(graph.node(for: commit))
            let point = view.position(for: node)
            #expect(point.x <= 30)
            #expect(view.frame.height - point.y > 350)
            let textWidth = (name as NSString).size(withAttributes: [.font: NSFont.boldSystemFont(ofSize: 13)]).width
            #expect(view.frame.width >= point.x + textWidth / sqrt(2))
        }
    }

    private func wideArrivalQuarterPoint(from start: NSPoint, to end: NSPoint, diagonalStart: Bool = false, diagonalEnd: Bool = true) -> NSPoint {
        var start = start
        var end = end
        var diagonalEnd = diagonalEnd
        let height = start.y - end.y
        let width = abs(end.x - start.x)
        let bendHeight = width * GICompactCurve.optimalBendHeightRatio
        if width > 0.001 && height - bendHeight > 0.001 {
            if !diagonalStart {
                start.y = end.y + bendHeight
            } else if !diagonalEnd {
                end.y = start.y - bendHeight
            } else {
                end = CGPoint(x: (start.x + end.x) / 2, y: start.y - bendHeight / 2)
                diagonalEnd = false
            }
        }
        let fraction = GICompactCurve.defaultVerticalHandleFraction
        let firstVertical = NSPoint(x: start.x, y: start.y + (end.y - start.y) * fraction)
        let secondVertical = NSPoint(x: end.x, y: end.y + (start.y - end.y) * fraction)
        let shared = !diagonalStart ? firstVertical : (!diagonalEnd ? secondVertical :
            NSPoint(x: start.x + (end.x - start.x) * fraction, y: firstVertical.y))
        let c1 = diagonalStart || diagonalEnd ? NSPoint(x: shared.x, y: shared.y) : firstVertical
        let c2 = diagonalStart || diagonalEnd ? NSPoint(x: shared.x, y: shared.y) : secondVertical
        // Evaluate t=1/4 independently of the drawing code.
        return NSPoint(x: start.x * 0.421875 + c1.x * 0.421875 + c2.x * 0.140625 + end.x * 0.015625,
                       y: start.y * 0.421875 + c1.y * 0.421875 + c2.y * 0.140625 + end.y * 0.015625)
    }

    @Test("A diagonal lane change joins vertical history with a curve", arguments: [-1.0, 1.0])
    func adjacentLaneChangeKeepsCurvedJoins(direction: Double) throws {
        try withGraph("r0 - a1(r0) - a2 - a3 - a4<main>") { graph, history in
            let child = try #require(graph.node(for: history.mockCommit(withName: "a3")))
            let parent = try #require(graph.node(for: history.mockCommit(withName: "a2")))
            for case let node as GINode in graph.nodes {
                node.setValue(node.layer.index <= child.layer.index ? 4.0 : 4.0 + direction, forKey: "x")
            }
            let view = GIGraphView(frame: NSRect(x: 0, y: 0, width: 1000, height: 1000))
            view.graph = graph
            let cachedBitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
            let bitmap = try #require(cachedBitmap)
            view.cacheDisplay(in: view.bounds, to: bitmap)
            var point = wideArrivalQuarterPoint(from: view.position(for: child), to: view.position(for: parent), diagonalEnd: false)
            // Sample inside the outer curve edge, beyond the straight stroke's
            // coverage; its eight-point width otherwise hides the difference.
            point.x -= 3 * direction
            let sx = Double(bitmap.pixelsWide) / view.bounds.width
            let sy = Double(bitmap.pixelsHigh) / view.bounds.height
            let actual = try #require(bitmap.colorAt(x: Int(point.x * sx), y: bitmap.pixelsHigh - 1 - Int(point.y * sy))?.usingColorSpace(.deviceRGB))
            let expected = try #require((child.value(forKey: "color") as? NSColor)?.usingColorSpace(.deviceRGB))
            #expect(abs(actual.redComponent - expected.redComponent) + abs(actual.greenComponent - expected.greenComponent) + abs(actual.blueComponent - expected.blueComponent) < 0.15)
        }
    }

    @Test("Endpoint handles stay vertical and half the gap even with connections on both sides", arguments: [false, true], [-1.0, 1.0])
    func endpointDepartureAccountsForBothSides(opposite: Bool, direction: Double) throws {
        try withGraph("r0 - a1(r0) - a2 - a3<main>\ns0(a1)\nm1(a3,s0)<topic>") { graph, history in
            let tip = try #require(graph.node(for: history.mockCommit(withName: "m1")))
            let left = try #require(graph.node(for: history.mockCommit(withName: "a3")))
            let right = try #require(graph.node(for: history.mockCommit(withName: "s0")))
            for case let node as GINode in graph.nodes { node.setValue(5.0 - 4.0 * direction, forKey: "x") }
            tip.setValue(5.0, forKey: "x")
            tip.layer.setValue(-3.0, forKey: "y")
            right.setValue(5.0 + (opposite ? 4.0 : -4.0) * direction, forKey: "x")
            let view = GIGraphView(frame: NSRect(x: 0, y: 0, width: 1000, height: 1000))
            view.graph = graph
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let point = wideArrivalQuarterPoint(from: view.position(for: tip), to: view.position(for: left), diagonalStart: false, diagonalEnd: false)
            let sx = Double(bitmap.pixelsWide) / view.bounds.width
            let sy = Double(bitmap.pixelsHigh) / view.bounds.height
            let actual = try #require(bitmap.colorAt(x: Int(point.x * sx), y: bitmap.pixelsHigh - 1 - Int(point.y * sy))?.usingColorSpace(.deviceRGB))
            let expected = try #require((tip.value(forKey: "color") as? NSColor)?.usingColorSpace(.deviceRGB))
            #expect(abs(actual.redComponent - expected.redComponent) + abs(actual.greenComponent - expected.greenComponent) + abs(actual.blueComponent - expected.blueComponent) < 0.15)
        }
    }

    @Test("Branch endpoints keep vertical tangents with one or many commits", arguments: [1, 3, -3])
    func endpointUsesVerticalTangent(count: Int) throws {
        let length = abs(count)
        let side = (0..<length).map { $0 == 0 ? "s0(a1)" : " - s\($0)" }.joined()
        try withGraph("r0 - a1(r0) - a2 - a3<main>\n\(side)\nm1(a3,s\(length - 1))<topic>") { graph, history in
            let single = try #require(graph.node(for: history.mockCommit(withName: count < 0 ? "s0" : "s\(length - 1)")))
            for case let node as GINode in graph.nodes { node.setValue(1.0, forKey: "x") }
            single.setValue(5.0, forKey: "x")
            let view = GIGraphView(frame: NSRect(x: 0, y: 0, width: 1000, height: 1000))
            view.graph = graph
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            // The endpoint is vertical even if its track owns multiple older commits.
            let nodes = try #require(single.primaryLine.nodes as? [GINode])
            let index = try #require(nodes.firstIndex { $0 === single })
            let allSpans = try #require(view.value(forKey: "compactSpans") as? [NSValue: [NSValue]])
            let spans = try #require(allSpans[NSValue(nonretainedObject: single.primaryLine)])
            let range = try #require(spans.first { $0.rangeValue.location == index }?.rangeValue)
            let waiting = nodes[NSMaxRange(range)]
            let point = wideArrivalQuarterPoint(from: view.position(for: single), to: view.position(for: waiting), diagonalEnd: !waiting.isDummy)
            let sx = Double(bitmap.pixelsWide) / view.bounds.width
            let sy = Double(bitmap.pixelsHigh) / view.bounds.height
            let actual = try #require(bitmap.colorAt(x: Int(point.x * sx), y: bitmap.pixelsHigh - 1 - Int(point.y * sy))?.usingColorSpace(.deviceRGB))
            let expected = try #require((single.value(forKey: "color") as? NSColor)?.usingColorSpace(.deviceRGB))
            #expect(abs(actual.redComponent - expected.redComponent) + abs(actual.greenComponent - expected.greenComponent) + abs(actual.blueComponent - expected.blueComponent) < 0.15)
        }
    }

    @Test("Wide direct connectors do not insert blank rows")
    func directConnectorPreservesRows() throws {
        try withGraph("r0 - a1(r0) - a2 - a3<main>\nf0(r0) - f1\nm1(a3,f1)<topic>") { graph, _ in
            for case let layer as GILayer in graph.layers {
                let y = try #require(layer.value(forKey: "y") as? Double)
                #expect(y == Double(layer.index))
            }
        }
    }

    @Test("Cubic handles scale with vertical span", arguments: [1, 2, 4])
    func directConnectionUsesContinuousBezier(span: Int) throws {
        try withGraph("r0 - a1(r0) - a2<main>") { graph, history in
            let child = try #require(graph.node(for: history.mockCommit(withName: "a1")))
            let parent = try #require(graph.node(for: history.mockCommit(withName: "r0")))
            child.setValue(1.0, forKey: "x")
            parent.setValue(11.0, forKey: "x")
            child.layer.setValue(-Double(span - 1), forKey: "y")
            let view = GIGraphView(frame: NSRect(x: 0, y: 0, width: 1000, height: 1000))
            view.graph = graph
            // The synthetic child can lie above the normal graph extent.
            view.setFrameSize(NSSize(width: 1000, height: 1000))
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let start = view.position(for: child)
            let end = view.position(for: parent)
            // The arrival handle is diagonal and still half the vertical span.
            let point = wideArrivalQuarterPoint(from: start, to: end, diagonalStart: abs(start.y - end.y) + 0.001 < abs(end.x - start.x) * GICompactCurve.optimalBendHeightRatio)
            let sx = Double(bitmap.pixelsWide) / view.bounds.width
            let sy = Double(bitmap.pixelsHigh) / view.bounds.height
            let actual = try #require(bitmap.colorAt(x: Int(point.x * sx), y: bitmap.pixelsHigh - 1 - Int(point.y * sy))?.usingColorSpace(.deviceRGB))
            let expected = try #require((child.value(forKey: "color") as? NSColor)?.usingColorSpace(.deviceRGB))
            #expect(abs(actual.redComponent - expected.redComponent) + abs(actual.greenComponent - expected.greenComponent) + abs(actual.blueComponent - expected.blueComponent) < 0.15)
        }
    }

    @Test("Overlapping wide connections keep continuous curves")
    func crowdedWideConnectionsStayCurved() throws {
        try withGraph("r0 - a1(r0)<main>\ns0 - b1(s0)<topic>") { graph, history in
            func node(_ name: String) throws -> GINode {
                try #require(graph.node(for: history.mockCommit(withName: name)))
            }
            let child = try node("a1")
            let parent = try node("r0")
            child.setValue(1.0, forKey: "x")
            parent.setValue(11.0, forKey: "x")
            try node("b1").setValue(6.0, forKey: "x")
            try node("s0").setValue(12.0, forKey: "x")
            let view = GIGraphView(frame: NSRect(x: 0, y: 0, width: 1000, height: 1000))
            view.graph = graph
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let start = view.position(for: child)
            let point = wideArrivalQuarterPoint(from: start, to: view.position(for: parent), diagonalStart: false)
            let sx = Double(bitmap.pixelsWide) / view.bounds.width
            let sy = Double(bitmap.pixelsHigh) / view.bounds.height
            let actual = try #require(bitmap.colorAt(x: Int(point.x * sx), y: bitmap.pixelsHigh - 1 - Int(point.y * sy))?.usingColorSpace(.deviceRGB))
            let expected = try #require((child.value(forKey: "color") as? NSColor)?.usingColorSpace(.deviceRGB))
            #expect(abs(actual.redComponent - expected.redComponent) + abs(actual.greenComponent - expected.greenComponent) + abs(actual.blueComponent - expected.blueComponent) < 0.15)
        }
    }

    @Test("Converging merge tips can replace two bends across an existing first-row crossing")
    func convergingMergesKeepOneBend() throws {
        let notation = "a0 - a1 - a2\nf0(a0) - f1 - f2\ng0(f2) - g1<wait>\nm0(a2,f2)<left>\nn0(a2,f2)<right>"
        try withGraph(notation, compact: false) { graph, history in
            let destination = try #require(graph.node(for: history.mockCommit(withName: "f2")))
            let common = try #require(graph.node(for: history.mockCommit(withName: "a2")))
            // Keep another child above the destination, forcing one dummy row.
            let wait = try #require(graph.node(for: history.mockCommit(withName: "g0")))
            for case let node as GINode in graph.nodes { node.setValue(-40.0, forKey: "x") }
            for case let layer as GILayer in graph.layers {
                layer.setValue(layer.index == 0 ? 0.0 : 1.0 + Double(layer.index) * 3.0, forKey: "y")
            }
            destination.setValue(3.0, forKey: "x")
            common.setValue(7.0, forKey: "x")
            wait.setValue(3.0, forKey: "x")
            let lines = try #require(graph.lines as? [GILine])
            var approaches: [GILine] = []
            for (name, x, intermediate) in [("m0", 5.0, 4.0), ("n0", 7.0, 5.0)] {
                let child = try #require(graph.node(for: history.mockCommit(withName: name)))
                child.setValue(x, forKey: "x")
                let line = try #require(lines.first { line in
                    guard let path = line.nodes as? [GINode], path.count >= 3 else { return false }
                    return path[0] === child && path[1].isDummy && path[2] === destination
                })
                (line.nodes[1] as? GINode)?.setValue(intermediate, forKey: "x")
                approaches.append(line)
            }
            let planner = GICompactCurvePlanner(graph: graph)
            for line in approaches {
                #expect(planner.spans(for: line).first?.rangeValue == NSRange(location: 0, length: 2))
            }
        }
    }

    @Test("A short merge prefix preserves later bends and neighboring arrivals", arguments: [-1.0, 1.0])
    func shortMergePrefixPreservesLaterArrivals(direction: Double) throws {
        let notation = "r0 - a1(r0) - a2 - a3 - a4 - a5 - a6 - a7 - a8 - a9 - a10 - a11 - a12<main>\nf0(r0) - f1 - f2 - f3\nm0(a11,f3)\nm1(a12,f3,m0)<topic>\ng0(r0)<outer>"
        try withGraph(notation) { graph, history in
            let child = try #require(graph.node(for: history.mockCommit(withName: "m1")))
            let root = try #require(graph.node(for: history.mockCommit(withName: "r0")))
            let outer = try #require(graph.node(for: history.mockCommit(withName: "g0")))
            let mergeParent = try #require(history.mockCommit(withName: "f3"))
            let lines = try #require(graph.lines as? [GILine])
            let connector = try #require(lines.first { line in
                !line.isBranchMainLine && (line.nodes.first as? GINode) === child && (line.nodes as? [GINode])?.contains { $0.commit == mergeParent } == true
            })
            let nodes = try #require(connector.nodes as? [GINode])
            #expect(nodes.last === root)
            let prefixEnd = try #require(nodes.indices.dropFirst().first { !nodes[$0].isDummy })
            #expect(prefixEnd > 1)
            #expect(prefixEnd <= 5)
            for case let node as GINode in graph.nodes { node.setValue(5.0, forKey: "x") }
            for node in nodes where node !== root { node.setValue(5.0 + 2 * direction, forKey: "x") }
            child.setValue(5.0 + 4 * direction, forKey: "x")
            for case let node as GINode in outer.primaryLine.nodes where node !== root {
                node.setValue(5.0 + 4 * direction, forKey: "x")
            }
            let view = GIGraphView(frame: .zero)
            view.graph = graph
            let spans = try #require(view.value(forKey: "compactSpans") as? [NSValue: [NSValue]])
            let innerSpans = try #require(spans[NSValue(nonretainedObject: connector)])
            let outerSpans = try #require(spans[NSValue(nonretainedObject: outer.primaryLine)])
            #expect(innerSpans.last?.rangeValue.length == Int(GICompactCurve.minimumBendRows(forWidth: 2)))
            #expect(outerSpans.last?.rangeValue.length == Int(GICompactCurve.minimumBendRows(forWidth: 4)))
        }
    }

    @Test("A merge detour sizes each bend from its adjacent points", arguments: [-1.0, 1.0])
    func mergeDetourKeepsLocalBendDimensions(direction: Double) throws {
        let notation = "a0 - a1 - a2 - a3 - a4 - a5<main>\nm1(a5,a1)<topic>"
        try withGraph(notation) { graph, history in
            let child = try #require(graph.node(for: history.mockCommit(withName: "m1")))
            let parent = try #require(graph.node(for: history.mockCommit(withName: "a1")))
            let allLines = try #require(graph.lines as? [GILine])
            let connector = try #require(allLines.first { line in
                !line.isBranchMainLine && (line.nodes.first as? GINode) === child && (line.nodes.last as? GINode) === parent
            })
            let nodes = try #require(connector.nodes as? [GINode])
            #expect(nodes.count > 4)
            for case let node as GINode in graph.nodes { node.setValue(5.0, forKey: "x") }
            child.setValue(5.0 - 2 * direction, forKey: "x")
            for node in nodes where node.isDummy { node.setValue(5.0 + 2 * direction, forKey: "x") }
            let view = GIGraphView(frame: .zero)
            view.graph = graph
            let spans = try #require(view.value(forKey: "compactSpans") as? [NSValue: [NSValue]])
            let ranges = try #require(spans[NSValue(nonretainedObject: connector)])
            let arrival = try #require(ranges.last?.rangeValue)
            #expect(NSMaxRange(arrival) == nodes.count - 1)
            let first = nodes[arrival.location]
            let height = Double(parent.layer.index - first.layer.index)
            let startX = try #require(first.value(forKey: "x") as? Double)
            let endX = try #require(parent.value(forKey: "x") as? Double)
            #expect(height <= ceil(abs(endX - startX)))
        }
    }

    @Test("Compact waiting spans ignore subpixel lane noise")
    func compactWaitingSpansIgnoreCoordinateNoise() throws {
        let notation = "r0 - a1(r0) - a2 - a3 - a4 - a5 - a6 - a7 - a8<main>\nf0(r0)<topic>"
        try withGraph(notation) { graph, history in
            let tip = try #require(graph.node(for: history.mockCommit(withName: "f0")))
            let root = try #require(graph.node(for: history.mockCommit(withName: "r0")))
            let nodes = try #require(tip.primaryLine.nodes as? [GINode])
            for case let node as GINode in graph.nodes { node.setValue(0.0, forKey: "x") }
            for node in nodes where node !== root { node.setValue(11.0, forKey: "x") }
            root.setValue(1.0, forKey: "x")
            let firstView = GIGraphView(frame: .zero)
            firstView.graph = graph
            let key = NSValue(nonretainedObject: tip.primaryLine)
            let original = try #require(firstView.value(forKey: "compactSpans") as? [NSValue: [NSValue]])
            let expected = try #require(original[key])
            let waiting = nodes.filter(\.isDummy)
            #expect(waiting.count > 2)
            for (index, node) in waiting.enumerated() {
                node.setValue(11.0 + (index.isMultiple(of: 2) ? 0.00000001 : 0), forKey: "x")
            }
            let noisyView = GIGraphView(frame: .zero)
            noisyView.graph = graph
            let noisy = try #require(noisyView.value(forKey: "compactSpans") as? [NSValue: [NSValue]])
            #expect(noisy[key] == expected)
        }
    }

    @Test("Wide waiting arrivals borrow height only in clear corridors", arguments: [false, true])
    func wideWaitingArrivalUsesAvailableHeight(blocked: Bool) throws {
        try withGraph("r0 - a1(r0) - a2 - a3 - a4 - a5 - a6 - a7 - a8<main>\nf0(r0)<topic>") { graph, history in
            let tip = try #require(graph.node(for: history.mockCommit(withName: "f0")))
            let root = try #require(graph.node(for: history.mockCommit(withName: "r0")))
            let nodes = try #require(tip.primaryLine.nodes as? [GINode])
            let startNode = try #require(nodes.first { $0.isDummy })
            for case let node as GINode in graph.nodes {
                node.setValue(0.0, forKey: "x")
            }
            for node in nodes where node !== root {
                node.setValue(11.0, forKey: "x")
            }
            root.setValue(1.0, forKey: "x")
            if blocked {
                let obstacle = try #require(graph.node(for: history.mockCommit(withName: "a4")))
                // Put a real commit directly on the proposed diagonal-arrival curve.
                let proposed = GICompactCurve(start: CGPoint(x: startNode.x, y: startNode.layer.y),
                                              end: CGPoint(x: root.x, y: root.layer.y),
                                              entryDiagonal: false, exitDiagonal: true)
                obstacle.setValue(proposed.x(atRow: obstacle.layer.y), forKey: "x")
            }
            let view = GIGraphView(frame: NSRect(x: 0, y: 0, width: 1000, height: 1000))
            view.graph = graph
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let start = view.position(for: startNode)
            let end = view.position(for: root)
            let point = wideArrivalQuarterPoint(from: start, to: end)
            let sx = Double(bitmap.pixelsWide) / view.bounds.width
            let sy = Double(bitmap.pixelsHigh) / view.bounds.height
            let actual = try #require(bitmap.colorAt(x: Int(point.x * sx), y: bitmap.pixelsHigh - 1 - Int(point.y * sy))?.usingColorSpace(.deviceRGB))
            let expected = try #require((tip.value(forKey: "color") as? NSColor)?.usingColorSpace(.deviceRGB))
            let difference = abs(actual.redComponent - expected.redComponent) + abs(actual.greenComponent - expected.greenComponent) + abs(actual.blueComponent - expected.blueComponent)
            if blocked {
                let obstacle = try #require(graph.node(for: history.mockCommit(withName: "a4")))
                let planner = try #require(view.value(forKey: "compactCurvePlanner") as? GICompactCurvePlanner)
                for value in planner.spans(for: tip.primaryLine) {
                    let curve = planner.curve(nodes: nodes, span: value.rangeValue)
                    if curve.start.y < obstacle.layer.y && obstacle.layer.y < curve.end.y {
                        #expect(abs(curve.x(atRow: obstacle.layer.y) - obstacle.x) >= 0.25)
                    }
                }
            } else {
                #expect(difference < 0.15)
            }
        }
    }

    @Test("Nested arrivals both use all available waiting rows", arguments: [1.0, -1.0])
    func nestedWaitingArrivalsUseAvailableHeight(direction: Double) throws {
        try withGraph("r0 - a1(r0) - a2 - a3 - a4 - a5 - a6 - a7 - a8<main>\nf0(a1)<inner>\ng0(r0)<outer>") { graph, history in
            let inner = try #require(graph.node(for: history.mockCommit(withName: "f0")))
            let outer = try #require(graph.node(for: history.mockCommit(withName: "g0")))
            let root = try #require(graph.node(for: history.mockCommit(withName: "r0")))
            for case let node as GINode in graph.nodes { node.setValue(direction, forKey: "x") }
            for (tip, lane) in [(inner, 11.0), (outer, 12.0)] {
                for case let node as GINode in tip.primaryLine.nodes where node === tip || node.isDummy {
                    node.setValue(direction * lane, forKey: "x")
                }
            }
            let nodes = try #require(outer.primaryLine.nodes as? [GINode])
            let startNode = try #require(nodes.first { $0.isDummy })
            let view = GIGraphView(frame: NSRect(x: 0, y: 0, width: 1000, height: 1000))
            view.graph = graph
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let start = view.position(for: startNode), end = view.position(for: root)
            let point = wideArrivalQuarterPoint(from: start, to: end)
            let sx = Double(bitmap.pixelsWide) / view.bounds.width
            let sy = Double(bitmap.pixelsHigh) / view.bounds.height
            let actual = try #require(bitmap.colorAt(x: Int(point.x * sx), y: bitmap.pixelsHigh - 1 - Int(point.y * sy))?.usingColorSpace(.deviceRGB))
            let expected = try #require((outer.value(forKey: "color") as? NSColor)?.usingColorSpace(.deviceRGB))
            #expect(abs(actual.redComponent - expected.redComponent) + abs(actual.greenComponent - expected.greenComponent) + abs(actual.blueComponent - expected.blueComponent) < 0.15)
        }
    }

    @Test("A shared-history side path stays between its source and destination trunks")
    func sharedHistorySidePathUsesCorridor() throws {
        let notation = "r0 - d0(r0) - d1 - d2 - d3 - d4 - d5 - d6 - d7 - d8 - d9 - d10 - d11 - d12<develop>\ns0(r0) - s1 - s2 - s3 - s4 - s5 - s6 - s7 - s8\nf0(r0) - f1\ng0(s0) - g1\nh0(s0) - h1\nj0(s0) - j1\ns9(s8,g1,h1,j1,f1)<stable>"
        try withGraph(notation) { graph, history in
            let develop = try x("d12", graph, history)
            let stable = try x("s9", graph, history)
            let feature = try x("f1", graph, history)
            #expect(develop < feature && feature < stable)
        }
    }

    @Test("Local ancestor projections leave capacity for remote tips")
    func projectedLocalsDoNotExhaustRemoteSpace() throws {
        let notation = "r0<base> - a1(r0)<old-one> - a2<old-two> - a3<main> - a4 - a5<topic-newer>\nf0(r0)[origin/topic]"
        try withGraph(notation, virtual: true) { graph, history in
            let topic = try x("f0", graph, history)
            let trunk = try x("a5", graph, history)
            #expect(topic < trunk)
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
