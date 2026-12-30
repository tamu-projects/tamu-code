import AppKit
import os
import Testing
import TamuCore
import WebKit
@testable import TamuCode

@Suite struct DiagramPageTests {
    private let markdown = "# Title\n\n```mermaid\ngraph TD\n  A[\"<b>&amp;\"] --> B\n```\n\n```swift\nlet a = 1\n```\n\n- item\n\n  ```mermaid\n  pie\n  ```\n"
    private let pie = DiagramSource("pie\n")

    @Test func theSourcesAreThoseOfTheText() {
        let page = DiagramPage(html: MarkdownHTML.page(markdown))
        #expect(page.sources.map(\.text) == ["graph TD\n  A[\"<b>&amp;\"] --> B\n", "pie\n"])
    }

    @Test func withoutPicturesThePageStaysAsItWas() {
        let html = MarkdownHTML.page(markdown)
        #expect(DiagramPage(html: html).html(with: [:]) == html)
        #expect(DiagramPage(html: html).html(with: [pie: .gaveUp]) == html)
        #expect(DiagramPage(html: "<p>none</p>").html(with: [pie: .failed("x")]) == "<p>none</p>")
    }

    @Test func aPictureTakesThePlaceOfItsCode() {
        let page = DiagramPage(html: MarkdownHTML.page(markdown))
        let out = page.html(with: [pie: .drawn(light: "<svg>l</svg>", dark: "<svg>d</svg>")])
        #expect(out.contains("src=\"data:image/svg+xml;base64,\(Data("<svg>l</svg>".utf8).base64EncodedString())\""))
        #expect(out.contains("srcset=\"data:image/svg+xml;base64,\(Data("<svg>d</svg>".utf8).base64EncodedString())\""))
        #expect(!out.contains("pie"))
        // The others are left alone, and nothing of the image is markup of the page
        #expect(out.contains("graph TD") && out.contains("let a = 1"))
        #expect(!out.contains("<svg"))
    }

    @Test func whatIsWrongIsSaidBelowTheCodeAsText() {
        let out = DiagramPage(html: MarkdownHTML.page(markdown)).html(with: [pie: .failed("<img src=x>")])
        #expect(out.contains("pie\n</code></pre>\n<p class=\"diagram-error\">&lt;img src=x&gt;</p>"))
        // Characters that join a "<" or a ">" to them do not keep it from being escaped
        let joined = DiagramPage(html: MarkdownHTML.page(markdown)).html(with: [pie: .failed("\u{600}<b>\u{301}")])
        #expect(joined.unicodeScalars.count { $0 == "<" } == out.unicodeScalars.count { $0 == "<" })
    }

    /// A picture is in the page once for each time its code is
    @Test func picturesBeyondTheLimitStayCode() {
        let page = DiagramPage(html: MarkdownHTML.page(String(repeating: "```mermaid\npie\n```\n\n", count: 5)))
        let out = page.html(with: [pie: .drawn(light: "<svg>l</svg>", dark: "<svg>d</svg>")], limit: 24 * 3 + 23)
        #expect(out.components(separatedBy: "<img").count - 1 == 3)
        #expect(out.components(separatedBy: "<pre>").count - 1 == 2)
    }

    /// To `==` on String an "é" and an "e" with a combining accent are one text; they are two diagrams
    @Test func sourcesThatDifferInTheFormOfACharacterAreTwo() {
        let page = DiagramPage(html: MarkdownHTML.page("```mermaid\ncaf\u{E9}\n```\n\n```mermaid\ncafe\u{301}\n```\n"))
        #expect(Set(page.sources).count == 2)
        let out = page.html(with: [page.sources[0]: .drawn(light: "<svg/>", dark: "<svg/>")])
        #expect(out.contains("<img") && out.contains("<pre>"))
    }

    /// Only a code block is a diagram: the same tags written in the text come out escaped
    @Test func markupInTheTextIsNoDiagram() {
        let text = "<pre><code class=\"language-mermaid\">pie</code></pre>\n\n    <pre><code class=\"language-mermaid\">pie</code></pre>\n"
        #expect(DiagramPage(html: MarkdownHTML.page(text)).sources.isEmpty)
    }
}

/// These run a script that stands in for Mermaid in a real web view (see `poll`)
@MainActor
@Suite struct DiagramDrawerTests {
    /// Says in the picture what it was asked with, and which diagrams it was given since it was loaded. The size
    /// is only in the view box, as Mermaid does it. The title of its page says when it has a diagram that takes
    /// forever; nothing would get out of it any more without the pause that follows.
    private static func mermaid(name: String = "first") -> String {
        """
        "use strict"; var seen = []; var mermaid = {
          initialize(settings) { this.theme = settings.theme; this.level = settings.securityLevel },
          async render(id, source) {
            if (this.theme === "default") seen.push(source.trim());
            if (source.startsWith("bad")) throw new Error("no such <diagram>");
            if (source.startsWith("cut")) throw new Error("near \\ud83d");
            if (source.startsWith("endless") && (this.theme === "dark" || !source.includes("dark"))) {
              document.title = "stuck"; await new Promise(done => setTimeout(done, 50)); for (;;) {}
            }
            if (source.startsWith("slow")) await new Promise(done => setTimeout(done, 800));
            const height = source.includes("tall") ? 3000 : 30;
            return { svg: `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 40 ${height}"><text>\(name) ${this.theme} ${this.level} ${source}[${seen}]<br></text></svg>` };
          }
        };
        """
    }

    private func blocker(_ dir: TempDir) throws -> NetworkBlocker {
        NetworkBlocker(store: WKContentRuleListStore(url: try dir.folder("rules")))
    }

