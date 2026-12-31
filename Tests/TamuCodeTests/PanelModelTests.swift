import Foundation
import Testing
import TamuCore
@testable import TamuCode

@MainActor
@Suite struct FileNodeTests {
    private func names(_ node: FileNode) -> [String] { (node.children ?? []).map(\.url.lastPathComponent) }

    @Test func childrenAreReadOnFirstExpansionFoldersFirst() throws {
        let dir = try TempDir()
        try dir.file("b.txt")
        try dir.file("A.txt")
        try dir.file("src/main.swift")
        try dir.file(".git/HEAD")
        try dir.file(".DS_Store")
        try dir.file(".gitignore")
        let root = FileNode(url: dir.url, isDirectory: true)
        #expect(root.children == nil)
        root.setExpanded(true)
        #expect(names(root) == ["src", ".gitignore", "A.txt", "b.txt"])
        #expect(root.children?.first?.children == nil) // not read until it is expanded
    }

    @Test func reloadKeepsWhatWasExpanded() throws {
        let dir = try TempDir()
        try dir.file("src/a.swift")
        let root = FileNode(url: dir.url, isDirectory: true)
        root.setExpanded(true)
        let src = try #require(root.children?.first)
        src.setExpanded(true)
        #expect(names(src) == ["a.swift"])

        try dir.file("src/b.swift")
        try dir.file("new.txt")
        // It says whether a listing changed, in whichever folder
        #expect(root.reloadLoaded(in: [dir.path("src").path]))
        #expect(names(src) == ["a.swift", "b.swift"])
        #expect(names(root) == ["src"]) // the root itself was not named
        #expect(root.reloadLoaded(in: [dir.url.path]))
        #expect(names(root) == ["src", "new.txt"])
        #expect(root.children?.first === src)
        #expect(src.isExpanded)
        // A file that was only written to: the folders are read again and list the same entries
        try dir.file("new.txt", "more")
        #expect(!root.reloadLoaded(in: [dir.url.path, dir.path("src").path]))
    }

    /// A file can come back as a folder of the same name, and a folder as a file (a switch of branches):
    /// the entry that was kept for the name is the other kind, and such a folder could not be opened
    @Test func anEntryThatBecameTheOtherKindIsMadeAnew() throws {
        let dir = try TempDir()
        try dir.file("thing", "a file\n")
        try dir.file("other/inner.txt")
        let root = FileNode(url: dir.url, isDirectory: true)
        root.setExpanded(true)
        #expect(root.children?.map(\.isDirectory) == [true, false])

        try FileManager.default.removeItem(at: dir.path("thing"))
        try dir.file("thing/inside.txt")
        try FileManager.default.removeItem(at: dir.path("other"))
        try dir.file("other", "a file now\n")
        // The names are the same as before, and still the tree changed
        #expect(root.reloadLoaded(in: [dir.url.path]))
        #expect(names(root) == ["thing", "other"])
        #expect(root.children?.map(\.isDirectory) == [true, false])
        let thing = try #require(root.children?.first)
        thing.setExpanded(true)
        #expect(names(thing) == ["inside.txt"])
    }

    /// Below a subtree that changed as a whole, every loaded folder is read again
    @Test func rescanReadsEveryLoadedFolderBelowIt() throws {
        let dir = try TempDir()
        try dir.file("a/b/one.txt")
        let root = FileNode(url: dir.url, isDirectory: true)
        root.setExpanded(true)
        let a = try #require(root.children?.first)
        a.setExpanded(true)
        let b = try #require(a.children?.first)
        b.setExpanded(true)
        try dir.file("a/b/two.txt")
        try dir.file("a/three.txt")
        root.reloadLoaded(in: [], under: [dir.path("a").path])
        #expect(names(a) == ["b", "three.txt"])
        #expect(names(b) == ["one.txt", "two.txt"])
    }
}

@MainActor
@Suite struct SearchModelTests {
    @MainActor private final class Harness {
        let model = SearchModel()
        let waits = Gate<Void>()
        let runs = Gate<Void>()
        var started: [(query: String, root: URL, cancel: CancellationFlag)] = []

        init() {
            model.sleep = { [self] _ in await waits.wait() }
            model.run = { [self] query, options, root, cancel in
                note(query, root, cancel)
                await runs.wait()
                // The real search, but deaf to cancellation: staleness has to be caught by the model itself
                return ProjectSearch.run(query: query, options: options, root: root)
            }
        }

        private func note(_ query: String, _ root: URL, _ cancel: CancellationFlag) { started.append((query, root, cancel)) }

        var paths: [String] { model.results.map(\.path) }
    }

