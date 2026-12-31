import AppKit
import SwiftUI
import TamuCore

/// Shows documents in one text view, swapping the text storage when another document is shown.
/// - Highlighting uses the layout manager's temporary attributes and covers only what is on screen (plus a
///   margin), so it touches neither the storage nor undo.
/// - The font and the default color are attributes of the document's storage and are applied to all of it
///   only when the appearance changes.
@MainActor
final class EditorController: NSObject, NSTextViewDelegate, EditorBridge {
    let container: EditorContainerView
    let scrollView: NSScrollView
    let textView: CodeTextView
    let gutter: GutterView
    private let textContainer: EditorTextContainer
    private(set) weak var document: Document?
    /// The closed document that was taken out of the view last. SwiftUI updates the editor's view with it once
    /// more while it takes the view away; that must not bring it back. (A closed document is never shown
    /// again: a file that is opened again has a new one. One whose project went to another window can come back,
    /// and is held then: `hold`.)
    private weak var lastLetGo: Document?
    /// What the window shows has no editor: the text view does not take the keyboard until it has a text to show
    private var isPutAway = false

    private var appearance = EditorAppearance.system()
    /// The language of the note on the current line; nil when the note is off
    private var blameLanguage: AppLanguage?
    /// The note that was made last and the commit it is for: the text view asks at every redraw, and the
    /// cursor mostly stays among lines of the same commit
    private var lineNote: (hash: String, text: String)?
    private var highlightedRange = NSRange(location: NSNotFound, length: 0)
    private var highlightedVersion = -1
    private var bracketRanges: [NSRange] = []
    private var selectionHead = SelectionHead()
    /// The place that stays put while the width changes step by step (a window or the sidebar being dragged).
    /// Taken anew at every step it would creep: a row that is broken elsewhere begins with another character.
    private var heldPlace: EditorPlace?
    private var isKeepingPlace = false
    private let foldLayout = FoldLayout()

