import Foundation
import Testing
import TamuCore

@Suite struct IndentationTests {
    private let swift = Language.detect(URL(fileURLWithPath: "a.swift"))

    @Test func detectsTabsAndSpaceWidths() {
        #expect(Indentation.detect("a\n\tb\n\t\tc\n", language: swift) == "\t")
        #expect(Indentation.detect("a\n  b\n    c\n  d\n", language: swift) == "  ")
        #expect(Indentation.detect("a\n    b\n        c\n", language: swift) == "    ")
        #expect(Indentation.detect("no indentation\nat all\n", language: swift) == "    ")
    }

    @Test func blankLinesAndALastLineWithoutABreakAreHandled() {
        #expect(Indentation.detect("", language: swift) == "    ")
        #expect(Indentation.detect("\n\n", language: swift) == "    ")
        #expect(Indentation.detect("a\n\n\n  b\n\n  c", language: swift) == "  ")
        #expect(Indentation.detect("a\n\tb", language: swift) == "\t")
    }

    @Test func linesPastTheLimitAreNotLookedAt() {
        // Were every line counted, the spaces would win
        let text = String(repeating: "\tx\n", count: 2001) + String(repeating: "  y\n", count: 5000)
        #expect(Indentation.detect(text, language: swift) == "\t")
    }

    @Test func languagesThatRequireTabsUseTabs() {
        #expect(Indentation.detect("    spaces\n", language: Language.detect(URL(fileURLWithPath: "main.go"))) == "\t")
        #expect(Indentation.detect("    spaces\n", language: Language.detect(URL(fileURLWithPath: "Makefile"))) == "\t")
    }

    /// The number of guides of every line of the text
    private func guides(_ source: String, unit: String, reach: Int = 200) -> [Int] {
        let text = source as NSString
        var counts: [Int] = []
        var start = 0
        while start < text.length {
            counts.append(Indentation.guideCount(in: text, lineStart: start, unit: unit, reach: reach))
            start = NSMaxRange(text.lineRange(for: NSRange(location: start, length: 0)))
        }
        return counts
    }

    @Test func aLineGetsOneGuideForEachLevelItIsIndentedBy() {
        #expect(guides("a\n    b\n        c\n    d\ne\n", unit: "    ") == [0, 1, 2, 1, 0])
        #expect(guides("a\n  b\n    c\n", unit: "  ") == [0, 1, 2])
        #expect(guides("a\n\tb\n\t\tc\n", unit: "\t") == [0, 1, 2])
        // Not a whole level: no guide for the part
        #expect(guides("a\n   b\n      c\n", unit: "    ") == [0, 0, 1])
        // A tab reaches the next stop, also after spaces; spaces in a file of tabs count four to a level
        #expect(guides("\tb\n  \tc\n    \td\n        e\n", unit: "\t") == [1, 1, 2, 2])
        #expect(guides("\tb\n", unit: "    ") == [1])
        // The white space counts, not what comes later in the line
        #expect(guides("    a    b\n", unit: "    ") == [1])
        #expect(Indentation.guideCount(in: "", lineStart: 0, unit: "    ") == 0)
    }

    @Test func aGuideRunsThroughTheEmptyLinesOfABlock() {
        // Between lines of the same depth
        #expect(guides("f {\n    a\n\n    b\n}\n", unit: "    ") == [0, 1, 1, 1, 0])
        // Where the depth changes: the block the deeper line is in goes on, the deeper one does not
        #expect(guides("f {\n    if x {\n        a\n\n    }\n}\n", unit: "    ") == [0, 1, 2, 2, 1, 0])
        #expect(guides("f {\n\n        a\n}\n", unit: "    ") == [0, 1, 2, 0])
        // A line of white space alone is an empty line, whatever it holds
        #expect(guides("    a\n  \n\t\n    b\n", unit: "    ") == [1, 1, 1, 1])
        // Before the first and after the last line with text there is no block
        #expect(guides("\n    a\n\n", unit: "    ") == [0, 1, 0])
        // CRLF as it can be in a string from outside
        #expect(guides("    a\r\n\r\n    b\r\n", unit: "    ") == [1, 1, 1])
    }

    @Test func onlySoManyLinesAreLookedAtAroundAnEmptyLine() {
        let gap = String(repeating: "\n", count: 5)
        #expect(guides("    a\n" + gap + "    b\n", unit: "    ", reach: 10) == [1, 1, 1, 1, 1, 1, 1])
        // Too far from a line with text on either side: no guide rather than a long search on every redraw.
        // (The middle one of the five reaches both.)
        #expect(guides("    a\n" + gap + "    b\n", unit: "    ", reach: 3) == [1, 0, 0, 1, 0, 0, 1])
    }

    @Test func theLaterRowsOfALineAreSetInAsFarAsTheLine() {
        func hang(_ line: String, tab: Int = 4, limit: Int = 40) -> Int {
            Indentation.hangingColumns(in: "x\n" + line as NSString, from: 2, tabWidth: tab, limit: limit)
        }
        #expect(hang("text") == 0)
        #expect(hang("    - item    more") == 4)
        #expect(hang("\t  text") == 6)
        #expect(hang("  \ttext", tab: 2) == 4)
        // No further than the limit, and white space alone counts too: it is wrapped like the rest
        #expect(hang(String(repeating: " ", count: 100) + "x", limit: 30) == 30)
        #expect(hang("\t\t\tx", limit: 10) == 10)
        #expect(hang("   ") == 3)
        #expect(hang("   \nnext") == 3)
        #expect(hang("") == 0)
    }
}
