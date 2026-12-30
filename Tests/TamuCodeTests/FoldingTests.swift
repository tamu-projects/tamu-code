import Foundation
import Testing
import TamuCore

@Suite struct FoldRegionsTests {
    /// The regions as "header-last", counted from zero
    private func regions(_ text: String, tab: Int = 4, markdown: Bool = false) -> [String] {
        FoldRegions(text as NSString, lines: LineIndex(text as NSString), tabWidth: tab, isMarkdown: markdown)
            .all.map { "\($0.header)-\($0.last)" }
    }

    @Test func aLineFoldsWhatIsIndentedDeeperUnderIt() {
        #expect(regions("func a() {\n    b\n    c\n}\nd\n") == ["0-2"])
        #expect(regions("def f():\n    if x:\n        a\n    b\n\nc\n") == ["0-3", "1-2"])
        #expect(regions("a:\n\tb:\n\t\tc\nd:\n\te\n") == ["0-2", "1-2", "3-4"])
        // The steps need not be even
        #expect(regions("a\n        b\n    c\nd\n") == ["0-2"])
        // The whole of the text, with no line break at its end
        #expect(regions("a\n  b\n  c") == ["0-2"])
        #expect(regions("a\nb\nc\n").isEmpty)
        #expect(regions("").isEmpty)
    }

    @Test func emptyLinesBelongToABlockOnlyInItsMiddle() {
        #expect(regions("a\n    b\n\n  \n    c\n\n\nd\n") == ["0-4"])
        #expect(regions("a\n\n    b\n") == ["0-2"])
        #expect(regions("    \n\n    a\n") == [])
        #expect(regions("a\n    b\n\n\n") == ["0-1"])
    }

    @Test func aHeadingFoldsItsSection() {
        let text = """
        # One

        text
        - item
            - deeper

        ## Two
        text

        # Three
        #not a heading
        ####### nor this
        ##
        end
        """
        #expect(regions(text, markdown: true) == ["0-7", "3-4", "6-7", "9-13", "12-13"])
        // Anywhere else a # is a comment
        #expect(regions(text) == ["3-4"])
        // Nothing under it
        #expect(regions("# One\n# Two\n\n", markdown: true).isEmpty)
    }

    @Test func whatLooksLikeAHeadingInABlockOfCodeIsNone() {
        #expect(regions("# A\n```sh\n# b\nc\n```\n# D\ne\n", markdown: true) == ["0-4", "5-6"])
        // The mark that ends it is like the one that began it, at least as long, with nothing after it
        #expect(regions("# A\n````\n```\n~~~\n```` x\n# b\n````\n# D\ne\n", markdown: true) == ["0-6", "7-8"])
        // Never ended: code to the end of the text
        #expect(regions("# A\n~~~\n# b\nc\n", markdown: true) == ["0-3"])
        #expect(regions("# A\n```not` a fence\n# B\nc\n", markdown: true) == ["0-1", "2-3"])
        // After a tab it is code, however few columns a tab takes in this file
        #expect(regions("# A\n  item\n\tz# nope\nbody\n# C\n", tab: 2, markdown: true) == ["0-3"])
        #expect(regions("# A\n\t# B\nbody\n", tab: 2, markdown: true) == ["0-2"])
        #expect(regions("# A\n   # B\nbody\n", tab: 2, markdown: true) == ["1-2"])
    }

    @Test func theSmallestRegionAroundALineIsFound() throws {
        let text = "a\n    b\n        c\n    d\n\ne\n" as NSString
        let found = FoldRegions(text, lines: LineIndex(text), tabWidth: 4, isMarkdown: false)
        #expect(found.region(under: 0)?.last == 3)
        #expect(found.region(under: 1)?.last == 2)
        #expect(found.region(under: 2) == nil)
        #expect(found.innermost(around: 0) == nil)
        #expect(found.innermost(around: 1)?.header == 0)
        #expect(found.innermost(around: 2)?.header == 1)
        #expect(found.innermost(around: 3)?.header == 0)
        #expect(found.innermost(around: 4) == nil)
        #expect(found.innermost(around: 5) == nil)
    }
}

