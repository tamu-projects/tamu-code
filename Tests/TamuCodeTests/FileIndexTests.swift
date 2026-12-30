import Foundation
import Testing
import TamuCore

@Suite(.enabled(if: GitClient.isAvailable)) struct FileIndexTests {
    /// A folder with `count` files, as a git repository or a plain folder
    private func make(_ count: Int, git: Bool) throws -> TempDir {
        if git {
            let repo = try TestRepo()
            for i in 0..<count { try repo.dir.file("d\(i % 2)/f\(i).txt") }
            return repo.dir
        }
        let dir = try TempDir()
        for i in 0..<count { try dir.file("d\(i % 2)/f\(i).txt") }
        return dir
    }

    @Test(arguments: [true, false]) func reportsFilesBeyondTheLimit(git: Bool) throws {
        let dir = try make(4, git: git)
        let listing = FileIndex.build(root: dir.url, limit: 3)
        #expect(listing.truncated)
        #expect(listing.files.count == 3)
        #expect(Set(listing.files).isSubset(of: ["d0/f0.txt", "d1/f1.txt", "d0/f2.txt", "d1/f3.txt"]))
        #expect(listing.files == listing.files.sorted())
    }

    @Test(arguments: [true, false]) func exactlyTheLimitIsNotTruncated(git: Bool) throws {
        let dir = try make(3, git: git)
        let listing = FileIndex.build(root: dir.url, limit: 3)
        #expect(!listing.truncated)
        #expect(listing.files == ["d0/f0.txt", "d0/f2.txt", "d1/f1.txt"])
    }

    /// Untracked files used to fill the limit before a single tracked file was listed
    @Test func trackedFilesComeBeforeUntrackedOnes() throws {
        let repo = try TestRepo()
        try repo.dir.file("z-tracked.txt")
        try repo.commit("first")
        for i in 0..<5 { try repo.dir.file("a-untracked\(i).txt") }
        let listing = FileIndex.build(root: repo.url, limit: 2)
        #expect(listing.truncated)
        #expect(listing.files.contains("z-tracked.txt"))
    }

    @Test func repositoryListingFollowsTheIgnoreRules() throws {
        let repo = try TestRepo()
        try repo.dir.file(".gitignore", "ignored/\n*.log\n")
        try repo.dir.file("src/a.swift")
        try repo.dir.file("ignored/b.swift")
        try repo.dir.file("debug.log")
        try repo.commit("first")
        try repo.dir.file("src/new.swift")
        #expect(FileIndex.build(root: repo.url).files == [".gitignore", "src/a.swift", "src/new.swift"])
    }

    @Test func walkSkipsDependencyAndBuildFolders() throws {
        let dir = try TempDir()
        try dir.file("src/a.swift")
        try dir.file("node_modules/pkg/index.js")
        try dir.file(".build/debug/x")
        try dir.file(".DS_Store")
        #expect(FileIndex.build(root: dir.url).files == ["src/a.swift"])
    }

    @Test func walkListsLinksAndHiddenFilesButDoesNotEnterPackagesOrLinks() throws {
        let dir = try TempDir()
        let outside = try TempDir()
        try outside.file("inner.txt")
        try dir.file(".env")
        try dir.file("My.app/Contents/Info.plist")
        try dir.file("v1.2/notes.txt") // a dot in the name does not make a package
        try dir.link("folder-link", to: outside.url.path)
        try dir.link("file-link", to: ".env")
        #expect(FileIndex.build(root: dir.url).files == [".env", "file-link", "folder-link", "v1.2/notes.txt"])
    }

    @Test func walkWorksThroughALinkedRoot() throws {
        let dir = try TempDir()
        try dir.file("real/a.txt")
        try dir.link("alias", to: "real")
        #expect(FileIndex.build(root: dir.path("alias")).files == ["a.txt"])
    }

    /// "The same list" is decided on UTF-8 bytes: the matcher sees a different normalization form as different text
    @Test func listingIdentityComparesBytes() {
        let composed = FileIndex.Listing(files: ["caf\u{E9}.txt"])
        let decomposed = FileIndex.Listing(files: ["cafe\u{301}.txt"])
        #expect(composed == decomposed)
        #expect(!composed.isIdentical(to: decomposed))
        #expect(composed.isIdentical(to: FileIndex.Listing(files: ["caf\u{E9}.txt"])))
        #expect(!composed.isIdentical(to: nil))
        #expect(!composed.isIdentical(to: FileIndex.Listing(files: ["caf\u{E9}.txt"], truncated: true)))
    }
}

