import Foundation

/// What makes lines of a file a comment: a mark before each of them, or two around them
package struct CommentMarks: Equatable, Sendable {
    package var line: String?
    package var open: String?
    package var close: String?
    /// Whether the lines are comments already. nil: as they look, which is wrong for `/// a` and for a `# a` in a string.
    package var isOn: Bool?

    package init(line: String? = nil, block: (open: String, close: String)? = nil) {
        self.line = line
        open = block?.open
        close = block?.close
    }

    /// Whether a line begins with the mark, white space aside. One that is a word (REM in batch files) has to stand
    /// alone: REMOVE begins with it and is none.
    package static func begins(_ line: some StringProtocol, with mark: String) -> Bool {
        let text = line.drop { $0 == " " || $0 == "\t" }
        guard text.hasPrefix(mark) else { return false }
        guard mark.last?.isLetter == true, let next = text.dropFirst(mark.count).first else { return true }
        return next.isWhitespace
    }

    /// Whether the text is one comment between the marks, and not two with something between them. ERB's `<%#= a %>` is
    /// left alone: without its marks it would be a text.
    func isOne(_ text: String) -> Bool {
        guard let open, let close, text.count >= open.count + close.count, text.hasPrefix(open), text.hasSuffix(close) else { return false }
        let inner = text.dropFirst(open.count).dropLast(close.count)
        return inner.range(of: close) == nil && !(open == "<%#" && ["=", "-"].contains(inner.first))
    }

    /// What toggling makes of whole lines: comments of them, or what they were before when all of them are some
    package func toggled(_ text: String) -> (text: String, adds: Bool) {
        func isBlank(_ character: Character) -> Bool { character == " " || character == "\t" }
        func indentation(_ line: String) -> Int { line.prefix(while: isBlank).count }
        guard let line else {
            guard let open, let close else { return (text, false) }
            let indent = text.prefix(indentation(text)), rest = text.dropFirst(indent.count)
            let behind = rest.suffix(rest.reversed().prefix(while: isBlank).count), trimmed = String(rest.dropLast(behind.count))
            // Nothing but the marks is ever taken away
            if isOn == true, trimmed.count < open.count + close.count || !trimmed.hasPrefix(open) || !trimmed.hasSuffix(close) { return (text, false) }
            guard isOn ?? isOne(trimmed) else { return ("\(indent)\(open) \(rest) \(close)", true) }
            var inner = trimmed.dropFirst(open.count).dropLast(close.count)
            if inner.hasPrefix(" ") { inner.removeFirst() }
            if inner.hasSuffix(" ") { inner.removeLast() }
            return ("\(indent)\(inner)\(behind)", false)
        }
        let lines = text.components(separatedBy: "\n")
        let filled = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard let least = filled.map(indentation).min() else { return (text, false) }
        if isOn ?? filled.allSatisfy({ Self.begins($0, with: line) }) {
            return (lines.map { text in
                guard Self.begins(text, with: line) else { return text }
                let indent = text.prefix(indentation(text)), rest = text.dropFirst(indent.count + line.count)
                return String(indent + (rest.hasPrefix(" ") ? rest.dropFirst() : rest))
            }.joined(separator: "\n"), false)
        }
        return (lines.map { text in
            text.trimmingCharacters(in: .whitespaces).isEmpty ? text : "\(text.prefix(least))\(line) \(text.dropFirst(least))"
        }.joined(separator: "\n"), true)
    }
}

