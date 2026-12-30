import Foundation
import Testing
import TamuCore

@Suite struct TextEncodingTests {
    @Test func detectsJapaneseEncodings() {
        let s = "日本語のテキスト"
        #expect(TextEncoding.detect(s.data(using: .shiftJIS)!) == .text(s, .shiftJIS))
        #expect(TextEncoding.detect(s.data(using: .japaneseEUC)!) == .text(s, .eucJP))
        #expect(TextEncoding.detect(Data(s.utf8)) == .text(s, .utf8))
        #expect(TextEncoding.detect(TextEncoding.utf8BOM.encode(s)!) == .text(s, .utf8BOM))
        #expect(TextEncoding.detect(Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x01])) == .binary)
    }

    @Test func detectsISO2022JPBeforeUTF8() {
        let data = TextEncoding.iso2022JP.encode("日本語のテキスト\n")!
        #expect(TextEncoding.detect(data) == .text("日本語のテキスト\n", .iso2022JP))
    }

    @Test func ansiColoredLogStaysUTF8() {
        let s = "\u{1B}[31merror\u{1B}[0m ok\n"
        #expect(TextEncoding.detect(Data(s.utf8)) == .text(s, .utf8))
    }

    /// Files in each encoding, with ASCII and non-ASCII mixed, are read as the intended encoding
    @Test func mixedContentIsDetectedAsIntended() {
        func encoded(_ s: String, _ e: TextEncoding) -> Data { e.encode(s)! }
        func detected(_ data: Data) -> TextEncoding? {
            guard case .text(_, let e) = TextEncoding.detect(data) else { return nil }
            return e
        }
        // A byte sequence that is detected as Latin-1 (ß is the single byte 0xDF)
        let latin = Data([0x53, 0x74, 0x72, 0x61, 0xDF, 0x65, 0x20, 0x64, 0xE9, 0x6A, 0xE0, 0x20, 0x61, 0x62, 0x63, 0x64, 0x0A])
        // ISO-2022-JP. The second line has a character set designation (ESC ( B) between "ab" and "cd"
        let jis = Data([0x1B, 0x24, 0x42, 0x46, 0x7C, 0x4B, 0x5C, 0x1B, 0x28, 0x42, 0x0A,
                        0x61, 0x62, 0x1B, 0x28, 0x42, 0x63, 0x64, 0x0A])
        #expect(detected(latin) == .latin1)
        #expect(detected(jis) == .iso2022JP)
        #expect(detected(encoded("日本語 Strasse abcd\n", .iso2022JP)) == .iso2022JP)
        #expect(detected(encoded("日本語 abcd\nテスト Strasse\n", .shiftJIS)) == .shiftJIS)
        #expect(detected(encoded("日本語 abcd Strasse\n", .eucJP)) == .eucJP)
        #expect(detected(encoded("abcd Straße\n", .utf16LE)) == .utf16LE)
        #expect(detected(encoded("x\nabcd Straße\n", .utf16BE)) == .utf16BE)
        #expect(detected(encoded("日本語", .utf16LE)) == .utf16LE) // UTF-16 without a single NUL byte
        #expect(detected(encoded("abcd Straße\n", .utf8BOM)) == .utf8BOM)
    }
}

@Suite struct LineEndingTests {
    @Test func detectNormalizeAndApply() {
        #expect(LineEnding.detect("a\r\nb") == .crlf)
        #expect(LineEnding.detect("a\rb") == .cr)
        #expect(LineEnding.detect("ab") == .lf)
        #expect(LineEnding.normalize("a\r\nb\rc\n") == "a\nb\nc\n")
        #expect(LineEnding.crlf.apply(to: "a\nb") == "a\r\nb")
    }

    // Compared as bytes: `==` on strings is canonical equivalence
    private func bytes(_ s: String) -> [UInt8] { Array(s.utf8) }

    @Test func everyCarriageReturnBecomesOneLineFeed() {
        #expect(bytes(LineEnding.normalize("")) == [])
        #expect(bytes(LineEnding.normalize("日本語\n")) == bytes("日本語\n"))
        #expect(bytes(LineEnding.normalize("\r")) == bytes("\n"))
        #expect(bytes(LineEnding.normalize("\r\n")) == bytes("\n"))
        #expect(bytes(LineEnding.normalize("a\r")) == bytes("a\n"))
        #expect(bytes(LineEnding.normalize("\r\r\n\n\r")) == bytes("\n\n\n\n"))
        #expect(bytes(LineEnding.normalize("é\r\n日本\r語\r\n")) == bytes("é\n日本\n語\n"))
    }

    @Test func everyLineFeedIsWrittenInTheFormOfTheFile() {
        #expect(bytes(LineEnding.lf.apply(to: "a\n\nb\n")) == bytes("a\n\nb\n"))
        #expect(bytes(LineEnding.crlf.apply(to: "")) == [])
        #expect(bytes(LineEnding.crlf.apply(to: "no break")) == bytes("no break"))
        #expect(bytes(LineEnding.crlf.apply(to: "\n\n日本\n")) == bytes("\r\n\r\n日本\r\n"))
        #expect(bytes(LineEnding.cr.apply(to: "\n\n日本\n")) == bytes("\r\r日本\r"))
    }

    /// The text of the editor is an NSString: it has no UTF-8 storage and takes another way through the conversion
    @Test func textThatComesFromNSStringIsConvertedTheSameWay() {
        let native = "é\r\n日本\r語😀\r\n"
        let bridged = NSString(string: native) as String
        #expect(bridged.utf8.withContiguousStorageIfAvailable { _ in true } == nil)
        #expect(bytes(LineEnding.normalize(bridged)) == bytes("é\n日本\n語😀\n"))
        let normalized = NSString(string: "é\n日本\n語😀\n") as String
        #expect(bytes(LineEnding.normalize(normalized)) == bytes("é\n日本\n語😀\n"))
        #expect(bytes(LineEnding.crlf.apply(to: normalized)) == bytes("é\r\n日本\r\n語😀\r\n"))
        #expect(bytes(LineEnding.cr.apply(to: normalized)) == bytes("é\r日本\r語😀\r"))
    }

    /// A search that works on composed characters takes a line break and the combining mark after it for one
    /// character and steps over it. A CRLF file with such a line gained a line on load and lost a CR on save.
    @Test func aLineBreakBeforeACombiningMarkIsConvertedLikeAnyOther() {
        for mark in ["\u{0301}", "\u{3099}", "\u{FE0F}"] {
            #expect(bytes(LineEnding.normalize("a\r\(mark)b")) == bytes("a\n\(mark)b"))
            #expect(bytes(LineEnding.normalize("a\r\n\(mark)b")) == bytes("a\n\(mark)b"))
            #expect(bytes(LineEnding.crlf.apply(to: "a\n\(mark)b")) == bytes("a\r\n\(mark)b"))
            #expect(bytes(LineEnding.cr.apply(to: "a\n\(mark)b")) == bytes("a\r\(mark)b"))
            for (ending, text) in [(LineEnding.crlf, "a\r\n\(mark)b\r\n"), (.cr, "a\r\(mark)b\r")] {
                #expect(bytes(ending.apply(to: LineEnding.normalize(text))) == bytes(text))
            }
        }
    }
}
