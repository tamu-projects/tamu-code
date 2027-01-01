import Foundation
import Testing
import TamuCore
@testable import TamuCode

@Suite struct UnifiedDiffTests {
    private func parse(_ text: String) -> [DiffLine] {
        var parser = UnifiedDiff()
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) { parser.append(String(line)) }
        return parser.lines
    }

    @Test func linesGetTheirKindAndNumbersAndTheHeaderIsLeftOut() {
        let lines = parse("""
        diff --git a/a.txt b/a.txt
        index 1111111..2222222 100644
        --- a/a.txt
        +++ b/a.txt
        @@ -3,4 +3,5 @@ func f() {
         three
        -four
        +FOUR
        +four and a half
         five
         six
        """)
        #expect(lines.map(\.kind) == [.hunk, .context, .removed, .added, .added, .context, .context])
        #expect(lines.map(\.text) == ["@@ -3,4 +3,5 @@ func f() {", "three", "four", "FOUR", "four and a half", "five", "six"])
        #expect(lines.map(\.oldNumber) == [nil, 3, 4, nil, nil, 5, 6])
        #expect(lines.map(\.newNumber) == [nil, 3, nil, 4, 5, 6, 7])
    }

    /// A removed line "-- x" reads "--- x" in the diff, like the header of a file
    @Test func aChangedLineThatLooksLikeAHeaderIsStillAChange() {
        let lines = parse("""
        --- a/a.sql
        +++ b/a.sql
        @@ -1,2 +1,2 @@
        --- a comment
        +++ another
         select 1
        @@ -9 +9 @@
        -x
        +y
        """)
        #expect(lines.map(\.kind) == [.hunk, .removed, .added, .context, .hunk, .removed, .added])
        #expect(lines[1].text == "-- a comment")
        #expect(lines[2].text == "++ another")
        #expect(lines[5].oldNumber == 9)
        #expect(lines[6].newNumber == 9)
    }

    /// Where "open file" goes from a diff
    @Test func theFirstChangeIsFoundInTheNewVersion() {
        func place(_ text: String) -> Int? { GitChanges.Diff(lines: parse(text)).firstChangedLine }
        #expect(place("@@ -3,3 +3,4 @@\n three\n-four\n+FOUR\n+more\n five") == 4)
        #expect(place("@@ -3,3 +3,2 @@\n three\n-four\n five") == 4) // the line that is there now
        #expect(place("@@ -8,3 +8,2 @@\n eight\n nine\n-ten") == 10) // the end of the file is gone, or the diff was cut here
        #expect(place("@@ -1,2 +1,3 @@\n+zero\n one\n two") == 1)
        #expect(place("@@ -1,2 +0,0 @@\n-one\n-two") == 1) // nothing is left
        #expect(place("Binary files a/i.png and b/i.png differ") == nil)
        #expect(place("") == nil)
    }

    @Test func whatGitSaysAboutTheFileIsKeptAsANote() {
        let ending = parse("@@ -1 +1 @@\n-a\n\\ No newline at end of file\n+b\r")
        #expect(ending.map(\.kind) == [.hunk, .removed, .note, .added])
        #expect(ending[2].text == "No newline at end of file")
        #expect(ending[3].text == "b") // the CR of a CRLF file is not shown
        let binary = parse("diff --git a/i.png b/i.png\nindex 1..2 100644\nBinary files a/i.png and b/i.png differ")
        #expect(binary == [DiffLine(kind: .note, text: "Binary files a/i.png and b/i.png differ")])
    }
}

@Suite struct ChangedFileNameTests {
    /// What is not UTF-8 in a name is replaced for showing, and the file is known to be called otherwise
    @Test func aNameThatIsNotUTF8IsToldFromTheOneItIsShownAs() {
        let wrong = Data([0x63, 0x61, 0x66, 0xE9]), right = Data("caf\u{FFFD}".utf8)
        let status = GitChanges.parseStatus(Data(" M ".utf8) + wrong + [0] + Data("?? ".utf8) + right + [0])
        #expect(status == [ChangedFile(path: "caf\u{FFFD}", status: .modified, isExact: false),
                           ChangedFile(path: "caf\u{FFFD}", status: .untracked)])
        let commit = GitChanges.parseNameStatus(Data("A\0".utf8) + wrong + Data("\0D\0".utf8) + right + [0])
        #expect(commit == [ChangedFile(path: "caf\u{FFFD}", status: .added, isExact: false),
                           ChangedFile(path: "caf\u{FFFD}", status: .deleted)])
        // Asked for by the name it is shown as, git would answer for the other file
        let failure = #expect(throws: GitClient.Failure.self) {
            try GitChanges.diff(of: commit[0], from: .workTree, top: FileManager.default.temporaryDirectory)
        }
        #expect(failure?.message == "not a name git knows") // git was not asked at all
    }
}

