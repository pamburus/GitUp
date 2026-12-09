#if canImport(AppKit)
import AppKit
import CoreText

/// Compact reference titles, their rotated extents, and row-level clearance.
@MainActor
@objc(GICompactBranchTitles)
public final class GICompactBranchTitles: NSObject {
    private static let titleFont = CTFontCreateUIFontForLanguage(.system, 13, "en-US" as CFString)
    private static let boldFont = CTFontCreateUIFontForLanguage(.emphasizedSystem, 13, "en-US" as CFString)
    private static let paragraphStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineHeightMultiple = 0.85
        return style
    }()

    private static func attributes(color: NSColor) -> [NSAttributedString.Key: Any] {
        var attributes: [NSAttributedString.Key: Any] = [.paragraphStyle: paragraphStyle]
        attributes[.font] = titleFont
        attributes[.foregroundColor] = color.shadow(withLevel: 0.2)
        return attributes
    }

    @objc public static func title(for branch: GIBranch, color: NSColor) -> NSAttributedString {
        let attributes = attributes(color: color)
        let title = NSMutableAttributedString(string: "")
        title.beginEditing()
        func append(_ text: String) {
            title.append(NSAttributedString(string: text, attributes: attributes))
        }
        func emphasize(_ range: NSRange, bold: Bool) {
            if bold, let boldFont { title.addAttribute(.font, value: boldFont, range: range) }
            title.addAttribute(.foregroundColor, value: NSColor.labelColor, range: range)
        }
        var displayedUpstreams: Set<NSString> = []
        for case let local as GCHistoryLocalBranch in branch.localBranches ?? [] {
            let name = local.name ?? ""
            let range = NSRange(location: title.length, length: (name as NSString).length)
            append(local.upstream != nil ? "\(name) → " : "\(name)\n")
            emphasize(range, bold: true)
            if let upstream = local.upstream {
                if let fullName = upstream.fullName { displayedUpstreams.insert(fullName as NSString) }
                append("\(upstream.name ?? "")\n")
                let name = (upstream as? GCRemoteBranch)?.branchName ?? upstream.name ?? ""
                let length = (name as NSString).length
                emphasize(NSRange(location: title.length - length - 1, length: length), bold: false)
            }
        }
        for case let remote as GCHistoryRemoteBranch in branch.remoteBranches ?? [] {
            if let name = remote.fullName, displayedUpstreams.contains(name as NSString) { continue }
            append("\(remote.name ?? "")\n")
            let length = ((remote.branchName ?? "") as NSString).length
            emphasize(NSRange(location: title.length - length - 1, length: length), bold: true)
        }
        for case let tag as GCHistoryTag in branch.tags ?? [] {
            let name = tag.name ?? ""
            append("[\(name)]\n")
            let length = (name as NSString).length
            emphasize(NSRange(location: title.length - length - 2, length: length), bold: true)
        }
        title.endEditing()
        return title
    }

    private static func frame(for title: NSAttributedString) -> CTFrame {
        let framesetter = CTFramesetterCreateWithAttributedString(title as CFAttributedString)
        let size = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter, CFRange(location: 0, length: title.length), nil,
            CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude), nil)
        let path = CGPath(rect: CGRect(x: 7, y: 7, width: ceil(size.width), height: ceil(size.height)), transform: nil)
        return CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: title.length), path, nil)
    }

    private static func origin(in frame: CTFrame, index: Int) -> CGPoint {
        var origin = CGPoint.zero
        CTFrameGetLineOrigins(frame, CFRange(location: index, length: 1), &origin)
        origin.x += 7 + origin.y
        origin.y += 7
        return origin
    }

    @objc public static func size(for branches: [GIBranch]) -> CGSize {
        var height: CGFloat = 0
        var width: CGFloat = 0
        for branch in branches {
            let title = title(for: branch, color: .labelColor)
            if title.length == 0 { continue }
            let frame = frame(for: title)
            for (index, line) in (CTFrameGetLines(frame) as? [CTLine] ?? []).enumerated() {
                let origin = origin(in: frame, index: index)
                let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
                let top = (origin.x + origin.y + bounds.maxX + bounds.maxY) * sqrt(0.5)
                height = max(height, top - branch.tipNode.layer.y * 30)
                let right = (origin.x - origin.y + bounds.maxX - bounds.minY) * sqrt(0.5)
                width = max(width, branch.tipNode.x * 30 + right)
            }
        }
        return CGSize(width: ceil(width), height: ceil(height))
    }

    @objc public static func draw(
        context: CGContext, x: CGFloat, y: CGFloat, previousRows: NSMutableArray,
        branch: GIBranch, color: NSColor
    ) {
        let title = title(for: branch, color: color)
        if title.length == 0 { return }
        let frame = frame(for: title)
        let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes(color: color)))
        context.saveGState()
        context.translateBy(x: x, y: y)
        let radians: CGFloat = 45 / 180 * .pi
        context.rotate(by: radians)
        // Every title has the same rotation. Compare glyph rows in a common
        // unrotated space, rather than clipping an entire multiline block.
        let titleOrigin = CGPoint(x: x, y: y).applying(CGAffineTransform(rotationAngle: -radians))
        let neighbours = previousRows as? [NSValue] ?? []
        var lastLineWidth: CGFloat = 0
        for (index, line) in (CTFrameGetLines(frame) as? [CTLine] ?? []).enumerated() {
            let origin = origin(in: frame, index: index)
            var ascent: CGFloat = 0, descent: CGFloat = 0
            let lineWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
            if CTLineGetStringRange(line).length == 1 {
                let underline = CGRect(x: floor(origin.x - 1), y: floor(origin.y - 1),
                                       width: ceil(lastLineWidth + ascent - descent), height: ceil(ascent - descent - 1))
                context.move(to: CGPoint(x: underline.minX + 0.5, y: underline.minY))
                context.addLine(to: CGPoint(x: underline.minX + underline.height + 0.5, y: underline.minY + underline.height))
                context.addLine(to: CGPoint(x: underline.minX + underline.width, y: underline.minY + underline.height))
                context.setStrokeColor(color.withAlphaComponent(0.6).cgColor)
                context.strokePath()
                continue
            }
            var maxWidth = CGFloat.greatestFiniteMagnitude
            var rowBounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
                .offsetBy(dx: titleOrigin.x + origin.x, dy: titleOrigin.y + origin.y)
            for value in neighbours {
                let neighbour = value.rectValue
                if rowBounds.maxY + 1 > neighbour.minY && rowBounds.minY - 1 < neighbour.maxY &&
                    neighbour.maxX > rowBounds.minX {
                    maxWidth = min(maxWidth, max(0, neighbour.minX - titleOrigin.x - origin.x - 2))
                }
            }
            context.textPosition = origin
            if lineWidth <= maxWidth {
                CTLineDraw(line, context)
            } else if let truncated = CTLineCreateTruncatedLine(line, Double(maxWidth), .end, ellipsis) {
                CTLineDraw(truncated, context)
            }
            if maxWidth > 0 {
                rowBounds.size.width = min(rowBounds.width, maxWidth)
                previousRows.add(NSValue(rect: rowBounds))
            }
            lastLineWidth = min(lineWidth, maxWidth)
        }
        context.restoreGState()
    }
}
#endif
