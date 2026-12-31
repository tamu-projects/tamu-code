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
    /// Longer texts are not read: it would take too long, and too much memory
    package static let limit = 2_000_000

    package static func tokenize(_ text: String, language: Language) -> [Token] {
        var scanner = Scanner(text)
        scanner.skipInterpreterLine()
        scanner.scan(language)
        return scanner.tokens
    }

    /// The tokens, and the parts of the text that are in another language than the text around them, in the text of a JSX
    /// element or in a tag over several lines
    static func read(_ text: String, language: Language) -> (tokens: [Token], regions: [Region]) {
        var scanner = Scanner(text, collectsRegions: true)
        scanner.skipInterpreterLine()
        scanner.scan(language)
        return (scanner.tokens, scanner.regions)
    }

    struct Region {
        /// Without the marks around it
        let inner: Range<Int>
        let outer: Range<Int>
        /// nil: the text between the tags of JSX. Empty: none that has comments, as in a tag.
        let language: String?
        /// Of the language of a template, which is run before anybody reads the page (`<?php ?>`, `@if ( )`), and not of
        /// the page itself, as a script is
        let isIsland: Bool
        /// What ends it, also in a comment that ends with its line
        var close: String?
    }
}

private typealias Units = [UInt16]

private extension UInt16 {
    init(ascii character: Unicode.Scalar) { self = UInt16(character.value) }
    var isLetter: Bool { (self >= 65 && self <= 90) || (self >= 97 && self <= 122) || self >= 0x80 }
    var isDigit: Bool { self >= 48 && self <= 57 }
    var isBlank: Bool { self == 32 || self == 9 }
    var isSpace: Bool { isBlank || self == 10 || self == 13 }
    /// In lower case, for ASCII
    var lowered: UInt16 { self >= 65 && self <= 90 ? self + 32 : self }
}

/// A language definition made ready for comparing UTF-16 units
private struct Rules {
    /// What a character can begin or be a part of
    struct Class: OptionSet {
        let rawValue: UInt8
        static let word = Class(rawValue: 1), wordStart = Class(rawValue: 2), quote = Class(rawValue: 4)
        static let sigil = Class(rawValue: 8), variable = Class(rawValue: 16)
        /// Of a comment, a string with marks of its own or a heredoc
        static let mark = Class(rawValue: 32)
        static let multiline = Class(rawValue: 64)
        /// It can be the last of a word and nothing else of it
        static let ending = Class(rawValue: 128)
    }

    let language: Language
    let keywords: Set<String>, builtins: Set<String>
    /// For ASCII. Everything else is a letter.
    private(set) var classes = [Class](repeating: [], count: 128)
    let blockComments: [(open: Units, close: Units)]
    let lineComments: [Units]
    let blockStrings: [(open: Units, close: Units)]
    let heredocs: [Units]
    /// Words after `->` are members, whatever they are called
    let isPHP: Bool
    /// Slashes and exclamation marks are read by what is before them
    let isJavaScript: Bool

    init(_ language: Language) {
        self.language = language
        keywords = Set(Language.words(language.keywords))
        builtins = Set(Language.words(language.builtins))
        blockComments = ((language.blockComment.map { [$0] } ?? []) + language.moreBlockComments).map { (Units($0.open.utf16), Units($0.close.utf16)) }
        lineComments = language.lineComments.map { Units($0.utf16) }
        blockStrings = language.blockStrings.map { (Units($0.open.utf16), Units($0.close.utf16)) }
        heredocs = language.heredocs.map { Units($0.utf16) }
        isPHP = language.name == "PHP"
        isJavaScript = language.hasRegexLiterals
        for unit in 0..<UInt16(128) where unit.isLetter || unit == UInt16(ascii: "_") { add([.word, .wordStart], unit) }
        for unit in 0..<UInt16(128) where unit.isDigit { add(.word, unit) }
        for unit in language.extraIdentChars.utf16 {
            // These go on with a word and do not begin one: minus, a quote and what ends a tag or an arrow
            add(["-", "'", ">", ".", "/", "?", "!"].contains { unit == UInt16(ascii: $0) } ? .word : [.word, .wordStart], unit)
        }
        for unit in language.wordEndings.utf16 { add(.ending, unit) }
        for unit in language.stringDelimiters.utf16 { add(.quote, unit) }
        for unit in language.multilineStrings.utf16 + [UInt16(ascii: "`")] { add(.multiline, unit) }
        for unit in language.prefixSigils.utf16 { add(.sigil, unit) }
        for unit in language.variableSigils.utf16 { add(.variable, unit) }
        for unit in (blockComments.map(\.open) + lineComments + blockStrings.map(\.open) + heredocs).compactMap(\.first) { add(.mark, unit) }
    }

    private mutating func add(_ kind: Class, _ unit: UInt16) {
        if unit < 128 { classes[Int(unit)].formUnion(kind) }
    }

    @inline(__always) func kind(_ unit: UInt16) -> Class { unit < 128 ? classes[Int(unit)] : [.word, .wordStart] }
}

/// Goes through a text once and collects its tokens. What it is in the middle of is kept in arrays and not on the
/// stack: a text can nest as deep as it likes.
private struct Scanner {
    let text: Units
    private(set) var tokens: [Token] = []
    private var i = 0
    /// The islands of the markup that is being read which can also stand in its scripts and styles
    private var islands: [Language.Markup.Island] = []
    private var islandMarks: [(open: Units, close: Units, ignoresCase: Bool)] = []
    private var rules: [String: Rules] = [:]
    /// Where the closing tags of each name are, once they were asked for
    private var closings: [Units: [Int]]?
    /// The last line that has nothing but this word on it, once it was asked for
    private var lastLines: [Units: Int]?
    /// Until a template literal had no end: then the next quote ends each, or all the rest would be read for every one
    private var readsTemplates = true
    private(set) var regions: [Lexer.Region] = []
    private let collectsRegions: Bool

    init(_ string: String, collectsRegions: Bool = false) {
        text = Units(string.utf16)
        self.collectsRegions = collectsRegions
    }

    mutating func scan(_ language: Language) {
        if let markup = language.markup { scanMarkup(markup) } else { scanCode(Rules(language), to: text.count) }
    }

