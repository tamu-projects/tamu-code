import Foundation
import Observation
import TamuCore

/// One project: its folder, the tabs, and everything that has to follow them (the file watchers, the side
/// panels). The window can have several, of which it shows one; `Projects` keeps them. Menus, shortcuts and the
/// palette all act on the one in front, through `perform(_:)`.
///
/// It knows no views. Questions to the user go through `WorkspacePrompts`, the text view is reached through
/// `EditorBridge`, and the other projects through `WorkspaceHost`, so every path here can be driven by a test.
///
/// The paths on which a document goes away (closing a tab, closing all, closing the project, quitting) all go
/// through `askAboutUnsaved` and `settle`: unsaved edits are never dropped without the user saying so.
@MainActor
@Observable
final class Workspace: PaletteHost {
    static let recentLimit = 30

    let settings: AppSettings
    let keyBindings: KeyBindingStore
    let git = GitGraphModel()
    let search = SearchModel()
    let palette = PaletteModel()
    /// The diff that was opened from one of the git panels. There is at most one; it is not one of `tabs`.
    let diff = DiffModel()
    /// The name that is being typed into the file tree
    let treeEdit = TreeEdit()

    /// The other projects of the window. Without it this is the only one.
    @ObservationIgnored weak var host: (any WorkspaceHost)?
    @ObservationIgnored weak var prompts: (any WorkspacePrompts)?
    /// The one editor of the window, which shows a file of the project in front. A project behind has it let go
    /// of what it closes, and nothing else: see `frontEditor`.
    @ObservationIgnored weak var editor: (any EditorBridge)?
    @ObservationIgnored weak var viewers: (any ViewerBridge)?

    /// The window shows this project
    @ObservationIgnored private(set) var isInFront = true
    /// The user's setting: a project that is not in front follows the disk and git all the same
    @ObservationIgnored var staysUpToDateBehind = false {
        didSet {
            guard staysUpToDateBehind != oldValue else { return }
            if isInFront {
                // The count of changed files is on the project's tab from now on, with the sidebar hidden too
                if staysUpToDateBehind, !sidebarVisible { git.refreshChanges() }
            } else if staysUpToDateBehind {
                catchUp()
            } else {
                stopWatching()
            }
        }
    }
    /// Whether the project follows the disk and git now
    private var isFollowing: Bool { isInFront || staysUpToDateBehind }
    /// The editor, for whatever moves the keyboard, the cursor or the text in it
    private var frontEditor: (any EditorBridge)? { isInFront ? editor : nil }

    private(set) var rootURL: URL?
    /// Neither a folder nor a file is open
    var isBlank: Bool { rootURL == nil && tabs.isEmpty }
    private(set) var fileTree: FileNode?
    /// How far the file tree is scrolled down, noted by its view when that goes away
    @ObservationIgnored var treeScroll: CGFloat = 0
    private(set) var tabs: [Tab] = []
    private(set) var activeTab: Tab? { didSet { if activeTab !== oldValue { activeTabChanged() } } }
    /// The diff is what the main area shows, in place of the active tab (which stays the active one, to come
    /// back to)
    private(set) var showsDiff = false { didSet { if showsDiff != oldValue { handToEditor() } } }
    /// The tab the main area shows: the active one, unless the diff is in its place. Everything that acts on
    /// "the file in front of the user" asks this, not `activeTab`: a command must not reach a file that is
    /// hidden behind the diff.
    var shownTab: Tab? { showsDiff ? nil : activeTab }
    /// A viewer is in front of the user, not only kept for a tab behind
    var showsViewer: Bool { shownTab?.showsViewer ?? false }
    /// Recently activated files, relative to the folder, newest first
    private(set) var recentPaths: [String] = []
    var panel = SidePanel.explorer { didSet { if panel != oldValue { panelChanged() } } }
    var sidebarVisible = true { didSet { if sidebarVisible != oldValue { panelChanged(sidebarShown: sidebarVisible) } } }
    /// The files of the tabs that were closed, for "reopen closed tab"
    private var closedStack: [URL] = []

    @ObservationIgnored private var access = FileAccess()
    /// While the session is being restored it is not written: a half-restored state would replace it
    @ObservationIgnored private var restoring = false
    @ObservationIgnored private let environment: WorkspaceEnvironment
    @ObservationIgnored private var watcher: FileWatcher?
    /// Watchers for the documents the folder watcher does not cover, by tab
    @ObservationIgnored private var fileWatchers: [ObjectIdentifier: SingleFileWatcher] = [:]
    /// The turns of the automatic fetch for the open folder
    @ObservationIgnored private var fetching: Task<Void, Never>?
    @ObservationIgnored private var pendingEvents: [FileWatcher.Event] = []
    @ObservationIgnored private let folderEvents: KeyedThrottle<Int>
    @ObservationIgnored private let documentEvents: KeyedThrottle<Tab.ID>

    init(settings: AppSettings, keyBindings: KeyBindingStore, environment: WorkspaceEnvironment = .live) {
        self.settings = settings
        self.keyBindings = keyBindings
        self.environment = environment
        let sleep = environment.sleep
        folderEvents = KeyedThrottle(delay: .milliseconds(200)) { await sleep($0) }
        documentEvents = KeyedThrottle(delay: .milliseconds(200)) { await sleep($0) }
        if let read = environment.readRepository { git.load = read }
        if let read = environment.readChanges { git.loadChanges = read }
        git.pause = environment.sleep
        palette.host = self
        treeEdit.workspace = self
        treeEdit.sleep = environment.sleep
        git.onGitDirectoryChanged = { [weak self] in self?.configureWatcher() }
    }

    var language: AppLanguage { settings.language }

    // MARK: - The session

    /// What to come back to on the next launch
    var session: Session {
        var session = Session()
        session.rootPath = rootURL?.path
        session.openFiles = tabs.map(\.url.path)
        session.activeFile = activeTab?.url.path
        session.panel = panel.rawValue
        session.sidebarVisible = sidebarVisible
        session.recentFiles = recentPaths
        for tab in tabs where tab.isText { session.selections[tab.url.path] = tab.cursor }
        return session
    }

    /// Brings back a project as it was in the last session. Call once, on a new workspace. False, with nothing
    /// opened, when its folder cannot be read (it is gone, or something else is in its place).
    func restore(_ saved: Session) -> Bool {
        var session = saved
        restoring = true
        defer { restoring = false }
        panel = SidePanel(rawValue: session.panel ?? "") ?? .explorer
        sidebarVisible = session.sidebarVisible
        if let root = session.rootPath.map({ URL(fileURLWithPath: $0) }) {
            guard FilePath.canReadFolder(root) else { return false }
            setRoot(access.selectFolder(root))
        }
        recentPaths = session.recentFiles
        session.openFiles = session.openFiles.filter { FilePath.canRead(URL(fileURLWithPath: $0)) }
        // Real paths, as when a file is opened: a recorded path may have become a symbolic link since.
        // Each is resolved once: it takes 0.1 to 0.4 ms, most of what a tab costs that is not read.
        var locations: [String: DocumentLocation] = [:] // by the recorded path and by the real one
        for path in session.openFiles {
            let location = access.location(of: URL(fileURLWithPath: path))
            locations[path] = location
            locations[location.file.path] = location
        }
        let restored = session.restoredTabs { locations[$0]?.file.path ?? $0 }
        // Only the active one is read now (`activeTabChanged`)
        for saved in restored.tabs {
            guard let location = locations[saved.path] else { continue }
            openTab(at: access.open(location)).cursor = saved.selection
        }
        activeTab = tabs.first { $0.url.path == restored.active } ?? tabs.last
        return true
    }

    /// Something of the session changed
    private func saveSession() {
        if !restoring { host?.sessionChanged() }
    }

    // MARK: - In front and behind

    /// Another project is about to be shown. This one keeps its tabs with their edits and their undo history. It
    /// follows the disk and git no longer, unless the user wants that (`staysUpToDateBehind`).
    func goBehind() {
        guard isInFront else { return }
        // As when anything else is clicked. The name is used before the project changes: it may be asked about.
        let window = host
        treeEdit.commit(returningKeyboard: false)
        // Behind the question another project was shown, or this one went to another window, where it is in front
        guard isInFront, host === window else { return }
        if palette.isPresented { palette.dismiss() }
        editor?.captureState()
        isInFront = false
        git.graphWanted = false
        if !isFollowing { stopWatching() }
    }

    /// The window shows this project again
    func comeToFront() {
        guard !isInFront else { return }
        let wasFollowing = isFollowing
        isInFront = true
        git.graphWanted = isShown(.graph)
        guard wasFollowing else { return catchUp() }
        // The graph was not read behind, and the list is about more than the folder, which is all that is watched
        if isShown(.git) || isShown(.graph) { git.refresh() }
        if !showsDiff, let tab = activeTab { cameToFront(tab) }
    }

