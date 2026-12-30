import Foundation

package enum TokenKind: UInt8, Sendable {
    case keyword, builtin, type, function, string, number, comment
}

package struct Token: Sendable, Equatable {
    package let location: Int   // UTF-16 offset (so that it maps directly onto NSRange)
    package let length: Int
    package let kind: TokenKind
    package var range: NSRange { NSRange(location: location, length: length) }
}

/// A single-pass lexer that uses no regular expressions. It cuts out tokens by following the `Language` table.
/// It is a pure function, so it may be called in the background.
package enum Lexer {
    package static func tokenize(_ text: String, language: Language) -> [Token] {
        let s = Array(text.utf16)
        let n = s.count
        var tokens: [Token] = []
        var i = 0

        let lineComments = language.lineComments.map { Array($0.utf16) }
        let block = language.blockComment.map { (Array($0.open.utf16), Array($0.close.utf16)) }
        let delims = Set(language.stringDelimiters.compactMap { $0.utf16.first })
        let extraIdent = Set(language.extraIdentChars.compactMap { $0.utf16.first })
        let sigils = Set(language.prefixSigils.compactMap { $0.utf16.first })
        let newline: UInt16 = 10, backslash: UInt16 = 92

        func starts(_ p: [UInt16], at k: Int) -> Bool {
            guard k + p.count <= n else { return false }
            for j in 0..<p.count where s[k + j] != p[j] { return false }
            return true
        }
        func isLetter(_ c: UInt16) -> Bool { (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c >= 0x80 }
        func isDigit(_ c: UInt16) -> Bool { c >= 48 && c <= 57 }
        func isIdentStart(_ c: UInt16) -> Bool { isLetter(c) || c == 95 || (c != 45 && extraIdent.contains(c)) }
        func isIdent(_ c: UInt16) -> Bool { isLetter(c) || isDigit(c) || extraIdent.contains(c) }
        func emit(_ start: Int, _ end: Int, _ kind: TokenKind) {
            if end > start { tokens.append(Token(location: start, length: end - start, kind: kind)) }
        }

        scan: while i < n {
            let c = s[i]

            // Block comment
            if let (open, close) = block, starts(open, at: i) {
                var j = i + open.count
                while j < n && !starts(close, at: j) { j += 1 }
                j = min(n, j + close.count)
                emit(i, j, .comment); i = j; continue
            }
            // Line comment (a `#` right after an identifier character or `$` is not one;
            // this keeps the shell's `$#` and the like from being misread)
            for p in lineComments where starts(p, at: i) {
                if p == [35], i > 0, isIdent(s[i - 1]) || s[i - 1] == 36 { break }
                var j = i
                while j < n && s[j] != newline { j += 1 }
                emit(i, j, .comment); i = j; continue scan
            }
            // String
            if delims.contains(c) {
                let triple = language.tripleQuotes && i + 2 < n && s[i + 1] == c && s[i + 2] == c
                var j = i + (triple ? 3 : 1)
                let multiline = triple || c == 96 // a backtick starts a template string
                while j < n {
                    let d = s[j]
                    if d == backslash { j += 2; continue }
                    if triple {
                        if d == c && j + 2 < n && s[j + 1] == c && s[j + 2] == c { j += 3; break }
                    } else if d == c { j += 1; break }
                    if d == newline && !multiline { break }
                    j += 1
                }
                j = min(j, n)
                emit(i, j, .string); i = j; continue
            }
            // Number (not in the middle of an identifier)
            if isDigit(c) && (i == 0 || !isIdent(s[i - 1])) {
                var j = i + 1
                while j < n && (isIdent(s[j]) || s[j] == 46) && !(s[j] == 46 && j + 1 < n && s[j + 1] == 46) { j += 1 }
                emit(i, j, .number); i = j; continue
            }
            // Identifier with a sigil (@attr / #directive / $var)
            if sigils.contains(c), i + 1 < n, isIdentStart(s[i + 1]) || (c == 36 && (s[i + 1] == 123 || isDigit(s[i + 1]))) {
                var j = i + 1
                while j < n && isIdent(s[j]) { j += 1 }
                emit(i, max(j, i + 2), .keyword); i = max(j, i + 2); continue
            }
            // Identifier
            if isIdentStart(c) && (i == 0 || !isIdent(s[i - 1])) {
                var j = i + 1
                while j < n && isIdent(s[j]) { j += 1 }
                let word = String(utf16CodeUnits: Array(s[i..<j]), count: j - i)
                let key = language.caseInsensitive ? word.lowercased() : word
                if language.keywords.contains(key) {
                    emit(i, j, .keyword)
                } else if language.builtins.contains(key) {
                    emit(i, j, .builtin)
                } else if language.capitalizedIsType, let f = word.unicodeScalars.first, f.properties.isUppercase {
                    emit(i, j, .type)
                } else {
                    var k = j
                    while k < n && (s[k] == 32 || s[k] == 9) { k += 1 }
                    if k < n && s[k] == 40 /* ( */ { emit(i, j, .function) }
                }
                i = j; continue
            }
            i += 1
        }
        return tokens
    }
}
