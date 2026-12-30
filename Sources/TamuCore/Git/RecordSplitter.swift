import Foundation

/// Cuts bytes that arrive in chunks into records ended by a terminator byte.
/// The records do not depend on where the chunk boundaries fall.
package struct RecordSplitter {
    private let separator: UInt8
    private var buffer = Data()
    /// The first `scanned` bytes of `buffer` are known to contain no terminator.
    /// A long record without a terminator is not rescanned from the start every time a chunk arrives
    /// (rescanning takes time quadratic in its length).
    private var scanned = 0

    package init(separator: UInt8) { self.separator = separator }

    /// The rest whose terminator has not arrived yet.
    package var remainder: Data { buffer }

    /// Adds a chunk and hands over the completed records in order.
    /// Stops there and returns false as soon as `onRecord` returns false.
    package mutating func append(_ chunk: Data, onRecord: (Data) -> Bool) -> Bool {
        buffer.append(chunk)
        var start = 0
        while let end = index(of: separator, from: max(start, scanned)) {
            if !onRecord(buffer.subdata(in: start..<end)) { return false }
            start = end + 1
            scanned = start
        }
        // Compact only after handing over a record (a chunk that completed nothing must not copy the rest again)
        if start > 0 { buffer = buffer.subdata(in: start..<buffer.count) }
        scanned = buffer.count
        return true
    }

    private func index(of byte: UInt8, from: Int) -> Int? {
        buffer.withUnsafeBytes { raw -> Int? in
            guard from < raw.count, let base = raw.baseAddress,
                  let found = memchr(base + from, Int32(byte), raw.count - from) else { return nil }
            return base.distance(to: UnsafeRawPointer(found))
        }
    }
}