    private mutating func note(_ inner: Range<Int>, outer: Range<Int>? = nil, _ language: String?, isIsland: Bool = false, close: String? = nil) {
        if collectsRegions { regions.append(Lexer.Region(inner: inner, outer: outer ?? inner, language: language, isIsland: isIsland, close: close)) }
    }

    private func starts(_ mark: Units, at place: Int, before end: Int) -> Bool {
        guard place + mark.count <= end else { return false }
        for offset in 0..<mark.count where text[place + offset] != mark[offset] { return false }
        return true
    }

    /// Where the word ends that goes on at the place, with the sign some languages have at the end of names (`empty?`). One
    /// before an equals sign or a tilde belongs to that (`a!=b`, `a!~b`).
    private func wordEnd(_ rules: Rules, from place: Int, before end: Int) -> Int {
        var stop = place
        while stop < end, rules.kind(text[stop]).contains(.word) { stop += 1 }
        guard stop > 0, stop < end, rules.kind(text[stop]).contains(.ending), rules.kind(text[stop - 1]).contains(.word),
              stop + 1 == end || ![61, 126].contains(text[stop + 1]) || (stop + 2 < end && text[stop + 1] == 61 && text[stop + 2] == 61) else { return stop }
        return stop + 1
    }

    /// A letter, a digit or `_`
    private func isWord(_ place: Int, before end: Int) -> Bool {
        place < end && (text[place].isLetter || text[place].isDigit || text[place] == 95)
    }

    /// Where the mark is next, or `end`
    private func find(_ mark: Units, from start: Int, before end: Int) -> Int {
        var place = start
        while place < end, !(text[place] == mark[0] && starts(mark, at: place, before: end)) { place += 1 }
        return place
    }

    private mutating func emit(_ start: Int, _ end: Int, _ kind: TokenKind) {
        // Never before the last one: the editor finds its place among them by halving, and would go around in circles
        let start = max(start, tokens.last.map { $0.location + $0.length } ?? 0)
        if end > start { tokens.append(Token(location: start, length: end - start, kind: kind)) }
    }

    /// Emits everything up to and with the mark, or up to the end without one
    private mutating func skip(past mark: Units, from start: Int, before end: Int, _ kind: TokenKind) {
        let stop = min(find(mark, from: start, before: end) + mark.count, end)
        emit(i, stop, kind)
        i = stop
    }

    /// A comment in which others can stand, each with an end of its own. OCaml and F# read the strings in one, too (but
    /// `'"'` is a character), and `(*)` begins none.
    private mutating func skipNested(_ open: Units, _ close: Units, before end: Int) {
        var stop = i + open.count, depth = 1
        let isML = open == [40, 42]
        while stop < end, depth > 0 {
            if isML, text[stop] == 34 {
                stop += 1
                while stop < end, text[stop] != 34 { stop += text[stop] == 92 ? 2 : 1 }
                stop = min(stop + 1, end)
            } else if isML, let known = [[40, 42, 41], [39, 34, 39], [39, 92, 34, 39]].first(where: { starts($0, at: stop, before: end) }) {
                stop += known.count
            } else if starts(close, at: stop, before: end) {
                depth -= 1
                stop += close.count
            } else if starts(open, at: stop, before: end) {
                depth += 1
                stop += open.count
            } else {
                stop += 1
            }
        }
        emit(i, stop, .comment)
        i = stop
    }

    private func isLineStart(_ place: Int) -> Bool { place == 0 || text[place - 1] == 10 }

    private mutating func rules(of name: String) -> Rules {
        if let known = rules[name] { return known }
        let new = Rules(.named(name))
        rules[name] = new
        return new
    }

    /// A first line that names the program for a script (`#!/usr/bin/env node`), also where `#` is no comment. Rust's
    /// `#![allow(…)]` is not one.
    mutating func skipInterpreterLine() {
        guard starts([35, 33], at: 0, before: text.count), text.count > 2, text[2] != 91 else { return }
        i = find([10], from: 0, before: text.count)
        emit(0, i, .comment)
    }

    // MARK: - Code

    /// Where the scanner is, in code with tags in it. Code without them is in none of these.
    private enum Nest {
        case openingTag(Units, start: Int), closingTag
        /// The text of the element with this name
        case content(Units, start: Int)
        /// `{ }` in a tag or its content. How deep in braces the code around the tag is comes back afterwards.
        case code(outerDepth: Int, start: Int)
    }

    /// What is known in the middle of JSX
    private struct Tags {
        var nest: [Nest] = []
        /// How many elements of each name have not been closed
        var open: [Units: Int] = [:]
        /// The name or attribute that was read last, and how many tokens there were before it: when the tag turns out to
        /// end there, or to be none, it is read again as what it is then
        var word: (start: Int, tokens: Int)?
        /// A `=` was read, and only a value can follow
        var wantsValue = false
        var hasAttributes = false

        mutating func begin(_ next: Nest) {
            nest.append(next)
            word = nil
            wantsValue = false
            hasAttributes = false
        }
    }

    private struct Heredoc {
        let name: Units
        /// Its last line can be indented
        var isIndented = true
        /// Something can follow the name on the last line (PHP)
        var goesOn = false
    }

