import Foundation
import Testing
import TamuCore

@Suite struct MarkdownHTMLTests {
    private func html(_ markdown: String) -> String { MarkdownHTML.body(markdown) }

    @Test func headingsAndParagraphs() {
        let out = html("# Title\n\nSome text.\n\n## Section\n")
        #expect(out.contains("<h1>Title</h1>"))
        #expect(out.contains("<p>Some text.</p>"))
        #expect(out.contains("<h2>Section</h2>"))
    }

    @Test func inlineStyles() {
        let out = html("**bold** *italic* `code` ~~gone~~")
        #expect(out.contains("<strong>bold</strong>"))
        #expect(out.contains("<em>italic</em>"))
        #expect(out.contains("<code>code</code>"))
        #expect(out.contains("<del>gone</del>"))
    }

    @Test func linksToTheWebAndWithinTheFolderAreKept() {
        #expect(html("[site](https://example.com/a?b=1&c=2)").contains("<a href=\"https://example.com/a?b=1&amp;c=2\">site</a>"))
        #expect(html("[other](docs/other.md)").contains("<a href=\"docs/other.md\">other</a>"))
        #expect(html("[top](#title)").contains("<a href=\"#title\">top</a>"))
    }

    /// Swift takes U+0600 and the "<" after it for one character, and a ">" with the accent after it
    @Test func charactersThatJoinToMarkupDoNotKeepItFromBeingEscaped() {
        let hidden = "\u{600}<img src=x>\u{301}"
        for markdown in [hidden, "`\(hidden)`", "```\(hidden)\n\(hidden)\n```", "![\(hidden)](a.png)"] {
            #expect(!html(markdown).unicodeScalars.map(String.init).joined(separator: " ").contains("< i m g   s r c = x"), "\(markdown)")
        }
        #expect(MarkdownHTML.escape("\u{600}<>\u{301}\u{600}\"\u{301}\u{600}&") == "\u{600}&lt;&gt;\u{301}\u{600}&quot;\u{301}\u{600}&amp;")
        #expect(MarkdownHTML.unescape(MarkdownHTML.escape(hidden)).utf8.elementsEqual(hidden.utf8))
    }

    /// With scripts allowed in a preview, a `javascript:` link would run on a click
    @Test func linksThatAreNotPlacesAreLeftAsText() {
        for target in ["javascript:alert(1)", "file:///etc/hosts", "data:text/html,x"] {
            let out = html("[click](\(target))")
            #expect(!out.contains("href"), "\(target)")
            #expect(out.contains("click"), "\(target)")
        }
    }

    @Test func imagesKeepTheirPathAndDescription() {
        #expect(html("![a \"logo\"](img/logo.png)").contains("<img src=\"img/logo.png\" alt=\"a &quot;logo&quot;\">"))
    }

    @Test func listsNest() throws {
        let out = html("- one\n  - inner\n- two\n\n1. first\n2. second\n")
        #expect(out.components(separatedBy: "<ul>").count == 3) // two lists
        #expect(out.contains("<ol>"))
        #expect(out.components(separatedBy: "<li>").count == 6) // five items
        // The inner list is inside the first item: it opens before any item has closed
        let innerList = try #require(out.range(of: "<ul>", range: out.index(after: out.startIndex)..<out.endIndex))
        let firstItemEnd = try #require(out.range(of: "</li>"))
        #expect(innerList.lowerBound < firstItemEnd.lowerBound)
    }

    @Test func codeBlocksKeepTheirTextAndLanguage() {
        let out = html("```swift\nlet a = 1 < 2 && b\n```\n")
        #expect(out.contains("<pre><code class=\"language-swift\">let a = 1 &lt; 2 &amp;&amp; b\n</code></pre>"))
        #expect(html("```\nplain\n```\n").contains("<pre><code>plain\n</code></pre>"))
    }

    @Test func tablesWithAlignedColumns() {
        let out = html("| name | qty |\n|:----:|----:|\n| pear | 2 |\n")
        #expect(out.contains("<table>"))
        #expect(out.contains("<th style=\"text-align:center\">name</th>"))
        #expect(out.contains("<th style=\"text-align:right\">qty</th>"))
        #expect(out.contains("<td style=\"text-align:center\">pear</td>"))
        #expect(out.contains("<td style=\"text-align:right\">2</td>"))
    }

    @Test func quotesRulesAndLineBreaks() {
        #expect(html("> quoted\n").contains("<blockquote>"))
        #expect(html("above\n\n---\n\nbelow\n").contains("<hr>"))
        #expect(html("first  \nsecond\n").contains("first<br>"))
    }

    /// A Markdown file cannot bring a script, or any other markup, into its preview
    @Test func htmlInTheMarkdownComesOutAsText() {
        for source in ["<script>alert(1)</script>\n\ntext\n", "before <img src=x onerror=alert(1)> after\n",
                       "<iframe src=\"https://example.com\"></iframe>\n"] {
            let out = html(source)
            #expect(!out.contains("<script"), "\(source)")
            #expect(!out.contains("<img"), "\(source)")
            #expect(!out.contains("<iframe"), "\(source)")
        }
        #expect(html("<script>alert(1)</script>\n").contains("&lt;script&gt;"))
    }

    @Test func thePageWrapsTheBodyInADocument() {
        let page = MarkdownHTML.page("# Title\n")
        #expect(page.hasPrefix("<!doctype html>"))
        #expect(page.contains("<meta charset=\"utf-8\">"))
        #expect(page.contains("color-scheme:light dark"))
        #expect(page.contains("<h1>Title</h1>"))
        #expect(page.hasSuffix("</body></html>\n"))
    }

    @Test func nonASCIITextSurvives() {
        #expect(html("# 見出し\n\n本文 🙂\n").contains("<h1>見出し</h1>"))
        #expect(html("本文 🙂\n").contains("<p>本文 🙂</p>"))
    }
}