extension Language {
    /// The marks that make a comment of the whole lines at `range`, or take one away. nil when none would keep all of it
    /// from running, or when they would change what the rest of the text is.
    ///
    /// Three things decide. Where the lines are (in a script, in PHP, in the text of JSX) says which marks to try. Whether
    /// code of a template is among them is told by their text alone: it runs whatever the page around it takes it for. And
    /// then the text is read again with the marks in it: only that tells for all languages that the lines are not in the
    /// middle of a string or a comment, and do not begin or end one. Where strings are not read exactly (`hasExactStrings`)
    /// only comments count: one misread quote would refuse all lines behind it.
    package func commentMarks(for range: NSRange, in text: String) -> CommentMarks? {
        guard text.utf16.count <= Lexer.limit else { return hasPlaces ? nil : marks }
        let (tokens, regions) = Lexer.read(text, language: self)
        let all = text as NSString, lines = all.substring(with: range)
        let found = readsJSX || markup != nil ? marks(at: range, in: Array(text.utf16), regions) : marks
        // Comments already. In JSX the mark in front of an attribute can have ended the tag, and another place is found then.
        for var marks in [readsJSX ? self.marks : nil, found].compactMap({ $0 }) where areComments(lines, at: range.location, by: marks, tokens) {
            marks.isOn = true
            return holds(marks, for: lines, at: range, of: all, tokens) ? marks : nil
        }
        guard var found else { return nil }
        found.isOn = false
        return holds(found, for: lines, at: range, of: all, tokens) ? found : nil
    }

    /// Which marks do depends on where the lines are, and that is not known without reading the text
    private var hasPlaces: Bool { readsJSX || markup?.hasScripts ?? false }

    private func isText(_ token: Token) -> Bool { token.kind == .comment || (token.kind == .string && hasExactStrings) }

    /// Whether the lines are comments by these marks, from where they stand
    private func areComments(_ lines: String, at start: Int, by marks: CommentMarks, _ tokens: [Token]) -> Bool {
        var place = start, index = 0
        /// Whether a comment begins right there. Not known in what may be a misread string: then the space counts that this
        /// app writes behind a mark.
        func isComment(_ place: Int, _ hasSpace: Bool) -> Bool {
            while index < tokens.count, NSMaxRange(tokens[index].range) <= place { index += 1 }
            guard index < tokens.count, tokens[index].location <= place, tokens[index].kind == .comment else { return hasSpace && !hasExactStrings }
            return tokens[index].location == place
        }
        for part in marks.line == nil ? [lines] : lines.components(separatedBy: "\n") {
            let content = part.trimmingCharacters(in: .whitespaces), first = place + part.prefix { $0 == " " || $0 == "\t" }.utf16.count
            place += part.utf16.count + 1
            guard let line = marks.line else {
                guard isComment(first + (marks.open == "{/*" ? 1 : 0), true) else { return false }
                // One with others in it is one as well, where they are counted
                if marks.isOne(content) { return true }
                guard nestsComments, let open = marks.open, let close = marks.close, content.hasPrefix(open), content.hasSuffix(close) else { return false }
                return index < tokens.count && tokens[index].kind == .comment && tokens[index].location == first && tokens[index].length >= content.utf16.count
            }
            if content.isEmpty { continue }
            let next = content.dropFirst(line.count).first
            guard CommentMarks.begins(content, with: line), isComment(first, next?.isWhitespace ?? true) else { return false }
            // Lua's `--[[`, a comment that is read by tools (`///`, `//!`), and the first line of a script
            if ([blockComment].compactMap { $0 } + moreBlockComments).contains(where: { $0.open.hasPrefix(line) && content.hasPrefix($0.open) })
                || (line.count == 2 && (next == line.last || next == "!")) || (first == 0 && content.hasPrefix("#!")) { return false }
        }
        return true
    }

