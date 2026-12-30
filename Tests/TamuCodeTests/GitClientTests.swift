import Foundation
import Testing
import TamuCore

@Suite(.enabled(if: GitClient.isAvailable)) struct GitClientTests {
    @Test func tellsARepositoryFromAPlainFolder() throws {
        let repo = try TestRepo()
        let plain = try TempDir()
        #expect(GitClient.isRepository(repo.url))
        #expect(!GitClient.isRepository(plain.url))
        #expect(GitClient.gitDirectory(repo.url) == repo.dir.path(".git").path)
        #expect(GitClient.gitDirectory(plain.url) == nil)
    }

    @Test func failureCarriesTheExitStatus() throws {
        let plain = try TempDir()
        do {
            _ = try GitClient.run(["rev-parse", "--is-inside-work-tree"], in: plain.url)
            Issue.record("expected a failure")
        } catch let failure as GitClient.Failure {
            #expect(failure.status == 128)
        }
    }

    @Test func logListsCommitsWithParentsAndRefs() throws {
        let repo = try TestRepo()
        try repo.dir.file("a.txt", "one\n")
        try repo.commit("first")
        try repo.dir.file("a.txt", "two\n")
        try repo.commit("second: 日本語")
        let commits = try GitClient.log(in: repo.url)
        #expect(commits.map(\.subject) == ["second: 日本語", "first"])
        #expect(commits[0].parents == [commits[1].hash])
        #expect(commits[1].parents.isEmpty)
        #expect(commits[0].author == "Test")
        #expect(commits[0].refs.contains("HEAD -> main"))
        #expect(GitClient.currentBranch(repo.url) == "main")
    }

    /// A repository cloned without all of its objects fetches a missing one whenever a command needs it. A
    /// blame needs the old versions of the file: asked by the app, on its own, it must not go and get them.
    /// (The "remote" here is another folder on this disk.)
    @Test func aReadDoesNotFetchWhatAPartialCloneLeftOut() throws {
        let origin = try TestRepo()
        try origin.dir.file("a.txt", "one\n")
        try origin.commit("first")
        try origin.dir.file("a.txt", "one\ntwo\n")
        try origin.commit("second")
        try origin.git("config", "uploadpack.allowFilter", "true")
        let old = try origin.git("rev-parse", "HEAD~1:a.txt").trimmingCharacters(in: .newlines)

        let parent = try TempDir()
        let clone = parent.path("clone")
        // Cloning checks the files out, which fetches their objects: that one is asked for
        let fetching = TestRepo.environment.merging(["GIT_NO_LAZY_FETCH": "0"]) { _, new in new }
        _ = try GitClient.run(["clone", "-q", "--filter=blob:none", "file://" + origin.url.path, clone.path],
                              in: nil, environment: fetching)
        func hasOldVersion() -> Bool {
            let offline = TestRepo.environment.merging(["GIT_NO_LAZY_FETCH": "1"]) { _, new in new }
            return (try? GitClient.run(["cat-file", "-e", old], in: clone, environment: offline)) != nil
        }
        #expect(!hasOldVersion())

        _ = Blame.read(clone.appendingPathComponent("a.txt"), environment: TestRepo.environment)
        _ = try? GitChanges.diff(of: ChangedFile(path: "a.txt", status: .modified),
                                 from: .commit(hash: try origin.git("rev-parse", "HEAD~1").trimmingCharacters(in: .newlines), parent: nil),
                                 top: clone, environment: TestRepo.environment)
        #expect(!hasOldVersion())
        // What is there is read as ever
        #expect(GitDiff.indexContent(of: clone.appendingPathComponent("a.txt"), encoding: .utf8) == .content("one\ntwo\n"))
        #expect(try GitClient.log(in: clone).count == 2)
    }

    /// Started from inside a git command (a hook, an alias, `git rebase -x`), the app inherits variables
    /// that point git at that command's repository. Every call would go there, a switch of branches too.
    @Test func gitIsNotPointedElsewhereByWhatTheAppWasStartedWith() {
        let inherited = ["PATH": "/usr/bin:/bin", "HOME": "/Users/someone", "GIT_DIR": "/elsewhere/.git",
                         "GIT_WORK_TREE": "/elsewhere", "GIT_INDEX_FILE": "/elsewhere/.git/index",
                         "GIT_OBJECT_DIRECTORY": "/elsewhere/.git/objects", "GIT_COMMON_DIR": "/elsewhere/.git",
                         "GIT_PREFIX": "sub/", "GIT_NAMESPACE": "ns", "GIT_SSH_COMMAND": "ssh -i key"]
        let environment = GitClient.environment(from: inherited, adding: ["GIT_TERMINAL_PROMPT": "0"])
        #expect(environment.keys.sorted() == ["GIT_NO_LAZY_FETCH", "GIT_SSH_COMMAND", "GIT_TERMINAL_PROMPT", "HOME", "PATH"])
        #expect(environment["GIT_NO_LAZY_FETCH"] == "1")
        // What a caller says itself stands. "0" is git's own way, which is to have no such variable: given one, a git
        // that serves a repository on this disk would fetch as well.
        let asked = GitClient.environment(from: inherited, adding: ["GIT_NO_LAZY_FETCH": "0", "GIT_DIR": "/meant/.git"])
        #expect(asked["GIT_NO_LAZY_FETCH"] == nil)
        #expect(asked["GIT_DIR"] == "/meant/.git")
    }

    /// git says a lot on its standard error (every file a switch would overwrite, the output of a hook)
    /// before it writes its answer. Read after the answer, the errors fill their pipe, and git waits for ever.
    @Test func aLotOfErrorOutputDoesNotHoldUpTheAnswer() throws {
        let repo = try TestRepo()
        try repo.git("config", "alias.noisy", "!head -c 1000000 /dev/zero | tr '\\0' 'e' >&2; echo answer")
        try repo.git("config", "alias.noisyfailure", "!head -c 1000000 /dev/zero | tr '\\0' 'e' >&2; echo answer; exit 3")
        #expect(try GitClient.run(["noisy"], in: repo.url, environment: TestRepo.environment, timeout: 20) == "answer\n")
        do {
            _ = try GitClient.run(["noisyfailure"], in: repo.url, environment: TestRepo.environment, timeout: 20)
            Issue.record("expected a failure")
        } catch let failure as GitClient.Failure {
            #expect(failure.status == 3)
            #expect(failure.message.utf8.count == 1_000_000)
        }
    }

    /// A setting that changes what `git log` prints must not break the parsing
    @Test func logIgnoresTheSignatureSetting() throws {
        let repo = try TestRepo()
        try repo.dir.file("a.txt", "one\n")
        try repo.commit("first")
        try repo.git("config", "log.showSignature", "true")
        #expect(try GitClient.log(in: repo.url).map(\.subject) == ["first"])
    }

    /// How git writes the names of a commit is a setting too. With `log.decorate=full` they come with
    /// `refs/heads/` before them, and no commit had a branch any more.
    @Test func logIgnoresTheDecorationSetting() throws {
        let repo = try TestRepo()
        try repo.dir.file("a.txt", "one\n")
        try repo.commit("first")
        try repo.git("tag", "v1")
        try repo.git("config", "log.decorate", "full")
        let commit = try #require(try GitClient.log(in: repo.url).first)
        #expect(commit.refs.contains("HEAD -> main"))
        #expect(commit.labels == [Commit.Label(name: "main", isHead: true), Commit.Label(name: "v1", isTag: true)])
    }

    /// A subject can hold any character but a line break: none of them may end a field or a commit of the
    /// list (a commit whose subject held the separator was missing from the graph)
    @Test func aSubjectWithControlCharactersIsListedWhole() throws {
        let repo = try TestRepo()
        try repo.dir.file("a.txt", "one\n")
        try repo.commit("first")
        try repo.dir.file("a.txt", "two\n")
        try repo.commit("unit\u{1f}separator and record\u{1e}separator")
        let commits = try GitClient.log(in: repo.url)
        #expect(commits.map(\.subject) == ["unit\u{1f}separator and record\u{1e}separator", "first"])
        #expect(commits[0].parents == [commits[1].hash])
    }

    @Test func streamHandsOverRecordsAndStopsWhenAsked() throws {
        let repo = try TestRepo()
        for i in 0..<5 { try repo.dir.file("f\(i).txt") }
        var all: [String] = []
        try GitClient.stream(["ls-files", "-o", "-z"], in: repo.url, separator: 0) {
            all.append(String(decoding: $0, as: UTF8.self))
            return true
        }
        #expect(all.sorted() == ["f0.txt", "f1.txt", "f2.txt", "f3.txt", "f4.txt"])

        var some: [String] = []
        try GitClient.stream(["ls-files", "-o", "-z"], in: repo.url, separator: 0) {
            some.append(String(decoding: $0, as: UTF8.self))
            return some.count < 2
        }
        #expect(some.count == 2)
    }

    @Test func cancelledStreamHandsOverNothing() throws {
        let repo = try TestRepo()
        try repo.dir.file("a.txt")
        let cancel = CancellationFlag()
        cancel.cancel()
        var records = 0
        try GitClient.stream(["ls-files", "-o", "-z"], in: repo.url, separator: 0, cancel: cancel) { _ in
            records += 1
            return true
        }
        #expect(records == 0)
    }
}

@Suite struct CancellationFlagTests {
    private final class Counter: @unchecked Sendable {
        var value = 0
    }

    @Test func handlerRunsOnceOnCancel() {
        let flag = CancellationFlag()
        let calls = Counter()
        flag.onCancel { calls.value += 1 }
        #expect(!flag.isCancelled)
        flag.cancel()
        flag.cancel()
        #expect(flag.isCancelled)
        #expect(calls.value == 1)
    }

    @Test func handlerSetAfterCancellationRunsAtOnce() {
        let flag = CancellationFlag()
        let calls = Counter()
        flag.cancel()
        flag.onCancel { calls.value += 1 }
        #expect(calls.value == 1)
    }

    @Test func removedHandlerIsNotCalled() {
        let flag = CancellationFlag()
        let calls = Counter()
        flag.onCancel { calls.value += 1 }
        flag.onCancel(nil)
        flag.cancel()
        #expect(calls.value == 0)
    }
}