    /// Reads code from where the scanner is up to `end`, or up to the mark that closes it, which is left for the caller:
    /// `close`, or a `}` that nothing in the code opened.
    mutating func scanCode(_ rules: Rules, to end: Int, until close: Units? = nil, untilBrace: Bool = false) {
        let language = rules.language
        var tags = Tags()
        var depth = 0
        /// A value can stand here, not an operator: a `<` begins a tag then, and a `/` a regular expression
        var takesValue = true
        /// Nothing but white space since the line began
        var isFirst = true
        /// The next word is one for where it stands (`Language.heads`)
        var isHead = true
        /// The word before was `if`, `while` or the like: what comes after its parentheses is a statement
        var opensCondition = false
        /// For each open parenthesis, whether it is that of a condition
        var conditions: [Bool] = []
        /// Those that began on this line, in their order
        var heredocs: [Heredoc] = []

        scan: while i < end {
            let c = text[i]
            if language.readsJSX, let inner = tags.nest.last {
                switch inner {
                case .openingTag, .closingTag: scanTagPart(&tags, &depth, &takesValue, language.name, before: end); continue
                case .content: scanTagContent(&tags, &depth, &takesValue, before: end); continue
                case .code: break
                }
            }
            if c == 10 {
                i += 1
                isFirst = true
                if language.heads != .statement { isHead = true }
                for heredoc in heredocs { scanHeredoc(heredoc, before: end) }
                heredocs = []
                continue
            }
            if c.isBlank { i += 1; continue }
            if let close, c == close[0], starts(close, at: i, before: end) { return }
            if !islandMarks.isEmpty, let island = island(at: i, before: end) {
                scanIsland(island, before: end)
                continue
            }
            let kind = rules.kind(c)
            let startsLine = isFirst
            isFirst = false

            if kind.contains(.mark) {
                for (open, close) in rules.blockComments where starts(open, at: i, before: end) {
                    if open[0] == UInt16(ascii: "=") {
                        // Ruby's =begin and =end stand alone; in Perl any word after a = at the start of a line begins one
                        let after = i + open.count, isRuby = open.count > 1
                        guard isLineStart(i), isRuby ? after >= end || text[after].isSpace : isWord(after, before: end) else { continue }
                        skipLines(through: close, standsAlone: isRuby, before: end)
                        continue scan
                    }
                    // Times as a function, (*) in F#
                    if open == [40, 42], i + 2 < end, text[i + 2] == 41 { continue }
                    if language.nestsComments { skipNested(open, close, before: end) } else { skip(past: close, from: i + open.count, before: end, .comment) }
                    continue scan
                }
                for mark in rules.lineComments where starts(mark, at: i, before: end) {
                    if language.commentsStartLines, !startsLine { continue }
                    // A `#` right after an identifier character or `$` is not one; this keeps the shell's `$#` and the like
                    // from being misread
                    if mark == [35], i > 0, rules.kind(text[i - 1]).contains(.word) || text[i - 1] == 36 { break }
                    // In an assembly a # stands before numbers as well (#32), a comment has a space after it
                    if mark == [35], language.prefersBlockComment, !startsLine, i + 1 < end, !text[i + 1].isSpace { continue }
                    // PHP's #[Attribute], and the \% of LaTeX
                    if mark == [35], rules.isPHP, i + 1 < end, text[i + 1] == 91 { continue }
                    if mark == [37], i > 0, text[i - 1] == 92 { continue }
                    // One that is a word (REM) stands alone
                    if mark[mark.count - 1].isLetter, i + mark.count < end, !text[i + mark.count].isSpace { continue }
                    var stop = i
                    while stop < end, text[stop] != 10, !(close.map { starts($0, at: stop, before: end) } ?? false) { stop += 1 }
                    emit(i, stop, .comment)
                    i = stop
                    continue scan
                }
                for (open, close) in rules.blockStrings where starts(open, at: i, before: end) {
                    skip(past: close, from: i + open.count, before: end, .string)
                    takesValue = false
                    continue scan
                }
                for mark in rules.heredocs where starts(mark, at: i, before: end) {
                    guard let (name, stop) = heredocName(after: i + mark.count, rules, before: end) else { continue }
                    // Without a sign after it, it shifts or adds unless the name is on a line of its own behind
                    if mark == [60, 60], !isLineLater(name) { continue }
                    emit(i, stop, .string)
                    heredocs.append(Heredoc(name: name, isIndented: mark != [60, 60], goesOn: rules.isPHP))
                    i = stop
                    continue scan
                }
            }
            // A comment before the parentheses changes nothing
            let isCondition = opensCondition
            opensCondition = false
            if kind.contains(.quote) {
                isHead = false
                takesValue = false
                if c == 39, language.charLiterals {
                    scanCharacter(before: end)
                } else {
                    scanString(rules, before: end)
                }
                continue
            }
            // Number (not in the middle of an identifier)
            if c.isDigit, i == 0 || !rules.kind(text[i - 1]).contains(.word) {
                var stop = i + 1
                while stop < end, rules.kind(text[stop]).contains(.word) || text[stop] == 46,
                      !(text[stop] == 46 && stop + 1 < end && text[stop + 1] == 46) { stop += 1 }
                emit(i, stop, .number)
                i = stop
                isHead = false
                takesValue = false
                continue
            }
            if kind.contains(.variable), let stop = variableEnd(rules, before: end) {
                let word = String(decoding: text[i..<stop], as: UTF16.self)
                if language.colorsVariables || rules.builtins.contains(language.caseInsensitive ? word.lowercased() : word) {
                    emit(i, stop, .builtin)
                }
                i = stop
                isHead = false
                takesValue = false
                continue
            }
            // Identifier with a sigil (@attr / #directive / $var)
            if kind.contains(.sigil), i + 1 < end,
               rules.kind(text[i + 1]).contains(.wordStart) || (c == 36 && (text[i + 1] == 123 || text[i + 1].isDigit)) {
                let stop = max(wordEnd(rules, from: i + 1, before: end), i + 2)
                emit(i, stop, .keyword)
                i = stop
                isHead = false
                takesValue = false
                continue
            }
            if language.heads == .key, startsLine, c == 91 {
                var stop = i
                while stop < end, text[stop] != 10, text[stop] != 93 { stop += 1 }
                stop = min(stop + 1, end)
                emit(i, stop, .type)
                i = stop
                continue
            }
            // Identifier
            if kind.contains(.wordStart), i == 0 || !rules.kind(text[i - 1]).contains(.word) {
                scanWord(rules, isHead: isHead, takesValue: &takesValue, opensCondition: &opensCondition, before: end)
                // for await (…)
                if isCondition, !opensCondition, takesValue { opensCondition = true }
                isHead = false
                continue
            }
            if rules.isJavaScript {
                if takesValue {
                    if language.readsJSX, c == 60, let name = tagName(at: i + 1, before: end) {
                        beginTag(name, &tags, before: end)
                        continue
                    }
                    if c == 47, let stop = regexEnd(from: i, before: end) {
                        emit(i, stop, .string)
                        i = stop
                        takesValue = false
                        continue
                    }
                }
                let next = i + 1 < end ? text[i + 1] : 0
                // Before a value or after one: what can come next stays the same
                if c == 43 || c == 45, next == c { i += 2; continue }
                // TypeScript's a!
                if c == 33, !takesValue, next != 61 { i += 1; continue }
            }
            switch c {
            case UInt16(ascii: "{"):
                depth += 1
                isHead = true
                takesValue = true
            case UInt16(ascii: "}"):
                if depth == 0 {
                    if case .code(let outer, let start) = tags.nest.last {
                        note(start..<i, language.name)
                        tags.nest.removeLast()
                        depth = outer
                    } else if untilBrace {
                        return
                    }
                } else {
                    depth -= 1
                }
                isHead = true
                // A block has ended as a rule, and a statement begins. Nobody divides an object.
                takesValue = true
            case UInt16(ascii: ";"):
                isHead = true
                takesValue = true
            case UInt16(ascii: "("):
                if rules.isJavaScript { conditions.append(isCondition) }
                isHead = false
                takesValue = true
            case UInt16(ascii: ")"):
                isHead = false
                takesValue = conditions.popLast() ?? false
            case UInt16(ascii: "]"):
                isHead = false
                takesValue = false
            case UInt16(ascii: "<"), UInt16(ascii: "/"):
                // Apache's <VirtualHost> begins with a word for where it stands as well
                if language.heads != .line { isHead = false }
                takesValue = true
            default:
                isHead = false
                takesValue = true
            }
            i += 1
        }
    }

