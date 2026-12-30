import AppKit
import TamuCore

/// The gutter: line numbers, the arrows that fold, and the git change markers. Only the lines on screen are
/// drawn.
///
/// This is a plain view placed next to the scroll view (see `EditorContainerView`), not an `NSRulerView`: on
/// macOS 26 the ruler's background effect view covered the whole window.
final class GutterView: NSView {
    weak var codeView: CodeTextView?
    var lineIndex: () -> LineIndex = { LineIndex() }
    var currentLine = 0 { didSet { if oldValue != currentLine { needsDisplay = true } } }
    var diffMarkers: [DiffMarker] = [] {
        didSet {
            rebuildMarkerMap()
            needsDisplay = true
        }
    }
    var font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular) { didSet { updateThickness(force: true) } }
    var textColor = NSColor.secondaryLabelColor
    var activeTextColor = NSColor.labelColor
    var backgroundColor = NSColor.textBackgroundColor
    var addedColor = NSColor.systemGreen
    var modifiedColor = NSColor.systemBlue
    var deletedColor = NSColor.systemRed

    /// What is folded, and what can be. The second is asked for only while the pointer is over the gutter: that
    /// is when the arrows of lines that are not folded show.
    var folds: () -> Folds = { Folds() }
    var regions: () -> FoldRegions = { FoldRegions() }
    /// A click on the arrow of a line (zero-based)
    var onToggleFold: ((Int) -> Void)?
    private var isPointerInside = false { didSet { if oldValue != isPointerInside { needsDisplay = true } } }

    /// The width the content needs. When it changes, `onWidthChange` asks the container to lay out again.
    private(set) var thickness: CGFloat = 40
    var onWidthChange: (() -> Void)?

    private var markerMap: [Int: DiffMarker.Kind] = [:]
    private var digits = 0
    private static let markerWidth: CGFloat = 3
    private static let markerGap: CGFloat = 6
    private static let arrowWidth: CGFloat = 12

    override var isFlipped: Bool { true }

    // MARK: - The arrows

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard trackingAreas.isEmpty else { return }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                       owner: self))
    }

    override func mouseEntered(with event: NSEvent) { isPointerInside = true }
    override func mouseExited(with event: NSEvent) { isPointerInside = false }

    /// Where the arrows are, from the numbers to the change markers
    private var arrowColumn: ClosedRange<CGFloat> {
        let right = thickness - Self.markerGap - Self.markerWidth
        return (right - Self.arrowWidth)...right
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard arrowColumn.contains(point.x), let line = foldableLine(at: point.y) else {
            super.mouseDown(with: event)
            return
        }
        onToggleFold?(line)
    }

    /// The line with an arrow at the height, in the first row of the line
    func foldableLine(at y: CGFloat) -> Int? {
        guard let codeView, let layoutManager = codeView.layoutManager, let container = codeView.textContainer,
              codeView.string.utf16.count > 0 else { return nil }
        let height = convert(NSPoint(x: 0, y: y), to: codeView).y - codeView.textContainerOrigin.y
        let glyph = layoutManager.glyphIndex(for: NSPoint(x: 0, y: height), in: container)
        let row = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        guard row.minY <= height, height < row.maxY else { return nil }
        let index = lineIndex(), character = layoutManager.characterIndexForGlyph(at: glyph)
        let line = index.line(at: character)
        let first = layoutManager.lineFragmentRect(forGlyphAt: layoutManager.glyphIndexForCharacter(at: index.starts[line]),
                                                   effectiveRange: nil)
        guard first.minY == row.minY else { return nil }
        return folds().fold(under: index.starts[line]) != nil || regions().region(under: line) != nil ? line : nil
    }

    private func drawArrow(y: CGFloat, height: CGFloat, isFolded: Bool) {
        let center = NSPoint(x: arrowColumn.lowerBound + Self.arrowWidth / 2, y: y + height / 2)
        let path = NSBezierPath()
        if isFolded {
            path.move(to: NSPoint(x: center.x - 1.5, y: center.y - 3.5))
            path.line(to: NSPoint(x: center.x + 2, y: center.y))
            path.line(to: NSPoint(x: center.x - 1.5, y: center.y + 3.5))
        } else {
            path.move(to: NSPoint(x: center.x - 3.5, y: center.y - 1.5))
            path.line(to: NSPoint(x: center.x, y: center.y + 2))
            path.line(to: NSPoint(x: center.x + 3.5, y: center.y - 1.5))
        }
        path.lineWidth = 1.3
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        activeTextColor.setStroke()
        path.stroke()
    }

    // MARK: - Drawing

    private func rebuildMarkerMap() {
        markerMap = [:]
        for marker in diffMarkers {
            if marker.kind == .deleted {
                markerMap[marker.line] = markerMap[marker.line] ?? .deleted
                continue
            }
            for line in marker.line..<(marker.line + max(marker.count, 1)) { markerMap[line] = marker.kind }
        }
    }

    func updateThickness(force: Bool = false) {
        let needed = max(3, String(lineIndex().count).count)
        guard force || needed != digits else { return }
        digits = needed
        let digitWidth = ("8" as NSString).size(withAttributes: [.font: font]).width
        let width = ceil(CGFloat(needed) * digitWidth + 14 + Self.arrowWidth + Self.markerGap + Self.markerWidth)
        if width != thickness {
            thickness = width
            onWidthChange?()
        }
        needsDisplay = true
    }

    /// The lines on screen, without those that are folded, and the first row of each
    func linesOnScreen() -> [(line: Int, row: NSRect)] {
        guard let codeView, let layoutManager = codeView.layoutManager, let container = codeView.textContainer else { return [] }
        let folds = folds()
        // The gutter is drawn before the text: the rows below what is folded may not be in their places yet
        if !folds.isEmpty { codeView.layOutToVisibleEnd() }
        let index = lineIndex()
        let starts = index.starts
        let length = codeView.string.utf16.count
        let glyphs = layoutManager.glyphRange(forBoundingRect: codeView.visibleRect, in: container)
        let visible = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        var lines: [(Int, NSRect)] = []
        var line = index.line(at: visible.location)
        while line < starts.count {
            let start = starts[line]
            if start > NSMaxRange(visible) { break }
            if let hidden = folds.hiddenRange(at: start) {
                // On to the first line after those that are folded, if there is one
                let next = index.line(at: NSMaxRange(hidden))
                if starts[next] < NSMaxRange(hidden) { break }
                line = next
                continue
            }
            var fragment: NSRect
            if start >= length {
                fragment = layoutManager.extraLineFragmentRect
                if fragment.isEmpty { fragment = NSRect(x: 0, y: 0, width: 0, height: layoutManager.defaultLineHeight(for: font)) }
            } else {
                fragment = layoutManager.lineFragmentRect(forGlyphAt: layoutManager.glyphIndexForCharacter(at: start),
                                                         effectiveRange: nil)
            }
            if fragment.minY + codeView.textContainerOrigin.y > codeView.visibleRect.maxY { break }
            lines.append((line, fragment))
            line += 1
        }
        return lines
    }

    override func draw(_ rect: NSRect) {
        backgroundColor.setFill()
        rect.fill()
        guard let codeView, let layoutManager = codeView.layoutManager else { return }
        let starts = lineIndex().starts
        let length = codeView.string.utf16.count
        let numberRight = arrowColumn.lowerBound - 2
        let folds = folds(), regions = isPointerInside ? regions() : nil
        for (line, row) in linesOnScreen() {
            let start = starts[line]
            var fragment = row
            let y = convert(NSPoint(x: 0, y: fragment.minY + codeView.textContainerOrigin.y), from: codeView).y

            let attributes: [NSAttributedString.Key: Any] = [
                .font: font, .foregroundColor: line == currentLine ? activeTextColor : textColor,
            ]
            let label = String(line + 1) as NSString
            let size = label.size(withAttributes: attributes)
            label.draw(at: NSPoint(x: numberRight - size.width, y: y + (fragment.height - size.height) / 2),
                       withAttributes: attributes)
            let isFolded = !folds.isEmpty && folds.fold(under: start) != nil
            if isFolded || regions?.region(under: line) != nil { drawArrow(y: y, height: fragment.height, isFolded: isFolded) }

            if let kind = markerMap[line] {
                // Down to the last row of a line that is wrapped
                let next = line + 1 < starts.count ? starts[line + 1] : length
                if kind != .deleted, start < next, next <= length {
                    let last = layoutManager.lineFragmentRect(forGlyphAt: layoutManager.glyphIndexForCharacter(at: next - 1),
                                                              effectiveRange: nil)
                    fragment.size.height = max(last.maxY - fragment.minY, fragment.height)
                }
                let x = thickness - Self.markerWidth - 2
                switch kind {
                case .added, .modified:
                    (kind == .added ? addedColor : modifiedColor).setFill()
                    NSRect(x: x, y: y, width: Self.markerWidth, height: fragment.height).fill()
                case .deleted:
                    // A small wedge at the top edge of the line the deleted text was above
                    deletedColor.setFill()
                    let path = NSBezierPath()
                    path.move(to: NSPoint(x: x - 2, y: y - 4))
                    path.line(to: NSPoint(x: x + Self.markerWidth + 1, y: y))
                    path.line(to: NSPoint(x: x - 2, y: y + 4))
                    path.close()
                    path.fill()
                }
            }
        }
    }
}