    /// Follows the disk and git again, after a time without: anything can have happened to them
    private func catchUp() {
        configureWatcher() // before anything is read, so that nothing is missed in between
        if let root = rootURL {
            fileTree?.reloadLoaded(in: [], under: [root.path])
            palette.invalidateIndex()
            git.refresh()
            searchAgainIfShown()
        }
        appBecameActive()
        indexChanged(delay: .zero)
    }

    private func stopWatching() {
        watcher?.stop()
        watcher = nil
        for watcher in fileWatchers.values { watcher.stop() }
        fileWatchers = [:]
        pendingEvents = []
        // What is still waiting to ask git does not ask any more, nor does a save that is made behind. (The editor
        // asks for the blame again when it shows the text.)
        git.dropPendingChanges()
        for tab in tabs {
            tab.document?.indexChanged(inFront: false, delay: .zero)
            tab.document?.setBlameWanted(false)
        }
    }

    /// The project was closed, after its tabs. What still runs for it (a read of the repository, a search, a
    /// switch of the branch) finds another folder when it ends, and is dropped.
    func shutDown() {
        stopWatching()
        fetching?.cancel()
        closeDiff()
        rootURL = nil
        fileTree = nil
        search.reset(root: nil)
        git.onGitDirectoryChanged = nil
        git.reload(root: nil)
    }

    /// Files have changed while the search panel shows results
    private func searchAgainIfShown() {
        guard isInFront, !search.query.isEmpty, sidebarVisible, panel == .search else { return }
        search.schedule(delay: .milliseconds(600))
    }

    // MARK: - Folder

    /// Opens a folder in this project, in place of the one it has. All tabs are closed first; returns false, and
    /// changes nothing, when the user cancelled that. (`Projects` calls it for a project that has nothing open;
    /// another folder is another project.)
    @discardableResult
    func openFolder(_ url: URL) -> Bool {
        // Nothing is touched before the unsaved edits are settled: selecting the folder forgets the files
        // that were opened on their own
        guard closeAll() else { return false }
        setRoot(access.selectFolder(url))
        recentPaths = []
        saveSession()
        return true
    }

    private func setRoot(_ url: URL) {
        rootURL = url
        let tree = FileNode(url: url, isDirectory: true)
        tree.setExpanded(true)
        fileTree = tree
        treeScroll = 0
        treeEdit.drop() // a name that was being typed belongs to the previous folder
        search.reset(root: url)
        palette.rootChanged()
        git.reload(root: url) // the git directory arrives later and re-arms the watcher then
        startFetching(url)
        closeDiff() // it belongs to the repository of the previous folder
        configureWatcher()
        syncFileWatchers()
    }

    // MARK: - Tabs

    /// Shows the file in a tab, opening one if there is none for it. `line` is one-based.
    @discardableResult
    func open(_ url: URL, line: Int? = nil, column: Int = 0, length: Int = 0) -> Tab {
        let tab = openTab(url)
        activate(tab)
        if let line, let document = tab.document, document.content == .text {
            // The line is in the text: a tab that shows its preview alone gets its editor back beside it
            if tab.mode == .preview { setMode(.split, of: tab) }
            if let frontEditor {
                frontEditor.reveal(document, line: line, column: column, length: length)
            } else {
                // No editor yet (it is made when a tab first shows it), or the project is not in front: the
                // editor goes there when it shows the document
                document.pendingReveal = (line, column, length)
            }
        }
        return tab
    }

    /// The tab for a file: the existing one, or a new one next to the active tab. A file has one tab, however
    /// it was reached (the real path identifies it). The file of a new one is not read yet.
    private func openTab(_ url: URL) -> Tab { openTab(at: access.open(url)) }

    private func openTab(at location: DocumentLocation) -> Tab {
        if let existing = tabs.first(where: { $0.url.path == location.file.path }) { return existing }
        let tab = Tab(location: location, environment: environment.document)
        if let active = activeTab, let index = tabs.firstIndex(where: { $0 === active }) {
            tabs.insert(tab, at: index + 1)
        } else {
            tabs.append(tab)
        }
        return tab
    }

    /// Another tab is the active one, by whatever way. Its file is read if this is the first time, so that
    /// the active tab of a text file always has its document; the tabs behind may not have theirs.
    private func activeTabChanged() {
        if let tab = activeTab {
            if tab.load() { syncFileWatcher(of: tab, justRead: true) } else { cameToFront(tab) }
        }
        handToEditor()
    }

    /// Has the editor hold the text that is in front of the user from now on, or none. Called wherever that
    /// changes: the views come round to it later, and until then a key would change the text from before.
    func handToEditor() {
        let tab = shownTab.flatMap { $0.showsEditor ? $0 : nil }
        frontEditor?.hold(tab?.document, wraps: tab.map(wrapsLines) ?? false)
    }

    /// The tab is in front of the user again: another tab was, or the diff. It is as the disk has it then,
    /// also when no watcher could tell (a file that was gone for a while, a link outside the folder that leads
    /// to another file in it). This tab alone is looked at, not every one: finding out where 50 files are
    /// takes 6 ms, at every switch.
    private func cameToFront(_ tab: Tab) {
        tab.document?.cameToFront()
        syncFileWatcher(of: tab)
        checkDisk(tab)
    }

    func activate(_ tab: Tab) {
        guard isOpen(tab) else { return }
        // Going to a tab leaves the diff (it stays open in the tab bar)
        let diffWasInFront = showsDiff
        showsDiff = false
        guard activeTab !== tab else {
            if diffWasInFront { cameToFront(tab) }
            return
        }
        editor?.captureState()
        activeTab = tab
        if let relative = tab.location.relativePath {
            recentPaths.removeAll { $0 == relative }
            recentPaths.insert(relative, at: 0)
            if recentPaths.count > Self.recentLimit { recentPaths.removeLast() }
        }
        saveSession()
    }

    private func isOpen(_ tab: Tab) -> Bool { tabs.contains { $0 === tab } }

    // MARK: - The diff

    /// Shows the diff of a file in the main area. `root` is the folder the clicked row was drawn for: after
    /// the folder was switched, the same path means another file, and nothing is shown.
    func showDiff(of file: ChangedFile, from source: GitChanges.Source, drawnFor root: URL) {
        guard rootURL == root, let top = git.topLevel else { return }
        if !showsDiff { editor?.captureState() }
        diff.show(DiffModel.Target(file: file, source: source, top: top))
        showsDiff = true
    }

    /// Back to the diff that is still open in the tab bar
    func activateDiff() {
        guard diff.target != nil, !showsDiff else { return }
        editor?.captureState()
        showsDiff = true
    }

    func closeDiff() {
        let wasInFront = showsDiff
        showsDiff = false
        diff.close()
        if wasInFront, let tab = activeTab { cameToFront(tab) }
    }

    /// Opens the file the diff is about, as it is on disk now, at the first line that changed. The line is counted in
    /// the version the diff shows: later changes can have moved it.
    func openFileOfDiff() {
        guard let target = diff.target else { return }
        var line: Int?
        if case .loaded(let diff) = diff.state { line = diff.firstChangedLine }
        openChangedFile(target.file, in: target.top, line: line)
    }

    /// Opens the file of a row in the git panels. `root` is the folder the row was drawn for, as in `showDiff`.
    func openChangedFile(_ file: ChangedFile, drawnFor root: URL) {
        guard rootURL == root, let top = git.topLevel else { return }
        openChangedFile(file, in: top, line: nil)
    }

    /// What git lists need not be a file on disk any more, and a submodule is a folder there
    private func openChangedFile(_ file: ChangedFile, in top: URL, line: Int?) {
        let url = top.appendingPathComponent(file.path)
        guard FilePath.canRead(url), !FilePath.isFolder(url) else {
            prompts?.report(.changedFileMissing(name: file.name))
            return
        }
        open(url, line: line)
    }

    /// Moves a tab to the place another one has (dragging it over that tab in the tab bar). The tabs between
    /// the two shift by one. Which tab is active does not change.
    func move(_ tab: Tab, toPlaceOf target: Tab) {
        guard tab !== target, let from = tabs.firstIndex(where: { $0 === tab }),
              let to = tabs.firstIndex(where: { $0 === target }) else { return }
        tabs.remove(at: from)
        tabs.insert(tab, at: to)
        saveSession()
    }

    /// Switches a text file between editor, preview and both side by side. The edits stay in every mode: all
    /// three show the same document. Back in the editor alone, the tab's viewer is given up.
    func setMode(_ mode: Tab.Mode, of tab: Tab) {
        guard isOpen(tab), tab.canPreview, tab.mode != mode else { return }
        tab.setMode(mode)
        if tab === shownTab { handToEditor() }
        if mode == .editor { viewers?.discardViewer(of: tab) }
    }

    /// Whether the editor wraps the long lines of a tab: what the user chose for the tab, or else the setting
    func wrapsLines(in tab: Tab) -> Bool {
        if let chosen = tab.wrapChoice { return chosen }
        return switch settings.lineWrap {
        case .text: tab.isProse
        case .always: true
        case .never: false
        }
    }

