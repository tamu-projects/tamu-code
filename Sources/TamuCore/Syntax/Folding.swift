import Foundation

/// The parts of a text that can be folded: a line and the lines under it that are hidden with it.
///
/// Indentation decides, whatever the language: a line can be folded when the next one with text is indented
/// deeper, down to the last line before one that is not. In Markdown a heading can be folded as well, down to
/// the next heading of its level or above. Empty lines at the end stay outside, so that what follows keeps its
/// distance.
package struct FoldRegions: Equatable, Sendable {
    /// Zero-based lines. The header stays on screen; the lines after it, up to and with `last`, are hidden.
    package struct Region: Equatable, Sendable {
        package let header: Int
        package let last: Int

        package init(header: Int, last: Int) {
            self.header = header
            self.last = last
        }
    }

    /// In the order of their headers. One lies inside another or outside it, never across its edge.
    package private(set) var all: [Region] = []

    package init() {}

    package init(_ text: NSString, lines: LineIndex, tabWidth: Int, isMarkdown: Bool) {
        // The lines that wait for the end of what is under them: the deepest last, and of the headings the
        // one of the lowest rank last
        var indented: [(line: Int, columns: Int)] = []
        var headings: [(line: Int, level: Int)] = []
        var fence: Fence?
        var lastWithText = -1

        func end(_ header: Int) {
            if lastWithText > header { all.append(Region(header: header, last: lastWithText)) }
        }

        for line in 0..<lines.count {
            let start = lines.starts[line]
            guard let columns = Indentation.leadingColumns(in: text, from: start, tabWidth: tabWidth) else { continue }
            while let above = indented.last, above.columns >= columns {
                indented.removeLast()
                end(above.line)
            }
            var level: Int?
            // Up to three spaces: further in, and after a tab, it is text of a list or code
            var mark = start
            while mark < start + 4, mark < text.length, text.character(at: mark) == 32 { mark += 1 }
            if isMarkdown, mark < start + 4 {
                let fenceMark = Fence(text, mark)
                if let open = fence {
                    if let fenceMark, fenceMark.closes(open) { fence = nil }
                } else if let fenceMark {
                    fence = fenceMark
                } else {
                    level = Self.headingLevel(text, mark)
                }
            }
            if let level {
                while let above = headings.last, above.level >= level {
                    headings.removeLast()
                    end(above.line)
                }
                headings.append((line, level))
            } else {
                indented.append((line, columns))
            }
            lastWithText = line
        }
        for above in indented { end(above.line) }
        for above in headings { end(above.line) }
        all.sort { $0.header < $1.header }
    }

    /// What is under the line, when it can be folded
    package func region(under line: Int) -> Region? {
        let index = firstIndex(after: line) - 1
        return index >= 0 && all[index].header == line ? all[index] : nil
    }

    /// The smallest one that would hide the line
    package func innermost(around line: Int) -> Region? {
        all[..<firstIndex(after: line - 1)].last { $0.last >= line }
    }

    private func firstIndex(after line: Int) -> Int {
        var low = 0, high = all.count
        while low < high {
            let middle = (low + high) / 2
            if all[middle].header <= line { low = middle + 1 } else { high = middle }
        }
        return low
    }

    // MARK: - Markdown

    /// One to six `#`, then a space or the end of the line
    private static func headingLevel(_ text: NSString, _ start: Int) -> Int? {
        var end = start
        while end < text.length, end - start < 7, text.character(at: end) == 35 { end += 1 }
        guard (1...6).contains(end - start) else { return nil }
        return end == text.length || [32, 9, 10].contains(text.character(at: end)) ? end - start : nil
    }

    /// The mark a block of code begins and ends with; what looks like a heading inside is code
    private struct Fence {
        let character: unichar
        let count: Int
        /// Nothing comes after the mark (a closing one has to be like that)
        let isBare: Bool

        init?(_ text: NSString, _ start: Int) {
            guard start < text.length else { return nil }
            let first = text.character(at: start)
            guard first == 96 || first == 126 else { return nil }
            var end = start
            while end < text.length, text.character(at: end) == first { end += 1 }
            guard end - start >= 3 else { return nil }
            character = first
            count = end - start
            var isBare = true
            while end < text.length, text.character(at: end) != 10 {
                let next = text.character(at: end)
                // A backtick later in the line makes it code within a paragraph
                if first == 96, next == 96 { return nil }
                if next != 32, next != 9 { isBare = false }
                end += 1
            }
            self.isBare = isBare
        }

        func closes(_ open: Fence) -> Bool { isBare && character == open.character && count >= open.count }
    }
}

