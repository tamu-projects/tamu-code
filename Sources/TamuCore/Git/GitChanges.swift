import Foundation

/// A file that differs: in the work tree from the last commit, or in a commit from its first parent.
/// A rename is listed as a deleted file and an added one.
package struct ChangedFile: Sendable, Hashable {
    package enum Status: Sendable {
        case modified, added, deleted, untracked, conflicted

        /// What stands for it at the end of a file's row
        package var letter: String {
            switch self {
            case .modified: "M"
            case .added: "A"
            case .deleted: "D"
            case .untracked: "U"
            case .conflicted: "!"
            }
        }

        /// Of the changes in a folder the one that says most is shown on it
        fileprivate var rank: Int {
            switch self {
            case .conflicted: 2
            case .modified, .deleted: 1
            case .added, .untracked: 0
            }
        }
    }

    /// Relative to the top folder of the repository, which need not be the folder that is open
    package let path: String
    package let status: Status
    /// `path` is the name as git has it. Otherwise it is only for showing: what is not UTF-8 in the name was replaced, and
    /// another file can be called that.
    package let isExact: Bool

    package init(path: String, status: Status, isExact: Bool = true) {
        self.path = path
        self.status = status
        self.isExact = isExact
    }

    fileprivate init(name: Data, status: Status) {
        let path = String(decoding: name, as: UTF8.self)
        self.init(path: path, status: status, isExact: path.utf8.elementsEqual(name))
    }

    package var name: String { path.split(separator: "/").last.map(String.init) ?? path }
    /// The folder the file is in, relative to the top of the repository; empty at the top
    package var folder: String {
        path.lastIndex(of: "/").map { String(path[..<$0]) } ?? ""
    }

    /// What the file tree says about the changes: the status of each file and of every folder it is in below the
    /// top of the repository, by absolute path. A deleted file is not in the tree; to its folder that is a change
    /// like any other.
    package static func marks(of files: [ChangedFile], top: URL) -> [String: Status] {
        let slash = UInt8(ascii: "/")
        let top = top.path == "/" ? "/" : top.path + "/"
        var marks: [String: Status] = [:]
        // The slashes are found by their bytes: with some letters before or after it a slash is not a character
        for file in files {
            var path = file.path[...]
            let status = file.status == .deleted ? .modified : file.status
            while let end = path.utf8.lastIndex(of: slash) {
                path = path[..<end]
                let folder = top + path
                // The folders above it say as much already
                if let mark = marks[folder], mark.rank >= status.rank { break }
                marks[folder] = status
            }
        }
        // After the folders: a file can be in the place of one, whose files are gone. (A repository inside this one is
        // named like a folder, with a slash at its end, and was marked as one.)
        for file in files where file.status != .deleted && file.path.utf8.last != slash {
            marks[top + file.path] = file.status
        }
        return marks
    }
}

