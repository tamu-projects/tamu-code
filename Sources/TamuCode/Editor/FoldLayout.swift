import AppKit
import TamuCore

/// Takes the folded lines off the screen: their rows get no height and are not drawn. The text and its attributes
/// stay as they are, and so do its glyphs: a character without one counts to the row before, and the keys that
/// move the cursor lose their way there.
final class FoldingLayoutManager: NSLayoutManager {
    var folds: () -> Folds = { Folds() }

    override func drawGlyphs(forGlyphRange glyphs: NSRange, at origin: NSPoint) {
        forEachPartOnScreen(of: glyphs) { super.drawGlyphs(forGlyphRange: $0, at: origin) }
    }

    override func drawBackground(forGlyphRange glyphs: NSRange, at origin: NSPoint) {
        forEachPartOnScreen(of: glyphs) { super.drawBackground(forGlyphRange: $0, at: origin) }
    }

    private func forEachPartOnScreen(of glyphs: NSRange, _ draw: (NSRange) -> Void) {
        let folds = folds()
        guard !folds.isEmpty else { return draw(glyphs) }
        let characters = characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        var start = characters.location
        func part(to end: Int) {
            guard end > start else { return }
            let part = NSIntersectionRange(glyphRange(forCharacterRange: NSRange(location: start, length: end - start),
                                                      actualCharacterRange: nil), glyphs)
            if part.length > 0 { draw(part) }
        }
        for hidden in folds.hidden(endingAfter: start) {
            guard hidden.location < NSMaxRange(characters) else { break }
            part(to: hidden.location)
            start = NSMaxRange(hidden)
        }
        part(to: NSMaxRange(characters))
    }
}

/// Gives the rows of folded lines no height. It is the layout manager's delegate only while something is folded;
/// without it nothing is asked for the text as it is laid out.
final class FoldLayout: NSObject, NSLayoutManagerDelegate {
    var folds: () -> Folds = { Folds() }

    func layoutManager(_ layoutManager: NSLayoutManager, shouldSetLineFragmentRect rect: UnsafeMutablePointer<NSRect>,
                       lineFragmentUsedRect usedRect: UnsafeMutablePointer<NSRect>,
                       baselineOffset: UnsafeMutablePointer<CGFloat>, in container: NSTextContainer,
                       forGlyphRange range: NSRange) -> Bool {
        guard folds().hiddenRange(at: layoutManager.characterIndexForGlyph(at: range.location)) != nil else { return false }
        rect.pointee.size.height = 0
        // The width stays: without it the keys that extend a selection made one of several pieces
        usedRect.pointee.size.height = 0
        baselineOffset.pointee = 0
        return true
    }
}
