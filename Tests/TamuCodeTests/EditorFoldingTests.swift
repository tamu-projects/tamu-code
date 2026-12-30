import AppKit
import ObjectiveC
import Testing
import TamuCore
@testable import TamuCode

/// Puts pasteboards of the test's own in the place of the general one and the one with the search text: the
/// user's are neither read nor written.
@MainActor
private func withOwnPasteboards(_ body: (_ general: NSPasteboard) throws -> Void) rethrows {
    let general = NSPasteboard.withUniqueName(), find = NSPasteboard.withUniqueName()
    let methods: [(Selector, Any)] = [
        (NSSelectorFromString("generalPasteboard"), { _ in general } as @convention(block) (AnyObject) -> NSPasteboard),
        (NSSelectorFromString("pasteboardWithName:"), { _, name in
            name as String == NSPasteboard.Name.find.rawValue ? find : general
        } as @convention(block) (AnyObject, NSString) -> NSPasteboard),
    ]
    let replaced = methods.map { selector, block in
        let method = class_getInstanceMethod(object_getClass(NSPasteboard.self), selector)!
        return (method, method_setImplementation(method, imp_implementationWithBlock(block)))
    }
    defer {
        for (method, original) in replaced { method_setImplementation(method, original) }
        general.releaseGlobally()
        find.releaseGlobally()
    }
    try body(general)
}

/// Folding in the editor. What can be folded and how folds follow the edits is tested without a window
/// (`FoldRegionsTests`, `FoldsTests`).
@MainActor
@Suite struct EditorFoldingTests {
    private let dir = try! TempDir()
    private let controller = EditorController()
    private var view: CodeTextView { controller.textView }
    private var text: NSString { view.string as NSString }

    private static let source = "func a() {\n    one\n    two\n}\nlast(x)\n"

    init() {
        controller.container.frame.size.width = 800 // the window does this in the app
        controller.container.layout()
    }

    private func document(_ text: String = source, _ name: String = "a.swift") throws -> Document {
        var access = FileAccess()
        return Document(location: access.open(try dir.file(name, text)), environment: .quiet)
    }

    private func show(_ text: String = source, _ name: String = "a.swift", wraps: Bool = false) throws -> Document {
        let shown = try document(text, name)
        controller.show(shown, appearance: .system(), wraps: wraps)
        return shown
    }

    private func select(_ location: Int, _ length: Int = 0) { view.setSelectedRange(NSRange(location: location, length: length)) }

