import AppKit
import Testing
import TamuCore
@testable import TamuCode

/// Answers the workspace's questions from a script and records what was asked
@MainActor
final class ScriptedPrompts: WorkspacePrompts {
    /// Answers to "save the changes?", in order. Without an answer left, the answer is "cancel".
    var saveAnswers: [SaveChoice] = []
    /// Answers to "save before opening it in another app?", in the same way
    var openAnswers: [OpenChoice] = []
    var askedBeforeOpening: [String] = []
    var overwrite = false
    var saveAsUTF8 = false
    var folder: URL?
    var askedToSave: [String] = []
    var askedToOverwrite: [String] = []
    var askedToSaveAsUTF8: [String] = []
    var switchRepository = false
    var saveDuringSwitch = false
    var askedToSwitch: [String] = []
    var askedToSaveDuringSwitch: [String] = []
    var problems: [WorkspaceProblem] = []
    /// Runs while the "save the changes?" dialog is up
    var whileAsking: ((Tab) -> Void)?
    /// Runs once, while the question about a whole repository is up
    var whileConfirmingSwitch: (() -> Void)?
    /// Runs once, while the "overwrite?" dialog is up (it may set the one for the next time)
    var whileConfirming: (() -> Void)?
    /// Runs once, while the question whether to save during a switch is up
    var whileConfirmingSave: (() -> Void)?
    /// Runs once, while the question whether to save as UTF-8 is up
    var whileConfirmingUTF8: (() -> Void)?

    func askToSave(_ tab: Tab) -> SaveChoice {
        askedToSave.append(tab.name)
        whileAsking?(tab)
        return saveAnswers.isEmpty ? .cancel : saveAnswers.removeFirst()
    }

    func askToSaveBeforeOpening(_ tab: Tab) -> OpenChoice {
        askedBeforeOpening.append(tab.name)
        whileAsking?(tab)
        return openAnswers.isEmpty ? .cancel : openAnswers.removeFirst()
    }

    func confirmOverwrite(_ tab: Tab) -> Bool {
        askedToOverwrite.append(tab.name)
        let hook = whileConfirming
        whileConfirming = nil
        hook?()
        return overwrite
    }

    func confirmSaveAsUTF8(_ tab: Tab) -> Bool {
        askedToSaveAsUTF8.append(tab.name)
        let hook = whileConfirmingUTF8
        whileConfirmingUTF8 = nil
        hook?()
        return saveAsUTF8
    }

    func confirmSwitch(of repository: String, to branch: String) -> Bool {
        askedToSwitch.append("\(repository) -> \(branch)")
        let hook = whileConfirmingSwitch
        whileConfirmingSwitch = nil
        hook?()
        return switchRepository
    }

    func confirmSaveDuringSwitch(to branch: String) -> Bool {
        askedToSaveDuringSwitch.append(branch)
        let hook = whileConfirmingSave
        whileConfirmingSave = nil
        hook?()
        return saveDuringSwitch
    }

    /// Runs once, while the user is told of a problem
    var whileReporting: (() -> Void)?

    func report(_ problem: WorkspaceProblem) {
        problems.append(problem)
        let hook = whileReporting
        whileReporting = nil
        hook?()
    }
    func chooseFolder() -> URL? { folder }
}

@MainActor
final class RecordingEditor: EditorBridge {
    var hasFocus = true
    var selectedText: String?
    var captures = 0
    var focuses = 0
    var revealed: [String] = []
    var performed: [CommandID] = []
    var letGo: [String] = []

    /// The file whose text it holds; nil when what is shown has no editor
    var held: String?

    func captureState() { captures += 1 }
    func hold(_ document: Document?, wraps: Bool) { held = document?.name }
    func letGo(of document: Document) { letGo.append(document.name) }
    func focus() { focuses += 1 }
    func reveal(_ document: Document, line: Int, column: Int, length: Int) {
        revealed.append("\(document.name):\(line):\(column):\(length)")
    }
    func perform(_ command: CommandID) { performed.append(command) }
}

@MainActor
final class RecordingViewers: ViewerBridge {
    var discarded: [String] = []
    var permissionChanges = 0
    func discardViewer(of tab: Tab) { discarded.append(tab.name) }
    func previewPermissionsChanged() { permissionChanges += 1 }
    var mermaidFiles: [URL?] = []
    func mermaidChanged(to file: URL?) { mermaidFiles.append(file) }
}

/// Stands in for reading the repository: counts the reads and answers with the git directory it was given
final class RepositoryStub: @unchecked Sendable {
    private let lock = NSLock()
    private var reads = 0
    private var foldersRead: [String] = []
    private var directory: String?
    private var others: [String: String] = [:]
    private var ignoredPaths: Set<String> = []
    private var asked: GitPermissions.Question?
    private var missing = false
    private var graphs: [Bool] = []

    var count: Int { lock.withLock { reads } }
    /// The folder of each read
    var folders: [String] { lock.withLock { foldersRead } }
    /// For each read, whether the commit graph was asked for
    var graphsAsked: [Bool] { lock.withLock { graphs } }
    /// What the user is said to have to allow first
    var question: GitPermissions.Question? {
        get { lock.withLock { asked } }
        set { lock.withLock { asked = newValue } }
    }
    /// No git is said to be on this Mac
    var isMissing: Bool {
        get { lock.withLock { missing } }
        set { lock.withLock { missing = newValue } }
    }
    /// What git is said to ignore
    var ignored: Set<String> {
        get { lock.withLock { ignoredPaths } }
        set { lock.withLock { ignoredPaths = newValue } }
    }
    var gitDirectory: String? {
        get { lock.withLock { directory } }
        set { lock.withLock { directory = newValue } }
    }
    /// The git directories of folders that have another one than `gitDirectory`, by the folder's path
    var otherGitDirectories: [String: String] {
        get { lock.withLock { others } }
        set { lock.withLock { others = newValue } }
    }

    func read(_ folder: URL, graph: Bool = true) -> GitGraphModel.Snapshot {
        lock.withLock {
            reads += 1
            foldersRead.append(folder.path)
            let directory = others[folder.path] ?? directory
            graphs.append(graph)
            if missing { return GitGraphModel.Snapshot(gitAvailable: false) }
            if let asked { return GitGraphModel.Snapshot(question: asked) }
            // The top folder of the repository is the folder above its git directory
            var snapshot = GitGraphModel.Snapshot(gitAvailable: true, isRepository: directory != nil, entries: graph ? [] : nil,
                                                  currentBranch: nil, gitDirectory: directory,
                                                  topLevel: directory.map { URL(fileURLWithPath: $0).deletingLastPathComponent() })
            snapshot.ignored = ignoredPaths
            return snapshot
        }
    }
}

/// Stands in for asking git for the version of a file in the index: nothing is tracked, and who asked is kept
@MainActor
final class IndexStub {
    var asked: [String] = []
    /// The files whose lines were asked about (`git blame`)
    var blamed: [String] = []
}

/// Stands in for the read of the changed files alone (`git status`): no test of the workspace starts git for it
@MainActor
final class ChangesStub {
    private(set) var reads = 0
    /// What git is said to answer; nil is no answer
    var answer: [ChangedFile]? = []
    /// With `holds`, a read waits here until the test lets it go with its answer
    let gate = Gate<[ChangedFile]?>()
    var holds = false

    func read() async -> [ChangedFile]? {
        reads += 1
        if holds { return await gate.wait() }
        return answer
    }
}

/// Stands in for the Trash, which is the user's: what is thrown away goes to a temporary folder
@MainActor
final class TrashStub {
    let bin: TempDir
    var fails = false
    private(set) var taken: [String] = []

    init() throws { bin = try TempDir() }

    func take(_ url: URL) throws {
        if fails { throw FileOperations.Failure.failed("the trash is full") }
        try FileManager.default.moveItem(at: url, to: bin.path("\(taken.count)-" + url.lastPathComponent))
        taken.append(url.lastPathComponent)
    }
}

/// Stands in for the other apps of the Mac: no test starts one
@MainActor
final class AppsStub {
    /// What opening a file fails with; nil lets it through
    var failure: (any Error)?
    /// The files that were opened, and what was on disk then
    private(set) var opened: [String] = []
    private(set) var contents: [String] = []

    func open(_ file: URL) throws {
        if let failure { throw failure }
        opened.append(file.path)
        contents.append((try? String(contentsOf: file, encoding: .utf8)) ?? "")
    }
}

/// Stands in for the short waits, after which events are dealt with together: they end at once, or while there is
/// a gate, when the test says so
@MainActor
final class SleepStub {
    var gate: Gate<Void>?
    func wait() async { await gate?.wait() }
}

/// Stands in for the git calls that change a repository or go out to a remote: no test switches a branch or
/// fetches for real through the workspace
@MainActor
final class GitStub {
    /// What git says when it refuses the switch; nil lets it through
    var refusal: String?
    /// The folder is said to be in another repository than the one to be switched
    var isElsewhere = false
    /// git is said not to be allowed there
    var isNotAllowed = false
    private(set) var switched: [String] = []
    /// The top folders of the repositories that were to be switched
    private(set) var tops: [String] = []
    /// With `holdsSwitch`, a switch waits here until the test lets it go
    let switching = Gate<Void>()
    var holdsSwitch = false
    /// The wait after which a switch counts as long: it ends when the test says so
    let patience = Gate<Void>()
    private(set) var fetches = 0
    /// The repositories the user let git run in, and where they are to be asked
    var allowed: [GitPermissions.Question] = []
    var policies: [GitPermissions.Policy] = []
    /// What looking for git anew comes to
    var isFound = false
    var fetchSucceeds = true
    /// The waits between two looks whether to fetch. With `holdsTurns` each waits here until the test lets
    /// it go; otherwise they wait on the clock, far longer than a test runs.
    private(set) var pauses: [Duration] = []
    let turns = Gate<Void>()
    var holdsTurns = false

    func switchBranch(_ branch: Branch, _ top: URL) async -> BranchSwitchFailure? {
        switched.append(branch.name)
        tops.append(top.path)
        if holdsSwitch { await switching.wait() }
        return isNotAllowed ? .notAllowed : isElsewhere ? .otherRepository : refusal.map { .refused($0) }
    }

    func fetch() -> Bool {
        fetches += 1
        return fetchSucceeds
    }

    func pause(_ duration: Duration) async {
        guard holdsTurns else {
            try? await Task.sleep(for: duration)
            return
        }
        pauses.append(duration)
        await turns.wait()
    }
}

private typealias Harness = WorkspaceHarness

/// Most tests have one window: what is asked of all windows is asked through it
@MainActor
extension Projects {
    func openExternal(_ urls: [URL]) { windows?.openExternal(urls) }
    func prepareToQuit() -> Bool { windows?.prepareToQuit() ?? false }
    func appBecameActive() { windows?.appBecameActive() }
}

@MainActor
extension ShortcutDispatcher {
    convenience init(projects: Projects) { self.init(windows: projects.windows!) }
}

/// A window with one project, and stand-ins for all it asks of others. `ProjectsTests` uses it as well.
@MainActor
final class WorkspaceHarness {
    let dir: TempDir
    let scratch: ScratchDefaults
    let prompts = ScriptedPrompts()
    let editor = RecordingEditor()
    let viewers = RecordingViewers()
    let repository = RepositoryStub()
    let git = GitStub()
    let changes = ChangesStub()
    let index = IndexStub()
    let apps = AppsStub()
    let sleeps = SleepStub()
    let trash: TrashStub
    private let watching: Bool
    private(set) var windows: Windows
    /// The window that was there first
    var projects: Projects { windows.first }
    /// The project that was in front when the window was made
    private(set) var workspace: Workspace

    /// A workspace with `dir` open as its folder (or with no folder). With `watching`, the real file watchers
    /// run; otherwise the tests hand the events over themselves.
    init(folder: Bool = true, watching: Bool = false) throws {
        dir = try TempDir()
        scratch = try ScratchDefaults()
        trash = try TrashStub()
        self.watching = watching
        windows = Self.make(scratch, repository, trash, git, changes, index, apps, sleeps, watching)
        workspace = windows.first.workspace
        attach()
        if folder { workspace.openFolder(dir.url) }
    }

    private static func make(_ scratch: ScratchDefaults, _ repository: RepositoryStub, _ trash: TrashStub,
                             _ git: GitStub, _ changes: ChangesStub, _ index: IndexStub, _ apps: AppsStub,
                             _ sleeps: SleepStub, _ watching: Bool) -> Windows {
        var environment = WorkspaceEnvironment()
        environment.document = .quiet
        environment.document.indexContent = { url, _ in
            index.asked.append(url.lastPathComponent)
            return .absent
        }
        environment.document.blame = { url in
            index.blamed.append(url.lastPathComponent)
            return nil
        }
        environment.sleep = { _ in await sleeps.wait() }
        environment.readRepository = { repository.read($0, graph: $1) }
        environment.readChanges = { _ in await changes.read() }
        environment.relocateGit = { git.isFound }
        environment.trash = { try trash.take($0) }
        environment.openInDefaultApp = { try apps.open($0) }
        environment.switchBranch = { _, branch, top in await git.switchBranch(branch, top) }
        environment.switchPause = { _ in await git.patience.wait() }
        environment.allowGit = { git.allowed.append($0) }
        environment.hasAllowedGit = { !git.allowed.isEmpty }
        environment.forgetAllowedGit = { git.allowed = [] }
        environment.askBeforeGit = { git.policies.append($0) }
        environment.fetch = { _ in git.fetch() }
        environment.fetchPause = { await git.pause($0) }
        environment.watchesFiles = watching
        return Windows(settings: AppSettings(defaults: scratch.defaults),
                       keyBindings: KeyBindingStore(defaults: scratch.defaults),
                       sessionStore: SessionStore(defaults: scratch.defaults), environment: environment)
    }

    private func attach() {
        windows.prompts = prompts
        projects.editor = editor
        projects.viewers = viewers
    }

    /// Quits and launches again on the same settings
    func relaunch(arguments: [String] = []) {
        windows = Self.make(scratch, repository, trash, git, changes, index, apps, sleeps, watching)
        attach()
        windows.restore(arguments: arguments)
        workspace = projects.workspace
    }

    @discardableResult
    func open(_ name: String, _ content: String = "text\n") throws -> Tab {
        workspace.open(try dir.file(name, content))
    }

    func type(_ text: String, in tab: Tab) {
        tab.document?.storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: text)
    }

    var names: [String] { workspace.tabs.map(\.name) }
}

@MainActor
@Suite struct WorkspaceTabTests {
    @Test func aFileHasOneTabHoweverItIsReached() throws {
        let h = try Harness()
        let first = try h.open("src/a.txt")
        try h.dir.link("alias", to: "src")
        let second = h.workspace.open(h.dir.path("alias/a.txt"))
        #expect(first === second)
        #expect(h.names == ["a.txt"])
        #expect(first.location.readableFolder == h.dir.url)
    }

    @Test func newTabsOpenNextToTheActiveOne() throws {
        let h = try Harness()
        let a = try h.open("a.txt")
        try h.open("b.txt")
        h.workspace.activate(a)
        try h.open("c.txt")
        #expect(h.names == ["a.txt", "c.txt", "b.txt"])
        #expect(h.workspace.activeTab?.name == "c.txt")
        #expect(h.workspace.recentPaths == ["c.txt", "a.txt", "b.txt"])
    }

    @Test func aTabMovesToThePlaceOfAnotherAndTheOrderIsKept() throws {
        let h = try Harness()
        let a = try h.open("a.txt")
        let b = try h.open("b.txt")
        let c = try h.open("c.txt")
        try h.open("d.txt")
        h.workspace.activate(b)

        h.workspace.move(a, toPlaceOf: c) // to the right: the ones between move left
        #expect(h.names == ["b.txt", "c.txt", "a.txt", "d.txt"])
        h.workspace.move(a, toPlaceOf: b) // to the left
        #expect(h.names == ["a.txt", "b.txt", "c.txt", "d.txt"])
        h.workspace.move(c, toPlaceOf: c)
        #expect(h.names == ["a.txt", "b.txt", "c.txt", "d.txt"])
        #expect(h.workspace.activeTab === b)

        // A tab that was closed meanwhile is not put back
        h.workspace.close(c)
        h.workspace.move(c, toPlaceOf: a)
        h.workspace.move(a, toPlaceOf: c)
        #expect(h.names == ["a.txt", "b.txt", "d.txt"])

        h.workspace.move(a, toPlaceOf: b)
        h.relaunch()
        #expect(h.names == ["b.txt", "a.txt", "d.txt"])
    }

    @Test func tabKindsFollowTheFileType() throws {
        let h = try Harness()
        let source = try h.open("main.swift")
        #expect(source.document != nil)
        #expect(!source.canPreview)
        source.setMode(.preview)
        #expect(source.mode == .editor) // nothing to preview

        let page = try h.open("index.html", "<p>hi</p>\n")
        #expect(page.canPreview)
        #expect(page.mode == .editor)
        page.setMode(.split)
        #expect(page.showsEditor)
        page.setMode(.preview)
        #expect(!page.showsEditor)

        // A file that is only shown is never read as a document
        let paper = try h.open("paper.pdf", "%PDF-1.7 not really")
        #expect(paper.document == nil)
        #expect(paper.viewer == .pdf)
        #expect(paper.mode == .preview)
        #expect(!paper.isDirty)
        #expect(h.workspace.close(paper))
    }

    /// An SVG shows its text and the picture from the start, and what the user chooses after that stays
    @Test func anSVGOpensWithItsPictureBesideTheText() throws {
        let h = try Harness()
        let logo = try h.open("logo.svg", "<svg/>\n")
        #expect(logo.mode == .split)
        #expect(logo.showsEditor)
        #expect(logo.showsViewer)
        #expect(h.editor.held == "logo.svg")

        h.workspace.setMode(.editor, of: logo)
        try h.open("a.txt")
        h.workspace.activate(logo)
        #expect(logo.mode == .editor)

        // Without a text there is nothing to make a picture from
        let broken = try h.open("broken.svg", "<svg>\0</svg>")
        #expect(broken.mode == .editor)
        #expect(!broken.showsViewer)
        // Nor when it stops being text later: the picture from before is not left standing
        h.workspace.setMode(.split, of: logo)
        h.workspace.activate(logo)
        try Data("<svg>\0</svg>".utf8).write(to: logo.url)
        h.workspace.appBecameActive()
        #expect(logo.document?.content == .binary)
        #expect(!logo.showsViewer)
        try Data("<svg/>".utf8).write(to: logo.url)
        h.workspace.appBecameActive()
        #expect(logo.showsViewer)
        h.workspace.activate(broken)

        // Behind another tab nothing is read, so nothing is shown either until its turn comes
        h.relaunch()
        let again = try #require(h.workspace.tabs.first { $0.name == "logo.svg" })
        #expect(again.document == nil)
        h.workspace.activate(again)
        #expect(again.mode == .split)
    }

    @Test func openingAtALineRevealsItInTheEditor() throws {
        let h = try Harness()
        try h.open("a.txt")
        h.workspace.open(h.dir.path("a.txt"), line: 3, column: 2, length: 4)
        #expect(h.editor.revealed == ["a.txt:3:2:4"])
    }

    /// The editor is made when a tab first shows it. A search result that is opened before that (a folder
    /// was opened and searched, nothing else) has no editor to tell where to go: the place waits in the
    /// document for the editor that shows it.
    @Test func aPlaceAskedForBeforeThereIsAnEditorWaitsInTheDocument() throws {
        let h = try Harness()
        h.workspace.editor = nil
        let tab = h.workspace.open(try h.dir.file("a.txt", "one\ntwo\nthree\n"), line: 3, column: 2, length: 4)
        let place = try #require(tab.document?.pendingReveal)
        #expect(place == (line: 3, column: 2, length: 4))
        // Opened without a place, nothing waits
        #expect(h.workspace.open(try h.dir.file("b.txt")).document?.pendingReveal?.line == nil)
    }

    /// A tab that shows its preview alone has no editor on screen: going to a line brings the editor back
    /// next to the preview
    @Test func goingToALineOfATabThatShowsItsPreviewAloneBringsTheEditorBack() throws {
        let h = try Harness()
        let page = try h.open("page.md", "# one\n\ntwo\n")
        h.workspace.setMode(.preview, of: page)
        h.workspace.open(h.dir.path("page.md"), line: 3, column: 0, length: 3)
        #expect(page.mode == .split)
        #expect(h.editor.revealed == ["page.md:3:0:3"])
        #expect(h.viewers.discarded.isEmpty)
        // Opened without a line, it is left as it shows
        h.workspace.setMode(.preview, of: page)
        h.workspace.open(h.dir.path("page.md"))
        #expect(page.mode == .preview)
    }

    @Test func closingTheActiveTabActivatesItsNeighbor() throws {
        let h = try Harness()
        let a = try h.open("a.txt")
        let b = try h.open("b.txt")
        let c = try h.open("c.txt")
        h.workspace.activate(b)
        #expect(h.workspace.close(b))
        #expect(h.workspace.activeTab === c)
        #expect(h.workspace.close(c))
        #expect(h.workspace.activeTab === a)
        #expect(h.workspace.close(a))
        #expect(h.workspace.activeTab == nil)
        // The editor is told of every document that goes, the last one included: nothing takes its place
        #expect(h.editor.letGo == ["b.txt", "c.txt", "a.txt"])
    }

    /// A viewer lives as long as its tab: switching tabs keeps it, closing the tab (on any path) ends it
    @Test func viewersAreToldWhenTheirTabGoesAwayAndNotBefore() throws {
        let h = try Harness()
        let paper = try h.open("paper.pdf", "%PDF-1.7 not really")
        try h.open("photo.png", "not really")
        let text = try h.open("a.txt")
        h.workspace.activate(paper)
        h.workspace.activate(text)
        #expect(h.viewers.discarded.isEmpty)

        h.type("edit", in: text)
        h.prompts.saveAnswers = [.cancel]
        #expect(!h.workspace.closeAll())
        #expect(h.viewers.discarded.isEmpty) // nothing was closed

        #expect(h.workspace.close(paper))
        #expect(h.viewers.discarded == ["paper.pdf"])
        h.prompts.saveAnswers = [.discard]
        #expect(h.workspace.openFolder(try h.dir.folder("other")))
        #expect(h.viewers.discarded == ["paper.pdf", "photo.png", "a.txt"])
    }
}

/// Every path on which a document goes away asks about unsaved edits first
@MainActor
@Suite struct WorkspaceUnsavedTests {
    @Test func closingAnEditedTabAsksAndFollowsTheAnswer() throws {
        let h = try Harness()
        let tab = try h.open("a.txt", "one\n")
        h.type("mine ", in: tab)

        h.prompts.saveAnswers = [.cancel]
        #expect(!h.workspace.close(tab))
        #expect(h.names == ["a.txt"])
        #expect(try h.dir.read("a.txt") == "one\n")

        h.prompts.saveAnswers = [.save]
        #expect(h.workspace.close(tab))
        #expect(h.names.isEmpty)
        #expect(try h.dir.read("a.txt") == "mine one\n")
        #expect(h.prompts.askedToSave == ["a.txt", "a.txt"])
    }

    @Test func discardingClosesWithoutWriting() throws {
        let h = try Harness()
        let tab = try h.open("a.txt", "one\n")
        h.type("mine ", in: tab)
        h.prompts.saveAnswers = [.discard]
        #expect(h.workspace.close(tab))
        #expect(try h.dir.read("a.txt") == "one\n")
    }

    @Test func unchangedTabsCloseWithoutAsking() throws {
        let h = try Harness()
        let tab = try h.open("a.txt")
        #expect(h.workspace.close(tab))
        #expect(h.prompts.askedToSave.isEmpty)
    }

    /// All questions come before any save: a cancel at the second tab leaves the first one unwritten too
    @Test func cancelWhileClosingAllKeepsEveryTabAndWritesNothing() throws {
        let h = try Harness()
        let a = try h.open("a.txt", "a\n")
        try h.open("clean.txt")
        let b = try h.open("b.txt", "b\n")
        h.type("x", in: a)
        h.type("y", in: b)
        h.prompts.saveAnswers = [.save, .cancel]
        #expect(!h.workspace.closeAll())
        #expect(h.names == ["a.txt", "clean.txt", "b.txt"])
        #expect(h.prompts.askedToSave == ["a.txt", "b.txt"])
        #expect(try h.dir.read("a.txt") == "a\n")
        #expect(a.isDirty && b.isDirty)

        h.prompts.saveAnswers = [.save, .discard]
        #expect(h.workspace.closeAll())
        #expect(h.names.isEmpty)
        #expect(try h.dir.read("a.txt") == "xa\n")
        #expect(try h.dir.read("b.txt") == "b\n")
    }

    @Test func failedSaveWhileClosingAllKeepsEveryTab() throws {
        let h = try Harness()
        let a = try h.open("a.txt", "a\n")
        try h.open("b.txt")
        h.type("x", in: a)
        try Data("changed outside and longer\n".utf8).write(to: h.dir.path("a.txt"))
        h.prompts.saveAnswers = [.save]
        h.prompts.overwrite = false // the conflict is declined
        #expect(!h.workspace.closeAll())
        #expect(h.names == ["a.txt", "b.txt"])
        #expect(try h.dir.read("a.txt") == "changed outside and longer\n")
    }

    /// The file was moved away and a folder made under its name (outside the app, or by a switch of
    /// branches). Closing with "save" and "overwrite" does not take the folder: the save fails, the tab stays.
    @Test func aFolderThatTookTheFilesPlaceIsNotReplacedByClosingWithASave() throws {
        let h = try Harness()
        let tab = try h.open("a.txt", "a\n")
        h.type("x", in: tab)
        try FileManager.default.removeItem(at: h.dir.path("a.txt"))
        try h.dir.file("a.txt/inner.txt", "kept")
        h.prompts.saveAnswers = [.save]
        h.prompts.overwrite = true
        #expect(!h.workspace.close(tab))
        #expect(h.names == ["a.txt"])
        #expect(try h.dir.read("a.txt/inner.txt") == "kept")
        #expect(tab.isDirty)
        guard case .saveFailed = h.prompts.problems.last else {
            Issue.record("expected a save failure")
            return
        }
    }

    @Test func switchingTheFolderAsksFirstAndTouchesNothingOnCancel() throws {
        let h = try Harness()
        let other = try TempDir()
        let inside = try h.open("a.txt", "a\n")
        let outside = h.workspace.open(try other.file("standalone.txt"))
        #expect(outside.location.readableFolder == nil)
        h.type("x", in: inside)

        h.prompts.saveAnswers = [.cancel]
        #expect(!h.workspace.openFolder(other.url))
        #expect(h.workspace.rootURL == h.dir.url)
        #expect(h.names == ["a.txt", "standalone.txt"])
        // The file opened on its own is still known as such
        #expect(h.workspace.open(other.path("standalone.txt")).location.readableFolder == nil)

        h.prompts.saveAnswers = [.discard]
        #expect(h.workspace.openFolder(other.url))
        #expect(h.workspace.rootURL == other.url)
        #expect(h.names.isEmpty)
        #expect(h.workspace.recentPaths.isEmpty)
        #expect(h.workspace.open(other.path("standalone.txt")).location.readableFolder == other.url)
    }

    @Test func quittingAsksAndCanBeCancelled() throws {
        let h = try Harness()
        let tab = try h.open("a.txt", "a\n")
        h.type("x", in: tab)
        h.prompts.saveAnswers = [.cancel]
        #expect(!h.projects.prepareToQuit())
        h.prompts.saveAnswers = [.save]
        #expect(h.projects.prepareToQuit())
        #expect(try h.dir.read("a.txt") == "xa\n")
        #expect(h.editor.captures > 0)
    }

    @Test func withNobodyToAskEditsAreNotDropped() throws {
        let h = try Harness()
        let tab = try h.open("a.txt", "a\n")
        h.type("x", in: tab)
        h.workspace.prompts = nil
        #expect(!h.workspace.close(tab))
        #expect(!h.workspace.closeAll())
        #expect(!h.projects.prepareToQuit())
        #expect(h.names == ["a.txt"])
    }

    /// While a dialog is up, other things can happen. A tab that is gone by then is not closed a second time.
    @Test func tabClosedWhileADialogIsUpIsNotClosedAgain() throws {
        let h = try Harness()
        let edited = try h.open("edited.txt", "a\n")
        let clean = try h.open("clean.txt")
        h.type("x", in: edited)
        h.prompts.saveAnswers = [.discard]
        h.prompts.whileAsking = { [workspace = h.workspace] _ in workspace.close(clean) }
        #expect(h.workspace.closeAll())
        #expect(h.names.isEmpty)
        // Each closed tab can be reopened exactly once
        h.workspace.perform(.reopenClosedTab)
        h.workspace.perform(.reopenClosedTab)
        #expect(Set(h.names) == ["edited.txt", "clean.txt"])
        #expect(!h.workspace.isEnabled(.reopenClosedTab))
    }
}

@MainActor
@Suite struct WorkspaceSaveTests {
    @Test func conflictIsWrittenOnlyAfterTheUserConfirms() throws {
        let h = try Harness()
        let tab = try h.open("a.txt", "base\n")
        h.type("mine ", in: tab)
        try Data("theirs, and longer\n".utf8).write(to: h.dir.path("a.txt"))

        #expect(!h.workspace.save(tab))
        #expect(h.prompts.askedToOverwrite == ["a.txt"])
        #expect(try h.dir.read("a.txt") == "theirs, and longer\n")
        #expect(tab.isDirty)

        h.prompts.overwrite = true
        #expect(h.workspace.save(tab))
        #expect(try h.dir.read("a.txt") == "mine base\n")
        #expect(!tab.isDirty)
    }

    /// The answer is for what was on disk when the question came up. What is written while it is up is
    /// asked about again.
    @Test func aChangeMadeWhileTheQuestionIsUpIsAskedAboutAgain() throws {
        let h = try Harness()
        let tab = try h.open("a.txt", "base\n")
        h.type("mine ", in: tab)
        try Data("theirs, and longer\n".utf8).write(to: h.dir.path("a.txt"))
        var seenAtTheSecondQuestion: String?
        h.prompts.overwrite = true
        h.prompts.whileConfirming = { [dir = h.dir, prompts = h.prompts] in
            try? Data("theirs, written later\n".utf8).write(to: dir.path("a.txt"))
            prompts.whileConfirming = { seenAtTheSecondQuestion = try? dir.read("a.txt") }
        }
        #expect(h.workspace.save(tab))
        #expect(h.prompts.askedToOverwrite == ["a.txt", "a.txt"])
        #expect(seenAtTheSecondQuestion == "theirs, written later\n")
        #expect(try h.dir.read("a.txt") == "mine base\n")
    }

    /// Two questions about one file on top of each other: the folder is switched while the first is up, and the
    /// switch asks to save the same tab. The user keeps the later version there. The "yes" to the first
    /// question is about the version before that, and must not write over the later one.
    @Test func consentToOverwriteOneVersionIsNoConsentForALaterOne() throws {
        let h = try Harness()
        let other = try TempDir()
        let tab = try h.open("a.txt", "base\n")
        h.type("mine ", in: tab)
        try h.dir.file("a.txt", "version A, longer\n")
        h.prompts.saveAnswers = [.save]
        h.prompts.whileConfirming = { [prompts = h.prompts, dir = h.dir] in
            _ = try? dir.file("a.txt", "version B, longer still\n")
            prompts.overwrite = false
            h.workspace.openFolder(other.url)
            #expect(prompts.askedToOverwrite.count == 2)
            // The answer to the first question; when it is asked about B once more, the answer is no
            prompts.overwrite = true
            prompts.whileConfirming = { prompts.overwrite = false }
        }
        #expect(!h.workspace.save(tab))
        #expect(try h.dir.read("a.txt") == "version B, longer still\n")
        #expect(h.prompts.askedToOverwrite.count == 3)
        #expect(tab.isDirty && h.workspace.tabs.first === tab)
        #expect(tab.document?.storage.string == "mine base\n")
        // Asked for again, and agreed to, it is saved as ever
        h.prompts.overwrite = true
        #expect(h.workspace.save(tab))
        #expect(try h.dir.read("a.txt") == "mine base\n")
    }

