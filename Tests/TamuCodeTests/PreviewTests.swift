import AppKit
import Testing
import TamuCore
@testable import TamuCode

/// Counts the previews that were made and remembers the texts they were made from
@MainActor
private final class Renders {
    var texts: [String] = []
}

@MainActor
@Suite struct PreviewModelTests {
    /// A tab whose file was read, as that of the active tab is
    private func tab(_ url: URL, _ environment: DocumentEnvironment) -> Tab {
        var access = FileAccess()
        let tab = Tab(location: access.open(url), environment: environment)
        tab.load()
        return tab
    }

    private func type(_ text: String, into tab: Tab, at location: Int = 0) {
        tab.document?.storage.replaceCharacters(in: NSRange(location: location, length: 0), with: text)
    }

    /// Makes the real preview at once and records the text it was made from
    private func recording(_ renders: Renders) -> DocumentEnvironment {
        var environment = DocumentEnvironment.quiet
        environment.preview = { text, kind in
            renders.texts.append(text)
            return PreviewContent.make(from: text, kind: kind)
        }
        return environment
    }

    private func table(_ tab: Tab) -> CSVTable? {
        if case .table(let table) = tab.preview?.content { return table }
        return nil
    }

    @Test func nothingIsMadeUntilTheTabShowsThePreview() async throws {
        let dir = try TempDir()
        let renders = Renders()
        let sheet = tab(try dir.file("data.csv", "a,b\n1,2\n"), recording(renders))
        type("x", into: sheet)
        await drain()
        #expect(renders.texts.isEmpty)
        #expect(sheet.preview?.content == nil)

        // The preview shows the text in the editor, saved or not
        sheet.setMode(.preview)
        try await drain { sheet.preview?.content != nil }
        #expect(renders.texts == ["xa,b\n1,2\n"])
        #expect(table(sheet)?.header == ["xa", "b"])
        #expect(sheet.isDirty)
    }

    /// To `==` on String an "é" and an "e" with a combining accent are one text. The preview must not take
    /// such an edit for no change: the page would go on showing what the text no longer says.
    @Test func thePreviewFollowsAnEditThatOnlyChangesTheFormOfACharacter() async throws {
        let dir = try TempDir()
        let renders = Renders()
        let page = tab(try dir.file("page.html", "<p>caf\u{E9}</p>"), recording(renders))
        page.setMode(.preview)
        try await drain { page.preview?.content != nil }
        let shown = try #require(page.preview?.revision)

        page.document?.storage.replaceCharacters(in: NSRange(location: 6, length: 1), with: "e\u{301}")
        try await drain { renders.texts.count == 2 }
        try await drain { page.preview?.revision == shown + 1 }
        guard case .page(let html) = page.preview?.content else {
            Issue.record("expected a page")
            return
        }
        #expect(Array(html.utf16) == Array("<p>cafe\u{301}</p>".utf16))
    }

    @Test func thePreviewFollowsTypingOnceItHasPaused() async throws {
        let dir = try TempDir()
        let renders = Renders()
        let pause = Gate<Void>()
        var environment = recording(renders)
        // Only the preview's pause is held; highlighting and change markers wait on the same clock
        environment.sleep = { if $0 == PreviewModel.delay { await pause.wait() } }
        let sheet = tab(try dir.file("data.csv", "a\n1\n"), environment)
        sheet.setMode(.split)
        try await drain { renders.texts.count == 1 } // made at once when the preview appears
        let shown = try #require(sheet.preview?.revision)

        type("x", into: sheet)
        try await drain { pause.arrivals == 1 }
        type("y", into: sheet)
        try await drain { pause.arrivals == 2 }
        // The pause after the first keystroke ends: the second keystroke has replaced it
        pause.release(0)
        await drain()
        #expect(renders.texts.count == 1)

        pause.release(1)
        try await drain { renders.texts.count == 2 }
        #expect(renders.texts[1] == "yxa\n1\n")
        try await drain { sheet.preview?.revision == shown + 1 }
        #expect(table(sheet)?.header == ["yxa"])
    }

    @Test func aPreviewOfAnOlderTextIsDropped() async throws {
        let dir = try TempDir()
        let gate = Gate<PreviewContent?>()
        var environment = DocumentEnvironment.quiet
        environment.preview = { _, _ in await gate.wait() }
        let sheet = tab(try dir.file("data.csv", "old\n"), environment)
        sheet.setMode(.preview)
        try await drain { gate.arrivals == 1 }
        type("new", into: sheet)
        try await drain { gate.arrivals == 2 }

        gate.release(0, .table(CSVTable("old\n")))
        await drain()
        #expect(sheet.preview?.content == nil)
        gate.release(1, .table(CSVTable("newold\n")))
        try await drain { sheet.preview?.content != nil }
        #expect(table(sheet)?.header == ["newold"])
    }

