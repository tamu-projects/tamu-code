import Foundation
import Testing
import TamuCore

@Suite struct ProjectSearchTests {
    private func search(_ query: String, in dir: TempDir, _ options: SearchOptions = SearchOptions(),
                        maxFileSize: Int = ProjectSearch.maxFileSize) -> ProjectSearch.Outcome {
        ProjectSearch.run(query: query, options: options, root: dir.url, maxFileSize: maxFileSize)
    }

    /// "path:line:column" of every hit
    private func places(_ outcome: ProjectSearch.Outcome) -> [String] {
        outcome.results.flatMap { file in file.hits.map { "\(file.path):\($0.line):\($0.column)" } }
    }

    // MARK: - The same lines and columns as the editor

    @Test(arguments: ["\n", "\r\n", "\r"]) func lineNumbersFollowTheEditorForEveryLineEnding(ending: String) throws {
        let dir = try TempDir()
        try dir.file("a.txt", ["first", "  needle here", "third needle"].joined(separator: ending))
        #expect(places(search("needle", in: dir)) == ["a.txt:2:2", "a.txt:3:6"])
    }

    @Test func decodesLikeTheEditor() throws {
        let dir = try TempDir()
        try dir.file("sjis.txt", try #require("一行目\r\n検索する語\r\n".data(using: .shiftJIS)))
        try dir.file("utf16.txt", try #require(TextEncoding.utf16LE.encode("x\nabc 検索\n")))
        #expect(places(search("検索", in: dir)) == ["sjis.txt:2:0", "utf16.txt:2:4"])
        // An ASCII query finds text in UTF-16, where the bytes are not contiguous
        #expect(places(search("abc", in: dir)) == ["utf16.txt:2:0"])
    }

    @Test func literalAndRegexAgreeOnALiteralQuery() throws {
        let dir = try TempDir()
        try dir.file("a.txt", "a.b\naxb\n\nA.B a.b\n")
        let literal = search("a.b", in: dir)
        #expect(places(literal) == ["a.txt:1:0", "a.txt:4:0"])
        #expect(places(search("a\\.b", in: dir, SearchOptions(regex: true))) == places(literal))
        #expect(literal.results[0].hits[1].previewRanges == [NSRange(location: 0, length: 3), NSRange(location: 4, length: 3)])
    }

    @Test func optionsNarrowTheMatches() throws {
        let dir = try TempDir()
        try dir.file("a.txt", "Word\nwordy\nsword word\n")
        #expect(places(search("word", in: dir)) == ["a.txt:1:0", "a.txt:2:0", "a.txt:3:1"])
        #expect(places(search("word", in: dir, SearchOptions(caseSensitive: true))) == ["a.txt:2:0", "a.txt:3:1"])
        #expect(places(search("word", in: dir, SearchOptions(wholeWord: true))) == ["a.txt:1:0", "a.txt:3:6"])
    }

    @Test func regexAnchorsApplyPerLine() throws {
        let dir = try TempDir()
        try dir.file("a.txt", "one\ntwo one\none two\n")
        #expect(places(search("^one", in: dir, SearchOptions(regex: true))) == ["a.txt:1:0", "a.txt:3:0"])
        #expect(places(search("one$", in: dir, SearchOptions(regex: true))) == ["a.txt:1:0", "a.txt:2:4"])
        // An invalid pattern finds nothing instead of failing
        #expect(search("(", in: dir, SearchOptions(regex: true)).results.isEmpty)
    }

    // MARK: - What is searched

    @Test func binaryFilesAreSkippedAndLargeOnesAreCounted() throws {
        let dir = try TempDir()
        try dir.file("binary.bin", Data([0x6E, 0x65, 0x65, 0x64, 0x6C, 0x65, 0x00, 0x01]))
        try dir.file("large.txt", String(repeating: "needle\n", count: 100))
        try dir.file("small.txt", "needle\n")
        let outcome = search("needle", in: dir, maxFileSize: 100)
        #expect(places(outcome) == ["small.txt:1:0"])
        #expect(outcome.skipped == 1)
        #expect(!outcome.truncated)
    }

    /// Files above 1 MB take the one-at-a-time path; their hits still come in listing order with the others
    @Test func largeFilesAreSearchedLikeSmallOnes() throws {
        let dir = try TempDir()
        let filler = String(repeating: "filler line without the word\n", count: 50_000) // 1.45 MB
        try dir.file("a-small.txt", "needle\n")
        try dir.file("b-large.txt", filler + "needle at the end\n")
        try dir.file("c-small.txt", "x\nneedle\n")
        try dir.file("d-large.txt", "needle first\n" + filler)
        #expect(places(search("needle", in: dir)) == ["a-small.txt:1:0", "b-large.txt:50001:0", "c-small.txt:2:0", "d-large.txt:1:0"])
    }

    @Test func linksAreNotFollowed() throws {
        let dir = try TempDir()
        let outside = try TempDir()
        try outside.file("secret.txt", "needle\n")
        try outside.file("folder/inner.txt", "needle\n")
        try dir.file("real.txt", "needle\n")
        try dir.link("file-link.txt", to: outside.path("secret.txt").path)
        try dir.link("folder-link", to: outside.path("folder").path)
        try dir.link("inside-link.txt", to: "real.txt")
        #expect(places(search("needle", in: dir)) == ["real.txt:1:0"])
    }

    @Test(.enabled(if: GitClient.isAvailable)) func repositorySearchFollowsTheIgnoreRules() throws {
        let repo = try TestRepo()
        // Not a folder the directory walk skips anyway, so only git's ignore rules leave it out
        try repo.dir.file(".gitignore", "generated/\n")
        try repo.dir.file("src/a.txt", "needle\n")
        try repo.dir.file("generated/out.txt", "needle\n")
        try repo.commit("first")
        try repo.dir.file("untracked.txt", "needle\n")
        #expect(places(search("needle", in: repo.dir)) == ["src/a.txt:1:0", "untracked.txt:1:0"])
    }

    @Test func stopsAtTheHitLimit() throws {
        let dir = try TempDir()
        try dir.file("many.txt", String(repeating: "needle\n", count: ProjectSearch.maxHits + 10))
        let outcome = search("needle", in: dir)
        #expect(outcome.truncated)
        #expect(outcome.results.reduce(0) { $0 + $1.hits.count } == ProjectSearch.maxHits)
    }

    @Test func cancelledSearchReturnsNothing() throws {
        let dir = try TempDir()
        try dir.file("a.txt", "needle\n")
        let cancel = CancellationFlag()
        cancel.cancel()
        let outcome = ProjectSearch.run(query: "needle", options: SearchOptions(), root: dir.url, cancel: cancel)
        #expect(outcome.results.isEmpty)
        #expect(search("", in: dir).results.isEmpty)
    }

    // MARK: - Preview

    private func lineMatch(_ pattern: String, _ line: String) throws -> ProjectSearch.LineMatch {
        let regex = try #require(ProjectSearch.makeRegex(pattern, SearchOptions(caseSensitive: true, regex: true)))
        return try #require(ProjectSearch.lineMatch(regex, line))
    }

    @Test func previewDropsLeadingWhitespace() throws {
        let match = try lineMatch("needle", "\t    let needle = 1")
        #expect(match.first == NSRange(location: 9, length: 6))
        #expect(match.preview == "let needle = 1")
        #expect(match.ranges == [NSRange(location: 4, length: 6)])
    }

    @Test func farMatchIsBroughtIntoView() throws {
        let line = String(repeating: "x", count: 100) + "needle" + String(repeating: "y", count: 400)
        let match = try lineMatch("needle", line)
        #expect(match.first.location == 100)
        #expect(match.preview.hasPrefix("…" + String(repeating: "x", count: 30) + "needle"))
        #expect(match.preview.utf16.count == 241)
        #expect(match.ranges == [NSRange(location: 31, length: 6)])
    }

    /// The highlight is the real match clipped to the preview, not another match found inside the preview
    @Test func matchLongerThanThePreviewIsClipped() throws {
        let line = "A" + String(repeating: "-", count: 300) + "needle" + "Z"
        let match = try lineMatch("A.*Z|needle", line)
        #expect(match.first == NSRange(location: 0, length: 308))
        #expect(match.ranges == [NSRange(location: 0, length: 240)])
    }

    @Test func matchesPastThePreviewAreNotHighlighted() throws {
        let line = "needle " + String(repeating: "x", count: 300) + " needle"
        #expect(try lineMatch("needle", line).ranges == [NSRange(location: 0, length: 6)])
    }
}

/// Measures a search over a real folder. Runs only when `TAMU_BENCH_ROOT` names the folder:
/// `TAMU_BENCH_ROOT=~/some/repo swift test -c release -Xswiftc -enable-testing --filter ProjectSearchBenchmark`
@Suite(.enabled(if: ProcessInfo.processInfo.environment["TAMU_BENCH_ROOT"] != nil))
struct ProjectSearchBenchmark {
    @Test func timeASearch() throws {
        let root = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["TAMU_BENCH_ROOT"]))
        let clock = ContinuousClock()
        var files = 0
        let listed = clock.measure { files = FileIndex.build(root: root).files.count }
        print("bench: \(files) files listed in \(listed)")
        for (query, options) in [("the", SearchOptions()), ("import", SearchOptions(caseSensitive: true)),
                                 ("zzzzqqqq", SearchOptions()), ("func\\s+\\w+", SearchOptions(regex: true))] {
            for _ in 0..<3 {
                var outcome = ProjectSearch.Outcome()
                let taken = clock.measure { outcome = ProjectSearch.run(query: query, options: options, root: root) }
                let hits = outcome.results.reduce(0) { $0 + $1.hits.count }
                print("bench: \"\(query)\" \(taken) hits=\(hits) truncated=\(outcome.truncated) skipped=\(outcome.skipped)")
            }
        }
        // The most memory the process held at any point (the searches above are all it did)
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        print("bench: peak resident memory \(usage.ru_maxrss / 1_048_576) MB")
    }
}
