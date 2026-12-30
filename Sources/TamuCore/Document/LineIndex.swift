import Foundation

/// Where every line of a text starts (UTF-16 offsets). Computed once and then updated from each edit's range, so
/// that typing in a large file does not rescan it (the full scan was the bottleneck there).
package struct LineIndex: Equatable, Sendable {
    /// The start of every line. A text that ends with a line break has an empty last line, which counts.
    package private(set) var starts: [Int] = [0]

    package init() {}

    package init(_ text: NSString) {
        starts = [0] + Self.lineBreakEnds(in: text, range: NSRange(location: 0, length: text.length))
    }

    package var count: Int { starts.count }

    /// Applies one edit. `range` is the edited range in the text as it is now and `delta` the change in length,
    /// as `NSTextStorage` reports them.
    package mutating func update(_ text: NSString, editedRange range: NSRange, changeInLength delta: Int) {
        let oldEnd = NSMaxRange(range) - delta
        // The line starts inside the replaced part, (location, oldEnd], give way to those of the new part
        let low = firstIndex(greaterThan: range.location)
        let high = firstIndex(greaterThan: oldEnd)
        let inserted = Self.lineBreakEnds(in: text, range: range)
        starts.replaceSubrange(low..<high, with: inserted)
        if delta != 0 {
            for i in (low + inserted.count)..<starts.count { starts[i] += delta }
        }
    }

    /// The zero-based line that contains the offset
    package func line(at offset: Int) -> Int {
        var low = 0, high = starts.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if starts[middle] <= offset { low = middle } else { high = middle - 1 }
        }
        return low
    }

    private func firstIndex(greaterThan value: Int) -> Int {
        var low = 0, high = starts.count
        while low < high {
            let middle = (low + high) / 2
            if starts[middle] <= value { low = middle + 1 } else { high = middle }
        }
        return low
    }

    /// The offsets right after each LF in `range`
    private static func lineBreakEnds(in text: NSString, range: NSRange) -> [Int] {
        var result: [Int] = []
        let chunk = 16_384
        var buffer = [unichar](repeating: 0, count: chunk)
        var position = range.location
        let end = NSMaxRange(range)
        while position < end {
            let n = min(chunk, end - position)
            buffer.withUnsafeMutableBufferPointer { buf in
                text.getCharacters(buf.baseAddress!, range: NSRange(location: position, length: n))
                for k in 0..<n where buf[k] == 10 { result.append(position + k + 1) }
            }
            position += n
        }
        return result
    }
}
