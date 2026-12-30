import Foundation

/// Guesses what one level of indentation is in a file.
package enum Indentation {
    /// A tab, or two or four spaces. Looks at the first 2,000 indented lines.
    package static func detect(_ text: String, language: Language) -> String {
        if language.name == "Go" || language.name == "Makefile" { return "\t" }
        var tabLines = 0, spaceLines = 0, two = 0, four = 0, checked = 0
        // Walks the bytes and stops at the 2,000th indented line. Splitting the text into lines first cost
        // 19 ms for a 2 MB file, on the main thread, every time a document was shown
        var text = text
        text.withUTF8 { bytes in
            guard let base = bytes.baseAddress else { return }
            let count = bytes.count
            var i = 0
            while i < count {
                let first = bytes[i]
                if first == 9 || first == 32 {
                    if first == 9 {
                        tabLines += 1
                    } else {
                        spaceLines += 1
                        var width = 0
                        while i + width < count, bytes[i + width] == 32 { width += 1 }
                        if width == 2 { two += 1 } else if width == 4 { four += 1 }
                    }
                    checked += 1
                    if checked > 2000 { return }
                }
                guard let lineEnd = memchr(base + i, 10, count - i) else { return }
                i = base.distance(to: lineEnd.assumingMemoryBound(to: UInt8.self)) + 1
            }
        }
        if tabLines > spaceLines { return "\t" }
        guard spaceLines > 0 else { return "    " }
        // Two spaces when lines indented by two are common enough next to those indented by four
        return two > 0 && two * 3 >= four ? "  " : "    "
    }

    // MARK: - Guides

    /// How many columns one level of indentation is wide: a tab shows as four
    package static func columns(of unit: String) -> Int {
        unit == "\t" ? 4 : max(unit.utf16.count, 1)
    }

    /// The width of the white space the line at `start` begins with, in columns (a tab reaches the next
    /// multiple of `tabWidth`). nil for a line that has nothing but white space: it has no indentation of
    /// its own.
    package static func leadingColumns(in text: NSString, from start: Int, tabWidth: Int) -> Int? {
        var columns = 0
        var index = start
        while index < text.length {
            switch text.character(at: index) {
            case 32: columns += 1
            case 9: columns = (columns / tabWidth + 1) * tabWidth
            case 10, 13: return nil
            default: return columns
            }
            index += 1
        }
        return nil
    }

    /// How far the later rows of a wrapped line are set in, in columns: as far as the line that starts at
    /// `start` is indented. Looks no further than `limit` columns, which is what it answers then.
    package static func hangingColumns(in text: NSString, from start: Int, tabWidth: Int, limit: Int) -> Int {
        var columns = 0
        var index = start
        while index < text.length, columns < limit {
            switch text.character(at: index) {
            case 32: columns += 1
            case 9: columns = (columns / tabWidth + 1) * tabWidth
            default: return columns
            }
            index += 1
        }
        return min(columns, limit)
    }

    /// How many indentation guides the line that starts at `start` gets: one for each level it is indented
    /// by, the first at the left edge of the text. An empty line takes them from the lines around it, so
    /// that a guide runs through the gaps in a block: as many as both neighbors have, and where they differ
    /// one more than the smaller (the block that the deeper one is in goes on through the gap). No more
    /// than `reach` lines are looked at each way.
    package static func guideCount(in text: NSString, lineStart start: Int, unit: String, reach: Int = 200) -> Int {
        let width = columns(of: unit)
        if let own = leadingColumns(in: text, from: start, tabWidth: width) { return own / width }
        func neighbor(_ step: (Int) -> Int?) -> Int? {
            var at = start
            for _ in 0..<reach {
                guard let next = step(at) else { return nil }
                at = next
                if let columns = leadingColumns(in: text, from: at, tabWidth: width) { return columns / width }
            }
            return nil
        }
        let above = neighbor { $0 > 0 ? text.lineRange(for: NSRange(location: $0 - 1, length: 0)).location : nil }
        let below = neighbor {
            let end = NSMaxRange(text.lineRange(for: NSRange(location: $0, length: 0)))
            return end < text.length && end > $0 ? end : nil
        }
        // At the start or the end of the text there is no block to go on
        guard let above, let below else { return 0 }
        return above == below ? above : min(above, below) + 1
    }
}
