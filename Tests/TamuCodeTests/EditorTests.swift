import AppKit
import Testing
import TamuCore
@testable import TamuCode

@MainActor
private func view(_ text: String, select: NSRange, indent: String = "    ", comment: String? = "//") -> CodeTextView {
    let textView = CodeTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
    textView.string = text
    textView.indentUnit = indent
    textView.commentMarks = { _ in CommentMarks(line: comment) }
    textView.setSelectedRange(select)
    return textView
}

/// Hands the text view an undo manager, as the editor's controller does
@MainActor
private final class UndoProvider: NSObject, NSTextViewDelegate {
    let undo = UndoManager()
    func undoManager(for view: NSTextView) -> UndoManager? { undo }

    /// Runs one user action as one undo group
    func group(_ action: () -> Void) {
        undo.beginUndoGrouping()
        action()
        undo.endUndoGrouping()
    }
}

@MainActor
@Suite struct LineEditingTests {
    @Test func moveLineDownAndUp() {
        let textView = view("a\nb\nc", select: NSRange(location: 0, length: 0))
        textView.moveLines(up: false)
        #expect(textView.string == "b\na\nc")
        #expect(textView.selectedRange().location == 2)
        textView.moveLines(up: false)
        #expect(textView.string == "b\nc\na")
        textView.moveLines(up: true)
        #expect(textView.string == "b\na\nc")
    }

    /// Moving across the empty last line works in both directions, also with a surrogate pair in the line
    @Test func moveAcrossTheEmptyLastLineIsSymmetric() {
        let textView = view("😀\n", select: NSRange(location: 0, length: 0))
        textView.moveLines(up: false)
        #expect(textView.string == "\n😀")
        #expect(textView.selectedRange().location == 1)
        textView.moveLines(up: true)
        #expect(textView.string == "😀\n")
    }

    @Test func duplicateAndDeleteTheLastLine() {
        let textView = view("x\ny", select: NSRange(location: 2, length: 0))
        textView.duplicateLines()
        #expect(textView.string == "x\ny\ny")
        textView.deleteLines()
        #expect(textView.string == "x\ny")
    }

    @Test func lineBlockFollowsTheSelection() {
        let textView = view("a\n\nb", select: NSRange(location: 0, length: 3))
        #expect(textView.selectedLineBlock() == NSRange(location: 0, length: 3)) // the empty line is included
        textView.deleteLines()
        #expect(textView.string == "b")
        // A selection that ends at the start of a line does not include that line
        let other = view("a\nb\nc", select: NSRange(location: 0, length: 2))
        #expect(other.selectedLineBlock() == NSRange(location: 0, length: 2))
    }

    @Test func toggleCommentKeepsTheIndentation() {
        let textView = view("    a\n      b\n", select: NSRange(location: 0, length: 12))
        textView.toggleComment()
        #expect(textView.string == "    // a\n    //   b\n")
        textView.toggleComment()
        #expect(textView.string == "    a\n      b\n")
    }

    /// A mark that is a word (REM in batch files) is one only on its own: the start of another word must not go away
    @Test func aCommentMarkThatIsAWordStandsAlone() {
        for line in ["REMOVE.exe", "REMOTE.cmd x", "REM.exe"] {
            let textView = view(line + "\n", select: NSRange(location: 0, length: 0), comment: "REM")
            textView.toggleComment()
            #expect(textView.string == "REM " + line + "\n")
            textView.toggleComment()
            #expect(textView.string == line + "\n")
        }
        for (commented, text) in [("REM note\n", "note\n"), ("REM\n", "\n"), ("REM\tnote\n", "\tnote\n"), ("  REM a\n  REM\n", "  a\n  \n")] {
            let textView = view(commented, select: NSRange(location: 0, length: commented.utf16.count - 1), comment: "REM")
            textView.toggleComment()
            #expect(textView.string == text)
        }
        // One line that is no comment: all of them become one, and come back as they were
        let mixed = view("REM a\nREMOVE b\n", select: NSRange(location: 0, length: 14), comment: "REM")
        mixed.toggleComment()
        #expect(mixed.string == "REM REM a\nREM REMOVE b\n")
        mixed.toggleComment()
        #expect(mixed.string == "REM a\nREMOVE b\n")
    }

