import Foundation

/// A CSV text as rows of cells, for the table preview.
///
/// Parsing stops at a limit of rows, and cells beyond a limit of columns are dropped, so a huge file costs a
/// bounded amount of time and memory. `truncated` says that something was left out.
///
/// The rules are those of RFC 4180, read leniently: a field may be quoted, a quoted field may contain commas,
/// line breaks and doubled quotes, and anything that does not fit (text after a closing quote, a quote that
/// never closes) is taken as it stands rather than refused. Empty lines are skipped.
package struct CSVTable: Sendable, Equatable {
    package static let maxRows = 20_000
    package static let maxColumns = 200

    /// The first line: the titles of the columns
    package let header: [String]
    /// The lines after it. A row may have fewer cells than the widest one.
    package let rows: [[String]]
    /// The number of cells in the widest line, the header included
    package let columnCount: Int
    /// Rows or cells were left out because of the limits
    package let truncated: Bool

    package init(_ source: String, maxRows: Int = CSVTable.maxRows, maxColumns: Int = CSVTable.maxColumns) {
        // A string that comes from a text storage is UTF-16 inside; walking its UTF-8 view would convert on
        // every step
        var text = source
        text.makeContiguousUTF8()

        let comma = UInt8(ascii: ","), quote = UInt8(ascii: "\""), lf = UInt8(ascii: "\n"), cr = UInt8(ascii: "\r")
        enum State { case fieldStart, unquoted, quoted, quoteInQuoted }

        var lines: [[String]] = []
        var line: [String] = []
        var field: [UInt8] = []
        var state = State.fieldStart
        /// The current line has something in it, even if only a separator or an empty quoted field
        var touched = false
        var truncated = false
        var widest = 0
        var previous: UInt8 = 0

        func endField() {
            if line.count < maxColumns {
                line.append(String(decoding: field, as: UTF8.self))
            } else {
                truncated = true
            }
            field.removeAll(keepingCapacity: true)
            state = .fieldStart
        }
        func endLine() {
            defer {
                touched = false
                state = .fieldStart
            }
            guard touched else { return } // an empty line
            endField()
            widest = max(widest, line.count)
            lines.append(line)
            line = []
        }

        for byte in text.utf8 {
            defer { previous = byte }
            if lines.count > maxRows {
                // The header and `maxRows` rows are in; anything but trailing line breaks is left out
                if byte == lf || byte == cr { continue }
                truncated = true
                break
            }
            switch state {
            case .quoted:
                if byte == quote { state = .quoteInQuoted } else { field.append(byte) }
                continue
            case .quoteInQuoted:
                if byte == quote {
                    field.append(quote)
                    state = .quoted
                    continue
                }
                state = .unquoted // the quoted part is over; what follows is taken as it stands
            case .fieldStart:
                if byte == quote {
                    state = .quoted
                    touched = true
                    continue
                }
                state = .unquoted
            case .unquoted:
                break
            }
            switch byte {
            case comma:
                touched = true
                endField()
            case lf:
                if previous != cr { endLine() } // CR LF ended the line at the CR
            case cr:
                endLine()
            default:
                touched = true
                field.append(byte)
            }
        }
        endLine() // the last line need not end with a line break

        header = lines.first ?? []
        rows = Array(lines.dropFirst())
        columnCount = widest
        self.truncated = truncated
    }
}