    private mutating func scanWord(_ rules: Rules, isHead: Bool, takesValue: inout Bool, opensCondition: inout Bool, before end: Int) {
        let language = rules.language
        let start = i
        i = wordEnd(rules, from: i, before: end)
        if isHead {
            switch language.heads {
            case .none: break
            case .line, .statement: return emit(start, i, .keyword)
            case .key:
                var next = i
                while next < end, text[next].isBlank { next += 1 }
                if next < end, text[next] == 61 || text[next] == 58 { return emit(start, i, .keyword) }
            }
        }
        let word = String(decoding: text[start..<i], as: UTF16.self)
        let key = language.caseInsensitive ? word.lowercased() : word
        takesValue = false
        // What follows PHP's -> is a member, also when it is called `list` or `print`
        let isMember = rules.isPHP && start > 1 && text[start - 1] == 62 && text[start - 2] == 45
        if !isMember, rules.keywords.contains(key) {
            emit(start, i, .keyword)
            // One after a dot is a name (`a.return`), not one after three
            if rules.isJavaScript, start == 0 || text[start - 1] != 46 || (start > 1 && text[start - 2] == 46) {
                takesValue = Self.beforeValues.contains(key)
                opensCondition = ["if", "while", "for", "with"].contains(key)
            }
        } else if !isMember, rules.builtins.contains(key) {
            emit(start, i, .builtin)
        } else if language.capitalizedIsType, let first = word.unicodeScalars.first, first.properties.isUppercase {
            emit(start, i, .type)
        } else {
            var next = i
            while next < end, text[next].isBlank { next += 1 }
            if next < end, text[next] == 40 { emit(start, i, .function) }
        }
    }

    /// The words of JavaScript that a value follows. Others end one, as `this`, or are names as well (`get / 2`).
    private static let beforeValues: Set<String> = ["return", "typeof", "instanceof", "in", "of", "new", "delete", "void", "throw", "case", "do", "else",
                                                    "yield", "await", "default", "extends"]

    private mutating func scanString(_ rules: Rules, before end: Int) {
        let language = rules.language
        let quote = text[i]
        let isTriple = language.tripleQuotes && i + 2 < end && text[i + 1] == quote && text[i + 2] == quote
        let isMultiline = isTriple || rules.kind(quote).contains(.multiline)
        let isTemplate = quote == 96 && rules.isJavaScript
        let close = isTemplate && readsTemplates ? templateEnd(i, before: end) : nil
        if isTemplate, close == nil { readsTemplates = false }
        var stop = i + (isTriple ? 3 : 1)
        while stop < end {
            let c = text[stop]
            if c == 92, language.backslashEscapes {
                // PHP begins behind one all the same
                stop += !islandMarks.isEmpty && stop + 1 < end && island(at: stop + 1, before: end) != nil ? 1 : 2
                continue
            }
            if !islandMarks.isEmpty, let island = island(at: stop, before: end) {
                // PHP in the quotes of a script, with quotes of its own
                emit(i, stop, .string)
                i = stop
                scanIsland(island, before: end)
                stop = i
                continue
            }
            if let close {
                if stop >= close - 1 { stop = max(stop, close); break }
            } else if isTriple {
                if c == quote, stop + 2 < end, text[stop + 1] == quote, text[stop + 2] == quote { stop += 3; break }
            } else if c == quote {
                stop += 1
                break
            }
            if c == 10, !isMultiline { break }
            stop += 1
        }
        stop = min(stop, end)
        emit(i, stop, .string)
        i = stop
    }

    /// Behind the quote that ends the template literal at the place. Others can stand in the code between its `${ }`, and a
    /// quote in the strings, comments and regular expressions there ends none. nil: it has no end.
    private mutating func templateEnd(_ start: Int, before end: Int) -> Int? {
        /// For each template literal around the place, how deep in braces its code is. nil: in its text.
        var nest: [Int?] = [nil]
        var takesValue = true
        var stop = start + 1
        while stop < end {
            let c = text[stop], next = stop + 1 < end ? text[stop + 1] : 0
            if !islandMarks.isEmpty, let island = island(at: stop, before: end) {
                stop = max(islandEnd(island, from: stop, before: end), stop + 1)
                continue
            }
            guard let depth = nest[nest.count - 1] else {
                if c == 92 {
                    stop += !islandMarks.isEmpty && stop + 1 < end && island(at: stop + 1, before: end) != nil ? 1 : 2
                } else if c == 96 {
                    stop += 1
                    nest.removeLast()
                    if nest.isEmpty { return stop }
                    takesValue = false
                } else if c == 36, next == 123 {
                    nest[nest.count - 1] = 0
                    takesValue = true
                    stop += 2
                } else {
                    stop += 1
                }
                continue
            }
            if c == 47, next == 47 { stop = find([10], from: stop, before: end); continue }
            if c == 47, next == 42 { stop = find([42, 47], from: stop + 2, before: end) + 2; continue }
            if c == 47, takesValue, let after = regexEnd(from: stop, before: end) { stop = after; takesValue = false; continue }
            switch c {
            case 96: nest.append(nil)
            case 34, 39:
                stop += 1
                while stop < end, text[stop] != c, text[stop] != 10 { stop += text[stop] == 92 ? 2 : 1 }
            case 123: nest[nest.count - 1] = depth + 1
            case 125: nest[nest.count - 1] = depth == 0 ? nil : depth - 1
            default: break
            }
            if !c.isSpace { takesValue = !(c.isLetter || c.isDigit || [34, 36, 39, 41, 93, 95, 125].contains(c)) }
            stop += 1
        }
        return nil
    }

