import Foundation
import Observation
import TamuCore

/// Puts the windows on the screen. The models do not know how; `WindowStage` implements this.
@MainActor
protocol WindowPresenter: AnyObject {
    /// Brings the window to the front, made first if it is not on the screen. With a `place` its title bar goes
    /// there (a point of the screen).
    func present(_ window: Projects, at place: CGPoint?)
    /// The window was closed and has nothing in it any more
    func dismiss(_ window: Projects)
    /// Where the window is, to come back there on the next launch
    func frame(of window: Projects) -> String?
    /// The window whose title bar is what one sees at this point of the screen, or would see if `front` were not there
    func window(withTitleBarAt place: CGPoint, behind front: Projects?) -> Projects?
    /// Lets one see what is behind the window, or no longer
    func setSeeThrough(_ isSeeThrough: Bool, _ window: Projects)
}

/// The windows of the app. Each has projects of its own (`Projects`), and a folder is open in one of them only.
///
/// What concerns more than one window is decided here: where a folder or a file goes that is opened from outside,
/// moving a project from one to another, the session, and quitting, which asks about the unsaved edits of all
/// before it saves any. All projects hear of a switch of the branch, whatever window they are in.
@MainActor
@Observable
final class Windows {
    /// The open windows, never none
    private(set) var list: [Projects]
    /// The window that has the keyboard, or had it last (the settings can have it): menus and keys are about it
    private(set) var current: Projects { didSet { recent = [current] + recent.filter { $0 !== current } } }
    /// The open windows, the one that was used last first: `current`
    @ObservationIgnored private var recent: [Projects]
    /// The window the app always has. When it is closed while there are others it only goes out of sight, and
    /// the next window that is needed is this one.
    @ObservationIgnored let first: Projects

    @ObservationIgnored weak var presenter: (any WindowPresenter)?
    @ObservationIgnored weak var prompts: (any WorkspacePrompts)? { didSet { for window in list { window.attachAll() } } }

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let keyBindings: KeyBindingStore
    @ObservationIgnored private let sessionStore: SessionStore
    @ObservationIgnored private let environment: WorkspaceEnvironment
    /// While the session is being restored, or a project is on its way from one window to another, nothing is
    /// written: a state from half way would replace it
    @ObservationIgnored private var savesLater = false
    /// The user has allowed git in some repository, which can be taken back (`forgetAllowedGit`)
    private(set) var hasAllowedGit = false
    /// What was said about the switch of the branch that git is making now, for projects that come later
    @ObservationIgnored private(set) var switchNews: [SwitchNews] = []

    init(settings: AppSettings, keyBindings: KeyBindingStore, sessionStore: SessionStore,
         environment: WorkspaceEnvironment = .live) {
        self.settings = settings
        self.keyBindings = keyBindings
        self.sessionStore = sessionStore
        self.environment = environment
        first = Projects(settings: settings, keyBindings: keyBindings, environment: environment)
        current = first
        recent = [first]
        list = [first]
        first.windows = self
        settings.onPreviewPermissionsChanged = { [weak self] in
            for window in self?.list ?? [] { window.viewers?.previewPermissionsChanged() }
        }
        settings.onMermaidChanged = { [weak self] in
            guard let self else { return }
            for window in self.list { window.viewers?.mermaidChanged(to: self.settings.mermaidFile) }
        }
        settings.onBackgroundProjectsChanged = { [weak self] in
            for window in self?.all ?? [] { window.attachAll() }
        }
        // Before any folder is opened, so that git is not run in one under another rule
        environment.askBeforeGit(settings.askBeforeGit)
        hasAllowedGit = environment.hasAllowedGit()
        settings.onAskBeforeGitChanged = { [weak self] in
            guard let self else { return }
            self.environment.askBeforeGit(self.settings.askBeforeGit)
            self.gitPermissionsChanged()
        }
    }

    private func isOpen(_ window: Projects) -> Bool { list.contains { $0 === window } }