@Suite struct FileListStateTests {
    private func listing(_ files: String...) -> FileIndex.Listing { FileIndex.Listing(files: files) }

    /// Runs one build. `during` is what happens while it runs.
    private func build(_ state: inout FileListState, _ new: FileIndex.Listing,
                       during: (inout FileListState) -> Void = { _ in }) throws -> FileListState.Outcome {
        let begun = state.begin()
        let ticket = try #require(begun)
        during(&state)
        return state.finish(ticket, new, changed: new != ticket.previous)
    }

    /// A list that was built is used even when files changed meanwhile: with changes going on, a list still
    /// arrives every time (it never did while such a build was thrown away)
    @Test func changesDuringABuildDoNotDiscardIt() throws {
        var state = FileListState()
        #expect(state.needsBuild)
        for round in 0..<5 {
            let new = listing("a.txt", "new\(round).txt")
            #expect(try build(&state, new) { $0.filesChanged() } == .updated)
            #expect(state.listing == new)
            #expect(state.needsBuild) // the change made during the build may be missing: build again later
        }
    }

    @Test func buildsSettleOnceChangesStop() throws {
        var state = FileListState()
        #expect(try build(&state, listing("a.txt")) == .updated)
        #expect(!state.needsBuild)
        state.filesChanged()
        #expect(state.needsBuild)
        #expect(state.listing == listing("a.txt")) // the stale list is used until the rebuild
        #expect(try build(&state, listing("a.txt")) == .unchanged)
        #expect(!state.needsBuild)
        state.filesChanged()
        #expect(try build(&state, listing("a.txt", "b.txt")) == .updated)
        #expect(state.listing == listing("a.txt", "b.txt"))
    }

    @Test func emptyListingCountsAsBuilt() throws {
        var state = FileListState()
        #expect(try build(&state, listing()) == .updated)
        #expect(state.listing == listing())
        #expect(!state.needsBuild)
    }

    @Test func rootChangeDropsTheListAndTheRunningBuild() throws {
        var state = FileListState()
        _ = try build(&state, listing("old.txt"))
        #expect(try build(&state, listing("old.txt", "old2.txt")) { $0.rootChanged() } == .discarded)
        #expect(state.listing == nil)
        #expect(state.needsBuild)
        #expect(try build(&state, listing("new.txt")) == .updated)
        #expect(state.listing == listing("new.txt"))
        // Coming back to the first folder does not revive a build that started before another folder was open
        let begun = state.begin()
        let ticket = try #require(begun)
        state.rootChanged()
        state.rootChanged()
        #expect(state.finish(ticket, listing("new.txt"), changed: false) == .discarded)
        #expect(state.listing == nil)
    }

    @Test func oneBuildAtATime() throws {
        var state = FileListState()
        let first = state.begin(), second = state.begin()
        let ticket = try #require(first)
        #expect(state.isBuilding)
        #expect(second == nil)
        _ = state.finish(ticket, listing("a.txt"), changed: true)
        #expect(!state.isBuilding)
        let third = state.begin()
        #expect(third != nil)
    }

    /// A list asked for during a build books a rebuild only when that build does not cover the latest changes
    @Test func requestDuringABuildIsRememberedOnlyIfThatBuildIsNotEnough() throws {
        var state = FileListState()
        _ = try build(&state, listing("a.txt"))
        state.filesChanged()
        let first = state.begin()
        let ticket = try #require(first)
        _ = state.begin() // the running build started after every change so far
        #expect(!state.rebuildRequested)
        state.filesChanged()
        #expect(!state.rebuildRequested) // a change alone books nothing
        _ = state.begin() // asked again after the change
        #expect(state.rebuildRequested)
        #expect(state.finish(ticket, listing("a.txt"), changed: false) == .unchanged)
        #expect(state.rebuildRequested)
        #expect(state.needsBuild)
        let second = state.begin()
        #expect(second != nil)
        #expect(!state.rebuildRequested) // starting clears the booking
    }
}