    @Test func blockCommentWhenThereIsNoLineComment() {
        let textView = view("  <p>hi</p>\n", select: NSRange(location: 3, length: 0), comment: nil)
        textView.commentMarks = { _ in CommentMarks(block: ("<!--", "-->")) }
        textView.toggleComment()
        #expect(textView.string == "  <!-- <p>hi</p> -->\n")
        textView.toggleComment()
        #expect(textView.string == "  <p>hi</p>\n")
    }

    @Test func indentAndOutdentTheSelection() {
        let textView = view("a\nb\n", select: NSRange(location: 0, length: 3))
        textView.indentLines()
        #expect(textView.string == "    a\n    b\n")
        textView.outdentLines()
        #expect(textView.string == "a\nb\n")
    }

    @Test func insertLineAboveAndBelowKeepTheIndentation() {
        let textView = view("    a\n", select: NSRange(location: 5, length: 0))
        textView.insertLine(below: true)
        #expect(textView.string == "    a\n    \n")
        #expect(textView.selectedRange().location == 10)
        textView.setSelectedRange(NSRange(location: 2, length: 0))
        textView.insertLine(below: false)
        #expect(textView.string == "    \n    a\n    \n")
        #expect(textView.selectedRange().location == 4)
    }

    @Test func selectLinesGrowsLineByLine() {
        let textView = view("a\nb\nc", select: NSRange(location: 0, length: 0))
        textView.selectLines()
        #expect(textView.selectedRange() == NSRange(location: 0, length: 2))
        textView.selectLines()
        #expect(textView.selectedRange() == NSRange(location: 0, length: 4))
    }

    @Test func newlineBetweenBracketsIndents() {
        let textView = view("f() {}", select: NSRange(location: 5, length: 0))
        textView.insertNewline(nil)
        #expect(textView.string == "f() {\n    \n}")
        #expect(textView.selectedRange().location == 10)
    }

    @Test func closingBracketOnABlankLineGoesBackOneLevel() {
        let textView = view("{\n        ", select: NSRange(location: 10, length: 0))
        textView.insertText("}", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(textView.string == "{\n    }")
    }

    @Test func tabInsertsUpToTheNextStop() {
        let textView = view("ab", select: NSRange(location: 2, length: 0))
        textView.insertTab(nil)
        #expect(textView.string == "ab  ")
        textView.insertTab(nil)
        #expect(textView.string == "ab      ")
    }

    @Test func bracketsMatchOutsideStringsAndComments() {
        let textView = view("a(b[c]d)e", select: NSRange(location: 0, length: 0))
        #expect(textView.matchingBracket(at: 1) == 7)
        #expect(textView.matchingBracket(at: 5) == 3)
        #expect(textView.matchingBracket(at: 0) == nil)
        // The bracket inside a string is skipped
        let quoted = view("(\")\")", select: NSRange(location: 0, length: 0))
        quoted.isInStringOrComment = { (1...3).contains($0) }
        #expect(quoted.matchingBracket(at: 0) == 4)
        quoted.setSelectedRange(NSRange(location: 0, length: 0))
        quoted.jumpToMatchingBracket()
        #expect(quoted.selectedRange().location == 5)
    }

    @Test func lineCommandsAreUndoable() {
        let provider = UndoProvider()
        let textView = view("a\nb\nc", select: NSRange(location: 0, length: 0))
        textView.allowsUndo = true
        textView.delegate = provider
        provider.undo.groupsByEvent = false
        provider.group { textView.moveLines(up: false) }
        #expect(textView.string == "b\na\nc")
        provider.group { textView.toggleComment() }
        provider.undo.undo()
        #expect(textView.string == "b\na\nc")
        provider.undo.undo()
        #expect(textView.string == "a\nb\nc")
        provider.undo.redo()
        #expect(textView.string == "b\na\nc")
    }
}

/// The text in memory has LF only, however a string gets in
@MainActor
@Suite struct LineEndingInputTests {
    private func pasteboard(_ string: String) -> NSPasteboard {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("tamu-test-\(UUID().uuidString)"))
        pasteboard.clearContents()
        pasteboard.setString(string, forType: .string)
        return pasteboard
    }

