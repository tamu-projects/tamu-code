import Foundation

/// A branch of the repository: one of its own, or one it knows of a remote
package struct Branch: Sendable, Hashable, Identifiable {
    /// "main", or with its remote "origin/main"
    package let name: String
    package let isRemote: Bool
    /// The branch that is checked out
    package let isCurrent: Bool

    package var id: String { (isRemote ? "remote:" : "local:") + name }

    /// The branch of the repository's own that switching to this one gives: for a remote's branch, its name
    /// without the remote
    package var localName: String {
        guard isRemote, let slash = name.firstIndex(of: "/") else { return name }
        return String(name[name.index(after: slash)...])
    }

    package init(name: String, isRemote: Bool, isCurrent: Bool = false) {
        self.name = name
        self.isRemote = isRemote
        self.isCurrent = isCurrent
    }
}

/// The branches of a repository, switching to one of them, and fetching from the remote.
///
/// Listing only reads. The other two are the only calls in the app that change a repository:
/// - `switchTo` changes the work tree and the index, as `git switch` does, and nothing is ever forced: no
///   `--force`, no discarding of changes, no stash. What git refuses stays refused, and its words are handed
///   on.
/// - `fetch` changes the remote's branches as the repository knows them, and talks to the remote's server.
///   It never asks for anything: without a terminal a question would wait for ever, or come up as a dialog
///   every time. What cannot be had without asking fails.
///
/// Everything here blocks: call it off the main thread.
package enum GitBranches {
    /// No more branches of the repository's own than this are listed, and no more of the remotes': the ones
    /// committed to last. The two are counted apart (a remote with many branches does not push out the
    /// repository's own), and the branch that is checked out is always listed.
    package static let limit = 200

    /// The folder is not in the repository that was to be switched (any more), or git cannot say which it is in
    package struct OtherRepository: Error {}

    /// The repository's own branches, then the remotes' branches that it has none of its own for; in each
    /// group the ones committed to last come first
    package static func list(in dir: URL, environment: [String: String] = [:]) -> [Branch] {
        let output = try? GitClient.run(["for-each-ref", "--sort=-committerdate",
                                         "--format=%(HEAD)%00%(refname)", "refs/heads", "refs/remotes"],
                                        in: dir, environment: environment)
        return parse(output ?? "")
    }

    /// Reads the lines `list` asks for (a star for the branch that is checked out, a NUL, the full name) and
    /// applies `limit`
    package static func parse(_ output: String) -> [Branch] {
        var local: [Branch] = [], remote: [Branch] = []
        for line in output.split(separator: "\n") {
            let fields = line.split(separator: "\0", omittingEmptySubsequences: false)
            guard fields.count == 2 else { continue }
            let ref = fields[1]
            if ref.hasPrefix("refs/heads/") {
                local.append(Branch(name: String(ref.dropFirst("refs/heads/".count)), isRemote: false, isCurrent: fields[0] == "*"))
            } else if ref.hasPrefix("refs/remotes/"), !ref.hasSuffix("/HEAD") {
                remote.append(Branch(name: String(ref.dropFirst("refs/remotes/".count)), isRemote: true))
            }
        }
        // A remote's branch that the repository has its own of is reached through its own
        let own = Set(local.map(\.name))
        let current = local.dropFirst(limit).filter(\.isCurrent)
        return local.prefix(limit) + current + remote.filter { !own.contains($0.localName) }.prefix(limit)
    }

    /// Switches to the branch. For a remote's branch that makes a branch of the repository's own which follows
    /// it. Throws what git says when it refuses (changes that would be overwritten, a branch that is checked
    /// out in another work tree, …).
    ///
    /// Left to itself git writes over a file it ignores when the other branch tracks that path (a local
    /// configuration that is ignored here), and takes an ignored folder away for a tracked file, without a
    /// word. `--no-overwrite-ignore` makes it refuse those as it refuses for any other file of the user's.
    ///
    /// `top` is the top folder (the real path) of the repository that is meant, and `OtherRepository` is
    /// thrown when that is not the one the folder is in. git looks for the repository by itself, from the
    /// folder upwards, and switches the one it finds: with the `.git` of a repository inside another one gone,
    /// that is the outer one, which nobody asked about. Without `top`, whichever git finds is switched.
    package static func switchTo(_ branch: Branch, in dir: URL, ofRepositoryAt top: URL? = nil,
                                 environment: [String: String] = [:]) throws {
        // A name is handed to git as a name, never as an option
        guard !branch.name.hasPrefix("-") else { throw GitClient.Failure(message: "invalid branch name") }
        if let top, GitChanges.topLevel(of: dir).map(FilePath.canonical)?.path != top.path { throw OtherRepository() }
        let how = branch.isRemote ? "--track" : "--no-guess"
        // Quiet: to say what is changed, git would run in the submodules, with settings nobody has looked at. The user's
        // own can have every switch go into them.
        _ = try GitClient.run(["switch", "--quiet", "--no-recurse-submodules", "--no-overwrite-ignore", how, branch.name], in: dir,
                              environment: quiet.merging(environment) { _, given in given }, isChanging: true)
    }

    /// Fetches from the remote of the current branch (git's default), and only what brings the remote's
    /// branches as the repository knows them up to date. False when nothing was done: there is no such
    /// remote, or the user's settings would make the fetch write elsewhere. Ended after `timeout` seconds.
    ///
    /// A plain `git fetch` does whatever the settings say, and they can say to move the repository's own
    /// branches (a refspec that leads there, a mirror) and to delete (pruning, of tags too). This fetch is
    /// started by the app and not by the user, so it must not: with such a refspec it does not run, and
    /// nothing is pruned whatever is set. Submodules are left alone (each has settings of its own).
    @discardableResult
    package static func fetch(in dir: URL, timeout: TimeInterval = 60, environment: [String: String] = [:]) throws -> Bool {
        let environment = quiet.merging(environment) { _, given in given }
        guard let remote = remoteToFetch(in: dir, environment) else { return false }
        _ = try GitClient.run(["fetch", "--quiet", "--no-prune", "--no-prune-tags", "--no-recurse-submodules", remote],
                              in: dir, environment: environment, timeout: timeout, isChanging: true)
        return true
    }

    /// The remote a fetch without a name goes to: the one the branch that is checked out follows, else
    /// "origin". nil when it is not set up to fetch, or when anything it fetches would be written outside
    /// `refs/remotes/`.
    private static func remoteToFetch(in dir: URL, _ environment: [String: String]) -> String? {
        func ask(_ arguments: [String]) -> String? {
            (try? GitClient.run(arguments, in: dir, environment: environment))?.trimmingCharacters(in: .newlines)
        }
        var remote = "origin"
        // Not `--short`: with a tag of the same name that is "heads/main", which no setting is under
        if let branch = ask(["symbolic-ref", "--quiet", "HEAD"]).map(GitClient.shortName(ofBranch:)), !branch.isEmpty,
           let followed = ask(["config", "--get", "branch.\(branch).remote"]), !followed.isEmpty, followed != "." {
            remote = followed
        }
        // A name is handed to git as a name, never as an option
        guard !remote.hasPrefix("-"), let refspecs = ask(["config", "--get-all", "remote.\(remote).fetch"]),
              !refspecs.isEmpty else { return nil }
        return refspecs.split(separator: "\n").allSatisfy(writesAmongTheRemotesBranches) ? remote : nil
    }

    /// Whether what a fetch refspec ("+refs/heads/*:refs/remotes/origin/*") brings is written where the
    /// remotes' branches are kept. One that only leaves branches out, or names no place to write to, writes
    /// nothing of its own.
    private static func writesAmongTheRemotesBranches(_ refspec: Substring) -> Bool {
        if refspec.hasPrefix("^") { return true }
        guard let colon = refspec.firstIndex(of: ":") else { return true }
        let destination = refspec[refspec.index(after: colon)...]
        return destination.isEmpty || destination.hasPrefix("refs/remotes/")
    }

    /// Nobody is there to answer: git and ssh do not ask for a name, a password or a passphrase, and the
    /// helpers that would put up a dialog are not started.
    ///
    /// These two calls may bring objects from the remote, which every other call is kept from
    /// (`GitClient.environment`): a fetch is there to do it, and a switch in a repository that was cloned
    /// without all of its objects cannot write the files otherwise. Unless the user turned that off for
    /// every git they run.
    private static let quiet = [
        "GIT_TERMINAL_PROMPT": "0", "GIT_ASKPASS": "/usr/bin/true", "SSH_ASKPASS": "/usr/bin/true",
        "SSH_ASKPASS_REQUIRE": "never", "GCM_INTERACTIVE": "never",
        "GIT_NO_LAZY_FETCH": ProcessInfo.processInfo.environment["GIT_NO_LAZY_FETCH"] ?? "0",
    ]
}