/// What differs, and how. Everything here runs git and blocks: call it off the main thread.
///
/// Every call is made in the top folder of the repository, so that the paths git prints and the paths handed
/// back to it mean the same files, and with `--literal-pathspecs`, so that a name like `f[1].txt` is that file
/// and not a pattern. git must not rewrite the index while it only reads: the app watches the git directory,
/// and a read that wrote there would trigger itself. `--no-optional-locks` stops `status` from doing that;
/// `diff` does it all the same (git 2.54) unless `diff.autoRefreshIndex` is off.
package enum GitChanges {
    /// Where a file's diff comes from
    package enum Source: Sendable, Hashable {
        /// The work tree against the last commit
        case workTree
        /// A commit against its first parent; `parent` is nil for a commit that has none
        case commit(hash: String, parent: String?)
    }

    package struct Diff: Sendable, Equatable {
        package var lines: [DiffLine] = []
        /// Something was left out: the diff was longer than the limit and `lines` holds its beginning, or
        /// a line was longer than `lineByteLimit` and was cut
        package var truncated = false

        package init(lines: [DiffLine] = [], truncated: Bool = false) {
            self.lines = lines
            self.truncated = truncated
        }

        /// Where the first change is in the new version of the file (one-based): after the last line that is the same.
        /// For lines that are only gone it is what came after them, which can be past the end. nil when no line changed (a
        /// binary file).
        package var firstChangedLine: Int? {
            guard let index = lines.firstIndex(where: { $0.kind == .added || $0.kind == .removed }) else { return nil }
            return (lines[..<index].last?.newNumber ?? 0) + 1
        }
    }

    package static let lineLimit = 20_000
    /// A longer line (a minified file) is cut for display, at this many bytes
    package static let lineByteLimit = 8_000

    private static let base = ["--no-optional-locks", "-c", "diff.autoRefreshIndex=false", "--literal-pathspecs"]
    /// The output is parsed, so its form must not follow the user's settings: no colors, no external diff
    /// tool, no text conversion, a fixed context and fixed prefixes. Renames are not detected.
    /// For a submodule it is asked which commit it is at, and nothing else: to look for changes in it git would run
    /// in there, with the settings of that repository (`GitPermissions` has looked at this one only).
    private static let form = ["--no-color", "--no-ext-diff", "--no-textconv", "--no-renames", "-U3",
                               "--ignore-submodules=dirty", "--submodule=short",
                               "--inter-hunk-context=0", "--src-prefix=a/", "--dst-prefix=b/"]

    /// The top folder of the repository the folder is in (nil outside a work tree)
    package static func topLevel(of dir: URL) -> URL? {
        GitClient.path(["rev-parse", "--show-toplevel"], in: dir).map { URL(fileURLWithPath: $0) }
    }

    /// The files of the work tree that differ from the last commit, untracked files included
    package static func workTree(top: URL, environment: [String: String] = [:]) throws -> [ChangedFile] {
        let out = try GitClient.runData(base + ["status", "--porcelain=v1", "-z", "--untracked-files=all", "--no-renames",
                                                "--ignore-submodules=dirty"],
                                        in: top, environment: environment)
        return parseStatus(out)
    }

    /// What git ignores below a folder, as absolute paths made from the folder's own path: the files, and for
    /// a folder that is ignored as a whole the folder alone, not what is in it (so a `node_modules` is one
    /// entry, and is not walked). Empty outside a repository.
    ///
    /// Unlike the other calls this one runs in the folder itself, not at the top of the repository: the paths
    /// are not handed back to git, they are compared with the paths of the file tree, which start at the folder.
    package static func ignored(below folder: URL, environment: [String: String] = [:]) -> Set<String> {
        let options = ["ls-files", "--others", "--ignored", "--exclude-standard", "--directory", "-z"]
        guard let out = try? GitClient.runData(base + options, in: folder, environment: environment) else { return [] }
        let root = folder.path
        return Set(out.split(separator: 0).map { record in
            // A folder is printed with a slash at its end
            let path = String(decoding: record.last == 0x2F ? record.dropLast() : record, as: UTF8.self)
            return root + "/" + path
        })
    }

    /// The files a commit changed
    package static func files(of source: Source, top: URL, environment: [String: String] = [:]) throws -> [ChangedFile] {
        guard case .commit(let hash, let parent) = source else { return try workTree(top: top, environment: environment) }
        guard isHash(hash), parent.map(isHash) ?? true else { throw GitClient.Failure(message: "not a commit") }
        let options = ["-r", "--no-commit-id", "--name-status", "-z", "--no-renames"]
        let range = parent.map { [$0, hash] } ?? ["--root", hash]
        let out = try GitClient.runData(base + ["diff-tree"] + options + range, in: top, environment: environment)
        return parseNameStatus(out)
    }

    /// The diff of one file, cut at `limit` lines
    package static func diff(of file: ChangedFile, from source: Source, top: URL, limit: Int = lineLimit,
                             environment: [String: String] = [:]) throws -> Diff {
        guard file.isExact else { throw GitClient.Failure(message: "not a name git knows") }
        switch source {
        case .commit(let hash, let parent):
            guard isHash(hash), parent.map(isHash) ?? true else { throw GitClient.Failure(message: "not a commit") }
            let command = parent.map { ["diff"] + form + [$0, hash] } ?? ["diff-tree", "-p", "--root", "--no-commit-id"] + form + [hash]
            return try read(base + command + ["--", file.path], top: top, limit: limit, environment: environment)
        case .workTree:
            if file.status != .untracked {
                do {
                    return try read(base + ["diff"] + form + ["HEAD", "--", file.path], top: top, limit: limit,
                                    environment: environment)
                } catch {
                    // Without a commit yet there is no HEAD to compare with: an added file is shown whole
                    guard file.status == .added else { throw error }
                }
            }
            // An untracked file is compared with nothing. git reports "they differ" as status 1. The path
            // starts at the folder: a file named `-` would be read as the standard input.
            return try read(["diff", "--no-index"] + form + ["--", "/dev/null", "./" + file.path], top: top, limit: limit,
                            okStatuses: [0, 1], environment: environment)
        }
    }

    private static func read(_ arguments: [String], top: URL, limit: Int, okStatuses: Set<Int32> = [0],
                             environment: [String: String]) throws -> Diff {
        var parser = UnifiedDiff()
        var truncated = false
        try GitClient.stream(arguments, in: top, separator: 0x0A, okStatuses: okStatuses, environment: environment) { record in
            if parser.lines.count >= limit {
                truncated = true
                return false
            }
            // A line that is cut is said to be cut, like the diff as a whole
            if record.count > lineByteLimit { truncated = true }
            parser.append(String(decoding: record.prefix(lineByteLimit), as: UTF8.self))
            return true
        }
        return Diff(lines: parser.lines, truncated: truncated)
    }

    /// Hashes come from git's own output; this only keeps anything else from being read as an option
    private static func isHash(_ text: String) -> Bool {
        !text.isEmpty && text.utf8.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }
    }

    /// `status --porcelain=v1 -z`: records of two status letters, a space and the path, each ended by NUL
    package static func parseStatus(_ output: Data) -> [ChangedFile] {
        output.split(separator: 0).compactMap { record in
            guard record.count > 3 else { return nil }
            let bytes = Array(record.prefix(2))
            let index = Character(UnicodeScalar(bytes[0])), tree = Character(UnicodeScalar(bytes[1]))
            let status: ChangedFile.Status
            if index == "?" {
                status = .untracked
            } else if index == "!" {
                return nil
            } else if index == "U" || tree == "U" || (index == "A" && tree == "A") || (index == "D" && tree == "D") {
                status = .conflicted
            } else if index == "D" || tree == "D" {
                status = .deleted
            } else if index == "A" {
                status = .added
            } else {
                status = .modified
            }
            return ChangedFile(name: record.dropFirst(3), status: status)
        }
    }

    /// `--name-status -z`: a status letter and a path, each ended by NUL
    package static func parseNameStatus(_ output: Data) -> [ChangedFile] {
        let fields = output.split(separator: 0)
        return stride(from: 0, to: fields.count - 1, by: 2).map { index in
            let status: ChangedFile.Status = switch fields[index].first.map({ Character(UnicodeScalar($0)) }) {
            case "A": .added
            case "D": .deleted
            case "U": .conflicted
            default: .modified
            }
            return ChangedFile(name: fields[index + 1], status: status)
        }
    }
}