    /// Has an hour for a diagram and for each step on the way there, and keeps its web view as long: more than a
    /// test waits, on a busy Mac too
    private func drawer(_ blocker: NetworkBlocker, limit: Duration = .seconds(3600),
                        look: @escaping @Sendable (URL) -> DiskStamp?? = { DiagramDrawer.look($0) }) -> DiagramDrawer {
        let drawer = DiagramDrawer(blocker: blocker, limit: limit, look: look)
        drawer.stepLimit = .seconds(3600)
        drawer.idleTime = .seconds(3600)
        return drawer
    }

    /// A script that is not at its end for as long as anyone waits
    private static let endlessScript = "for (;;) {}"

    /// Waits until Mermaid has the diagram that takes forever: it says so itself
    private func waitUntilStuck(_ drawer: DiagramDrawer) async throws {
        let isStuck = try await poll(every: .milliseconds(20), looks: 1000) { drawer.page?.webView.title == "stuck" }
        try #require(isStuck, "the script never got there")
    }

    /// Waits until the script itself has been read and handed to the web view, which comes right after the empty
    /// page is there
    private func waitUntilLoading(_ drawer: DiagramDrawer) async throws {
        let isThere = try await poll(every: .milliseconds(20), looks: 1000) { drawer.page.map { !$0.webView.isLoading } ?? false }
        try #require(isThere, "the script was never loaded")
        await drain()
    }

    private func draw(_ drawer: DiagramDrawer, _ source: String, with file: URL) async -> Diagram? {
        drawer.file = file
        guard let version = await drawer.version(of: file) ?? nil else { return nil }
        return await drawer.draw(DiagramSource(source), with: file, version: version)
    }

    private func light(_ diagram: Diagram?) -> String {
        if case .drawn(let light, _) = diagram { light } else { "not drawn: \(String(describing: diagram))" }
    }

    @Test func aDiagramIsDrawnForBothAppearances() async throws {
        let dir = try TempDir()
        let file = try dir.file("mermaid.js", Self.mermaid())
        let drawer = drawer(try blocker(dir))
        #expect(drawer.isResting)
        guard case .drawn(let light, let dark) = await draw(drawer, "one", with: file) else {
            Issue.record("not drawn")
            return
        }
        #expect(light.contains("default strict one") && dark.contains("dark strict one"))
        // An image has to have a size, and to be XML
        #expect(light.contains("width=\"40\"") && light.contains("height=\"30\""))
        #expect(throws: Never.self) { try XMLDocument(xmlString: light) }
        #expect(await draw(drawer, "bad", with: file) == .failed("no such <diagram>"))
        // Mermaid quotes the source up to a number of characters, which can be in the middle of an emoji
        #expect(await draw(drawer, "cut", with: file) == .failed("near \u{FFFD}"))
        #expect(!drawer.isResting)
    }

    @Test func aFileThatIsNotMermaidDrawsNothing() async throws {
        let dir = try TempDir()
        let drawer = drawer(try blocker(dir))
        #expect(await drawer.version(of: dir.path("gone.js")) == .some(nil))
        #expect(await draw(drawer, "one", with: try dir.file("other.js", "var other = 1")) == nil)
        #expect(await draw(drawer, "one", with: try dir.file("broken.js", "var {")) == nil)
        #expect(drawer.isResting)
        // It is tried again with one that is
        #expect(light(await draw(drawer, "one", with: try dir.file("mermaid.js", Self.mermaid()))).contains("one"))
    }

    /// The web view that is stuck is given up, and the next diagram gets a new one at once
    @Test func aDiagramThatTakesForeverIsGivenUp() async throws {
        let dir = try TempDir()
        let file = try dir.file("mermaid.js", Self.mermaid())
        let drawer = drawer(try blocker(dir), limit: .seconds(4))
        #expect(await draw(drawer, "endless", with: file) == .gaveUp)
        #expect(drawer.isResting)
        #expect(light(await draw(drawer, "one", with: file)).contains("[one]"))
        // Stuck on the second image, it has no use for the first
        #expect(await draw(drawer, "endless dark", with: file) == .gaveUp)
    }

    /// What is no longer wanted neither reaches the script nor holds up what is
    @Test func aDiagramThatIsNoLongerWantedIsNotDrawn() async throws {
        let dir = try TempDir()
        let file = try dir.file("mermaid.js", Self.mermaid())
        let drawer = drawer(try blocker(dir))
        #expect(await draw(drawer, "one", with: file) != nil)
        // One is being drawn, and will be for an hour; another waits for it
        let stuck = Task { await draw(drawer, "endless", with: file) }
        try await waitUntilStuck(drawer)
        let waiting = Task { await draw(drawer, "old", with: file) }
        try await Task.sleep(for: .milliseconds(200))
        waiting.cancel()
        stuck.cancel()
        let last = light(await draw(drawer, "new", with: file))
        #expect(last.contains("[new]"), "\(last)")
        #expect(await stuck.value == nil)
        #expect(await waiting.value == nil)
    }

