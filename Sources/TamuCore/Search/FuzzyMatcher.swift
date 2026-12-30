import Foundation

/// Fuzzy search by subsequence match. Prefers matches in the file name, consecutive matches and word boundaries.
package enum FuzzyMatcher {
    package struct Match: Sendable {
        package let index: Int
        package let score: Int
        /// UTF-16 offsets of the matched characters (for highlighting)
        package let positions: [Int]

        package init(index: Int, score: Int, positions: [Int]) {
            self.index = index
            self.score = score
            self.positions = positions
        }
    }

    /// Returns the top `limit` matches, highest score first (on a tie the one with fewer characters first, and after
    /// that the one that comes earlier in `candidates`).
    /// Every keystroke scans all candidates, so this neither allocates per candidate nor sorts every match
    /// (with 200,000 candidates one keystroke used to take 60–420 ms, most of it spent sorting all the matches and
    /// recounting characters in the comparisons).
    package static func search(_ query: String, in candidates: [String], limit: Int = 50) -> [Match] {
        let q = Array(query.utf16).filter { $0 != 32 }.map(lower)
        guard !q.isEmpty else {
            return candidates.prefix(limit).enumerated().map { Match(index: $0.offset, score: 0, positions: []) }
        }
        guard limit > 0 else { return [] }
        /// A candidate kept in the top list. `length` is its character count (used to rank ties)
        struct Entry { var score: Int; var length: Int; var index: Int }
        var top: [Entry] = []
        top.reserveCapacity(min(limit, candidates.count) + 1) // must not overflow even when `limit` is Int.max
        var units: [UInt16] = [] // UTF-16 of a candidate that contains non-ASCII (reused)
        var unused: [Int] = []
        for (i, c) in candidates.enumerated() {
            // An ASCII-only candidate is scanned without conversion: its UTF-8 bytes are the same sequence as its UTF-16.
            // Its character count equals its byte count too (CR LF is two bytes but one character, so recount when there is a CR)
            var length: Int?
            var score: Int?
            let plain: Bool? = c.utf8.withContiguousStorageIfAvailable { bytes in
                var countable = true
                for b in bytes {
                    if b >= 0x80 { return false }
                    if b == 13 { countable = false }
                }
                if countable { length = bytes.count }
                score = Self.score(q, bytes, positions: &unused, record: false)
                return true
            }
            if plain != true {
                units.removeAll(keepingCapacity: true)
                units.append(contentsOf: c.utf16)
                score = Self.score(q, units, positions: &unused, record: false)
            }
            guard let score else { continue }
            // Count characters only when the ranking depends on it (counting takes time linear in the length)
            if top.count == limit {
                let worst = top[limit - 1]
                if score < worst.score { continue }
                // With the same score and the same length, the earlier candidate ranks higher
                if score == worst.score, (length ?? c.count) >= worst.length { continue }
            }
            let entry = Entry(score: score, length: length ?? c.count, index: i)
            // Insert after the entries of the same rank (earlier candidates stay on top)
            var lo = 0, hi = top.count
            while lo < hi {
                let mid = (lo + hi) / 2
                let e = top[mid]
                if e.score > entry.score || (e.score == entry.score && e.length <= entry.length) { lo = mid + 1 } else { hi = mid }
            }
            top.insert(entry, at: lo)
            if top.count > limit { top.removeLast() }
        }
        // Compute the highlight positions only for the candidates that remain
        return top.map { e in
            var positions: [Int] = []
            _ = Self.score(q, Array(candidates[e.index].utf16), positions: &positions, record: true)
            return Match(index: e.index, score: e.score, positions: positions)
        }
    }

    private static func lower(_ c: UInt16) -> UInt16 { (65...90).contains(c) ? c + 32 : c }

    /// `s` is the candidate's UTF-16 (for an ASCII-only candidate its UTF-8 bytes work as well: the sequence is the same).
    /// The matched offsets go into `positions` only when `record` is set
    private static func score<S: RandomAccessCollection>(_ q: [UInt16], _ s: S, positions: inout [Int], record: Bool) -> Int?
    where S.Element: FixedWidthInteger, S.Index == Int {
        var baseStart = s.count
        while baseStart > 0, s[baseStart - 1] != 47 { baseStart -= 1 } // just after the last "/"
        // Try to match within the file name first, then fall back to the whole path
        if let r = greedy(q, s, from: baseStart, positions: &positions, record: record) { return r + 100 }
        return greedy(q, s, from: 0, positions: &positions, record: record)
    }

    private static func greedy<S: RandomAccessCollection>(_ q: [UInt16], _ s: S, from start: Int,
                                                          positions: inout [Int], record: Bool) -> Int?
    where S.Element: FixedWidthInteger, S.Index == Int {
        if record { positions.removeAll(keepingCapacity: true) }
        let count = s.count
        var score = 0
        var j = start
        var prev = -2
        for qc in q {
            while j < count && lower(UInt16(truncatingIfNeeded: s[j])) != qc { j += 1 }
            guard j < count else { return nil }
            score += 1
            if j == prev + 1 { score += 6 }
            if j == 0 {
                score += 8
            } else {
                let before = UInt16(truncatingIfNeeded: s[j - 1])
                if before == 47 || before == 95 || before == 45 || before == 46 || before == 32 { score += 8 }
                else if (65...90).contains(UInt16(truncatingIfNeeded: s[j])) && (97...122).contains(before) { score += 6 }
            }
            if prev >= 0 { score -= min(j - prev - 1, 4) }
            if record { positions.append(j) }
            prev = j
            j += 1
        }
        return score - count / 16
    }
}
