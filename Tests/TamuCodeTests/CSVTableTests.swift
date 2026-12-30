import Foundation
import Testing
import TamuCore

@Suite struct CSVTableTests {
    @Test func firstLineIsTheHeaderAndTheRestAreRows() {
        let table = CSVTable("name,qty\napple,3\npear,10\n")
        #expect(table.header == ["name", "qty"])
        #expect(table.rows == [["apple", "3"], ["pear", "10"]])
        #expect(table.columnCount == 2)
        #expect(!table.truncated)
    }

    @Test func quotedFieldsKeepCommasLineBreaksAndQuotes() {
        let table = CSVTable("a,b\n\"x, y\",\"line 1\nline 2\"\n\"say \"\"hi\"\"\",\"\"\n")
        #expect(table.rows == [["x, y", "line 1\nline 2"], ["say \"hi\"", ""]])
    }

    @Test func lastLineNeedNotEndWithALineBreak() {
        #expect(CSVTable("a,b\n1,2").rows == [["1", "2"]])
        #expect(CSVTable("a,b").header == ["a", "b"])
        #expect(CSVTable("a,b").rows.isEmpty)
    }

    @Test func emptyFieldsAreCellsAndEmptyLinesAreNot() {
        let table = CSVTable("a,b,c\n\n,,\n1,,3\n\n\"\"\n")
        #expect(table.rows == [["", "", ""], ["1", "", "3"], [""]])
    }

    @Test func rowsMayHaveDifferentLengths() {
        let table = CSVTable("a,b\n1\n1,2,3,4\n")
        #expect(table.rows == [["1"], ["1", "2", "3", "4"]])
        #expect(table.columnCount == 4)
    }

    /// The text of a document is LF only, but a quoted field or a pasted table may carry other line breaks
    @Test func carriageReturnsEndALineToo() {
        #expect(CSVTable("a,b\r\n1,2\r\n\r\n3,4\r5,6").rows == [["1", "2"], ["3", "4"], ["5", "6"]])
        #expect(CSVTable("a\n\"x\r\ny\"\n").rows == [["x\r\ny"]])
    }

    @Test func whatDoesNotFitTheRulesIsTakenAsItStands() {
        // A quote inside an unquoted field, text after a closing quote, a quote that never closes
        #expect(CSVTable("a\n5\" disk\n").rows == [["5\" disk"]])
        #expect(CSVTable("a\n\"x\"y,z\n").rows == [["xy", "z"]])
        #expect(CSVTable("a\n\"open,1\n2").rows == [["open,1\n2"]])
    }

    @Test func nonASCIITextSurvives() {
        let table = CSVTable("名前,数\n林檎,３\n\"é,ü\",🙂\n")
        #expect(table.header == ["名前", "数"])
        #expect(table.rows == [["林檎", "３"], ["é,ü", "🙂"]])
    }

    @Test func anEmptyTextIsAnEmptyTable() {
        let table = CSVTable("")
        #expect(table.header.isEmpty)
        #expect(table.rows.isEmpty)
        #expect(table.columnCount == 0)
        #expect(!table.truncated)
    }

    @Test func rowsBeyondTheLimitAreLeftOutAndSaidSo() {
        let text = "n\n" + (1...10).map(String.init).joined(separator: "\n") + "\n"
        let cut = CSVTable(text, maxRows: 4)
        #expect(cut.rows == [["1"], ["2"], ["3"], ["4"]])
        #expect(cut.truncated)

        // Exactly at the limit nothing is left out, with or without a line break at the end
        #expect(!CSVTable(text, maxRows: 10).truncated)
        #expect(!CSVTable(text + "\n\n", maxRows: 10).truncated)
        #expect(CSVTable(text, maxRows: 10).rows.count == 10)
    }

    @Test func cellsBeyondTheColumnLimitAreLeftOutAndSaidSo() {
        let cut = CSVTable("a,b,c,d\n1,2,3,4\n", maxColumns: 3)
        #expect(cut.header == ["a", "b", "c"])
        #expect(cut.rows == [["1", "2", "3"]])
        #expect(cut.columnCount == 3)
        #expect(cut.truncated)
        #expect(!CSVTable("a,b,c\n1,2,3\n", maxColumns: 3).truncated)
    }

    /// The text of a document comes out of a text storage, which holds UTF-16
    @Test func textThatIsNotUTF8InsideParsesTheSame() {
        let bridged = NSMutableString(string: "名前,数\n\"x, y\",1\n") as String
        #expect(CSVTable(bridged) == CSVTable("名前,数\n\"x, y\",1\n"))
    }
}
