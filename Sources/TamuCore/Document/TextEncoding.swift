import Foundation

/// The supported text encodings. Detected automatically on load; on save the file is written back in the same encoding.
package enum TextEncoding: String, CaseIterable, Codable, Sendable {
    case utf8, utf8BOM, utf16LE, utf16BE, shiftJIS, eucJP, iso2022JP, latin1

    package var displayName: String {
        switch self {
        case .utf8: "UTF-8"
        case .utf8BOM: "UTF-8 with BOM"
        case .utf16LE: "UTF-16 LE"
        case .utf16BE: "UTF-16 BE"
        case .shiftJIS: "Shift_JIS"
        case .eucJP: "EUC-JP"
        case .iso2022JP: "ISO-2022-JP"
        case .latin1: "Latin-1"
        }
    }

    package var foundation: String.Encoding {
        switch self {
        case .utf8, .utf8BOM: .utf8
        case .utf16LE: .utf16LittleEndian
        case .utf16BE: .utf16BigEndian
        case .shiftJIS: .shiftJIS
        case .eucJP: .japaneseEUC
        case .iso2022JP: .iso2022JP
        case .latin1: .isoLatin1
        }
    }

    /// nil when some character cannot be represented
    package func encode(_ s: String) -> Data? {
        switch self {
        case .utf8: return Data(s.utf8)
        case .utf8BOM: return Data([0xEF, 0xBB, 0xBF]) + Data(s.utf8)
        case .utf16LE: return s.data(using: .utf16LittleEndian).map { Data([0xFF, 0xFE]) + $0 }
        case .utf16BE: return s.data(using: .utf16BigEndian).map { Data([0xFE, 0xFF]) + $0 }
        default: return s.data(using: foundation, allowLossyConversion: false)
        }
    }

    /// Decodes the data as this encoding (a BOM is stripped)
    package func decode(_ data: Data) -> String? {
        switch self {
        case .utf8BOM: String(data: data.starts(with: [0xEF, 0xBB, 0xBF]) ? data.dropFirst(3) : data, encoding: .utf8)
        case .utf16LE: String(data: data.starts(with: [0xFF, 0xFE]) ? data.dropFirst(2) : data, encoding: .utf16LittleEndian)
        case .utf16BE: String(data: data.starts(with: [0xFE, 0xFF]) ? data.dropFirst(2) : data, encoding: .utf16BigEndian)
        default: String(data: data, encoding: foundation)
        }
    }

    package enum Detection: Sendable, Equatable {
        case text(String, TextEncoding)
        case binary
    }

    /// Length of the leading part that is checked for NUL bytes to decide that a file is binary
    package static let binaryCheckLength = 8000

    private static func byteOrderMark(_ data: Data) -> TextEncoding? {
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { return .utf8BOM }
        if data.starts(with: [0xFF, 0xFE]) { return .utf16LE }
        if data.starts(with: [0xFE, 0xFF]) { return .utf16BE }
        return nil
    }

    /// Whether the leading part alone shows that the file is not text. Follows the same rule as `detect` and is used
    /// to decide before reading a whole file (search).
    /// With a BOM the answer is false even when there are NUL bytes (UTF-16): read everything and let `detect` decide
    package static func isBinary(head: Data) -> Bool {
        byteOrderMark(head) == nil && head.prefix(binaryCheckLength).contains(0)
    }

    /// Decides in this order: BOM → binary check → ISO-2022-JP → UTF-8 → EUC-JP → Shift_JIS → Latin-1.
    package static func detect(_ data: Data) -> Detection {
        if let marked = byteOrderMark(data), let s = marked.decode(data) { return .text(s, marked) }
        if data.prefix(binaryCheckLength).contains(0) { return .binary }
        // ISO-2022-JP is 7-bit, so it also reads as UTF-8. When a kanji designation escape is present, decide it first
        if looksLikeISO2022JP(data), let s = iso2022JP.decode(data) { return .text(s, .iso2022JP) }
        if let s = String(data: data, encoding: .utf8) { return .text(s, .utf8) }
        // Bytes that are invalid as EUC-JP are likely to be Shift_JIS, so try EUC first
        if let s = eucJP.decode(data) { return .text(s, .eucJP) }
        if let s = shiftJIS.decode(data) { return .text(s, .shiftJIS) }
        if let s = latin1.decode(data) { return .text(s, .latin1) }
        return .binary
    }

    /// 7-bit only, and contains a JIS X 0208 / 0212 designation (ESC $ @, ESC $ B, ESC $ ( D).
    /// A log that only has ANSI color codes (ESC [) and the like does not qualify
    private static func looksLikeISO2022JP(_ data: Data) -> Bool {
        // Without a single ESC it does not qualify (most files end here; the byte-by-byte scan below is slow)
        let hasEscape = data.withUnsafeBytes { raw in
            raw.baseAddress.map { memchr($0, 0x1B, raw.count) != nil } ?? false
        }
        guard hasEscape else { return false }
        var found = false
        var i = data.startIndex
        while i < data.endIndex {
            let b = data[i]
            if b >= 0x80 { return false }
            if b == 0x1B, i + 2 < data.endIndex, data[i + 1] == 0x24 {
                let c = data[i + 2]
                if c == 0x40 || c == 0x42 || (c == 0x28 && i + 3 < data.endIndex && data[i + 3] == 0x44) { found = true }
            }
            i += 1
        }
        return found
    }
}

