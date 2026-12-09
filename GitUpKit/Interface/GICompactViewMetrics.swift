import Foundation

/// Compact grid and title extents expressed in the graph view's coordinates.
@objc(GICompactViewMetrics)
public final class GICompactViewMetrics: NSObject {
    @objc public let horizontalInset: CGFloat
    @objc public let minimumSize: CGSize

    @objc public init(nodes: [GINode], graphSize: CGSize, titleSize: CGSize) {
        let leftmost = nodes.map(\.x).min() ?? 0
        horizontalInset = 24 - leftmost * 30
        minimumSize = CGSize(
            width: max(horizontalInset + (graphSize.width + 1) * 30 + 400,
                       horizontalInset + titleSize.width + 12),
            height: (30 + graphSize.height * 30) + (titleSize.height + 12))
        super.init()
    }
}