    /// The last row of the line where these characters first are
    private func row(_ part: String) throws -> NSRect {
        let layoutManager = try #require(view.layoutManager)
        layoutManager.ensureLayout(for: try #require(view.textContainer))
        let end = NSMaxRange(text.lineRange(for: text.range(of: part))) - 1
        return layoutManager.lineFragmentRect(forGlyphAt: layoutManager.glyphIndexForCharacter(at: end), effectiveRange: nil)
    }

    /// One user action, as one step of undo
    private func act(_ shown: Document, _ action: () -> Void) {
        shown.undoManager.groupsByEvent = false
        shown.undoManager.beginUndoGrouping()
        action()
        shown.undoManager.endUndoGrouping()
    }

    @Test(arguments: [false, true])
    func foldedLinesTakeNoRoomAndTheTextIsTheSame(wraps: Bool) throws {
        let long = Self.source.replacingOccurrences(of: "two", with: String(repeating: "two ", count: 100))
        let shown = try show(long, wraps: wraps)
        let height = try row("func").height
        let open = try row("}\n")
        controller.perform(.fold)
        #expect(try row("one").height == 0)
        #expect(try row("two").height == 0)
        #expect(try row("}\n").minY == height)
        #expect(try row("}\n").height == height)
        #expect(view.string == long && shown.storage.string == long)
        #expect(!shown.isDirty && !shown.undoManager.canUndo)
        #expect(shown.folds.all.count == 1)
        controller.perform(.unfold)
        #expect(shown.folds.isEmpty)
        #expect(try row("}\n") == open)
        #expect(view.layoutManager?.delegate == nil) // nothing is asked for a text without folds
    }

    @Test func theCommandsFoldTheLineOrTheBlockItIsIn() throws {
        let shown = try show("a {\n    b {\n        c\n    }\n}\nd {\n    e\n}\n")
        func folded() -> [Int] { shown.folds.all.map { shown.lineIndex.line(at: $0.header) } }
        select(text.range(of: "c").location)
        controller.perform(.fold)
        #expect(folded() == [1])
        #expect(view.selectedRange().location == text.range(of: "b {").location + 3) // out of what is hidden
        controller.perform(.fold) // folded already: the block around it
        #expect(folded() == [0, 1])
        #expect(view.selectedRange().location == 3)
        controller.perform(.unfold)
        #expect(folded() == [1])
        controller.perform(.foldAll)
        #expect(folded() == [0, 1, 5])
        controller.perform(.unfoldAll)
        #expect(folded().isEmpty)
        // Nothing around the last line
        select(text.length)
        controller.perform(.fold)
        #expect(folded().isEmpty)
        // A Markdown heading
        let notes = try show("# A\ntext\n\n# B\nmore\n", "a.md")
        controller.perform(.fold)
        #expect(notes.folds.hidden.map { text.substring(with: $0) } == ["text\n"])
    }

    /// Every key that moves the cursor or the end of a selection, next to what is folded: also after the text was
    /// laid out anew, in another size
    @Test(arguments: [13.0, 20.0])
    func theCursorGoesOverWhatIsFolded(size: Double) throws {
        let shown = try show()
        controller.perform(.fold)
        controller.show(shown, appearance: .system(fontSize: size), wraps: false)
        let end = text.range(of: "{").location + 1, close = text.range(of: "}").location
        func from(_ location: Int, _ move: (Any?) -> Void) -> NSRange {
            select(location)
            move(nil)
            return view.selectedRange()
        }
        func at(_ location: Int) -> NSRange { NSRange(location: location, length: 0) }
        #expect(from(end - 1, view.moveRight) == at(end))
        #expect(from(end, view.moveRight) == at(close))
        #expect(from(close, view.moveLeft) == at(end))
        #expect(from(end, view.moveWordRight) == at(close))
        #expect(from(close, view.moveWordLeft) == at(end))
        #expect(from(0, view.moveDown) == at(close))
        #expect(from(end, view.moveDown) == at(close + 1))
        #expect(from(close, view.moveUp) == at(0))
        #expect(from(3, view.moveToEndOfLine) == at(end))
        #expect(from(3, view.moveToRightEndOfLine) == at(end))
        #expect(from(3, view.moveToEndOfParagraph) == at(end))
        #expect(from(3, view.moveToEndOfDocument) == at(text.length))
        #expect(from(3, view.moveToEndOfLineAndModifySelection) == NSRange(location: 3, length: end - 3))
        // Selecting takes the line break of the header, then all that is hidden at once; back, both together
        #expect(from(end, view.moveRightAndModifySelection) == NSRange(location: end, length: 1))
        view.moveRightAndModifySelection(nil)
        #expect(view.selectedRange() == NSRange(location: end, length: close - end))
        #expect(from(close, view.moveLeftAndModifySelection) == NSRange(location: end, length: close - end))
        #expect(from(0, view.moveDownAndModifySelection) == NSRange(location: 0, length: close))
        #expect(from(close, view.moveUpAndModifySelection) == NSRange(location: 0, length: close))
        #expect(shown.folds.all.count == 1)
    }

    @Test func atTheEndOfTheTextTheCursorStaysOnTheHeader() throws {
        let shown = try show("a:\n    b\n    c", "a.py")
        controller.perform(.fold)
        select(2)
        view.moveRight(nil)
        #expect(view.selectedRange().location == 2)
        view.moveToEndOfDocument(nil)
        #expect(view.selectedRange().location == 2)
        view.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(view.string == "a:x\n    b\n    c")
        #expect(shown.folds.all.count == 1)
    }

    /// Text that is hidden does not go away unseen: the first time it is only shown
    @Test(arguments: ["delete", "type", "paste", "cut", "deleteLine", "backspace", "finder", "compose", "newline"])
    func anEditThatWouldTakeHiddenLinesShowsThemFirst(kind: String) throws {
        let shown = try show()
        controller.perform(.fold)
        let selection: NSRange
        if kind == "backspace" {
            selection = NSRange(location: text.range(of: "}").location, length: 0)
        } else {
            selection = NSRange(location: 5, length: text.range(of: "last").location - 5)
        }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        func edit() {
            switch kind {
            case "delete": view.deleteBackward(nil)
            case "type": view.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
            case "paste":
                board.clearContents()
                board.setString("pasted\r\ntext", forType: .string)
                _ = view.readSelection(from: board, type: .string)
            case "cut": view.delete(nil)
            case "deleteLine": view.deleteLines()
            case "backspace": view.deleteBackward(nil)
            case "newline": view.insertNewline(nil)
            case "finder":
                // What the find bar does to replace; a text view does not declare that it is its client
                let client = unsafeBitCast(view, to: NSTextFinderClient.self)
                if client.shouldReplaceCharacters?(inRanges: [NSValue(range: selection)], with: ["x"]) == true {
                    view.replaceCharacters(in: selection, with: "x")
                    client.didReplaceCharacters?()
                }
            case "compose":
                view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0),
                                   replacementRange: NSRange(location: NSNotFound, length: 0))
            default: Issue.record("unknown edit")
            }
        }
        view.setSelectedRange(selection)
        act(shown, edit)
        #expect(view.string == Self.source)
        #expect(!shown.isDirty)
        #expect(shown.folds.isEmpty)
        #expect(!view.hasMarkedText())
        #expect(view.selectedRange() == selection) // still there, to be made again
        #expect(try row("one").height > 0)
        act(shown, edit)
        #expect(view.string != Self.source)
        view.unmarkText()
        shown.undoManager.undo()
        #expect(view.string == Self.source)
    }

    private static let blocks = "a\n  x\n  x\nb x\n  x\nlast\n"

    /// A selection in several parts is edited part by part, each asked about by itself: the first would open
    /// what is hidden, and the next find it open. So none of the parts is ever hidden.
    @Test(arguments: [[4, 8], [4, 14], [10, 14], [4, 10], [4, 8, 10, 14]], ["delete", "cut", "paste", "type"])
    func aSelectionInPartsIsOpenedBeforeItIsEdited(places: [Int], kind: String) throws {
        let ranges = places.map { NSValue(range: NSRange(location: $0, length: 1)) }
        func edit() {
            switch kind {
            case "delete": view.deleteBackward(nil)
            case "cut": view.cut(nil)
            case "paste": view.paste(nil)
            default: view.insertText("new", replacementRange: NSRange(location: NSNotFound, length: 0))
            }
        }
        try withOwnPasteboards { general in
            general.setString("pasted", forType: .string)
            // What it is without folds
            let plain = try show(Self.blocks, "plain.txt")
            view.selectedRanges = ranges
            edit()
            let expected = view.string
            #expect(expected != Self.blocks)
            general.clearContents()
            general.setString("pasted", forType: .string)

            let shown = try show(Self.blocks)
            controller.perform(.foldAll)
            view.selectedRanges = ranges
            #expect(view.selectedRanges == ranges)
            for range in ranges { #expect(!shown.folds.hidesPart(of: range.rangeValue)) }
            edit()
            #expect(view.string == expected)
            shown.undoManager.undo()
            #expect(view.string == Self.blocks)

            // Selected first and folded then: the cursor is at a header, and nothing is selected any more
            controller.perform(.unfoldAll)
            view.selectedRanges = ranges
            controller.perform(.foldAll)
            #expect(view.selectedRanges.count == 1 && view.selectedRange().length == 0)
            #expect(shown.folds.hiddenRange(atCursor: view.selectedRange().location, in: text) == nil)
            withExtendedLifetime(plain) {}
        }
    }

    /// The find bar means exactly the characters it found: a selection that is made larger or smaller would
    /// replace others
    @Test func whatIsFoundIsSelectedAsItIs() throws {
        let source = "head\n  x\n  y\nlast\n"
        try withOwnPasteboards { _ in
            for (action, found) in [(NSTextFinder.Action.nextMatch, "head\n  x"), (.previousMatch, "head\n  x"),
                                    (.nextMatch, "y\nlast"), (.previousMatch, "y\nlast"), (.nextMatch, "head\n  x\n  y\nlast"),
                                    (.nextMatch, "x\n  y")] {
                let shown = try show(source)
                let range = text.range(of: found)
                view.setSelectedRange(range)
                view.performTextFinderAction(FinderActionSender(.setSearchString))
                // From the other end, and from a selection that shares an end with what is found
                for from in [NSRange(location: action == .nextMatch ? 0 : text.length, length: 0),
                             NSRange(location: range.location, length: 0), NSRange(location: NSMaxRange(range), length: 0)] {
                    controller.perform(.unfoldAll)
                    view.setSelectedRange(NSRange(location: 0, length: 0))
                    controller.perform(.fold)
                    #expect(shown.folds.all.count == 1)
                    view.setSelectedRange(from)
                    // From within a match there is nothing to find, folded or not
                    let start = view.selectedRange().location
                    if start > range.location, start < NSMaxRange(range) { continue }
                    view.performTextFinderAction(FinderActionSender(action))
                    #expect(view.selectedRange() == range, "\(found.debugDescription) from \(from)")
                    #expect(shown.folds.isEmpty)
                }
            }
        }
    }

    /// Replacing goes on from what was found: the same text comes out as without folds. All at once is held up
    /// while some of the matches are hidden, and leaves what could be done again as it was.
    @Test func whatIsReplacedIsWhatWasFound() throws {
        try withOwnPasteboards { _ in
            @MainActor func finder(_ action: NSTextFinder.Action) { view.performTextFinderAction(FinderActionSender(action)) }
            for (source, found) in [("head\n  x\n  y\nlast\n", "head\n  x"), (Self.blocks, "x"), ("a\n  b\n    c\n  d\ne\n", "c\n  d")] {
                let shown = try show(source)
                view.setSelectedRange(text.range(of: found))
                finder(.setSearchString)
                select(0)
                controller.perform(.foldAll)
                finder(.nextMatch)
                finder(.replace)
                #expect(view.string == NSString(string: source).replacingCharacters(in: NSString(string: source).range(of: found), with: ""))

                let again = try show(source)
                select(0)
                view.insertText("typed", replacementRange: NSRange(location: NSNotFound, length: 0))
                again.undoManager.undo()
                select(0)
                controller.perform(.foldAll)
                finder(.replaceAll)
                #expect(view.string == source)
                #expect(again.undoManager.canRedo && !again.undoManager.canUndo)
                finder(.replaceAll)
                #expect(view.string == source.replacingOccurrences(of: found, with: ""))
                withExtendedLifetime(shown) {}
            }
        }
    }

    /// "Replace All in Selection", held up, goes on to select every match in the text: made again, it would replace
    /// those outside of the selection too
    @Test(arguments: [("head\n  x\n  y\nlast\nx after\n", 14), ("head\n  x\n  y x\nx last\nx after\n", 17),
                      ("head\n  x\nlast\nb\n  x\nend", 11), ("a\n  x\nb\n  x\nc\n  y\nd\n" + String(repeating: "\n", count: 50) + "x\n", 21)])
    func replacingInTheSelectionStaysInIt(source: String, end: Int) throws {
        let selection = NSRange(location: 0, length: end)
        let expected = NSString(string: source).replacingOccurrences(of: "x", with: "", range: selection)
        // Made again at once, or in another event
        for isLater in [false, true] {
            try withOwnPasteboards { _ in
                let shown = try show(source)
                view.setSelectedRange(text.range(of: "x"))
                view.performTextFinderAction(FinderActionSender(.setSearchString))
                select(0)
                view.insertText("typed", replacementRange: NSRange(location: NSNotFound, length: 0))
                shown.undoManager.undo()
                select(0)
                controller.perform(.foldAll)
                view.setSelectedRange(selection)
                view.performTextFinderAction(FinderActionSender(.replaceAllInSelection))
                #expect(view.string == source)
                #expect(view.selectedRanges == [NSValue(range: selection)])
                #expect(shown.undoManager.canRedo && !shown.undoManager.canUndo)
                if isLater { view.putAside = nil }
                view.performTextFinderAction(FinderActionSender(.replaceAllInSelection))
                #expect(view.string == expected)
                shown.undoManager.undo()
                #expect(view.string == source)
            }
        }
    }

    /// What was kept for a replacement that was held up is not there for what comes after it
    @Test func afterAReplacementWasHeldUpSearchingGoesOn() async throws {
        let shown = try show("head\n  x\n  y\nlast\nx after\n")
        let short = try document("x", "b.swift")
        @MainActor func holdUp() {
            controller.show(shown, appearance: .system(), wraps: false)
            view.setSelectedRange(NSRange(location: 7, length: 1))
            view.performTextFinderAction(FinderActionSender(.setSearchString))
            select(0)
            controller.perform(.fold)
            view.setSelectedRange(NSRange(location: 0, length: 14))
            view.performTextFinderAction(FinderActionSender(.replaceAllInSelection))
            #expect(view.selectedRange() == NSRange(location: 0, length: 14))
            #expect(view.putAside?.isHeldUp == true)
        }
        /// Another event is handled. One that was waiting already comes before anything that was put off. (Taken
        /// from a real `NSApplication`, the test process ended there, and reported success.)
        var event: NSEvent?
        view.currentEvent = { event }
        @MainActor func takeUpNextEvent() throws {
            event = try #require(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                                                    windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0))
        }
        try withOwnPasteboards { _ in
            holdUp()
            // Another text, still in the same event
            controller.show(short, appearance: .system(), wraps: false)
            view.performTextFinderAction(FinderActionSender(.nextMatch))
            #expect(view.selectedRange() == NSRange(location: 0, length: 1))

            try takeUpNextEvent()
            holdUp()
            try takeUpNextEvent()
            view.performTextFinderAction(FinderActionSender(.nextMatch))
            #expect(view.selectedRange() == NSRange(location: 18, length: 1))
            view.performTextFinderAction(FinderActionSender(.previousMatch))
            #expect(view.selectedRange() == NSRange(location: 7, length: 1))
            view.performTextFinderAction(FinderActionSender(.selectAll))
            #expect(view.selectedRanges.count == 2)

            // What is deleted then is what was found, and not what was selected before
            holdUp()
            try takeUpNextEvent()
            view.performTextFinderAction(FinderActionSender(.nextMatch))
            try takeUpNextEvent()
            view.deleteBackward(nil)
            #expect(view.string == "head\n  x\n  y\nlast\n after\n")
            shown.undoManager.undo()
            holdUp()
        }
        await withCheckedContinuation { next in DispatchQueue.main.async { next.resume() } }
        #expect(view.putAside == nil)
    }

    @Test func aMatchThatCrossesFoldsInsideOneAnotherOpensAllOfThem() throws {
        let shown = try show("a\n  b\n    c\n  d\ne\n")
        controller.perform(.foldAll)
        #expect(shown.folds.all.count == 2)
        let range = text.range(of: "c\n  d")
        view.selectedRanges = [NSValue(range: range)]
        #expect(view.selectedRange() == range)
        #expect(shown.folds.isEmpty)
    }

    /// Text that is being composed cannot be hidden: AppKit takes it out and puts it in again as the cursor leaves
    /// it, and the first half would be held up
    @Test(arguments: [NSRange(location: 2, length: 0), NSRange(location: 0, length: 2)])
    func whatIsBeingComposedIsNotFolded(selected: NSRange) throws {
        let shown = try show("head\n  a\n  b\nother\n  c\nlast\n")
        select(text.range(of: "a\n").location, 1)
        view.setMarkedText("かな", selectedRange: selected, replacementRange: NSRange(location: NSNotFound, length: 0))
        let composing = "head\n  かな\n  b\nother\n  c\nlast\n"
        #expect(view.string == composing)
        controller.gutter.onToggleFold?(0)
        #expect(view.string == composing && view.hasMarkedText() && shown.folds.isEmpty)
        controller.perform(.fold)
        #expect(view.string == composing && view.hasMarkedText() && shown.folds.isEmpty)
        // The rest can be
        controller.perform(.foldAll)
        #expect(view.string == composing && view.hasMarkedText())
        #expect(shown.folds.hidden.map { text.substring(with: $0) } == ["  c\n"])
        controller.gutter.onToggleFold?(3)
        #expect(view.string == composing && view.hasMarkedText() && shown.folds.isEmpty)
        view.insertText("仮名", replacementRange: NSRange(location: NSNotFound, length: 0))
        let done = "head\n  仮名\n  b\nother\n  c\nlast\n"
        #expect(view.string == done)
        controller.gutter.onToggleFold?(0)
        #expect(view.string == done && shown.folds.all.count == 1)
        try shown.save()
        #expect(try dir.read("a.swift") == done)
    }

    /// Held up, a cut or a paste leaves everything as it was: also what can be done again, and the pasteboard
    @Test(arguments: ["cut", "paste", "plain", "service"])
    func aCutOrPasteThatIsHeldUpLeavesNoTrace(kind: String) throws {
        try withOwnPasteboards { general in
            @MainActor func fill() {
                general.clearContents()
                general.setString("from\r\nelsewhere", forType: .string)
                general.setString("another kind", forType: NSPasteboard.PasteboardType("public.utf16-external-plain-text"))
            }
            @MainActor func edit() {
                switch kind {
                case "cut": view.cut(nil)
                case "paste": view.paste(nil)
                case "plain": view.pasteAsPlainText(nil)
                default: _ = view.readSelection(from: general)
                }
            }
            for history in ["none", "undo", "redo"] {
                let shown = try show()
                if history != "none" {
                    view.setSelectedRange(NSRange(location: text.length, length: 0))
                    view.insertText("typed", replacementRange: NSRange(location: NSNotFound, length: 0))
                }
                if history == "redo" { shown.undoManager.undo() }
                let before = NSString(string: view.string)
                select(0)
                controller.perform(.fold)
                let selection = NSRange(location: 5, length: text.range(of: "last").location - 5)
                view.setSelectedRange(selection)
                fill()
                let count = general.changeCount
                edit()
                #expect(view.string == before as String, "\(history)")
                #expect(shown.folds.isEmpty && view.selectedRange() == selection)
                #expect(shown.undoManager.canUndo == (history == "undo"), "\(history)")
                #expect(shown.undoManager.canRedo == (history == "redo"), "\(history)")
                #expect(general.changeCount == count)
                edit()
                #expect(view.string == before.replacingCharacters(in: selection, with: kind == "cut" ? "" : "from\nelsewhere"))
                // Without an event in between, what was typed before is part of the same step
                shown.undoManager.undo()
                #expect(view.string == Self.source)
            }
        }
    }

    /// The commands that change quotes and dashes make an edit for each: the first would open what is hidden, and
    /// the others go through
    @Test(arguments: ["checkTextInDocument:", "checkTextInSelection:", "replaceQuotesInSelection:", "replaceDashesInSelection:"])
    func substitutionsShowHiddenLinesFirst(command: String) throws {
        let source = "head\n  \"one\" -- x\n  \"two\" -- y\nlast\n"
        view.isAutomaticQuoteSubstitutionEnabled = true
        view.isAutomaticDashSubstitutionEnabled = true
        func perform() { view.perform(Selector((command)), with: nil) }
        let plain = try show(source, "plain.txt")
        view.selectAll(nil)
        perform()
        let expected = view.string
        #expect(expected != source)

        let shown = try show(source)
        select(0)
        view.insertText("typed", replacementRange: NSRange(location: NSNotFound, length: 0))
        shown.undoManager.undo()
        select(0)
        controller.perform(.fold)
        view.selectAll(nil)
        perform()
        #expect(view.string == source)
        #expect(shown.folds.isEmpty)
        #expect(shown.undoManager.canRedo && !shown.undoManager.canUndo)
        view.selectAll(nil)
        perform()
        #expect(view.string == expected)
        // Nothing to change among the hidden lines: they stay folded
        let other = try show("\"a\"\nhead\n  one\n", "b.swift")
        select(text.range(of: "head").location)
        controller.perform(.fold)
        view.selectAll(nil)
        perform()
        #expect(other.folds.all.count == 1)
        withExtendedLifetime(plain) {}
    }

    /// A last line without a line break goes on with what is added after it
    @Test func whatIsAddedToAHiddenLastLineIsShown() throws {
        let shown = try show("a\n  b")
        controller.perform(.fold)
        try dir.file("a.swift", "a\n  bXY")
        shown.checkDisk()
        #expect(view.string == "a\n  bXY")
        #expect(shown.folds.isEmpty)
        // An undo that puts the end of the line back
        select(text.length)
        act(shown) { view.deleteBackward(nil) }
        select(0)
        controller.perform(.fold)
        shown.undoManager.undo()
        #expect(view.string == "a\n  bXY")
        #expect(shown.folds.isEmpty)
    }

    /// Without wrapping, folding does not scroll sideways; and the cursor stays in sight
    @Test func foldingKeepsThePlaceInALongLine() throws {
        let long = String(repeating: "word ", count: 200)
        let shown = try show("\(long){\n    one\n}\n")
        select(700)
        view.scrollRangeToVisible(NSRange(location: 700, length: 0))
        let x = view.visibleRect.minX
        #expect(x > 1000)
        for command in [CommandID.fold, .unfold] {
            controller.perform(command)
            #expect(view.visibleRect.minX == x)
        }
        // Wrapped, and back: the cursor would be far to the right
        controller.show(shown, appearance: .system(), wraps: true)
        #expect(view.visibleRect.minX == 0)
        controller.show(shown, appearance: .system(), wraps: false)
        let layoutManager = try #require(view.layoutManager)
        #expect(view.visibleRect.minX < layoutManager.location(forGlyphAt: 700).x && layoutManager.location(forGlyphAt: 700).x < view.visibleRect.maxX)
        // From within a block to the end of its long header
        select(text.range(of: "one").location)
        view.scrollRangeToVisible(view.selectedRange())
        controller.perform(.fold)
        #expect(layoutManager.location(forGlyphAt: view.selectedRange().location).x < view.visibleRect.maxX)
        // The cursor at the very end of the text, on a long line without a line break
        let last = try show("a\n\(long)", "b.swift", wraps: true)
        select(text.length)
        view.scrollRangeToVisible(view.selectedRange())
        controller.show(last, appearance: .system(), wraps: false)
        #expect(view.visibleRect.maxX > 5000)
    }

    /// A long line is looked at, and folded: what is left on screen is short, and would be out of sight
    @Test func foldingALongLineShowsWhatIsLeft() throws {
        let shown = try show("head\n    \(String(repeating: "word ", count: 400))\nlast\n")
        view.scrollRangeToVisible(NSRange(location: 1000, length: 0))
        select(0)
        #expect(view.visibleRect.minX > 1000)
        controller.gutter.onToggleFold?(0)
        #expect(shown.folds.all.count == 1)
        #expect(view.visibleRect.minX == 0)
    }

    /// Nothing goes away: these open what is folded and go on
    @Test func editsThatKeepTheTextAreMadeAtOnce() throws {
        var shown = try show()
        controller.perform(.fold)
        view.selectAll(nil)
        view.indentLines()
        #expect(view.string == "    func a() {\n        one\n        two\n    }\n    last(x)\n")
        #expect(shown.folds.isEmpty)

        shown = try show()
        controller.perform(.fold)
        view.moveLines(up: false)
        #expect(view.string == "    one\nfunc a() {\n    two\n}\nlast(x)\n")
        #expect(shown.folds.isEmpty)

        // The header alone: its lines stay folded
        shown = try show()
        controller.perform(.fold)
        view.toggleComment()
        #expect(view.string == "// " + Self.source)
        #expect(shown.folds.all.count == 1)
        #expect(try row("one").height == 0)
        view.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
        select(text.range(of: "last").location)
        view.insertText("y", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(shown.folds.hidden.map { text.substring(with: $0) } == ["    one\n    two\n"])
        // A line break in it would leave them under another line
        select(text.range(of: "{").location + 1)
        view.insertNewline(nil)
        #expect(shown.folds.isEmpty)
        #expect(try row("one").height > 0)
    }

    /// An undo in hidden lines is made at once, and gives back the very text
    @Test func undoGoesThroughFoldedLines() throws {
        let shown = try show()
        select(text.range(of: "two").location)
        act(shown) { view.insertText("new ", replacementRange: NSRange(location: NSNotFound, length: 0)) }
        select(text.range(of: "one").location, 3)
        act(shown) { view.insertText("1", replacementRange: NSRange(location: NSNotFound, length: 0)) }
        let edited = view.string
        select(0)
        controller.perform(.fold)
        shown.undoManager.undo()
        #expect(shown.folds.isEmpty)
        #expect(try row("one").height > 0)
        controller.perform(.unfoldAll)
        select(0)
        controller.perform(.fold)
        shown.undoManager.undo()
        #expect(view.string == Self.source)
        select(0)
        controller.perform(.fold)
        shown.undoManager.redo()
        shown.undoManager.redo()
        #expect(view.string == edited)
    }

    @Test func whatIsLookedForIsOpened() throws {
        let shown = try show("a(\n    b {\n        needle\n    }\n)\n")
        func foldAll() {
            select(0)
            controller.perform(.foldAll)
            #expect(shown.folds.all.count == 2)
        }
        // What the find bar selects
        foldAll()
        view.setSelectedRange(text.range(of: "needle"))
        #expect(shown.folds.isEmpty)
        #expect(view.selectedRange() == text.range(of: "needle"))
        // A line to go to, with and without something to select there; only what hides it is opened
        foldAll()
        controller.reveal(shown, line: 3, column: 8, length: 0)
        #expect(shown.folds.isEmpty)
        #expect(view.selectedRange().location == text.range(of: "needle").location)
        foldAll()
        controller.reveal(shown, line: 2, column: 4, length: 1)
        #expect(shown.folds.all.count == 1)
        #expect(view.selectedRange() == text.range(of: "b"))
        // The other bracket: here it is on the line after what is folded, and there within
        foldAll()
        select(1)
        view.jumpToMatchingBracket()
        #expect(view.selectedRange().location == text.range(of: ")").location + 1)
        #expect(shown.folds.all.count == 2)
        let other = try show("a(b,\n    c)\nd\n")
        controller.perform(.fold)
        select(1)
        view.jumpToMatchingBracket()
        #expect(view.selectedRange().location == text.range(of: ")").location + 1)
        #expect(other.folds.isEmpty)
    }

    @Test func savingWritesTheHiddenLinesToo() throws {
        let shown = try show()
        controller.perform(.fold)
        select(text.length)
        view.insertText("end", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(shown.folds.all.count == 1)
        try shown.save()
        #expect(try dir.read("a.swift") == Self.source + "end")
    }

    @Test func foldsStayWithTheirDocument() throws {
        let first = try show()
        controller.perform(.fold)
        let second = try show("x\n    y\n", "b.swift")
        #expect(second.folds.isEmpty)
        #expect(try row("y").height > 0)
        controller.show(first, appearance: .system(), wraps: false)
        #expect(first.folds.all.count == 1)
        #expect(try row("one").height == 0)
        // Another font size lays everything out anew
        controller.show(first, appearance: .system(fontSize: 20), wraps: false)
        #expect(try row("one").height == 0)
        #expect(try row("}\n").minY == row("func").height)
    }

    /// A file that is changed by another program: what changed is shown, the rest stays folded
    @Test func whatChangedOnDiskIsShown() throws {
        let block = "a {\n    one\n}\nb {\n    two\n}\nc {\n    three\n}\n"
        let shown = try show(block)
        controller.perform(.foldAll)
        #expect(shown.folds.all.count == 3)
        try dir.file("a.swift", "new\n" + block.replacingOccurrences(of: "two", with: "2"))
        shown.checkDisk()
        #expect(shown.folds.hidden.map { text.substring(with: $0) } == ["    three\n"])
        try dir.file("a.swift", "new\n" + block.replacingOccurrences(of: "two", with: "2").replacingOccurrences(of: "2\n", with: "2\n    3\n"))
        shown.checkDisk()
        #expect(shown.folds.hidden.map { text.substring(with: $0) } == ["    three\n"])
        #expect(try row("three").height == 0)
        #expect(try row("one").height > 0)
        #expect(try row("3\n").height > 0)
    }

    @Test func theMarkAndTheArrowOpenAndFold() throws {
        let shown = try show("x\n" + Self.source)
        let gutter = controller.gutter
        gutter.frame.size.height = 400
        func height(_ part: String) throws -> CGFloat {
            gutter.convert(NSPoint(x: 0, y: try row(part).midY + view.textContainerOrigin.y), from: view).y
        }
        #expect(gutter.foldableLine(at: try height("x")) == nil)
        #expect(gutter.foldableLine(at: try height("func")) == 1)
        #expect(gutter.foldableLine(at: try height("one")) == nil)
        #expect(gutter.foldableLine(at: 390) == nil) // below the text
        gutter.onToggleFold?(1)
        #expect(shown.folds.all.count == 1)
        #expect(gutter.foldableLine(at: try height("func")) == 1)
        #expect(gutter.foldableLine(at: try height("}\n")) == nil)
        let mark = try #require(view.foldMark(of: shown.folds.hidden[0]))
        let header = try row("func")
        #expect(mark.minX > header.minX && mark.midY == header.midY + view.textContainerOrigin.y)
        gutter.onToggleFold?(1)
        #expect(shown.folds.isEmpty)
    }

    /// The gutter is drawn before the text, from the rows as they are then
    @Test func theNumbersAreNextToTheirLines() throws {
        let shown = try show("a {\n    b\n}\nc {\n    d\n    e\n}\n\nf\n")
        func check(_ lines: [Int]) throws {
            let found = controller.gutter.linesOnScreen()
            #expect(found.map(\.line) == lines)
            let layoutManager = try #require(view.layoutManager)
            layoutManager.ensureLayout(for: try #require(view.textContainer))
            for (number, row) in found.dropLast() { // the last one is empty
                let glyph = layoutManager.glyphIndexForCharacter(at: shown.lineIndex.starts[number])
                #expect(layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil) == row, "line \(number)")
            }
        }
        try check([0, 1, 2, 3, 4, 5, 6, 7, 8, 9])
        controller.perform(.fold)
        try check([0, 2, 3, 4, 5, 6, 7, 8, 9])
        controller.perform(.foldAll)
        try check([0, 2, 3, 6, 7, 8, 9])
        controller.perform(.unfold)
        try check([0, 1, 2, 3, 6, 7, 8, 9])
        controller.show(shown, appearance: .system(fontSize: 18), wraps: false)
        try check([0, 1, 2, 3, 6, 7, 8, 9])
        controller.perform(.unfoldAll)
        try check([0, 1, 2, 3, 4, 5, 6, 7, 8, 9])
    }

    /// Folding far above and below what is on screen does not move it
    @Test func theTextOnScreenStaysThereWhenOtherPartsAreFolded() throws {
        let shown = try show((0..<300).map { "func f\($0)() {\n    one\n    two\n    three\n}\n\n" }.joined())
        let cursor = text.range(of: "func f150").location
        controller.reveal(shown, line: shown.lineIndex.line(at: cursor) + 1, column: 0, length: 0)
        func distance() throws -> CGFloat {
            let layoutManager = try #require(view.layoutManager)
            return layoutManager.lineFragmentRect(forGlyphAt: layoutManager.glyphIndexForCharacter(at: cursor), effectiveRange: nil).minY
                - view.visibleRect.minY
        }
        let before = try distance()
        #expect(before > 50)
        for command in [CommandID.foldAll, .unfoldAll] {
            controller.perform(command)
            #expect(abs(try distance() - before) < 1, "\(command)")
            #expect(view.selectedRange().location == cursor)
        }
        // From within a block: its header takes the place of what was there, on screen
        controller.reveal(shown, line: shown.lineIndex.line(at: cursor) + 4, column: 0, length: 0)
        controller.perform(.foldAll)
        #expect(view.selectedRange().location == cursor + "func f150() {".utf16.count)
        #expect(try distance() >= 0 && distance() < controller.scrollView.contentSize.height)
    }

    /// Typed anywhere, with anything folded: the text is the one it would be without folds, or it is as it was
    /// and what the selection hid is open
    @Test func typingNeverChangesWhatIsNotOnScreen() throws {
        let shown = try show("a {\n    b {\n        c\n    }\n    d\n}\ne {\n    f\n\n    g\n}\nh\n")
        var random = SplitMix(state: 11)
        for _ in 0..<400 {
            let line = Int.random(in: 0..<shown.lineIndex.count, using: &random)
            select(shown.lineIndex.starts[line])
            controller.perform([.fold, .fold, .fold, .foldAll, .unfold].randomElement(using: &random)!)
            let start = Int.random(in: 0...text.length, using: &random)
            select(start)
            select(start, Int.random(in: 0...min(12, text.length - start), using: &random))
            // A copy: `as NSString` would be the text of the view itself
            let before = NSString(string: view.string), selection = view.selectedRange(), folds = shown.folds
            let new = ["x", "", "\n", "}\n"].randomElement(using: &random)!
            view.insertText(new, replacementRange: NSRange(location: NSNotFound, length: 0))
            if folds.hidesPart(of: selection) {
                #expect(view.string == before as String)
                #expect(!shown.folds.hidesPart(of: selection))
            } else if new != "}\n" { // a bracket can move back by a level
                #expect(view.string == before.replacingCharacters(in: selection, with: new))
            }
            let layoutManager = try #require(view.layoutManager)
            layoutManager.ensureLayout(for: try #require(view.textContainer))
            for line in shown.lineIndex.starts.indices.dropLast() {
                let end = shown.lineIndex.starts[line + 1] - 1
                let row = layoutManager.lineFragmentRect(forGlyphAt: layoutManager.glyphIndexForCharacter(at: end), effectiveRange: nil)
                #expect((row.height == 0) == (shown.folds.hiddenRange(at: end) != nil))
            }
        }
    }
}
