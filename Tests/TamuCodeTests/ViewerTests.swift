import AppKit
import PDFKit
import class SwiftUI.NSHostingView
import Testing
import TamuCore
import WebKit
@testable import TamuCode

/// A small bitmap, encoded by AppKit
private func bitmap(_ type: NSBitmapImageRep.FileType) throws -> Data {
    let rep = try #require(NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 12, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    return try #require(rep.representation(using: type, properties: [:]))
}

/// The same bitmap as HEIC, which only ImageIO writes
private func heic() throws -> Data {
    let source = try #require(NSBitmapImageRep(data: try bitmap(.png))?.cgImage)
    let data = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(data, "public.heic" as CFString, 1, nil))
    CGImageDestinationAddImage(destination, source, nil)
    try #require(CGImageDestinationFinalize(destination))
    return data as Data
}

/// A one-pixel WebP (lossless). The system writes no WebP, so the bytes are spelled out.
private let webp = Data(base64Encoded: "UklGRhoAAABXRUJQVlA4TA0AAAAvAAAAEAcQERGIiP4HAA==")!

private let svg = """
    <svg xmlns="http://www.w3.org/2000/svg" width="20" height="10"><rect width="20" height="10" fill="red"/></svg>
    """

/// A PDF with empty pages
func pdfData(pages: Int) throws -> Data {
    let data = NSMutableData()
    var box = CGRect(x: 0, y: 0, width: 200, height: 100)
    let consumer = try #require(CGDataConsumer(data: data))
    let context = try #require(CGContext(consumer: consumer, mediaBox: &box, nil))
    for _ in 0..<pages {
        context.beginPDFPage(nil)
        context.endPDFPage()
    }
    context.closePDF()
    return data as Data
}

/// A tab for a file, as the workspace would open it
@MainActor
func viewerTab(_ url: URL) -> Tab {
    var access = FileAccess()
    return Tab(location: access.open(url))
}

@MainActor
@Suite struct FileViewerTests {
    @Test func everyImageFormatOfTheFirstVersionIsShown() throws {
        let dir = try TempDir()
        let files = [
            try dir.file("a.png", bitmap(.png)), try dir.file("a.jpg", bitmap(.jpeg)), try dir.file("a.gif", bitmap(.gif)),
            try dir.file("a.heic", heic()), try dir.file("a.webp", webp), try dir.file("a.svg", svg),
        ]
        for file in files {
            let viewer = try #require(ImageViewer(file: file), "\(file.lastPathComponent)")
            let size = try #require(viewer.image?.size)
            #expect(size.width > 0 && size.height > 0, "\(file.lastPathComponent)")
        }
    }

    @Test func aFileThatIsNotAnImageIsRefused() throws {
        let dir = try TempDir()
        #expect(ImageViewer(file: try dir.file("broken.png", "not an image")) == nil)
        #expect(ImageViewer(file: dir.path("missing.png")) == nil)
    }

    /// The size is in the head of the file, whatever follows: a few hundred bytes can ask for any amount of memory
    @Test func anImageWithTooManyPixelsIsRefusedBeforeItIsDrawn() throws {
        func heic(_ width: UInt32, _ height: UInt32) throws -> Data {
            var data = try TamuCodeTests.heic(), from = data.startIndex, found = 0
            while let box = data.range(of: Data("ispe".utf8), in: from..<data.endIndex) {
                let size = [width, height].flatMap { side in stride(from: 24, through: 0, by: -8).map { UInt8(truncatingIfNeeded: side >> $0) } }
                data.replaceSubrange(box.upperBound + 4 ..< box.upperBound + 12, with: size)
                (from, found) = (box.upperBound, found + 1)
            }
            try #require(found > 0)
            return data
        }
        let dir = try TempDir()
        let file = try dir.file("a.heic", heic(16384, 16384))
        let viewer = try #require(ImageViewer(file: file))
        let image = try #require(viewer.image)
        #expect(image.representations.map(\.pixelsHigh) == [16384])
        #expect(ImageViewer(file: try dir.file("large.heic", heic(16384, 16385))) == nil)
        #expect(ImageViewer(file: try dir.file("huge.heic", heic(60000, 60000))) == nil)
        // One that takes the place of the image on screen leaves it there
        viewer.reload(dir.path("large.heic"))
        #expect(viewer.image === image)
        viewer.reload(try dir.file("small.heic", TamuCodeTests.heic()))
        #expect(viewer.image !== image)

        let viewers = ViewerController()
        let tab = viewerTab(dir.path("large.heic"))
        viewers.show(tab, language: .en)
        #expect((viewers.viewer(of: tab) as? MessageViewer)?.message == L10n.string(.unreadableFile, .en))
    }

