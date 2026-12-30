import Foundation

/// The files of a folder as paths relative to it, for Quick Open and for the project search.
package enum FileIndex {
    /// Folders the directory walk does not enter (outside a git repository there is no ignore file to follow)
    package static let skippedDirectories: Set<String> = [
        ".git", "node_modules", ".build", ".swiftpm", "DerivedData", "dist", "build", "target",
        ".venv", "venv", "__pycache__", "Pods", ".next", ".cache", ".idea",
    ]
    package static let limit = 200_000

    /// The list for Quick Open. `truncated` says that there were more files than the limit, so some are missing.
    package struct Listing: Sendable, Equatable {
        package var files: [String]
        package var truncated: Bool

        package init(files: [String] = [], truncated: Bool = false) {
            self.files = files
            self.truncated = truncated
        }

        /// Whether both hold the same paths, compared as UTF-8 bytes. `==` ignores Unicode normalization, but the
        /// matcher works on UTF-16 units, so a rename to another normalization form does change the results.
        package func isIdentical(to other: Listing?) -> Bool {
            guard let other, truncated == other.truncated, files.count == other.files.count else { return false }
            return zip(files, other.files).allSatisfy(Self.sameBytes)
        }

        /// Compares contiguous storage in one go (byte by byte took 34 ms for 200,000 paths)
        private static func sameBytes(_ a: String, _ b: String) -> Bool {
            guard a.utf8.count == b.utf8.count else { return false }
            let fast: Bool?? = a.utf8.withContiguousStorageIfAvailable { x in
                b.utf8.withContiguousStorageIfAvailable { y in
                    x.count == 0 || memcmp(x.baseAddress, y.baseAddress, x.count) == 0
                }
            }
            if let fast, let fast { return fast }
            return a.utf8.elementsEqual(b.utf8)
        }
    }

    /// Builds the list for Quick Open: `git ls-files` in a repository (which respects the ignore rules), a
    /// directory walk elsewhere. Stops at `limit` files and says so in `truncated`, never silently.
    /// In a repository the tracked files come first and the untracked ones fill what is left of the limit.
    package static func build(root: URL, limit: Int = FileIndex.limit) -> Listing {
        var files: [String] = []
        // Read one more than the limit to tell "exactly the limit" from "more"; then stop git or the walk
        let collect: (String) -> Bool = { files.append($0); return files.count <= limit }
        do {
            try gitFiles(root: root, collect)
        } catch {
            files = []
            walk(root: root, collect)
        }
        let truncated = files.count > limit
        if truncated { files.removeLast(files.count - limit) }
        return Listing(files: files.sorted(), truncated: truncated)
    }

    /// Hands over the files git knows: the tracked ones in path order, then the untracked ones that are not
    /// ignored. No limit; stops when `body` returns false. Throws outside a repository or without git.
    ///
    /// Tracked and untracked files are listed separately: one `ls-files -co` prints the untracked ones first, and
    /// they alone used to fill the limit. Listing the untracked files walks the whole work tree and takes nearly
    /// all of the time, so it is skipped once the caller has had enough.
    package static func gitFiles(root: URL, cancel: CancellationFlag? = nil, _ body: (String) -> Bool) throws {
        var wantsMore = true
        try listFiles(["-c"], root: root, cancel: cancel) {
            wantsMore = body($0)
            return wantsMore
        }
        guard wantsMore, cancel?.isCancelled != true else { return }
        // Entries of the index never show up in `-o`, so the two runs do not overlap
        try listFiles(["-o", "--exclude-standard"], root: root, cancel: cancel, body)
    }

    /// The paths of one `git ls-files`. A path repeated in a row is handed over once (a file in a merge conflict
    /// is listed once per stage).
    private static func listFiles(_ selection: [String], root: URL, cancel: CancellationFlag?,
                                  _ body: (String) -> Bool) throws {
        var previous: Data?
        try GitClient.stream(["ls-files"] + selection + ["-z"], in: root, separator: 0, cancel: cancel) { record in
            if record.isEmpty || record == previous { return true }
            previous = record
            return body(String(decoding: record, as: UTF8.self))
        }
    }

    /// Walks the folder and hands over the relative path of every file. No limit; stops when `body` returns false.
    ///
    /// Uses fts(3) rather than `FileManager`'s enumerator, which creates a URL per entry.
    package static func walk(root: URL, cancel: CancellationFlag? = nil, _ body: (String) -> Bool) {
        // The real path: the relative paths are cut from it, and fts does not enter a root that is a link
        let root = FilePath.canonical(root).path
        let prefix = root.utf8.count + (root.hasSuffix("/") ? 0 : 1)
        guard let rootPath = strdup(root) else { return }
        defer { free(rootPath) }
        var arguments: [UnsafeMutablePointer<CChar>?] = [rootPath, nil]
        // FTS_PHYSICAL: links are reported as links and never followed. FTS_NOCHDIR: the working directory
        // belongs to the whole process.
        guard let stream = fts_open(&arguments, FTS_PHYSICAL | FTS_NOCHDIR, nil) else { return }
        defer { fts_close(stream) }
        while let entry = fts_read(stream) {
            if cancel?.isCancelled == true { break }
            let info = Int32(entry.pointee.fts_info)
            if info == FTS_D {
                guard entry.pointee.fts_level > 0 else { continue }
                let path = String(cString: entry.pointee.fts_path)
                let name = (path as NSString).lastPathComponent
                // Dependency and build folders, and packages (an .app, an .xcodeproj), are not entered. Asking
                // whether a folder is a package costs 60 µs, so only names with an extension are asked about.
                if skippedDirectories.contains(name) || (name.dropFirst().contains(".") && isPackage(path)) {
                    fts_set(stream, entry, FTS_SKIP)
                }
                continue
            }
            // Regular files and links (a link is listed as itself, like git does)
            guard info == FTS_F || info == FTS_SL || info == FTS_SLNONE else { continue }
            let relative = String(cString: entry.pointee.fts_path + prefix)
            if relative == ".DS_Store" || relative.hasSuffix("/.DS_Store") { continue }
            if !body(relative) { break }
        }
    }

    private static func isPackage(_ path: String) -> Bool {
        (try? URL(fileURLWithPath: path, isDirectory: true).resourceValues(forKeys: [.isPackageKey]).isPackage) ?? false
    }
}