/// One line of a diff as it is shown
package struct DiffLine: Sendable, Equatable {
    package enum Kind: Sendable {
        /// The `@@` line that starts a block of changes
        case hunk
        case context, added, removed
        /// Something git says about the file ("Binary files differ", "No newline at end of file")
        case note
    }

    package let kind: Kind
    /// The text without the marker in the first column
    package let text: String
    /// The line's number in the old and in the new version of the file
    package let oldNumber: Int?
    package let newNumber: Int?

    package init(kind: Kind, text: String, oldNumber: Int? = nil, newNumber: Int? = nil) {
        self.kind = kind
        self.text = text
        self.oldNumber = oldNumber
        self.newNumber = newNumber
    }
}

/// Reads a unified diff of one file line by line. The header (file names, modes) is left out.
package struct UnifiedDiff {
    package private(set) var lines: [DiffLine] = []
    /// The lines the current hunk still has on each side. A line counts as a change only while these say so:
    /// a removed line whose text starts with "-- " looks like the header of a file.
    private var oldLeft = 0, newLeft = 0
    private var oldNumber = 0, newNumber = 0

    package init() {}

    package mutating func append(_ raw: String) {
        // A file with CRLF line endings: the CR is not shown
        let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
        if line.hasPrefix("\\") {
            lines.append(DiffLine(kind: .note, text: String(line.dropFirst(2))))
            return
        }
        if oldLeft > 0 || newLeft > 0 {
            let text = String(line.dropFirst())
            switch line.first {
            case "+":
                lines.append(DiffLine(kind: .added, text: text, newNumber: newNumber))
                newNumber += 1
                newLeft -= 1
            case "-":
                lines.append(DiffLine(kind: .removed, text: text, oldNumber: oldNumber))
                oldNumber += 1
                oldLeft -= 1
            default:
                // A context line; an empty one may arrive without its leading space
                lines.append(DiffLine(kind: .context, text: text, oldNumber: oldNumber, newNumber: newNumber))
                oldNumber += 1
                newNumber += 1
                oldLeft -= 1
                newLeft -= 1
            }
            return
        }
        if line.hasPrefix("@@"), let hunk = Self.hunk(line) {
            (oldNumber, oldLeft, newNumber, newLeft) = hunk
            lines.append(DiffLine(kind: .hunk, text: line))
        } else if line.hasPrefix("Binary files ") {
            lines.append(DiffLine(kind: .note, text: line))
        }
    }

    /// `@@ -12,5 +14,6 @@`: where the hunk starts and how many lines it has on each side (1 when left out)
    private static func hunk(_ line: String) -> (Int, Int, Int, Int)? {
        let parts = line.split(separator: " ")
        guard parts.count >= 3, parts[1].hasPrefix("-"), parts[2].hasPrefix("+") else { return nil }
        func range(_ part: Substring) -> (Int, Int)? {
            let numbers = part.dropFirst().split(separator: ",")
            guard let start = numbers.first.flatMap({ Int($0) }) else { return nil }
            return (start, numbers.count > 1 ? Int(numbers[1]) ?? 1 : 1)
        }
        guard let old = range(parts[1]), let new = range(parts[2]) else { return nil }
        return (old.0, old.1, new.0, new.1)
    }
}