/// The line ending. Text in memory is always normalized to LF and is put back into the original form on save.
package enum LineEnding: String, CaseIterable, Codable, Sendable {
    case lf, crlf, cr

    package var displayName: String {
        switch self {
        case .lf: "LF"
        case .crlf: "CRLF"
        case .cr: "CR"
        }
    }

    /// Decided by the first line break that appears
    package static func detect(_ s: String) -> LineEnding {
        var previousCR = false
        for b in s.utf8 {
            if previousCR { return b == 10 ? .crlf : .cr }
            if b == 13 { previousCR = true } else if b == 10 { return .lf }
        }
        return previousCR ? .cr : .lf
    }

    /// CRLF and CR become LF
    package static func normalize(_ s: String) -> String {
        rewritten(s, each: 13, swallowingLineFeed: true, as: [10]) ?? s
    }

    package func apply(to normalized: String) -> String {
        switch self {
        case .lf: normalized
        case .crlf: Self.rewritten(normalized, each: 10, swallowingLineFeed: false, as: [13, 10]) ?? normalized
        case .cr: Self.rewritten(normalized, each: 10, swallowingLineFeed: false, as: [13]) ?? normalized
        }
    }

    /// Writes `replacement` in place of every `byte` (together with the LF right after it when asked to).
    /// nil when the byte does not occur.
    ///
    /// Works on the UTF-8 bytes: CR and LF are never part of a longer sequence, so the result is valid UTF-8.
    /// `replacingOccurrences` looks for composed characters and steps over a line break that is followed by a
    /// combining mark; such a CR stayed in memory and such an LF was written as it was into a CRLF file. It also
    /// took 19 ms for a 2 MB CRLF file, and finding out that there is no CR took 2.7 ms.
    private static func rewritten(_ s: String, each byte: UInt8, swallowingLineFeed: Bool, as replacement: [UInt8]) -> String? {
        func rewrite(_ source: UnsafeBufferPointer<UInt8>) -> String? {
            guard let base = source.baseAddress else { return nil }
            let count = source.count
            /// Offset of the next `byte` at or after `i`, or `count`
            func next(from i: Int) -> Int {
                guard i < count, let found = memchr(base + i, Int32(byte), count - i) else { return count }
                return base.distance(to: found.assumingMemoryBound(to: UInt8.self))
            }
            let first = next(from: 0)
            guard first < count else { return nil }
            var capacity = count
            if replacement.count > 1 {
                var occurrences = 0, at = first
                while at < count { occurrences += 1; at = next(from: at + 1) }
                capacity += occurrences * (replacement.count - 1)
            }
            return String(unsafeUninitializedCapacity: capacity) { target in
                guard let out = target.baseAddress else { return 0 }
                var read = 0, written = 0, at = first
                while read < count {
                    if at > read {
                        memcpy(out + written, base + read, at - read)
                        written += at - read
                    }
                    guard at < count else { break }
                    for b in replacement { out[written] = b; written += 1 }
                    read = at + 1
                    if swallowingLineFeed, read < count, source[read] == 10 { read += 1 }
                    at = next(from: read)
                }
                return written
            }
        }
        if let result = s.utf8.withContiguousStorageIfAvailable(rewrite) { return result }
        // A string that comes from NSString (the text of the editor, the pasteboard) has no UTF-8 storage to walk.
        // Its UTF-8 is copied in one go: 2.4 ms for 2 MB, where `withUTF8` converts unit by unit and took 25 ms
        return ContiguousArray(s.utf8).withUnsafeBufferPointer(rewrite)
    }
}
