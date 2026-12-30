import Foundation
import Testing
import TamuCore

@Suite struct GitDiffParsingTests {
    @Test func parsesHunks() {
        let diff = """
        @@ -0,0 +1,2 @@
        +a
        @@ -5 +7 @@
        -x
        +y
        @@ -10,3 +11,0 @@
        """
        #expect(GitDiff.parseHunks(diff) == [
            DiffMarker(kind: .added, line: 0, count: 2),
            DiffMarker(kind: .modified, line: 6, count: 1),
            DiffMarker(kind: .deleted, line: 11, count: 0),
        ])
    }

    private struct Unanswered: Error {}

    @Test func showFailureIsSortedIntoAbsentOrFailed() {
        let answered = GitClient.Failure(message: "", status: 128)
        // git did not answer at all: nothing is known
        #expect(GitDiff.lookup(afterShowFailure: Unanswered(), tracked: { true }, inWorkTree: { true }) == .failed)
        // Tracked, yet `show` failed: the object is unreadable
        #expect(GitDiff.lookup(afterShowFailure: answered, tracked: { true }, inWorkTree: { true }) == .failed)
        #expect(GitDiff.lookup(afterShowFailure: answered, tracked: { false }, inWorkTree: { true }) == .absent)
        // The index could not be listed: outside a repository it is absent, inside it is a failure
        #expect(GitDiff.lookup(afterShowFailure: answered, tracked: { throw answered }, inWorkTree: { false }) == .absent)
        #expect(GitDiff.lookup(afterShowFailure: answered, tracked: { throw answered }, inWorkTree: { true }) == .failed)
        #expect(GitDiff.lookup(afterShowFailure: answered, tracked: { throw answered }, inWorkTree: { throw answered }) == .absent)
        #expect(GitDiff.lookup(afterShowFailure: answered, tracked: { throw Unanswered() }, inWorkTree: { true }) == .failed)
    }
}

@Suite(.enabled(if: GitClient.isAvailable)) struct GitDiffTests {
    @Test func markersForChangedAndAddedLines() {
        let markers = GitDiff.markers(base: "a\nb\nc\n", current: "a\nB\nc\nd\n")
        #expect(markers == [DiffMarker(kind: .modified, line: 1, count: 1), DiffMarker(kind: .added, line: 3, count: 1)])
        #expect(GitDiff.markers(base: "a\n", current: "a\n").isEmpty)
    }

    @Test func deletingTheLastLineWithoutNewlineIsADeletion() {
        #expect(GitDiff.markers(base: "a\nb", current: "a") == [DiffMarker(kind: .deleted, line: 1, count: 0)])
    }

    @Test func canonicallyEquivalentChangeIsAChange() {
        #expect(!GitDiff.markers(base: "\u{E9}\n", current: "e\u{301}\n").isEmpty)
    }

    /// A user setting that joins nearby hunks must not change the markers, even when the settings are read
    @Test func userSettingsDoNotChangeTheHunks() throws {
        let dir = try TempDir()
        let config = try dir.file("gitconfig", "[diff]\n\tinterHunkContext = 10\n\tnoprefix = true\n[color]\n\tui = always\n")
        let markers = GitDiff.markers(base: "a\nb\nc\nd\n", current: "A\nb\nc\nD\n",
                                      environment: ["GIT_CONFIG_GLOBAL": config.path])
        #expect(markers == [DiffMarker(kind: .modified, line: 0, count: 1), DiffMarker(kind: .modified, line: 3, count: 1)])
    }

    @Test func indexContentOfTrackedUntrackedAndOutsideFiles() throws {
        let repo = try TestRepo()
        let tracked = try repo.dir.file("a.txt", "staged\r\n")
        try repo.commit("first")
        try Data("edited\n".utf8).write(to: tracked)
        #expect(GitDiff.indexContent(of: tracked, encoding: .utf8) == .content("staged\n"))
        #expect(GitDiff.indexContent(of: try repo.dir.file("new.txt"), encoding: .utf8) == .absent)
        let plain = try TempDir()
        #expect(GitDiff.indexContent(of: try plain.file("a.txt"), encoding: .utf8) == .absent)
    }

    /// The pathspec is literal: `f[1].txt` must not find `f1.txt`
    @Test func indexLookupDoesNotGlob() throws {
        let repo = try TestRepo()
        try repo.dir.file("f1.txt", "one\n")
        try repo.commit("first")
        #expect(GitDiff.indexContent(of: try repo.dir.file("f[1].txt", "x\n"), encoding: .utf8) == .absent)
    }

    /// For a tracked symbolic link the index holds the link, not the text: ask for the real file
    @Test func indexContentFollowsTheLinkToTheRealFile() throws {
        let repo = try TestRepo()
        try repo.dir.file("real.txt", "text\n")
        let link = try repo.dir.link("link.txt", to: "real.txt")
        try repo.commit("first")
        #expect(GitDiff.indexContent(of: link, encoding: .utf8) == .content("text\n"))
    }
}
