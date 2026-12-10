#if canImport(AppKit)
import AppKit

/// Draws compact connectors with the same grid curves used for clearance planning.
/// The color bridge keeps private model colors inside the AppKit view.
@objc(GICompactLineRenderer)
public final class GICompactLineRenderer: NSObject {
    @objc public static func draw(
        line: GILine, planner: GICompactCurvePlanner, context: CGContext,
        horizontalInset: CGFloat, graphHeight: CGFloat, dirtyRect: CGRect,
        colorForNode: (GINode) -> NSColor
    ) {
        let nodes = line.nodes as? [GINode] ?? []
        guard let first = nodes.first, let firstReal = nodes.first(where: { !$0.isDummy }) else { return }
        let incoming = first.primaryLine !== line ? nodes.dropFirst().first(where: { !$0.isDummy }) : nil
        let parents = first.commit?.parents as? [GCCommit] ?? []
        let merge = incoming != nil && parents.count > 1 &&
            parents.first?.isEqual(to: incoming?.commit) != true
        var prefix = true
        var mergePrefix = merge
        var firstParentColor = colorForNode(firstReal)
        func position(_ point: CGPoint) -> CGPoint {
            CGPoint(x: horizontalInset + point.x * 30, y: 30 + (graphHeight - point.y) * 30)
        }
        for spanValue in planner.spans(for: line) {
            let span = spanValue.rangeValue
            let child = nodes[span.location]
            let parent = nodes[NSMaxRange(span)]
            if !child.isDummy { firstParentColor = colorForNode(child) }
            if child === firstReal { prefix = false }
            if let incoming, child.layer.index >= incoming.layer.index { mergePrefix = false }
            let start = position(CGPoint(x: child.x, y: child.layer.y))
            let end = position(CGPoint(x: parent.x, y: parent.layer.y))
            let margin = abs(start.y - end.y) / 2 + 8
            let bounds = CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                                width: abs(start.x - end.x), height: abs(start.y - end.y))
                .insetBy(dx: -margin, dy: -margin)
            if !bounds.intersects(dirtyRect) { continue }
            let dashed = (line.isVirtual && prefix) || mergePrefix
            let curve = planner.curve(nodes: nodes, span: span)
            context.beginPath()
            context.move(to: start)
            for segment in curve.segments.isEmpty ? [curve] : curve.segments {
                context.addCurve(to: position(segment.end), control1: position(segment.firstControl), control2: position(segment.secondControl))
            }
            // A drawing line may continue into another trunk. Dummy waits keep
            // the most recent real child's color, rather than their ancestor's.
            let color = mergePrefix ? incoming.map(colorForNode) ?? firstParentColor : firstParentColor
            context.saveGState()
            context.setLineWidth(line.isBranchMainLine && !dashed ? 8 : 2)
            context.setLineJoin(.round)
            context.setLineDash(phase: 0, lengths: dashed ? [4, 2] : [])
            context.setStrokeColor(color.cgColor)
            context.strokePath()
            context.restoreGState()
            if parent === incoming { mergePrefix = false }
        }
    }
}
#endif
