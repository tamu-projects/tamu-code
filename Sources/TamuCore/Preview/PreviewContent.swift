import Foundation

/// What the preview of a text file shows. It is made from the text as it is in the editor, saved or not.
package enum PreviewContent: Sendable, Equatable {
    /// An SVG image: the bytes of the text
    case image(Data)
    case table(CSVTable)
    /// A web page: an HTML file as it is, or a Markdown file converted to HTML
    case page(html: String)

    /// Makes the content for a kind of file; nil for a kind that has no preview. This is the work that runs
    /// off the main thread.
    package static func make(from text: String, kind: ViewerKind) -> PreviewContent? {
        switch kind {
        case .svg: .image(Data(text.utf8))
        case .csv: .table(CSVTable(text))
        case .html: .page(html: text)
        case .markdown: .page(html: MarkdownHTML.page(text))
        case .pdf, .image, .office, .model: nil
        }
    }
}
