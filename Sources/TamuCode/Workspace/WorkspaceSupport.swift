import Foundation
import TamuCore

enum SidePanel: String, CaseIterable, Sendable {
    /// `git` lists the uncommitted changes, `graph` the commits
    case explorer, search, git, graph
}

/// What to do with unsaved edits before their tab goes away
enum SaveChoice: Sendable { case save, discard, cancel }

/// What to do with unsaved edits when the file is about to be opened in another app. The tab stays, and so do
/// edits that are not saved.
enum OpenChoice: Sendable { case save, openAsOnDisk, cancel }

/// Something the user has to be told
enum WorkspaceProblem: Equatable, Sendable {
    case saveFailed(name: String, reason: String)
    /// The file on disk is no longer readable text; the edits were kept
    case reloadFailed(name: String)
    /// What was typed in the file tree cannot name a file or folder
    case invalidName(String)
    /// The folder already has an entry with the name that was typed in the file tree
    case nameTaken(String)
    /// A folder of the file tree was dragged onto a folder inside it
    case movedIntoItself(String)
    /// A file or folder could not be made, renamed, moved or moved to the Trash
    case fileOperationFailed(name: String, reason: String)
    /// No app is set to open the file
    case noDefaultApp(name: String)
    /// A file that git lists as changed cannot be opened: it went away since, may not be read, or is a submodule
    case changedFileMissing(name: String)
    /// The folder of a project cannot be read: it is gone, or on a disk that is not there. The project stays in
    /// the title bar.
    case projectUnreadable(name: String)
    /// A switch to another branch was asked for while files have unsaved edits; nothing was switched
    case unsavedEditsBeforeSwitch(branch: String)
    /// The same, with the edits in another project, which has files of the repository open
    case unsavedEditsInOtherProject(branch: String, project: String)
    /// git reported an error at the switch; `reason` is what it said. It may have switched all the same (a hook that
    /// fails afterwards).
    case branchSwitchFailed(branch: String, reason: String)
    /// The open folder came to be in another repository than the one that was to be switched; nothing was
    /// switched
    case otherRepositoryAtSwitch(branch: String)
    /// There is something in the repository that the user has to be asked about first; nothing was switched
    case gitNotAllowedAtSwitch(branch: String)
}

/// Why a branch was not switched to
enum BranchSwitchFailure: Equatable, Sendable {
    /// git refused, and this is what it said
    case refused(String)
    /// git was not started: the folder is not in the repository that was to be switched
    case otherRepository
    /// git was not started: it may not be run there, as the repository is now (`GitPermissions`)
    case notAllowed
}

/// What there is to know about a switch of the branch that git is making
enum SwitchNews: Sendable {
    case began(Workspace.BranchSwitch)
    /// It has taken `Workspace.switchPatience`
    case takesLong
    case ended
}

/// What a project needs from the window it is in, which can have others (`Projects`)
@MainActor
protocol WorkspaceHost: AnyObject {
    /// Something that the session keeps has changed
    func sessionChanged()
    /// The window is to show this project, and to be before the others: a question about one of its files comes up
    func bringToFront(_ workspace: Workspace)

    // The commands that are about the projects, not about what is in one
    func openFolderWithPanel()
    @discardableResult func close(_ workspace: Workspace) -> Bool
    /// Shows the project so many tabs further to the right (or to the left, when negative)
    func showNeighbor(by offset: Int)
    var hasSeveralProjects: Bool { get }

    /// Tells every project of a switch of the branch, the one that began it included
    func tellAll(_ news: SwitchNews)
    /// git may be run now where it was not, in this project and in any other of the same repository
    func gitPermissionsChanged()
    /// The name of another project that has unsaved edits in the repository with this top folder (in any file,
    /// when that is not known); nil when there is none
    func projectWithUnsavedEdits(in top: URL?, besides workspace: Workspace) -> String?
}

/// The questions the workspace asks the user. They are answered synchronously (a modal dialog): while an
/// asynchronous question was open, tabs and files could change under it, and every flow would need to be
/// re-validated at each step. Tests answer from a script.
@MainActor
protocol WorkspacePrompts: AnyObject {
    /// The tab has unsaved edits and is about to be closed
    func askToSave(_ tab: Tab) -> SaveChoice
    /// The tab has unsaved edits and its file is about to be opened in another app, which reads what is on disk
    func askToSaveBeforeOpening(_ tab: Tab) -> OpenChoice
    /// The file changed on disk since it was opened. True to overwrite it.
    func confirmOverwrite(_ tab: Tab) -> Bool
    /// Some characters cannot be written in the document's encoding. True to save as UTF-8 instead.
    func confirmSaveAsUTF8(_ tab: Tab) -> Bool
    /// The open folder is only a part of the repository, and a switch changes all of it. True to switch.
    func confirmSwitch(of repository: String, to branch: String) -> Bool
    /// git is still switching to the branch, and a save has waited long or cannot wait (a tab is being
    /// closed). True to write now, false to write when git is done.
    func confirmSaveDuringSwitch(to branch: String) -> Bool
    func report(_ problem: WorkspaceProblem)
    /// Lets the user pick a folder to open
    func chooseFolder() -> URL?
}