    /// What the web preview of a tab may do, from the settings and from what the user allowed for this tab
    func webPreviewPolicy(for tab: Tab) -> WebPreviewPolicy {
        WebPreviewPolicy(kind: tab.viewer ?? .html, scripts: settings.previewScripts,
                         allowedForThisPreview: tab.scriptsAllowed, network: settings.previewAllowsNetwork)
    }

    /// Whether the tab's preview has a button for its scripts: an HTML preview that is showing, while the
    /// setting leaves the choice to each preview
    func offersScriptButton(for tab: Tab) -> Bool {
        guard let kind = tab.viewer, tab.canPreview, tab.mode != .editor else { return false }
        return WebPreviewPolicy.offersScriptButton(kind: kind, scripts: settings.previewScripts)
    }

    /// Tabs that the user wants to close, as they were when that was said. What is opened later is not among them, and a
    /// file that Finder asks for later keeps its tab: nobody wanted to close that.
    struct Closing {
        fileprivate let tabs: [(tab: Tab, timesAskedFor: Int)]
        @MainActor fileprivate init(_ tabs: [Tab]) { self.tabs = tabs.map { ($0, $0.timesAskedFor) } }
    }
    /// Every tab there is now. To be taken before anything can put up a question.
    var closingAll: Closing { Closing(tabs) }

    /// Closes the tab after asking about unsaved edits. False when it stays, because the user cancelled for example.
    @discardableResult
    func close(_ tab: Tab) -> Bool { close(Closing([tab])) && !isOpen(tab) }

    /// Closes every tab, as `close(_: Closing)`
    @discardableResult
    func closeAll() -> Bool { close(closingAll) }

    /// False when it was given up, after one "cancel" or one failed save, and all of them stay. Otherwise those are left
    /// that Finder asked for meanwhile, which can be every one: look at `tabs` where that matters.
    func close(_ closing: Closing) -> Bool {
        guard resolveUnsaved(closing.tabs.map(\.tab)) else { return false }
        remove(closing.tabs.filter { $0.tab.timesAskedFor == $0.timesAskedFor }.map(\.tab))
        return true
    }

    /// Closes every tab without a question. Only for when the unsaved edits were settled together with those of
    /// others (`askAboutUnsaved`, `settle`): what is unsaved now is what the user does not want.
    func closeSettled() { remove(tabs) }

    /// The project moves to another window, which has an editor and viewers of its own. It is behind already.
    func leaveWindow() {
        for tab in tabs {
            viewers?.discardViewer(of: tab)
            if let document = tab.document { editor?.letGo(of: document) }
        }
    }

    /// Settles the unsaved edits of the tabs that are about to go away. Every question is asked before
    /// anything is saved, so a "cancel" leaves everything as it was. False when the tabs must stay: the user
    /// cancelled, a save failed, or there is nobody to ask.
    private func resolveUnsaved(_ candidates: [Tab]) -> Bool {
        let wasHeld = treeEdit.isHeld
        treeEdit.isHeld = true
        defer { treeEdit.isHeld = wasHeld }
        guard let answers = askAboutUnsaved(candidates) else { return false }
        return Self.settle(answers)
    }

    /// What the user said when unsaved edits were asked about, in one project or in several
    struct UnsavedAnswers {
        fileprivate var toSave: [ProjectSave] = []
        /// All that are about to go away, those there was nothing to ask about included
        fileprivate var leaving: [LeavingTab] = []
        /// `BranchSwitch.timesToldToWait` when the questions began
        fileprivate let timesToldToWait: Int

        /// It is over, one way or the other: a save that is not made by now is not tried again. The text of one that was
        /// asked for before is kept until git has ended, whether or not that is still to be made.
        @MainActor fileprivate func end() {
            for save in toSave where !save.project.isInWaitingList(save.tab) { save.tab.document?.askedSaveHasEnded() }
        }
    }

    /// A save and the project of its tab, which is where it is made
    @MainActor fileprivate struct ProjectSave {
        let project: Workspace
        var save: TabSave
        var tab: Tab { save.tab }
        /// The dialogs give other events a chance to run: a tab may be gone by the time its save is looked at
        var isOpen: Bool { project.isOpen(tab) }
        var mustWait: Bool { isOpen && project.waitsForSwitch(tab) }
        /// Nothing is left to be saved
        var isDone: Bool { !isOpen || project.isSaved(tab) }

        /// True when nothing is left to be saved
        @discardableResult func make() -> Bool { project.make(save) }
        /// The user sees the tab that a closing did not go on for: the last question was about another one, perhaps. The
        /// next time it is asked about.
        func show() { project.showForQuestion(tab) }
    }

    /// A tab that is about to go away, as it was when its turn came to be asked about
    @MainActor fileprivate struct LeavingTab {
        let project: Workspace
        let tab: Tab
        /// The `editVersion` of the text the user does not want to keep
        let discarded: Int?

        /// It can go. What there is to lose now was not there when it was looked at, unless it is what the user gave
        /// up: files change while the questions about others are up.
        var isSettled: Bool {
            guard project.isOpen(tab), project.isUnsettled(tab) else { return true }
            return discarded != nil && discarded == tab.document?.editVersion
        }
    }

    /// Whether anything is lost when the tab goes away without a question. (A file that is gone, without edits and
    /// without the user having asked to save it, is not asked about.)
    private func isUnsettled(_ tab: Tab) -> Bool {
        guard let document = tab.document, document.isDirty || document.isSaveOpen else { return false }
        // Finds out that edits were taken back, which the editor does with a delay
        _ = document.hasNothingToSave()
        // Without edits, a text that is to be saved follows the disk as it is now, or has lost its file
        if document.isSaveOpen { checkDisk(tab) }
        return (document.isDirty || document.isSaveOpen) && !document.hasNothingToSave()
    }
    var hasUnsettledTabs: Bool { tabs.contains(where: isUnsettled) }

    /// The first half of `resolveUnsaved`: the questions. Nothing is saved yet, so that other projects can be
    /// asked about as well before anything is: they add to the answers `soFar`. nil when the user cancelled, or
    /// when there is nobody to ask.
    func askAboutUnsaved(_ candidates: [Tab], soFar: UnsavedAnswers? = nil) -> UnsavedAnswers? {
        var answers = soFar ?? UnsavedAnswers(timesToldToWait: branchSwitch?.timesToldToWait ?? 0)
        for tab in candidates where isOpen(tab) {
            var discarded: Int?
            if isUnsettled(tab) {
                guard let prompts else { return nil }
                showForQuestion(tab)
                switch prompts.askToSave(tab) {
                case .cancel:
                    answers.end()
                    return nil
                case .save:
                    var save = TabSave(tab)
                    // It waits from now on, even if git should end behind the question about the next file
                    if waitsForSwitch(tab) { save.wait() }
                    answers.toSave.append(ProjectSave(project: self, save: save))
                case .discard:
                    // Whether or not the tab closes: this is the later word
                    forgetWaitingSave(of: tab)
                    tab.document?.askedSaveHasEnded()
                    discarded = tab.document?.editVersion
                }
            }
            answers.leaving.append(LeavingTab(project: self, tab: tab, discarded: discarded))
        }
        return answers
    }

    /// Shows what a question is about: the tab, in its project, in its window
    private func showForQuestion(_ tab: Tab) {
        host?.bringToFront(self)
        activate(tab)
    }

    /// The second half: the saves. False when one was not made, or when by now there is something to lose that nobody
    /// was asked about, and the tabs must stay.
    /// All projects that are asked about go through it together: a save that waits for git in one must not be the
    /// end of it before those of the next were noted.
    static func settle(_ answers: UnsavedAnswers) -> Bool {
        defer { answers.end() }
        let waiting = answers.toSave.filter(\.mustWait)
        func isAmong(_ saves: [ProjectSave], _ save: ProjectSave) -> Bool { saves.contains { $0.tab === save.tab } }
        // The user had asked to save these before, not only to close them
        let waitingBefore = waiting.filter { $0.project.isWaiting($0.tab) }
        for save in waiting { save.project.queueForSwitch(save.save) }
        for save in answers.toSave where save.isOpen && !isAmong(waiting, save) {
            guard save.make() else {
                save.show()
                return false
            }
        }
        // Whoever closes cannot wait for git. Without "now" the tabs stay, and are saved when git is done.
        // By now nothing may be left to ask: git can have ended, or "now" been the answer already, behind a
        // question about another file.
        // So can "wait", and that is not asked a second time.
        if let first = waiting.first(where: \.mustWait) {
            guard first.project.branchSwitch?.timesToldToWait == answers.timesToldToWait,
                  let due = first.project.askToSaveNow() else { return false }
            let closing = waiting.filter { !isAmong(waitingBefore, $0) }
            // Those that were waiting before are made first, whether or not the closing goes on. What becomes of
            // one stops it only when its tab was to be closed.
            for save in due where !isAmong(closing, save) { save.make() }
            guard areDone(waitingBefore) else { return false }
            for save in due where isAmong(closing, save) {
                guard save.make() else {
                    save.show()
                    return false
                }
            }
        }
        // What was dealt with behind a question and is not saved is not tried again: the user was asked about
        // it, or its file is gone
        guard areDone(waiting) else { return false }
        guard let left = answers.leaving.first(where: { !$0.isSettled }) else { return true }
        left.project.showForQuestion(left.tab) // as in `ProjectSave.show`
        return false
    }

