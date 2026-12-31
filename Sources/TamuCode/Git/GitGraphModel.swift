import Foundation
import Observation
import TamuCore

/// The commit graph of the open folder. Everything that runs git happens off the main thread, and a result is
/// used only if it is still the latest one asked for.
@MainActor
@Observable
final class GitGraphModel {
    struct Entry: Identifiable, Sendable {
        let commit: Commit
        let row: GraphRow
        var id: String { commit.hash }
    }

    /// What one look at the repository found
    struct Snapshot: Sendable {
        var gitAvailable = true
        var isRepository = false
        /// The user has to allow git here first (`GitPermissions`). Nothing else was read then.
        var question: GitPermissions.Question?
        /// git was not run because the repository could not be looked at (`GitPermissions.Answer.unreadable`)
        var isUnreadable = false
        /// The commit graph; nil when it was not read because nobody is looking at it
        var entries: [Entry]? = []
        var currentBranch: String?
        /// The canonical path of the `.git` directory. It can lie outside the folder (a worktree, or a
        /// subfolder of a repository).
        var gitDirectory: String?
        /// The top folder of the repository. The paths of changed files count from here, not from the folder
        /// that is open (which can be a subfolder).
        var topLevel: URL?
        /// The files of the work tree that differ from the last commit
        var changes: [ChangedFile] = []
        /// The paths git ignores below the folder (`GitChanges.ignored`)
        var ignored: Set<String> = []
        /// The branches that can be switched to (`GitBranches.list`)
        var branches: [Branch] = []

        /// Runs git. Blocking: call it off the main thread. Without `graph` the history is not read: it takes
        /// longer the longer the history is (293 ms of 366 for 100,000 commits).
        static func read(_ root: URL, graph: Bool = true) -> Snapshot {
            var snapshot = Snapshot()
            snapshot.gitAvailable = GitClient.isAvailable
            guard snapshot.gitAvailable else { return snapshot }
            switch GitPermissions.shared.answer(for: root) {
            case .allowed: break
            case .asks(let question):
                snapshot.question = question
                return snapshot
            case .unreadable:
                snapshot.isUnreadable = true
                return snapshot
            }
            guard GitClient.isRepository(root) else { return snapshot }
            snapshot.isRepository = true
            snapshot.entries = nil
            if graph {
                let commits = (try? GitClient.log(in: root)) ?? []
                snapshot.entries = zip(commits, GraphLayout.compute(commits)).map { Entry(commit: $0, row: $1) }
            }
            snapshot.currentBranch = GitClient.currentBranch(root)
            snapshot.gitDirectory = GitClient.gitDirectory(root).map { FilePath.canonical(URL(fileURLWithPath: $0)).path }
            snapshot.topLevel = GitChanges.topLevel(of: root)
            if let top = snapshot.topLevel { snapshot.changes = (try? GitChanges.workTree(top: top)) ?? [] }
            snapshot.ignored = GitChanges.ignored(below: root)
            snapshot.branches = GitBranches.list(in: root)
            return snapshot
        }
    }

    /// The commit graph. Read only while `graphWanted`, and kept as it was last read otherwise: the panel
    /// asks for a new look when it is shown again.
    private(set) var entries: [Entry] = []
    /// The graph of this folder was read at least once, or the folder was found to be no repository. Until
    /// then an empty graph does not mean that there are no commits, nor `isRepository` that it is none.
    private(set) var graphWasRead = false
    private(set) var topLevel: URL?
    private(set) var changes: [ChangedFile] = []
    /// The same for the file tree, which marks the files and the folders they are in (`ChangedFile.marks`)
    private(set) var changeMarks: [String: ChangedFile.Status] = [:]
    /// The paths git ignores below the folder; the file tree dims them and what is in them
    private(set) var ignored: Set<String> = []
    /// The branches of the repository, for the menu that switches between them
    private(set) var branches: [Branch] = []
    /// The commit whose changed files are listed under it
    private(set) var selectedHash: String?
    /// Where the files of the selected commit come from; what a click on one of them asks the diff for
    private(set) var selectedSource: GitChanges.Source?
    /// The files the selected commit changed; nil until they have been read
    private(set) var selectedFiles: [ChangedFile]?
    private(set) var isRepository = false
    /// What the user has to allow before git is run in the folder; nil when there is nothing to ask
    private(set) var question: GitPermissions.Question?
    /// git is not run in the folder because its repository could not be looked at
    private(set) var isUnreadable = false
    private(set) var currentBranch: String?
    /// Whether git was found. True until the first look has finished, so that the "install git" notice does
    /// not flash at launch.
    private(set) var gitAvailable = true
    private(set) var gitDirectory: String?

