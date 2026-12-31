import AppKit
import TamuCore

/// The work a document hands to other threads, and how it waits. Tests replace these to decide when each piece
/// finishes and what it returns.
///
/// The closures themselves run on the main actor and move the work elsewhere inside. That way a replacement
/// in a test never leaves the main actor, and the test alone decides the order in which things happen.
struct DocumentEnvironment: Sendable {
    var sleep: @MainActor (Duration) async -> Void
    var tokenize: @MainActor (String, Language) async -> [Token]
    var indexContent: @MainActor (URL, TextEncoding) async -> GitDiff.IndexLookup
    var markers: @MainActor (_ base: String, _ current: String) async -> [DiffMarker]
    /// Makes what the preview of a text file shows; nil for a kind that has no preview
    var preview: @MainActor (String, ViewerKind) async -> PreviewContent?
    /// Asks git who last changed each line of the file on disk; nil when git cannot tell. Without a
    /// replacement nothing is asked (the tests' documents do not start git).
    var blame: @MainActor (URL) async -> Blame? = { _ in nil }

    /// The real thing: waits on the clock and runs the lexer and git off the main thread
    static let live = DocumentEnvironment(
        sleep: { try? await Task.sleep(for: $0) },
        tokenize: { text, language in
            await Task.detached(priority: .userInitiated) { Lexer.tokenize(text, language: language) }.value
        },
        indexContent: { url, encoding in
            await Task.detached(priority: .utility) { GitDiff.indexContent(of: url, encoding: encoding) }.value
        },
        markers: { base, current in
            await Task.detached(priority: .utility) { GitDiff.markers(base: base, current: current) }.value
        },
        preview: { text, kind in
            await Task.detached(priority: .userInitiated) { PreviewContent.make(from: text, kind: kind) }.value
        },
        blame: { url in
            await Task.detached(priority: .utility) { Blame.read(url) }.value
        })
}

/// One open text file. The text lives in an `NSTextStorage`, which the editor displays; everything about the
/// file on disk (loading, saving, conflicts, the unsaved state) is decided by `DocumentFile`.
/// A document is created from a `DocumentLocation`, which only `FileAccess` hands out.
@MainActor
@Observable
final class Document: Identifiable {
    /// Longer texts are not highlighted
    nonisolated static let highlightLimit = Lexer.limit

    let id = UUID()
    let location: DocumentLocation
    let language: Language
    let storage = NSTextStorage()
    private var file: DocumentFile

    private(set) var indentUnit = "    "
    /// One-based position of the cursor (for the status bar)
    private(set) var cursorLine = 1
    private(set) var cursorColumn = 1

    // State for the editor, not observed by views
    @ObservationIgnored let undoManager = UndoManager()
    @ObservationIgnored var savedSelection = NSRange(location: 0, length: 0)
    @ObservationIgnored var savedScroll = NSPoint.zero
    /// Where the text was scrolled to, for one whose lines are wrapped: the same height is another place in
    /// the text once the editor has another width. nil when they are not.
    @ObservationIgnored var savedPlace: EditorPlace?
    /// A place to go to that was asked for before there was an editor to show it (the editor is made when
    /// a tab first shows it; a search result can be opened before that). The editor goes there when it
    /// shows the document, once. `line` is one-based, `column` and `length` are in UTF-16 units.
    @ObservationIgnored var pendingReveal: (line: Int, column: Int, length: Int)?
    /// The settings (font, default color) last applied to the storage; when they change, all of it is restyled
    @ObservationIgnored var styleKey: String?
    /// Advances on every change of the characters. Work done elsewhere applies its result only if this has
    /// not moved since it started.
    @ObservationIgnored private(set) var editVersion = 0
    /// Advances whenever the text is what is on disk again, by whatever way: the edits made before are gone
    @ObservationIgnored private(set) var loads = 0
    /// Advances whenever a save has ended: it was made, the user declined, or it failed (`Workspace.write`)
    @ObservationIgnored var endedSaves = 0
    /// Advances when something is changed after the edits that were to be saved had been taken back. That is another
    /// text, and nobody has asked to save it.
    @ObservationIgnored private(set) var timesBegunAnew = 0
    @ObservationIgnored private(set) var lineIndex = LineIndex()
    /// What is folded in the editor. Only the look of the text: saving, searching and git go by the storage,
    /// which has the hidden lines like all others. It ends with the document, when the tab is closed.
    @ObservationIgnored private(set) var folds = Folds()
    /// What can be folded, for the text of one `editVersion`
    @ObservationIgnored private var regions: (version: Int, found: FoldRegions)?
    @ObservationIgnored private(set) var tokens: [Token] = []
    @ObservationIgnored private(set) var tokensVersion = 0
    @ObservationIgnored private(set) var diffMarkers: [DiffMarker] = []
    @ObservationIgnored var onTokensChanged: (() -> Void)?
    @ObservationIgnored var onDiffChanged: (() -> Void)?
    /// Called after the text was replaced with what is on disk (the editor rebuilds what it shows)
    @ObservationIgnored var onReloaded: (() -> Void)?
    /// Called when an edit has opened a fold, in the middle of the edit: the text must not be laid out yet.
    /// (The editor opens what an edit reaches before it makes it; this is for whatever does not go through it.)
    @ObservationIgnored var onFoldsOpened: (() -> Void)?
    /// Called after every change of the characters, typed or loaded from disk alike. This one belongs to the
    /// tab's preview. Those above belong to the editor, which clears them when it shows another document.
    @ObservationIgnored var onTextChanged: (() -> Void)?

