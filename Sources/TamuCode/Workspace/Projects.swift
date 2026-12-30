import Foundation
import Observation
import TamuCore

/// One tab of the title bar: a folder with the files that are open in it, or the files that were opened without
/// a folder
@MainActor
@Observable
final class Project: Identifiable {
    let id = UUID()
    /// nil until the project is first shown. At launch only the one in front is read: the others cost nothing
    /// until the user goes there.
    fileprivate(set) var workspace: Workspace?
    /// How often it was asked for from outside (Finder), and shown. Not observed: closing it looks at this.
    @ObservationIgnored fileprivate(set) var timesAskedFor = 0
    /// What the last session said about it. Until it is shown, the next session says the same.
    private let saved: Session

    fileprivate init(saved: Session) { self.saved = saved }

    fileprivate init(_ workspace: Workspace) {
        saved = Session()
        self.workspace = workspace
    }

    /// nil when there is only files that were opened without a folder.
    /// Before the project is shown this is what was recorded, and the disk is not asked about it: a disk on the
    /// network, or a folder the user has to allow, would hold up the launch.
    var folder: URL? {
        if let workspace { return workspace.rootURL }
        return saved.rootPath.map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// Neither a folder nor a file is open. Such a project has no tab, and goes away when another is shown.
    var isBlank: Bool { workspace?.isBlank ?? (saved.rootPath == nil && saved.openFiles.isEmpty) }

    var hasUnsavedEdits: Bool { workspace?.tabs.contains(where: \.isDirty) ?? false }

    fileprivate var session: Session { workspace?.session ?? saved }

    /// The file has a tab here. Before the project is shown, that is what was recorded: the paths the files had
    /// then. One can have become a link since, so what counts is where it leads now. That is looked up only for
    /// files that are not in the project's folder: the folder may be on a disk that does not answer, and what is
    /// still in it is known to belong here. For the others the path the file was asked for by (`given`) has to do.
    func hasTab(_ file: URL, given: URL) -> Bool {
        if let workspace { return workspace.tabs.contains { $0.url.path == file.path } }
        return saved.openFiles.contains { recorded in
            if recorded == file.path || recorded == given.path { return true }
            if let root = saved.rootPath, FilePath.isBelow(recorded, root) { return false }
            return FilePath.canonical(URL(fileURLWithPath: recorded)).path == file.path
        }
    }

    /// Makes the workspace and fills it with what the last session said. nil when the folder cannot be read: what
    /// the session said is kept then.
    fileprivate func load(_ make: () -> Workspace) -> Workspace? {
        if let workspace { return workspace }
        let made = make()
        guard made.restore(saved) else { return nil }
        workspace = made
        return made
    }
}

/// The projects of a window, in the order of their tabs, and the one it shows. Each has a `Workspace` of its
/// own; what there is only one of in the window (the editor, the viewers) is handed to them here. What concerns
/// more than one window is decided by `Windows`.
@MainActor
@Observable
final class Projects: WorkspaceHost, Identifiable {
    private(set) var list: [Project]
    /// Those with a tab: all but one with nothing in it
    var tabs: [Project] { list.filter { !$0.isBlank } }
    /// The project the window shows, always one of `list`, and its workspace
    private(set) var front: Project
    private(set) var workspace: Workspace

    /// All windows of the app, this one included
    @ObservationIgnored weak var windows: Windows? { didSet { attachAll() } }
    private var prompts: (any WorkspacePrompts)? { windows?.prompts }
    @ObservationIgnored weak var editor: (any EditorBridge)? { didSet { attachAll() } }
    @ObservationIgnored weak var viewers: (any ViewerBridge)? { didSet { attachAll() } }
    /// Where the window was in the last session, or before it went into full screen
    @ObservationIgnored var savedFrame: String?

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let keyBindings: KeyBindingStore
    @ObservationIgnored private let environment: WorkspaceEnvironment

    init(settings: AppSettings, keyBindings: KeyBindingStore, environment: WorkspaceEnvironment) {
        self.settings = settings
        self.keyBindings = keyBindings
        self.environment = environment
        let blank = Workspace(settings: settings, keyBindings: keyBindings, environment: environment)
        workspace = blank
        front = Project(blank)
        list = []
        list = [front]
    }

    private func attach(_ workspace: Workspace) {
        workspace.host = self
        workspace.prompts = prompts
        workspace.editor = editor
        workspace.viewers = viewers
        workspace.staysUpToDateBehind = settings.backgroundProjects
    }

    func attachAll() {
        for project in list { project.workspace.map(attach) }
    }

    private func makeWorkspace() -> Workspace {
        let workspace = Workspace(settings: settings, keyBindings: keyBindings, environment: environment)
        attach(workspace)
        for news in windows?.switchNews ?? [] { workspace.hear(news) }
        return workspace
    }

