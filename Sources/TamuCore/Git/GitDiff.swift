import Foundation

/// A change marker shown in the gutter next to the line numbers.
package struct DiffMarker: Sendable, Equatable {
    package enum Kind: Sendable { case added, modified, deleted }
    package let kind: Kind
    /// Zero-based line. A deleted marker is drawn at the top edge of this line.
    package let line: Int
    package let count: Int

    package init(kind: Kind, line: Int, count: Int) {
        self.kind = kind
        self.line = line
        self.count = count
    }
}

/// The difference between the text being edited and the version in the git index.
package enum GitDiff {
    package enum IndexLookup: Sendable, Equatable {
        case content(String)
        /// Not in the index (untracked, or outside a repository). The answer stays until the git directory changes.
        case absent
        /// The content could not be fetched (git not found or ended by a signal, or the file is tracked but its
        /// object is unreadable). Not remembered: ask again next time.
        case failed
    }

    /// The staged version of a file
    package static func indexContent(of file: URL, encoding: TextEncoding) -> IndexLookup {
        // Ask with the real path. For a symbolic link the index holds the link itself (its content is the target
        // path), which would be compared with the text.
        let file = FilePath.canonical(file)
        let dir = file.deletingLastPathComponent()
        let name = file.lastPathComponent
        do {
            // The trailing `--` makes git read the argument as an object name only. Without it, a name that is
            // not in the index is retried as a pathspec: `f[1].txt` matched the tracked `f1.txt`, and `show`
            // printed the last commit instead of failing.
            let data = try GitClient.runData(["show", ":./\(name)", "--"], in: dir)
            let text = encoding.decode(data) ?? String(decoding: data, as: UTF8.self)
            return .content(LineEnding.normalize(text))
        } catch {
            return lookup(afterShowFailure: error, tracked: {
                // The pathspec must not be read as a glob (`f[1].txt` would match `f1.txt`). Each entry is
                // "mode hash stage TAB path". During a merge conflict there are only stages 1 to 3: no base (stage 0).
                let out = try GitClient.runData(["--literal-pathspecs", "ls-files", "--stage", "-z", "--", name], in: dir)
                return out.split(separator: 0).contains { entry in
                    entry.prefix { $0 != 9 }.split(separator: 32).last.map { Array($0) == [48] } ?? false
                }
            }, inWorkTree: {
                // A question that does not read the index
                try GitClient.run(["rev-parse", "--is-inside-work-tree"], in: dir).hasPrefix("true")
            })
        }
    }

    /// Decides after `git show` failed. The exit status alone does not tell untracked from broken (both are 128,
    /// and the message depends on the locale), so `tracked` asks whether the index lists a base for the file.
    /// When that fails too, `inWorkTree` tells "outside a repository" (absent) from "the index is unreadable"
    /// (failed). Each is asked only after the one before failed, so a normal file costs one git run.
    package static func lookup(afterShowFailure error: Error, tracked: () throws -> Bool,
                               inWorkTree: () throws -> Bool) -> IndexLookup {
        /// Whether git returned an exit status (it answered)
        func answered(_ error: Error) -> Bool { (error as? GitClient.Failure)?.status != nil }
        guard answered(error) else { return .failed }
        do {
            return try tracked() ? .failed : .absent
        } catch {
            guard answered(error) else { return .failed }
            do {
                return try inWorkTree() ? .failed : .absent
            } catch {
                // Failing with an exit status here as well means "not a repository"
                return answered(error) ? .absent : .failed
            }
        }
    }

    /// Environment that keeps git from reading the user's and the system's settings. The two sides of the diff are
    /// temporary files written by the app, so no setting is wanted. Cancelling settings one option at a time
    /// missed a setting three times (diff.interHunkContext, textconv, core.bigFileThreshold).
    package static let isolation = ["GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_SYSTEM": "/dev/null",
                                    "GIT_CONFIG_NOSYSTEM": "1", "GIT_ATTR_NOSYSTEM": "1"]

    /// `environment` is added to git's environment; nil means `isolation` (tests replace it to bring a user's
    /// settings back in).
    package static func markers(base: String, current: String, environment: [String: String]? = nil) -> [DiffMarker] {
        // Compare by code units: `==` on String is canonical equivalence
        if base.utf16.elementsEqual(current.utf16) { return [] }
        var base = base, current = current
        // A last line without a newline turns an addition or a deletion after it into a "modified" hunk, so end
        // both sides with a newline. Not when only one side ends with one: that difference is a real change.
        if !base.hasSuffix("\n") && !current.hasSuffix("\n") && !base.isEmpty && !current.isEmpty {
            base += "\n"
            current += "\n"
        }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("tamucode-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let a = tmp.appendingPathComponent("a"), b = tmp.appendingPathComponent("b")
        // The default attributes file (~/.config/git/attributes) is not a setting: point its location at the
        // temporary folder as well
        let environment = environment ?? isolation.merging(["XDG_CONFIG_HOME": tmp.path]) { _, new in new }
        // The options fix the hunk shape even when the settings are read: --text (a file above
        // core.bigFileThreshold or marked binary gives no diff), diff.interHunkContext (joins hunks), textconv,
        // external diff tools, color. Runs inside the temporary folder: with the app's working directory inside
        // a repository, that repository's settings would apply.
        guard (try? Data(base.utf8).write(to: a)) != nil, (try? Data(current.utf8).write(to: b)) != nil,
              let out = try? GitClient.run(["diff", "--no-index", "--no-color", "--no-ext-diff", "--no-textconv", "--text",
                                            "--inter-hunk-context=0", "-U0", "a", "b"],
                                           in: tmp, okStatuses: [0, 1], environment: environment)
        else { return [] }
        return parseHunks(out)
    }

    /// Turns `@@ -a,b +c,d @@` lines into markers
    package static func parseHunks(_ diff: String) -> [DiffMarker] {
        var result: [DiffMarker] = []
        for line in diff.split(separator: "\n") where line.hasPrefix("@@") {
            let parts = line.split(separator: " ")
            guard parts.count >= 3 else { continue }
            func range(_ s: Substring) -> (Int, Int) {
                let numbers = s.dropFirst().split(separator: ",").map { Int($0) ?? 0 }
                return (numbers.first ?? 0, numbers.count > 1 ? numbers[1] : 1)
            }
            let (_, oldCount) = range(parts[1])
            let (newStart, newCount) = range(parts[2])
            if newCount == 0 {
                result.append(DiffMarker(kind: .deleted, line: newStart, count: 0))
            } else {
                result.append(DiffMarker(kind: oldCount == 0 ? .added : .modified, line: newStart - 1, count: newCount))
            }
        }
        return result
    }
}