    @ObservationIgnored private let environment: DocumentEnvironment
    @ObservationIgnored private let observer = StorageObserver()
    /// The storage is being filled from disk, which is not an edit
    @ObservationIgnored private var isLoading = false
    @ObservationIgnored private var lexTask: Task<Void, Never>?
    @ObservationIgnored private var diffTask: Task<Void, Never>?
    /// The version of the file in the git index, to compare against (nil: not tracked)
    @ObservationIgnored private var gitBase: String?
    /// False until git has answered (with the content, or with "not tracked"). A failed lookup leaves it false,
    /// so the next occasion asks again.
    @ObservationIgnored private var gitBaseLoaded = false
    /// git is to be asked for the index version when the tab comes to the front (`cameToFront`): the index or
    /// the file changed while another tab was there, or git gave no answer the last time
    @ObservationIgnored private var asksInFront = false
    /// Who last changed each line of the file on disk, as git says; nil until it was asked for and read
    @ObservationIgnored private var blame: Blame?
    /// The editor wants the blame (the user's setting). False: git is not asked, and nothing is kept.
    @ObservationIgnored private var blameWanted = false
    @ObservationIgnored private var blameTask: Task<Void, Never>?
    /// Called when the blame arrived or went (the editor draws the line's note again)
    @ObservationIgnored var onBlameChanged: (() -> Void)?

    var url: URL { location.file }
    var name: String { url.lastPathComponent }
    var content: DocumentFile.Content { file.content }
    var isDirty: Bool { file.isDirty }
    var changedOnDisk: Bool { file.changedOnDisk }
    var deletedOnDisk: Bool { file.deletedOnDisk }
    var encoding: TextEncoding {
        get { file.encoding }
        set {
            changeBegins()
            file.encoding = newValue
        }
    }
    var lineEnding: LineEnding {
        get { file.lineEnding }
        set {
            changeBegins()
            file.lineEnding = newValue
        }
    }

    init(location: DocumentLocation, environment: DocumentEnvironment = .live) {
        self.location = location
        self.environment = environment
        language = Language.detect(location.file)
        file = DocumentFile(url: location.file)
        storage.delegate = observer
        observer.onEdit = { [weak self] range, delta in self?.storageEdited(range, delta) }
        if let text = file.load() { show(text) }
    }

    // MARK: - Loading and saving