    private func isOpen(_ project: Project) -> Bool { list.contains { $0 === project } }

    /// The projects that were shown before, the one in front first
    var workspaces: [Workspace] { ([front] + list.filter { $0 !== front }).compactMap(\.workspace) }

    /// What there is of a project
    struct Contents: Equatable {
        let project: ObjectIdentifier
        let tabs: [ObjectIdentifier]
        let timesAskedFor: Int
    }
    /// Tells whether anything was opened or closed in the window, or asked for in it
    var contents: [Contents] {
        tabs.map {
            Contents(project: ObjectIdentifier($0), tabs: $0.workspace?.tabs.map(ObjectIdentifier.init) ?? [],
                     timesAskedFor: $0.timesAskedFor)
        }
    }

    // MARK: - The session

    /// Brings back the projects of the last session, and with `showing` the one that was in front. Call once, on a
    /// new window.
    func restore(_ sessions: ProjectSessions, showing: Bool) {
        let saved = sessions.projects.map(Project.init(saved:))
        savedFrame = sessions.frame
        // The blank one that was made first is the last: it stays only when nothing takes its place
        list = saved.filter { !$0.isBlank } + list
        if showing, saved.indices.contains(sessions.front) { show(saved[sessions.front], reporting: false) }
    }

    func sessionChanged() { windows?.save() }

    /// What to come back to on the next launch, with this project in front
    func sessions(front: Project) -> ProjectSessions {
        // A blank one in front is told by a place behind the last
        let tabs = tabs, place = tabs.firstIndex { $0 === front } ?? tabs.count
        return ProjectSessions(projects: tabs.map(\.session), front: place)
    }

    // MARK: - Opening and showing

    /// Shows the project of the folder: the one that is open already, in whatever window, or a new one after the
    /// others
    @discardableResult
    func open(_ folder: URL) -> Bool {
        let path = FilePath.canonical(folder).path
        if let shown = showIfOpen(path) { return shown }
        if !front.isBlank {
            showBlank()
            // It can have been opened on the way there, behind a question
            if let shown = showIfOpen(path) { return shown }
        }
        return workspace.openFolder(folder)
    }

    /// nil when no window has a project with this folder
    private func showIfOpen(_ path: String) -> Bool? {
        guard let place = windows?.place(ofFolder: path) else { return nil }
        if place.window !== self { windows?.bringForward(place.window) }
        return place.window.showAskedFor(place.project)
    }

    /// Shows a project because the user asks for its folder, or for a file of it. When that happens behind a question
    /// about closing it, it is not closed.
    @discardableResult
    func showAskedFor(_ project: Project) -> Bool {
        guard show(project) else { return false }
        project.timesAskedFor += 1
        return true
    }

    func openFolderWithPanel() {
        if let url = prompts?.chooseFolder() { open(url) }
    }

    /// Shows a project. False when its folder cannot be read (that is reported), and everything stays.
    @discardableResult
    func show(_ project: Project) -> Bool { show(project, reporting: true) }

    @discardableResult
    private func show(_ project: Project, reporting: Bool) -> Bool {
        guard project !== front else { return true }
        guard isOpen(project) else { return false }
        func unreadable(_ folder: URL) -> Bool {
            if reporting { prompts?.report(.projectUnreadable(name: folder.lastPathComponent)) }
            return false
        }
        if project.workspace == nil, let folder = project.folder, !FilePath.canReadFolder(folder) { return unreadable(folder) }
        let last = front
        workspace.goBehind()
        // A name that was being typed in the file tree was used, which can bring up a question, behind which
        // anything can happen
        guard last === front else { return show(project, reporting: reporting) }
        guard isOpen(project) else {
            workspace.comeToFront()
            return false
        }
        let wasLoaded = project.workspace != nil
        guard let next = project.load(makeWorkspace) else {
            // The name was that of its folder
            workspace.comeToFront()
            return project.folder.map(unreadable) ?? false
        }
        workspace = next
        front = project
        if wasLoaded { workspace.comeToFront() }
        dropIfBlank(last)
        sessionChanged()
        handToEditor()
        return true
    }

    /// Typing goes to the project in front from now on, not when the views come round to it. The search field or
    /// the file tree that had the keyboard goes away with its project.
    private func handToEditor() {
        workspace.handToEditor()
        editor?.focus()
    }

    /// Shows a new project with nothing in it
    private func showBlank() {
        let last = front
        workspace.goBehind()
        guard last === front else { return showBlank() } // as in `show`
        workspace = makeWorkspace()
        front = Project(workspace)
        list.append(front)
        dropIfBlank(last)
        handToEditor()
    }

    private func dropIfBlank(_ project: Project) {
        if project.isBlank { drop(project) }
    }

    private func drop(_ project: Project) {
        list.removeAll { $0 === project }
        project.workspace?.shutDown()
    }