/// The parts of a text that are folded now. Kept in step with the text by `update`, without looking for the
/// regions again: what was folded stays folded, and what an edit reaches is open.
package struct Folds: Equatable, Sendable {
    package struct Fold: Hashable, Sendable {
        /// Where the line begins that stays on screen
        package fileprivate(set) var header: Int
        /// The characters that are hidden: whole lines, from the one after the header on, with their line breaks
        package fileprivate(set) var hidden: NSRange
        /// The last of the lines ends with a line break. Without one it is the last line of the text, and goes on
        /// with whatever is added after it.
        private let isEnded: Bool

        package init(_ region: FoldRegions.Region, lines: LineIndex, length: Int) {
            header = lines.starts[region.header]
            let start = lines.starts[region.header + 1]
            let end = region.last + 1 < lines.count ? lines.starts[region.last + 1] : length
            hidden = NSRange(location: start, length: end - start)
            isEnded = region.last + 1 < lines.count
        }

        /// Whether an edit changes hidden lines, or the line break that divides the header from them, or breaks
        /// the header itself, which would leave them under another line. `length` is that of the new text.
        fileprivate func isReached(byReplacing range: NSRange, length: Int, breaksLines: Bool) -> Bool {
            let end = NSMaxRange(hidden)
            if range.location >= end { return range.location == end && !isEnded && length > 0 }
            return NSMaxRange(range) >= hidden.location || (breaksLines && NSMaxRange(range) > header)
        }
    }

    /// In the order they begin. One can lie inside another: it is still folded when the outer one is opened.
    package private(set) var all: [Fold] = []
    /// What is hidden by all of them together: in order, none touching the next
    package private(set) var hidden: [NSRange] = []

    package init() {}

    package var isEmpty: Bool { all.isEmpty }

    package mutating func fold(_ new: [Fold]) {
        let known = Set(all.map(\.hidden.location))
        all += new.filter { !known.contains($0.hidden.location) }
        all.sort { $0.header < $1.header }
        merge()
    }

    package mutating func unfold(_ isOpened: (Fold) -> Bool) {
        all.removeAll(where: isOpened)
        merge()
    }

    /// The fold under the line that begins at the offset
    package func fold(under header: Int) -> Fold? {
        var low = 0, high = all.count
        while low < high {
            let middle = (low + high) / 2
            if all[middle].header < header { low = middle + 1 } else { high = middle }
        }
        return low < all.count && all[low].header == header ? all[low] : nil
    }

    /// The hidden parts from the one on that ends after the offset
    package func hidden(endingAfter offset: Int) -> ArraySlice<NSRange> {
        var low = 0, high = hidden.count
        while low < high {
            let middle = (low + high) / 2
            if NSMaxRange(hidden[middle]) <= offset { low = middle + 1 } else { high = middle }
        }
        return hidden[low...]
    }

    /// The hidden part that has the character
    package func hiddenRange(at offset: Int) -> NSRange? {
        hidden(endingAfter: offset).first.flatMap { $0.location <= offset ? $0 : nil }
    }

    /// The hidden part a cursor at the offset would be in. At the end of a text without a line break there it is
    /// still on the last line.
    package func hiddenRange(atCursor offset: Int, in text: NSString) -> NSRange? {
        if let part = hiddenRange(at: offset) { return part }
        guard offset == text.length, let last = hidden.last, NSMaxRange(last) == offset,
              text.character(at: offset - 1) != 10 else { return nil }
        return last
    }

    /// Whether some of the characters are hidden
    package func hidesPart(of range: NSRange) -> Bool {
        hidden(endingAfter: range.location).first.map { $0.location < NSMaxRange(range) } ?? false
    }

    /// The selection to make when `wanted` is asked for: an end that would be among hidden lines goes on to the
    /// other side of them, in the direction it was moved in. nil when the selection is of hidden text alone, as
    /// a search makes it: that has to be opened to be seen. `old` is the selection before, `text` the text.
    package func visibleSelection(_ wanted: NSRange, from old: NSRange, in text: NSString) -> NSRange? {
        func moved(_ offset: Int, out part: NSRange, forward: Bool) -> Int {
            let after = NSMaxRange(part)
            return forward && hiddenRange(atCursor: after, in: text) == nil ? after : part.location - 1
        }
        let start = hiddenRange(atCursor: wanted.location, in: text)
        guard wanted.length > 0 else {
            guard let start else { return wanted }
            return NSRange(location: moved(wanted.location, out: start, forward: wanted.location > old.location), length: 0)
        }
        // At the very beginning of a hidden part the selection ends with the line break of the header; at the
        // end of the text it has all of the part
        let end = hiddenRange(at: NSMaxRange(wanted)).flatMap {
            $0.location < NSMaxRange(wanted) && NSMaxRange(wanted) < NSMaxRange($0) ? $0 : nil
        }
        if let start, NSMaxRange(wanted) <= NSMaxRange(start),
           wanted.location != old.location, NSMaxRange(wanted) != NSMaxRange(old) { return nil }
        var from = wanted.location, to = NSMaxRange(wanted)
        if let start { from = moved(from, out: start, forward: from > old.location) }
        if let end { to = moved(to, out: end, forward: to > NSMaxRange(old)) }
        return NSRange(location: from, length: max(to - from, 0))
    }

    /// The folds an edit reaches, before it is made (`update` opens the same ones)
    package func reached(byReplacing range: NSRange, with replacement: String) -> Set<Fold> {
        let breaksLines = replacement.utf16.contains(10)
        let length = replacement.utf16.count
        return Set(all.filter { $0.isReached(byReplacing: range, length: length, breaksLines: breaksLines) })
    }

    /// The folds that hide a part of the ranges, which are in order
    package func hiding(partsOf ranges: [NSRange]) -> Set<Fold> {
        Set(all.filter { fold in
            // The first range that ends after the hidden lines begin
            var low = 0, high = ranges.count
            while low < high {
                let middle = (low + high) / 2
                if NSMaxRange(ranges[middle]) <= fold.hidden.location { low = middle + 1 } else { high = middle }
            }
            return low < ranges.count && ranges[low].location < NSMaxRange(fold.hidden)
        })
    }

    /// Moves the folds along with an edit. `range` is the edited range in the text as it is now and `delta` the
    /// change in length, as `NSTextStorage` reports them; `lines` are those of the text as it is now. A fold the
    /// edit reached is open afterwards; true when there was one.
    package mutating func update(_ text: NSString, editedRange range: NSRange, changeInLength delta: Int,
                                 lines: LineIndex) -> Bool {
        guard let end = hidden.last.map(NSMaxRange), range.location <= end else { return false }
        let old = NSRange(location: range.location, length: range.length - delta)
        let breaksLines = text.range(of: "\n", options: .literal, range: range).length > 0
        let before = all.count
        all = all.compactMap { fold in
            if fold.isReached(byReplacing: old, length: range.length, breaksLines: breaksLines) { return nil }
            if old.location >= NSMaxRange(fold.hidden) { return fold }
            var moved = fold
            moved.hidden.location += delta
            // An edit up to the header or in it can have joined it with the line above
            moved.header = NSMaxRange(old) < fold.header ? fold.header + delta
                : lines.starts[lines.line(at: moved.hidden.location - 1)]
            return moved
        }
        merge()
        return all.count != before
    }

    private mutating func merge() {
        hidden = []
        for range in all.map(\.hidden) {
            if let last = hidden.last, range.location <= NSMaxRange(last) {
                hidden[hidden.count - 1].length = max(NSMaxRange(last), NSMaxRange(range)) - last.location
            } else {
                hidden.append(range)
            }
        }
    }

    /// The part in which two versions of a text differ, as an edit that makes the new one of the old: the edited
    /// range in the new one, and the change in length. For a text that was read again from disk.
    package static func difference(from old: NSString, to new: NSString) -> (range: NSRange, delta: Int) {
        let shorter = min(old.length, new.length)
        let chunk = 4096
        var a = [unichar](repeating: 0, count: chunk), b = a
        /// How many characters are the same, from the start or from the end, no more than `limit`
        func same(limit: Int, fromEnd: Bool) -> Int {
            var count = 0
            while count < limit {
                let n = min(chunk, limit - count)
                old.getCharacters(&a, range: NSRange(location: fromEnd ? old.length - count - n : count, length: n))
                new.getCharacters(&b, range: NSRange(location: fromEnd ? new.length - count - n : count, length: n))
                for i in 0..<n {
                    let at = fromEnd ? n - 1 - i : i
                    if a[at] != b[at] { return count + i }
                }
                count += n
            }
            return count
        }
        let start = same(limit: shorter, fromEnd: false)
        let end = same(limit: shorter - start, fromEnd: true)
        return (NSRange(location: start, length: new.length - start - end), new.length - old.length)
    }
}