    /// Whether nothing is left to be saved
    private static func areDone(_ saves: [ProjectSave]) -> Bool {
        guard let left = saves.first(where: { !$0.isDone }) else { return true }
        left.show()
        return false
    }

    private func remove(_ closing: [Tab]) {
        // Only what is still open: the dialogs gave other events a chance to run
        let closing = closing.filter(isOpen)
        guard !closing.isEmpty else { return }
        editor?.captureState()
        let activeIndex = activeTab.flatMap { active in tabs.firstIndex { $0 === active } }
        tabs.removeAll { tab in closing.contains { $0 === tab } }
        for tab in closing {
            closedStack.append(tab.url)
            access.close(tab.location)
            viewers?.discardViewer(of: tab)
            if let document = tab.document { editor?.letGo(of: document) }
            forgetWaitingSave(of: tab)
        }
        if let active = activeTab, !isOpen(active) {
            activeTab = tabs.isEmpty ? nil : tabs[min(activeIndex ?? 0, tabs.count - 1)]
        }
        syncFileWatchers()
        saveSession()
    }

    // MARK: - Files and folders of the tree

    /// Makes an empty file in a folder of the tree. nil when it was not made (the reason was reported).
    /// `root` is the folder the tree showed when the user asked: after a switch to another folder, nothing
    /// happens.
    @discardableResult
    func createFile(named name: String, in folder: URL, drawnFor root: URL) -> URL? {
        make(name, in: folder, drawnFor: root) { try FileOperations.createFile(named: name, in: folder) }
    }

    @discardableResult
    func createFolder(named name: String, in folder: URL, drawnFor root: URL) -> URL? {
        make(name, in: folder, drawnFor: root) { try FileOperations.createFolder(named: name, in: folder) }
    }

    private func make(_ name: String, in folder: URL, drawnFor root: URL, _ operation: () throws -> URL) -> URL? {
        guard mayChangeEntries(of: folder, drawnFor: root) else { return nil }
        do {
            let made = try operation()
            entriesChanged(in: folder)
            return made
        } catch {
            report(error, name: name)
            return nil
        }
    }

    /// Gives a file or folder of the tree another name. The tabs of the file, or of the files in the folder,
    /// would go on pointing at the old path, and saving one would make the old file again: their unsaved
    /// edits are settled first, and they are opened again at the new path, in the same places.
    /// nil when nothing was renamed (the user cancelled, or the reason was reported).
    @discardableResult
    func rename(_ item: URL, to name: String, drawnFor root: URL) -> URL? {
        let folder = item.deletingLastPathComponent()
        guard item.path != root.path, mayChangeEntries(of: folder, drawnFor: root) else { return nil }
        guard let newName = FileOperations.name(from: name) else {
            prompts?.report(.invalidName(name))
            return nil
        }
        guard newName != item.lastPathComponent else { return item }
        return relocate(item, reporting: newName, changing: [folder], drawnFor: root) {
            try FileOperations.rename(item, to: newName)
        }
    }

    /// Moves a file or folder of the tree into another folder of the tree (it was dragged there). The tabs
    /// follow as they do for a rename. nil when nothing was moved: it is in that folder already, the folder
    /// is the entry itself or lies inside it (reported), the user cancelled, or the reason was reported.
    @discardableResult
    func move(_ item: URL, into destination: URL, drawnFor root: URL) -> URL? {
        let folder = item.deletingLastPathComponent()
        guard item.path != root.path, mayChangeEntries(of: folder, drawnFor: root),
              mayChangeEntries(of: destination, drawnFor: root) else { return nil }
        // By the real paths: a folder reached through a link is the same folder
        let from = realPath(of: item), to = FilePath.canonical(destination).path
        guard to != FilePath.canonical(folder).path, to != from else { return nil }
        guard !FilePath.isBelow(to, from) else {
            prompts?.report(.movedIntoItself(item.lastPathComponent))
            return nil
        }
        return relocate(item, reporting: item.lastPathComponent, changing: [folder, destination], drawnFor: root) {
            try FileOperations.move(item, into: destination)
        }
    }

    /// What a rename and a move share: the unsaved edits of the tabs concerned are settled, the entry goes
    /// to its new path, and the tabs are opened again there. When the operation fails the tabs stay.
    private func relocate(_ item: URL, reporting name: String, changing folders: [URL], drawnFor root: URL,
                          _ operation: () throws -> URL) -> URL? {
        let old = realPath(of: item)
        guard resolveUnsaved(openTabs(at: old)) else { return nil }
        // The question gave other things a chance to happen: a folder may lead out of the open folder by now
        guard folders.allSatisfy({ mayChangeEntries(of: $0, drawnFor: root) }) else { return nil }
        do {
            let moved = try operation()
            reopen(openTabs(at: old), movedFrom: old, to: realPath(of: moved))
            for folder in folders { entriesChanged(in: folder) }
            return moved
        } catch {
            report(error, name: name)
            return nil
        }
    }

    /// Moves a file or folder of the tree to the Trash, after settling the unsaved edits of its tabs, which
    /// are closed. False when it stayed where it is.
    @discardableResult
    func trash(_ item: URL, drawnFor root: URL) -> Bool {
        let folder = item.deletingLastPathComponent()
        guard item.path != root.path, mayChangeEntries(of: folder, drawnFor: root) else { return false }
        let path = realPath(of: item)
        guard resolveUnsaved(openTabs(at: path)) else { return false }
        // The question gave other things a chance to happen: the folder may lead out of the open folder by now
        guard mayChangeEntries(of: folder, drawnFor: root) else { return false }
        do {
            try environment.trash(item)
        } catch {
            report(error, name: item.lastPathComponent)
            return false
        }
        forgetTabs(at: path)
        entriesChanged(in: folder)
        return true
    }

    /// Whether entries of this folder may be made, renamed or thrown away: only in the folder that is open,
    /// by the folder's real path. A link in the tree that leads out of the open folder is listed, but nothing
    /// is changed through it.
    private func mayChangeEntries(of folder: URL, drawnFor root: URL) -> Bool {
        guard let current = rootURL, current.path == root.path else { return false }
        let real = FilePath.canonical(folder)
        return real.path == current.path || FilePath.relative(real, to: current) != nil
    }

    /// The path a document of this entry has: the folder's links resolved, the entry's own name as it is.
    /// An entry that is a link is not followed: a file opened through it has the path it leads to, and
    /// renaming or throwing away the link does not move that file.
    private func realPath(of item: URL) -> String {
        FilePath.canonical(item.deletingLastPathComponent()).path + "/" + item.lastPathComponent
    }

    /// The open tabs of the file at the path, or of the files below it
    private func openTabs(at path: String) -> [Tab] {
        tabs.filter { $0.url.path == path || FilePath.isBelow($0.url.path, path) }
    }

    /// Closes the tabs of the file that is gone from the path, or of those that were below it, without leaving them to
    /// "reopen closed tab". Nor does it bring back one that was closed before: another file can be at that path later.
    private func forgetTabs(at path: String) {
        remove(openTabs(at: path))
        closedStack.removeAll { $0.path == path || FilePath.isBelow($0.path, path) }
    }

    /// Opens the tabs of renamed files again at their new paths, each where it was in the row
    private func reopen(_ moved: [Tab], movedFrom old: String, to new: String) {
        let places = moved.compactMap { tab -> (index: Int, path: String, active: Bool)? in
            guard let index = tabs.firstIndex(where: { $0 === tab }) else { return nil }
            return (index, new + String(tab.url.path.dropFirst(old.count)), tab === activeTab)
        }.sorted { $0.index < $1.index }
        let diffShown = showsDiff
        forgetTabs(at: old)
        guard !places.isEmpty else { return }
        for place in places {
            let tab = openTab(URL(fileURLWithPath: place.path))
            if let from = tabs.firstIndex(where: { $0 === tab }) {
                tabs.remove(at: from)
                tabs.insert(tab, at: min(place.index, tabs.count))
            }
            if place.active { activate(tab) }
        }
        if diffShown { activateDiff() }
        saveSession()
    }

    /// The tree, the file list of Quick Open and what git ignores follow through the same route as a change
    /// that the watcher reports
    private func entriesChanged(in folder: URL) {
        fileEvents([FileWatcher.Event(path: folder.path)])
    }

    private func report(_ error: Error, name: String) {
        switch error as? FileOperations.Failure {
        case .invalidName: prompts?.report(.invalidName(name))
        case .nameTaken: prompts?.report(.nameTaken(name))
        case .failed(let reason): prompts?.report(.fileOperationFailed(name: name, reason: reason))
        case nil: prompts?.report(.fileOperationFailed(name: name, reason: error.localizedDescription))
        }
    }

    /// A name was typed into the file tree, or given up: typing goes to the editor again
    func treeEditEnded() { frontEditor?.focus() }