    /// Whether the marks do what they should, put there or taken away: the text is read again as it would be then. The
    /// lines are comments with them, and strings and comments outside of the lines are what they were.
    private func holds(_ marks: CommentMarks, for lines: String, at range: NSRange, of all: NSString, _ before: [Token]) -> Bool {
        let (new, adds) = marks.toggled(lines)
        guard new != lines else { return true }
        let end = NSMaxRange(range), length = new.utf16.count, shift = length - range.length
        // No line begins with that but in a string. The first one tells that the lines begin in one; to take the sign from
        // any would change it.
        if ["Ruby", "Crystal", "Elixir", "CoffeeScript"].contains(name),
           (adds ? [lines.trimmingCharacters(in: .whitespacesAndNewlines)] : lines.components(separatedBy: "\n")).contains(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("#{") }) { return false }
        // In C the comment goes on in the next line
        if marks.line == "//", ["C", "C++", "Objective-C"].contains(name), lines.hasSuffix("\\") { return false }
        if adds {
            // The first mark that ends a comment ends this one
            if marks.line == nil, let close = marks.close, lines.contains(close), !nestsComments { return false }
            // Nothing could take them away again
            if hasPlaces || (marks.line == nil && nestsComments), all.length + shift > Lexer.limit { return false }
        }
        let after = Lexer.tokenize(all.replacingCharacters(in: range, with: new), language: self)
        /// Something goes on over the first or the last line
        func isCut(_ tokens: [Token], _ start: Int, _ end: Int) -> Bool {
            tokens.contains { isText($0) && (($0.location < start && NSMaxRange($0.range) > start) || ($0.location < end && NSMaxRange($0.range) > end)) }
        }
        if isCut(before, range.location, end) || isCut(after, range.location, range.location + length) { return false }
        if adds, !areCovered(new, at: range.location, by: marks, after) { return false }
        // A heredoc without its first line would be code. Not asked where tags are read in code: there the line that opens
        // an element can be taken out, and back in, before the one that closes it.
        if !hasExactStrings || readsJSX || markup?.braces == "TSX" { return true }
        let old = before.lazy.filter { isText($0) && ($0.location < range.location || $0.location >= end) }
            .map { Token(location: $0.location < range.location ? $0.location : $0.location + shift, length: $0.length, kind: $0.kind) }
        return old.elementsEqual(after.lazy.filter { isText($0) && ($0.location < range.location || $0.location >= end + shift) })
    }

    /// Whether each line is one comment from its mark on, or all of them are one between two marks
    private func areCovered(_ lines: String, at start: Int, by marks: CommentMarks, _ tokens: [Token]) -> Bool {
        // Those of JSX stand in braces
        let brace = marks.open == "{/*" ? 1 : 0
        var place = start, index = 0
        for part in marks.line == nil ? [lines] : lines.components(separatedBy: "\n") {
            let content = part.trimmingCharacters(in: .whitespacesAndNewlines), first = place + part.prefix { $0 == " " || $0 == "\t" }.utf16.count + brace
            place += part.utf16.count + 1
            if content.isEmpty { continue }
            while index < tokens.count, NSMaxRange(tokens[index].range) <= first { index += 1 }
            if index < tokens.count, tokens[index].location <= first, tokens[index].kind == .comment {
                guard tokens[index].location == first, tokens[index].length >= content.utf16.count - 2 * brace else { return false }
            } else if hasExactStrings {
                return false
            }
        }
        return true
    }

    private func marks(at range: NSRange, in units: [UInt16], _ regions: [Lexer.Region]) -> CommentMarks? {
        // From the first character that is none of white space to the last. Without any, the place counts.
        let all = range.location..<NSMaxRange(range)
        func isText(_ unit: UInt16) -> Bool { ![9, 10, 13, 32].contains(unit) }
        let first = units[all].firstIndex(where: isText) ?? all.lowerBound
        let lines = first..<(units[all].lastIndex(where: isText).map { $0 + 1 } ?? first)
        let selected = String(decoding: units[lines], as: UTF16.self)
        func hasLines(_ part: Range<Int>) -> Bool { part.lowerBound <= lines.lowerBound && part.upperBound >= lines.upperBound }

        let around = regions.filter { hasLines($0.inner) }.min { $0.inner.count < $1.inner.count }
        // The comment of a template can stand anywhere in the page, also in the middle of a tag
        let own = markup == nil || markup?.comment != nil || blockComment?.open == "<!--" ? nil : blockComment
        // They have only a part of something else
        if regions.contains(where: { (own == nil || $0.isIsland) && $0.outer.overlaps(lines) && !hasLines($0.inner)
            && !($0.outer.lowerBound >= lines.lowerBound && $0.outer.upperBound <= lines.upperBound) }) { return nil }

        if let around, around.isIsland {
            let marks = around.language.flatMap { Language.named($0).marks }
            // A comment that ends with its line ends before that when the code does: `// '?>'`
            guard [around.close, around.language == "PHP" ? "?>" : nil].contains(where: { $0.map(selected.contains) ?? false }) else { return marks }
            return marks.flatMap { marks in marks.open.flatMap { open in marks.close.map { CommentMarks(block: (open, $0)) } } }
        }
        if let markup {
            let text = MarkedText(units: units)
            if markup.commentStopsIslands {
                // No comment begins or ends in a part that is handed on as it is
                if markup.raw.contains(where: { text.isInside($0, at: lines.lowerBound, isClosed: true) || text.isInside($0, at: lines.upperBound, isClosed: true) }) { return nil }
            } else {
                let running = markup.raw + markup.islands.map { ($0.open, $0.close) }
                if running.contains(where: { text.isInside($0, at: lines.lowerBound, isClosed: false) }) { return nil }
                if running.contains(where: { text.has($0.open, in: lines) || (own != nil && text.has($0.close, in: lines)) }) {
                    // One comment of the template can be taken away again
                    return own.map { CommentMarks(block: $0) }.flatMap { $0.isOne(selected) ? $0 : nil }
                }
            }
            // What is a tag to Smarty: a brace without a space behind it
            if name == "Smarty" {
                let before = String(decoding: units[max(0, lines.lowerBound - 1000)..<lines.lowerBound], as: UTF16.self)
                if selected.range(of: "\\{[^\\s}]", options: .regularExpression) != nil || before.range(of: "\\{(\\$|/?[A-Za-z_]+(\\s|$))(\"(\\\\.|[^\"\\\\])*\"|'(\\\\.|[^'\\\\])*'|[^{}\"'])*(\"[^\"]*|'[^']*)?$", options: .regularExpression) != nil { return nil }
            }
            if let own { return CommentMarks(block: own) }
        }
        if let around { return around.language.map { Language.named($0).marks } ?? CommentMarks(block: ("{/*", "*/}")) }
        return markup.map { CommentMarks(block: $0.comment ?? blockComment) } ?? marks
    }

    /// Those of a file that has nothing but this language
    private var marks: CommentMarks? {
        let line = prefersBlockComment ? nil : lineComments.first
        return line == nil && blockComment == nil ? nil : CommentMarks(line: line, block: blockComment)
    }
}

