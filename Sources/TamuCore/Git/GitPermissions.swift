import Foundation

/// Decides whether git is run in a repository.
///
/// git does as the settings of the repository say, and some of them name commands: `core.fsmonitor` runs with a mere
/// `git status`, a filter with a diff, a hook with a switch. A folder that came from somebody else with its `.git` in
/// it (an archive, a shared disk) would run what they wrote as soon as it is opened. So git is run only where the
/// repository has nothing but settings that are known to be harmless, which is all that a clone and the everyday use
/// of git write, and where the user has allowed it. The user can choose to be asked about every repository, or about
/// none (`Policy`).
///
/// The harmless settings are listed, not the dangerous ones: what is not known is asked about, and a setting that a
/// later git learns to run needs no change here.
package final class GitPermissions: @unchecked Sendable {
    package static let shared = GitPermissions()

    /// Where the user is asked before git is run
    package enum Policy: String, Sendable, CaseIterable {
        /// In a repository with something that is not known to be harmless (the default)
        case unusual
        /// In every repository that was not allowed yet
        case always
        /// Nowhere: whatever a repository says is run
        case never
    }

    /// What the user is asked about
    package struct Question: Sendable, Equatable {
        /// The repository's git directory. The work trees of one repository share it.
        package let directory: String
        /// The settings, the hooks and the links that are not known to be harmless. None when the user is asked everywhere and
        /// there is nothing of the kind.
        package let reasons: [String]
        /// The directory and which one it is: another one that comes to the same path later is asked about again. With
        /// the folder where that one only leads to the directory: it is not what was allowed as the repository's own.
        let repository: String
        /// The folder with the `.git`
        let top: String
    }

    package enum Answer: Sendable, Equatable {
        /// git may be run: there is nothing to ask about, the user has allowed it, or there is no repository
        case allowed
        case asks(Question)
        /// git does not say what the settings are, a part of the repository cannot be looked at, or git would take
        /// something else for the repository than what is looked at here. It is not run then: it would fail, or do what
        /// nobody has looked at.
        case unreadable
    }

    private struct Entry {
        let stamps: [String: Stamp]
        /// What there is to ask about
        let question: Question
    }

    private static let key = "allowedRepositories"
    private let lock = NSLock()
    private var asking = Policy.unusual
    private var allowed: Set<String> = []
    private var defaults: UserDefaults?
    private var entries: [String: Entry] = [:]
    /// How long git may take to answer. One that waits for ever (for a pipe in the place of a file) is ended.
    private let patience: TimeInterval

    package init(patience: TimeInterval = 10) { self.patience = patience }

    package var policy: Policy {
        get { lock.withLock { asking } }
        set { lock.withLock { asking = newValue } }
    }

    /// Keeps what the user allows in the defaults, and takes in what was allowed before. Without this it is forgotten
    /// when the app ends.
    package func keep(in defaults: UserDefaults) {
        lock.withLock {
            self.defaults = defaults
            allowed.formUnion(defaults.stringArray(forKey: Self.key) ?? [])
        }
    }

    /// The user lets git do as this repository says, from now on. Nothing is allowed when there is something else to
    /// ask about by now than what they were shown. Runs git: call it off the main thread.
    package func allow(_ question: Question) {
        guard look(at: question.top)?.question == question else { return }
        lock.withLock {
            allowed.insert(question.repository)
            defaults?.set(allowed.sorted(), forKey: Self.key)
        }
    }

    /// Whether the user has allowed git in any repository
    package var hasAllowed: Bool { lock.withLock { !allowed.isEmpty } }

    /// Takes back all that the user has allowed: they are asked again
    package func forgetAllowed() {
        lock.withLock {
            allowed = []
            defaults?.removeObject(forKey: Self.key)
        }
    }

    /// Whether git may be run in the folder, to change the repository (`isChanging`) or only to read it. Runs git itself
    /// when the repository is a new one or its settings have changed: call it off the main thread.
    package func answer(for folder: URL, isChanging: Bool = false) -> Answer {
        guard policy != .never else { return .allowed }
        let path = FilePath.canonical(folder).path
        // Below a `.git` git finds more repositories (those of the submodules and of other work trees), and takes them
        // for what they are whatever it is told (`GitClient.place`). A link can lead there.
        guard !path.split(separator: "/").contains(where: { $0.lowercased() == ".git" }) else { return .unreadable }
        guard let top = Self.repository(of: path) else { return .allowed }
        // Only leave to read is given from memory. The stamps do not tell of a link that came or went since: it matters
        // when git writes, and when the user has taken away what they were asked about.
        if !isChanging, let known = lock.withLock({ entries[top] }), answer(to: known.question) == .allowed,
           known.stamps.allSatisfy({ (Stamp($0.key) ?? .missing) == $0.value }) {
            return .allowed
        }
        let entry = look(at: top)
        // No answer is not kept (whatever is in the way can be put right without a sign), nor is the one before it
        lock.withLock { entries[top] = entry }
        return entry.map { answer(to: $0.question) } ?? .unreadable
    }

    private func answer(to question: Question) -> Answer {
        lock.withLock {
            let isUnusual = !question.reasons.isEmpty
            return allowed.contains(question.repository) || !isUnusual && asking != .always ? .allowed : .asks(question)
        }
    }

    // MARK: - Reading a repository

    /// The folder whose `.git` git comes to first, from this one upwards; nil outside a repository. A folder that is
    /// a git directory itself is none: git is told not to take it for one (`GitClient.place`), because it can be a
    /// part of what was cloned, with settings of its own.
    private static func repository(of folder: String) -> String? {
        var path = folder
        while true {
            if Stamp(path == "/" ? "/.git" : path + "/.git") != nil { return path }
            guard path != "/", !path.isEmpty else { return nil }
            path = (path as NSString).deletingLastPathComponent
        }
    }

    /// nil when git does not say what is there
    private func look(at top: String) -> Entry? {
        let folder = URL(fileURLWithPath: top, isDirectory: true)
        var stamps: [String: Stamp] = [:]
        // Taken before git reads what is there: what changes meanwhile is seen the next time
        func watch(_ path: String) { stamps[path] = Stamp(path) ?? .missing }
        watch(top + "/.git")
        guard let paths = places(in: folder) else { return nil }
        let own = paths[0], common = paths[1], hooks = common + "/hooks"
        watch(own + "/commondir")
        watch(own + "/config.worktree")
        watch(common + "/config")
        watch(hooks)
        guard let list = try? GitClient.ask(["config", "--list", "--show-scope", "--name-only", "-z"], in: folder, timeout: patience),
              let identity = Stamp(common)?.identity else { return nil }
        var elsewhere: [String] = []
        // The files that git reads and writes are somewhere else than in the folder with the `.git`
        if FilePath.canonical(URL(fileURLWithPath: paths[2])).path != top { elsewhere.append("core.worktree") }
        elsewhere += Self.detours(from: top, own: own, common: common, hasWorkTree: Self.names(in: list).contains("core.worktree"))
        // The directory of a second work tree is in there too, or it is a detour
        guard let links = Self.links(in: common) else { return nil }
        let repository = identity + ":" + common + (elsewhere.isEmpty ? "" : ":" + top)
        return Entry(stamps: stamps, question: Question(
            directory: common, reasons: Self.questionable(in: list) + elsewhere + links + Self.hooks(in: hooks),
            repository: repository, top: top))
    }

    /// The git directory, the one that all work trees share, and the top folder; nil when git does not name all three.
    /// (Neither this nor the list of the settings runs anything, whatever the settings are.)
    private func places(in folder: URL) -> [String]? {
        let names = ["--git-dir", "--git-common-dir", "--show-toplevel"]
        /// git's answer without the line break that ends it
        func ask(_ names: [String]) -> String? {
            guard let answer = try? GitClient.ask(["rev-parse", "--path-format=absolute"] + names, in: folder, timeout: patience),
                  answer.last == 0x0A else { return nil }
            return String(decoding: answer.dropLast(), as: UTF8.self)
        }
        guard let answer = ask(names) else { return nil }
        let paths = answer.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if paths.count == names.count { return paths }
        // A line break in the name of a folder: one at a time
        let single = names.compactMap { ask([$0]) }
        return single.count == names.count ? single : nil
    }

    /// Where the `.git` is not the repository's own, but leads to another one: a switch of the branch would change that.
    /// The `.git` of a submodule and of a second work tree is a file with a path in it. The repository there knows of
    /// the folder then, by its setting or by a file with the path back.
    private static func detours(from top: String, own: String, common: String, hasWorkTree: Bool) -> [String] {
        let git = top + "/.git"
        func real(_ path: String) -> String { FilePath.canonical(URL(fileURLWithPath: path)).path }
        var found: [String] = []
        if let target = try? FileManager.default.destinationOfSymbolicLink(atPath: git) {
            found.append(".git -> " + target)
        } else if !FilePath.isFolder(URL(fileURLWithPath: git)), !hasWorkTree {
            let back = (try? String(contentsOfFile: own + "/gitdir", encoding: .utf8))?.trimmingCharacters(in: .newlines)
            if back.map({ real($0.hasPrefix("/") ? $0 : own + "/" + $0) }) != real(git) { found.append(".git -> " + own) }
        }
        if own != common, !FilePath.isBelow(real(own), real(common) + "/worktrees") { found.append(".git/commondir -> " + common) }
        return found
    }

    /// The links in the git directory, each with where it leads: git writes through them, into a file of the user's (what
    /// it notes about a switch holds the name of the branch), and clears folders behind them. It makes none itself.
    /// Everything is looked at but what is known to need no look (`isPassedOver`), and not the other way round: the disk
    /// takes `LOGS` for `logs`, and git has more places that it writes to than one would name.
    /// nil when a part cannot be looked at: git finds a file by its name in a folder that cannot be listed, and a link
    /// there would go unseen.
    private static func links(in directory: String) -> [String]? {
        guard let path = strdup(directory) else { return nil }
        defer { free(path) }
        var arguments: [UnsafeMutablePointer<CChar>?] = [path, nil]
        // As in `FileIndex.walk`
        guard let stream = fts_open(&arguments, FTS_PHYSICAL | FTS_NOCHDIR, nil) else { return nil }
        defer { fts_close(stream) }
        var found: [String] = []
        while true {
            errno = 0
            guard let entry = fts_read(stream) else { return errno == 0 ? found.sorted() : nil }
            let info = Int32(entry.pointee.fts_info)
            if [FTS_DNR, FTS_ERR, FTS_NS].contains(info) {
                // Gone since its folder was listed: git makes files and takes them away all the time
                if entry.pointee.fts_errno == ENOENT { continue }
                return nil
            }
            guard entry.pointee.fts_level > 0, [FTS_SL, FTS_SLNONE, FTS_D].contains(info) else { continue }
            let full = String(cString: entry.pointee.fts_path)
            // By bytes: a mark at the start of a name would be one character with the `/` before it
            let part = String(decoding: full.utf8.dropFirst(directory.utf8.count + 1), as: UTF8.self)
            if info != FTS_D {
                found.append(".git/\(part) -> " + ((try? FileManager.default.destinationOfSymbolicLink(atPath: full)) ?? "?"))
            } else if isPassedOver(part) {
                fts_set(stream, entry, FTS_SKIP)
            }
        }
    }

    /// A folder in the git directory whose contents need no look: the repositories of the submodules, which are looked at
    /// on their own when git is to be run there, the hooks (`hooks`), and the folders of the objects, where git makes new
    /// files and never writes into one that is there. There can be very many of those.
    private static func isPassedOver(_ part: String) -> Bool {
        if ["modules", "hooks", "objects/pack", "lfs/objects"].contains(part) { return true }
        let name = part.dropFirst("objects/".count)
        return part.hasPrefix("objects/") && name.utf8.count == 2 && name.allSatisfy(\.isHexDigit)
    }

    /// The settings in the output of `git config --list --show-scope --name-only -z` that belong to the repository
    /// (the user's own are the user's own business) and are not known to be harmless, each once
    package static func questionable(in output: Data) -> [String] {
        var found: [String] = []
        for name in names(in: output) where !isHarmless(name) && !found.contains(name) { found.append(name) }
        return found
    }

    private static func names(in output: Data) -> [String] {
        let fields = output.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        return stride(from: 0, to: fields.count - 1, by: 2)
            .filter { fields[$0] == "local" || fields[$0] == "worktree" }.map { fields[$0 + 1] }
    }

    /// Everything among the hooks but the samples that come with every repository. Whether git would run it (it has
    /// to be executable) is not looked at: that can change without a sign.
    private static func hooks(in folder: String) -> [String] {
        guard Stamp(folder) != nil else { return [] }
        // One that cannot be listed can hold hooks all the same
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return ["hooks"] }
        return names.filter { !$0.hasSuffix(".sample") && !$0.hasPrefix(".") }.sorted().map { "hooks/" + $0 }
    }

    /// Whether the setting is known to name nothing that git would run. git writes the section and the last part in
    /// small letters; what is between them (the name of a remote) can hold anything, points too.
    package static func isHarmless(_ name: String) -> Bool {
        guard let first = name.firstIndex(of: "."), let last = name.lastIndex(of: ".") else { return false }
        let section = String(name[..<first]), key = String(name[name.index(after: last)...])
        if first == last { return harmless[section]?.contains(key) == true }
        // What other programs keep about a branch is under names of their own, and git passes over it
        return section == "branch" || harmlessOfOne[section]?.contains(key) == true
    }

    private static let harmless: [String: Set<String>] = [
        // `core.worktree` is in every submodule. Where it leads is looked at (`look`).
        "core": ["repositoryformatversion", "filemode", "bare", "logallrefupdates", "ignorecase", "precomposeunicode",
                 "symlinks", "worktree", "autocrlf", "safecrlf", "eol", "whitespace", "quotepath", "abbrev", "longpaths",
                 "sparsecheckout", "sparsecheckoutcone", "untrackedcache", "splitindex", "preloadindex", "trustctime",
                 "checkstat", "commitgraph", "multipackindex", "compression", "bigfilethreshold", "sharedrepository"],
        "user": ["name", "email", "signingkey", "useconfigonly"],
        "commit": ["gpgsign"], "tag": ["gpgsign"], "init": ["defaultbranch"], "index": ["sparse", "version", "threads"],
        "pull": ["rebase", "ff"], "merge": ["ff", "conflictstyle"], "rebase": ["autosquash", "autostash", "updaterefs"],
        "push": ["default", "autosetupremote", "followtags"], "rerere": ["enabled", "autoupdate"],
        "fetch": ["prune", "prunetags", "parallel", "writecommitgraph"], "submodule": ["active"],
        "gc": ["auto", "autodetach"], "maintenance": ["auto", "strategy"], "i18n": ["commitencoding", "logoutputencoding"],
        "lfs": ["repositoryformatversion"],
        // Not `refstorage`: it can name any place on the disk, and a switch writes there
        "extensions": ["objectformat", "compatobjectformat", "partialclone", "worktreeconfig", "relativeworktrees",
                       "preciousobjects", "noop", "noop-v1"],
    ]

    /// Those with a name between the section and the key (`remote.origin.url`)
    private static let harmlessOfOne: [String: Set<String>] = [
        "remote": ["url", "pushurl", "fetch", "push", "tagopt", "prune", "prunetags", "mirror", "promisor",
                   "partialclonefilter", "skipdefaultupdate", "skipfetchall", "followremotehead", "gh-resolved"],
        "submodule": ["url", "active", "branch", "ignore", "shallow", "fetchrecursesubmodules"],
        "lfs": ["access"],
    ]

    /// Tells whether what is at a path is still the same. Of a folder with a repository in it only which one it is
    /// counts: git writes into it all the time.
    private struct Stamp: Equatable {
        let identity: String
        private let content: [Int]

        static let missing = Stamp()

        private init() { (identity, content) = ("", []) }

        /// nil when there is nothing at the path
        init?(_ path: String) {
            var info = stat()
            guard stat(path, &info) == 0 else { return nil }
            identity = "\(info.st_ino):\(info.st_birthtimespec.tv_sec).\(info.st_birthtimespec.tv_nsec)"
            let isRepository = info.st_mode & S_IFMT == S_IFDIR && (path as NSString).lastPathComponent == ".git"
            content = isRepository ? [] : [Int(info.st_size), info.st_mtimespec.tv_sec, info.st_mtimespec.tv_nsec,
                                           info.st_ctimespec.tv_sec, info.st_ctimespec.tv_nsec]
        }
    }
}