    private func folder() throws -> TempDir {
        let dir = try TempDir()
        try dir.file("a.txt", "needle\n")
        try dir.file("b.txt", "other\nneedle again\n")
        return dir
    }

    @Test func searchStartsOnceTypingPauses() async throws {
        let dir = try folder()
        let h = Harness()
        h.model.reset(root: dir.url)
        #expect(!h.model.isSearching)
        h.model.query = "nee"
        h.model.query = "needle"
        #expect(h.model.isSearching)
        // Both waits are over (in whatever order they began): only the search for the latest query starts
        try await drain { h.waits.arrivals == 2 }
        h.waits.release(0)
        h.waits.release(1)
        try await drain { h.runs.arrivals == 1 }
        await drain()
        #expect(h.started.map(\.query) == ["needle"])
        h.runs.release(0)
        try await drain { !h.model.isSearching }
        #expect(h.paths == ["a.txt", "b.txt"])
        #expect(h.model.hitCount == 2)
    }

    /// To `==` on String an "é" and an "e" with a combining accent are one text; the search tells them
    /// apart. A query changed from the one to the other is a new query.
    @Test func aQueryThatOnlyChangesTheFormOfACharacterIsSearchedAgain() async throws {
        let dir = try folder()
        let h = Harness()
        h.model.reset(root: dir.url)
        h.model.query = "caf\u{E9}"
        try await drain { h.waits.arrivals == 1 }
        h.model.query = "cafe\u{301}"
        try await drain { h.waits.arrivals == 2 }
        h.waits.release(1)
        try await drain { h.runs.arrivals == 1 }
        #expect(Array(h.started[0].query.utf16) == Array("cafe\u{301}".utf16))
        h.runs.release(0)
        try await drain { !h.model.isSearching }
    }

    @Test func newSearchStopsTheRunningOneAndDropsItsResult() async throws {
        let dir = try folder()
        let h = Harness()
        h.model.reset(root: dir.url)
        h.model.query = "needle"
        try await drain { h.waits.arrivals == 1 }
        h.waits.release(0)
        try await drain { h.runs.arrivals == 1 }
        #expect(!h.started[0].cancel.isCancelled)

        h.model.query = "other"
        #expect(h.started[0].cancel.isCancelled)
        try await drain { h.waits.arrivals == 2 }
        h.waits.release(1)
        try await drain { h.runs.arrivals == 2 }
        h.runs.release(1)
        try await drain { !h.model.isSearching }
        #expect(h.paths == ["b.txt"])
        h.runs.release(0) // the older search finishes last
        await drain()
        #expect(h.paths == ["b.txt"])
    }

    @Test func switchingTheFolderDropsResultsAndSearchesThere() async throws {
        let dir = try folder()
        let other = try TempDir()
        try other.file("elsewhere.txt", "needle\n")
        let h = Harness()
        h.model.reset(root: dir.url)
        h.model.query = "needle"
        try await drain { h.waits.arrivals == 1 }
        h.waits.release(0)
        try await drain { h.runs.arrivals == 1 }

        h.model.reset(root: other.url)
        #expect(h.model.results.isEmpty)
        try await drain { h.waits.arrivals == 2 }
        h.runs.release(0) // the search in the old folder
        await drain()
        #expect(h.model.results.isEmpty)
        h.waits.release(1)
        try await drain { h.runs.arrivals == 2 }
        #expect(h.started[1].root == other.url)
        h.runs.release(1)
        try await drain { !h.model.isSearching }
        #expect(h.paths == ["elsewhere.txt"])
    }

    @Test func emptyQueryOrNoFolderShowsNothing() async throws {
        let dir = try folder()
        let h = Harness()
        h.model.query = "needle" // no folder yet
        #expect(!h.model.isSearching)
        #expect(h.waits.arrivals == 0)
        h.model.reset(root: dir.url)
        try await drain { h.waits.arrivals == 1 }
        h.waits.release(0)
        try await drain { h.runs.arrivals == 1 }
        h.runs.release(0)
        try await drain { !h.model.isSearching }
        #expect(h.paths == ["a.txt", "b.txt"])
        h.model.query = ""
        #expect(h.model.results.isEmpty)
        #expect(!h.model.isSearching)
    }

    @Test func changingAnOptionSearchesAgain() async throws {
        let dir = try folder()
        let h = Harness()
        h.model.reset(root: dir.url)
        h.model.query = "NEEDLE"
        try await drain { h.waits.arrivals == 1 }
        h.model.options.caseSensitive = true
        try await drain { h.waits.arrivals == 2 }
        h.waits.release(1)
        try await drain { h.runs.arrivals == 1 }
        h.runs.release(0)
        try await drain { !h.model.isSearching }
        #expect(h.model.results.isEmpty)
    }
}