    // MARK: - Other apps

    /// Opens a file of the tree in the app the Mac has for it. A link stands for the file it leads to, as it
    /// does when it is opened here. `root` is the folder the tree showed when the user asked: after a switch
    /// to another folder, nothing happens.
    func openInDefaultApp(_ item: URL, drawnFor root: URL) {
        openInDefaultApp(item) { self.rootURL?.path == root.path }
    }

    func openInDefaultApp(_ tab: Tab) {
        openInDefaultApp(tab.url) { self.isOpen(tab) }
    }

    /// The other app reads the disk and knows nothing of edits that are only in the editor: about those the
    /// user is asked first. Without a save the file is opened as it is on disk, and the edits stay in the tab.
    /// Tabs are told by where their paths lead now. A file can have become a link since its tab was opened, or
    /// got another spelling, and then two tabs can be about one file: each is asked about.
    ///
    /// It is one file from beginning to end, the one the path led to when the user asked. Each question gives
    /// other things a chance to happen, so whether all of this still holds (`stands`) is looked at wherever
    /// something is done about it: before a save, after every question the save puts, when a save that had to
    /// wait for git is made, and right before the app is started. When it does not hold, nothing more is saved
    /// or opened. The save itself is told the file as well, and goes to no other, however late the path changes.
    private func openInDefaultApp(_ item: URL, while isThere: @escaping () -> Bool) {
        guard isThere() else { return }
        let file: URL
        do {
            file = try FileReplacer.target(of: item)
        } catch {
            prompts?.report(.fileOperationFailed(name: item.lastPathComponent, reason: error.localizedDescription))
            return
        }
        var asked: [Tab] = []
        func leadsThere(_ url: URL) -> Bool { (try? FileReplacer.target(of: url))?.path == file.path }
        func stands() -> Bool {
            isThere() && leadsThere(item) && asked.allSatisfy { isOpen($0) && leadsThere($0.url) }
        }
        let purpose = SavePurpose(file: file, stands: stands)
        func unsettled() -> Tab? {
            tabs.first { tab in tab.isDirty && !asked.contains { $0 === tab } && leadsThere(tab.url) }
        }
        while let tab = unsettled() {
            guard let prompts else { return }
            asked.append(tab)
            showForQuestion(tab)
            let choice = prompts.askToSaveBeforeOpening(tab)
            guard choice != .cancel, stands() else { return }
            if choice == .save {
                // One that has to wait for git is the end of this: it is made later, and nothing is opened
                if waitsForSwitch(tab) {
                    save(tab, for: purpose)
                    return
                }
                guard write(TabSave(tab, for: purpose)), stands() else { return }
            }
        }
        let open = environment.openInDefaultApp, name = file.lastPathComponent
        Task {
            // Other work may have come before this. Between this look and the opening nothing does.
            guard stands(), unsettled() == nil, !FilePath.isFolder(file) else { return }
            do {
                try await open(file)
            } catch is DefaultApp.Missing {
                prompts?.report(.noDefaultApp(name: name))
            } catch {
                prompts?.report(.fileOperationFailed(name: name, reason: error.localizedDescription))
            }
        }
    }

    // MARK: - Saving

    /// Saves the tab's document. True when it is saved afterwards: not when the user was asked something and
    /// declined, nor when the save waits for git to end a switch of the branch (it is made then).
    @discardableResult
    func save(_ tab: Tab) -> Bool { save(tab, for: nil) }

    /// What a save is made for, when that is not the save itself: opening the file in another app. Such a save
    /// goes to `file` (`FileReplacer.target`) and to no other, and it is made only while `stands` says that what
    /// it is for still holds. The two go along with it wherever it has to wait.
    fileprivate struct SavePurpose {
        let file: URL
        let stands: @MainActor () -> Bool
    }

    /// One time the user asked for a save, and what has to hold for it to be made. It is written down when the
    /// user asks and stays as it is, however long the save takes and whatever else is asked for meanwhile: what
    /// one request allows is not good for another.
    fileprivate struct SaveRequest {
        /// `Document.loads` when it was asked for
        let loads: Int
        /// The tab said that the file is gone when the save was asked for: to make it again is what was asked
        let makesFile: Bool
        /// Where a file would have been made then (`FileReplacer.creationPlace`). nil when that could not be told.
        let place: URL?
        let purpose: SavePurpose?
        /// `Document.endedSaves` when it was asked for, or when the user last said "yes" to it
        var endedSaves: Int
        /// `Document.timesBegunAnew` when it was asked for
        let timesBegunAnew: Int
        /// It had to wait for git
        var hasWaited = false

        /// The user asks for it now
        @MainActor init(_ document: Document, for purpose: SavePurpose?) {
            loads = document.loads
            makesFile = document.deletedOnDisk
            place = FileReplacer.creationPlace(of: document.url)
            endedSaves = document.endedSaves
            timesBegunAnew = document.timesBegunAnew
            self.purpose = purpose
        }

        /// Not when the text was replaced with what is on disk since. What was to be saved is gone with that,
        /// given up by the user or without edits, and what was typed later nobody asked to save. Not when another
        /// save of the text has ended since either: that one was for all who had asked, and what became of it
        /// (it was made, the user declined, it failed) is not tried again. Nor when its edits were taken back and
        /// others made, or when what it was for does not hold any more.
        @MainActor func isWanted(in document: Document) -> Bool {
            document.loads == loads && document.endedSaves == endedSaves
                && document.timesBegunAnew == timesBegunAnew && purpose?.stands() ?? true
        }

        /// What it may do when there is no file to replace. A file that has gone is not made again by a save that
        /// waited, unless it was gone already when that was asked for: the other branch does not have it. And no
        /// save makes it in another place than it was then: another folder has taken the place of the file's.
        var creation: FileReplacer.Creation {
            guard makesFile || !hasWaited, let place else { return .never }
            return .only(place)
        }

        /// As the disk is now. When it cannot be made, the edits stay in the tab, which says that the file is gone,
        /// and the next save makes it. (The disk can change until the last moment: `creation` goes along with the
        /// save to where the file is written.)
        @MainActor func canBeMade(in document: Document) -> Bool {
            guard isWanted(in: document) else { return false }
            guard DiskStamp(document.url) == nil else { return true }
            // A path that leads nowhere fails when it is written to, and the user is told why
            return (try? FileReplacer.mayCreate(at: document.url, creation)) ?? true
        }
    }

    /// A save of a tab's document. It is made once for all of its requests, as long as there is one that can be.
    fileprivate struct TabSave {
        let tab: Tab
        var requests: [SaveRequest]

        /// The user asks for it now
        @MainActor init(_ tab: Tab, for purpose: SavePurpose? = nil) {
            self.tab = tab
            requests = tab.document.map { [SaveRequest($0, for: purpose)] } ?? []
            tab.document?.saveWasAskedFor()
        }

        /// It cannot be made before git has ended
        mutating func wait() {
            for i in requests.indices { requests[i].hasWaited = true }
        }

        /// The user said "yes" to a question about it: that is a later word than what became of another save of the
        /// text while the question was up
        @MainActor mutating func confirm() {
            guard let document = tab.document else { return }
            for i in requests.indices { requests[i].endedSaves = document.endedSaves }
        }

        @MainActor var isWanted: Bool {
            guard let document = tab.document else { return false }
            return requests.contains { $0.isWanted(in: document) }
        }
    }

    @discardableResult
    private func save(_ tab: Tab, for purpose: SavePurpose?) -> Bool {
        let save = TabSave(tab, for: purpose)
        guard waitsForSwitch(tab) else { return write(save) }
        queueForSwitch(save)
        askAboutWaitingSaves()
        return isSaved(tab)
    }

    func saveAll() {
        let saves = tabs.filter(\.isDirty).map { TabSave($0) }
        // First those that wait: a question about another one lets git's end arrive, which saves them
        let waiting = saves.map(\.tab).filter(waitsForSwitch)
        let timesToldToWait = branchSwitch?.timesToldToWait
        for save in saves where waiting.contains(where: { $0 === save.tab }) { queueForSwitch(save) }
        for save in saves where !waiting.contains(where: { $0 === save.tab }) { write(save) }
        // Not when "wait" was the answer already, behind a question about another file
        if !waiting.isEmpty, branchSwitch?.timesToldToWait == timesToldToWait { askAboutWaitingSaves() }
    }

    /// The disk holds the tab's text
    private func isSaved(_ tab: Tab) -> Bool { tab.document?.hasNothingToSave() ?? true }

