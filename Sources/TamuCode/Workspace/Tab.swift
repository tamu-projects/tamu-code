import Foundation
import Observation
import TamuCore

/// One open file. A tab is one of three things:
/// - a text file in the editor;
/// - a text file that also has a preview (HTML, Markdown, CSV, SVG), shown as editor, preview, or both side by
///   side, all on the same document;
/// - a file that is only shown (PDF, images, office documents, 3D models). Such a file is never read as text.
@MainActor
@Observable
final class Tab: Identifiable {
    enum Mode: String, Sendable { case editor, preview, split }

    /// A longer text (in UTF-16 units) opens in the editor alone, be its picture worth showing: that is drawn on the main
    /// thread, and nobody has asked for it yet. A million took 0.2 s with small shapes and 1.4 s with large ones.
    nonisolated static let besideLimit = 1_000_000

    let id = UUID()
    let location: DocumentLocation
    /// How the file can be shown other than as text; nil for a file that is only edited
    let viewer: ViewerKind?
    /// The file is read as text, whether or not that has happened yet
    let isText: Bool
    /// The text. nil for a file that is only shown, and for a text file until its tab first comes to the
    /// front (`load`). A tab that is nil here has nothing unsaved, nothing to compare with the disk, and
    /// starts no git: many tabs that come back with the session cost as good as nothing until they are used.
    private(set) var document: Document?
    /// What the preview shows, for a text file that has one. It works only while the tab shows the preview.
    private(set) var preview: PreviewModel?
    /// What the tab shows
    private(set) var mode: Mode
    /// The user allowed scripts for this tab's preview with its button. It counts only while the setting
    /// leaves that choice to each preview, and it ends when the preview is closed.
    private(set) var scriptsAllowed = false
    /// What the user chose for the long lines of this tab with the command: wrapped or not. nil follows the
    /// setting (`Workspace.wrapsLines`). It ends with the tab.
    var wrapChoice: Bool?
    /// For a file that is only shown: how many times it was found to be another one on disk. The viewer on
    /// screen follows it at once, one behind when its tab is shown again.
    private(set) var fileRevision = 0
    /// The file as it was when it was last looked at, or read by the viewer; nil when there was none, or when it
    /// is not known which one the viewer read
    @ObservationIgnored private var lastSeen: DiskStamp?

    @ObservationIgnored private let environment: DocumentEnvironment
    /// The cursor the text gets when it is read; from then on the document has it
    @ObservationIgnored private var unreadCursor = 0

    init(location: DocumentLocation, environment: DocumentEnvironment = .live) {
        self.location = location
        self.environment = environment
        viewer = ViewerKind.of(location.file)
        isText = viewer?.isTextBacked ?? true
        mode = isText ? .editor : .preview
        lastSeen = isText ? nil : DiskStamp(location.file)
    }

    /// Looks whether a file that is only shown has changed on disk. Nothing of it is read here. (A text is
    /// looked after by its `Document`.) A file that is gone stays on screen as it was: an app that saves may
    /// take it away for a moment. That it is back counts as a change, be it the same file.
    func checkFile() {
        guard !isText else { return }
        let now = DiskStamp(url)
        guard now != lastSeen else { return }
        lastSeen = now
        if now != nil { fileRevision += 1 }
    }

    /// The viewer has just read the file, or tried to; `before` is what was there when it began. That is the one
    /// a change is measured from, whatever was seen earlier: another one can have stood in its place all through
    /// the reading (or none), and the one that was seen earlier can come back. One that changed while it was
    /// read counts as not read. One that came and went within the reading is not noticed: the viewer reads by
    /// the path, and what it was given is not known here (docs/hardening-scope.md, left out).
    func fileWasRead(_ before: DiskStamp?) {
        guard !isText else { return }
        lastSeen = before == DiskStamp(url) ? before : nil
    }

    /// Reads the text. `Workspace` calls it whenever a tab becomes the active one, and nothing else does.
    /// True when the file was read now: not for a file that is only shown, nor a second time.
    @discardableResult
    func load() -> Bool {
        guard isText, document == nil else { return false }
        let document = Document(location: location, environment: environment)
        document.savedSelection = NSRange(location: unreadCursor, length: 0)
        preview = viewer.map { PreviewModel(document: document, kind: $0, environment: environment) }
        self.document = document
        if viewer?.opensBesideText == true, document.storage.length <= Self.besideLimit { setMode(.split) }
        return true
    }

    /// Where the cursor is in the text, for the session
    var cursor: Int {
        get { document?.savedSelection.location ?? unreadCursor }
        set {
            unreadCursor = newValue
            document?.savedSelection = NSRange(location: newValue, length: 0)
        }
    }

    /// How often its file was asked for from outside (Finder). Not observed: closing it with others looks at this.
    @ObservationIgnored var timesAskedFor = 0

    var url: URL { location.file }
    var name: String { url.lastPathComponent }
    var isDirty: Bool { document?.isDirty ?? false }
    /// A text file with a preview: the mode can be switched. Not when the file could not be read as text
    /// (binary, too large): there is nothing to make a preview from.
    var canPreview: Bool { preview != nil && document?.content == .text }

    /// Switches between editor, preview and both. Ignored for a tab that has only one of the two.
    func setMode(_ new: Mode) {
        guard canPreview else { return }
        mode = new
        preview?.setShown(new != .editor)
        if new == .editor { scriptsAllowed = false }
    }

    /// Allows or stops the scripts of this tab's preview. Only an HTML file has any.
    func setScriptsAllowed(_ allowed: Bool) {
        guard viewer == .html, canPreview, mode != .editor else { return }
        scriptsAllowed = allowed
    }

    /// Whether the text is prose: Markdown, LaTeX and the like, or of no known language. A table (CSV) is neither: a line
    /// of it is a row.
    var isProse: Bool {
        guard let document, viewer != .csv else { return false }
        return document.language.isProse
    }

    /// The editor is on screen (alone or next to the preview) with text in it
    var showsEditor: Bool { document?.content == .text && mode != .preview }
    /// The viewer is on screen (alone or next to the editor)
    var showsViewer: Bool { viewer != nil && mode != .editor }
}