    /// A disk that does not answer keeps a thread for each time it is asked
    @Test func theDiskIsNotAskedTheSameAgainUntilItAnswers() async throws {
        let dir = try TempDir()
        let file = try dir.file("mermaid.js")
        let asked = OSAllocatedUnfairLock(initialState: 0), goOn = DispatchSemaphore(value: 0)
        let drawer = drawer(try blocker(dir), look: {
            if asked.withLock({ $0 += 1; return $0 }) == 1 { goOn.wait() }
            return DiagramDrawer.look($0)
        })
        drawer.stepLimit = .milliseconds(20)
        for _ in 0..<3 { #expect(await drawer.version(of: file) == nil) }
        // Nor when nobody waits for the answer any more
        for _ in 0..<3 { Task { await drawer.version(of: file) }.cancel() }
        #expect(try await poll(every: .milliseconds(20), looks: 1000) { asked.withLock { $0 } > 0 })
        try await Task.sleep(for: .milliseconds(100))
        #expect(asked.withLock { $0 } == 1)
        #expect(try await poll(every: .milliseconds(20), looks: 500) { drawer.waitingForTheDisk == 0 })
        goOn.signal()
        drawer.stepLimit = .seconds(60)
        #expect(await drawer.version(of: file) == .some(DiskStamp(file)))
        #expect(await drawer.version(of: file) == .some(DiskStamp(file)))
        #expect(asked.withLock { $0 } > 1)
    }

    /// Without the rules it could reach the network
    @Test func nothingIsDrawnWithoutTheRulesThatKeepItOffTheNetwork() async throws {
        let dir = try TempDir()
        // A file stands where WebKit would keep the rules
        let blocker = NetworkBlocker(store: WKContentRuleListStore(url: try dir.file("rules")))
        let drawer = drawer(blocker)
        #expect(await draw(drawer, "one", with: try dir.file("mermaid.js", Self.mermaid())) == nil)
        #expect(drawer.isResting)
    }

    /// Nor with what the rules do not see
    @Test func mermaidHasNoWayAroundTheRules() async throws {
        let dir = try TempDir()
        let drawer = drawer(try blocker(dir))
        #expect(await draw(drawer, "one", with: try dir.file("mermaid.js", Self.mermaid())) != nil)
        let page = try #require(drawer.page?.webView)
        #expect(try await page.evaluateJavaScript("[typeof RTCPeerConnection, typeof WebTransport].join(' ')") as? String == "undefined undefined")
    }

    // MARK: - In the preview

    private func viewer(_ dir: TempDir, limit: Duration = .seconds(3600)) throws -> WebViewer {
        let blocker = try blocker(dir)
        return try viewer(dir, blocker, drawer(blocker, limit: limit))
    }

    private func viewer(_ dir: TempDir, _ blocker: NetworkBlocker, _ drawer: DiagramDrawer) throws -> WebViewer {
        var access = FileAccess()
        access.selectFolder(dir.url)
        return WebViewer(location: access.open(try dir.file("notes.md")), blocker: blocker, drawer: drawer)
    }

    private func show(_ sources: [String], text: String = "text", in viewer: WebViewer) {
        let markdown = text + "\n\n" + sources.map { "```mermaid\n\($0)\n```\n\n" }.joined()
        viewer.show(.page(html: MarkdownHTML.page(markdown)), language: .en)
    }

    /// Waits for the first paragraph, the widths of the pictures, and the numbers of code blocks and of messages
    private func wait(_ viewer: WebViewer, for expected: String) async throws {
        let probe = """
            (function(){var i=[].slice.call(document.images),p=document.querySelector('p');return (p?p.textContent:'')+'|'
            +i.map(function(e){return e.naturalWidth}).join()+'|'+document.querySelectorAll('pre').length+'|'
            +document.querySelectorAll('.diagram-error').length})()
            """
        var last: String?
        let isAnswered = try await poll(every: .milliseconds(50), looks: 400) {
            last = await viewer.evaluate(probe)
            return last == expected
        }
        if !isAnswered { Issue.record("the page never answered \(expected); last: \(last ?? "nil")") }
    }

    /// The text of the first picture
    private func picture(_ viewer: WebViewer) async -> String {
        await viewer.evaluate("document.images.length ? atob(document.images[0].src.split(',')[1]) : 'none'") ?? "nil"
    }

    @Test func thePreviewShowsThePicturesAndFollowsTheChoiceOfTheFile() async throws {
        let dir = try TempDir()
        let viewer = try viewer(dir)
        defer { viewer.close() }
        show(["one"], in: viewer)
        try await wait(viewer, for: "text||1|0")
        viewer.setMermaid(try dir.file("mermaid.js", Self.mermaid()))
        try await wait(viewer, for: "text|40|0|0")
        show(["bad"], in: viewer)
        try await wait(viewer, for: "text||1|1")
        show(["two"], in: viewer)
        try await wait(viewer, for: "text|40|0|0")
        viewer.setMermaid(nil)
        try await wait(viewer, for: "text||1|0")
    }

    /// One diagram that takes forever costs the others nothing, and the text does not wait for it
    @Test func theTextAndTheOtherDiagramsDoNotWaitForOneThatTakesForever() async throws {
        let dir = try TempDir()
        let viewer = try viewer(dir, limit: .seconds(4))
        defer { viewer.close() }
        viewer.setMermaid(try dir.file("mermaid.js", Self.mermaid()))
        show(["one", "endless", "two"], in: viewer)
        try await wait(viewer, for: "text|40,40|1|0")
        // Known by now: an edit elsewhere does not try it again
        show(["one", "endless", "two"], text: "edited", in: viewer)
        try await wait(viewer, for: "edited|40,40|1|0")
        #expect(!viewer.isDrawing)
    }

    @Test func theTextFollowsWhileADiagramIsBeingDrawn() async throws {
        let dir = try TempDir()
        let viewer = try viewer(dir)
        defer { viewer.close() }
        viewer.setMermaid(try dir.file("mermaid.js", Self.mermaid()))
        show(["one"], in: viewer)
        try await wait(viewer, for: "text|40|0|0")
        for edit in 1...3 {
            show(["one", "endless \(edit)"], text: "edit \(edit)", in: viewer)
            try await wait(viewer, for: "edit \(edit)|40|1|0")
        }
        show(["one", "two"], text: "done", in: viewer)
        try await wait(viewer, for: "done|40,40|0|0")
    }

    /// Typing goes on without a pause that is long enough for the one that takes forever to be given up
    @Test func editsElsewhereDoNotStartADiagramOver() async throws {
        let dir = try TempDir()
        let viewer = try viewer(dir, limit: .seconds(4))
        defer { viewer.close() }
        viewer.setMermaid(try dir.file("mermaid.js", Self.mermaid()))
        var edits = 0
        let isDrawn = try await poll(every: .milliseconds(500), looks: 60) {
            edits += 1
            show(["endless", "one"], text: "edit \(edits)", in: viewer)
            return await viewer.evaluate("''+document.images.length") == "1"
        }
        #expect(isDrawn)
        // The last edit is on screen too
        try await wait(viewer, for: "edit \(edits)|40|1|0")
    }

    @Test func aPictureThatIsDoneDoesNotWaitForTheNext() async throws {
        let dir = try TempDir()
        let viewer = try viewer(dir)
        defer { viewer.close() }
        viewer.setMermaid(try dir.file("mermaid.js", Self.mermaid()))
        show(["slow", "endless"], in: viewer)
        try await wait(viewer, for: "text|40|1|0")
        #expect(viewer.isDrawing)
    }

    /// The process that draws can go away for reasons of its own. The other diagrams are drawn all the same, and
    /// the one it was at is tried again with the next edit, be it while the others are drawn.
    @Test(arguments: [false, true]) func aDiagramThatLostItsProcessIsTriedAgain(whileOthersAreDrawn: Bool) async throws {
        let dir = try TempDir()
        let blocker = try blocker(dir), drawer = drawer(blocker)
        let viewer = try viewer(dir, blocker, drawer)
        defer { viewer.close() }
        viewer.setMermaid(try dir.file("mermaid.js", Self.mermaid()))
        show(["one", "endless", "slow", "two"], in: viewer)
        try await waitUntilStuck(drawer)
        let page = try #require(drawer.page?.webView)
        try killProcess(of: page)
        if whileOthersAreDrawn {
            #expect(try await poll(every: .milliseconds(5), looks: 4000) { drawer.page.map { $0.webView !== page } ?? false })
            #expect(viewer.isDrawing)
        } else {
            try await wait(viewer, for: "text|40,40,40|1|0")
            #expect(try await poll(every: .milliseconds(50), looks: 400) { !viewer.isDrawing })
        }
        show(["one", "endless", "slow", "two"], text: "edited", in: viewer)
        try await wait(viewer, for: "edited|40,40,40|1|0")
        try await waitUntilStuck(drawer)
    }

    /// The pictures that are there are not out of date because the disk does not say which file is there
    @Test func picturesStayWhileTheDiskDoesNotAnswer() async throws {
        let dir = try TempDir()
        let isStuck = OSAllocatedUnfairLock(initialState: false), goOn = DispatchSemaphore(value: 0)
        let blocker = try blocker(dir)
        let drawer = drawer(blocker, look: {
            if isStuck.withLock({ $0 }) { goOn.wait() }
            return DiagramDrawer.look($0)
        })
        let viewer = try viewer(dir, blocker, drawer)
        defer { viewer.close() }
        viewer.setMermaid(try dir.file("mermaid.js", Self.mermaid()))
        show(["one"], in: viewer)
        try await wait(viewer, for: "text|40|0|0")
        #expect(try await poll(every: .milliseconds(50), looks: 400) { !viewer.isDrawing })

        isStuck.withLock { $0 = true }
        drawer.stepLimit = .milliseconds(100)
        show(["one", "two"], text: "edited", in: viewer)
        #expect(try await poll(every: .milliseconds(50), looks: 400) { !viewer.isDrawing })
        try await wait(viewer, for: "edited|40|1|0")

        isStuck.withLock { $0 = false }
        goOn.signal()
        drawer.stepLimit = .seconds(60)
        show(["one", "two"], text: "again", in: viewer)
        try await wait(viewer, for: "again|40,40|0|0")
    }

    /// An error is no answer either, other than that the file is gone
    @Test func picturesStayWhenTheDiskAnswersWithAnError() async throws {
        let dir = try TempDir()
        let viewer = try viewer(dir)
        defer { viewer.close() }
        let folder = try dir.folder("tools")
        viewer.setMermaid(try dir.file("tools/mermaid.js", Self.mermaid()))
        show(["one"], in: viewer)
        try await wait(viewer, for: "text|40|0|0")
        #expect(chmod(folder.path, 0) == 0)
        defer { chmod(folder.path, 0o755) }
        #expect(DiskStamp(dir.path("tools/mermaid.js")) == nil)
        show(["one", "two"], text: "edited", in: viewer)
        try await wait(viewer, for: "edited|40|1|0")
        #expect(try await poll(every: .milliseconds(50), looks: 400) { !viewer.isDrawing })
        try await wait(viewer, for: "edited|40|1|0")
        chmod(folder.path, 0o755)
        try FileManager.default.removeItem(at: folder)
        show(["one", "two"], text: "gone", in: viewer)
        try await wait(viewer, for: "gone||2|0")
    }

    /// Nothing waits for a file that was chosen before and does not come to an end when it is loaded: not the
    /// preview it was for, nor one that is opened after the choice
    @Test(arguments: [false, true]) func anotherChoiceDoesNotWaitForTheFileBefore(inAnotherPreview: Bool) async throws {
        let dir = try TempDir()
        let blocker = try blocker(dir), drawer = drawer(blocker)
        let first = try viewer(dir, blocker, drawer)
        defer { first.close() }
        first.setMermaid(try dir.file("endless.js", Self.endlessScript))
        show(["one"], in: first)
        try await waitUntilLoading(drawer)
        let next = inAnotherPreview ? try viewer(dir, blocker, drawer) : first
        defer { next.close() }
        if inAnotherPreview { first.close() }
        next.setMermaid(try dir.file("mermaid.js", Self.mermaid()))
        show(["one"], in: next)
        try await wait(next, for: "text|40|0|0")
    }

    /// The page is short while the picture is not there, and cannot stay at its place. It comes back to it, unless
    /// the user has scrolled meanwhile.
    @Test func thePageStaysAtItsPlaceWhileAPictureIsDrawnAnew() async throws {
        let dir = try TempDir()
        let viewer = try viewer(dir)
        defer { viewer.close() }
        viewer.setMermaid(try dir.file("mermaid.js", Self.mermaid()))
        func isAt(_ place: Int, with picture: String) async -> Bool {
            let shown = await self.picture(viewer)
            let y = await viewer.evaluate("''+Math.round(window.scrollY)")
            return shown.contains(picture) && y == "\(place)"
        }
        show(["slow tall 1"], in: viewer)
        try await wait(viewer, for: "text|40|0|0")
        try await scroll(viewer, to: 1500)
        for edit in 2...3 {
            show(["slow tall \(edit)"], in: viewer)
            try await wait(viewer, for: "text||1|0")
            #expect(try await poll(every: .milliseconds(50), looks: 400) { await isAt(1500, with: "tall \(edit)") })
        }
        // Scrolled by the user, that is the place from then on
        try await scroll(viewer, to: 700)
        show(["slow tall 3"], text: "edited", in: viewer)
        try await wait(viewer, for: "edited|40|0|0")
        #expect(try await poll(every: .milliseconds(50), looks: 400) { await isAt(700, with: "tall 3") })
    }

    /// There are as many pictures as before when one diagram is made into two and the first is drawn. The page is
    /// short all the same.
    @Test func aNewPictureDoesNotStandInForOneThatIsMissing() async throws {
        let dir = try TempDir()
        let viewer = try viewer(dir)
        defer { viewer.close() }
        viewer.setMermaid(try dir.file("mermaid.js", Self.mermaid()))
        show(["tall 1"], in: viewer)
        try await wait(viewer, for: "text|40|0|0")
        try await scroll(viewer, to: 1500)
        show(["one", "endless"], in: viewer)
        try await wait(viewer, for: "text|40|1|0")
        #expect(try await place(viewer) < 1500)
        show(["one", "tall 2"], in: viewer)
        #expect(try await poll(every: .milliseconds(50), looks: 400) {
            await viewer.evaluate("document.images.length + '|' + Math.round(window.scrollY)") == "2|1500"
        })
    }

    /// The same diagram stands twice, and only the second is changed: the picture of the first is not that of both
    @Test func aPictureThatIsThereTwiceIsMissedOnce() async throws {
        let dir = try TempDir()
        let viewer = try viewer(dir)
        defer { viewer.close() }
        viewer.setMermaid(try dir.file("mermaid.js", Self.mermaid()))
        show(["tall", "tall"], in: viewer)
        try await wait(viewer, for: "text|40,40|0|0")
        try await scroll(viewer, to: 4500)
        show(["tall", "endless"], in: viewer)
        try await wait(viewer, for: "text|40|1|0")
        #expect(try await place(viewer) < 4500)
        show(["tall", "tall again"], in: viewer)
        #expect(try await poll(every: .milliseconds(50), looks: 400) {
            await viewer.evaluate("document.images.length + '|' + Math.round(window.scrollY)") == "2|4500"
        })
    }

    /// The page with the picture is there only when the next text has come: what it had is not what that has
    @Test func aPageThatIsLoadedLateIsStillKnownToHaveHadItsPicture() async throws {
        let dir = try TempDir()
        let viewer = try viewer(dir)
        defer { viewer.close() }
        viewer.setMermaid(try dir.file("mermaid.js", Self.mermaid()))
        show(["tall"], in: viewer)
        try await wait(viewer, for: "text|40|0|0")
        try await scroll(viewer, to: 1500)
        viewer.setPolicy(WebPreviewPolicy(scripts: false, network: true)) // any reason to load it again will do
        #expect(!viewer.isInPlace)
        show(["endless"], in: viewer)
        try await wait(viewer, for: "text||1|0")
        #expect(try await place(viewer) < 1500)
        show(["tall again"], in: viewer)
        #expect(try await poll(every: .milliseconds(50), looks: 400) {
            await viewer.evaluate("document.images.length + '|' + Math.round(window.scrollY)") == "1|1500"
        })
    }

    /// What the page is too short for is no place to come back to, once no picture is on its way
    @Test func aPageThatGotShorterDoesNotRunAheadWhenItGrows() async throws {
        let dir = try TempDir()
        let isStuck = OSAllocatedUnfairLock(initialState: false), goOn = DispatchSemaphore(value: 0)
        let blocker = try blocker(dir)
        let viewer = try viewer(dir, blocker, drawer(blocker, look: {
            if isStuck.withLock({ $0 }) { goOn.wait() }
            return DiagramDrawer.look($0)
        }))
        defer { viewer.close() }
        viewer.setMermaid(try dir.file("mermaid.js", Self.mermaid()))
        /// Scrolls down a long page, puts one of 30 lines in its place, and adds 10 to that
        func grow(from long: [String], to short: [String], _ expected: String) async throws {
            func lines(_ count: Int) -> String { (1...count).map { "line \($0)" }.joined(separator: "\n\n") }
            show(long, text: lines(100), in: viewer)
            try await wait(viewer, for: "line 1|\(long.map { _ in "40" }.joined(separator: ","))|0|0")
            try await scroll(viewer, to: 2500)
            show(short, text: lines(30), in: viewer)
            try await wait(viewer, for: "line 1|\(expected)")
            let before = try await place(viewer)
            show(short, text: lines(40), in: viewer)
            #expect(try await poll(every: .milliseconds(50), looks: 400) {
                await viewer.evaluate("''+document.body.textContent.includes('line 40')") == "true"
            })
            let after = try await place(viewer)
            #expect(before == after && before > 0 && before < 2500, "\(before), then \(after)")
        }
        try await grow(from: [], to: [], "|0|0")
        try await grow(from: ["one"], to: [], "|0|0")
        try await grow(from: ["one"], to: ["bad"], "|1|1")
        // One that was never there makes the page no shorter while it is drawn
        try await grow(from: ["one"], to: ["one", "endless"], "40|1|0")
        #expect(viewer.isDrawing)
        // Nor is anything missing while the disk is asked about the file
        isStuck.withLock { $0 = true }
        defer { goOn.signal() }
        try await grow(from: ["one"], to: ["one"], "40|0|0")
        #expect(viewer.isDrawing)
    }

    /// Where the page is, once it has been loaded and brought to its place
    private func place(_ viewer: WebViewer) async throws -> Int {
        try #require(try await poll(every: .milliseconds(20), looks: 1000) { viewer.isInPlace }, "never brought to its place")
        return try #require(Int(await viewer.evaluate("''+Math.round(window.scrollY)") ?? ""))
    }

    /// Scrolls as the user does, who has the page before them
    private func scroll(_ viewer: WebViewer, to y: Int) async throws {
        _ = try await place(viewer)
        #expect(await viewer.evaluate("window.scrollTo(0, \(y)); ''+Math.round(window.scrollY)") == "\(y)")
    }

    /// The user goes to another tab while the page without its picture is being loaded
    @Test func aPreviewThatIsLeftWhileItIsShortComesBackToItsPlace() async throws {
        let dir = try TempDir()
        let viewer = try viewer(dir)
        defer { viewer.close() }
        let window = NSWindow()
        window.isReleasedWhenClosed = false
        window.contentView = viewer.view
        viewer.setMermaid(try dir.file("mermaid.js", Self.mermaid()))
        show(["tall"], in: viewer)
        try await wait(viewer, for: "text|40|0|0")
        try await scroll(viewer, to: 1500)

        show(["endless"], in: viewer)
        try await wait(viewer, for: "text||1|0")
        // Any reason to load the page again will do that begins at once
        viewer.setPolicy(WebPreviewPolicy(scripts: false, network: true))
        #expect(!viewer.isInPlace)
        window.contentView = NSView()
        #expect(!viewer.isDrawing)
        #expect(try await place(viewer) < 1500)
        window.contentView = viewer.view
        show(["tall again"], in: viewer)
        #expect(try await poll(every: .milliseconds(50), looks: 400) {
            await viewer.evaluate("document.images.length + '|' + Math.round(window.scrollY)") == "1|1500"
        })
    }

    @Test func aFileThatIsReplacedWhileDiagramsAreDrawnIsNoticed() async throws {
        let dir = try TempDir()
        let viewer = try viewer(dir)
        defer { viewer.close() }
        viewer.setMermaid(try dir.file("mermaid.js", Self.mermaid()))
        show(["one"], in: viewer)
        try await wait(viewer, for: "text|40|0|0")
        show(["one", "slow", "two"], in: viewer)
        // On screen with the first picture, while the second is drawn
        try await wait(viewer, for: "text|40|2|0")
        try dir.file("mermaid.js", Self.mermaid(name: "another"))
        let names = "[].slice.call(document.images).map(function(e){return atob(e.src.split(',')[1]).includes('another')}).join()"
        #expect(try await poll(every: .milliseconds(50), looks: 400) { await viewer.evaluate(names) == "true,true,true" })
        #expect(!viewer.isDrawing)
    }

    /// The preview stays on screen, and the user comes back from where the file was replaced, or chosen again
    @Test func anotherFileInTheSamePlaceIsNoticedWhenTheWindowIsTurnedToAgain() async throws {
        let dir = try TempDir()
        let viewer = try viewer(dir)
        defer { viewer.close() }
        let window = NSWindow()
        window.isReleasedWhenClosed = false
        window.contentView = viewer.view
        viewer.setMermaid(try dir.file("mermaid.js", Self.mermaid()))
        show(["one"], in: viewer)
        try await wait(viewer, for: "text|40|0|0")
        try dir.file("mermaid.js", Self.mermaid(name: "another"))
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
        #expect(try await poll(every: .milliseconds(50), looks: 400) { await picture(viewer).contains("another") })
    }

    /// The file that is replaced is being loaded, and only when that has come to nothing is it looked at again
    @Test func aFileThatIsReplacedWhileItIsLoadedIsNoticed() async throws {
        let dir = try TempDir()
        let blocker = try blocker(dir), drawer = drawer(blocker)
        let viewer = try viewer(dir, blocker, drawer)
        defer { viewer.close() }
        let window = NSWindow()
        window.isReleasedWhenClosed = false
        window.contentView = viewer.view
        viewer.setMermaid(try dir.file("mermaid.js", Self.endlessScript))
        show(["one"], in: viewer)
        try await waitUntilLoading(drawer)
        try dir.file("mermaid.js", Self.mermaid())
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
        try killProcess(of: try #require(drawer.page?.webView))
        try await wait(viewer, for: "text|40|0|0")
    }

    /// The file comes, goes and is replaced without the setting being changed
    @Test func anotherFileInTheSamePlaceIsNoticedWhenThePreviewComesBack() async throws {
        let dir = try TempDir()
        let viewer = try viewer(dir)
        defer { viewer.close() }
        // As in the window (which is never on screen): the view goes away with the container around it
        let window = NSWindow()
        window.isReleasedWhenClosed = false
        let container = ViewerContainerView()
        container.content = viewer.view
        func goAwayAndComeBack() {
            window.contentView = NSView()
            window.contentView = container
        }
        viewer.setMermaid(dir.path("mermaid.js"))
        show(["one"], in: viewer)
        try await wait(viewer, for: "text||1|0")
        try dir.file("mermaid.js", Self.mermaid())
        goAwayAndComeBack()
        try await wait(viewer, for: "text|40|0|0")
        #expect(await picture(viewer).contains("first"))
        try dir.file("mermaid.js", Self.mermaid(name: "another"))
        goAwayAndComeBack()
        #expect(try await poll(every: .milliseconds(50), looks: 400) { await picture(viewer).contains("another") })
        try FileManager.default.removeItem(at: dir.path("mermaid.js"))
        goAwayAndComeBack()
        try await wait(viewer, for: "text||1|0")
    }

    // MARK: - In tabs

    /// Tabs with previews, in a window that is never on screen
    @MainActor
    private final class Tabs {
        let dir: TempDir
        let drawer: DiagramDrawer
        let controller: ViewerController
        private let window = NSWindow()
        private var access = FileAccess()
        /// Held: the previews are made from the text only when it is opened
        var gate: Gate<Void>?

        init(_ dir: TempDir, _ blocker: NetworkBlocker, _ drawer: DiagramDrawer) {
            self.dir = dir
            self.drawer = drawer
            controller = ViewerController(blocker: blocker, drawer: drawer)
            access.selectFolder(dir.url)
            window.isReleasedWhenClosed = false
            window.contentView = controller.container
        }

        /// A tab that shows the preview of a file with one diagram
        func open(_ name: String, _ source: String) async throws -> Tab {
            var environment = DocumentEnvironment.quiet
            environment.preview = { [weak self] text, kind in
                if let gate = self?.gate { await gate.wait() }
                return PreviewContent.make(from: text, kind: kind)
            }
            let tab = Tab(location: access.open(try dir.file(name, Self.text(source))), environment: environment)
            tab.load()
            tab.setMode(.preview)
            try await drain { tab.preview?.content != nil }
            return tab
        }

        static func text(_ source: String) -> String { "text\n\n```mermaid\n\(source)\n```\n" }

        func show(_ tab: Tab, _ mermaid: URL?) throws -> WebViewer {
            controller.show(tab, language: .en, mermaid: mermaid)
            return try #require(controller.viewer(of: tab) as? WebViewer)
        }

        func turnToTheWindow() {
            NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
        }
    }

    private func tabs(_ dir: TempDir) throws -> Tabs {
        let blocker = try blocker(dir)
        return Tabs(dir, blocker, drawer(blocker))
    }

    /// The diagrams of a tab do not wait for those of a tab that is no longer shown
    @Test func aPreviewThatLeftTheScreenDrawsNothing() async throws {
        let dir = try TempDir()
        let file = try dir.file("mermaid.js", Self.mermaid())
        let tabs = try tabs(dir)
        let stuck = try await tabs.open("a.md", "endless"), other = try await tabs.open("b.md", "one")
        let first = try tabs.show(stuck, file)
        defer { first.close() }
        // At it, and would be for an hour: what the second preview shows it did not wait for
        try await waitUntilStuck(tabs.drawer)
        let second = try tabs.show(other, file)
        defer { second.close() }
        #expect(!first.isDrawing)
        try await wait(second, for: "text|40|0|0")
        // Back again, it goes on
        _ = try tabs.show(stuck, file)
        #expect(first.isDrawing && !second.isDrawing)
    }

    /// The tab that is shown again had the file before, and the one that is being loaded was chosen for another
    @Test func aPreviewThatIsShownAgainDoesNotWaitForTheFileOfAnother() async throws {
        let dir = try TempDir()
        let good = try dir.file("mermaid.js", Self.mermaid()), endless = try dir.file("endless.js", Self.endlessScript)
        let tabs = try tabs(dir)
        let one = try await tabs.open("a.md", "one"), other = try await tabs.open("b.md", "two")
        let first = try tabs.show(one, good)
        defer { first.close() }
        // Left before its diagram is drawn
        let second = try tabs.show(other, endless)
        defer { second.close() }
        try await waitUntilLoading(tabs.drawer)
        _ = try tabs.show(one, good)
        try await wait(first, for: "text|40|0|0")
    }

    /// Taken back in the settings while no preview is on screen
    @Test func aFileThatIsNoLongerChosenIsNotLoadedToTheEnd() async throws {
        let dir = try TempDir()
        let tabs = try tabs(dir)
        let viewer = try tabs.show(try await tabs.open("a.md", "one"), try dir.file("endless.js", Self.endlessScript))
        defer { viewer.close() }
        try await waitUntilLoading(tabs.drawer)
        tabs.controller.container.content = nil
        #expect(!tabs.drawer.isResting)
        tabs.controller.mermaidChanged(to: nil)
        #expect(try await poll(every: .milliseconds(20), looks: 1000) { tabs.drawer.isResting })
    }

    /// The setting has changed, and the preview on screen has not been told yet. Mermaid is loaded, and all that is
    /// left to wait for is what the disk says about the file.
    @Test(arguments: [false, true]) func nothingReachesAMermaidThatIsNoLongerChosen(asksAgain: Bool) async throws {
        let dir = try TempDir()
        let file = try dir.file("mermaid.js", Self.mermaid())
        let isStuck = OSAllocatedUnfairLock(initialState: false), goOn = DispatchSemaphore(value: 0)
        let blocker = try blocker(dir)
        let tabs = Tabs(dir, blocker, drawer(blocker, look: {
            if isStuck.withLock({ $0 }) { goOn.wait() }
            return DiagramDrawer.look($0)
        }))
        let tab = try await tabs.open("a.md", "tall")
        let document = try #require(tab.document), preview = try #require(tab.preview)
        let viewer = try tabs.show(tab, file)
        defer { viewer.close() }
        try await wait(viewer, for: "text|40|0|0")
        try await scroll(viewer, to: 1500)
        #expect(try await poll(every: .milliseconds(20), looks: 1000) { !viewer.isDrawing })
        let old = try #require(tabs.drawer.page?.webView)

        isStuck.withLock { $0 = true }
        document.storage.replaceCharacters(in: NSRange(location: 0, length: document.storage.length), with: Tabs.text("secret tall"))
        try await drain { preview.revision == 2 }
        _ = try tabs.show(tab, file)
        try await wait(viewer, for: "text||1|0")
        if asksAgain { tabs.turnToTheWindow() }
        let another = try dir.file("another.js", Self.mermaid(name: "another"))
        tabs.controller.mermaidChanged(to: another)
        isStuck.withLock { $0 = false }
        goOn.signal()
        #expect(try await poll(every: .milliseconds(20), looks: 1000) { !viewer.isDrawing })
        #expect(try await old.evaluateJavaScript("seen.join()") as? String == "tall")

        // Told now, it goes on with the other one, and is at its place again
        _ = try tabs.show(tab, another)
        #expect(try await poll(every: .milliseconds(50), looks: 400) {
            await viewer.evaluate("document.images.length + '|' + Math.round(window.scrollY)") == "1|1500"
        })
        #expect(await picture(viewer).contains("another"))
    }

    /// The page is short, and the text has changed again before its picture was begun: it comes with the next page
    @Test func aPageIsAtItsPlaceAgainAfterEditsInARow() async throws {
        let dir = try TempDir()
        let file = try dir.file("mermaid.js", Self.mermaid())
        let tabs = try tabs(dir)
        let tab = try await tabs.open("a.md", "tall 1")
        let document = try #require(tab.document), preview = try #require(tab.preview)
        let viewer = try tabs.show(tab, file)
        defer { viewer.close() }
        try await wait(viewer, for: "text|40|0|0")
        try await scroll(viewer, to: 1500)
        func edit(_ source: String) {
            document.storage.replaceCharacters(in: NSRange(location: 0, length: document.storage.length), with: Tabs.text(source))
        }
        edit("tall 2")
        try await drain { preview.revision == 2 }
        let gate = Gate<Void>()
        tabs.gate = gate
        _ = try tabs.show(tab, file)
        edit("tall 3")
        try await wait(viewer, for: "text||1|0")
        #expect(try await poll(every: .milliseconds(20), looks: 1000) { !viewer.isDrawing })
        #expect(try await place(viewer) < 1500)
        gate.release(0, ())
        try await drain { preview.revision == 3 }
        _ = try tabs.show(tab, file)
        #expect(try await poll(every: .milliseconds(50), looks: 400) {
            await viewer.evaluate("document.images.length + '|' + Math.round(window.scrollY)") == "1|1500"
        })
    }

    enum Removal: CaseIterable { case edit, reload }

    /// A script keeps what has reached it. A diagram that was taken out of the text does not reach the Mermaid that
    /// is chosen after that, however long it is until the preview is made anew.
    @Test(arguments: Removal.allCases, [false, true])
    func aDiagramThatIsNoLongerInTheTextDoesNotReachMermaid(_ removal: Removal, isShownMeanwhile: Bool) async throws {
        let dir = try TempDir()
        let file = try dir.file("mermaid.js", Self.mermaid())
        let tabs = try tabs(dir)
        let tab = try await tabs.open("a.md", "secret"), other = try await tabs.open("b.md", "other")
        let document = try #require(tab.document), preview = try #require(tab.preview)
        let viewer = try tabs.show(tab, isShownMeanwhile ? file : nil)
        defer { viewer.close() }
        let gate = Gate<Void>()
        /// Previews that wait to be made. The last one is of the text as it is then.
        var held = 0
        func change(to source: String) async throws {
            switch removal {
            case .edit:
                document.storage.replaceCharacters(in: NSRange(location: 0, length: document.storage.length), with: Tabs.text(source))
            case .reload:
                try dir.file("a.md", Tabs.text(source))
                document.checkDisk()
            }
            held += 1
            try await drain { gate.arrivals == held }
        }
        tabs.gate = gate
        if isShownMeanwhile {
            // Mermaid was chosen before the diagram went, and is still being loaded
            #expect(viewer.isDrawing)
            try await change(to: "kept")
        } else {
            // The diagram went while another tab was shown, and Mermaid was chosen there
            let second = try tabs.show(other, nil)
            defer { second.close() }
            try await change(to: "kept")
            _ = try tabs.show(tab, file)
        }
        #expect(try await poll(every: .milliseconds(20), looks: 1000) { !viewer.isDrawing })
        #expect(!tabs.drawer.isResting) // Mermaid is there, and was given nothing
        try await change(to: "kept too")
        tabs.turnToTheWindow()
        #expect(try await poll(every: .milliseconds(20), looks: 1000) { !viewer.isDrawing })

        // Made anew, but not handed to the viewer yet
        let revision = preview.revision
        for index in 0..<held { gate.release(index, ()) }
        try await drain { preview.revision > revision }
        tabs.turnToTheWindow()
        #expect(try await poll(every: .milliseconds(20), looks: 1000) { !viewer.isDrawing })
        _ = try tabs.show(tab, file)
        try await wait(viewer, for: "text|40|0|0")
        // The picture says what Mermaid was given since it was loaded
        let picture = await picture(viewer)
        #expect(picture.contains("[kept too]"), "\(picture)")
    }
}