    /// The file goes away while the user is asked, about it or about the next file. The save makes it again where it
    /// was. When another folder has taken the place of the file's, nothing is made: a link to nothing in there stays.
    /// The next save is asked for with the path as it is now, and goes there.
    @Test(arguments: [false, true], [false, true])
    func aFileIsMadeAgainOnlyWhereItWasWhenTheSaveWasAskedFor(swaps: Bool, closes: Bool) throws {
        let h = try Harness()
        let tab = try h.open("current/b.txt", "one\n"), last = try h.open("c.txt", "one\n")
        h.type("mine ", in: tab)
        h.type("mine ", in: last)
        try h.dir.folder("other")
        let link = try h.dir.link("other/b.txt", to: "missing")
        let goes = { [dir = h.dir] in
            if swaps {
                #expect(rename(dir.path("current").path, dir.path("old").path) == 0)
                _ = try? dir.link("current", to: "other")
            } else {
                try? FileManager.default.removeItem(at: tab.url)
            }
        }
        if closes {
            h.prompts.saveAnswers = [.save, .save]
            h.prompts.whileAsking = { if $0 === last { goes() } }
            #expect(h.workspace.closeAll() == !swaps)
        } else {
            try h.dir.file("current/b.txt", "somebody else\n")
            h.prompts.overwrite = true
            h.prompts.whileConfirming = goes
            #expect(h.workspace.save(tab) == !swaps)
        }
        #expect(h.prompts.askedToOverwrite.count == (closes ? 0 : 1))
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) == "missing")
        guard swaps else {
            #expect(try h.dir.read("current/b.txt") == "mine one\n")
            return
        }
        #expect(tab.isDirty && tab.document?.deletedOnDisk == true)
        #expect(h.workspace.save(tab))
        #expect(try h.dir.read("other/b.txt") == "mine one\n")
    }

    /// The tab went away while the question about it was up, renamed or closed without a save: its file is not
    /// made again under the old name
    @Test func aTabThatIsGoneByTheAnswerIsNotSaved() throws {
        let h = try Harness()
        let a = try h.open("a.txt", "base\n"), b = try h.open("b.txt", "base\n")
        h.type("mine ", in: a)
        h.type("mine ", in: b)
        try h.dir.file("a.txt", "theirs, and longer\n")
        h.prompts.overwrite = true
        h.prompts.saveAnswers = [.discard, .discard]
        h.prompts.whileConfirming = { [dir = h.dir] in
            #expect(h.workspace.rename(dir.path("a.txt"), to: "renamed.txt", drawnFor: dir.url) != nil)
            // One that the same "save all" has not come to yet
            #expect(h.workspace.rename(dir.path("b.txt"), to: "other.txt", drawnFor: dir.url) != nil)
        }
        h.workspace.saveAll()
        #expect(try h.dir.entries() == ["other.txt", "renamed.txt"])
        #expect(try h.dir.read("renamed.txt") == "theirs, and longer\n")
        #expect(try h.dir.read("other.txt") == "base\n")
    }

    /// Such a tab does not hold up the closing of the others either: nothing of it is left to be settled
    @Test func aTabThatIsGoneByTheAnswerDoesNotStopTheClosing() throws {
        let h = try Harness()
        let a = try h.open("a.txt", "base\n"), b = try h.open("b.txt", "base\n")
        h.type("mine ", in: a)
        h.type("mine ", in: b)
        try h.dir.file("a.txt", "theirs, and longer\n")
        h.prompts.overwrite = true
        h.prompts.saveAnswers = [.save, .save, .discard]
        h.prompts.whileConfirming = { #expect(h.workspace.close(a)) }
        #expect(h.projects.prepareToQuit())
        #expect(try h.dir.read("a.txt") == "theirs, and longer\n")
        #expect(try h.dir.read("b.txt") == "mine base\n")
    }

    @Test func unencodableTextCanBeSavedAsUTF8() throws {
        let h = try Harness()
        let url = try h.dir.file("latin.txt", Data([0x63, 0x61, 0x66, 0xE9, 0x0A]))
        let tab = h.workspace.open(url)
        #expect(tab.document?.encoding == .latin1)
        h.type("日本語 ", in: tab)
        #expect(!h.workspace.save(tab))
        #expect(h.prompts.askedToSaveAsUTF8 == ["latin.txt"])
        #expect(try Data(contentsOf: url) == Data([0x63, 0x61, 0x66, 0xE9, 0x0A]))

        h.prompts.saveAsUTF8 = true
        #expect(h.workspace.save(tab))
        #expect(try h.dir.read("latin.txt") == "日本語 caf\u{E9}\n")
        #expect(tab.document?.encoding == .utf8)
    }

    /// The "yes" to UTF-8 was for that save. When it is not made after all, the document is what it was: with
    /// the edit taken back nothing is unsaved, and the next save does not turn the file into another encoding.
    @Test func aSaveThatIsNotMadeLeavesTheEncodingAlone() async throws {
        let latin = Data([0x63, 0x61, 0x66, 0xE9, 0x0A])
        for forAnotherApp in [false, true] {
            let h = try Harness()
            let tab = h.workspace.open(try h.dir.file("latin.txt", latin))
            h.type("日本 ", in: tab)
            h.prompts.saveAsUTF8 = true
            if forAnotherApp {
                // By the answer the path leads to another file than the one that is to be opened
                try h.dir.file("asked.txt", latin)
                try h.dir.file("different.txt", latin)
                try h.dir.link("latin.txt", to: "asked.txt")
                h.prompts.openAnswers = [.save]
                h.prompts.whileConfirmingUTF8 = { [dir = h.dir] in _ = try? dir.link("latin.txt", to: "different.txt") }
                h.workspace.openInDefaultApp(h.dir.path("asked.txt"), drawnFor: h.dir.url)
                await drain()
                #expect(h.apps.opened.isEmpty)
            } else {
                // By the answer the file is another one, and the user does not want to overwrite that
                h.prompts.whileConfirmingUTF8 = { [dir = h.dir] in _ = try? dir.file("latin.txt", latin + latin) }
                #expect(!h.workspace.save(tab))
                #expect(h.prompts.askedToOverwrite == ["latin.txt"])
                try h.dir.file("latin.txt", latin)
            }
            #expect(h.prompts.askedToSaveAsUTF8 == ["latin.txt"])
            #expect(tab.document?.encoding == .latin1)
            tab.document?.storage.replaceCharacters(in: NSRange(location: 0, length: 3), with: "")
            h.workspace.perform(.saveAll)
            #expect(!tab.isDirty)
            #expect(try Data(contentsOf: tab.url) == latin)
        }
    }

    @Test func writeFailureIsReportedAndTheEditsStay() throws {
        let h = try Harness()
        let tab = try h.open("locked/a.txt", "a\n")
        h.type("x", in: tab)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: h.dir.path("locked").path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: h.dir.path("locked").path) }
        #expect(!h.workspace.save(tab))
        guard case .saveFailed(let name, _) = h.prompts.problems.first else {
            Issue.record("expected a save failure")
            return
        }
        #expect(name == "a.txt")
        #expect(tab.isDirty)
    }

    @Test func saveAllWritesEveryEditedTab() throws {
        let h = try Harness()
        let a = try h.open("a.txt", "a\n")
        let b = try h.open("b.txt", "b\n")
        try h.open("c.txt", "c\n")
        h.type("x", in: a)
        h.type("y", in: b)
        #expect(h.workspace.isEnabled(.saveAll))
        h.workspace.perform(.saveAll)
        #expect(try h.dir.read("a.txt") == "xa\n")
        #expect(try h.dir.read("b.txt") == "yb\n")
        #expect(!h.workspace.isEnabled(.saveAll))
    }

    /// The banner's "reload" drops the edits because the user pressed it; a reload that cannot work keeps them
    @Test func reloadReplacesTheEditsOrReportsWhyNot() throws {
        let h = try Harness()
        let tab = try h.open("a.txt", "base\n")
        h.type("mine ", in: tab)
        try Data("theirs\n".utf8).write(to: h.dir.path("a.txt"))
        h.workspace.reload(tab)
        #expect(tab.document?.storage.string == "theirs\n")
        #expect(h.prompts.problems.isEmpty)

        h.type("mine ", in: tab)
        try Data([0x00, 0x01, 0x02]).write(to: h.dir.path("a.txt"))
        h.workspace.reload(tab)
        #expect(tab.document?.storage.string == "mine theirs\n")
        #expect(h.prompts.problems == [.reloadFailed(name: "a.txt")])
    }
}

/// Saves while git switches the branch. git may write a file after the save did, and the document, which
/// counts as saved, would follow the disk: what was saved would be gone without a word. So a save waits for git.
@MainActor
@Suite struct WorkspaceSaveDuringSwitchTests {
    private let other = Branch(name: "other", isRemote: false)

    /// A workspace in which git is under way to the branch `other`, with a file in a tab
    private func switching(_ h: Harness, _ content: String = "main\n") async throws -> Tab {
        h.repository.gitDirectory = h.dir.path(".git").path
        h.workspace.openFolder(h.dir.url)
        try await drain { h.workspace.git.topLevel != nil }
        let tab = try h.open("a.txt", content)
        h.git.holdsSwitch = true
        h.workspace.switchBranch(other, drawnFor: h.dir.url)
        try await drain { h.git.switching.arrivals == 1 && h.git.patience.arrivals == 1 }
        return tab
    }

    private func end(_ h: Harness) async throws {
        h.git.switching.release(0)
        try await drain { !h.workspace.isSwitchingBranch }
    }

    @Test func aSaveWaitsForTheSwitchAndIsMadeWhenItHasEnded() async throws {
        let h = try Harness(folder: false)
        let tab = try await switching(h)
        h.type("x", in: tab)
        h.workspace.perform(.save)
        h.workspace.perform(.save) // twice is once
        #expect(try h.dir.read("a.txt") == "main\n")
        #expect(tab.isDirty)
        // What is typed after the save was asked for goes with it
        h.type("y", in: tab)
        try await end(h)
        #expect(try h.dir.read("a.txt") == "yxmain\n")
        #expect(!tab.isDirty)
        #expect(h.prompts.askedToSaveDuringSwitch.isEmpty)
        #expect(h.prompts.askedToOverwrite.isEmpty)
    }

    @Test func saveAllWaitsToo() async throws {
        let h = try Harness(folder: false)
        let a = try await switching(h)
        let b = try h.open("b.txt", "main\n")
        h.type("x", in: a)
        h.type("x", in: b)
        h.workspace.perform(.saveAll)
        #expect(try h.dir.read("a.txt") + h.dir.read("b.txt") == "main\nmain\n")
        try await end(h)
        #expect(try h.dir.read("a.txt") + h.dir.read("b.txt") == "xmain\nxmain\n")
    }

    /// git wrote the file in the meantime: the save that waited asks, as any save over an outside change does
    @Test func aSaveThatWaitedAsksBeforeItWritesOverTheOtherBranchsFile() async throws {
        let h = try Harness(folder: false)
        let tab = try await switching(h)
        h.type("x", in: tab)
        h.workspace.perform(.save)
        try Data("the other branch\n".utf8).write(to: h.dir.path("a.txt"))
        try await end(h)
        #expect(h.prompts.askedToOverwrite == ["a.txt"])
        #expect(try h.dir.read("a.txt") == "the other branch\n")
        #expect(tab.document?.storage.string == "xmain\n")
        #expect(tab.isDirty)
    }

    /// The other branch does not have the file. Saving would make it again there; the edits stay in the tab.
    @Test func aSaveThatWaitedDoesNotMakeAFileTheOtherBranchDoesNotHave() async throws {
        let h = try Harness(folder: false)
        let tab = try await switching(h)
        h.type("x", in: tab)
        h.workspace.perform(.save)
        try FileManager.default.removeItem(at: h.dir.path("a.txt"))
        try await end(h)
        #expect(!FileManager.default.fileExists(atPath: h.dir.path("a.txt").path))
        #expect(tab.isDirty && tab.document?.deletedOnDisk == true)
        // Saving it once more is the user's word, and makes it
        #expect(h.workspace.save(tab))
        #expect(try h.dir.read("a.txt") == "xmain\n")
    }

    /// A switch has no time limit (a hook that waits). The user is not kept from saving by it.
    @Test func afterALongWaitTheUserCanSaveWithoutTheSwitchHavingEnded() async throws {
        let h = try Harness(folder: false)
        let tab = try await switching(h)
        h.type("x", in: tab)
        h.workspace.perform(.save)
        await drain()
        #expect(h.prompts.askedToSaveDuringSwitch.isEmpty)
        h.git.patience.release(0)
        try await drain { h.prompts.askedToSaveDuringSwitch == ["other"] }
        // "When it is done": nothing is written, and it is asked again only when a save is asked for again
        await drain()
        #expect(try h.dir.read("a.txt") == "main\n")
        #expect(h.prompts.askedToSaveDuringSwitch.count == 1)
        h.prompts.saveDuringSwitch = true
        h.workspace.perform(.save)
        #expect(h.prompts.askedToSaveDuringSwitch.count == 2)
        #expect(try h.dir.read("a.txt") == "xmain\n")
        #expect(!tab.isDirty)
        // "Now" is good until this switch has ended
        h.type("y", in: tab)
        h.workspace.perform(.save)
        #expect(h.prompts.askedToSaveDuringSwitch.count == 2)
        #expect(try h.dir.read("a.txt") == "yxmain\n")
        try await end(h)
    }

    /// The save that waited was made by "now". What is typed after it is not saved without being asked for.
    @Test func aSaveThatWasMadeIsNotMadeAgainWhenTheSwitchEnds() async throws {
        let h = try Harness(folder: false)
        let tab = try await switching(h)
        h.type("x", in: tab)
        h.prompts.saveAnswers = [.save, .cancel]
        #expect(!h.workspace.close(tab)) // waits
        h.prompts.saveDuringSwitch = true
        h.git.patience.release(0)
        try await drain { !tab.isDirty }
        h.type("y", in: tab)
        h.workspace.perform(.save) // at once by now
        h.type("z", in: tab)
        try await end(h)
        #expect(try h.dir.read("a.txt") == "yxmain\n")
        #expect(tab.isDirty)
    }

    @Test func whatIsTypedAfterATabWasKeptOpenIsNotSavedUnasked() async throws {
        let h = try Harness(folder: false)
        let a = try await switching(h)
        let b = try h.open("b.txt", "main\n")
        h.type("x", in: a)
        h.type("x", in: b)
        h.prompts.saveAnswers = [.save, .save]
        h.prompts.saveDuringSwitch = true
        // b cannot be written, so both tabs stay; a was written
        try FileManager.default.removeItem(at: h.dir.path("b.txt"))
        try h.dir.file("b.txt/inside.txt")
        #expect(!h.workspace.closeAll())
        #expect(try h.dir.read("a.txt") == "xmain\n")
        h.type("y", in: a)
        try await end(h)
        #expect(try h.dir.read("a.txt") == "xmain\n")
        #expect(a.isDirty)
    }

    @Test func aLongSwitchIsNotAskedAboutWithoutASaveThatWaits() async throws {
        let h = try Harness(folder: false)
        _ = try await switching(h)
        h.git.patience.release(0)
        await drain()
        #expect(h.prompts.askedToSaveDuringSwitch.isEmpty)
        try await end(h)
    }

    /// Closing cannot wait for git, so it asks at once. Without "now" the tab stays, and its save is made later.
    @Test func closingATabAsksAtOnce() async throws {
        let h = try Harness(folder: false)
        let tab = try await switching(h)
        h.type("x", in: tab)
        h.prompts.saveAnswers = [.save, .save]
        #expect(!h.workspace.close(tab))
        #expect(h.prompts.askedToSaveDuringSwitch == ["other"])
        #expect(try h.dir.read("a.txt") == "main\n")
        h.prompts.saveDuringSwitch = true
        #expect(h.workspace.close(tab))
        #expect(try h.dir.read("a.txt") == "xmain\n")
        #expect(h.names.isEmpty)
        try await end(h)
        #expect(h.prompts.problems.isEmpty)
    }

    @Test func aTabThatWasNotClosedIsSavedWhenTheSwitchHasEnded() async throws {
        let h = try Harness(folder: false)
        let tab = try await switching(h)
        h.type("x", in: tab)
        h.prompts.saveAnswers = [.save]
        #expect(!h.projects.prepareToQuit())
        try await end(h)
        #expect(try h.dir.read("a.txt") == "xmain\n")
        #expect(h.names == ["a.txt"])
    }

    /// git writes in the repository only
    @Test func aFileOutsideTheRepositoryIsSavedAtOnce() async throws {
        let h = try Harness(folder: false)
        _ = try await switching(h)
        let elsewhere = try TempDir()
        let tab = h.workspace.open(try elsewhere.file("notes.txt", "one\n"))
        h.type("x", in: tab)
        #expect(h.workspace.save(tab))
        #expect(try elsewhere.read("notes.txt") == "xone\n")
        try await end(h)
    }

    /// The folder was switched while git ran; a file of the old repository may be open there all the same
    @Test func aSaveThatWaitsIsMadeAlsoAfterTheFolderWasSwitched() async throws {
        let h = try Harness(folder: false)
        _ = try await switching(h)
        try h.dir.file("web/b.txt", "main\n")
        h.workspace.openFolder(h.dir.path("web"))
        let tab = h.workspace.open(h.dir.path("web/b.txt"))
        h.type("x", in: tab)
        #expect(!h.workspace.save(tab))
        #expect(try h.dir.read("web/b.txt") == "main\n")
        try await end(h)
        #expect(try h.dir.read("web/b.txt") == "xmain\n")
    }

    // MARK: Which files wait

    /// A combining mark right after the slash makes one character with it: compared by characters, the file
    /// is not below its own folder
    @Test func aNameThatStartsWithACombiningMarkIsInTheRepositoryToo() async throws {
        let h = try Harness(folder: false)
        _ = try await switching(h)
        for name in ["\u{301}file.txt", "\u{301}folder/file.txt"] {
            let tab = try h.open(name, "main\n")
            h.type("x", in: tab)
            #expect(!h.workspace.save(tab))
            #expect(try h.dir.read(name) == "main\n")
        }
        try await end(h)
        #expect(try h.dir.read("\u{301}file.txt") == "xmain\n")
        #expect(try h.dir.read("\u{301}folder/file.txt") == "xmain\n")
    }

    /// A save writes where the path leads now, and that is what has to lie outside the repository
    @Test func aFileWhosePathLeadsIntoTheRepositoryByNowWaits() async throws {
        let h = try Harness(folder: false)
        _ = try await switching(h)
        try h.dir.file("b.txt", "main\n")
        try h.dir.file("web/c.txt", "main\n")
        let elsewhere = try TempDir()
        let file = h.workspace.open(try elsewhere.file("b.txt", "main\n"))
        let inFolder = h.workspace.open(try elsewhere.file("web/c.txt", "main\n"))
        try elsewhere.link("b.txt", to: h.dir.path("b.txt").path)
        try elsewhere.link("web", to: h.dir.path("web").path)
        for tab in [file, inFolder] {
            h.type("x", in: tab)
            #expect(!h.workspace.save(tab))
        }
        #expect(try h.dir.read("b.txt") + h.dir.read("web/c.txt") == "main\nmain\n")
        // git writes both; the saves that waited ask, as any save over an outside change does
        try h.dir.file("b.txt", "the other branch\n")
        try h.dir.file("web/c.txt", "the other branch\n")
        try await end(h)
        #expect(h.prompts.askedToOverwrite == ["b.txt", "c.txt"])
        #expect(file.isDirty && inFolder.isDirty)
        #expect(file.document?.storage.string == "xmain\n")
    }

