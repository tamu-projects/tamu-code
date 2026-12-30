import AppKit
import TamuCore
import UniformTypeIdentifiers

/// The editor's text view: highlight of the current line, automatic indentation, and the line editing commands.
/// Every edit goes through `replace(_:with:select:)`, so that undo is registered and the change is announced.
///
/// The text in memory has LF line endings only. Every way a string gets in from outside normalizes CR: a CR
/// that stays would be written as CR CR LF when the file is saved with CRLF.
final class CodeTextView: NSTextView {
    var lineHighlightColor = NSColor.clear
    var indentUnit = "    "
    var lineComment: String?
    var blockComment: (open: String, close: String)?
    /// Indent after a line that ends with a colon (Python, YAML)
    var indentAfterColon = false
    /// Tells whether an offset lies in a string or a comment, where brackets are not matched
    var isInStringOrComment: (Int) -> Bool = { _ in false }

    private var text: NSString { string as NSString }

    // MARK: - Current line

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        if selectedRange().length == 0, let line = currentLineRect(), line.intersects(rect) {
            lineHighlightColor.setFill()
            line.fill()
        }
        drawIndentGuides(in: rect)
        drawFoldMarks(in: rect)
        drawLineNote(in: rect)
    }

    // MARK: - The note after the current line

    /// What to write after the line the cursor is on (who last changed it); nil writes nothing. Asked at
    /// every redraw of that line. The note is only drawn: it is never part of the text.
    var lineNote: (() -> String?)?
    var lineNoteColor = NSColor.clear

    private func drawLineNote(in rect: NSRect) {
        guard selectedRange().length == 0, let layoutManager, let line = currentLineRect(), line.intersects(rect),
              let note = lineNote?(), !note.isEmpty, let font else { return }
        // Where the line's own text ends: in its last row, when it is wrapped
        let caret = selectedRange().location
        var row = layoutManager.extraLineFragmentRect
        var used = layoutManager.extraLineFragmentUsedRect
        if !(caret >= text.length && (text.length == 0 || text.character(at: text.length - 1) == 10)) {
            let end = wraps ? NSMaxRange(text.lineRange(for: NSRange(location: caret, length: 0))) - 1 : caret
            let glyph = layoutManager.glyphIndexForCharacter(at: min(end, max(text.length - 1, 0)))
            row = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            used = layoutManager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
        }
        if row.isEmpty { row = line.offsetBy(dx: 0, dy: -textContainerOrigin.y) } // a text without a character
        // After the mark of a folded line
        let folds = folds()
        if !folds.isEmpty,
           let hidden = folds.hiddenRange(at: NSMaxRange(text.lineRange(for: NSRange(location: caret, length: 0)))),
           let mark = foldMark(of: hidden) {
            used.size.width = mark.maxX - textContainerOrigin.x - used.minX
        }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: max(font.pointSize - 1, 9)), .foregroundColor: lineNoteColor,
        ]
        let size = (note as NSString).size(withAttributes: attributes)
        let gap = font.pointSize * 3
        (note as NSString).draw(at: NSPoint(x: textContainerOrigin.x + used.maxX + gap,
                                            y: textContainerOrigin.y + row.minY + (row.height - size.height) / 2),
                                withAttributes: attributes)
    }

    // MARK: - Folded lines

    /// What is folded in the text that is shown
    var folds: () -> Folds = { Folds() }
    /// Opens the folds for which the closure says so
    var unfold: (_ isOpened: (Folds.Fold) -> Bool) -> Void = { _ in }
    var foldMarkColor = NSColor.clear

    /// Lays out the text from its start to the last row on screen. The text is laid out in parts, as they are
    /// needed: after lines were hidden or shown, the rows below them are in their places only once those are done.
    func layOutToVisibleEnd() {
        guard let layoutManager, let textContainer else { return }
        let folds = folds(), length = text.length
        var done = 0
        while true {
            let glyphs = layoutManager.glyphRange(forBoundingRect: visibleRect, in: textContainer)
            var end = NSMaxRange(layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil))
            // What is on screen goes further once more is hidden. Hidden lines are taken in one step: a screen
            // at a time, a long block took seconds
            if let hidden = folds.hiddenRange(at: end) { end = min(NSMaxRange(hidden) + 1, length) }
            guard end > done else { return }
            layoutManager.ensureLayout(forCharacterRange: NSRange(location: 0, length: end))
            done = end
        }
    }

    /// The mark at the end of the line that the hidden ones are folded under
    func foldMark(of hidden: NSRange) -> NSRect? {
        guard let layoutManager, let font, hidden.location > 0, hidden.location <= text.length else { return nil }
        let glyph = layoutManager.glyphIndexForCharacter(at: hidden.location - 1)
        let row = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let used = layoutManager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
        return NSRect(x: used.maxX + font.pointSize * 0.4, y: row.minY + 2, width: font.pointSize * 1.7, height: row.height - 4)
            .offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
    }

    /// The marks on screen and what each stands for
    private func foldMarks(in rect: NSRect) -> [(mark: NSRect, hidden: NSRange)] {
        let folds = folds()
        guard !folds.isEmpty, let layoutManager, let textContainer else { return [] }
        let area = rect.offsetBy(dx: -textContainerOrigin.x, dy: -textContainerOrigin.y)
        let shown = layoutManager.characterRange(forGlyphRange: layoutManager.glyphRange(forBoundingRect: area, in: textContainer),
                                                 actualGlyphRange: nil)
        return folds.hidden(endingAfter: shown.location).prefix { $0.location <= NSMaxRange(shown) }
            .compactMap { hidden in foldMark(of: hidden).map { ($0, hidden) } }
    }

    private func drawFoldMarks(in rect: NSRect) {
        for (mark, _) in foldMarks(in: rect) where mark.intersects(rect) {
            foldMarkColor.withAlphaComponent(0.18).setFill()
            NSBezierPath(roundedRect: mark, xRadius: 3, yRadius: 3).fill()
            foldMarkColor.setFill()
            let size = max(mark.width / 11, 1.5)
            for i in -1...1 {
                NSBezierPath(ovalIn: NSRect(x: mark.midX + CGFloat(i) * size * 2.4 - size / 2, y: mark.midY - size / 2,
                                            width: size, height: size)).fill()
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let (_, hidden) = foldMarks(in: visibleRect).first(where: { $0.mark.contains(point) }) {
            unfold { $0.hidden.location == hidden.location }
            return
        }
        super.mouseDown(with: event)
    }

    /// The find bar selects with this what it has found, and what it replaces next is what is selected: these very
    /// characters, so what hides some of them is opened. (Selecting with the keys, the mouse or Select All does
    /// not come through here.)
    override var selectedRanges: [NSValue] {
        get { super.selectedRanges }
        set {
            let current = super.selectedRanges, event = currentEvent()
            if current.contains(where: { $0.rangeValue.length > 0 }), newValue.count == 1, newValue[0].rangeValue.length == 0 {
                putAside = PutAside(selection: current, event: event)
                // It is all done in one event. The next can come before this, when it was waiting already.
                DispatchQueue.main.async { [weak self] in self?.putAside = nil }
            } else if let putAside, putAside.isHeldUp, putAside.event === event {
                super.selectedRanges = putAside.selection
                return
            }
            openFolds(in: newValue.map(\.rangeValue))
            super.selectedRanges = newValue
        }
    }

    /// The selection the find bar takes away while it replaces all matches at once. When hidden lines hold that
    /// up it puts the selection back, but after "in Selection" it goes on to select every match in the text; the
    /// user would make the edit again with those. So until it is over the selection stays what it was.
    struct PutAside {
        let selection: [NSValue]
        /// The event in which it was taken away
        let event: NSEvent?
        var isHeldUp = false
    }
    var putAside: PutAside?
    /// The event that is being handled
    var currentEvent: () -> NSEvent? = { NSApp?.currentEvent }

    /// Opens what hides a part of the ranges, which are in order. False when nothing does.
    @discardableResult
    func openFolds(in ranges: [NSRange]) -> Bool {
        let folds = folds()
        guard !folds.isEmpty else { return false }
        let hiding = folds.hiding(partsOf: ranges.filter { $0.length > 0 })
        if !hiding.isEmpty { unfold(hiding.contains) }
        return !hiding.isEmpty
    }

    /// Moves what is replaced or keeps it, as moving and indenting lines do: nothing of it goes away
    private var keepsWhatItReplaces = false

    /// Opens the folds an edit reaches, before it is made. False when it would take away or replace text that was
    /// hidden: then the text is only shown, and the edit has to be made again. An undo is never held up: the
    /// text would no longer be the one the undo after it was recorded for.
    private func openFolds(reachedBy ranges: [NSRange], with replacements: [String]) -> Bool {
        let folds = folds()
        guard !folds.isEmpty else { return true }
        let takesHidden = ranges.contains { folds.hidesPart(of: $0) }
        var reached: Set<Folds.Fold> = []
        for (range, replacement) in zip(ranges, replacements) {
            reached.formUnion(folds.reached(byReplacing: range, with: replacement))
        }
        if !reached.isEmpty { unfold(reached.contains) }
        return !takesHidden || keepsWhatItReplaces || undoManager?.isUndoing == true || undoManager?.isRedoing == true
    }

    // MARK: - Indentation guides

    var indentGuideColor = NSColor.clear

    /// A thin line down each level of indentation, on the lines that are being drawn. The later rows of a
    /// wrapped line get those of the line, as far as they are to the left of its text. The width of a level is
    /// the one the tab stops have (`defaultParagraphStyle`, set together with the font).
    private func drawIndentGuides(in rect: NSRect) {
        // No color is the setting that turns the guides off
        guard indentGuideColor != .clear, let layoutManager, let textContainer, text.length > 0,
              let step = defaultParagraphStyle?.defaultTabInterval, step > 0 else { return }
        let origin = textContainerOrigin
        let left = origin.x + textContainer.lineFragmentPadding
        let area = rect.offsetBy(dx: -origin.x, dy: -origin.y)
        let glyphs = layoutManager.glyphRange(forBoundingRect: area, in: textContainer)
        let text = self.text
        let unit = indentUnit
        indentGuideColor.setFill()
        var count: Int?
        layoutManager.enumerateLineFragments(forGlyphRange: glyphs) { fragment, _, _, range, _ in
            guard fragment.height > 0 else { return } // folded
            let start = layoutManager.characterIndexForGlyph(at: range.location)
            let isFirstRow = start == 0 || text.character(at: start - 1) == 10
            if isFirstRow || count == nil {
                let line = isFirstRow ? start : text.lineRange(for: NSRange(location: start, length: 0)).location
                count = Indentation.guideCount(in: text, lineStart: line, unit: unit)
            }
            for level in 0..<(count ?? 0) {
                let x = CGFloat(level) * step
                if !isFirstRow, x >= fragment.minX { break }
                NSRect(x: (left + x).rounded(), y: fragment.minY + origin.y,
                       width: 1, height: fragment.height).fill(using: .sourceOver)
            }
        }
    }

    /// Long lines are wrapped: one line of the text can take several rows
    private var wraps: Bool { (textContainer as? EditorTextContainer)?.wraps == true }

    /// The rectangle of the line the cursor is on, all its rows, across the whole view

    func currentLineRect() -> NSRect? {
        guard let layoutManager else { return nil }
        let caret = selectedRange().location
        var rect: NSRect
        if caret >= text.length && (text.length == 0 || text.character(at: text.length - 1) == 10) {
            rect = layoutManager.extraLineFragmentRect
            if rect.isEmpty && text.length == 0 {
                rect = NSRect(x: 0, y: 0, width: 0, height: layoutManager.defaultLineHeight(for: font ?? .systemFont(ofSize: 13)))
            }
        } else {
            func row(of character: Int) -> NSRect {
                layoutManager.lineFragmentRect(forGlyphAt: layoutManager.glyphIndexForCharacter(at: character), effectiveRange: nil)
            }
            if wraps {
                let line = text.lineRange(for: NSRange(location: caret, length: 0))
                rect = row(of: line.location).union(row(of: max(NSMaxRange(line) - 1, line.location)))
            } else {
                rect = row(of: min(caret, max(text.length - 1, 0)))
            }
        }
        rect.origin.x = 0
        rect.size.width = max(bounds.width, visibleRect.maxX)
        rect.origin.y += textContainerOrigin.y
        return rect
    }

    // MARK: - Typing

    override func insertNewline(_ sender: Any?) {
        let selection = selectedRange()
        let lineStart = text.lineRange(for: NSRange(location: selection.location, length: 0)).location
        let before = text.substring(with: NSRange(location: lineStart, length: selection.location - lineStart))
        let indent = String(before.prefix { $0 == " " || $0 == "\t" })
        let last = before.trimmingCharacters(in: .whitespaces).last
        let next: Character? = NSMaxRange(selection) < text.length
            ? Character(UnicodeScalar(text.character(at: NSMaxRange(selection))) ?? " ") : nil

        var extra = ""
        if let last, "{[(".contains(last) || (indentAfterColon && last == ":") { extra = indentUnit }
        if !extra.isEmpty, let last, let next, Self.closer(for: last) == next {
            // {|} becomes {, an indented empty line with the cursor, and }
            let inserted = "\n" + indent + extra + "\n" + indent
            let caret = selection.location + ("\n" + indent + extra).utf16.count
            replace(selection, with: inserted, select: NSRange(location: caret, length: 0))
        } else {
            replace(selection, with: "\n" + indent + extra, select: nil)
        }
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        let inserted = (string as? String) ?? (string as? NSAttributedString)?.string ?? ""
        if inserted.utf16.contains(13) {
            super.insertText(LineEnding.normalize(inserted), replacementRange: replacementRange)
            return
        }
        let selection = selectedRange()
        // A closing bracket typed on a line of whitespace only goes back one level
        if ["}", "]", ")"].contains(inserted), selection.length == 0, replacementRange.location == NSNotFound {
            let lineStart = text.lineRange(for: NSRange(location: selection.location, length: 0)).location
            let before = text.substring(with: NSRange(location: lineStart, length: selection.location - lineStart))
            if !before.isEmpty && before.allSatisfy({ $0 == " " || $0 == "\t" }) {
                let outdented = Self.removeOneIndent(before, unit: indentUnit)
                super.insertText(outdented + inserted, replacementRange: NSRange(location: lineStart, length: before.utf16.count))
                return
            }
        }
        super.insertText(string, replacementRange: replacementRange)
    }

    override func insertTab(_ sender: Any?) {
        let selection = selectedRange()
        if selection.length > 0 && text.substring(with: selection).contains("\n") {
            indentLines()
            return
        }
        if indentUnit == "\t" {
            super.insertTab(sender)
            return
        }
        let lineStart = text.lineRange(for: NSRange(location: selection.location, length: 0)).location
        let column = selection.location - lineStart
        let width = indentUnit.count
        replace(selection, with: String(repeating: " ", count: width - column % width), select: nil)
    }

    override func insertBacktab(_ sender: Any?) { outdentLines() }

    // MARK: - Cut and paste

    // With hidden lines in the selection these only show them, like any edit that would take them away. It is
    // decided before AppKit begins: held up in the middle, it leaves an empty step of undo behind, with which
    // what could be done again is lost, and has changed the pasteboard already.
    override func cut(_ sender: Any?) {
        if !openFolds(in: selectedRanges.map(\.rangeValue)) { super.cut(sender) }
    }
    override func paste(_ sender: Any?) {
        if !openFolds(in: selectedRanges.map(\.rangeValue)) { super.paste(sender) }
    }
    override func pasteAsPlainText(_ sender: Any?) {
        if !openFolds(in: selectedRanges.map(\.rangeValue)) { super.pasteAsPlainText(sender) }
    }
    override func pasteAsRichText(_ sender: Any?) {
        if !openFolds(in: selectedRanges.map(\.rangeValue)) { super.pasteAsRichText(sender) }
    }

    /// What a service gives back. It can come in several kinds, which are tried one after the other: the second
    /// would find open what the first was held up by.
    override func readSelection(from pboard: NSPasteboard) -> Bool {
        let range = rangeForUserTextChange
        return range.location != NSNotFound && !openFolds(in: [range]) && super.readSelection(from: pboard)
    }

    /// Quotes, dashes and words that a menu command or the substitutions panel changes, in the whole text or in
    /// the selection: one edit for each of them, after all were found
    override func handleTextCheckingResults(_ results: [NSTextCheckingResult], forRange range: NSRange,
                                            types: NSTextCheckingTypes, options: [NSSpellChecker.OptionKey: Any] = [:],
                                            orthography: NSOrthography, wordCount: Int) {
        let changed = results.filter { $0.replacementString != nil }.map(\.range).sorted { $0.location < $1.location }
        guard !openFolds(in: changed) else { return }
        super.handleTextCheckingResults(results, forRange: range, types: types, options: options,
                                        orthography: orthography, wordCount: wordCount)
    }

    // MARK: - Strings from outside (always normalized to LF)

    /// Paste and drop
    override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        // For ⌘V AppKit picks the old NSStringPboardType, so every plain text type is handled
        if Self.isPlainText(type), let pasted = pboard.string(forType: type), pasted.utf16.contains(13) {
            let range = rangeForUserTextChange
            guard range.location != NSNotFound else { return false }
            let normalized = LineEnding.normalize(pasted)
            return replace(range, with: normalized, select: NSRange(location: range.location + normalized.utf16.count, length: 0))
        }
        return super.readSelection(from: pboard, type: type)
    }

    static func isPlainText(_ type: NSPasteboard.PasteboardType) -> Bool {
        type == .string || type.rawValue == "NSStringPboardType"
            || (UTType(type.rawValue)?.conforms(to: .plainText) ?? false)
    }

    /// The find bar's replace (NSTextFinderClient) and IME marked text
    override func replaceCharacters(in range: NSRange, with string: String) {
        super.replaceCharacters(in: range, with: Self.lineFeedsOnly(string))
    }

    /// Undo is registered here. The two paths above hand the raw string (with CRLF) to this method before they
    /// call `replaceCharacters`. It must be registered with the length that really goes in (after normalizing):
    /// otherwise the undo covers a wrong range and takes neighboring characters with it.
    /// The singular `shouldChangeText(in:replacementString:)` comes through here as well.
    /// Every edit is asked for here, so this is also where hidden lines are kept from going away unseen.
    override func shouldChangeText(inRanges affectedRanges: [NSValue], replacementStrings: [String]?) -> Bool {
        let replacements = replacementStrings?.map(Self.lineFeedsOnly)
        // Without strings only attributes change
        if let replacements, !openFolds(reachedBy: affectedRanges.map(\.rangeValue), with: replacements) {
            putAside?.isHeldUp = true
            return false
        }
        putAside = nil
        return super.shouldChangeText(inRanges: affectedRanges, replacementStrings: replacements)
    }

    /// An input method that starts to write over a selection with hidden lines in it is told to start over: held
    /// up any later, it would go on with a composition the text does not have
    override func setMarkedText(_ string: Any, selectedRange selection: NSRange, replacementRange: NSRange) {
        let replaced = replacementRange.location != NSNotFound ? replacementRange : selectedRange()
        let marked = (string as? String) ?? (string as? NSAttributedString)?.string ?? ""
        // One that goes on replaces only what it wrote itself, which is on screen
        guard hasMarkedText() || openFolds(reachedBy: [replaced], with: [marked]) else {
            inputContext?.discardMarkedText()
            return
        }
        super.setMarkedText(string, selectedRange: selection, replacementRange: replacementRange)
    }

    private static func lineFeedsOnly(_ string: String) -> String {
        string.utf16.contains(13) ? LineEnding.normalize(string) : string
    }

    // MARK: - Line editing commands

    /// The whole lines the selection touches. A line the selection merely ends at the start of is not included
    /// (that is how `lineRange` behaves).
    func selectedLineBlock() -> NSRange {
        text.lineRange(for: selectedRange())
    }

    func indentLines() {
        transformLines { lines in lines.map { $0.isEmpty ? $0 : self.indentUnit + $0 } }
    }

    func outdentLines() {
        transformLines { lines in lines.map { Self.removeOneIndent($0, unit: self.indentUnit) } }
    }

    func toggleComment() {
        if let token = lineComment {
            transformLines { lines in
                let nonBlank = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                guard !nonBlank.isEmpty else { return lines }
                let allCommented = nonBlank.allSatisfy { $0.drop { $0 == " " || $0 == "\t" }.hasPrefix(token) }
                if allCommented {
                    return lines.map { line in
                        let indent = line.prefix { $0 == " " || $0 == "\t" }
                        var rest = line.dropFirst(indent.count)
                        guard rest.hasPrefix(token) else { return line }
                        rest = rest.dropFirst(token.count)
                        if rest.hasPrefix(" ") { rest = rest.dropFirst() }
                        return String(indent) + rest
                    }
                }
                let minIndent = nonBlank.map { $0.prefix { $0 == " " || $0 == "\t" }.count }.min() ?? 0
                return lines.map { line in
                    guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { return line }
                    let i = line.index(line.startIndex, offsetBy: minIndent)
                    return String(line[..<i]) + token + " " + line[i...]
                }
            }
        } else if let (open, close) = blockComment {
            var range = selectedLineBlock()
            if range.length > 0, text.character(at: NSMaxRange(range) - 1) == 10 { range.length -= 1 }
            let selected = text.substring(with: range)
            let trimmed = selected.trimmingCharacters(in: .whitespaces)
            let indent = String(selected.prefix { $0 == " " || $0 == "\t" })
            let new: String
            if trimmed.hasPrefix(open) && trimmed.hasSuffix(close) && trimmed.count >= open.count + close.count {
                var inner = String(trimmed.dropFirst(open.count).dropLast(close.count))
                if inner.hasPrefix(" ") { inner.removeFirst() }
                if inner.hasSuffix(" ") { inner.removeLast() }
                new = indent + inner
            } else {
                new = indent + open + " " + selected.dropFirst(indent.count) + " " + close
            }
            keepingText { replace(range, with: new, select: NSRange(location: range.location, length: new.utf16.count)) }
        }
    }

    func moveLines(up: Bool) {
        let block = selectedLineBlock()
        let selection = selectedRange()
        if up {
            guard block.location > 0 else { return }
            let previous = text.lineRange(for: NSRange(location: block.location - 1, length: 0))
            let (swapped, _) = Self.swapLines(first: text.substring(with: previous), second: text.substring(with: block))
            let combined = NSRange(location: previous.location, length: NSMaxRange(block) - previous.location)
            keepingText {
                replace(combined, with: swapped, select: NSRange(location: selection.location - previous.length, length: selection.length))
            }
        } else {
            // The empty last line (after a final line break) can be swapped too, like moving up from it
            let endsWithNewline = block.length > 0 && text.character(at: NSMaxRange(block) - 1) == 10
            guard NSMaxRange(block) < text.length || endsWithNewline else { return }
            let next = text.lineRange(for: NSRange(location: NSMaxRange(block), length: 0))
            let (swapped, firstLength) = Self.swapLines(first: text.substring(with: block), second: text.substring(with: next))
            let combined = NSRange(location: block.location, length: NSMaxRange(next) - block.location)
            keepingText {
                replace(combined, with: swapped, select: NSRange(location: selection.location + firstLength, length: selection.length))
            }
        }
    }

    /// The two line blocks in swapped order, and the length of the block that comes first afterwards
    static func swapLines(first: String, second: String) -> (String, Int) {
        let endsWithNewline = second.hasSuffix("\n")
        let a = first.hasSuffix("\n") ? first : first + "\n"
        let b = second.hasSuffix("\n") ? second : second + "\n"
        var result = b + a
        if !endsWithNewline { result.removeLast() }
        return (result, b.utf16.count)
    }

    func duplicateLines() {
        let block = selectedLineBlock()
        let selection = selectedRange()
        let lines = text.substring(with: block)
        if lines.hasSuffix("\n") {
            replace(NSRange(location: NSMaxRange(block), length: 0), with: lines,
                    select: NSRange(location: selection.location + block.length, length: selection.length))
        } else {
            replace(NSRange(location: NSMaxRange(block), length: 0), with: "\n" + lines,
                    select: NSRange(location: selection.location + block.length + 1, length: selection.length))
        }
    }

    func deleteLines() {
        var block = selectedLineBlock()
        let endsWithNewline = block.length > 0 && text.character(at: NSMaxRange(block) - 1) == 10
        if !endsWithNewline && block.location > 0 {
            // The last line goes together with the line break before it
            block = NSRange(location: block.location - 1, length: block.length + 1)
        }
        guard replace(block, with: "", select: NSRange(location: min(block.location, text.length - block.length), length: 0)) else {
            return // lines that were hidden are shown first, still selected
        }
        let start = text.lineRange(for: NSRange(location: min(selectedRange().location, text.length), length: 0)).location
        setSelectedRange(NSRange(location: start, length: 0))
    }

    func selectLines() {
        var range = text.lineRange(for: selectedRange())
        if range == selectedRange(), NSMaxRange(range) < text.length {
            range = NSUnionRange(range, text.lineRange(for: NSRange(location: NSMaxRange(range), length: 0)))
        }
        setSelectedRange(range)
        scrollRangeToVisible(NSRange(location: NSMaxRange(range), length: 0))
    }

    func insertLine(below: Bool) {
        let line = text.lineRange(for: NSRange(location: selectedRange().location, length: 0))
        if below {
            var end = NSMaxRange(line)
            if end > line.location, text.character(at: end - 1) == 10 { end -= 1 }
            setSelectedRange(NSRange(location: end, length: 0))
            insertNewline(nil)
        } else {
            let indent = String(text.substring(with: line).prefix { $0 == " " || $0 == "\t" })
            replace(NSRange(location: line.location, length: 0), with: indent + "\n",
                    select: NSRange(location: line.location + indent.utf16.count, length: 0))
        }
    }

    func jumpToMatchingBracket() {
        let caret = selectedRange().location
        for i in [caret, caret - 1] where i >= 0 && i < text.length {
            if let match = matchingBracket(at: i) {
                if folds().hiddenRange(at: match) != nil { unfold { NSLocationInRange(match, $0.hidden) } }
                setSelectedRange(NSRange(location: match < i ? match : match + 1, length: 0))
                scrollRangeToVisible(selectedRange())
                return
            }
        }
    }

    func matchingBracket(at i: Int, limit: Int = 100_000) -> Int? {
        guard i >= 0, i < text.length, !isInStringOrComment(i) else { return nil }
        let pairs: [UInt16: (UInt16, Int)] = [40: (41, 1), 91: (93, 1), 123: (125, 1), 41: (40, -1), 93: (91, -1), 125: (123, -1)]
        let bracket = text.character(at: i)
        guard let (target, direction) = pairs[bracket] else { return nil }
        var depth = 0
        var j = i + direction
        var steps = 0
        while j >= 0 && j < text.length && steps < limit {
            let c = text.character(at: j)
            if (c == bracket || c == target) && !isInStringOrComment(j) {
                if c == bracket {
                    depth += 1
                } else if depth == 0 {
                    return j
                } else {
                    depth -= 1
                }
            }
            j += direction
            steps += 1
        }
        return nil
    }

    // MARK: - Shared

    /// Makes an edit that only moves the text it replaces, or adds to it
    private func keepingText(_ edit: () -> Void) {
        keepsWhatItReplaces = true
        edit()
        keepsWhatItReplaces = false
    }

    /// A replacement that registers undo and announces the change. False when it was not made: it would have
    /// taken away hidden lines, which are shown now.
    @discardableResult
    func replace(_ range: NSRange, with replacement: String, select: NSRange?) -> Bool {
        guard shouldChangeText(in: range, replacementString: replacement) else { return false }
        textStorage?.replaceCharacters(in: range, with: replacement)
        didChangeText()
        if let select {
            let location = min(select.location, text.length)
            setSelectedRange(NSRange(location: location, length: min(select.length, text.length - location)))
        }
        scrollRangeToVisible(selectedRange())
        return true
    }

    /// Transforms each line of the selected block and selects the block afterwards
    private func transformLines(_ transform: ([String]) -> [String]) {
        // Without the last line break: what is folded under the line stays folded
        var block = selectedLineBlock()
        if block.length > 0, text.character(at: NSMaxRange(block) - 1) == 10 { block.length -= 1 }
        let old = text.substring(with: block)
        let new = transform(old.components(separatedBy: "\n")).joined(separator: "\n")
        guard new != old else { return }
        // A bare cursor keeps its place within the line
        let caret = max(block.location, selectedRange().location + new.utf16.count - old.utf16.count)
        let selection = selectedRange().length == 0 ? NSRange(location: caret, length: 0)
            : NSRange(location: block.location, length: new.utf16.count)
        keepingText { replace(block, with: new, select: selection) }
    }

    static func removeOneIndent(_ line: String, unit: String) -> String {
        if line.hasPrefix("\t") { return String(line.dropFirst()) }
        let spaces = line.prefix { $0 == " " }.count
        return String(line.dropFirst(min(spaces, max(unit == "\t" ? 4 : unit.count, 1))))
    }

    static func closer(for bracket: Character) -> Character? {
        switch bracket {
        case "{": "}"
        case "[": "]"
        case "(": ")"
        default: nil
        }
    }
}

/// `performTextFinderAction(_:)` reads the action from the sender's tag; this carries it
final class FinderActionSender: NSObject {
    @objc let tag: Int
    init(_ action: NSTextFinder.Action) { tag = action.rawValue }
}
