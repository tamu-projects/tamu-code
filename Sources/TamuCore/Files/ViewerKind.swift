import Foundation

/// How a file can be shown other than as text in the editor. This is only the table from file extension to
/// kind; the viewers themselves are created by the app when a tab shows one.
package enum ViewerKind: String, Sendable, CaseIterable {
    // Text files with a preview: edited, previewed, or both side by side
    case html, markdown, csv, svg
    // Shown only; never opened as text
    case pdf, image, office, model

    /// The file is text: it opens in the editor and the viewer is its preview. Otherwise the viewer is all
    /// there is, and the file is never read as a document.
    package var isTextBacked: Bool {
        switch self {
        case .html, .markdown, .csv, .svg: true
        case .pdf, .image, .office, .model: false
        }
    }

    /// A text that is there for the picture it makes: a tab shows both side by side from the start. The others open in
    /// the editor alone. A web view for every page that is opened would cost far more than an image does.
    package var opensBesideText: Bool { self == .svg }

    private static let byExtension: [String: ViewerKind] = [
        "html": .html, "htm": .html,
        "md": .markdown, "markdown": .markdown,
        "csv": .csv,
        "svg": .svg,
        "pdf": .pdf,
        "png": .image, "jpg": .image, "jpeg": .image, "gif": .image, "webp": .image, "heic": .image,
        "xlsx": .office, "docx": .office,
        "usdz": .model, "usd": .model, "usda": .model, "usdc": .model,
        "obj": .model, "stl": .model, "ply": .model, "abc": .model,
    ]

    /// The kind for a file, by its extension; nil for a file that is only edited as text
    package static func of(_ url: URL) -> ViewerKind? {
        byExtension[url.pathExtension.lowercased()]
    }
}
