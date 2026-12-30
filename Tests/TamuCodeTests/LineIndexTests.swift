import Foundation
import Testing
import TamuCore

@Suite struct LineIndexTests {
    @Test func startsOfEveryLine() {
        #expect(LineIndex("" as NSString).starts == [0])
        #expect(LineIndex("abc" as NSString).starts == [0])
        #expect(LineIndex("a\nbc\n" as NSString).starts == [0, 2, 5]) // the empty last line counts
        #expect(LineIndex("\n\n" as NSString).starts == [0, 1, 2])
        #expect(LineIndex().starts == [0])
    }

    @Test func lineAtOffset() {
        let index = LineIndex("ab\ncd\n" as NSString)
        #expect([0, 1, 2, 3, 5, 6, 99].map(index.line(at:)) == [0, 0, 0, 1, 1, 2, 2])
    }

    private func edit(_ text: NSMutableString, _ index: inout LineIndex, _ range: NSRange, _ replacement: String) {
        text.replaceCharacters(in: range, with: replacement)
        let delta = (replacement as NSString).length - range.length
        index.update(text, editedRange: NSRange(location: range.location, length: (replacement as NSString).length),
                     changeInLength: delta)
    }

    /// The incremental update must always agree with a full scan
    @Test func randomEditsMatchAFullScan() {
        var generator = SystemRandomNumberGenerator()
        let pieces = ["a", "bc", "\n", "\n\n", "x\ny", "", "long line without a break", "é\n", "😀"]
        for _ in 0..<50 {
            let text = NSMutableString(string: "start\nof\nthe\ntext")
            var index = LineIndex(text)
            for _ in 0..<60 {
                let location = Int.random(in: 0...text.length, using: &generator)
                let length = Int.random(in: 0...min(8, text.length - location), using: &generator)
                edit(text, &index, NSRange(location: location, length: length), pieces.randomElement(using: &generator)!)
                #expect(index == LineIndex(text))
            }
        }
    }

    /// The text storage may report a wider range than what was typed (it fixes attributes by paragraph)
    @Test func widerEditedRangeGivesTheSameResult() {
        let text = NSMutableString(string: "one\ntwo\nthree\n")
        var index = LineIndex(text)
        text.replaceCharacters(in: NSRange(location: 5, length: 0), with: "\n")
        index.update(text, editedRange: NSRange(location: 4, length: 5), changeInLength: 1)
        #expect(index == LineIndex(text))
    }
}
