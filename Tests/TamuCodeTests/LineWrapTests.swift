import AppKit
import Testing
import TamuCore
@testable import TamuCode

/// Wrapped lines in the editor. Which tabs wrap is decided by the workspace (`WorkspaceTests`).
@MainActor
@Suite struct LineWrapTests {
    private let dir = try! TempDir()
    private let controller = EditorController()

    init() { resize(width: 800) } // the window does this in the app

    private func document(_ text: String, _ name: String = "a.txt") throws -> Document {
        var access = FileAccess()
        return Document(location: access.open(try dir.file(name, text)), environment: .quiet)
    }

    /// The rows of the text as they are laid out: where each begins and the text in it
    private func rows() throws -> [(x: CGFloat, y: CGFloat, text: String)] {
        let layoutManager = try #require(controller.textView.layoutManager)
        let text = controller.textView.string as NSString
        var rows: [(CGFloat, CGFloat, String)] = []
        layoutManager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: layoutManager.numberOfGlyphs)) { rect, _, _, glyphs, _ in
            let characters = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            rows.append((rect.minX, rect.minY, text.substring(with: characters)))
        }
        return rows
    }

    private func resize(width: CGFloat) {
        controller.container.frame.size.width = width
        controller.container.layout()
    }

    @Test func aLongLineTakesSeveralRowsThatBeginAtItsIndentation() throws {
        // The first character is one the editor's font does not have: the columns are still those of the font
        let long = "    - " + String(repeating: "word ", count: 60)
        let text = "日本\n\(long)\nend\n"
        let shown = try document(text)
        controller.show(shown, appearance: .system(), wraps: true)
        let rows = try rows()
        #expect(rows.count > 4)
        #expect(rows.map(\.text).joined() == text)
        #expect(rows[0].x == 0 && rows[1].x == 0 && rows.last?.x == 0)
        let space = (" " as NSString).size(withAttributes: [.font: EditorAppearance.system().font]).width
        for row in rows[2..<(rows.count - 1)] { #expect(abs(row.x - 4 * space) < 0.01) }
        #expect(!controller.scrollView.hasHorizontalScroller)
        #expect(controller.textView.frame.width == controller.scrollView.contentSize.width)
        #expect(!shown.isDirty)
        #expect(shown.storage.string == text)

        // The same view goes back to one row for a line
        controller.show(shown, appearance: .system(), wraps: false)
        #expect(try self.rows().map(\.text) == ["日本\n", long + "\n", "end\n"])
        #expect(controller.scrollView.hasHorizontalScroller)
        #expect(controller.textView.frame.width > controller.scrollView.contentSize.width)
    }

    @Test func aDeepIndentationLeavesHalfOfTheWidthToTheText() throws {
        let shown = try document(String(repeating: " ", count: 70) + String(repeating: "word ", count: 60))
        controller.show(shown, appearance: .system(), wraps: true)
        let width = try #require(controller.textView.textContainer).size.width
        let later = try rows().dropFirst()
        #expect(later.count > 3)
        for row in later { #expect(row.x > width / 2 - 10 && row.x <= width / 2) }
    }

    @Test func eachTabKeepsItsOwnWay() throws {
        let long = String(repeating: "word ", count: 100)
        let prose = try document(long, "a.txt"), code = try document(long, "a.swift")
        controller.show(prose, appearance: .system(), wraps: true)
        controller.show(code, appearance: .system(), wraps: false)
        #expect(try rows().count == 1)
        controller.show(prose, appearance: .system(), wraps: true)
        #expect(try rows().count > 1)
        // Going to a place in the file says nothing about wrapping
        controller.reveal(prose, line: 1, column: 400, length: 0)
        #expect(controller.wraps)
        #expect(controller.textView.selectedRange().location == 400)
    }

    @Test func theCurrentLineIsAllOfItsRows() throws {
        let shown = try document("a\n" + String(repeating: "word ", count: 100) + "\nb\n")
        controller.show(shown, appearance: .system(), wraps: true)
        let rows = try rows()
        let last = try #require(rows.lastIndex { $0.text.contains("word") })
        controller.textView.setSelectedRange(NSRange(location: 300, length: 0))
        let line = try #require(controller.textView.currentLineRect())
        let inset = controller.textView.textContainerOrigin.y
        #expect(line.minY == rows[1].y + inset)
        #expect(line.maxY == rows[last + 1].y + inset)
    }

    /// Another width breaks the lines elsewhere: the same height would be another place in the text
    @Test func theTextOnScreenStaysThereWhenTheWidthChanges() throws {
        let line = String(repeating: "some words of a paragraph ", count: 20) + "\n"
        let shown = try document(String(repeating: line, count: 300))
        controller.show(shown, appearance: .system(), wraps: true)
        let width = controller.container.frame.width
        let target = line.utf16.count * 150
        func distance(of character: Int) throws -> CGFloat {
            let layoutManager = try #require(controller.textView.layoutManager)
            let glyph = layoutManager.glyphIndexForCharacter(at: character)
            return layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY
                + controller.textView.textContainerOrigin.y - controller.textView.visibleRect.minY
        }
        controller.reveal(shown, line: 151, column: 0, length: 0)
        let before = try distance(of: target)
        #expect(before > 0 && before < controller.scrollView.contentSize.height)
        // Dragged narrower and back in small steps, and wrapped or not
        for step in 1...20 { resize(width: width - CGFloat(step * 13)) }
        #expect(abs(try distance(of: target) - before) < 1)
        for step in (0..<20).reversed() { resize(width: width - CGFloat(step * 13)) }
        #expect(abs(try distance(of: target) - before) < 1)
        controller.show(shown, appearance: .system(), wraps: false)
        #expect(abs(try distance(of: target) - before) < 1)
        controller.show(shown, appearance: .system(), wraps: true)
        #expect(abs(try distance(of: target) - before) < 1)

        // Scrolled away from the cursor it is the first row that stays, also over another tab
        controller.textView.setSelectedRange(NSRange(location: 0, length: 0))
        #expect(abs(try distance(of: target) - before) < 1)
        let other = try document("other\n", "b.txt")
        controller.show(other, appearance: .system(), wraps: true)
        resize(width: width - 200)
        controller.show(shown, appearance: .system(), wraps: true)
        let visible = try #require(controller.textView.layoutManager).glyphRange(forBoundingRect: controller.textView.visibleRect,
                                                                               in: try #require(controller.textView.textContainer))
        #expect(NSLocationInRange(target, visible))
    }
}