/// What the workspace needs from the editor. The workspace does not know the text view; the editor's
/// controller implements this.
@MainActor
protocol EditorBridge: AnyObject {
    /// The editor is where typing goes: it is the first responder of the key window and no IME composition is
    /// under way
    var hasFocus: Bool { get }
    var selectedText: String? { get }
    /// Stores the selection and the scroll position in the document it shows (before another one is shown)
    func captureState()
    /// This is what the window shows from now on; nil when that is nothing with an editor. The views come round to
    /// it a moment later, and a key can be there first: it must not change the text that was shown before.
    func hold(_ document: Document?, wraps: Bool)
    /// The document's tab was closed: its text is not kept in the text view until another one is shown
    func letGo(of document: Document)
    func focus()
    /// Shows the document and moves to a line (one-based) and column (zero-based, UTF-16); selects `length` units
    func reveal(_ document: Document, line: Int, column: Int, length: Int)
    /// The commands that act on the text or the find bar
    func perform(_ command: CommandID)
}

/// What the workspace needs from the viewers. The workspace does not know them; it only says when a tab has
/// stopped showing one, which is when the viewer is thrown away.
@MainActor
protocol ViewerBridge: AnyObject {
    /// The tab was closed, or shows the editor alone again
    func discardViewer(of tab: Tab)
    /// The settings changed what web previews may do (scripts, the network). A preview that is not on
    /// screen must not go on under what it was allowed before.
    func previewPermissionsChanged()
    /// The settings name another copy of Mermaid, or none
    func mermaidChanged(to file: URL?)
}

/// What the workspace hands to other threads, and how it waits. Tests replace these.
/// (They are main-actor closures for the reason given at `DocumentEnvironment`.)
struct WorkspaceEnvironment: Sendable {
    var document = DocumentEnvironment.live
    var sleep: @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    /// Reads the repository of a folder, with its commit graph or without (`GitGraphModel.load`); nil uses git
    var readRepository: (@MainActor (URL, Bool) async -> GitGraphModel.Snapshot)?
    /// Reads the list of changed files alone, in the repository with the given top folder; nil uses git
    var readChanges: (@MainActor (URL) async -> [ChangedFile]?)?
    /// Looks for git again (it may have been installed since). True when found.
    var relocateGit: @MainActor () async -> Bool = {
        await Task.detached(priority: .utility) { GitClient.relocate() }.value
    }
    /// Lets git run in a repository that the user was asked about, takes back all that was allowed, and says where to
    /// ask. Tests replace them: what is allowed is known to the whole process.
    var allowGit: @MainActor (GitPermissions.Question) async -> Void = { question in
        await Task.detached(priority: .userInitiated) { GitPermissions.shared.allow(question) }.value
    }
    var hasAllowedGit: @MainActor () -> Bool = { GitPermissions.shared.hasAllowed }
    var forgetAllowedGit: @MainActor () -> Void = { GitPermissions.shared.forgetAllowed() }
    var askBeforeGit: @MainActor (GitPermissions.Policy) -> Void = { GitPermissions.shared.policy = $0 }
    /// Moves a file or folder to the Trash. Tests replace it: the real Trash is the user's.
    var trash: @MainActor (URL) throws -> Void = { try FileOperations.trash($0) }
    /// Opens a file in the app the Mac has for it. Tests replace it: another app would start.
    var openInDefaultApp: @MainActor (URL) async throws -> Void = { try await DefaultApp.open($0) }
    /// Switches the repository of the folder to a branch, if it is the one with the given top folder. nil when
    /// it did.
    var switchBranch: @MainActor (URL, Branch, URL) async -> BranchSwitchFailure? = { root, branch, top in
        await Task.detached(priority: .userInitiated) {
            do {
                try GitBranches.switchTo(branch, in: root, ofRepositoryAt: top)
                return nil
            } catch is GitBranches.OtherRepository {
                return .otherRepository
            } catch let failure as GitClient.Failure where failure.isRefusal {
                return .notAllowed
            } catch {
                return .refused((error as? GitClient.Failure)?.message ?? error.localizedDescription)
            }
        }.value
    }
    /// The wait before the user is asked about a switch that takes long. Its own, apart from `sleep`: the
    /// question must not come up in a test that only wants the other waits to be short.
    var switchPause: @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    /// The wait between two looks whether to fetch. Its own, apart from `sleep`: the turns go on for as long
    /// as a folder is open, so a wait that returns at once (as tests make `sleep`) would never let go.
    var fetchPause: @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    /// Fetches from the remote of the folder's repository. False when that failed.
    var fetch: @MainActor (URL) async -> Bool = { root in
        await Task.detached(priority: .utility) { (try? GitBranches.fetch(in: root)) != nil }.value
    }
    /// Whether to watch the disk. Tests turn this off and hand the events over themselves.
    var watchesFiles = true

    static let live = WorkspaceEnvironment()
}