    /// Whether a look reads the commit graph as well: while its panel is on screen (`Workspace` says so).
    /// The rest (branch, changes, ignored paths) is shown outside the panel and is always read.
    @ObservationIgnored var graphWanted = false
    /// Tests replace this to decide when a look finishes and what it finds. The flag is `graphWanted`.
    @ObservationIgnored var load: @MainActor (URL, Bool) async -> Snapshot = { root, graph in
        await Task.detached(priority: .userInitiated) { Snapshot.read(root, graph: graph) }.value
    }
    /// Reads the files a commit changed, in the repository with the given top folder
    @ObservationIgnored var loadFiles: @MainActor (URL, GitChanges.Source) async -> [ChangedFile] = { top, source in
        await Task.detached(priority: .userInitiated) { (try? GitChanges.files(of: source, top: top)) ?? [] }.value
    }
    /// Reads the list of changed files alone (one `git status`), in the repository with the given top folder;
    /// nil when git gave no answer
    @ObservationIgnored var loadChanges: @MainActor (URL) async -> [ChangedFile]? = { top in
        await Task.detached(priority: .utility) { try? GitChanges.workTree(top: top) }.value
    }
    /// How `refreshChanges` waits before it reads
    @ObservationIgnored var pause: @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    /// The wait before the list of changed files is read alone. What changes meanwhile is in the same read.
    nonisolated static let changesDelay = Duration.seconds(1)
    /// Advances whenever a read of the changed files starts, whole look or list alone: the one started last
    /// is the one whose list is used. Apart from `generation`, which a read of the list alone must not move
    /// (a whole look that is still running would be dropped, and the graph would stay old).
    @ObservationIgnored private var changesGeneration = 0
    @ObservationIgnored private var changesWanted = false
    @ObservationIgnored private var readingChanges = false
    @ObservationIgnored private var selection = 0
    /// Called when the git directory turns out to be another one (the file watcher has to follow it)
    @ObservationIgnored var onGitDirectoryChanged: (() -> Void)?
    @ObservationIgnored private var root: URL?
    @ObservationIgnored private var generation = 0

    /// The folder was switched. What is shown belongs to the previous folder and goes away at once, not when
    /// the new folder has been read.
    func reload(root: URL?) {
        if root != self.root {
            var cleared = Snapshot()
            cleared.gitAvailable = gitAvailable
            apply(cleared)
            graphWasRead = false
        }
        self.root = root
        refresh()
    }

    /// Looks at the repository again (something in the git directory changed, or the user asked)
    func refresh() {
        generation += 1
        changesGeneration += 1
        let wanted = generation, wantedChanges = changesGeneration
        guard let root else {
            apply(Snapshot())
            return
        }
        let load = load, graph = graphWanted
        Task { [weak self] in
            let snapshot = await load(root, graph)
            // A newer look was started, or the folder was switched: this one is stale
            guard let self, self.generation == wanted else { return }
            // The list of changed files was read alone since this look began: that one is newer
            self.apply(snapshot, changes: self.changesGeneration == wantedChanges)
        }
    }

    /// Reads the list of changed files again, and nothing else: one `git status` instead of the whole look.
    /// For the count on the panel's icon and the marks in the file tree, which are on screen while the panel is
    /// not. One read at a time,
    /// after a short wait; what is asked for meanwhile is answered by one more read after it.
    func refreshChanges() {
        guard isRepository else { return }
        changesWanted = true
        guard !readingChanges else { return }
        readingChanges = true
        let load = loadChanges, pause = pause
        Task { [weak self] in
            repeat {
                await pause(Self.changesDelay)
                guard let self, self.changesWanted, let top = self.topLevel else { break }
                self.changesWanted = false
                self.changesGeneration += 1
                let wanted = self.changesGeneration
                let changes = await load(top)
                // No answer keeps the list; a read that started later (or another folder) wins
                if let changes, self.changesGeneration == wanted, self.topLevel == top, self.changes != changes {
                    self.setChanges(changes)
                }
            } while self?.changesWanted == true
            self?.readingChanges = false
        }
    }

    /// Nobody follows the repository any more: a read of the changed files that has not begun is not made
    func dropPendingChanges() { changesWanted = false }

    /// Selects a commit and reads the files it changed; selecting it again closes its list
    func select(_ commit: Commit) {
        let again = selectedHash == commit.hash
        deselect()
        guard !again, let top = topLevel else { return }
        let source = GitChanges.Source.commit(hash: commit.hash, parent: commit.parents.first)
        selectedHash = commit.hash
        selectedSource = source
        let wanted = selection, load = loadFiles
        Task { [weak self] in
            let files = await load(top, source)
            // Another commit was selected meanwhile, or the folder was switched
            guard let self, self.selection == wanted else { return }
            self.selectedFiles = files
        }
    }

    private func deselect() {
        selection += 1
        selectedHash = nil
        selectedSource = nil
        selectedFiles = nil
    }

    private func setChanges(_ files: [ChangedFile]) {
        changes = files
        changeMarks = topLevel.map { ChangedFile.marks(of: files, top: $0) } ?? [:]
    }

    /// `changes` is false when the list of changed files in the snapshot is older than the one on screen
    private func apply(_ snapshot: Snapshot, changes applyChanges: Bool = true) {
        gitAvailable = snapshot.gitAvailable
        isRepository = snapshot.isRepository
        question = snapshot.question
        isUnreadable = snapshot.isUnreadable
        if let read = snapshot.entries {
            entries = read
            graphWasRead = true
        }
        let moved = topLevel != snapshot.topLevel
        topLevel = snapshot.topLevel
        // The files of the selected commit are named from the top: from another one the same path is another file
        if moved { deselect() }
        // Assigned only when it differs: the count on the panel's icon and the file tree read it. In another
        // repository than before, a list that was read alone since is of the one before.
        if moved || applyChanges && changes != snapshot.changes { setChanges(snapshot.changes) }
        // Assigned only when it differs: every row of the file tree reads it
        if ignored != snapshot.ignored { ignored = snapshot.ignored }
        if branches != snapshot.branches { branches = snapshot.branches }
        // The selected commit is gone (another folder, a rewritten history): so is its list
        if let selectedHash, !entries.contains(where: { $0.commit.hash == selectedHash }) { deselect() }
        currentBranch = snapshot.currentBranch
        if gitDirectory != snapshot.gitDirectory {
            gitDirectory = snapshot.gitDirectory
            onGitDirectoryChanged?()
        }
    }
}