/// Who last changed each line of a file, and when: what `git blame` says
package struct Blame: Sendable, Equatable {
    package struct Commit: Sendable, Equatable {
        package let hash: String
        package let author: String
        package let date: Date
        package let summary: String
        /// The line is not in any commit yet (changed in the work tree)
        package var isUncommitted: Bool { hash.allSatisfy { $0 == "0" } }

        package init(hash: String, author: String, date: Date, summary: String) {
            self.hash = hash
            self.author = author
            self.date = date
            self.summary = summary
        }
    }

    /// The commits the lines come from; each is kept once however many lines it has
    package let commits: [Commit]
    /// For every line of the file, the place of its commit in `commits`
    package let lines: [Int32]

    package init(commits: [Commit], lines: [Int32]) {
        self.commits = commits
        self.lines = lines
    }

    /// The commit of a line (counted from zero), or nil when there is no such line
    package func commit(ofLine line: Int) -> Commit? {
        guard lines.indices.contains(line), commits.indices.contains(Int(lines[line])) else { return nil }
        return commits[Int(lines[line])]
    }

    /// A file larger than this is not asked about: the answer takes long and is kept in memory
    package static let byteLimit = 2_000_000

    /// Asks git about the file as it is on disk. nil when git has no answer: the file is not in a
    /// repository, is not tracked, is too large. Blocking: call it off the main thread.
    package static func read(_ file: URL, environment: [String: String] = [:]) -> Blame? {
        let folder = file.deletingLastPathComponent()
        guard let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= byteLimit,
              let output = try? GitClient.runData(["--no-optional-locks", "--literal-pathspecs", "blame", "--porcelain",
                                                   "--encoding=UTF-8", "--", file.lastPathComponent],
                                                  in: folder, environment: environment) else { return nil }
        return parse(output)
    }

    /// Reads the porcelain format: for each run of lines a head "<hash> <line before> <line now> [<count>]",
    /// the first time a commit is named its details ("author …", "author-time …", "summary …"), then the
    /// line itself after a tab
    package static func parse(_ output: Data) -> Blame? {
        var commits: [Commit] = [], places: [String: Int32] = [:], lines: [Int32] = []
        var hash = "", author = "", time = 0.0, summary = ""
        var known = false
        for raw in output.split(separator: 10, omittingEmptySubsequences: false) {
            if raw.first == 9 {
                // The line's text: the head and the details before it are complete
                if !known {
                    places[hash] = Int32(commits.count)
                    commits.append(Commit(hash: hash, author: author, date: Date(timeIntervalSince1970: time), summary: summary))
                }
                guard let place = places[hash] else { return nil }
                lines.append(place)
                continue
            }
            let line = String(decoding: raw, as: UTF8.self)
            let space = line.firstIndex(of: " ") ?? line.endIndex
            let word = line[..<space], rest = space < line.endIndex ? String(line[line.index(after: space)...]) : ""
            // The name of a commit: 40 digits, or 64 in a repository that names its objects with SHA-256
            if word.count == 40 || word.count == 64, word.allSatisfy(\.isHexDigit) {
                hash = String(word)
                known = places[hash] != nil
                if !known { (author, time, summary) = ("", 0, "") }
            } else if word == "author" {
                author = rest
            } else if word == "author-time" {
                time = Double(rest) ?? 0
            } else if word == "summary" {
                summary = rest
            }
        }
        return lines.isEmpty ? nil : Blame(commits: commits, lines: lines)
    }
}