@MainActor
@Suite struct GitGraphModelTests {
    private let folderA = URL(fileURLWithPath: "/w/a")
    private let folderB = URL(fileURLWithPath: "/w/b")

    private func snapshot(branch: String, gitDirectory: String) -> GitGraphModel.Snapshot {
        GitGraphModel.Snapshot(gitAvailable: true, isRepository: true, entries: [], currentBranch: branch,
                               gitDirectory: gitDirectory)
    }

    @Test func snapshotOfThePreviousFolderIsDropped() async throws {
        // One gate per folder: two reads under way at once reach their gates in no particular order
        let readsOfA = Gate<GitGraphModel.Snapshot>()
        let readsOfB = Gate<GitGraphModel.Snapshot>()
        let model = GitGraphModel()
        model.load = { [folderA] root, _ in root == folderA ? await readsOfA.wait() : await readsOfB.wait() }
        var changes = 0
        model.onGitDirectoryChanged = { changes += 1 }
        model.reload(root: folderA)
        model.reload(root: folderB)
        try await drain { readsOfA.arrivals == 1 && readsOfB.arrivals == 1 }
        readsOfB.release(0, snapshot(branch: "b", gitDirectory: "/w/b/.git"))
        try await drain { model.currentBranch == "b" }
        readsOfA.release(0, snapshot(branch: "a", gitDirectory: "/w/a/.git"))
        await drain()
        #expect(model.currentBranch == "b")
        #expect(model.gitDirectory == "/w/b/.git")
        #expect(changes == 1)

        // A refresh that finds the same git directory does not report a change
        model.refresh()
        try await drain { readsOfB.arrivals == 2 }
        readsOfB.release(1, snapshot(branch: "b2", gitDirectory: "/w/b/.git"))
        try await drain { model.currentBranch == "b2" }
        #expect(changes == 1)
    }

    @Test func closingTheFolderClearsEverything() async throws {
        let gate = Gate<GitGraphModel.Snapshot>()
        let model = GitGraphModel()
        model.load = { _, _ in await gate.wait() }
        model.reload(root: folderA)
        try await drain { gate.arrivals == 1 }
        gate.release(0, snapshot(branch: "a", gitDirectory: "/w/a/.git"))
        try await drain { model.isRepository }
        model.refresh() // still under way when the folder closes
        try await drain { gate.arrivals == 2 }
        model.reload(root: nil)
        #expect(!model.isRepository)
        #expect(model.gitDirectory == nil)
        gate.release(1, snapshot(branch: "late", gitDirectory: "/w/a/.git"))
        await drain()
        #expect(model.currentBranch == nil)
    }

    private func commit(_ hash: String, parents: [String] = []) -> Commit {
        Commit(hash: hash, parents: parents, author: "Test", date: Date(timeIntervalSince1970: 0), refs: [], subject: hash)
    }

    /// A model that shows the given commits of a repository at `folderA`
    private func model(showing commits: [Commit]) async throws -> GitGraphModel {
        let model = GitGraphModel()
        var snapshot = snapshot(branch: "main", gitDirectory: "/w/a/.git")
        snapshot.entries = zip(commits, GraphLayout.compute(commits)).map { GitGraphModel.Entry(commit: $0, row: $1) }
        snapshot.topLevel = folderA
        model.load = { [snapshot] _, _ in snapshot }
        model.reload(root: folderA)
        try await drain { model.entries.count == commits.count }
        return model
    }

    @Test func selectingACommitListsItsFilesAndALateListIsDropped() async throws {
        let first = commit("aaaa"), second = commit("bbbb", parents: ["aaaa"])
        let model = try await model(showing: [second, first])
        // One gate per commit: the two reads are under way at the same time
        let filesOfFirst = Gate<[ChangedFile]>(), filesOfSecond = Gate<[ChangedFile]>()
        var asked: [GitChanges.Source] = []
        model.loadFiles = { _, source in
            asked.append(source)
            return source == .commit(hash: "aaaa", parent: nil) ? await filesOfFirst.wait() : await filesOfSecond.wait()
        }
        model.select(first)
        #expect(model.selectedHash == "aaaa")
        #expect(model.selectedFiles == nil)
        model.select(second)
        try await drain { filesOfFirst.arrivals == 1 && filesOfSecond.arrivals == 1 }
        // The first parent is what a commit is compared with; a commit without one has none
        #expect(Set(asked) == [.commit(hash: "aaaa", parent: nil), .commit(hash: "bbbb", parent: "aaaa")])

        filesOfSecond.release(0, [ChangedFile(path: "b.txt", status: .added)])
        try await drain { model.selectedFiles != nil }
        filesOfFirst.release(0, [ChangedFile(path: "a.txt", status: .added)])
        await drain()
        #expect(model.selectedHash == "bbbb")
        #expect(model.selectedSource == .commit(hash: "bbbb", parent: "aaaa"))
        #expect(model.selectedFiles == [ChangedFile(path: "b.txt", status: .added)])

        // Selecting it again closes its list
        model.select(second)
        #expect(model.selectedHash == nil)
        #expect(model.selectedFiles == nil)
    }