    @Test func pastedCarriageReturnsAreNormalized() {
        let textView = view("[]", select: NSRange(location: 1, length: 0))
        let pasteboard = pasteboard("a\r\nb\r\n")
        defer { pasteboard.releaseGlobally() }
        // Like ⌘V, the choice of the pasteboard type is left to AppKit
        #expect(textView.readSelection(from: pasteboard))
        #expect(textView.string == "[a\nb\n]")
        #expect(textView.selectedRange().location == 5)
    }

    @Test func typedAndReplacedCarriageReturnsAreNormalized() {
        let textView = view("xy", select: NSRange(location: 1, length: 0))
        textView.insertText("1\r2", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(textView.string == "x1\n2y")
        textView.replaceCharacters(in: NSRange(location: 0, length: 1), with: "p\r\nq")
        #expect(textView.string == "p\nq1\n2y")
    }

    /// Undo has to be registered with the length that really went in. With the raw length (CRLF counted as
    /// two), undoing takes a neighboring character with it.
    @Test func undoAfterANormalizedPasteRestoresTheTextExactly() {
        let provider = UndoProvider()
        let textView = view("[]", select: NSRange(location: 1, length: 0))
        textView.allowsUndo = true
        textView.delegate = provider
        provider.undo.groupsByEvent = false
        let pasteboard = pasteboard("a\r\nb\r\n")
        defer { pasteboard.releaseGlobally() }
        provider.group { _ = textView.readSelection(from: pasteboard) }
        #expect(textView.string == "[a\nb\n]")
        provider.undo.undo()
        #expect(textView.string == "[]")
        provider.undo.redo()
        #expect(textView.string == "[a\nb\n]")

        provider.group { textView.insertText("1\r\n2", replacementRange: NSRange(location: 0, length: 1)) }
        #expect(textView.string == "1\n2a\nb\n]")
        provider.undo.undo()
        #expect(textView.string == "[a\nb\n]")
    }

    /// IME marked text sends no `textDidChange`; it still has to count as an edit
    @Test func markedTextMakesTheDocumentUnsaved() throws {
        let dir = try TempDir()
        var access = FileAccess()
        let document = Document(location: access.open(try dir.file("a.txt", "a\n")), environment: .quiet)
        let textView = CodeTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        textView.layoutManager?.replaceTextStorage(document.storage)
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0),
                               replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(document.storage.string == "かなa\n")
        #expect(document.isDirty)
        #expect(document.lineIndex == LineIndex(document.storage.mutableString))
    }
}

@MainActor
@Suite struct EditorControllerTests {
    private func open(_ dir: TempDir, _ name: String, _ content: String) throws -> Document {
        var access = FileAccess()
        return Document(location: access.open(try dir.file(name, content)), environment: .quiet)
    }

    @Test func showingADocumentPutsItsTextInTheView() throws {
        let dir = try TempDir()
        let controller = EditorController()
        let document = try open(dir, "a.py", "def f():\n  return 1\n")
        controller.show(document, appearance: .system())
        #expect(controller.textView.string == "def f():\n  return 1\n")
        #expect(controller.textView.textStorage === document.storage)
        #expect(controller.textView.indentUnit == "  ")
        #expect(controller.textView.commentMarks(NSRange(location: 0, length: 0))?.line == "#")
        #expect(controller.textView.indentAfterColon)
        #expect(controller.undoManager(for: controller.textView) === document.undoManager)
        #expect(!document.isDirty) // applying fonts and colors is not an edit
    }

