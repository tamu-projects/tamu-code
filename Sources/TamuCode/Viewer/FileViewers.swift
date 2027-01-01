import AppKit
import PDFKit
import Quartz
import TamuCore

/// Shows an image, scaled down to fit and never up. Animated GIFs play.
///
/// It is also the preview of an SVG file, which it draws from the text in the editor. Drawn this way an SVG
/// runs no script and fetches nothing it refers to (tried with a local server: no request arrived).
@MainActor
final class ImageViewer: PreviewViewer, FileViewer {
    private let imageView = NSImageView()
    /// Makes a picture of an SVG. One at a time: of those that come meanwhile only the last is drawn.
    private let draw: @MainActor (Data) async -> Data?
    private var isDrawing = false
    private var waiting: Data?
    var view: NSView { imageView }
    var image: NSImage? { imageView.image }

    /// nil when the file is not an image that can be drawn
    convenience init?(file: URL) {
        guard let image = Self.drawable(NSImage(contentsOf: file)) else { return nil }
        self.init()
        imageView.image = image
    }

    /// Empty until `show` is given an SVG
    init(draw: @escaping @MainActor (Data) async -> Data? = SVGDrawer.live) {
        self.draw = draw
        imageView.imageScaling = .scaleProportionallyDown
        imageView.animates = true
        // The image view would otherwise ask for the image's size and push the window apart
        for axis in [NSLayoutConstraint.Orientation.horizontal, .vertical] {
            imageView.setContentCompressionResistancePriority(.init(1), for: axis)
            imageView.setContentHuggingPriority(.init(1), for: axis)
        }
    }

    /// While an SVG is being typed it is often not an image; the last one that was stays up until it is again
    func show(_ content: PreviewContent, language: AppLanguage) {
        guard case .image(let svg) = content else { return }
        waiting = svg
        drawNext()
    }

    private func drawNext() {
        guard !isDrawing, let svg = waiting else { return }
        waiting = nil
        isDrawing = true
        let draw = draw
        Task { [weak self] in
            let picture = await draw(svg)
            guard let self else { return }
            self.isDrawing = false
            if let image = Self.drawable(picture.flatMap { NSImage(data: $0) }) { self.imageView.image = image }
            self.drawNext()
        }
    }

    func reload(_ file: URL) {
        if let image = Self.drawable(NSImage(contentsOf: file)) { imageView.image = image }
    }

    /// An image file of 400 KB can have so many pixels that they take the app with them, and the edits in its other tabs.
    /// Up to here they take about 1 GB, or 2 when the colors are 16 bits deep. No camera makes as many.
    private static let pixelLimit = 1 << 28

    /// An image that was read and not drawn yet has only said how many pixels it has: they are laid out to draw it
    private static func drawable(_ image: NSImage?) -> NSImage? {
        guard let image, image.isValid else { return nil }
        let pixels = image.representations.map { $0.pixelsWide * $0.pixelsHigh }
        guard let largest = pixels.max(), largest <= pixelLimit else { return nil }
        // The image view keeps every frame of an animated PNG that it has shown, and of no other kind. When all of them
        // would be too much, the first is shown alone.
        if pixels.reduce(0, +) > pixelLimit, let first = (image.representations[0] as? NSBitmapImageRep)?.cgImage,
           first.utType as String? == "public.png" {
            return NSImage(cgImage: first, size: image.size)
        }
        return image
    }
}

@MainActor
final class PDFViewer: FileViewer {
    private let pdfView = PDFView()
    var view: NSView { pdfView }
    var pageCount: Int { pdfView.document?.pageCount ?? 0 }
    /// The page that is shown, counted from zero
    var page: Int? { pdfView.currentPage.flatMap { pdfView.document?.index(for: $0) } }

    /// nil when the file is not a PDF
    init?(file: URL) {
        guard let document = PDFDocument(url: file) else { return nil }
        pdfView.autoScales = true
        pdfView.document = document
    }

    /// Stays at the place that is shown, or at the last page when there are fewer now
    func reload(_ file: URL) {
        guard let document = PDFDocument(url: file), document.pageCount > 0 else { return }
        let place = pdfView.currentDestination
        let index = place?.page.flatMap { pdfView.document?.index(for: $0) }
        // Set by the user's own zooming; otherwise the view fits the page to its width by itself
        let zoom = pdfView.autoScales ? nil : pdfView.scaleFactor
        pdfView.document = document
        if let zoom { pdfView.scaleFactor = zoom }
        if let place, let index, let page = document.page(at: min(index, document.pageCount - 1)) {
            pdfView.go(to: PDFDestination(page: page, at: place.point))
        }
    }

    func close() { pdfView.document = nil }
}

/// Shows an office document (xlsx, docx) with the system's Quick Look preview. What it looks like is up to
/// the system.
@MainActor
final class OfficeViewer: FileViewer {
    private let preview: QLPreviewView
    var view: NSView { preview }

    init?(file: URL) {
        guard FileManager.default.isReadableFile(atPath: file.path),
              let preview = QLPreviewView(frame: .zero, style: .normal) else { return nil }
        self.preview = preview
        // Closed by `close()`, when the viewer is discarded, not when the window goes away
        preview.shouldCloseWithWindow = false
        preview.previewItem = file as NSURL
    }

    /// Quick Look does not look at the file again by itself. It starts at the top of the first sheet then, and
    /// offers no way back to the place that was shown.
    func reload(_ file: URL) { preview.refreshPreviewItem() }

    func close() { preview.close() }
}