    /// Writes the tab's document, asking when the file changed on disk or cannot take the text in its
    /// encoding. True when the document is saved afterwards.
    ///
    /// Every save comes through here, and again after each question. So this is where one that has to wait for
    /// a switch of the branch is held back, whatever was found before: the path may lead into the repository
    /// by now. And a tab that has gone by the answer is not saved: what became of its edits was settled when it
    /// went, and its file, renamed perhaps, would be made again under the old name.
    ///
    /// Which of the requests can still be made is looked at each time too, and one that cannot is out for good.
    /// The save goes on for those that are left. One without a `purpose` goes to the file the path leads to when
    /// it is written. Once the user declines or the save fails, it is over for all of them. What the user agrees
    /// to on the way holds for this save alone, and nothing of it is left when the save is not made.
    @discardableResult
    private func write(_ save: TabSave) -> Bool {
        var save = save
        let tab = save.tab
        /// The version on disk that the user agreed to lose, and the encoding they agreed to
        var found: DocumentFile.FoundVersion?, encoding: TextEncoding?
        // Every turn but the last ends with a question that was answered with "yes", or a request that is out
        while isOpen(tab) {
            guard let document = tab.document else { return true }
            save.requests.removeAll { !$0.isWanted(in: document) }
            if waitsForSwitch(tab) {
                queueForSwitch(save)
                return false
            }
            // The edits were taken back, and the disk holds the text. The save is over, with all that were asked for:
            // what is typed later is another text. But git can still change the file, so this one is kept until then.
            if document.isSaveOpen, isHeldBySwitch(tab) {
                forgetWaitingSave(of: tab)
                document.keepForSwitch()
                document.endedSaves += 1
                return true
            }
            // The save that was waiting is this one now. What is typed after it is saved when that is asked for.
            save.requests += forgetWaitingSave(of: tab)
            // Looked at right here: a question about another file can have come before this save, and git can have
            // done its work before its end is heard of
            if save.requests.contains(where: \.hasWaited) { checkDisk(tab) }
            save.requests.removeAll { !$0.canBeMade(in: document) }
            // One that is meant for one file goes first: however late the path changes, it writes to no other
            guard let request = save.requests.first(where: { $0.purpose != nil }) ?? save.requests.first else {
                checkDisk(tab) // when the file is gone, the tab says so
                document.askedSaveHasEnded()
                return isSaved(tab)
            }
            do {
                try document.save(overwriting: found, in: encoding, onlyAt: request.purpose?.file, creation: request.creation)
                document.endedSaves += 1
                // Behind, a save that had waited: the markers are made when the project is shown again
                if isInFront { document.scheduleDiff(delay: .zero) }
                return true
            } catch {
                var goesOn = false
                switch error {
                case .unencodable:
                    showForQuestion(tab)
                    goesOn = prompts?.confirmSaveAsUTF8(tab) == true
                    encoding = .utf8
                case .conflict(let version):
                    // Not when the path came to lead elsewhere: there is nothing to overwrite then
                    guard request.canBeMade(in: document) else { continue }
                    showForQuestion(tab)
                    goesOn = prompts?.confirmOverwrite(tab) == true
                    found = version
                case .notText:
                    break
                case .write(let underlying):
                    prompts?.report(.saveFailed(name: tab.name, reason: underlying.localizedDescription))
                }
                guard goesOn else {
                    document.askedSaveHasEnded()
                    document.endedSaves += 1
                    return false
                }
                save.confirm()
            }
        }
        return false
    }

    /// The banner's "reload": replaces the edits with what is on disk, which the user asked for by pressing it
    func reload(_ tab: Tab) {
        guard let document = tab.document, !document.reloadFromDisk() else { return }
        prompts?.report(.reloadFailed(name: tab.name))
    }

    // MARK: - Changes on disk

    /// (Re)starts the folder watcher: the folder, plus the git directory when it lies outside the folder
    private func configureWatcher() {
        watcher?.stop()
        watcher = nil
        // Also asked for when a read of the repository ends, by which time the project may be behind
        guard environment.watchesFiles, isFollowing, let root = rootURL else { return }
        var paths = [root.path]
        if let gitDirectory = git.gitDirectory, FilePath.relative(URL(fileURLWithPath: gitDirectory), to: root) == nil {
            paths.append(gitDirectory)
        }
        watcher = FileWatcher(paths: paths) { [weak self] in self?.fileEvents($0) }
    }

    /// Events from the folder watcher. They are collected for a moment and handled as one batch.
    func fileEvents(_ events: [FileWatcher.Event]) {
        pendingEvents += events
        folderEvents.schedule(0) { [weak self] in self?.processPendingEvents() }
    }

    private func processPendingEvents() {
        let events = pendingEvents
        pendingEvents = []
        let changes = FileChanges(events, root: rootURL?.path, gitDirectory: git.gitDirectory)
        if changes.gitChanged {
            git.refresh()
            indexChanged(delay: .milliseconds(100))
        }
        guard changes.touchesWorkTree else { return }
        // What comes and goes inside a folder git ignores is ignored too: it changes nothing git would say.
        // (A build writing into an ignored folder that is open in the tree would start git again and again.)
        let ignored = git.ignored
        let listingChanged = fileTree?.reloadLoaded(in: changes.folders, under: changes.rescan) { folder in
            !ignored.contains { folder == $0 || FilePath.isBelow(folder, $0) }
        } ?? false
        // Files changed but the git directory did not. The list of changed files is old. The whole look at
        // the repository runs again only while its panel shows the list, or when what git ignores may be old:
        // an entry came or went in a folder the tree shows that is not itself ignored, or an ignore file was
        // written. A file that was saved asks for the list alone (one `git status`), for the count on the
        // panel's icon or on the project's tab: only while one of them shows it, and not for what changes
        // inside the git directory or inside a folder git ignores (a build would start git again and again).
        let ignoreRulesChanged = changes.folders.contains { $0.hasSuffix("/.gitignore") }
        if !changes.gitChanged {
            if isShown(.git) || listingChanged || ignoreRulesChanged {
                git.refresh()
            } else if showsChangeCount, events.contains(where: { countsAsChange($0.path, ignored) }) {
                git.refreshChanges()
            }
        }
        palette.invalidateIndex()
        // A document's path may have become a link that leads out of the folder
        syncFileWatchers()
        for tab in tabs { checkDisk(tab) }
        searchAgainIfShown()
    }

    /// Sees to it that every open file is watched, and none that was closed. Called whenever how they are
    /// watched can have changed for more than one: a tab closes, the folder changes, folder events arrive, the
    /// app comes to the front. (For a tab that comes to the front: `syncFileWatcher(of:)`.)
    private func syncFileWatchers() {
        let open = Set(tabs.map(ObjectIdentifier.init))
        for (id, watcher) in fileWatchers where !open.contains(id) {
            watcher.stop()
            fileWatchers[id] = nil
        }
        for tab in tabs { syncFileWatcher(of: tab) }
    }

    /// Gives the file of a tab a watcher of its own when the folder's watcher does not cover it, and takes that
    /// away when it does.
    ///
    /// Whatever changes in how a file is watched (it gets a watcher, the watcher is set on another file, the
    /// folder's watcher takes over) counts as an event of that file: it may have changed while the old watch
    /// could not tell, and what that still had to say is lost with it. So may a text that was read this moment
    /// (`justRead`), whoever watches it: one that begins after the reading knows nothing of what happened in
    /// between, and the folder's says nothing when a link to a file in the folder took the place of this one.
    private func syncFileWatcher(of tab: Tab, justRead: Bool = false) {
        guard environment.watchesFiles, isFollowing, tab.document != nil || !tab.isText else { return }
        let id = ObjectIdentifier(tab), existing = fileWatchers[id], changed: Bool
        if SingleFileWatcher.isNeeded(for: tab.url, root: rootURL) {
            if let existing {
                changed = existing.refresh()
            } else {
                fileWatchers[id] = SingleFileWatcher(path: tab.url.path) { [weak self, weak tab] in
                    if let self, let tab { self.fileEvent(tab) }
                }
                changed = true
            }
        } else {
            existing?.stop()
            fileWatchers[id] = nil
            changed = existing != nil
        }
        if changed || justRead { fileEvent(tab) }
    }

    /// An event for one document. Events in quick succession (a write in progress) are folded per document.
    private func fileEvent(_ tab: Tab) {
        // Not by the object's address: a tab that is opened after another was closed can get the same one, and
        // its event would be folded into what still waits for the closed tab, which does nothing any more
        documentEvents.schedule(tab.id) { [weak self, weak tab] in
            // The project may have been left since: everything is looked at when it is shown again
            guard let self, let tab, self.isFollowing, self.isOpen(tab) else { return }
            // A file that was gone when the event came may be back: nothing watches it until this is asked
            self.fileWatchers[ObjectIdentifier(tab)]?.refresh()
            self.checkDisk(tab)
        }
    }

    /// Whether the user sees the tab, or would without the diff in front of it. Not when the project is behind.
    private func isInFront(_ tab: Tab) -> Bool { isInFront && tab === activeTab }

    /// Every look of an open tab at the disk goes through here: git is asked about the file that changed only
    /// for the tab in front (`indexChanged`)
    private func checkDisk(_ tab: Tab) {
        tab.document?.checkDisk(inFront: isInFront(tab))
        tab.checkFile()
    }

    /// The app came to the front. Changes the watchers could not report are picked up here: a file that was
    /// deleted and created again, a place that cannot be watched, dropped events.
    /// A project behind that follows nothing does this when it is shown again (`catchUp`).
    func appBecameActive() {
        guard isFollowing else { return }
        syncFileWatchers()
        for tab in tabs { checkDisk(tab) }
        if !git.gitAvailable { recheckGit() }
    }