    /// `'a'`, `'\n'` or `'\u{1F600}'`; any other `'` is passed over
    private mutating func scanCharacter(before end: Int) {
        var stop = i + 1
        if stop < end, text[stop] == 92 {
            stop += 2
            while stop < min(i + 12, end), text[stop] != 39, text[stop] != 10 { stop += 1 }
        } else {
            // Two units for a character outside the basic plane
            stop += stop < end && UTF16.isLeadSurrogate(text[stop]) ? 2 : 1
        }
        guard stop < end, text[stop] == 39 else { i += 1; return }
        emit(i, stop + 1, .string)
        i = stop + 1
    }

    /// The end of a variable (`$name`, `%{NAME}`, `${name}`) that begins here
    private func variableEnd(_ rules: Rules, before end: Int) -> Int? {
        var stop = i + 1
        guard stop < end else { return nil }
        if text[stop] == 123, rules.language.colorsVariables {
            while stop < end, text[stop] != 125, text[stop] != 10 { stop += 1 }
            return min(stop + 1, end)
        }
        guard rules.kind(text[stop]).contains(.wordStart) || (rules.language.colorsVariables && text[stop].isDigit) else { return nil }
        while stop < end, rules.kind(text[stop]).contains(.word) { stop += 1 }
        return stop
    }

    /// The name a heredoc ends with, with or without quotes, and where the text after it goes on
    private func heredocName(after start: Int, _ rules: Rules, before end: Int) -> (name: Units, end: Int)? {
        var place = start
        while rules.isPHP, place < end, text[place].isBlank { place += 1 }
        var quote: UInt16?
        if place < end, text[place] == 39 || text[place] == 34 {
            quote = text[place]
            place += 1
        }
        let first = place
        while place < end, text[place].isLetter || text[place].isDigit || text[place] == 95 { place += 1 }
        guard place > first, !text[first].isDigit else { return nil }
        let name = Units(text[first..<place])
        if let quote {
            guard place < end, text[place] == quote else { return nil }
            place += 1
        }
        return (name, place)
    }

    /// The lines up to and with the one that has the name
    private mutating func scanHeredoc(_ heredoc: Heredoc, before end: Int) {
        let start = i
        while i < end {
            while heredoc.isIndented, i < end, text[i].isBlank { i += 1 }
            let after = i + heredoc.name.count
            if starts(heredoc.name, at: i, before: end),
               heredoc.goesOn ? !isWord(after, before: end) : after == end || text[after] == 10 || text[after] == 13 {
                i = after
                break
            }
            i = min(find([10], from: i, before: end) + 1, end)
        }
        emit(start, i, .string)
    }

    /// Whether a line behind has nothing but the word on it
    private mutating func isLineLater(_ word: Units) -> Bool {
        let lines = lastLines ?? {
            var found: [Units: Int] = [:]
            var start = 0
            while start < text.count {
                let stop = find([10], from: start, before: text.count)
                var last = start
                while isWord(last, before: stop) { last += 1 }
                if last > start, last == stop || (last + 1 == stop && text[last] == 13) { found[Units(text[start..<last])] = start }
                start = stop + 1
            }
            lastLines = found
            return found
        }()
        return lines[word].map { $0 > i } ?? false
    }

    /// A comment from here to the line that begins with the mark, and to the end of that line
    private mutating func skipLines(through mark: Units, standsAlone: Bool, before end: Int) {
        func ends(_ place: Int) -> Bool { standsAlone ? place >= end || text[place].isSpace : !isWord(place, before: end) }
        var line = find([10], from: i, before: end)
        while line < end, !(starts(mark, at: line + 1, before: end) && ends(line + 1 + mark.count)) {
            line = find([10], from: line + 1, before: end)
        }
        let stop = line < end ? find([10], from: line + 1, before: end) : end
        emit(i, stop, .comment)
        i = stop
    }

    // MARK: - Tags in code (JSX)

    /// A component (`<Button>`, `<Menu.Item>`) or an element (`<div>`)
    private static func tagKind(_ name: Units) -> TokenKind { name.first.map { $0 >= 65 && $0 <= 90 } ?? false ? .type : .keyword }

    /// The name of the tag whose `<` is right before, empty for `<>`. nil when it is something else: a comparison, or
    /// the parameters of a generic function (`<T,>`, `<T extends X>`).
    private func tagName(at start: Int, before end: Int) -> Units? {
        guard start < end else { return nil }
        if text[start] == 62 { return [] }
        guard text[start].isLetter else { return nil }
        let stop = tagNameEnd(start, before: end)
        guard stop < end, text[stop].isSpace || text[stop] == 47 || text[stop] == 62 else { return nil }
        var next = stop
        while next < end, text[next].isSpace { next += 1 }
        if starts(Units("extends ".utf16), at: next, before: end) || (next < end && text[next] == 44) { return nil }
        return Units(text[start..<stop])
    }

    private func tagNameEnd(_ start: Int, before end: Int) -> Int {
        var stop = start
        while stop < end, text[stop].isLetter || text[stop].isDigit || [45, 46, 58, 95].contains(text[stop]) { stop += 1 }
        return stop
    }

    private mutating func beginTag(_ name: Units, _ tags: inout Tags, before end: Int) {
        i += 1
        tags.begin(.openingTag(name, start: i))
        tags.word = (i, tokens.count)
        emit(i, i + name.count, Self.tagKind(name))
        i += name.count
    }

    /// Whether the element is closed behind, by a tag that no open element of the same name needs. One that is not (it
    /// is still being written, or it was none) has no content: otherwise all that follows would be taken for its text.
    private mutating func isClosedLater(_ name: Units, besides open: Int, before end: Int) -> Bool {
        let places = (closings ?? findClosings())[name] ?? []
        // The first one behind, and the first that is outside
        func first(from place: Int) -> Int {
            var low = 0, high = places.count
            while low < high {
                let middle = (low + high) / 2
                if places[middle] < place { low = middle + 1 } else { high = middle }
            }
            return low
        }
        return first(from: end) - first(from: i) > open
    }