    override init() {
        let storage = NSTextStorage()
        let layoutManager = FoldingLayoutManager()
        layoutManager.allowsNonContiguousLayout = true
        storage.addLayoutManager(layoutManager)
        let textContainer = EditorTextContainer(size: Self.unlimited)
        textContainer.widthTracksTextView = false
        layoutManager.addTextContainer(textContainer)

        let textView = CodeTextView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), textContainer: textContainer)
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = Self.unlimited
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = true // until lines are wrapped (`setWraps`)
        textView.autoresizingMask = [.width, .height]
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.isAutomaticTextCompletionEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.usesFontPanel = false
        textView.textContainerInset = NSSize(width: 4, height: 6)

        let scrollView = NSScrollView()
        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.findBarPosition = .aboveContent

        let gutter = GutterView()
        gutter.codeView = textView
        let container = EditorContainerView(gutter: gutter, scrollView: scrollView)
        gutter.onWidthChange = { [weak container] in container?.needsLayout = true }

        self.container = container
        self.scrollView = scrollView
        self.textView = textView
        self.gutter = gutter
        self.textContainer = textContainer
        super.init()
        textView.delegate = self
        container.onEnteredWindow = { [weak self] in self?.takeKeyboardIfUnclaimed() }
        container.changeWidth = { [weak self] change in
            if let self { self.keepingPlace(held: true, change) } else { change() }
        }
        let folds = { [weak self] in self?.document?.folds ?? Folds() }
        foldLayout.folds = folds
        layoutManager.folds = folds
        textView.folds = folds
        textView.unfold = { [weak self] isOpened in self?.changeFolds { $0.unfold(isOpened) } }
        gutter.folds = folds
        gutter.regions = { [weak self] in self?.document?.foldRegions ?? FoldRegions() }
        gutter.onToggleFold = { [weak self] line in self?.toggleFold(under: line) }
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(boundsChanged),
                                               name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
    }

    // MARK: - Showing a document

    /// Shows the document with the given appearance. Showing the same document again only applies a changed
    /// appearance.
    /// `blameIn` is the language of the note that says who last changed the current line; nil shows none
    /// (the user's setting), and then git is not asked about the document.
    /// `wraps` says whether its long lines are wrapped; nil leaves that as it is.
    func show(_ shown: Document, appearance new: EditorAppearance, blameIn language: AppLanguage? = nil,
              wraps: Bool? = nil) {
        guard shown !== lastLetGo else { return }
        isPutAway = false
        let appearanceChanged = new != appearance
        appearance = new
        if blameLanguage != language {
            blameLanguage = language
            lineNote = nil
            textView.needsDisplay = true
        }
        // Only the document on screen is asked about: the others drop what they had
        if document !== shown { document?.setBlameWanted(false) }
        shown.setBlameWanted(language != nil)
        if document !== shown {
            captureState()
            stopListening()
            lineNote = nil
            document = shown
            shown.onBlameChanged = { [weak self] in
                self?.lineNote = nil
                self?.textView.needsDisplay = true
            }
            textView.lineNote = { [weak self] in self?.noteForCurrentLine() }
            textView.layoutManager?.delegate = shown.folds.isEmpty ? nil : foldLayout
            textView.putAside = nil
            textView.layoutManager?.replaceTextStorage(shown.storage)
            configureLanguage(shown)
            applyColors()
            applyStyle(force: false)
            setWraps(wraps ?? self.wraps)
            fitTextViewSize()
            shown.onTokensChanged = { [weak self] in
                guard let self else { return }
                self.applyHighlights(force: true)
                // What counts as a string or a comment may have changed, and with it the bracket match
                self.updateBracketMatch(self.textView.selectedRange())
            }
            shown.onDiffChanged = { [weak self, weak shown] in self?.gutter.diffMarkers = shown?.diffMarkers ?? [] }
            shown.onReloaded = { [weak self] in self?.documentReloaded() }
            shown.onFoldsOpened = { [weak self] in
                // The edit is not finished yet, and the text cannot be laid out until it is
                DispatchQueue.main.async { self?.layOutFolds(changed: nil) }
            }
            gutter.diffMarkers = shown.diffMarkers
            gutter.updateThickness(force: true)
            let selection = shown.savedSelection
            textView.setSelectedRange(NSRange(location: min(selection.location, shown.storage.length), length: 0))
            if self.wraps, let place = shown.savedPlace { scroll(to: place) } else { textView.scroll(shown.savedScroll) }
            bracketRanges = []
            highlightedVersion = -1
            applyHighlights(force: true)
            selectionChanged()
        } else {
            if appearanceChanged {
                applyColors()
                applyStyle(force: false)
                applyHighlights(force: true)
            }
            if let wraps, wraps != self.wraps {
                keepingPlace(held: false) {
                    setWraps(wraps)
                    fitTextViewSize()
                }
                if !wraps { showCursorInItsRow() }
                applyHighlights(force: true)
            }
        }
        // A place that was asked for before there was an editor to go there
        if let place = shown.pendingReveal {
            shown.pendingReveal = nil
            reveal(shown, line: place.line, column: place.column, length: place.length)
        }
    }

    /// What the text view writes after the line the cursor is on: who last changed the line, when and with
    /// what commit. nil when the note is off, git has no answer for the file, or the text has unsaved edits
    /// (`Document.blameCommit`).
    private func noteForCurrentLine() -> String? {
        guard let language = blameLanguage, let document,
              let commit = document.blameCommit(ofLine: document.cursorLine - 1) else { return nil }
        if lineNote?.hash != commit.hash { lineNote = (commit.hash, BlameNote.text(for: commit, in: language)) }
        return lineNote?.text
    }

    /// The text was replaced with what is on disk
    private func documentReloaded() {
        guard let document else { return }
        layOutFolds(changed: nil) // the folds were moved after the text was there
        configureLanguage(document)
        applyStyle(force: true)
        fitTextViewSize()
        gutter.updateThickness(force: true)
        let selection = textView.selectedRange()
        textView.setSelectedRange(NSRange(location: min(selection.location, document.storage.length), length: 0))
        selectionChanged()
        applyHighlights(force: true)
    }

    /// After the storage was swapped, size the text view to its new content
    private func fitTextViewSize() {
        let content = scrollView.contentSize
        textView.minSize = NSSize(width: content.width, height: content.height)
        textView.frame.size.width = wraps ? content.width : max(textView.frame.width, content.width)
        textView.sizeToFit()
    }

    // MARK: - Wrapping long lines

    private static let unlimited = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)

    /// Long lines are wrapped at the edge of the view. The same view does both: another one would lose the
    /// keyboard.
    var wraps: Bool { textContainer.wraps }

    private func setWraps(_ new: Bool) {
        guard new != wraps else { return }
        textContainer.wraps = new
        textContainer.widthTracksTextView = new
        textView.isHorizontallyResizable = !new
        scrollView.hasHorizontalScroller = !new
        if new {
            // Before the view was laid out there is no width yet: the container follows the view's when it gets one
            textView.frame.size.width = scrollView.contentSize.width
            textContainer.size.width = max(scrollView.contentSize.width - 2 * textView.textContainerInset.width, 0)
        } else {
            textContainer.size = Self.unlimited
        }
        textView.layoutManager?.textContainerChangedGeometry(textContainer)
        textView.needsDisplay = true
        gutter.needsDisplay = true
    }

    /// The place that is to stay where it is while the rows are laid out anew: the cursor when it is on
    /// screen, or else the first row that is
    private func placeOnScreen() -> EditorPlace? {
        guard let document, document.storage.length > 0, let layoutManager = textView.layoutManager,
              !textView.visibleRect.isEmpty else { return nil }
        let glyphs = layoutManager.glyphRange(forBoundingRect: textView.visibleRect, in: textContainer)
        let visible = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let caret = textView.selectedRange().location
        let character = NSLocationInRange(caret, visible) ? caret : visible.location
        guard character < document.storage.length else { return nil }
        return EditorPlace(character: character, offset: top(ofRowWith: character, layoutManager) - textView.visibleRect.minY)
    }

    private func top(ofRowWith character: Int, _ layoutManager: NSLayoutManager) -> CGFloat {
        let glyph = layoutManager.glyphIndexForCharacter(at: character)
        return layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + textView.textContainerOrigin.y
    }

    private func scroll(to place: EditorPlace) {
        guard let document, let layoutManager = textView.layoutManager, document.storage.length > 0 else { return }
        let y = top(ofRowWith: min(place.character, document.storage.length - 1), layoutManager) - place.offset
        // Sideways there is somewhere to scroll to only without wrapping, and there the rows stay as they are
        textView.scroll(NSPoint(x: wraps ? 0 : scrollView.contentView.bounds.minX, y: max(y, 0)))
    }

    /// Scrolls sideways, and only so, to the cursor when its row is on screen
    private func showCursorInItsRow() {
        let shown = scrollView.contentView.bounds
        guard let document, let layoutManager = textView.layoutManager, let row = textView.currentLineRect(),
              row.minY < shown.maxY, row.maxY > shown.minY else { return }
        let cursor = textView.selectedRange().location, length = document.storage.length
        var x = textView.textContainerOrigin.x
        if cursor < length {
            x += layoutManager.location(forGlyphAt: layoutManager.glyphIndexForCharacter(at: cursor)).x
        } else if length > 0, layoutManager.extraLineFragmentRect.isEmpty {
            // After the last character of a text without a line break at its end
            x += layoutManager.lineFragmentUsedRect(forGlyphAt: layoutManager.glyphIndexForCharacter(at: length - 1), effectiveRange: nil).maxX
        }
        if x < shown.minX || x > shown.maxX { textView.scroll(NSPoint(x: max(x - shown.width / 2, 0), y: shown.minY)) }
    }

    /// Scrolls back to the left edge when no row on screen reaches as far as what is shown: the long line that was
    /// looked at is folded now
    private func leaveEmptySpace() {
        let shown = scrollView.contentView.bounds
        guard shown.minX > 0, let layoutManager = textView.layoutManager else { return }
        var end: CGFloat = 0
        let glyphs = layoutManager.glyphRange(forBoundingRect: textView.visibleRect, in: textContainer)
        layoutManager.enumerateLineFragments(forGlyphRange: glyphs) { row, used, _, _, _ in
            if row.height > 0 { end = max(end, used.maxX) }
        }
        if end + textView.textContainerOrigin.x <= shown.minX { textView.scroll(NSPoint(x: 0, y: shown.minY)) }
    }

    /// Lays the rows out anew, and scrolls so that the text on screen stays there. `held` is for a change that
    /// comes in many steps: all of them keep the place the first one found.
    private func keepingPlace(held: Bool, _ change: () -> Void) {
        // Without wrapping, before and after, another width moves nothing
        guard held ? wraps : true, let place = (held ? heldPlace : nil) ?? placeOnScreen() else {
            change()
            return
        }
        isKeepingPlace = true
        change()
        scroll(to: place)
        isKeepingPlace = false
        heldPlace = held ? place : nil
        applyHighlights(force: false)
        gutter.needsDisplay = true
    }

    // MARK: - Folding

    /// Changes what is folded. The text on screen stays where it is; when the cursor or the first row goes out
    /// of sight, the line it is folded under does.
    private func changeFolds(_ change: (inout Folds) -> Void) {
        guard let document, let layoutManager = textView.layoutManager else { return }
        let old = document.folds
        var new = old
        change(&new)
        guard new != old else { return }

        var place = placeOnScreen()
        if let hidden = place.flatMap({ new.hiddenRange(at: $0.character) }) {
            let header = hidden.location - 1
            place = EditorPlace(character: header, offset: max(top(ofRowWith: header, layoutManager) - textView.visibleRect.minY, 0))
        }
        document.setFolds(new)
        var isCursorMoved = false
        if new.all.count > old.all.count {
            // An end of the selection that is among the lines that are hidden now: the cursor goes to their header
            let selections = textView.selectedRanges.map(\.rangeValue)
            let selection = textView.selectedRange(), end = NSMaxRange(selection)
            let atEnd = new.hiddenRange(at: end).flatMap { $0.location < end ? $0 : nil }
            var hidden = new.hiddenRange(atCursor: selection.location, in: document.storage.mutableString) ?? atEnd
            if selections.count > 1, let part = selections.first(where: new.hidesPart) {
                // No part of a selection in several may be hidden: each is edited by itself (`openFolds`)
                hidden = new.hidden(endingAfter: part.location).first
            }
            if let hidden {
                textView.setSelectedRange(NSRange(location: hidden.location - 1, length: 0))
                isCursorMoved = true
            }
        }
        isKeepingPlace = true
        let before = Set(old.hidden), after = Set(new.hidden)
        layOutFolds(changed: Array(before.symmetricDifference(after)))
        if let place {
            layoutManager.ensureLayout(forCharacterRange: NSRange(location: 0, length: place.character + 1))
            scroll(to: place)
        }
        textView.layOutToVisibleEnd()
        isKeepingPlace = false
        heldPlace = nil
        if isCursorMoved { showCursorInItsRow() }
        leaveEmptySpace()
        applyHighlights(force: true)
    }

    /// Lays out the text of folds that were changed; nil for all of it
    private func layOutFolds(changed: [NSRange]?) {
        guard let document, let layoutManager = textView.layoutManager else { return }
        layoutManager.delegate = document.folds.isEmpty ? nil : foldLayout
        let all = NSRange(location: 0, length: document.storage.length)
        // Each one by itself costs more than the whole when there are many
        for range in changed.flatMap({ $0.count > 200 ? nil : $0 }) ?? [all] {
            layoutManager.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
        }
        textView.needsDisplay = true
        gutter.needsDisplay = true
    }

    private func toggleFold(under line: Int) {
        guard let document, line < document.lineIndex.count else { return }
        let header = document.lineIndex.starts[line]
        if document.folds.fold(under: header) != nil {
            changeFolds { $0.unfold { $0.header == header } }
        } else if let region = document.foldRegions.region(under: line) {
            fold([region])
        }
    }

    private func fold(_ regions: [FoldRegions.Region]) {
        guard let document else { return }
        // Text that is being composed stays on screen. As the cursor leaves it AppKit takes it out of the text and
        // puts it in again; taking out what is hidden is held up, and it would be there twice.
        let composed = textView.hasMarkedText() ? textView.markedRange() : NSRange(location: 0, length: 0)
        let new = regions.map { Folds.Fold($0, lines: document.lineIndex, length: document.storage.length) }
            .filter { NSIntersectionRange($0.hidden, composed).length == 0 }
        changeFolds { $0.fold(new) }
    }

    private func performFolding(_ command: CommandID) {
        guard let document else { return }
        let line = document.lineIndex.line(at: textView.selectedRange().location)
        let header = document.lineIndex.starts[line]
        switch command {
        case .fold:
            // The line itself, or else (also when it is folded already) the smallest block it is in
            let own = document.folds.fold(under: header) == nil ? document.foldRegions.region(under: line) : nil
            if let region = own ?? document.foldRegions.innermost(around: line) { fold([region]) }
        case .unfold: changeFolds { $0.unfold { $0.header == header } }
        case .foldAll: fold(document.foldRegions.all)
        case .unfoldAll: changeFolds { $0 = Folds() }
        default: break
        }
    }

    private func configureLanguage(_ document: Document) {
        textView.indentUnit = document.indentUnit
        textView.commentMarks = { [weak document] lines in
            document.flatMap { $0.language.commentMarks(for: lines, in: $0.storage.string) }
        }
        textView.indentAfterColon = ["Python", "YAML", "Nim", "GDScript", "Starlark"].contains(document.language.name)
        textView.isInStringOrComment = { [weak document] offset in document?.isInStringOrComment(offset) ?? false }
        gutter.lineIndex = { [weak document] in document?.lineIndex ?? LineIndex() }
        textContainer.lineStart = { [weak document] offset in
            guard let index = document?.lineIndex else { return offset }
            return index.starts[index.line(at: offset)]
        }
    }

    private func applyColors() {
        textView.backgroundColor = appearance.background
        textView.insertionPointColor = appearance.text
        textView.selectedTextAttributes = [.backgroundColor: appearance.selection]
        textView.lineHighlightColor = appearance.lineHighlight
        textView.indentGuideColor = appearance.indentGuide
        textView.lineNoteColor = appearance.lineNote
        textView.foldMarkColor = appearance.foldMark
        scrollView.backgroundColor = appearance.background
        gutter.backgroundColor = appearance.background
        gutter.textColor = appearance.gutterText
        gutter.activeTextColor = appearance.gutterActiveText
        gutter.addedColor = appearance.diffAdded
        gutter.modifiedColor = appearance.diffModified
        gutter.deletedColor = appearance.diffDeleted
        gutter.needsDisplay = true
        textView.needsDisplay = true
    }

    /// Sets the font, the default color and the tab width on the whole storage, only for a document whose
    /// storage does not have the current style yet
    private func applyStyle(force: Bool) {
        guard let document else { return }
        let font = appearance.font
        let paragraph = NSMutableParagraphStyle()
        let space = (" " as NSString).size(withAttributes: [.font: font]).width
        paragraph.tabStops = []
        let columns = Indentation.columns(of: document.indentUnit)
        paragraph.defaultTabInterval = space * CGFloat(columns)
        textContainer.columnWidth = space
        textContainer.tabWidth = columns
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: appearance.text, .paragraphStyle: paragraph,
        ]
        textView.typingAttributes = attributes
        textView.defaultParagraphStyle = paragraph
        gutter.font = appearance.gutterFont
        guard force || document.styleKey != appearance.styleKey else { return }
        document.styleKey = appearance.styleKey
        let storage = document.storage
        storage.beginEditing()
        storage.setAttributes(attributes, range: NSRange(location: 0, length: storage.length))
        storage.endEditing()
    }

    // MARK: - Highlighting (what is on screen only)

    func applyHighlights(force: Bool) {
        guard let document, let layoutManager = textView.layoutManager, let container = textView.textContainer else { return }
        let length = document.storage.length
        guard length > 0 else { return }
        let glyphs = layoutManager.glyphRange(forBoundingRect: textView.visibleRect, in: container)
        let visible = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        if !force, highlightedVersion == document.tokensVersion,
           NSIntersectionRange(visible, highlightedRange) == visible { return }

        let margin = 4000
        let start = max(0, visible.location - margin)
        let end = min(length, NSMaxRange(visible) + margin)
        let range = NSRange(location: start, length: end - start)
        layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range)

        let tokens = document.tokens, folds = document.folds
        /// The first token that reaches past the offset
        func firstToken(past offset: Int) -> Int {
            var low = 0, high = tokens.count
            while low < high {
                let middle = (low + high) / 2
                if tokens[middle].location + tokens[middle].length <= offset { low = middle + 1 } else { high = middle }
            }
            return low
        }
        var i = firstToken(past: start)
        while i < tokens.count, tokens[i].location < end {
            let token = tokens[i]
            // What is folded can be long, and needs no color
            if !folds.isEmpty, let hidden = folds.hiddenRange(at: token.location), NSMaxRange(token.range) <= NSMaxRange(hidden) {
                i = firstToken(past: NSMaxRange(hidden))
                continue
            }
            // A long comment or string is colored only within the range
            let colored = NSIntersectionRange(token.range, range)
            if colored.length > 0, let color = appearance.tokens[token.kind] {
                layoutManager.addTemporaryAttribute(.foregroundColor, value: color, forCharacterRange: colored)
            }
            i += 1
        }
        highlightedRange = range
        highlightedVersion = document.tokensVersion
    }

    @objc private func boundsChanged(_ note: Notification) {
        guard !isKeepingPlace else { return } // done once the place is found again
        heldPlace = nil
        applyHighlights(force: false)
        gutter.needsDisplay = true
    }

    // MARK: - NSTextViewDelegate

    func undoManager(for view: NSTextView) -> UndoManager? { document?.undoManager }

    func textDidChange(_ notification: Notification) {
        heldPlace = nil
        gutter.updateThickness()
        gutter.needsDisplay = true
    }

    /// The cursor stays out of the lines that are hidden, and a selection has all of them or none. What a search
    /// finds in them is opened. (Asked for every change of the selection: some keys do not go through the text
    /// view's own `setSelectedRanges`.)
    func textView(_ textView: NSTextView, willChangeSelectionFromCharacterRanges old: [NSValue],
                  toCharacterRanges new: [NSValue]) -> [NSValue] {
        guard let document, !document.folds.isEmpty, let wanted = new.first?.rangeValue,
              let before = old.first?.rangeValue, NSMaxRange(wanted) <= document.storage.length else { return new }
        // Several parts are edited one after the other: none may be hidden (`openFolds`)
        guard new.count == 1 else {
            self.textView.openFolds(in: new.map(\.rangeValue))
            return new
        }
        if let visible = document.folds.visibleSelection(wanted, from: before, in: document.storage.mutableString) {
            return [NSValue(range: visible)]
        }
        self.textView.openFolds(in: [wanted])
        return new
    }

    func textViewDidChangeSelection(_ notification: Notification) { selectionChanged() }

    private func selectionChanged() {
        guard let document else { return }
        heldPlace = nil
        let selection = textView.selectedRange()
        // The line and column shown are those of the end that moves, not of where the selection starts
        document.updateCursor(selectionHead.follow(selection))
        gutter.currentLine = document.cursorLine - 1
        textView.setNeedsDisplay(textView.visibleRect)
        updateBracketMatch(selection)
    }

    private func updateBracketMatch(_ selection: NSRange) {
        guard let layoutManager = textView.layoutManager else { return }
        let length = textView.string.utf16.count
        for range in bracketRanges where NSMaxRange(range) <= length {
            layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: range)
        }
        bracketRanges = []
        guard selection.length == 0 else { return }
        for i in [selection.location, selection.location - 1] where i >= 0 && i < length {
            if let match = textView.matchingBracket(at: i, limit: 20_000) {
                bracketRanges = [NSRange(location: i, length: 1), NSRange(location: match, length: 1)]
                for range in bracketRanges {
                    layoutManager.addTemporaryAttribute(.backgroundColor, value: appearance.bracketMatch, forCharacterRange: range)
                }
                return
            }
        }
    }

    // MARK: - EditorBridge

    var hasFocus: Bool {
        guard let window = textView.window, window.firstResponder === textView, !textView.hasMarkedText() else { return false }
        return Self.isInputWindow(window, keyWindow: NSApp.keyWindow)
    }

    /// False when another window (the settings) takes the typing. Every window has its own first responder,
    /// and bringing the settings to the front does not change the editor's, so the first responder alone
    /// would let a menu command edit the document behind. With no key window at all (the app is not in
    /// front), nothing is in the way.
    nonisolated static func isInputWindow(_ window: NSWindow, keyWindow: NSWindow?) -> Bool {
        keyWindow == nil || keyWindow === window
    }

    var selectedText: String? {
        guard document != nil else { return nil }
        return (textView.string as NSString).substring(with: textView.selectedRange())
    }

    /// Stores the selection and the scroll position in the document, before another one is shown
    func captureState() {
        guard let document else { return }
        document.savedSelection = textView.selectedRange()
        document.savedScroll = scrollView.contentView.bounds.origin
        document.savedPlace = wraps ? placeOnScreen() : nil
    }

    /// After the last tab, or when a file without an editor comes next, no other document takes the place of
    /// the closed one: the text view would keep its text and layout for as long as the app runs.
    func letGo(of closed: Document) {
        guard document === closed else { return }
        // The document may live on for a moment (its preview is being made): nothing it finds out may reach
        // the gutter, which shows the next one by then
        stopListening()
        closed.setBlameWanted(false)
        lastLetGo = closed
        document = nil
        lineNote = nil
        bracketRanges = []
        textView.layoutManager?.delegate = nil
        textView.putAside = nil
        textView.layoutManager?.replaceTextStorage(NSTextStorage())
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        gutter.diffMarkers = []
    }

    /// The document that was shown no longer tells the editor what changed in it
    private func stopListening() {
        document?.onTokensChanged = nil
        document?.onDiffChanged = nil
        document?.onReloaded = nil
        document?.onFoldsOpened = nil
        document?.onBlameChanged = nil
    }

    func hold(_ next: Document?, wraps: Bool) {
        guard let next else {
            isPutAway = true
            // As when the view leaves the window, which it is about to. The keyboard can also be in the find bar.
            if let window = container.window, let view = window.firstResponder as? NSView, view.isDescendant(of: container) {
                window.makeFirstResponder(nil)
            }
            return
        }
        let wasPutAway = isPutAway
        // It was let go of because its project went to another window, and it is back
        if next === lastLetGo { lastLetGo = nil }
        if document !== next { show(next, appearance: appearance, blameIn: blameLanguage, wraps: wraps) }
        next.setBlameWanted(blameLanguage != nil) // given up when the project was left
        isPutAway = false
        // The view may not have left the window in the meantime, and then nothing else gives the keyboard back
        if wasPutAway, let window = textView.window, window.firstResponder === window { focus() }
    }

    func focus() {
        guard !isPutAway else { return }
        textView.window?.makeFirstResponder(textView)
    }

    /// The editor came on screen: typing goes to it, unless another view has the keyboard.
    ///
    /// Whenever the editor's view leaves the window (a tab without an editor, the preview alone), the window
    /// is left with no first responder but itself, and nothing gave the keyboard back when the editor
    /// returned; right after launch it never had it. A view that holds the keyboard (a field being edited, a
    /// viewer the user clicked into) keeps it.
    private func takeKeyboardIfUnclaimed() {
        // Looked at one turn later: the view that had the keyboard may be on its way out in the same update
        // (the viewer of the tab before), and gives it up only when it leaves
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.textView.window, window.firstResponder === window else { return }
            self.focus()
        }
    }

    func reveal(_ target: Document, line: Int, column: Int, length: Int) {
        // As it is shown now: the note on the current line is neither turned off nor asked for again
        show(target, appearance: appearance, blameIn: blameLanguage)
        // The numbers can be anything that was typed into "go to line": each is brought into the text
        // before it is added to or subtracted from (an overflow would take the app down)
        let starts = target.lineIndex.starts
        let index = min(max(line, 1) - 1, starts.count - 1)
        let lineEnd = index + 1 < starts.count ? starts[index + 1] - 1 : target.storage.length
        let location = starts[index] + min(max(column, 0), max(lineEnd - starts[index], 0))
        let range = NSRange(location: location, length: min(max(length, 0), target.storage.length - location))
        var reached = range
        if length <= 0, target.folds.hiddenRange(atCursor: location, in: target.storage.mutableString) != nil {
            reached = NSRange(location: min(location, target.storage.length - 1), length: 1)
        }
        textView.openFolds(in: [reached])
        textView.setSelectedRange(range)
        if let layoutManager = textView.layoutManager, let container = textView.textContainer {
            // Until the rows above it are laid out, the place of a row is an estimate, and a bad one
            layoutManager.ensureLayout(forCharacterRange: NSRange(location: 0, length: min(location + 1, target.storage.length)))
            let glyphs = layoutManager.glyphRange(forCharacterRange: NSRange(location: location, length: 0), actualCharacterRange: nil)
            var rect = layoutManager.boundingRect(forGlyphRange: glyphs, in: container)
            if location >= target.storage.length { rect = layoutManager.extraLineFragmentRect }
            // The line goes to the middle of the view
            textView.scroll(NSPoint(x: 0, y: max(0, rect.midY - textView.visibleRect.height / 2)))
        }
        if length > 0 { textView.showFindIndicator(for: range) }
        focus()
    }

    func perform(_ command: CommandID) {
        switch command {
        case .find: performFinder(.showFindInterface)
        case .replace: performFinder(.showReplaceInterface)
        case .findNext: performFinder(.nextMatch)
        case .findPrevious: performFinder(.previousMatch)
        case .useSelectionForFind: performFinder(.setSearchString)
        case .selectLine: textView.selectLines()
        case .moveLineUp: textView.moveLines(up: true)
        case .moveLineDown: textView.moveLines(up: false)
        case .duplicateLine: textView.duplicateLines()
        case .deleteLine: textView.deleteLines()
        case .insertLineBelow: textView.insertLine(below: true)
        case .insertLineAbove: textView.insertLine(below: false)
        case .indentLines: textView.indentLines()
        case .outdentLines: textView.outdentLines()
        case .toggleComment: textView.toggleComment()
        case .jumpToBracket: textView.jumpToMatchingBracket()
        case .fold, .unfold, .foldAll, .unfoldAll: performFolding(command)
        default: break // not an editor command
        }
    }

    private func performFinder(_ action: NSTextFinder.Action) {
        focus()
        textView.performTextFinderAction(FinderActionSender(action))
    }
}