    @Test func switchingDocumentsKeepsEachOnesSelection() throws {
        let dir = try TempDir()
        let controller = EditorController()
        let first = try open(dir, "a.txt", "first document\n")
        let second = try open(dir, "b.txt", "second\n")
        controller.show(first, appearance: .system())
        controller.textView.setSelectedRange(NSRange(location: 6, length: 0))
        controller.show(second, appearance: .system())
        #expect(first.savedSelection.location == 6)
        #expect(controller.textView.string == "second\n")
        controller.textView.setSelectedRange(NSRange(location: 3, length: 0))
        controller.show(first, appearance: .system())
        #expect(controller.textView.selectedRange().location == 6)
        #expect(second.savedSelection.location == 3)
    }

    /// After the last tab no other document takes the place of the closed one, and the text view kept its text
    @Test func theTextOfAClosedDocumentIsLetGo() throws {
        let dir = try TempDir()
        let controller = EditorController()
        let kept = try open(dir, "kept.txt", "kept\n")
        weak var storage: NSTextStorage?
        try autoreleasepool {
            let closed = try open(dir, "closed.txt", "closed\n")
            storage = closed.storage
            controller.show(closed, appearance: .system())
            controller.textView.setSelectedRange(NSRange(location: 7, length: 0))
            controller.letGo(of: kept) // not the one that is shown: nothing happens
            #expect(controller.textView.string == "closed\n")
            controller.letGo(of: closed)
            // SwiftUI does this once more while it takes the editor's view out of the window
            controller.show(closed, appearance: .system())
            // It may live on for a moment: what it still finds out is not about the next document
            #expect(closed.onDiffChanged == nil && closed.onTokensChanged == nil)
            #expect(closed.onReloaded == nil && closed.onBlameChanged == nil)
        }
        #expect(storage == nil)
        #expect(controller.document == nil)
        #expect(controller.textView.string.isEmpty)
        #expect(controller.textView.selectedRange() == NSRange(location: 0, length: 0))
        // The view goes on with the next one
        controller.show(kept, appearance: .system())
        #expect(controller.textView.string == "kept\n")
        #expect(controller.textView.textStorage === kept.storage)
    }

    @Test func typingInTheViewEditsTheDocumentAndCanBeUndone() throws {
        let dir = try TempDir()
        let controller = EditorController()
        let document = try open(dir, "a.txt", "one\n")
        controller.show(document, appearance: .system())
        document.undoManager.groupsByEvent = false
        document.undoManager.beginUndoGrouping()
        controller.textView.insertText("zero\r\n", replacementRange: NSRange(location: 0, length: 0))
        document.undoManager.endUndoGrouping()
        #expect(document.storage.string == "zero\none\n")
        #expect(document.isDirty)
        #expect(document.lineIndex.starts == [0, 5, 9])
        document.undoManager.undo()
        #expect(document.storage.string == "one\n")
        #expect(try document.save() == .unchanged) // back at the saved text
    }

    /// A view that does not clip is asked to draw far beyond its edges, and keeps a bitmap as large as that:
    /// 4 MB for the strip of line numbers. The container's clipping keeps the editor off the views above it.
    @Test func theEditorAndItsGutterDrawWithinTheirEdges() {
        let controller = EditorController()
        #expect(controller.container.clipsToBounds)
        #expect(controller.gutter.clipsToBounds)
    }

    @Test func cursorPositionFollowsTheSelection() throws {
        let dir = try TempDir()
        let controller = EditorController()
        let document = try open(dir, "a.txt", "one\ntwo\nthree\n")
        controller.show(document, appearance: .system())
        controller.textView.setSelectedRange(NSRange(location: 6, length: 0))
        #expect(document.cursorLine == 2)
        #expect(document.cursorColumn == 3)
        #expect(controller.gutter.currentLine == 1)
    }