    @Test func theSelectionGoesWhenItsCommitDoes() async throws {
        let only = commit("aaaa")
        let model = try await model(showing: [only])
        let files = Gate<[ChangedFile]>()
        model.loadFiles = { _, _ in await files.wait() }
        model.select(only)
        try await drain { files.arrivals == 1 }

        var empty = snapshot(branch: "main", gitDirectory: "/w/a/.git")
        empty.topLevel = folderA
        model.load = { [empty] _, _ in empty }
        model.refresh()
        try await drain { model.entries.isEmpty }
        #expect(model.selectedHash == nil)
        files.release(0, [ChangedFile(path: "a.txt", status: .added)])
        await drain()
        #expect(model.selectedFiles == nil)
    }

    /// Before the first look has finished the panel must not say "not a repository": nobody knows yet. After
    /// it, a folder that is none is told from one whose graph was not read.
    @Test func aFolderIsNoRepositoryOnlyOnceItWasLookedAt() async throws {
        let gate = Gate<GitGraphModel.Snapshot>()
        let model = GitGraphModel()
        model.load = { _, _ in await gate.wait() }
        model.reload(root: folderA)
        try await drain { gate.arrivals == 1 }
        #expect(!model.isRepository && !model.graphWasRead)
        gate.release(0, GitGraphModel.Snapshot()) // no repository
        try await drain { model.graphWasRead }
        #expect(!model.isRepository)

        model.reload(root: folderB)
        #expect(!model.isRepository && !model.graphWasRead)
        try await drain { gate.arrivals == 2 }
        var repository = snapshot(branch: "main", gitDirectory: "/w/b/.git")
        repository.entries = nil
        gate.release(1, repository)
        try await drain { model.isRepository }
        #expect(!model.graphWasRead)
    }

    /// Nobody looks at the graph while the panel is away: a look then leaves the one that was read, with what
    /// is selected in it, and brings the rest
    @Test func aLookWithoutTheGraphKeepsTheOneThatWasRead() async throws {
        let only = commit("aaaa")
        let model = try await model(showing: [only])
        #expect(model.graphWasRead)
        model.select(only)
        var asked: [Bool] = []
        var rest = snapshot(branch: "other", gitDirectory: "/w/a/.git")
        rest.entries = nil
        rest.topLevel = folderA
        model.load = { [rest] _, graph in
            asked.append(graph)
            return rest
        }
        model.refresh()
        try await drain { model.currentBranch == "other" }
        #expect(model.entries.map(\.id) == ["aaaa"])
        #expect(model.selectedHash == "aaaa")
        model.graphWanted = true
        model.refresh()
        try await drain { asked.count == 2 }
        #expect(asked == [false, true])

        // Another folder: its graph was not read yet, and the old one is gone at once
        model.reload(root: folderB)
        #expect(model.entries.isEmpty)
        #expect(!model.graphWasRead)
    }

    /// A repository was made in the open folder while the graph was not on screen: the files listed under the selected
    /// commit are named from the top of the one before, and in the new one the same path is another file
    @Test func theFilesOfACommitGoWhenTheRepositoryIsAnotherOne() async throws {
        let only = commit("aaaa")
        let model = try await model(showing: [only])
        model.loadFiles = { _, _ in [ChangedFile(path: "a.txt", status: .modified)] }
        model.select(only)
        try await drain { model.selectedFiles != nil }

        var inner = snapshot(branch: "main", gitDirectory: "/w/a/b/.git")
        inner.entries = nil
        inner.topLevel = folderA.appendingPathComponent("b")
        model.load = { [inner] _, _ in inner }
        model.refresh()
        try await drain { model.topLevel == inner.topLevel }
        #expect(model.selectedFiles == nil)
    }

