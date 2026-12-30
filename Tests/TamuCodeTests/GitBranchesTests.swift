import Foundation
import Testing
import TamuCore

@Suite struct GitBranchesTests {
    private let environment = TestRepo.environment

    /// A repository with a commit, and another one that has it as its remote "origin"
    private func pair() throws -> (origin: TestRepo, clone: TestRepo) {
        let origin = try TestRepo()
        try origin.dir.file("a.txt", "one\n")
        try origin.commit("first")
        let clone = try TestRepo()
        try clone.git("remote", "add", "origin", origin.url.path)
        try clone.git("fetch", "-q", "origin")
        try clone.git("reset", "-q", "--hard", "origin/main")
        try clone.git("branch", "-q", "--set-upstream-to=origin/main", "main")
        return (origin, clone)
    }

    @Test func theLinesOfTheListAreReadIntoBranches() {
        let output = ["*\0refs/heads/main", " \0refs/heads/feature/x", " \0refs/remotes/origin/main",
                      " \0refs/remotes/origin/HEAD", " \0refs/remotes/origin/topic", " \0refs/tags/v1", "nonsense"]
            .joined(separator: "\n") + "\n"
        let branches = GitBranches.parse(output)
        // Its own first; a remote's branch that it has its own of is left out, and so is the remote's HEAD
        #expect(branches == [Branch(name: "main", isRemote: false, isCurrent: true),
                             Branch(name: "feature/x", isRemote: false),
                             Branch(name: "origin/topic", isRemote: true)])
        #expect(branches[2].localName == "topic")
        #expect(Branch(name: "origin/feature/x", isRemote: true).localName == "feature/x")
        #expect(branches[1].localName == "feature/x")
        #expect(GitBranches.parse("").isEmpty)
    }

    @Test func theBranchesOfARepositoryAreListedTheLatestFirst() throws {
        let (origin, clone) = try pair()
        try origin.git("checkout", "-q", "-b", "topic")
        try origin.dir.file("t.txt", "t\n")
        try origin.commit("topic work")
        try clone.git("fetch", "-q", "origin")
        try clone.git("branch", "-q", "old")

        let branches = GitBranches.list(in: clone.url, environment: environment)
        #expect(Set(branches.map(\.name)) == ["main", "old", "origin/topic"])
        #expect(branches.filter(\.isCurrent).map(\.name) == ["main"])
        #expect(branches.last == Branch(name: "origin/topic", isRemote: true))
        // Not a repository: nothing
        #expect(GitBranches.list(in: try TempDir().url, environment: environment).isEmpty)
    }

    @Test func switchingChangesTheBranchAndTheFiles() throws {
        let repo = try TestRepo()
        try repo.dir.file("a.txt", "main\n")
        try repo.commit("first")
        try repo.git("checkout", "-q", "-b", "feature")
        try repo.dir.file("a.txt", "feature\n")
        try repo.commit("feature work")

        try GitBranches.switchTo(Branch(name: "main", isRemote: false), in: repo.url, environment: environment)
        #expect(GitClient.currentBranch(repo.url) == "main")
        #expect(try repo.dir.read("a.txt") == "main\n")
        try GitBranches.switchTo(Branch(name: "feature", isRemote: false), in: repo.url, environment: environment)
        #expect(try repo.dir.read("a.txt") == "feature\n")
    }

    /// git looks for the repository from the folder upwards. When the one that was asked about is gone it finds
    /// the one around it, which has a branch of the same name: that one must stay as it is.
    @Test func onlyTheRepositoryThatIsMeantIsSwitched() throws {
        let outer = try TestRepo()
        try outer.dir.file("a.txt", "main\n")
        try outer.commit("first")
        try outer.git("checkout", "-q", "-b", "other")
        try outer.dir.file("a.txt", "other\n")
        try outer.commit("other work")
        try outer.git("checkout", "-q", "main")
        let inner = outer.dir.path("inner"), web = try outer.dir.folder("inner/web")
        func git(_ arguments: String...) throws { _ = try GitClient.run(arguments, in: inner, environment: environment) }
        try git("init", "-q", "-b", "main")
        try outer.dir.file("inner/web/b.txt", "main\n")
        try git("add", "-A")
        try git("commit", "-q", "-m", "first")
        try git("branch", "other")
        let other = Branch(name: "other", isRemote: false), main = Branch(name: "main", isRemote: false)

        try GitBranches.switchTo(other, in: web, ofRepositoryAt: inner, environment: environment)
        #expect(GitClient.currentBranch(inner) == "other")
        // The outer one is meant, and the folder is not in it
        #expect(throws: GitBranches.OtherRepository.self) {
            try GitBranches.switchTo(main, in: web, ofRepositoryAt: outer.url, environment: environment)
        }
        #expect(GitClient.currentBranch(inner) == "other")

        try FileManager.default.moveItem(at: inner.appendingPathComponent(".git"), to: outer.dir.path("moved"))
        #expect(GitChanges.topLevel(of: web)?.path == outer.url.path)
        #expect(throws: GitBranches.OtherRepository.self) {
            try GitBranches.switchTo(other, in: web, ofRepositoryAt: inner, environment: environment)
        }
        #expect(GitClient.currentBranch(outer.url) == "main")
        #expect(try outer.dir.read("a.txt") == "main\n")
        // In no repository at all
        #expect(throws: GitBranches.OtherRepository.self) {
            let plain = try TempDir()
            try GitBranches.switchTo(other, in: plain.url, ofRepositoryAt: plain.url, environment: environment)
        }
    }

    /// Nothing is forced: what git refuses stays as it is, the change in the work tree included
    @Test func aSwitchThatWouldOverwriteChangesIsRefusedAndChangesNothing() throws {
        let repo = try TestRepo()
        try repo.dir.file("a.txt", "main\n")
        try repo.commit("first")
        try repo.git("checkout", "-q", "-b", "feature")
        try repo.dir.file("a.txt", "feature\n")
        try repo.commit("feature work")
        try repo.dir.file("a.txt", "mine, not committed\n")

        #expect(throws: GitClient.Failure.self) {
            try GitBranches.switchTo(Branch(name: "main", isRemote: false), in: repo.url, environment: environment)
        }
        #expect(GitClient.currentBranch(repo.url) == "feature")
        #expect(try repo.dir.read("a.txt") == "mine, not committed\n")
        // A branch that is not there, and a name that would be read as an option
        #expect(throws: GitClient.Failure.self) {
            try GitBranches.switchTo(Branch(name: "nowhere", isRemote: false), in: repo.url, environment: environment)
        }
        #expect(throws: GitClient.Failure.self) {
            try GitBranches.switchTo(Branch(name: "--discard-changes", isRemote: false), in: repo.url, environment: environment)
        }
        #expect(try repo.dir.read("a.txt") == "mine, not committed\n")
        #expect(GitClient.currentBranch(repo.url) == "feature")
    }

    /// Left to itself, git lets a switch write over a file it ignores. A file that is ignored here and tracked
    /// on the other branch (a local configuration) would be replaced without a word.
    @Test func aSwitchDoesNotWriteOverWhatIsIgnoredHere() throws {
        let repo = try TestRepo()
        try repo.dir.file("a.txt", "main\n")
        try repo.commit("first")
        // The other branch tracks a file, and has a file where this one has a folder
        try repo.git("checkout", "-q", "-b", "other")
        try repo.dir.file("config.local", "theirs\n")
        try repo.dir.file("build", "a file there\n")
        try repo.commit("tracks them")
        try repo.git("checkout", "-q", "main")
        try repo.dir.file(".git/info/exclude", "config.local\nbuild\n")

        try repo.dir.file("config.local", "mine\n")
        #expect(throws: GitClient.Failure.self) {
            try GitBranches.switchTo(Branch(name: "other", isRemote: false), in: repo.url, environment: environment)
        }
        #expect(GitClient.currentBranch(repo.url) == "main")
        #expect(try repo.dir.read("config.local") == "mine\n")

        // An ignored folder in the place of a tracked file goes with what is in it, if git is let
        try FileManager.default.removeItem(at: repo.dir.path("config.local"))
        try repo.dir.file("build/output.bin", "mine\n")
        #expect(throws: GitClient.Failure.self) {
            try GitBranches.switchTo(Branch(name: "other", isRemote: false), in: repo.url, environment: environment)
        }
        #expect(GitClient.currentBranch(repo.url) == "main")
        #expect(try repo.dir.read("build/output.bin") == "mine\n")

        // With nothing in the way the switch is made
        try FileManager.default.removeItem(at: repo.dir.path("build"))
        try GitBranches.switchTo(Branch(name: "other", isRemote: false), in: repo.url, environment: environment)
        #expect(try repo.dir.read("config.local") == "theirs\n")
    }

    /// The same on the way that makes a branch for a remote's
    @Test func aSwitchToARemotesBranchDoesNotWriteOverWhatIsIgnoredHere() throws {
        let (origin, clone) = try pair()
        try origin.git("checkout", "-q", "-b", "topic")
        try origin.dir.file("config.local", "theirs\n")
        try origin.commit("tracks the local configuration")
        try clone.git("fetch", "-q", "origin")
        try clone.dir.file(".git/info/exclude", "config.local\n")
        try clone.dir.file("config.local", "mine\n")

        #expect(throws: GitClient.Failure.self) {
            try GitBranches.switchTo(Branch(name: "origin/topic", isRemote: true), in: clone.url, environment: environment)
        }
        #expect(GitClient.currentBranch(clone.url) == "main")
        #expect(try clone.dir.read("config.local") == "mine\n")
    }

    @Test func switchingToARemotesBranchMakesOneOfItsOwnThatFollowsIt() throws {
        let (origin, clone) = try pair()
        try origin.git("checkout", "-q", "-b", "topic")
        try origin.dir.file("t.txt", "t\n")
        try origin.commit("topic work")
        try clone.git("fetch", "-q", "origin")

        try GitBranches.switchTo(Branch(name: "origin/topic", isRemote: true), in: clone.url, environment: environment)
        #expect(GitClient.currentBranch(clone.url) == "topic")
        #expect(try clone.dir.read("t.txt") == "t\n")
        #expect(try clone.git("rev-parse", "--abbrev-ref", "topic@{upstream}").trimmingCharacters(in: .newlines) == "origin/topic")
        // Now it has its own: the remote's is no longer listed beside it
        #expect(Set(GitBranches.list(in: clone.url, environment: environment).map(\.name)) == ["main", "topic"])
    }

    /// The remote here is another folder on this disk: nothing goes out to a network
    @Test func fetchingBringsWhatTheRemoteHasAndLeavesTheWorkTreeAlone() throws {
        let (origin, clone) = try pair()
        try origin.dir.file("a.txt", "two\n")
        try origin.commit("second")
        let there = try origin.git("rev-parse", "HEAD")
        #expect(try clone.git("rev-parse", "origin/main") != there)

        #expect(try GitBranches.fetch(in: clone.url, environment: environment))
        #expect(try clone.git("rev-parse", "origin/main") == there)
        // Its own branch and its files are where they were
        #expect(try clone.dir.read("a.txt") == "one\n")
        #expect(try clone.git("status", "--porcelain").isEmpty)

        // Without a remote there is nothing to do, and that is no failure
        let alone = try TestRepo()
        #expect(try GitBranches.fetch(in: alone.url, environment: environment) == false)
        // A remote that cannot be reached fails, without asking anybody
        try alone.git("remote", "add", "origin", alone.dir.path("nowhere").path)
        #expect(throws: GitClient.Failure.self) { try GitBranches.fetch(in: alone.url, environment: environment) }
    }

    /// A tag of the same name makes git's own short name another one ("heads/main"): no setting is under that, and the
    /// fetch went to `origin` whatever the branch follows
    @Test func aBranchWithTheNameOfATagIsKnownByItsOwn() throws {
        let (origin, clone) = try pair()
        let other = try TestRepo()
        try other.dir.file("a.txt", "other\n")
        try other.commit("other")
        try clone.git("remote", "add", "other", other.url.path)
        try clone.git("fetch", "-q", "other")
        try clone.git("branch", "-q", "--set-upstream-to=other/main", "main")
        try clone.git("tag", "main")
        #expect(GitClient.currentBranch(clone.url) == "main")

        let before = try clone.git("rev-parse", "origin/main")
        for repo in [origin, other] {
            try repo.dir.file("a.txt", "new\n")
            try repo.commit("new")
        }
        #expect(try GitBranches.fetch(in: clone.url, environment: environment))
        #expect(try clone.git("rev-parse", "other/main") == other.git("rev-parse", "HEAD"))
        #expect(try clone.git("rev-parse", "origin/main") == before)
        try clone.git("checkout", "-q", "--detach")
        #expect(GitClient.currentBranch(clone.url) == "HEAD")
    }

    /// A plain `git fetch` does what the user's settings say, and they can say to delete: tags that the
    /// remote does not have, branches of the remote that are gone there. The app's own fetch deletes nothing.
    @Test func aFetchDeletesNothingWhateverIsSetToBePruned() throws {
        let (origin, clone) = try pair()
        try origin.git("branch", "-q", "short-lived")
        try clone.git("fetch", "-q", "origin")
        try origin.git("branch", "-q", "-D", "short-lived")
        try clone.git("tag", "only-here")
        try clone.git("tag", "v1")
        let tagged = try clone.git("rev-parse", "v1")
        try clone.git("config", "fetch.prune", "true")
        try clone.git("config", "fetch.pruneTags", "true")
        try clone.git("config", "remote.origin.prune", "true")
        try clone.git("config", "remote.origin.pruneTags", "true")
        try origin.dir.file("a.txt", "two\n")
        try origin.commit("second")
        // The remote has another commit under the name of a tag that is here already
        try origin.git("tag", "v1")

        #expect(try GitBranches.fetch(in: clone.url, environment: environment))
        #expect(try clone.git("rev-parse", "origin/main") == origin.git("rev-parse", "HEAD"))
        #expect(try clone.git("tag", "--list") == "only-here\nv1\n")
        #expect(try clone.git("rev-parse", "v1") == tagged)
        #expect(try clone.git("branch", "-r", "--format=%(refname:short)").contains("origin/short-lived"))
    }

    /// The settings can make a fetch write into the repository's own branches and tags (a refspec that
    /// leads there, a mirror). Then the app does not fetch at all: it only ever brings the remotes' branches
    /// up to date.
    @Test func nothingIsFetchedWhereTheSettingsWouldWriteOutsideTheRemotesBranches() throws {
        let (origin, clone) = try pair()
        try clone.git("checkout", "-q", "-b", "side")
        try clone.dir.file("side.txt", "only here\n")
        try clone.commit("only here")
        let mine = try clone.git("rev-parse", "side")
        try clone.git("checkout", "-q", "main")
        try origin.dir.file("a.txt", "two\n")
        try origin.commit("second")
        let before = try clone.git("rev-parse", "origin/main")

        try clone.git("config", "--add", "remote.origin.fetch", "+refs/heads/main:refs/heads/side")
        #expect(try GitBranches.fetch(in: clone.url, environment: environment) == false)
        #expect(try clone.git("rev-parse", "side") == mine)
        #expect(try clone.git("rev-parse", "origin/main") == before)

        try clone.git("config", "--replace-all", "remote.origin.fetch", "+refs/*:refs/*")
        #expect(try GitBranches.fetch(in: clone.url, environment: environment) == false)
        #expect(try clone.git("rev-parse", "side") == mine)

        // Fetching less than everything is the user's choice, and is kept: one branch, and one left out
        try origin.git("branch", "-q", "other")
        try clone.git("config", "--replace-all", "remote.origin.fetch", "+refs/heads/main:refs/remotes/origin/main")
        try clone.git("config", "--add", "remote.origin.fetch", "^refs/heads/other")
        #expect(try GitBranches.fetch(in: clone.url, environment: environment))
        #expect(try clone.git("rev-parse", "origin/main") == origin.git("rev-parse", "main"))
        #expect(try !clone.git("branch", "-r", "--format=%(refname:short)").contains("origin/other"))
        #expect(try clone.git("rev-parse", "side") == mine)
    }

    /// As a plain `git fetch`: from the remote the branch that is checked out follows, else from "origin"
    @Test func theFetchGoesToTheRemoteTheCurrentBranchFollows() throws {
        let (origin, clone) = try pair()
        let second = try TestRepo()
        try second.dir.file("b.txt", "one\n")
        try second.commit("first there")
        try clone.git("remote", "add", "second", second.url.path)
        try clone.git("fetch", "-q", "second")
        try clone.git("checkout", "-q", "-b", "theirs", "--track", "second/main")
        try origin.dir.file("a.txt", "two\n")
        try origin.commit("second")
        try second.dir.file("b.txt", "two\n")
        try second.commit("second there")
        let originBefore = try clone.git("rev-parse", "origin/main")

        #expect(try GitBranches.fetch(in: clone.url, environment: environment))
        #expect(try clone.git("rev-parse", "second/main") == second.git("rev-parse", "HEAD"))
        #expect(try clone.git("rev-parse", "origin/main") == originBefore)

        // A branch that follows no remote: "origin"
        try clone.git("checkout", "-q", "-b", "loose")
        #expect(try GitBranches.fetch(in: clone.url, environment: environment))
        #expect(try clone.git("rev-parse", "origin/main") == origin.git("rev-parse", "HEAD"))
    }

    /// A repository cloned without all of its objects: the reads do not go and get them
    /// (`aReadDoesNotFetchWhatAPartialCloneLeftOut`), but a fetch is there to do so, and a switch cannot
    /// write the files of the other branch without them
    @Test func aFetchAndASwitchStillBringWhatAPartialCloneLeftOut() throws {
        let origin = try TestRepo()
        try origin.dir.file("a.txt", "one\n")
        try origin.commit("first")
        try origin.git("config", "uploadpack.allowFilter", "true")
        let parent = try TempDir()
        let clone = parent.path("clone")
        let fetching = environment.merging(["GIT_NO_LAZY_FETCH": "0"]) { _, new in new }
        _ = try GitClient.run(["clone", "-q", "--filter=blob:none", "file://" + origin.url.path, clone.path],
                              in: nil, environment: fetching)
        try origin.git("checkout", "-q", "-b", "topic")
        try origin.dir.file("t.txt", "only on the topic\n")
        try origin.commit("topic work")

        #expect(try GitBranches.fetch(in: clone, environment: environment))
        try GitBranches.switchTo(Branch(name: "origin/topic", isRemote: true), in: clone, environment: environment)
        #expect(GitClient.currentBranch(clone) == "topic")
        #expect(try String(contentsOf: clone.appendingPathComponent("t.txt"), encoding: .utf8) == "only on the topic\n")
    }

    @Test func aCallThatTakesTooLongIsEnded() throws {
        let repo = try TestRepo()
        // A git that hangs: an alias that sleeps, ended by the timeout long before it would finish
        try repo.git("config", "alias.hang", "!sleep 30")
        let start = Date()
        #expect(throws: GitClient.Failure.self) {
            _ = try GitClient.run(["hang"], in: repo.url, environment: environment, timeout: 0.5)
        }
        #expect(Date().timeIntervalSince(start) < 10)
    }

    /// A fetch whose connection never answers. git starts the connection as a child of its own (ssh), which
    /// holds on to what git writes its errors to: ending git alone would leave the call waiting for the child.
    @Test func aFetchWhoseConnectionHangsIsEnded() throws {
        let repo = try TestRepo()
        try repo.dir.file("a.txt", "one\n")
        try repo.commit("first")
        // Nothing goes out: "ssh" here is a command that sleeps
        try repo.git("remote", "add", "origin", "ssh://nobody@example.invalid/x.git")
        var environment = environment
        environment["GIT_SSH_COMMAND"] = "sh -c 'sleep 30' --"
        let start = Date()
        #expect(throws: GitClient.Failure.self) { try GitBranches.fetch(in: repo.url, timeout: 0.5, environment: environment) }
        #expect(Date().timeIntervalSince(start) < 10)
    }

    /// What `git log --all` lists besides branches and tags (the stash) is no name of the commit
    @Test func aStashIsNoBranch() throws {
        let repo = try TestRepo()
        try repo.dir.file("a.txt", "one\n")
        try repo.commit("first")
        try repo.dir.file("a.txt", "two\n")
        try repo.git("stash", "-q")
        let commits = try GitClient.log(in: repo.url)
        #expect(commits.contains { $0.refs.contains("refs/stash") })
        #expect(commits.flatMap(\.labels).map(\.name) == ["main"])
        let first = try #require(commits.last)
        #expect(Commit.branches(containing: first.hash, in: commits) == ["main"])
    }

    /// The limit counts the remotes' branches apart: however many a remote has, the repository's own stay
    @Test func manyRemoteBranchesDoNotPushOutTheRepositorysOwn() {
        let remote = (0..<(GitBranches.limit + 50)).map { " \0refs/remotes/origin/r\($0)" }
        let output = (remote + [" \0refs/heads/old", "*\0refs/heads/main"]).joined(separator: "\n")
        let branches = GitBranches.parse(output)
        #expect(branches.prefix(2).map(\.name) == ["old", "main"])
        #expect(branches.filter(\.isRemote).count == GitBranches.limit)
        #expect(branches.filter(\.isRemote).first?.name == "origin/r0")
        // Of its own, the latest ones and always the one that is checked out
        let own = (0..<(GitBranches.limit + 50)).map { " \0refs/heads/b\($0)" } + ["*\0refs/heads/current"]
        let many = GitBranches.parse(own.joined(separator: "\n"))
        #expect(many.count == GitBranches.limit + 1)
        #expect(many.last == Branch(name: "current", isRemote: false, isCurrent: true))
    }

    @Test func theNamesOfACommitAreReadWithoutWhatGitWritesAroundThem() {
        let commit = Commit(hash: String(repeating: "a", count: 40), parents: [], author: "A", date: Date(),
                            refs: ["HEAD -> main", "origin/main", "origin/HEAD", "tag: v1.0", "feature/long-name"], subject: "s")
        #expect(commit.labels == [Commit.Label(name: "main", isHead: true), Commit.Label(name: "origin/main"),
                                  Commit.Label(name: "v1.0", isTag: true), Commit.Label(name: "feature/long-name")])
        // Checked out without a branch: HEAD alone names nothing
        let detached = Commit(hash: commit.hash, parents: [], author: "A", date: Date(), refs: ["HEAD"], subject: "s")
        #expect(detached.labels.isEmpty)
    }

    /// The branches that have a commit are read from the list of the graph, without asking git
    @Test func theBranchesThatHaveACommitAreFoundInTheList() throws {
        func commit(_ hash: String, _ parents: [String], _ refs: [String] = []) -> Commit {
            Commit(hash: hash, parents: parents, author: "A", date: Date(), refs: refs, subject: hash)
        }
        // main: a - b - m (a merge of b and f2); feature: a - f1 - f2; old: a
        let list = [commit("m", ["b", "f2"], ["HEAD -> main", "origin/main", "tag: v2"]),
                    commit("f2", ["f1"], ["feature"]), commit("f1", ["a"]), commit("b", ["a"]),
                    commit("a", [], ["old", "tag: v1"])]
        #expect(Commit.branches(containing: "m", in: list) == ["main", "origin/main"])
        #expect(Commit.branches(containing: "f2", in: list) == ["feature", "main", "origin/main"])
        #expect(Commit.branches(containing: "f1", in: list) == ["feature", "main", "origin/main"])
        #expect(Commit.branches(containing: "b", in: list) == ["main", "origin/main"])
        #expect(Set(Commit.branches(containing: "a", in: list)) == ["old", "feature", "main", "origin/main"])
        #expect(Commit.branches(containing: "nowhere", in: list).isEmpty)

        // The same answer as git's, in a real repository
        let repo = try TestRepo()
        try repo.dir.file("a.txt", "a\n")
        try repo.commit("a")
        try repo.git("branch", "-q", "old")
        try repo.git("checkout", "-q", "-b", "feature")
        try repo.dir.file("f.txt", "f\n")
        try repo.commit("f1")
        try repo.git("checkout", "-q", "main")
        try repo.dir.file("b.txt", "b\n")
        try repo.commit("b")
        let commits = try GitClient.log(in: repo.url)
        for commit in commits {
            let said = try repo.git("branch", "--contains", commit.hash, "--format=%(refname:short)")
            #expect(Set(Commit.branches(containing: commit.hash, in: commits)) == Set(said.split(separator: "\n").map(String.init)),
                    "\(commit.subject)")
        }
    }

    /// Listing the branches and asking who changed the lines only read: the app watches the git directory,
    /// and a call that wrote there would make it read again and again
    @Test func listingAndBlamingLeaveTheIndexAlone() throws {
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
        #expect(GitBranches.list(in: repo.url, environment: environment).map(\.name) == ["main"])
        #expect(Blame.read(file, environment: environment)?.lines.count == 1)
        #expect(try stamp() == before)
    }
}