    private mutating func findClosings() -> [Units: [Int]] {
        var all: [Range<Int>] = []
        var place = 0
        while place + 1 < text.count {
            guard text[place] == 60, text[place + 1] == 47 else { place += 1; continue }
            let stop = tagNameEnd(place + 2, before: text.count)
            all.append((place + 2)..<stop)
            place = stop
        }
        // As large as it gets from the start: growing would hash every name again, however long
        var found = [Units: [Int]](minimumCapacity: all.count)
        for name in all { found[Units(text[name]), default: []].append(name.lowerBound - 2) }
        closings = found
        return found
    }

    /// Whether `<T>(…)` that ends here is the head of a function (`<T>(x: T) => T`) and not an element with a text in
    /// parentheses. Not looked for further than such a head is long.
    private func isGeneric(_ name: Units, before end: Int) -> Bool {
        let end = min(end, i + 1000)
        var place = i
        while place < end {
            if text[place].isSpace { place += 1
            } else if starts([47, 42], at: place, before: end) { place = find([42, 47], from: place + 2, before: end) + 2
            } else if starts([47, 47], at: place, before: end) { place = find([10], from: place, before: end)
            } else { break }
        }
        guard place < end, text[place] == 40, let first = name.first, first >= 65, first <= 90 else { return false }
        var depth = 0
        while place < end {
            if text[place] == 40 { depth += 1 }
            if text[place] == 41 { depth -= 1 }
            place += 1
            if depth == 0 { break }
        }
        while place < end, text[place].isSpace { place += 1 }
        return depth == 0 && place < end && (text[place] == 58 || starts([61, 62], at: place, before: end))
    }

    /// A line that begins like a statement (`const a`, `if (`), where only attributes could stand (`if={a}`)
    private func isStatement(before end: Int) -> Bool {
        var line = i
        while line > 0, text[line - 1].isBlank { line -= 1 }
        guard line > 0, text[line - 1] == 10 else { return false }
        var stop = i
        while isWord(stop, before: end) { stop += 1 }
        guard stop < end, Self.statements.contains(Units(text[i..<stop])) else { return false }
        let hasSpace = text[stop].isBlank, isAsync = text[i] == 97
        while stop < end, text[stop].isBlank { stop += 1 }
        // `async` is an attribute of scripts, too
        if isAsync { return starts(Units("function".utf16), at: stop, before: end) }
        return stop < end && (text[stop] == 40 || (hasSpace && (text[stop].isLetter || [34, 36, 39, 91, 95, 123].contains(text[stop]))))
    }

    private static let statements = Set(["const", "let", "var", "function", "return", "import", "export", "class", "if", "for", "while",
                                         "switch", "throw", "try", "async", "interface", "type", "enum"].map { Units($0.utf16) })

    /// One attribute, value or end of a tag. What cannot stand in a tag ends it: its `>` is not written yet, or it was
    /// a comparison.
    private mutating func scanTagPart(_ tags: inout Tags, _ depth: inout Int, _ takesValue: inout Bool, _ language: String, before end: Int) {
        let c = text[i]
        if c.isSpace { i += 1; return }
        guard case .openingTag(let name, let start) = tags.nest.last else {
            // A closing tag has a name and nothing else. It ends the content it stands in as well.
            if c == 62 { i += 1 }
            tags.nest.removeLast()
            if case .content(let name, let start) = tags.nest.last {
                note(start..<(text[..<i].lastIndex(of: 60) ?? i), nil)
                tags.nest.removeLast()
                // Without the names of closed ones the table stays as small as the nesting is deep
                let left = (tags.open[name] ?? 1) - 1
                tags.open[name] = left > 0 ? left : nil
            }
            takesValue = false
            return
        }
        let next = i + 1 < end ? text[i + 1] : 0
        switch c {
        case UInt16(ascii: ">") where !tags.wantsValue:
            note(start..<i, language)
            i += 1
            tags.nest.removeLast()
            takesValue = false
            if !tags.hasAttributes, isGeneric(name, before: end) {
                takesValue = true
            } else if isClosedLater(name, besides: tags.open[name] ?? 0, before: end) {
                tags.nest.append(.content(name, start: i))
                tags.open[name, default: 0] += 1
            }
        case UInt16(ascii: "/") where next == 62:
            note(start..<i, language)
            i += 2
            tags.nest.removeLast()
            takesValue = false
        case UInt16(ascii: "/") where next == 42:
            skip(past: [42, 47], from: i + 2, before: end, .comment)
        case UInt16(ascii: "/") where next == 47:
            let stop = find([10], from: i, before: end)
            emit(i, stop, .comment)
            i = stop
        case UInt16(ascii: "{"):
            tags.hasAttributes = true
            i += 1
            tags.word = nil
            tags.wantsValue = false
            tags.nest.append(.code(outerDepth: depth, start: i))
            depth = 0
            takesValue = true
        case 34 where tags.wantsValue, 39 where tags.wantsValue:
            skip(past: [c], from: i + 1, before: end, .string)
            tags.word = nil
            tags.wantsValue = false
        case UInt16(ascii: "=") where tags.hasAttributes && tags.word != nil && !tags.wantsValue:
            i += 1
            tags.wantsValue = true
        case _ where !tags.wantsValue && (c.isLetter || c == 95 || c == 36) && !isStatement(before: end):
            let stop = tagNameEnd(i + 1, before: end)
            tags.word = (i, tokens.count)
            tags.hasAttributes = true
            emit(i, stop, .builtin)
            i = stop
        default:
            // Not back over a line: what the last line ended with belongs to the tag
            if let word = tags.word, !(tokens.last?.kind == .comment), !text[word.start..<i].contains(10) {
                tokens.removeLast(tokens.count - word.tokens)
                i = word.start
            }
            tags.nest.removeLast()
            tags.word = nil
            tags.wantsValue = false
            takesValue = true
        }
    }