    /// The image view keeps every frame of an animated PNG that it has shown: each can be small enough, and all of them
    /// not be
    @Test func anAnimatedPNGWithTooManyPixelsInAllIsShownWithoutMoving() throws {
        let side = 4096
        let dots = try #require(CGDataProvider(data: Data(count: side * side / 8) as CFData))
        let frame = try #require(CGImage(
            width: side, height: side, bitsPerComponent: 1, bitsPerPixel: 1, bytesPerRow: side / 8, space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: [], provider: dots, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        func animated(_ frames: Int) throws -> Data {
            let data = NSMutableData()
            let destination = try #require(CGImageDestinationCreateWithData(data, "public.png" as CFString, frames, nil))
            for _ in 0..<frames { CGImageDestinationAddImage(destination, frame, nil) }
            try #require(CGImageDestinationFinalize(destination))
            return data as Data
        }
        let dir = try TempDir()
        let viewer = try #require(ImageViewer(file: try dir.file("a.png", animated(16))))
        #expect(viewer.image?.representations.count == 16)
        viewer.reload(try dir.file("b.png", animated(17)))
        #expect(viewer.image?.representations.count == 1)
        #expect(viewer.image?.size == NSSize(width: side, height: side))
        #expect(ImageViewer(file: dir.path("b.png"))?.image?.representations.count == 1)
    }

    @Test func aPDFIsShownWithItsPages() throws {
        let dir = try TempDir()
        let viewer = try #require(PDFViewer(file: try dir.file("paper.pdf", pdfData(pages: 3))))
        #expect(viewer.pageCount == 3)
    }