    @Test func cursorPositionIsTheMovingEndOfASelection() throws {
        let dir = try TempDir()
        let controller = EditorController()
        let document = try open(dir, "a.txt", "one\ntwo\nthree\n")
        controller.show(document, appearance: .system())
        controller.textView.setSelectedRange(NSRange(location: 1, length: 0))
        // Extended down over two lines: the position follows the end, not the start
        controller.textView.setSelectedRange(NSRange(location: 1, length: 9))
        #expect(document.cursorLine == 3)
        #expect(document.cursorColumn == 3)
        #expect(controller.gutter.currentLine == 2)
        // Extended up from the same anchor: the position follows the start
        controller.textView.setSelectedRange(NSRange(location: 0, length: 1))
        #expect(document.cursorLine == 1)
        #expect(document.cursorColumn == 1)
    }

    @Test func revealSelectsTheLineColumnAndLength() throws {
        let dir = try TempDir()
        let controller = EditorController()
        let document = try open(dir, "a.txt", "one\ntwo words\nthree\n")
        controller.reveal(document, line: 2, column: 4, length: 5)
        #expect(controller.document === document)
        #expect(controller.textView.selectedRange() == NSRange(location: 8, length: 5))
        // Past the end of a line or of the text, it stops at the end
        controller.reveal(document, line: 1, column: 99, length: 0)
        #expect(controller.textView.selectedRange() == NSRange(location: 3, length: 0))
        controller.reveal(document, line: 99, column: 0, length: 0)
        #expect(controller.textView.selectedRange().location == document.storage.length)
        // Any number that can be typed into "go to line" is taken: nothing overflows
        controller.reveal(document, line: Int.min, column: Int.min, length: Int.min)
        #expect(controller.textView.selectedRange() == NSRange(location: 0, length: 0))
        controller.reveal(document, line: 2, column: Int.max, length: 0)
        #expect(controller.textView.selectedRange() == NSRange(location: 13, length: 0))
        controller.reveal(document, line: Int.max, column: Int.max, length: Int.max)
        #expect(controller.textView.selectedRange() == NSRange(location: document.storage.length, length: 0))
    }

    /// The text is laid out in parts, and a row that is not laid out yet has an estimated place, far from the one it gets.
    /// A file that was just opened (a search result, the file of a diff) went there, and the line was not on screen.
    @Test(arguments: [2, 300, 1500, 2990]) func aLineOfALongTextThatWasJustOpenedIsInTheMiddle(line: Int) throws {
        let dir = try TempDir()
        let controller = EditorController()
        controller.container.frame = NSRect(x: 0, y: 0, width: 900, height: 500)
        controller.container.layoutSubtreeIfNeeded()
        let text = (1...3000).map { "let line\($0) = \($0)\n" }.joined()
        let document = try open(dir, "long.swift", text)
        controller.reveal(document, line: line, column: 4, length: 4)

        let layoutManager = try #require(controller.textView.layoutManager)
        func distanceFromTheMiddle() -> CGFloat {
            let glyph = layoutManager.glyphIndexForCharacter(at: controller.textView.selectedRange().location)
            let row = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            return row.midY + controller.textView.textContainerOrigin.y - controller.textView.visibleRect.midY
        }
        // The first lines and the last ones cannot come that far
        let limit = line == 1500 || line == 300 ? 20 : controller.textView.visibleRect.height / 2
        #expect(abs(distanceFromTheMiddle()) < limit)
        // The rest is laid out later, and moves nothing
        layoutManager.ensureLayout(forCharacterRange: NSRange(location: 0, length: document.storage.length))
        #expect(abs(distanceFromTheMiddle()) < limit)
    }