    func bringToFront(_ workspace: Workspace) {
        windows?.bringForward(self)
        if let project = list.first(where: { $0.workspace === workspace }) { show(project) }
    }

    var hasSeveralProjects: Bool { list.count > 1 }

    /// Going on past the last tab leads to the first. A project whose folder cannot be read is passed over.
    func showNeighbor(by offset: Int) {
        guard let here = list.firstIndex(where: { $0 === front }) else { return }
        let projects = list, count = projects.count
        for step in 1..<max(count, 1) {
            let place = ((here + offset * step) % count + count) % count
            if show(projects[place], reporting: false) { return }
        }
    }

    /// Moves a project to the place another one has. The projects between the two shift by one.
    func move(_ project: Project, toPlaceOf target: Project) {
        guard project !== target, let from = list.firstIndex(where: { $0 === project }),
              let to = list.firstIndex(where: { $0 === target }) else { return }
        list.remove(at: from)
        list.insert(project, at: to)
        sessionChanged()
    }

    // MARK: - From window to window

    /// Gives up a project that goes to another window, with all that is open in it. False when it stays.
    /// See `Windows.move`.
    func release(_ project: Project) -> Bool {
        guard isOpen(project) else { return false }
        if project.workspace == nil, let folder = project.folder, !FilePath.canReadFolder(folder) {
            prompts?.report(.projectUnreadable(name: folder.lastPathComponent))
            return false
        }
        if project === front { showAnother() }
        guard isOpen(project), project !== front else { return false }
        list.removeAll { $0 === project }
        project.workspace?.leaveWindow()
        return true
    }

    /// Takes a project over from another window and shows it, after the others
    func adopt(_ project: Project) {
        list.append(project)
        project.workspace.map(attach)
        show(project)
    }

    // MARK: - Closing

    /// Shows another project than the one in front: `wanted`, the next tab, or else the one before. When none of
    /// them can be shown, a new one with nothing in it.
    private func showAnother(first wanted: Project? = nil) {
        guard let place = list.firstIndex(where: { $0 === front }) else { return }
        let last = front, others = (wanted.map { [$0] } ?? []) + list[(place + 1)...] + list[..<place].reversed()
        if !others.contains(where: { $0 !== last && show($0, reporting: false) }) { showBlank() }
    }

    /// The window is closed, and the unsaved edits in it are settled: it is as if it were new. False when something
    /// was opened in it on the way, which stays: nobody was asked about that.
    func empty() -> Bool {
        let closing = list
        for workspace in closing.compactMap(\.workspace) { workspace.closeSettled() }
        let left = contents
        // As when a single project is closed (`close`): the name that is being typed is used, and what is wrong with it
        // is reported. Behind the report anything can be opened, so all tabs are gone by then.
        for workspace in closing.compactMap(\.workspace) { workspace.treeEdit.commit(returningKeyboard: false, opening: false) }
        guard contents == left else { return false }
        showBlank()
        for project in closing where isOpen(project) { drop(project) }
        return true
    }

    @discardableResult
    func close(_ workspace: Workspace) -> Bool {
        list.first { $0.workspace === workspace }.map(close) ?? true
    }

    /// Closes a project with all its tabs, after asking about unsaved edits. False when the user cancelled, or when
    /// a file was opened in it behind a question, or its folder was asked for: nobody was asked about that. A project
    /// behind is closed without being shown, unless there is something to ask.
    @discardableResult
    func close(_ project: Project) -> Bool {
        guard isOpen(project) else { return true }
        let before = front, timesAskedFor = project.timesAskedFor
        if let workspace = project.workspace {
            let closing = workspace.closingAll // before the project in front is left, which can ask something
            if workspace.hasUnsettledTabs, !show(project) { return false }
            guard workspace.close(closing), workspace.tabs.isEmpty else { return false }
            // The name that is being typed is used as when the project is left, and not before: a rename of a file
            // that is open asks and saves on its own. What is wrong with the name can still be reported.
            workspace.treeEdit.commit(returningKeyboard: false, opening: false)
            guard isOpen(project) else { return true }
            guard workspace.tabs.isEmpty, project.timesAskedFor == timesAskedFor else { return false }
        }
        // Back to where the user was
        if project === front { showAnother(first: before) }
        drop(project)
        sessionChanged()
        return true
    }

    // MARK: - All projects of all windows

    func tellAll(_ news: SwitchNews) { windows?.tellAll(news) }
    func gitPermissionsChanged() { windows?.gitPermissionsChanged() }

    func projectWithUnsavedEdits(in top: URL?, besides workspace: Workspace) -> String? {
        windows?.projectWithUnsavedEdits(in: top, besides: workspace)
    }

    /// What the tab of a project says
    func name(of project: Project) -> String {
        project.folder?.lastPathComponent ?? L10n.string(.noFolder, settings.language)
    }
}
