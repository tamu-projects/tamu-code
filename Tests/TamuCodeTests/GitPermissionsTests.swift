import Foundation
import Testing
import TamuCore
@testable import TamuCode

/// The settings of the repositories here name a command that leaves a mark. Whether it ran is what is looked at, not
/// what git was told.
@Suite(.enabled(if: GitClient.isAvailable)) struct GitPermissionsTests {
    /// A repository as somebody else may have handed it over: git is not allowed in it
    private struct Foreign {
        let repo: TestRepo
        let marks: TempDir

        init() throws {
            repo = try TestRepo(isAllowed: false)
            marks = try TempDir()
            try repo.dir.file("a.txt", "one\n")
            try repo.dir.file(".gitattributes", "*.txt filter=mark diff=mark\n")
            try repo.commit("first")
            try repo.git("branch", "other")
            // Not as git has it in the index, so that a look at the file has to go through the filter
            try repo.dir.file("a.txt", "two\n")
        }

        /// A command that leaves a mark of that name
        func command(_ name: String) -> String { "echo ran >> '\(marks.path(name).path)'; false" }

        func set(_ key: String) throws { try add("[\(key.section)]\n\t\(key.name) = \"\(command(key))\"\n") }

        func add(_ text: String) throws {
            let config = repo.dir.path(".git/config")
            try (String(contentsOf: config, encoding: .utf8) + text).write(to: config, atomically: false, encoding: .utf8)
        }

        func hook(_ name: String) throws {
            try repo.dir.file(".git/hooks/" + name, "#!/bin/sh\n" + command(name) + "\n", mode: 0o755)
        }

        func allow() throws { try TestRepo.allowGit(in: repo.url) }
        func ran() throws -> [String] { try marks.entries() }
    }

    /// Everything the app has git do, by itself or when it is asked to
    private func everything(in folder: URL, file: String = "a.txt") {
        let file = folder.appendingPathComponent(file)
        _ = GitGraphModel.Snapshot.read(folder)
        _ = GitDiff.indexContent(of: file, encoding: .utf8)
        _ = Blame.read(file)
        _ = FileIndex.build(root: folder)
        _ = try? GitChanges.workTree(top: folder)
        _ = GitChanges.ignored(below: folder)
        for status in [ChangedFile.Status.modified, .untracked] {
            _ = try? GitChanges.diff(of: ChangedFile(path: file.lastPathComponent, status: status), from: .workTree, top: folder)
        }
        _ = try? GitBranches.fetch(in: folder, timeout: 10)
        try? GitBranches.switchTo(Branch(name: "other", isRemote: false), in: folder)
    }

    @Test func nothingThatARepositoryNamesIsRunUntilTheUserAllowsIt() throws {
        let foreign = try Foreign()
        for key in ["core.fsmonitor", "core.sshCommand", "filter \"mark\".clean", "filter \"mark\".smudge",
                    "diff \"mark\".textconv", "remote \"origin\".uploadpack"] { try foreign.set(key) }
        try foreign.add("[remote \"origin\"]\n\turl = \(foreign.repo.url.path)\n\tfetch = +refs/heads/*:refs/remotes/origin/*\n")
        try foreign.hook("post-checkout")
        everything(in: foreign.repo.url)
        // What is in a folder of the repository belongs to it as well
        everything(in: try foreign.repo.dir.folder("sub"))
        #expect(try foreign.ran() == [])

        guard case .asks(let question) = GitPermissions.shared.answer(for: foreign.repo.url) else {
            Issue.record("nothing was asked")
            return
        }
        #expect(question.directory == foreign.repo.dir.path(".git").path)
        #expect(question.reasons == ["core.fsmonitor", "core.sshcommand", "filter.mark.clean", "filter.mark.smudge",
                                     "diff.mark.textconv", "remote.origin.uploadpack", "hooks/post-checkout"])
        let snapshot = GitGraphModel.Snapshot.read(foreign.repo.url)
        #expect(snapshot.question == question && !snapshot.isRepository && snapshot.changes.isEmpty)
        // The files are there all the same, and the answer about one of them stays until the user gives another
        #expect(FileIndex.build(root: foreign.repo.url).files.contains("a.txt"))
        #expect(GitDiff.indexContent(of: foreign.repo.dir.path("a.txt"), encoding: .utf8) == .absent)

        // The test sees what it is about: allowed, they do run
        GitPermissions.shared.allow(question)
        everything(in: foreign.repo.url)
        #expect(try foreign.ran().contains("core.fsmonitor"))
        #expect(GitGraphModel.Snapshot.read(foreign.repo.url).isRepository)
    }

    /// A folder with the files of a git directory in it can be a part of what is cloned: no `.git` is handed over
    @Test func aFolderThatLooksLikeAGitDirectoryIsNoRepository() throws {
        let origin = try TestRepo(), marks = try TempDir(), parent = try TempDir()
        let mark = "echo ran >> '\(marks.path("ran").path)'; false"
        try origin.dir.file("lib/HEAD", "ref: refs/heads/main\n")
        try origin.dir.file("lib/objects/keep")
        try origin.dir.file("lib/refs/keep")
        try origin.dir.file("lib/note.txt", "text\n")
        try origin.dir.file("lib/config", "[core]\n\trepositoryformatversion = 0\n\tbare = false\n\tworktree = .\n\tfsmonitor = \"\(mark)\"\n")
        try origin.commit("first")
        let clone = parent.path("clone")
        _ = try GitClient.run(["clone", "-q", origin.url.path, clone.path], in: nil, environment: TestRepo.environment)
        let inside = clone.appendingPathComponent("lib")
        // It works as one when git is asked without a word about it
        let git = Process()
        git.executableURL = GitClient.executable
        git.arguments = ["-C", inside.path, "ls-files"]
        git.standardOutput = FileHandle.nullDevice
        git.standardError = FileHandle.nullDevice
        try git.run()
        git.waitUntilExit()
        #expect(try marks.entries() == ["ran"])
        try FileManager.default.removeItem(at: marks.path("ran"))

        everything(in: inside, file: "note.txt")
        everything(in: clone)
        #expect(try marks.entries() == [])
        #expect(!GitClient.isRepository(inside))
        #expect(GitDiff.indexContent(of: inside.appendingPathComponent("note.txt"), encoding: .utf8) == .absent)
        #expect(GitClient.isRepository(clone))
    }

    /// The settings of a submodule are those of another repository, which nobody has looked at
    @Test func gitDoesNotGoIntoASubmodule() throws {
        let part = try TestRepo(), whole = try TestRepo(isAllowed: false), marks = try TempDir()
        try part.dir.file("a.txt", "one\n")
        try part.commit("first")
        try whole.git("-c", "protocol.file.allow=always", "submodule", "--quiet", "add", part.url.path, "part")
        try whole.commit("first")
        #expect(GitPermissions.shared.answer(for: whole.url) == .allowed)
        let config = whole.dir.path(".git/modules/part/config")
        try (String(contentsOf: config, encoding: .utf8) + "[core]\n\tfsmonitor = \"echo ran >> '\(marks.path("ran").path)'; false\"\n")
            .write(to: config, atomically: false, encoding: .utf8)
        try whole.dir.file("part/a.txt", "two\n")
        try whole.git("branch", "other")
        everything(in: whole.url, file: ".gitmodules")
        // Nor when the user has every git go into them
        let global = try marks.file("home/config", "[submodule]\n\trecurse = true\n")
        try GitBranches.switchTo(Branch(name: "main", isRemote: false), in: whole.url, environment: ["GIT_CONFIG_GLOBAL": global.path])
        try FileManager.default.removeItem(at: marks.path("home"))
        everything(in: whole.dir.path("part"))
        #expect(try marks.entries() == [])
        guard case .asks(let question) = GitPermissions.shared.answer(for: whole.dir.path("part")) else {
            Issue.record("nothing was asked")
            return
        }
        #expect(question.reasons == ["core.fsmonitor"])
        // Another commit in it is still a change
        try part.git("commit", "-q", "--allow-empty", "-m", "second")
        let next = try part.git("rev-parse", "HEAD").trimmingCharacters(in: .newlines)
        try TestRepo.allowGit(in: whole.dir.path("part"))
        _ = try GitClient.run(["-c", "core.fsmonitor=false", "fetch", "-q"], in: whole.dir.path("part"), environment: TestRepo.environment)
        _ = try GitClient.run(["-c", "core.fsmonitor=false", "checkout", "-q", "-f", next], in: whole.dir.path("part"),
                              environment: TestRepo.environment)
        #expect(try GitChanges.workTree(top: whole.url) == [ChangedFile(path: "part", status: .modified)])
    }

    /// git takes what is inside a `.git` for a repository whatever it is told, and a link leads there: the file is
    /// looked at as one of the repository around it, and git would do as the settings next to it say
    @Test func gitIsNotRunInsideAGitDirectory() throws {
        let repo = try TestRepo(isAllowed: false), marks = try TempDir()
        try repo.dir.file("a.txt", "one\n")
        try repo.commit("first")
        for name in ["modules", "worktrees"] {
            let inside = repo.dir.path(".git/\(name)/x")
            try repo.dir.folder(".git/\(name)/x")
            try FileManager.default.copyItem(at: repo.dir.path(".git/objects"), to: inside.appendingPathComponent("objects"))
            try FileManager.default.copyItem(at: repo.dir.path(".git/refs"), to: inside.appendingPathComponent("refs"))
            for file in ["HEAD", "index"] {
                try FileManager.default.copyItem(at: repo.dir.path(".git/" + file), to: inside.appendingPathComponent(file))
            }
            try repo.dir.file(".git/\(name)/x/a.txt", "two\n")
            try repo.dir.file(".git/\(name)/x/config", "[core]\n\tbare = false\n\tworktree = .\n\tfsmonitor = \"echo ran >> '\(marks.path(name).path)'; false\"\n")
            try repo.dir.link("\(name).txt", to: ".git/\(name)/x/a.txt")
            try repo.dir.link(name, to: ".git/\(name)/x")
            #expect(GitPermissions.shared.answer(for: inside) == .unreadable)
            _ = GitDiff.indexContent(of: repo.dir.path(name + ".txt"), encoding: .utf8)
            _ = Blame.read(FilePath.canonical(repo.dir.path(name + ".txt")))
            everything(in: repo.dir.path(name))
        }
        #expect(try marks.entries() == [])
        #expect(GitPermissions.shared.answer(for: repo.url) == .allowed)
    }

    /// The remote can be a repository that came with the folder, and git runs in it to read from it. What that one
    /// lacks it would fetch from its own remote, with the command that its settings name.
    @Test func aRemoteOnTheDiskFetchesNothingOnItsOwn() throws {
        let foreign = try Foreign(), url = foreign.repo.url
        let vendor = foreign.repo.dir.path("vendor.git")
        try foreign.repo.git("checkout", "-q", "other")
        try foreign.repo.dir.file("b.txt", "only there\n")
        try foreign.repo.commit("second")
        let blob = try foreign.repo.git("rev-parse", "HEAD:b.txt").trimmingCharacters(in: .newlines)
        try foreign.repo.git("checkout", "-q", "-f", "main")
        _ = try GitClient.run(["clone", "-q", "--bare", url.path, vendor.path], in: nil, environment: TestRepo.environment)
        // The object is in neither, and each says that its remote has it
        func dropBlob(_ git: URL) throws { try FileManager.default.removeItem(at: git.appendingPathComponent("objects/\(blob.prefix(2))/\(blob.dropFirst(2))")) }
        try dropBlob(foreign.repo.dir.path(".git"))
        if FileManager.default.fileExists(atPath: vendor.path + "/objects/\(blob.prefix(2))/\(blob.dropFirst(2))") { try dropBlob(vendor) }
        let partial = "[extensions]\n\tpartialClone = origin\n[remote \"origin\"]\n\tpromisor = true\n\tfetch = +refs/heads/*:refs/remotes/origin/*\n\turl = "
        try foreign.add(partial + "./vendor.git\n")
        let config = vendor.appendingPathComponent("config")
        try (String(contentsOf: config, encoding: .utf8) + partial + "ssh://nowhere.invalid/x\n\tuploadpack = \"\(foreign.command("vendor"))\"\n[core]\n\tsshCommand = \"\(foreign.command("ssh"))\"\n")
            .write(to: config, atomically: false, encoding: .utf8)
        #expect(GitPermissions.shared.answer(for: url) == .allowed)
        try? GitBranches.switchTo(Branch(name: "other", isRemote: false), in: url)
        _ = try? GitBranches.fetch(in: url, timeout: 10)
        #expect(try foreign.ran() == [])
    }

    /// What a clone and the everyday use of git write is not asked about
    @Test func anOrdinaryRepositoryIsNotAskedAbout() throws {
        let origin = try TestRepo(isAllowed: false), parent = try TempDir()
        try origin.dir.file("a.txt", "one\n")
        try origin.commit("first")
        try origin.git("branch", "topic.1")
        #expect(GitPermissions.shared.answer(for: origin.url) == .allowed)
        #expect(GitPermissions.shared.answer(for: parent.url) == .allowed)
        #expect(GitPermissions.shared.answer(for: parent.path("not there")) == .allowed)

        let clone = parent.path("clone")
        _ = try GitClient.run(["clone", "-q", "--filter=blob:none", "--sparse", "file://" + origin.url.path, clone.path],
                              in: nil, environment: TestRepo.environment.merging(["GIT_NO_LAZY_FETCH": "0"]) { _, new in new })
        for arguments in [["switch", "-q", "topic.1"], ["config", "user.email", "a@example.invalid"],
                          ["config", "branch.topic.1.vscode-merge-base", "origin/main"],
                          ["worktree", "add", "-q", "../tree", "main"]] {
            _ = try GitClient.run(arguments, in: clone, environment: TestRepo.environment.merging(["GIT_NO_LAZY_FETCH": "0"]) { _, new in new })
        }
        #expect(GitPermissions.shared.answer(for: clone) == .allowed)
        #expect(GitPermissions.shared.answer(for: parent.path("tree")) == .allowed)
        #expect(GitGraphModel.Snapshot.read(parent.path("tree")).currentBranch == "main")
    }

    @Test(arguments: [
        ("core.filemode", true), ("remote.origin.url", true), ("remote.a.b.c.fetch", true), ("branch.a.merge", true),
        ("branch.a.anything", true), ("extensions.worktreeconfig", true), ("submodule.part.url", true),
        ("core.fsmonitor", false), ("core.hookspath", false), ("core.sshcommand", false), ("core.gitproxy", false),
        ("core.alternaterefscommand", false), ("include.path", false), ("includeif.gitdir:/.path", false),
        ("remote.origin.uploadpack", false), ("remote.origin.vcs", false), ("remote.origin.proxy", false),
        ("submodule.part.update", false), ("credential.helper", false), ("filter.a.process", false),
        ("diff.external", false), ("protocol.ext.allow", false), ("gc.recentobjectshook", false),
        ("url.a.insteadof", false), ("core.madeup", false), ("madeup.url", false), ("remote.url", false), ("core", false), ("", false),
    ]) func onlyWhatIsKnownIsHarmless(_ name: String, _ isHarmless: Bool) {
        #expect(GitPermissions.isHarmless(name) == isHarmless)
    }

    /// The names of the user's own settings are nobody's business; those of the repository are named once
    @Test func onlyTheSettingsOfTheRepositoryCount() {
        let output = Data("global\0core.fsmonitor\0local\0core.bare\0local\0a.b\nc.d\0worktree\0core.hookspath\0local\0a.b\nc.d\0".utf8)
        #expect(GitPermissions.questionable(in: output) == ["a.b\nc.d", "core.hookspath"])
        #expect(GitPermissions.questionable(in: Data()) == [])
    }

    /// git would read and write files outside the folder that was opened
    @Test func aWorkTreeSomewhereElseIsAskedAbout() throws {
        let repo = try TestRepo(isAllowed: false), elsewhere = try TempDir()
        try repo.git("config", "core.worktree", elsewhere.url.path)
        guard case .asks(let question) = GitPermissions.shared.answer(for: repo.url) else {
            Issue.record("nothing was asked")
            return
        }
        #expect(question.reasons == ["core.worktree"])
    }

    /// An answer is for the repository as it was looked at. What comes later is looked at again: a setting, a hook, a
    /// `.git` in a folder that had none.
    @Test func whatChangesIsLookedAtAgain() throws {
        let foreign = try Foreign(), permissions = GitPermissions(), url = foreign.repo.url
        func reasons(_ folder: URL) -> [String]? {
            if case .asks(let question) = permissions.answer(for: folder) { question.reasons } else { nil }
        }
        #expect(reasons(url) == nil)
        try foreign.set("core.fsmonitor")
        #expect(reasons(url) == ["core.fsmonitor"])
        try foreign.hook("pre-auto-gc")
        #expect(reasons(url) == ["core.fsmonitor", "hooks/pre-auto-gc"])

        let outer = try TempDir(), sub = try outer.folder("a/b")
        #expect(permissions.answer(for: sub) == .allowed)
        try FileManager.default.copyItem(at: foreign.repo.dir.path(".git"), to: outer.path("a/.git"))
        #expect(reasons(sub) == ["core.fsmonitor", "hooks/pre-auto-gc"])
        // Settings that git cannot read are none that somebody has looked at. That is not kept: they can be put right.
        let config = try outer.read("a/.git/config")
        try outer.file("a/.git/config", "[core\n")
        #expect(permissions.answer(for: sub) == .unreadable)
        try outer.file("a/.git/config", config)
        #expect(reasons(sub) == ["core.fsmonitor", "hooks/pre-auto-gc"])
        try outer.file("b/.git")
        #expect(permissions.answer(for: outer.path("b")) == .unreadable)
        try FileManager.default.removeItem(at: outer.path("b/.git"))
        let plain = try TestRepo(isAllowed: false)
        try FileManager.default.copyItem(at: plain.dir.path(".git"), to: outer.path("b/.git"))
        #expect(permissions.answer(for: outer.path("b")) == .allowed)
        // The settings are another repository's from now on
        try outer.file("b/.git/commondir", "../../a/.git\n")
        #expect(reasons(outer.path("b"))?.contains("core.fsmonitor") == true)
    }

    /// git writes through a link: into a file of the user's, or as the user's own repository. A clone has none.
    @Test func aLinkThatLeadsOutOfTheGitDirectoryIsAskedAbout() throws {
        let mine = try TestRepo(isAllowed: false)
        try mine.dir.file("a.txt", "one\n")
        try mine.commit("first")
        func reasons(_ prepare: (TestRepo) throws -> Void) throws -> [String]? {
            let repo = try TestRepo(isAllowed: false)
            try repo.dir.file("a.txt", "one\n")
            try repo.commit("first")
            #expect(GitPermissions().answer(for: repo.url) == .allowed)
            try prepare(repo)
            return if case .asks(let question) = GitPermissions().answer(for: repo.url) { question.reasons } else { nil }
        }
        let elsewhere = mine.dir.path("file").path
        for name in ["logs/HEAD", "logs/refs/heads/main", "refs/heads", "index", "FETCH_HEAD", "objects/pack", "HEAD.lock", "info"] {
            #expect(try reasons { try $0.dir.link(".git/" + name, to: elsewhere) } == [".git/\(name) -> \(elsewhere)"], "\(name)")
        }
        let git = mine.dir.path(".git").path
        func replaceGit(_ repo: TestRepo) throws { try FileManager.default.removeItem(at: repo.dir.path(".git")) }
        #expect(try reasons { try replaceGit($0); try $0.dir.link(".git", to: git) } == [".git -> " + git])
        #expect(try reasons { try replaceGit($0); try $0.dir.file(".git", "gitdir: \(git)\n") } == [".git -> " + git])
        #expect(try reasons { try $0.dir.file(".git/commondir", git + "\n") } == [".git/commondir -> " + git])
        // Where the references are kept is said in a setting, and can be anywhere
        #expect(!GitPermissions.isHarmless("extensions.refstorage") && !GitPermissions.isHarmless("extensions.madeup"))
    }

    /// A folder that git can use and nobody can list (it finds the files by their names) can hold a link all the same.
    /// What could not be looked at to its end is nothing that git is run on.
    @Test(arguments: [".git", ".git/logs", ".git/logs/refs", ".git/refs", ".git/refs/heads", ".git/info", ".git/objects"], [0o311, 0o444])
    func whatCannotBeLookedAtKeepsGitFromRunning(_ folder: String, _ mode: Int) throws {
        let repo = try TestRepo(isAllowed: false)
        try repo.dir.file("a.txt", "one\n")
        try repo.commit("first")
        try repo.git("branch", "other")
        let permissions = GitPermissions()
        #expect(permissions.answer(for: repo.url) == .allowed)
        func setMode(_ mode: Int) throws {
            try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: repo.dir.path(folder).path)
        }
        try setMode(mode)
        defer { try? setMode(0o755) }
        #expect(GitPermissions().answer(for: repo.url) == .unreadable)
        #expect(permissions.answer(for: repo.url, isChanging: true) == .unreadable)
        try setMode(0o755)
        #expect(permissions.answer(for: repo.url, isChanging: true) == .allowed)
    }

    /// The link is in a folder that cannot be listed, as an archive can bring it
    @Test func aLinkInAFolderThatCannotBeListedIsNotWrittenThrough() throws {
        let repo = try TestRepo(isAllowed: false), mine = try TempDir()
        try repo.dir.file("a.txt", "one\n")
        try repo.commit("first")
        try repo.git("branch", "other")
        let file = try mine.file("mine.txt", "mine\n"), logs = repo.dir.path(".git/logs").path
        try repo.dir.link(".git/logs/HEAD", to: file.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o311], ofItemAtPath: logs)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: logs) }
        #expect(throws: GitClient.Failure.self) { try GitBranches.switchTo(Branch(name: "other", isRemote: false), in: repo.url) }
        #expect(try mine.read("mine.txt") == "mine\n")
        // That is said, and not that there is no repository
        let snapshot = GitGraphModel.Snapshot.read(repo.url)
        #expect(snapshot.isUnreadable && !snapshot.isRepository && snapshot.question == nil)
    }

    /// Before git changes a repository, it is looked at again: a link leaves no sign in what is watched
    @Test func aLinkThatComesLaterIsNotWrittenThrough() throws {
        let origin = try TestRepo(), repo = try TestRepo(isAllowed: false), mine = try TempDir()
        for one in [origin, repo] {
            try one.dir.file("a.txt", "one\n")
            try one.commit("first")
        }
        try repo.git("branch", "other")
        try repo.git("remote", "add", "origin", origin.url.path)
        #expect(GitGraphModel.Snapshot.read(repo.url).currentBranch == "main")
        let file = try mine.file("mine.txt", "mine\n")
        let log = try repo.dir.read(".git/logs/HEAD")
        try repo.dir.link(".git/logs/HEAD", to: file.path)
        let failure = #expect(throws: GitClient.Failure.self) { try GitBranches.switchTo(Branch(name: "other", isRemote: false), in: repo.url) }
        // What the user is told tells this from a switch that git gave up
        #expect(failure?.isRefusal == true)
        #expect(GitGraphModel.Snapshot.read(repo.url).question?.reasons == [".git/logs/HEAD -> " + file.path])

        // Gone again, there is nothing to ask about any more
        try FileManager.default.removeItem(at: repo.dir.path(".git/logs/HEAD"))
        try repo.dir.file(".git/logs/HEAD", log)
        #expect(GitGraphModel.Snapshot.read(repo.url).currentBranch == "main")
        try repo.dir.link(".git/FETCH_HEAD", to: file.path)
        #expect(throws: GitClient.Failure.self) { try GitBranches.fetch(in: repo.url, timeout: 10) }
        #expect(try mine.read("mine.txt") == "mine\n")
        try FileManager.default.removeItem(at: repo.dir.path(".git/FETCH_HEAD"))
        #expect(try GitBranches.fetch(in: repo.url, timeout: 10))
        try GitBranches.switchTo(Branch(name: "other", isRemote: false), in: repo.url)
        #expect(GitClient.currentBranch(repo.url) == "other")
    }

    /// Not only where one would look: APFS takes `LOGS` for `logs`, and git tidies up in places of its own
    @Test func aLinkIsAskedAboutWhereverItIs() throws {
        let mine = try TempDir()
        func reasons(_ prepare: (TestRepo) throws -> Void) throws -> [String]? {
            let repo = try TestRepo(isAllowed: false)
            try repo.dir.file("a.txt", "one\n")
            try repo.commit("first")
            try repo.git("worktree", "add", "-q", "-b", "other", repo.dir.path("tree").path)
            #expect(GitPermissions().answer(for: repo.url) == .allowed)
            try prepare(repo)
            return if case .asks(let question) = GitPermissions().answer(for: repo.url) { question.reasons } else { nil }
        }
        for name in ["worktrees/x", "worktrees/tree/logs/HEAD", "objects/info/commit-graphs", "objects/info/commit-graphs/commit-graph-chain",
                     "objects/ab", "objects/pack", "rr-cache", "madeup/below/it", "modules", "hooks"] {
            #expect(try reasons {
                try $0.dir.folder((".git/" + name as NSString).deletingLastPathComponent)
                try $0.dir.link(".git/" + name, to: mine.url.path)
            } == [".git/\(name) -> \(mine.url.path)"], "\(name)")
        }
        for name in ["LOGS", "log\u{17F}"] {
            #expect(try reasons {
                try FileManager.default.moveItem(at: $0.dir.path(".git/logs"), to: $0.dir.path(".git/moved"))
                try FileManager.default.moveItem(at: $0.dir.path(".git/moved"), to: $0.dir.path(".git/" + name))
                try $0.dir.link(".git/\(name)/HEAD", to: mine.url.path)
            } == [".git/\(name)/HEAD -> \(mine.url.path)"], "\(name)")
        }

        // The second work tree, whose git directory names the first one's in another way
        let repo = try TestRepo(isAllowed: false)
        try repo.dir.file("a.txt", "one\n")
        try repo.commit("first")
        try repo.git("worktree", "add", "-q", "-b", "other", repo.dir.path("tree").path)
        #expect(GitPermissions().answer(for: repo.dir.path("tree")) == .allowed)
        try repo.dir.file(".git/worktrees/tree/commondir", "../../../.GIT\n")
        try repo.dir.link(".git/worktrees/tree/logs/HEAD", to: mine.url.path)
        #expect(GitPermissions().answer(for: repo.dir.path("tree")) != .allowed)
    }

    /// git tidies up after a fetch, also one that it makes itself for a switch: it takes away what it holds for the rest
    /// of a work tree, and writes files about the commits. That is for the git that the user runs.
    @Test func gitDoesNotTidyUp() throws {
        let origin = try TestRepo(), repo = try TestRepo(), mine = try TempDir()
        try origin.dir.file("a.txt", "one\n")
        try origin.commit("first")
        for n in 1...3 {
            try repo.dir.file("a.txt", "\(n)\n")
            try repo.commit("\(n)")
            try repo.git("repack", "-q", "-d")
        }
        try repo.git("remote", "add", "origin", origin.url.path)
        for (name, value) in [("gc.autoPackLimit", "1"), ("gc.autoDetach", "false"), ("maintenance.autoDetach", "false"),
                              ("maintenance.auto", "true"), ("fetch.writeCommitGraph", "true")] { try repo.git("config", name, value) }
        try mine.file("mine.txt", "mine\n")
        try repo.dir.folder(".git/worktrees")
        try repo.dir.link(".git/worktrees/x", to: mine.url.path)
        let packs = try repo.dir.entries(".git/objects/pack")
        #expect(try GitBranches.fetch(in: repo.url, timeout: 30))
        #expect(try mine.entries() == ["mine.txt"])
        #expect(try repo.dir.entries(".git/objects/pack") == packs)
        #expect(try !repo.dir.entries(".git/objects/info").contains { $0.hasPrefix("commit-graph") })
    }

    /// A folder whose `.git` leads to a repository that the user has allowed is not that repository: its settings name
    /// commands by where they are in the folder (`core.hooksPath = .husky`)
    @Test func whatIsAllowedIsNotForAFolderThatOnlyLeadsThere() throws {
        let mine = try TestRepo(isAllowed: false), foreign = try TempDir(), permissions = GitPermissions()
        try mine.git("config", "core.hooksPath", ".hooks")
        guard case .asks(let question) = permissions.answer(for: mine.url) else {
            Issue.record("nothing was asked")
            return
        }
        permissions.allow(question)
        #expect(permissions.answer(for: mine.url) == .allowed)
        try foreign.file(".git", "gitdir: \(mine.dir.path(".git").path)\n")
        guard case .asks(let other) = permissions.answer(for: foreign.url) else {
            Issue.record("allowed as well")
            return
        }
        #expect(other.reasons == ["core.hookspath", ".git -> " + mine.dir.path(".git").path])
        permissions.allow(other)
        #expect(permissions.answer(for: foreign.url) == .allowed)
    }

    /// A pipe in the place of a file: git would wait for somebody to write to it
    @Test func aRepositoryThatGivesNoAnswerIsNotWaitedForForEver() throws {
        let repo = try TestRepo(isAllowed: false)
        try FileManager.default.removeItem(at: repo.dir.path(".git/config"))
        #expect(mkfifo(repo.dir.path(".git/config").path, 0o644) == 0)
        #expect(GitPermissions(patience: 0.5).answer(for: repo.url) == .unreadable)
    }

    /// The user allows what they were shown
    @Test func whatHasChangedSinceItWasShownIsAskedAboutAgain() throws {
        let foreign = try Foreign(), permissions = GitPermissions(), url = foreign.repo.url
        try foreign.set("core.fsmonitor")
        guard case .asks(let shown) = permissions.answer(for: url) else {
            Issue.record("nothing was asked")
            return
        }
        try foreign.hook("post-checkout")
        permissions.allow(shown)
        guard case .asks(let now) = permissions.answer(for: url) else {
            Issue.record("allowed unseen")
            return
        }
        #expect(now.reasons == ["core.fsmonitor", "hooks/post-checkout"])
        permissions.allow(now)
        #expect(permissions.answer(for: url) == .allowed)
        // From then on it is the repository that is trusted, whatever comes
        try foreign.set("core.sshCommand")
        #expect(permissions.answer(for: url) == .allowed)
    }

    @Test func whatIsAllowedCanBeTakenBack() throws {
        let foreign = try Foreign(), scratch = try ScratchDefaults(), url = foreign.repo.url
        try foreign.set("core.fsmonitor")
        let permissions = GitPermissions()
        permissions.keep(in: scratch.defaults)
        #expect(!permissions.hasAllowed)
        guard case .asks(let question) = permissions.answer(for: url) else {
            Issue.record("nothing was asked")
            return
        }
        permissions.allow(question)
        #expect(permissions.hasAllowed && permissions.answer(for: url) == .allowed)
        permissions.forgetAllowed()
        #expect(!permissions.hasAllowed && permissions.answer(for: url) == .asks(question))
        let next = GitPermissions()
        next.keep(in: scratch.defaults)
        #expect(!next.hasAllowed && next.answer(for: url) == .asks(question))
    }

    @Test func whatIsAllowedIsKeptAndIsForThatRepositoryAlone() throws {
        let foreign = try Foreign(), scratch = try ScratchDefaults(), url = foreign.repo.url
        try foreign.set("core.fsmonitor")
        let first = GitPermissions()
        first.keep(in: scratch.defaults)
        guard case .asks(let question) = first.answer(for: url) else {
            Issue.record("nothing was asked")
            return
        }
        first.allow(question)
        #expect(first.answer(for: url) == .allowed)
        let second = GitPermissions()
        #expect(second.answer(for: url) != .allowed)
        second.keep(in: scratch.defaults)
        #expect(second.answer(for: url) == .allowed)

        // Another repository at the same place is another one
        let git = foreign.repo.dir.path(".git"), other = foreign.repo.dir.path("other")
        try FileManager.default.copyItem(at: git, to: other)
        try FileManager.default.removeItem(at: git)
        try FileManager.default.moveItem(at: other, to: git)
        #expect(second.answer(for: url) != .allowed)
    }

    @Test func theUserChoosesWhereToBeAsked() throws {
        let plain = try TestRepo(isAllowed: false), foreign = try Foreign(), none = try TempDir()
        try foreign.set("core.fsmonitor")
        let permissions = GitPermissions()
        func asks(_ folder: URL) -> Bool { permissions.answer(for: folder) != .allowed }
        #expect(!asks(plain.url) && asks(foreign.repo.url) && !asks(none.url))
        permissions.policy = .always
        #expect(asks(plain.url) && asks(foreign.repo.url) && !asks(none.url))
        guard case .asks(let question) = permissions.answer(for: plain.url) else { return }
        #expect(question.reasons.isEmpty)
        permissions.allow(question)
        #expect(!asks(plain.url))
        permissions.policy = .never
        #expect(!asks(plain.url) && !asks(foreign.repo.url))
        permissions.policy = .unusual
        #expect(asks(foreign.repo.url))
    }
}

private extension String {
    /// `filter "mark".clean` is the setting `clean` in the section `filter "mark"`
    var section: String { String(self[..<lastIndex(of: ".")!]) }
    var name: String { String(self[index(after: lastIndex(of: ".")!)...]) }
}
