import Foundation

package struct SearchOptions: Sendable, Equatable {
    package var caseSensitive = false
    package var wholeWord = false
    package var regex = false

    package init(caseSensitive: Bool = false, wholeWord: Bool = false, regex: Bool = false) {
        self.caseSensitive = caseSensitive
        self.wholeWord = wholeWord
        self.regex = regex
    }
}

package struct SearchHit: Identifiable, Sendable {
    package let id: Int
    /// One-based line
    package let line: Int
    /// UTF-16 offset of the first match within the line
    package let column: Int
    package let length: Int
    /// The line, trimmed for display
    package let preview: String
    /// The matches inside `preview`
    package let previewRanges: [NSRange]
}

package struct FileHits: Identifiable, Sendable {
    /// Path relative to the root
    package let path: String
    package let hits: [SearchHit]
    package var id: String { path }
}

/// Search across the files of a folder.
///
/// Every file is read and decoded exactly like the editor does (encoding detection, line ending normalization)
/// and matched with `NSRegularExpression`, so lines and columns always agree with what the editor shows. Line
/// numbers are never taken from git: it counts LF only, and its output depends on user settings.
/// The files come from `git ls-files` (which respects the ignore rules) or from a directory walk, and all of them
/// are searched, on all cores. There is no narrowing of candidates and no cache (measured: docs/measurements.md).
package enum ProjectSearch {
    package static let maxHits = 5000
    /// Larger files are not read (the same limit as the editor). How many were skipped is reported.
    package static let maxFileSize = DocumentFile.maxFileSize
    /// Files searched in one go. Results are merged, and the limit and cancellation are checked, between batches.
    private static let batchSize = 256
    /// Only files up to this size are searched concurrently; larger ones are searched one at a time. A file is
    /// held several times over while it is searched (bytes, text, UTF-16), so many large files at once took
    /// 1.4 GB (measured: docs/measurements.md).
    private static let concurrentSizeLimit = 1 << 20

    package struct Outcome: Sendable {
        package var results: [FileHits] = []
        /// There were more than `maxHits` matches
        package var truncated = false
        /// Files that were not searched because they are too large (binary files are not counted)
        package var skipped = 0

        package init() {}
    }

    package static func makeRegex(_ query: String, _ options: SearchOptions) -> NSRegularExpression? {
        var pattern = options.regex ? query : NSRegularExpression.escapedPattern(for: query)
        if options.wholeWord { pattern = "\\b(?:\(pattern))\\b" }
        return try? NSRegularExpression(pattern: pattern, options: options.caseSensitive ? [] : [.caseInsensitive])
    }

    package static func run(query: String, options: SearchOptions, root: URL, maxFileSize: Int = maxFileSize,
                            cancel: CancellationFlag? = nil) -> Outcome {
        var outcome = Outcome()
        guard !query.isEmpty, let regex = makeRegex(query, options) else { return outcome }
        // Files are opened relative to the root and no symbolic link is followed on the way (O_NOFOLLOW_ANY): a
        // tracked folder that was replaced by a link would lead out of the folder. Links above the root are
        // fine, which is why the path is not absolute.
        let rootDescriptor = open(root.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard rootDescriptor >= 0 else { return outcome }
        defer { close(rootDescriptor) }
        var count = 0
        var batch: [String] = []

        /// Searches the collected files on all cores, then adds their hits in the order the files were listed
        /// (so the result does not depend on which file finished first). False once the hit limit is reached
        /// or the search is cancelled.
        func flush() -> Bool {
            let paths = batch
            batch.removeAll(keepingCapacity: true)
            var scans = [FileScan](repeating: FileScan(), count: paths.count)
            scans.withUnsafeMutableBufferPointer { buffer in
                guard let base = buffer.baseAddress else { return }
                let slots = Slots(base: base)
                DispatchQueue.concurrentPerform(iterations: paths.count) { i in
                    if cancel?.isCancelled == true { return }
                    slots.base[i] = scan(paths[i], in: rootDescriptor, regex: regex, byLine: options.regex,
                                         maxFileSize: maxFileSize, deferAbove: concurrentSizeLimit)
                }
            }
            for (path, concurrent) in zip(paths, scans) {
                var scan = concurrent
                if scan.deferred {
                    // A large file: searched here, one at a time
                    if cancel?.isCancelled == true { return false }
                    scan = Self.scan(path, in: rootDescriptor, regex: regex, byLine: options.regex,
                                     maxFileSize: maxFileSize, deferAbove: nil)
                }
                if scan.skipped { outcome.skipped += 1 }
                if scan.lines.isEmpty { continue }
                let lines = scan.lines.prefix(maxHits - count)
                if !lines.isEmpty {
                    let first = count
                    outcome.results.append(FileHits(path: path, hits: lines.enumerated().map { offset, line in
                        SearchHit(id: first + offset, line: line.number, column: line.match.first.location,
                                  length: line.match.first.length, preview: line.match.preview, previewRanges: line.match.ranges)
                    }))
                    count += lines.count
                }
                if lines.count < scan.lines.count {
                    outcome.truncated = true
                    return false
                }
            }
            return cancel?.isCancelled != true
        }

        /// Collects one file and searches once a batch is full
        func add(_ path: String) -> Bool {
            batch.append(path)
            return batch.count < batchSize || flush()
        }

        do {
            try FileIndex.gitFiles(root: root, cancel: cancel) { add($0) }
        } catch {
            // Not a repository, or no git: drop what was found so far and walk the folder
            outcome = Outcome()
            count = 0
            batch = []
            FileIndex.walk(root: root, cancel: cancel) { add($0) }
        }
        if !outcome.truncated { _ = flush() }
        if cancel?.isCancelled == true { return Outcome() }
        // The order of the listing varies (untracked files, walk order): show the files in path order
        outcome.results.sort { $0.path < $1.path }
        return outcome
    }

    /// The result slots of one batch. Each concurrent iteration writes only its own element.
    private struct Slots: @unchecked Sendable {
        let base: UnsafeMutablePointer<FileScan>
    }

    /// What one file contributed
    private struct FileScan {
        var lines: [(number: Int, match: LineMatch)] = []
        /// Not searched because it is too large
        var skipped = false
        /// Not searched yet: larger than `deferAbove`, to be searched outside the concurrent pass
        var deferred = false
    }

    /// Searches one file. Collects at most one line more than the hit limit: enough to know it was exceeded.
    /// Touches no shared state, so files can be searched concurrently.
    private static func scan(_ path: String, in root: Int32, regex: NSRegularExpression, byLine: Bool,
                             maxFileSize: Int, deferAbove: Int?) -> FileScan {
        // The pool releases the bridged strings of this file before the next one is read
        autoreleasepool { scanContents(path, in: root, regex: regex, byLine: byLine, maxFileSize: maxFileSize, deferAbove: deferAbove) }
    }

    private static func scanContents(_ path: String, in root: Int32, regex: NSRegularExpression, byLine: Bool,
                                     maxFileSize: Int, deferAbove: Int?) -> FileScan {
        var scan = FileScan()
        guard let text = readText(path, in: root, maxFileSize: maxFileSize, deferAbove: deferAbove, scan: &scan)
        else { return scan }
        /// Matches one line and records it. False once enough lines were collected.
        func add(_ number: Int, _ line: String) -> Bool {
            guard let match = lineMatch(regex, line) else { return true }
            scan.lines.append((number, match))
            return scan.lines.count <= maxHits
        }
        if byLine {
            // A regular expression: ^ and $ apply per line, so split first
            for (i, line) in text.components(separatedBy: "\n").enumerated() where !add(i + 1, line) { break }
        } else {
            // A literal cannot match across lines: find the next match in the whole text and cut out its line.
            // Most lines do not match, so this is much faster than cutting out every line.
            let ns = text as NSString
            let length = ns.length
            var lineStart = 0, lineNumber = 1
            while lineStart < length,
                  let match = regex.firstMatch(in: text, range: NSRange(location: lineStart, length: length - lineStart)) {
                let at = match.range.location
                // lineStart is always the start of a line. Advance over the line breaks before the match.
                let breaks = lineBreaks(in: ns, from: lineStart, to: at)
                lineNumber += breaks.count
                let start = breaks.lastEnd ?? lineStart
                let next = ns.range(of: "\n", options: .literal, range: NSRange(location: at, length: length - at))
                let end = next.location == NSNotFound ? length : next.location
                if !add(lineNumber, ns.substring(with: NSRange(location: start, length: end - start))) { break }
                lineStart = end + 1
                lineNumber += 1
            }
        }
        return scan
    }

    /// Reads a file as the editor would and returns its text with LF line endings. nil for anything that is not
    /// searched: a link, a non-regular file, a binary file, a file that is too large (`scan.skipped`), or one
    /// larger than `deferAbove` (`scan.deferred`: nothing was read).
    private static func readText(_ path: String, in root: Int32, maxFileSize: Int, deferAbove: Int?,
                                 scan: inout FileScan) -> String? {
        // O_NONBLOCK: do not hang if the path turned into a FIFO
        let fd = openat(root, path, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG else { return nil }
        // Decide "binary" on the head alone, with the editor's rule and no other (UTF-16 with a BOM is text)
        guard let head = read(fd, upTo: TextEncoding.binaryCheckLength, into: Data()) else { return nil }
        if TextEncoding.isBinary(head: head) { return nil }
        if st.st_size > maxFileSize {
            scan.skipped = true
            return nil
        }
        if let deferAbove, st.st_size > deferAbove {
            scan.deferred = true
            return nil
        }
        // Read normally, not mapped: a mapped file crashes the scan when another process truncates it.
        // A file that grew past the limit while being read is given up here.
        guard let data = read(fd, upTo: maxFileSize + 1, into: head) else { return nil }
        if data.count > maxFileSize {
            scan.skipped = true
            return nil
        }
        guard case .text(let decoded, _) = TextEncoding.detect(data) else { return nil }
        return LineEnding.normalize(decoded)
    }

    /// Appends to `data` until it holds `limit` bytes or the file ends. nil on a read error.
    private static func read(_ fd: Int32, upTo limit: Int, into data: Data) -> Data? {
        var data = data
        var st = stat()
        // Room for the whole file plus one byte (to see the end) in one go; grown if the file grew
        var capacity = min(limit, fstat(fd, &st) == 0 ? Int(st.st_size) + 1 : 1 << 16)
        while data.count < limit {
            let filled = data.count
            if capacity <= filled { capacity = min(limit, filled + (1 << 16)) }
            data.count = capacity
            let n = data.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress! + filled, capacity - filled) }
            let code = errno
            data.count = filled + max(n, 0)
            if n < 0, code != EINTR { return nil }
            if n == 0 { break }
        }
        return data
    }

    /// The number of LF in `[from, to)` and the offset right after the last one
    private static func lineBreaks(in s: NSString, from: Int, to: Int) -> (count: Int, lastEnd: Int?) {
        var count = 0
        var lastEnd: Int?
        let chunk = 16_384
        var buffer = [unichar](repeating: 0, count: chunk)
        var position = from
        while position < to {
            let n = min(chunk, to - position)
            buffer.withUnsafeMutableBufferPointer { buf in
                s.getCharacters(buf.baseAddress!, range: NSRange(location: position, length: n))
                for k in 0..<n where buf[k] == 10 {
                    count += 1
                    lastEnd = position + k + 1
                }
            }
            position += n
        }
        return (count, lastEnd)
    }

    /// The part of a line shown as its preview: leading whitespace is dropped, and a first match far to the
    /// right is brought into view. At most 240 UTF-16 units.
    private static func previewBounds(_ line: NSString, first: NSRange) -> (start: Int, end: Int) {
        var start = 0
        while start < line.length, [32, 9].contains(line.character(at: start)) { start += 1 }
        if first.location - start > 40 { start = first.location - 30 }
        return (start, min(line.length, start + 240))
    }

    package struct LineMatch {
        /// The first match in the line (where to jump). May lie outside the preview.
        package let first: NSRange
        package let preview: String
        /// The parts of `preview` to highlight
        package let ranges: [NSRange]
    }

    /// The first match of a line with its preview, or nil when the line does not match.
    /// The highlights are the real matches of the whole line, clipped to the preview. Matching the preview on
    /// its own would highlight something else when a match extends past it.
    package static func lineMatch(_ regex: NSRegularExpression, _ line: String) -> LineMatch? {
        let ns = line as NSString
        var first: NSRange?
        var start = 0, end = 0
        var ranges: [NSRange] = []
        // One pass over the matches, stopped once they start past the preview
        regex.enumerateMatches(in: line, range: NSRange(location: 0, length: ns.length)) { match, _, stop in
            guard let range = match?.range else { return }
            if first == nil {
                first = range
                (start, end) = previewBounds(ns, first: range)
            } else if range.location >= end {
                stop.pointee = true
                return
            }
            let low = max(range.location, start), high = min(NSMaxRange(range), end)
            if high > low { ranges.append(NSRange(location: low, length: high - low)) }
        }
        guard let first else { return nil }
        guard end > start else { return LineMatch(first: first, preview: "", ranges: []) }
        // An ellipsis when the preview starts in the middle of the text
        let prefix = start > 0 && ![32, 9].contains(ns.character(at: start - 1)) ? "…" : ""
        let shift = prefix.utf16.count - start
        return LineMatch(first: first, preview: prefix + ns.substring(with: NSRange(location: start, length: end - start)),
                         ranges: ranges.map { NSRange(location: $0.location + shift, length: $0.length) })
    }
}