    /// Looks for git again; when it has been installed meanwhile, everything that depends on it is refreshed
    private func recheckGit() {
        let relocate = environment.relocateGit
        Task { [weak self] in
            guard await relocate(), let self else { return }
            self.gitPermissionsChanged()
        }
    }

    /// The user has read what this repository could do, and lets git run in it
    func allowGit(_ question: GitPermissions.Question) {
        let allow = environment.allowGit, host = host
        Task { [weak self] in
            await allow(question)
            // Also when it was not allowed, because something else is there by now: that is shown then
            if let host { host.gitPermissionsChanged() } else { self?.gitPermissionsChanged() }
        }
    }

    /// git may be run where it was not, or the other way round: everything that depends on it is read again. A
    /// project behind does this when it is shown again (`catchUp`).
    func gitPermissionsChanged() {
        // Which files are searched is another matter with git than without. Not left to when the panel is shown: that
        // does not search again.
        search.reset(root: rootURL)
        guard isFollowing else { return }
        git.refresh()
        palette.invalidateIndex()
        indexChanged(delay: .zero)
    }

    /// The version of the files in the git index may be another one. git is asked for the active tab's file
    /// now, and for those behind it when they come to the front: once for a commit, not once for every tab.
    private func indexChanged(delay: Duration) {
        for tab in tabs { tab.document?.indexChanged(inFront: isInFront(tab), delay: delay) }
    }

    // MARK: - Commands

    /// Whether the command is available at all (what a menu item shows)
    func isEnabled(_ id: CommandID) -> Bool {
        switch id {
        case .save: return shownTab?.document?.content == .text
        case .saveAll: return tabs.contains { $0.isDirty }
        case .closeTab: return showsDiff || activeTab != nil
        case .closeAllTabs, .nextTab, .previousTab: return !tabs.isEmpty
        case .reopenClosedTab: return !closedStack.isEmpty
        case .closeProject: return !isBlank
        case .nextProject, .previousProject: return host?.hasSeveralProjects == true
        case .quickOpen, .showSearch, .refreshGit: return rootURL != nil
        case .togglePreview, .toggleSplitPreview: return shownTab?.canPreview == true
        case .togglePreviewScripts: return shownTab.map(offersScriptButton) ?? false
        default: return id.needsEditor ? shownTab?.showsEditor == true : true
        }
    }

    /// Whether the command would run now. Commands that change the text at the cursor also need the editor
    /// to have the focus: a menu shortcut must not edit the document behind a search field.
    func canPerform(_ id: CommandID) -> Bool {
        isEnabled(id) && (!id.actsOnEditorFocus || frontEditor?.hasFocus == true)
    }

    // MARK: - Branches and fetching

    /// A switch that git is making now, and the saves that wait for its end. git may write a file after a
    /// save did, and the document, which counts as saved, would follow the disk: what was saved would be
    /// gone without a word.
    ///
    /// There is one at a time in the app, and it is the same for all projects: the user is asked once whether to
    /// wait, and the answer goes for every save that waits.
    @MainActor
    final class BranchSwitch {
        let branch: String
        /// The top folder of the repository, below which git writes; nil when it is not known
        let top: URL?
        /// It has taken `switchPatience`. A switch has no limit (a hook may wait, and ending git half way
        /// would leave the files in between), so from now on the user can save without waiting.
        fileprivate var isLong = false
        /// The user is being asked whether to save without waiting
        fileprivate var isAsking = false
        /// The user chose that. It holds until this switch has ended.
        fileprivate var savesNow = false
        /// How often the user chose to wait. That holds for what was being asked for then; the next save asks again.
        fileprivate var timesToldToWait = 0
        /// One for each tab. What is typed while it waits is saved with it.
        fileprivate var waiting: [ProjectSave] = []

        fileprivate init(branch: String, top: URL?) {
            self.branch = branch
            self.top = top
        }
    }

    private var branchSwitch: BranchSwitch?
    var isSwitchingBranch: Bool { branchSwitch != nil }

    /// How long a switch takes before a save that waits for it asks whether to go on waiting
    nonisolated static let switchPatience = Duration.seconds(10)

    /// Switches the repository to another branch. git changes the files of the work tree, and knows nothing
    /// of edits that are only in the editor: with any unsaved edit nothing is switched, and the user is told
    /// to save first. Nothing is forced; what git refuses is reported with its own words.
    /// git always switches the whole repository. When the open folder is only a part of it, files the user
    /// does not see change as well, and that is asked first.
    func switchBranch(_ branch: Branch, drawnFor root: URL) {
        guard maySwitch(to: branch, drawnFor: root) else { return }
        let top = git.topLevel.map(FilePath.canonical)
        if let top, top.path != root.path {
            guard prompts?.confirmSwitch(of: top.lastPathComponent, to: branch.localName) == true,
                  // The question gave other things a chance to happen
                  maySwitch(to: branch, drawnFor: root) else { return }
        }
        // Every project hears of it, not only this one: another can have files of the same repository open. The
        // host is held on to, so that they hear of the end as well when this project was closed by then.
        let host = host
        let tellAll: @MainActor (SwitchNews) -> Void = { [weak self] news in
            if let host { host.tellAll(news) } else { self?.hear(news) }
        }
        tellAll(.began(BranchSwitch(branch: branch.localName, top: top)))
        let run = environment.switchBranch, pause = environment.switchPause
        let patience = Task {
            await pause(Self.switchPatience)
            if !Task.isCancelled { tellAll(.takesLong) }
        }
        Task { [weak self] in
            // The folder may have come to be in another repository since: only the one that was asked about is
            // switched. When its top is not known nothing was asked, which is right for the open folder alone.
            let failure = await run(root, branch, top ?? root)
            patience.cancel()
            tellAll(.ended)
            // The folder was switched or the project closed meanwhile: its repository is not this one's business
            // any more
            guard let self, self.rootURL == root else { return }
            switch failure {
            case .refused(let reason): self.prompts?.report(.branchSwitchFailed(branch: branch.localName, reason: reason))
            case .otherRepository: self.prompts?.report(.otherRepositoryAtSwitch(branch: branch.localName))
            case .notAllowed: self.prompts?.report(.gitNotAllowedAtSwitch(branch: branch.localName))
            case nil: break
            }
            // The watchers tell of the changed files and of the git directory; where there is none (a git
            // directory that is not watched yet), the branch would stay the old one on screen. A project that is
            // behind by now reads all that when it is shown again.
            if self.isFollowing { self.git.refresh() }
        }
    }

    /// Something about a switch of the branch, in this project or in another one
    func hear(_ news: SwitchNews) {
        switch news {
        case .began(let new):
            branchSwitch = new
        case .takesLong:
            // The first project that hears of it asks for all
            guard let branchSwitch, !branchSwitch.isLong else { return }
            branchSwitch.isLong = true
            askAboutWaitingSaves()
        case .ended:
            // Those of the other projects are made when they hear of it
            let waiting = branchSwitch?.waiting.filter { $0.project === self } ?? []
            branchSwitch?.waiting.removeAll { $0.project === self }
            branchSwitch = nil
            // git changed files, and may have although it says it failed (a hook that fails after the
            // files were written). The documents are looked at now, not when a watcher gets round to it:
            // an edit made while git ran must meet a file that is known to be another one.
            for tab in tabs {
                checkDisk(tab)
                tab.document?.switchHasEnded()
            }
            for save in waiting { save.make() }
        }
    }

    private func maySwitch(to branch: Branch, drawnFor root: URL) -> Bool {
        guard rootURL == root, !isSwitchingBranch, !branch.isCurrent else { return false }
        guard !tabs.contains(where: \.isDirty) else {
            prompts?.report(.unsavedEditsBeforeSwitch(branch: branch.localName))
            return false
        }
        if let other = host?.projectWithUnsavedEdits(in: git.topLevel.map(FilePath.canonical), besides: self) {
            prompts?.report(.unsavedEditsInOtherProject(branch: branch.localName, project: other))
            return false
        }
        return true
    }

    /// Whether git could change a file with unsaved edits when it switches the repository with this top folder
    func hasUnsavedEdits(in top: URL?) -> Bool { tabs.contains { $0.isDirty && mayLie($0, below: top) } }

    /// Where a save would write now decides, not only where the file was when it was opened: a link may have
    /// taken its place, or that of a folder on the way. Not to know where is no reason to go ahead.
    private func mayLie(_ tab: Tab, below top: URL?) -> Bool {
        guard let top, let place = FileReplacer.place(of: tab.url) else { return true }
        return [tab.url, place].contains { FilePath.isBelow($0.path, top.path) }
    }

    /// A save of this tab would write a file that git may be about to write as well, and the user has not said
    /// to save all the same
    private func waitsForSwitch(_ tab: Tab) -> Bool { !isSaved(tab) && isHeldBySwitch(tab) }