@Suite struct BlameTests {
    @Test func everyLineIsToldItsCommit() throws {
        let repo = try TestRepo()
        try repo.dir.file("src/a.txt", "one\ntwo\nthree\n")
        try repo.commit("first: 日本語の件名")
        let first = try repo.git("rev-parse", "HEAD").trimmingCharacters(in: .newlines)
        try repo.dir.file("src/a.txt", "one\nTWO\nthree\nfour\n")
        try repo.commit("second")
        let second = try repo.git("rev-parse", "HEAD").trimmingCharacters(in: .newlines)
        // A line that is in no commit yet
        try repo.dir.file("src/a.txt", "one\nTWO\nthree\nfour\nfive\n")

        let blame = try #require(Blame.read(repo.dir.path("src/a.txt"), environment: TestRepo.environment))
        #expect(blame.lines.count == 5)
        #expect(blame.commit(ofLine: 0)?.hash == first)
        #expect(blame.commit(ofLine: 0)?.summary == "first: 日本語の件名")
        #expect(blame.commit(ofLine: 0)?.author == "Test")
        #expect(blame.commit(ofLine: 1)?.hash == second)
        #expect(blame.commit(ofLine: 2)?.hash == first)
        #expect(blame.commit(ofLine: 3)?.summary == "second")
        #expect(blame.commit(ofLine: 4)?.isUncommitted == true)
        #expect(blame.commit(ofLine: 0)?.isUncommitted == false)
        #expect(blame.commit(ofLine: 5) == nil)
        #expect(blame.commit(ofLine: -1) == nil)
        // Each commit is kept once
        #expect(blame.commits.count == 3)
        let date = try #require(blame.commit(ofLine: 0)?.date)
        #expect(abs(date.timeIntervalSinceNow) < 600)
    }

