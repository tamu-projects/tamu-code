import Foundation
import Testing
import TamuCore

@Suite struct FuzzyMatcherTests {
    @Test func prefersBasenameAndFiltersNonMatches() {
        let files = ["Sources/App/AppState.swift", "Sources/Editor/EditorController.swift", "README.md"]
        let r = FuzzyMatcher.search("edctl", in: files)
        #expect(r.map { files[$0.index] } == ["Sources/Editor/EditorController.swift"])
    }

    /// Candidates that are titles with spaces rather than paths
    @Test func commandTitles() {
        let titles = ["Open Folder…", "Go to File…", "Save All", "Close Tab", "Find and Replace…", "Select Line",
                      "Move Line Up", "Move Line Down", "Duplicate Line", "Delete Line", "Toggle Line Comment",
                      "Go to Line…", "Command Palette…", "Toggle Sidebar", "Show Source Control"]
        let r = FuzzyMatcher.search("move", in: titles).map { titles[$0.index] }
        #expect(r.prefix(2).sorted() == ["Move Line Down", "Move Line Up"])
    }

    @Test func emptyQueryReturnsPrefix() {
        #expect(FuzzyMatcher.search("", in: ["a", "b"]).count == 2)
    }

    /// However large the limit is, every match is returned (reserving room for limit + 1 entries used to overflow and trap)
    @Test func hugeLimitReturnsEveryMatch() {
        let files = ["a.txt", "b.txt", "ab.txt"]
        #expect(FuzzyMatcher.search("a", in: files, limit: .max).map { files[$0.index] } == ["a.txt", "ab.txt"])
        #expect(FuzzyMatcher.search("", in: files, limit: .max).count == 3)
    }
}

/// The matcher as it was before it was made fast (builds an array per candidate and sorts every match).
/// Kept as the reference for the results.
/// With the same score and the same length the earlier candidate ranks higher (the original relied on a stable
/// sort; here it is explicit)
private enum ReferenceMatcher {
    static func search(_ query: String, in candidates: [String], limit: Int) -> [FuzzyMatcher.Match] {
        let q = Array(query.utf16).filter { $0 != 32 }.map(lower)
        guard !q.isEmpty else {
            return candidates.prefix(limit).enumerated().map { FuzzyMatcher.Match(index: $0.offset, score: 0, positions: []) }
        }
        var matches: [FuzzyMatcher.Match] = []
        for (i, c) in candidates.enumerated() {
            if let (score, positions) = score(q, Array(c.utf16)) {
                matches.append(FuzzyMatcher.Match(index: i, score: score, positions: positions))
            }
        }
        matches.sort {
            if $0.score != $1.score { return $0.score > $1.score }
            let a = candidates[$0.index].count, b = candidates[$1.index].count
            return a != b ? a < b : $0.index < $1.index
        }
        return Array(matches.prefix(limit))
    }

    private static func lower(_ c: UInt16) -> UInt16 { (65...90).contains(c) ? c + 32 : c }

    private static func score(_ q: [UInt16], _ s: [UInt16]) -> (Int, [Int])? {
        let baseStart = (s.lastIndex(of: 47) ?? -1) + 1
        if let r = greedy(q, s, from: baseStart) { return (r.0 + 100, r.1) }
        return greedy(q, s, from: 0)
    }

    private static func greedy(_ q: [UInt16], _ s: [UInt16], from start: Int) -> (Int, [Int])? {
        var positions: [Int] = []
        var score = 0
        var j = start
        var prev = -2
        for qc in q {
            while j < s.count && lower(s[j]) != qc { j += 1 }
            guard j < s.count else { return nil }
            score += 1
            if j == prev + 1 { score += 6 }
            if j == 0 || [47, 95, 45, 46, 32].contains(s[j - 1]) { score += 8 }
            else if (65...90).contains(s[j]) && (97...122).contains(s[j - 1]) { score += 6 }
            if prev >= 0 { score -= min(j - prev - 1, 4) }
            positions.append(j)
            prev = j
            j += 1
        }
        return (score - s.count / 16, positions)
    }
}

/// Making the matcher fast did not change which candidates are chosen, their order, their scores or the highlight positions
@Suite struct FuzzyMatcherEquivalenceTests {
    /// Reproducible random numbers (a failure can be rerun with the same input)
    private struct Random: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// ASCII-only parts, and parts whose UTF-16 length, character count and byte count disagree
    /// (combining characters, surrogate pairs, CR LF counted as one character)
    private static let ascii = ["a", "b", "e", "A", "B", "E", "m", "M", "0", "1", "/", "/", "_", "-", ".", " ", "ab", "Ab"]
    private static let mixed = ascii + ["é", "e\u{301}", "日", "本", "😀", "İ", "ß", "\r\n", "\r", "ｅ"]

    private func name(_ parts: [String], _ rng: inout Random) -> String {
        (0..<Int.random(in: 0...14, using: &rng)).map { _ in parts.randomElement(using: &rng)! }.joined()
    }

    private func same(_ a: [FuzzyMatcher.Match], _ b: [FuzzyMatcher.Match]) -> Bool {
        a.map(\.index) == b.map(\.index) && a.map(\.score) == b.map(\.score) && a.map(\.positions) == b.map(\.positions)
    }

    @Test(arguments: [false, true]) func matchesTheReference(nonASCII: Bool) {
        var rng = Random(state: nonASCII ? 7 : 3)
        let parts = nonASCII ? Self.mixed : Self.ascii
        for round in 0..<400 {
            // Candidates are built from a few kinds of parts, so equal names, equal scores and equal lengths are common
            // (now and then there are thousands of them, to push many candidates through the keep-only-the-top logic)
            let count = round % 100 == 99 ? 3000 : Int.random(in: 0...60, using: &rng)
            var candidates = (0..<count).map { _ in name(parts, &rng) }
            if round % 3 == 0, let c = candidates.randomElement(using: &rng) { candidates.append(c) }
            // The query is a subsequence of a candidate (matches) or a random sequence (hardly ever matches)
            var query = name(parts, &rng)
            if round % 2 == 0, let c = candidates.randomElement(using: &rng) {
                query = String(String.UnicodeScalarView(c.unicodeScalars.filter { _ in Bool.random(using: &rng) }))
            }
            for limit in [1, 3, 60] {
                let expected = ReferenceMatcher.search(query, in: candidates, limit: limit)
                let got = FuzzyMatcher.search(query, in: candidates, limit: limit)
                #expect(same(got, expected), "round \(round) limit \(limit) query \(query.debugDescription) in \(candidates)")
                if !same(got, expected) { return }
            }
        }
    }

    /// The same holds for strings that came from NSString (they may have no contiguous UTF-8 storage)
    @Test func bridgedStringsMatchTheReference() {
        let candidates = ["Sources/App/AppState.swift", "docs/日本語/設計.md", "a/e\u{301}.txt", "README.md"]
            .map { NSString(string: $0).appendingPathComponent("x.swift") as String } + [NSMutableString(string: "éé/x.swift") as String]
        for query in ["x", "app", "日本", "é", "sw", "zz"] {
            #expect(same(FuzzyMatcher.search(query, in: candidates, limit: 3), ReferenceMatcher.search(query, in: candidates, limit: 3)), "\(query)")
        }
    }
}
