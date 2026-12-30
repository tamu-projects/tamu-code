import AppKit
import TamuCore

/// Where the editor's text is laid out. While long lines are wrapped, the later rows of a line begin where its
/// indentation ends, so that a block of code or a list keeps its shape.
///
/// The indentation is not a paragraph style: that would be an attribute for every line in the document's
/// storage, to be changed with every edit.
final class EditorTextContainer: NSTextContainer {
    /// Long lines are wrapped at the width of the container
    var wraps = false
    /// The width of a space in the editor's font, and how many of them a tab reaches over
    var columnWidth: CGFloat = 0
    var tabWidth = 4
    /// Where the line of text that has the character begins
    var lineStart: (Int) -> Int = { $0 }

    /// "Simple" containers are not asked for the rectangle of each row
    override var isSimpleRectangularTextContainer: Bool { !wraps }

    override func lineFragmentRect(forProposedRect proposed: NSRect, at character: Int,
                                   writingDirection: NSWritingDirection,
                                   remaining: UnsafeMutablePointer<NSRect>?) -> NSRect {
        var rect = super.lineFragmentRect(forProposedRect: proposed, at: character, writingDirection: writingDirection,
                                          remaining: remaining)
        guard wraps, columnWidth > 0, let text = layoutManager?.textStorage?.mutableString else { return rect }
        let start = lineStart(character)
        guard start < character, character <= text.length else { return rect }
        // A deep indentation leaves at least half of the width to the text
        let limit = Int(size.width / 2 / columnWidth)
        let indent = CGFloat(Indentation.hangingColumns(in: text, from: start, tabWidth: tabWidth, limit: limit)) * columnWidth
        rect.origin.x += indent
        rect.size.width -= indent
        return rect
    }
}

/// A place in the text and how far below the upper edge of the editor its row is
struct EditorPlace: Equatable {
    var character: Int
    var offset: CGFloat
}
