import Foundation
import Testing
import TamuCore

@Suite struct RecordSplitterTests {
    /// Wherever the chunk boundaries fall, the records are the same as when everything is passed at once
    @Test func chunkBoundariesDoNotChangeRecords() {
        var rng = SystemRandomNumberGenerator()
        let alphabet: [UInt8] = [0, 10, 10, 0, 65, 66, 0xE3]
        for separator in [UInt8(0), 10] {
            for _ in 0..<400 {
                let bytes = (0..<Int.random(in: 0...60, using: &rng)).map { _ in alphabet.randomElement(using: &rng)! }
                let pieces = bytes.split(separator: separator, omittingEmptySubsequences: false).map(Array.init)
                var splitter = RecordSplitter(separator: separator)
                var got: [[UInt8]] = []
                var pos = 0
                while pos < bytes.count {
                    let n = Int.random(in: 1...7, using: &rng)
                    let chunk = Data(bytes[pos..<min(pos + n, bytes.count)])
                    #expect(splitter.append(chunk) { got.append(Array($0)); return true })
                    pos += n
                }
                #expect(got == Array(pieces.dropLast()))
                #expect(Array(splitter.remainder) == pieces.last ?? [])
                if got != Array(pieces.dropLast()) { return }
            }
        }
    }

    @Test func stopsWhenTheCallerHasEnough() {
        var splitter = RecordSplitter(separator: 10)
        var got: [String] = []
        let more = splitter.append(Data("a\nb\nc\n".utf8)) { got.append(String(decoding: $0, as: UTF8.self)); return got.count < 2 }
        #expect(!more)
        #expect(got == ["a", "b"])
    }

    /// A long line without a newline is not rescanned from the start for every chunk (rescanning takes time quadratic in its length)
    @Test func longRecordIsScannedOnce() {
        let chunk = Data(repeating: 65, count: 16_384)
        let chunks = 4096 // 64 MiB. An implementation that rescans from the start would scan 128 GiB
        var splitter = RecordSplitter(separator: 10)
        let clock = ContinuousClock()
        var records = 0
        let elapsed = clock.measure {
            for _ in 0..<chunks { _ = splitter.append(chunk) { _ in records += 1; return true } }
            _ = splitter.append(Data([10])) { rec in records += 1; return rec.count == chunk.count * chunks }
        }
        #expect(records == 1)
        #expect(elapsed < .seconds(5))
    }
}
