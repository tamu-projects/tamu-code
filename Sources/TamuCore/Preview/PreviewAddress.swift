import Foundation

/// The addresses a web preview uses, and which file each one may read.
///
/// The preview does not load `file:` URLs. Its document has an address in a scheme of its own, and everything
/// the document refers to (a stylesheet, an image) is requested in that scheme and answered by the app. So the
/// app decides, request by request, what is read: the document itself comes from the editor's text, and a
/// related file is read only when `DocumentLocation.mayRead` allows it, which keeps the preview inside the
/// folder the user opened (and, for a file opened on its own, inside the folder that file is in).
package enum PreviewAddress {
    package static let scheme = "tamu-preview"
    private static let host = "document"

    /// What a request stands for
    package enum Target: Equatable, Sendable {
        /// The document being previewed: answered with the text in the editor
        case document
        /// A related file that may be read (canonical path)
        case file(URL)
        /// Outside what may be read, or not an address of this scheme
        case refused
    }

    /// The folder the addresses are relative to: the one related files are read from, or simply the file's
    /// own folder when nothing but the file itself may be read
    private static func base(of location: DocumentLocation) -> URL {
        location.relatedFilesFolder ?? location.file.deletingLastPathComponent()
    }

    /// The address of the document. Relative references in it resolve against this, so the path mirrors the
    /// file's place in the folder.
    package static func documentURL(for location: DocumentLocation) -> URL {
        let relative = FilePath.relative(location.file, to: base(of: location)) ?? location.file.lastPathComponent
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.path = "/" + relative
        // The path is percent-encoded by URLComponents; it cannot fail for a path that starts with "/"
        return components.url ?? URL(string: "\(scheme)://\(host)/")!
    }

    /// Whether two addresses are the same page, whatever their fragment (a link to a heading stays on the page)
    package static func isSamePage(_ a: URL, _ b: URL) -> Bool {
        func page(_ url: URL) -> String? {
            guard var components = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return nil }
            components.fragment = nil
            return components.string
        }
        return page(a) != nil && page(a) == page(b)
    }

    /// What a requested address stands for. The decision is made on the real path: `..` and symbolic links
    /// that lead out of the readable folder are refused.
    package static func target(of request: URL, for location: DocumentLocation) -> Target {
        guard request.scheme?.lowercased() == scheme, request.host == host else { return .refused }
        let relative = request.path.drop { $0 == "/" }
        guard !relative.isEmpty else { return .refused }
        let file = FilePath.canonical(base(of: location).appendingPathComponent(String(relative)))
        if file.path == location.file.path { return .document }
        return location.mayRead(file) ? .file(file) : .refused
    }
}