    @Test func aFileGitCannotTellAboutHasNoAnswer() throws {
        let repo = try TestRepo()
        try repo.dir.file("a.txt", "one\n")
        try repo.commit("first")
        // Not tracked, not there, outside any repository, too large
        try repo.dir.file("new.txt", "x\n")
        #expect(Blame.read(repo.dir.path("new.txt"), environment: TestRepo.environment) == nil)
        #expect(Blame.read(repo.dir.path("missing.txt"), environment: TestRepo.environment) == nil)
        let outside = try TempDir()
        #expect(Blame.read(try outside.file("a.txt", "x\n"), environment: TestRepo.environment) == nil)
        try repo.dir.file("big.txt", Data(count: Blame.byteLimit + 1))
        try repo.commit("big")
        #expect(Blame.read(repo.dir.path("big.txt"), environment: TestRepo.environment) == nil)
        // A name that looks like a pattern is that file, not the one the pattern would match (which has
        // another number of lines)
        try repo.dir.file("f[1].txt", "x\n")
        try repo.dir.file("f1.txt", "y\nz\n")
        try repo.commit("names")
        #expect(Blame.read(repo.dir.path("f[1].txt"), environment: TestRepo.environment)?.lines.count == 1)
        #expect(Blame.read(repo.dir.path("f1.txt"), environment: TestRepo.environment)?.lines.count == 2)
        #expect(Blame.parse(Data()) == nil)
        #expect(Blame.parse(Data("garbage\n".utf8)) == nil)
    }

    /// A repository can name its objects with SHA-256: the names are 64 digits long. Not known as names,
    /// every line was taken for one that is in no commit yet.
    @Test func theLinesOfARepositoryWithLongerObjectNamesAreToldTheirCommits() throws {
        let dir = try TempDir()
        func git(_ arguments: String...) throws -> String {
            try GitClient.run(arguments, in: dir.url, environment: TestRepo.environment)
        }
        _ = try git("init", "-q", "-b", "main", "--object-format=sha256")
        try dir.file("a.txt", "one\ntwo\n")
        _ = try git("add", "-A")
        _ = try git("commit", "-q", "-m", "first")
        let hash = try git("rev-parse", "HEAD").trimmingCharacters(in: .newlines)
        #expect(hash.count == 64)

        let blame = try #require(Blame.read(dir.path("a.txt"), environment: TestRepo.environment))
        #expect(blame.lines == [0, 0])
        #expect(blame.commit(ofLine: 1)?.hash == hash)
        #expect(blame.commit(ofLine: 1)?.isUncommitted == false)
        #expect(blame.commit(ofLine: 1)?.summary == "first")
        #expect(try GitClient.log(in: dir.url).map(\.hash) == [hash])
    }
}