    /// Puts text from disk into the storage. Everything derived from the old text is rebuilt or dropped.
    private func show(_ text: String, inFront: Bool = true) {
        loads += 1
        // A copy made here: `string as NSString` would be the storage's own text, which is about to change
        let old = folds.isEmpty ? nil : NSString(string: storage.string)
        isLoading = true
        storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: text)
        isLoading = false
        editVersion += 1
        lineIndex = LineIndex(storage.mutableString)
        if let old {
            // What changed is shown; what is the same before and after it stays folded
            let (range, delta) = Folds.difference(from: old, to: storage.mutableString)
            _ = folds.update(storage.mutableString, editedRange: range, changeInLength: delta, lines: lineIndex)
        }
        styleKey = nil
        indentUnit = Indentation.detect(text, language: language)
        // An undo recorded against the old text would write into the wrong place of the new one
        undoManager.removeAllActions()
        dropBlame() // it was about the lines of the old text
        scheduleLex(delay: .zero)
        indexChanged(inFront: inFront, delay: .zero) // what changed the file may have changed the index
        onReloaded?()
        // Loading does not pass through `storageEdited`, so the preview is told here
        onTextChanged?()
    }

    /// Saves the text. A conflict is reported as an error; the caller asks the user and saves again, `overwriting`
    /// the version that came with the error. `newEncoding`, `target` and `creation` as for `DocumentFile.save`.
    @discardableResult
    func save(overwriting found: DocumentFile.FoundVersion? = nil, in newEncoding: TextEncoding? = nil,
              onlyAt target: URL? = nil,
              creation: FileReplacer.Creation = .anywhere) throws(DocumentFile.SaveError) -> DocumentFile.SaveResult {
        let result = try file.save(text: storage.string, overwriting: found, in: newEncoding, onlyAt: target,
                                   creation: creation)
        // The file on disk is another one now: what git said is about the old one, and its lines are asked
        // about again
        dropBlame()
        scheduleBlame()
        return result
    }

    /// The user asks to save the text, now or when that can be done
    func saveWasAskedFor() { file.saveWasAskedFor(storage.string) }
    func askedSaveHasEnded() { file.askedSaveHasEnded() }
    var isSaveOpen: Bool { file.isSaveOpen }
    private func changeBegins() {
        if file.isSaveOpen, file.isAsSaved { timesBegunAnew += 1 }
    }
    func keepForSwitch() { file.keepForSwitch() }
    /// To be called after `checkDisk`
    func switchHasEnded() {
        // As there: nobody is told of a change that is none
        if file.isSaveOpen { file.switchHasEnded() }
    }

    /// Whether a save would write nothing
    func hasNothingToSave() -> Bool { file.hasNothingToSave(storage.string) }

    // MARK: - Who changed a line

    /// The editor says whether it shows the note on the current line (the user's setting). Turned off, what
    /// was read is dropped and git is not asked again.
    func setBlameWanted(_ wanted: Bool) {
        guard wanted != blameWanted else { return }
        blameWanted = wanted
        if wanted {
            scheduleBlame()
        } else {
            blameTask?.cancel()
            dropBlame()
        }
    }

    private func dropBlame() {
        guard blame != nil else { return }
        blame = nil
        onBlameChanged?()
    }

    /// Asks git again who changed each line: the file on disk or the repository changed
    func scheduleBlame() {
        guard blameWanted, content == .text else { return }
        blameTask?.cancel()
        let url = url, environment = environment
        blameTask = Task { [weak self] in
            let answer = await environment.blame(url)
            // A newer question replaced this one
            guard let self, !Task.isCancelled, self.blameWanted else { return }
            if self.blame != answer {
                self.blame = answer
                self.onBlameChanged?()
            }
        }
    }

    /// The commit that last changed a line (counted from zero), when that can be told for sure. git answered
    /// for the file on disk: with unsaved edits the lines of the text are other lines, and a wrong name would
    /// be worse than none.
    func blameCommit(ofLine line: Int) -> Blame.Commit? {
        guard !isDirty, let blame else { return nil }
        return blame.commit(ofLine: line)
    }

    /// Replaces the text with what is on disk, dropping unsaved edits. Returns false and changes nothing when
    /// the edits would be replaced by content that cannot be read as text.
    @discardableResult
    func reloadFromDisk() -> Bool {
        guard let text = file.load() else { return false }
        show(text)
        return true
    }

    /// Reads the file again as another encoding. Does nothing while there are unsaved edits.
    func reopen(with encoding: TextEncoding) {
        guard !isDirty, let text = file.load(forcing: encoding) else { return }
        show(text)
    }

    /// Keeps the edits over an outside change (the banner's "keep mine")
    func keepMine() { file.keepMine() }

    /// Called when the file watcher reports a change. `inFront` as for `indexChanged`: a document behind
    /// follows the disk as well, and leaves git alone.
    func checkDisk(inFront: Bool = true) {
        // Any call that may change `file` tells its observers (every tab in the tab bar) that it did, and
        // every document is checked for a change to one file
        if file.isAsLastSeen { return }
        if case .reloaded(let text) = file.checkDisk() { show(text, inFront: inFront) }
    }

    // MARK: - Editing

    /// Every change of the characters arrives here: typing, IME marked text (which sends no `textDidChange`),
    /// undo, and the find bar's replace. `range` is the edited range in the text as it is now.
    private func storageEdited(_ range: NSRange, _ delta: Int) {
        guard !isLoading else { return }
        editVersion += 1
        changeBegins()
        // Written only on the first edit, so that typing does not notify the observers of the unsaved state each time
        if !file.textDirty { file.textEdited() }
        // Found out at once while there is a save to come: what is typed next counts as another text then
        if file.isSaveOpen, file.isSavedText(storage.string) { file.textReturnedToSaved() }
        lineIndex.update(storage.mutableString, editedRange: range, changeInLength: delta)
        if folds.update(storage.mutableString, editedRange: range, changeInLength: delta, lines: lineIndex) { onFoldsOpened?() }
        scheduleLex(delay: .milliseconds(40 + storage.length / 20_000))
        scheduleDiff(delay: .milliseconds(350))
        onTextChanged?()
    }

    /// What can be folded in the text as it is now. Looked for only when somebody asks: the pointer is over the
    /// gutter, or a command folds.
    var foldRegions: FoldRegions {
        if let regions, regions.version == editVersion { return regions.found }
        let found = FoldRegions(storage.mutableString, lines: lineIndex, tabWidth: Indentation.columns(of: indentUnit),
                                isMarkdown: language.name == "Markdown")
        regions = (editVersion, found)
        return found
    }

    /// Called by the editor, which lays the text out anew
    func setFolds(_ new: Folds) { folds = new }

    /// Called by the editor when the selection moves
    func updateCursor(_ offset: Int) {
        let line = lineIndex.line(at: offset)
        let column = offset - lineIndex.starts[line] + 1
        if cursorLine != line + 1 { cursorLine = line + 1 }
        if cursorColumn != column { cursorColumn = column }
    }

    /// Whether the offset lies in a string or a comment (brackets there are not matched)
    func isInStringOrComment(_ offset: Int) -> Bool {
        var low = 0, high = tokens.count - 1
        while low <= high {
            let middle = (low + high) / 2
            let token = tokens[middle]
            if offset < token.location {
                high = middle - 1
            } else if offset >= token.location + token.length {
                low = middle + 1
            } else {
                return token.kind == .string || token.kind == .comment
            }
        }
        return false
    }

    // MARK: - Highlighting and change markers (computed elsewhere)

    private func scheduleLex(delay: Duration) {
        lexTask?.cancel()
        let text = storage.string
        let version = editVersion
        let language = language
        let environment = environment
        lexTask = Task { [weak self] in
            if delay > .zero { await environment.sleep(delay) }
            if Task.isCancelled { return }
            let highlight = text.utf16.count <= Self.highlightLimit && language.name != Language.plainText.name
            let tokens = highlight ? await environment.tokenize(text, language) : []
            // Stale once the text has changed again: the token offsets would not fit it
            guard let self, !Task.isCancelled, self.editVersion == version else { return }
            self.tokens = tokens
            self.tokensVersion += 1
            // An undo may have brought the text back to the saved one
            if self.file.textDirty, self.file.isSavedText(text) { self.file.textReturnedToSaved() }
            self.onTokensChanged?()
        }
    }

    /// The git index may have changed. For the document in front the markers are made again now; for one
    /// behind only when it comes to the front (`cameToFront`).
    func indexChanged(inFront: Bool, delay: Duration) {
        if inFront {
            scheduleDiff(reloadBase: true, delay: delay)
        } else {
            diffTask?.cancel() // what is being read may be from before the change
            gitBaseLoaded = false
            asksInFront = true
        }
    }

    /// The document's tab is the active one again. The markers are made again if the index changed meanwhile,
    /// and the blame with them: while a tab without an editor was in front, the editor went on holding this
    /// document. What git was asked and has not answered yet (`gitBaseLoaded`) is not asked again.
    func cameToFront() {
        if asksInFront { scheduleDiff(reloadBase: true, delay: .zero) }
    }

    /// Updates the change markers against the git index. `reloadBase` asks for the index version again (the
    /// index may have changed).
    func scheduleDiff(reloadBase: Bool = false, delay: Duration = .milliseconds(300)) {
        guard content == .text else { return }
        diffTask?.cancel()
        // Kept as state: the request must survive this task being cancelled by the next edit
        if reloadBase {
            gitBaseLoaded = false
            asksInFront = false
            // The same occasions (the file was loaded again, the repository changed) change the blame
            scheduleBlame()
        }
        let text = storage.string
        let url = url
        let encoding = encoding
        let needBase = !gitBaseLoaded
        let cached = gitBase
        let environment = environment
        diffTask = Task { [weak self] in
            if delay > .zero { await environment.sleep(delay) }
            if Task.isCancelled { return }
            let lookup = needBase ? await environment.indexContent(url, encoding) : cached.map { .content($0) } ?? .absent
            var markers: [DiffMarker] = []
            if case .content(let base) = lookup { markers = await environment.markers(base, text) }
            // Every edit replaces this task, so a result for an older text arrives cancelled
            guard let self, !Task.isCancelled else { return }
            // No answer: keep the markers and do not remember anything, so the next occasion asks again (an
            // edit, or coming to the front)
            if lookup == .failed {
                self.asksInFront = true
                return
            }
            if needBase {
                if case .content(let base) = lookup { self.gitBase = base } else { self.gitBase = nil }
                self.gitBaseLoaded = true
                self.asksInFront = false
            }
            if self.diffMarkers != markers {
                self.diffMarkers = markers
                self.onDiffChanged?()
            }
        }
    }
}

/// Passes character edits of the text storage on to the document (which is not an NSObject)
@MainActor
private final class StorageObserver: NSObject, NSTextStorageDelegate {
    var onEdit: ((NSRange, Int) -> Void)?

    nonisolated func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
                                 range editedRange: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        MainActor.assumeIsolated { onEdit?(editedRange, delta) }
    }
}