    /// The text between two tags, up to the next tag or `{`
    private mutating func scanTagContent(_ tags: inout Tags, _ depth: inout Int, _ takesValue: inout Bool, before end: Int) {
        while i < end, text[i] != 60, text[i] != 123 { i += 1 }
        guard i < end else { return }
        if text[i] == 123 {
            i += 1
            tags.nest.append(.code(outerDepth: depth, start: i))
            depth = 0
            takesValue = true
        } else if i + 1 < end, text[i + 1] == 47 {
            let stop = tagNameEnd(i + 2, before: end)
            emit(i + 2, stop, Self.tagKind(Units(text[(i + 2)..<stop])))
            i = stop
            tags.begin(.closingTag)
        } else {
            beginTag(Units(text[(i + 1)..<tagNameEnd(i + 1, before: end)]), &tags, before: end)
        }
    }

    /// The end of a regular expression that begins here, on the same line. Not looked for further than any is long: each
    /// slash of a line of a megabyte would go through all of it.
    private func regexEnd(from start: Int, before end: Int) -> Int? {
        let end = min(end, start + 1000)
        var stop = start + 1
        var isInClass = false
        while stop < end, text[stop] != 10 {
            switch text[stop] {
            case 92: stop += 1
            case 91: isInClass = true
            case 93: isInClass = false
            case 47 where !isInClass:
                stop += 1
                while stop < end, text[stop].isLetter { stop += 1 }
                return stop
            default: break
            }
            stop += 1
        }
        return nil
    }

    // MARK: - Markup

    private static let commentStart = Units("<!--".utf16), commentEnd = Units("-->".utf16)
    private static let dataStart = Units("<![CDATA[".utf16), dataEnd = Units("]]>".utf16)
    private static let matter = Units("---".utf16)

    /// Reads tags, and the other languages that stand in them and between them
    private mutating func scanMarkup(_ markup: Language.Markup) {
        let end = text.count
        let all = markup.islands
        let marks = all.map { (open: Units($0.open.utf16), close: Units($0.close.utf16), ignoresCase: $0.ignoresCase) }
        islands = all
        islandMarks = marks
        if let language = markup.frontMatter, starts(Self.matter, at: 0, before: end) {
            emit(0, 3, .comment)
            i = 3
            let close = Units("\n---".utf16)
            let stop = find(close, from: i, before: end)
            islandMarks = []
            scanCode(rules(of: language), to: stop)
            islandMarks = marks
            note(3..<stop, outer: 0..<min(stop + 4, end), language)
            i = min(stop + 1, end)
            let after = min(i + 3, end)
            emit(i, after, .comment)
            i = after
        }
        while i < end {
            let c = text[i]
            if let island = island(at: i, before: end) {
                scanIsland(island, before: end)
            } else if c == 60 {
                if starts(Self.commentStart, at: i, before: end) {
                    scanMarkupText(from: i + 4, to: Self.commentEnd, before: end, .comment)
                } else if starts(Self.dataStart, at: i, before: end) {
                    scanMarkupText(from: i + 9, to: Self.dataEnd, before: end, .string)
                } else {
                    scanMarkupTag(markup, before: end)
                }
            } else if c == 123, let language = markup.braces {
                scanBraces(language, before: end)
            } else if c == 64, let language = markup.directives, i == 0 || !(text[i - 1].isLetter || text[i - 1].isDigit || text[i - 1] == 64) {
                scanDirective(language, before: end)
            } else {
                i += 1
            }
        }
    }

    /// A comment of the page or a part without tags, up to and with the mark. The code of a template runs in both.
    private mutating func scanMarkupText(from place: Int, to mark: Units, before end: Int, _ kind: TokenKind) {
        var start = i
        i = min(place, end)
        while i < end, !starts(mark, at: i, before: end) {
            if let island = island(at: i, before: end), islands[island].inCode {
                emit(start, i, kind)
                scanIsland(island, before: end)
                start = i
            } else {
                i += 1
            }
        }
        i = min(i + mark.count, end)
        emit(start, i, kind)
    }

    /// The island whose mark is here
    private func island(at place: Int, before end: Int) -> Int? {
        let c = text[place]
        return islandMarks.firstIndex { mark in
            guard c == mark.open[0] else { return false }
            guard mark.ignoresCase, place + mark.open.count <= end else {
                return starts(mark.open, at: place, before: end)
                    && (c != 64 || !mark.open[mark.open.count - 1].isLetter || isDirective(place, mark.open.count, before: end))
            }
            return zip(mark.open, text[place...]).allSatisfy { $0 == $1.lowered }
        }
    }

    /// Whether a word of Blade (`@php`) is one: not in `me@php.net`, `@@php` or `@phpunit`, and not with parentheses, with
    /// which it needs no other word at its end
    private func isDirective(_ place: Int, _ length: Int, before end: Int) -> Bool {
        if place > 0, text[place - 1] == 64 || isWord(place - 1, before: end) { return false }
        var after = place + length
        guard !isWord(after, before: end) else { return false }
        while after < end, text[after].isBlank { after += 1 }
        return after == end || text[after] != 40
    }

    private mutating func scanIsland(_ index: Int, before end: Int) {
        let island = islands[index], (open, close, _) = islandMarks[index], start = i
        guard let language = island.language else {
            skip(past: close, from: i + open.count, before: end, .comment)
            return
        }
        emit(i, i + open.count - (open[open.count - 1].isSpace ? 1 : 0), .keyword)
        i += open.count
        // No island in an island
        let marks = islandMarks
        islandMarks = []
        if island.readsToEnd {
            scanCode(rules(of: language), to: end, until: close)
        } else {
            scanCode(rules(of: language), to: find(close, from: i, before: end))
        }
        islandMarks = marks
        let stop = min(i + close.count, end)
        note((start + open.count)..<i, outer: start..<stop, language, isIsland: island.inCode, close: island.close)
        emit(i, stop, .keyword)
        i = stop
    }

    /// Where the island ends whose mark is at the place. It has to be read for that: the end does not count in its strings.
    private mutating func islandEnd(_ index: Int, from place: Int, before end: Int) -> Int {
        let start = i, count = tokens.count, known = regions.count
        i = place
        scanIsland(index, before: end)
        defer { i = start }
        tokens.removeLast(tokens.count - count)
        regions.removeLast(regions.count - known)
        return i
    }