@Suite struct FoldsTests {
    /// A text and what is folded in it, edited the way the document does it
    private final class Folded {
        let text: NSMutableString
        var lines: LineIndex
        var folds = Folds()

        init(_ source: String, folded headers: [Int]) {
            text = NSMutableString(string: source)
            lines = LineIndex(text)
            let regions = FoldRegions(text, lines: lines, tabWidth: 4, isMarkdown: false)
            folds.fold(headers.compactMap { regions.region(under: $0) }.map { Folds.Fold($0, lines: lines, length: text.length) })
        }

        /// Each hidden part as text
        var hidden: [String] { folds.hidden.map { text.substring(with: $0) } }

        func replace(_ range: NSRange, with new: String) -> Bool {
            text.replaceCharacters(in: range, with: new)
            let edited = NSRange(location: range.location, length: new.utf16.count)
            let delta = edited.length - range.length
            lines.update(text, editedRange: edited, changeInLength: delta)
            return folds.update(text, editedRange: edited, changeInLength: delta, lines: lines)
        }

        func replace(_ old: String, with new: String) -> Bool { replace(text.range(of: old), with: new) }
    }

    private let source = "zero\nhead {\n    one\n    two\n}\nnext\n    three\nend\n"

    @Test func whatIsHiddenAreWholeLinesUnderTheHeader() {
        let folded = Folded(source, folded: [1, 5])
        #expect(folded.hidden == ["    one\n    two\n", "    three\n"])
        #expect(folded.folds.fold(under: 5)?.hidden == folded.folds.hidden[0])
        #expect(folded.folds.fold(under: 0) == nil)
        let one = folded.text.range(of: "one").location
        #expect(folded.folds.hiddenRange(at: one) == folded.folds.hidden[0])
        #expect(folded.folds.hiddenRange(at: folded.folds.hidden[0].location - 1) == nil)
        #expect(folded.folds.hiddenRange(at: NSMaxRange(folded.folds.hidden[0])) == nil)
        // To the end of a text without a line break there
        #expect(Folded("a\n    b\n    c", folded: [0]).hidden == ["    b\n    c"])
        folded.folds.unfold { $0.header == 5 }
        #expect(folded.hidden == ["    three\n"])
        // Folding what is folded changes nothing
        let same = folded.folds
        folded.folds.fold(same.all)
        #expect(folded.folds == same)
    }

    @Test func aFoldInsideAnotherIsStillThereWhenTheOuterOneIsOpened() {
        let folded = Folded("a\n    b\n        c\n    d\ne\n", folded: [0, 1])
        #expect(folded.hidden == ["    b\n        c\n    d\n"])
        folded.folds.unfold { $0.header == 0 }
        #expect(folded.hidden == ["        c\n"])
    }

