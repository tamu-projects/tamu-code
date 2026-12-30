import Foundation

/// Runs the git that is installed on the user's Mac as a subprocess. Nothing is bundled. When git cannot be found,
/// every call fails without starting anything.
/// Everything here blocks: call it off the main thread.
package enum GitClient {
    package struct Failure: Error {
        package let message: String
        /// git's exit status. nil when git gave no answer (not found, or ended by a signal)
        package let status: Int32?
        /// git was not started, because it may not be run there (`GitPermissions`)
        package let isRefusal: Bool

        package init(message: String, status: Int32? = nil, isRefusal: Bool = false) {
            self.message = message
            self.status = status
            self.isRefusal = isRefusal
        }
    }

    /// The git to run. Never `/usr/bin/git` (see `GitLocator`)
    package static var executable: URL? { GitLocator.shared.current }
    package static var isAvailable: Bool { executable != nil }

    /// Looks for git again (it may have been installed since). True when found.
    @discardableResult
    package static func relocate() -> Bool { GitLocator.shared.relocate() != nil }

    /// What git is told whatever it is to do. The settings hold for every git that it starts in turn.
    /// - Where to work.
    /// - A folder is no repository for merely looking like the inside of a `.git`: such a folder can be a part of what was
    ///   cloned, and its settings would be somebody else's (`GitPermissions`). The setting is the user's to make, and one
    ///   that is given like this counts as that.
    /// - It does not tidy up: after a fetch (also one that a switch needs) it would take away objects and what is left of
    ///   other work trees, and write files about the commits. The git that the user runs does that.
    private static func place(_ dir: URL) -> [String] {
        ["-c", "safe.bareRepository=explicit", "-c", "maintenance.auto=false", "-c", "fetch.writeCommitGraph=false", "-C", dir.path]
    }

    /// The one place where git is started in a folder. `isAllowed` is for `GitPermissions`, which has to ask git
    /// before it can say; everybody else is refused where git may not be run. `isChanging` is for what changes the
    /// repository.
    private static func process(_ args: [String], in dir: URL?, environment: [String: String],
                                isAllowed: Bool = false, isChanging: Bool = false) throws -> Process {
        guard let exe = executable else { throw Failure(message: "git not found") }
        if let dir, !isAllowed, GitPermissions.shared.answer(for: dir, isChanging: isChanging) != .allowed {
            // With a status: this is an answer, which stays until the user gives another one
            throw Failure(message: "git is not allowed to run in this repository", status: 128, isRefusal: true)
        }
        let p = Process()
        p.executableURL = exe
        p.arguments = (dir.map(place) ?? []) + args
        p.standardInput = FileHandle.nullDevice
        p.environment = self.environment(from: ProcessInfo.processInfo.environment, adding: environment)
        return p
    }

    /// The variables that point git at a repository, an index or an object store, whatever folder it is
    /// started in (the ones git itself clears before it works in another repository)
    private static let placeVariables: Set<String> = [
        "GIT_DIR", "GIT_WORK_TREE", "GIT_IMPLICIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_OBJECT_DIRECTORY",
        "GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_COMMON_DIR", "GIT_NAMESPACE", "GIT_PREFIX", "GIT_SHALLOW_FILE",
        "GIT_GRAFT_FILE", "GIT_REPLACE_REF_BASE",
    ]

    /// The environment git runs in: the app's own (`inherited`) with what the caller adds.
    /// - git is told where to work with `-C` and nothing else. Started from inside a git command (a hook,
    ///   an alias, `git rebase -x`), the app inherits variables that name that command's repository; with
    ///   them every call, a switch of branches included, would go to that repository and not to the folder
    ///   that is open.
    /// - A repository that was cloned without all of its objects fetches a missing one whenever a command
    ///   needs it (a blame, the diff of an old commit). That would be the app going out to the network
    ///   without having been asked, with nothing to keep git from asking questions and no time limit: it
    ///   is turned off, and such a command fails. The calls that may fetch say so themselves (`GitBranches`),
    ///   with "0", which is to have no such variable. Handed on as it is, it would tell the git that serves a
    ///   remote on this disk to fetch as well, with the command that the settings of that repository name.
    package static func environment(from inherited: [String: String], adding given: [String: String]) -> [String: String] {
        var environment = inherited.filter { !placeVariables.contains($0.key) }
        environment["GIT_NO_LAZY_FETCH"] = "1"
        environment.merge(given) { _, new in new }
        if environment["GIT_NO_LAZY_FETCH"] == "0" { environment["GIT_NO_LAZY_FETCH"] = nil }
        return environment
    }

    /// For `GitPermissions` alone: runs git without asking whether it may. Only for what starts nothing, whatever the
    /// repository says.
    static func ask(_ args: [String], in dir: URL, timeout: TimeInterval) throws -> Data {
        try output(of: process(args, in: dir, environment: [:], isAllowed: true), okStatuses: [0], timeout: timeout)
    }

    /// Throws unless the exit status is one of `okStatuses`. With a `timeout`, git is ended when it has not
    /// finished by then (a call that talks to a server can wait for ever), and that throws too.
    /// `isChanging`: git changes the repository (`GitPermissions` looks at it anew).
    package static func runData(_ args: [String], in dir: URL?, okStatuses: Set<Int32> = [0], environment: [String: String] = [:],
                                timeout: TimeInterval? = nil, isChanging: Bool = false) throws -> Data {
        try output(of: process(args, in: dir, environment: environment, isChanging: isChanging), okStatuses: okStatuses,
                   timeout: timeout)
    }

    private static func output(of p: Process, okStatuses: Set<Int32>, timeout: TimeInterval?) throws -> Data {
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        try p.run()
        var deadline: DispatchWorkItem?
        if let timeout {
            let end = DispatchWorkItem { p.terminate() }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: end)
            deadline = end
        }
        defer { deadline?.cancel() }
        let (data, errData) = readToEnd(out.fileHandleForReading, err.fileHandleForReading)
        p.waitUntilExit()
        guard p.terminationReason == .exit else { throw Failure(message: "signal \(p.terminationStatus)") }
        guard okStatuses.contains(p.terminationStatus) else {
            throw Failure(message: String(decoding: errData, as: UTF8.self), status: p.terminationStatus)
        }
        return data
    }

    /// Reads both pipes to their ends, taking from whichever has something. Read one after the other, the
    /// one that is not being read fills up (git lists every file a switch would overwrite on its standard
    /// error, a hook can say anything), and git waits for room in it for ever.
    private static func readToEnd(_ first: FileHandle, _ second: FileHandle) -> (Data, Data) {
        var results = [Data(), Data()]
        var polled = [pollfd(fd: first.fileDescriptor, events: Int16(POLLIN), revents: 0),
                      pollfd(fd: second.fileDescriptor, events: Int16(POLLIN), revents: 0)]
        let size = 1 << 16
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: size)
        defer { buffer.deallocate() }
        while polled.contains(where: { $0.fd >= 0 }) {
            if poll(&polled, nfds_t(polled.count), -1) < 0 {
                if errno == EINTR { continue }
                break
            }
            for i in polled.indices where polled[i].fd >= 0 && polled[i].revents != 0 {
                let count = read(polled[i].fd, buffer, size)
                if count > 0 {
                    results[i].append(buffer, count: count)
                } else if count == 0 || errno != EINTR {
                    polled[i].fd = -1 // at its end; `poll` passes over a negative descriptor
                }
            }
        }
        return (results[0], results[1])
    }

    package static func run(_ args: [String], in dir: URL?, okStatuses: Set<Int32> = [0], environment: [String: String] = [:],
                            timeout: TimeInterval? = nil, isChanging: Bool = false) throws -> String {
        String(decoding: try runData(args, in: dir, okStatuses: okStatuses, environment: environment, timeout: timeout,
                                     isChanging: isChanging), as: UTF8.self)
    }

    /// Hands the standard output over record by record, without holding all of it in memory. git is ended when
    /// `onRecord` returns false or `cancel` is cancelled; stopping early does not throw.
    /// `separator` ends a record (`RecordSplitter`); a rest without a separator is handed over last.
    package static func stream(_ args: [String], in dir: URL?, separator: UInt8, okStatuses: Set<Int32> = [0],
                               environment: [String: String] = [:], cancel: CancellationFlag? = nil,
                               onRecord: (Data) -> Bool) throws {
        let p = try process(args, in: dir, environment: environment)
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice // a pipe nobody reads would fill up
        try p.run()
        cancel?.onCancel { p.terminate() }
        let reader = out.fileHandleForReading
        var splitter = RecordSplitter(separator: separator)
        var stopped = false
        while true {
            let chunk = reader.availableData
            if chunk.isEmpty { break }
            // Check for cancellation per record: while the caller does heavy work on one record (scanning a
            // file), the rest of the output arrives as a single chunk
            let more = splitter.append(chunk) { cancel?.isCancelled != true && onRecord($0) }
            if !more || cancel?.isCancelled == true { stopped = true; break }
        }
        if !stopped, !splitter.remainder.isEmpty { _ = onRecord(splitter.remainder) }
        if stopped { p.terminate() }
        p.waitUntilExit()
        cancel?.onCancel(nil)
        if stopped || cancel?.isCancelled == true { return }
        guard p.terminationReason == .exit else { throw Failure(message: "signal \(p.terminationStatus)") }
        guard okStatuses.contains(p.terminationStatus) else {
            throw Failure(message: "exit \(p.terminationStatus)", status: p.terminationStatus)
        }
    }

    package static func isRepository(_ dir: URL) -> Bool {
        (try? run(["rev-parse", "--is-inside-work-tree"], in: dir))?.hasPrefix("true") == true
    }

    /// The absolute path of the `.git` directory (nil outside a work tree)
    package static func gitDirectory(_ dir: URL) -> String? {
        path(["rev-parse", "--absolute-git-dir"], in: dir)
    }

    /// The path git answers with, nil when it has none. Only the newline that ends git's answer is taken off:
    /// a folder's name can end with one of its own, and without it the path would lead elsewhere.
    static func path(_ args: [String], in dir: URL) -> String? {
        guard let answer = try? runData(args, in: dir) else { return nil }
        let path = String(decoding: answer.last == 0x0A ? answer.dropLast() : answer, as: UTF8.self)
        return path.isEmpty ? nil : path
    }

    package static func currentBranch(_ dir: URL) -> String? {
        // The short name is made from the full one: git's own puts `heads/` before it when a tag has the same name
        guard let s = try? run(["rev-parse", "--symbolic-full-name", "HEAD"], in: dir) else { return nil }
        let branch = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return branch.isEmpty ? nil : shortName(ofBranch: branch)
    }

    /// "main" for "refs/heads/main"; anything else ("HEAD", when no branch is checked out) as it is
    static func shortName(ofBranch ref: String) -> String {
        ref.hasPrefix("refs/heads/") ? String(ref.dropFirst("refs/heads/".count)) : ref
    }

    /// The commits of all branches in topological order
    package static func log(in dir: URL, limit: Int = 1000) throws -> [Commit] {
        // Every field ends with a NUL, and so does every commit (-z): the one character no field can hold.
        // A subject can hold any other, and one with the separator in it was missing from the list.
        let fields = ["%H", "%P", "%an", "%at", "%D", "%s"]
        // Keep the output independent of the user's settings: log.showSignature prints the verification result
        // before %H, i18n.logOutputEncoding converts the subject to another encoding, and log.decorate=full
        // writes the names in %D with `refs/heads/` before them
        let raw = try run(["log", "--no-show-signature", "--encoding=UTF-8", "--decorate=short", "--all", "--topo-order",
                           "-z", "-n", String(limit), "--format=" + fields.joined(separator: "%x00")], in: dir)
        let f = raw.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
        return stride(from: 0, to: f.count - (fields.count - 1), by: fields.count).map { i in
            Commit(
                hash: f[i],
                parents: f[i + 1].split(separator: " ").map(String.init),
                author: f[i + 2],
                date: Date(timeIntervalSince1970: TimeInterval(f[i + 3]) ?? 0),
                refs: f[i + 4].isEmpty ? [] : f[i + 4].components(separatedBy: ", "),
                subject: f[i + 5]
            )
        }
    }
}

/// A cancellation flag for work running on another thread. It can hold a handler that ends a subprocess.
package final class CancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var handler: (@Sendable () -> Void)?

    package init() {}

    package var isCancelled: Bool { lock.withLock { cancelled } }

    package func cancel() {
        let h: (@Sendable () -> Void)? = lock.withLock {
            cancelled = true
            defer { handler = nil }
            return handler
        }
        h?()
    }

    /// Sets what to call on cancellation (called at once when already cancelled). nil removes it.
    package func onCancel(_ h: (@Sendable () -> Void)?) {
        let runNow: Bool = lock.withLock {
            if cancelled { return h != nil }
            handler = h
            return false
        }
        if runNow { h?() }
    }
}
