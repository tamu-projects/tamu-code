import Foundation

/// Markdown as HTML, for the preview. The parser is Foundation's (`AttributedString(markdown:)`), so nothing
/// outside the system is needed.
///
/// What it covers: headings, emphasis, inline code, strikethrough, links, images, nested lists, block quotes,
/// code blocks, tables (with column alignment) and rules. What it does not: task list boxes, footnotes and
/// HTML inside the Markdown, all of which come out as the text they were written as. HTML in particular is
/// escaped, so a Markdown file cannot bring a script into its preview.
package enum MarkdownHTML {
    /// The page shown in the preview: the converted Markdown in a minimal document with a stylesheet that
    /// follows the system's light or dark appearance
    package static func page(_ markdown: String) -> String {
        "<!doctype html><html><head><meta charset=\"utf-8\"><style>\(stylesheet)</style></head><body>\n"
            + body(markdown) + "</body></html>\n"
    }

    /// The Markdown as an HTML fragment
    package static func body(_ markdown: String) -> String {
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: true, interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)
        guard let text = try? AttributedString(markdown: markdown, options: options) else {
            return "<pre>" + escape(markdown) + "</pre>\n"
        }

        var out = ""
        /// The blocks that are open, outermost first, each with the tag that closes it
        var open: [(identity: Int, close: String)] = []
        for run in text.runs {
            // The parser lists a run's blocks innermost first
            let blocks = Array((run.presentationIntent?.components ?? []).reversed())
            var shared = 0
            while shared < open.count, shared < blocks.count, open[shared].identity == blocks[shared].identity { shared += 1 }
            while open.count > shared { out += open.removeLast().close }
            for (depth, block) in blocks.enumerated().dropFirst(shared) {
                let tags = tags(for: block, enclosing: blocks[..<depth])
                out += tags.open
                open.append((block.identity, tags.close))
            }
            out += inline(run, in: text)
        }
        while !open.isEmpty { out += open.removeLast().close }
        return out
    }

    private static func tags(for block: PresentationIntent.IntentType,
                             enclosing: ArraySlice<PresentationIntent.IntentType>) -> (open: String, close: String) {
        switch block.kind {
        case .paragraph: return ("<p>", "</p>\n")
        case .header(let level): return ("<h\(level)>", "</h\(level)>\n")
        case .orderedList: return ("<ol>\n", "</ol>\n")
        case .unorderedList: return ("<ul>\n", "</ul>\n")
        case .listItem: return ("<li>", "</li>\n")
        case .blockQuote: return ("<blockquote>\n", "</blockquote>\n")
        case .codeBlock(let language):
            let name = language.map { " class=\"language-\(escape($0))\"" } ?? ""
            return ("<pre><code\(name)>", "</code></pre>\n")
        case .thematicBreak: return ("<hr>", "\n")
        case .table: return ("<table>\n", "</table>\n")
        case .tableHeaderRow, .tableRow: return ("<tr>", "</tr>\n")
        case .tableCell(let column):
            var isHeader = false
            var alignment = ""
            for outer in enclosing {
                if case .tableHeaderRow = outer.kind { isHeader = true }
                if case .table(let columns) = outer.kind, column < columns.count {
                    switch columns[column].alignment {
                    case .center: alignment = " style=\"text-align:center\""
                    case .right: alignment = " style=\"text-align:right\""
                    default: break
                    }
                }
            }
            let name = isHeader ? "th" : "td"
            return ("<\(name)\(alignment)>", "</\(name)>")
        @unknown default: return ("<div>", "</div>\n")
        }
    }

    private static func inline(_ run: AttributedString.Runs.Run, in text: AttributedString) -> String {
        let intent = run.inlinePresentationIntent ?? []
        if intent.contains(.lineBreak) { return "<br>\n" }
        var piece = escape(String(text[run.range].characters))
        if let image = run.imageURL {
            return "<img src=\"\(escape(image.absoluteString))\" alt=\"\(piece)\">"
        }
        if intent.contains(.code) { piece = "<code>\(piece)</code>" }
        if intent.contains(.stronglyEmphasized) { piece = "<strong>\(piece)</strong>" }
        if intent.contains(.emphasized) { piece = "<em>\(piece)</em>" }
        if intent.contains(.strikethrough) { piece = "<del>\(piece)</del>" }
        if let link = run.link, isSafe(link) { piece = "<a href=\"\(escape(link.absoluteString))\">\(piece)</a>" }
        return piece
    }

    /// A link is kept when it leads to the web, to mail, or to another place in the folder (no scheme). Others
    /// (`javascript:`, `file:`, …) are left as plain text.
    private static func isSafe(_ link: URL) -> Bool {
        guard let scheme = link.scheme?.lowercased() else { return true }
        return ["http", "https", "mailto"].contains(scheme)
    }

    /// Scalar by scalar, not character by character: a "<" with a combining mark after it, or with one of the
    /// signs before it that join to what follows, is another character than "<" to Swift, and markup to a page.
    package static func escape(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        out.reserveCapacity(text.utf8.count)
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": out.append(contentsOf: "&amp;".unicodeScalars)
            case "<": out.append(contentsOf: "&lt;".unicodeScalars)
            case ">": out.append(contentsOf: "&gt;".unicodeScalars)
            case "\"": out.append(contentsOf: "&quot;".unicodeScalars)
            default: out.append(scalar)
            }
        }
        return String(out)
    }

    /// The text that `escape` was given
    package static func unescape(_ html: String) -> String {
        [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&amp;", "&")].reduce(html) {
            $0.replacingOccurrences(of: $1.0, with: $1.1, options: .literal)
        }
    }

    private static let stylesheet = """
        :root{color-scheme:light dark}\
        body{font:14px/1.6 -apple-system,sans-serif;margin:24px 0;padding:0 24px}\
        h1,h2{border-bottom:1px solid rgba(128,128,128,.35);padding-bottom:.25em}\
        code{font:12px ui-monospace,Menlo,monospace;background:rgba(128,128,128,.18);padding:.1em .3em;border-radius:4px}\
        pre{background:rgba(128,128,128,.14);padding:12px;border-radius:6px;overflow:auto}\
        pre code{background:none;padding:0}\
        table{display:block;width:max-content;max-width:100%;overflow-x:auto;margin:16px 0;\
        border-collapse:collapse;border:1px solid rgba(128,128,128,.3)}\
        td,th{padding:6px 14px;text-align:left;vertical-align:top}\
        th{background:rgba(128,128,128,.25);border-bottom:1px solid rgba(128,128,128,.45);font-weight:600;word-break:keep-all}\
        tr:nth-child(2n+3){background:rgba(128,128,128,.13)}\
        blockquote{border-left:3px solid rgba(128,128,128,.5);margin:1em 0;padding-left:12px;opacity:.8}\
        img{max-width:100%}li>p{margin:0}hr{border:0;border-top:1px solid rgba(128,128,128,.45)}\
        .diagram-error{font:12px ui-monospace,Menlo,monospace;white-space:pre-wrap;color:#d44}
        """
}