/// Looks for the marks of a template in a text, in any case. A space in a mark stands for what can be there: `{% raw %}`
/// is `{%- raw -%}` as well.
private struct MarkedText {
    let units: [UInt16]

    func has(_ mark: String, in part: Range<Int>) -> Bool {
        let mark = Array(mark.utf16)
        return part.contains { isAt($0, mark, before: part.upperBound) }
    }

    /// Whether the last mark before the place is the one that opens the part. `isClosed`: and it is closed behind, or the
    /// text only speaks of such a part. Blade takes all up to the first `@endphp`, others know a mark in a comment.
    func isInside(_ marks: (open: String, close: String), at place: Int, isClosed: Bool) -> Bool {
        let open = Array(marks.open.utf16), close = Array(marks.close.utf16)
        guard let last = (0..<place).last(where: { isAt($0, open, before: place) || isAt($0, close, before: place) }), isAt(last, open, before: place) else { return false }
        guard isClosed else { return true }
        let next = (place..<units.count).first { isAt($0, close, before: units.count) || (open[0] != 64 && isAt($0, open, before: units.count)) }
        return next.map { isAt($0, close, before: units.count) } ?? false
    }

    private func isAt(_ start: Int, _ mark: [UInt16], before end: Int) -> Bool {
        guard units[start] == mark[0] else { return false }
        // A word of Blade is none in an address or behind another @
        if mark[0] == 64, start > 0, units[start - 1] == 64 || isWord(units[start - 1]) { return false }
        var place = start
        for unit in mark {
            if unit == 32 {
                while place < end, [9, 32, 43, 45, 126].contains(units[place]) { place += 1 }
            } else {
                guard place < end, units[place] == unit || (65...90 ~= units[place] && units[place] + 32 == unit) else { return false }
                place += 1
            }
        }
        guard mark[0] == 64 else { return true }
        // `@php(…)` needs no other word at its end
        return (place == end || !isWord(units[place])) && (mark.starts(with: "@end".utf16) || units[place...].first { $0 != 32 && $0 != 9 } != 40)
    }

    private func isWord(_ unit: UInt16) -> Bool { 65...90 ~= unit || 97...122 ~= unit || 48...57 ~= unit || unit == 95 }
}