    /// `{ }` with an expression in it. In Svelte a word with a sign before it can come first (`{#if`, `{/each`).
    private mutating func scanBraces(_ language: String, before end: Int) {
        let start = i
        i += 1
        if i + 1 < end, [35, 47, 58, 64].contains(text[i]), text[i + 1].isLetter {
            let stop = tagNameEnd(i + 1, before: end)
            emit(i, stop, .keyword)
            i = stop
        }
        let first = i
        scanCode(rules(of: language), to: end, untilBrace: true)
        // Where the language has islands (EEx), these are some as well
        note(first..<i, outer: start..<min(i + 1, end), language, isIsland: !islands.isEmpty)
        i = min(i + 1, end)
    }

    /// `@name`, and what it is given in parentheses
    private mutating func scanDirective(_ language: String, before end: Int) {
        var stop = i + 1
        while stop < end, text[stop].isLetter { stop += 1 }
        guard stop > i + 1 else { i += 1; return }
        let start = i
        emit(i, stop, .keyword)
        i = stop
        while stop < end, text[stop].isBlank { stop += 1 }
        guard stop < end, text[stop] == 40 else { return }
        i = stop + 1
        let first = i
        // The end is where the parentheses are even again, strings aside
        var depth = 1, quote: UInt16?
        stop = i
        while stop < end {
            let c = text[stop]
            if let open = quote {
                if c == 92 { stop += 1 } else if c == open { quote = nil }
            } else if c == 34 || c == 39 {
                quote = c
            } else if c == 40 {
                depth += 1
            } else if c == 41 {
                depth -= 1
                if depth == 0 { break }
            }
            stop += 1
        }
        stop = min(stop, end)
        let marks = islandMarks
        islandMarks = []
        scanCode(rules(of: language), to: stop)
        islandMarks = marks
        note(first..<stop, outer: start..<min(stop + 1, end), language, isIsland: true)
        i = stop
    }

    /// From a `<` to behind the `>`; for a script or a style to behind its content
    private mutating func scanMarkupTag(_ markup: Language.Markup, before end: Int) {
        var start = i + 1
        while start < end, [33, 47, 63].contains(text[start]) { start += 1 } // <!DOCTYPE, </a, <?xml
        guard start < end, text[start].isLetter || text[start] == 58 else { i += 1; return }
        let isOpening = start == i + 1, begin = i
        let stop = tagNameEnd(start, before: end)
        let name = String(decoding: text[start..<stop], as: UTF16.self).lowercased()
        emit(start, stop, .keyword)
        i = stop
        var attribute = "", kind = ""
        while i < end, text[i] != 62 {
            let c = text[i]
            if let island = island(at: i, before: end) {
                scanIsland(island, before: end)
            } else if c == 34 || c == 39 {
                let value = scanAttributeValue(until: c, before: end)
                if ["lang", "type"].contains(attribute) { kind = value.lowercased() }
            } else if c == 123, let language = markup.braces {
                scanBraces(language, before: end)
            } else if c == 60 {
                // The tag was not finished
                return
            } else if c.isSpace || [47, 61, 63].contains(c) {
                i += 1
            } else {
                let start = i
                while i < end, !text[i].isSpace, ![34, 39, 47, 60, 61, 62, 63, 123].contains(text[i]) { i += 1 }
                // A character that is none of an attribute
                if i == start { i += 1; continue }
                let isValue = start > 0 && text[start - 1] == 61
                if !isValue { attribute = String(decoding: text[start..<i], as: UTF16.self).lowercased() }
                emit(start, i, isValue ? .string : .builtin)
            }
        }
        let isEmpty = i > 0 && i < end && text[i - 1] == 47
        if collectsRegions, text[begin..<i].contains(10) { note((begin + 1)..<i, outer: begin..<min(i + 1, end), "") }
        i = min(i + 1, end)
        guard isOpening, !isEmpty, markup.hasScripts, let language = Self.language(in: name, kind) else { return }
        let all = islandMarks
        let inCode = zip(islands, islandMarks).filter(\.0.inCode)
        let allIslands = islands
        islands = inCode.map(\.0)
        islandMarks = inCode.map(\.1)
        // What an unfinished template literal in another script was has no meaning in this one
        readsTemplates = true
        let first = i
        var close = i
        while close < end, !(text[close] == 60 && isClosing(name, at: close, before: end)) {
            // What looks like the closing tag in an island is none
            if let island = island(at: close, before: end) {
                close = max(islandEnd(island, from: close, before: end), close + 1)
            } else {
                close += 1
            }
        }
        if language.isEmpty { i = close } else { scanCode(rules(of: language), to: close) }
        note(first..<close, language)
        islands = allIslands
        islandMarks = all
    }

    private func isClosing(_ name: String, at place: Int, before end: Int) -> Bool {
        let after = place + 2 + name.utf16.count
        guard after <= end, text[place + 1] == 47, after == end || text[after].isSpace || [47, 62].contains(text[after]) else { return false }
        return zip(name.utf16, text[(place + 2)...]).allSatisfy { $0 == $1.lowered }
    }

    /// The language of what is in the element. Empty: what is in it is text of no known language. nil: tags.
    private static func language(in name: String, _ kind: String) -> String? {
        switch name {
        case "script":
            switch kind {
            case "", "module", "text/javascript", "application/javascript", "js", "javascript": "JavaScript"
            case "ts", "typescript", "text/typescript": "TypeScript"
            case "tsx": "TSX"
            case "jsx", "text/babel": "JSX"
            case _ where kind.contains("json") || kind == "importmap" || kind == "speculationrules": "JSON"
            default: ""
            }
        case "style":
            switch kind {
            case "scss", "sass", "text/scss": "SCSS"
            case "less", "text/less": "Less"
            case "stylus", "styl": "Stylus"
            default: "CSS"
            }
        // A Vue template in Pug
        case "template" where kind == "pug" || kind == "jade": "Pug"
        default: nil
        }
    }

    /// A value in quotes, with the islands in it. Answers what it is.
    private mutating func scanAttributeValue(until quote: UInt16, before end: Int) -> String {
        let first = i + 1
        var start = i
        i += 1
        while i < end, text[i] != quote {
            if let island = island(at: i, before: end) {
                emit(start, i, .string)
                scanIsland(island, before: end)
                start = i
            } else {
                i += 1
            }
        }
        let last = i
        i = min(i + 1, end)
        emit(start, i, .string)
        return String(decoding: text[min(first, last)..<last], as: UTF16.self)
    }
}