    /// Where a link to nothing leads cannot be told: git may be about to make that very file
    @Test func aFileWhosePlaceCannotBeToldWaits() async throws {
        let h = try Harness(folder: false)
        _ = try await switching(h)
        let elsewhere = try TempDir()
        let tab = h.workspace.open(try elsewhere.file("b.txt", "main\n"))
        try elsewhere.link("b.txt", to: h.dir.path("not there yet").path)
        h.type("x", in: tab)
        #expect(!h.workspace.save(tab))
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: elsewhere.path("b.txt").path)
            == h.dir.path("not there yet").path)
        try await end(h)
    }

    /// The path can come to lead into the repository while the "overwrite?" question is up, too
    @Test func aPathThatChangesWhileAQuestionIsUpIsLookedAtAgain() async throws {
        let h = try Harness(folder: false)
        _ = try await switching(h)
        try h.dir.file("b.txt", "outside\n")
        let elsewhere = try TempDir()
        let tab = h.workspace.open(try elsewhere.file("b.txt", "main\n"))
        h.type("x", in: tab)
        try elsewhere.file("b.txt", "outside\n")
        h.prompts.overwrite = true
        h.prompts.whileConfirming = { _ = try? elsewhere.link("b.txt", to: h.dir.path("b.txt").path) }
        #expect(!h.workspace.save(tab))
        #expect(try h.dir.read("b.txt") == "outside\n")
        #expect(tab.isDirty)
        try await end(h)
    }

    /// Without the top of the repository every save waits, one outside the open folder too
    @Test func everySaveWaitsWhileTheTopOfTheRepositoryIsNotKnown() async throws {
        let h = try Harness()
        #expect(h.workspace.git.topLevel == nil)
        let elsewhere = try TempDir()
        let tab = h.workspace.open(try elsewhere.file("b.txt", "one\n"))
        h.git.holdsSwitch = true
        h.workspace.switchBranch(other, drawnFor: h.dir.url)
        try await drain { h.git.switching.arrivals == 1 }
        // Nobody was asked about a larger repository, so nothing but the open folder may be switched
        #expect(h.git.tops == [h.dir.url.path])
        h.type("x", in: tab)
        #expect(!h.workspace.save(tab))
        #expect(try elsewhere.read("b.txt") == "one\n")
        try await end(h)
        #expect(try elsewhere.read("b.txt") == "xone\n")
    }

    /// The folder is in another repository by now, and git was not started: that is said, and nothing is left
    /// of the switch. What was to be saved meanwhile is.
    @Test func aSwitchThatIsCalledOffLeavesNothingWaiting() async throws {
        let h = try Harness(folder: false)
        h.git.isElsewhere = true
        let tab = try await switching(h)
        #expect(h.git.tops == [h.dir.url.path])
        h.type("x", in: tab)
        #expect(!h.workspace.save(tab))
        let reads = h.repository.count
        try await end(h)
        #expect(h.prompts.problems == [.otherRepositoryAtSwitch(branch: "other")])
        #expect(try h.dir.read("a.txt") == "xmain\n")
        // The repository is looked at again, so that the next try asks about the right one
        try await drain { h.repository.count == reads + 1 }
        h.type("y", in: tab)
        #expect(h.workspace.save(tab))
        #expect(try h.dir.read("a.txt") == "yxmain\n")

        // The same when something has come up that the user has to be asked about first
        h.workspace.saveAll()
        h.git.holdsSwitch = false
        h.git.isNotAllowed = true
        h.workspace.switchBranch(Branch(name: "other", isRemote: false), drawnFor: h.dir.url)
        try await drain { h.prompts.problems.last == .gitNotAllowedAtSwitch(branch: "other") }
    }

    /// The save waits for git, so the disk does not hold yet what another app was to be shown
    @Test func aFileWhoseSaveWaitsIsNotOpenedInAnotherApp() async throws {
        let h = try Harness(folder: false)
        let tab = try await switching(h)
        h.type("x", in: tab)
        h.prompts.openAnswers = [.save]
        h.workspace.openInDefaultApp(tab)
        await drain()
        #expect(h.prompts.askedBeforeOpening == ["a.txt"])
        #expect(try h.dir.read("a.txt") == "main\n")
        try await end(h)
        #expect(try h.dir.read("a.txt") == "xmain\n")
        #expect(h.apps.opened.isEmpty)
    }

    /// Such a save is for the one file all the while it waits. By the time git has ended, or while the user is
    /// asked whether to save now, the tab's path leads to another one, or the path that was to be opened does:
    /// nothing is written. The next save is one like any other, and goes where the tab's path leads.
    @Test(arguments: ["alias.txt", "item.txt"])
    func aSaveForAnotherAppThatWaitedIsMadeToNoOtherFile(changed: String) async throws {
        for now in [false, true] {
            let h = try Harness(folder: false)
            _ = try await switching(h)
            let alias = try h.open("alias.txt", "one\n")
            h.type("mine ", in: alias)
            try h.dir.file("asked.txt", "one\n")
            try h.dir.file("different.txt", "one\n")
            try h.dir.link("alias.txt", to: "asked.txt")
            try h.dir.link("item.txt", to: "asked.txt")
            h.prompts.openAnswers = [.save]
            h.workspace.openInDefaultApp(h.dir.path("item.txt"), drawnFor: h.dir.url)
            #expect(h.prompts.askedBeforeOpening == ["alias.txt"])
            let change = { [dir = h.dir] in _ = try? dir.link(changed, to: "different.txt") }
            if now {
                h.prompts.saveDuringSwitch = true
                h.prompts.whileConfirmingSave = change
                h.git.patience.release(0)
                try await drain { h.prompts.askedToSaveDuringSwitch.count == 1 }
            } else {
                change()
            }
            try await end(h)
            #expect(try h.dir.read("asked.txt") + h.dir.read("different.txt") == "one\none\n")
            #expect(alias.isDirty)
            #expect(h.apps.opened.isEmpty)
            #expect(h.workspace.save(alias))
            #expect(try h.dir.read("asked.txt") + h.dir.read("different.txt")
                == (changed == "alias.txt" ? "one\nmine one\n" : "mine one\none\n"))
        }
    }

    /// Nothing changed while it waited: it is made. One that is off is no reason to ask whether to save now.
    @Test func aSaveForAnotherAppThatWaitedIsMadeWhileItIsWanted() async throws {
        for changes in [false, true] {
            let h = try Harness(folder: false)
            _ = try await switching(h)
            let alias = try h.open("alias.txt", "one\n")
            h.type("mine ", in: alias)
            try h.dir.file("asked.txt", "one\n")
            try h.dir.link("alias.txt", to: "asked.txt")
            try h.dir.link("item.txt", to: "asked.txt")
            h.prompts.openAnswers = [.save]
            h.workspace.openInDefaultApp(h.dir.path("item.txt"), drawnFor: h.dir.url)
            if changes { try h.dir.link("item.txt", to: "a.txt") }
            h.git.patience.release(0)
            await drain()
            #expect(h.prompts.askedToSaveDuringSwitch.count == (changes ? 0 : 1))
            try await end(h)
            #expect(try h.dir.read("asked.txt") == (changes ? "one\n" : "mine one\n"))
            #expect(alias.isDirty == changes)
            #expect(h.apps.opened.isEmpty)
        }
    }

    /// The user had asked for the save by itself before. That one is not lost with what the later one was for.
    @Test func aSaveThatWaitedAlreadyIsMadeWhateverBecomesOfTheOtherApp() async throws {
        let h = try Harness(folder: false)
        let tab = try await switching(h)
        try h.dir.file("different.txt", "one\n")
        try h.dir.link("item.txt", to: "a.txt")
        h.type("x", in: tab)
        #expect(!h.workspace.save(tab))
        h.prompts.openAnswers = [.save]
        h.workspace.openInDefaultApp(h.dir.path("item.txt"), drawnFor: h.dir.url)
        #expect(h.prompts.askedBeforeOpening == ["a.txt"])
        try h.dir.link("item.txt", to: "different.txt")
        try await end(h)
        #expect(try h.dir.read("a.txt") + h.dir.read("different.txt") == "xmain\none\n")
        #expect(!tab.isDirty)
        #expect(h.apps.opened.isEmpty)
    }

    // MARK: Several saves of one file

    /// A file in the folder `current`, with edits, and a link to nothing under its name in the folder `other`
    private func twoFolders(_ h: Harness) throws -> (tab: Tab, link: URL) {
        let tab = try h.open("current/b.txt", "one\n")
        h.type("mine ", in: tab)
        try h.dir.folder("other")
        return (tab, try h.dir.link("other/b.txt", to: "missing"))
    }

    /// `current` leads to `other` from now on
    private func swapFolders(_ dir: TempDir) {
        #expect(rename(dir.path("current").path, dir.path("old").path) == 0)
        #expect(throws: Never.self) { try dir.link("current", to: "other") }
    }

    private func isUntouched(_ link: URL) -> Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) == "missing"
    }

    /// The user is asked whether to save now and says so, or git ends
    private func makeWaitingSaves(_ h: Harness, now: Bool) async throws {
        if now {
            h.prompts.saveDuringSwitch = true
            h.git.patience.release(0)
            await drain()
        }
        try await end(h)
    }

    private func remove(_ tab: Tab, _ h: Harness) throws {
        try FileManager.default.removeItem(at: tab.url)
        h.workspace.appBecameActive()
        #expect(tab.document?.deletedOnDisk == true)
    }

    /// While the save waits another folder takes the place of the file's: the link to nothing in there stays.
    /// A save that was asked for while the file was there makes none, one that was asked for when it was gone
    /// (`again`) makes it where it was, and one for another app goes nowhere else. Together they may not do what
    /// none of them may.
    @Test(arguments: ["save", "open", "again", "save, open", "all, open", "save, again, open"], [false, true])
    func aSaveThatWaitedIsNotMadeInAnotherFolder(asked: String, now: Bool) async throws {
        let h = try Harness(folder: false)
        _ = try await switching(h)
        let (tab, link) = try twoFolders(h)
        if asked.contains("save") { #expect(!h.workspace.save(tab)) }
        if asked.contains("all") { h.workspace.saveAll() }
        try remove(tab, h)
        if asked.contains("again") { #expect(!h.workspace.save(tab)) }
        if asked.contains("open") {
            h.prompts.openAnswers = [.save]
            h.workspace.openInDefaultApp(tab)
        }
        swapFolders(h.dir)
        try await makeWaitingSaves(h, now: now)
        #expect(isUntouched(link))
        #expect(try h.dir.entries("old").isEmpty)
        #expect(tab.isDirty)
        #expect(h.prompts.askedToOverwrite.isEmpty)
        #expect(h.apps.opened.isEmpty)
    }

    /// The folder went with the file, and the save that was to make it waited. When there is no place for it by
    /// the end either, that is said; when there is one again, the file is made.
    @Test(arguments: [false, true])
    func aSaveOfAFileWhoseFolderIsGoneSaysSoOrMakesIt(comesBack: Bool) async throws {
        let h = try Harness(folder: false)
        _ = try await switching(h)
        let (tab, _) = try twoFolders(h)
        try FileManager.default.removeItem(at: h.dir.path("current"))
        h.workspace.appBecameActive()
        #expect(!h.workspace.save(tab))
        if comesBack { try h.dir.folder("current") }
        try await end(h)
        #expect(h.prompts.problems.count == (comesBack ? 0 : 1))
        #expect(tab.isDirty != comesBack)
        if comesBack { #expect(try h.dir.read("current/b.txt") == "mine one\n") }
    }

    /// The folder leads nowhere when the save is asked for, so where the file is to be made cannot be told. By the end
    /// it leads to another folder: nothing is made there. When it still leads nowhere, that is said, once.
    @Test(arguments: [false, true], [false, true])
    func aSaveIsNotMadeWhereNobodyCouldTellItWouldBe(leadsSomewhere: Bool, now: Bool) async throws {
        let h = try Harness(folder: false)
        _ = try await switching(h)
        let (tab, link) = try twoFolders(h)
        #expect(rename(h.dir.path("current").path, h.dir.path("old").path) == 0)
        try h.dir.link("current", to: "nowhere")
        h.workspace.appBecameActive()
        #expect(tab.document?.deletedOnDisk == true)
        #expect(!h.workspace.save(tab))
        if leadsSomewhere { try h.dir.link("current", to: "other") }
        try await makeWaitingSaves(h, now: now)
        #expect(isUntouched(link))
        #expect(h.prompts.problems.count == (leadsSomewhere ? 0 : 1))
        #expect(h.prompts.askedToOverwrite.isEmpty)
        #expect(tab.isDirty && tab.document?.deletedOnDisk == true)
    }

    /// To make the file again was asked for by one of the two saves, be it the first or the last
    @Test(arguments: ["first", "last"], [false, true])
    func aFileThatIsGoneIsMadeWhenOneOfTheSavesWasToMakeIt(which: String, now: Bool) async throws {
        let h = try Harness(folder: false)
        _ = try await switching(h)
        let (tab, _) = try twoFolders(h)
        if which == "first" { try remove(tab, h) }
        #expect(!h.workspace.save(tab))
        if which == "first" {
            try h.dir.file("current/b.txt", "one\n")
            h.workspace.appBecameActive()
            #expect(tab.document?.deletedOnDisk == false)
        } else {
            try remove(tab, h)
        }
        h.prompts.openAnswers = [.save]
        h.workspace.openInDefaultApp(tab)
        if which == "first" { try remove(tab, h) }
        try await makeWaitingSaves(h, now: now)
        #expect(try h.dir.read("current/b.txt") == "mine one\n")
        #expect(!tab.isDirty)
        #expect(h.prompts.askedToOverwrite.isEmpty)
        #expect(h.apps.opened.isEmpty)
    }

    /// The file was to be opened by way of two links. Each save is good for itself: when one of the links leads
    /// elsewhere by the end, the other one still stands. However many stand, the file is saved once, and the user
    /// is asked once.
    @Test(arguments: [[], ["one"], ["two"], ["one", "two"]], [false, true])
    func oneOfTheSavesThatStillStandsIsEnough(changed: [String], conflicts: Bool) async throws {
        let h = try Harness(folder: false)
        let tab = try await switching(h)
        h.type("mine ", in: tab)
        try h.dir.file("different.txt", "main\n")
        for name in ["one", "two"] {
            try h.dir.link(name, to: "a.txt")
            h.prompts.openAnswers = [.save]
            h.workspace.openInDefaultApp(h.dir.path(name), drawnFor: h.dir.url)
        }
        #expect(h.prompts.askedBeforeOpening == ["a.txt", "a.txt"])
        for name in changed { try h.dir.link(name, to: "different.txt") }
        if conflicts { try h.dir.file("a.txt", "the other branch\n") }
        h.prompts.overwrite = true
        try await end(h)
        let isMade = changed.count < 2
        #expect(try h.dir.read("a.txt") == (isMade ? "mine main\n" : conflicts ? "the other branch\n" : "main\n"))
        #expect(try h.dir.read("different.txt") == "main\n")
        #expect(tab.isDirty != isMade)
        #expect(h.prompts.askedToOverwrite.count == (isMade && conflicts ? 1 : 0))
        #expect(h.apps.opened.isEmpty)
    }

    /// The same when it comes to lead elsewhere while the save is being made and the user is asked: the "yes"
    /// is good for the save that still stands
    @Test(arguments: ["one", "two"], [false, true])
    func aSaveThatIsOffWhileTheUserIsAskedLeavesTheOther(changed: String, bySave: Bool) async throws {
        let h = try Harness(folder: false)
        let tab = try await switching(h)
        h.type("mine ", in: tab)
        try h.dir.file("different.txt", "main\n")
        if bySave { #expect(!h.workspace.save(tab)) }
        for name in bySave ? [changed] : ["one", "two"] {
            try h.dir.link(name, to: "a.txt")
            h.prompts.openAnswers = [.save]
            h.workspace.openInDefaultApp(h.dir.path(name), drawnFor: h.dir.url)
        }
        try h.dir.file("a.txt", "the other branch\n")
        h.prompts.overwrite = true
        h.prompts.whileConfirming = { [dir = h.dir] in _ = try? dir.link(changed, to: "different.txt") }
        try await end(h)
        #expect(h.prompts.askedToOverwrite == ["a.txt"])
        #expect(try h.dir.read("a.txt") + h.dir.read("different.txt") == "mine main\nmain\n")
        #expect(!tab.isDirty)
    }

    /// One save is made for all of them. Whatever comes of it, it is not tried again for the next.
    @Test(arguments: ["refused", "failed", "reloaded"])
    func whatBecameOfTheSaveGoesForAllThatWereAskedFor(outcome: String) async throws {
        let h = try Harness(folder: false)
        let tab = try await switching(h)
        h.type("mine ", in: tab)
        #expect(!h.workspace.save(tab))
        for _ in 0..<2 {
            h.prompts.openAnswers = [.save]
            h.workspace.openInDefaultApp(tab)
        }
        if outcome == "failed" {
            try FileManager.default.removeItem(at: tab.url)
            try h.dir.file("a.txt/inside.txt")
        } else {
            try h.dir.file("a.txt", "the other branch\n")
        }
        h.prompts.overwrite = outcome != "refused"
        if outcome == "reloaded" {
            h.prompts.whileConfirming = {
                h.workspace.reload(tab)
                h.type("later ", in: tab)
            }
        }
        try await end(h)
        #expect(h.prompts.askedToOverwrite == ["a.txt"])
        #expect(h.prompts.problems.count == (outcome == "failed" ? 1 : 0))
        if outcome != "failed" { #expect(try h.dir.read("a.txt") == "the other branch\n") }
        #expect(tab.isDirty)
    }

    /// The file goes away while the user is asked whether to overwrite it. To make one was not asked for, and
    /// least of all in the folder that took the place of the file's.
    @Test(arguments: [false, true])
    func aFileThatGoesAwayWhileItIsAskedAboutIsNotMadeByASaveThatWaited(swaps: Bool) async throws {
        let h = try Harness(folder: false)
        _ = try await switching(h)
        let (tab, link) = try twoFolders(h)
        #expect(!h.workspace.save(tab))
        try h.dir.file("current/b.txt", "the other branch\n")
        h.prompts.overwrite = true
        h.prompts.whileConfirming = { [self] in
            if swaps { swapFolders(h.dir) } else { try? FileManager.default.removeItem(at: tab.url) }
        }
        try await end(h)
        #expect(h.prompts.askedToOverwrite == ["b.txt"])
        #expect(isUntouched(link))
        #expect(!FileManager.default.fileExists(atPath: tab.url.path))
        #expect(tab.isDirty && tab.document?.deletedOnDisk == true)
    }

    /// Does something as soon as a save has its temporary file in the folder, at the latest after ten seconds. What
    /// comes back waits for that, and says whether the save was still being made.
    private func whileWriting(in folder: URL, _ action: @escaping @Sendable () -> Void) -> () -> Bool {
        final class Result: @unchecked Sendable { var isInTime = false }
        let result = Result(), done = DispatchSemaphore(value: 0), limit = Date(timeIntervalSinceNow: 10)
        Thread.detachNewThread {
            var staged: String?
            while staged == nil, Date() < limit {
                staged = (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.first { $0.hasPrefix(".TamuCode-") }
            }
            action()
            result.isInTime = staged.map { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) } ?? false
            done.signal()
        }
        return {
            done.wait()
            return result.isInTime
        }
    }

    /// The file is there when the save that waited begins, in the folder that took the place of its own or in its own,
    /// and it goes away while the text is written. Nothing is made: a link to nothing that took its place stays.
    @Test(arguments: [false, true])
    func aFileThatGoesAwayWhileTheTextIsWrittenIsNotMadeByASaveThatWaited(swaps: Bool) async throws {
        let text = String(repeating: "0123456789abcde\n", count: 125_000)
        // Which comes first cannot be told beforehand. One that came too late says nothing, and is made again.
        for attempt in 1...20 {
            let h = try Harness(folder: false)
            _ = try await switching(h)
            let tab = try h.open("current/b.txt", text)
            h.type("mine ", in: tab)
            #expect(!h.workspace.save(tab))
            if swaps {
                try h.dir.file("other/b.txt", text)
                swapFolders(h.dir)
            }
            let link = try h.dir.link("link", to: "missing").path, file = h.dir.path(swaps ? "other/b.txt" : "current/b.txt")
            let isInTime = whileWriting(in: file.deletingLastPathComponent()) {
                if swaps { rename(link, file.path) } else { unlink(file.path) }
            }
            try await end(h)
            guard isInTime() else {
                try #require(attempt < 20)
                continue
            }
            #expect(isUntouched(file) == swaps)
            #expect(try h.dir.entries(swaps ? "other" : "current") == (swaps ? ["b.txt"] : []))
            #expect(tab.isDirty && tab.document?.deletedOnDisk == true)
            #expect(h.prompts.askedToOverwrite.isEmpty && h.prompts.problems.isEmpty)
            return
        }
    }

    /// The answer to "save the changes?" is when the save was asked for, not when the last question of the
    /// closing was answered: by then the file may be gone, and git may have ended
    @Test(arguments: [false, true], [false, true])
    func aFileThatWentWhileTheNextWasAskedAboutIsNotMadeAgain(swaps: Bool, gitEnds: Bool) async throws {
        let h = try Harness(folder: false)
        _ = try await switching(h)
        let (tab, link) = try twoFolders(h)
        let last = try h.open("c.txt", "main\n")
        h.type("x", in: last)
        h.prompts.saveAnswers = [.save, .save]
        h.prompts.whileAsking = { [self] asked in
            guard asked === last else { return }
            if swaps { swapFolders(h.dir) } else { try? FileManager.default.removeItem(at: tab.url) }
            if gitEnds { letGitEnd(h) } else { h.workspace.appBecameActive() }
            #expect(tab.document?.deletedOnDisk == true)
        }
        await asEvent { #expect(!h.workspace.closeAll()) }
        #expect(h.prompts.askedToSave == ["b.txt", "c.txt"])
        if !gitEnds {
            try await end(h)
            #expect(try h.dir.read("c.txt") == "xmain\n")
        }
        #expect(isUntouched(link))
        #expect(!FileManager.default.fileExists(atPath: tab.url.path))
        #expect(tab.isDirty && h.names.contains("b.txt"))
    }

    /// A save of the first file waits, and the file is to be closed with a save as well. git ends while the next file
    /// is asked about, and the save that waited is tried then. That was the save for the closing too: when it was
    /// refused or failed, it is not tried again, whatever the disk is like by then, and the files stay open. (A save
    /// that was not tried, because what it was for was off, settles nothing.)
    @Test(arguments: ["saved", "refused", "refused, then as it was", "failed", "off"])
    func whatBecameOfTheSaveThatWaitedGoesForTheClosing(outcome: String) async throws {
        let h = try Harness(folder: false)
        _ = try await switching(h)
        let first = try h.open("folder/first.txt", "main\n"), last = try h.open("last.txt", "main\n")
        h.type("x", in: first)
        h.type("x", in: last)
        if outcome == "off" {
            try h.dir.link("item.txt", to: "folder/first.txt")
            h.prompts.openAnswers = [.save]
            h.workspace.openInDefaultApp(h.dir.path("item.txt"), drawnFor: h.dir.url)
            try h.dir.link("item.txt", to: "a.txt")
        } else {
            #expect(!h.workspace.save(first))
        }
        if outcome.hasPrefix("refused") { try h.dir.file("folder/first.txt", "the other branch\n") }
        h.prompts.saveAnswers = [.save, .save]
        h.prompts.whileAsking = { [self, dir = h.dir] asked in
            guard asked === last else { return }
            if outcome == "failed" { chmod(dir.path("folder").path, 0o555) }
            letGitEnd(h)
            chmod(dir.path("folder").path, 0o755)
            if outcome == "refused, then as it was" { _ = try? dir.file("folder/first.txt", "main\n") }
        }
        let closes = outcome == "saved" || outcome == "off"
        await asEvent { #expect(h.workspace.closeAll() == closes) }
        #expect(h.prompts.askedToSave == ["first.txt", "last.txt"])
        #expect(h.prompts.askedToOverwrite.count == (outcome.hasPrefix("refused") ? 1 : 0))
        #expect(h.prompts.problems.count == (outcome == "failed" ? 1 : 0))
        #expect(try h.dir.read("folder/first.txt") == (closes ? "xmain\n" : outcome == "refused" ? "the other branch\n" : "main\n"))
        #expect(first.isDirty != closes && last.isDirty != closes)
        // Asked for again, it is a new save
        h.prompts.overwrite = true
        if !closes { #expect(h.workspace.save(first)) }
    }

    /// "Cancel" at a later question: a file that was only to be saved for the closing is not saved, though git ended
    @Test func aCancelAfterGitHasEndedSavesNothingForTheClosing() async throws {
        let h = try Harness(folder: false)
        let first = try await switching(h)
        let last = try h.open("last.txt", "main\n")
        h.type("x", in: first)
        h.type("x", in: last)
        h.prompts.saveAnswers = [.save, .cancel]
        h.prompts.whileAsking = { [self] in if $0 === last { letGitEnd(h) } }
        await asEvent { #expect(!h.workspace.closeAll()) }
        #expect(try h.dir.read("a.txt") + h.dir.read("last.txt") == "main\nmain\n")
        #expect(first.isDirty && last.isDirty)
    }

    /// Two files are to be saved. While the user is asked about the first, the second is saved by itself, and the
    /// user declines: it is not asked about again when its turn comes.
    @Test(arguments: [false, true])
    func aFileThatWasDealtWithMeanwhileIsNotAskedAboutAgain(waits: Bool) async throws {
        let h = try Harness(folder: false)
        if waits { _ = try await switching(h) }
        let first = try h.open("first.txt", "main\n"), last = try h.open("last.txt", "main\n")
        h.type("x", in: first)
        h.type("x", in: last)
        try h.dir.file("first.txt", "the other branch\n")
        try h.dir.file("last.txt", "the other branch\n")
        h.prompts.whileConfirming = { #expect(!h.workspace.save(last)) }
        h.workspace.saveAll()
        if waits { try await end(h) }
        #expect(h.prompts.askedToOverwrite == ["first.txt", "last.txt"])
        #expect(first.isDirty && last.isDirty)
    }

    /// The user had asked to save the second file by itself before. When the closing ends at the first one, that
    /// is still to be done.
    @Test func aSaveThatWaitedIsMadeThoughTheClosingEndsAtAnotherFile() async throws {
        let h = try Harness(folder: false)
        let a = try await switching(h)
        let b = try h.open("b.txt", "main\n")
        h.type("x", in: a)
        h.type("x", in: b)
        #expect(!h.workspace.save(b))
        try h.dir.file("a.txt", "the other branch\n")
        h.prompts.saveAnswers = [.save, .save]
        h.prompts.saveDuringSwitch = true
        #expect(!h.workspace.closeAll())
        #expect(h.prompts.askedToOverwrite == ["a.txt"])
        #expect(try h.dir.read("a.txt") + h.dir.read("b.txt") == "the other branch\nxmain\n")
        #expect(a.isDirty && !b.isDirty)
        #expect(h.names == ["a.txt", "b.txt"])
        try await end(h)
    }

    /// A save that waits while the path leads into the repository. By the next one it does not any more, so that
    /// one is made at once, for both. It is off by the answer, and the first is still to be made.
    @Test func aSaveThatWaitsIsNotLostWithOneThatIsMadeAtOnce() async throws {
        let h = try Harness(folder: false)
        _ = try await switching(h)
        try h.dir.file("b.txt", "main\n")
        let elsewhere = try TempDir()
        let tab = h.workspace.open(try elsewhere.file("b.txt", "main\n"))
        h.type("mine ", in: tab)
        try elsewhere.link("b.txt", to: h.dir.path("b.txt").path)
        #expect(!h.workspace.save(tab))
        try elsewhere.file("outside.txt", "outside\n")
        try elsewhere.file("different.txt", "main\n")
        try elsewhere.link("b.txt", to: "outside.txt")
        try elsewhere.link("item.txt", to: "outside.txt")
        h.prompts.openAnswers = [.save]
        h.prompts.overwrite = true
        h.prompts.whileConfirming = { _ = try? elsewhere.link("item.txt", to: "different.txt") }
        h.workspace.openInDefaultApp(elsewhere.path("item.txt"), drawnFor: h.dir.url)
        try await end(h)
        #expect(h.prompts.askedToOverwrite == ["b.txt"])
        #expect(try elsewhere.read("outside.txt") + elsewhere.read("different.txt") == "mine main\nmain\n")
        #expect(try h.dir.read("b.txt") == "main\n")
        #expect(!tab.isDirty)
        #expect(h.apps.opened.isEmpty)
    }

    // MARK: Closing several tabs

    /// What git does not write is saved at once also when it is closed together with files that wait
    @Test func onlyWhatGitMayWriteWaitsWhenAllAreClosed() async throws {
        let h = try Harness(folder: false)
        let a = try await switching(h)
        let elsewhere = try TempDir()
        let b = h.workspace.open(try elsewhere.file("b.txt", "one\n"))
        let gone = h.workspace.open(try elsewhere.file("gone.txt", "one\n"))
        for tab in [a, b, gone] { h.type("x", in: tab) }
        try FileManager.default.removeItem(at: elsewhere.path("gone.txt"))
        h.workspace.appBecameActive()
        #expect(gone.document?.deletedOnDisk == true)
        h.prompts.saveAnswers = [.save, .save, .save]
        #expect(!h.projects.prepareToQuit())
        #expect(h.names.count == 3)
        #expect(try elsewhere.read("b.txt") == "xone\n")
        #expect(try elsewhere.read("gone.txt") == "xone\n")
        #expect(try h.dir.read("a.txt") == "main\n")
        h.type("y", in: b)
        try await end(h)
        #expect(try h.dir.read("a.txt") == "xmain\n")
        #expect(try elsewhere.read("b.txt") == "xone\n")
        #expect(b.isDirty)
    }

    @Test func aFailureOutsideTheRepositoryKeepsTheTabsAndSavesNothingTwice() async throws {
        let h = try Harness(folder: false)
        let a = try await switching(h)
        let elsewhere = try TempDir()
        let b = h.workspace.open(try elsewhere.file("b.txt", "one\n"))
        let c = h.workspace.open(try elsewhere.file("c.txt", "one\n"))
        for tab in [a, b, c] { h.type("x", in: tab) }
        // c cannot be written: a folder has its name
        try FileManager.default.removeItem(at: elsewhere.path("c.txt"))
        try elsewhere.file("c.txt/inside.txt")
        h.prompts.saveAnswers = [.save, .save, .save]
        h.prompts.overwrite = true
        h.prompts.saveDuringSwitch = true
        #expect(!h.workspace.closeAll())
        #expect(h.names.count == 3)
        #expect(!h.prompts.problems.isEmpty)
        let written = try elsewhere.read("b.txt")
        h.type("y", in: b)
        try await end(h)
        #expect(try elsewhere.read("b.txt") == written)
        #expect(b.isDirty && c.isDirty)
        // The one git may have written was to be saved as well, and is, once
        #expect(try h.dir.read("a.txt") == "xmain\n")
        #expect(!a.isDirty)
    }

    /// A "cancel" at a later question leaves nothing waiting for the earlier answers
    @Test func aCancelWhileClosingAllLeavesNothingWaiting() async throws {
        let h = try Harness(folder: false)
        let a = try await switching(h)
        let b = try h.open("b.txt", "main\n")
        h.type("x", in: a)
        h.type("x", in: b)
        h.prompts.saveAnswers = [.save, .cancel]
        #expect(!h.workspace.closeAll())
        #expect(h.prompts.askedToSaveDuringSwitch.isEmpty)
        try await end(h)
        #expect(try h.dir.read("a.txt") + h.dir.read("b.txt") == "main\nmain\n")
        #expect(a.isDirty && b.isDirty)
    }

    // MARK: Saving now

    /// "Now" is the answer for every save that waits, not only for the tab whose closing asked
    @Test func nowMakesTheSavesThatWereWaitingBefore() async throws {
        let h = try Harness(folder: false)
        let a = try await switching(h)
        let b = try h.open("b.txt", "main\n")
        h.type("x", in: a)
        #expect(!h.workspace.save(a))
        h.type("x", in: b)
        h.prompts.saveAnswers = [.save]
        h.prompts.saveDuringSwitch = true
        #expect(h.workspace.close(b))
        #expect(try h.dir.read("a.txt") + h.dir.read("b.txt") == "xmain\nxmain\n")
        #expect(!a.isDirty)
        h.type("y", in: a)
        h.git.patience.release(0)
        await drain()
        #expect(h.prompts.askedToSaveDuringSwitch.count == 1)
        try await end(h)
        #expect(try h.dir.read("a.txt") == "xmain\n")
        #expect(a.isDirty)
    }

    /// "Don't save" is the last word on a file, also when a save of it was waiting and the others are saved now
    @Test func aFileThatIsNotToBeSavedIsNotAmongThoseThatAreSavedNow() async throws {
        for now in [true, false] {
            let h = try Harness(folder: false)
            let a = try await switching(h)
            let b = try h.open("b.txt", "main\n")
            h.type("x", in: a)
            #expect(!h.workspace.save(a))
            h.type("x", in: b)
            h.prompts.saveAnswers = [.discard, .save]
            h.prompts.saveDuringSwitch = now
            #expect(h.workspace.closeAll() == now)
            try await end(h)
            #expect(try h.dir.read("a.txt") == "main\n")
            #expect(try h.dir.read("b.txt") == "xmain\n")
        }
    }

    /// Whatever becomes of a save that is made "now", it does not go back to waiting
    @Test func aSaveThatWasNotMadeNowIsNotMadeUnaskedLater() async throws {
        let h = try Harness(folder: false)
        let a = try await switching(h)
        let b = try h.open("b.txt", "main\n")
        h.type("x", in: a)
        h.type("x", in: b)
        // git has written a already: saving it asks, and the answer is "no", which ends the closing
        try h.dir.file("a.txt", "the other branch\n")
        h.prompts.saveAnswers = [.save, .save]
        h.prompts.saveDuringSwitch = true
        #expect(!h.workspace.closeAll())
        #expect(h.prompts.askedToOverwrite == ["a.txt"])
        #expect(b.isDirty)
        h.type("y", in: b)
        try await end(h)
        #expect(try h.dir.read("b.txt") == "main\n")
        #expect(h.prompts.askedToOverwrite == ["a.txt"])
        #expect(a.isDirty && b.isDirty)
    }

    // MARK: Saves that are not wanted any more

    @Test func aSaveWithNothingToWriteDoesNotWait() async throws {
        let h = try Harness(folder: false)
        let tab = try await switching(h)
        #expect(h.workspace.save(tab))
        h.type("x", in: tab)
        try await end(h)
        #expect(try h.dir.read("a.txt") == "main\n")
        #expect(tab.isDirty)
    }

    /// The edits that were to be saved were given up for what is on disk. Those made after that are others.
    @Test func reloadingGivesUpTheSaveThatWaits() async throws {
        let h = try Harness(folder: false)
        let tab = try await switching(h)
        h.type("x", in: tab)
        #expect(!h.workspace.save(tab))
        try h.dir.file("a.txt", "changed outside\n")
        h.workspace.reload(tab)
        #expect(tab.document?.storage.string == "changed outside\n")
        h.type("y", in: tab)
        try await end(h)
        #expect(try h.dir.read("a.txt") == "changed outside\n")
        #expect(tab.isDirty)
    }

    @Test func aReloadThatFailsKeepsTheSaveThatWaits() async throws {
        let h = try Harness(folder: false)
        let tab = try await switching(h)
        h.type("x", in: tab)
        #expect(!h.workspace.save(tab))
        try h.dir.file("a.txt", Data([0, 1, 2]))
        h.workspace.reload(tab)
        #expect(h.prompts.problems == [.reloadFailed(name: "a.txt")])
        try h.dir.file("a.txt", "main\n")
        try await end(h)
        #expect(try h.dir.read("a.txt") == "xmain\n")
    }

    /// The edits were taken back, so the document followed the disk: nothing is left of what was to be saved
    @Test func aDocumentThatFollowedTheDiskIsNotSavedForWhatItHeldBefore() async throws {
        let h = try Harness(folder: false)
        let tab = try await switching(h)
        h.type("x", in: tab)
        #expect(!h.workspace.save(tab))
        tab.document?.storage.replaceCharacters(in: NSRange(location: 0, length: 1), with: "")
        try await drain { !tab.isDirty }
        try h.dir.file("a.txt", "the other branch\n")
        h.workspace.appBecameActive()
        #expect(tab.document?.storage.string == "the other branch\n")
        h.type("y", in: tab)
        try await end(h)
        #expect(try h.dir.read("a.txt") == "the other branch\n")
        #expect(tab.isDirty)
    }

    @Test func aTabThatWasClosedWithoutSavingIsForgotten() async throws {
        let h = try Harness(folder: false)
        _ = try await switching(h)
        weak var closed: Tab?
        do {
            let tab = try h.open("b.txt", "main\n")
            closed = tab
            h.type("x", in: tab)
            #expect(!h.workspace.save(tab))
            h.prompts.saveAnswers = [.discard]
            #expect(h.workspace.close(tab))
        }
        h.git.patience.release(0)
        await drain()
        #expect(h.prompts.askedToSaveDuringSwitch.isEmpty)
        #expect(closed == nil)
        try await end(h)
        #expect(try h.dir.read("b.txt") == "main\n")
    }

    /// A save waits for a file that was gone and is back: there is nothing to ask about it then. It is gone again
    /// when the question about another file is answered, and the save that waits is all that is left of its text.
    @Test(arguments: [false, true])
    func aSaveThatWaitsIsNotDroppedBehindAQuestionAboutAnotherFile(quitting: Bool) async throws {
        let h = try Harness(folder: false)
        let clean = try await switching(h)
        let edited = try h.open("b.txt", "main\n")
        try FileManager.default.removeItem(at: h.dir.path("a.txt"))
        h.workspace.appBecameActive()
        #expect(!h.workspace.save(clean))
        try h.dir.file("a.txt", "main\n")
        h.type("x", in: edited)
        let leave = { quitting ? h.windows.prepareToQuit() : h.workspace.closeAll() }
        h.prompts.saveAnswers = [.discard]
        h.prompts.whileAsking = { _ in try? FileManager.default.removeItem(at: h.dir.path("a.txt")) }
        #expect(!leave())
        #expect(h.prompts.askedToSave == ["b.txt"])
        #expect(h.names == ["a.txt", "b.txt"])
        try await end(h)
        #expect(try h.dir.read("a.txt") == "main\n")

        // Nothing changes behind the question this time: the edits that are not wanted hold up nothing
        h.prompts.whileAsking = nil
        h.prompts.saveAnswers = [.discard]
        #expect(leave())
        #expect(try h.dir.read("b.txt") == "main\n")
    }

    /// As above, and git ends behind the question as well: the save has come to nothing by the time it is answered.
    /// Whether the tab was looked at before that or comes after, and however often it is closed: its text is nowhere
    /// else, and the user had asked to save it.
    @Test(arguments: [false, true], [false, true])
    func aSaveThatFailedBehindAQuestionAboutAnotherFileKeepsItsTab(leadsElsewhere: Bool, isLookedAtFirst: Bool) async throws {
        let h = try Harness(folder: false)
        let edited = try await switching(h), folder = try h.dir.folder("sub"), elsewhere = try h.dir.folder("elsewhere")
        let clean = h.workspace.open(try h.dir.file("sub/b.txt", "main\n"))
        if isLookedAtFirst { h.workspace.move(clean, toPlaceOf: edited) }
        let names = isLookedAtFirst ? ["b.txt", "a.txt"] : ["a.txt", "b.txt"]
        #expect(h.names == names)
        try FileManager.default.removeItem(at: h.dir.path("sub/b.txt"))
        h.workspace.appBecameActive()
        #expect(!h.workspace.save(clean))
        try h.dir.file("sub/b.txt", "main\n")
        h.type("x", in: edited)
        // Not wanted, and then "cancel" where the other one is asked about as well
        h.prompts.saveAnswers = [.discard, .cancel]
        h.prompts.whileAsking = { tab in
            guard tab === edited else { return }
            try? FileManager.default.removeItem(at: folder)
            if leadsElsewhere { try? FileManager.default.createSymbolicLink(at: folder, withDestinationURL: elsewhere) }
            letGitEnd(h)
        }
        await asEvent { #expect(!h.workspace.closeAll()) }
        #expect(h.prompts.askedToSave == (isLookedAtFirst ? ["a.txt"] : ["a.txt", "b.txt"]))
        #expect(h.names == names && clean.document?.storage.string == "main\n")
        // Why it did not go on is in front of the user
        #expect(h.workspace.activeTab === clean && clean.document?.deletedOnDisk == true)

        // The next time as well
        h.prompts.whileAsking = nil
        h.prompts.askedToSave = []
        h.prompts.saveAnswers = [.cancel]
        #expect(!h.workspace.close(clean))
        #expect(h.prompts.askedToSave == ["b.txt"])
        #expect(!FileManager.default.fileExists(atPath: elsewhere.appendingPathComponent("b.txt").path))

        // Until the user gives it up
        h.prompts.saveAnswers = [.discard]
        #expect(h.workspace.close(clean))
        #expect(h.names == ["a.txt"])
    }

    /// The same without git: the folder is gone, and the text of a file nobody edited is all there is
    @Test func aSaveThatFailedKeepsATextWithoutEdits() throws {
        let h = try Harness(), folder = try h.dir.folder("sub")
        let tab = h.workspace.open(try h.dir.file("sub/a.txt", "main\n"))
        // Gone, and nobody asked for it: nothing to ask
        let other = try h.open("b.txt")
        try FileManager.default.removeItem(at: h.dir.path("b.txt"))
        h.workspace.appBecameActive()
        #expect(h.workspace.close(other))
        #expect(h.prompts.askedToSave.isEmpty)

        try FileManager.default.removeItem(at: folder)
        h.workspace.appBecameActive()
        #expect(!h.workspace.save(tab))
        #expect(h.prompts.problems.count == 1)
        h.prompts.saveAnswers = [.cancel]
        #expect(!h.workspace.close(tab))
        #expect(!h.workspace.isBlank && h.prompts.askedToSave == ["a.txt"])

        // Saved after all, it is a file like any other
        try h.dir.folder("sub")
        h.prompts.saveAnswers = [.save]
        #expect(h.workspace.save(tab))
        #expect(try h.dir.read("sub/a.txt") == "main\n")
        try FileManager.default.removeItem(at: folder)
        h.workspace.appBecameActive()
        #expect(h.workspace.close(tab))
        #expect(h.prompts.askedToSave == ["a.txt"])
    }

    /// A text that the user asked to save and that is not on disk, though it has no edits
    private func owed(_ h: Harness) throws -> Tab {
        let folder = try h.dir.folder("sub")
        let tab = h.workspace.open(try h.dir.file("sub/a.txt", "main\n"))
        try FileManager.default.removeItem(at: folder)
        h.workspace.appBecameActive()
        #expect(!tab.isDirty)
        #expect(!h.workspace.save(tab))
        #expect(h.prompts.problems.count == 1 && tab.isDirty)
        return tab
    }

    /// Something else is in the file's place. Whether that was noticed or not, the text is neither taken for what is
    /// on disk nor replaced with it.
    @Test(arguments: ["file", "binary", "folder"], [false, true])
    func aTextThatCouldNotBeSavedIsNotTakenForWhatIsInItsPlace(what: String, isNoticed: Bool) throws {
        let h = try Harness(), tab = try owed(h)
        try h.dir.folder("sub")
        switch what {
        case "file": try h.dir.file("sub/a.txt", "another\n")
        case "binary": try Data([0, 1, 2, 0]).write(to: h.dir.path("sub/a.txt"))
        default: try h.dir.folder("sub/a.txt")
        }
        if isNoticed { h.workspace.appBecameActive() }
        #expect(tab.document?.storage.string == "main\n")
        // Nor by reading the file again as another encoding
        tab.document?.reopen(with: .shiftJIS)
        #expect(tab.document?.storage.string == "main\n")
        h.prompts.saveAnswers = [.cancel]
        #expect(!h.workspace.close(tab))
        #expect(h.prompts.askedToSave == ["a.txt"])
        // Writing over it is for the user to say
        #expect(!h.workspace.save(tab))
        #expect(tab.isDirty && tab.document?.storage.string == "main\n")
        if what == "file" {
            #expect(h.prompts.askedToOverwrite == ["a.txt"])
            #expect(try h.dir.read("sub/a.txt") == "another\n")
        }
    }

    /// The same file is back: there is nothing to ask about, and saving only says so
    @Test func aTextThatCouldNotBeSavedIsSavedWhenItsFileIsBack() throws {
        let h = try Harness(), tab = try owed(h)
        try h.dir.file("sub/a.txt", "main\n")
        #expect(h.workspace.save(tab))
        #expect(!tab.isDirty && h.prompts.askedToOverwrite.isEmpty)
        let again = try Harness(), other = try owed(again)
        try again.dir.file("sub/a.txt", "main\n")
        #expect(again.workspace.close(other))
        #expect(again.prompts.askedToSave.isEmpty)
    }

    /// "Discard" is about going away. When the tab stays after all, its text is asked about again, like an edited one.
    @Test func aTextThatCouldNotBeSavedIsAskedAboutAgainWhenItStays() throws {
        let h = try Harness(), tab = try owed(h)
        h.type("x", in: try h.open("b.txt"))
        h.prompts.saveAnswers = [.discard, .cancel]
        #expect(!h.workspace.closeAll())
        #expect(h.prompts.askedToSave == ["a.txt", "b.txt"])
        h.prompts.saveAnswers = [.cancel]
        #expect(!h.workspace.close(tab))
        #expect(h.prompts.askedToSave.count == 3)
        // It is among those that "Save All" saves
        try h.dir.folder("sub")
        h.workspace.saveAll()
        #expect(try h.dir.read("sub/a.txt") == "main\n")
    }

    /// The tab said that the file is gone, and something else has taken its place when the user saves. Nobody has looked
    /// yet: that there is a file does not mean that it holds the text.
    @Test(arguments: ["file", "binary", "folder", "same"], [false, true])
    func aSaveOfAFileThatIsGoneIsNotTakenAsDoneByWhatIsInItsPlace(what: String, waits: Bool) async throws {
        let h = try Harness(folder: !waits)
        let tab = waits ? try await switching(h) : try h.open("a.txt", "main\n"), url = h.dir.path("a.txt")
        try FileManager.default.removeItem(at: url)
        h.workspace.appBecameActive()
        #expect(tab.document?.deletedOnDisk == true && !tab.isDirty)
        switch what {
        case "file": try h.dir.file("a.txt", "another\n")
        case "binary": try Data([0, 1, 2, 0]).write(to: url)
        case "folder": try h.dir.folder("a.txt")
        default: try h.dir.file("a.txt", "main\n")
        }
        let isSaved = h.workspace.save(tab)
        #expect(isSaved == (what == "same"))
        if waits { try await end(h) }
        h.workspace.appBecameActive()
        #expect(tab.document?.storage.string == "main\n" && tab.document?.content == .text)
        #expect(tab.isDirty == !isSaved && tab.document?.deletedOnDisk == false)
        if what == "file" {
            #expect(h.prompts.askedToOverwrite == ["a.txt"])
            #expect(try h.dir.read("a.txt") == "another\n")
        }
        h.prompts.saveAnswers = [.cancel]
        #expect(h.workspace.close(tab) == isSaved)
        #expect(h.prompts.askedToSave == (isSaved ? [] : ["a.txt"]))
    }

    /// What the user changed and asked to save is taken back while the save waits, and the file goes: the text that is
    /// left has no edits, and it is nowhere else. The save does not make the file, which it was not asked for, and
    /// whenever the tab is closed, the user is asked.
    @Test(arguments: ["text", "line endings"], [false, true])
    func aTextWhoseEditsWereTakenBackIsNotLostWithItsFile(edit: String, isGoneFirst: Bool) async throws {
        for hasEnded in [false, true] { try await takesBack(edit, isGoneFirst: isGoneFirst, hasEnded: hasEnded) }
    }

    private func takesBack(_ edit: String, isGoneFirst: Bool, hasEnded: Bool) async throws {
        let h = try Harness(folder: false)
        let tab = try await switching(h), document = try #require(tab.document)
        if edit == "text" { h.type("x", in: tab) } else { document.lineEnding = .crlf }
        #expect(!h.workspace.save(tab))
        let takeBack = {
            if edit == "text" { document.storage.replaceCharacters(in: NSRange(location: 0, length: 1), with: "") } else { document.lineEnding = .lf }
            _ = document.hasNothingToSave() // the editor finds that out with a delay
        }
        if !isGoneFirst {
            takeBack()
            #expect(!tab.isDirty) // the file is there, and holds the text
        }
        try FileManager.default.removeItem(at: h.dir.path("a.txt"))
        h.workspace.appBecameActive()
        if isGoneFirst { takeBack() }
        #expect(tab.isDirty)
        if hasEnded { try await end(h) }
        for time in 1...2 {
            h.prompts.saveAnswers = [.cancel]
            #expect(!h.workspace.close(tab))
            #expect(h.prompts.askedToSave.count == time)
        }
        if !hasEnded { try await end(h) }
        #expect(try h.dir.entries().isEmpty)
        #expect(tab.isDirty && document.storage.string == "main\n")
        // Saying "save" is another matter
        h.prompts.saveAnswers = [.save]
        #expect(h.workspace.close(tab))
        #expect(try h.dir.read("a.txt") == "main\n")
    }

    /// The same, and all of it behind the question about another file
    @Test(arguments: [false, true], [false, true])
    func aTextWhoseEditsWereTakenBackIsNotLostBehindAQuestion(isLookedAtFirst: Bool, isNoticed: Bool) async throws {
        let h = try Harness(folder: false)
        let tab = try await switching(h), document = try #require(tab.document), other = try h.open("b.txt")
        h.type("x", in: tab)
        #expect(!h.workspace.save(tab))
        document.storage.replaceCharacters(in: NSRange(location: 0, length: 1), with: "")
        #expect(document.hasNothingToSave() && !tab.isDirty)
        if !isLookedAtFirst { h.workspace.move(tab, toPlaceOf: other) }
        h.type("x", in: other)
        h.prompts.saveAnswers = [.discard, .cancel]
        h.prompts.whileAsking = { tab in
            guard tab === other else { return }
            try? FileManager.default.removeItem(at: h.dir.path("a.txt"))
            if isNoticed { letGitEnd(h) }
        }
        await asEvent { #expect(!h.workspace.closeAll()) }
        #expect(h.prompts.askedToSave == (isLookedAtFirst ? ["b.txt"] : ["b.txt", "a.txt"]))
        #expect(h.workspace.activeTab === tab && h.names.count == 2)
        h.prompts.whileAsking = nil
        h.prompts.saveAnswers = [.cancel]
        #expect(!h.workspace.close(tab))
        if !isNoticed { try await end(h) }
        #expect(tab.isDirty && document.storage.string == "main\n")
    }

    /// A save that was made is the end of it: a file that goes later is one like any other. So is a text that has
    /// followed the disk.
    @Test func whatWasSavedOrReplacedIsNotAskedAboutAgain() async throws {
        let h = try Harness(folder: false)
        let saved = try await switching(h), followed = try h.open("b.txt", "one\n")
        h.type("x", in: saved)
        h.type("x", in: followed)
        #expect(!h.workspace.save(saved) && !h.workspace.save(followed))
        followed.document?.storage.replaceCharacters(in: NSRange(location: 0, length: 1), with: "")
        #expect(followed.document?.hasNothingToSave() == true)
        try h.dir.file("b.txt", "the other branch\n")
        try await end(h)
        #expect(try h.dir.read("a.txt") == "xmain\n")
        #expect(followed.document?.storage.string == "the other branch\n" && h.prompts.askedToOverwrite.isEmpty)
        for name in ["a.txt", "b.txt"] { try FileManager.default.removeItem(at: h.dir.path(name)) }
        h.workspace.appBecameActive()
        #expect(!saved.isDirty && !followed.isDirty)
        #expect(h.workspace.closeAll())
        #expect(h.prompts.askedToSave.isEmpty)
    }

    /// The file whose save was asked for goes away behind a question, that about another file or whether to save now, and
    /// git ends there or goes on: the tab it is about is shown
    @Test(arguments: [false, true], [false, true])
    func theTabWhoseSaveCameToNothingIsShown(behindTheOther: Bool, hasEnded: Bool) async throws {
        let h = try Harness(folder: false)
        let a = try await switching(h), b = try h.open("b.txt")
        h.type("x", in: a)
        h.type("x", in: b)
        h.prompts.saveAnswers = [.save, .discard]
        h.prompts.saveDuringSwitch = true
        let goes = {
            try? FileManager.default.removeItem(at: h.dir.path("a.txt"))
            if hasEnded { letGitEnd(h) }
        }
        if behindTheOther { h.prompts.whileAsking = { if $0 === b { goes() } } } else { h.prompts.whileConfirmingSave = goes }
        await asEvent { #expect(!h.workspace.closeAll()) }
        #expect(h.prompts.askedToSave == ["a.txt", "b.txt"] && h.names == ["a.txt", "b.txt"])
        #expect(h.workspace.activeTab === a && a.isDirty)
    }

    /// "Save" was the answer when closing, and then nothing was closed or saved: nobody goes on asking for it. The edits
    /// are taken back, and the tab is one like any other, which goes with its file. But not when the file was gone
    /// already: then that answer was about a text that is nowhere else.
    @Test(arguments: ["cancel", "declined"], [false, true])
    func aSaveThatWasNotEvenTriedIsNotOpen(how: String, isGoneBefore: Bool) throws {
        let h = try Harness()
        let first = try h.open("a.txt", "main\n"), second = try h.open("b.txt", "main\n")
        h.type("x", in: first)
        h.type("x", in: second)
        let kept = how == "cancel" ? first : second
        if how == "declined" { try h.dir.file("a.txt", "changed outside\n") }
        if isGoneBefore { try FileManager.default.removeItem(at: kept.url) }
        h.prompts.saveAnswers = how == "cancel" ? [.save, .cancel] : [.save, .save]
        #expect(!h.workspace.closeAll())
        #expect(h.prompts.askedToOverwrite == (how == "declined" ? ["a.txt"] : []))
        kept.document?.storage.replaceCharacters(in: NSRange(location: 0, length: 1), with: "")
        #expect(kept.document?.hasNothingToSave() == !isGoneBefore)
        try? FileManager.default.removeItem(at: kept.url)
        h.workspace.appBecameActive()
        #expect(kept.isDirty == isGoneBefore)
        h.prompts.saveAnswers = [.cancel]
        #expect(h.workspace.close(kept) == !isGoneBefore)
        #expect(h.prompts.askedToSave.count == (isGoneBefore ? 3 : 2))
    }

    /// The edits are taken back, which the editor finds out with a delay: closing does not ask about them
    @Test func editsThatWereTakenBackAreNotAskedAbout() throws {
        let h = try Harness(), tab = try h.open("a.txt", "main\n")
        h.type("x", in: tab)
        try FileManager.default.removeItem(at: tab.url)
        h.workspace.appBecameActive()
        tab.document?.storage.replaceCharacters(in: NSRange(location: 0, length: 1), with: "")
        #expect(h.workspace.close(tab))
        #expect(h.prompts.askedToSave.isEmpty)
    }

    /// While a save waits, something that is no text takes the place of the file. Without edits the tab would follow the
    /// disk, and be empty: what was to be saved stays, and is asked about.
    @Test(arguments: ["binary", "folder"], [false, true])
    func aTextThatWaitsIsNotReplacedWithWhatIsNoText(what: String, isNoticed: Bool) async throws {
        let h = try Harness(folder: false)
        let tab = try await switching(h), document = try #require(tab.document)
        h.type("x", in: tab)
        #expect(!h.workspace.save(tab))
        document.storage.replaceCharacters(in: NSRange(location: 0, length: 1), with: "")
        #expect(document.hasNothingToSave() && !tab.isDirty)
        try FileManager.default.removeItem(at: tab.url)
        if what == "folder" { try h.dir.folder("a.txt") } else { try Data([0, 1, 2, 0]).write(to: tab.url) }
        if isNoticed { h.workspace.appBecameActive() }
        h.prompts.saveAnswers = [.cancel]
        #expect(!h.workspace.close(tab))
        #expect(h.prompts.askedToSave == ["a.txt"])
        try await end(h)
        #expect(tab.isDirty && document.changedOnDisk)
        #expect(document.content == .text && document.storage.string == "main\n")
    }

    /// Reading the file again as another encoding finds out first that it is gone, or no text any more, though that
    /// encoding may be able to read it. That comes to nothing, and is not forgotten when there is another text in its
    /// place by the time the disk is looked at. When there is not, git ends with what is there.
    @Test(arguments: ["gone", "binary", "binary that can be read", "folder"], ["replaced", "stays", "noticed before"])
    func reopeningATextThatWaitsNoticesThatItsFileIsGone(what: String, then: String) async throws {
        let h = try Harness(folder: false)
        let tab = try await switching(h), document = try #require(tab.document)
        h.type("x", in: tab)
        #expect(!h.workspace.save(tab))
        document.storage.replaceCharacters(in: NSRange(location: 0, length: 1), with: "")
        #expect(document.hasNothingToSave() && !tab.isDirty)
        let binary = Data(what == "binary" ? [0x80, 0, 0x81, 0] : [0, 1, 2, 0])
        try FileManager.default.removeItem(at: tab.url)
        if what == "folder" { try h.dir.folder("a.txt") } else if what != "gone" { try binary.write(to: tab.url) }
        if then == "noticed before" { h.workspace.appBecameActive() }
        document.reopen(with: .utf8)
        #expect(tab.isDirty && document.content == .text && document.storage.string == "main\n")
        if then == "replaced" {
            try? FileManager.default.removeItem(at: tab.url)
            try h.dir.file("a.txt", "the other branch\n")
            h.workspace.appBecameActive()
        }
        try await end(h)
        #expect(tab.isDirty && document.content == .text && document.storage.string == "main\n")
        if then == "replaced" {
            #expect(h.prompts.askedToOverwrite == ["a.txt"])
            #expect(try h.dir.read("a.txt") == "the other branch\n")
        } else if what == "gone" {
            #expect(!FileManager.default.fileExists(atPath: tab.url.path))
        } else if what != "folder" {
            #expect(h.prompts.askedToOverwrite == ["a.txt"])
            #expect(try Data(contentsOf: tab.url) == binary)
        }
        h.prompts.saveAnswers = [.cancel]
        #expect(!h.workspace.close(tab) && h.prompts.askedToSave == ["a.txt"])
    }

    /// The disk holds the text for now, as the edits were taken back, and git can still change that. The text is kept
    /// until git has ended, though the save is over when it is asked for once more, or was the answer for a closing that
    /// is given up.
    @Test(arguments: ["saved again", "closing given up"], ["gone", "gone, and git says it failed", "binary", "untouched"])
    func aTextThatWasSavedIsKeptWhileGitCanChangeTheFile(how: String, what: String) async throws {
        let h = try Harness(folder: false)
        let tab = try await switching(h), document = try #require(tab.document)
        let takeBack = { document.storage.replaceCharacters(in: NSRange(location: 0, length: 1), with: "") }
        h.type("x", in: tab)
        #expect(!h.workspace.save(tab))
        if how == "saved again" {
            takeBack()
            #expect(h.workspace.save(tab))
        } else {
            let second = try h.open("b.txt")
            h.type("x", in: second)
            h.prompts.saveAnswers = [.save, .save]
            h.prompts.whileAsking = { if $0 === second { takeBack() } }
            #expect(!h.workspace.closeAll())
            h.prompts.whileAsking = nil
        }
        #expect(!tab.isDirty && document.storage.string == "main\n")
        let asked = h.prompts.askedToSave.count, before = DiskStamp(tab.url)
        if what != "untouched" { try FileManager.default.removeItem(at: tab.url) }
        if what == "binary" { try Data([0, 1, 2, 0]).write(to: tab.url) }
        if what == "gone, and git says it failed" { h.git.refusal = "a hook failed" }
        try await end(h)
        #expect(document.content == .text && document.storage.string == "main\n")
        #expect(tab.isDirty == (what != "untouched") && document.isSaveOpen == tab.isDirty)
        if what.hasPrefix("gone") { #expect(DiskStamp(tab.url) == nil) }
        if what == "binary" { #expect(try Data(contentsOf: tab.url) == Data([0, 1, 2, 0])) }
        if what == "untouched" { #expect(DiskStamp(tab.url) == before) }
        h.prompts.saveAnswers = [.cancel]
        #expect(h.workspace.close(tab) == (what == "untouched"))
        #expect(h.prompts.askedToSave.count == asked + (what == "untouched" ? 0 : 1))
    }

    /// Nothing is left to be lost when the edits were taken back: closing does not ask whether to save now
    @Test func closingATextThatWaitsWithoutEditsAsksNothing() async throws {
        let h = try Harness(folder: false)
        let tab = try await switching(h), document = try #require(tab.document)
        h.type("x", in: tab)
        #expect(!h.workspace.save(tab))
        document.storage.replaceCharacters(in: NSRange(location: 0, length: 1), with: "")
        #expect(h.workspace.save(tab) && h.workspace.close(tab))
        #expect(h.prompts.askedToSave.isEmpty && h.prompts.askedToSaveDuringSwitch.isEmpty)
        try await end(h)
        #expect(h.names.isEmpty && h.prompts.problems.isEmpty)
        #expect(try h.dir.read("a.txt") == "main\n")
    }

    /// Two files in `sub` are edited, and the first is to be saved while git runs. By the time that is dealt with there is
    /// nothing to write: its edits were taken back. The second waits, so that whatever wants to close both is given up.
    private func saveWithNothingToWrite(_ h: Harness, _ how: String, savedBefore: Bool = false) async throws -> (Tab, Tab) {
        _ = try await switching(h)
        let first = try h.open("sub/a.txt", "main\n"), second = try h.open("sub/b.txt", "main\n")
        let takeBack = { first.document?.storage.replaceCharacters(in: NSRange(location: 0, length: 1), with: "") }
        let root = h.dir.url, folder = h.dir.path("sub")
        h.type("x", in: first)
        if savedBefore || how == "saved again" { #expect(!h.workspace.save(first)) }
        if how == "saved again" {
            takeBack()
            #expect(h.workspace.save(first))
        } else {
            h.type("x", in: second)
            h.prompts.saveAnswers = [.save, .save]
            h.prompts.whileAsking = { if $0 === second { takeBack() } }
            let isDone = switch how {
            case "tabs": h.workspace.closeAll()
            case "project": h.projects.close(h.workspace)
            case "quit": h.projects.prepareToQuit()
            case "rename": h.workspace.rename(folder, to: "new", drawnFor: root) != nil
            case "move": h.workspace.move(folder, into: try h.dir.folder("into"), drawnFor: root) != nil
            default: h.workspace.trash(folder, drawnFor: root)
            }
            #expect(!isDone && h.prompts.askedToSave == ["a.txt", "b.txt"])
            h.prompts.whileAsking = nil
        }
        #expect(h.names == ["a.txt", "a.txt", "b.txt"] && !first.isDirty)
        return (first, second)
    }

    /// What is typed later is another text, and nobody asked to save that: here it is no text at all
    @Test(arguments: ["saved again", "tabs", "project", "quit", "rename", "move", "trash"], ["", "saved before", "refused"])
    func whatIsTypedAfterASaveWithNothingToWriteIsNotSavedUnasked(how: String, and also: String) async throws {
        let h = try Harness(folder: false)
        let (tab, second) = try await saveWithNothingToWrite(h, how, savedBefore: also == "saved before")
        if also == "refused" { h.git.refusal = "no" }
        let storage = try #require(tab.document?.storage)
        storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: "")
        try await end(h)
        #expect(try h.dir.read("sub/a.txt") == "main\n")
        #expect(tab.isDirty && storage.string.isEmpty && h.prompts.askedToOverwrite.isEmpty)
        // The other one had something to write
        #expect(try h.dir.read("sub/b.txt") == (how == "saved again" ? "main\n" : "xmain\n") && !second.isDirty)
        #expect(h.workspace.save(tab))
        #expect(try h.dir.read("sub/a.txt").isEmpty)
    }

    /// The same without a second save, or with a closing or "save all" that is not about this tab, as it has no edits by
    /// then: nothing tells that its save waits.
    @Test(arguments: ["once", "save all", "tabs", "project", "quit", "rename", "move", "trash"], [SaveChoice.save, .cancel])
    func whatIsTypedAfterTheEditsWereTakenBackIsNotSavedUnasked(how: String, answer: SaveChoice) async throws {
        let h = try Harness(folder: false)
        _ = try await switching(h)
        let tab = try h.open("sub/a.txt", "main\n"), second = try h.open("sub/b.txt", "main\n")
        let storage = try #require(tab.document?.storage), root = h.dir.url, folder = h.dir.path("sub")
        h.type("x", in: tab)
        #expect(!h.workspace.save(tab))
        storage.replaceCharacters(in: NSRange(location: 0, length: 1), with: "")
        #expect(!tab.isDirty)
        h.type("x", in: second)
        h.prompts.saveAnswers = [answer]
        let isDone = switch how {
        case "once": false
        case "save all": { h.workspace.saveAll(); return false }()
        case "tabs": h.workspace.closeAll()
        case "project": h.projects.close(h.workspace)
        case "quit": h.projects.prepareToQuit()
        case "rename": h.workspace.rename(folder, to: "new", drawnFor: root) != nil
        case "move": h.workspace.move(folder, into: try h.dir.folder("into"), drawnFor: root) != nil
        default: h.workspace.trash(folder, drawnFor: root)
        }
        #expect(!isDone && h.prompts.askedToSave == (["once", "save all"].contains(how) ? [] : ["b.txt"]))
        storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: "")
        h.git.patience.release(0)
        await drain()
        try await end(h)
        #expect(try h.dir.read("sub/a.txt") == "main\n")
        #expect(tab.isDirty && storage.string.isEmpty && h.prompts.askedToOverwrite.isEmpty)
        #expect(tab.document?.isSaveOpen == false)
    }

    /// The text is kept all the same: what was typed is taken back too, after a closing that came to nothing, and the
    /// file goes
    @Test(arguments: [false, true]) func aTextIsKeptAfterSomethingElseWasTyped(isAskedAbout: Bool) async throws {
        let h = try Harness(folder: false)
        let tab = try await switching(h), document = try #require(tab.document), second = try h.open("b.txt")
        let takeBack = { document.storage.replaceCharacters(in: NSRange(location: 0, length: 1), with: "") }
        h.type("x", in: tab)
        #expect(!h.workspace.save(tab))
        takeBack()
        h.type("y", in: tab)
        if isAskedAbout {
            h.type("x", in: second)
            h.prompts.saveAnswers = [.save, .cancel]
            #expect(!h.workspace.closeAll())
        }
        takeBack()
        try FileManager.default.removeItem(at: tab.url)
        try await end(h)
        #expect(tab.isDirty && document.storage.string == "main\n" && DiskStamp(tab.url) == nil)
        h.prompts.saveAnswers = [.cancel]
        #expect(!h.workspace.close(tab))
    }

    /// Also when the file was known to be gone, or to be another one, when the save was asked for: it may be back as it
    /// was by then, which is noticed later. Nothing is written, and the tab stays unsaved.
    @Test(arguments: ["gone", "changed"], ["stays", "comes back", "comes back and is noticed"])
    func whatIsTypedLaterIsNotSavedUnaskedWhateverBecameOfTheFile(what: String, then: String) async throws {
        let h = try Harness(folder: false)
        let tab = try await switching(h), storage = try #require(tab.document?.storage)
        h.type("x", in: tab)
        try FileManager.default.removeItem(at: tab.url)
        if what == "changed" { try h.dir.file("a.txt", "outside\n") }
        h.workspace.appBecameActive()
        if then != "stays" { try h.dir.file("a.txt", "main\n") }
        if then == "comes back and is noticed" { h.workspace.appBecameActive() }
        #expect(!h.workspace.save(tab))
        storage.replaceCharacters(in: NSRange(location: 0, length: 1), with: "")
        storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: "")
        let before = try? h.dir.read("a.txt")
        try await end(h)
        #expect((try? h.dir.read("a.txt")) == before && h.prompts.askedToOverwrite.isEmpty)
        #expect(tab.isDirty && storage.string.isEmpty)
    }

    /// The switch is over for a file of another repository too, whose save had failed before: that has nothing to do with
    /// it. The text is asked about until it is saved, also when the file was back for a while.
    @Test(arguments: [false, true]) func theEndOfASwitchChangesNothingForAFileElsewhere(isRefused: Bool) async throws {
        let h = try Harness(folder: false), other = try TempDir()
        _ = try await switching(h)
        let tab = h.workspace.open(try other.file("sub/b.txt", "main\n")), document = try #require(tab.document)
        h.type("x", in: tab)
        try FileManager.default.removeItem(at: other.path("sub"))
        #expect(!h.workspace.save(tab))
        document.storage.replaceCharacters(in: NSRange(location: 0, length: 1), with: "")
        #expect(!document.hasNothingToSave() && tab.isDirty)
        try other.file("sub/b.txt", "main\n")
        h.workspace.appBecameActive()
        if isRefused { h.git.refusal = "no" }
        try await end(h)
        #expect(tab.isDirty)
        try FileManager.default.removeItem(at: other.path("sub"))
        h.prompts.saveAnswers = [.cancel]
        #expect(!h.workspace.close(tab) && h.prompts.askedToSave == ["b.txt"])
    }

    /// The file went and came back as it was while git ran. A save that waited finds that out. When it was over already
    /// the tab stays unsaved until the next one, and closing it asks nothing.
    @Test(arguments: ["once", "again"]) func aFileThatWentAndCameBackIsSavedByTheNextSave(how: String) async throws {
        let h = try Harness(folder: false)
        let tab = try await switching(h), document = try #require(tab.document)
        h.type("x", in: tab)
        #expect(!h.workspace.save(tab))
        document.storage.replaceCharacters(in: NSRange(location: 0, length: 1), with: "")
        if how == "again" { #expect(h.workspace.save(tab)) }
        try FileManager.default.removeItem(at: tab.url)
        h.workspace.appBecameActive()
        #expect(tab.isDirty && document.deletedOnDisk)
        try h.dir.file("a.txt", "main\n")
        try await end(h)
        #expect(tab.isDirty == (how == "again") && !document.deletedOnDisk)
        if how == "again" { #expect(h.workspace.save(tab)) }
        #expect(!tab.isDirty && !document.isSaveOpen && h.prompts.askedToOverwrite.isEmpty)
        #expect(h.workspace.close(tab) && h.prompts.askedToSave.isEmpty)
    }

    /// The user asks to save what was typed later, too: that is a save like any other
    @Test func whatIsTypedAfterASaveWithNothingToWriteIsSavedWhenThatIsAskedFor() async throws {
        let h = try Harness(folder: false)
        let (tab, _) = try await saveWithNothingToWrite(h, "saved again")
        h.type("y", in: tab)
        #expect(!h.workspace.save(tab))
        #expect(try h.dir.read("sub/a.txt") == "main\n")
        try await end(h)
        #expect(try h.dir.read("sub/a.txt") == "ymain\n")
        #expect(!tab.isDirty && tab.document?.isSaveOpen == false)
    }

    /// Something is typed and taken back again, and a closing in between comes to nothing. The text that was saved first
    /// is kept all the same.
    @Test(arguments: [SaveChoice.save, .discard], [false, true])
    func aClosingThatIsGivenUpDoesNotEndTheKeepingOfAText(answer: SaveChoice, isBinary: Bool) async throws {
        let h = try Harness(folder: false)
        let (tab, second) = try await saveWithNothingToWrite(h, "saved again"), document = try #require(tab.document)
        h.type("y", in: tab)
        h.type("y", in: second)
        h.prompts.saveAnswers = [answer, .cancel]
        #expect(!h.workspace.closeAll())
        document.storage.replaceCharacters(in: NSRange(location: 0, length: 1), with: "")
        #expect(document.hasNothingToSave())
        try FileManager.default.removeItem(at: tab.url)
        if isBinary { try Data([0, 1, 2, 0]).write(to: tab.url) }
        try await end(h)
        #expect(tab.isDirty && document.storage.string == "main\n")
        h.prompts.saveAnswers = [.cancel]
        #expect(!h.workspace.close(tab) && h.prompts.askedToSave == ["a.txt", "b.txt", "a.txt"])
    }

    /// The file was gone and is back as it was: saving finds the text on disk. It counts as saved, unless the file goes
    /// again before git has ended.
    @Test(arguments: [false, true]) func aFileThatIsBackWhileGitRunsCountsAsSaved(goesAgain: Bool) async throws {
        let h = try Harness(folder: false)
        let tab = try await switching(h), document = try #require(tab.document)
        h.type("x", in: tab)
        #expect(!h.workspace.save(tab))
        document.storage.replaceCharacters(in: NSRange(location: 0, length: 1), with: "")
        try FileManager.default.removeItem(at: tab.url)
        h.workspace.appBecameActive()
        #expect(tab.isDirty && document.deletedOnDisk)
        try h.dir.file("a.txt", "main\n")
        #expect(h.workspace.save(tab))
        #expect(!tab.isDirty && !document.deletedOnDisk)
        if goesAgain { try FileManager.default.removeItem(at: tab.url) }
        try await end(h)
        #expect(tab.isDirty == goesAgain && document.isSaveOpen == goesAgain)
        h.prompts.saveAnswers = [.cancel]
        #expect(h.workspace.close(tab) == !goesAgain)
    }

    /// There is nothing to save now. When there is in another tab the question is about that, and the text of this one
    /// is kept, whatever the answer.
    @Test(arguments: [false, true]) func aLongSwitchIsNotAskedAboutForASaveWithNothingToWrite(now: Bool) async throws {
        let h = try Harness(folder: false)
        let (tab, second) = try await saveWithNothingToWrite(h, "saved again")
        h.git.patience.release(0)
        await drain()
        #expect(h.prompts.askedToSaveDuringSwitch.isEmpty)
        h.prompts.saveDuringSwitch = now
        h.type("x", in: second)
        #expect(h.workspace.save(second) == now)
        #expect(h.prompts.askedToSaveDuringSwitch == ["other"])
        try FileManager.default.removeItem(at: tab.url)
        try await end(h)
        #expect(try h.dir.read("sub/b.txt") == "xmain\n")
        h.prompts.saveAnswers = [.cancel]
        #expect(!h.workspace.close(tab) && h.prompts.askedToSave == ["a.txt"])
    }

    /// Finder asks for the very file that is being closed
    @Test func aFileThatIsAskedForBehindItsOwnQuestionStays() throws {
        let h = try Harness(), tab = try h.open("a.txt")
        h.type("x", in: tab)
        h.prompts.saveAnswers = [.discard]
        h.prompts.whileAsking = { h.projects.openExternal([$0.url]) }
        #expect(!h.workspace.close(tab))
        #expect(h.names == ["a.txt"] && tab.isDirty)
        h.prompts.whileAsking = nil
        h.prompts.saveAnswers = [.discard]
        #expect(h.workspace.close(tab))
    }

    /// The other branch has the file, with something else in it
    @Test func aSaveThatWaitedAsksWhenTheOtherBranchHasTheFile() async throws {
        let h = try Harness(folder: false)
        let tab = try await switching(h)
        try FileManager.default.removeItem(at: h.dir.path("a.txt"))
        h.workspace.appBecameActive()
        #expect(!h.workspace.save(tab))
        try h.dir.file("a.txt", "the other branch\n")
        try await end(h)
        #expect(h.prompts.askedToOverwrite == ["a.txt"])
        #expect(try h.dir.read("a.txt") == "the other branch\n")
        #expect(tab.isDirty && tab.document?.storage.string == "main\n")
    }

    // MARK: Files that go away meanwhile

    /// The tab said that the file is gone when the save was asked for: making it again is what was asked for
    @Test func aSaveOfAFileThatWasKnownToBeGoneMakesIt() async throws {
        let h = try Harness(folder: false)
        let edited = try await switching(h)
        let clean = try h.open("b.txt", "main\n")
        try FileManager.default.removeItem(at: h.dir.path("a.txt"))
        try FileManager.default.removeItem(at: h.dir.path("b.txt"))
        h.workspace.appBecameActive()
        h.type("x", in: edited)
        #expect(!h.workspace.save(edited))
        #expect(!h.workspace.save(clean))
        #expect(try h.dir.entries().isEmpty)
        // The tab without edits is not closed over the save that waits, either
        #expect(!h.workspace.close(clean))
        #expect(h.prompts.askedToSave == ["b.txt"])
        try await end(h)
        #expect(try h.dir.read("a.txt") + h.dir.read("b.txt") == "xmain\nmain\n")
    }

    /// The question about one file takes its time, and the next one may be gone when it is answered
    @Test func aFileThatGoesAwayWhileAnotherIsAskedAboutIsNotMadeAgain() async throws {
        let h = try Harness(folder: false)
        let a = try await switching(h)
        let b = try h.open("b.txt", "main\n")
        h.type("x", in: a)
        h.type("x", in: b)
        h.workspace.perform(.saveAll)
        try h.dir.file("a.txt", "the other branch\n")
        h.prompts.whileConfirming = { try? FileManager.default.removeItem(at: h.dir.path("b.txt")) }
        try await end(h)
        #expect(h.prompts.askedToOverwrite == ["a.txt"])
        #expect(try h.dir.entries() == ["a.txt"])
        #expect(b.isDirty && b.document?.deletedOnDisk == true)
    }

    /// git took the file away, and its end has not been heard of yet: the question that comes after ten
    /// seconds is up before
    @Test func aFileGitTookAwayIsNotMadeAgainByNow() async throws {
        let h = try Harness(folder: false)
        let tab = try await switching(h)
        h.type("x", in: tab)
        #expect(!h.workspace.save(tab))
        h.prompts.saveDuringSwitch = true
        h.prompts.whileConfirmingSave = {
            try? FileManager.default.removeItem(at: h.dir.path("a.txt"))
            h.git.switching.release(0)
        }
        h.git.patience.release(0)
        try await drain { !h.workspace.isSwitchingBranch }
        #expect(h.prompts.askedToSaveDuringSwitch.count == 1)
        #expect(try h.dir.entries().isEmpty)
        #expect(tab.isDirty && tab.document?.deletedOnDisk == true)
    }

    // MARK: git ends while a question is up

    /// Runs something as an event is handled: called by the run loop, and not from a task on the main actor.
    /// Only then a dialog's own loop lets such tasks go on.
    ///
    /// Waiting for a process on the main actor, as other tests do with git, runs the loop from within a task. Called
    /// from there, `action` would hold up every task it waits for, so it is put off until that task is through.
    private func asEvent(_ action: @escaping @MainActor () -> Void) async {
        var isDone = false
        while !isDone {
            isDone = await withCheckedContinuation { done in
                RunLoop.main.perform {
                    let isInTask = withUnsafeCurrentTask { $0 != nil }
                    if !isInTask { MainActor.assumeIsolated(action) }
                    done.resume(returning: !isInTask)
                }
            }
        }
    }

    /// What a dialog does while it is up, until git's end has been dealt with (or, should that never come, a while)
    private func letGitEnd(_ h: Harness) {
        h.git.switching.release(0)
        let limit = Date(timeIntervalSinceNow: 10)
        while h.workspace.isSwitchingBranch, Date() < limit {
            RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
        }
        #expect(!h.workspace.isSwitchingBranch)
    }

    @Test func aFileThatIsGoneWhenGitEndsBehindTheQuestionIsNotMadeAgain() async throws {
        let h = try Harness(folder: false)
        let tab = try await switching(h)
        h.type("x", in: tab)
        h.prompts.saveAnswers = [.save]
        h.prompts.saveDuringSwitch = true
        h.prompts.whileConfirmingSave = {
            try? FileManager.default.removeItem(at: h.dir.path("a.txt"))
            letGitEnd(h)
        }
        await asEvent { #expect(!h.workspace.close(tab)) }
        #expect(try h.dir.entries().isEmpty)
        #expect(h.names == ["a.txt"] && tab.isDirty)
    }

    @Test func aRefusedOverwriteIsNotAskedAboutAgainWhenGitEndedBehindTheQuestion() async throws {
        let h = try Harness(folder: false)
        let tab = try await switching(h)
        h.type("x", in: tab)
        h.prompts.saveAnswers = [.save]
        h.prompts.saveDuringSwitch = true
        h.prompts.whileConfirmingSave = {
            _ = try? h.dir.file("a.txt", "the other branch\n")
            letGitEnd(h)
        }
        await asEvent { #expect(!h.workspace.close(tab)) }
        #expect(h.prompts.askedToOverwrite == ["a.txt"])
        #expect(try h.dir.read("a.txt") == "the other branch\n")
        #expect(h.names == ["a.txt"] && tab.isDirty)
    }

    /// The save was made when git ended: the tab can go
    @Test func aTabThatWasSavedBehindTheQuestionIsClosed() async throws {
        let h = try Harness(folder: false)
        let tab = try await switching(h)
        h.type("x", in: tab)
        h.prompts.saveAnswers = [.save]
        h.prompts.saveDuringSwitch = true
        h.prompts.whileConfirmingSave = { letGitEnd(h) }
        await asEvent { #expect(h.workspace.close(tab)) }
        #expect(try h.dir.read("a.txt") == "xmain\n")
        #expect(h.names.isEmpty)
    }

    /// The ten seconds can pass while another question of the same closing is up. What was answered then is
    /// not asked again. With "now" the tabs, which are saved, can go; told to wait, they stay.
    @Test(arguments: [true, false]) func whatWasAnsweredBehindAnotherQuestionIsNotAskedAgain(now: Bool) async throws {
        let h = try Harness(folder: false)
        let a = try await switching(h)
        let elsewhere = try TempDir()
        let b = h.workspace.open(try elsewhere.file("b.txt", "one\n"))
        h.type("x", in: a)
        h.type("x", in: b)
        try elsewhere.file("b.txt", "changed outside\n")
        h.prompts.saveAnswers = [.save, .save]
        h.prompts.overwrite = true
        h.prompts.saveDuringSwitch = now
        h.prompts.whileConfirming = {
            h.git.patience.release(0)
            let limit = Date(timeIntervalSinceNow: 10)
            while h.prompts.askedToSaveDuringSwitch.isEmpty, Date() < limit {
                RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
            }
        }
        await asEvent { #expect(h.workspace.closeAll() == now) }
        #expect(h.prompts.askedToOverwrite == ["b.txt"])
        #expect(h.prompts.askedToSaveDuringSwitch.count == 1)
        #expect(try h.dir.read("a.txt") == (now ? "xmain\n" : "main\n"))
        #expect(try elsewhere.read("b.txt") == "xone\n")
        #expect(h.names == (now ? [] : ["a.txt", "b.txt"]))
        if !now {
            // Closing once more is another matter, and so is a save
            h.prompts.saveAnswers = [.save]
            #expect(!h.workspace.closeAll())
            #expect(h.prompts.askedToSaveDuringSwitch.count == 2)
            #expect(!h.workspace.save(a))
            #expect(h.prompts.askedToSaveDuringSwitch.count == 3)
        }
        try await end(h)
        #expect(try h.dir.read("a.txt") == "xmain\n")
        #expect(a.document?.endedSaves == 1)
    }

    /// The same for "save all"
    @Test func saveAllDoesNotAskAgainEither() async throws {
        let h = try Harness(folder: false)
        let a = try await switching(h)
        let elsewhere = try TempDir()
        let b = h.workspace.open(try elsewhere.file("b.txt", "one\n"))
        h.type("x", in: a)
        h.type("x", in: b)
        try elsewhere.file("b.txt", "changed outside\n")
        h.prompts.overwrite = true
        h.prompts.whileConfirming = {
            h.git.patience.release(0)
            let limit = Date(timeIntervalSinceNow: 10)
            while h.prompts.askedToSaveDuringSwitch.isEmpty, Date() < limit {
                RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
            }
        }
        await asEvent { h.workspace.saveAll() }
        #expect(h.prompts.askedToSaveDuringSwitch.count == 1)
        #expect(a.isDirty && !b.isDirty)
        h.workspace.saveAll()
        #expect(h.prompts.askedToSaveDuringSwitch.count == 2)
        try await end(h)
        #expect(try h.dir.read("a.txt") == "xmain\n")
    }

    /// The editor goes on holding the text that was shown last. Without an editor in sight there is no selection.
    @Test func aSelectionThatIsOutOfSightIsNotSearchedFor() throws {
        let h = try Harness()
        h.editor.selectedText = "alpha"
        h.workspace.perform(.showSearch)
        #expect(h.workspace.search.query.isEmpty)
        let page = try h.open("page.md")
        h.workspace.setMode(.preview, of: page)
        h.workspace.perform(.showSearch)
        #expect(h.workspace.search.query.isEmpty)
        h.workspace.setMode(.split, of: page)
        h.workspace.perform(.showSearch)
        #expect(h.workspace.search.query == "alpha")
    }

    /// "Save and open" had to wait for git. Then it is a save like any other: made when git has ended, be that
    /// behind the question, or at once when the user says so, and nothing is opened.
    @Test func aFileWhoseSaveWaitedIsNotOpenedThoughGitEndedBehindTheQuestion() async throws {
        for now in [false, true] {
            let h = try Harness(folder: false)
            let tab = try await switching(h)
            h.git.patience.release(0)
            await drain()
            h.type("x", in: tab)
            h.prompts.openAnswers = [.save]
            h.prompts.saveDuringSwitch = now
            if !now { h.prompts.whileConfirmingSave = { letGitEnd(h) } }
            await asEvent { h.workspace.openInDefaultApp(tab) }
            await drain()
            #expect(h.prompts.askedToSaveDuringSwitch.count == 1)
            #expect(try h.dir.read("a.txt") == "xmain\n")
            #expect(h.apps.opened.isEmpty)
            if now { try await end(h) }
        }
    }

    /// The ten seconds can pass while the question is up: it is not put a second time on top of the first
    @Test func theQuestionIsNotAskedOnTopOfItself() async throws {
        let h = try Harness(folder: false)
        let tab = try await switching(h)
        h.type("x", in: tab)
        h.prompts.saveAnswers = [.save]
        h.prompts.whileConfirmingSave = {
            h.git.patience.release(0)
            for _ in 0..<20 { RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01)) }
        }
        await asEvent { #expect(!h.workspace.close(tab)) }
        #expect(h.prompts.askedToSaveDuringSwitch.count == 1)
        // A save that is asked for from now on asks at once
        h.workspace.perform(.save)
        #expect(h.prompts.askedToSaveDuringSwitch.count == 2)
        try await end(h)
        #expect(try h.dir.read("a.txt") == "xmain\n")
    }
}

@MainActor
@Suite struct WorkspaceSessionTests {
    @Test func nextLaunchComesBackToTheSameFolderAndTabs() throws {
        let h = try Harness()
        let a = try h.open("a.txt", "aaaa\n")
        try h.open("b.txt")
        try h.open("paper.pdf")
        a.document?.savedSelection = NSRange(location: 3, length: 0)
        h.workspace.activate(a)
        h.workspace.panel = .search
        h.workspace.sidebarVisible = false

        h.relaunch()
        #expect(h.workspace.rootURL == h.dir.url)
        #expect(h.names == ["a.txt", "b.txt", "paper.pdf"])
        #expect(h.workspace.activeTab?.name == "a.txt")
        #expect(h.workspace.tabs[0].document?.savedSelection.location == 3)
        #expect(h.workspace.tabs[2].document == nil)
        #expect(h.workspace.panel == .search)
        #expect(!h.workspace.sidebarVisible)
        #expect(h.workspace.recentPaths.first == "a.txt")
        #expect(h.workspace.fileTree?.url == h.dir.url)
    }

    /// A session can have many tabs. Only the file in front is read at launch; each of the others when its
    /// tab first comes to the front, with the cursor it had. Until then the session goes on naming it, cursor
    /// included, also over a launch in which nobody went there.
    @Test func theFilesOfTheTabsBehindAreReadWhenTheyComeToTheFront() async throws {
        let h = try Harness()
        for name in ["a.txt", "b.txt", "c.csv"] {
            try h.open(name, "one\ntwo\n").document?.savedSelection = NSRange(location: 5, length: 0)
        }
        h.workspace.activate(h.workspace.tabs[0])
        await drain()

        h.index.asked = []
        h.relaunch()
        #expect(h.workspace.tabs.map { $0.document != nil } == [true, false, false])
        #expect(!h.workspace.tabs[1].isDirty)
        await drain()
        #expect(h.index.asked == ["a.txt"])
        h.relaunch()
        #expect(h.names == ["a.txt", "b.txt", "c.csv"])
        #expect(h.workspace.tabs.map(\.cursor) == [5, 5, 5])

        // What is on disk when it is read is what counts, not what was there at launch
        try h.dir.file("b.txt", "changed\nmeanwhile\n")
        h.workspace.perform(.nextTab)
        #expect(h.workspace.activeTab?.document?.storage.string == "changed\nmeanwhile\n")
        #expect(h.workspace.activeTab?.document?.savedSelection.location == 5)
        #expect(h.workspace.activeTab?.document?.changedOnDisk == false)
        #expect(!h.workspace.tabs[1].isDirty)
        // Closing it brings the next one to the front, which is read the same way, its preview with it
        h.workspace.perform(.closeTab)
        #expect(h.workspace.activeTab?.name == "c.csv")
        #expect(h.workspace.activeTab?.document?.storage.string == "one\ntwo\n")
        #expect(h.workspace.activeTab?.canPreview == true)
    }

    /// A file that became a link to another open file since is that file: one tab, with the cursor of the one
    /// that was active. A file outside the folder is still one that was opened on its own.
    @Test func recordedPathsAreResolvedWhenTheTabsComeBack() throws {
        let h = try Harness()
        let other = try TempDir()
        try h.open("real.txt", "one\ntwo\n")
        h.workspace.open(try other.file("alone.txt"))
        let alias = try h.open("alias.txt", "one\ntwo\n")
        alias.document?.savedSelection = NSRange(location: 4, length: 0)
        h.projects.sessionChanged()
        try FileManager.default.removeItem(at: h.dir.path("alias.txt"))
        try h.dir.link("alias.txt", to: h.dir.path("real.txt").path)

        h.relaunch()
        #expect(h.names == ["real.txt", "alone.txt"])
        #expect(h.workspace.activeTab?.url.path == h.dir.path("real.txt").path)
        #expect(h.workspace.activeTab?.document?.savedSelection.location == 4)
        #expect(h.workspace.tabs[0].location.readableFolder == h.dir.url)
        #expect(h.workspace.tabs[1].location.readableFolder == nil)
    }

    /// A tab that comes back is read once: going away and coming back does not lose what was typed
    @Test func aFileThatWasReadIsNotReadAgain() throws {
        let h = try Harness()
        try h.open("a.txt")
        try h.open("b.txt")
        h.relaunch()
        let a = h.workspace.tabs[0]
        h.workspace.activate(a)
        h.type("mine ", in: a)
        h.workspace.perform(.nextTab)
        h.workspace.perform(.nextTab)
        #expect(h.workspace.activeTab === a)
        #expect(a.document?.storage.string == "mine text\n")
        #expect(a.isDirty)
    }

    /// The tab of a file that went away after the launch says that it cannot be read, and shows the file when
    /// it is back
    @Test func aFileThatGoesAwayBeforeItIsReadIsShownWhenItIsBack() throws {
        let h = try Harness()
        try h.open("a.txt", "one\n")
        try h.open("b.txt")
        h.relaunch()
        try FileManager.default.removeItem(at: h.dir.path("a.txt"))
        let a = h.workspace.tabs[0]
        h.workspace.activate(a)
        #expect(a.document?.content == .unreadable)
        #expect(!a.isDirty)
        #expect(!h.workspace.isEnabled(.save))
        try h.dir.file("a.txt", "back\n")
        h.workspace.appBecameActive()
        #expect(a.document?.content == .text)
        #expect(a.document?.storage.string == "back\n")
    }

    @Test func filesThatAreGoneAreNotRestored() throws {
        let h = try Harness()
        try h.open("a.txt")
        try h.open("b.txt")
        try FileManager.default.removeItem(at: h.dir.path("b.txt"))
        h.relaunch()
        #expect(h.names == ["a.txt"])
    }

    @Test func folderOnTheCommandLineIsTheOneInFront() throws {
        let h = try Harness()
        try h.open("a.txt")
        let other = try TempDir()
        let file = try other.file("x.txt")
        h.relaunch(arguments: ["-ApplePersistenceIgnoreState", "YES", other.url.path, file.path])
        #expect(h.workspace.rootURL == other.url)
        #expect(h.names == ["x.txt"])
        #expect(h.workspace.tabs[0].location.readableFolder == other.url)
    }

    /// A file named on its own opens on its own: its folder is not opened for it
    @Test func fileOnTheCommandLineOpensWithoutAFolder() throws {
        let h = try Harness()
        try h.open("a.txt")
        let other = try TempDir()
        let file = try other.file("x.txt")
        h.relaunch(arguments: [file.path])
        #expect(h.workspace.rootURL == nil)
        #expect(h.names == ["x.txt"])
        #expect(h.workspace.tabs[0].location.readableFolder == nil)
        #expect(!h.workspace.isEnabled(.quickOpen))
    }
}

@MainActor
@Suite struct WorkspaceDiskChangeTests {
    private func event(_ url: URL, recursive: Bool = false) -> FileWatcher.Event {
        FileWatcher.Event(path: url.path, recursive: recursive)
    }

    @Test func changedFilesAreReloadedOrFlagged() async throws {
        let h = try Harness()
        let clean = try h.open("clean.txt", "one\n")
        let edited = try h.open("edited.txt", "one\n")
        h.type("mine ", in: edited)
        try Data("two\n".utf8).write(to: h.dir.path("clean.txt"))
        try Data("theirs\n".utf8).write(to: h.dir.path("edited.txt"))
        h.workspace.fileEvents([event(h.dir.path("clean.txt")), event(h.dir.path("edited.txt"))])
        try await drain { clean.document?.storage.string == "two\n" }
        #expect(edited.document?.storage.string == "mine one\n")
        #expect(edited.document?.changedOnDisk == true)
    }

    @Test func gitDirectoryEventsRefreshTheRepositoryOnly() async throws {
        let h = try Harness(folder: false)
        h.repository.gitDirectory = h.dir.path(".git").path
        // There before the folder is opened: a file that appears later is a change of the listing, which does
        // read the repository again (`aNewEntryOrAnIgnoreFileReadsTheRepositoryAgain`)
        try h.dir.file("a.txt", "one\n")
        h.workspace.openFolder(h.dir.url)
        try await drain { h.workspace.git.gitDirectory != nil }
        #expect(h.repository.count == 1)
        let tab = try h.open("a.txt", "one\n")
        try Data("two\n".utf8).write(to: h.dir.path("a.txt"))

        h.workspace.fileEvents([event(h.dir.path(".git/HEAD")), event(h.dir.path(".git/objects/ab/cd"))])
        try await drain { h.repository.count == 2 }
        // Nothing in the work tree was reported: the documents are not read again
        #expect(tab.document?.storage.string == "one\n")

        // Object files alone do not refresh anything
        h.workspace.fileEvents([event(h.dir.path(".git/objects/ef/gh"))])
        await drain()
        #expect(h.repository.count == 2)

        h.workspace.fileEvents([event(h.dir.path("a.txt"))])
        try await drain { tab.document?.storage.string == "two\n" }
        #expect(h.repository.count == 2)
    }

    /// What git ignores is shown in the file tree, which is on screen without the git panel. It can change
    /// when an entry comes or goes or an ignore file is written; saving a file changes nothing, and must not
    /// start git every time.
    @Test func aNewEntryOrAnIgnoreFileReadsTheRepositoryAgain() async throws {
        let h = try Harness(folder: false)
        try h.dir.file("a.txt", "one\n")
        try h.dir.file(".gitignore", "dist/\n")
        h.workspace.openFolder(h.dir.url)
        try await drain { h.repository.count == 1 }

        try h.dir.file("a.txt", "two\n")
        h.workspace.fileEvents([event(h.dir.path("a.txt"))])
        await drain()
        #expect(h.repository.count == 1)

        try h.dir.file("dist/out.js")
        h.workspace.fileEvents([event(h.dir.path("dist"))])
        try await drain { h.repository.count == 2 }

        try h.dir.file(".gitignore", "dist/\n*.log\n")
        h.workspace.fileEvents([event(h.dir.path(".gitignore"))])
        try await drain { h.repository.count == 3 }
    }

    /// A build writes into a folder git ignores, which is open in the tree. What comes and goes in there is
    /// ignored too: git is not started for it, only for what changes outside.
    @Test func whatComesAndGoesInsideAnIgnoredFolderDoesNotReadTheRepositoryAgain() async throws {
        let h = try Harness(folder: false)
        try h.dir.file("a.txt")
        try h.dir.file("dist/deep/out.js")
        try h.dir.folder("src")
        h.repository.ignored = [h.dir.path("dist").path]
        h.workspace.openFolder(h.dir.url)
        try await drain { h.workspace.git.ignored == [h.dir.path("dist").path] }
        #expect(h.repository.count == 1)
        func node(_ name: String, in parent: FileNode?) throws -> FileNode {
            try #require(parent?.children?.first { $0.url.lastPathComponent == name })
        }
        let dist = try node("dist", in: h.workspace.fileTree)
        dist.setExpanded(true)
        let deep = try node("deep", in: dist)
        deep.setExpanded(true)
        try node("src", in: h.workspace.fileTree).setExpanded(true)

        try h.dir.file("dist/more.js")
        try h.dir.file("dist/deep/more.js")
        h.workspace.fileEvents([event(h.dir.path("dist/more.js")), event(h.dir.path("dist/deep/more.js"))])
        await drain()
        // The tree shows the new files all the same
        #expect(dist.children?.map(\.url.lastPathComponent) == ["deep", "more.js"])
        #expect(deep.children?.count == 2)
        #expect(h.repository.count == 1)

        // Outside it, and outside together with inside
        try h.dir.file("src/new.swift")
        h.workspace.fileEvents([event(h.dir.path("src/new.swift"))])
        try await drain { h.repository.count == 2 }
        try h.dir.file("dist/third.js")
        try h.dir.file("src/other.swift")
        h.workspace.fileEvents([event(h.dir.path("dist/third.js")), event(h.dir.path("src/other.swift"))])
        try await drain { h.repository.count == 3 }
        // A folder whose name only begins like the ignored one is not ignored
        try h.dir.file("distant/x.txt")
        h.workspace.fileEvents([event(h.dir.path("distant"))])
        try await drain { h.repository.count == 4 }
    }

    /// git changes the files of the work tree and knows nothing of edits that are only in the editor: with
    /// an unsaved edit nothing is switched
    @Test func aBranchIsNotSwitchedWhileThereAreUnsavedEdits() async throws {
        let h = try Harness()
        try await drain { h.repository.count == 1 }
        let tab = try h.open("a.txt", "one\n")
        h.type("x", in: tab)
        let branch = Branch(name: "origin/feature", isRemote: true)
        h.workspace.switchBranch(branch, drawnFor: h.dir.url)
        await drain()
        #expect(h.git.switched.isEmpty)
        #expect(h.prompts.problems == [.unsavedEditsBeforeSwitch(branch: "feature")])
        #expect(tab.document?.storage.string == "xone\n")

        // Saved: it goes through, and the repository is read again for the new branch
        h.workspace.perform(.saveAll)
        h.workspace.switchBranch(branch, drawnFor: h.dir.url)
        try await drain { h.repository.count == 2 }
        #expect(h.git.switched == ["origin/feature"])
        #expect(h.prompts.problems.count == 1)
        #expect(!h.workspace.isSwitchingBranch)
    }

    @Test func whatGitRefusesIsReportedAndOneSwitchRunsAtATime() async throws {
        let h = try Harness()
        try await drain { h.repository.count == 1 }
        h.git.holdsSwitch = true
        h.git.refusal = "error: Your local changes would be overwritten"
        let main = Branch(name: "main", isRemote: false)
        h.workspace.switchBranch(main, drawnFor: h.dir.url)
        #expect(h.workspace.isSwitchingBranch)
        // A second press while the first runs, and a row drawn for another folder, do nothing
        h.workspace.switchBranch(Branch(name: "other", isRemote: false), drawnFor: h.dir.url)
        try await drain { h.git.switching.arrivals == 1 }
        #expect(h.git.switched == ["main"])
        h.git.switching.release(0)
        try await drain { !h.workspace.isSwitchingBranch }
        #expect(h.prompts.problems == [.branchSwitchFailed(branch: "main", reason: "error: Your local changes would be overwritten")])

        let elsewhere = try TempDir()
        h.workspace.switchBranch(main, drawnFor: elsewhere.url)
        // The branch that is checked out is not switched to
        h.workspace.switchBranch(Branch(name: "now", isRemote: false, isCurrent: true), drawnFor: h.dir.url)
        await drain()
        #expect(h.git.switched == ["main"])
    }

    /// A switch changes files, and nobody waits for a watcher to tell of them: every open document is looked
    /// at when the switch has ended, whether git made it or refused (a hook can fail the switch after the
    /// files were changed). An edit made while git ran then meets a file that is known to be another one.
    @Test func theDocumentsAreLookedAtAgainWhenASwitchHasEnded() async throws {
        let h = try Harness() // without watchers: nothing else tells of the change
        try await drain { h.repository.count == 1 }
        let clean = try h.open("a.txt", "main\n")
        let edited = try h.open("b.txt", "main\n")
        h.git.holdsSwitch = true
        h.git.refusal = "error: the hook declined"
        h.workspace.switchBranch(Branch(name: "other", isRemote: false), drawnFor: h.dir.url)
        try await drain { h.git.switching.arrivals == 1 }
        // What git does to the files, and what the user types meanwhile
        try Data("other\n".utf8).write(to: h.dir.path("a.txt"))
        try Data("other, and longer\n".utf8).write(to: h.dir.path("b.txt"))
        h.type("x", in: edited)
        h.git.switching.release(0)
        try await drain { !h.workspace.isSwitchingBranch }
        #expect(clean.document?.storage.string == "other\n")
        #expect(edited.document?.storage.string == "xmain\n")
        #expect(edited.document?.changedOnDisk == true)
        // Saving it asks before it writes over the other branch's file
        #expect(!h.workspace.save(edited))
        #expect(h.prompts.askedToOverwrite == ["b.txt"])
        #expect(try h.dir.read("b.txt") == "other, and longer\n")
    }

    @Test func aSwitchThatEndsAfterTheFolderWasChangedSaysNothing() async throws {
        let h = try Harness()
        h.git.holdsSwitch = true
        h.git.refusal = "refused"
        h.workspace.switchBranch(Branch(name: "main", isRemote: false), drawnFor: h.dir.url)
        try await drain { h.git.switching.arrivals == 1 }
        let other = try TempDir()
        h.workspace.openFolder(other.url)
        h.git.switching.release(0)
        try await drain { !h.workspace.isSwitchingBranch }
        #expect(h.prompts.problems.isEmpty)
    }

    /// git switches whole repositories. With a folder below the top open, files the user does not see change
    /// too, so that is asked first; with the top open there is nothing to ask.
    @Test func switchingAskedFromAFolderInsideTheRepositoryIsConfirmed() async throws {
        let h = try Harness(folder: false)
        h.repository.gitDirectory = h.dir.path(".git").path
        try h.dir.file("web/a.txt", "one\n")
        let web = FilePath.canonical(h.dir.path("web"))
        h.workspace.openFolder(web)
        try await drain { h.workspace.git.topLevel != nil }
        let branch = Branch(name: "origin/feature", isRemote: true)
        h.workspace.switchBranch(branch, drawnFor: web)
        await drain()
        #expect(h.prompts.askedToSwitch == ["\(h.dir.url.lastPathComponent) -> feature"])
        #expect(h.git.switched.isEmpty)
        #expect(!h.workspace.isSwitchingBranch)

        h.prompts.switchRepository = true
        h.workspace.switchBranch(branch, drawnFor: web)
        try await drain { h.git.switched == ["origin/feature"] && !h.workspace.isSwitchingBranch }
        #expect(h.prompts.askedToSwitch.count == 2)

        // What changed while the question was up counts: an edit, another folder
        let tab = h.workspace.open(h.dir.path("web/a.txt"))
        h.prompts.whileConfirmingSwitch = { h.type("x", in: tab) }
        h.workspace.switchBranch(branch, drawnFor: web)
        await drain()
        #expect(h.git.switched.count == 1)
        #expect(h.prompts.problems == [.unsavedEditsBeforeSwitch(branch: "feature")])
        h.workspace.perform(.saveAll)
        h.prompts.whileConfirmingSwitch = { h.workspace.openFolder(h.dir.url) }
        h.workspace.switchBranch(branch, drawnFor: web)
        await drain()
        #expect(h.git.switched.count == 1)

        // The top of the repository is open now
        let asked = h.prompts.askedToSwitch.count
        h.workspace.switchBranch(branch, drawnFor: h.dir.url)
        try await drain { h.git.switched.count == 2 && !h.workspace.isSwitchingBranch }
        #expect(h.prompts.askedToSwitch.count == asked)
    }

    /// Nothing is known of a repository that the user has to allow first, and everything is read when they have
    @Test func aRepositoryIsReadWhenTheUserHasAllowedGitInIt() async throws {
        let repo = try TestRepo(isAllowed: false)
        try repo.git("config", "core.fsmonitor", "false")
        guard case .asks(let question) = GitPermissions.shared.answer(for: repo.url) else {
            Issue.record("nothing was asked")
            return
        }
        let h = try Harness(folder: false)
        h.repository.question = question
        h.repository.gitDirectory = h.dir.path(".git").path
        h.workspace.openFolder(h.dir.url)
        try await drain { h.workspace.git.question == question }
        #expect(!h.workspace.git.isRepository && h.git.allowed.isEmpty)
        try h.open("a.txt")
        try await drain { h.index.asked == ["a.txt"] }

        h.repository.question = nil
        h.workspace.allowGit(question)
        try await drain { h.git.allowed == [question] }
        try await drain { h.workspace.git.isRepository && h.index.asked == ["a.txt", "a.txt"] }
        #expect(h.workspace.git.question == nil)

        // The rule is known before a folder is opened, and what it changes is looked at again
        #expect(h.git.policies == [.unusual])
        let reads = h.repository.count
        h.workspace.settings.askBeforeGit = .always
        #expect(h.git.policies == [.unusual, .always])
        try await drain { h.repository.count == reads + 1 }

        // What was allowed can be taken back, for all at once
        #expect(h.windows.hasAllowedGit)
        h.repository.question = question
        h.windows.forgetAllowedGit()
        #expect(h.git.allowed.isEmpty && !h.windows.hasAllowedGit)
        try await drain { h.workspace.git.question == question }
    }

    /// With git other files are searched than without (not those that git ignores): what was found under the other rule
    /// goes, whatever panel is on screen by then
    @Test func whatWasFoundBeforeGitWasAllowedIsLookedForAgain() async throws {
        let h = try Harness()
        let search = h.workspace.search
        var runs = 0
        search.sleep = { _ in }
        search.run = { _, _, _, _ in
            runs += 1
            var outcome = ProjectSearch.Outcome()
            outcome.skipped = runs // to know it by
            return outcome
        }
        h.workspace.perform(.showSearch)
        search.query = "needle"
        try await drain { search.skippedLargeFiles == 1 }
        h.workspace.perform(.showSourceControl)
        h.workspace.gitPermissionsChanged()
        #expect(search.skippedLargeFiles == 0 && search.query == "needle")
        try await drain { search.skippedLargeFiles == 2 }

        // The same when git was not there and has been installed since
        h.repository.isMissing = true
        h.workspace.git.refresh()
        try await drain { !h.workspace.git.gitAvailable }
        h.workspace.appBecameActive()
        await drain()
        #expect(runs == 2)
        h.git.isFound = true
        h.workspace.appBecameActive()
        try await drain { search.skippedLargeFiles == 3 }

        // And in a project that is behind
        h.workspace.goBehind()
        h.workspace.gitPermissionsChanged()
        try await drain { search.skippedLargeFiles == 4 }
    }

    /// The app goes out to the remote by itself only when the user turned that on
    @Test func nothingIsFetchedUntilTheUserTurnsItOn() async throws {
        let h = try Harness(folder: false)
        h.git.holdsTurns = true
        h.repository.gitDirectory = h.dir.path(".git").path
        h.workspace.openFolder(h.dir.url)
        try await drain { h.workspace.git.isRepository && h.git.turns.arrivals == 1 }
        #expect(h.git.pauses == [Workspace.fetchInterval])
        h.git.turns.release(0)
        try await drain { h.git.turns.arrivals == 2 }
        #expect(h.git.fetches == 0)

        // Turned on (in the window or in the settings file): the next turn fetches. Nobody has to tell the
        // workspace.
        h.workspace.settings.autoFetch = true
        h.git.turns.release(1)
        try await drain { h.git.turns.arrivals == 3 }
        #expect(h.git.fetches == 1)
        #expect(h.git.pauses.last == Workspace.fetchInterval)

        // A fetch that fails (a remote that wants a password) is not tried again at the same pace
        h.git.fetchSucceeds = false
        h.git.turns.release(2)
        try await drain { h.git.turns.arrivals == 4 }
        #expect(h.git.fetches == 2)
        #expect(h.git.pauses.last == Workspace.fetchIntervalAfterFailure)
        h.git.fetchSucceeds = true
        h.git.turns.release(3)
        try await drain { h.git.turns.arrivals == 5 }
        #expect(h.git.fetches == 3)
        #expect(h.git.pauses.last == Workspace.fetchInterval)

        // Turned off again
        h.workspace.settings.autoFetch = false
        h.git.turns.release(4)
        try await drain { h.git.turns.arrivals == 6 }
        #expect(h.git.fetches == 3)
    }

    @Test func aFolderThatIsNoRepositoryIsNotFetchedAndAnotherFolderEndsTheTurns() async throws {
        let h = try Harness(folder: false)
        h.git.holdsTurns = true
        h.workspace.settings.autoFetch = true
        h.workspace.openFolder(h.dir.url)
        try await drain { h.git.turns.arrivals == 1 }
        h.git.turns.release(0)
        try await drain { h.git.turns.arrivals == 2 }
        #expect(h.git.fetches == 0)

        // Another folder, a repository: its own turns begin, and the first folder's end
        let other = try TempDir()
        h.repository.gitDirectory = other.path(".git").path
        h.workspace.openFolder(other.url)
        try await drain { h.workspace.git.isRepository && h.git.turns.arrivals == 3 }
        h.git.turns.release(1)
        await drain()
        #expect(h.git.fetches == 0)
        #expect(h.git.turns.arrivals == 3)
        h.git.turns.release(2)
        try await drain { h.git.turns.arrivals == 4 }
        #expect(h.git.fetches == 1)
    }

    /// The repository of the previous folder is not shown for the new one, not even until the new one is read
    @Test func switchingTheFolderClearsTheRepositoryAtOnce() async throws {
        let h = try Harness(folder: false)
        h.repository.gitDirectory = h.dir.path(".git").path
        h.workspace.openFolder(h.dir.url)
        try await drain { h.workspace.git.isRepository }
        let other = try TempDir()
        h.repository.gitDirectory = nil
        h.workspace.openFolder(other.url)
        #expect(!h.workspace.git.isRepository)
        #expect(h.workspace.git.gitDirectory == nil)
    }

    private func writeInPlace(_ text: String, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: Data(text.utf8))
    }

    /// With the real watchers: a file in the folder is covered by the folder watcher
    @Test func folderWatcherReloadsADocumentInTheFolder() async throws {
        let h = try Harness(watching: true)
        let tab = try h.open("a.txt", "one\n")
        // The stream starts asynchronously, so keep writing until the change arrives
        var round = 0
        try await settle {
            round += 1
            try? self.writeInPlace("round \(round)\n", to: h.dir.path("a.txt"))
            return tab.document?.storage.string.hasPrefix("round") == true
        }
    }

    /// With the real watchers: a file outside the folder gets a watcher of its own, which follows the file
    /// through the app's own save (a replacement) and goes away with the tab
    @Test func documentOutsideTheFolderIsWatchedOnItsOwn() async throws {
        let h = try Harness(watching: true)
        let other = try TempDir()
        let url = try other.file("standalone.txt", "one\n")
        let tab = h.workspace.open(url)
        await drain() // the look that comes after a new watcher is over: from here on the watcher has to tell
        try writeInPlace("two\n", to: url)
        try await settle { tab.document?.storage.string == "two\n" }

        h.type("mine ", in: tab)
        #expect(h.workspace.save(tab))
        try writeInPlace("three\n", to: url)
        try await settle { tab.document?.storage.string == "three\n" }

        // A link inside the folder that leads out of it is watched the same way
        let linked = h.workspace.open(try h.dir.link("link.txt", to: try other.file("target.txt", "a\n").path))
        await drain()
        try writeInPlace("b\n", to: other.path("target.txt"))
        try await settle { linked.document?.storage.string == "b\n" }
    }

    /// A file that is only shown is looked at on the same occasions as a text: a change in the folder, and the
    /// app coming to the front (from the other app that saved it)
    @Test func aFileThatIsOnlyShownIsLookedAtLikeAText() async throws {
        let h = try Harness()
        let sheet = try h.open("sheet.xlsx", "one"), paper = try h.open("paper.pdf", "one")
        try h.dir.file("sheet.xlsx", "two, and longer")
        h.workspace.fileEvents([event(h.dir.path("sheet.xlsx"))])
        try await drain { sheet.fileRevision == 1 }
        // Something else in the folder
        try h.dir.file("~$sheet.xlsx", "lock")
        h.workspace.fileEvents([event(h.dir.path("~$sheet.xlsx"))])
        await drain()
        #expect(sheet.fileRevision == 1)
        #expect(paper.fileRevision == 0)
        try h.dir.file("paper.pdf", "two, and longer")
        h.workspace.appBecameActive()
        #expect(paper.fileRevision == 1)
        #expect(sheet.fileRevision == 1)
    }

    /// With the real watchers: outside the folder, a file that is only shown has a watcher of its own too
    @Test func aShownFileOutsideTheFolderIsWatchedOnItsOwn() async throws {
        let h = try Harness(watching: true)
        let other = try TempDir()
        let url = try other.file("sheet.xlsx", "one")
        let tab = h.workspace.open(url)
        // Replaced, as Excel saves, and then written in place
        try other.file("new", "two, and longer")
        #expect(rename(other.path("new").path, url.path) == 0)
        try await settle { tab.fileRevision == 1 }
        try writeInPlace("three", to: url)
        try await settle { tab.fileRevision >= 2 }
    }

    /// Files outside the folder were replaced, and before the watchers could say so the user goes to another
    /// tab, which sets the watchers up again. What they had to say is not lost with the old ones.
    @Test func aChangeIsNotLostWhenTheWatchersAreSetUpAgain() async throws {
        let h = try Harness(folder: false, watching: true)
        let other = try TempDir()
        let paper = h.workspace.open(try other.file("paper.pdf", "one"))
        let text = h.workspace.open(try other.file("a.txt", "one\n"))
        await drain()
        for (name, content) in [("paper.pdf", "two, and longer"), ("a.txt", "two\n")] {
            try Data(content.utf8).write(to: other.path(name), options: .atomic)
        }
        h.workspace.activate(paper)
        // The one in front at once; the watcher of the one behind was left alone and still has its say
        #expect(paper.fileRevision == 1)
        try await settle { text.document?.storage.string == "two\n" }
        await drain()
        #expect(paper.fileRevision == 1)
    }

    /// The same, at a moment when the file is away: it is made again right after. There is nothing to set a
    /// watcher on then, so it has to be looked at once more.
    @Test func aFileThatIsGoneWhenTheWatchersAreSetUpAgainIsFollowed() async throws {
        let h = try Harness(folder: false, watching: true)
        let other = try TempDir()
        let url = try other.file("a.txt", "one\n")
        let tab = h.workspace.open(url)
        h.workspace.open(try other.file("b.txt", "b\n"))
        await drain()
        h.sleeps.gate = Gate()
        try FileManager.default.removeItem(at: url)
        h.workspace.activate(tab)
        try await drain { h.sleeps.gate?.arrivals == 1 }
        try other.file("a.txt", "two\n")
        h.sleeps.gate?.release(0)
        h.sleeps.gate = nil
        try await drain { tab.document?.storage.string == "two\n" }
        #expect(tab.document?.deletedOnDisk == false)
        try writeInPlace("three\n", to: url)
        try await settle { tab.document?.storage.string == "three\n" }
    }

    /// Moved away and made again: the watcher had nothing to watch in between
    @Test func aFileThatWasGoneForAWhileIsFollowedAgain() async throws {
        let h = try Harness(folder: false, watching: true)
        let other = try TempDir()
        let url = try other.file("a.txt", "one\n")
        let tab = h.workspace.open(url), away = other.path("away.txt")
        await drain()
        // Back before the event has been dealt with: later changes arrive as well
        h.sleeps.gate = Gate()
        #expect(rename(url.path, away.path) == 0)
        try await settle { h.sleeps.gate?.arrivals == 1 }
        try other.file("a.txt", "two\n")
        h.sleeps.gate?.release(0)
        h.sleeps.gate = nil
        try await settle { tab.document?.storage.string == "two\n" }
        try writeInPlace("three\n", to: url)
        try await settle { tab.document?.storage.string == "three\n" }
        // Back only later: seen when the user comes back to the tab
        #expect(rename(url.path, away.path) == 0)
        try await settle { tab.document?.deletedOnDisk == true }
        try other.file("a.txt", "four\n")
        h.workspace.open(try other.file("b.txt", "b\n"))
        h.workspace.activate(tab)
        try await drain { tab.document?.storage.string == "four\n" }
        #expect(tab.document?.deletedOnDisk == false)
    }

    /// Files outside the folder become links to files in it. The folder's watcher covers them from then on, and
    /// says nothing of the change: the files in the folder did not change, and nobody watches where the links are.
    @Test func aFileIsLookedAtWhenTheFolderTakesOverWatchingIt() async throws {
        let h = try Harness(watching: true)
        let other = try TempDir()
        try h.dir.file("inside.pdf", "two, and longer")
        try h.dir.file("inside.txt", "two\n")
        try h.dir.file("inside2.txt", "three\n")
        let text = h.workspace.open(try other.file("a.txt", "one\n"))
        let paper = h.workspace.open(try other.file("paper.pdf", "one"))
        let third = h.workspace.open(try h.dir.file("third.txt"))
        await drain()
        try other.link("paper.pdf", to: h.dir.path("inside.pdf").path)
        try other.link("a.txt", to: h.dir.path("inside.txt").path)
        // Every tab's watcher is set up again before the old ones could speak
        let gate = Gate<Void>()
        h.sleeps.gate = gate
        h.workspace.close(third)
        #expect(h.workspace.activeTab === paper)
        #expect(paper.fileRevision == 1)
        // The one behind is looked at a moment later. Each of the two has asked for that: the folder may have
        // something to say as well (the files that were just made in it), which would hide that one did not.
        await drain()
        #expect(gate.arrivals >= 2)
        h.sleeps.gate = nil
        for arrival in 0..<gate.arrivals { gate.release(arrival) }
        try await settle { text.document?.storage.string == "two\n" }
        // And from one file in the folder to another: seen when the user comes to the tab
        await drain()
        try other.link("a.txt", to: h.dir.path("inside2.txt").path)
        h.workspace.activate(text)
        try await drain { text.document?.storage.string == "three\n" }
    }

    /// Gone, and back as a link into the folder; then the link leads out of it again
    @Test func aFileThatComesBackAsALinkIsFollowed() async throws {
        let h = try Harness(watching: true)
        let other = try TempDir()
        let url = try other.file("a.txt", "one\n")
        let tab = h.workspace.open(url)
        try h.dir.file("inside.txt", "two\n")
        let third = try h.open("third.txt")
        h.workspace.activate(tab)
        try FileManager.default.removeItem(at: url)
        try await settle { tab.document?.deletedOnDisk == true }
        try other.link("a.txt", to: h.dir.path("inside.txt").path)
        h.workspace.activate(third)
        h.workspace.activate(tab)
        try await drain { tab.document?.storage.string == "two\n" && tab.document?.deletedOnDisk == false }

        h.workspace.activate(third)
        await drain()
        try other.link("a.txt", to: try other.file("outside.txt", "three\n").path)
        h.workspace.activate(tab)
        try await drain { tab.document?.storage.string == "three\n" }
        // It has a watcher of its own again
        try writeInPlace("four\n", to: other.path("outside.txt"))
        try await settle { tab.document?.storage.string == "four\n" }
    }

    /// Gone, and made again, while the diff was in front of the tab. To come back from the diff is to come to
    /// the tab, although it was the active one all the time.
    @Test func aFileIsLookedAtWhenTheDiffInFrontOfItGoes() async throws {
        for closing in [false, true] {
            let h = try Harness(folder: false, watching: true)
            h.repository.gitDirectory = h.dir.path(".git").path
            h.workspace.openFolder(h.dir.url)
            try await drain { h.workspace.git.topLevel != nil }
            h.workspace.diff.load = { _ in GitChanges.Diff(lines: []) }
            let other = try TempDir()
            let url = try other.file("a.txt", "one\n")
            let tab = h.workspace.open(url)
            h.workspace.showDiff(of: ChangedFile(path: "b.txt", status: .modified), from: .workTree, below: h.dir.url)
            #expect(h.workspace.showsDiff)
            try FileManager.default.removeItem(at: url)
            try await settle { tab.document?.deletedOnDisk == true }
            await drain()
            try other.file("a.txt", "two\n")
            if closing { h.workspace.closeDiff() } else { h.workspace.activate(tab) }
            #expect(tab.document?.storage.string == "two\n")
            #expect(tab.document?.deletedOnDisk == false)
            // And it is watched again
            try writeInPlace("three\n", to: url)
            try await settle { tab.document?.storage.string == "three\n" }
        }
    }

    /// A file outside the folder is replaced when its text has been read and its watcher is not set up yet,
    /// which will only know the new file
    @Test func aChangeRightAfterTheFirstReadIsSeen() async throws {
        let h = try Harness(folder: false, watching: true)
        let other = try TempDir()
        let url = try other.file("a.txt", "one\n")
        h.workspace.open(url)
        h.workspace.open(try other.file("b.txt", "b\n"))
        h.relaunch()
        let tab = h.workspace.tabs[0]
        #expect(tab.document == nil)
        // Told when the tab gets its document, which has read the file by then
        withObservationTracking { _ = tab.document } onChange: {
            try? Data("two\n".utf8).write(to: url, options: .atomic)
        }
        h.workspace.activate(tab)
        #expect(tab.document?.storage.string == "one\n")
        try await settle { tab.document?.storage.string == "two\n" }
    }

    /// The same, but what takes its place is a link to a file in the folder. No watcher of its own is set up
    /// then, and the folder's has nothing to say: the file in the folder did not change.
    @Test func aLinkIntoTheFolderRightAfterTheFirstReadIsSeen() async throws {
        let h = try Harness(watching: true)
        let other = try TempDir()
        try h.dir.file("inside.txt", "two\n")
        let url = try other.file("a.txt", "one\n")
        h.workspace.open(url)
        h.workspace.open(try other.file("b.txt", "b\n"))
        h.relaunch()
        let tab = h.workspace.tabs[0]
        #expect(tab.document == nil)
        let inside = h.dir.path("inside.txt")
        withObservationTracking { _ = tab.document } onChange: {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.createSymbolicLink(at: url, withDestinationURL: inside)
        }
        h.workspace.activate(tab)
        #expect(tab.document?.storage.string == "one\n")
        try await settle { tab.document?.storage.string == "two\n" }
    }

    /// Every tab gets its look at the disk, however soon after another one was closed it is opened. (The memory
    /// of a closed tab is used again: where a tab lies in it does not tell one from the other.)
    @Test func theLookOfAClosedTabIsNotTakenForThatOfAnother() async throws {
        let h = try Harness(folder: false, watching: true)
        let other = try TempDir()
        let url = try other.file("a.txt", "one\n")
        let gate = Gate<Void>()
        h.sleeps.gate = gate
        let count = 50
        for _ in 0..<count { h.workspace.close(h.workspace.open(url)) }
        await drain()
        #expect(gate.arrivals == count)
        for arrival in 0..<gate.arrivals { gate.release(arrival) }
    }

    /// With the real watchers: a tab that comes back with the session is followed once its file is read
    @Test func aRestoredDocumentOutsideTheFolderIsWatchedOnceItIsRead() async throws {
        let h = try Harness(watching: true)
        let other = try TempDir()
        let url = try other.file("standalone.txt", "one\n")
        h.workspace.open(url)
        try h.open("a.txt")
        h.relaunch()
        let tab = h.workspace.tabs[0]
        #expect(tab.document == nil)
        h.workspace.activate(tab)
        await drain()
        try writeInPlace("two\n", to: url)
        try await settle { tab.document?.storage.string == "two\n" }
    }

    /// A commit changes the index for every open file. git is asked about the one in front, and about each of
    /// the others when it comes to the front, once.
    @Test func theIndexIsAskedAboutTheTabsBehindWhenTheyComeToTheFront() async throws {
        let h = try Harness(folder: false)
        h.repository.gitDirectory = h.dir.path(".git").path
        h.workspace.openFolder(h.dir.url)
        try await drain { h.workspace.git.gitDirectory != nil }
        let a = try h.open("a.txt"), b = try h.open("b.txt")
        try await drain { h.index.asked.count == 2 }
        h.index.asked = []

        h.workspace.fileEvents([event(h.dir.path(".git/index"))])
        try await drain { !h.index.asked.isEmpty }
        await drain()
        #expect(h.index.asked == ["b.txt"])
        h.workspace.activate(a)
        try await drain { h.index.asked.count == 2 }
        #expect(h.index.asked == ["b.txt", "a.txt"])
        // Nothing changed since: going back and forth asks nothing
        h.workspace.activate(b)
        h.workspace.activate(a)
        await drain()
        #expect(h.index.asked.count == 2)
    }

    /// Another branch changes the files as well as the index. A tab behind follows the disk at once, and git is
    /// asked about it when it comes to the front, whichever of the two changes is seen first.
    @Test func aFileThatChangedBehindIsAskedAboutWhenItComesToTheFront() async throws {
        let h = try Harness(folder: false)
        h.repository.gitDirectory = h.dir.path(".git").path
        h.workspace.openFolder(h.dir.url)
        try await drain { h.workspace.git.gitDirectory != nil }
        let a = try h.open("a.txt"), b = try h.open("b.txt")
        try await drain { h.index.asked.count == 2 }
        h.index.asked = []

        try h.dir.file("a.txt", "other\n")
        try h.dir.file("b.txt", "other\n")
        h.workspace.fileEvents([event(h.dir.path(".git/index")), event(h.dir.path("a.txt")), event(h.dir.path("b.txt"))])
        try await drain { !h.index.asked.isEmpty }
        await drain()
        #expect(a.document?.storage.string == "other\n" && b.document?.storage.string == "other\n")
        #expect(h.index.asked == ["b.txt"])
        h.workspace.activate(a)
        try await drain { h.index.asked.count == 2 }
        #expect(h.index.asked == ["b.txt", "a.txt"])

        // The end of a switch looks at the files without waiting for the watcher
        h.index.asked = []
        try h.dir.file("a.txt", "a third\n")
        try h.dir.file("b.txt", "a third\n")
        h.workspace.switchBranch(Branch(name: "third", isRemote: false), drawnFor: h.dir.url)
        try await drain { !h.workspace.isSwitchingBranch && !h.index.asked.isEmpty }
        await drain()
        #expect(b.document?.storage.string == "a third\n")
        #expect(h.index.asked == ["a.txt"])
        h.workspace.activate(b)
        try await drain { h.index.asked.count == 2 }
        #expect(h.index.asked == ["a.txt", "b.txt"])
    }

    /// Changes no watcher could report are picked up when the app comes to the front
    @Test func comingToTheFrontChecksEveryDocument() throws {
        let h = try Harness()
        let tab = try h.open("a.txt", "one\n")
        try Data("two\n".utf8).write(to: h.dir.path("a.txt"))
        h.workspace.appBecameActive()
        #expect(tab.document?.storage.string == "two\n")
    }
}

@MainActor
@Suite struct WorkspaceDiffTests {
    private let file = ChangedFile(path: "a.txt", status: .modified)

    /// A workspace on a repository, with a diff that reads as one added line
    private func harness() async throws -> Harness {
        let h = try Harness(folder: false)
        h.repository.gitDirectory = h.dir.path(".git").path
        h.workspace.openFolder(h.dir.url)
        try await drain { h.workspace.git.topLevel != nil }
        h.workspace.diff.load = { _ in GitChanges.Diff(lines: [DiffLine(kind: .added, text: "x", newNumber: 1)]) }
        return h
    }

    /// The file behind the diff must not be reached by commands: nothing shows what they would do to it
    @Test func theDiffStandsInFrontOfTheActiveTabAndCommandsDoNotReachBehindIt() async throws {
        let h = try await harness()
        let tab = try h.open("a.txt", "one\n")
        h.type("edit ", in: tab)
        #expect(h.workspace.isEnabled(.toggleComment))

        h.workspace.showDiff(of: file, from: .workTree, below: h.dir.url)
        #expect(h.workspace.showsDiff)
        #expect(h.workspace.shownTab == nil)
        #expect(h.workspace.activeTab === tab)
        #expect(h.workspace.diff.target?.top == h.dir.url)
        try await drain { h.workspace.diff.state != .loading }
        for command in [CommandID.save, .toggleComment, .find, .goToLine, .togglePreview] {
            #expect(!h.workspace.isEnabled(command), "\(command)")
        }
        h.workspace.perform(.save)
        #expect(tab.isDirty)

        // "Close tab" closes the diff, and asks nothing about the edited file behind it
        #expect(h.workspace.isEnabled(.closeTab))
        h.workspace.perform(.closeTab)
        #expect(!h.workspace.showsDiff)
        #expect(h.workspace.diff.target == nil)
        #expect(h.names == ["a.txt"])
        #expect(h.prompts.askedToSave.isEmpty)
        #expect(h.workspace.shownTab === tab)
        #expect(h.workspace.isEnabled(.save))
    }

    @Test func goingToATabLeavesTheDiffOpenAndItCanBeComeBackTo() async throws {
        let h = try await harness()
        let a = try h.open("a.txt")
        let b = try h.open("b.txt")
        h.workspace.showDiff(of: file, from: .workTree, below: h.dir.url)

        h.workspace.activate(b) // the tab that was active already
        #expect(!h.workspace.showsDiff)
        #expect(h.workspace.diff.target != nil)
        #expect(h.workspace.shownTab === b)
        h.workspace.activateDiff()
        #expect(h.workspace.showsDiff)
        h.workspace.perform(.nextTab) // back to the tab the diff stands in for, not past it
        #expect(h.workspace.shownTab === b)
        h.workspace.activateDiff()
        h.workspace.open(a.url)
        #expect(h.workspace.shownTab === a)

        // With no diff open there is nothing to come back to
        h.workspace.closeDiff()
        h.workspace.activateDiff()
        #expect(!h.workspace.showsDiff)
    }

    @Test func theFileOfADiffOpensAtTheFirstChange() async throws {
        let h = try await harness()
        h.workspace.diff.load = { _ in
            GitChanges.Diff(lines: [DiffLine(kind: .hunk, text: "@@"), DiffLine(kind: .context, text: "one", oldNumber: 1, newNumber: 1),
                                    DiffLine(kind: .added, text: "two", newNumber: 2)])
        }
        let other = try h.open("b.txt")
        try h.dir.file("a.txt", "one\ntwo\n")
        h.workspace.openFileOfDiff() // there is none
        #expect(h.workspace.shownTab === other)

        h.workspace.showDiff(of: file, from: .workTree, below: h.dir.url)
        try await drain { h.workspace.diff.state != .loading }
        h.workspace.openFileOfDiff()
        #expect(h.workspace.shownTab?.name == "a.txt")
        #expect(h.editor.revealed == ["a.txt:2:0:0"])
        #expect(h.workspace.diff.target != nil) // it stays open, to come back to
        #expect(h.prompts.problems.isEmpty)
    }

    /// It was text in the version of the diff and is not any more: there is no line to go to, and the editor is not
    /// given a document that it cannot show
    @Test func theFileOfADiffThatIsNoTextNowOpensWithoutAPlace() async throws {
        let h = try await harness()
        try h.dir.file("a.txt", "a\0b")
        h.workspace.showDiff(of: file, from: .workTree, below: h.dir.url)
        try await drain { h.workspace.diff.state != .loading }
        h.workspace.openFileOfDiff()
        #expect(h.workspace.shownTab?.document?.content == .binary)
        #expect(h.editor.revealed.isEmpty)
        #expect(h.editor.held == nil)
    }

    @Test func theFileOfADiffThatIsNotReadYetOpensWithoutAPlace() async throws {
        let h = try await harness()
        let gate = Gate<GitChanges.Diff?>()
        h.workspace.diff.load = { _ in await gate.wait() }
        try h.dir.file("a.txt", "one\n")
        h.workspace.showDiff(of: file, from: .workTree, below: h.dir.url)
        try await drain { gate.arrivals == 1 }
        h.workspace.openFileOfDiff()
        #expect(h.workspace.shownTab?.name == "a.txt")
        #expect(h.editor.revealed.isEmpty)
        gate.release(0, nil)
    }

    @Test func aRowOfTheGitPanelsOpensItsFile() async throws {
        let h = try await harness()
        try h.dir.file("a.txt", "one\n")
        let other = try TempDir()
        h.workspace.openChangedFile(file, below: other.url) // a row that was drawn for another repository
        h.workspace.openChangedFile(file, below: nil)
        #expect(h.workspace.tabs.isEmpty)
        h.workspace.openChangedFile(file, below: h.dir.url)
        #expect(h.names == ["a.txt"])
        #expect(h.workspace.diff.target == nil)
    }

    /// A commit names files that went away since, and a submodule is listed like a file
    @Test func aChangedFileThatIsNotThereIsReportedAndOpensNoTab() async throws {
        let h = try await harness()
        try FileManager.default.createDirectory(at: h.dir.path("module"), withIntermediateDirectories: true)
        h.workspace.openChangedFile(file, below: h.dir.url)
        h.workspace.showDiff(of: ChangedFile(path: "module", status: .modified), from: .workTree, below: h.dir.url)
        h.workspace.openFileOfDiff()
        #expect(h.workspace.tabs.isEmpty)
        #expect(h.workspace.showsDiff)
        #expect(h.prompts.problems == [.changedFileMissing(name: "a.txt"), .changedFileMissing(name: "module")])
    }

    /// A name that is not UTF-8 (a commit from another system) is shown with a sign in the place of what is wrong
    @Test func aNameThatIsOnlyForShowingOpensNoOtherFile() async throws {
        let h = try await harness()
        try h.dir.file("caf\u{FFFD}.txt", "another file\n")
        h.workspace.openChangedFile(ChangedFile(path: "caf\u{FFFD}.txt", status: .modified, isExact: false), below: h.dir.url)
        #expect(h.workspace.tabs.isEmpty)
        #expect(h.prompts.problems == [.changedFileMissing(name: "caf\u{FFFD}.txt")])
        h.workspace.openChangedFile(ChangedFile(path: "caf\u{FFFD}.txt", status: .modified), below: h.dir.url) // that is its name
        #expect(h.names == ["caf\u{FFFD}.txt"])
    }

    @Test func theDiffBelongsToTheFolderItWasOpenedIn() async throws {
        let h = try await harness()
        let other = try TempDir()
        // A row drawn for another folder: the same path would mean another file
        h.workspace.showDiff(of: file, from: .workTree, below: other.url)
        #expect(!h.workspace.showsDiff)
        #expect(h.workspace.diff.target == nil)

        h.workspace.showDiff(of: file, from: .workTree, below: h.dir.url)
        #expect(h.workspace.showsDiff)
        h.workspace.openFolder(other.url)
        #expect(!h.workspace.showsDiff)
        #expect(h.workspace.diff.target == nil)
    }

    /// Saving a file does not touch the git directory, but it changes what differs from the last commit. The
    /// whole look at the repository runs again for that only while the panel with the list is on screen;
    /// elsewhere, the commit graph included, the list alone is read (`aSavedFileReadsTheListOfChangesAloneForTheCountOnTheIcon`).
    @Test func theWholeRepositoryIsReadAgainForASavedFileOnlyWhileTheGitPanelIsShown() async throws {
        let h = try await harness()
        let event = FileWatcher.Event(path: h.dir.path("a.txt").path)
        #expect(h.repository.count == 1)
        h.workspace.fileEvents([event])
        await drain()
        #expect(h.repository.count == 1) // the explorer is showing

        h.workspace.panel = .git // coming to the panel reads once: the list may be old
        try await drain { h.repository.count == 2 }
        h.workspace.fileEvents([event])
        try await drain { h.repository.count == 3 }
        h.workspace.sidebarVisible = false
        h.workspace.fileEvents([event])
        await drain()
        #expect(h.repository.count == 3)
        #expect(!h.repository.graphsAsked.contains(true))

        // The history is not read again for a file that was saved
        h.workspace.panel = .graph
        h.workspace.sidebarVisible = true
        try await drain { h.repository.count == 4 }
        let reads = h.changes.reads
        h.workspace.fileEvents([event])
        try await drain { h.changes.reads == reads + 1 }
        #expect(h.repository.count == 4)
    }

    /// The history takes long to read where it is long, and only its panel shows it. The rest of the look (the
    /// branch, the number of changed files) does not wait for it.
    @Test func theCommitGraphIsReadOnlyWhileItsPanelIsShown() async throws {
        let h = try await harness()
        let head = FileWatcher.Event(path: h.dir.path(".git/HEAD").path)
        #expect(h.repository.graphsAsked == [false])
        #expect(!h.workspace.git.graphWasRead) // the panel says that it is loading, not that there are no commits
        h.workspace.panel = .graph
        try await drain { h.workspace.git.graphWasRead }
        #expect(h.repository.count == 2)
        h.workspace.fileEvents([head])
        try await drain { h.repository.count == 3 }
        h.workspace.sidebarVisible = false
        h.workspace.fileEvents([head])
        try await drain { h.repository.count == 4 }
        #expect(h.repository.graphsAsked == [false, true, true, false])

        // The next launch comes back to the panel: the first look brings the graph
        h.workspace.sidebarVisible = true
        try await drain { h.repository.count == 5 }
        h.relaunch()
        try await drain { h.repository.count == 6 }
        #expect(h.repository.graphsAsked.suffix(2) == [true, true])
    }

    /// The icon of the git panel carries the number of changed files, and is on screen while the panel is
    /// not. A saved file then asks for the list alone (one `git status`), not for the whole look.
    @Test func aSavedFileReadsTheListOfChangesAloneForTheCountOnTheIcon() async throws {
        let h = try await harness()
        let file = FileWatcher.Event(path: h.dir.path("src/a.txt").path)
        h.changes.answer = [ChangedFile(path: "src/a.txt", status: .modified)]
        h.workspace.fileEvents([file])
        try await drain { h.workspace.git.changes.count == 1 }
        #expect(h.changes.reads == 1)
        #expect(h.repository.count == 1) // the whole look did not run again
        // The file tree marks the file and its folder from the same list
        #expect(h.workspace.git.changeMarks == [h.dir.path("src/a.txt").path: .modified, h.dir.path("src").path: .modified])

        // What changes inside the git directory or inside a folder git ignores does not ask for it: a build
        // writing into its folder must not start git again and again
        h.repository.ignored = [h.dir.path("build").path]
        h.workspace.perform(.refreshGit)
        try await drain { h.workspace.git.ignored.count == 1 }
        h.workspace.fileEvents([FileWatcher.Event(path: h.dir.path("build/x.o").path),
                                FileWatcher.Event(path: h.dir.path("build/deep/y.o").path)])
        h.workspace.fileEvents([FileWatcher.Event(path: h.dir.path(".git/objects/ab/cd").path)])
        await drain()
        #expect(h.changes.reads == 1)

        // The sidebar is hidden: the icon is not on screen. Shown again, the list is read once.
        h.workspace.sidebarVisible = false
        h.workspace.fileEvents([file])
        await drain()
        #expect(h.changes.reads == 1)
        h.workspace.sidebarVisible = true
        try await drain { h.changes.reads == 2 }
        // Another panel of the sidebar is no reason to read
        h.workspace.panel = .search
        await drain()
        #expect(h.changes.reads == 2)

        // While the git panel shows the list, the whole look runs, and the list is not read a second time
        h.workspace.panel = .git
        try await drain { h.repository.count == 3 }
        h.workspace.fileEvents([file])
        try await drain { h.repository.count == 4 }
        #expect(h.changes.reads == 2)
    }

    @Test func aFolderThatIsNoRepositoryIsNotAskedForItsChanges() async throws {
        let h = try Harness()
        try await drain { h.repository.count == 1 }
        h.workspace.fileEvents([FileWatcher.Event(path: h.dir.path("a.txt").path)])
        h.workspace.sidebarVisible = false
        h.workspace.sidebarVisible = true
        await drain()
        #expect(h.changes.reads == 0)
    }

    /// One read at a time: what changes while one runs is answered by one more read after it
    @Test func changesThatComeWhileTheListIsReadAreAnsweredByOneMoreRead() async throws {
        let h = try await harness()
        let file = FileWatcher.Event(path: h.dir.path("a.txt").path)
        h.changes.holds = true
        h.workspace.fileEvents([file])
        try await drain { h.changes.gate.arrivals == 1 }
        for _ in 0..<3 {
            h.workspace.fileEvents([file])
            await drain()
        }
        #expect(h.changes.gate.arrivals == 1)
        h.changes.gate.release(0, [ChangedFile(path: "a.txt", status: .modified)])
        try await drain { h.changes.gate.arrivals == 2 }
        #expect(h.workspace.git.changes.count == 1)
        // No answer keeps the list that is shown
        h.changes.gate.release(1, nil)
        await drain()
        #expect(h.workspace.git.changes.count == 1)
        #expect(h.changes.reads == 2)
    }

    /// The whole look and the read of the list alone can end in either order: the list of the one that
    /// started last is the one shown, and a whole look is not dropped for the list having been read meanwhile
    @Test func theListOfTheReadThatStartedLastIsShown() async throws {
        let h = try await harness()
        let file = FileWatcher.Event(path: h.dir.path("a.txt").path)
        let looks = Gate<GitGraphModel.Snapshot>()
        h.workspace.git.load = { _, _ in await looks.wait() }
        func snapshot(branch: String, _ changes: [ChangedFile]) -> GitGraphModel.Snapshot {
            var snapshot = h.repository.read(h.dir.url)
            snapshot.currentBranch = branch
            snapshot.changes = changes
            return snapshot
        }
        let a = ChangedFile(path: "a.txt", status: .modified), b = ChangedFile(path: "b.txt", status: .untracked)

        // A whole look starts, then the list alone is read and arrives first: the look's list is the older
        h.workspace.perform(.refreshGit)
        try await drain { looks.arrivals == 1 }
        h.changes.answer = [a, b]
        h.workspace.fileEvents([file])
        try await drain { h.workspace.git.changes == [a, b] }
        looks.release(0, snapshot(branch: "one", [a]))
        try await drain { h.workspace.git.currentBranch == "one" }
        #expect(h.workspace.git.changes == [a, b])

        // The list alone starts, then a whole look starts and arrives first: the list read alone is the older
        h.changes.holds = true
        h.workspace.fileEvents([file])
        try await drain { h.changes.gate.arrivals == 1 }
        h.workspace.perform(.refreshGit)
        try await drain { looks.arrivals == 2 }
        looks.release(1, snapshot(branch: "two", [b]))
        try await drain { h.workspace.git.currentBranch == "two" }
        #expect(h.workspace.git.changes == [b])
        h.changes.gate.release(0, [a, b])
        await drain()
        #expect(h.workspace.git.changes == [b])
    }

    /// The folder is in another repository by now (one was made in it, say). The list that was read alone is of the
    /// one before, though it started later.
    @Test func theChangesAreThoseOfTheRepositoryTheFolderIsInNow() async throws {
        let a = ChangedFile(path: "a.txt", status: .modified), old = ChangedFile(path: "old.txt", status: .modified)
        // The two repositories can say the same, or not
        for list in [[a], [old]] {
            let h = try await harness()
            let looks = Gate<GitGraphModel.Snapshot>()
            h.workspace.git.load = { _, _ in await looks.wait() }
            let top = h.dir.path("src")
            var look = h.repository.read(h.dir.url)
            look.topLevel = top
            look.changes = [a]
            h.workspace.perform(.refreshGit)
            try await drain { looks.arrivals == 1 }
            h.changes.answer = list
            h.workspace.fileEvents([FileWatcher.Event(path: h.dir.path("a.txt").path)])
            try await drain { h.workspace.git.changes == list }
            looks.release(0, look)
            try await drain { h.workspace.git.topLevel == top }
            #expect(h.workspace.git.changes == [a])
            #expect(h.workspace.git.changeMarks == [h.dir.path("src/a.txt").path: .modified])
        }
    }

    @Test func aCountPastTheMostIsCut() {
        #expect(CountBadge.text(1) == "1")
        #expect(CountBadge.text(99) == "99")
        #expect(CountBadge.text(100) == "99+")
        #expect(CountBadge.text(12345) == "99+")
    }
}

@MainActor
@Suite struct WorkspaceCommandTests {
    /// The search button in the title bar opens the palette on the files of the folder; with no folder there
    /// are no files to search, so it opens the commands. Pressed again, it closes the palette.
    @Test func theCommandCenterOpensThePaletteAndClosesItAgain() throws {
        let h = try Harness(folder: false)
        let workspace = h.workspace
        #expect(workspace.commandCenterCommand == .commandPalette)
        workspace.toggleCommandCenter()
        #expect(workspace.palette.isPresented)
        #expect(workspace.palette.mode == .commands)
        workspace.toggleCommandCenter()
        #expect(!workspace.palette.isPresented)

        workspace.openFolder(h.dir.url)
        #expect(workspace.commandCenterCommand == .quickOpen)
        workspace.toggleCommandCenter()
        #expect(workspace.palette.isPresented)
        #expect(workspace.palette.mode == .files)
        // From the files the query leads on to the commands and to a line, as the placeholder says
        workspace.palette.query = ">"
        #expect(workspace.palette.mode == .commands)
        workspace.palette.query = ":12"
        #expect(workspace.palette.mode == .goToLine)
        workspace.toggleCommandCenter()
        #expect(!workspace.palette.isPresented)
        // Opened by a shortcut, closed by the button
        workspace.perform(.commandPalette)
        #expect(workspace.palette.isPresented)
        workspace.toggleCommandCenter()
        #expect(!workspace.palette.isPresented)
    }

    @Test func commandsAreEnabledByWhatIsOpen() throws {
        let h = try Harness(folder: false)
        #expect(h.workspace.isEnabled(.openFolder))
        #expect(!h.workspace.isEnabled(.quickOpen))
        #expect(!h.workspace.isEnabled(.save))
        #expect(!h.workspace.isEnabled(.closeTab))
        #expect(!h.workspace.isEnabled(.find))
        h.workspace.openFolder(h.dir.url)
        #expect(h.workspace.isEnabled(.quickOpen))

        let page = try h.open("index.html", "<p>hi</p>\n")
        #expect(h.workspace.isEnabled(.save))
        #expect(h.workspace.isEnabled(.find))
        page.setMode(.preview)
        #expect(h.workspace.isEnabled(.save)) // the document can be saved while only its preview shows
        #expect(!h.workspace.isEnabled(.find))

        try h.open("paper.pdf")
        #expect(!h.workspace.isEnabled(.save))
        #expect(h.workspace.isEnabled(.closeTab))
    }

    /// Line editing from a menu shortcut must not edit the document behind a search field
    @Test func textCommandsNeedTheEditorsFocus() throws {
        let h = try Harness()
        try h.open("a.txt")
        h.editor.hasFocus = false
        h.workspace.perform(.deleteLine)
        h.workspace.perform(.find)
        #expect(h.editor.performed == [.find])
        h.editor.hasFocus = true
        h.workspace.perform(.deleteLine)
        #expect(h.editor.performed == [.find, .deleteLine])
    }

    @Test func tabCommandsCycleAndReopen() throws {
        let h = try Harness()
        let a = try h.open("a.txt")
        let b = try h.open("b.txt")
        let c = try h.open("c.txt")
        h.workspace.perform(.nextTab)
        #expect(h.workspace.activeTab === a)
        h.workspace.perform(.previousTab)
        #expect(h.workspace.activeTab === c)
        h.workspace.activate(b)
        h.workspace.perform(.closeTab)
        #expect(h.names == ["a.txt", "c.txt"])
        h.workspace.perform(.reopenClosedTab)
        #expect(h.workspace.activeTab?.name == "b.txt")
        h.workspace.perform(.closeAllTabs)
        #expect(h.names.isEmpty)
    }

    @Test func panelAndZoomCommands() throws {
        let h = try Harness()
        try h.open("a.txt")
        h.workspace.perform(.toggleSidebar)
        #expect(!h.workspace.sidebarVisible)
        h.editor.selectedText = "needle"
        h.workspace.perform(.showSearch)
        #expect(h.workspace.sidebarVisible)
        #expect(h.workspace.panel == .search)
        #expect(h.workspace.search.query == "needle")
        // The panel's field is asked to take the keyboard, once
        #expect(h.workspace.search.focusRequested)
        h.workspace.search.focusTaken()
        #expect(!h.workspace.search.focusRequested)
        h.workspace.perform(.showSourceControl)
        #expect(h.workspace.panel == .git)
        h.workspace.sidebarVisible = false
        h.workspace.perform(.showCommitGraph)
        #expect(h.workspace.panel == .graph && h.workspace.sidebarVisible)

        h.workspace.perform(.zoomIn)
        #expect(h.workspace.settings.editorFontSize == AppSettings.defaultFontSize + 1)
        for _ in 0..<100 { h.workspace.perform(.zoomIn) }
        #expect(h.workspace.settings.editorFontSize == AppSettings.fontSizeRange.upperBound)
        h.workspace.perform(.resetZoom)
        #expect(h.workspace.settings.editorFontSize == AppSettings.defaultFontSize)
        // The setting is kept for the next launch
        h.workspace.perform(.zoomOut)
        h.relaunch()
        #expect(h.workspace.settings.editorFontSize == AppSettings.defaultFontSize - 1)
    }

    /// Prose wraps and code does not, until the setting says otherwise; the command is for the one tab, and for
    /// as long as it is open
    @Test func longLinesWrapInProseAndWhereTheUserWantsIt() throws {
        let h = try Harness()
        func wraps(_ name: String) throws -> Bool { h.workspace.wrapsLines(in: try h.open(name)) }
        for name in ["notes.md", "LICENSE", "a.txt", "b.unknown"] { #expect(try wraps(name), "\(name)") }
        for name in ["main.swift", "a.json", "page.html", "data.csv", "paper.pdf"] { #expect(try !wraps(name), "\(name)") }
        #expect(!h.workspace.isEnabled(.toggleLineWrap)) // a PDF is in front

        let code = try h.open("main.swift")
        let notes = try h.open("notes.md")
        h.workspace.perform(.toggleLineWrap)
        #expect(!h.workspace.wrapsLines(in: notes))
        #expect(!h.workspace.wrapsLines(in: code))
        #expect(try wraps("a.txt"))
        #expect(h.workspace.settings.lineWrap == .text)
        h.workspace.activate(code)
        h.workspace.perform(.toggleLineWrap)
        #expect(h.workspace.wrapsLines(in: code))
        h.workspace.perform(.toggleLineWrap)
        #expect(!h.workspace.wrapsLines(in: code))

        // The setting is for the tabs the user has not decided about
        h.workspace.settings.lineWrap = .always
        #expect(!h.workspace.wrapsLines(in: code) && !h.workspace.wrapsLines(in: notes))
        #expect(try wraps("a.json"))
        h.workspace.settings.lineWrap = .never
        #expect(try !wraps("a.txt"))
        h.workspace.settings.lineWrap = .text
        h.workspace.close(notes)
        #expect(try wraps("notes.md"))
    }

    /// Editor, preview and both side by side show one document: switching keeps the edits, and the viewer
    /// goes when the tab shows the editor alone again
    @Test func previewCommandsSwitchWhatATextFileShows() throws {
        let h = try Harness()
        try h.open("main.swift")
        #expect(!h.workspace.isEnabled(.togglePreview))
        #expect(!h.workspace.isEnabled(.toggleSplitPreview))
        try h.open("paper.pdf")
        #expect(!h.workspace.isEnabled(.togglePreview)) // shown only: there is no editor to go back to

        let sheet = try h.open("data.csv", "a,b\n")
        #expect(h.workspace.isEnabled(.togglePreview))
        h.type("x", in: sheet)
        h.workspace.perform(.togglePreview)
        #expect(sheet.mode == .preview)
        h.workspace.perform(.toggleSplitPreview)
        #expect(sheet.mode == .split)
        #expect(h.viewers.discarded.isEmpty)
        h.workspace.perform(.toggleSplitPreview)
        #expect(sheet.mode == .editor)
        #expect(h.viewers.discarded == ["data.csv"])

        h.workspace.perform(.toggleSplitPreview)
        h.workspace.perform(.togglePreview)
        #expect(sheet.mode == .preview)
        h.workspace.perform(.togglePreview)
        #expect(sheet.mode == .editor)
        #expect(h.viewers.discarded == ["data.csv", "data.csv"])
        #expect(sheet.document?.storage.string == "xa,b\n")
        #expect(sheet.isDirty)
    }

    /// The window has the colors of the screen only while a viewer is seen (`WindowColorSpace`)
    @Test func aViewerIsShownOnlyWhileItsTabIsInFrontAndNotInTheEditorAlone() throws {
        let h = try Harness()
        #expect(!h.workspace.showsViewer)
        try h.open("photo.png")
        #expect(h.workspace.showsViewer)
        let page = try h.open("index.html", "<p>hi</p>\n")
        #expect(!h.workspace.showsViewer) // the photo's viewer is kept, behind the text
        h.workspace.perform(.toggleSplitPreview)
        #expect(h.workspace.showsViewer)
        h.workspace.perform(.togglePreview)
        #expect(page.mode == .preview)
        #expect(h.workspace.showsViewer)
        h.workspace.perform(.togglePreview)
        #expect(!h.workspace.showsViewer)
    }

    /// By default a preview is static, and scripts are allowed per preview. The settings can make that
    /// "always" or "never", and open the network.
    @Test func scriptsAreAllowedPerPreviewUnlessTheSettingsSayOtherwise() throws {
        let h = try Harness()
        let page = try h.open("index.html", "<p>hi</p>\n")
        #expect(!h.workspace.isEnabled(.togglePreviewScripts)) // no preview on screen
        h.workspace.perform(.togglePreview)
        #expect(h.workspace.isEnabled(.togglePreviewScripts))
        #expect(h.workspace.webPreviewPolicy(for: page) == WebPreviewPolicy(scripts: false, network: false))

        h.workspace.perform(.togglePreviewScripts)
        #expect(page.scriptsAllowed)
        #expect(h.workspace.webPreviewPolicy(for: page) == WebPreviewPolicy(scripts: true, network: false))
        h.workspace.perform(.togglePreviewScripts)
        #expect(!page.scriptsAllowed)

        // Allowed for this preview only: closing the preview ends it
        h.workspace.perform(.togglePreviewScripts)
        h.workspace.perform(.togglePreview)
        #expect(!page.scriptsAllowed)
        h.workspace.perform(.togglePreview)
        #expect(h.workspace.webPreviewPolicy(for: page) == WebPreviewPolicy(scripts: false, network: false))

        h.workspace.settings.previewScripts = .never
        #expect(!h.workspace.isEnabled(.togglePreviewScripts))
        h.workspace.settings.previewScripts = .always
        #expect(!h.workspace.isEnabled(.togglePreviewScripts))
        #expect(h.workspace.webPreviewPolicy(for: page).scripts)
        h.workspace.settings.previewAllowsNetwork = true
        #expect(h.workspace.webPreviewPolicy(for: page) == WebPreviewPolicy(scripts: true, network: true))
    }

    /// The previews that are kept and not on screen were made under the old settings: the viewers are told
    /// when the settings change what a preview may do, and only then
    @Test func theViewersAreToldWhenTheSettingsChangeWhatPreviewsMayDo() throws {
        let h = try Harness()
        h.workspace.settings.previewScripts = .never
        #expect(h.viewers.permissionChanges == 1)
        h.workspace.settings.previewAllowsNetwork = true
        #expect(h.viewers.permissionChanges == 2)
        // Set to what it is already, and another setting
        h.workspace.settings.previewAllowsNetwork = true
        h.workspace.settings.previewScripts = .never
        h.workspace.settings.editorFontSize += 1
        #expect(h.viewers.permissionChanges == 2)
    }

    @Test func theViewersAreToldWhenAnotherMermaidIsChosen() throws {
        let h = try Harness()
        h.workspace.settings.mermaidScript = "/tools/mermaid.js"
        h.workspace.settings.mermaidScript = "/tools/mermaid.js"
        h.workspace.settings.mermaidScript = ""
        #expect(h.viewers.mermaidFiles == [URL(filePath: "/tools/mermaid.js", directoryHint: .notDirectory), nil])
        #expect(h.viewers.permissionChanges == 0)
    }

    @Test func aMarkdownPreviewHasNoScriptsToAllow() throws {
        let h = try Harness()
        let notes = try h.open("README.md", "# hi\n")
        h.workspace.perform(.togglePreview)
        #expect(!h.workspace.isEnabled(.togglePreviewScripts))
        h.workspace.settings.previewScripts = .always
        #expect(!h.workspace.webPreviewPolicy(for: notes).scripts)
    }

    @Test func aFileThatCouldNotBeReadAsTextCannotBePreviewed() throws {
        let h = try Harness()
        let binary = h.workspace.open(try h.dir.file("data.csv", Data([0x61, 0x00, 0x62])))
        #expect(!h.workspace.isEnabled(.togglePreview))
        h.workspace.perform(.togglePreview)
        #expect(binary.mode == .editor)
    }

    @Test func paletteOpensFilesAndRunsCommands() throws {
        let h = try Harness()
        try h.open("a.txt")
        h.workspace.perform(.goToLine)
        #expect(h.workspace.palette.mode == .goToLine)
        h.workspace.palette.query = ":7:3"
        h.workspace.palette.accept()
        #expect(h.editor.revealed == ["a.txt:7:2:0"])
        #expect(h.editor.focuses == 1)

        h.workspace.perform(.commandPalette)
        h.workspace.palette.query = ">toggle sidebar"
        h.workspace.palette.accept()
        #expect(!h.workspace.sidebarVisible)

        h.workspace.paletteOpen(try h.dir.file("b.txt"))
        #expect(h.workspace.activeTab?.name == "b.txt")
    }

    @Test func choosingAFolderOpensIt() throws {
        let h = try Harness(folder: false)
        h.workspace.perform(.openFolder) // the panel was cancelled
        #expect(h.workspace.rootURL == nil)
        h.prompts.folder = h.dir.url
        h.workspace.perform(.openFolder)
        #expect(h.workspace.rootURL == h.dir.url)
    }
}

@MainActor
@Suite struct ShortcutDispatcherTests {
    @Test func boundKeyRunsItsCommand() throws {
        let h = try Harness()
        let tab = try h.open("a.txt", "a\n")
        h.type("x", in: tab)
        // Saving does not need the editor's focus: ⌘S saves from a search field too
        h.editor.hasFocus = false
        let dispatcher = ShortcutDispatcher(projects: h.projects)
        #expect(dispatcher.dispatch(KeyBinding("s"), isComposing: false))
        #expect(!tab.isDirty)
        #expect(try h.dir.read("a.txt") == "xa\n")
        // Nothing is bound to this key: it goes on to whatever has the focus
        h.editor.hasFocus = true
        #expect(!dispatcher.dispatch(KeyBinding("y", [.command, .control]), isComposing: false))
    }

    /// A key whose command cannot run now is not swallowed: ⌥↑ in a search field must still move the cursor there
    @Test func keysAreLeftAloneWhenTheirCommandCannotRun() throws {
        let h = try Harness()
        try h.open("a.txt")
        let dispatcher = ShortcutDispatcher(projects: h.projects)
        h.editor.hasFocus = false
        #expect(!dispatcher.dispatch(KeyBinding("up", .option), isComposing: false))
        h.editor.hasFocus = true
        #expect(dispatcher.dispatch(KeyBinding("up", .option), isComposing: false))
        #expect(h.editor.performed == [.moveLineUp])

        // While an IME composition is under way, the key belongs to the input method
        #expect(!dispatcher.dispatch(KeyBinding("up", .option), isComposing: true))
        // While the settings record a shortcut, every key belongs to the recorder
        dispatcher.isRecording = { true }
        #expect(!dispatcher.dispatch(KeyBinding("up", .option), isComposing: false))
        #expect(h.editor.performed == [.moveLineUp])
    }

    @Test func changedBindingWorksAtOnce() throws {
        let h = try Harness()
        try h.open("a.txt")
        let dispatcher = ShortcutDispatcher(projects: h.projects)
        let custom = KeyBinding("d", [.command, .control])
        h.workspace.keyBindings.set(custom, for: .duplicateLine)
        #expect(dispatcher.dispatch(custom, isComposing: false))
        #expect(!dispatcher.dispatch(KeyBinding("down", [.option, .shift]), isComposing: false))
        #expect(h.editor.performed == [.duplicateLine])
    }

    @Test func settingsWindowsAndPanelsKeepTheirKeys() {
        #expect(ShortcutDispatcher.isEditorWindow(NSWindow()))
        #expect(!ShortcutDispatcher.isEditorWindow(NSPanel()))
        let settings = NSWindow()
        settings.identifier = NSUserInterfaceItemIdentifier("com_apple_SwiftUI_Settings_window")
        #expect(!ShortcutDispatcher.isEditorWindow(settings))
    }
}

/// Making, renaming and throwing away from the file tree. What must not happen: a file replaced or emptied, a
/// file outside the open folder touched, edits lost without a question, and a tab left on a path that is gone
/// (saving it would make the old file again).
@MainActor
@Suite struct WorkspaceFileTreeTests {
    private func names(_ node: FileNode?) -> [String] { (node?.children ?? []).map(\.url.lastPathComponent) }

    @Test func aNewFileAndFolderAppearInTheTree() async throws {
        let h = try Harness()
        let root = h.dir.url
        let file = try #require(h.workspace.createFile(named: "new.txt", in: root, drawnFor: root))
        #expect(file.path == h.dir.path("new.txt").path)
        #expect(h.workspace.createFolder(named: "sub", in: root, drawnFor: root) != nil)
        try await drain { names(h.workspace.fileTree) == ["sub", "new.txt"] }
        #expect(h.prompts.problems.isEmpty)
    }

    @Test func aNameThatIsTakenOrInvalidIsReportedAndNothingIsReplaced() throws {
        let h = try Harness()
        let root = h.dir.url
        try h.dir.file("kept.txt", "content\n")
        try h.dir.file("other.txt", "other\n")
        #expect(h.workspace.createFile(named: "kept.txt", in: root, drawnFor: root) == nil)
        #expect(h.workspace.createFolder(named: "kept.txt", in: root, drawnFor: root) == nil)
        #expect(h.workspace.rename(h.dir.path("other.txt"), to: "kept.txt", drawnFor: root) == nil)
        #expect(h.workspace.createFile(named: "a/b", in: root, drawnFor: root) == nil)
        #expect(h.workspace.rename(h.dir.path("other.txt"), to: "..", drawnFor: root) == nil)
        #expect(h.prompts.problems == [.nameTaken("kept.txt"), .nameTaken("kept.txt"), .nameTaken("kept.txt"),
                                       .invalidName("a/b"), .invalidName("..")])
        #expect(try h.dir.read("kept.txt") == "content\n")
        #expect(try h.dir.read("other.txt") == "other\n")
        #expect(try h.dir.entries() == ["kept.txt", "other.txt"])
    }

    /// The tab of a renamed file would save to the old path and make the old file again
    @Test func theTabsOfARenamedFileFollowItInTheirPlaces() throws {
        let h = try Harness()
        let root = h.dir.url
        try h.open("a.txt")
        let b = try h.open("b.txt", "b\n")
        try h.open("c.txt")
        h.workspace.activate(b)

        let renamed = try #require(h.workspace.rename(h.dir.path("b.txt"), to: "renamed.txt", drawnFor: root))
        #expect(renamed.path == h.dir.path("renamed.txt").path)
        #expect(h.names == ["a.txt", "renamed.txt", "c.txt"])
        let tab = try #require(h.workspace.activeTab)
        #expect(tab.url.path == h.dir.path("renamed.txt").path)
        #expect(tab !== b)

        // Edited and saved, it writes the new file and does not bring the old one back
        h.type("more ", in: tab)
        #expect(h.workspace.save(tab))
        #expect(try h.dir.entries() == ["a.txt", "c.txt", "renamed.txt"])
        #expect(try h.dir.read("renamed.txt") == "more b\n")
        // The old path is not offered again
        h.workspace.closeAll()
        h.workspace.perform(.reopenClosedTab)
        h.workspace.perform(.reopenClosedTab)
        h.workspace.perform(.reopenClosedTab)
        #expect(!h.names.contains("b.txt"))
    }

    @Test func theTabsOfFilesInARenamedFolderFollowIt() throws {
        let h = try Harness()
        let root = h.dir.url
        try h.open("src/a.txt", "a\n")
        try h.open("other.txt")
        try h.open("src/deep/b.txt", "b\n")
        #expect(h.workspace.rename(h.dir.path("src"), to: "lib", drawnFor: root) != nil)
        #expect(h.workspace.tabs.map(\.url.path) == ["lib/a.txt", "other.txt", "lib/deep/b.txt"].map { h.dir.path($0).path })
        #expect(h.workspace.activeTab?.name == "b.txt")
        // A folder whose name only starts the same is another folder
        try h.open("library/c.txt")
        #expect(h.workspace.rename(h.dir.path("lib"), to: "src", drawnFor: root) != nil)
        #expect(h.workspace.tabs.map(\.url.path).contains(h.dir.path("library/c.txt").path))
    }

    /// A tab that was closed before is not brought back at a path that the file has left: another file can be there
    @Test func theOldPathsOfClosedTabsAreForgottenToo() throws {
        let h = try Harness()
        let root = h.dir.url
        for name in ["src/a.txt", "src/deep/b.txt", "gone.txt", "srcs.txt"] { h.workspace.close(try h.open(name)) }
        // One that fails changes nothing
        #expect(h.workspace.rename(h.dir.path("src"), to: "gone.txt", drawnFor: root) == nil)
        #expect(h.workspace.rename(h.dir.path("src"), to: "lib", drawnFor: root) != nil)
        #expect(h.workspace.trash(h.dir.path("gone.txt"), drawnFor: root))
        for name in ["src/a.txt", "src/deep/b.txt", "gone.txt"] { try h.dir.file(name, "another\n") }
        for _ in 0..<4 { h.workspace.perform(.reopenClosedTab) }
        #expect(h.names == ["srcs.txt"])
        #expect(!h.workspace.isEnabled(.reopenClosedTab))
    }

    @Test func renamingAsksAboutUnsavedEditsAndCancelChangesNothing() throws {
        let h = try Harness()
        let root = h.dir.url
        let tab = try h.open("a.txt", "one\n")
        h.type("mine ", in: tab)

        h.prompts.saveAnswers = [.cancel]
        #expect(h.workspace.rename(h.dir.path("a.txt"), to: "b.txt", drawnFor: root) == nil)
        #expect(try h.dir.entries() == ["a.txt"])
        #expect(h.workspace.tabs.first === tab)
        #expect(tab.isDirty)

        h.prompts.saveAnswers = [.save]
        #expect(h.workspace.rename(h.dir.path("a.txt"), to: "b.txt", drawnFor: root) != nil)
        #expect(try h.dir.entries() == ["b.txt"])
        #expect(try h.dir.read("b.txt") == "mine one\n")
        #expect(h.names == ["b.txt"])
        #expect(h.prompts.askedToSave == ["a.txt", "a.txt"])
    }

    /// When the rename fails, the tabs stay as they are: they are not closed for nothing
    @Test func aRenameThatFailsLeavesTheTabsOpen() throws {
        let h = try Harness()
        let root = h.dir.url
        let tab = try h.open("a.txt")
        try h.dir.file("b.txt", "b\n")
        #expect(h.workspace.rename(h.dir.path("a.txt"), to: "b.txt", drawnFor: root) == nil)
        #expect(h.workspace.tabs.first === tab)
        #expect(try h.dir.read("b.txt") == "b\n")
    }

    @Test func throwingAwayClosesTheTabsAndGoesToTheTrash() async throws {
        let h = try Harness()
        let root = h.dir.url
        try h.open("src/a.txt")
        try h.open("keep.txt")
        try h.open("src/b.txt")
        #expect(h.workspace.trash(h.dir.path("src"), drawnFor: root))
        #expect(h.names == ["keep.txt"])
        #expect(h.trash.taken == ["src"])
        #expect(try h.trash.bin.entries().count == 1) // moved, not deleted
        #expect(try h.dir.entries() == ["keep.txt"])
        try await drain { names(h.workspace.fileTree) == ["keep.txt"] }
        // The thrown away files are not offered by "reopen closed tab"
        h.workspace.perform(.reopenClosedTab)
        #expect(h.names == ["keep.txt"])
    }

    /// A combining mark right after the slash makes one character with it: the file is in the folder all the same
    @Test func theFilesOfAFolderAreItsOwnWhateverTheirNamesStartWith() throws {
        let h = try Harness()
        let tab = try h.open("sub/\u{301}a.txt", "one\n")
        h.type("x", in: tab)
        #expect(!h.workspace.trash(h.dir.path("sub"), drawnFor: h.dir.url))
        #expect(h.workspace.rename(h.dir.path("sub"), to: "other", drawnFor: h.dir.url) == nil)
        #expect(h.prompts.askedToSave.count == 2)
        #expect(try h.dir.entries() == ["sub"])
        h.prompts.saveAnswers = [.save]
        #expect(h.workspace.rename(h.dir.path("sub"), to: "other", drawnFor: h.dir.url) != nil)
        #expect(h.workspace.tabs.map(\.url.path) == [h.dir.path("other/\u{301}a.txt").path])
        #expect(try h.dir.read("other/\u{301}a.txt") == "xone\n")
    }

    /// The tree names a folder as the disk does, a tab as `URL` does, and the two can write the same letter
    /// differently
    @Test func theFilesOfAFolderAreItsOwnHoweverItsNameIsWritten() throws {
        let composed = "プロジェクト"
        for name in [composed, composed.decomposedStringWithCanonicalMapping] {
            let h = try Harness()
            #expect(mkdir(h.dir.url.path + "/" + name, 0o755) == 0)
            h.workspace.fileTree?.reloadLoaded(in: [h.dir.url.path])
            let folder = try #require(h.workspace.fileTree?.children?.first).url
            let tab = try h.open(name + "/a.txt", "one\n")
            h.type("x", in: tab)
            #expect(!h.workspace.trash(folder, drawnFor: h.dir.url))
            #expect(h.workspace.rename(folder, to: "other", drawnFor: h.dir.url) == nil)
            #expect(h.prompts.askedToSave.count == 2)
            h.prompts.saveAnswers = [.save]
            #expect(h.workspace.rename(folder, to: "other", drawnFor: h.dir.url) != nil)
            #expect(h.workspace.tabs.map(\.url.path) == [h.dir.path("other/a.txt").path])
            #expect(try h.dir.read("other/a.txt") == "xone\n")
        }
    }

    @Test func throwingAwayAsksAboutUnsavedEditsAndCancelKeepsTheFile() throws {
        let h = try Harness()
        let root = h.dir.url
        let tab = try h.open("a.txt", "one\n")
        h.type("mine ", in: tab)
        h.prompts.saveAnswers = [.cancel]
        #expect(!h.workspace.trash(h.dir.path("a.txt"), drawnFor: root))
        #expect(h.trash.taken.isEmpty)
        #expect(try h.dir.entries() == ["a.txt"])
        #expect(h.workspace.tabs.first === tab)
    }

    /// The Trash refusing is not a reason to delete for good
    @Test func whenTheTrashFailsTheFileAndItsTabStay() throws {
        let h = try Harness()
        let root = h.dir.url
        let tab = try h.open("a.txt", "one\n")
        h.trash.fails = true
        #expect(!h.workspace.trash(h.dir.path("a.txt"), drawnFor: root))
        #expect(try h.dir.read("a.txt") == "one\n")
        #expect(h.workspace.tabs.first === tab)
        #expect(h.prompts.problems == [.fileOperationFailed(name: "a.txt", reason: "the trash is full")])
    }

    /// A link in the tree is an entry of its own. Throwing it away or renaming it leaves the file it points
    /// to, and the tab of that file, alone.
    @Test func aLinkIsChangedItselfAndTheFileItPointsToStays() throws {
        let h = try Harness()
        let root = h.dir.url
        let target = try h.open("target.txt", "target\n")
        try h.dir.link("link.txt", to: "target.txt")
        #expect(h.workspace.rename(h.dir.path("link.txt"), to: "alias.txt", drawnFor: root) != nil)
        #expect(h.workspace.trash(h.dir.path("alias.txt"), drawnFor: root))
        #expect(try h.dir.entries() == ["target.txt"])
        #expect(try h.dir.read("target.txt") == "target\n")
        #expect(h.workspace.tabs.first === target)
    }

    /// Nothing outside the open folder is changed: not through a link that leads out of it, not the folder
    /// itself, and not for a tree that was drawn for another folder
    @Test func nothingOutsideTheOpenFolderIsChanged() throws {
        let h = try Harness()
        let root = h.dir.url
        let outside = try TempDir()
        try outside.file("precious.txt", "keep\n")
        try h.dir.link("escape", to: outside.url.path)

        #expect(h.workspace.createFile(named: "new.txt", in: h.dir.path("escape"), drawnFor: root) == nil)
        #expect(h.workspace.rename(h.dir.path("escape/precious.txt"), to: "gone.txt", drawnFor: root) == nil)
        #expect(!h.workspace.trash(h.dir.path("escape/precious.txt"), drawnFor: root))
        #expect(try outside.entries() == ["precious.txt"])
        // The open folder itself
        #expect(h.workspace.rename(root, to: "other", drawnFor: root) == nil)
        #expect(!h.workspace.trash(root, drawnFor: root))
        // Asked for from a tree of another folder
        try h.dir.file("a.txt")
        #expect(h.workspace.createFile(named: "b.txt", in: root, drawnFor: outside.url) == nil)
        #expect(!h.workspace.trash(h.dir.path("a.txt"), drawnFor: outside.url))
        #expect(try h.dir.entries() == ["a.txt", "escape"])
        #expect(h.trash.taken.isEmpty)
    }

    @Test func aNameTypedIntoTheTreeMakesOpensAndRenames() throws {
        let h = try Harness()
        let root = h.dir.url
        let edit = h.workspace.treeEdit

        edit.begin(.newFile, at: root, drawnFor: root)
        #expect(edit.draft?.kind == .newFile && edit.draft?.target.path == root.path)
        edit.text = "notes.md"
        edit.commit()
        #expect(edit.draft == nil)
        #expect(h.names == ["notes.md"]) // a new file is opened
        #expect(h.editor.focuses == 1)   // and typing goes to the editor again

        edit.begin(.rename, at: h.dir.path("notes.md"), drawnFor: root)
        #expect(edit.text == "notes.md")
        #expect(edit.selection == NSRange(location: 0, length: 5)) // the name without its extension
        edit.text = "ideas.md"
        edit.commit()
        #expect(h.names == ["ideas.md"])

        edit.begin(.newFolder, at: root, drawnFor: root)
        edit.text = "sub"
        edit.commit()
        #expect(try h.dir.entries() == ["ideas.md", "sub"])
    }

    /// The field lost the keyboard because the user went to another field (the palette, the search field).
    /// The name is used, but the keyboard is not handed to the editor: what is typed next belongs to that
    /// other field, not to the document.
    @Test func aNameUsedBecauseTheFieldLostTheKeyboardLeavesTheKeyboardWhereItWent() throws {
        let h = try Harness()
        let root = h.dir.url
        let edit = h.workspace.treeEdit
        edit.begin(.newFolder, at: root, drawnFor: root)
        edit.text = "sub"
        edit.commit(returningKeyboard: false)
        #expect(try h.dir.entries() == ["sub"])
        #expect(h.editor.focuses == 0)
        // Return and Esc do hand it back
        edit.begin(.newFolder, at: root, drawnFor: root)
        edit.text = "other"
        edit.commit()
        #expect(h.editor.focuses == 1)
        edit.begin(.newFolder, at: root, drawnFor: root)
        edit.cancel()
        #expect(h.editor.focuses == 2)
    }

    @Test func aDraggedEntryMovesIntoTheFolderAndItsTabsFollow() async throws {
        let h = try Harness()
        let root = h.dir.url
        try h.open("a.txt", "a\n")
        let b = try h.open("src/b.txt", "b\n")
        try h.open("c.txt")
        try h.dir.folder("lib")
        h.workspace.activate(b)

        // A folder with an open file in it, and a file
        let moved = try #require(h.workspace.move(h.dir.path("src"), into: h.dir.path("lib"), drawnFor: root))
        #expect(moved.path == h.dir.path("lib/src").path)
        #expect(h.workspace.move(h.dir.path("a.txt"), into: h.dir.path("lib"), drawnFor: root) != nil)
        #expect(h.workspace.tabs.map(\.url.path) == ["lib/a.txt", "lib/src/b.txt", "c.txt"].map { h.dir.path($0).path })
        #expect(h.workspace.activeTab?.url.path == h.dir.path("lib/src/b.txt").path)
        #expect(try h.dir.entries() == ["c.txt", "lib"])
        try await drain { names(h.workspace.fileTree) == ["lib", "c.txt"] }
        // Saving the moved file does not bring the old one back
        let tab = try #require(h.workspace.activeTab)
        h.type("more ", in: tab)
        #expect(h.workspace.save(tab))
        #expect(try h.dir.read("lib/src/b.txt") == "more b\n")
        #expect(try h.dir.entries() == ["c.txt", "lib"])
    }

    /// A move must not replace an entry of the same name, go into itself, or reach out of the open folder
    @Test func aMoveThatCannotBeMadeChangesNothing() throws {
        let h = try Harness()
        let root = h.dir.url
        let tab = try h.open("a.txt", "mine\n")
        try h.dir.file("lib/a.txt", "theirs\n")
        try h.dir.file("src/inner/x.txt")
        let outside = try TempDir()
        try outside.file("precious.txt", "keep\n")
        try h.dir.link("escape", to: outside.url.path)

        #expect(h.workspace.move(h.dir.path("a.txt"), into: h.dir.path("lib"), drawnFor: root) == nil)
        #expect(h.workspace.move(h.dir.path("src"), into: h.dir.path("src/inner"), drawnFor: root) == nil)
        #expect(h.prompts.problems == [.nameTaken("a.txt"), .movedIntoItself("src")])
        // Where it is already, and onto itself: nothing to do, and nothing to report
        #expect(h.workspace.move(h.dir.path("a.txt"), into: root, drawnFor: root) == nil)
        #expect(h.workspace.move(h.dir.path("src"), into: h.dir.path("src"), drawnFor: root) == nil)
        // Out of the open folder through a link, into it from outside, and the open folder itself
        #expect(h.workspace.move(h.dir.path("a.txt"), into: h.dir.path("escape"), drawnFor: root) == nil)
        #expect(h.workspace.move(h.dir.path("escape/precious.txt"), into: root, drawnFor: root) == nil)
        #expect(h.workspace.move(root, into: h.dir.path("lib"), drawnFor: root) == nil)
        #expect(h.workspace.move(h.dir.path("a.txt"), into: h.dir.path("lib"), drawnFor: outside.url) == nil)
        #expect(h.prompts.problems.count == 2)

        #expect(try h.dir.read("a.txt") == "mine\n")
        #expect(try h.dir.read("lib/a.txt") == "theirs\n")
        #expect(try outside.entries() == ["precious.txt"])
        #expect(try h.dir.entries() == ["a.txt", "escape", "lib", "src"])
        #expect(h.workspace.tabs.first === tab)
    }

    @Test func movingAsksAboutUnsavedEditsAndCancelChangesNothing() throws {
        let h = try Harness()
        let root = h.dir.url
        let tab = try h.open("a.txt", "one\n")
        try h.dir.folder("lib")
        h.type("mine ", in: tab)
        h.prompts.saveAnswers = [.cancel]
        #expect(h.workspace.move(h.dir.path("a.txt"), into: h.dir.path("lib"), drawnFor: root) == nil)
        #expect(try h.dir.entries() == ["a.txt", "lib"])
        #expect(h.workspace.tabs.first === tab)
        h.prompts.saveAnswers = [.save]
        #expect(h.workspace.move(h.dir.path("a.txt"), into: h.dir.path("lib"), drawnFor: root) != nil)
        #expect(try h.dir.read("lib/a.txt") == "mine one\n")
    }

    /// While the question about unsaved edits is up, the folders can change under it. A folder that has
    /// become a link out of the open folder by then is not moved into, and nothing is renamed or thrown
    /// away through one.
    @Test func whatChangedWhileTheQuestionWasUpIsLookedAtAgain() throws {
        let h = try Harness()
        let root = h.dir.url
        let outside = try TempDir()
        try outside.file("sub/precious.txt", "keep\n")
        let tab = try h.open("a.txt", "one\n")
        try h.dir.folder("lib")
        h.type("mine ", in: tab)
        h.prompts.saveAnswers = [.discard]
        h.prompts.whileAsking = { [dir = h.dir] _ in
            try? FileManager.default.removeItem(at: dir.path("lib"))
            _ = try? dir.link("lib", to: outside.url.path)
        }
        #expect(h.workspace.move(h.dir.path("a.txt"), into: h.dir.path("lib"), drawnFor: root) == nil)
        #expect(try outside.entries() == ["sub"])
        #expect(try h.dir.entries() == ["a.txt", "lib"])

        // The folder of the entry itself became such a link
        let inner = try h.open("sub/b.txt", "two\n")
        h.type("mine ", in: inner)
        let swap: (Tab) -> Void = { [dir = h.dir] _ in
            try? FileManager.default.removeItem(at: dir.path("sub"))
            _ = try? dir.link("sub", to: outside.path("sub").path)
        }
        h.prompts.saveAnswers = [.discard]
        h.prompts.whileAsking = swap
        #expect(h.workspace.rename(h.dir.path("sub/b.txt"), to: "precious.txt", drawnFor: root) == nil)
        try FileManager.default.removeItem(at: h.dir.path("sub"))
        try h.dir.file("sub/precious.txt", "inside\n")
        let precious = h.workspace.open(h.dir.path("sub/precious.txt"))
        h.type("mine ", in: precious)
        h.prompts.saveAnswers = [.discard]
        h.prompts.whileAsking = swap
        #expect(!h.workspace.trash(h.dir.path("sub/precious.txt"), drawnFor: root))
        #expect(try outside.entries("sub") == ["precious.txt"])
        #expect(try outside.read("sub/precious.txt") == "keep\n")
        #expect(h.trash.taken.isEmpty)
    }

    /// Only what was picked up in this tree is dropped, once, and not after a switch of folders
    @Test func whatWasPickedUpInTheTreeIsPutDownOnce() throws {
        let h = try Harness()
        let root = h.dir.url
        try h.dir.file("a.txt")
        try h.dir.folder("lib")
        try h.dir.folder("other")
        let edit = h.workspace.treeEdit
        #expect(!edit.putDown(into: h.dir.path("lib"))) // nothing was picked up
        edit.pickUp(h.dir.path("a.txt"), drawnFor: root)
        #expect(edit.putDown(into: h.dir.path("lib")))
        #expect(!edit.putDown(into: h.dir.path("other")))
        #expect(try h.dir.entries("lib") == ["a.txt"])

        edit.pickUp(h.dir.path("lib/a.txt"), drawnFor: root)
        let elsewhere = try TempDir()
        h.workspace.openFolder(elsewhere.url)
        #expect(!edit.putDown(into: h.dir.path("other")))
        #expect(try h.dir.entries("lib") == ["a.txt"])
    }

    /// The field of one name asks late for its name to be used (it went away, or a click was seen), when the
    /// user is typing another name already. That other name is neither used nor closed.
    @Test func aLateRequestOfAnEarlierFieldLeavesTheNameThatIsTypedNow() throws {
        let h = try Harness()
        let root = h.dir.url
        try h.dir.file("a.txt")
        try h.dir.file("b.txt")
        let edit = h.workspace.treeEdit
        edit.begin(.rename, at: h.dir.path("a.txt"), drawnFor: root)
        let first = try #require(edit.draft)
        edit.text = "renamed-a.txt"
        edit.begin(.rename, at: h.dir.path("b.txt"), drawnFor: root)
        edit.commit(of: first, returningKeyboard: false)
        #expect(edit.draft?.kind == .rename && edit.draft?.target.path == h.dir.path("b.txt").path)
        #expect(edit.text == "b.txt")
        #expect(try h.dir.entries() == ["a.txt", "b.txt"])
        // Its own field's request is served
        edit.text = "renamed-b.txt"
        edit.commit(of: edit.draft)
        #expect(try h.dir.entries() == ["a.txt", "renamed-b.txt"])
    }

    @Test func givingUpOrTypingNothingChangesNothing() throws {
        let h = try Harness()
        let root = h.dir.url
        let edit = h.workspace.treeEdit
        edit.begin(.newFile, at: root, drawnFor: root)
        edit.text = "half"
        edit.cancel()
        edit.begin(.newFolder, at: root, drawnFor: root)
        edit.text = "   "
        edit.commit()
        // Committing twice (Return, then the field losing the keyboard) does it once
        edit.begin(.newFile, at: root, drawnFor: root)
        edit.text = "once.txt"
        edit.commit()
        edit.commit()
        #expect(try h.dir.entries() == ["once.txt"])
        #expect(h.prompts.problems.isEmpty)
        // A name that was being typed does not survive a switch of folders
        let other = try TempDir()
        edit.begin(.newFile, at: root, drawnFor: root)
        edit.text = "late.txt"
        h.workspace.openFolder(other.url)
        #expect(edit.draft == nil)
        edit.commit()
        #expect(try other.entries().isEmpty)
        #expect(try h.dir.entries() == ["once.txt"])
    }
}

/// Opening a file in the app the Mac has for it. What must not happen: another app shows a text that is older
/// than the user thinks, without a word, or edits are lost on the way.
@MainActor
@Suite struct WorkspaceDefaultAppTests {
    @Test func aFileOfTheTreeAndTheFileOfATabAreOpened() async throws {
        let h = try Harness()
        try h.dir.file("sheet.xlsx", "sheet")
        h.workspace.openInDefaultApp(h.dir.path("sheet.xlsx"), drawnFor: h.dir.url)
        try await drain { h.apps.opened.count == 1 }
        #expect(h.workspace.tabs.isEmpty) // it does not have to be open here
        let tab = try h.open("a.txt")
        h.workspace.openInDefaultApp(tab)
        try await drain { h.apps.opened.count == 2 }
        #expect(h.apps.opened == [h.dir.path("sheet.xlsx").path, h.dir.path("a.txt").path])
        #expect(h.prompts.askedBeforeOpening.isEmpty)
        #expect(h.prompts.problems.isEmpty)
    }

    /// The other app reads the disk
    @Test func editsAreSavedBeforeTheFileIsOpened() async throws {
        let h = try Harness()
        let tab = try h.open("a.txt", "one\n")
        let other = try h.open("b.txt")
        h.type("mine ", in: tab)
        h.prompts.openAnswers = [.save]
        // The question is about the tab the user sees then
        h.prompts.whileAsking = { #expect(h.workspace.activeTab === $0) }
        h.workspace.openInDefaultApp(h.dir.path("a.txt"), drawnFor: h.dir.url)
        try await drain { h.apps.opened.count == 1 }
        #expect(h.apps.contents == ["mine one\n"])
        #expect(!tab.isDirty)
        // Edits of another file are not asked about
        h.type("x", in: other)
        h.workspace.openInDefaultApp(tab)
        try await drain { h.apps.opened.count == 2 }
        #expect(h.prompts.askedBeforeOpening == ["a.txt"])
        #expect(other.isDirty)
    }

    @Test func withoutASaveTheEditsStayInTheTab() async throws {
        let h = try Harness()
        let tab = try h.open("a.txt", "one\n")
        h.type("mine ", in: tab)
        h.prompts.openAnswers = [.openAsOnDisk]
        h.workspace.openInDefaultApp(tab)
        try await drain { h.apps.opened.count == 1 }
        #expect(h.apps.contents == ["one\n"])
        #expect(tab.isDirty)
        #expect(tab.document?.storage.string == "mine one\n")
        #expect(h.workspace.tabs.first === tab)
    }

    @Test func nothingIsOpenedAfterACancelOrASaveThatWasNotMade() async throws {
        let h = try Harness()
        let tab = try h.open("a.txt", "one\n")
        h.type("mine ", in: tab)
        h.workspace.openInDefaultApp(tab) // cancelled
        #expect(try h.dir.read("a.txt") == "one\n")
        // The file changed on disk, and the user does not want to overwrite it
        try h.dir.file("a.txt", "theirs, and longer\n")
        h.prompts.openAnswers = [.save]
        h.workspace.openInDefaultApp(tab)
        #expect(h.prompts.askedToOverwrite == ["a.txt"])
        // Nobody to ask
        h.workspace.prompts = nil
        h.workspace.openInDefaultApp(tab)
        await drain()
        #expect(h.apps.opened.isEmpty)
        #expect(try h.dir.read("a.txt") == "theirs, and longer\n")
        #expect(tab.isDirty)
    }

    /// Reached through a link, the file is the one the tab shows, and its edits are asked about
    @Test func aLinkStandsForTheFileItLeadsTo() async throws {
        let h = try Harness()
        let tab = try h.open("target.txt", "one\n")
        try h.dir.link("link.txt", to: "target.txt")
        h.type("mine ", in: tab)
        h.prompts.openAnswers = [.save]
        h.workspace.openInDefaultApp(h.dir.path("link.txt"), drawnFor: h.dir.url)
        try await drain { h.apps.opened.count == 1 }
        #expect(h.prompts.askedBeforeOpening == ["target.txt"])
        #expect(h.apps.opened == [h.dir.path("target.txt").path])
        #expect(h.apps.contents == ["mine one\n"])
    }

    /// The tab was opened before its file became a link, or got another spelling: it is about the same file all
    /// the same, and its edits are asked about
    @Test func aTabIsFoundByWhereItsPathLeadsNow() async throws {
        let h = try Harness()
        let tab = try h.open("a.txt", "one\n")
        h.type("mine ", in: tab)
        try h.dir.file("b.txt", "one\n")
        try h.dir.link("a.txt", to: "b.txt")
        h.workspace.openInDefaultApp(h.dir.path("a.txt"), drawnFor: h.dir.url)
        h.workspace.openInDefaultApp(h.dir.path("b.txt"), drawnFor: h.dir.url)
        #expect(h.prompts.askedBeforeOpening == ["a.txt", "a.txt"])

        let spelled = try h.open("case.txt", "one\n")
        h.type("mine ", in: spelled)
        #expect(rename(h.dir.path("case.txt").path, h.dir.path("Case.txt").path) == 0)
        // Where the case of letters counts, the old name means nothing any more, and the tab's file is gone
        if FileManager.default.fileExists(atPath: h.dir.path("case.txt").path) {
            h.workspace.openInDefaultApp(h.dir.path("Case.txt"), drawnFor: h.dir.url)
            #expect(h.prompts.askedBeforeOpening == ["a.txt", "a.txt", "case.txt"])
        }
        await drain()
        #expect(h.apps.opened.isEmpty) // cancelled each time
    }

    /// The path leads elsewhere by the time the file would be opened: nothing is opened. It changes while the
    /// question is up, or after the last answer, when other work comes before the app is started.
    @Test func nothingIsOpenedWhenThePathCameToLeadElsewhere() async throws {
        for (atOnce, target) in [(true, "b.txt"), (false, "b.txt"), (false, "Fake.app")] {
            let h = try Harness()
            let a = try h.open("a.txt", "one\n"), b = try h.open("b.txt", "two\n")
            try h.dir.folder("Fake.app")
            h.type("mine ", in: a)
            h.type("mine ", in: b)
            h.prompts.openAnswers = [.openAsOnDisk]
            h.prompts.whileAsking = { [dir = h.dir] _ in
                if atOnce {
                    _ = try? dir.link("a.txt", to: target)
                } else {
                    Task { @MainActor in _ = try? dir.link("a.txt", to: target) }
                }
            }
            h.workspace.openInDefaultApp(a)
            await drain()
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: h.dir.path("a.txt").path) == target)
            #expect(h.prompts.askedBeforeOpening == ["a.txt"])
            #expect(h.apps.opened.isEmpty)
            #expect(a.isDirty && b.isDirty)
        }
    }

    /// Two tabs are about one file. The first goes away while the user is asked about the second: nothing is
    /// opened under the name that is gone.
    @Test func everyTabThatWasAskedAboutHasToBeThereInTheEnd() async throws {
        let h = try Harness()
        let a = try h.open("a.txt", "one\n"), b = try h.open("b.txt", "one\n")
        h.type("mine ", in: a)
        h.type("mine ", in: b)
        try h.dir.link("b.txt", to: "a.txt")
        h.prompts.openAnswers = [.openAsOnDisk, .openAsOnDisk]
        h.prompts.saveAnswers = [.discard]
        h.prompts.whileAsking = { [dir = h.dir, prompts = h.prompts] tab in
            guard tab === b else { return }
            prompts.whileAsking = nil
            #expect(h.workspace.rename(dir.path("a.txt"), to: "renamed.txt", drawnFor: dir.url) != nil)
        }
        h.workspace.openInDefaultApp(h.dir.path("a.txt"), drawnFor: h.dir.url)
        await drain()
        #expect(h.prompts.askedBeforeOpening == ["a.txt", "b.txt"])
        #expect(h.apps.opened.isEmpty)
        #expect(h.prompts.problems.isEmpty)
    }

    private enum Moment: CaseIterable { case whileAsked, whileAskedToOverwrite, whileSaving }

    /// A tab was asked about because its path led to the file that is to be opened. By the answer, by the
    /// answer to a question the save puts, or once the save has begun, it leads to another file: the edits do
    /// not go there, and what they were to be saved for is not opened without them.
    @Test func editsAreSavedOnlyToTheFileThatIsOpened() async throws {
        for moment in Moment.allCases {
            let duringTheSave = moment == .whileAskedToOverwrite
            let h = try Harness()
            let alias = try h.open("alias.txt", "one\n")
            h.type("mine ", in: alias)
            // With another content the save asks whether to overwrite
            let content = duringTheSave ? "theirs, and longer\n" : "one\n"
            try h.dir.file("asked.txt", content)
            try h.dir.file("different.txt", content)
            try h.dir.link("alias.txt", to: "asked.txt")
            let asked = h.workspace.open(h.dir.path("asked.txt"))
            #expect(asked !== alias)
            let change: @MainActor () -> Void = { [dir = h.dir] in _ = try? dir.link("alias.txt", to: "different.txt") }
            switch moment {
            case .whileAsked: h.prompts.whileAsking = { _ in change() }
            case .whileAskedToOverwrite: h.prompts.whileConfirming = change
            case .whileSaving:
                // A document tells its observers at the beginning of a save, after the workspace's last look
                h.prompts.whileAsking = { tab in
                    withObservationTracking { _ = tab.isDirty } onChange: { MainActor.assumeIsolated(change) }
                }
            }
            h.prompts.overwrite = true
            h.prompts.openAnswers = [.save]
            h.workspace.openInDefaultApp(asked)
            await drain()
            #expect(h.prompts.askedBeforeOpening == ["alias.txt"])
            #expect(h.prompts.askedToOverwrite.count == (duringTheSave ? 1 : 0))
            #expect(try h.dir.read("different.txt") == content)
            #expect(try h.dir.read("asked.txt") == content)
            #expect(alias.isDirty)
            #expect(h.apps.opened.isEmpty)
        }
    }

    /// Another folder takes the place of the file's folder. What the path leads to there is a link to nothing,
    /// or a file that only `realpath` finds and the kernel does not: neither is touched, and the edits stay.
    @Test(arguments: ["other", "file/../same"])
    func editsAreNotSavedIntoAFolderThatTookThePlace(destination: String) async throws {
        for saving in [false, true] {
            let h = try Harness()
            let tab = try h.open("current/a.txt", "one\n")
            h.type("mine ", in: tab)
            try h.dir.file("file")
            try h.dir.file("same/a.txt", "one\n")
            try h.dir.folder("other")
            let link = try h.dir.link("other/a.txt", to: "missing")
            let change: @MainActor () -> Void = { [dir = h.dir] in
                guard rename(dir.path("current").path, dir.path("old").path) == 0 else { return }
                _ = try? dir.link("current", to: destination)
            }
            h.prompts.whileAsking = { tab in
                guard saving else { return change() }
                withObservationTracking { _ = tab.isDirty } onChange: { MainActor.assumeIsolated(change) }
            }
            h.prompts.overwrite = true
            h.prompts.openAnswers = [.save]
            h.workspace.openInDefaultApp(tab)
            await drain()
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: h.dir.path("current").path) == destination)
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == "missing")
            #expect(try h.dir.read("old/a.txt") + h.dir.read("same/a.txt") == "one\none\n")
            #expect(tab.isDirty)
            #expect(h.apps.opened.isEmpty)
            #expect(h.prompts.askedToOverwrite.isEmpty)
        }
    }

    /// Where the path leads cannot be told: the reason is reported, and nobody is asked to save for nothing
    @Test func aPathThatLeadsNowhereForTheKernelIsReported() async throws {
        let h = try Harness()
        let tab = try h.open("way/a.txt", "one\n")
        h.type("mine ", in: tab)
        try h.dir.file("file")
        try h.dir.file("same/a.txt", "one\n")
        #expect(rename(h.dir.path("way").path, h.dir.path("old").path) == 0)
        try h.dir.link("way", to: "file/../same")
        h.prompts.openAnswers = [.save]
        h.workspace.openInDefaultApp(tab)
        await drain()
        #expect(try h.dir.read("same/a.txt") == "one\n")
        #expect(h.prompts.problems.count == 1)
        #expect(h.prompts.askedBeforeOpening.isEmpty)
        #expect(h.apps.opened.isEmpty)
        #expect(tab.isDirty)
    }

    /// The tab whose file was to be opened is renamed while the user is asked about another tab of that file:
    /// neither is saved nor opened
    @Test func nothingIsSavedForARequestThatIsGone() async throws {
        let h = try Harness()
        let alias = try h.open("alias.txt", "one\n")
        h.type("mine ", in: alias)
        try h.dir.file("asked.txt", "one\n")
        try h.dir.link("alias.txt", to: "asked.txt")
        let asked = h.workspace.open(h.dir.path("asked.txt"))
        h.prompts.openAnswers = [.save]
        h.prompts.whileAsking = { [dir = h.dir, prompts = h.prompts] _ in
            prompts.whileAsking = nil
            #expect(h.workspace.rename(dir.path("asked.txt"), to: "renamed.txt", drawnFor: dir.url) != nil)
        }
        h.workspace.openInDefaultApp(asked)
        await drain()
        #expect(try h.dir.entries() == ["alias.txt", "renamed.txt"])
        #expect(try h.dir.read("renamed.txt") == "one\n")
        #expect(alias.isDirty)
        #expect(h.apps.opened.isEmpty)
    }

    /// The tab, or the folder of the tree, is gone by the time the question is answered
    @Test func nothingIsOpenedForATabThatWentAwayWhileTheQuestionWasUp() async throws {
        for answer in [OpenChoice.save, .openAsOnDisk] {
            let h = try Harness()
            let other = try TempDir()
            let tab = try h.open("a.txt", "one\n")
            h.type("mine ", in: tab)
            h.prompts.openAnswers = [answer]
            h.prompts.saveAnswers = [.discard]
            h.prompts.whileAsking = { [prompts = h.prompts] _ in
                prompts.whileAsking = nil
                h.workspace.openFolder(other.url)
            }
            h.workspace.openInDefaultApp(h.dir.path("a.txt"), drawnFor: h.dir.url)
            await drain()
            #expect(h.workspace.tabs.isEmpty)
            #expect(h.apps.opened.isEmpty)
            #expect(try h.dir.read("a.txt") == "one\n")
        }
    }

    /// Gone from the disk, the file is made by the save, and then there is something to open
    @Test func aFileThatIsGoneIsMadeByTheSaveAndOpened() async throws {
        let h = try Harness()
        let tab = try h.open("a.txt", "one\n")
        h.type("mine ", in: tab)
        try FileManager.default.removeItem(at: h.dir.path("a.txt"))
        h.prompts.openAnswers = [.save]
        h.workspace.openInDefaultApp(tab)
        try await drain { h.apps.opened.count == 1 }
        #expect(h.apps.contents == ["mine one\n"])
    }

    /// A folder is not opened, nor one that a link leads to (an app is a folder too)
    @Test func aLinkToAFolderIsNotOpened() async throws {
        let h = try Harness()
        try h.dir.folder("Some.app")
        try h.dir.link("link", to: "Some.app")
        h.workspace.openInDefaultApp(h.dir.path("link"), drawnFor: h.dir.url)
        h.workspace.openInDefaultApp(h.dir.path("Some.app"), drawnFor: h.dir.url)
        await drain()
        #expect(h.apps.opened.isEmpty)
        #expect(h.prompts.problems.isEmpty)
    }

    @Test func whatIsNotThereAnyMoreOpensNothing() async throws {
        let h = try Harness()
        let tab = try h.open("a.txt")
        h.workspace.close(tab)
        h.workspace.openInDefaultApp(tab)
        // Asked for from a tree of another folder
        let other = try TempDir()
        h.workspace.openInDefaultApp(h.dir.path("a.txt"), drawnFor: other.url)
        await drain()
        #expect(h.apps.opened.isEmpty)
    }

    @Test func whyAFileWasNotOpenedIsReported() async throws {
        let h = try Harness()
        let tab = try h.open("a.txt")
        h.apps.failure = DefaultApp.Missing()
        h.workspace.openInDefaultApp(tab)
        try await drain { h.prompts.problems.count == 1 }
        h.apps.failure = CocoaError(.fileReadNoSuchFile)
        h.workspace.openInDefaultApp(tab)
        try await drain { h.prompts.problems.count == 2 }
        #expect(h.prompts.problems == [.noDefaultApp(name: "a.txt"),
                                       .fileOperationFailed(name: "a.txt", reason: CocoaError(.fileReadNoSuchFile).localizedDescription)])
    }

    /// As the system reports it (seen with a file of an unknown kind, and with one that was not there)
    @Test func thatNoAppIsSetIsToldApartFromOtherErrors() {
        func error(_ code: Int, status: Int) -> NSError {
            NSError(domain: NSCocoaErrorDomain, code: code,
                    userInfo: [NSUnderlyingErrorKey: NSError(domain: NSOSStatusErrorDomain, code: status)])
        }
        #expect(DefaultApp.isMissing(error(256, status: -10814)))
        #expect(!DefaultApp.isMissing(error(260, status: -43)))
        #expect(!DefaultApp.isMissing(NSError(domain: NSCocoaErrorDomain, code: -10814)))
    }
}

/// A dragged entry held over the arrow of a closed folder opens the folder
@MainActor
@Suite struct TreeEditHoldTests {
    @MainActor private final class Harness {
        let dir: TempDir
        let edit = TreeEdit()
        let waits = Gate<Void>()
        let root: FileNode

        init() throws {
            dir = try TempDir()
            try dir.file("a.txt")
            try dir.file("lib/inner/b.txt")
            try dir.folder("other")
            root = FileNode(url: dir.url, isDirectory: true)
            root.setExpanded(true)
            edit.sleep = { [waits] in if $0 == TreeEdit.openDelay { await waits.wait() } }
            edit.pickUp(dir.path("a.txt"), drawnFor: dir.url)
        }

        func node(_ name: String) throws -> FileNode {
            try #require(root.children?.first { $0.url.lastPathComponent == name })
        }
    }

    @Test func theFolderOpensWhenTheDragStaysOverItsArrow() async throws {
        let h = try Harness()
        let lib = try h.node("lib")
        // The row says where the drag is every time it moves: that is one wait
        h.edit.hold(overArrowOf: lib)
        h.edit.hold(overArrowOf: lib)
        try await drain { h.waits.arrivals == 1 }
        await drain()
        #expect(h.waits.arrivals == 1)
        #expect(!lib.isExpanded)
        h.waits.release(0)
        try await drain { lib.isExpanded }
        #expect(lib.children?.map(\.url.lastPathComponent) == ["inner"])
        // Still over the arrow, now of an open folder: it is not closed again, and nothing waits
        h.edit.hold(overArrowOf: lib)
        await drain()
        #expect(lib.isExpanded)
        #expect(h.waits.arrivals == 1)
    }

    @Test func aDragThatLeavesTheArrowBeforeTheWaitEndsOpensNothing() async throws {
        let h = try Harness()
        let lib = try h.node("lib")
        h.edit.hold(overArrowOf: lib)
        try await drain { h.waits.arrivals == 1 }
        h.edit.hold(overArrowOf: nil)
        h.waits.release(0)
        await drain()
        #expect(!lib.isExpanded)
    }

    @Test func onlyTheFolderTheDragIsOverNowOpens() async throws {
        let h = try Harness()
        let lib = try h.node("lib")
        let other = try h.node("other")
        h.edit.hold(overArrowOf: lib)
        try await drain { h.waits.arrivals == 1 }
        h.edit.hold(overArrowOf: other)
        try await drain { h.waits.arrivals == 2 }
        h.waits.release(0)
        h.waits.release(1)
        try await drain { other.isExpanded }
        await drain()
        #expect(!lib.isExpanded)
    }

    @Test func aDropOrASwitchOfFoldersEndsTheWait() async throws {
        let h = try Harness()
        let lib = try h.node("lib")
        h.edit.hold(overArrowOf: lib)
        try await drain { h.waits.arrivals == 1 }
        h.edit.putDown(into: h.dir.path("other"))
        h.waits.release(0)
        await drain()
        #expect(!lib.isExpanded)

        h.edit.pickUp(h.dir.path("a.txt"), drawnFor: h.dir.url)
        h.edit.hold(overArrowOf: lib)
        try await drain { h.waits.arrivals == 2 }
        h.edit.drop()
        h.waits.release(1)
        await drain()
        #expect(!lib.isExpanded)
    }

    /// A drag that is given up (Esc) may not tell the row that it left. The next drag starts afresh: brought
    /// to the same arrow, it is not taken for one that has been there all along.
    @Test func aNewDragOpensTheFolderThePreviousOneWasLeftOver() async throws {
        let h = try Harness()
        let lib = try h.node("lib")
        h.edit.hold(overArrowOf: lib)
        try await drain { h.waits.arrivals == 1 }
        h.waits.release(0)
        try await drain { lib.isExpanded }
        // Given up without a word, and the folder closed by hand
        lib.setExpanded(false)
        h.edit.pickUp(h.dir.path("a.txt"), drawnFor: h.dir.url)
        h.edit.hold(overArrowOf: lib)
        try await drain { h.waits.arrivals == 2 }
        h.waits.release(1)
        try await drain { lib.isExpanded }
    }

    @Test func nothingOpensWithoutADragOrForTheDraggedFolderItself() async throws {
        let h = try Harness()
        let lib = try h.node("lib")
        // A file has no arrow
        h.edit.hold(overArrowOf: try h.node("a.txt"))
        // The folder that is dragged cannot take anything
        h.edit.pickUp(lib.url, drawnFor: h.dir.url)
        h.edit.hold(overArrowOf: lib)
        // Nothing was picked up in this tree
        h.edit.drop()
        h.edit.hold(overArrowOf: lib)
        await drain()
        #expect(h.waits.arrivals == 0)
        #expect(!lib.isExpanded)
    }

    /// What the view lends the model, in the test's hands
    @MainActor private final class ScrollStub {
        var pointer: (at: CGPoint, in: CGSize)? = (CGPoint(x: 50, y: 200), CGSize(width: 240, height: 400))
        var isDragging = true
        var scrolled: [CGFloat] = []
        let ticks = Gate<Void>()

        func attach(to edit: TreeEdit) {
            edit.sleep = { [ticks] in if $0 == TreeEdit.scrollTick { await ticks.wait() } }
            edit.scroller = TreeEdit.Scroller(pointer: { [self] in pointer }, scroll: { [self] in scrolled.append($0) },
                                              isDragging: { [self] in isDragging })
        }
    }

    @Test func theListScrollsWhileTheDragIsHeldAtAnEdge() async throws {
        let h = try Harness()
        let stub = ScrollStub()
        stub.attach(to: h.edit)
        h.edit.pickUp(h.dir.path("a.txt"), drawnFor: h.dir.url)
        try await drain { stub.ticks.arrivals == 1 }
        // In the middle of the list nothing moves
        #expect(stub.scrolled.isEmpty)
        stub.pointer?.at.y = 400
        stub.ticks.release(0)
        try await drain { stub.ticks.arrivals == 2 }
        #expect(stub.scrolled.count == 1)
        #expect(abs(stub.scrolled[0] - 14.4) < 0.001)
        stub.pointer?.at.y = 0
        stub.ticks.release(1)
        try await drain { stub.ticks.arrivals == 3 }
        #expect(abs(stub.scrolled[1] + 14.4) < 0.001)
        // The list left the window: nothing to scroll, and the drag goes on
        stub.pointer = nil
        stub.ticks.release(2)
        try await drain { stub.ticks.arrivals == 4 }
        #expect(stub.scrolled.count == 2)
        // The button was let go without a drop (the drag was given up): that ends it
        stub.isDragging = false
        stub.ticks.release(3)
        await drain()
        #expect(stub.ticks.arrivals == 4)
    }

    @Test func aDropASwitchOfFoldersOrANewDragEndsTheScrolling() async throws {
        let h = try Harness()
        let stub = ScrollStub()
        stub.pointer?.at.y = 400
        stub.attach(to: h.edit)
        h.edit.pickUp(h.dir.path("a.txt"), drawnFor: h.dir.url)
        try await drain { stub.ticks.arrivals == 1 }
        h.edit.putDown(into: h.dir.path("other"))
        stub.ticks.release(0)
        await drain()
        #expect(stub.ticks.arrivals == 1)
        #expect(stub.scrolled.count == 1)

        h.edit.pickUp(h.dir.path("a.txt"), drawnFor: h.dir.url)
        try await drain { stub.ticks.arrivals == 2 }
        h.edit.drop()
        stub.ticks.release(1)
        await drain()
        #expect(stub.ticks.arrivals == 2)
        #expect(stub.scrolled.count == 2)

        // A second drag while the first never said that it ended: only the second goes on
        h.edit.pickUp(h.dir.path("a.txt"), drawnFor: h.dir.url)
        try await drain { stub.ticks.arrivals == 3 }
        h.edit.pickUp(h.dir.path("a.txt"), drawnFor: h.dir.url)
        try await drain { stub.ticks.arrivals == 4 }
        stub.ticks.release(2)
        await drain()
        #expect(stub.ticks.arrivals == 4)
        stub.ticks.release(3)
        try await drain { stub.ticks.arrivals == 5 }
    }

    @Test func theNearerTheEdgeTheFasterAndNothingAwayFromTheList() {
        let size = CGSize(width: 240, height: 400)
        func speed(_ x: CGFloat, _ y: CGFloat) -> CGFloat { TreeScroll.speed(at: CGPoint(x: x, y: y), in: size) }
        #expect(speed(50, 200) == 0)
        #expect(speed(50, 28) == 0)
        #expect(speed(50, 372) == 0)
        #expect(speed(50, 14) == -450)
        #expect(speed(50, 386) == 450)
        #expect(speed(50, 0) == -900)
        #expect(speed(50, 400) == 900)
        // A little beyond the edge still counts, at full speed; farther away the drag is somewhere else
        #expect(speed(50, -20) == -900)
        #expect(speed(50, 420) == 900)
        #expect(speed(50, -40) == 0)
        #expect(speed(50, 440) == 0)
        // To the side of the list (over the editor)
        #expect(speed(300, 400) == 0)
        #expect(speed(-5, 0) == 0)
        // A list too low to have a middle does not scroll at all
        #expect(TreeScroll.speed(at: CGPoint(x: 5, y: 2), in: CGSize(width: 240, height: 40)) == 0)
        #expect(abs(TreeScroll.seconds(TreeEdit.scrollTick) - 0.016) < 1e-9)
    }

    /// The arrow is small: a little to its left and right counts too, but not the name or another level's arrow
    @Test func theArrowOfARowIsFoundFromItsDepth() {
        // Depth 1 (the entries of the opened folder): the arrow is at 14...24
        #expect(TreeRow.isOverArrow(x: 0, depth: 1))
        #expect(TreeRow.isOverArrow(x: 19, depth: 1))
        #expect(TreeRow.isOverArrow(x: 28, depth: 1))
        #expect(!TreeRow.isOverArrow(x: 29, depth: 1))
        #expect(!TreeRow.isOverArrow(x: 60, depth: 1))
        // One level deeper it stands one indent to the right
        #expect(!TreeRow.isOverArrow(x: 11, depth: 2))
        #expect(TreeRow.isOverArrow(x: 31, depth: 2))
        #expect(!TreeRow.isOverArrow(x: 41, depth: 2))
    }
}