@Suite(.enabled(if: GitClient.isAvailable)) struct GitChangesTests {
    private let environment = TestRepo.environment

    private func changes(_ repo: TestRepo) throws -> [String: ChangedFile.Status] {
        let files = try GitChanges.workTree(top: repo.url, environment: environment)
        return Dictionary(uniqueKeysWithValues: files.map { ($0.path, $0.status) })
    }

    private func diff(_ repo: TestRepo, _ path: String, _ status: ChangedFile.Status,
                      from source: GitChanges.Source = .workTree, limit: Int = GitChanges.lineLimit) throws -> GitChanges.Diff {
        try GitChanges.diff(of: ChangedFile(path: path, status: status), from: source, top: repo.url, limit: limit,
                            environment: environment)
    }

    private func texts(_ diff: GitChanges.Diff, _ kind: DiffLine.Kind) -> [String] {
        diff.lines.filter { $0.kind == kind }.map(\.text)
    }

    @Test func theWorkTreeListsWhatDiffersFromTheLastCommit() throws {
        let repo = try TestRepo()
        try repo.dir.file("kept.txt", "same\n")
        try repo.dir.file("edited.txt", "one\n")
        try repo.dir.file("gone.txt", "bye\n")
        try repo.dir.file("moved.txt", "moving\n")
        try repo.commit("first")
        try repo.dir.file("edited.txt", "two\n")
        try FileManager.default.removeItem(at: repo.dir.path("gone.txt"))
        try repo.git("mv", "moved.txt", "moved here.txt")
        try repo.dir.file("staged.txt", "new\n")
        try repo.git("add", "staged.txt")
        try repo.dir.file("new folder/日本語 [1].txt", "untracked\n")

        // A rename is a deleted file and an added one; an untracked folder is listed file by file
        #expect(try changes(repo) == [
            "edited.txt": .modified, "gone.txt": .deleted, "moved.txt": .deleted, "moved here.txt": .added,
            "staged.txt": .added, "new folder/日本語 [1].txt": .untracked,
        ])
        #expect(texts(try diff(repo, "edited.txt", .modified), .removed) == ["one"])
        #expect(texts(try diff(repo, "edited.txt", .modified), .added) == ["two"])
        #expect(texts(try diff(repo, "gone.txt", .deleted), .removed) == ["bye"])
        #expect(texts(try diff(repo, "staged.txt", .added), .added) == ["new"])
        #expect(texts(try diff(repo, "new folder/日本語 [1].txt", .untracked), .added) == ["untracked"])
    }

    /// The app watches the git directory. A read that wrote the index would trigger the next read, forever.
    @Test func readingTheChangesLeavesTheIndexAlone() throws {
        let repo = try TestRepo()
        let file = try repo.dir.file("a.txt", "one\n")
        try repo.commit("first")
        // Same content, new modification date: git would like to note that in the index
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 120)], ofItemAtPath: file.path)
        let index = repo.dir.path(".git/index").path
        func stamp() throws -> [String] {
            let attributes = try FileManager.default.attributesOfItem(atPath: index)
            return ["\(attributes[.modificationDate]!)", "\(attributes[.systemFileNumber]!)"]
        }
        let before = try stamp()
        #expect(try changes(repo).isEmpty)
        #expect(try diff(repo, "a.txt", .modified).lines.isEmpty)
        #expect(GitChanges.ignored(below: repo.url, environment: environment).isEmpty)
        #expect(try stamp() == before)
    }

    /// With a split index (`core.splitIndex`) git notes on the shared part that it was read: every read
    /// gives the file a new date, whatever is done to keep reads from writing. The app must not take that
    /// for a change of the repository, or each of its reads brings the next.
    @Test func readingARepositoryWithASplitIndexIsNotTakenForAChangeOfIt() throws {
        let repo = try TestRepo()
        try repo.git("config", "core.splitIndex", "true")
        let file = try repo.dir.file("a.txt", "one\n")
        try repo.commit("first")
        let gitDirectory = repo.dir.path(".git")
        // Everything in the git directory but the objects, with an old date, so that a new one shows
        func stamps() throws -> [String: Date] {
            var found: [String: Date] = [:]
            let walker = try #require(FileManager.default.enumerator(at: gitDirectory, includingPropertiesForKeys: [.isRegularFileKey]))
            for case let entry as URL in walker where !entry.path.contains("/objects/") {
                guard (try? entry.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                found[entry.path] = try FileManager.default.attributesOfItem(atPath: entry.path)[.modificationDate] as? Date
            }
            return found
        }
        let old = Date(timeIntervalSince1970: 1_000_000_000)
        for path in try stamps().keys { try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: path) }
        let before = try stamps()
        #expect(before.keys.contains { $0.contains("/sharedindex.") })

        #expect(try changes(repo).isEmpty)
        #expect(GitChanges.ignored(below: repo.url, environment: environment).isEmpty)
        #expect(GitBranches.list(in: repo.url, environment: environment).map(\.name) == ["main"])
        #expect(Blame.read(file, environment: environment)?.lines.count == 1)

        let after = try stamps()
        let touched = after.filter { before[$0.key] != $0.value }.map(\.key)
        // The premise: git did touch something (if it stops doing so, this test says nothing any more)
        #expect(!touched.isEmpty)
        let events = touched.map { FileWatcher.Event(path: $0) }
        #expect(!FileChanges(events, root: repo.url.path, gitDirectory: gitDirectory.path).gitChanged, "\(touched)")
    }

    @Test func anIgnoredFolderIsNamedAloneAndIgnoredFilesOneByOne() throws {
        let repo = try TestRepo()
        try repo.dir.file(".gitignore", "dist/\n*.log\n")
        try repo.dir.file("keep.txt")
        try repo.dir.file("sub/keep.txt")
        try repo.commit("first")
        try repo.dir.file("dist/a.js")
        try repo.dir.file("dist/deep/b.js")
        try repo.dir.file("x.log")
        try repo.dir.file("sub/y.log")
        try repo.dir.file("untracked.txt") // not committed, but not ignored either

        let root = repo.url.path
        #expect(GitChanges.ignored(below: repo.url, environment: environment)
            == [root + "/dist", root + "/x.log", root + "/sub/y.log"])
        // With a folder of the repository open, the paths start at that folder and cover only what is in it
        let sub = repo.dir.path("sub")
        #expect(GitChanges.ignored(below: sub, environment: environment) == [sub.path + "/y.log"])
    }

    @Test func nothingIsIgnoredOutsideARepository() throws {
        let dir = try TempDir()
        try dir.file(".gitignore", "*.log\n")
        try dir.file("x.log")
        #expect(GitChanges.ignored(below: dir.url, environment: environment).isEmpty)
    }

    @Test func pathsAreCountedFromTheTopOfTheRepositoryWhateverFolderIsOpen() throws {
        let repo = try TestRepo()
        try repo.dir.file("a.txt", "top\n")
        try repo.dir.file("sub/a.txt", "inner\n")
        try repo.commit("first")
        try repo.dir.file("sub/a.txt", "inner changed\n")

        let top = try #require(GitChanges.topLevel(of: repo.dir.path("sub")))
        #expect(top.resolvingSymlinksInPath().path == repo.url.resolvingSymlinksInPath().path)
        let files = try GitChanges.workTree(top: top, environment: environment)
        #expect(files == [ChangedFile(path: "sub/a.txt", status: .modified)])
        #expect(files[0].name == "a.txt")
        #expect(files[0].folder == "sub")
        let shown = try GitChanges.diff(of: files[0], from: .workTree, top: top, environment: environment)
        #expect(texts(shown, .added) == ["inner changed"])
        #expect(GitChanges.topLevel(of: try TempDir().url) == nil)
    }

    /// What the file tree looks up by the paths it has itself
    @Test func aChangeIsMarkedOnTheFileAndOnTheFoldersItIsIn() throws {
        let top = URL(fileURLWithPath: "/w/repo")
        func marks(_ files: [(String, ChangedFile.Status)], top: URL = top) -> [String: ChangedFile.Status] {
            ChangedFile.marks(of: files.map { ChangedFile(path: $0.0, status: $0.1) }, top: top)
        }
        #expect(marks([("a.txt", .modified)]) == ["/w/repo/a.txt": .modified])
        // A folder says what matters most of all that is in it, in whatever order it comes
        let mixed: [(String, ChangedFile.Status)] = [("a/new.txt", .untracked), ("a/b/edited.txt", .modified), ("a/c/both.txt", .conflicted)]
        let expected: [String: ChangedFile.Status] = [
            "/w/repo/a": .conflicted, "/w/repo/a/new.txt": .untracked, "/w/repo/a/b": .modified, "/w/repo/a/b/edited.txt": .modified,
            "/w/repo/a/c": .conflicted, "/w/repo/a/c/both.txt": .conflicted,
        ]
        #expect(marks(mixed) == expected && marks(mixed.reversed()) == expected)
        // What is gone has no row: only its folder is marked. A file can be untracked again at the same path.
        #expect(marks([("a/gone.txt", .deleted)]) == ["/w/repo/a": .modified])
        #expect(marks([("b.txt", .deleted), ("b.txt", .untracked)]) == ["/w/repo/b.txt": .untracked])
        // A file in the place of a folder says what it is, not what was in the folder
        let replaced: [(String, ChangedFile.Status)] = [("a/pkg", .added), ("a/pkg/old.txt", .deleted)]
        for files in [replaced, replaced.reversed()] { #expect(marks(files) == ["/w/repo/a/pkg": .added, "/w/repo/a": .modified]) }
        // A repository in this one, names that make one character with the slash after or before them, the root of the disk
        #expect(marks([("sub/inner/", .untracked)]) == ["/w/repo/sub/inner": .untracked, "/w/repo/sub": .untracked])
        #expect(marks([("sub/inner\u{600}/", .untracked)]) == ["/w/repo/sub/inner\u{600}": .untracked, "/w/repo/sub": .untracked])
        #expect(marks([("a/\u{301}b", .added)])["/w/repo/a"] == .added)
        #expect(marks([("a/b", .added)], top: URL(fileURLWithPath: "/")) == ["/a/b": .added, "/a": .added])
    }

    /// The paths of the tree come from the disk, those of the marks from git
    @MainActor
    @Test func theMarksAreFoundByThePathsOfTheFileTree() throws {
        let repo = try TestRepo()
        try repo.dir.file("プロジェクト/é/edited.txt", "one\n")
        try repo.commit("first")
        try repo.dir.file("プロジェクト/é/edited.txt", "two\n")
        try repo.dir.file("プロジェクト/が.txt", "new\n")
        // A folder below the top is open
        let root = FileNode(url: FilePath.canonical(repo.dir.path("プロジェクト")), isDirectory: true)
        root.setExpanded(true)
        let folder = try #require(root.children?.first), new = try #require(root.children?.last)
        folder.setExpanded(true)
        let edited = try #require(folder.children?.first)
        let top = try #require(GitChanges.topLevel(of: root.url))
        let marks = ChangedFile.marks(of: try GitChanges.workTree(top: top, environment: environment), top: top)
        #expect([folder, edited, new].map { marks[$0.url.path] } == [.modified, .modified, .untracked])
    }

    /// git ends what it prints with a newline, and a folder's name can end with one too: one is git's
    @Test func aFolderWhoseNameEndsWithALineBreakIsNamedWhole() throws {
        for name in ["folder\n", "folder\r", "folder "] {
            let dir = try TempDir()
            let folder = try dir.folder(name)
            _ = try GitClient.run(["init", "-q"], in: folder, environment: environment)
            #expect(GitChanges.topLevel(of: folder)?.path == folder.path)
            #expect(GitClient.gitDirectory(folder) == folder.path + "/.git")
        }
    }

    /// `f[1].txt` as a pattern would match `f1.txt`
    @Test func aNameIsNeverReadAsAPattern() throws {
        let repo = try TestRepo()
        try repo.dir.file("f1.txt", "one\n")
        try repo.dir.file("f[1].txt", "bracket\n")
        try repo.commit("first")
        try repo.dir.file("f1.txt", "two\n")
        #expect(try diff(repo, "f[1].txt", .modified).lines.isEmpty)
        #expect(texts(try diff(repo, "f1.txt", .modified), .added) == ["two"])
    }

    /// A line that is cut for display is said to be cut, like a diff that is cut after too many lines
    @Test func aLineThatWasCutIsSaidToBeCut() throws {
        let repo = try TestRepo()
        try repo.dir.file("a.txt", "short\n")
        try repo.commit("first")
        try repo.dir.file("a.txt", "short\n" + String(repeating: "x", count: GitChanges.lineByteLimit + 2_000) + "\n")
        let long = try diff(repo, "a.txt", .modified)
        #expect(long.truncated)
        #expect(texts(long, .added).map(\.count) == [GitChanges.lineByteLimit - 1])
        // Nothing was cut: nothing is said
        try repo.dir.file("a.txt", "short\nand another\n")
        #expect(try !diff(repo, "a.txt", .modified).truncated)
    }

    /// A file that is not tracked is compared with nothing by its path, and git reads the path `-` as its
    /// standard input
    @Test func anUntrackedFileNamedLikeTheStandardInputIsShown() throws {
        let repo = try TestRepo()
        try repo.dir.file("a.txt", "one\n")
        try repo.commit("first")
        try repo.dir.file("-", "in the file named dash\n")
        try repo.dir.file("sub/-", "in the other one\n")
        #expect(texts(try diff(repo, "-", .untracked), .added) == ["in the file named dash"])
        #expect(texts(try diff(repo, "sub/-", .untracked), .added) == ["in the other one"])
    }

    @Test func aCommitListsAndShowsWhatItChangedFromItsFirstParent() throws {
        let repo = try TestRepo()
        try repo.dir.file("a.txt", "one\n")
        try repo.commit("first")
        try repo.git("checkout", "-q", "-b", "feature")
        try repo.dir.file("f.txt", "feature\n")
        try repo.commit("feature work")
        try repo.git("checkout", "-q", "main")
        try repo.dir.file("a.txt", "two\n")
        try repo.commit("main work")
        try repo.git("merge", "-q", "--no-ff", "-m", "merge", "feature")
        let commits = try GitClient.log(in: repo.url)
        func source(_ subject: String) throws -> GitChanges.Source {
            let commit = try #require(commits.first { $0.subject == subject })
            return .commit(hash: commit.hash, parent: commit.parents.first)
        }
        func files(_ subject: String) throws -> [ChangedFile] {
            try GitChanges.files(of: try source(subject), top: repo.url, environment: environment)
        }

        #expect(try files("main work") == [ChangedFile(path: "a.txt", status: .modified)])
        #expect(texts(try diff(repo, "a.txt", .modified, from: try source("main work")), .removed) == ["one"])
        // The first commit has no parent: everything in it was added
        #expect(try files("first") == [ChangedFile(path: "a.txt", status: .added)])
        #expect(texts(try diff(repo, "a.txt", .added, from: try source("first")), .added) == ["one"])
        // A merge shows what it brought to the branch it was merged into
        #expect(try files("merge") == [ChangedFile(path: "f.txt", status: .added)])
        #expect(texts(try diff(repo, "f.txt", .added, from: try source("merge")), .added) == ["feature"])
    }

    @Test func beforeTheFirstCommitAddedFilesAreShownWhole() throws {
        let repo = try TestRepo()
        try repo.dir.file("staged.txt", "a\nb\n")
        try repo.git("add", "staged.txt")
        try repo.dir.file("loose.txt", "c\n")
        #expect(try changes(repo) == ["staged.txt": .added, "loose.txt": .untracked])
        #expect(texts(try diff(repo, "staged.txt", .added), .added) == ["a", "b"])
        #expect(texts(try diff(repo, "loose.txt", .untracked), .added) == ["c"])
    }

    @Test func aLongDiffIsCutAndSaysSo() throws {
        let repo = try TestRepo()
        try repo.dir.file("long.txt", (1...200).map { "line \($0)\n" }.joined())
        let cut = try diff(repo, "long.txt", .untracked, limit: 50)
        #expect(cut.truncated)
        #expect(cut.lines.count == 50)
        let whole = try diff(repo, "long.txt", .untracked)
        #expect(!whole.truncated)
        #expect(texts(whole, .added).count == 200)
    }

    @Test func somethingThatIsNotAHashIsNotHandedToGit() throws {
        let repo = try TestRepo()
        try repo.dir.file("a.txt", "one\n")
        try repo.commit("first")
        #expect(throws: GitClient.Failure.self) {
            try GitChanges.files(of: .commit(hash: "--output=x", parent: nil), top: repo.url, environment: environment)
        }
        #expect(throws: GitClient.Failure.self) { try diff(repo, "a.txt", .modified, from: .commit(hash: "HEAD", parent: nil)) }
    }
}