    /// Going to a line (a search result, "go to line") shows the document as it is shown already: the note
    /// that says who changed the current line stays, and git is not asked again
    @Test func goingToALineKeepsTheNoteOnTheCurrentLine() async throws {
        let dir = try TempDir()
        let asks = Gate<Blame?>()
        var environment = DocumentEnvironment.quiet
        environment.blame = { _ in await asks.wait() }
        var access = FileAccess()
        let document = Document(location: access.open(try dir.file("a.txt", "one\ntwo\nthree\n")), environment: environment)
        let controller = EditorController()
        controller.show(document, appearance: .system(), blameIn: .en)
        try await drain { asks.arrivals == 1 }
        let ann = Blame.Commit(hash: String(repeating: "a", count: 40), author: "Ann", date: Date(timeIntervalSince1970: 0), summary: "first")
        asks.release(0, Blame(commits: [ann], lines: [0, 0, 0]))
        try await drain { document.blameCommit(ofLine: 0) != nil }

        controller.reveal(document, line: 2, column: 0, length: 0)
        #expect(document.blameCommit(ofLine: 1)?.author == "Ann")
        controller.hold(document, wraps: false)
        await drain()
        #expect(asks.arrivals == 1)

        // Its project was left and is back before the views had a turn: the note was given up, and is asked for again
        controller.hold(nil, wraps: false)
        document.setBlameWanted(false)
        controller.hold(document, wraps: false)
        try await drain { asks.arrivals == 2 }
    }

    /// A place that was asked for before the editor was there (the first search result that is opened) is
    /// gone to when the document is first shown, once
    @Test func aPlaceThatWaitedInTheDocumentIsGoneToWhenItIsShown() throws {
        let dir = try TempDir()
        let document = try open(dir, "a.txt", "one\ntwo words\nthree\n")
        document.pendingReveal = (line: 2, column: 4, length: 5)
        let controller = EditorController()
        controller.show(document, appearance: .system())
        #expect(controller.textView.selectedRange() == NSRange(location: 8, length: 5))
        #expect(document.pendingReveal?.line == nil)

        // Not again: the user has moved on since
        let other = try open(dir, "b.txt", "other\n")
        controller.textView.setSelectedRange(NSRange(location: 1, length: 0))
        controller.show(other, appearance: .system())
        controller.show(document, appearance: .system())
        #expect(controller.textView.selectedRange() == NSRange(location: 1, length: 0))

        // A place asked for while another document is shown is gone to at once
        other.pendingReveal = (line: 1, column: 2, length: 0)
        controller.show(other, appearance: .system())
        #expect(controller.textView.selectedRange() == NSRange(location: 2, length: 0))
    }

    /// After the text was replaced from disk, the view shows it and the selection stays inside it
    @Test func reloadedDocumentIsShownAgain() throws {
        let dir = try TempDir()
        let controller = EditorController()
        let document = try open(dir, "a.txt", "a long first version of the text\n")
        controller.show(document, appearance: .system())
        controller.textView.setSelectedRange(NSRange(location: 30, length: 0))
        try Data("short\n".utf8).write(to: dir.path("a.txt"))
        document.checkDisk()
        #expect(controller.textView.string == "short\n")
        #expect(controller.textView.selectedRange().location <= 6)
        #expect(!document.undoManager.canUndo)
    }

    @Test func editorCommandsReachTheTextView() throws {
        let dir = try TempDir()
        let controller = EditorController()
        let document = try open(dir, "a.swift", "let a = 1\nlet b = 2\n")
        controller.show(document, appearance: .system())
        controller.textView.setSelectedRange(NSRange(location: 0, length: 0))
        controller.perform(.duplicateLine)
        #expect(document.storage.string == "let a = 1\nlet a = 1\nlet b = 2\n")
        controller.perform(.toggleComment)
        #expect(document.storage.string.hasPrefix("let a = 1\n// let a = 1\n"))
        controller.perform(.deleteLine)
        #expect(document.storage.string == "let a = 1\nlet b = 2\n")
        controller.textView.setSelectedRange(NSRange(location: 4, length: 1))
        #expect(controller.selectedText == "a")
        controller.perform(.save) // not an editor command: ignored
        #expect(document.storage.string == "let a = 1\nlet b = 2\n")
    }