    /// A PDF that is made again and again (by a typesetter, say) must not jump back to its first page
    @Test func aPDFThatIsReadAgainStaysAtItsPage() throws {
        let dir = try TempDir()
        let file = try dir.file("paper.pdf", pdfData(pages: 9))
        let viewer = try #require(PDFViewer(file: file))
        viewer.view.frame = CGRect(x: 0, y: 0, width: 200, height: 120)
        viewer.view.layoutSubtreeIfNeeded()
        let view = try #require(viewer.view as? PDFView)
        view.go(to: try #require(view.document?.page(at: 6)))
        #expect(viewer.page == 6)

        try dir.file("paper.pdf", pdfData(pages: 12))
        viewer.reload(file)
        #expect(viewer.pageCount == 12)
        #expect(viewer.page == 6)
        #expect(view.autoScales)
        // Fewer pages than that: the last one
        try dir.file("paper.pdf", pdfData(pages: 3))
        viewer.reload(file)
        #expect(viewer.page == 2)
        // Half written: what is there stays
        try dir.file("paper.pdf", "%PDF-1.7 not yet")
        viewer.reload(file)
        #expect(viewer.pageCount == 3)
        // The user's own zoom stays too
        view.scaleFactor = 2.5
        try dir.file("paper.pdf", pdfData(pages: 4))
        viewer.reload(file)
        #expect(viewer.pageCount == 4)
        #expect(view.scaleFactor == 2.5)
        #expect(!view.autoScales)
    }

    /// Quick Look shows the old content until it is asked to look again. (In a window that is never on screen;
    /// the page is made by helper processes, so its text is waited for.)
    @Test func anOfficeDocumentThatWasSavedAgainIsShownAsItIsNow() async throws {
        func docx(_ text: String) throws -> Data {
            let text = NSAttributedString(string: text)
            return try text.data(from: NSRange(location: 0, length: text.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
        }
        func webView(in view: NSView) -> WKWebView? {
            (view as? WKWebView) ?? view.subviews.lazy.compactMap { webView(in: $0) }.first
        }
        let dir = try TempDir()
        let file = try dir.file("letter.docx", docx("first words"))
        let viewer = try #require(OfficeViewer(file: file))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = viewer.view
        defer { viewer.close() }
        func shows(_ words: String) async throws {
            var text: String?
            let isShown = try await poll(every: .milliseconds(100), looks: 200) {
                text = try? await webView(in: viewer.view)?.evaluateJavaScript("document.body.innerText") as? String
                return text?.contains(words) == true
            }
            try #require(isShown, "timed out: \(text ?? "no page")")
        }
        try await shows("first words")
        try dir.file("letter.docx", docx("second words"))
        viewer.reload(file)
        try await shows("second words")
    }
}

@MainActor
@Suite struct ViewerControllerTests {
    @Test func nothingIsCreatedUntilATabShowsItsViewer() throws {
        let dir = try TempDir()
        let paper = viewerTab(try dir.file("paper.pdf", pdfData(pages: 1)))
        let controller = ViewerController()
        #expect(controller.count == 0)
        #expect(controller.viewer(of: paper) == nil)

        controller.show(paper, language: .en)
        let viewer = try #require(controller.viewer(of: paper) as? PDFViewer)
        #expect(controller.container.subviews == [viewer.view])
    }

    /// Going back and forth between tabs must not build a viewer each time: the frameworks do not give the
    /// memory of a discarded viewer back
    @Test func switchingTabsKeepsTheViewerOfEach() throws {
        let dir = try TempDir()
        let paper = viewerTab(try dir.file("paper.pdf", pdfData(pages: 1)))
        let photo = viewerTab(try dir.file("photo.png", bitmap(.png)))
        let controller = ViewerController()

        controller.show(paper, language: .en)
        let first = try #require(controller.viewer(of: paper))
        controller.show(photo, language: .en)
        let second = try #require(controller.viewer(of: photo) as? ImageViewer)
        #expect(controller.container.subviews == [second.view])

        controller.show(paper, language: .en)
        #expect(controller.viewer(of: paper) === first)
        #expect(controller.container.subviews == [first.view])
        #expect(controller.count == 2)
    }

    @Test func aTabThatStopsShowingItsViewerLosesIt() throws {
        let dir = try TempDir()
        let paper = viewerTab(try dir.file("paper.pdf", pdfData(pages: 1)))
        let photo = viewerTab(try dir.file("photo.png", bitmap(.png)))
        let controller = ViewerController()
        controller.show(paper, language: .en)
        controller.show(photo, language: .en)

        // Not the one on screen: the container keeps what it shows
        controller.discardViewer(of: paper)
        #expect(controller.viewer(of: paper) == nil)
        #expect(controller.container.subviews.count == 1)

        controller.discardViewer(of: photo)
        #expect(controller.count == 0)
        #expect(controller.container.subviews.isEmpty)
    }

    /// A web preview that is kept and not on screen stays as it was last shown, with what it was allowed
    /// then. When the settings change what previews may do, it is thrown away, so that nothing goes on
    /// under an allowance that was taken back. Shown again, it is made anew.
    @Test func webPreviewsOffScreenAreThrownAwayWhenWhatPreviewsMayDoChanges() throws {
        let dir = try TempDir()
        var access = FileAccess()
        let page = Tab(location: access.open(try dir.file("page.html", "<p>page</p>")), environment: .quiet)
        page.load()
        let paper = viewerTab(try dir.file("paper.pdf", pdfData(pages: 1)))
        let controller = ViewerController(blocker: NetworkBlocker(store: WKContentRuleListStore(url: try dir.folder("rules"))))
        page.setMode(.preview)
        controller.show(page, language: .en, policy: WebPreviewPolicy(scripts: true, network: false))
        let first = try #require(controller.viewer(of: page) as? WebViewer)
        #expect(first.policy == WebPreviewPolicy(scripts: true, network: false))
        controller.show(paper, language: .en)
        let shown = try #require(controller.viewer(of: paper))

        controller.previewPermissionsChanged()
        #expect(controller.viewer(of: page) == nil)
        // The other viewers have nothing to do with it
        #expect(controller.viewer(of: paper) === shown)
        #expect(controller.container.subviews == [shown.view])

        controller.show(page, language: .en, policy: WebPreviewPolicy(scripts: false, network: false))
        let second = try #require(controller.viewer(of: page) as? WebViewer)
        #expect(second !== first)
        #expect(second.policy == WebPreviewPolicy(scripts: false, network: false))
        second.close()
    }

    @Test func aFileThatCannotBeShownGetsAMessageInTheUsersLanguage() throws {
        let dir = try TempDir()
        let broken = viewerTab(try dir.file("broken.pdf", "not a pdf"))
        let controller = ViewerController()

        controller.show(broken, language: .en)
        #expect((controller.viewer(of: broken) as? MessageViewer)?.message == L10n.string(.unreadableFile, .en))
        controller.show(broken, language: .ja)
        #expect((controller.viewer(of: broken) as? MessageViewer)?.message == L10n.string(.unreadableFile, .ja))
        #expect(controller.count == 1)
    }

    /// The file of a tab was saved by another app. The viewer follows when its tab is shown, and not before: a
    /// tab behind costs nothing however often its file is saved.
    @Test func aFileThatChangedOnDiskIsReadAgainWhenItsTabIsShown() throws {
        let dir = try TempDir()
        let paper = viewerTab(try dir.file("paper.pdf", pdfData(pages: 1)))
        let photo = viewerTab(try dir.file("photo.png", bitmap(.png)))
        let controller = ViewerController()
        controller.show(paper, language: .en)
        let first = try #require(controller.viewer(of: paper) as? PDFViewer)
        controller.show(photo, language: .en)
        let image = try #require(controller.viewer(of: photo) as? ImageViewer)
        #expect(image.image?.size == NSSize(width: 16, height: 12))

        try dir.file("paper.pdf", pdfData(pages: 2))
        paper.checkFile()
        controller.show(photo, language: .en)
        #expect(first.pageCount == 1)
        controller.show(paper, language: .en)
        #expect(controller.viewer(of: paper) === first) // the same viewer, with the new content
        #expect(first.pageCount == 2)

        // An image of another size, and then something that is no image (yet)
        try dir.file("photo.png", webp)
        photo.checkFile()
        controller.show(photo, language: .en)
        #expect(image.image?.size == NSSize(width: 1, height: 1))
        try dir.file("photo.png", "half")
        photo.checkFile()
        controller.show(photo, language: .en)
        #expect(image.image?.size == NSSize(width: 1, height: 1))
    }

    /// The whole way, with the real watcher and the view of the window (which is never on screen): another app
    /// saves the file, and the viewer has the new content
    @Test func aFileSavedByAnotherAppReachesTheView() async throws {
        let dir = try TempDir()
        let file = try dir.file("paper.pdf", pdfData(pages: 1))
        let scratch = try ScratchDefaults()
        let app = AppContext(arguments: [file.path], defaults: scratch.defaults, settingsFile: nil, iconStore: nil, iconCache: nil)
        let context = app.first
        let tab = try #require(context.workspace.activeTab)
        let host = NSHostingView(rootView: TabContentView(tab: tab, context: context))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let viewer = try #require(context.viewers.viewer(of: tab) as? PDFViewer)
        #expect(viewer.pageCount == 1)

        try pdfData(pages: 2).write(to: file, options: .atomic)
        try await settle {
            host.layoutSubtreeIfNeeded()
            return viewer.pageCount == 2
        }
        #expect(context.viewers.viewer(of: tab) === viewer)
    }

    @Test func aFileThatCanBeShownByNowTakesThePlaceOfTheMessage() throws {
        let dir = try TempDir()
        let paper = viewerTab(try dir.file("paper.pdf", "not a pdf"))
        let controller = ViewerController()
        controller.show(paper, language: .en)
        #expect(controller.viewer(of: paper) is MessageViewer)
        try dir.file("paper.pdf", pdfData(pages: 1))
        paper.checkFile()
        controller.show(paper, language: .en)
        #expect(controller.viewer(of: paper) is PDFViewer)
        #expect(controller.count == 1)
    }

    /// The very same file (its date and inode too) is away just when the viewer reads it, and comes back. Nobody
    /// had seen it gone but the viewer. In its place there is nothing, or something that is no PDF.
    @Test(arguments: [nil, "half written"])
    func aFileThatWasAwayWhenItWasReadIsReadOnceItIsBack(standIn: String?) throws {
        let dir = try TempDir()
        let url = try dir.file("paper.pdf", pdfData(pages: 1)), away = dir.path("away.pdf")
        let paper = viewerTab(url)
        let controller = ViewerController()
        func show(whileAway: Bool = false) throws {
            if whileAway {
                try FileManager.default.moveItem(at: url, to: away)
                if let standIn { try dir.file("paper.pdf", standIn) }
            }
            controller.show(paper, language: .en)
            if whileAway {
                // As long as it is there, what could not be read is not read again
                let revision = paper.fileRevision
                paper.checkFile()
                #expect(paper.fileRevision == revision)
                if standIn != nil { try FileManager.default.removeItem(at: url) }
                try FileManager.default.moveItem(at: away, to: url)
            }
        }
        try show(whileAway: true)
        #expect(controller.viewer(of: paper) is MessageViewer)
        paper.checkFile()
        try show()
        let viewer = try #require(controller.viewer(of: paper) as? PDFViewer)
        #expect(viewer.pageCount == 1)

        try dir.file("paper.pdf", pdfData(pages: 3))
        paper.checkFile()
        try show(whileAway: true)
        #expect(viewer.pageCount == 1) // what was there stays
        paper.checkFile()
        try show()
        #expect(viewer.pageCount == 3)
        // Read once, it is not read again and again
        let revision = paper.fileRevision
        paper.checkFile()
        #expect(paper.fileRevision == revision)
    }

    /// Only another file on disk counts: not a look at the same one, nor one that is gone for a moment
    @Test func aTabCountsTheTimesItsFileChanged() throws {
        let dir = try TempDir()
        let photo = viewerTab(try dir.file("photo.png", bitmap(.png)))
        photo.checkFile()
        #expect(photo.fileRevision == 0)
        try FileManager.default.removeItem(at: dir.path("photo.png"))
        photo.checkFile()
        #expect(photo.fileRevision == 0)
        try dir.file("photo.png", webp)
        photo.checkFile()
        photo.checkFile()
        #expect(photo.fileRevision == 1)
        // A text is its document's business
        let text = viewerTab(try dir.file("a.txt", "one\n"))
        try dir.file("a.txt", "two, and longer\n")
        text.checkFile()
        #expect(text.fileRevision == 0)
    }

    @Test func aModelTabGetsTheModelViewer() throws {
        let dir = try TempDir()
        let mesh = viewerTab(try dir.file("mesh.obj", "v 0 0 0\n"))
        let controller = ViewerController()
        controller.show(mesh, language: .en)
        let viewer = try #require(controller.viewer(of: mesh) as? ModelViewer)
        #expect(controller.container.subviews == [viewer.view])
        controller.discardViewer(of: mesh)
        #expect(controller.count == 0)
    }
}