    @Test(.enabled(if: GitClient.isAvailable)) func readsARealRepository() throws {
        let repo = try TestRepo()
        try repo.dir.file("a.txt", "one\n")
        try repo.commit("first")
        try repo.dir.file("a.txt", "two\n")
        try repo.commit("second")
        let snapshot = GitGraphModel.Snapshot.read(repo.url)
        #expect(snapshot.gitAvailable)
        #expect(snapshot.isRepository)
        #expect(snapshot.entries?.map(\.commit.subject) == ["second", "first"])
        // Without the graph, everything else is the same
        let rest = GitGraphModel.Snapshot.read(repo.url, graph: false)
        #expect(rest.entries == nil)
        #expect(rest.isRepository)
        #expect(rest.currentBranch == "main")
        #expect(rest.gitDirectory == snapshot.gitDirectory)
        #expect(rest.topLevel == snapshot.topLevel)
        #expect(rest.branches == snapshot.branches)
        #expect(snapshot.currentBranch == "main")
        #expect(snapshot.gitDirectory == repo.dir.path(".git").path)
        // A subfolder belongs to the repository; its git directory lies outside it
        let sub = try repo.dir.folder("sub")
        #expect(GitGraphModel.Snapshot.read(sub).gitDirectory == repo.dir.path(".git").path)
        // What differs from the last commit is listed from the top of the repository, whatever folder is open
        #expect(snapshot.changes.isEmpty)
        try repo.dir.file("a.txt", "three\n")
        let changed = GitGraphModel.Snapshot.read(sub)
        #expect(changed.changes == [ChangedFile(path: "a.txt", status: .modified)])
        #expect(changed.topLevel?.path == repo.url.path)

        let plain = try TempDir()
        let none = GitGraphModel.Snapshot.read(plain.url)
        #expect(!none.isRepository)
        #expect(none.entries?.isEmpty == true)
        #expect(none.gitDirectory == nil)
        #expect(none.topLevel == nil)
    }
}

@MainActor
@Suite struct DiffModelTests {
    private func target(_ path: String) -> DiffModel.Target {
        DiffModel.Target(file: ChangedFile(path: path, status: .modified), source: .workTree,
                         top: URL(fileURLWithPath: "/w/a"))
    }

    private func diff(_ text: String) -> GitChanges.Diff {
        GitChanges.Diff(lines: [DiffLine(kind: .added, text: text, newNumber: 1)])
    }

    @Test func aDiffAskedForEarlierDoesNotReplaceTheOneShown() async throws {
        // One gate per file: the two reads are under way at the same time
        let readsOfA = Gate<GitChanges.Diff?>(), readsOfB = Gate<GitChanges.Diff?>()
        let model = DiffModel()
        model.load = { target in target.file.path == "a.txt" ? await readsOfA.wait() : await readsOfB.wait() }
        model.show(target("a.txt"))
        model.show(target("b.txt"))
        #expect(model.target == target("b.txt"))
        #expect(model.state == .loading)
        try await drain { readsOfA.arrivals == 1 && readsOfB.arrivals == 1 }
        readsOfB.release(0, diff("b"))
        try await drain { model.state != .loading }
        readsOfA.release(0, diff("a"))
        await drain()
        #expect(model.state == .loaded(diff("b")))
    }

    @Test func aDiffThatArrivesAfterClosingIsDropped() async throws {
        let gate = Gate<GitChanges.Diff?>()
        let model = DiffModel()
        model.load = { _ in await gate.wait() }
        model.show(target("a.txt"))
        try await drain { gate.arrivals == 1 }
        model.close()
        gate.release(0, diff("a"))
        await drain()
        #expect(model.target == nil)
        #expect(model.state == .loading)
    }

    @Test func aDiffThatCouldNotBeReadSaysSo() async throws {
        let model = DiffModel()
        model.load = { _ in nil }
        model.show(target("a.txt"))
        try await drain { model.state != .loading }
        #expect(model.state == .failed)
    }

    @Test(.enabled(if: GitClient.isAvailable)) func readsTheDiffOfARealFile() async throws {
        let repo = try TestRepo()
        try repo.dir.file("a.txt", "one\n")
        try repo.commit("first")
        try repo.dir.file("a.txt", "two\n")
        let model = DiffModel()
        model.show(DiffModel.Target(file: ChangedFile(path: "a.txt", status: .modified), source: .workTree, top: repo.url))
        // git runs for real here: its result arrives from outside the test
        try await settle { model.state != .loading }
        guard case .loaded(let diff) = model.state else {
            Issue.record("the diff was not read: \(model.state)")
            return
        }
        #expect(diff.lines.filter { $0.kind == .added }.map(\.text) == ["two"])
    }
}