    /// CSS has no comment that ends with its line: `//` in front of a rule is not a comment there, and the
    /// rule would still apply. The languages built on it (SCSS, Less) do have one.
    @Test func aCommentInAStyleSheetIsOneItsLanguageKnows() throws {
        let dir = try TempDir()
        let controller = EditorController()
        let sheet = try open(dir, "a.css", "a { color: red; }\n")
        controller.show(sheet, appearance: .system())
        controller.textView.setSelectedRange(NSRange(location: 0, length: 0))
        controller.perform(.toggleComment)
        #expect(sheet.storage.string == "/* a { color: red; } */\n")
        controller.perform(.toggleComment)
        #expect(sheet.storage.string == "a { color: red; }\n")

        let sass = try open(dir, "a.scss", "a { color: red; }\n")
        controller.show(sass, appearance: .system())
        controller.textView.setSelectedRange(NSRange(location: 0, length: 0))
        controller.perform(.toggleComment)
        #expect(sass.storage.string == "// a { color: red; }\n")
        // What is no comment in CSS is not colored as one
        let css = Language.detect(URL(fileURLWithPath: "a.css"))
        #expect(!Lexer.tokenize("a { } // not a comment\n/* one */", language: css).contains { $0.kind == .comment && $0.location == 6 })
        #expect(Lexer.tokenize("a { } // not a comment\n/* one */", language: css).contains { $0.kind == .comment })
        #expect(Lexer.tokenize("a { } // a comment\n", language: Language.detect(URL(fileURLWithPath: "a.less"))).contains { $0.kind == .comment })
    }

    @Test func withoutAWindowTheEditorDoesNotHaveTheFocus() throws {
        let controller = EditorController()
        #expect(!controller.hasFocus)
        #expect(controller.selectedText == nil)
        // The first responder of a window behind another one does not count
        let window = NSWindow()
        let other = NSWindow()
        #expect(EditorController.isInputWindow(window, keyWindow: window))
        #expect(!EditorController.isInputWindow(window, keyWindow: other))
        #expect(EditorController.isInputWindow(window, keyWindow: nil))
    }

    // MARK: - Where typing goes

    /// A view that can take the keyboard, standing in for a viewer or a field
    private final class Focusable: NSView {
        override var acceptsFirstResponder: Bool { true }
    }