/// Places the gutter and the scroll view side by side, nothing more
final class EditorContainerView: NSView {
    let gutter: GutterView
    let scrollView: NSScrollView
    /// Called when the view has been put into a window (not when it is taken out of one)
    var onEnteredWindow: (() -> Void)?
    /// Makes a change that gives the text another width (wrapped lines are broken elsewhere then)
    var changeWidth: (_ change: () -> Void) -> Void = { $0() }

    init(gutter: GutterView, scrollView: NSScrollView) {
        self.gutter = gutter
        self.scrollView = scrollView
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        // Views do not clip to their bounds by default. Without this the scroll view's background was drawn
        // over the views above the editor.
        clipsToBounds = true
        // The gutter fills what it is asked to draw, which was as wide as the whole editor: it kept a bitmap
        // of that size, 4 MB, for a strip of 46 points
        gutter.clipsToBounds = true
        addSubview(gutter)
        addSubview(scrollView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { onEnteredWindow?() }
    }

    override func layout() {
        super.layout()
        let width = gutter.thickness
        gutter.frame = NSRect(x: 0, y: 0, width: width, height: bounds.height)
        let frame = NSRect(x: width, y: 0, width: max(bounds.width - width, 0), height: bounds.height)
        if frame.width == scrollView.frame.width {
            scrollView.frame = frame
        } else {
            changeWidth { scrollView.frame = frame }
        }
    }
}

struct EditorView: NSViewRepresentable {
    let tab: Tab
    let document: Document
    let appearance: EditorAppearance
    /// The language of the note on the current line; nil when the user turned the note off
    var blameIn: AppLanguage?
    /// Whether long lines are wrapped
    let wraps: Bool
    let window: WindowContext

    func makeNSView(context: Context) -> EditorContainerView { window.editor.container }

    func updateNSView(_ view: EditorContainerView, context: Context) {
        guard window.shows(tab) else { return }
        window.editor.show(document, appearance: appearance, blameIn: blameIn, wraps: wraps)
    }
}