    private func isHeldBySwitch(_ tab: Tab) -> Bool {
        guard let branchSwitch, !branchSwitch.savesNow else { return false }
        return mayLie(tab, below: branchSwitch.top)
    }

    /// The save waits together with what the user asked for before: which of it can be made is seen when git has ended
    private func queueForSwitch(_ save: TabSave) {
        var save = save
        save.requests = forgetWaitingSave(of: save.tab) + save.requests
        save.wait()
        branchSwitch?.waiting.append(ProjectSave(project: self, save: save))
    }

    private func isInWaitingList(_ tab: Tab) -> Bool { branchSwitch?.waiting.contains { $0.tab === tab } == true }

    private func isWaiting(_ tab: Tab) -> Bool {
        branchSwitch?.waiting.contains { $0.tab === tab && $0.save.isWanted } == true
    }

    /// The save of this tab does not wait any more. Returns its requests, for a save that is made in its place.
    @discardableResult
    private func forgetWaitingSave(of tab: Tab) -> [SaveRequest] {
        guard let i = branchSwitch?.waiting.firstIndex(where: { $0.tab === tab }) else { return [] }
        return branchSwitch?.waiting.remove(at: i).save.requests ?? []
    }

    /// Makes a save that waited. True when nothing is left to be saved.
    @discardableResult
    private func make(_ save: TabSave) -> Bool { write(save) || !isOpen(save.tab) }

    /// Asks whether to save although git has not ended. After a "yes" nothing waits any more until this switch
    /// has ended, and the saves that did, in whatever project, are handed over, to be made once by the caller,
    /// whatever comes of each. nil when they go on waiting. Empty when git ended behind the question: they were
    /// dealt with then.
    private func askToSaveNow() -> [ProjectSave]? {
        guard let asked = branchSwitch else { return [] }
        asked.isAsking = true
        let now = prompts?.confirmSaveDuringSwitch(to: asked.branch) == true
        asked.isAsking = false
        guard now else {
            asked.timesToldToWait += 1
            return nil
        }
        guard branchSwitch === asked else { return [] }
        asked.savesNow = true
        defer { asked.waiting = [] }
        return asked.waiting
    }

    /// Once the switch has taken long, the saves that wait for it can be made now
    private func askAboutWaitingSaves() {
        guard let branchSwitch, branchSwitch.isLong, !branchSwitch.isAsking,
              branchSwitch.waiting.contains(where: \.save.isWanted) else { return }
        for save in askToSaveNow() ?? [] { save.make() }
    }

    /// How long between two fetches, and how long after one that failed (a remote that cannot be reached
    /// without asking is not tried again and again)
    nonisolated static let fetchInterval = Duration.seconds(180)
    nonisolated static let fetchIntervalAfterFailure = Duration.seconds(1800)

    /// While a folder is open, looks every few minutes whether to fetch, and fetches when the user turned
    /// that on and the folder is a repository. The setting is read at each turn, so nothing has to be told
    /// when it changes; with it off, git is never started. One fetch at a time: the next wait begins when the
    /// last fetch has ended. The turns go on while the project is behind, and nothing is fetched then: begun
    /// anew each time, they would never come round for whoever goes back and forth.
    private func startFetching(_ root: URL) {
        fetching?.cancel()
        let sleep = environment.fetchPause, fetch = environment.fetch
        fetching = Task { [weak self] in
            var wait = Self.fetchInterval
            while !Task.isCancelled {
                await sleep(wait)
                guard !Task.isCancelled, let self, self.rootURL == root else { return }
                wait = Self.fetchInterval
                guard self.settings.autoFetch, self.isFollowing, self.git.isRepository, !self.isSwitchingBranch else { continue }
                // What was fetched reaches the screen through the watcher of the git directory
                if await !fetch(root) { wait = Self.fetchIntervalAfterFailure }
            }
        }
    }

    // MARK: - The command center

    /// What the search button in the title bar opens: the files of the folder (from where `>` leads on to the
    /// commands and `:` to a line), or the commands when there is no folder to search
    var commandCenterCommand: CommandID { rootURL != nil ? .quickOpen : .commandPalette }

    /// The button was pressed. It closes the palette when that is open, like a second press of its shortcut
    /// would not: the button stays in sight above the palette, and pressing it again reads as "done".
    func toggleCommandCenter() {
        if palette.isPresented {
            palette.dismiss()
        } else {
            perform(commandCenterCommand)
        }
    }

    func perform(_ id: CommandID) {
        guard canPerform(id) else { return }
        switch id {
        case .openFolder: host?.openFolderWithPanel()
        case .closeProject: host?.close(self)
        case .nextProject: host?.showNeighbor(by: 1)
        case .previousProject: host?.showNeighbor(by: -1)
        case .quickOpen: palette.present(.files)
        case .commandPalette: palette.present(.commands)
        case .goToLine: palette.present(.goToLine)
        case .save: if let tab = shownTab { save(tab) }
        case .saveAll: saveAll()
        case .closeTab:
            // The diff in front is what gets closed, not the file tab behind it
            if showsDiff { closeDiff() } else if let tab = activeTab { close(tab) }
        case .closeAllTabs: closeAll()
        case .reopenClosedTab:
            while let url = closedStack.popLast() {
                if FileManager.default.fileExists(atPath: url.path) {
                    open(url)
                    break
                }
            }
        case .nextTab, .previousTab:
            guard let active = activeTab, let index = tabs.firstIndex(where: { $0 === active }) else { return }
            // From the diff, both directions lead back to the tab it stands in for
            activate(showsDiff ? active : tabs[(index + (id == .nextTab ? 1 : tabs.count - 1)) % tabs.count])
        case .toggleSidebar: sidebarVisible.toggle()
        case .showExplorer: show(.explorer)
        case .showSearch:
            show(.search)
            search.requestFocus()
            // The editor goes on holding the last text while something without an editor is shown
            if shownTab?.showsEditor == true, let selected = frontEditor?.selectedText, !selected.isEmpty,
               !selected.contains("\n") { search.query = selected }
        case .showSourceControl: show(.git)
        case .showCommitGraph: show(.graph)
        case .refreshGit: if git.gitAvailable { git.refresh() } else { recheckGit() }
        case .togglePreview: if let tab = shownTab { setMode(tab.mode == .preview ? .editor : .preview, of: tab) }
        case .toggleSplitPreview: if let tab = shownTab { setMode(tab.mode == .split ? .editor : .split, of: tab) }
        case .togglePreviewScripts: if let tab = shownTab { tab.setScriptsAllowed(!tab.scriptsAllowed) }
        case .toggleLineWrap: if let tab = shownTab { tab.wrapChoice = !wrapsLines(in: tab) }
        case .zoomIn: settings.editorFontSize += 1
        case .zoomOut: settings.editorFontSize -= 1
        case .resetZoom: settings.editorFontSize = AppSettings.defaultFontSize
        case .find, .replace, .findNext, .findPrevious, .useSelectionForFind,
             .selectLine, .moveLineUp, .moveLineDown, .duplicateLine, .deleteLine,
             .insertLineBelow, .insertLineAbove, .indentLines, .outdentLines, .toggleComment, .jumpToBracket,
             .fold, .unfold, .foldAll, .unfoldAll:
            frontEditor?.perform(id)
        }
    }

    /// The panel is on screen
    private func isShown(_ panel: SidePanel) -> Bool { isInFront && sidebarVisible && self.panel == panel }
    /// The number of changed files is on the panel's icon, with the marks in the file tree, or on the project's tab
    private var showsChangeCount: Bool { isInFront && sidebarVisible || staysUpToDateBehind }

    /// Whether a change of this path can change the list of changed files: not inside the git directory
    /// (that reads the whole repository again anyway), and not inside what git ignores
    private func countsAsChange(_ path: String, _ ignored: Set<String>) -> Bool {
        func isBelow(_ folder: String) -> Bool { path == folder || FilePath.isBelow(path, folder) }
        if let gitDirectory = git.gitDirectory, isBelow(gitDirectory) { return false }
        return !ignored.contains(where: isBelow)
    }

    /// `sidebarShown`: the sidebar came back on screen (as opposed to another panel being chosen in it)
    private func panelChanged(sidebarShown: Bool = false) {
        saveSession()
        git.graphWanted = isShown(.graph) // also while restoring: the folder is opened after the panel is chosen
        guard !restoring else { return }
        // The commit graph follows the repository only while its panel is on screen, and the count of changed
        // files on the icon of theirs only while the sidebar is: coming back to either, it may be old
        if isShown(.git) || isShown(.graph) {
            git.refresh()
        } else if sidebarShown {
            git.refreshChanges()
        }
    }

    private func show(_ panel: SidePanel) {
        self.panel = panel
        sidebarVisible = true
    }

    // MARK: - PaletteHost

    func paletteOpen(_ url: URL) { open(url) }

    func paletteReveal(line: Int, column: Int) {
        guard let document = shownTab?.document else { return }
        frontEditor?.reveal(document, line: line, column: column, length: 0)
    }

    func paletteDismissed() { frontEditor?.focus() }
}