    private func offscreenWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled],
                              backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        return window
    }

    /// Opening a file, or coming back to it, must not need a click before typing works
    @Test func theEditorTakesTheKeyboardWhenItComesOnScreenAndNobodyHasIt() async {
        let controller = EditorController()
        let window = offscreenWindow()
        window.contentView?.addSubview(controller.container)
        await drain()
        #expect(window.firstResponder === controller.textView)

        // Away (a tab without an editor, the preview alone) and back
        controller.container.removeFromSuperview()
        #expect(window.firstResponder === window)
        window.contentView?.addSubview(controller.container)
        await drain()
        #expect(window.firstResponder === controller.textView)
    }

    @Test func theEditorDoesNotTakeTheKeyboardFromAnotherView() async {
        let controller = EditorController()
        let window = offscreenWindow()
        let other = Focusable(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        window.contentView?.addSubview(other)
        #expect(window.makeFirstResponder(other))
        window.contentView?.addSubview(controller.container)
        await drain()
        #expect(window.firstResponder === other)

        // Nor from a text field that is being edited (its field editor has the keyboard)
        let field = NSTextField(string: "query")
        field.frame = NSRect(x: 0, y: 20, width: 100, height: 22)
        window.contentView?.addSubview(field)
        #expect(window.makeFirstResponder(field))
        controller.container.removeFromSuperview()
        window.contentView?.addSubview(controller.container)
        await drain()
        #expect(window.firstResponder !== controller.textView)
        #expect(window.firstResponder !== window)
    }

    /// Switching from a viewer that had the keyboard: the editor comes in first, the viewer leaves after it
    @Test func theEditorTakesTheKeyboardWhenTheViewThatHadItLeavesInTheSameUpdate() async {
        let controller = EditorController()
        let window = offscreenWindow()
        let viewer = Focusable(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        window.contentView?.addSubview(viewer)
        #expect(window.makeFirstResponder(viewer))

        window.contentView?.addSubview(controller.container)
        viewer.removeFromSuperview()
        await drain()
        #expect(window.firstResponder === controller.textView)
    }

    @Test func changingTheFontSizeRestylesTheStorage() throws {
        let dir = try TempDir()
        let controller = EditorController()
        let document = try open(dir, "a.txt", "text\n")
        controller.show(document, appearance: .system(fontSize: 13))
        let before = document.storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        controller.show(document, appearance: .system(fontSize: 18))
        let after = document.storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        #expect(before?.pointSize == 13)
        #expect(after?.pointSize == 18)
        #expect(!document.isDirty)
    }
}

@MainActor
@Suite struct EditorAppearanceTests {
    /// The app can be set to the other appearance than the system's, and the system can change its own while
    /// the app runs: what counts is the appearance a color is drawn in, not the one it was made in
    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
    func theFaintColorsAreThoseOfTheAppearanceTheyAreDrawnIn(made: NSAppearance.Name) throws {
        var colors: EditorAppearance?
        try #require(NSAppearance(named: made)).performAsCurrentDrawingAppearance { colors = .system() }
        let editor = try #require(colors)
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            try #require(NSAppearance(named: name)).performAsCurrentDrawingAppearance {
                func drawn(_ color: NSColor) -> NSColor? { color.usingColorSpace(.sRGB) }
                #expect(drawn(editor.lineHighlight) == drawn(.labelColor.withAlphaComponent(0.05)))
                #expect(drawn(editor.indentGuide) == drawn(.labelColor.withAlphaComponent(0.14)))
                #expect(drawn(editor.bracketMatch) == drawn(.systemYellow.withAlphaComponent(0.35)))
            }
        }
    }

    /// The editor applies its appearance again when it changed, and is asked at every update of the window
    @Test func theSameAppearanceIsEqualToItself() {
        #expect(EditorAppearance.system() == EditorAppearance.system())
    }
}

@Suite struct SelectionHeadTests {
    private func range(_ start: Int, _ end: Int) -> NSRange { NSRange(location: start, length: end - start) }

    @Test func theHeadIsTheEndAwayFromWhereTheSelectionBegan() {
        var head = SelectionHead()
        #expect(head.follow(range(10, 10)) == 10)
        #expect(head.follow(range(10, 25)) == 25) // extended down
        #expect(head.follow(range(10, 40)) == 40)
        #expect(head.follow(range(10, 18)) == 18) // and back
        #expect(head.follow(range(4, 10)) == 4) // dragged across the anchor
        #expect(head.follow(range(0, 10)) == 0)
    }

    @Test func aSelectionMadeInOneStepHasItsHeadAtTheEnd() {
        var head = SelectionHead()
        _ = head.follow(range(30, 30))
        #expect(head.follow(range(0, 100)) == 100) // select all
        #expect(head.follow(range(0, 99)) == 99) // shrunk from the end
    }

    @Test func aWordSelectedByADoubleClickCanBeExtendedEitherWay() {
        var head = SelectionHead()
        _ = head.follow(range(12, 12)) // the click lands inside the word
        #expect(head.follow(range(10, 15)) == 15)
        #expect(head.follow(range(4, 15)) == 4) // extended to the left: the right end stayed
        #expect(head.follow(range(0, 15)) == 0)
    }

    @Test func aCaretStartsOver() {
        var head = SelectionHead()
        _ = head.follow(range(10, 20))
        #expect(head.follow(range(3, 3)) == 3)
        #expect(head.follow(range(1, 3)) == 1)
    }
}