    @Test func foldsMoveWithTheTextAroundThem() {
        let folded = Folded(source, folded: [1, 5])
        let hidden = folded.hidden
        #expect(!folded.replace("zero", with: "a longer line\nand another"))
        #expect(!folded.replace("head", with: "the head")) // in the header, on its line
        #expect(!folded.replace("}\n", with: "")) // the line below
        #expect(!folded.replace("end", with: "the end"))
        #expect(folded.hidden == hidden)
        // Whole lines above, and the header's own line pushed down or joined with the one above
        let header = folded.text.range(of: "the head").location
        #expect(!folded.replace(NSRange(location: header, length: 0), with: "new\n"))
        #expect(!folded.replace(NSRange(location: header, length: 0), with: "\n"))
        #expect(!folded.replace("\nthe head", with: "the head"))
        #expect(folded.hidden == hidden)
        #expect(folded.folds.all.map { folded.text.substring(with: folded.text.lineRange(for: NSRange(location: $0.header, length: 0))) }
            == ["newthe head {\n", "next\n"])
        #expect(folded.folds.all.allSatisfy { $0.header == 0 || folded.text.character(at: $0.header - 1) == 10 })
    }

    @Test func whatAnEditReachesIsOpen() {
        // In the hidden lines, in the line break before them, and the header broken in two
        for (old, new) in [("one", "1"), ("    one", "x    one"), ("{\n", "{"), ("head {", "head\n{"), ("head", "a\nb")] {
            let folded = Folded(source, folded: [1, 5])
            #expect(folded.replace(old, with: new), "\(old)")
            #expect(folded.hidden == ["    three\n"], "\(old)")
        }
        // From the line below into the hidden ones: its first character, deleted backward
        var folded = Folded(source, folded: [1])
        #expect(folded.replace("two\n}", with: "two}"))
        #expect(folded.folds.isEmpty)
        // A text put in the place of all
        folded = Folded(source, folded: [1, 5])
        #expect(folded.replace(NSRange(location: 0, length: folded.text.length), with: "other"))
        #expect(folded.folds.isEmpty)
    }

    /// Hidden to the end of the text, where the last line has no line break: what comes after it is on that line
    @Test func whatIsAddedToTheLastLineOpensIt() {
        for (added, isOpened) in [("XY", true), ("\n", true), ("\nc", true), ("", false)] {
            let folded = Folded("a\n    b\n        c", folded: [0, 1])
            let end = NSRange(location: folded.text.length, length: 0)
            #expect(folded.folds.reached(byReplacing: end, with: added).count == (isOpened ? 2 : 0), "\(added)")
            #expect(folded.replace(end, with: added) == isOpened)
            #expect(folded.folds.isEmpty == isOpened)
        }
        // With a line break it is another line
        let folded = Folded("a\n    b\n", folded: [0])
        #expect(!folded.replace(NSRange(location: folded.text.length, length: 0), with: "    c"))
        #expect(folded.hidden == ["    b\n"])
    }

    /// Whatever is edited, a fold that is left hides the lines it hid, under a line that begins where one does;
    /// and those an edit opens are the ones that were announced before it
    @Test func hiddenLinesAreNeverOtherLines() {
        var random = SplitMix(state: 7)
        let pieces = ["", "x", "\n", "a\nb", "\n\n", "    y\n", "日本"]
        for round in 0..<300 {
            // Every other time without a line break at the end
            let folded = Folded(source + "last\n    a\n        b\n    c" + (round % 2 == 0 ? "\n" : ""), folded: [1, 5, 8, 9])
            for _ in 0..<6 {
                let start = Int(random.next() % UInt64(folded.text.length + 1))
                let length = min(Int(random.next() % 8), folded.text.length - start)
                let new = pieces[Int(random.next() % UInt64(pieces.count))]
                let range = NSRange(location: start, length: length)
                let before = folded.folds.all.map { folded.text.substring(with: $0.hidden) }
                let kept = zip(folded.folds.all, before).filter { !folded.folds.reached(byReplacing: range, with: new).contains($0.0) }
                let opened = folded.replace(range, with: new)
                let after = folded.folds.all
                #expect(after.map { folded.text.substring(with: $0.hidden) } == kept.map(\.1), "round \(round)")
                #expect(opened == (kept.count < before.count))
                for fold in after {
                    #expect(folded.lines.starts.contains(fold.header) && folded.lines.starts.contains(fold.hidden.location))
                    #expect(folded.lines.line(at: fold.hidden.location) == folded.lines.line(at: fold.header) + 1)
                    let end = NSMaxRange(fold.hidden)
                    #expect(end == folded.text.length || folded.lines.starts.contains(end))
                }
            }
        }
    }

    @Test func theDifferenceOfTwoTextsIsTheMiddle() {
        func difference(_ old: String, _ new: String) -> [Int] {
            let found = Folds.difference(from: old as NSString, to: new as NSString)
            return [found.range.location, found.range.length, found.delta]
        }
        #expect(difference("abcdef", "abXYef") == [2, 2, 0])
        #expect(difference("abc", "abc") == [3, 0, 0])
        #expect(difference("aaa", "aaaa") == [3, 1, 1])
        #expect(difference("aaaa", "aa") == [2, 0, -2])
        #expect(difference("", "ab") == [0, 2, 2])
        #expect(difference("ab", "") == [0, 0, -2])
        // Longer than what is compared at once
        let long = String(repeating: "0123456789", count: 2000)
        #expect(difference(long + "a" + long, long + "bcd" + long) == [20_000, 3, 2])
    }
}

/// Random numbers that are the same in every run
struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