    /// The open windows, and the first also while it is out of sight: it is used again as it is, so it has to know all
    /// that the others were told
    private var all: [Projects] { isOpen(first) ? recent : recent + [first] }

    /// Another window, with nothing in it
    private func add() -> Projects {
        guard isOpen(first) else {
            addFirst()
            return first
        }
        let window = Projects(settings: settings, keyBindings: keyBindings, environment: environment)
        window.windows = self
        for news in switchNews { for workspace in window.workspaces { workspace.hear(news) } }
        list.append(window)
        recent.append(window)
        return window
    }

    /// The first window is there again
    private func addFirst() {
        list.insert(first, at: 0)
        recent.append(first)
    }

    private func remove(_ window: Projects) {
        list.removeAll { $0 === window }
        recent.removeAll { $0 === window }
        if current === window { current = recent[0] }
        presenter?.dismiss(window)
    }

    // MARK: - The session

    /// Brings back the windows of the last session, and opens what the command line names in the first of them:
    /// `TamuCode [folder] [file…]`. `arguments` are the command line arguments without the program name. Call
    /// once, at launch, before there is a presenter: `presentOthers` shows what is not the first window.
    ///
    /// What was in the window that was used last comes to the first one: that is the one the system puts on the
    /// screen, in front.
    func restore(arguments: [String]) {
        var folder: URL?
        var files: [URL] = []
        var skipNext = false
        for argument in arguments {
            if skipNext {
                skipNext = false
                continue
            }
            if argument.hasPrefix("-") {
                // `-key value` is a user defaults argument
                skipNext = !argument.hasPrefix("-psn")
                continue
            }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: argument, isDirectory: &isDirectory) else { continue }
            let url = URL(fileURLWithPath: argument)
            if isDirectory.boolValue { folder = folder ?? url } else { files.append(url) }
        }
        savingLater {
            let saved = sessionStore.load() ?? ProjectSessions(projects: [], front: 0)
            for sessions in saved.others ?? [] where !sessions.projects.isEmpty { add().restore(sessions, showing: true) }
            if let given = folder, !FilePath.canReadFolder(given) { folder = nil }
            // Come back to where the last session was, unless what is named takes its place in this window
            let isElsewhere = folder.map { place(ofFolder: FilePath.canonical($0).path) != nil } ?? false
            first.restore(saved, showing: isElsewhere || folder == nil && files.isEmpty)
            if let folder {
                first.open(folder)
            } else if !files.isEmpty {
                // Files that are named without a folder open without one
                if let loose = first.list.first(where: { $0.folder == nil }) { first.show(loose) }
            }
            for file in files { current.workspace.open(file) }
        }
    }

    /// Puts the windows that came back beside the first on the screen, one behind the other as they were
    func presentOthers() {
        guard list.count > 1 else { return }
        // Each has the keyboard for a moment, which is not to be taken for the order in which they were used
        savingLater { for window in recent.reversed() { presenter?.present(window, at: nil) } }
    }

    private func savingLater(_ change: () -> Void) {
        let waited = savesLater
        savesLater = true
        change()
        savesLater = waited
        save()
    }

    func save() { save(recent, fronts: [:]) }

    /// `windows`: the open ones, the one to come back to first. `fronts`: the project a window is to come back to,
    /// where that is not the one it shows now.
    private func save(_ windows: [Projects], fronts: [ObjectIdentifier: Project]) {
        guard !savesLater else { return }
        let used = windows.filter { !$0.tabs.isEmpty }
        var sessions = (used.isEmpty ? [windows[0]] : used).map { window in
            // Behind a question about quitting it can have gone to another window
            let front = fronts[ObjectIdentifier(window)].flatMap { front in window.list.first { $0 === front } }
            var session = window.sessions(front: front ?? window.front)
            // At launch there is nobody yet who puts the windows on the screen
            session.frame = presenter?.frame(of: window) ?? window.savedFrame
            return session
        }
        var saved = sessions.removeFirst()
        if !sessions.isEmpty { saved.others = sessions }
        sessionStore.save(saved)
    }

    // MARK: - Opening and showing

    /// Where the folder with this real path is open
    func place(ofFolder path: String) -> (window: Projects, project: Project)? {
        for window in list {
            if let project = window.list.first(where: { $0.folder?.path == path }) { return (window, project) }
        }
        return nil
    }

    /// The window is current from now on, and before the others on the screen
    func bringForward(_ window: Projects) {
        guard window !== current, isOpen(window) else { return }
        current = window
        presenter?.present(window, at: nil)
        save()
    }

    /// The window is on the screen, though it was closed: the first one can be called back from the Window menu, or
    /// could not leave full screen. It is one like any other then.
    func isStillThere(_ window: Projects) {
        if window === first, !isOpen(first) { addFirst() }
    }

    /// The window has the keyboard now
    func becameKey(_ window: Projects) {
        isStillThere(window)
        guard isOpen(window), window !== current else { return }
        current = window
        // The next launch comes back to it, however this one ends
        save()
    }

    /// Items handed over by Finder ("Open With"), a drop on the Dock icon, or `open -a`. A folder opens in the
    /// current window, a file in the project it belongs to.
    func openExternal(_ urls: [URL]) {
        var files: [URL] = []
        for url in urls {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }
            if isDirectory.boolValue { current.open(url) } else { files.append(url) }
        }
        for file in files {
            guard var home = home(of: file) else {
                current.workspace.open(file)
                continue
            }
            bringForward(home.window)
            var isShown = home.window.showAskedFor(home.project)
            // Leaving the project before can ask something, behind which this one can go to another window
            if !isShown, let window = list.first(where: { $0.list.contains { $0 === home.project } }), window !== home.window {
                home.window = window
                bringForward(window)
                isShown = window.showAskedFor(home.project)
            }
            if isShown, let workspace = home.project.workspace {
                workspace.open(file).timesAskedFor += 1
            } else {
                // It was reported that the folder cannot be read. Behind that another window can come forward: the file
                // stays with this one.
                (isOpen(home.window) ? home.window : current).workspace.open(file)
            }
        }
    }

    /// Folders that are to have a window of their own each. One that is open gets it with all that is open in it.
    func openApart(_ folders: [URL]) {
        for folder in folders {
            guard FilePath.canReadFolder(folder) else {
                prompts?.report(.projectUnreadable(name: folder.lastPathComponent))
                continue
            }
            if let place = place(ofFolder: FilePath.canonical(folder).path) {
                if !move(place.project, to: nil) {
                    bringForward(place.window)
                    place.window.showAskedFor(place.project)
                }
            } else if current.tabs.isEmpty {
                current.open(folder)
            } else {
                savingLater {
                    let window = add()
                    window.open(folder)
                    bringForward(window)
                }
            }
        }
    }

    /// The project a file belongs to: the one in front when the file has a tab there, else the one with the
    /// innermost folder that holds it, else any that has a tab for it. nil when it belongs to none.
    private func home(of given: URL) -> (window: Projects, project: Project)? {
        let file = FilePath.canonical(given)
        if current.front.hasTab(file, given: given) { return (current, current.front) }
        let all = recent.flatMap { window in window.list.map { (window: window, project: $0) } }
        func depth(_ project: Project) -> Int { project.folder?.path.utf8.count ?? 0 }
        return all.filter { $0.project.folder.map { FilePath.isBelow(file.path, $0.path) } == true }
            .max { depth($0.project) < depth($1.project) }
            ?? all.first { $0.project.hasTab(file, given: given) }
    }

    /// Moves a project to another window (`nil`: a new one, with its title bar at `place`), with its files, their
    /// unsaved edits and what can be undone. A window that has nothing left goes away.
    /// False when the project stays: it is alone in its window and would only change that for a new one, its
    /// folder cannot be read (that is reported), or it was closed behind a question on the way.
    @discardableResult
    func move(_ project: Project, to target: Projects?, at place: CGPoint? = nil) -> Bool {
        guard let from = list.first(where: { $0.list.contains { $0 === project } }), from !== target,
              target.map(isOpen) ?? (from.tabs.count > 1) else { return false }
        var moved = false
        savingLater {
            guard from.release(project) else { return }
            moved = true
            let window = target.flatMap { isOpen($0) ? $0 : nil } ?? add()
            window.adopt(project)
            // Showing it there can bring up a question. Behind that the window can have been closed, with the project in
            // it, or the project can have gone on to another one: that one is current then.
            let arrived = isOpen(window) && window.list.contains { $0 === project }
            if arrived { current = window }
            if from.tabs.isEmpty, isOpen(from), list.count > 1 { remove(from) }
            if arrived { presenter?.present(window, at: target == nil ? place : nil) }
        }
        return moved
    }

    /// The tab of a project was dragged out of its row and let go of at a point of the screen. On the title bar of
    /// another window it goes there, on that of its own nothing happens, and anywhere else it gets a new window.
    func drop(_ project: Project, at place: CGPoint) {
        move(project, to: presenter?.window(withTitleBarAt: place, behind: nil), at: place)
    }

    // MARK: - Closing and quitting

    /// Closes a window with its projects, after asking about their unsaved edits. False when it stays: the user
    /// cancelled, a save failed, or something was opened in it behind a question, which nobody was asked about.
    /// The last window is not closed: that is quitting.
    @discardableResult
    func close(_ window: Projects) -> Bool {
        guard isOpen(window), list.count > 1 else { return false }
        let contents = window.contents
        guard settleUnsaved(in: [window]), window.contents == contents, isOpen(window), list.count > 1 else { return false }
        var closed = false
        savingLater {
            guard window.empty(), isOpen(window), list.count > 1 else { return }
            remove(window)
            closed = true
        }
        return closed
    }

    /// Before quitting. Every question about every project is asked before anything is saved, so a "cancel"
    /// leaves everything as it was. False when the user cancelled, or a save failed.
    func prepareToQuit() -> Bool {
        let windows = recent
        let fronts = Dictionary(uniqueKeysWithValues: windows.map { (ObjectIdentifier($0), $0.front) })
        guard settleUnsaved(in: windows) else { return false }
        // The next launch comes back to where the user was, not to the window and the project that were asked about last
        let new = recent.filter { window in !windows.contains { $0 === window } }
        save(windows.filter(isOpen) + new, fronts: fronts)
        return true
    }

    private func settleUnsaved(in windows: [Projects]) -> Bool {
        for window in windows { window.editor?.captureState() }
        let workspaces = windows.flatMap(\.workspaces)
        // Going to another project for a question would use the name that is being typed in the one in front
        for workspace in workspaces { workspace.treeEdit.isHeld = true }
        defer { for workspace in workspaces { workspace.treeEdit.isHeld = false } }
        var answers: Workspace.UnsavedAnswers?
        for workspace in workspaces {
            answers = workspace.askAboutUnsaved(workspace.tabs, soFar: answers)
            if answers == nil { return false }
        }
        return answers.map(Workspace.settle) ?? true
    }

    // MARK: - All projects

    func appBecameActive() {
        for window in list { for workspace in window.workspaces { workspace.appBecameActive() } }
    }

    /// The user wants to be asked again wherever they have allowed git
    func forgetAllowedGit() {
        environment.forgetAllowedGit()
        gitPermissionsChanged()
    }

    func gitPermissionsChanged() {
        hasAllowedGit = environment.hasAllowedGit()
        for workspace in all.flatMap(\.workspaces) { workspace.gitPermissionsChanged() }
    }

    func tellAll(_ news: SwitchNews) {
        if case .ended = news { switchNews = [] } else { switchNews.append(news) }
        // The one in front first: news can bring up a question about it
        for workspace in all.flatMap(\.workspaces) { workspace.hear(news) }
    }

    func projectWithUnsavedEdits(in top: URL?, besides workspace: Workspace) -> String? {
        for window in list {
            if let project = window.list.first(where: {
                $0.workspace !== workspace && $0.workspace?.hasUnsavedEdits(in: top) == true
            }) { return window.name(of: project) }
        }
        return nil
    }
}
