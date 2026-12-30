import Foundation

/// A Mermaid diagram as the preview shows it
package enum Diagram: Sendable, Equatable {
    /// SVG images, one for each appearance
    case drawn(light: String, dark: String)
    /// What Mermaid said is wrong with the source
    case failed(String)
    /// Mermaid took too long. It would again.
    case gaveUp
    /// The process that Mermaid runs in went away, which need not have been because of the diagram
    case interrupted
}

/// The source of a diagram. Two are the same only when every byte is: to `==` on String an "é" and an "e" with a
/// combining accent are one text, and an edit from one to the other would keep the picture.
package struct DiagramSource: Hashable, Sendable {
    package let text: String

    package init(_ text: String) { self.text = text }

    package static func == (a: DiagramSource, b: DiagramSource) -> Bool { a.text.utf8.elementsEqual(b.text.utf8) }

    package func hash(into hasher: inout Hasher) {
        for byte in text.utf8 { hasher.combine(byte) }
    }
}

/// The page of a Markdown preview, taken apart at its Mermaid code blocks, so that pictures can take their
/// places.
///
/// It reads what `MarkdownHTML` wrote and nothing else. The text of a code block is escaped there, so neither
/// the tags that begin a block nor those that end it can come from the Markdown.
package struct DiagramPage: Sendable {
    private static let opening = "<pre><code class=\"language-mermaid\">"
    private static let closing = "</code></pre>"

    /// What stands between the blocks: always one more than there are blocks
    private let parts: [String]
    /// The blocks as they are in the page
    private let blocks: [String]
    /// The sources of the diagrams, in the order of the page
    package let sources: [DiagramSource]

    package init(html: String) {
        var parts: [String] = [], blocks: [String] = []
        var rest = html[...]
        while let start = rest.range(of: Self.opening, options: .literal),
              let end = rest.range(of: Self.closing, options: .literal, range: start.upperBound..<rest.endIndex) {
            parts.append(String(rest[..<start.lowerBound]))
            blocks.append(String(rest[start.upperBound..<end.lowerBound]))
            rest = rest[end.upperBound...]
        }
        self.parts = parts + [String(rest)]
        self.blocks = blocks
        sources = blocks.map { DiagramSource(MarkdownHTML.unescape($0)) }
    }

    /// The page with the diagrams that are there. A diagram that is not stays the code it was written as, and
    /// so does one that could not be drawn, with the reason below it if there is one.
    ///
    /// A picture is an image to the page, not a part of it: no script in it runs, and it loads nothing. It is in
    /// the page once for each time its code is, so a short text can ask for a page of any size: what would go
    /// beyond `limit` (bytes of SVG) stays code.
    package func html(with diagrams: [DiagramSource: Diagram], limit: Int = 32 * 1024 * 1024) -> String {
        var out = parts[0], room = limit
        for (index, block) in blocks.enumerated() {
            let code = Self.opening + block + Self.closing
            switch diagrams[sources[index]] {
            case .drawn(let light, let dark) where light.utf8.count + dark.utf8.count <= room:
                room -= light.utf8.count + dark.utf8.count
                out += "<p><picture><source media=\"(prefers-color-scheme: dark)\" srcset=\"\(Self.address(dark))\">"
                    + "<img src=\"\(Self.address(light))\" alt=\"Mermaid\"></picture></p>"
            case .failed(let reason): out += code + "\n<p class=\"diagram-error\">\(MarkdownHTML.escape(reason))</p>"
            case .drawn, .gaveUp, .interrupted, nil: out += code
            }
            out += parts[index + 1]
        }
        return out
    }

    private static func address(_ svg: String) -> String {
        "data:image/svg+xml;base64," + Data(svg.utf8).base64EncodedString()
    }
}