    /// Text that is loaded from disk does not arrive as an edit; the preview must follow it all the same
    @Test func thePreviewFollowsAReloadFromDisk() async throws {
        let dir = try TempDir()
        let file = try dir.file("data.csv", "a\n1\n")
        let sheet = tab(file, .quiet)
        sheet.setMode(.preview)
        try await drain { self.table(sheet)?.header == ["a"] }

        try dir.file("data.csv", "changed\n1\n2\n")
        sheet.document?.checkDisk()
        try await drain { self.table(sheet)?.header == ["changed"] }
        #expect(table(sheet)?.rows.count == 2)
    }

    /// The editor clears its own callbacks on a document when it shows another one. The preview's signal is
    /// not one of them.
    @Test func thePreviewKeepsFollowingWhenTheEditorShowsAnotherDocument() async throws {
        let dir = try TempDir()
        let sheet = tab(try dir.file("data.csv", "a\n"), .quiet)
        let other = tab(try dir.file("other.txt", "text\n"), .quiet)
        let editor = EditorController()
        editor.show(try #require(sheet.document), appearance: .system())
        sheet.setMode(.split)
        editor.show(try #require(other.document), appearance: .system())

        type("x", into: sheet)
        try await drain { self.table(sheet)?.header == ["xa"] }
    }

    @Test func backInTheEditorAloneThePreviewStopsAndKeepsNothing() async throws {
        let dir = try TempDir()
        let renders = Renders()
        let sheet = tab(try dir.file("data.csv", "a\n"), recording(renders))
        sheet.setMode(.preview)
        try await drain { sheet.preview?.content != nil }

        sheet.setMode(.editor)
        #expect(sheet.preview?.content == nil)
        type("x", into: sheet)
        await drain()
        #expect(renders.texts.count == 1)
        // The edits made meanwhile are there when the preview comes back
        sheet.setMode(.preview)
        try await drain { self.table(sheet)?.header == ["xa"] }
    }

    @Test func aFileThatIsNotTextHasNoPreview() throws {
        let dir = try TempDir()
        let binary = tab(try dir.file("data.csv", Data([0x61, 0x00, 0x62])), .quiet)
        #expect(binary.document?.content == .binary)
        #expect(!binary.canPreview)
        binary.setMode(.preview)
        #expect(binary.mode == .editor)
    }

    @Test func eachKindOfTextGetsItsOwnContent() {
        #expect(PreviewContent.make(from: "<svg/>", kind: .svg) == .image(Data("<svg/>".utf8)))
        #expect(PreviewContent.make(from: "a,b\n", kind: .csv) == .table(CSVTable("a,b\n")))
        // HTML is shown as it is; Markdown is converted to a page first
        #expect(PreviewContent.make(from: "<p>hi</p>", kind: .html) == .page(html: "<p>hi</p>"))
        #expect(PreviewContent.make(from: "# hi\n", kind: .markdown) == .page(html: MarkdownHTML.page("# hi\n")))
        #expect(PreviewContent.make(from: "", kind: .pdf) == nil)
    }
}

@MainActor
@Suite struct PreviewViewerTests {
    private let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" width="20" height="10"><rect width="20" height="10" fill="red"/></svg>
        """

    /// The app as it was built for the tests: in here the running program is another one
    private static func draw(_ svg: Data) async -> Data? {
        let program = Bundle(for: BundleMark.self).bundleURL.deletingLastPathComponent().appendingPathComponent("TamuCode")
        return await Task.detached { SVGDrawer.picture(of: svg, program: program) }.value
    }
    private final class BundleMark {}

    @Test func theImageViewerDrawsAnSVGFromItsText() async throws {
        let viewer = ImageViewer(draw: Self.draw)
        #expect(viewer.image == nil)
        viewer.show(.image(Data(svg.utf8)), language: .en)
        try await settle { viewer.image != nil }
        let drawn = try #require(viewer.image)
        #expect(abs(drawn.size.width - 20) < 0.01 && abs(drawn.size.height - 10) < 0.01)
        #expect(drawn.representations.first?.pixelsWide == 40) // sharp on a Retina display
    }

    /// Half-typed, it is not an image: the last one that was stays up. While one is drawn, however long that takes, the
    /// others wait, and of those only the last is drawn.
    @Test func ofTheTextsThatComeWhileOneIsDrawnOnlyTheLastIsDrawn() async throws {
        let picture = try #require(await Self.draw(Data(svg.utf8)))
        let gate = Gate<Data?>()
        var texts: [String] = []
        let viewer = ImageViewer { svg in
            texts.append(String(decoding: svg, as: UTF8.self))
            return await gate.wait()
        }
        for text in ["one", "two", "three"] { viewer.show(.image(Data(text.utf8)), language: .en) }
        try await drain { gate.arrivals == 1 }
        #expect(viewer.image == nil)
        gate.release(0, picture)
        try await drain { gate.arrivals == 2 }
        #expect(texts == ["one", "three"])
        let first = try #require(viewer.image)
        gate.release(1, nil)
        await drain()
        #expect(viewer.image === first)
        viewer.show(.image(Data("four".utf8)), language: .en)
        try await drain { gate.arrivals == 3 }
        gate.release(2, nil)
    }

    /// Ten elements that each use ten others, nine times over. In the app this took all the memory there was, and never
    /// came to an end: the process that draws it gives up.
    @Test func anSVGThatTakesTooMuchIsGivenUp() async {
        var text = #"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="9" height="9"><defs><g id="a0"><rect width="5" height="5"/></g>"#
        for level in 1...9 {
            text += "<g id=\"a\(level)\">" + String(repeating: "<use xlink:href=\"#a\(level - 1)\"/>", count: 10) + "</g>"
        }
        #expect(await Self.draw(Data((text + "</defs><use xlink:href=\"#a9\"/></svg>").utf8)) == nil)
    }

    @Test func whatCannotBeDrawnComesBackAsNothing() async {
        #expect(await Self.draw(Data("not an SVG".utf8)) == nil)
        #expect(await Self.draw(Data()) == nil)
        // A process that ends without reading what it is given, more than a pipe holds
        let long = Data(repeating: 0x20, count: 1 << 20)
        #expect(await Task.detached { SVGDrawer.picture(of: long, program: URL(fileURLWithPath: "/usr/bin/false")) }.value == nil)
        #expect(await Task.detached { SVGDrawer.picture(of: long, program: URL(fileURLWithPath: "/nothing/here")) }.value == nil)
    }

    @Test func theTableViewerShowsHeaderRowsAndShortRows() {
        let viewer = TableViewer()
        viewer.show(.table(CSVTable("name,qty\napple,3\npear\n")), language: .en)
        #expect(viewer.columnTitles == ["name", "qty"])
        #expect(viewer.numberOfRows(in: NSTableView()) == 2)
        #expect(viewer.text(row: 0, column: 1) == "3")
        #expect(viewer.text(row: 1, column: 1) == "")
        #expect(viewer.noticeText == nil)

        // Another table replaces the columns too
        viewer.show(.table(CSVTable("a,b,c\n1,2,3\n")), language: .en)
        #expect(viewer.columnTitles == ["a", "b", "c"])
        #expect(viewer.text(row: 0, column: 2) == "3")
    }

    @Test func aTableThatWasCutSaysSoInTheUsersLanguage() {
        let viewer = TableViewer()
        viewer.show(.table(CSVTable("a\n1\n2\n3\n", maxRows: 2)), language: .ja)
        #expect(viewer.noticeText == String(format: L10n.string(.tableTruncated, .ja), CSVTable.maxRows, CSVTable.maxColumns))
        viewer.show(.table(CSVTable("a\n1\n")), language: .ja)
        #expect(viewer.noticeText == nil)
    }

    @Test func theControllerHandsAPreviewToItsViewerAndAgainWhenItChanges() async throws {
        let dir = try TempDir()
        var access = FileAccess()
        let sheet = Tab(location: access.open(try dir.file("data.csv", "a\n1\n")), environment: .quiet)
        sheet.load()
        let controller = ViewerController()
        sheet.setMode(.preview)
        controller.show(sheet, language: .en) // before the preview is made: an empty table
        let viewer = try #require(controller.viewer(of: sheet) as? TableViewer)
        #expect(viewer.columnTitles.isEmpty)

        try await drain { sheet.preview?.content != nil }
        controller.show(sheet, language: .en)
        #expect(viewer.columnTitles == ["a"])

        sheet.document?.storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: "x")
        try await drain { sheet.preview?.revision == 2 }
        controller.show(sheet, language: .en)
        #expect(controller.viewer(of: sheet) === viewer)
        #expect(viewer.columnTitles == ["xa"])
    }

    @Test func anSVGTabGetsTheImageViewer() async throws {
        let dir = try TempDir()
        var access = FileAccess()
        let logo = Tab(location: access.open(try dir.file("logo.svg", svg)), environment: .quiet)
        logo.load()
        let controller = ViewerController(drawSVG: Self.draw)
        try await drain { logo.preview?.content != nil }
        controller.show(logo, language: .en)
        let viewer = try #require(controller.viewer(of: logo) as? ImageViewer)
        try await settle { viewer.image != nil }
    }
}
